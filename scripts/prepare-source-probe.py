#!/usr/bin/env python3
# 僅在臨時拷貝中建立無模型的「編譯診斷」專案，禁止安裝及散布。
# 原始專案的模型驗證與安全機制完全保留。
import argparse, json, pathlib, re, shutil
p = argparse.ArgumentParser(); p.add_argument('source', type=pathlib.Path); p.add_argument('output', type=pathlib.Path); a = p.parse_args()
if a.output.exists(): raise SystemExit('Output must not exist')
shutil.copytree(a.source, a.output, ignore=shutil.ignore_patterns('.git', '.build', 'dist'))
project = a.output/'RecognizeMe.xcodeproj/project.xcproj'
# 此份上游檔案使用 JSON 末尾逗號；移除逗號後交由標準 JSON parser。
config = json.loads(re.sub(r',\s*([}\]])', r'\1', project.read_text()))
config['files'] = [f for f in config['files'] if not f.get('path','').startswith(('Resources/Models','Models/AntiSpoofLiveness'))]
for target in config['targets']:
    target['build-phases'] = [x for x in target['build-phases'] if not (isinstance(x,dict) and x.get('name')=='Verify AntiSpoofLiveness Model SHA-256')]
    # 使用不同識別碼；診斷產物不能覆蓋原版，也不得安裝。
    target['build-settings']['PRODUCT_BUNDLE_IDENTIFIER'] = 'local.compileonly.'+target['name']
project.write_text(json.dumps(config, indent=2, ensure_ascii=False)+'\n')
(a.output/'COMPILE_ONLY_DO_NOT_INSTALL.txt').write_text('僅供編譯診斷，缺少正式安全模型，不可啟動、安裝或發布。\n')
print(project)
