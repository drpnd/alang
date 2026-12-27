// The LLM library (lib/llm): the plain decoders for the engine: Llama
// (model_type llama: Llama 2 and 3, SmolLM2 and the many models in its
// form), Mistral (mistral), Qwen 2, 3 and 3.5 (qwen2, qwen3, qwen3_5) and
// GLM-4.5 to 4.7 (glm4_moe).
//
// A layer: x = x + attention(norm(x)); x = x + ffn(norm(x)).
//
//   attention   q, k, v and o matrices, with the biases the file has
//               (Qwen 2: q, k, v); heads of head_dim, or of the hidden
//               size over the heads; the scores times 1 / sqrt(head_dim);
//               every pair of a head rotated (GLM-4.5: the first half of
//               the head, partial_rotary_factor); Qwen 3, and GLM-4.5
//               with use_qk_norm, norm the heads of q and k
//   window      Mistral with sliding_window: every layer sees only the
//               last sliding_window positions; Qwen with
//               use_sliding_window: the layers from max_window_layers on
//   rotation    rope_type "default", or "llama3" (Llama 3.1 and later:
//               the slow pairs turn slower by a factor, with a smooth
//               step between)
//   ffn         an MLP with silu (or gelu); GLM-4.5: after the first
//               layers, experts by a sigmoid router and a shared expert,
//               as GLM-5 has them (ffn.al)
//   Qwen 3.5    the layers that layer_types names linear_attention are
//               linear attention (linear.al: Gated DeltaNet, the sizes
//               linear_*), the others attention whose q matrix gives a
//               gate for every head's output beside its query
//               (attn_output_gate); every norm but the gated one of the
//               linear attention multiplies by 1 + its weights (they
//               are kept so); a quarter of a head turns.  The model of
//               images and the layer that predicts a second token (mtp)
//               are left in the file.
//
// config.json is read in the form of transformers 5 (rope_parameters)
// and in the older one (rope_theta, rope_scaling).

// 1 when config.json names a plain decoder.
fn decoder_family() (r: i64) {
    mut r = 0
    if cfg_family("llama") == 1 || cfg_family("mistral") == 1 || cfg_family("qwen2") == 1 || cfg_family("qwen3") == 1 || cfg_family("glm4_moe") == 1 || decoder_qwen35() == 1 {
        mut r = 1
    }
}

// 1 when config.json names Qwen 3.5.
fn decoder_qwen35() (r: i64) {
    mut r = 0
    if cfg_family("qwen3_5") == 1 || cfg_family("qwen3_5_text") == 1 {
        mut r = 1
    }
}

// The n f32 weights at w plus 1 (a norm that multiplies by 1 + w).
fn plus_one(w: i64, n: i64) (r: i64) {
    let v: [f32] = view([f32], w, n)
    let i: i64 = 0
    while i < n {
        mut v[i] = v[i] + 1.0
        mut i = i + 1
    }
    mut r = w
}

// The vector SUFFIX of layer i as n floats, plus 1 when one is 1.
fn layer_norm_w(i: i64, suffix: string, n: i64, one: i64) (r: i64) {
    mut r = layer_vec(i, suffix, n)
    if one == 1 {
        mut r = plus_one(r, n)
    }
}

// The sizes of linear attention (Qwen 3.5) from config.json.
fn decoder_linear_sizes() (r: i64) {
    mut g_ln_nk = cfg_int("linear_num_key_heads", 0)
    mut g_ln_nv = cfg_int("linear_num_value_heads", 0)
    mut g_ln_dk = cfg_int("linear_key_head_dim", 0)
    mut g_ln_dv = cfg_int("linear_value_head_dim", 0)
    mut g_ln_kern = cfg_int("linear_conv_kernel_dim", 4)
    if g_ln_nk < 1 || g_ln_nv < 1 || g_ln_nv % g_ln_nk != 0 || g_ln_dk < 1 || g_ln_dv < 1 || g_ln_kern < 2 {
        mut r = fail("config.json lacks the sizes of the linear attention (linear_num_key_heads, ...)")
    }
    mut g_ln_cd = 2 * g_ln_nk * g_ln_dk + g_ln_nv * g_ln_dv
    mut r = 0
}

// Layer li as linear attention (Qwen 3.5): its tensors.
fn decoder_linear(li: i64) (r: i64) {
    let cd: i64 = g_ln_cd
    let nv: i64 = g_ln_nv
    let kn: i64 = g_ln_kern
    let vd: i64 = nv * g_ln_dv
    mut g_layers[li].att = ATT_LINEAR
    mut g_layers[li].lqkv = layer_mat(li, "linear_attn.in_proj_qkv.weight", cd, g_h)
    mut g_layers[li].lz = layer_mat(li, "linear_attn.in_proj_z.weight", vd, g_h)
    // beta and the fade never 8-bit: a state remembers what they do
    mut g_layers[li].lb = mat_keep(layer_mat(li, "linear_attn.in_proj_b.weight", nv, g_h))
    mut g_layers[li].la = mat_keep(layer_mat(li, "linear_attn.in_proj_a.weight", nv, g_h))
    mut g_layers[li].o = layer_mat(li, "linear_attn.out_proj.weight", g_h, vd)
    // the convolution: cd x 1 x kn in the file, kn vectors of cd here
    let w: [f32] = view([f32], layer_vec(li, "linear_attn.conv1d.weight", cd * kn), cd * kn)
    let wt: [f32] = f32s(kn * cd)
    let c: i64 = 0
    while c < cd {
        let j: i64 = 0
        while j < kn {
            mut wt[j * cd + c] = w[c * kn + j]
            mut j = j + 1
        }
        mut c = c + 1
    }
    mut g_layers[li].lconv = wt.ptr
    let a: [f32] = view([f32], layer_vec(li, "linear_attn.A_log", nv), nv)
    let h: i64 = 0
    while h < nv {
        let al: f64 = a[h]
        mut a[h] = 0.0 - exp64(clamp_exp(al))
        mut h = h + 1
    }
    mut g_layers[li].lneg_a = a.ptr
    mut g_layers[li].ldt = layer_vec(li, "linear_attn.dt_bias", nv)
    mut g_layers[li].lnorm = layer_vec(li, "linear_attn.norm.weight", g_ln_dv)
    mut r = 0
}

// A number of the settings of the rotation: of rope_parameters, else of
// rope_scaling, else of the settings themselves; d when none has it.
fn rope_cfg(key: string, d: f64) (r: f64) {
    let top: f64 = cfg_f64(key, d)
    let old: f64 = cfg_sub_f64("rope_scaling", "", key, top)
    mut r = cfg_sub_f64("rope_parameters", "", key, old)
}

// 1 when the rotation's rope_type (or type) is the text.
fn rope_cfg_is(text: string) (r: i64) {
    mut r = 0
    if cfg_sub_is("rope_parameters", "", "rope_type", text) == 1 || cfg_sub_is("rope_scaling", "", "rope_type", text) == 1 || cfg_sub_is("rope_scaling", "", "type", text) == 1 {
        mut r = 1
    }
}

// 1 when the setting name has a member rope_type or type that is a text
// other than "default".
fn rope_named(name: string) (r: i64) {
    mut r = 0
    let n: i64 = cfg_node(name)
    if n >= 0 {
        let a: i64 = json_member(g_cfg, g_cfg_tape, n, "rope_type")
        if a < 0 {
            mut a = json_member(g_cfg, g_cfg_tape, n, "type")
        }
        if a >= 0 && json_kind(g_cfg_tape, a) == JSON_STRING {
            if json_str_is(g_cfg, g_cfg_tape, a, "default") == 0 {
                mut r = 1
            }
        }
    }
}

// The rotation of a head of which the first rd values turn.
fn decoder_rope(rd: i64) (r: i64) {
    let theta: f64 = rope_cfg("rope_theta", 10000.0)
    let half: i64 = rd / 2
    let den: f64 = half
    if rope_named("rope_parameters") == 0 && rope_named("rope_scaling") == 0 {
        return rope_new(ROPE_SPLIT, half, half, den, ln64(theta))
    }
    if rope_cfg_is("llama3") == 0 {
        mut r = fail("config.json: a rope_type other than default and llama3 is not one the engine has")
    }
    // llama3: pairs slower than a turn in the old context / low turn
    // slower by factor; those faster than a turn in the old context /
    // high stay; between, a smooth step
    let factor: f64 = rope_cfg("factor", 8.0)
    let low: f64 = rope_cfg("low_freq_factor", 1.0)
    let high: f64 = rope_cfg("high_freq_factor", 4.0)
    let old: f64 = rope_cfg("original_max_position_embeddings", 8192.0)
    let two_pi: f64 = 6.283185307179586
    let fr: [f64] = make([f64], half + 1)
    let i: i64 = 0
    while i < half {
        let fi: f64 = i
        let f: f64 = exp64(0.0 - fi / den * ln64(theta))
        let wave: f64 = two_pi / f
        let g: f64 = f
        if wave > old / low {
            mut g = f / factor
        }
        if wave >= old / high && wave <= old / low {
            let smooth: f64 = (old / wave - low) / (high - low)
            mut g = (1.0 - smooth) * g / factor + smooth * g
        }
        mut fr[i] = g
        mut i = i + 1
    }
    mut r = rope_new_freqs(ROPE_SPLIT, half, half, fr.ptr)
}

fn decoder_setup() (r: i64) {
    mut g_family = FAM_DECODER
    let glm4: i64 = cfg_family("glm4_moe")
    let qwen35: i64 = decoder_qwen35()
    let qwen: i64 = 0
    if cfg_family("qwen2") == 1 || cfg_family("qwen3") == 1 || qwen35 == 1 {
        mut qwen = 1
    }
    let gated: i64 = 0
    if qwen35 == 1 {
        mut r = decoder_linear_sizes()
        mut gated = cfg_bool("attn_output_gate", 1)
        // the answer starts with <think>\n (turns_chatml.al)
        mut g_tpl_hint = 2
    }
    mut r = embed_setup(cfg_bool("tie_word_embeddings", 0))
    mut g_nl = cfg_int("num_hidden_layers", 0)
    if g_nl < 1 || layer_has(g_nl - 1, "input_layernorm.weight") == 0 {
        mut r = fail("config.json and the file differ in the number of layers")
    }
    mut g_layers = make([Layer], g_nl)
    mut g_act = ACT_SILU
    if cfg_is("hidden_act", "gelu_pytorch_tanh") == 1 {
        mut g_act = ACT_GELU
    } else if cfg_has("hidden_act") == 1 && cfg_is("hidden_act", "silu") == 0 {
        mut r = fail("hidden_act is neither silu nor gelu_pytorch_tanh")
    }
    mut g_embed_scale = 1.0
    mut g_softcap = 0.0
    mut g_eps = cfg_f64("rms_norm_eps", 0.000001)
    mut g_nh = cfg_int("num_attention_heads", 0)
    if g_nh < 1 {
        mut r = fail("config.json lacks num_attention_heads")
    }
    let nkv: i64 = cfg_int("num_key_value_heads", g_nh)
    let hd: i64 = cfg_int("head_dim", 0)
    if hd < 1 {
        mut hd = layer_dim(0, "self_attn.q_proj.weight", 0) / g_nh / (1 + gated)
    }
    if hd < 2 || nkv < 1 {
        mut r = fail("cannot tell the size of a head")
    }
    // the part of a head that turns
    let part: f64 = rope_cfg("partial_rotary_factor", 0.0)
    if part == 0.0 {
        mut part = 1.0
        if glm4 == 1 {
            mut part = 0.5
        }
    }
    let hdf: f64 = hd
    let rd: i64 = i64(hdf * part)
    if rd < 2 || rd > hd {
        mut r = fail("config.json: partial_rotary_factor leaves nothing of a head to turn")
    }
    let rope: i64 = decoder_rope(rd)
    let scale: f64 = 1.0 / __fsqrt(hdf)
    // the layers that see a window only
    let win: i64 = cfg_int("sliding_window", 0)
    let win_from: i64 = g_nl
    if win > 0 {
        if cfg_family("mistral") == 1 {
            mut win_from = 0
        } else if qwen == 1 && cfg_bool("use_sliding_window", 0) == 1 {
            mut win_from = cfg_int("max_window_layers", g_nl)
        }
        mut g_window = win
    }
    let ntypes: i64 = cfg_list_len("layer_types")
    let head_norm: i64 = cfg_family("qwen3")
    if qwen35 == 1 {
        mut head_norm = 1
    }
    if glm4 == 1 {
        mut head_norm = cfg_bool("use_qk_norm", 0)
    }
    // the experts of GLM-4.5
    let first_k: i64 = g_nl
    let shared_n: i64 = 1
    if glm4 == 1 {
        mut g_ne = cfg_int("n_routed_experts", 0)
        mut g_topk = cfg_int("num_experts_per_tok", 0)
        mut g_moe_inter = cfg_int("moe_intermediate_size", 0)
        mut g_route_scale = cfg_f64("routed_scaling_factor", 1.0)
        mut g_route_norm = cfg_bool("norm_topk_prob", 1)
        mut g_route_groups = cfg_int("n_group", 1)
        mut g_route_top_groups = cfg_int("topk_group", 1)
        mut shared_n = cfg_int("n_shared_experts", 1)
        mut first_k = cfg_int("first_k_dense_replace", 1)
        if g_ne > 0 {
            if g_topk < 1 || g_topk > g_ne || g_topk > JOB_TASKS || g_moe_inter < 1 || g_route_groups < 1 || g_ne % g_route_groups != 0 || g_route_top_groups < 1 || g_route_top_groups > g_route_groups {
                mut r = fail("config.json has experts without their numbers")
            }
        }
    }
    mut r = nm_model("norm.weight")
    mut g_final_norm = need_f32(g_h)
    if qwen35 == 1 {
        mut g_final_norm = plus_one(g_final_norm, g_h)
    }

    let li: i64 = 0
    while li < g_nl {
        let full: i64 = 1
        if ntypes == g_nl {
            if cfg_list_is("layer_types", li, "sliding_attention") == 1 && win > 0 {
                mut full = 0
            }
        } else if li >= win_from {
            mut full = 0
        }
        mut g_layers[li].scalar = 1.0
        mut g_layers[li].kv_src = li
        mut g_layers[li].n_att_in = layer_norm_w(li, "input_layernorm.weight", g_h, qwen35)
        mut g_layers[li].n_ffn_in = layer_norm_w(li, "post_attention_layernorm.weight", g_h, qwen35)
        if qwen35 == 1 && cfg_list_is("layer_types", li, "linear_attention") == 1 {
            mut r = decoder_linear(li)
        } else {
            mut g_layers[li].att = ATT_STD
            mut g_layers[li].hd = hd
            mut g_layers[li].nkv = nkv
            mut g_layers[li].full = full
            mut g_layers[li].rope = rope
            mut g_layers[li].att_scale = scale
            mut g_layers[li].head_norm = head_norm
            mut g_layers[li].gated = gated
            mut g_layers[li].q = layer_mat(li, "self_attn.q_proj.weight", g_nh * hd * (1 + gated), g_h)
            mut g_layers[li].k = layer_mat(li, "self_attn.k_proj.weight", nkv * hd, g_h)
            mut g_layers[li].v = layer_mat(li, "self_attn.v_proj.weight", nkv * hd, g_h)
            mut g_layers[li].o = layer_mat(li, "self_attn.o_proj.weight", g_h, g_nh * hd)
            mut g_layers[li].q_bias = layer_vec_opt(li, "self_attn.q_proj.bias", g_nh * hd * (1 + gated))
            mut g_layers[li].k_bias = layer_vec_opt(li, "self_attn.k_proj.bias", nkv * hd)
            mut g_layers[li].v_bias = layer_vec_opt(li, "self_attn.v_proj.bias", nkv * hd)
            mut g_layers[li].o_bias = layer_vec_opt(li, "self_attn.o_proj.bias", g_h)
            if head_norm == 1 {
                mut g_layers[li].q_norm = layer_norm_w(li, "self_attn.q_norm.weight", hd, qwen35)
                mut g_layers[li].k_norm = layer_norm_w(li, "self_attn.k_norm.weight", hd, qwen35)
            }
        }
        if layer_has(li, "mlp.gate_proj.bias") == 1 {
            mut r = fail("an MLP with biases (mlp_bias) is not built")
        }
        if g_ne > 0 && li >= first_k {
            let inter: i64 = g_moe_inter * shared_n
            mut g_layers[li].ffn = FFN_DS_MOE
            mut g_layers[li].inter = inter
            mut g_layers[li].gate = layer_mat(li, "mlp.shared_experts.gate_proj.weight", inter, g_h)
            mut g_layers[li].up = layer_mat(li, "mlp.shared_experts.up_proj.weight", inter, g_h)
            mut g_layers[li].down = layer_mat(li, "mlp.shared_experts.down_proj.weight", g_h, inter)
            mut g_layers[li].router = mat_keep(layer_mat(li, "mlp.gate.weight", g_ne, g_h))
            mut g_layers[li].r_bias = layer_vec_opt(li, "mlp.gate.e_score_correction_bias", g_ne)
            if g_layers[li].r_bias == 0 {
                mut g_layers[li].r_bias = __malloc(g_ne * 4 + 64)
            }
            mut g_layers[li].e_first = glm5_experts(li)
        } else {
            let inter: i64 = layer_dim(li, "mlp.gate_proj.weight", 0)
            mut g_layers[li].ffn = FFN_MLP
            mut g_layers[li].inter = inter
            mut g_layers[li].gate = layer_mat(li, "mlp.gate_proj.weight", inter, g_h)
            mut g_layers[li].up = layer_mat(li, "mlp.up_proj.weight", inter, g_h)
            mut g_layers[li].down = layer_mat(li, "mlp.down_proj.weight", g_h, inter)
        }
        mut li = li + 1
    }
    mut r = 0
}
