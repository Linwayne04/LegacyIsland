# Alpha 9：Monterey 介面、顯示器及集中編譯診斷

## 本輪變更

- 註冊環與面板的三個新版 spring 呼叫統一經 RMUIAnimation；macOS 14+ 保留原本的 duration/bounce，Monterey 以 response/dampingFraction 近似臨界阻尼。Apple 說明兩組參數定義不同，不能宣稱等效動畫時間。參考 https://developer.apple.com/documentation/swiftui/animation/spring(response:dampingfraction:blendduration:) 及 https://developer.apple.com/documentation/swiftui/animation/spring(duration:bounce:blendduration:)。
- 完成勾號使用 `.task(id:)` 取消先前的顯示/卸載工作，避免快速反轉狀態時的舊工作；兩個純 UI 焦點/視窗震動計時使用既有 RMUISleep。未改認證、權限輪詢、註冊引擎、鎖定、活體或逾時控制的時間邏輯。剩餘 `Task.sleep(for:)` 仍是 Monterey 建置風險，待原生診斷後逐一審查。
- `IslandDisplay` / `IslandPlacement` 純幾何模組固定目前顯示器 ID，失效時選主顯示器，支援負座標並限制面板尺寸。選單新增移至目前主顯示器。顯示器 ID 僅當次程序保留，不跨重啟；真實熱插拔及闔蓋未驗證。
- `EnrollmentRingPreview.swift` 使用原版 CaptureOverlayStageView / FaceGlyphView，9 個人工狀態。只是一個獨立的桌面模擬工具，無攝影機、模型、密碼、登入、IPC、私有空間 API。使用原始 UI 源碼，未加入註冊後端。需 Mac SDK 編譯後才能測試，未截圖或實測。
- `collect-native-diagnostics.py` 在臨時源碼副本執行三個 SwiftPM 產品、純 UI 預覽及 RecognizeMe 12/15 的 PBX 診斷；後者各自包含 app 與 prefPane，合計 8 個建置目標。保留日誌及錯誤彙整；失敗不停止其他目標。工具鏈預檢失敗時停止。禁止執行或安裝生成的二進位，退出清除臨時建置產物。Linux 明確拒絕並返回 2。不要分享原始日誌中的本機路徑或私有資訊。

## 原生診斷（需要合適的 Mac + Xcode，尚未執行）

```bash
# 確認有完整 Apple SDK / Swift 6.2 或更新編譯器。
xcodebuild -version
xcrun swiftc --version
# 一次收集日誌，不執行或安裝任何產物；路徑須尚不存在。
python3 scripts/collect-native-diagnostics.py reports/native-alpha9
# 將 summary.json、各 log 及 recognizeme-detail 交回開發者。
```

只想在已確認可編譯的 Mac 上建置純 UI 預覽：

```bash
# 此程式只有桌面 UI 模擬；輸出不可預先存在。
bash scripts/build-ring-preview.sh x86_64
# 在適合的 Intel Mac 上可手動啟動，尚未實測。
```

## 離線驗收

22 個 SwiftPM tests（含新增 6 個顯示器測試）、4 個 PBX generator tests、4 個 native diagnostics tests、6 個 FaceLab tests、1 個 model inventory test、9 個 RMUISleep checks；81 個指定 Swift 檔案逐一 macOS x86_64 target 語法解析。以上均未做 Apple SDK 型別檢查、連結、原生 Core ML 推論、UI 渲染或實際攝影機測試。兩套 v2 模型及原本研究隔離維持不變。不得用於登入認證。
