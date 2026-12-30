import os,unittest
import numpy as np
from model import FaceEngine, Rejected, similarity, MIN_COSINE
from secure_template import seal,unseal
class PilotModelTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls): cls.engine=FaceEngine(os.environ["FACE_MODEL_DIR"])
    def test_no_face(self):
        with self.assertRaises(Rejected):self.engine.frame(np.zeros((320,320,3),np.uint8))
    def test_threshold_is_raw_cosine(self):
        a=np.eye(128,dtype=np.float32)[0];b=np.eye(128,dtype=np.float32)[1]
        self.assertGreaterEqual(similarity(a,a),MIN_COSINE);self.assertLess(similarity(a,b),MIN_COSINE)
    def test_template_tenant_binding(self):
        key=os.urandom(32);a=np.eye(128,dtype=np.float32)[0];sealed=seal(key,'org','member',a)
        self.assertGreater(similarity(unseal(key,'org','member',sealed),a),.999)
        with self.assertRaises(Exception):unseal(key,'other','member',sealed)
    def test_repeat_frames(self):
        import cv2,base64
        ok,jpg=cv2.imencode('.jpg',np.zeros((320,320,3),np.uint8));self.assertTrue(ok)
        with self.assertRaisesRegex(Rejected,'Repeated'):
            self.engine.sequence([base64.b64encode(jpg).decode()]*5,'left-right')
if __name__=="__main__":unittest.main()
