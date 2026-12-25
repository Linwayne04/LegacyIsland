# Alpha 10（0.8.0）

預設跟隨系統主要顯示器，多活動摘要與優先級快照。詳見 [Alpha 10](docs/alpha10-island.md)。尚未執行 Apple SDK 編譯及原生 UI 驗收。

# Alpha 9（0.7.0）

新增註冊環動畫回退、外接顯示器穩定定位、純 UI 預覽及集中 Mac 建置診斷。詳見 [Alpha 9](docs/alpha9-native.md)。未執行 Apple SDK 編譯或原生認證驗收。

# Alpha 8（0.6.0）

新增傳統 PBX 編譯診斷產生器及 Monterey UI 相容回退。詳見 [Alpha 8 開發文件](docs/alpha8-build.md)。未執行 Apple SDK 編譯或原生認證驗收。

# Alpha 7（0.5.0）

新增獨立的 macOS 雙模型研究驗收工具、固定 v2 模型雜湊及獨立靈動島研究事件。詳見 [Alpha 7 開發與驗收文件](docs/alpha7-research.md)。

# LegacyIsland 0.4.0 Alpha 6 · RecognizeMe Model Port

本版延續 Alpha 5 的原生移植與靈動島橋接，新增真實 AdaFace 權重的 CPU 推論、原版 MIL 參考執行器及 Monterey 模型轉換工具。沒有產出已驗證可安裝的 macOS app 或認證模型。未附大型模型權重。詳見 [模型移植與重現](ModelPort/README.md)、[Alpha 5 上游修改](docs/alpha5-port.md) 與 `reports/alpha6-*`。舊功能與建置說明見 [Alpha 5 README](docs/README-alpha5.md)。

本版是非商業研究快照，不應投入登入認證。尚缺原生 Core ML 轉換、SDK 編譯、活體模型向下相容以及 T450 實機驗收。
