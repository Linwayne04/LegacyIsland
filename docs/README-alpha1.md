# LegacyIsland 0.1.0 Alpha 1

為 Intel 黑蘋果與舊款 Mac 設計的桌面靈動島。第一目標為 ThinkPad T450、macOS 12 Monterey。純使用者空間 Swift / SwiftUI / AppKit，無第三方依賴、無 kext、無 EFI 修改。本版本為獨立開發原型，未使用其他專案的程式碼，也未修改 RecognizeMe。

## 實作狀態

- AppKit 非啟用式懸浮面板，中央膠囊、點擊展開與收合、選單列顯示／隱藏。
- 主螢幕定位、螢幕變更重新定位、跨 Spaces 與全螢幕輔助設定（實際行為待測）。
- 活動優先級、期限、同 ID 更新、最大 32 項、事件資料驗證。
- IOKit 電量資訊與電源切換、低電量提醒。電池 API 實機待驗證。
- 人臉掃描、音樂、AI 任務介面均為標示清楚的模擬事件。
- `islandctl` 本機事件介面，可供 RecognizeMe 與其他程式日後接入。
- 睡眠／工作階段切換通知時清除活動、隱藏面板；鎖定畫面行為仍待驗證。
- 不需管理員權限，不讀登入憑證，不接觸攝影機。

尚未實作：實際音樂來源與播放控制、音量／亮度 HUD、登入時自動啟動、真正的 RecognizeMe 串接、鎖定畫面呈現、進階流體動畫與多螢幕選擇器。此 Alpha 未經 macOS 編譯與實機測試，不能視為已可安裝使用的版本。

## 建置

需要 macOS 與相容的 Swift 5.7+ / Xcode Command Line Tools。先測試，再建置 Intel 安裝包：

```sh
# 執行核心測試，並在 macOS 編譯 UI 目標。
swift test
# 產出 Intel Mach-O、最低系統版本檢查及 DMG。
bash scripts/build-macos.sh x86_64
```

輸出 `dist/x86_64/LegacyIsland-0.1.0-x86_64.dmg`。開發版僅 ad-hoc 簽名，未公證；不要關閉 Gatekeeper 或 SIP。只有在確認來源與內容後，才使用系統提供的單一 App 核准開啟方式。

### 不操作實機的建置方式

把完整原始碼（包括隱藏的 `.github` 目錄）推到你自己的新 GitHub repository，啟用 Actions，在 **LegacyIsland CI** 手動執行。工作流程將使用 `macos-15-intel` 測試及封裝，完成後下載 Artifacts。公開 repo 的標準 runner 免費；私有 repo 使用額度，超額可能收費。未取得建置結果前不要視為可用安裝包。

官方 runner 說明：https://docs.github.com/en/actions/reference/runners/github-hosted-runners

## 事件介面 v1

執行應用程式後，用內附的工具推送活動：

```sh
# 以一般使用者身分發送一項模擬的外部 AI 任務進度。
/Applications/LegacyIsland.app/Contents/Resources/islandctl emit '{"id":"demo-build","kind":"agent","title":"建置中","detail":"測試進度","progress":0.68,"ttl":20}'
```

kind 可為 face、agent、music、battery、system。progress 可省略，範圍 0~1；ttl 為秒，1~300。同一 ID 更新同一活動。外部通知並非認證通道，其他本機程序可以模仿；外部事件一律標記「外部」。不得用它代表可信任的登入結果，亦不得發送憑證、臉部特徵或敏感內容。程式不會因收到事件觸發解鎖。CLI 只確認發送，未確認 UI 已收到。

## T450 實機驗收清單（一次集中測試）

1. 執行診斷 `bash scripts/diagnose-macos.sh`，確認 Monterey、x86_64、電池與簽名。
2. 開啟 App；驗證膠囊定位、點擊展開／收合及選單列退出功能。
3. 從選單測試三種示範活動，執行上方 CLI 指令，檢查優先級與活動逾時。
4. 接上及拔掉電源；測試桌面切換、全螢幕、外接螢幕、睡眠喚醒與鎖定。
5. 驗證背景 CPU／記憶體占用，以及是否干擾原本視窗的鍵盤焦點。
6. 退出 App，刪除 `/Applications/LegacyIsland.app` 即可解除安裝。沒有常駐啟動項目或系統修改。

## 原始碼

`IslandCore` 為平台無關的事件資料與佇列；`LegacyIsland` 為 macOS UI、電池及事件接收；`islandctl` 為本機發送工具。測試可於 Linux x86_64 執行；Linux 僅驗證核心邏輯，UI 分支不會編譯。
