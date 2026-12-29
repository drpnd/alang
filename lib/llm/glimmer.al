// The LLM library (lib/llm): Muse Glimmer for the engine (model_type
// muse_glimmer: Muse Glimmer 30B and 1.5 30B), from the checkpoints of
// Hugging Face or from a GGUF file (gguf.al).
//
// The embedding of a token gets a norm without weights.  A layer:
// x = x + norm(attention(norm(x))); x = x + norm(mlp(norm(x))).
//
//   attention   query heads and key heads of head_dim; every head of q
//               and of k gets a norm without weights, a query head then
//               times qk_scale_factor; the scores times 1 / sqrt(head_dim);
//               the attention of every head times sigmoid of its gate,
//               which a matrix of its own (gate_proj) gives, before o
//   layers      three of four (layer_types "sliding_attention") see the
//               last sliding_window positions and turn their heads
//               (layer_rope_theta, every pair of a head); every fourth
//               sees all positions and has no rotation at all
//   norms       the four of a layer multiply by 1 + their weights; the
//               two behind the parts have an eps of their own
//               (post_norm_eps); the last norm multiplies by its weights
//   logits      times output_multiplier, then the soft cap
//               (final_logit_softcapping)
//
// A GGUF file of llama.cpp has the norms of the layers as the numbers
// they multiply by (1 + the weights), q_norm and k_norm as weights
// (qk_scale_factor, and 1), and the rows of q and k pair by pair: the
// heads turn pairs of neighbours there (ROPE_PAIRS), and give the same
// scores.  gguf_config says so with "gguf_file" and "rope_interleave".
//
// The model of images (model.vision_tower and the projections after it)
// is left in the file.

fn glimmer_setup() (r: i64) {
    mut g_family = FAM_GLIMMER
    let gg: i64 = cfg_bool("gguf_file", 0)
    mut r = embed_setup(cfg_bool("tie_word_embeddings", 0))
    mut g_nl = cfg_int("num_hidden_layers", 0)
    if g_nl < 1 || layer_has(g_nl - 1, "input_layernorm.weight") == 0 {
        mut r = fail("config.json and the file differ in the number of layers")
    }
    mut g_layers = make([Layer], g_nl)
    mut g_act = ACT_SILU
    if cfg_has("hidden_activation") == 1 && cfg_is("hidden_activation", "silu") == 0 {
        mut r = fail("hidden_activation is not silu")
    }
    mut g_embed_scale = 1.0
    mut g_embed_norm = 1
    mut g_eps = cfg_f64("rms_norm_eps", 0.00001)
    let post_eps: f64 = cfg_f64("post_norm_eps", 0.00000001)
    mut g_softcap = cfg_f64("final_logit_softcapping", 0.0)
    mut g_logit_scale = cfg_f64("output_multiplier", 1.0)
    mut g_nh = cfg_int("num_attention_heads", 0)
    let nkv: i64 = cfg_int("num_key_value_heads", g_nh)
    let hd: i64 = cfg_int("head_dim", 0)
    if g_nh < 1 || nkv < 1 || hd < 2 || hd % 2 != 0 {
        mut r = fail("config.json lacks the sizes of the heads")
    }
    let hdf: f64 = hd
    let scale: f64 = 1.0 / __fsqrt(hdf)
    let qk_scale: f64 = cfg_f64("qk_scale_factor", 3.87)
    mut g_window = cfg_int("sliding_window", 2048)
    if cfg_list_len("layer_types") != g_nl {
        mut r = fail("config.json: layer_types has another length than the layers")
    }
    let kind: i64 = ROPE_SPLIT
    if cfg_bool("rope_interleave", 0) == 1 {
        mut kind = ROPE_PAIRS
    }
    let half: i64 = hd / 2
    let den: f64 = half
    // the layers without a rotation: one that turns no pair
    let none: i64 = rope_new(ROPE_SPLIT, 0, 0, 1.0, 0.0)
    let theta: f64 = cfg_sub_f64("rope_parameters", "", "rope_theta", 500000.0)
    let nthetas: i64 = cfg_list_len("layer_rope_theta")
    let thetas: i64 = cfg_node("layer_rope_theta")
    mut r = nm_model("norm.weight")
    mut g_final_norm = need_f32(g_h)
    let li: i64 = 0
    while li < g_nl {
        let lt: f64 = theta
        if nthetas == g_nl {
            let it: i64 = json_item(g_cfg_tape, thetas, li)
            mut lt = json_f64(g_cfg, g_cfg_tape, it)
        }
        let full: i64 = cfg_list_is("layer_types", li, "full_attention")
        let rope: i64 = none
        if lt > 0.0 {
            mut rope = rope_new(kind, half, half, den, ln64(lt))
        }
        // the norms: 1 + the weights of the checkpoint (as they are in a
        // GGUF file)
        let one: i64 = 1 - gg
        mut g_layers[li].scalar = 1.0
        mut g_layers[li].post_eps = post_eps
        mut g_layers[li].kv_src = li
        mut g_layers[li].n_att_in = layer_norm_w(li, "input_layernorm.weight", g_h, one)
        mut g_layers[li].n_att_out = layer_norm_w(li, "post_attention_layernorm.weight", g_h, one)
        mut g_layers[li].n_ffn_in = layer_norm_w(li, "pre_feedforward_layernorm.weight", g_h, one)
        mut g_layers[li].n_ffn_out = layer_norm_w(li, "post_feedforward_layernorm.weight", g_h, one)
        mut g_layers[li].att = ATT_STD
        mut g_layers[li].hd = hd
        mut g_layers[li].nkv = nkv
        mut g_layers[li].full = full
        mut g_layers[li].rope = rope
        mut g_layers[li].att_scale = scale
        mut g_layers[li].head_norm = 1
        mut g_layers[li].gated = 2
        mut g_layers[li].q = layer_mat(li, "self_attn.q_proj.weight", g_nh * hd, g_h)
        mut g_layers[li].k = layer_mat(li, "self_attn.k_proj.weight", nkv * hd, g_h)
        mut g_layers[li].v = layer_mat(li, "self_attn.v_proj.weight", nkv * hd, g_h)
        mut g_layers[li].g_proj = layer_mat(li, "self_attn.gate_proj.weight", g_nh * hd, g_h)
        mut g_layers[li].o = layer_mat(li, "self_attn.o_proj.weight", g_h, g_nh * hd)
        // the norms of the heads: q times qk_scale_factor, k as it is
        // (a GGUF file has them as weights)
        if layer_has(li, "self_attn.q_norm.weight") == 1 {
            mut g_layers[li].q_norm = layer_vec(li, "self_attn.q_norm.weight", hd)
            mut g_layers[li].k_norm = layer_vec(li, "self_attn.k_norm.weight", hd)
        } else {
            let qn: [f32] = f32s(hd)
            mut r = v_fill(qn, qk_scale)
            mut g_layers[li].q_norm = qn.ptr
            mut g_layers[li].k_norm = 0
        }
        let inter: i64 = layer_dim(li, "mlp.gate_proj.weight", 0)
        mut g_layers[li].ffn = FFN_MLP
        mut g_layers[li].inter = inter
        mut g_layers[li].gate = layer_mat(li, "mlp.gate_proj.weight", inter, g_h)
        mut g_layers[li].up = layer_mat(li, "mlp.up_proj.weight", inter, g_h)
        mut g_layers[li].down = layer_mat(li, "mlp.down_proj.weight", g_h, inter)
        mut li = li + 1
    }
    mut r = 0
}
