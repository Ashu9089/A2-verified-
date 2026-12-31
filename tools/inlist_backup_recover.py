#!/usr/bin/env python3
"""Verify or recover a V1/V2/V3/V4/V5 IN-LIST encrypted company archive on a trusted local computer.
Requires Python 3 and cryptography. Does not connect to Supabase or restore anything.
"""
import argparse
import getpass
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

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--output", type=Path, help="Optional NEW plaintext JSON file, only for authorized local recovery. Protect it and delete it when done.")
    args = parser.parse_args()
    if args.archive.stat().st_size > LIMIT:
        raise ValueError("Archive exceeds the V1 size limit")
    data = unlock(args.archive.read_bytes(), getpass.getpass("Backup passphrase: "))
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
