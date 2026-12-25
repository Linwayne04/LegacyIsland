"""以本機攝影機執行人臉註冊與候選匹配，Q 離開。無自動解鎖。"""
import argparse
import json
from pathlib import Path
import subprocess
import time
import cv2
from engine import FaceEngine, SessionMatcher

DEFAULT_CTL = Path('/Applications/LegacyIsland.app/Contents/Resources/islandctl')

def emit(ctl, phase, progress=None):
    # 傳送固定狀態，絕不傳送影像、特徵、分數、帳號或密碼。
    event = {"version": 1, "phase": phase}
    if progress is not None: event["progress"] = progress
    if ctl.is_file():
        try:
            subprocess.run([str(ctl), 'face', json.dumps(event)], timeout=1, check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except (OSError, subprocess.TimeoutExpired): pass

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--models', type=Path, required=True)
    parser.add_argument('--camera', type=int, default=0)
    parser.add_argument('--ctl', type=Path, default=DEFAULT_CTL)
    args = parser.parse_args()
    cap = None; matcher = SessionMatcher(); last_emit = 0.0; last_sample = 0.0
    # 只在前景由使用者明確啟動；每次最長 90 秒。
    deadline = time.monotonic() + 90
    state = 'preparing'; emit(args.ctl, state)
    try:
        engine = FaceEngine(args.models / 'face_detection_yunet_2023mar.onnx', args.models / 'face_recognition_sface_2021dec.onnx')
        cap = cv2.VideoCapture(args.camera)
        if not cap.isOpened(): raise RuntimeError('Camera unavailable')
        cap.set(cv2.CAP_PROP_FRAME_WIDTH, 640); cap.set(cv2.CAP_PROP_FRAME_HEIGHT, 480)
        while time.monotonic() < deadline:
            ok, frame = cap.read()
            if not ok: raise RuntimeError('Camera frame unavailable')
            # 限制每幀的最大尺寸，降低老款 Intel CPU 負荷。
            h,w = frame.shape[:2]
            if max(h,w)>640: frame=cv2.resize(frame, (int(w*640/max(h,w)),int(h*640/max(h,w))))
            now = time.monotonic(); vector, face = engine.extract(frame)
            enrolling = len(matcher.samples) < 5
            state = 'enrolling' if enrolling else 'scanning'
            # 人臉樣本需每次手動按空白鍵；不在背後自動註冊其他人。
            cv2.putText(frame, f'Face Lab | {state} | {len(matcher.samples)}/5', (12,28), cv2.FONT_HERSHEY_SIMPLEX, .65, (255,255,255), 2)
            cv2.putText(frame, 'SPACE: sample  | Q: stop' if enrolling else 'Testing only - no unlock | Q: stop', (12,54), cv2.FONT_HERSHEY_SIMPLEX, .48, (255,255,255), 1)
            h,w=frame.shape[:2]; center=(w//2,h//2)
            # 參考 RecognizeMe 環形進度，獨立實作；預覽不寫入磁碟。
            radius=max(20,min(h,w)//3)
            cv2.circle(frame, center, radius, (100,100,100), 2)
            cv2.ellipse(frame, center, (radius,radius), -90, 0, 360*len(matcher.samples)/5, (255,210,90), 5)
            if face is not None:
                x,y,bw,bh=map(int,face[:4]); cv2.rectangle(frame,(x,y),(x+bw,y+bh),(90,220,160),1)
            cv2.imshow('LegacyIsland Face Lab',frame)
            key=cv2.waitKey(30)&0xff
            if key in (ord('q'),27): break
            if enrolling and key==32 and vector is not None and now-last_sample>=0.7:
                matcher.enroll(vector); last_sample=now
            elif not enrolling and matcher.observe(vector):
                state='candidate'; emit(args.ctl,state); print('Candidate match (not authentication).'); return 0
            if now-last_emit>=1:
                emit(args.ctl,state,len(matcher.samples)/5 if enrolling else None); last_emit=now
        else:
            state='timeout'; emit(args.ctl,state); return 3
        return 0
    except (RuntimeError, ValueError, cv2.error) as error:
        state='error'; print(f'Face Lab error: {error}'); emit(args.ctl,state); return 2
    finally:
        if cap is not None: cap.release()
        cv2.destroyAllWindows(); matcher.clear()
        # 最終清理；候選結果不作持續認證狀態保存。
        if state not in ('candidate','timeout','error'): emit(args.ctl,'stopped')

if __name__=='__main__': raise SystemExit(main())
