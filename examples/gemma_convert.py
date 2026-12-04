#!/usr/bin/env python3
"""
Convert Gemma-4 safetensors model to raw binary format for alang inference.

Storage: uses bf16 (2 bytes/value) instead of f64, so output is same size as
the original bf16 model (no conversion) (not 4x). Tensors are streamed one at a time
to avoid holding the entire model in memory.

Usage:
  export HF_TOKEN=your_token_here
  pip install safetensors huggingface_hub
  python3 gemma_convert.py --model google/gemma-4-E2B --output /tmp/gemma_weights.bin

Output file format:
  - Header: magic(8B), num_tensors(8B), 9 config values (9*8B) = 88 bytes
  - Offset table: num_tensors * 8 bytes
  - Tensor data: raw bf16 values
"""
import sys
import struct
import argparse
import os
import numpy as np
import torch

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", default="google/gemma-4-E2B")
    parser.add_argument("--output", default="/tmp/gemma_weights.bin")
    args = parser.parse_args()

    try:
        from safetensors import safe_open
        from huggingface_hub import list_repo_files, hf_hub_download
    except ImportError:
        print("Install: pip install safetensors huggingface_hub", file=sys.stderr)
        return 1

    hf_token = os.environ.get("HF_TOKEN") or os.environ.get("HUGGING_FACE_HUB_TOKEN")
    if not hf_token:
        print("WARNING: No HF_TOKEN. See instructions below.", file=sys.stderr)
        print("  1. Accept license at https://huggingface.co/google/gemma-4-E2B", file=sys.stderr)
        print("  2. Get token from https://huggingface.co/settings/tokens", file=sys.stderr)
        print("  3. export HF_TOKEN=your_token", file=sys.stderr)

    # List safetensors files
    print(f"Listing files in {args.model}...", file=sys.stderr)
    try:
        all_files = list_repo_files(args.model, token=hf_token)
    except Exception as e:
        print(f"Error: {e}", file=sys.stderr)
        return 1

    st_files = sorted([f for f in all_files if f.endswith(".safetensors")])
    if not st_files:
        print(f"No .safetensors files found. Available: {all_files[:20]}", file=sys.stderr)
        return 1

    print(f"Found {len(st_files)} safetensors file(s):", file=sys.stderr)
    for f in st_files:
        print(f"  {f}", file=sys.stderr)

    # ---- Pass 1: collect tensor names and sizes (without loading data) ----
    text_prefix = "language_model."
    tensor_list = []  # [(short_name, num_elements), ...]
    seen = set()

    for st_file in st_files:
        local_path = hf_hub_download(args.model, st_file, token=hf_token)
        with safe_open(local_path, framework="pt") as f:
            for key in f.keys():
                short_key = key[len(text_prefix):] if key.startswith(text_prefix) else key
                if short_key not in seen:
                    seen.add(short_key)
                    # Get shape without loading the full tensor
                    tensor_meta = f.get_slice(key)
                    nelem = 1
                    for d in tensor_meta.get_shape():
                        nelem *= d
                    tensor_list.append((short_key, nelem, st_file, key))
                    print(f"  {short_key}: {tensor_meta.get_shape()} ({nelem} elements)", file=sys.stderr)

    num_tensors = len(tensor_list)
    print(f"\nTotal: {num_tensors} tensors", file=sys.stderr)

    # Load config
    config = {
        "hidden_size": 2560, "num_layers": 42, "num_heads": 8,
        "num_kv_heads": 2, "head_dim": 256, "vocab_size": 262144,
        "intermediate_size": 10240, "sliding_window": 512,
    }
    try:
        config_path = hf_hub_download(args.model, "config.json", token=hf_token)
        import json
        with open(config_path) as cf:
            full_config = json.load(cf)
        tc = full_config.get("text_config", full_config)
        for k in config:
            if k in tc:
                config[k] = tc[k]
        print(f"Config: {config}", file=sys.stderr)
    except Exception as e:
        print(f"Using default config ({e})", file=sys.stderr)

    # ---- Calculate offsets ----
    header_size = 88
    offset_table_size = num_tensors * 8
    data_start = header_size + offset_table_size

    offsets = []
    current = data_start
    for name, nelem, _, _ in tensor_list:
        offsets.append(current)
        current += nelem * 2  # bf16 = 2 bytes

    total_size = current
    print(f"\nOutput size: {total_size / 1e9:.1f} GB (f32)", file=sys.stderr)

    # ---- Pass 2: write file, streaming one tensor at a time ----
    # Group tensors by source file for efficient reading
    by_file = {}
    for i, (name, nelem, st_file, orig_key) in enumerate(tensor_list):
        if st_file not in by_file:
            by_file[st_file] = []
        by_file[st_file].append((i, name, nelem, orig_key))

    # Pre-allocate the output file
    print(f"\nWriting {args.output}...", file=sys.stderr)
    with open(args.output, "wb") as out:
        # Write header
        out.write(b"ALGM\x00\x00\x00\x00")
        out.write(struct.pack("<q", num_tensors))
        out.write(struct.pack("<q", config["hidden_size"]))
        out.write(struct.pack("<q", config["num_layers"]))
        out.write(struct.pack("<q", config["num_heads"]))
        out.write(struct.pack("<q", config["num_kv_heads"]))
        out.write(struct.pack("<q", config["head_dim"]))
        out.write(struct.pack("<q", config["vocab_size"]))
        out.write(struct.pack("<q", config["intermediate_size"]))
        out.write(struct.pack("<q", config["sliding_window"]))

        # Write offset table
        for off in offsets:
            out.write(struct.pack("<q", off))

        # Seek to data start
        out.seek(data_start)

        # Stream each file's tensors
        written = 0
        for st_file in st_files:
            entries = by_file.get(st_file, [])
            if not entries:
                continue

            local_path = hf_hub_download(args.model, st_file, token=hf_token)
            print(f"  Processing {st_file} ({len(entries)} tensors)...", file=sys.stderr)

            with safe_open(local_path, framework="pt") as f:
                for idx, name, nelem, orig_key in entries:
                    # Load one tensor, convert to f32, write
                    tensor = f.get_tensor(orig_key)
                    data = tensor.to(torch.bfloat16).contiguous().view(torch.int16).numpy().tobytes()  # raw bf16 bytes
                    out.seek(offsets[idx])
                    out.write(data)
                    written += 1
                    if written % 10 == 0:
                        print(f"    [{written}/{num_tensors}] {name}: {len(data)} bytes", file=sys.stderr)

    print(f"\nDone! {written} tensors written.", file=sys.stderr)
    print(f"File: {args.output} ({total_size / 1e9:.1f} GB)", file=sys.stderr)

if __name__ == "__main__":
    sys.exit(main() or 0)
