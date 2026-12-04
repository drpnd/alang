#!/usr/bin/env python3
"""
Convert Gemma-4-E4B safetensors model to raw binary format for alang inference.

Usage:
  # First, authenticate with HuggingFace (Gemma requires license acceptance):
  #   1. Visit https://huggingface.co/google/gemma-4-E4B and accept the license
  #   2. Get your token from https://huggingface.co/settings/tokens
  #   3. Set it as environment variable:
  export HF_TOKEN=your_token_here
  #   Or run: huggingface-cli login

  pip install safetensors transformers huggingface_hub
  python3 gemma_convert.py --model google/gemma-4-E4B --output /tmp/gemma_weights.bin

The output file contains:
  - Header: magic(8B), num_tensors(8B), 9 config values (9*8B) = 88 bytes
  - Offset table: num_tensors * 8 bytes (absolute file offsets)
  - Tensor data: raw f64 values (converted from bf16)
"""
import sys
import struct
import argparse
import os

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", default="google/gemma-4-E4B")
    parser.add_argument("--output", default="/tmp/gemma_weights.bin")
    args = parser.parse_args()

    try:
        from safetensors import safe_open
        from huggingface_hub import list_repo_files, hf_hub_download
    except ImportError:
        print("Install dependencies: pip install safetensors huggingface_hub", file=sys.stderr)
        return 1

    # Check for HF token
    hf_token = os.environ.get("HF_TOKEN") or os.environ.get("HUGGING_FACE_HUB_TOKEN")
    if not hf_token:
        print("WARNING: No HF_TOKEN set. Gemma models require authentication.", file=sys.stderr)
        print("  1. Visit https://huggingface.co/google/gemma-4-E4B to accept the license", file=sys.stderr)
        print("  2. Get your token from https://huggingface.co/settings/tokens", file=sys.stderr)
        print("  3. Run: export HF_TOKEN=your_token_here", file=sys.stderr)
        print("  Or: huggingface-cli login", file=sys.stderr)

    # List all safetensors files in the repo
    print(f"Listing files in {args.model}...", file=sys.stderr)
    try:
        all_files = list_repo_files(args.model, token=hf_token)
    except Exception as e:
        print(f"Error accessing {args.model}: {e}", file=sys.stderr)
        print("If you get a 401/403 error, you need to:", file=sys.stderr)
        print("  1. Accept the model license at https://huggingface.co/google/gemma-4-E4B", file=sys.stderr)
        print("  2. Set your HF token: export HF_TOKEN=hf_xxxxx", file=sys.stderr)
        return 1

    # Find safetensors files (may be sharded: model-00001-of-00005.safetensors)
    st_files = sorted([f for f in all_files if f.endswith(".safetensors")])
    if not st_files:
        print(f"No .safetensors files found in {args.model}", file=sys.stderr)
        print(f"Available files: {all_files[:20]}", file=sys.stderr)
        return 1

    print(f"Found {len(st_files)} safetensors file(s):", file=sys.stderr)
    for f in st_files:
        print(f"  {f}", file=sys.stderr)

    # Download and collect all tensors
    text_prefix = "language_model."
    tensors = {}  # name -> (numpy_array, shape)

    for st_file in st_files:
        print(f"\nDownloading {st_file}...", file=sys.stderr)
        try:
            local_path = hf_hub_download(args.model, st_file, token=hf_token)
        except Exception as e:
            print(f"  Error downloading {st_file}: {e}", file=sys.stderr)
            return 1

        print(f"  Loading tensors from {st_file}...", file=sys.stderr)
        with safe_open(local_path, framework="pt") as f:
            for key in f.keys():
                # Only keep text model weights (skip vision/audio components)
                if key.startswith(text_prefix):
                    short_key = key[len(text_prefix):]
                else:
                    short_key = key

                tensor = f.get_tensor(key)
                tensor = tensor.float()  # Convert bf16/f16 to f32

                if short_key in tensors:
                    print(f"  WARNING: duplicate tensor {short_key}", file=sys.stderr)
                tensors[short_key] = tensor
                print(f"  {short_key}: {tensor.shape} {tensor.dtype}", file=sys.stderr)

    print(f"\nTotal: {len(tensors)} text tensors", file=sys.stderr)

    if not tensors:
        print("ERROR: No text model tensors found!", file=sys.stderr)
        return 1

    # Try to load config.json for model dimensions
    config = {
        "hidden_size": 2560,
        "num_layers": 42,
        "num_heads": 8,
        "num_kv_heads": 2,
        "head_dim": 256,
        "vocab_size": 262144,
        "intermediate_size": 10240,
        "sliding_window": 512,
    }

    # Try to get actual config
    try:
        from huggingface_hub import hf_hub_download as dl
        config_path = dl(args.model, "config.json", token=hf_token)
        import json
        with open(config_path) as cf:
            full_config = json.load(cf)
        # Look for text_config
        tc = full_config.get("text_config", full_config)
        for k in config:
            if k in tc:
                config[k] = tc[k]
        print(f"\nConfig from config.json: {config}", file=sys.stderr)
    except Exception as e:
        print(f"\nUsing default config (couldn't load config.json: {e})", file=sys.stderr)

    # Write output file
    num_tensors = len(tensors)
    header_size = 88  # 8 (magic) + 8 (num_tensors) + 9*8 (config)
    offset_table_size = num_tensors * 8
    data_start = header_size + offset_table_size

    # Calculate offsets
    tensor_info = []  # (name, offset, num_elements)
    current_offset = data_start
    for name in sorted(tensors.keys()):
        nelem = tensors[name].numel()
        tensor_info.append((name, current_offset, nelem))
        current_offset += nelem * 8  # f64 = 8 bytes

    print(f"\nWriting to {args.output}...", file=sys.stderr)
    with open(args.output, "wb") as out:
        # Header (all 8-byte aligned fields)
        out.write(b"ALGM\x00\x00\x00\x00")  # magic (8 bytes)
        out.write(struct.pack("<q", num_tensors))    # +8
        out.write(struct.pack("<q", config["hidden_size"]))         # +16
        out.write(struct.pack("<q", config["num_layers"]))          # +24
        out.write(struct.pack("<q", config["num_heads"]))           # +32
        out.write(struct.pack("<q", config["num_kv_heads"]))        # +40
        out.write(struct.pack("<q", config["head_dim"]))            # +48
        out.write(struct.pack("<q", config["vocab_size"]))          # +56
        out.write(struct.pack("<q", config["intermediate_size"]))   # +64
        out.write(struct.pack("<q", config["sliding_window"]))      # +72

        # Offset table
        for name, offset, nelem in tensor_info:
            out.write(struct.pack("<q", offset))

        # Tensor data (f64)
        for name, offset, nelem in tensor_info:
            data = tensors[name].numpy().astype("<f8").tobytes()
            out.write(data)
            print(f"  {name}: {len(data)} bytes", file=sys.stderr)

    total_size = current_offset
    print(f"\nOutput: {args.output} ({total_size / 1e9:.1f} GB)", file=sys.stderr)
    print(f"Tensors: {num_tensors}", file=sys.stderr)
    print(f"Header: {header_size} bytes, Offset table: {offset_table_size} bytes", file=sys.stderr)

if __name__ == "__main__":
    sys.exit(main() or 0)
