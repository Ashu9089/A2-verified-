import hashlib, os, shutil, urllib.request
from pathlib import Path
from model import MODELS
URLS={
 "yunet.onnx":"https://media.githubusercontent.com/media/opencv/opencv_zoo/main/models/face_detection_yunet/face_detection_yunet_2023mar.onnx",
 "sface.onnx":"https://media.githubusercontent.com/media/opencv/opencv_zoo/main/models/face_recognition_sface/face_recognition_sface_2021dec.onnx",
 "anti-spoof-mn3.onnx":"https://storage.openvinotoolkit.org/repositories/open_model_zoo/public/2022.1/anti-spoof-mn3/anti-spoof-mn3.onnx",
}
dest=Path(os.getenv("FACE_MODEL_DIR","/models"));dest.mkdir(parents=True,exist_ok=True)
for name,url in URLS.items():
 f=dest/name
 if f.exists() and hashlib.sha256(f.read_bytes()).hexdigest()==MODELS[name]: continue
 tmp=f.with_suffix(".tmp")
 with urllib.request.urlopen(url,timeout=90) as src,tmp.open("wb") as out: shutil.copyfileobj(src,out)
 if hashlib.sha256(tmp.read_bytes()).hexdigest()!=MODELS[name]: tmp.unlink();raise RuntimeError("Model hash mismatch: "+name)
 tmp.replace(f)
