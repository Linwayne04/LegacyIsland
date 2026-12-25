#!/bin/bash
# 明確指定已審查的 OpenCV Zoo commit，避免使用浮動 main 作為模型來源。
# 需網路、curl、git 及已取得對應模型授權；不自動安裝任何套件。
set -euo pipefail
cd "$(dirname "$0")"
REF="${1:-}"
[[ "$REF" =~ ^[0-9a-f]{40}$ ]] || { echo 'Usage: bash fetch-models.sh <reviewed opencv_zoo commit SHA>'; exit 2; }
mkdir -p models
BASE="https://media.githubusercontent.com/media/opencv/opencv_zoo/$REF/models"
for spec in face_detection_yunet/face_detection_yunet_2023mar.onnx face_recognition_sface/face_recognition_sface_2021dec.onnx; do
  target="models/${spec##*/}"
  tmp="$(mktemp models/download.XXXXXX)"
  if ! curl --fail --location --proto '=https' --max-time 180 "$BASE/$spec" -o "$tmp"; then rm -f "$tmp"; exit 1; fi
  if [[ "$(wc -c < "$tmp")" -lt 10000 ]]; then rm -f "$tmp"; echo 'Invalid model payload'; exit 1; fi
  mv "$tmp" "$target"
done
# 下載後的雜湊供重現記錄；不宣稱已和官方獨立雜湊驗證。
(cd models && shasum -a 256 *.onnx > SHA256SUMS.txt)
printf '%s\n' "$REF" > models/UPSTREAM_COMMIT.txt
