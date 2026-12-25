"""掃描已取得的 RecognizeMe checkout，列出待處理的相容性位置，不自動修改上游。"""
import argparse, pathlib, re
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('checkout',type=pathlib.Path)
args=parser.parse_args(); root=args.checkout.resolve()
if not (root/'RecognizeMe.xcodeproj').is_dir(): parser.error('Not a RecognizeMe checkout')
patterns={
 'arch':r'\barm64\b|\bx86_64\b|ARCHS|EXCLUDED_ARCHS',
 'availability':r'@available|#available|MACOSX_DEPLOYMENT_TARGET|\.glassEffect\b|\.buttonStyle\(\.glass|SMAppService',
 'inference':r'computeUnits|neuralEngine|MLModel\b|VNCoreML',
 'session-security':r'loginwindow|Keychain|SecItem|CGEvent|AXUIElement',
 'integration':r'prefPane|NSPreferencePane|NSPanel|DistributedNotificationCenter',
}
# 僅掃描程式與專案設定，不讀使用者資料、模型權重或任何憑證。
for p in sorted(root.rglob('*')):
    if not p.is_file() or '.git' in p.parts or p.suffix not in ('.swift','.sh','.xcproj','.pbxproj','.plist'): continue
    try: content=p.read_text(encoding='utf-8')
    except (OSError,UnicodeError): continue
    for number,line in enumerate(content.splitlines(),1):
        tags=[name for name,pattern in patterns.items() if re.search(pattern,line)]
        if tags: print(f'{p.relative_to(root)}:{number}: [{", ".join(tags)}] {line.strip()[:220]}')
