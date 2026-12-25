# LegacyIsland + RecognizeMe Alpha 5

本輪直接修改上游原始碼。先讀 [Alpha 5 開發與限制](docs/alpha5-port.md)，再看 `reports/`。本版本僅供開發研究，未完整 macOS 編譯，不能用於登入認證。

# LegacyIsland 0.2.0 Alpha 4 開發快照

T450 / macOS 12 Monterey / x86_64 優先。延續 Alpha 1 的 SwiftPM 原生桌面靈動島。此版加入專用人臉事件協定、獨立 CPU Face Lab、RecognizeMe 橋接原始碼與上游相容性稽核工具。無 kext、EFI 或 SIP 修改，無自動解鎖或密碼讀取。Alpha 4 為研發階段標籤，並不代表前述所有 Alpha 2/3 功能已完成。

## 已實作與限制

| 項目 | 狀態 |
|---|---|
| Swift 活動佇列、優先級、逾時 | Linux 測試通過 |
| 原生 AppKit 懸浮面板、電池、睡眠處理 | 有原始碼，未經 macOS SDK 編譯 |
| 專用人臉事件與固定狀態顯示 | 核心測試通過，macOS IPC 未測 |
| YuNet / SFace CPU 模型呼叫與五樣本註冊 | 已寫入，缺模型權重及攝影機實測 |
| SFace 特徵正規化與中位數比對 | 合成向量測試通過 |
| RecognizeMe 獨立 Swift 事件橋接 | 已實作，未加入上游 target |
| 上游 x86_64 / Monterey 移植 | 稽核／編譯探針已實作，未修改上游 |
| 真實音樂控制、音量亮度 HUD、進階動畫 | 尚未實作 |
| 鎖定畫面、人臉自動解鎖 | 未實作／未驗收 |

## 測試與建置

```sh
# Linux 或 macOS：核心測試。Linux 不編譯 AppKit 分支。
swift test
# macOS：真正編譯 Intel 目標與 DMG；本版尚未執行。
bash scripts/build-macos.sh x86_64
```

GitHub Actions 定義位於 `.github/workflows/build.yml`，需要有權限的 repository 才可執行。未提供 DMG。無 Developer ID 公證，不應關閉 Gatekeeper。

## Face Lab（獨立前景辨識實驗）

使用 Python 3.11 的隔離環境（Monterey wheels 未驗證），從已審查的 OpenCV Zoo commit 另行取得 `face_detection_yunet_2023mar.onnx` 和 `face_recognition_sface_2021dec.onnx`。模型及依賴不包含在 ZIP。先閱讀各模型授權。

```sh
# 建立本機隔離環境，安裝固定版本依賴。
python3.11 -m venv FaceLab/.venv
source FaceLab/.venv/bin/activate
python -m pip install -r FaceLab/requirements.txt
# 先執行合成數值測試。
(cd FaceLab && python -m unittest -v test_engine)
# 將兩個模型放入 FaceLab/models 後，才啟動實際攝影機測試。
python FaceLab/run.py --models FaceLab/models --camera 0
```

如需取得模型，可使用 `bash FaceLab/fetch-models.sh <已審查的 OpenCV Zoo 40 位 commit SHA>`。預覽中手動按空白鍵採樣五次，可稍微改變頭部角度；再等待候選匹配。按 Q 停止，最長 90 秒（相機阻塞的極端情況尚未實測）。不存照片或範本到磁碟，不會解鎖。需要系統正常授予攝影機權限。

若 LegacyIsland 已開啟，Face Lab 將透過附帶 CLI 傳送固定活動。可單獨測試：

```sh
# 測試顯示事件，沒有認證作用。
/Applications/LegacyIsland.app/Contents/Resources/islandctl face '{"version":1,"phase":"enrolling","progress":0.4}'
```

查看 `docs/RecognizeMe-integration.md` 了解上游接入、來源及安全限制。`docs/README-alpha1.md` 保留早期使用說明；版本資訊以本文件為準。
