"""Encrypt 128-dimensional face templates; never store or return JPEGs."""
import base64, os
import numpy as np
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from model import unit, MODEL_VERSION
def aad(org,member):
    return ("inlist-face:"+str(org)+":"+str(member)+":"+MODEL_VERSION).encode()
def seal(key,org,member,vector):
    nonce=os.urandom(12)
    cipher=AESGCM(key).encrypt(nonce,unit(vector).astype("<f4").tobytes(),aad(org,member))
    return base64.urlsafe_b64encode(nonce+cipher).decode()
def unseal(key,org,member,value):
    b=base64.urlsafe_b64decode(value)
    return unit(np.frombuffer(AESGCM(key).decrypt(b[:12],b[12:],aad(org,member)),dtype="<f4"))
