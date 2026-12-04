#!/usr/bin/env python3
"""
Convert Gemma-4-E4B safetensors model to raw binary format for alang inference.

Usage:
  pip install safetensors transformers
  python3 gemma_convert.py --model google/gemma-4-E4B --output /tmp/gemma_weights.bin

The output file contains:
  - Header: magic (4B), num_tensors (4B), config values (8×8B)
  - Tensor table: for each tensor: name_len (4B), name (name_len B), offset (8B), size (8B)
  - Tensor data: raw f32 values (converted from bf16)

alang reads this file using sys_read and processes the tensors.
"""
import sys
import struct
import argparse

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", default="google/gemma-4-E4B")
    parser.add_argument("--output", default="/tmp/gemma_weights.bin")
    args = parser.parse_args()

    try:
        from safetensors import safe_open
    except ImportError:
        print("pip install safetensors", file=sys.stderr)
        return 1

    # Model config (from config.json text_config)
    config = {
        "hidden_size": 2560,
        "num_layers": 42,
        "num_heads": 8,
        "num_kv_heads": 2,
        "head_dim": 256,
        "vocab_size": 262144,
        "intermediate_size": 10240,
        "sliding_window": 512,
        "rms_norm_eps": 1e-6,
        "final_logit_softcapping": 30.0,
        "bos_token_id": 2,
        "eos_token_id": 1,
        "tie_word_embeddings": True,
    }

    # Collect text-model tensors only (skip vision/audio)
    text_prefix = "language_model."
    tensors = {}

    print(f"Loading {args.model}...", file=sys.stderr)
    with safe_open(f"hf://{args.model}/model.safetensors", framework="pt") as f:
        for key in f.keys():
            # Only keep text model weights
            if key.startswith(text_prefix):
                short_key = key[len(text_prefix):]
                tensor = f.get_tensor(key)
                # Convert bf16/f16 to f32
                tensor = tensor.float()
                tensors[short_key] = tensor
                print(f"  {short_key}: {tensor.shape} {tensor.dtype}", file=sys.stderr)

    print(f"Found {len(tensors)} text tensors", file=sys.stderr)

    # Write header
    with open(args.output, "wb") as out:
        # Magic: "ALGM" (4 bytes)
        out.write(b"ALGM")
        # Num tensors (4 bytes)
        out.write(struct.pack("<I", len(tensors)))
        # Config values (8 × 8 bytes)
        for key in ["hidden_size", "num_layers", "num_heads", "num_kv_heads",
                     "head_dim", "vocab_size", "intermediate_size", "sliding_window"]:
            out.write(struct.pack("<q", config[key]))
        # More config (4 × 8 bytes as double)
        for key in ["rms_norm_eps", "final_logit_softcapping", "bos_token_id", "eos_token_id"]:
            out.write(struct.pack("<d", config[key]))

        # Tensor table
        data_offset = 4 + 4 + 8*8 + 4*8  # header size
        # Calculate tensor table size
        table_size = 0
        for name in tensors:
            table_size += 4 + len(name) + 8 + 8  # name_len + name + offset + num_elements
        data_start = data_offset + table_size

        current_offset = data_start
        tensor_info = []
        for name, tensor in tensors.items():
            num_elements = tensor.numel()
            tensor_info.append((name, current_offset, num_elements))
            current_offset += num_elements * 4  # f32 = 4 bytes

        # Write tensor table
        for name, offset, num_el in tensor_info:
            name_bytes = name.encode("utf-8")
            out.write(struct.pack("<I", len(name_bytes)))
            out.write(name_bytes)
            out.write(struct.pack("<q", offset))
            out.write(struct.pack("<q", num_el))

        # Write tensor data
        for name, tensor in tensors.items():
            data = tensor.numpy().astype("<f4").tobytes()
            out.write(data)
            print(f"  Written {name}: {len(data)} bytes", file=sys.stderr)

    total_size = current_offset
    print(f"\nOutput: {args.output} ({total_size / 1e9:.1f} GB)", file=sys.stderr)
    print(f"Tensors: {len(tensors)}", file=sys.stderr)

if __name__ == "__main__":
    sys.exit(main() or 0)
