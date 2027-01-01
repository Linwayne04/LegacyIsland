# LegacyIsland

專為 **macOS Monterey 12+**（涵蓋無原生瀏海的 Intel Mac 與具備原生瀏海的 Apple Silicon Mac）打造的純使用者空間原生靈動島工具。**不需關閉 SIP、不修補系統檔、不注入任何系統程序**，所有互動與動畫皆於獨立固定透明畫布中以 60fps 液態彈簧流暢呈現。

## 核心功能一覽（Mac 原生體驗）

### 外觀、動效與選單列整合
- **最頂居中嵌入**：高於選單列一層（`statusWindow + 1`），支援自訂閒置寬度（84–140 pt）、點擊外部自動收合與選用滑鼠懸停預覽（Hover-to-Peek）。
- **左側選單自動避讓 + 右側圖示收合**：透過輔助使用偵測前景 App 左側選單寬度自動縮窄／讓位；右側支援折疊與延遲自動重收合。
- **60fps 液態彈簧動效**：借鏡原生 ControlCenter LiveActivity 模糊縮放與彈簧過衝，無視窗調整大小卡頓、無圓角裁切。

### 媒體、音訊與即時活動
- **音樂即時動態**：專輯封面提取主色律動波形、互動式進度條拖曳跳轉、上／下一首與播放暫停；與計時器並存時自動切換為雙氣泡分離膠囊。
- **CoreAudio 音訊中心（`⌃⌥A`）**：一鍵切換所有輸出裝置（內建揚聲器、AirPods／藍牙、USB、HDMI、AirPlay）、即時音量滑桿與輸出靜音，外加一鍵**麥克風靜音切換（`⌃⌥M`）**。
- **倒數計時器與番茄鐘（`⌃⌥T`）**：內建 `3 / 5 / 15 / 25 分` 一鍵啟動、`+1 分` 延長、暫停／恢復與 macOS 原生鈴聲選擇試聽。
- **瀏覽器下載監控（`~/Downloads`）**：整合官方 `NSProgress` 檔案訂閱、`xattr` 進度與 Safari `.download/Info.plist`，完整呈現進度環、即時暫停橘環與完成綠勾（支援 Safari 自動解壓、同名重複改名、Chrome `Unconfirmed` 與超快下載），點一下展開檔案操作。
- **截圖即時預覽（`⇧⌘3` / `⇧⌘4`）**：偵測新原生截圖並於靈動島彈出縮圖，支援直接拖曳分享、一鍵複製圖片、AirDrop、加入托盤或移至垃圾桶。

### 生產力與系統監控
- **桌面微儀表板**：展開閒置膠囊即時顯示 **CPU、RAM、磁碟可用空間、即時上下行網速、電量**，以及快速計時與五大工具入口。
- **檔案暫存托盤（`⌃⌥S`）**：拖曳檔案至膠囊暫存、二次拖出至其他 App，或一鍵透過 **AirDrop** 分享。
- **剪貼簿歷史（`⌃⌥C`）**：自動過濾密碼管理器機敏項目（`ConcealedType`／`TransientType`），支援釘選置頂與單筆移除。
- **快速便條與內建計算機（`⌃⌥N`）**：深色透明原生編輯器自動儲存至本機，最後一行輸入算式或單位換算（如 `(1440 - 176) / 2`、`250 * 15%`、`100 c to f`、`2.5 gb to mb`）即自動出現綠色結果膠囊一鍵複製。
- **行事曆會議倒數（EventKit）**：主動授權後於會議前 15 分鐘自動倒數，自動擷取 Zoom／Google Meet／Teams／Webex／FaceTime 連結一鍵加入。
- **防休眠（`⌃⌥K`）**：使用官方 IOKit `IOPMAssertionCreateWithName`，支援持續／30 分／1 小時倒數。
- **原生系統 HUD**：音量／靜音、藍牙耳機電量（含 AirPods 左／右耳與充電盒）、螢幕亮度、電源插拔與 20%/10% 低電量、磁碟空間不足、外接磁碟／DMG 掛載退出、Wi-Fi、螢幕鏡像與個人熱點、專注模式（Monterey 三通道）、輸入法切換、Caps Lock、解鎖確認、以及攝影機／麥克風／原生螢幕錄製隱私指示燈。

## 全域快捷鍵

| 快捷鍵 | 功能 |
|---|---|
| `⌃⌥I` | 展開／收合靈動島 |
| `⌃⌥S` | 檔案暫存托盤 |
| `⌃⌥T` | 啟動 25 分鐘番茄鐘（或暫停／繼續計時） |
| `⌃⌥C` | 剪貼簿歷史 |
| `⌃⌥A` | 音訊輸出裝置與音量切換 |
| `⌃⌥M` | 麥克風一鍵靜音／解除靜音 |
| `⌃⌥N` | 快速便條與內建算式計算機 |
| `⌃⌥K` | 切換防休眠模式（Keep Awake） |

## 指令列工具（`islandctl`）

```bash
islandctl toggle
islandctl shelf
islandctl clipboard
islandctl audio
islandctl mic-mute
islandctl note
islandctl keep-awake
islandctl calc '(1440 - 176) / 2'
islandctl timer start 25m 番茄鐘
islandctl timer pause
islandctl timer cancel
```

## 建置與測試

```bash
# 執行核心單元測試（macOS / Linux 皆可）
swift test

# 建置 macOS 12+ 正式 .app 與 .dmg（x86_64 或 arm64）
bash scripts/build-macos.sh x86_64
```
