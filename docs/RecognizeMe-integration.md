# RecognizeMe 整合與移植邊界

本版為 LegacyIsland 0.2.0 Alpha 4 開發快照，含獨立人臉辨識實驗室與上游橋接程式。它不是 RecognizeMe 的完整 Monterey fork，也未實現系統解鎖。網路容器無法直接 git clone 上游，模型權重也未成功下載。

## 參考來源與採用方式

- https://github.com/RyouDYFZ/RecognizeMe ：原生環形註冊、活動狀態、明確的認證邊界；GPL-3.0。上游需要 macOS 15+、Xcode 27+，模型使用 Git LFS。未複製原始碼或模型。
- https://github.com/jonnyoo/glance ：無瀏海膠囊、辨識與活體檢測獨立。未移植其活體演算法。
- https://github.com/SukrutMannari/glance-V2 ：Intel 可用的 YuNet + SFace 技術路線。
- https://github.com/Wissem-Sahli-Engineer/FaceMacOS ：Intel Core ML 路線與 RGB 影片重放限制。
- https://github.com/opencv/opencv_zoo ：模型來源，需另行核對所選模型目錄的授權及 commit。
- https://legacy-docs.opencv.org/4.x/d0/dd4/tutorial_dnn_face.html ：FaceDetectorYN、FaceRecognizerSF.alignCrop、feature 及 cosine 比對介面。
- https://github.com/linuxkid473/maclator ：相容層思路；本版不執行指令轉譯。

OpenCV 文件的 LFW cosine 閾值 0.363 是資料集評估數值。FaceLab 採 0.65 作為未校準的實驗閾值，搭配五個註冊樣本中位數及三次連續匹配，不能推導出安全等級。重複向量檢查不足以防止影片重放。保留密碼登入，FaceLab 不提供解鎖。

## 上游實際接入方式

`Integrations/RecognizeMe/LegacyIslandBridge.swift` 是可加入上游主程式 target 的獨立 Swift 檔。事件必須由上游實際生命週期位置呼叫；下列是呼叫契約，沒有宣稱已找到或修改上游函式。

- 攝影機準備：`LegacyIslandBridge.publish(.preparing)`
- 人臉註冊：`LegacyIslandBridge.publish(.enrolling, progress: 0.4)`
- 辨識迴圈：`LegacyIslandBridge.publish(.scanning)`（建議最多每秒一次）
- 上游模型回報候選匹配：`LegacyIslandBridge.publish(.candidate)`
- 失敗／逾時／錯誤：`.rejected`、`.timeout`、`.error`
- 停止：`.stopped`，移除固定活動 ID。

橋接僅用於 UI，不能當作認證；一般本機程序能仿冒通知。LegacyIsland 在工作階段離開或睡眠時隱藏，不承諾鎖定畫面顯示。上游現有 HUD 不應刪除。保留上游 anti-spoof、憑證與鎖定策略，不能為了相容性降低要求。

## 原生 x86_64 移植下一個可重現驗收

取得並固定上游 commit，完整下載 Git LFS 與 submodule，再使用 `python3 scripts/audit-recognizeme.py /path/to/RecognizeMe` 產生 API／架構清單。在可用 Xcode 的 macOS 環境執行 `bash scripts/probe-recognizeme.sh /path/to/RecognizeMe 15.0`，再對 12.0 執行。兩個指令均不安裝軟體。依編譯結果逐步更換 SwiftUI / 登入項目 API 及 CPU 推論後端；需審查原生 ArcFace 模型的編譯格式、輸入契約、anti-spoof 模型和最低系統版本。上游 build probe 尚未執行。
