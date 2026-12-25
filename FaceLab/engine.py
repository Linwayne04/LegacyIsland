"""獨立 CPU 辨識實驗室：YuNet 對齊、SFace 特徵、記憶體內多樣本比對。
不執行系統認證、不存照片、不儲存登入密碼；模型權重由使用者另行提供。
"""
from pathlib import Path
import numpy as np
import cv2

class FaceEngine:
    def __init__(self, detector: Path, recognizer: Path):
        # 拒絕缺檔或 Git LFS 指標；僅用 OpenCV CPU 後端。
        for path in (detector, recognizer):
            if not path.is_file() or path.stat().st_size < 10000:
                raise ValueError(f"模型缺失或未完整下載: {path.name}")
        self.detector = cv2.FaceDetectorYN.create(str(detector), "", (320, 320), 0.9, 0.3, 5000, cv2.dnn.DNN_BACKEND_OPENCV, cv2.dnn.DNN_TARGET_CPU)
        self.recognizer = cv2.FaceRecognizerSF.create(str(recognizer), "", cv2.dnn.DNN_BACKEND_OPENCV, cv2.dnn.DNN_TARGET_CPU)

    def extract(self, frame):
        # 只接受單一且尺寸足夠的人臉，避免從背景其他人擷取特徵。
        height, width = frame.shape[:2]
        self.detector.setInputSize((width, height))
        _, faces = self.detector.detect(frame)
        if faces is None or len(faces) != 1:
            return None, None
        face = faces[0]
        if min(face[2:4]) < 80:
            return None, None
        crop = self.recognizer.alignCrop(frame, face)
        feature = normalize(self.recognizer.feature(crop))
        return feature, face

def normalize(vector):
    # 特徵必須是有限、非零的 128 維 SFace 向量。
    v = np.asarray(vector, dtype=np.float32).reshape(-1)
    if v.size != 128 or not np.isfinite(v).all():
        raise ValueError("invalid embedding")
    norm = np.linalg.norm(v.astype(np.float64))
    if not np.isfinite(norm) or norm < 1e-8:
        raise ValueError("zero embedding")
    return (v / norm).astype(np.float32)

class SessionMatcher:
    """單次會話的研究用比對；閾值僅是實驗設定，未完成 FAR/FRR 校準。"""
    def __init__(self, threshold=0.65):
        if not 0 < threshold <= 1:
            raise ValueError("invalid threshold")
        self.threshold = threshold
        self.samples = []
        self.streak = 0
        self.last = None
    def enroll(self, vector):
        if len(self.samples) >= 5:
            return False
        v = normalize(vector)
        # 避免完全不同的人混入同一組樣本；不等同身分驗證。
        if self.samples and float(v @ self.samples[0]) < self.threshold:
            return False
        self.samples.append(v)
        return True
    def observe(self, vector):
        if len(self.samples) != 5 or vector is None:
            self.streak = 0; self.last = None
            return False
        v = normalize(vector)
        score = float(np.median([v @ x for x in self.samples]))
        # 靜態重複向量不累計；只是一項基本品質檢查，不能防止影片重放。
        if self.last is not None and np.linalg.norm(v - self.last) < 1e-6:
            self.streak = 0
            return False
        self.last = v
        self.streak = self.streak + 1 if score >= self.threshold else 0
        return self.streak >= 3
    def clear(self):
        for vector in self.samples: vector.fill(0)
        self.samples.clear(); self.streak = 0; self.last = None
