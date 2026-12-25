# LegacyIsland ModelPort Stage 4：離線數值驗證

研究限定。此交付沒有修改 LegacyIsland / RecognizeMe 主程式、辨識門檻或登入流程；模型權重亦未重新打包。

## 已實際驗證

- 直接以官方 protobuf 定義解析兩套 Stage 3 v2 模型檔，與 Muse 匯出 JSON 完全相同。
- CPUReference 直接解析模型運算、常數及 blob 資料，逐運算檢查 FP32、形狀及有限值。
- 兩套模型各八組合成輸入。AntiSpoof 原版與 v2 共 24 個輸出逐元素一致；FacePrint v2 對 Alpha 6 的原版 FP16 MIL 模擬器，最低餘弦 0.9999572805，最大 confidence 絕對差 0.0004961491。
- `verify_cpu.py` 另開 Python 程序重跑 16 案，退出碼 0。環境 Python 3.13.5、torch 2.10.0+cpu、numpy 2.3.5；只從 8.3.0 cp312 wheel 提取 Python protobuf 定義，未安裝該 wheel 或載入 Apple runtime。
- 兩個 AntiSpoof 圖共用同一參考執行器，無法消除共同實作誤差。FacePrint 原版為逐節點 FP16 捨入模擬，非 Apple FP16 實機運算。所有測試皆非真實人臉或攻擊測試。
- `NativeProbe.swift` 為後續 macOS 12 原生驗收工具，未經 macOS SDK 型別檢查或執行。

## Linux 重現

需要 numpy、torch、protobuf；可使用 Muse 已有的 coremltools 8.3.0，或傳入官方 wheel 以提取 protobuf Python 模組。使用真實路徑取代下列占位路徑。

```sh
# 只讀取研究模型，保留差分報告
python verify_cpu.py \
 --face /path/FacePrintArcFace-Research-v2.mlpackage \
 --anti /path/AntiSpoofLiveness-Research-v2.mlpackage \
 --anti-original /path/AntiSpoofLiveness_fp32.mlpackage \
 --face-mil /path/FacePrintArcFace.mlmodelc/model.mil \
 --face-original-weight /path/weight.bin \
 --output reproduction.json
```

若未安裝 coremltools，加入 `--proto-wheel /path/coremltools-8.3.0-cp312-none-manylinux1_x86_64.whl`。

## macOS 12 原生驗收（尚未執行）

在具有 macOS SDK 的環境使用 Xcode CLI 工具編譯：

```sh
# 研究探針不需要 root，不修改系統認證
xcrun swiftc -target x86_64-apple-macosx12.0 NativeProbe.swift -o NativeProbe
./NativeProbe /path/FacePrintArcFace-Research-v2.mlpackage /path/AntiSpoofLiveness-Research-v2.mlpackage fixtures > native-report.json
```

初步 native 門檻：逐元素 atol=5e-4、rtol=1e-3；向量餘弦 >= 0.9999。這些僅為工程驗證門檻，並非安全認證門檻。NativeProbe 會報告實際輸出誤差，不會接入登入。
合成向量是固定 NCHW float32 little-endian，輸入 SHA-256 在 fixtures/manifest.json，Linux runner 驗證雜湊。NativeProbe 僅檢查輸入尺寸，應在執行前先驗證 ZIP 的 SHA256SUMS.txt。
研究模型與原始授權必須一同保存；AntiSpoof 的原始外部 LICENSE 限制仍有效，即使 metadata license 欄為空。
