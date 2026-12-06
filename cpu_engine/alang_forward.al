// ============================================================
// alang_forward.al — Pure alang Gemma-4 E2B forward pass
// No C/C++, no Python, no libm.
// ============================================================

// === Model config (hardcoded for E2B) ===
let g_hidden: i64 = 1536
let g_num_layers: i64 = 35
let g_num_heads: i64 = 8
let g_num_kv_heads: i64 = 1
let g_ple_dim: i64 = 256
let g_vocab_size: i64 = 262144
let g_inter_size: i64 = 6144
let g_rms_eps: f32 = 0.000001
let g_embed_scale: f32 = 39.1918358845
let g_ple_embed_scale: f32 = 16.0
let g_ple_proj_scale: f32 = 0.0255155182
let g_ple_input_scale: f32 = 0.7071067812
let g_logit_softcapping: f32 = 30.0
let g_num_kv_shared: i64 = 20
let g_layers_per_cycle: i64 = 5
let g_max_pos: i64 = 2048
let g_max_head_dim: i64 = 512

// === File state ===
let g_st_fp: i64 = 0
let g_st_header: i64 = 0
let g_st_data_offset: i64 = 0
let g_ple_offset: i64 = 0

// === Pre-loaded weights ===
let g_embed_tokens: i64 = 0
let g_ple_proj: i64 = 0
let g_ple_norm: i64 = 0
let g_norm: i64 = 0
let g_lm_head: i64 = 0

// === Per-layer weight buffers (reused) ===
let g_w_input_ln: i64 = 0
let g_w_post_attn_ln: i64 = 0
let g_w_pre_ff_ln: i64 = 0
let g_w_post_ff_ln: i64 = 0
let g_w_post_ple_ln: i64 = 0
let g_w_q_proj: i64 = 0
let g_w_k_proj: i64 = 0
let g_w_v_proj: i64 = 0
let g_w_o_proj: i64 = 0
let g_w_q_norm: i64 = 0
let g_w_k_norm: i64 = 0
let g_w_gate: i64 = 0
let g_w_up: i64 = 0
let g_w_down: i64 = 0
let g_w_ple_gate: i64 = 0
let g_w_ple_proj_layer: i64 = 0
let g_layer_scalar: f32 = 0.0

// === KV Cache: [nl][max_pos][nkv * max_hd] ===
let g_kv_k: i64 = 0
let g_kv_v: i64 = 0

// === Workspace ===
let g_x: i64 = 0
let g_normed: i64 = 0
let g_q_buf: i64 = 0
let g_k_buf: i64 = 0
let g_v_buf: i64 = 0
let g_attn_out: i64 = 0
let g_o_out: i64 = 0
let g_mlp_gate: i64 = 0
let g_mlp_up: i64 = 0
let g_mlp_inter: i64 = 0
let g_mlp_out: i64 = 0
let g_ple_ctx: i64 = 0
let g_ple_input: i64 = 0
let g_ple_tok: i64 = 0
let g_ple_g: i64 = 0
let g_ple_proj_out: i64 = 0
let g_logits: i64 = 0
let g_scores: i64 = 0
let g_k_all: i64 = 0
let g_v_all: i64 = 0
let g_k_exp: i64 = 0
let g_v_exp: i64 = 0
let g_residual: i64 = 0

// === String constants (initialized at startup) ===
let g_s_prefix: i64 = 0   // "model.language_model."
let g_s_dot: i64 = 0      // "."

// === String helpers ===
fn strlen(s: i64) (r: i64) {
    let n: i64 = 0
    mut n = 0
    while __byte_load(s, n) != 0 { mut n = n + 1 }
    mut r = n
}

fn strcat(dst: i64, src: i64) {
    let dlen: i64 = 0
    mut dlen = strlen(dst)
    let i: i64 = 0
    mut i = 0
    while __byte_load(src, i) != 0 {
        __byte_store(dst, dlen + i, __byte_load(src, i))
        mut i = i + 1
    }
    __byte_store(dst, dlen + i, 0)
}

fn int_to_str(n: i64) (r: i64) {
    let buf: i64 = 0
    mut buf = __malloc(24)
    let i: i64 = 22
    mut i = 22
    __byte_store(buf, 22, 0)
    if n == 0 {
        __byte_store(buf, 21, 48)
        mut r = buf + 21
        return
    }
    while n > 0 {
        mut i = i - 1
        __byte_store(buf, i, 48 + n % 10)
        mut n = n / 10
    }
    mut r = buf + i
}

// Create a string constant from bytes
fn mkstr(s0: i64, s1: i64, s2: i64, s3: i64, s4: i64, s5: i64, s6: i64, s7: i64) (r: i64) {
    mut r = __malloc(64)
    __byte_store(r, 0, s0)
    __byte_store(r, 1, s1)
    __byte_store(r, 2, s2)
    __byte_store(r, 3, s3)
    __byte_store(r, 4, s4)
    __byte_store(r, 5, s5)
    __byte_store(r, 6, s6)
    __byte_store(r, 7, s7)
    __byte_store(r, 8, 0)
}

// Build full tensor name: "model.language_model.layers.{idx}.{suffix}"
fn tensor_name(idx: i64, suffix: i64) (r: i64) {
    mut r = __malloc(128)
    __byte_store(r, 0, 0)
    strcat(r, g_s_prefix)
    // "layers."
    let ls: i64 = 0
    mut ls = mkstr(108, 97, 121, 101, 114, 115, 46, 0)
    strcat(r, ls)
    let idxs: i64 = 0
    mut idxs = int_to_str(idx)
    strcat(r, idxs)
    __byte_store(r, strlen(r), 46)  // "."
    __byte_store(r, strlen(r), 0)
    strcat(r, suffix)
}

// Load a bf16 scalar from safetensors
fn st_load_scalar(name: i64) (r: f32) {
    let offset: i64 = 0
    mut offset = st_find_tensor(g_st_header, name, g_st_data_offset)
    if offset < 0 {
        mut r = 1.0
        return
    }
    sys_lseek(g_st_fp, offset, 0)
    let buf: i64 = 0
    mut buf = __malloc(2)
    let n: i64 = 0
    mut n = sys_read(g_st_fp, buf, 2)
    if n != 2 {
        mut r = 1.0
        return
    }
    mut r = __mem_load_bf16(buf)
}

// Load weight tensor into pre-allocated f32 buffer
fn st_load_weight(name: i64, dst: i64, count: i64) {
    let offset: i64 = 0
    mut offset = st_find_tensor(g_st_header, name, g_st_data_offset)
    if offset < 0 {
        return
    }
    st_load_bf16_to_f32(g_st_fp, offset, count, dst)
}

// === Get head_dim for a layer ===
fn get_head_dim(layer_idx: i64) (r: i64) {
    let is_full: i64 = 0
    mut is_full = layer_idx % g_layers_per_cycle
    mut is_full = g_layers_per_cycle - 1 - is_full
    if is_full == 0 {
        mut r = 512
    } else {
        mut r = 256
    }
}

// === Is full attention layer? ===
fn is_full_attention(layer_idx: i64) (r: i64) {
    let rem: i64 = 0
    mut rem = layer_idx % g_layers_per_cycle
    mut rem = g_layers_per_cycle - 1 - rem
    if rem == 0 {
        mut r = 1
    } else {
        mut r = 0
    }
}

// === Initialize string constants and buffers ===
fn alang_init() {
    // String constants
    mut g_s_prefix = __malloc(24)
    // "model.language_model."
    __byte_store(g_s_prefix, 0, 109)
    __byte_store(g_s_prefix, 1, 111)
    __byte_store(g_s_prefix, 2, 100)
    __byte_store(g_s_prefix, 3, 101)
    __byte_store(g_s_prefix, 4, 108)
    __byte_store(g_s_prefix, 5, 46)
    __byte_store(g_s_prefix, 6, 108)
    __byte_store(g_s_prefix, 7, 97)
    __byte_store(g_s_prefix, 8, 110)
    __byte_store(g_s_prefix, 9, 103)
    __byte_store(g_s_prefix, 10, 117)
    __byte_store(g_s_prefix, 11, 97)
    __byte_store(g_s_prefix, 12, 103)
    __byte_store(g_s_prefix, 13, 101)
    __byte_store(g_s_prefix, 14, 95)
    __byte_store(g_s_prefix, 15, 109)
    __byte_store(g_s_prefix, 16, 111)
    __byte_store(g_s_prefix, 17, 100)
    __byte_store(g_s_prefix, 18, 101)
    __byte_store(g_s_prefix, 19, 108)
    __byte_store(g_s_prefix, 20, 46)
    __byte_store(g_s_prefix, 21, 0)

    let h: i64 = 0
    mut h = g_hidden
    let nl: i64 = 0
    mut nl = g_num_layers
    let nh: i64 = 0
    mut nh = g_num_heads
    let nkv: i64 = 0
    mut nkv = g_num_kv_heads
    let mhd: i64 = 0
    mut mhd = g_max_head_dim
    let pd: i64 = 0
    mut pd = g_ple_dim
    let inter: i64 = 0
    mut inter = g_inter_size
    let vs: i64 = 0
    mut vs = g_vocab_size
    let mp: i64 = 0
    mut mp = g_max_pos

    // Workspace buffers (use max_head_dim for Q/K/V)
    mut g_x = __malloc(h * 4)
    mut g_normed = __malloc(h * 4)
    mut g_q_buf = __malloc(nh * mhd * 4)
    mut g_k_buf = __malloc(nkv * mhd * 4)
    mut g_v_buf = __malloc(nkv * mhd * 4)
    mut g_attn_out = __malloc(nh * mhd * 4)
    mut g_o_out = __malloc(h * 4)
    mut g_mlp_gate = __malloc(inter * 4)
    mut g_mlp_up = __malloc(inter * 4)
    mut g_mlp_inter = __malloc(inter * 4)
    mut g_mlp_out = __malloc(h * 4)
    mut g_ple_ctx = __malloc(nl * pd * 4)
    mut g_ple_input = __malloc(nl * pd * 4)
    mut g_ple_tok = __malloc(nl * pd * 4)
    mut g_ple_g = __malloc(pd * 4)
    mut g_ple_proj_out = __malloc(h * 4)
    mut g_logits = __malloc(vs * 4)
    mut g_scores = __malloc(nh * mp * 4)
    mut g_k_all = __malloc(mp * nkv * mhd * 4)
    mut g_v_all = __malloc(mp * nkv * mhd * 4)
    mut g_k_exp = __malloc(mp * nh * mhd * 4)
    mut g_v_exp = __malloc(mp * nh * mhd * 4)
    mut g_residual = __malloc(h * 4)

    // Per-layer weight buffers (use max sizes)
    mut g_w_input_ln = __malloc(h * 4)
    mut g_w_post_attn_ln = __malloc(h * 4)
    mut g_w_pre_ff_ln = __malloc(h * 4)
    mut g_w_post_ff_ln = __malloc(h * 4)
    mut g_w_post_ple_ln = __malloc(h * 4)
    mut g_w_q_proj = __malloc(nh * mhd * h * 4)
    mut g_w_k_proj = __malloc(nkv * mhd * h * 4)
    mut g_w_v_proj = __malloc(nkv * mhd * h * 4)
    mut g_w_o_proj = __malloc(h * nh * mhd * 4)
    mut g_w_q_norm = __malloc(mhd * 4)
    mut g_w_k_norm = __malloc(mhd * 4)
    mut g_w_gate = __malloc(inter * h * 4)
    mut g_w_up = __malloc(inter * h * 4)
    mut g_w_down = __malloc(h * inter * 4)
    mut g_w_ple_gate = __malloc(pd * h * 4)
    mut g_w_ple_proj_layer = __malloc(h * pd * 4)

    // KV cache
    mut g_kv_k = __malloc(nl * mp * nkv * mhd * 4)
    mut g_kv_v = __malloc(nl * mp * nkv * mhd * 4)

    // Global weights (NOT loaded here — too large, loaded in alang_load_model)
}

// === Load global model weights ===
// Helper: build "model.language_model." prefix string
fn build_prefix() (r: i64) {
    mut r = __malloc(128)
    __byte_store(r, 0, 109)
    __byte_store(r, 1, 111)
    __byte_store(r, 2, 100)
    __byte_store(r, 3, 101)
    __byte_store(r, 4, 108)
    __byte_store(r, 5, 46)
    __byte_store(r, 6, 108)
    __byte_store(r, 7, 97)
    __byte_store(r, 8, 110)
    __byte_store(r, 9, 103)
    __byte_store(r, 10, 117)
    __byte_store(r, 11, 97)
    __byte_store(r, 12, 103)
    __byte_store(r, 13, 101)
    __byte_store(r, 14, 95)
    __byte_store(r, 15, 109)
    __byte_store(r, 16, 111)
    __byte_store(r, 17, 100)
    __byte_store(r, 18, 101)
    __byte_store(r, 19, 108)
    __byte_store(r, 20, 46)
    __byte_store(r, 21, 0)
}

// Helper: append string fragment to buffer
fn append_str(buf: i64, s0: i64, s1: i64, s2: i64, s3: i64, s4: i64, s5: i64, s6: i64, s7: i64) {
    let dlen: i64 = 0
    mut dlen = strlen(buf)
    if s0 != 0 { __byte_store(buf, dlen, s0) ; mut dlen = dlen + 1 }
    if s1 != 0 { __byte_store(buf, dlen, s1) ; mut dlen = dlen + 1 }
    if s2 != 0 { __byte_store(buf, dlen, s2) ; mut dlen = dlen + 1 }
    if s3 != 0 { __byte_store(buf, dlen, s3) ; mut dlen = dlen + 1 }
    if s4 != 0 { __byte_store(buf, dlen, s4) ; mut dlen = dlen + 1 }
    if s5 != 0 { __byte_store(buf, dlen, s5) ; mut dlen = dlen + 1 }
    if s6 != 0 { __byte_store(buf, dlen, s6) ; mut dlen = dlen + 1 }
    if s7 != 0 { __byte_store(buf, dlen, s7) ; mut dlen = dlen + 1 }
    __byte_store(buf, dlen, 0)
}

// Load PLE embedding offset
fn load_ple_offset() {
    let name: i64 = 0
    mut name = __malloc(64)
    // "model.language_model.embed_tokens_per_layer.weight"
    __byte_store(name, 0, 109)
    __byte_store(name, 1, 111)
    __byte_store(name, 2, 100)
    __byte_store(name, 3, 101)
    __byte_store(name, 4, 108)
    __byte_store(name, 5, 46)
    __byte_store(name, 6, 108)
    __byte_store(name, 7, 97)
    __byte_store(name, 8, 110)
    __byte_store(name, 9, 103)
    __byte_store(name, 10, 117)
    __byte_store(name, 11, 97)
    __byte_store(name, 12, 103)
    __byte_store(name, 13, 101)
    __byte_store(name, 14, 95)
    __byte_store(name, 15, 109)
    __byte_store(name, 16, 111)
    __byte_store(name, 17, 100)
    __byte_store(name, 18, 101)
    __byte_store(name, 19, 108)
    __byte_store(name, 20, 46)
    __byte_store(name, 21, 101)
    __byte_store(name, 22, 109)
    __byte_store(name, 23, 98)
    __byte_store(name, 24, 101)
    __byte_store(name, 25, 100)
    __byte_store(name, 26, 95)
    __byte_store(name, 27, 116)
    __byte_store(name, 28, 111)
    __byte_store(name, 29, 107)
    __byte_store(name, 30, 101)
    __byte_store(name, 31, 110)
    __byte_store(name, 32, 115)
    __byte_store(name, 33, 95)
    __byte_store(name, 34, 112)
    __byte_store(name, 35, 101)
    __byte_store(name, 36, 114)
    __byte_store(name, 37, 95)
    __byte_store(name, 38, 108)
    __byte_store(name, 39, 97)
    __byte_store(name, 40, 121)
    __byte_store(name, 41, 101)
    __byte_store(name, 42, 114)
    __byte_store(name, 43, 46)
    __byte_store(name, 44, 119)
    __byte_store(name, 45, 101)
    __byte_store(name, 46, 105)
    __byte_store(name, 47, 103)
    __byte_store(name, 48, 104)
    __byte_store(name, 49, 116)
    __byte_store(name, 50, 0)
    mut g_ple_offset = st_find_tensor(g_st_header, name, g_st_data_offset)
}

// Load embed_tokens and compute lm_head
fn load_embeddings() {
    // Debug: mark entry
    let dbg3: i64 = 0
    mut dbg3 = __malloc(4)
    __byte_store(dbg3, 0, 88)  // X
    __byte_store(dbg3, 1, 0)
    print_str(dbg3)
    print_nl()
    let h: i64 = 0
    mut h = g_hidden
    let vs: i64 = 0
    mut vs = g_vocab_size
    // Write tensor name directly: "model.language_model.embed_tokens.weight"
    let name: i64 = 0
    mut name = __malloc(64)
    // "model.language_model.embed_tokens.weight"
    __byte_store(name, 0, 109)   // m
    __byte_store(name, 1, 111)   // o
    __byte_store(name, 2, 100)   // d
    __byte_store(name, 3, 101)   // e
    __byte_store(name, 4, 108)   // l
    __byte_store(name, 5, 46)    // .
    __byte_store(name, 6, 108)   // l
    __byte_store(name, 7, 97)    // a
    __byte_store(name, 8, 110)   // n
    __byte_store(name, 9, 103)   // g
    __byte_store(name, 10, 117)  // u
    __byte_store(name, 11, 97)   // a
    __byte_store(name, 12, 103)  // g
    __byte_store(name, 13, 101)  // e
    __byte_store(name, 14, 95)   // _
    __byte_store(name, 15, 109)  // m
    __byte_store(name, 16, 111)  // o
    __byte_store(name, 17, 100)  // d
    __byte_store(name, 18, 101)  // e
    __byte_store(name, 19, 108)  // l
    __byte_store(name, 20, 46)   // .
    __byte_store(name, 21, 101)  // e
    __byte_store(name, 22, 109)  // m
    __byte_store(name, 23, 98)   // b
    __byte_store(name, 24, 101)  // e
    __byte_store(name, 25, 100)  // d
    __byte_store(name, 26, 95)   // _
    __byte_store(name, 27, 116)  // t
    __byte_store(name, 28, 111)  // o
    __byte_store(name, 29, 107)  // k
    __byte_store(name, 30, 101)  // e
    __byte_store(name, 31, 110)  // n
    __byte_store(name, 32, 115)  // s
    __byte_store(name, 33, 46)   // .
    __byte_store(name, 34, 119)  // w
    __byte_store(name, 35, 101)  // e
    __byte_store(name, 36, 105)  // i
    __byte_store(name, 37, 103)  // g
    __byte_store(name, 38, 104)  // h
    __byte_store(name, 39, 116)  // t
    __byte_store(name, 40, 0)    // null terminator
    let esize: i64 = 0
    mut esize = vs * h * 4
    mut g_embed_tokens = __malloc(esize)
    __byte_store(dbg3, 0, 77)  // M
    print_str(dbg3)
    print_int(g_embed_tokens)
    print_nl()
    if g_embed_tokens == 0 {
        return
    }
    st_load_weight(name, g_embed_tokens, vs * h)
    __byte_store(dbg3, 0, 68)  // D
    print_str(dbg3)
    print_int(g_embed_tokens)
    print_nl()
    // Tied weights: lm_head = embed_tokens
    mut g_lm_head = g_embed_tokens
}

// Load ple_proj
fn load_ple_proj() {
    let h: i64 = 0
    mut h = g_hidden
    let nl: i64 = 0
    mut nl = g_num_layers
    let pd: i64 = 0
    mut pd = g_ple_dim
    let name: i64 = 0
    mut name = __malloc(64)
    // "model.language_model.per_layer_model_projection.weight"
    __byte_store(name, 0, 109)
    __byte_store(name, 1, 111)
    __byte_store(name, 2, 100)
    __byte_store(name, 3, 101)
    __byte_store(name, 4, 108)
    __byte_store(name, 5, 46)
    __byte_store(name, 6, 108)
    __byte_store(name, 7, 97)
    __byte_store(name, 8, 110)
    __byte_store(name, 9, 103)
    __byte_store(name, 10, 117)
    __byte_store(name, 11, 97)
    __byte_store(name, 12, 103)
    __byte_store(name, 13, 101)
    __byte_store(name, 14, 95)
    __byte_store(name, 15, 109)
    __byte_store(name, 16, 111)
    __byte_store(name, 17, 100)
    __byte_store(name, 18, 101)
    __byte_store(name, 19, 108)
    __byte_store(name, 20, 46)
    __byte_store(name, 21, 112)
    __byte_store(name, 22, 101)
    __byte_store(name, 23, 114)
    __byte_store(name, 24, 95)
    __byte_store(name, 25, 108)
    __byte_store(name, 26, 97)
    __byte_store(name, 27, 121)
    __byte_store(name, 28, 101)
    __byte_store(name, 29, 114)
    __byte_store(name, 30, 95)
    __byte_store(name, 31, 109)
    __byte_store(name, 32, 111)
    __byte_store(name, 33, 100)
    __byte_store(name, 34, 101)
    __byte_store(name, 35, 108)
    __byte_store(name, 36, 95)
    __byte_store(name, 37, 112)
    __byte_store(name, 38, 114)
    __byte_store(name, 39, 111)
    __byte_store(name, 40, 106)
    __byte_store(name, 41, 101)
    __byte_store(name, 42, 99)
    __byte_store(name, 43, 116)
    __byte_store(name, 44, 105)
    __byte_store(name, 45, 111)
    __byte_store(name, 46, 110)
    __byte_store(name, 47, 46)
    __byte_store(name, 48, 119)
    __byte_store(name, 49, 101)
    __byte_store(name, 50, 105)
    __byte_store(name, 51, 103)
    __byte_store(name, 52, 104)
    __byte_store(name, 53, 116)
    __byte_store(name, 54, 0)
    mut g_ple_proj = __malloc(nl * pd * h * 4)
    st_load_weight(name, g_ple_proj, nl * pd * h)
}

// Load ple_norm
fn load_ple_norm() {
    let pd: i64 = 0
    mut pd = g_ple_dim
    let name: i64 = 0
    mut name = __malloc(64)
    // "model.language_model.per_layer_projection_norm.weight"
    __byte_store(name, 0, 109)
    __byte_store(name, 1, 111)
    __byte_store(name, 2, 100)
    __byte_store(name, 3, 101)
    __byte_store(name, 4, 108)
    __byte_store(name, 5, 46)
    __byte_store(name, 6, 108)
    __byte_store(name, 7, 97)
    __byte_store(name, 8, 110)
    __byte_store(name, 9, 103)
    __byte_store(name, 10, 117)
    __byte_store(name, 11, 97)
    __byte_store(name, 12, 103)
    __byte_store(name, 13, 101)
    __byte_store(name, 14, 95)
    __byte_store(name, 15, 109)
    __byte_store(name, 16, 111)
    __byte_store(name, 17, 100)
    __byte_store(name, 18, 101)
    __byte_store(name, 19, 108)
    __byte_store(name, 20, 46)
    __byte_store(name, 21, 112)
    __byte_store(name, 22, 101)
    __byte_store(name, 23, 114)
    __byte_store(name, 24, 95)
    __byte_store(name, 25, 108)
    __byte_store(name, 26, 97)
    __byte_store(name, 27, 121)
    __byte_store(name, 28, 101)
    __byte_store(name, 29, 114)
    __byte_store(name, 30, 95)
    __byte_store(name, 31, 112)
    __byte_store(name, 32, 114)
    __byte_store(name, 33, 111)
    __byte_store(name, 34, 106)
    __byte_store(name, 35, 101)
    __byte_store(name, 36, 99)
    __byte_store(name, 37, 116)
    __byte_store(name, 38, 105)
    __byte_store(name, 39, 111)
    __byte_store(name, 40, 110)
    __byte_store(name, 41, 95)
    __byte_store(name, 42, 110)
    __byte_store(name, 43, 111)
    __byte_store(name, 44, 114)
    __byte_store(name, 45, 109)
    __byte_store(name, 46, 46)
    __byte_store(name, 47, 119)
    __byte_store(name, 48, 101)
    __byte_store(name, 49, 105)
    __byte_store(name, 50, 103)
    __byte_store(name, 51, 104)
    __byte_store(name, 52, 116)
    __byte_store(name, 53, 0)
    mut g_ple_norm = __malloc(pd * 4)
    st_load_weight(name, g_ple_norm, pd)
}

// Load final norm
fn load_norm() {
    let h: i64 = 0
    mut h = g_hidden
    let name: i64 = 0
    mut name = __malloc(64)
    // "model.language_model.norm.weight"
    __byte_store(name, 0, 109)
    __byte_store(name, 1, 111)
    __byte_store(name, 2, 100)
    __byte_store(name, 3, 101)
    __byte_store(name, 4, 108)
    __byte_store(name, 5, 46)
    __byte_store(name, 6, 108)
    __byte_store(name, 7, 97)
    __byte_store(name, 8, 110)
    __byte_store(name, 9, 103)
    __byte_store(name, 10, 117)
    __byte_store(name, 11, 97)
    __byte_store(name, 12, 103)
    __byte_store(name, 13, 101)
    __byte_store(name, 14, 95)
    __byte_store(name, 15, 109)
    __byte_store(name, 16, 111)
    __byte_store(name, 17, 100)
    __byte_store(name, 18, 101)
    __byte_store(name, 19, 108)
    __byte_store(name, 20, 46)
    __byte_store(name, 21, 110)
    __byte_store(name, 22, 111)
    __byte_store(name, 23, 114)
    __byte_store(name, 24, 109)
    __byte_store(name, 25, 46)
    __byte_store(name, 26, 119)
    __byte_store(name, 27, 101)
    __byte_store(name, 28, 105)
    __byte_store(name, 29, 103)
    __byte_store(name, 30, 104)
    __byte_store(name, 31, 116)
    __byte_store(name, 32, 0)
    mut g_norm = __malloc(h * 4)
    st_load_weight(name, g_norm, h)
}

fn alang_load_model(path: i64) {
    let st_info: i64 = 0
    mut st_info = __malloc(16)
    mut g_st_header = st_open(path, st_info)
    if g_st_header == 0 {
        return
    }
    mut g_st_data_offset = __mem_load(st_info)
    mut g_st_fp = __mem_load(st_info + 8)
    load_ple_offset()
    load_embeddings()
    load_ple_proj()
    load_ple_norm()
    load_norm()
}

fn alang_load_layer_weights(idx: i64) {
    let h: i64 = 0
    mut h = g_hidden
    let nh: i64 = 0
    mut nh = g_num_heads
    let nkv: i64 = 0
    mut nkv = g_num_kv_heads
    let hd: i64 = 0
    mut hd = get_head_dim(idx)
    let pd: i64 = 0
    mut pd = g_ple_dim
    let inter: i64 = 0
    mut inter = g_inter_size

    // Suffix strings
    let s_input_ln: i64 = 0
    mut s_input_ln = mkstr(105, 110, 112, 117, 116, 95, 108, 0) // "input_l"
    strcat(s_input_ln, mkstr(97, 121, 101, 114, 110, 111, 114, 0)) // "ayernor"
    strcat(s_input_ln, mkstr(109, 46, 119, 101, 105, 103, 104, 0)) // "m.weigh"
    strcat(s_input_ln, mkstr(116, 0, 0, 0, 0, 0, 0, 0)) // "t"

    let s_post_attn: i64 = 0
    mut s_post_attn = mkstr(112, 111, 115, 116, 95, 97, 0, 0) // "post_a"
    strcat(s_post_attn, mkstr(116, 116, 101, 110, 116, 105, 111, 0)) // "ttentio"
    strcat(s_post_attn, mkstr(110, 95, 108, 97, 121, 101, 114, 0)) // "n_layer"
    strcat(s_post_attn, mkstr(110, 111, 114, 109, 46, 119, 101, 0)) // "norm.we"
    strcat(s_post_attn, mkstr(105, 103, 104, 116, 0, 0, 0, 0)) // "ight"

    let s_pre_ff: i64 = 0
    mut s_pre_ff = mkstr(112, 114, 101, 95, 102, 101, 101, 0) // "pre_fee"
    strcat(s_pre_ff, mkstr(100, 102, 111, 114, 119, 97, 114, 0)) // "dforwar"
    strcat(s_pre_ff, mkstr(100, 95, 108, 97, 121, 101, 114, 0)) // "d_layer"
    strcat(s_pre_ff, mkstr(110, 111, 114, 109, 46, 119, 101, 0)) // "norm.we"
    strcat(s_pre_ff, mkstr(105, 103, 104, 116, 0, 0, 0, 0)) // "ight"

    let s_post_ff: i64 = 0
    mut s_post_ff = mkstr(112, 111, 115, 116, 95, 102, 101, 0) // "post_fe"
    strcat(s_post_ff, mkstr(101, 100, 102, 111, 114, 119, 97, 0)) // "edforwa"
    strcat(s_post_ff, mkstr(114, 100, 95, 108, 97, 121, 101, 0)) // "rd_laye"
    strcat(s_post_ff, mkstr(114, 110, 111, 114, 109, 46, 119, 0)) // "rnorm.w"
    strcat(s_post_ff, mkstr(101, 105, 103, 104, 116, 0, 0, 0)) // "eight"

    let s_post_ple: i64 = 0
    mut s_post_ple = mkstr(112, 111, 115, 116, 95, 112, 101, 0) // "post_pe"
    strcat(s_post_ple, mkstr(114, 95, 108, 97, 121, 101, 114, 0)) // "r_layer"
    strcat(s_post_ple, mkstr(95, 105, 110, 112, 117, 116, 95, 0)) // "_input_"
    strcat(s_post_ple, mkstr(110, 111, 114, 109, 46, 119, 101, 0)) // "norm.we"
    strcat(s_post_ple, mkstr(105, 103, 104, 116, 0, 0, 0, 0)) // "ight"

    // Load norm weights
    let n: i64 = 0
    mut n = tensor_name(idx, s_input_ln)
    st_load_weight(n, g_w_input_ln, h)
    mut n = tensor_name(idx, s_post_attn)
    st_load_weight(n, g_w_post_attn_ln, h)
    mut n = tensor_name(idx, s_pre_ff)
    st_load_weight(n, g_w_pre_ff_ln, h)
    mut n = tensor_name(idx, s_post_ff)
    st_load_weight(n, g_w_post_ff_ln, h)
    mut n = tensor_name(idx, s_post_ple)
    st_load_weight(n, g_w_post_ple_ln, h)

    // Attention weights
    let s_q: i64 = 0
    mut s_q = mkstr(115, 101, 108, 102, 95, 97, 116, 0) // "self_at"
    strcat(s_q, mkstr(116, 110, 46, 113, 95, 112, 114, 0)) // "tn.q_pr"
    strcat(s_q, mkstr(111, 106, 46, 119, 101, 105, 103, 0)) // "oj.weig"
    strcat(s_q, mkstr(104, 116, 0, 0, 0, 0, 0, 0)) // "ht"
    mut n = tensor_name(idx, s_q)
    st_load_weight(n, g_w_q_proj, nh * hd * h)

    let s_k: i64 = 0
    mut s_k = mkstr(115, 101, 108, 102, 95, 97, 116, 0) // "self_at"
    strcat(s_k, mkstr(116, 110, 46, 107, 95, 112, 114, 0)) // "tn.k_pr"
    strcat(s_k, mkstr(111, 106, 46, 119, 101, 105, 103, 0)) // "oj.weig"
    strcat(s_k, mkstr(104, 116, 0, 0, 0, 0, 0, 0)) // "ht"
    mut n = tensor_name(idx, s_k)
    st_load_weight(n, g_w_k_proj, nkv * hd * h)

    let s_v: i64 = 0
    mut s_v = mkstr(115, 101, 108, 102, 95, 97, 116, 0) // "self_at"
    strcat(s_v, mkstr(116, 110, 46, 118, 95, 112, 114, 0)) // "tn.v_pr"
    strcat(s_v, mkstr(111, 106, 46, 119, 101, 105, 103, 0)) // "oj.weig"
    strcat(s_v, mkstr(104, 116, 0, 0, 0, 0, 0, 0)) // "ht"
    mut n = tensor_name(idx, s_v)
    st_load_weight(n, g_w_v_proj, nkv * hd * h)

    let s_o: i64 = 0
    mut s_o = mkstr(115, 101, 108, 102, 95, 97, 116, 0) // "self_at"
    strcat(s_o, mkstr(116, 110, 46, 111, 95, 112, 114, 0)) // "tn.o_pr"
    strcat(s_o, mkstr(111, 106, 46, 119, 101, 105, 103, 0)) // "oj.weig"
    strcat(s_o, mkstr(104, 116, 0, 0, 0, 0, 0, 0)) // "ht"
    mut n = tensor_name(idx, s_o)
    st_load_weight(n, g_w_o_proj, h * nh * hd)

    let s_qn: i64 = 0
    mut s_qn = mkstr(115, 101, 108, 102, 95, 97, 116, 0) // "self_at"
    strcat(s_qn, mkstr(116, 110, 46, 113, 95, 110, 111, 0)) // "tn.q_no"
    strcat(s_qn, mkstr(114, 109, 46, 119, 101, 105, 103, 0)) // "rm.weig"
    strcat(s_qn, mkstr(104, 116, 0, 0, 0, 0, 0, 0)) // "ht"
    mut n = tensor_name(idx, s_qn)
    st_load_weight(n, g_w_q_norm, hd)

    let s_kn: i64 = 0
    mut s_kn = mkstr(115, 101, 108, 102, 95, 97, 116, 0) // "self_at"
    strcat(s_kn, mkstr(116, 110, 46, 107, 95, 110, 111, 0)) // "tn.k_no"
    strcat(s_kn, mkstr(114, 109, 46, 119, 101, 105, 103, 0)) // "rm.weig"
    strcat(s_kn, mkstr(104, 116, 0, 0, 0, 0, 0, 0)) // "ht"
    mut n = tensor_name(idx, s_kn)
    st_load_weight(n, g_w_k_norm, hd)

    // MLP weights
    let s_gate: i64 = 0
    mut s_gate = mkstr(109, 108, 112, 46, 103, 97, 116, 0) // "mlp.gat"
    strcat(s_gate, mkstr(101, 95, 112, 114, 111, 106, 46, 0)) // "e_proj."
    strcat(s_gate, mkstr(119, 101, 105, 103, 104, 116, 0, 0)) // "weight"
    mut n = tensor_name(idx, s_gate)
    st_load_weight(n, g_w_gate, inter * h)

    let s_up: i64 = 0
    mut s_up = mkstr(109, 108, 112, 46, 117, 112, 95, 0) // "mlp.up_"
    strcat(s_up, mkstr(112, 114, 111, 106, 46, 119, 101, 0)) // "proj.we"
    strcat(s_up, mkstr(105, 103, 104, 116, 0, 0, 0, 0)) // "ight"
    mut n = tensor_name(idx, s_up)
    st_load_weight(n, g_w_up, inter * h)

    let s_down: i64 = 0
    mut s_down = mkstr(109, 108, 112, 46, 100, 111, 119, 0) // "mlp.dow"
    strcat(s_down, mkstr(110, 95, 112, 114, 111, 106, 46, 0)) // "n_proj."
    strcat(s_down, mkstr(119, 101, 105, 103, 104, 116, 0, 0)) // "weight"
    mut n = tensor_name(idx, s_down)
    st_load_weight(n, g_w_down, h * inter)

    // PLE weights
    let s_pgate: i64 = 0
    mut s_pgate = mkstr(112, 101, 114, 95, 108, 97, 121, 0) // "per_lay"
    strcat(s_pgate, mkstr(101, 114, 95, 105, 110, 112, 117, 0)) // "er_inpu"
    strcat(s_pgate, mkstr(116, 95, 103, 97, 116, 101, 46, 0)) // "t_gate."
    strcat(s_pgate, mkstr(119, 101, 105, 103, 104, 116, 0, 0)) // "weight"
    mut n = tensor_name(idx, s_pgate)
    st_load_weight(n, g_w_ple_gate, pd * h)

    let s_pproj: i64 = 0
    mut s_pproj = mkstr(112, 101, 114, 95, 108, 97, 121, 0) // "per_lay"
    strcat(s_pproj, mkstr(101, 114, 95, 112, 114, 111, 106, 0)) // "er_proj"
    strcat(s_pproj, mkstr(101, 99, 116, 105, 111, 110, 46, 0)) // "ection."
    strcat(s_pproj, mkstr(119, 101, 105, 103, 104, 116, 0, 0)) // "weight"
    mut n = tensor_name(idx, s_pproj)
    st_load_weight(n, g_w_ple_proj_layer, h * pd)

    // Layer scalar
    let s_ls: i64 = 0
    mut s_ls = mkstr(108, 97, 121, 101, 114, 95, 115, 0) // "layer_s"
    strcat(s_ls, mkstr(99, 97, 108, 97, 114, 0, 0, 0)) // "calar"
    mut n = tensor_name(idx, s_ls)
    mut g_layer_scalar = st_load_scalar(n)
}

// === PLE computation ===
fn forward_ple(token_id: i64) {
    let h: i64 = 0
    mut h = g_hidden
    let nl: i64 = 0
    mut nl = g_num_layers
    let pd: i64 = 0
    mut pd = g_ple_dim

    // Load PLE token embedding on demand
    let row_offset: i64 = 0
    mut row_offset = g_ple_offset + token_id * nl * pd * 2
    sys_lseek(g_st_fp, row_offset, 0)
    let buf: i64 = 0
    mut buf = __malloc(nl * pd * 2)
    let total: i64 = 0
    mut total = 0
    let target: i64 = 0
    mut target = nl * pd * 2
    while total < target {
        let n: i64 = 0
        mut n = sys_read(g_st_fp, buf + total, target - total)
        if n <= 0 { mut total = target }
        mut total = total + n
    }
    let i: i64 = 0
    mut i = 0
    while i < nl * pd {
        let val: f32 = 0.0
        mut val = __mem_load_bf16(buf + i * 2)
        mut val = val * g_ple_embed_scale
        __mem_store_f32(g_ple_tok + i * 4, val)
        mut i = i + 1
    }

    // ple_ctx = (x @ ple_proj^T) * scale
    matmul_transpose_b(g_x, g_ple_proj, g_ple_ctx, 1, h, nl * pd)
    let i2: i64 = 0
    mut i2 = 0
    while i2 < nl * pd {
        let val: f32 = 0.0
        mut val = __mem_load_f32(g_ple_ctx + i2 * 4)
        mut val = val * g_ple_proj_scale
        __mem_store_f32(g_ple_ctx + i2 * 4, val)
        mut i2 = i2 + 1
    }

    // rmsnorm ple_ctx per layer
    let li: i64 = 0
    mut li = 0
    while li < nl {
        rmsnorm(g_ple_ctx + li * pd * 4, g_ple_norm, g_ple_ctx + li * pd * 4, pd, g_rms_eps)
        mut li = li + 1
    }

    // ple_input = (ple_ctx + ple_tok) * input_scale
    let i3: i64 = 0
    mut i3 = 0
    while i3 < nl * pd {
        let ctx: f32 = 0.0
        mut ctx = __mem_load_f32(g_ple_ctx + i3 * 4)
        let tok: f32 = 0.0
        mut tok = __mem_load_f32(g_ple_tok + i3 * 4)
        __mem_store_f32(g_ple_input + i3 * 4, (ctx + tok) * g_ple_input_scale)
        mut i3 = i3 + 1
    }
}

// === Copy residual ===
fn save_residual() {
    let h: i64 = 0
    mut h = g_hidden
    let d: i64 = 0
    mut d = 0
    while d < h {
        let val: f32 = 0.0
        mut val = __mem_load_f32(g_x + d * 4)
        __mem_store_f32(g_residual + d * 4, val)
        mut d = d + 1
    }
}

// === Add residual + normed to x ===
fn add_residual_normed() {
    let h: i64 = 0
    mut h = g_hidden
    let d: i64 = 0
    mut d = 0
    while d < h {
        let rv: f32 = 0.0
        mut rv = __mem_load_f32(g_residual + d * 4)
        let nv: f32 = 0.0
        mut nv = __mem_load_f32(g_normed + d * 4)
        __mem_store_f32(g_x + d * 4, rv + nv)
        mut d = d + 1
    }
}

// === Attention for one layer ===
fn forward_attention(layer_idx: i64, pos: i64) {
    let h: i64 = 0
    mut h = g_hidden
    let nh: i64 = 0
    mut nh = g_num_heads
    let nkv: i64 = 0
    mut nkv = g_num_kv_heads
    let hd: i64 = 0
    mut hd = get_head_dim(layer_idx)
    let eps: f32 = 0.0
    mut eps = g_rms_eps
    let is_full: i64 = 0
    mut is_full = is_full_attention(layer_idx)

    // RoPE params
    let rope_theta: f32 = 0.0
    mut rope_theta = 10000.0
    let p_rot: f32 = 0.0
    mut p_rot = 1.0
    if is_full == 1 {
        mut rope_theta = 1000000.0
        mut p_rot = 0.25
    }

    save_residual()
    rmsnorm(g_x, g_w_input_ln, g_normed, h, eps)

    // Q = normed @ q_proj^T
    matmul_transpose_b(g_normed, g_w_q_proj, g_q_buf, 1, h, nh * hd)
    // Q norm per head
    let hh: i64 = 0
    mut hh = 0
    while hh < nh {
        rmsnorm(g_q_buf + hh * hd * 4, g_w_q_norm, g_q_buf + hh * hd * 4, hd, eps)
        mut hh = hh + 1
    }
    apply_rope(g_q_buf, nh, hd, pos, rope_theta, p_rot)

    // K, V
    matmul_transpose_b(g_normed, g_w_k_proj, g_k_buf, 1, h, nkv * hd)
    matmul_transpose_b(g_normed, g_w_v_proj, g_v_buf, 1, h, nkv * hd)
    let hh2: i64 = 0
    mut hh2 = 0
    while hh2 < nkv {
        rmsnorm(g_k_buf + hh2 * hd * 4, g_w_k_norm, g_k_buf + hh2 * hd * 4, hd, eps)
        mut hh2 = hh2 + 1
    }
    apply_rope(g_k_buf, nkv, hd, pos, rope_theta, p_rot)

    // V L2 norm
    let hh3: i64 = 0
    mut hh3 = 0
    while hh3 < nkv {
        let base: i64 = 0
        mut base = g_v_buf + hh3 * hd * 4
        let ms: f32 = 0.0
        mut ms = 0.0
        let di: i64 = 0
        mut di = 0
        while di < hd {
            let val: f32 = 0.0
            mut val = __mem_load_f32(base + di * 4)
            mut ms = ms + val * val
            mut di = di + 1
        }
        mut ms = ms / hd
        let scale: f32 = 0.0
        mut scale = 1.0 / alang_sqrt(ms + eps)
        let di2: i64 = 0
        mut di2 = 0
        while di2 < hd {
            let val: f32 = 0.0
            mut val = __mem_load_f32(base + di2 * 4)
            __mem_store_f32(base + di2 * 4, val * scale)
            mut di2 = di2 + 1
        }
        mut hh3 = hh3 + 1
    }

    // Store in KV cache
    let kv_elem: i64 = 0
    mut kv_elem = nkv * hd
    let cache_off: i64 = 0
    mut cache_off = layer_idx * g_max_pos * kv_elem * 4 + pos * kv_elem * 4
    let ci: i64 = 0
    mut ci = 0
    while ci < kv_elem {
        let kv: f32 = 0.0
        mut kv = __mem_load_f32(g_k_buf + ci * 4)
        __mem_store_f32(g_kv_k + cache_off + ci * 4, kv)
        let vv: f32 = 0.0
        mut vv = __mem_load_f32(g_v_buf + ci * 4)
        __mem_store_f32(g_kv_v + cache_off + ci * 4, vv)
        mut ci = ci + 1
    }

    // Build k_all, v_all
    let kv_len: i64 = 0
    mut kv_len = pos + 1
    let p2: i64 = 0
    mut p2 = 0
    while p2 < kv_len {
        let src: i64 = 0
        mut src = layer_idx * g_max_pos * kv_elem * 4 + p2 * kv_elem * 4
        let dst: i64 = 0
        mut dst = p2 * kv_elem * 4
        let ci2: i64 = 0
        mut ci2 = 0
        while ci2 < kv_elem {
            let kv: f32 = 0.0
            mut kv = __mem_load_f32(g_kv_k + src + ci2 * 4)
            __mem_store_f32(g_k_all + dst + ci2 * 4, kv)
            let vv: f32 = 0.0
            mut vv = __mem_load_f32(g_kv_v + src + ci2 * 4)
            __mem_store_f32(g_v_all + dst + ci2 * 4, vv)
            mut ci2 = ci2 + 1
        }
        mut p2 = p2 + 1
    }

    // GQA expand
    let n_rep: i64 = 0
    mut n_rep = nh / nkv
    let p3: i64 = 0
    mut p3 = 0
    while p3 < kv_len {
        let hh4: i64 = 0
        mut hh4 = 0
        while hh4 < nh {
            let src_h: i64 = 0
            mut src_h = hh4 / n_rep
            let src2: i64 = 0
            mut src2 = (p3 * nkv + src_h) * hd * 4
            let dst2: i64 = 0
            mut dst2 = (p3 * nh + hh4) * hd * 4
            let di3: i64 = 0
            mut di3 = 0
            while di3 < hd {
                let kv: f32 = 0.0
                mut kv = __mem_load_f32(g_k_all + src2 + di3 * 4)
                __mem_store_f32(g_k_exp + dst2 + di3 * 4, kv)
                let vv: f32 = 0.0
                mut vv = __mem_load_f32(g_v_all + src2 + di3 * 4)
                __mem_store_f32(g_v_exp + dst2 + di3 * 4, vv)
                mut di3 = di3 + 1
            }
            mut hh4 = hh4 + 1
        }
        mut p3 = p3 + 1
    }

    // Attention scores
    let hh5: i64 = 0
    mut hh5 = 0
    while hh5 < nh {
        let p4: i64 = 0
        mut p4 = 0
        while p4 < kv_len {
            let sum: f32 = 0.0
            mut sum = 0.0
            let di4: i64 = 0
            mut di4 = 0
            while di4 < hd {
                let qv: f32 = 0.0
                mut qv = __mem_load_f32(g_q_buf + hh5 * hd * 4 + di4 * 4)
                let kv: f32 = 0.0
                mut kv = __mem_load_f32(g_k_exp + (p4 * nh + hh5) * hd * 4 + di4 * 4)
                mut sum = sum + qv * kv
                mut di4 = di4 + 1
            }
            __mem_store_f32(g_scores + hh5 * kv_len * 4 + p4 * 4, sum)
            mut p4 = p4 + 1
        }
        softmax(g_scores + hh5 * kv_len * 4, kv_len)
        mut hh5 = hh5 + 1
    }

    // attn_out = scores @ V
    let hh6: i64 = 0
    mut hh6 = 0
    while hh6 < nh {
        let di5: i64 = 0
        mut di5 = 0
        while di5 < hd {
            let sum: f32 = 0.0
            mut sum = 0.0
            let p5: i64 = 0
            mut p5 = 0
            while p5 < kv_len {
                let sv: f32 = 0.0
                mut sv = __mem_load_f32(g_scores + hh6 * kv_len * 4 + p5 * 4)
                let vv: f32 = 0.0
                mut vv = __mem_load_f32(g_v_exp + (p5 * nh + hh6) * hd * 4 + di5 * 4)
                mut sum = sum + sv * vv
                mut p5 = p5 + 1
            }
            __mem_store_f32(g_attn_out + hh6 * hd * 4 + di5 * 4, sum)
            mut di5 = di5 + 1
        }
        mut hh6 = hh6 + 1
    }

    // O projection + post_attn norm + residual
    matmul_transpose_b(g_attn_out, g_w_o_proj, g_o_out, 1, nh * hd, h)
    rmsnorm(g_o_out, g_w_post_attn_ln, g_normed, h, eps)
    add_residual_normed()
}

// === MLP for one layer ===
fn forward_mlp() {
    let h: i64 = 0
    mut h = g_hidden
    let inter: i64 = 0
    mut inter = g_inter_size

    save_residual()
    rmsnorm(g_x, g_w_pre_ff_ln, g_normed, h, g_rms_eps)
    matmul_transpose_b(g_normed, g_w_gate, g_mlp_gate, 1, h, inter)
    matmul_transpose_b(g_normed, g_w_up, g_mlp_up, 1, h, inter)
    gelu(g_mlp_gate, g_mlp_inter, inter)
    let i: i64 = 0
    mut i = 0
    while i < inter {
        let gv: f32 = 0.0
        mut gv = __mem_load_f32(g_mlp_inter + i * 4)
        let uv: f32 = 0.0
        mut uv = __mem_load_f32(g_mlp_up + i * 4)
        __mem_store_f32(g_mlp_inter + i * 4, gv * uv)
        mut i = i + 1
    }
    matmul_transpose_b(g_mlp_inter, g_w_down, g_mlp_out, 1, inter, h)
    rmsnorm(g_mlp_out, g_w_post_ff_ln, g_normed, h, g_rms_eps)
    add_residual_normed()
}

// === PLE layer ===
fn forward_ple_layer(layer_idx: i64) {
    let h: i64 = 0
    mut h = g_hidden
    let pd: i64 = 0
    mut pd = g_ple_dim

    save_residual()
    matmul_transpose_b(g_x, g_w_ple_gate, g_ple_g, 1, h, pd)
    gelu(g_ple_g, g_ple_g, pd)
    let ple_base: i64 = 0
    mut ple_base = g_ple_input + layer_idx * pd * 4
    let i: i64 = 0
    mut i = 0
    while i < pd {
        let gv: f32 = 0.0
        mut gv = __mem_load_f32(g_ple_g + i * 4)
        let iv: f32 = 0.0
        mut iv = __mem_load_f32(ple_base + i * 4)
        __mem_store_f32(g_ple_g + i * 4, gv * iv)
        mut i = i + 1
    }
    matmul_transpose_b(g_ple_g, g_w_ple_proj_layer, g_ple_proj_out, 1, pd, h)
    rmsnorm(g_ple_proj_out, g_w_post_ple_ln, g_normed, h, g_rms_eps)
    add_residual_normed()

    // Layer scalar
    let d: i64 = 0
    mut d = 0
    while d < h {
        let val: f32 = 0.0
        mut val = __mem_load_f32(g_x + d * 4)
        __mem_store_f32(g_x + d * 4, val * g_layer_scalar)
        mut d = d + 1
    }
}

// === Main forward pass ===
fn alang_forward(token_id: i64, pos: i64) (r: i64) {
    let h: i64 = 0
    mut h = g_hidden
    let nl: i64 = 0
    mut nl = g_num_layers
    let vs: i64 = 0
    mut vs = g_vocab_size

    // Debug markers
    let dbg: i64 = 0
    mut dbg = __malloc(4)
    __byte_store(dbg, 0, 70)  // F
    __byte_store(dbg, 1, 0)

    // Load embedding
    __byte_store(dbg, 0, 69)  // E
    print_str(dbg)
    print_nl()
    let embed_base: i64 = 0
    mut embed_base = token_id * h * 4
    // Debug: print embed_tokens address
    __byte_store(dbg, 0, 71)  // G
    print_str(dbg)
    print_int(g_embed_tokens)
    let sp: i64 = 0
    mut sp = __malloc(2)
    __byte_store(sp, 0, 32)
    __byte_store(sp, 1, 0)
    print_str(sp)
    __byte_store(dbg, 0, 66)  // B
    print_str(dbg)
    print_int(embed_base)
    print_str(sp)
    __byte_store(dbg, 0, 65)  // A
    print_str(dbg)
    print_int(g_embed_tokens + embed_base)
    print_nl()
    let i: i64 = 0
    mut i = 0
    while i < h {
        let val: f32 = 0.0
        mut val = __mem_load_f32(g_embed_tokens + embed_base + i * 4)
        __mem_store_f32(g_x + i * 4, val)
        if i == 0 {
            __byte_store(dbg, 0, 48)  // 0
            print_str(dbg)
            print_nl()
        }
        mut i = i + 1
    }
    __byte_store(dbg, 0, 69)  // E (done)
    print_str(dbg)
    print_nl()

    // PLE
    __byte_store(dbg, 0, 80)  // P
    print_str(dbg)
    print_nl()
    forward_ple(token_id)

    // Layers
    __byte_store(dbg, 0, 76)  // L
    print_str(dbg)
    print_int(0)
    print_nl()
    let li: i64 = 0
    mut li = 0
    while li < nl {
        alang_load_layer_weights(li)
        __byte_store(dbg, 0, 65)  // A (attention)
        print_str(dbg)
        print_int(li)
        print_nl()
        forward_attention(li, pos)
        __byte_store(dbg, 0, 77)  // M (mlp)
        print_str(dbg)
        print_int(li)
        print_nl()
        forward_mlp()
        __byte_store(dbg, 0, 80)  // P (ple layer)
        print_str(dbg)
        print_int(li)
        print_nl()
        forward_ple_layer(li)
        mut li = li + 1
    }

    // Final norm + LM head
    __byte_store(dbg, 0, 78)  // N
    print_str(dbg)
    print_nl()
    rmsnorm(g_x, g_norm, g_normed, h, g_rms_eps)
    __byte_store(dbg, 0, 72)  // H (lm head)
    print_str(dbg)
    print_nl()
    matmul_transpose_b(g_normed, g_lm_head, g_logits, 1, h, vs)

    // Logit softcapping
    __byte_store(dbg, 0, 83)  // S
    print_str(dbg)
    print_nl()
    let i2: i64 = 0
    mut i2 = 0
    while i2 < vs {
        let val: f32 = 0.0
        mut val = __mem_load_f32(g_logits + i2 * 4)
        __mem_store_f32(g_logits + i2 * 4, alang_tanh(val / g_logit_softcapping) * g_logit_softcapping)
        mut i2 = i2 + 1
    }

    __byte_store(dbg, 0, 65)  // A (argmax)
    print_str(dbg)
    print_nl()
    mut r = argmax(g_logits, vs)
}

// === Reset KV cache ===
fn alang_reset_kv() {
    let nl: i64 = 0
    mut nl = g_num_layers
    let nkv: i64 = 0
    mut nkv = g_num_kv_heads
    let mhd: i64 = 0
    mut mhd = g_max_head_dim
    let mp: i64 = 0
    mut mp = g_max_pos
    let total: i64 = 0
    mut total = nl * mp * nkv * mhd * 4
    let i: i64 = 0
    mut i = 0
    while i < total {
        __mem_store_f32(g_kv_k + i * 4, 0.0)
        __mem_store_f32(g_kv_v + i * 4, 0.0)
        mut i = i + 1
    }
}
