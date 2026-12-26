#!/usr/bin/env python3
"""
MLX Runtime for alang — executes Gemma inference using Apple MLX framework.

Usage:
  python3 examples/llm/gemma4/plain/gemma_mlx_runtime.py --weights /tmp/gemma_weights.bin --prompt "Hello"
"""
import sys
import struct
import argparse
import numpy as np

def load_model(path):
    import mlx.core as mx
    
    with open(path, 'rb') as f:
        magic = f.read(8)
        if magic[:4] != b'ALGM':
            raise ValueError(f"Invalid magic: {magic[:4]}")
        
        num_tensors = struct.unpack('<q', f.read(8))[0]
        hidden = struct.unpack('<q', f.read(8))[0]
        n_layers = struct.unpack('<q', f.read(8))[0]
        n_heads = struct.unpack('<q', f.read(8))[0]
        n_kv_heads = struct.unpack('<q', f.read(8))[0]
        head_dim = struct.unpack('<q', f.read(8))[0]
        vocab = struct.unpack('<q', f.read(8))[0]
        inter = struct.unpack('<q', f.read(8))[0]
        sliding = struct.unpack('<q', f.read(8))[0]
        
        config = {
            'hidden': hidden, 'n_layers': n_layers, 'n_heads': n_heads,
            'n_kv_heads': n_kv_heads, 'head_dim': head_dim,
            'vocab': vocab, 'inter': inter,
            'q_dim': n_heads * head_dim,
            'kv_dim': n_kv_heads * head_dim,
        }
        
        print(f"Model: hidden={hidden}, layers={n_layers}, heads={n_heads}, "
              f"kv_heads={n_kv_heads}, head_dim={head_dim}, vocab={vocab}, "
              f"inter={inter}", file=sys.stderr)
        
        # Read offset table
        offsets = [struct.unpack('<q', f.read(8))[0] for _ in range(num_tensors)]
        
        # Define tensor shapes in order
        h, nl, nh, nkv, hd, vocab, inter = hidden, n_layers, n_heads, n_kv_heads, head_dim, vocab, inter
        qd, kvd = nh * hd, nkv * hd
        
        tensor_specs = [
            ('embed_tokens', (vocab, h)),
            ('norm', (h,)),
            ('lm_head', (vocab, h)),
        ]
        for i in range(nl):
            tensor_specs.extend([
                (f'l{i}_ln1', (h,)),
                (f'l{i}_q', (qd, h)),
                (f'l{i}_k', (kvd, h)),
                (f'l{i}_v', (kvd, h)),
                (f'l{i}_o', (h, qd)),
                (f'l{i}_ln2', (h,)),
                (f'l{i}_gate', (inter, h)),
                (f'l{i}_up', (inter, h)),
                (f'l{i}_down', (h, inter)),
            ])
        
        assert len(tensor_specs) == num_tensors, \
            f"Tensor count mismatch: {len(tensor_specs)} vs {num_tensors}"
        
        # Read each tensor
        weights = {}
        for i, (name, shape) in enumerate(tensor_specs):
            f.seek(offsets[i])
            n_elem = 1
            for d in shape:
                n_elem *= d
            n_bytes = n_elem * 2  # bf16
            raw = f.read(n_bytes)
            assert len(raw) == n_bytes, \
                f"Short read for {name}: {len(raw)} vs {n_bytes}"
            
            # bf16 → float32 → MLX bfloat16
            # Read raw bf16 as uint16, shift left 16 to get float32 bit pattern
            arr_u16 = np.frombuffer(raw, dtype=np.uint16).reshape(shape)
            arr_u32 = arr_u16.astype(np.uint32) << 16
            arr_f32 = arr_u32.view(np.float32)
            weights[name] = mx.array(arr_f32, dtype=mx.bfloat16)
        
        print(f"Loaded {len(weights)} tensors", file=sys.stderr)
    
    return weights, config

def rmsnorm(x, weight, eps=1e-6):
    import mlx.core as mx
    ms = mx.mean(x.astype(mx.float32) * x.astype(mx.float32), axis=-1, keepdims=True)
    return (x * mx.rsqrt(ms + eps) * weight).astype(mx.bfloat16)

def gelu(x):
    import mlx.core as mx
        # GELU(x) = 0.5 * x * (1 + erf(x / sqrt(2)))
    xf = x.astype(mx.float32)
    return (0.5 * xf * (1.0 + mx.erf(xf / 1.41421356))).astype(mx.bfloat16)

def apply_rope(q, k, pos, head_dim, theta=10000.0):
    import mlx.core as mx
    half = head_dim // 2
    freqs = mx.power(theta, -mx.arange(0, half, dtype=mx.float32) / half)
    angles = mx.array([float(pos)], dtype=mx.float32)[:, None] * freqs[None, :]
    cos = mx.cos(angles)
    sin = mx.sin(angles)
    
    q1, q2 = q[..., :half], q[..., half:]
    k1, k2 = k[..., :half], k[..., half:]
    
    q_out = mx.concatenate([q1 * cos - q2 * sin, q1 * sin + q2 * cos], axis=-1)
    k_out = mx.concatenate([k1 * cos - k2 * sin, k1 * sin + k2 * cos], axis=-1)
    return q_out, k_out

def attention(q, k_cache, v_cache, pos, n_heads, n_kv_heads, head_dim):
    import mlx.core as mx
    
    q = q.reshape(1, n_heads, head_dim)
    kv_len = pos + 1
    k = k_cache[:kv_len].reshape(kv_len, n_kv_heads, head_dim)
    v = v_cache[:kv_len].reshape(kv_len, n_kv_heads, head_dim)
    
    n_rep = n_heads // n_kv_heads
    k = mx.repeat(k, n_rep, axis=1)
    v = mx.repeat(v, n_rep, axis=1)
    
    q_h = q.transpose(1, 0, 2).astype(mx.float32)
    k_h = k.transpose(1, 2, 0).astype(mx.float32)
    v_h = v.transpose(1, 0, 2).astype(mx.float32)
    
    scale = 1.0 / (head_dim ** 0.5)
    scores = mx.matmul(q_h, k_h) * scale
    weights = mx.softmax(scores, axis=-1)
    out = mx.matmul(weights, v_h)
    out = out.transpose(1, 0, 2).reshape(-1).astype(mx.bfloat16)
    return out

def logit_softcap(logits, cap=30.0):
    import mlx.core as mx
    return mx.tanh(logits / cap) * cap

def forward(weights, config, token, pos, kv_k, kv_v):
    import mlx.core as mx
    
    h = config['hidden']
    nl = config['n_layers']
    nh = config['n_heads']
    nkv = config['n_kv_heads']
    hd = config['head_dim']
    qd = config['q_dim']
    kvd = config['kv_dim']
    vocab = config['vocab']
    
    x = weights['embed_tokens'][token]
    
    for i in range(nl):
        p = f'l{i}_'
        
        normed = rmsnorm(x, weights[p + 'ln1'])
        
        q = mx.matmul(normed.astype(mx.float32), weights[p + 'q'].T.astype(mx.float32)).astype(mx.bfloat16)
        k = mx.matmul(normed.astype(mx.float32), weights[p + 'k'].T.astype(mx.float32)).astype(mx.bfloat16)
        v = mx.matmul(normed.astype(mx.float32), weights[p + 'v'].T.astype(mx.float32)).astype(mx.bfloat16)
        
        q = q.reshape(nh, hd)
        k = k.reshape(nkv, hd)
        q, k = apply_rope(q, k, pos, hd)
        
        kv_k[i][pos] = k.reshape(-1)
        kv_v[i][pos] = v.reshape(-1)
        
        attn_out = attention(q, kv_k[i], kv_v[i], pos, nh, nkv, hd)
        
        o_out = mx.matmul(attn_out.astype(mx.float32), weights[p + 'o'].T.astype(mx.float32)).astype(mx.bfloat16)
        x = (x.astype(mx.float32) + o_out.astype(mx.float32)).astype(mx.bfloat16)
        
        normed = rmsnorm(x, weights[p + 'ln2'])
        
        gate = mx.matmul(normed.astype(mx.float32), weights[p + 'gate'].T.astype(mx.float32))
        up = mx.matmul(normed.astype(mx.float32), weights[p + 'up'].T.astype(mx.float32))
        mlp_out = mx.matmul(gelu(gate) * up, weights[p + 'down'].T.astype(mx.float32)).astype(mx.bfloat16)
        x = (x.astype(mx.float32) + mlp_out.astype(mx.float32)).astype(mx.bfloat16)
    
    x = rmsnorm(x, weights['norm'])
    logits = mx.matmul(x.astype(mx.float32), weights['lm_head'].T.astype(mx.float32))
    logits = logit_softcap(logits)
    
    return int(mx.argmax(logits))

def main():
    parser = argparse.ArgumentParser(description='MLX-powered Gemma inference')
    parser.add_argument('--weights', required=True)
    parser.add_argument('--prompt', default='')
    parser.add_argument('--max-tokens', type=int, default=100)
    args = parser.parse_args()
    
    import mlx.core as mx
    
    print("Loading model...", file=sys.stderr)
    weights, config = load_model(args.weights)
    print(f"Device: {mx.default_device()}", file=sys.stderr)
    
    kvd = config['kv_dim']
    nl = config['n_layers']
    max_seq = 4096
    
    global kv_k, kv_v
    kv_k = [mx.zeros((max_seq, kvd), dtype=mx.bfloat16) for _ in range(nl)]
    kv_v = [mx.zeros((max_seq, kvd), dtype=mx.bfloat16) for _ in range(nl)]
    
    bos, eos = 2, 1
    tokens = [bos] + [c for c in args.prompt.encode()]
    
    print(f"Prompt tokens: {len(tokens)}", file=sys.stderr)
    print("Output:", file=sys.stderr)
    
    pos = 0
    next_tok = 0
    for tok in tokens:
        next_tok = forward(weights, config, tok, pos, kv_k, kv_v)
        pos += 1
    
    sys.stdout.write("Output: ")
    sys.stdout.flush()
    cur = next_tok
    for _ in range(args.max_tokens):
        if cur == eos:
            break
        if 32 <= cur < 256:
            sys.stdout.write(chr(cur))
        elif cur == 10:
            break
        else:
            sys.stdout.write(f"[{cur}]")
        sys.stdout.flush()
        cur = forward(weights, config, cur, pos, kv_k, kv_v)
        pos += 1
    
    print()
    print("Done.", file=sys.stderr)

if __name__ == '__main__':
    main()
