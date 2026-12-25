#!/bin/bash
# 只編譯獨立研究工具；不安裝、不登入、不需要模型，也不修改系統設定。
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin ]] || { echo 'macOS SDK required' >&2; exit 2; }
ARCH="${1:-$(uname -m)}"
case "$ARCH" in x86_64|arm64) ;; *) echo 'Unsupported architecture' >&2; exit 2;; esac
export MACOSX_DEPLOYMENT_TARGET=12.0
xcrun --sdk macosx --show-sdk-version
swift build -c release --arch "$ARCH" --product rmresearch
BIN="$(swift build -c release --arch "$ARCH" --show-bin-path)/rmresearch"
lipo -verify_arch "$ARCH" "$BIN"
vtool -show-build "$BIN" | awk '/minos/ { if ($2 != "12.0" && $2 != "12.0.0") exit 1; found=1 } END { if (!found) exit 1 }'
mkdir -p "dist/$ARCH"
cp "$BIN" "dist/$ARCH/rmresearch"
# 僅本地 ad-hoc 簽章，未公證，不修改安全設定。
codesign --force --sign - "dist/$ARCH/rmresearch"
codesign --verify --strict "dist/$ARCH/rmresearch"
echo "Research CLI: dist/$ARCH/rmresearch"
