#!/bin/bash
# 只在 macOS 上執行；不修改系統、EFI、SIP 或使用者的 Applications。
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin ]] || { echo 'macOS build host required'; exit 1; }
ARCH="${1:-$(uname -m)}"
case "$ARCH" in x86_64|arm64) ;; *) echo 'Unsupported architecture'; exit 2;; esac
export MACOSX_DEPLOYMENT_TARGET=12.0
swift build -c release --arch "$ARCH"
BIN="$(swift build -c release --arch "$ARCH" --show-bin-path)"
OUT="$PWD/dist/$ARCH"
APP="$OUT/LegacyIsland.app"
# 僅重建本專案的輸出目錄。
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Packaging/Info.plist "$APP/Contents/Info.plist"
cp "$BIN/LegacyIsland" "$APP/Contents/MacOS/LegacyIsland"
cp "$BIN/islandctl" "$APP/Contents/Resources/islandctl"
plutil -lint "$APP/Contents/Info.plist"
# 檢查架構和 Mach-O 最低系統版本，避免產出只支援新版 macOS 的版本。
for executable in "$APP/Contents/MacOS/LegacyIsland" "$APP/Contents/Resources/islandctl"; do
  lipo "$executable" -verify_arch "$ARCH"
  vtool -show-build "$executable" | tee "$OUT/$(basename "$executable").macho.txt"
  vtool -show-build "$executable" | awk '/minos/ { if ($2 != "12.0" && $2 != "12.0.0") exit 1; found=1 } END { if (!found) exit 1 }'
done
# Ad-hoc 簽名僅供開發測試，沒有 Developer ID / 公證。
codesign --force --sign - "$APP/Contents/Resources/islandctl"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/LegacyIsland.app"
ln -s /Applications "$STAGE/Applications"
DMG="$OUT/LegacyIsland-0.8.0-alpha10-$ARCH.dmg"
# GitHub Actions macOS runner 偶發 hdiutil 資源忙碌，加入輕量重試提高 CI 穩定性。
for attempt in 1 2 3; do
  if hdiutil create -ov -volname LegacyIsland -srcfolder "$STAGE" -format UDZO "$DMG"; then
    break
  fi
  [ "$attempt" -lt 3 ] || exit 1
  sleep 2
done
(cd "$OUT" && shasum -a 256 "$(basename "$DMG")" > SHA256SUMS.txt)
echo "Built: $DMG"
