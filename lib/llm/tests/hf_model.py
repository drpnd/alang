#!/usr/bin/env python3
"""A tiny model of a family, with random weights, and what Hugging Face's
transformers computes with it: the reference of the CPU engine (lib/llm).

    hf_model.py PRESET OUTDIR [--seed S] [--tokens N] [--prompt T,T,...]
                [--vocab V]
                [--fp8] [--per-expert] [--parts N] [--f32 | --f16]
                [--gguf TYPE]

writes into OUTDIR

    config.json          as the checkpoints of the family have it
    model.safetensors    the weights, with the names of the checkpoints:
                         bf16 (--f32, --f16: those types), in N files with
                         --parts, the matrices as fp8 with the scales of
                         their blocks with --fp8 (as GLM-5.3 is published)
    trace.txt            what the model gives for the prompt and the N
                         tokens it then picks (the greedy ones): a line
                         "pos P in T out O top L" for every position (O
                         the token with the largest logit, L that logit
                         times 10^6), then the N tokens, as PROGRAM
                         --trace prints them
    model.gguf           with --gguf TYPE in place of config.json and
                         model.safetensors: the model as a GGUF file of
                         llama.cpp with matrices of TYPE (gguf_model.py),
                         and the reference computed with the weights the
                         file stands for (Muse Glimmer and Gemma 4)
    logits.f32           the logits after the last position (f32)
    trace-kv16.txt       the same when every key and value the attention
    logits-kv16.f32      reads is rounded to bf16 first, as the engine's
                         cache of bf16 keeps them (lib/llm/cache.al); for
                         latent attention (GLM-5, DeepSeek), whose latents
                         stay f32, the same as trace.txt and logits.f32

The weights of the file are the weights the model computes with: every
weight is rounded to the type of the file first (and an fp8 weight to its
byte times the scale of its block).  The model computes in f32.

PRESET is one of the names of PRESETS below (hf_model.py --list): the
shapes of Gemma 4 E2B, E4B, 12B, 26B-A4B and 31B, of GLM-5 (with and
without groups of experts), of DeepSeek-V3 and V3.2, of GLM-4.5, Llama,
Mistral, Qwen 2, Qwen 3 and Qwen 3.5, at sizes that run in a moment.

Needs torch and transformers (5.5 or newer for Gemma 4, 5.12 for GLM-5).
"""
import json
import os
import struct
import sys

import numpy as np
import torch

LAYERS_SSF = ["sliding_attention", "sliding_attention", "full_attention"]

# ---------------------------------------------------------------- presets

GEMMA_ROPE = {
    "full_attention": {"partial_rotary_factor": 0.25, "rope_theta": 1000000.0, "rope_type": "proportional"},
    "sliding_attention": {"rope_theta": 10000.0, "rope_type": "default"},
}


def gemma4(**kw):
    base = dict(
        vocab_size=512, hidden_size=64, intermediate_size=128, num_hidden_layers=6,
        num_attention_heads=4, num_key_value_heads=2, head_dim=16, global_head_dim=32,
        num_global_key_value_heads=None, attention_k_eq_v=False, num_kv_shared_layers=0,
        hidden_size_per_layer_input=0, vocab_size_per_layer_input=512,
        enable_moe_block=False, use_double_wide_mlp=False, num_experts=None, top_k_experts=None,
        moe_intermediate_size=None, sliding_window=8, final_logit_softcapping=30.0,
        rms_norm_eps=1e-6, hidden_activation="gelu_pytorch_tanh", max_position_embeddings=4096,
        layer_types=LAYERS_SSF * 2, rope_parameters=GEMMA_ROPE, use_bidirectional_attention=None,
        tie_word_embeddings=True,
    )
    base.update(kw)
    return base


PRESETS = {
    # E2B: one key head, per-layer inputs, the last layers share keys and
    # values and have an MLP twice as wide; 4 local layers for a global one
    "gemma4-e2b": ("gemma4", gemma4(
        num_attention_heads=2, num_key_value_heads=1, head_dim=32, global_head_dim=64,
        hidden_size_per_layer_input=16, num_kv_shared_layers=4, use_double_wide_mlp=True,
        num_hidden_layers=10, layer_types=(["sliding_attention"] * 4 + ["full_attention"]) * 2)),
    # E4B: two key heads, per-layer inputs, shared keys and values
    "gemma4-e4b": ("gemma4", gemma4(
        num_attention_heads=4, num_key_value_heads=2, head_dim=16, global_head_dim=32,
        hidden_size_per_layer_input=16, num_kv_shared_layers=3,
        num_hidden_layers=9, layer_types=LAYERS_SSF * 3)),
    # 12B: k = v and one key head in the global layers
    "gemma4-12b": ("gemma4_unified", gemma4(
        num_attention_heads=4, num_key_value_heads=2, num_global_key_value_heads=1,
        attention_k_eq_v=True, use_bidirectional_attention="vision")),
    # 26B-A4B: experts beside a small MLP
    "gemma4-26b": ("gemma4", gemma4(
        num_attention_heads=4, num_key_value_heads=2, num_global_key_value_heads=1,
        attention_k_eq_v=True, intermediate_size=48, enable_moe_block=True, num_experts=8,
        top_k_experts=3, moe_intermediate_size=24, use_bidirectional_attention="vision")),
    # 31B: more heads, k = v with two key heads in the global layers
    "gemma4-31b": ("gemma4", gemma4(
        num_attention_heads=8, num_key_value_heads=4, head_dim=8, global_head_dim=16,
        num_global_key_value_heads=2, attention_k_eq_v=True, use_bidirectional_attention="vision")),
}



def glm5(**kw):
    base = dict(
        vocab_size=512, hidden_size=64, intermediate_size=128, moe_intermediate_size=32,
        num_hidden_layers=7, num_attention_heads=4, num_key_value_heads=4,
        n_shared_experts=1, n_routed_experts=8, routed_scaling_factor=2.5,
        kv_lora_rank=16, q_lora_rank=24, qk_rope_head_dim=8, v_head_dim=12, qk_nope_head_dim=12,
        n_group=1, topk_group=1, num_experts_per_tok=3, norm_topk_prob=True, hidden_act="silu",
        max_position_embeddings=4096, rms_norm_eps=1e-5, tie_word_embeddings=False,
        rope_parameters={"rope_theta": 8000000, "rope_type": "default"},
        index_topk=5, index_head_dim=16, index_n_heads=4, first_k_dense_replace=2,
        attention_bias=False,
    )
    base.update(kw)
    return base


PRESETS.update({
    # GLM-5: an index in layers 0, 1, 2 and then in every third layer
    "glm5": ("glm_moe_dsa", glm5(index_topk_freq=3, index_skip_topk_offset=3)),
    # experts in two groups, of which a token takes from one
    "glm5-groups": ("glm_moe_dsa", glm5(index_topk_freq=2, index_skip_topk_offset=2,
                                        n_group=2, topk_group=1, num_experts_per_tok=2)),
    # DeepSeek-V3.2: an index in every layer, rotated in halves
    "deepseek-v32": ("deepseek_v32", glm5(n_group=4, topk_group=2, num_experts_per_tok=3)),
    # DeepSeek-V3: no index; experts in groups
    "deepseek-v3": ("deepseek_v3", glm5(n_group=4, topk_group=2, num_experts_per_tok=3, rms_norm_eps=1e-6,
                                        rope_interleave=True)),
    "deepseek-v3-plain": ("deepseek_v3", glm5(n_group=1, topk_group=1, q_lora_rank=None, rms_norm_eps=1e-6,
                                              rope_interleave=False)),
})



def plain(**kw):
    base = dict(
        vocab_size=512, hidden_size=64, intermediate_size=128, num_hidden_layers=4,
        num_attention_heads=4, num_key_value_heads=2, hidden_act="silu",
        max_position_embeddings=4096, rms_norm_eps=1e-6, tie_word_embeddings=False,
        rope_parameters={"rope_theta": 10000.0, "rope_type": "default"},
    )
    base.update(kw)
    return base


PRESETS.update({
    "llama": ("llama", plain(head_dim=16)),
    # Llama 3.1 and later: slow pairs turn slower; and the output layer is the embeddings
    "llama3": ("llama", plain(tie_word_embeddings=True, rope_parameters={
        "rope_theta": 500000.0, "rope_type": "llama3", "factor": 8.0, "low_freq_factor": 1.0,
        "high_freq_factor": 4.0, "original_max_position_embeddings": 64})),
    "llama-biases": ("llama", plain(attention_bias=True, num_key_value_heads=4, hidden_act="gelu_pytorch_tanh")),
    "mistral": ("mistral", plain(sliding_window=6)),
    "qwen2": ("qwen2", plain(use_sliding_window=True, sliding_window=7, max_window_layers=2)),
    "qwen3": ("qwen3", plain(head_dim=24, num_key_value_heads=4)),
    # Qwen 3.5: three layers of linear attention (Gated DeltaNet) for one
    # of gated attention, of which a quarter of a head turns; the output
    # layer is the embeddings
    "qwen3.5": ("qwen3_5", plain(
        num_hidden_layers=8, head_dim=32, tie_word_embeddings=True,
        layer_types=(["linear_attention"] * 3 + ["full_attention"]) * 2,
        linear_num_key_heads=2, linear_num_value_heads=4, linear_key_head_dim=16,
        linear_value_head_dim=24, linear_conv_kernel_dim=4,
        rope_parameters={"rope_type": "default", "rope_theta": 10000000.0, "partial_rotary_factor": 0.25,
                         "mrope_section": [2, 1, 1], "mrope_interleaved": True})),
    # Qwen 3.5 9B and 27B: an output layer of its own; three value heads
    # of linear attention for a key head (27B), as many (0.8B, 2B)
    "qwen3.5-27b": ("qwen3_5", plain(
        num_hidden_layers=4, head_dim=32, num_key_value_heads=1,
        layer_types=["linear_attention"] * 3 + ["full_attention"],
        linear_num_key_heads=2, linear_num_value_heads=6, linear_key_head_dim=16,
        linear_value_head_dim=16, linear_conv_kernel_dim=4,
        rope_parameters={"rope_type": "default", "rope_theta": 10000000.0, "partial_rotary_factor": 0.25,
                         "mrope_section": [2, 1, 1], "mrope_interleaved": True})),
    # GLM-4.5: half of a head turns; experts from the second layer on
    "glm4": ("glm4_moe", plain(head_dim=16, num_attention_heads=6, num_key_value_heads=2, attention_bias=True,
                               moe_intermediate_size=32, num_experts_per_tok=3, n_shared_experts=1,
                               n_routed_experts=8, routed_scaling_factor=1.0, n_group=1, topk_group=1,
                               first_k_dense_replace=1, norm_topk_prob=True, use_qk_norm=True, rms_norm_eps=1e-5,
                               rope_parameters={"rope_theta": 10000.0, "rope_type": "default",
                                                "partial_rotary_factor": 0.5})),
})

# Muse Glimmer: three layers with a window and a rotation for one that sees
# every position and turns nothing; a gate on the heads; sizes of whole
# blocks of 256 (the K blocks of GGUF files)
PRESETS.update({
    "muse-glimmer": ("muse_glimmer", dict(
        vocab_size=512, hidden_size=256, intermediate_size=512, num_hidden_layers=8,
        num_attention_heads=4, num_key_value_heads=2, head_dim=64, sliding_window=8,
        max_position_embeddings=4096, rms_norm_eps=1e-5, final_logit_softcapping=20.0,
        qk_scale_factor=3.87, output_multiplier=0.25, post_norm_eps=1e-8,
        rope_parameters={"rope_theta": 10000.0, "rope_type": "default"},
        tie_word_embeddings=False, pad_token_id=0, eos_token_id=1, bos_token_id=2)),
})

# ------------------------------------------------------------ the weights


def bf16_round(a):
    """float32 array -> the nearest bf16 values, as float32."""
    a = np.ascontiguousarray(a, dtype=np.float32)
    u = a.view(np.uint32).astype(np.uint64)
    u = ((u + 0x7FFF + ((u >> 16) & 1)) >> 16) << 16
    return u.astype(np.uint32).view(np.float32).reshape(a.shape)


def bf16_bytes(a):
    a = np.ascontiguousarray(a, dtype=np.float32)
    return (a.view(np.uint32) >> 16).astype(np.uint16).tobytes()


def fp8_values():
    """The values of the 256 bytes of F8_E4M3 (0x7f and 0xff, NaN, as 0)."""
    v = np.zeros(256, dtype=np.float64)
    for b in range(256):
        e, m = (b >> 3) & 15, b & 7
        x = m / 8.0 * 2.0 ** -6 if e == 0 else (1.0 + m / 8.0) * 2.0 ** (e - 7)
        if b & 127 == 127:
            x = 0.0
        v[b] = -x if b >= 128 else x
    return v


FP8 = fp8_values()
FP8_POS = FP8[:127]          # the bytes 0 .. 126: 0 to 448, ascending


def fp8_encode(x):
    """float array -> the bytes of the nearest fp8 values."""
    a = np.abs(x.astype(np.float64))
    i = np.searchsorted(FP8_POS, a)
    i = np.clip(i, 1, 126)
    lo, hi = FP8_POS[i - 1], FP8_POS[i]
    b = np.where(a - lo <= hi - a, i - 1, i).astype(np.uint8)
    return np.where(x < 0, b | 128, b).astype(np.uint8)


def fp8_quantize(w, block=128):
    """A matrix as fp8 bytes and the scales of its blocks (F32, one for
    every block of block x block): w ~ value(byte) * scale.  Returns the
    bytes, the scales and the matrix they stand for (float32)."""
    rows, cols = w.shape
    sr, sc = (rows + block - 1) // block, (cols + block - 1) // block
    scale = np.zeros((sr, sc), dtype=np.float32)
    q = np.zeros((rows, cols), dtype=np.uint8)
    back = np.zeros((rows, cols), dtype=np.float32)
    for i in range(sr):
        for j in range(sc):
            blk = w[i * block:(i + 1) * block, j * block:(j + 1) * block]
            s = np.float32(max(float(np.abs(blk).max()), 1e-12) / 448.0)
            b = fp8_encode(blk / s)
            scale[i, j] = s
            q[i * block:(i + 1) * block, j * block:(j + 1) * block] = b
            back[i * block:(i + 1) * block, j * block:(j + 1) * block] = FP8[b].astype(np.float32) * s
    return q, scale, back


def write_safetensors(path, tensors):
    """tensors: a list of (name, dtype, shape, bytes)."""
    header = {}
    off = 0
    for name, dtype, shape, data in tensors:
        header[name] = {"dtype": dtype, "shape": list(shape), "data_offsets": [off, off + len(data)]}
        off += len(data)
    hj = json.dumps(header, separators=(",", ":")).encode()
    hj += b" " * (-len(hj) % 8)
    with open(path, "wb") as f:
        f.write(struct.pack("<Q", len(hj)))
        f.write(hj)
        for _, _, _, data in tensors:
            f.write(data)


def randomize(model, seed):
    """Weights that make every part of the model count: matrices of
    normal numbers over the root of their columns, vectors (the weights of
    norms, scales) around 1, biases around 0."""
    g = torch.Generator().manual_seed(seed)
    with torch.no_grad():
        for name, p in list(model.named_parameters()) + list(model.named_buffers()):
            if not p.dtype.is_floating_point or "inv_freq" in name or "embed_scale" in name:
                continue
            if p.dim() >= 2:
                p.copy_(torch.randn(p.shape, generator=g) / np.sqrt(p.shape[-1]))
                if "embed_tokens" in name:
                    p.copy_(torch.randn(p.shape, generator=g) * 0.05)
            elif "bias" in name:
                p.copy_(torch.randn(p.shape, generator=g) * 0.1)
            elif name.endswith("layer_scalar"):
                p.copy_(0.7 + 0.6 * torch.rand(p.shape, generator=g))
            elif name.endswith("A_log"):
                # linear attention: states that fade by 0.5 to 0.95 a token
                p.copy_(torch.log(0.05 + 0.45 * torch.rand(p.shape, generator=g)))
            elif name.endswith("dt_bias"):
                p.copy_(0.5 * torch.randn(p.shape, generator=g))
            else:
                p.copy_(1.0 + 0.2 * torch.randn(p.shape, generator=g))


def earliest_topk():
    """The index of sparse attention takes the k positions with the best
    scores.  Many scores are exactly 0 (a score is a sum of products cut
    off below 0), and which of equal scores torch.topk takes is not
    defined; the engine takes the earlier position.  So does the
    reference from here on: topk of the scores of an index (three
    dimensions) sorts them in a stable order."""
    plain = torch.Tensor.topk

    def topk(self, k, dim=-1, **kw):
        if self.dim() != 3:
            return plain(self, k, dim=dim, **kw)
        order = torch.sort(self, dim=-1, descending=True, stable=True)
        return torch.return_types.topk((order.values[..., :k], order.indices[..., :k]))

    torch.Tensor.topk = topk


def kv_bf16(on):
    """From here on, every key and value that the attention of the model
    reads is rounded to bf16 first (on), or not: the attention of
    transformers through ALL_ATTENTION_FUNCTIONS (every family here
    computes it with "sdpa")."""
    from transformers.modeling_utils import ALL_ATTENTION_FUNCTIONS
    if not hasattr(kv_bf16, "plain"):
        kv_bf16.plain = ALL_ATTENTION_FUNCTIONS["sdpa"]
    plain = kv_bf16.plain

    def rounded(module, query, key, value, *a, **kw):
        key = key.to(torch.bfloat16).to(query.dtype)
        value = value.to(torch.bfloat16).to(query.dtype)
        return plain(module, query, key, value, *a, **kw)

    ALL_ATTENTION_FUNCTIONS["sdpa"] = rounded if on else plain


# ------------------------------------------------------------ the families


def build(kind, cfg):
    """The model of transformers for a preset, and its config.json."""
    import transformers as tf
    if kind in ("gemma4", "gemma4_unified"):
        if kind == "gemma4":
            conf = tf.Gemma4TextConfig(**cfg)
            model = tf.Gemma4ForCausalLM(conf)
            arch, text_type = "Gemma4ForConditionalGeneration", "gemma4_text"
        else:
            c12 = {k: v for k, v in cfg.items() if k not in (
                "hidden_size_per_layer_input", "vocab_size_per_layer_input", "enable_moe_block",
                "num_experts", "top_k_experts", "moe_intermediate_size")}
            conf = tf.Gemma4UnifiedTextConfig(**c12)
            model = tf.Gemma4UnifiedForCausalLM(conf)
            arch, text_type = "Gemma4UnifiedForConditionalGeneration", "gemma4_unified_text"
        text = dict(cfg)
        text["model_type"] = text_type
        config = {"architectures": [arch], "model_type": kind, "dtype": "bfloat16",
                  "eos_token_id": [1, 106], "tie_word_embeddings": True, "text_config": text}
        prefix = "model.language_model."
        return model, config, prefix
    if kind in ("glm_moe_dsa", "deepseek_v32", "deepseek_v3"):
        skip = ()
        if kind == "glm_moe_dsa":
            conf = tf.GlmMoeDsaConfig(**cfg)
            model = tf.GlmMoeDsaForCausalLM(conf)
            arch = "GlmMoeDsaForCausalLM"
        elif kind == "deepseek_v32":
            conf = tf.DeepseekV32Config(**cfg)
            model = tf.DeepseekV32ForCausalLM(conf)
            arch = "DeepseekV32ForCausalLM"
        else:
            skip = ("index_topk", "index_head_dim", "index_n_heads")
            conf = tf.DeepseekV3Config(**{k: v for k, v in cfg.items() if k not in skip})
            model = tf.DeepseekV3ForCausalLM(conf)
            arch = "DeepseekV3ForCausalLM"
        config = {k: v for k, v in cfg.items() if k not in skip}
        config.update({"architectures": [arch], "model_type": kind, "dtype": "bfloat16",
                       "eos_token_id": [1, 2], "pad_token_id": 0})
        for key in ("indexer_types", "mlp_layer_types"):
            if getattr(conf, key, None) is not None:
                config[key] = list(getattr(conf, key))
        return model, config, "model."
    if kind == "qwen3_5":
        conf = tf.Qwen3_5TextConfig(**cfg)
        model = tf.Qwen3_5ForCausalLM(conf)
        text = dict(cfg)
        text.update({"model_type": "qwen3_5_text", "attn_output_gate": True, "full_attention_interval": 4,
                     "dtype": "bfloat16"})
        config = {"architectures": ["Qwen3_5ForConditionalGeneration"], "model_type": "qwen3_5",
                  "tie_word_embeddings": cfg.get("tie_word_embeddings", False), "text_config": text,
                  "image_token_id": cfg["vocab_size"] - 2}
        return model, config, "model.language_model."
    if kind == "muse_glimmer":
        vision = dict(hidden_size=16, intermediate_size=32, num_hidden_layers=1, num_attention_heads=2,
                      layer_types=["full_attention"])
        conf = tf.MuseGlimmerConfig(text_config=dict(cfg), vision_config=vision, out_hidden_size=16,
                                    projector_hidden_size=16)
        model = tf.MuseGlimmerForConditionalGeneration(conf)
        text = conf.text_config.to_dict()
        text = {k: v for k, v in text.items() if k in cfg or k in ("layer_types", "layer_rope_theta")}
        text["model_type"] = "muse_glimmer_text"
        config = {"architectures": ["MuseGlimmerForConditionalGeneration"], "model_type": kind,
                  "dtype": "bfloat16", "text_config": text}
        return model, config, "model."
    if kind in ("llama", "mistral", "qwen2", "qwen3", "glm4_moe"):
        classes = {"llama": ("LlamaConfig", "LlamaForCausalLM"), "mistral": ("MistralConfig", "MistralForCausalLM"),
                   "qwen2": ("Qwen2Config", "Qwen2ForCausalLM"), "qwen3": ("Qwen3Config", "Qwen3ForCausalLM"),
                   "glm4_moe": ("Glm4MoeConfig", "Glm4MoeForCausalLM")}[kind]
        conf = getattr(tf, classes[0])(**cfg)
        model = getattr(tf, classes[1])(conf)
        config = dict(cfg)
        config.update({"architectures": [classes[1]], "model_type": kind, "dtype": "bfloat16"})
        return model, config, "model."
    raise SystemExit(f"hf_model.py: unknown kind {kind}")


def file_name(kind, name, prefix):
    """The name of a tensor in the checkpoints of the family: the state
    of the text model is model.NAME; the checkpoints of Gemma 4 have
    model.language_model.NAME."""
    if name.startswith("model."):
        return prefix + name[len("model."):]
    return name


def main():
    args = sys.argv[1:]
    if "--list" in args:
        print("\n".join(PRESETS))
        return 0
    if len(args) < 2:
        print(__doc__)
        return 2
    preset, out = args[0], args[1]

    def opt(name, default):
        return args[args.index(name) + 1] if name in args else default

    seed = int(opt("--seed", "1"))
    ntok = int(opt("--tokens", "10"))
    prompt = [int(t) for t in opt("--prompt", "2,5,9,100,7,3,44,45,46,47,48,49,50,51").replace(",", " ").split()]
    use_fp8 = "--fp8" in args
    parts = int(opt("--parts", "1"))
    ftype = "F32" if "--f32" in args else "F16" if "--f16" in args else "BF16"
    per_expert = use_fp8 or "--per-expert" in args
    if preset not in PRESETS:
        raise SystemExit(f"hf_model.py: no preset {preset} (--list names them)")
    kind, cfg = PRESETS[preset]
    if "--vocab" in args:
        # (a vocabulary of another size, for a tokenizer's ids)
        cfg = dict(cfg, vocab_size=int(opt("--vocab", "0")))
        if "vocab_size_per_layer_input" in cfg:
            cfg["vocab_size_per_layer_input"] = cfg["vocab_size"]
    earliest_topk()
    torch.manual_seed(seed)
    model, config, prefix = build(kind, cfg)
    model = model.eval().float()
    randomize(model, seed)

    gguf_type = opt("--gguf", "")
    if gguf_type:
        return main_gguf(kind, model, config, out, gguf_type, prompt, ntok)

    # every weight to the type of the file, in the model too
    tensors = []
    state = model.state_dict()
    tied = config.get("tie_word_embeddings", False) or config.get("text_config", {}).get("tie_word_embeddings", False)
    new_state = {}
    items = []
    for name, t in state.items():
        if not t.dtype.is_floating_point:
            continue
        a = t.detach().numpy().astype(np.float32)
        if per_expert and name.endswith("mlp.experts.gate_up_proj"):
            # every expert as tensors of its own
            stem = name[:-len("gate_up_proj")]
            half = a.shape[1] // 2
            for e in range(a.shape[0]):
                items.append((f"{stem}{e}.gate_proj.weight", a[e, :half], (name, e, slice(0, half))))
                items.append((f"{stem}{e}.up_proj.weight", a[e, half:], (name, e, slice(half, None))))
        elif per_expert and name.endswith("mlp.experts.down_proj"):
            stem = name[:-len("down_proj")]
            for e in range(a.shape[0]):
                items.append((f"{stem}{e}.down_proj.weight", a[e], (name, e, slice(None))))
        else:
            items.append((name, a, None))
    packed = {}
    for name, a, into in items:
        if name == "lm_head.weight" and tied:
            continue
        if ".vision_" in name or "model.vision" in name:
            # the model of images: not in the file
            new_state[name] = torch.from_numpy(a.copy())
            continue
        fname = file_name(kind, name, prefix)
        is_matrix = a.ndim == 2 and name.endswith(".weight") and "embed_tokens" not in name \
            and "lm_head" not in name and "norm" not in name and "gate.weight" not in name \
            and "weights_proj" not in name and "router" not in name
        if use_fp8 and is_matrix:
            q, scale, back = fp8_quantize(a)
            tensors.append((fname, "F8_E4M3", a.shape, q.tobytes()))
            tensors.append((fname + "_scale_inv", "F32", scale.shape, scale.tobytes()))
            a = back
        elif ftype == "F32" or name.endswith("e_score_correction_bias"):
            tensors.append((fname, "F32", a.shape, a.tobytes()))
        elif ftype == "F16":
            a = a.astype(np.float16).astype(np.float32)
            tensors.append((fname, "F16", a.shape, a.astype(np.float16).tobytes()))
        else:
            a = bf16_round(a)
            tensors.append((fname, "BF16", a.shape, bf16_bytes(a)))
        if into is None:
            new_state[name] = torch.from_numpy(a.copy())
        else:
            whole, e, rows = into
            if whole not in packed:
                packed[whole] = state[whole].detach().numpy().astype(np.float32).copy()
            packed[whole][e, rows] = a
    for whole, a in packed.items():
        new_state[whole] = torch.from_numpy(a)
    if per_expert:
        # a layer behind the last, which no reader of the model wants
        nl = config.get("num_hidden_layers", 0)
        extra = bf16_round(np.ones(4, dtype=np.float32))
        tensors.append((f"{prefix}layers.{nl}.input_layernorm.weight", "BF16", extra.shape, bf16_bytes(extra)))
    if tied:
        new_state["lm_head.weight"] = new_state["model.embed_tokens.weight"]
    missing = model.load_state_dict(new_state, strict=False)
    bad = [k for k in missing.missing_keys if "inv_freq" not in k and "embed_scale" not in k]
    if bad or missing.unexpected_keys:
        raise SystemExit(f"hf_model.py: the state does not load: {bad} {missing.unexpected_keys}")

    os.makedirs(out, exist_ok=True)
    with open(os.path.join(out, "config.json"), "w") as f:
        json.dump(config, f, indent=1)
    if parts <= 1:
        write_safetensors(os.path.join(out, "model.safetensors"), tensors)
    else:
        for k in range(parts):
            part = tensors[k::parts]
            write_safetensors(os.path.join(out, f"model-{k + 1:05d}-of-{parts:05d}.safetensors"), part)

    latent = kind in ("glm_moe_dsa", "deepseek_v32", "deepseek_v3")
    references(model, out, prompt, ntok, latent)
    return 0


def main_gguf(kind, model, config, out, gguf_type, prompt, ntok):
    """The model as a GGUF file (gguf_model.py) and its reference."""
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    from gguf_model import gguf_file
    state = model.state_dict()
    fstate = {k: t.detach().numpy().astype(np.float32) for k, t in state.items() if t.dtype.is_floating_point}
    os.makedirs(out, exist_ok=True)
    back = gguf_file(kind, config.get("text_config", config), fstate, os.path.join(out, "model.gguf"), gguf_type)
    new_state = {k: torch.from_numpy(np.ascontiguousarray(v)) for k, v in back.items()}
    if "lm_head.weight" not in back and "lm_head.weight" in state:
        new_state["lm_head.weight"] = new_state["model.embed_tokens.weight"]
    for k, t in state.items():
        if k not in new_state and t.dtype.is_floating_point:
            new_state[k] = t
    missing = model.load_state_dict(new_state, strict=False)
    if missing.unexpected_keys:
        raise SystemExit(f"hf_model.py: the state does not load: {missing.unexpected_keys}")
    references(model, out, prompt, ntok, False)
    return 0


def references(model, out, prompt, ntok, latent):
    """trace.txt and logits.f32, and with the keys and values rounded to
    bf16 trace-kv16.txt and logits-kv16.f32 (the same for latent
    attention)."""
    # the prompt, then the greedy tokens: every time the whole sequence;
    # with the keys and values as they are, and rounded to bf16
    for kv16, suffix in ((False, ""), (True, "-kv16")):
        kv_bf16(kv16 and not latent)
        ids = list(prompt)
        gen = []
        with torch.no_grad():
            while len(gen) < ntok:
                logits = model(input_ids=torch.tensor([ids])).logits[0].float().numpy()
                nxt = int(np.argmax(logits[-1]))
                gen.append(nxt)
                if len(gen) < ntok:
                    ids.append(nxt)
        lines = []
        for p in range(len(ids)):
            top = float(logits[p].max())
            lines.append(f"pos {p} in {ids[p]} out {int(np.argmax(logits[p]))} top {int(top * 1e6)}")
        lines.append(" ".join(str(t) for t in gen))
        with open(os.path.join(out, "trace" + suffix + ".txt"), "w") as f:
            f.write("\n".join(lines) + "\n")
        logits[-1].astype(np.float32).tofile(os.path.join(out, "logits" + suffix + ".f32"))
    kv_bf16(False)


if __name__ == "__main__":
    sys.exit(main())
