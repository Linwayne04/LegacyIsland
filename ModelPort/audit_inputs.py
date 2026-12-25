#!/usr/bin/env python3
"""驗證三個來源與 AntiSpoof 兩個版本，不變更或重簽任何模型。"""
import argparse,hashlib,json,zipfile
from pathlib import Path

def hashfile(p):
    with p.open('rb') as f: return hashlib.file_digest(f,'sha256').hexdigest()
def assert_hash(p,h):
    actual=hashfile(p)
    if actual!=h: raise ValueError(f'hash mismatch: {p.name}')
    return actual

def check_package(root, entry):
    base=root/entry['artifact']; expected={e['path']:e for e in entry['files']}
    actual={p.relative_to(base).as_posix() for p in base.rglob('*') if p.is_file() and p.name!='.DS_Store'}
    if actual!=set(expected): raise ValueError('package file inventory mismatch')
    lines=[]
    for name,e in sorted(expected.items()):
        p=base/name
        if p.stat().st_size!=e['bytes']: raise ValueError('size mismatch')
        lines.append(f"{assert_hash(p,e['sha256'])}  {name}\n")
    if hashlib.sha256(''.join(lines).encode()).hexdigest()!=entry['sha256']: raise ValueError('tree SHA mismatch')
    # protobuf 的第一個欄位是 specificationVersion（此兩個實際檔案以 08 09 開頭）。
    with (base/'Data/com.apple.CoreML/model.mlmodel').open('rb') as f: header=f.read(2)
    if len(header)!=2 or header[0]!=8 or header[1]>=128: raise ValueError('unexpected spec header; use protobuf decoder')
    return {'files_verified':len(expected),'canonical_sha256':entry['sha256'],'specification_version':header[1],'macos12_spec_compatible':header[1]<=6}

def main():
    p=argparse.ArgumentParser();p.add_argument('arcface',type=Path);p.add_argument('anti',type=Path);p.add_argument('adaface_zip',type=Path);p.add_argument('source_root',type=Path);p.add_argument('--report',type=Path,required=True);a=p.parse_args()
    manifest=json.loads((a.anti/'manifest.json').read_text());r={'arcface_weight_sha256':assert_hash(a.arcface,'9c87e9ecfca2f1cc471199bdd6403b23370f9393e7ded86f0b2668cbd790669f'),'adaface_archive_sha256':assert_hash(a.adaface_zip,'c9e699de9809479dd899e3067e045693675d428d11c4bc96be98dfd1f0ffc851')}
    with zipfile.ZipFile(a.adaface_zip) as z:
        if z.testzip() is not None: raise ValueError('bad zip CRC')
        r['adaface_archive_members']=z.namelist()
    r['antispoof_mixed']=check_package(a.anti,manifest);r['antispoof_fp32']=check_package(a.anti,manifest['referenceFp32Artifact'])
    r['antispoof_source_checkpoints']=[x.name for x in a.anti.rglob('*') if x.suffix in ('.pt','.pth','.safetensors','.ckpt')]
    r['original_compiled_auxiliary_lfs_pointers']=[str(x.relative_to(a.source_root)) for x in (a.source_root/'Resources/Models/FacePrintArcFace.mlmodelc').rglob('coremldata.bin') if x.read_bytes().startswith(b'version https://git-lfs.github.com/spec/v1')]
    r['antispoof_export_missing_module']=not (a.anti/'scripts/export_coreml.py').exists()
    r['authentication_approved']=False
    a.report.parent.mkdir(parents=True,exist_ok=True);a.report.write_text(json.dumps(r,indent=2)+'\n');print(json.dumps(r,indent=2))
if __name__=='__main__':main()
