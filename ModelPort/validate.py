#!/usr/bin/env python3
"""真實模型的離線數值測試；合成輸入只證明數值契約，不評估辨識準確率。"""
import argparse, json, time, platform
from pathlib import Path
import torch
from adaface import load,sha256
from mil_reference import MILReference

def inputs():
    g=torch.Generator().manual_seed(42)
    grid=torch.linspace(0,255,112).repeat(112,1).reshape(1,1,112,112)
    return {'zero':torch.zeros_like(grid),'mid':torch.full_like(grid,128),'gradient':grid,'noise':torch.rand(grid.shape,generator=g)*255}

def main():
    p=argparse.ArgumentParser();p.add_argument('weights',type=Path);p.add_argument('mil',type=Path);p.add_argument('original_weights',type=Path);p.add_argument('--report',type=Path,required=True);a=p.parse_args()
    torch.set_num_threads(min(4,torch.get_num_threads()));model,keys=load(a.weights);ref=MILReference(a.mil,a.original_weights)
    report={'scope':'synthetic numerical comparison only; not authentication or native Core ML validation','platform':platform.machine(),'torch':torch.__version__,'tensor_keys':keys,'parameter_count':sum(p.numel() for p in model.parameters()),'source_weights_sha256':sha256(a.weights),'original_weights_sha256':sha256(a.original_weights),'mil_ops':len(ref.ops),'cases':{}}
    with torch.inference_mode():
        trace=torch.jit.trace(model,(inputs()['gradient'],),check_trace=False)
        for name,x in inputs().items():
            start=time.perf_counter();e,c=model(x);ms=(time.perf_counter()-start)*1000
            et,ct=trace(x);r,rc=ref.predict(x);assert e.shape==(1,512) and c.shape==(1,1)
            assert all(t.isfinite().all() for t in (e,c,r,rc));assert abs(e.norm().item()-1)<1e-5
            assert torch.allclose(e,et,atol=1e-6,rtol=1e-5) and torch.allclose(c,ct,atol=1e-6,rtol=1e-5)
            report['cases'][name]={'norm':e.norm().item(),'confidence':c.item(),'mil_reference_confidence':rc.item(),'cosine_vs_mil_emulation':torch.nn.functional.cosine_similarity(e,r).item(),'max_abs_embedding_delta':(e-r).abs().max().item(),'trace_matches':True,'cpu_ms':ms}
    report['numerical_gate'] = all(v['cosine_vs_mil_emulation'] >= .9999 and abs(v['confidence']-v['mil_reference_confidence']) <= .005 for v in report['cases'].values())
    a.report.parent.mkdir(parents=True,exist_ok=True);a.report.write_text(json.dumps(report,indent=2)+'\n');print(json.dumps(report,indent=2))
    if not report['numerical_gate']: raise SystemExit('numerical agreement gate failed')
if __name__=='__main__': main()
