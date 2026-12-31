#!/usr/bin/env python3
"""Verify a V1–V6 IN-LIST encrypted company archive or complete multipart export on a trusted local computer.
Requires Python 3 and cryptography. Does not connect to Supabase or restore anything.
"""
import argparse
import getpass
import hashlib
import math
import struct
import json
import os
import sys
from pathlib import Path
from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.pbkdf2 import PBKDF2HMAC

MAGIC = b"INLIST-BACKUP-V1\n"
HEADER = len(MAGIC) + 28
LIMIT = 48 * 1024 * 1024 + 128
PART_MAGIC = b"INLIST-BACKUP-PART-V1\n"
PART_SIZE = 4 * 1024 * 1024
MAX_PARTS = 30
MAX_TOTAL = PART_SIZE * MAX_PARTS

def unlock(raw, password):
    if not HEADER + 16 <= len(raw) <= LIMIT or not raw.startswith(MAGIC):
        raise ValueError("Unsupported or incomplete IN-LIST archive")
    salt = raw[len(MAGIC):len(MAGIC)+16]
    iv = raw[len(MAGIC)+16:HEADER]
    key = PBKDF2HMAC(algorithm=hashes.SHA256(), length=32, salt=salt,
                      iterations=600_000).derive(password.encode("utf-8"))
    try:
        data = json.loads(AESGCM(key).decrypt(iv, raw[HEADER:], raw[:HEADER]))
    except (InvalidTag, UnicodeError, json.JSONDecodeError) as exc:
        raise ValueError("Incorrect backup passphrase or damaged archive") from exc
    return validate_manifest(data)

def validate_manifest(data):
    tables, counts = data.get("tables"), data.get("row_counts")
    if (data.get("format") != "inlist-company-backup" or data.get("version") not in (1,2,3,4,5,6)
        or not isinstance(tables, dict) or len(tables) != ({1:40,2:41,3:46,4:50,5:52,6:53}.get(data.get("version"),0))
        or not isinstance(counts, dict) or set(tables) != set(counts)
        or any(not isinstance(rows, list) or counts[k] != len(rows)
               for k, rows in tables.items())):
        raise ValueError("Incomplete archive manifest")
    company = tables.get("public.inlist_v2_organizations", [])
    if len(company) != 1 or company[0].get("id") != data.get("company_id") or company[0].get("code") != data.get("company_code"):
        raise ValueError("Invalid company manifest")
    return data

def part_header(path):
    with path.open("rb") as f:
        prefix = f.read(len(PART_MAGIC) + 4)
        if len(prefix) != len(PART_MAGIC) + 4 or not prefix.startswith(PART_MAGIC):
            raise ValueError("Unsupported backup part format")
        length = struct.unpack(">I", prefix[-4:])[0]
        if not 2 <= length <= 2048:
            raise ValueError("Invalid backup part header")
        payload = f.read(length)
        if len(payload) != length:
            raise ValueError("Incomplete backup part header")
    try:
        m = json.loads(payload)
        total, count, idx, size = (m[k] for k in ("total_bytes", "part_count", "index", "plain_bytes"))
        if (type(total) is not int or not 1 <= total <= MAX_TOTAL or
            type(count) is not int or count != math.ceil(total / PART_SIZE) or not 1 <= count <= MAX_PARTS or
            type(idx) is not int or not 1 <= idx <= count or m.get("part_size") != PART_SIZE or
            type(size) is not int or size != min(PART_SIZE, total-(idx-1)*PART_SIZE) or
            len(m["salt"]) != 32 or len(bytes.fromhex(m["salt"])) != 16 or
            len(m["iv"]) != 24 or len(bytes.fromhex(m["iv"])) != 12 or
            len(m["sha256"]) != 64 or len(bytes.fromhex(m["sha256"])) != 32 or
            path.stat().st_size != len(prefix) + length + size + 16):
            raise ValueError("Invalid backup part metadata")
        return m, prefix + payload, path
    except (KeyError, TypeError, UnicodeError, json.JSONDecodeError, ValueError) as exc:
        raise ValueError("Invalid or incomplete backup part") from exc

def unlock_parts(paths, password):
    if not 1 <= len(paths) <= MAX_PARTS:
        raise ValueError("Choose all backup parts")
    headers = [part_header(p) for p in paths]
    first = headers[0][0]
    keys = ("backup_id", "part_count", "total_bytes", "sha256", "salt", "part_size")
    if (len(paths) != first["part_count"] or len({m["index"] for m, _, _ in headers}) != len(paths) or
        len({m["iv"] for m, _, _ in headers}) != len(paths) or
        any(any(m.get(k) != first.get(k) for k in keys) for m, _, _ in headers)):
        raise ValueError("Missing, duplicate or mixed backup parts")
    key = PBKDF2HMAC(algorithm=hashes.SHA256(), length=32, salt=bytes.fromhex(first["salt"]),
                      iterations=600_000).derive(password.encode("utf-8"))
    all_bytes = bytearray(first["total_bytes"])
    try:
        for m, head, path in headers:
            with path.open("rb") as f:
                f.seek(len(head))
                ciphertext = f.read(m["plain_bytes"] + 16)
            try:
                plain = AESGCM(key).decrypt(bytes.fromhex(m["iv"]), ciphertext, head)
            except InvalidTag as exc:
                raise ValueError(f"Incorrect passphrase or damaged part {m['index']}") from exc
            offset = (m["index"] - 1) * PART_SIZE
            all_bytes[offset:offset+len(plain)] = plain
        if hashlib.sha256(all_bytes).hexdigest() != first["sha256"]:
            raise ValueError("Complete backup checksum mismatch")
        data = json.loads(all_bytes)
        if data.get("backup_id") != first.get("backup_id"):
            raise ValueError("Backup ID mismatch")
        return validate_manifest(data)
    finally:
        zeros = b"\0" * PART_SIZE
        for offset in range(0, len(all_bytes), PART_SIZE):
            all_bytes[offset:offset+PART_SIZE] = zeros[:min(PART_SIZE, len(all_bytes)-offset)]

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, nargs="+", help="Single .inlistbak, or every .inlistpart from one export")
    parser.add_argument("--output", type=Path, help="Optional NEW plaintext JSON file, only for authorized local recovery. Protect it and delete it when done.")
    args = parser.parse_args()
    password = getpass.getpass("Backup passphrase: ")
    with args.archive[0].open('rb') as probe:
        single = len(args.archive) == 1 and probe.read(len(MAGIC)) == MAGIC
    if single:
        if args.archive[0].stat().st_size > LIMIT:
            raise ValueError("Archive exceeds the V1 size limit")
        data = unlock(args.archive[0].read_bytes(), password)
    else:
        data = unlock_parts(args.archive, password)
    print(f"Verified archive: {data['company_code']} | {data['created_at']} | {sum(data['row_counts'].values())} rows")
    if args.output:
        # Never overwrite; restrict permissions on platforms that honor POSIX modes.
        fd = os.open(args.output, os.O_WRONLY|os.O_CREAT|os.O_EXCL, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, separators=(",", ":"))
        print("Local plaintext JSON written. No database was modified.")
if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(1)
