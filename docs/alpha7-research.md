# LegacyIsland 0.5.0 Alpha 7：雙模型原生研究入口

## 目的與界線

延續 Alpha 6 及 ModelPort Stage 4。兩套 FP32 v2 模型已完成 Linux 離線差分研究，本版新增獨立的 macOS 原生測試入口 `rmresearch`，以及 LegacyIsland 顯示研究進度的獨立通知通道。它不使用原版認證 pipeline、Keychain、登入項目、密碼或系統解鎖功能，也不開啟攝影機。未獲安全驗收的模型不得用於登入認證。原版 RecognizeMe 的兩個 provider 新增研究標記拒絕檢查，原有門檻、manifest、攝影機信任、認證與安裝程式保持原樣。研究標記可被篡改，並非完整的來源認證或安全機制。

## 使用固定版本模型

從使用者 Google Drive 的 LegacyIsland 目錄取得以下兩個 ZIP，解壓後保留 `.mlpackage` 目錄及其原始檔案名稱。模型未重複打包。

* FacePrintArcFace-Research-v2.mlpackage.zip： https://drive.google.com/file/d/1zp_bxcnkTZVtruGpymI-28JUyyVjsMmJ/view
* AntiSpoofLiveness-Research-v2.mlpackage.zip： https://drive.google.com/file/d/1JVAKNrK1gtUbrk8V1V0MmVDsH-ghDOWC/view

原版活體模型的非商業研究授權在 `ModelPort/Stage4/AntiSpoof-UPSTREAM-LICENSE.txt`，須保留；來源 ZIP 內 license metadata 為空，不代表權重沒有授權限制。請勿用這些研究模型替換原版應用程式的資源。

## macOS 原生建置及集中測試（未執行）

以下指令在有 Apple macOS SDK 的電腦上執行，Intel 目標最低系統 12.0。新版 SDK 必須仍支援 x86_64 與 Monterey deployment target。

```bash
# 在專案根目錄執行，僅建置本地診斷工具。
bash scripts/build-research-macos.sh x86_64
# 可獨立驗證 LegacyIsland App 的建置，無須下載模型。
bash scripts/build-macos.sh x86_64
# 先開啟 LegacyIsland 時，可額外顯示研究測試進度。
# 替換為實際解壓後的套件路徑；不需啟動 RecognizeMe。
dist/x86_64/rmresearch validate \
  /path/FacePrintArcFace-Research-v2.mlpackage \
  /path/AntiSpoofLiveness-Research-v2.mlpackage \
  ModelPort/Stage4/fixtures --island > native-report.json
# 唯讀攝影機列舉：不啟動影像流、不申請權限、不核發信任。
dist/x86_64/rmresearch camera-inventory > camera-report.json
```

工具驗證固定三個模型檔案的 SHA-256，在私有暫存位置編譯及載入模型，檢查 Float32 張量契約；依序處理兩套模型以降低同時常駐記憶體。使用固定 manifest 與 16 組合成輸入，逐項比對 40 個輸出張量。原生測試門檻沿用 Stage 4，絕對誤差容許值 `0.0005 + 0.001 * abs(reference)`，非純量特徵向量餘弦至少 0.9999。完整案例均通過才 exit 0；數值不符 exit 1，載入、完整性或平台錯誤 exit 2。成功只代表合成資料數值驗收，JSON 永遠標示 `authentication_approved=false`。`startup_ms` 包含模型編譯、載入，`cpu_ms` 只計 prediction；尚未測量記憶體、能源或真實辨識效能。

外部研究事件以固定文案顯示，標明無登入認證功能。與原本 FaceEvent 使用不同 ID、不同通知名稱；研究活動優先級低於正式人臉活動；停止事件移除研究活動。通知無身分驗證，且鎖定/睡眠時沿用既有 UI 隱藏機制，不能作為認證訊號。

## 本輪已驗證

* Swift 6.2.1 Linux：16 項 XCTest（原有 10、新增 6）全部通過。
* FaceLab：6 項 unittest 通過；既有模型完整性檢查 1 項通過。
* Stage 4 所附 SHA256SUMS 檢查全數通過。
* 兩套 v2 ZIP 內各三個文件雜湊與新 Swift pin 一致。
* macOS 12 目標的四份修改 Swift 檔案分別通過語法解析（沒有 SDK typecheck）。
* Linux 研究工具拒絕執行原生測試，退出碼 2。

## 剩餘阻塞

1. macOS SDK 建置、原版 RecognizeMe x86_64 的 Xcode 專案相容性及編譯問題仍未驗證。原版 `project.xcproj` 採新版 Xcode 專案格式；舊版 Xcode 支援狀況待驗證。既有 `scripts/compile-recognizeme-source.sh` 只做無模型診斷編譯，不能安裝其產物。
2. T450 Monterey 的原生 16 組推論、實際延遲、實體攝影機來源診斷待執行。
3. 原版攝影機信任判定不變；T450 的攝影機可能被拒絕。讀取列舉結果不構成信任判定。
4. 原版 FacePrint `.mlmodelc` 缺失 LFS 輔助檔；原版模型的完整性不通過。候選 v2 不能代替正式認證資源。
5. 原版環形註冊 UI 沿用 Alpha 6；本版未進行原版 UI/鎖屏執行驗證。新研究 CLI 僅合成資料、不含人臉影像擷取。
6. 未完成真實人臉及活體辨識驗收、安全認證、開機登入或認證部署。

所有測試紀錄見 `reports/alpha7/`，Stage 4 原始數值報告與 fixture 一併保留。
