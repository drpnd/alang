// The LLM library (lib/llm): Gemma 4 for the engine: E2B, E4B, 12B,
// 26B-A4B and 31B (model_type gemma4, gemma4_unified).
//
// A layer: x = x + norm(attention(norm(x))); x = x + norm(mlp(norm(x)));
// then, in E2B and E4B, the per-layer input; then the layer's scalar.
//
//   attention   query heads of head_dim (the local layers, which see the
//               last sliding_window positions) or global_head_dim (the
//               global layers); every head of q and k gets a norm with
//               weights and its rotation (the global layers turn the
//               first quarter of the pairs, at the frequencies of the
//               whole head), every head of v a norm without weights; no
//               scale on the scores
//   k = v       12B, 26B, 31B (attention_k_eq_v): a global layer has no
//               v matrix, its values are the keys as k_proj gave them;
//               and it has its own number of key heads
//               (num_global_key_value_heads)
//   shared      E2B, E4B (num_kv_shared_layers): the last layers take the
//               keys and values of the last layer of their kind before
//               them, and have no k and v of their own; in E2B their MLP
//               is twice as wide (the shapes of the tensors say so)
//   per layer   E2B, E4B (hidden_size_per_layer_input): a second, small
//               embedding of the token and a projection of its first
//               embedding give every layer an input of its own (ffn.al)
//   experts     26B-A4B (enable_moe_block): beside the MLP, the best
//               top_k_experts of num_experts small MLPs (ffn.al)
//
// The tensors are those of the checkpoints of Hugging Face
// (model.language_model.layers.I. ...).  Without a config.json the file
// is read as E2B or E4B, by the shapes of its tensors.

let g_nshared: i64 = -1 // the last g_nshared layers share keys and values
                        // (--shared; -1: 18 for E4B, 20 for E2B), when
                        // no config.json says it

// The matrices of the experts of layer li: gate, up and down of every
// expert, one after the other, made ready only when they are used.
fn gemma4_experts(li: i64) (r: i64) {
    let inter: i64 = g_moe_inter
    let first: i64 = 0
    let e: i64 = 0
    while e < g_ne {
        mut r = nm_layer(li, "experts.gate_up_proj")
        let gm: i64 = mat_part(e * 2 * inter, inter, g_h)
        let um: i64 = mat_part(e * 2 * inter + inter, inter, g_h)
        mut r = nm_layer(li, "experts.down_proj")
        let dm: i64 = mat_part(e * g_h, g_h, inter)
        mut g_mats[gm].lazy = 1
        mut g_mats[um].lazy = 1
        mut g_mats[dm].lazy = 1
        if e == 0 {
            mut first = gm
        }
        mut e = e + 1
    }
    mut r = first
}

fn gemma4_setup() (r: i64) {
    mut g_family = FAM_GEMMA4
    if g_cfg_on == 1 && (cfg_family("gemma4_unified") == 1 || cfg_family("gemma4_unified_text") == 1) {
        // 12B: its template starts an answer with an empty channel of
        // thoughts
        mut g_tpl_hint = 1
    }
    mut r = embed_setup(1)
    mut g_nl = count_layers("input_layernorm.weight")
    mut g_layers = make([Layer], g_nl)
    mut g_act = ACT_GELU
    let hf: f64 = g_h
    mut g_embed_scale = __fsqrt(hf)

    // what the config says, or what the shapes say
    let hd_local: i64 = 0
    let hd_global: i64 = 0
    let nkv: i64 = 0
    let nkv_global: i64 = 0
    let k_eq_v: i64 = 0
    let nshared: i64 = 0
    let theta_l: f64 = 10000.0
    let theta_g: f64 = 1000000.0
    let part_g: f64 = 0.25
    let moe: i64 = 0
    let li: i64 = 0
    if g_cfg_on == 1 {
        if cfg_is("use_bidirectional_attention", "all") == 1 {
            mut r = fail("a model that attends in both directions is not one the engine runs")
        }
        if cfg_is("hidden_activation", "gelu_pytorch_tanh") == 0 && cfg_has("hidden_activation") == 1 {
            mut r = fail("hidden_activation is not gelu_pytorch_tanh")
        }
        mut g_nh = cfg_int("num_attention_heads", 8)
        mut nkv = cfg_int("num_key_value_heads", 4)
        mut hd_local = cfg_int("head_dim", 256)
        mut hd_global = cfg_int("global_head_dim", 512)
        mut k_eq_v = cfg_bool("attention_k_eq_v", 0)
        mut nkv_global = nkv
        if k_eq_v == 1 {
            mut nkv_global = cfg_int("num_global_key_value_heads", nkv)
        }
        mut nshared = cfg_int("num_kv_shared_layers", 0)
        mut g_window = cfg_int("sliding_window", 512)
        mut g_eps = cfg_f64("rms_norm_eps", 0.000001)
        mut g_softcap = cfg_f64("final_logit_softcapping", 0.0)
        mut g_pd = cfg_int("hidden_size_per_layer_input", 0)
        mut moe = cfg_bool("enable_moe_block", 0)
        mut theta_l = cfg_sub_f64("rope_parameters", "sliding_attention", "rope_theta", 10000.0)
        mut theta_g = cfg_sub_f64("rope_parameters", "full_attention", "rope_theta", 1000000.0)
        mut part_g = 1.0
        if cfg_sub_is("rope_parameters", "full_attention", "rope_type", "proportional") == 1 {
            mut part_g = cfg_sub_f64("rope_parameters", "full_attention", "partial_rotary_factor", 1.0)
        }
        if cfg_has("rope_parameters") == 0 {
            mut part_g = 0.25
        }
        if cfg_int("num_hidden_layers", g_nl) != g_nl {
            mut r = fail("config.json and the file differ in the number of layers")
        }
        let nt: i64 = cfg_list_len("layer_types")
        if nt != 0 && nt != g_nl {
            mut r = fail("layer_types of config.json has another length than the layers")
        }
        mut li = 0
        while li < g_nl {
            // every sixth layer is global unless layer_types says which;
            // the last one always
            let full: i64 = 0
            if nt == 0 {
                if (li + 1) % 6 == 0 {
                    mut full = 1
                }
            } else {
                mut full = cfg_list_is("layer_types", li, "full_attention")
            }
            if li == g_nl - 1 {
                mut full = 1
            }
            mut g_layers[li].full = full
            mut li = li + 1
        }
        if g_pd > 0 {
            let pf: f64 = g_pd
            mut g_ple_embed_scale = __fsqrt(pf)
        }
    } else {
        // E2B or E4B by the shapes: the global layers have the larger
        // heads
        mut hd_global = 0
        mut li = 0
        while li < g_nl {
            let hd: i64 = layer_dim(li, "self_attn.q_norm.weight", 0)
            if hd > hd_global {
                mut hd_global = hd
            }
            if li == 0 || hd < hd_local {
                mut hd_local = hd
            }
            mut li = li + 1
        }
        if hd_local < 1 {
            mut r = fail("cannot tell the size of a head")
        }
        mut li = 0
        while li < g_nl {
            let hd: i64 = layer_dim(li, "self_attn.q_norm.weight", 0)
            if hd == hd_global && hd != hd_local {
                mut g_layers[li].full = 1
            }
            mut li = li + 1
        }
        let hd0: i64 = layer_dim(0, "self_attn.q_norm.weight", 0)
        mut g_nh = layer_dim(0, "self_attn.q_proj.weight", 0) / hd0
        mut nkv = layer_dim(0, "self_attn.k_proj.weight", 0) / hd0
        mut nkv_global = nkv
        mut nshared = g_nshared
        if nshared < 0 {
            mut nshared = 20
            if g_h == 2560 {
                mut nshared = 18
            }
        }
        mut g_window = 512
        mut g_eps = 0.000001
        mut g_softcap = 30.0
        mut r = nm_model("per_layer_projection_norm.weight")
        let tp: i64 = find_tensor()
        if tp < 0 {
            mut r = fail_about(g_nm.ptr, " is not in the file (without a config.json only Gemma 4 E2B and E4B are read)")
        }
        mut g_pd = st_dim(tp, 0)
        mut g_ple_embed_scale = 16.0
    }
    if g_nh < 1 {
        mut r = fail("cannot tell the number of heads")
    }
    if nkv < 1 || nkv_global < 1 {
        mut r = fail("cannot tell the number of key and value heads")
    }
    if nshared >= g_nl {
        mut r = fail("the layers that share keys and values (--shared) must be fewer than the layers")
    }
    mut g_nshared = nshared

    // the rotations: local layers turn every pair of a head, global
    // layers a part of the head (the first pairs) at the frequencies of
    // the whole
    let hlf: f64 = hd_local / 2
    let hgf: f64 = hd_global / 2
    let half_g: i64 = i64(part_g * hgf)
    if g_cfg_on == 0 {
        mut half_g = (hd_global / 4) / 2
    }
    let rope_l: i64 = rope_new(ROPE_SPLIT, hd_local / 2, hd_local / 2, hlf, ln64(theta_l))
    let rope_g: i64 = rope_new(ROPE_SPLIT, half_g, hd_global / 2, hgf, ln64(theta_g))

    if g_pd > 0 {
        mut r = nm_model("per_layer_projection_norm.weight")
        mut g_ple_norm = need_f32(g_pd)
        mut r = nm_model("embed_tokens_per_layer.weight")
        let te: i64 = need_any(g_vocab * g_nl * g_pd)
        mut g_ple_embed = st_addr(te)
        mut g_ple_embed_ty = st_type(te)
        mut r = nm_model("per_layer_model_projection.weight")
        mut g_ple_proj = mat_named(g_nl * g_pd, g_h)
        mut g_ple_proj_scale = 1.0 / __fsqrt(hf)
    }
    mut r = nm_model("norm.weight")
    mut g_final_norm = need_f32(g_h)
    if moe == 1 {
        mut g_ne = cfg_int("num_experts", 0)
        mut g_topk = cfg_int("top_k_experts", 0)
        mut g_moe_inter = cfg_int("moe_intermediate_size", 0)
        if g_moe_inter == 0 {
            mut g_moe_inter = cfg_int("expert_intermediate_size", 0)
        }
        if g_ne < 1 || g_topk < 1 || g_topk > g_ne || g_topk > JOB_TASKS || g_moe_inter < 1 {
            mut r = fail("config.json has experts (enable_moe_block) without their numbers")
        }
    }

    let first_shared: i64 = g_nl - nshared
    mut li = 0
    while li < g_nl {
        let full: i64 = g_layers[li].full
        let hd: i64 = hd_local
        let kv: i64 = nkv
        let rp: i64 = rope_l
        if full == 1 {
            mut hd = hd_global
            mut kv = nkv_global
            mut rp = rope_g
        }
        let inter: i64 = layer_dim(li, "mlp.gate_proj.weight", 0)
        mut g_layers[li].att = ATT_STD
        mut g_layers[li].ffn = FFN_MLP
        mut g_layers[li].hd = hd
        mut g_layers[li].nkv = kv
        mut g_layers[li].rope = rp
        mut g_layers[li].head_norm = 1
        mut g_layers[li].v_norm = 1
        mut g_layers[li].att_scale = 1.0
        mut g_layers[li].inter = inter
        mut g_layers[li].q = layer_mat(li, "self_attn.q_proj.weight", g_nh * hd, g_h)
        mut g_layers[li].o = layer_mat(li, "self_attn.o_proj.weight", g_h, g_nh * hd)
        mut g_layers[li].gate = layer_mat(li, "mlp.gate_proj.weight", inter, g_h)
        mut g_layers[li].up = layer_mat(li, "mlp.up_proj.weight", inter, g_h)
        mut g_layers[li].down = layer_mat(li, "mlp.down_proj.weight", g_h, inter)
        mut g_layers[li].n_att_in = layer_vec(li, "input_layernorm.weight", g_h)
        mut g_layers[li].n_att_out = layer_vec(li, "post_attention_layernorm.weight", g_h)
        mut g_layers[li].n_ffn_in = layer_vec(li, "pre_feedforward_layernorm.weight", g_h)
        mut g_layers[li].n_ffn_out = layer_vec(li, "post_feedforward_layernorm.weight", g_h)
        mut g_layers[li].q_norm = layer_vec(li, "self_attn.q_norm.weight", hd)
        if g_pd > 0 {
            mut g_layers[li].ple_gate = layer_mat(li, "per_layer_input_gate.weight", g_pd, g_h)
            mut g_layers[li].ple_proj = layer_mat(li, "per_layer_projection.weight", g_h, g_pd)
            mut g_layers[li].n_ple = layer_vec(li, "post_per_layer_input_norm.weight", g_h)
        }
        // the layer scalar: one value (1 when the file has none)
        mut g_layers[li].scalar = 1.0
        if layer_has(li, "layer_scalar") == 1 {
            let sc: i64 = layer_vec(li, "layer_scalar", 1)
            mut g_layers[li].scalar = view([f32], sc, 1)[0]
        }
        if li < first_shared {
            mut g_layers[li].shared = 0
            mut g_layers[li].kv_src = li
            mut g_layers[li].k = layer_mat(li, "self_attn.k_proj.weight", kv * hd, g_h)
            mut g_layers[li].k_norm = layer_vec(li, "self_attn.k_norm.weight", hd)
            if full == 1 && k_eq_v == 1 {
                mut g_layers[li].k_eq_v = 1
            } else {
                mut g_layers[li].v = layer_mat(li, "self_attn.v_proj.weight", kv * hd, g_h)
            }
        } else {
            // the last layer before the shared ones that is of the same kind
            let src: i64 = first_shared - 1
            while src >= 0 && g_layers[src].full != full {
                mut src = src - 1
            }
            if src < 0 {
                mut r = fail("no layer to take keys and values from")
            }
            mut g_layers[li].shared = 1
            mut g_layers[li].kv_src = src
        }
        if moe == 1 {
            mut g_layers[li].ffn = FFN_GEMMA_MOE
            mut r = nm_layer(li, "router.proj.weight")
            mut g_layers[li].router = mat_keep(mat_named(g_ne, g_h))
            mut g_layers[li].r_scale = layer_vec(li, "router.scale", g_h)
            mut g_layers[li].r_expert = layer_vec(li, "router.per_expert_scale", g_ne)
            mut g_layers[li].n_moe_in = layer_vec(li, "pre_feedforward_layernorm_2.weight", g_h)
            mut g_layers[li].n_mlp_out = layer_vec(li, "post_feedforward_layernorm_1.weight", g_h)
            mut g_layers[li].n_moe_out = layer_vec(li, "post_feedforward_layernorm_2.weight", g_h)
            mut g_layers[li].e_first = gemma4_experts(li)
        }
        mut li = li + 1
    }
    mut r = 0
}
