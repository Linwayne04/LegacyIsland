"""以固定 fixture 重現兩套候選模型及來源模型差分測試。"""
import argparse, json, hashlib, sys, types, tempfile, zipfile
from pathlib import Path
import numpy as np
import torch
import torch.nn.functional as F

def install_proto_stub(wheel, destination):
    # 避免載入與當前 Python ABI 不相容的 Core ML 原生 extension。
    # 僅抽取 Wheel 中的官方 protobuf Python 定義。
    with zipfile.ZipFile(wheel) as z:
        for n in z.namelist():
            if n.startswith("coremltools/proto/") and n.endswith("_pb2.py"):
                if ".." in Path(n).parts:
                    raise ValueError("unsafe archive path")
                z.extract(n,destination)
    pkg=types.ModuleType("coremltools")
    pkg.__path__=[str(Path(destination)/"coremltools")]
    sys.modules["coremltools"]=pkg

def metrics(a,b):
    d=(a-b).abs()
    return {"max_abs":float(d.max()),"mean_abs":float(d.mean()),
            "cosine":float(F.cosine_similarity(a.double().reshape(1,-1),b.double().reshape(1,-1))) if a.numel()>1 else None,
            "bitwise_equal":bool(torch.equal(a,b))}

def main():
    p=argparse.ArgumentParser()
    p.add_argument("--face",required=True)
    p.add_argument("--anti",required=True)
    p.add_argument("--anti-original",required=True)
    p.add_argument("--face-mil",required=True)
    p.add_argument("--face-original-weight",required=True)
    p.add_argument("--proto-wheel")
    p.add_argument("--output",required=True)
    a=p.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        if a.proto_wheel: install_proto_stub(a.proto_wheel,tmp)
        from cpu_reference import CPUReference
        from mil_reference import MILReference
        torch.set_num_threads(2)
        root=Path(__file__).parent/"fixtures"
        fixtures=json.loads((root/"manifest.json").read_text())
        models={"FacePrintArcFace":CPUReference(a.face),"AntiSpoofLiveness":CPUReference(a.anti)}
        anti=CPUReference(a.anti_original)
        face=MILReference(a.face_mil,a.face_original_weight)
        rows=[]
        for case in fixtures["cases"]:
            name=case["model"]
            raw=(root/case["input_file"]).read_bytes()
            if hashlib.sha256(raw).hexdigest()!=case["input_sha256"]: raise ValueError("fixture hash mismatch")
            x=torch.from_numpy(np.frombuffer(raw,dtype="<f4").copy().reshape(case["input_shape"]))
            output=models[name].predict(x)
            if name=="FacePrintArcFace":
                e,c=face.predict(x)
                source={"faceprint":e,"confidence":c}
            else: source=anti.predict(x)
            ds={k:metrics(v,source[k]) for k,v in output.items()}
            expected={k:torch.tensor(v["values"],dtype=torch.float32).reshape(v["shape"]) for k,v in case["outputs"].items()}
            # 固定測試向量比對使用容許誤差，避免跨 Torch 版本捨入差。
            fixture_ok=all(torch.allclose(v,expected[k],atol=5e-5,rtol=1e-4) for k,v in output.items())
            source_ok=(ds["faceprint"]["cosine"]>=.9999 and ds["confidence"]["max_abs"]<=.005) if name=="FacePrintArcFace" else all(v["bitwise_equal"] for v in ds.values())
            rows.append({"model":name,"case":case["case"],"source_diff":ds,"fixture_ok":fixture_ok,"source_ok":source_ok})
        result={"torch":torch.__version__,"native_prediction_executed":False,"authentication_approved":False,
                "passed":all(r["fixture_ok"] and r["source_ok"] for r in rows),"cases":rows}
        Path(a.output).write_text(json.dumps(result,indent=2))
        print(json.dumps({"passed":result["passed"],"cases":len(rows)}))
        if not result["passed"]: sys.exit(1)
if __name__=="__main__": main()
