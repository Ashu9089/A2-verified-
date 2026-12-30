"""IN-LIST's isolated private model server, used by the authenticated Edge relay.

No Supabase admin key or user JWT is sent to the model server. No images are
logged or retained. The relay independently owns claim/finalize authorization.
"""
import os, base64, hmac, json, threading
from contextlib import asynccontextmanager
from uuid import UUID
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse
from model import FaceEngine, Rejected, similarity, MODEL_VERSION, MIN_COSINE, FRAME_COUNT
from secure_template import seal,unseal
MAX_BODY=1_300_000
lock=threading.Lock()
@asynccontextmanager
async def lifespan(app):
    app.state.engine=FaceEngine(os.environ["FACE_MODEL_DIR"])
    app.state.relay=os.environ["FACE_RELAY_SECRET"]
    app.state.key=base64.b64decode(os.environ["FACE_TEMPLATE_KEY"],validate=True)
    if len(app.state.key)!=32 or len(app.state.relay)<40:raise RuntimeError("Missing secure pilot configuration")
    yield
app=FastAPI(lifespan=lifespan,docs_url=None,redoc_url=None,openapi_url=None)
def reply(body,status=200):return JSONResponse(body,status_code=status,headers={"Cache-Control":"no-store"})

@app.get("/health")
def health():return {"ok":True,"pilot_only":True,"attendance_recorded":False,"model":MODEL_VERSION}

@app.post("/v1/scan")
async def scan(req:Request):
    if not hmac.compare_digest(req.headers.get("x-inlist-face-relay",""),app.state.relay):
        return reply({"error":"Unauthorized"},401)
    try:
        total=0;parts=[]
        async for part in req.stream():
            total+=len(part)
            if total>MAX_BODY:return reply({"error":"Camera payload too large"},413)
            parts.append(part)
        body=json.loads(b"".join(parts))
        if not isinstance(body,dict) or set(body)!={"org_id","member_id","operation","challenge","ciphertext","frames"}:raise ValueError()
        org=str(UUID(body["org_id"]));member=str(UUID(body["member_id"]));operation=body["operation"];challenge=body["challenge"]
        frames=body["frames"];cipher=body["ciphertext"]
        if operation not in ("enroll","verify") or challenge not in ("left-right","right-left"):raise ValueError()
        if not isinstance(frames,list) or len(frames)!=FRAME_COUNT or not all(isinstance(f,str) for f in frames):raise ValueError()
        if operation=="verify" and (not isinstance(cipher,str) or not 100<=len(cipher)<=4000):raise ValueError()
        if operation=="enroll" and cipher is not None:raise ValueError()
    except Exception:return reply({"error":"Invalid scan request"},400)
    result={"passed":False,"pilot_only":True}
    try:
        import asyncio
        def evaluate():
            with lock:return app.state.engine.sequence(frames,challenge)
        vector,_=await asyncio.to_thread(evaluate)
        if operation=="enroll":
            result={"passed":True,"pilot_only":True,"model_version":MODEL_VERSION,"ciphertext":seal(app.state.key,org,member,vector)}
        else:
            stored=unseal(app.state.key,org,member,cipher)
            result={"passed":similarity(stored,vector)>=MIN_COSINE,"pilot_only":True}
    except Rejected:pass
    except Exception:return reply({"error":"Pilot model unavailable"},503)
    finally:del frames,body,parts
    return reply(result)
