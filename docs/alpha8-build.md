# Alpha 8 (0.6.0) 傳統 Xcode 診斷專案與 Monterey UI 相容性

## 完成範圍

保留上游 `project.xcproj`。`scripts/generate-legacy-project.py` 僅允許在 `prepare-source-probe.py` 建立的編譯診斷副本執行，將新版 JSON project 展開成 objectVersion 56 的傳統 OpenStep PBX project，保留 app、prefPane、共享 Swift 檔案、原 target ID、Debug/Release、Actor Isolation、原有資源及 Sparkle 的既有固定 revision。診斷副本省略模型與原始模型驗證 phase、Icon Composer 資源，改用原本的 AppIcon 資產目錄；entitlements 仍在原位置且原設定不變。此副本僅供編譯診斷，使用不同 bundle ID，不簽名、不安裝、不執行，臨時產物由腳本刪除。正式原版專案、模型驗證與認證 pipeline 不變。PBX 語法通過 plutil 不代表 Xcode 一定接受。

修正非認證 UI 的可用性：

* `ViewThatFits` 在 macOS 13+ 保留，Monterey 回退為原內容 ScrollView。
* 5 處 `NSHostingView` / `NSHostingController.sizingOptions` 加入 macOS 13 可用性檢查，舊系統維持原 AppKit 尺寸配置，實際布局待確認。
* `LocalizedStringResource` 在新版保留，舊系統使用 Bundle 語言協商及字串表，語言、格式參數、prefPane bundle 路徑需實機驗證。
* 教學動畫的 `Duration` 改以秒數傳遞，`RMUISleep` 只供教學動畫使用，Monterey 使用可取消的 nanoseconds sleep，較新系統保留 Duration sleep。沒有替換認證及鎖定計時。

## 主機與部署目標分開

原始碼大量使用 Swift 6.2 的 `nonisolated` 型別宣告及 MainActor 預設隔離，並有 macOS 26 的 Liquid Glass API；因此診斷首選 Xcode 26.x 及其 Swift 6.2+ / macOS 26 SDK，不要求 T450 本身運行 Xcode 26。Apple Xcode 26 的主機要求為 macOS 15.6+，Apple 支援表列 macOS 11–26 部署目標（https://developer.apple.com/xcode/system-requirements/、https://developer.apple.com/documentation/xcode-release-notes/xcode-26-release-notes）。這不代表實際 Xcode Runner 已驗證。必須另驗證 x86_64 SDK、Sparkle 2.10.1 binary deployment target、link、availability。沒有使用 Xcode 14 來強行改寫 actor isolation 或 Liquid Glass。

## 執行（需 Mac 主機，尚未執行）

```bash
# 先選擇 Xcode 26.x，或具備等效 SDK 與 Swift 編譯器的較新版本。
xcodebuild -version
xcodebuild -showsdks
xcrun swiftc --version
# 依序收集兩個 target 的診斷日誌；不保留可執行產物。
bash scripts/compile-recognizeme-source.sh Upstream/RecognizeMe 12.0 pbx
bash scripts/compile-recognizeme-source.sh Upstream/RecognizeMe 15.0 pbx
# 若具備新版 project.xcproj 支援，可另做上游格式對照。
bash scripts/compile-recognizeme-source.sh Upstream/RecognizeMe 15.0 xcproj
```

手動 GitHub Actions 的 `recognizeme-probe.yml` 已指向傳統 PBX 預設路線，回傳 project list、工具版本、target membership、編譯日誌；未觸發雲端工作。Runner 標籤沿用 Alpha 7，實際可用性待確認。Linux 可執行 `python3 scripts/test-legacy-project.py` 與 `swift test`。

## 驗收結果與阻塞

* 傳統 PBX 格式檢查、4 項 generator tests、16 項 Swift 核心測試、6 項 FaceLab 測試、1 項 model inventory 測試，以及 RMUISleep 9 項檢查通過；macOS 12 availability 分支未在 Linux 執行。
* 78 個 app/shared/prefPane Swift 原始檔逐一進行 macOS 12 target 語法解析，沒有 SDK typecheck。`reports/alpha8/` 包含結果與生成專案範例（文字檔，不是可直接安裝的 Xcode 專案）。
* `reports/alpha8/remaining-sleep-sites.txt` 列出未改的 `Task.sleep(for:)` 呼叫（也包含 RMUISleep 的新版分支）。安全相關時鐘、逾時與取消語意必須另行驗證，不能全域替換。也可能有其他尚未定位的新版 API。
* T450 的 Core ML v2 原生驗收、實體攝影機安全診斷、原版註冊 UI 及認證安全驗證仍未完成；不准使用研究模型進行登入。此輪不修改模型、EFI、系統設定、不啟動攝影機。
