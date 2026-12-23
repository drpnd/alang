// The LLM library (lib/llm): GLM-5 for the engine (GLM-5, 5.2 and 5.3:
// model_type glm_moe_dsa), and DeepSeek-V3 and V3.2, which it is built
// on (deepseek_v3, deepseek_v32).
//
// A layer: x = x + attention(norm(x)); x = x + ffn(norm(x)).
//
//   attention   latent attention (mla.al): q_a_proj, a norm and q_b_proj
//               give the query heads (qk_nope_head_dim values, then
//               qk_rope_head_dim that are rotated, in pairs);
//               kv_a_proj_with_mqa gives kv_lora_rank values, normed,
//               from which kv_b_proj makes the keys and values of all
//               heads, and qk_rope_head_dim values that are rotated and
//               are the rest of every head's key
//   index       GLM-5 and DeepSeek-V3.2: a token attends to the
//               index_topk positions that the layer's index picks
//               (self_attn.indexer.*).  In GLM-5 only some layers have
//               an index (indexer_types "full"); the others take the
//               positions the last one chose ("shared")
//   ffn         the first layers an MLP of intermediate_size; the others
//               num_experts_per_tok of n_routed_experts experts by a
//               sigmoid router (mlp.gate), and a shared expert (ffn.al)
//
// The checkpoints of GLM-5.3 hold the matrices as fp8 with the scales of
// their blocks (NAME.weight_scale_inv), every expert as tensors of its
// own (mlp.experts.E.gate_proj.weight, ...), in 141 files, and a layer
// more than num_hidden_layers (for predicting two tokens at once), which
// the engine does not read; a model that transformers saved has the
// experts of a layer in two tensors (mlp.experts.gate_up_proj and
// down_proj).  The engine reads both.

// "PREFIX layers.I.mlp.experts.E.SUFFIX" in g_nm.
fn nm_expert(i: i64, e: i64, suffix: string) (r: i64) {
    mut r = nm_layer(i, "mlp.experts.")
    mut r = nm_num(e)
    mut r = nm_add(".")
    mut r = nm_add(suffix)
}

// The matrices of the experts of layer li (gate, up and down of every
// expert, one after the other), made ready only when they are used.
fn glm5_experts(li: i64) (r: i64) {
    let inter: i64 = g_moe_inter
    let first: i64 = 0
    let packed: i64 = layer_has(li, "mlp.experts.gate_up_proj")
    let e: i64 = 0
    while e < g_ne {
        let gm: i64 = 0
        let um: i64 = 0
        let dm: i64 = 0
        if packed == 1 {
            mut r = nm_layer(li, "mlp.experts.gate_up_proj")
            mut gm = mat_part(e * 2 * inter, inter, g_h)
            mut um = mat_part(e * 2 * inter + inter, inter, g_h)
            mut r = nm_layer(li, "mlp.experts.down_proj")
            mut dm = mat_part(e * g_h, g_h, inter)
        } else {
            mut r = nm_expert(li, e, "gate_proj.weight")
            mut gm = mat_named(inter, g_h)
            mut r = nm_expert(li, e, "up_proj.weight")
            mut um = mat_named(inter, g_h)
            mut r = nm_expert(li, e, "down_proj.weight")
            mut dm = mat_named(g_h, inter)
        }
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

fn glm5_setup() (r: i64) {
    mut g_family = FAM_GLM5
    let glm: i64 = cfg_family("glm_moe_dsa")
    let v32: i64 = cfg_family("deepseek_v32")
    mut r = embed_setup(cfg_bool("tie_word_embeddings", 0))
    mut g_nl = cfg_int("num_hidden_layers", 0)
    if g_nl < 1 || layer_has(g_nl - 1, "input_layernorm.weight") == 0 {
        mut r = fail("config.json and the file differ in the number of layers")
    }
    mut g_layers = make([Layer], g_nl)
    mut g_act = ACT_SILU
    if cfg_has("hidden_act") == 1 && cfg_is("hidden_act", "silu") == 0 {
        mut r = fail("hidden_act is not silu")
    }
    mut g_embed_scale = 1.0
    mut g_softcap = 0.0
    mut g_eps = cfg_f64("rms_norm_eps", 0.00001)
    mut g_nh = cfg_int("num_attention_heads", 0)
    mut g_q_rank = cfg_int("q_lora_rank", 0)
    mut g_kv_rank = cfg_int("kv_lora_rank", 0)
    mut g_nope = cfg_int("qk_nope_head_dim", 0)
    mut g_rope_dim = cfg_int("qk_rope_head_dim", 0)
    mut g_vd = cfg_int("v_head_dim", 0)
    if g_nh < 1 || g_kv_rank < 1 || g_nope < 1 || g_rope_dim < 2 || g_vd < 1 || g_rope_dim % 2 != 0 {
        mut r = fail("config.json lacks the sizes of latent attention")
    }
    if cfg_has("rope_parameters") == 1 && cfg_sub_is("rope_parameters", "", "rope_type", "default") == 0 {
        mut r = fail("a rope_type other than default is not one the engine has")
    }
    let theta: f64 = cfg_sub_f64("rope_parameters", "", "rope_theta", cfg_f64("rope_theta", 10000.0))
    let rhalf: f64 = g_rope_dim / 2
    let split: i64 = rope_new(ROPE_SPLIT, g_rope_dim / 2, g_rope_dim / 2, rhalf, ln64(theta))
    let pairs: i64 = rope_new(ROPE_PAIRS, g_rope_dim / 2, g_rope_dim / 2, rhalf, ln64(theta))
    mut g_mla_rope = pairs
    if glm == 0 && cfg_bool("rope_interleave", 1) == 0 {
        mut g_mla_rope = split
    }
    // the index
    let indexed: i64 = 0
    if glm == 1 || v32 == 1 {
        mut indexed = 1
        mut g_idx_heads = cfg_int("index_n_heads", 0)
        mut g_idx_hd = cfg_int("index_head_dim", 0)
        mut g_idx_topk = cfg_int("index_topk", 0)
        if g_idx_heads < 1 || g_idx_hd < g_rope_dim || g_idx_topk < 1 || g_q_rank < 1 {
            mut r = fail("config.json lacks the sizes of the index")
        }
        mut g_idx_rope = split
        if glm == 1 {
            mut g_idx_rope = pairs
        }
    }
    let qhf: f64 = g_nope + g_rope_dim
    let scale: f64 = 1.0 / __fsqrt(qhf)

    // the experts
    mut g_ne = cfg_int("n_routed_experts", 0)
    mut g_topk = cfg_int("num_experts_per_tok", 0)
    mut g_moe_inter = cfg_int("moe_intermediate_size", 0)
    mut g_route_scale = cfg_f64("routed_scaling_factor", 1.0)
    mut g_route_norm = cfg_bool("norm_topk_prob", 1)
    mut g_route_groups = cfg_int("n_group", 1)
    mut g_route_top_groups = cfg_int("topk_group", 1)
    let shared_n: i64 = cfg_int("n_shared_experts", 1)
    let first_k: i64 = cfg_int("first_k_dense_replace", 3)
    let nmlp: i64 = cfg_list_len("mlp_layer_types")
    if g_ne > 0 {
        if g_topk < 1 || g_topk > g_ne || g_topk > JOB_TASKS || g_moe_inter < 1 || g_route_groups < 1 || g_ne % g_route_groups != 0 || g_route_top_groups < 1 || g_route_top_groups > g_route_groups {
            mut r = fail("config.json has experts without their numbers")
        }
        if g_topk > g_route_top_groups * (g_ne / g_route_groups) {
            mut r = fail("config.json: more experts a token than the chosen groups hold")
        }
    }
    mut r = nm_model("norm.weight")
    mut g_final_norm = need_f32(g_h)

    let ntypes: i64 = cfg_list_len("indexer_types")
    let freq: i64 = cfg_int("index_topk_freq", 1)
    let offset: i64 = cfg_int("index_skip_topk_offset", 2)
    if freq < 1 {
        mut freq = 1
    }
    let have_index: i64 = 0
    let li: i64 = 0
    while li < g_nl {
        mut g_layers[li].att = ATT_MLA
        mut g_layers[li].scalar = 1.0
        mut g_layers[li].att_scale = scale
        mut g_layers[li].n_att_in = layer_vec(li, "input_layernorm.weight", g_h)
        mut g_layers[li].n_ffn_in = layer_vec(li, "post_attention_layernorm.weight", g_h)
        if g_q_rank > 0 {
            mut g_layers[li].qa = layer_mat(li, "self_attn.q_a_proj.weight", g_q_rank, g_h)
            mut g_layers[li].qa_norm = layer_vec(li, "self_attn.q_a_layernorm.weight", g_q_rank)
            mut g_layers[li].qb = layer_mat(li, "self_attn.q_b_proj.weight", g_nh * (g_nope + g_rope_dim), g_q_rank)
        } else {
            mut g_layers[li].qb = layer_mat(li, "self_attn.q_proj.weight", g_nh * (g_nope + g_rope_dim), g_h)
        }
        mut g_layers[li].kva = layer_mat(li, "self_attn.kv_a_proj_with_mqa.weight", g_kv_rank + g_rope_dim, g_h)
        mut g_layers[li].kva_norm = layer_vec(li, "self_attn.kv_a_layernorm.weight", g_kv_rank)
        // kv_b_proj: split into the two matrices of the engine when the
        // workers run (mla_ready)
        let kvb: i64 = layer_mat(li, "self_attn.kv_b_proj.weight", g_nh * (g_nope + g_vd), g_kv_rank)
        mut g_mats[kvb].lazy = 1
        mut g_layers[li].vb = kvb
        mut g_layers[li].o = layer_mat(li, "self_attn.o_proj.weight", g_h, g_nh * g_vd)
        mut g_layers[li].q_bias = layer_vec_opt(li, "self_attn.q_a_proj.bias", g_q_rank)
        mut g_layers[li].o_bias = layer_vec_opt(li, "self_attn.o_proj.bias", g_h)
        if g_layers[li].q_bias != 0 || layer_has(li, "self_attn.kv_a_proj_with_mqa.bias") == 1 {
            mut r = fail("latent attention with biases (attention_bias) is not built")
        }
        if indexed == 1 {
            // "full": an index of its own; "shared": the positions of the
            // last index
            let full: i64 = 1
            if glm == 1 {
                if ntypes == g_nl {
                    mut full = cfg_list_is("indexer_types", li, "full")
                } else {
                    let k: i64 = li - offset + 1
                    if k < 0 {
                        mut k = 0
                    }
                    if k % freq != 0 {
                        mut full = 0
                    }
                }
            }
            if full == 1 {
                mut have_index = 1
                mut g_layers[li].idx = 1
                mut g_layers[li].iq = layer_mat(li, "self_attn.indexer.wq_b.weight", g_idx_heads * g_idx_hd, g_q_rank)
                mut g_layers[li].ik = layer_mat(li, "self_attn.indexer.wk.weight", g_idx_hd, g_h)
                mut g_layers[li].iw = mat_keep(layer_mat(li, "self_attn.indexer.weights_proj.weight", g_idx_heads, g_h))
                mut g_layers[li].ik_norm = layer_vec(li, "self_attn.indexer.k_norm.weight", g_idx_hd)
                mut g_layers[li].ik_bias = layer_vec(li, "self_attn.indexer.k_norm.bias", g_idx_hd)
            } else {
                if have_index == 0 {
                    mut r = fail("config.json: a layer shares the positions of an index before any layer has one")
                }
                mut g_layers[li].idx = 2
            }
        }
        // the feed-forward part
        let sparse: i64 = 0
        if g_ne > 0 {
            if nmlp == g_nl {
                mut sparse = cfg_list_is("mlp_layer_types", li, "sparse")
            } else if li >= first_k {
                mut sparse = 1
            }
        }
        if sparse == 0 {
            let inter: i64 = layer_dim(li, "mlp.gate_proj.weight", 0)
            mut g_layers[li].ffn = FFN_MLP
            mut g_layers[li].inter = inter
            mut g_layers[li].gate = layer_mat(li, "mlp.gate_proj.weight", inter, g_h)
            mut g_layers[li].up = layer_mat(li, "mlp.up_proj.weight", inter, g_h)
            mut g_layers[li].down = layer_mat(li, "mlp.down_proj.weight", g_h, inter)
        } else {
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
        }
        mut li = li + 1
    }
    mut r = 0
}
