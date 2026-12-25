# Alpha 6 模型移植實驗（研究用途）

本目錄獨立於 RecognizeMe 認證鏈。沿用 Alpha 5 的 Swift 相容層；本輪沒有修改其攝影機信任、活體辨識閘門或密碼輸入程式。模型權重不重新散布，請使用已取得的原始檔。AdaFace 架構參考 CVLFace（Minchul Kim，MIT；授權保留於 `Upstream/RecognizeMe/Resources/Licenses/FacePrintArcFace-NOTICE.md`）。權重受非商業研究限制。

## 本地重現

以下指令均在本專案根目錄執行，三個模型放在專案外部。`source` 及 `anti` 指向各自解壓後的目錄。

```sh
# 建議使用獨立 Python 3.11 環境，避免改動系統 Python。
python3.11 -m venv .model-venv
source .model-venv/bin/activate
python -m pip install -r ModelPort/requirements-conversion.txt
# 先比對三個來源和原版模型的完整性。
python ModelPort/audit_inputs.py /path/weight.bin /path/anti /path/cvlface_adaface_ir50_webface4m.zip Upstream/RecognizeMe --report reports/input-audit.json
# 使用實際 Safetensors 與原版 Core ML blob 運算圖交叉測試。
python ModelPort/validate.py /path/source/model.safetensors Upstream/RecognizeMe/Resources/Models/FacePrintArcFace.mlmodelc/model.mil /path/weight.bin --report reports/numerics.json
# 轉換為隔離的 macOS 12 研究候選模型，目的地須為不存在的目錄。
python ModelPort/export_coreml.py /path/source/model.safetensors dist/monterey-research
```

`export_coreml.py` 以 Core ML Tools 轉換器實際重新建圖，選用 macOS 12 / FP32 / CPU。輸出為研究候選 `.mlpackage`；Darwin 會額外測四個合成輸入。這個工具尚未成功在目前環境執行轉換（無 coremltools）；依賴組合亦尚未在 macOS 驗證。它不會修改上游模型或 manifest。原版模型和候選模型都不得依據本次測試直接投入登入認證。實機需檢查跨模型特徵比對、真實人臉資料與活體辨識；原版校準表不能假定可直接沿用。

## 已確認的差異

- 原版模型 MIL `confidence` 是 norm/25 限制至 [0, 1.5]；原 Swift 註解說明不夠準確。FP32 重建保留此數值契約。
- 原版 `.mlmodelc` 另有兩個微小 `coremldata.bin` 仍為 LFS 指標（624 bytes 與 243 bytes）。使用原始權重重新轉換時不依賴它們。原版完整性檢查維持不通過。
- AntiSpoof 兩套模型的規格版本都是 9（macOS 15），沒有訓練 checkpoint，且匯出腳本引用未附上的 `scripts/export_coreml.py`。不得透過修改 spec version 數字或停用活體檢查完成移植。
- 下一步可使用 Core ML Tools 在支援的環境檢查 FP32 模型圖，逐個驗證操作可否重建為 iOS 15 / macOS 12 的 MIL；另一條路是取得原訓練 checkpoint 與完整匯出依賴。兩者都需要真實資料數值及 PAD 驗收。

來源：使用者提供的 RecognizeMe、AdaFace、AntiSpoofLiveness 原始檔案；Apple [ML Program 轉換文件](https://apple.github.io/coremltools/docs-guides/source/convert-to-ml-program.html) 與 [PyTorch 轉換文件](https://apple.github.io/coremltools/docs-guides/source/convert-pytorch-workflow.html)。
