#!/bin/bash
# 只編譯純 UI 預覽，不讀模型、攝影機或正式 RecognizeMe 程式入口。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[[ "$(uname -s)" = Darwin ]] || { echo 'macOS SDK required' >&2; exit 2; }
ARCH="${1:-x86_64}"
case "$ARCH" in x86_64|arm64) ;; *) exit 2;; esac
OUT="${2:-$ROOT/dist/$ARCH/EnrollmentRingPreview}"
[[ ! -e "$OUT" ]] || { echo 'Output exists' >&2; exit 2; }
mkdir -p "$(dirname "$OUT")"
U="$ROOT/Upstream/RecognizeMe"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
xcrun swiftc -sdk "$SDK" -target "$ARCH-apple-macos12.0" -swift-version 5 -default-isolation MainActor -parse-as-library \
  "$ROOT/scripts/EnrollmentRingPreview.swift" \
  "$U/RecognizeMe/Notch/CaptureRingAndCheckmarkView.swift" \
  "$U/RecognizeMe/Capture/CaptureModels.swift" \
  "$U/RecognizeMe/Tutorial/TutorialLayoutConstants.swift" \
  "$U/RecognizeMe/FaceGlyph/FaceGlyphView.swift" \
  "$U/RecognizeMeShared/FaceGlyphPaths.swift" \
  "$U/RecognizeMeShared/UniformCubicBSpline.swift" \
  "$U/RecognizeMeShared/Localization.swift" \
  "$U/RecognizeMeShared/RMLegacyViews.swift" \
  "$U/RecognizeMeShared/RMUISleep.swift" -o "$OUT"
lipo -verify_arch "$ARCH" "$OUT"
vtool -show-build "$OUT"
