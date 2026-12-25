# Alpha 10 Hotfix 1：首次 Monterey 編譯回報

依據 native-alpha10-report.zip：Xcode 14.2、Swift 5.7.2、macOS SDK 13.1。

修正：DisplayPlacement 與測試明確匯入 CoreGraphics；rmresearch 對舊編譯器使用 externalUnknown；診斷器新增 --core-only。保留主要顯示器策略與所有研究用途隔離。

## 重跑

在新版解壓後的 LegacyIsland 根目錄執行：

```sh
python3 scripts/collect-native-diagnostics.py reports/native-alpha10-hotfix1 --core-only
ditto -c -k --keepParent reports/native-alpha10-hotfix1 native-alpha10-hotfix1-report.zip
```

若有失敗，仍壓縮日誌。只檢查三項獨立產品，不安裝或啟動任何程式。原版 RecognizeMe 和環形預覽暫未解決新 SDK／Swift 語言依賴；未修改其安全程式或鎖檔。此版僅在 Linux 通過 Swift 27 項、診斷器 5 項及 rmresearch macOS 語法解析；尚未由 Apple SDK 編譯驗證。
