"""研究用 MLProgram CPU 參考執行器；不呼叫 Apple Runtime、不提供登入認證。"""
import hashlib, json, math, struct
from pathlib import Path
import numpy as np
import torch
import torch.nn.functional as F
from google.protobuf.json_format import MessageToDict

def check(ok, msg):
    if not ok:
        raise ValueError(msg)

def shape(t):
    # 僅接受本專案固定形狀，未知或動態維度直接拒絕。
    t = t["tensorType"]
    dims = tuple(int(d["constant"]["size"]) for d in t.get("dimensions", []))
    check(len(dims) == int(t.get("rank", 0)), "rank mismatch")
    return dims

def read_spec(package):
    from coremltools.proto import Model_pb2
    p = Path(package)
    # 依照 package manifest 定位模型，限定在 package 內。
    manifest = json.loads((p / "Manifest.json").read_text())
    root = manifest["itemInfoEntries"][manifest["rootModelIdentifier"]]["path"]
    data = (p / "Data").resolve()
    model = (data / root).resolve()
    check(model.is_relative_to(data) and model.is_file(), "invalid model path")
    spec = Model_pb2.Model()
    spec.ParseFromString(model.read_bytes())
    return MessageToDict(spec), model.parent / "weights" / "weight.bin"

class CPUReference:
    def __init__(self, package):
        self.spec, weights = read_spec(package)
        check(self.spec["specificationVersion"] in (6,9), "unexpected spec")
        functions = self.spec["mlProgram"]["functions"]
        check(set(functions) == {"main"}, "only single main supported")
        fn = functions["main"]
        check(set(fn["blockSpecializations"]) == {fn["opset"]}, "unexpected specialization")
        self.block = fn["blockSpecializations"][fn["opset"]]
        self.input = fn["inputs"][0]
        check(len(fn["inputs"]) == 1 and self.input["name"] == "facecrop", "input contract")
        self.const = {}
        self.ops = []
        self.weight_sha256 = hashlib.sha256(weights.read_bytes()).hexdigest()
        self.raw = weights.read_bytes()
        for op in self.block["operations"]:
            check(not op.get("blocks"), "nested block unsupported")
            check(len(op["outputs"]) == 1, "multiple outputs unsupported")
            out = op["outputs"][0]
            if op["type"] == "const":
                self.const[out["name"]] = self.constant(op["attributes"]["val"])
            else:
                self.ops.append(op)
        del self.raw

    def constant(self, v):
        dt = v["type"]["tensorType"]["dataType"]
        dims = shape(v["type"])
        if "blobFileValue" in v:
            ref = v["blobFileValue"]
            check(ref["fileName"] == "@model_path/weights/weight.bin", "unexpected blob path")
            off = int(ref["offset"])
            check(0 <= off <= len(self.raw)-24, "blob header outside file")
            magic, kind, size, start = struct.unpack_from("<IIQQ", self.raw, off)
            check(dt == "FLOAT32" and kind == 2 and magic == 0xDEADBEEF, "unsupported blob encoding")
            check(size == math.prod(dims)*4 and off+24 <= start <= len(self.raw)-size, "blob size/bounds")
            return torch.from_numpy(np.frombuffer(self.raw, dtype="<f4", count=math.prod(dims), offset=start).copy().reshape(dims))
        fields = {"FLOAT32":("floats",np.float32),"INT32":("ints",np.int32),"BOOL":("bools",np.bool_),"STRING":("strings",None)}
        check(dt in fields, "unknown immediate dtype")
        field, npdt = fields[dt]
        data = v["immediateValue"]["tensor"][field].get("values", [])
        check(len(data) == math.prod(dims), "immediate shape mismatch")
        if dt == "STRING":
            check(not dims, "string tensor unsupported")
            return data[0]
        arr = np.asarray(data, dtype=npdt).reshape(dims)
        if dt in ("BOOL","INT32"):
            return arr.item() if not dims else tuple(arr.tolist())
        return torch.from_numpy(arr.copy())

    @staticmethod
    def padding(x, p, value=0.0):
        # MIL 順序是前/後、上/下、左/右；Torch 從最後一軸開始。
        check(len(p)%2==0 and len(p)<=2*x.ndim and all(i>=0 for i in p), "unsupported pad")
        rev = tuple(i for k in range(len(p)-2,-1,-2) for i in p[k:k+2])
        return F.pad(x,rev,mode="constant",value=value) if any(p) else x

    @staticmethod
    def spatial_pad(x, a, kernel, dilation):
        mode = a["pad_type"]
        check(x.ndim==4 and mode in ("custom","valid"), "unsupported spatial mode")
        p = tuple(a["pad"])
        check(len(p)==4 and (mode!="valid" or not any(p)), "unexpected spatial padding")
        return p

    @classmethod
    def evaluate(cls, t, a):
        x,y = a.get("x"),a.get("y")
        if t=="conv":
            p=cls.spatial_pad(x,a,a["weight"].shape[-2:],a["dilations"])
            return F.conv2d(cls.padding(x,p),a["weight"],a.get("bias"),a["strides"],0,a["dilations"],a["groups"])
        if t=="max_pool":
            p=cls.spatial_pad(x,a,a["kernel_sizes"],(1,1))
            # 對稱 padding 由 Torch 處理，避免 ceil_mode 邊界語意改變。
            check(p[0]==p[1] and p[2]==p[3],"asymmetric pool unsupported")
            return F.max_pool2d(x,a["kernel_sizes"],a["strides"],(p[0],p[2]),ceil_mode=a["ceil_mode"])
        if t=="batch_norm":
            return F.batch_norm(x,a["mean"],a["variance"],a["gamma"],a["beta"],False,0,float(a["epsilon"]))
        if t=="prelu": return F.prelu(x,a["alpha"])
        if t=="pad":
            check(a["mode"]=="constant","unsupported pad mode")
            return cls.padding(x,a["pad"],float(a["constant_val"]))
        if t=="silu": return F.silu(x)
        if t=="sigmoid": return torch.sigmoid(x)
        if t=="add": return x+y
        if t=="sub": return x-y
        if t=="mul": return x*y
        if t=="real_div": return x/y
        if t=="maximum": return torch.maximum(x,y)
        if t=="linear": return F.linear(x,a["weight"],a.get("bias"))
        if t=="tile": return x.repeat(a["reps"])
        if t=="reshape":
            dims=tuple(a["shape"])
            # 本次模型使用固定形狀；不猜測其他 reshape 模式。
            check(0 not in dims,"zero dimension unsupported")
            return x.reshape(dims)
        if t=="reduce_mean": return x.mean(tuple(a["axes"]),keepdim=a["keep_dims"])
        if t=="reduce_sum": return x.sum(tuple(a["axes"]),keepdim=a["keep_dims"])
        if t=="sqrt": return x.sqrt()
        if t=="clip": return torch.clamp(x,float(a["alpha"]),float(a["beta"]))
        raise ValueError("unsupported operation: "+t)

    @torch.inference_mode()
    def predict(self, crop):
        check(crop.device.type=="cpu" and crop.dtype==torch.float32 and tuple(crop.shape)==shape(self.input["type"]),"invalid input")
        check(bool(torch.isfinite(crop).all()), "nonfinite input")
        values=dict(self.const)
        values[self.input["name"]]=crop
        for op in self.ops:
            out=op["outputs"][0]
            args={}
            for k, ref in op.get("inputs",{}).items():
                bindings=ref["arguments"]
                check(len(bindings)==1 and "name" in bindings[0],"unsupported argument")
                args[k]=values[bindings[0]["name"]]
            result=self.evaluate(op["type"],args)
            check(tuple(result.shape)==shape(out["type"]),f'{out["name"]}: shape mismatch {tuple(result.shape)}')
            check(result.dtype==torch.float32 and out["type"]["tensorType"]["dataType"]=="FLOAT32",f'{out["name"]}: dtype mismatch')
            check(bool(torch.isfinite(result).all()),f'{out["name"]}: nonfinite result')
            values[out["name"]]=result
        return {k:values[k].clone() for k in self.block["outputs"]}
