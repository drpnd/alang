#!/usr/bin/env python3
"""
Generate a mock Gemma weight file with small dimensions for testing.
Uses bf16 (bfloat16) format.

Usage:
  python3 gemma_mock_weights.py --output /tmp/gemma_mock.bin
"""
import struct
import random
import argparse

def f32_to_bf16_bytes(val):
    """Convert float to 2 bf16 bytes (little-endian)."""
    return struct.pack('<f', val)[2:4]

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", default="/tmp/gemma_mock.bin")
    args = parser.parse_args()

    hidden = 64
    num_layers = 2
    num_heads = 4
    num_kv_heads = 2
    head_dim = 16
    vocab = 256
    intermediate_size = 128
    sliding_window = 32
    max_seq_len = 64

    random.seed(42)

    q_dim = num_heads * head_dim
    kv_dim = num_kv_heads * head_dim

    # Define tensor list: (name, num_elements)
    tensors = []
    tensors.append(("embed_tokens.weight", vocab * hidden))
    tensors.append(("norm.weight", hidden))
    tensors.append(("lm_head.weight", vocab * hidden))

    for i in range(num_layers):
        p = f"layers.{i}."
        tensors.append((p + "input_layernorm.weight", hidden))
        tensors.append((p + "self_attn.q_proj.weight", q_dim * hidden))
        tensors.append((p + "self_attn.k_proj.weight", kv_dim * hidden))
        tensors.append((p + "self_attn.v_proj.weight", kv_dim * hidden))
        tensors.append((p + "self_attn.o_proj.weight", hidden * q_dim))
        tensors.append((p + "post_attention_layernorm.weight", hidden))
        tensors.append((p + "mlp.gate_proj.weight", intermediate_size * hidden))
        tensors.append((p + "mlp.up_proj.weight", intermediate_size * hidden))
        tensors.append((p + "mlp.down_proj.weight", hidden * intermediate_size))

    num_tensors = len(tensors)
    header_size = 88  # 8 (magic) + 8 (num_tensors) + 9*8 (config)
    offset_table_size = num_tensors * 8
    data_start = header_size + offset_table_size

    offsets = []
    current = data_start
    for name, nelem in tensors:
        offsets.append(current)
        current += nelem * 2  # bf16 = 2 bytes

    with open(args.output, "wb") as f:
        # Header
        f.write(b"ALGM\x00\x00\x00\x00")
        f.write(struct.pack("<q", num_tensors))
        f.write(struct.pack("<q", hidden))
        f.write(struct.pack("<q", num_layers))
        f.write(struct.pack("<q", num_heads))
        f.write(struct.pack("<q", num_kv_heads))
        f.write(struct.pack("<q", head_dim))
        f.write(struct.pack("<q", vocab))
        f.write(struct.pack("<q", intermediate_size))
        f.write(struct.pack("<q", sliding_window))
        f.write(struct.pack("<q", max_seq_len))

        # Offset table
        for off in offsets:
            f.write(struct.pack("<q", off))

        # Tensor data (bf16)
        for name, nelem in tensors:
            for _ in range(nelem):
                val = random.gauss(0, 0.02)
                f.write(f32_to_bf16_bytes(val))

    total = current
    print(f"Mock weight file: {args.output} ({total} bytes, {num_tensors} tensors)")
    print(f"  hidden={hidden}, layers={num_layers}, heads={num_heads}, kv_heads={num_kv_heads}")
    print(f"  head_dim={head_dim}, vocab={vocab}, inter={intermediate_size}")

if __name__ == "__main__":
    main()
