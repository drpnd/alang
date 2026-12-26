#!/usr/bin/env python3
"""The tokenizer of the Gemma 4 MLX example.

Hugging Face's `tokenizers` on the model's tokenizer.json, the same ids
as transformers gives.  The MLX bridge (mlx_bridge.cpp) runs this file as
a program:

    python3 tokenizer_helper.py TOKENIZER_JSON

and talks to it over its standard input and output.  The helper first
writes b"gtok", then answers each request:

    request:  op (1 byte), length (4 bytes, little-endian), payload
    'e'  payload: UTF-8 text         reply: count n (4 bytes), n ids (4 bytes each)
    'd'  payload: ids (4 bytes each)  reply: count n (4 bytes), n bytes of UTF-8 text

Special tokens written in a text ("<bos>", "<|turn>") become their ids,
as they do when transformers tokenizes a chat template's text.
"""
import struct
import sys

from tokenizers import Tokenizer as _HFTokenizer


class Tokenizer:
    def __init__(self, path):
        self.tok = _HFTokenizer.from_file(path)

    def encode(self, text):
        return self.tok.encode(text, add_special_tokens=False).ids

    def decode(self, ids):
        return self.tok.decode(list(ids), skip_special_tokens=False)


def _read(f, n):
    data = b""
    while len(data) < n:
        part = f.read(n - len(data))
        if not part:
            return None
        data += part
    return data


def serve(path):
    tok = Tokenizer(path)
    inp, out = sys.stdin.buffer, sys.stdout.buffer
    out.write(b"gtok")
    out.flush()
    while True:
        head = _read(inp, 5)
        if head is None:
            return
        op, n = head[:1], struct.unpack("<I", head[1:])[0]
        payload = _read(inp, n) if n else b""
        if payload is None:
            return
        if op == b"e":
            ids = tok.encode(payload.decode("utf-8", errors="replace"))
            out.write(struct.pack("<I", len(ids)) + struct.pack(f"<{len(ids)}i", *ids))
        elif op == b"d":
            ids = struct.unpack(f"<{n // 4}i", payload)
            text = tok.decode(ids).encode("utf-8")
            out.write(struct.pack("<I", len(text)) + text)
        else:
            out.write(struct.pack("<I", 0))
        out.flush()


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: tokenizer_helper.py TOKENIZER_JSON")
    serve(sys.argv[1])
