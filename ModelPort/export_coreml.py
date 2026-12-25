#!/usr/bin/env python3
"""生成隔離的 Monterey 研究模型；不修改上游認證資源、manifest 或安裝包。"""
import argparse,json,platform
from pathlib import Path
import numpy as np
import torch
from adaface import load,sha256
from validate import inputs

PIN='da82e6e1dbe98ce23afb78283b858ad65e32484a2bac82e9adae298d04ff845d'

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('weights',type=Path);p.add_argument('output',type=Path);a=p.parse_args()
    if a.output.exists(): raise SystemExit('output must be a new directory')
    if sha256(a.weights)!=PIN: raise SystemExit('unexpected source weight SHA-256')
    try: import coremltools as ct
    except ImportError: raise SystemExit('coremltools required; see ModelPort/README.md')
    torch.set_num_threads(min(4,torch.get_num_threads()));model,_=load(a.weights)
    with torch.no_grad():
        trace=torch.jit.trace(model,(inputs()['gradient'],),check_trace=True).eval()
    # macOS 12 的 MLProgram 僅使用原生轉換器選擇可用的 op；不手動降低 protobuf 版本。
    converted=ct.convert(trace,source='pytorch',convert_to='mlprogram',
        minimum_deployment_target=ct.target.macOS12,compute_precision=ct.precision.FLOAT32,
        inputs=[ct.TensorType(name='facecrop',shape=(1,1,112,112),dtype=np.float32)],
        outputs=[ct.TensorType(name='faceprint',dtype=np.float32),ct.TensorType(name='confidence',dtype=np.float32)],
        compute_units=ct.ComputeUnit.CPU_ONLY,skip_model_load=platform.system()!='Darwin')
    spec=converted.get_spec()
    def shape(x): return tuple(x.type.multiArrayType.shape)
    expected={'faceprint':(1,512),'confidence':(1,1)}
    # deployment version 6 = macOS 12；不接受任何未驗證的 ABI。
    assert spec.specificationVersion<=6 and spec.WhichOneof('Type')=='mlProgram'
    assert len(spec.description.input)==1 and spec.description.input[0].name=='facecrop' and shape(spec.description.input[0])==(1,1,112,112)
    assert {x.name:shape(x) for x in spec.description.output}==expected
    assert all(x.type.multiArrayType.dataType==65568 for x in list(spec.description.input)+list(spec.description.output))
    a.output.mkdir(parents=True);pkg=a.output/'FacePrintArcFace-Research.mlpackage'
    converted.short_description='Research-only Monterey conversion candidate; not approved for login.'
    converted.user_defined_metadata['source_sha256']=PIN
    converted.save(str(pkg))
    report={'source_sha256':PIN,'specification_version':spec.specificationVersion,'coremltools':ct.__version__,'torch':torch.__version__,'native_prediction_executed':False,'authentication_approved':False,'cases':{}}
    # 只有 Darwin 可呼叫 Apple runtime；即使數值比對通過也不能視為認證驗收。
    if platform.system()=='Darwin':
        runtime=ct.models.MLModel(str(pkg),compute_units=ct.ComputeUnit.CPU_ONLY)
        with torch.inference_mode():
            for name,x in inputs().items():
                e,c=model(x);pred=runtime.predict({'facecrop':x.numpy()});er=torch.from_numpy(np.array(pred['faceprint'])).reshape_as(e);cr=torch.from_numpy(np.array(pred['confidence'])).reshape_as(c)
                cosine=float(torch.nn.functional.cosine_similarity(e,er).item());delta=float((c-cr).abs().max().item())
                ok=bool(torch.isfinite(er).all() and torch.isfinite(cr).all() and cosine>=.9999 and delta<=.005)
                report['cases'][name]={'cosine':cosine,'confidence_abs_delta':delta,'pass':ok}
        report['native_prediction_executed']=True
    (a.output/'conversion-report.json').write_text(json.dumps(report,indent=2)+'\n')
    if report['native_prediction_executed'] and not all(c['pass'] for c in report['cases'].values()): raise SystemExit('native numerical comparison failed; research output must not be deployed')
    print(json.dumps(report,indent=2))
if __name__=='__main__': main()
