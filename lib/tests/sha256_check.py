#!/usr/bin/env python3
"""Check lib/sha256.al against hashlib: sha256_check.py PROGRAM"""
import hashlib, subprocess, sys

data = bytes((i * 7 + i // 3) & 255 for i in range(100000))
want = [hashlib.sha256(data[:k]).hexdigest() for k in (*range(300), len(data))]
got = subprocess.run([sys.argv[1]], capture_output=True, text=True).stdout.split()
if got != want:
    bad = next((i for i, (g, w) in enumerate(zip(got, want)) if g != w), min(len(got), len(want)))
    print(f'FAIL sha256: digest {bad} is wrong ({len(got)} digests)')
    sys.exit(1)
print(f'sha256: {len(want)} digests passed')
