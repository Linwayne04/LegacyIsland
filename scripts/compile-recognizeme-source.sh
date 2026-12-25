#!/bin/bash
# 有 Xcode 的 macOS 上執行，無需模型權重；只保留編譯紀錄，臨時產物一律刪除。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="${1:-$ROOT/Upstream/RecognizeMe}"
TARGET="${2:-12.0}"
FORMAT="${3:-pbx}"
[[ "$FORMAT" = pbx || "$FORMAT" = xcproj ]] || exit 2
[[ "$TARGET" = 12.0 || "$TARGET" = 15.0 ]] || exit 2
[[ "$(uname -s)" = Darwin ]] || { echo 'macOS / compatible Xcode required'; exit 2; }
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$ROOT/reports"
python3 "$ROOT/scripts/prepare-source-probe.py" "$SOURCE" "$WORK/probe"
# 記錄工具鏈與專案載入結果；未執行到 SDK 編譯不可宣稱成功。
xcodebuild -version | tee "$ROOT/reports/xcode-version.txt"
xcodebuild -showsdks | tee "$ROOT/reports/sdk-list.txt"
xcrun swiftc --version | tee "$ROOT/reports/swift-version.txt"
if [[ "$FORMAT" = pbx ]]; then
  python3 "$ROOT/scripts/generate-legacy-project.py" "$WORK/probe" "$TARGET" > "$ROOT/reports/pbx-inventory-$TARGET.json"
  plutil -lint -- "$WORK/probe/RecognizeMe.xcodeproj/project.pbxproj"
fi
xcodebuild -project "$WORK/probe/RecognizeMe.xcodeproj" -list -json 2>&1 | tee "$ROOT/reports/project-list-$TARGET.log"
# 兩個 target 分開收集錯誤；即使第一個失敗仍會檢查設定面板。
result=0
for scheme in RecognizeMe RecognizeMeSettings; do
  if ! xcodebuild -project "$WORK/probe/RecognizeMe.xcodeproj" -scheme "$scheme" -configuration Debug \
    -destination 'generic/platform=macOS' ARCHS=x86_64 ONLY_ACTIVE_ARCH=NO MACOSX_DEPLOYMENT_TARGET="$TARGET" \
    CODE_SIGNING_ALLOWED=NO -derivedDataPath "$WORK/DerivedData" build 2>&1 | tee "$ROOT/reports/compile-$scheme-$TARGET.log"; then result=1; fi
done
exit "$result"
