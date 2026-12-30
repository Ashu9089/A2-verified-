"""Server-side only: local OpenCV models. Pilot, not a certified liveness system."""
import os, base64, hashlib
from pathlib import Path
import cv2
import numpy as np

MODELS = {
    "yunet.onnx": "8f2383e4dd3cfbb4553ea8718107fc0423210dc964f9f4280604804ed2552fa4",
    "sface.onnx": "0ba9fbfa01b5270c96627c4ef784da859931e02f04419c829e83484087c34e79",
    "anti-spoof-mn3.onnx": "c4c99af04603b62d7e44f6f4daeb33e0daeccc696008c0b1d62f6f5cebbb3262",
}
MODEL_VERSION = "yunet-2023mar/sface-2021dec/anti-spoof-mn3"
# Raw cosine similarity, not a probability or calibrated accuracy percentage.
MIN_COSINE = .93
MIN_LIVE_SCORE = .90
MAX_FRAME = 180_000
FRAME_COUNT = 5

class Rejected(ValueError):
    pass

def decode_frame(encoded):
    if not isinstance(encoded,str) or len(encoded)>4*((MAX_FRAME+2)//3):
        raise Rejected("Invalid camera frame")
    try: raw=base64.b64decode(encoded,validate=True)
    except Exception: raise Rejected("Invalid camera frame")
    if not raw.startswith(b"\xff\xd8") or len(raw)>MAX_FRAME:
        raise Rejected("JPEG camera frames required")
    # Reject large decompressed images before OpenCV allocates them.
    from PIL import Image
    from io import BytesIO
    try:
        with Image.open(BytesIO(raw)) as im:
            if im.format!="JPEG" or not 160<=im.width<=800 or not 160<=im.height<=800:
                raise Rejected("Camera frame size invalid")
            im.verify()
    except Rejected: raise
    except Exception: raise Rejected("Invalid camera frame")
    image=cv2.imdecode(np.frombuffer(raw,dtype=np.uint8),cv2.IMREAD_COLOR)
    if image is None: raise Rejected("Invalid camera frame")
    return image

def unit(vector):
    a=np.asarray(vector,dtype=np.float32).reshape(-1)
    if a.size!=128 or not np.isfinite(a).all() or np.linalg.norm(a)<1e-8: raise Rejected("Invalid face template")
    return a/np.linalg.norm(a)

def similarity(a,b):
    return float(np.clip(np.dot(unit(a),unit(b)),-1,1))

class FaceEngine:
    def __init__(self, directory):
        p=Path(directory)
        for filename,digest in MODELS.items():
            f=p/filename
            if not f.is_file() or hashlib.sha256(f.read_bytes()).hexdigest()!=digest:
                raise RuntimeError("Missing or changed face model: "+filename)
        cv2.setNumThreads(1)
        self.detector=cv2.FaceDetectorYN.create(str(p/"yunet.onnx"),"", (320,320), .90,.3,5000)
        self.recognizer=cv2.FaceRecognizerSF.create(str(p/"sface.onnx"),"")
        self.liveness=cv2.dnn.readNetFromONNX(str(p/"anti-spoof-mn3.onnx"))

    def frame(self, image):
        h,w=image.shape[:2]; self.detector.setInputSize((w,h))
        _, faces=self.detector.detect(image)
        if faces is None or len(faces)!=1: raise Rejected("One clearly visible face required")
        face=faces[0]
        x,y,bw,bh=face[:4]
        if min(bw,bh)<75 or bw/w<.18 or bh/h<.18 or x<0 or y<0 or x+bw>w or y+bh>h:
            raise Rejected("Move closer and center your face")
        x0,y0=max(0,int(x)),max(0,int(y));x1,y1=min(w,int(x+bw)),min(h,int(y+bh))
        crop=image[y0:y1,x0:x1]
        if cv2.Laplacian(cv2.cvtColor(crop,cv2.COLOR_BGR2GRAY),cv2.CV_64F).var()<25:
            raise Rejected("Face is blurry")
        rgb=cv2.cvtColor(cv2.resize(crop,(128,128)),cv2.COLOR_BGR2RGB).astype(np.float32)
        data=(rgb-np.array([151.2405,119.5950,107.8395],dtype=np.float32))/np.array([63.0105,56.4570,55.0035],dtype=np.float32)
        self.liveness.setInput(data.transpose(2,0,1)[None].astype(np.float32))
        score=np.asarray(self.liveness.forward()).reshape(-1)
        if score.size!=2 or not np.isfinite(score).all() or score[0]<MIN_LIVE_SCORE:
            raise Rejected("Live face check did not pass")
        aligned=self.recognizer.alignCrop(image,face)
        embedding=unit(self.recognizer.feature(aligned))
        # Nose horizontal position relative to eyes provides a simple pose challenge.
        # Challenge is complementary to passive liveness, not proof against virtual camera injection.
        eyes=np.array([face[4:6],face[6:8]],dtype=np.float32)
        nose=np.array(face[8:10],dtype=np.float32)
        span=abs(eyes[1,0]-eyes[0,0])
        if span<16: raise Rejected("Face angle or camera distance unsuitable")
        yaw=float((nose[0]-eyes[:,0].mean())/span)
        return embedding,yaw,float(score[0])

    def sequence(self, frames, challenge):
        if not isinstance(frames,list) or len(frames)!=FRAME_COUNT or challenge not in ("left-right","right-left"):
            raise Rejected("Follow the live challenge")
        images=[decode_frame(frame) for frame in frames]
        hashes=[hashlib.sha256(im.tobytes()).digest() for im in images]
        if len(set(hashes))!=FRAME_COUNT: raise Rejected("Repeated camera frame")
        results=[self.frame(im) for im in images]
        e,yaw,live=zip(*results)
        # Expected sequence center, turn A, center, turn B, center.
        if any(abs(yaw[i])>.18 for i in (0,2,4)):
            raise Rejected("Look straight at the camera when prompted")
        # Browser uses an unmirrored camera stream. Visual coaching is mirrored.
        first=1 if challenge=="left-right" else -1
        if first*yaw[1]<.20 or -first*yaw[3]<.20:
            raise Rejected("Head-turn challenge not completed")
        # Ensure head turns belong to one continuous face, not switched persons.
        if any(similarity(e[0],a)<.48 for a in e[1:]):
            raise Rejected("Face changed during the scan")
        # Use only the frontal embeddings; turning frames are liveness evidence.
        return unit(np.mean([e[0],e[2],e[4]],axis=0)), min(live)
