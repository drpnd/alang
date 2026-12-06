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
let g_max_pos: i64 = 256
let g_max_head_dim: i64 = 256

// === File state ===
let g_st_fp: i64 = 0
let g_st_header: i64 = 0
let g_st_data_offset: i64 = 0
let g_ple_offset: i64 = 0

// === Pre-loaded weights ===
let g_embed_tokens: i64 = 0
let g_embed_offset: i64 = 0  // file offset of embed_tokens tensor
let g_lm_head_offset: i64 = 0  // file offset of lm_head tensor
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
fn alloc_workspace() {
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
    let inter: i64 = 0
    mut inter = g_inter_size
    let vs: i64 = 0
    mut vs = g_vocab_size
    let mp: i64 = 0
    mut mp = g_max_pos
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
    mut g_ple_ctx = __malloc(nl * g_ple_dim * 4)
    mut g_ple_input = __malloc(nl * g_ple_dim * 4)
    mut g_ple_tok = __malloc(nl * g_ple_dim * 4)
    mut g_ple_g = __malloc(g_ple_dim * 4)
    mut g_ple_proj_out = __malloc(h * 4)
    mut g_logits = __malloc(vs * 4)
    mut g_scores = __malloc(nh * mp * 4)
    mut g_k_all = __malloc(mp * nkv * mhd * 4)
    mut g_v_all = __malloc(mp * nkv * mhd * 4)
    mut g_k_exp = __malloc(mp * nh * mhd * 4)
    mut g_v_exp = __malloc(mp * nh * mhd * 4)
    mut g_residual = __malloc(h * 4)
}

fn alloc_weights() {
    let h: i64 = 0
    mut h = g_hidden
    let nh: i64 = 0
    mut nh = g_num_heads
    let nkv: i64 = 0
    mut nkv = g_num_kv_heads
    let mhd: i64 = 0
    mut mhd = g_max_head_dim
    let inter: i64 = 0
    mut inter = g_inter_size
    let pd: i64 = 0
    mut pd = g_ple_dim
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
}

fn alloc_kv_cache() {
    let nl: i64 = 0
    mut nl = g_num_layers
    let mp: i64 = 0
    mut mp = g_max_pos
    let nkv: i64 = 0
    mut nkv = g_num_kv_heads
    let mhd: i64 = 0
    mut mhd = g_max_head_dim
    mut g_kv_k = __malloc(nl * mp * nkv * mhd * 4)
    mut g_kv_v = __malloc(nl * mp * nkv * mhd * 4)
}

fn alang_init() {
    mut g_s_prefix = __malloc(24)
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
    alloc_workspace()
    alloc_weights()
    alloc_kv_cache()
}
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
    __mem_store(name + 0, 7020036962256187245)
    __mem_store(name + 8, 7881129367612778350)
    __mem_store(name + 16, 7092436238239884399)
    __mem_store(name + 24, 7954882443257799781)
    __mem_store(name + 32, 7020090864096534387)
    __mem_store(name + 40, 7451598621015958905)
    __mem_store(name + 48, 29800)
    mut g_ple_offset = st_find_tensor(g_st_header, name, g_st_data_offset)
}

fn load_embeddings() {
    // Find tensor offset for on-demand row loading
    let name: i64 = 0
    mut name = __malloc(64)
    // "model.language_model.embed_tokens.weight"
    __mem_store(name + 0, 7020036962256187245)
    __mem_store(name + 8, 7881129367612778350)
    __mem_store(name + 16, 7092436238239884399)
    __mem_store(name + 24, 7954882443257799781)
    __mem_store(name + 32, 8388068008349085299)
    __mem_store(name + 40, 0)
    mut g_embed_offset = st_find_tensor(g_st_header, name, g_st_data_offset)
    // lm_head shares weights with embed_tokens in Gemma
    mut g_lm_head_offset = g_embed_offset
    // Allocate a single-row buffer for embedding loading
    let h: i64 = 0
    mut h = g_hidden
    mut g_embed_tokens = __malloc(h * 4)
    let d2: i64 = 0
    mut d2 = __malloc(4)
    __byte_store(d2, 0, 83)
    __byte_store(d2, 1, 0)
    print_str(d2)
    print_int(g_embed_offset)
    print_nl()
    mut g_lm_head = 1  // mark as initialized
}

fn load_ple_proj() {
    let h: i64 = 0
    mut h = g_hidden
    let nl: i64 = 0
    mut nl = g_num_layers
    let pd: i64 = 0
    mut pd = g_ple_dim
    let dbg2: i64 = 0
    mut dbg2 = __malloc(4)
    __byte_store(dbg2, 0, 80)  // P
    __byte_store(dbg2, 1, 0)
    print_str(dbg2)
    print_nl()
    let name: i64 = 0
    mut name = __malloc(64)
    // "model.language_model.per_layer_model_projection.weight"
    __mem_store(name + 0, 7020036962256187245)
    __mem_store(name + 8, 7881129367612778350)
    __mem_store(name + 16, 8243118037660951663)
    __mem_store(name + 24, 7881143653075348575)
    __mem_store(name + 32, 8030604640697803887)
    __mem_store(name + 40, 3345734071897777514)
    __mem_store(name + 48, 127991760381303)
    mut g_ple_proj = __malloc(nl * pd * h * 4)
    st_load_weight(name, g_ple_proj, nl * pd * h)
}

fn load_ple_norm() {
    let pd: i64 = 0
    mut pd = g_ple_dim
    let name: i64 = 0
    mut name = __malloc(64)
    // "model.language_model.per_layer_projection_norm.weight"
    __mem_store(name + 0, 7020036962256187245)
    __mem_store(name + 8, 7881129367612778350)
    __mem_store(name + 16, 8243118037660951663)
    __mem_store(name + 24, 8097316435189132383)
    __mem_store(name + 32, 8028075781016678258)
    __mem_store(name + 40, 8587921877705318254)
    __mem_store(name + 48, 499967813989)
    mut g_ple_norm = __malloc(pd * 4)
    st_load_weight(name, g_ple_norm, pd)
}

fn load_norm() {
    let h: i64 = 0
    mut h = g_hidden
    let name: i64 = 0
    mut name = __malloc(64)
    // "model.language_model.norm.weight"
    __mem_store(name + 0, 7020036962256187245)
    __mem_store(name + 8, 7881129367612778350)
    __mem_store(name + 16, 8245930588404802671)
    __mem_store(name + 24, 8388068008349085293)
    __mem_store(name + 32, 0)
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








fn load_w(idx: i64, b0: i64, b1: i64, b2: i64, b3: i64, b4: i64, dst: i64, count: i64) {
    let s: i64 = 0
    mut s = __malloc(64)
    __mem_store(s + 0, b0)
    if b1 != 0 { __mem_store(s + 8, b1) }
    if b2 != 0 { __mem_store(s + 16, b2) }
    if b3 != 0 { __mem_store(s + 24, b3) }
    if b4 != 0 { __mem_store(s + 32, b4) }
    let n: i64 = 0
    mut n = tensor_name(idx, s)
    st_load_weight(n, dst, count)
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
    let inter: i64 = 0
    mut inter = g_inter_size
    let pd: i64 = 0
    mut pd = g_ple_dim

    // Norms
    load_w(idx, 7020090872954908265, 3345455921126073721, 127991760381303, 0, 0, g_w_input_ln, h)
    load_w(idx, 8391439068301586288, 7809081703673392741, 7886488417635498337, 32765890657613614, 0, g_w_post_attn_ln, h)
    load_w(idx, 7234299866802123376, 6873744694215602022, 8245930880346448236, 8388068008349085293, 0, g_w_pre_ff_ln, h)
    load_w(idx, 7306358530640146288, 7237954716786714212, 8029480965801864287, 7523097587057847666, 116, g_w_post_ff_ln, h)
    load_w(idx, 8243118248249487216, 7592913276923636831, 8245930798993469550, 8388068008349085293, 0, g_w_post_ple_ln, h)

    // Attention
    load_w(idx, 8391439068066243955, 7669474517398400622, 32765890657613614, 0, 0, g_w_q_proj, nh * hd * h)
    load_w(idx, 8391439068066243955, 7669474517398007406, 32765890657613614, 0, 0, g_w_k_proj, nkv * hd * h)
    load_w(idx, 8391439068066243955, 7669474517398728302, 32765890657613614, 0, 0, g_w_v_proj, nkv * hd * h)
    load_w(idx, 8391439068066243955, 7669474517398269550, 32765890657613614, 0, 0, g_w_o_proj, h * nh * hd)
    load_w(idx, 8391439068066243955, 7886488417317498478, 32765890657613614, 0, 0, g_w_q_norm, hd)
    load_w(idx, 8391439068066243955, 7886488417317105262, 32765890657613614, 0, 0, g_w_k_norm, hd)

    // MLP
    load_w(idx, 7310575190917803117, 7311363554730471519, 1952999273, 0, 0, g_w_gate, inter * h)
    load_w(idx, 8097314303628045421, 7451598621015437170, 29800, 0, 0, g_w_up, inter * h)
    load_w(idx, 7959953342467173485, 7311363554730471519, 1952999273, 0, 0, g_w_down, h * inter)

    // PLE
    load_w(idx, 7311982588098405744, 6878251656650776434, 7594607387784536423, 7628903, 0, g_w_ple_gate, pd * h)
    load_w(idx, 7311982588098405744, 7162247809296523122, 7594607387935205748, 7628903, 0, g_w_ple_proj_layer, h * pd)
}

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
fn compute_qkv(layer_idx: i64) {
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
    save_residual()
    rmsnorm(g_x, g_w_input_ln, g_normed, h, eps)
    matmul_transpose_b(g_normed, g_w_q_proj, g_q_buf, 1, h, nh * hd)
    let hh: i64 = 0
    mut hh = 0
    while hh < nh {
        rmsnorm(g_q_buf + hh * hd * 4, g_w_q_norm, g_q_buf + hh * hd * 4, hd, eps)
        mut hh = hh + 1
    }
    matmul_transpose_b(g_normed, g_w_k_proj, g_k_buf, 1, h, nkv * hd)
    matmul_transpose_b(g_normed, g_w_v_proj, g_v_buf, 1, h, nkv * hd)
    let hh2: i64 = 0
    mut hh2 = 0
    while hh2 < nkv {
        rmsnorm(g_k_buf + hh2 * hd * 4, g_w_k_norm, g_k_buf + hh2 * hd * 4, hd, eps)
        mut hh2 = hh2 + 1
    }
}

fn apply_rope_and_vnorm(layer_idx: i64, pos: i64) {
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
    let rope_theta: f32 = 0.0
    mut rope_theta = 10000.0
    let p_rot: f32 = 0.0
    mut p_rot = 1.0
    if is_full == 1 {
        mut rope_theta = 1000000.0
        mut p_rot = 0.25
    }
    apply_rope(g_q_buf, nh, hd, pos, rope_theta, p_rot)
    apply_rope(g_k_buf, nkv, hd, pos, rope_theta, p_rot)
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
            mut ms = ms + __mem_load_f32(base + di * 4) * __mem_load_f32(base + di * 4)
            mut di = di + 1
        }
        mut ms = ms / hd
        let scale: f32 = 0.0
        mut scale = 1.0 / alang_sqrt(ms + eps)
        let di2: i64 = 0
        mut di2 = 0
        while di2 < hd {
            __mem_store_f32(base + di2 * 4, __mem_load_f32(base + di2 * 4) * scale)
            mut di2 = di2 + 1
        }
        mut hh3 = hh3 + 1
    }
}

fn copy_f32(src: i64, dst: i64, count: i64) {
    let i: i64 = 0
    mut i = 0
    while i < count {
        __mem_store_f32(dst + i * 4, __mem_load_f32(src + i * 4))
        mut i = i + 1
    }
}

fn store_kv_to_cache(layer_idx: i64, pos: i64) {
    let nkv: i64 = 0
    mut nkv = g_num_kv_heads
    let hd: i64 = 0
    mut hd = get_head_dim(layer_idx)
    let kv_elem: i64 = 0
    mut kv_elem = nkv * hd
    let cache_off: i64 = 0
    mut cache_off = layer_idx * g_max_pos * kv_elem * 4 + pos * kv_elem * 4
    let dbg: i64 = 0
    mut dbg = __malloc(8)
    __byte_store(dbg, 0, 107)  // k
    __byte_store(dbg, 1, 0)
    print_str(dbg)
    print_int(g_k_buf)
    print_str(dbg)
    __byte_store(dbg, 0, 118)  // v
    print_str(dbg)
    print_int(g_v_buf)
    print_nl()
    copy_f32(g_k_buf, g_kv_k + cache_off, kv_elem)
    __byte_store(dbg, 0, 75)  // K (done k)
    print_str(dbg)
    print_str(dbg)
    __byte_store(dbg, 0, 105)  // i
    print_str(dbg)
    print_int(g_kv_v)
    print_nl()
    copy_f32(g_v_buf, g_kv_v + cache_off, kv_elem)
    __byte_store(dbg, 0, 86)  // V (done v)
    print_str(dbg)
    print_nl()
}

fn build_kv_all(layer_idx: i64, pos: i64) {
    let nkv: i64 = 0
    mut nkv = g_num_kv_heads
    let hd: i64 = 0
    mut hd = get_head_dim(layer_idx)
    let kv_elem: i64 = 0
    mut kv_elem = nkv * hd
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
            __mem_store_f32(g_k_all + dst + ci2 * 4, __mem_load_f32(g_kv_k + src + ci2 * 4))
            __mem_store_f32(g_v_all + dst + ci2 * 4, __mem_load_f32(g_kv_v + src + ci2 * 4))
            mut ci2 = ci2 + 1
        }
        mut p2 = p2 + 1
    }
}

fn store_kv_cache(layer_idx: i64, pos: i64) {
    store_kv_to_cache(layer_idx, pos)
    build_kv_all(layer_idx, pos)
}

fn gqa_expand(layer_idx: i64, pos: i64) {
    let nh: i64 = 0
    mut nh = g_num_heads
    let nkv: i64 = 0
    mut nkv = g_num_kv_heads
    let hd: i64 = 0
    mut hd = get_head_dim(layer_idx)
    let kv_len: i64 = 0
    mut kv_len = pos + 1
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
                __mem_store_f32(g_k_exp + dst2 + di3 * 4, __mem_load_f32(g_k_all + src2 + di3 * 4))
                __mem_store_f32(g_v_exp + dst2 + di3 * 4, __mem_load_f32(g_v_all + src2 + di3 * 4))
                mut di3 = di3 + 1
            }
            mut hh4 = hh4 + 1
        }
        mut p3 = p3 + 1
    }
}

fn compute_attn_scores(layer_idx: i64, pos: i64) {
    let nh: i64 = 0
    mut nh = g_num_heads
    let hd: i64 = 0
    mut hd = get_head_dim(layer_idx)
    let kv_len: i64 = 0
    mut kv_len = pos + 1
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
                mut sum = sum + __mem_load_f32(g_q_buf + hh5 * hd * 4 + di4 * 4) * __mem_load_f32(g_k_exp + (p4 * nh + hh5) * hd * 4 + di4 * 4)
                mut di4 = di4 + 1
            }
            __mem_store_f32(g_scores + hh5 * kv_len * 4 + p4 * 4, sum)
            mut p4 = p4 + 1
        }
        softmax(g_scores + hh5 * kv_len * 4, kv_len)
        mut hh5 = hh5 + 1
    }
}

fn compute_attn_output(layer_idx: i64, pos: i64) {
    let nh: i64 = 0
    mut nh = g_num_heads
    let hd: i64 = 0
    mut hd = get_head_dim(layer_idx)
    let h: i64 = 0
    mut h = g_hidden
    let eps: f32 = 0.0
    mut eps = g_rms_eps
    let kv_len: i64 = 0
    mut kv_len = pos + 1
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
                mut sum = sum + __mem_load_f32(g_scores + hh6 * kv_len * 4 + p5 * 4) * __mem_load_f32(g_v_exp + (p5 * nh + hh6) * hd * 4 + di5 * 4)
                mut p5 = p5 + 1
            }
            __mem_store_f32(g_attn_out + hh6 * hd * 4 + di5 * 4, sum)
            mut di5 = di5 + 1
        }
        mut hh6 = hh6 + 1
    }
    matmul_transpose_b(g_attn_out, g_w_o_proj, g_o_out, 1, nh * hd, h)
    rmsnorm(g_o_out, g_w_post_attn_ln, g_normed, h, eps)
    add_residual_normed()
}

fn forward_attention(layer_idx: i64, pos: i64) {
    let dbg: i64 = 0
    mut dbg = __malloc(4)
    __byte_store(dbg, 0, 113)  // q
    __byte_store(dbg, 1, 0)
    print_str(dbg)
    print_nl()
    compute_qkv(layer_idx)
    __byte_store(dbg, 0, 114)  // r
    print_str(dbg)
    print_nl()
    apply_rope_and_vnorm(layer_idx, pos)
    __byte_store(dbg, 0, 115)  // s
    print_str(dbg)
    print_nl()
    store_kv_cache(layer_idx, pos)
    __byte_store(dbg, 0, 103)  // g
    print_str(dbg)
    print_nl()
    gqa_expand(layer_idx, pos)
    __byte_store(dbg, 0, 97)  // a
    print_str(dbg)
    print_nl()
    compute_attn_scores(layer_idx, pos)
    __byte_store(dbg, 0, 111)  // o
    print_str(dbg)
    print_nl()
    compute_attn_output(layer_idx, pos)
    __byte_store(dbg, 0, 100)  // d
    print_str(dbg)
    print_nl()
}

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

    // Load embedding (on-demand row loading)
    __byte_store(dbg, 0, 69)  // E
    print_str(dbg)
    print_nl()
    if g_embed_offset < 0 {
        __byte_store(dbg, 0, 48)  // 0
        print_str(dbg)
        print_nl()
        mut r = 0
        return
    }
    // Load single row: token_id * h bf16 values -> f32
    st_load_bf16_row(g_st_fp, g_embed_offset, token_id, h, g_x)
    // Scale embedding
    let i: i64 = 0
    mut i = 0
    while i < h {
        let val: f32 = 0.0
        mut val = __mem_load_f32(g_x + i * 4)
        __mem_store_f32(g_x + i * 4, val * g_embed_scale)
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
    // Compute logits via on-demand dot products with lm_head rows
    // lm_head shares weights with embed_tokens, load from file
    let vi: i64 = 0
    mut vi = 0
    let lm_row: i64 = 0
    mut lm_row = __malloc(h * 4)
    while vi < vs {
        // Load row vi of lm_head from file
        st_load_bf16_row(g_st_fp, g_lm_head_offset, vi, h, lm_row)
        // Compute dot product: logit = sum(normed[i] * lm_row[i])
        let dot: f32 = 0.0
        mut dot = 0.0
        let di: i64 = 0
        mut di = 0
        while di < h {
            mut dot = dot + __mem_load_f32(g_normed + di * 4) * __mem_load_f32(lm_row + di * 4)
            mut di = di + 1
        }
        __mem_store_f32(g_logits + vi * 4, dot)
        mut vi = vi + 1
    }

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
