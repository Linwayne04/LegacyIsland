#!/bin/bash
# 開發者在有 Xcode 的 Mac 或 CI 使用；只編譯，不安裝、不簽署、不讀取密碼。
# 這是 Intel 15 / Monterey 的錯誤收集入口，不代表上游已可用。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHECKOUT="${1:?Provide a reviewed RecognizeMe checkout path}"
TARGET="${2:-12.0}"
[[ "$TARGET" = 12.0 || "$TARGET" = 15.0 ]] || exit 2
[[ "$(uname -s)" = Darwin ]] || { echo 'macOS build host required'; exit 1; }
python3 "$ROOT/scripts/audit-recognizeme.py" "$CHECKOUT"
# 模型和部署版本硬閘門：不以空白模型或未驗證模型產出可執行認證程式。
python3 "$ROOT/scripts/model-inventory.py" "$CHECKOUT" --target "$TARGET" --strict
bash "$CHECKOUT/Packaging/verify_antispoof_model.sh"
# 新版 JSON 專案格式仍須有相容 Xcode。
xcodebuild -version
cd "$CHECKOUT"
# 不降低上游安全要求；不執行任何上游安裝或移除腳本。
xcodebuild -project RecognizeMe.xcodeproj -scheme RecognizeMe -configuration Debug \
  -destination 'generic/platform=macOS' ARCHS=x86_64 ONLY_ACTIVE_ARCH=NO \
  MACOSX_DEPLOYMENT_TARGET="$TARGET" CODE_SIGNING_ALLOWED=NO \
  -derivedDataPath "$ROOT/dist/rm-probe-$TARGET" build
