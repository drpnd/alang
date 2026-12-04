#!/usr/bin/env python3
"""
Gemma-4-E2B Inference using MLX backend for alang.

Loads the model directly from HuggingFace and executes the full Gemma-4
transformer architecture using Apple MLX on Metal GPU with native bf16.

Architecture:
  - 35 transformer layers (4 sliding + 1 full, repeated 7x)
  - GQA: 8 Q heads, 1 KV head
  - Dual head_dim: 256 (sliding), 512 (full attention)
  - QK normalization (RMSNorm on Q and K)
  - Per-Layer Embeddings (PLE)
  - KV sharing (20 layers share KV from full-attention layers)
  - Tied word embeddings (lm_head = embed_tokens)
  - Logit softcapping (30.0)

Usage:
  python3 gemma4_e2b_mlx.py --prompt "Hello world"
  python3 gemma4_e2b_mlx.py --prompt "Hello" --max-tokens 100
"""
import sys
import argparse
import math

def load_model(model_id='google/gemma-4-E2B'):
    """Load Gemma-4-E2B text model from HuggingFace."""
    import mlx.core as mx
    import torch
    from safetensors import safe_open
    from huggingface_hub import hf_hub_download
    import json
    
    print(f"Loading {model_id}...", file=sys.stderr)
    
    # Load config
    config_path = hf_hub_download(model_id, 'config.json')
    with open(config_path) as f:
        full_config = json.load(f)
    tc = full_config['text_config']
    
    config = {
        'hidden_size': tc['hidden_size'],           # 1536
        'num_layers': tc['num_hidden_layers'],       # 35
        'num_heads': tc['num_attention_heads'],      # 8
        'num_kv_heads': tc['num_key_value_heads'],   # 1
        'vocab_size': tc['vocab_size'],              # 262144
        'intermediate_size': tc['intermediate_size'], # 6144
        'sliding_window': tc['sliding_window'],      # 512
        'logit_softcapping': tc['final_logit_softcapping'],  # 30.0
        'rms_eps': tc['rms_norm_eps'],               # 1e-6
        'bos_token_id': tc['bos_token_id'],          # 2
        'eos_token_id': tc['eos_token_id'],          # 1
        'ple_dim': tc['hidden_size_per_layer_input'], # 256
        'layer_types': tc['layer_types'],
        'embed_scale': math.sqrt(tc['hidden_size']),  # sqrt(1536)
        'ple_embed_scale': math.sqrt(tc['hidden_size_per_layer_input']),  # sqrt(256)=16
        'ple_input_scale': 2.0 ** -0.5,              # 1/sqrt(2)
        'ple_proj_scale': tc['hidden_size'] ** -0.5, # 1/sqrt(1536)
    }
    
    # Per-layer head_dim: sliding=256, full=512
    # Get from the transformers config since JSON doesn't have per_layer_config
    from transformers import AutoConfig
    hf_config = AutoConfig.from_pretrained(model_id)
    tc_hf = hf_config.text_config
    config['layer_head_dims'] = []
    for i in range(config['num_layers']):
        config['layer_head_dims'].append(tc_hf.per_layer_config[i].head_dim)
    
    # RoPE params from layer_types
    rope_params = tc.get('rope_parameters', {})
    sliding_rope = rope_params.get('sliding_attention', {})
    full_rope = rope_params.get('full_attention', {})
    config['sliding_rope_theta'] = sliding_rope.get('rope_theta', 10000.0)
    config['full_rope_theta'] = full_rope.get('rope_theta', 1000000.0)
    config['full_partial_rotary'] = full_rope.get('partial_rotary_factor', 0.25)
    
    # KV sharing: which layers store full KV, which share
    config['num_kv_shared'] = tc.get('num_kv_shared_layers', 20)
    
    h = config['hidden_size']
    nl = config['num_layers']
    nh = config['num_heads']
    nkv = config['num_kv_heads']
    vocab = config['vocab_size']
    inter = config['intermediate_size']
    ple_d = config['ple_dim']
    
    print(f"  hidden={h}, layers={nl}, heads={nh}, kv_heads={nkv}", file=sys.stderr)
    print(f"  vocab={vocab}, inter={inter}, ple_dim={ple_d}", file=sys.stderr)
    
    # Download safetensors
    st_path = hf_hub_download(model_id, 'model.safetensors')
    
    weights = {}
    with safe_open(st_path, framework='pt') as f:
        prefix = 'model.language_model.'
        
        # Load embedding tables
        emb = f.get_tensor(prefix + 'embed_tokens.weight').float().numpy()
        weights['embed_tokens'] = mx.array(emb * config['embed_scale'], dtype=mx.bfloat16)
        
        ple_emb = f.get_tensor(prefix + 'embed_tokens_per_layer.weight').float().numpy()
        # Shape: [vocab, nl * ple_d], scale by sqrt(ple_dim)
        weights['embed_ple'] = mx.array(ple_emb * config['ple_embed_scale'], dtype=mx.bfloat16)
        
        # Per-layer model projection
        plmp = f.get_tensor(prefix + 'per_layer_model_projection.weight').float().numpy()
        weights['ple_proj'] = mx.array(plmp, dtype=mx.bfloat16)
        
        # Per-layer projection norm
        plpn = f.get_tensor(prefix + 'per_layer_projection_norm.weight').float().numpy()
        weights['ple_norm'] = mx.array(plpn, dtype=mx.bfloat16)
        
        # Final norm
        norm = f.get_tensor(prefix + 'norm.weight').float().numpy()
        weights['norm'] = mx.array(norm, dtype=mx.bfloat16)
        
        # Per-layer weights
        for i in range(nl):
            p = f'{prefix}layers.{i}.'
            lp = f'l{i}_'
            
            # Norms
            weights[lp+'input_ln'] = mx.array(f.get_tensor(p+'input_layernorm.weight').float().numpy(), dtype=mx.bfloat16)
            weights[lp+'post_attn_ln'] = mx.array(f.get_tensor(p+'post_attention_layernorm.weight').float().numpy(), dtype=mx.bfloat16)
            weights[lp+'pre_ff_ln'] = mx.array(f.get_tensor(p+'pre_feedforward_layernorm.weight').float().numpy(), dtype=mx.bfloat16)
            weights[lp+'post_ff_ln'] = mx.array(f.get_tensor(p+'post_feedforward_layernorm.weight').float().numpy(), dtype=mx.bfloat16)
            weights[lp+'post_ple_ln'] = mx.array(f.get_tensor(p+'post_per_layer_input_norm.weight').float().numpy(), dtype=mx.bfloat16)
            
            # Attention
            weights[lp+'q_proj'] = mx.array(f.get_tensor(p+'self_attn.q_proj.weight').float().numpy(), dtype=mx.bfloat16)
            weights[lp+'k_proj'] = mx.array(f.get_tensor(p+'self_attn.k_proj.weight').float().numpy(), dtype=mx.bfloat16)
            weights[lp+'v_proj'] = mx.array(f.get_tensor(p+'self_attn.v_proj.weight').float().numpy(), dtype=mx.bfloat16)
            weights[lp+'o_proj'] = mx.array(f.get_tensor(p+'self_attn.o_proj.weight').float().numpy(), dtype=mx.bfloat16)
            weights[lp+'q_norm'] = mx.array(f.get_tensor(p+'self_attn.q_norm.weight').float().numpy(), dtype=mx.bfloat16)
            weights[lp+'k_norm'] = mx.array(f.get_tensor(p+'self_attn.k_norm.weight').float().numpy(), dtype=mx.bfloat16)
            
            # MLP
            weights[lp+'gate'] = mx.array(f.get_tensor(p+'mlp.gate_proj.weight').float().numpy(), dtype=mx.bfloat16)
            weights[lp+'up'] = mx.array(f.get_tensor(p+'mlp.up_proj.weight').float().numpy(), dtype=mx.bfloat16)
            weights[lp+'down'] = mx.array(f.get_tensor(p+'mlp.down_proj.weight').float().numpy(), dtype=mx.bfloat16)
            
            # Per-layer input
            weights[lp+'ple_gate'] = mx.array(f.get_tensor(p+'per_layer_input_gate.weight').float().numpy(), dtype=mx.bfloat16)
            weights[lp+'ple_proj_layer'] = mx.array(f.get_tensor(p+'per_layer_projection.weight').float().numpy(), dtype=mx.bfloat16)
            
            # Layer scalar
            ls = f.get_tensor(p+'layer_scalar').float().numpy()
            weights[lp+'scalar'] = float(ls[0])
    
    print(f"  Loaded {len(weights)} weight tensors", file=sys.stderr)
    print(f"  Device: {mx.default_device()}", file=sys.stderr)
    
    return weights, config

def rmsnorm(x, weight, eps=1e-6):
    import mlx.core as mx
    ms = mx.mean(x.astype(mx.float32) * x.astype(mx.float32), axis=-1, keepdims=True)
    return (x * mx.rsqrt(ms + eps) * weight).astype(mx.bfloat16)

def gelu_tanh(x):
    """GELU using tanh approximation (gelu_pytorch_tanh)."""
    import mlx.core as mx
    xf = x.astype(mx.float32)
    # GELU(x) = 0.5 * x * (1 + tanh(sqrt(2/pi) * (x + 0.044715 * x^3)))
    inner = 0.7978845808 * (xf + 0.044715 * xf * xf * xf)
    return (0.5 * xf * (1.0 + mx.tanh(inner))).astype(mx.bfloat16)

def apply_rope(q, k, pos, head_dim, theta=10000.0, partial_rotary=1.0):
    """Apply rotary position embeddings."""
    import mlx.core as mx
    
    # Determine how many dimensions get RoPE
    rot_dim = int(head_dim * partial_rotary)
    if rot_dim % 2 != 0:
        rot_dim -= 1
    
    half = rot_dim // 2
    if half == 0:
        return q, k
    
    # Frequency computation
    freqs = mx.power(theta, -mx.arange(0, half, dtype=mx.float32) / half)
    angles = mx.array([float(pos)], dtype=mx.float32)[:, None] * freqs[None, :]
    cos = mx.cos(angles)  # [1, half]
    sin = mx.sin(angles)  # [1, half]
    
    # Apply to first rot_dim elements
    q_rot = q[..., :rot_dim].reshape(q.shape[:-1] + (half, 2))
    k_rot = k[..., :rot_dim].reshape(k.shape[:-1] + (half, 2))
    
    q_even = q_rot[..., 0::2] if q_rot.shape[-2] > 1 else q_rot[..., 0:1, 0]
    # Simpler: split into first half and second half
    q1 = q[..., :half]
    q2 = q[..., half:rot_dim]
    k1 = k[..., :half]
    k2 = k[..., half:rot_dim]
    
    q_new1 = q1 * cos - q2 * sin
    q_new2 = q1 * sin + q2 * cos
    k_new1 = k1 * cos - k2 * sin
    k_new2 = k1 * sin + k2 * cos
    
    # Reconstruct
    if rot_dim < head_dim:
        q_out = mx.concatenate([q_new1, q_new2, q[..., rot_dim:]], axis=-1)
        k_out = mx.concatenate([k_new1, k_new2, k[..., rot_dim:]], axis=-1)
    else:
        q_out = mx.concatenate([q_new1, q_new2], axis=-1)
        k_out = mx.concatenate([k_new1, k_new2], axis=-1)
    
    return q_out, k_out

def forward(weights, config, token_id, pos, kv_k_cache, kv_v_cache, shared_kv):
    """Single-token forward pass. Returns next token id."""
    import mlx.core as mx
    
    h = config['hidden_size']
    nl = config['num_layers']
    nh = config['num_heads']
    nkv = config['num_kv_heads']
    vocab = config['vocab_size']
    eps = config['rms_eps']
    ple_d = config['ple_dim']
    
    # === Embedding ===
    x = weights['embed_tokens'][token_id]  # [hidden]
    
    # === Per-Layer Input (PLE) ===
    # Token identity: look up in per-layer embedding table
    ple_token = weights['embed_ple'][token_id]  # [nl * ple_d]
    ple_token = ple_token.reshape(nl, ple_d)  # [nl, ple_d]
    
    # Context projection: project embedding to per-layer space
    ple_ctx = mx.matmul(x.astype(mx.float32), weights['ple_proj'].T.astype(mx.float32))
    ple_ctx = ple_ctx * config['ple_proj_scale']
    ple_ctx = ple_ctx.reshape(nl, ple_d)
    ple_ctx = rmsnorm(ple_ctx, weights['ple_norm'], eps)
    
    # Combine: (context + token_identity) * 1/sqrt(2)
    ple_input = (ple_ctx + ple_token) * config['ple_input_scale']  # [nl, ple_d]
    
    # === Transformer Layers ===
    for i in range(nl):
        lp = f'l{i}_'
        layer_type = config['layer_types'][i]
        is_full = (layer_type == 'full_attention')
        hd = config['layer_head_dims'][i]
        rope_theta = config['full_rope_theta'] if is_full else config['sliding_rope_theta']
        partial_rotary = config['full_partial_rotary'] if is_full else 1.0
        
        # --- Attention ---
        residual = x
        normed = rmsnorm(x, weights[lp+'input_ln'], eps)
        
        # Q projection
        q = mx.matmul(normed.astype(mx.float32), weights[lp+'q_proj'].T.astype(mx.float32))
        q = q.reshape(nh, hd)
        # QK normalization
        q = rmsnorm(q, weights[lp+'q_norm'], eps)
        # RoPE on Q
        q_2d = q.reshape(nh, hd)
        # Apply RoPE to Q (per-head)
        q_rope, _ = apply_rope(q_2d, q_2d, pos, hd, rope_theta, partial_rotary)
        q = q_rope
        
        # K/V: check if this layer shares KV
        # Shared layers (last num_kv_shared layers) reuse KV from the same layer_type
        is_kv_shared = (i >= nl - config['num_kv_shared'])
        
        if is_kv_shared and layer_type in shared_kv:
            # Reuse KV from shared storage (same layer_type)
            k_all, v_all = shared_kv[layer_type]  # [kv_len, nkv, hd] each
        else:
            # Compute K and V
            k = mx.matmul(normed.astype(mx.float32), weights[lp+'k_proj'].T.astype(mx.float32))
            v = mx.matmul(normed.astype(mx.float32), weights[lp+'v_proj'].T.astype(mx.float32))
            k = k.reshape(nkv, hd)
            # K norm (with learned scale)
            k = rmsnorm(k, weights[lp+'k_norm'], eps)
            # V norm (RMSNorm without learned scale)
            v = v.reshape(nkv, hd)
            v_ms = mx.mean(v.astype(mx.float32) * v.astype(mx.float32), axis=-1, keepdims=True)
            v = (v * mx.rsqrt(v_ms + eps)).astype(mx.bfloat16)
            # RoPE on K
            k_rope, _ = apply_rope(k, k, pos, hd, rope_theta, partial_rotary)
            k = k_rope
            
            # Store in cache
            kv_k_cache[i][pos] = k.reshape(-1)
            kv_v_cache[i][pos] = v.reshape(-1)
            
            kv_len = pos + 1
            k_all = kv_k_cache[i][:kv_len].reshape(kv_len, nkv, hd)
            v_all = kv_v_cache[i][:kv_len].reshape(kv_len, nkv, hd)
            
            # Store as shared KV for the last non-shared layer of each type
            if not is_kv_shared:
                # Check if this is the last non-shared layer of this type
                is_last_of_type = True
                for j in range(i + 1, nl - config['num_kv_shared']):
                    if config['layer_types'][j] == layer_type:
                        is_last_of_type = False
                        break
                if is_last_of_type:
                    shared_kv[layer_type] = (k_all, v_all)
        
        # GQA: repeat KV heads
        n_rep = nh // nkv
        k_expanded = mx.repeat(k_all, n_rep, axis=1)  # [kv_len, nh, hd]
        v_expanded = mx.repeat(v_all, n_rep, axis=1)  # [kv_len, nh, hd]
        
        # Attention scores
        q_f = q.reshape(1, nh, hd).transpose(1, 0, 2).astype(mx.float32)  # [nh, 1, hd]
        k_f = k_expanded.transpose(1, 2, 0).astype(mx.float32)  # [nh, hd, kv_len]
        v_f = v_expanded.transpose(1, 0, 2).astype(mx.float32)  # [nh, kv_len, hd]
        
        scale = 1.0  # QK norm means no additional scaling needed
        scores = mx.matmul(q_f, k_f) * scale  # [nh, 1, kv_len]
        
        # Sliding window mask
        if not is_full and config['sliding_window'] > 0:
            sw = config['sliding_window']
            # Mask out positions outside the sliding window
            for j in range(kv_len):
                if pos - j >= sw:
                    scores = scores.at[..., j].set(-1e9)
        
        attn_weights = mx.softmax(scores, axis=-1)
        attn_out = mx.matmul(attn_weights, v_f)  # [nh, 1, hd]
        attn_out = attn_out.transpose(1, 0, 2).reshape(-1).astype(mx.bfloat16)
        
        # Output projection
        o_out = mx.matmul(attn_out.astype(mx.float32), weights[lp+'o_proj'].T.astype(mx.float32))
        o_out = o_out.astype(mx.bfloat16)
        
        # Post-attention norm + residual
        x = (residual.astype(mx.float32) + rmsnorm(o_out, weights[lp+'post_attn_ln'], eps).astype(mx.float32)).astype(mx.bfloat16)
        
        # --- MLP ---
        residual = x
        normed = rmsnorm(x, weights[lp+'pre_ff_ln'], eps)
        
        gate = mx.matmul(normed.astype(mx.float32), weights[lp+'gate'].T.astype(mx.float32))
        up = mx.matmul(normed.astype(mx.float32), weights[lp+'up'].T.astype(mx.float32))
        mlp_out = gelu_tanh(gate) * up
        mlp_out = mx.matmul(mlp_out, weights[lp+'down'].T.astype(mx.float32))
        mlp_out = mlp_out.astype(mx.bfloat16)
        
        # Post-FF norm + residual
        x = (residual.astype(mx.float32) + rmsnorm(mlp_out, weights[lp+'post_ff_ln'], eps).astype(mx.float32)).astype(mx.bfloat16)
        
        # --- Per-Layer Input ---
        residual = x
        ple_in = ple_input[i]  # [ple_d]
        # Gate: project hidden to ple_dim
        gate_out = mx.matmul(x.astype(mx.float32), weights[lp+'ple_gate'].T.astype(mx.float32))
        gate_out = gelu_tanh(gate_out)  # activation = gelu_pytorch_tanh
        # Element-wise multiply with per-layer input
        gated = gate_out * ple_in.astype(mx.float32)
        # Project back to hidden
        projected = mx.matmul(gated, weights[lp+'ple_proj_layer'].T.astype(mx.float32))
        projected = rmsnorm(projected, weights[lp+'post_ple_ln'], eps)
        x = (residual.astype(mx.float32) + projected.astype(mx.float32)).astype(mx.bfloat16)
        
        # --- Layer scalar ---
        x = x * weights[lp+'scalar']
    
    # === Final norm + LM head (tied embeddings) ===
    x = rmsnorm(x, weights['norm'], eps)
    # lm_head = embed_tokens (tied), but without the embedding scale
    # The embedding was scaled by sqrt(hidden), so we need to divide by it
    logits = mx.matmul(x.astype(mx.float32), (weights['embed_tokens'] / config['embed_scale']).T.astype(mx.float32))
    
    # Logit softcapping
    logits = mx.tanh(logits / config['logit_softcapping']) * config['logit_softcapping']
    
    # Argmax
    return int(mx.argmax(logits))

def main():
    parser = argparse.ArgumentParser(description='Gemma-4-E2B inference with MLX')
    parser.add_argument('--prompt', default='Hello', help='Input prompt')
    parser.add_argument('--max-tokens', type=int, default=100, help='Max tokens to generate')
    parser.add_argument('--model', default='google/gemma-4-E2B', help='HuggingFace model ID')
    args = parser.parse_args()
    
    import mlx.core as mx
    from transformers import AutoTokenizer
    
    # Load model
    weights, config = load_model(args.model)
    
    # Load tokenizer
    print("Loading tokenizer...", file=sys.stderr)
    tokenizer = AutoTokenizer.from_pretrained(args.model)
    
    # Tokenize prompt
    bos = config['bos_token_id']
    eos = config['eos_token_id']
    prompt_ids = tokenizer.encode(args.prompt, add_special_tokens=False)
    tokens = [bos] + prompt_ids
    
    print(f"Prompt: {args.prompt}", file=sys.stderr)
    print(f"Tokens: {len(tokens)} ({tokens[:20]}...)", file=sys.stderr)
    
    # KV cache allocation
    nl = config['num_layers']
    max_seq = 4096
    kv_k_cache = [mx.zeros((max_seq, config['num_kv_heads'] * config['layer_head_dims'][i]), 
                            dtype=mx.bfloat16) for i in range(nl)]
    kv_v_cache = [mx.zeros((max_seq, config['num_kv_heads'] * config['layer_head_dims'][i]),
                            dtype=mx.bfloat16) for i in range(nl)]
    shared_kv = {}  # layer_type -> (k_array, v_array)
    
    # Process prompt tokens
    print("Generating...", file=sys.stderr)
    sys.stdout.write("Output: ")
    sys.stdout.flush()
    
    pos = 0
    next_tok = 0
    for tok in tokens:
        next_tok = forward(weights, config, tok, pos, kv_k_cache, kv_v_cache, shared_kv)
        pos += 1
    
    # Generate
    cur = next_tok
    for _ in range(args.max_tokens):
        if cur == eos:
            break
        
        # Decode token
        try:
            text = tokenizer.decode([cur])
            sys.stdout.write(text)
        except:
            sys.stdout.write(f'[{cur}]')
        sys.stdout.flush()
        
        cur = forward(weights, config, cur, pos, kv_k_cache, kv_v_cache, shared_kv)
        pos += 1
    
    sys.stdout.write('\n')
    sys.stdout.flush()
    print("Done.", file=sys.stderr)

if __name__ == '__main__':
    main()
