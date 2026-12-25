"""原版 AdaFace MIL 的有限指令集研究用 CPU 參考執行器。
只接受已核對的純文字 graph 與 BLOB 格式；不使用 eval。非 Apple Core ML runtime。
"""
import re, json, struct, math
from pathlib import Path
import numpy as np
import torch
import torch.nn.functional as F

LINE = re.compile(r'^\s*(tensor<(?P<dt>\w+), \[(?P<shape>[^]]*)\]>|(?P<scalar>\w+)) (?P<name>\w+) = (?P<op>\w+)\((?P<args>[^)]*)\)\[name = string\("[^"\n]*"\)(?:, val = (?P<val>.*))?\];$')

def number(s):
    return float.fromhex(s) if '0x' in s.lower() else float(s)

class MILReference:
    def __init__(self, graph, weights):
        self.constants, self.ops = {}, []
        self.raw = Path(weights).read_bytes()
        for line in Path(graph).read_text().splitlines():
            if not line.rstrip().endswith(';'): continue
            if line.strip() == '} -> (faceprint, confidence);': continue
            m=LINE.fullmatch(line)
            if not m: raise ValueError('unparsed MIL line: '+line[:150])
            dtype=m['dt'] or m['scalar']; shape=tuple(int(i) for i in (m['shape'] or '').split(',') if i.strip())
            if m['op']=='const': self.constants[m['name']]=self.constant(m['val'],dtype,shape)
            else:
                args=dict(x.strip().split(' = ') for x in m['args'].split(',') if x.strip())
                self.ops.append((m['name'],m['op'],args,dtype,shape))
        if not self.ops or self.ops[-1][0] != 'faceprint': raise ValueError('unexpected graph outputs')
        del self.raw

    def constant(self, val, dtype, shape):
        if 'BLOBFILE' in val:
            off=int(re.search(r'offset = uint64\((\d+)\)',val)[1]); magic,kind,n,start=struct.unpack_from('<IIQQ',self.raw,off)
            # 核對 blob 記錄、大小及界線；只接受此模型的 fp16/fp32。
            dt={'fp16':np.dtype('<f2'),'fp32':np.dtype('<f4')}[dtype]
            if magic!=0xdeadbeef or n!=math.prod(shape)*dt.itemsize or start+n>len(self.raw): raise ValueError('bad blob record')
            return torch.from_numpy(np.frombuffer(self.raw,dtype=dt,count=math.prod(shape),offset=start).astype(np.float32).reshape(shape))
        if dtype=='string': return json.loads(val[len('string('):-1])
        if dtype=='bool': return val=='bool(true)'
        if dtype=='int32' and shape: return tuple(json.loads(val[val.index('>(')+2:-1]))
        if dtype=='int32': return int(val[6:-1])
        if dtype in ('fp16','fp32') and not shape: return number(val[5:-1])
        raise ValueError('unsupported constant '+val[:100])

    @torch.inference_mode()
    def predict(self, crop, round_fp16=True):
        v=dict(self.constants);v['facecrop']=crop.float()
        for name,op,refs,dt,shape in self.ops:
            a={k:v[x] for k,x in refs.items()}; x=a.get('x'); y=a.get('y')
            if op=='conv':
                p=a['pad']; assert p[0]==p[1] and p[2]==p[3] and a['pad_type'] in ('custom','valid')
                z=F.conv2d(x,a['weight'],a.get('bias'),a['strides'],(p[0],p[2]),a['dilations'],a['groups'])
            elif op=='batch_norm': z=F.batch_norm(x,a['mean'],a['variance'],a['gamma'],a['beta'],False,0,a['epsilon'])
            elif op=='prelu': z=F.prelu(x,a['alpha'])
            elif op=='max_pool':
                p=a['pad']; assert p[0]==p[1] and p[2]==p[3]
                z=F.max_pool2d(x,a['kernel_sizes'],a['strides'],(p[0],p[2]),ceil_mode=a['ceil_mode'])
            elif op=='add': z=x+y
            elif op=='mul': z=x*y
            elif op=='sub': z=x-y
            elif op=='real_div': z=x/y
            elif op=='tile': z=x.repeat(a['reps'])
            elif op=='reshape': z=x.reshape(a['shape'])
            elif op=='linear': z=F.linear(x,a['weight'],a.get('bias'))
            elif op=='reduce_sum': z=x.sum(a['axes'],keepdim=a['keep_dims'])
            elif op=='sqrt': z=x.sqrt()
            elif op=='clip': z=x.clamp(a['alpha'],a['beta'])
            elif op=='cast': z=x
            else: raise ValueError('unsupported op '+op)
            # 使用 FP32 計算，再模擬每個 FP16 輸出的儲存捨入；非原生 FP16 kernel。
            if round_fp16 and dt=='fp16': z=z.half().float()
            if tuple(z.shape)!=shape: raise ValueError(f'{name}: {tuple(z.shape)} != {shape}')
            v[name]=z
        return v['faceprint'],v['confidence']
