# Alpha 5：直接修改 RecognizeMe 原始碼

本版本包含使用者提供的 RecognizeMe 原始碼與本輪修改，保留原 GPL-3.0-only 及各資源授權。其他參考專案的程式碼與模型沒有併入。請勿將非商業授權模型或參考素材作商業散布。

## 已修改

* 原版 7 個 Observable 類別改用 Combine ObservableObject / Published，並轉發權限狀態；原始 UI 結構、環形註冊和可用性分支保留。
* Intel 預設 CPU-only Core ML；Monterey 用舊版多陣列索引 API，圖層時鐘以現有 Timer 回退；舊版 Form 與尺寸量測替代。新版 UI 動畫保留可用性分支。
* Monterey 登入項目明確回報手動管理，攝影機列舉用相容 API，原版攝影機信任判定不變。
* 直接於原版 agent phase 和 capture step 發出固定格式非敏感活動。通知不具備來源身分驗證，只供顯示，不能觸發認證；LegacyIsland 仍不應出現在鎖定畫面，原版島負責該畫面。
* 原版官方 Sparkle 更新暫停，防止研究分支被官方 ARM 版本覆寫；此版本不能視作日常安全產品。
* Intel 打包入口可設定 RM_BUILD_ARCH=x86_64。上游最低目標保留 15.0；12.0 只作編譯探針，未宣稱 Monterey 發行相容。

## 使用與驗證

`swift test` 驗證 LegacyIsland 純 Swift 核心。`python scripts/test-model-inventory.py` 驗證模型完整性檢查。`python scripts/model-inventory.py Upstream/RecognizeMe --target 12.0` 產生模型稽核報告。

在具備相容新版 Xcode 的 macOS 可執行 `bash scripts/compile-recognizeme-source.sh Upstream/RecognizeMe 12.0`，另跑 15.0 比較。此流程只在臨時複本移除模型資源和建置驗證階段、改 bundle ID，所有 app 產物刪除，只留下診斷文字。原始專案安全驗證保留。CI 手動觸發，若 runner 尚不提供 Xcode 27 JSON project 支援，須另用有該工具鏈的 host 或開發傳統 pbxproj 轉換。

正式編譯探針 `bash scripts/probe-recognizeme.sh Upstream/RecognizeMe 15.0` 要求原版模型 SHA-256、AntiSpoof manifest 及完整內容通過檢查。12.0 原始模型會被拒絕。診斷 `swift scripts/probe-hardware.swift [模型路徑...]` 只列舉攝影機及 CPU 模型載入，不開攝影機、不讀憑證、不驗證辨識效能。

## 真正的剩餘阻塞

1. 原版 ArcFace 為 spec 9 / iOS18 MLProgram，metadata 最低 macOS 15；三個 LFS blob 缺失。原始模型不能用改 plist 或 CPU-only 取代重新轉換。須取得原始訓練權重／轉換程式，轉換至 macOS12 支援的 MLProgram，保持 Float32 I/O 和原本 grayscale 112x112 -> 512 embedding + confidence 契約；重新做數值差分及辨識校準。不可用不同模型的舊校準直接解鎖。PAD 亦須同樣驗證，不能省略。
2. 原版只信任 Apple 平台 CMIO plug-in 的指定攝影機，可能拒絕 T450。先進行無認證的實體 UVC 診斷，再以獨立威脅模型和負向測試評估硬體信任策略。此版沒有放寬原版判定。
3. 未執行 macOS SDK typecheck、原生 Core ML 推論、鎖定畫面或安裝測試。Swift 語法解析只驗證語法。Monterey 仍可能遇到其他 API、Sparkle、Keychain、SkyLight、編譯器及 UI 問題。不得安裝此研究快照作日常登入驗證。
4. Glance 的 ArcFace 使用 RGB image input_image / embedding；FaceMacOS 使用 Vision wrapper 的 FaceEmbedding。不可直接替換 RecognizeMe 的模型。NotchFlow 以 ObservableObject 作為舊版介面思路，DynamicNotchKit 上傳版最低 macOS 13；Maclator 的隔離/原生橋接策略用作架構參考。其他參考專案未引入程式碼。
