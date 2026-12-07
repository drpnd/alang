// ============================================================
// alang_forward.al — Pure alang Gemma-4 E2B forward pass
// No C/C++, no Python, no libm.
// ============================================================

// === Model config (selectable E2B/E4B) ===
let g_model_type: i64 = 0  // 0=E2B, 1=E4B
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
let g_max_head_dim: i64 = 512

fn set_config_e2b() {
    mut g_hidden = 1536
    mut g_num_layers = 35
    mut g_num_heads = 8
    mut g_num_kv_heads = 1
    mut g_inter_size = 6144
    mut g_layers_per_cycle = 5
    mut g_embed_scale = 39.1918358845
}

fn set_config_e4b() {
    mut g_hidden = 2560
    mut g_num_layers = 42
    mut g_num_heads = 8
    mut g_num_kv_heads = 2
    mut g_inter_size = 10240
    mut g_layers_per_cycle = 6
    mut g_embed_scale = 50.5964425627
    mut g_max_pos = 128
    mut g_num_kv_shared = 18
}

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
let g_cur_inter_size: i64 = 0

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
let g_dbg_embed: i64 = 0
let g_dbg_ple_ctx: f32 = 0.0
let g_bf16_buf: i64 = 0
let g_bf16_scratch: i64 = 0
let g_dbg_hidden: i64 = 0

// === String constants (initialized at startup) ===
let g_s_prefix: i64 = 0   // "model.language_model."
let g_s_dot: i64 = 0      // "."

// === String helpers ===
fn strlen(s: i64) (r: i64) {
    let n: i64 = 0
    while __byte_load(s, n) != 0 { mut n = n + 1 }
    mut r = n
}

fn strcat(dst: i64, src: i64) {
                let dlen: i64 = strlen(dst)
    let i: i64 = 0
    while __byte_load(src, i) != 0 {
        __byte_store(dst, dlen + i, __byte_load(src, i))
        mut i = i + 1
    }
    __byte_store(dst, dlen + i, 0)
}

fn int_to_str(n: i64) (r: i64) {
    let buf: i64 = __malloc(24)
    let i_ptr: i64 = __malloc(8)
    let n_ptr: i64 = __malloc(8)
    __mem_store(i_ptr, 22)
    __mem_store(n_ptr, n)
    __byte_store(buf, 22, 0)
    if n == 0 {
        __byte_store(buf, 21, 48)
        mut r = buf + 21
        return
    }
    while __mem_load(n_ptr) > 0 {
        let cur_i: i64 = __mem_load(i_ptr)
        let new_i: i64 = cur_i - 1
        __mem_store(i_ptr, new_i)
        let cur_n: i64 = __mem_load(n_ptr)
        __byte_store(buf, new_i, 48 + cur_n % 10)
        __mem_store(n_ptr, cur_n / 10)
    }
    mut r = buf + __mem_load(i_ptr)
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
                let ls: i64 = mkstr(108, 97, 121, 101, 114, 115, 46, 0)
    strcat(r, ls)
                let idxs: i64 = int_to_str(idx)
    strcat(r, idxs)
    let dlen: i64 = strlen(r)
    __byte_store(r, dlen, 46)  // "."
    __byte_store(r, dlen + 1, 0)
    strcat(r, suffix)
}

// Load a bf16 scalar from safetensors
fn st_load_scalar(name: i64) (r: f32) {
                let offset: i64 = st_find_tensor(g_st_header, name, g_st_data_offset)
    if offset < 0 {
        mut r = 1.0
        return
    }
    sys_lseek(g_st_fp, offset, 0)
                let buf: i64 = __malloc(2)
                let n: i64 = sys_read(g_st_fp, buf, 2)
    if n != 2 {
        mut r = 1.0
        return
    }
    mut r = __mem_load_bf16(buf)
}

// Load weight tensor into pre-allocated f32 buffer
fn st_load_weight(name: i64, dst: i64, count: i64) {
                let offset: i64 = st_find_tensor(g_st_header, name, g_st_data_offset)
    if offset < 0 {
        return
    }
    st_load_bf16_to_f32(g_st_fp, offset, count, dst)
}

// === Get head_dim for a layer ===
fn is_kv_shared(layer_idx: i64) (r: i64) {
    let first_kv_shared: i64 = g_num_layers - g_num_kv_shared
    if layer_idx >= first_kv_shared {
        mut r = 1
    } else {
        mut r = 0
    }
}

fn get_kv_source_layer(layer_idx: i64) (r: i64) {
    // For KV-shared layers, return the last non-shared layer of the SAME type.
    // E2B: first_kv_shared=15, layer 14=full(512), layer 13=sliding(256)
    // Sliding shared layers (15,16,17,18,20,...) → source = 13 (sliding)
    // Full shared layers (19,24,29,34) → source = 14 (full)
    let first_kv_shared: i64 = g_num_layers - g_num_kv_shared
    let is_full: i64 = is_full_attention(layer_idx)
    let last_non_shared: i64 = first_kv_shared - 1
    let last_is_full: i64 = is_full_attention(last_non_shared)
    if is_full == last_is_full {
        // Same type: use last_non_shared directly
        mut r = last_non_shared
    } else {
        // Different type: go back one more to find matching type
        // E.g., if last_non_shared=14(full) and we need sliding, use 13
        if is_full == 1 {
            // We need full but last is sliding: go back to find full
            mut r = last_non_shared - 1
        } else {
            // We need sliding but last is full: go back one
            mut r = last_non_shared - 1
        }
    }
}

fn get_inter_size(layer_idx: i64) (r: i64) {
    let first_kv_shared: i64 = g_num_layers - g_num_kv_shared
    if layer_idx >= first_kv_shared {
        mut r = g_inter_size * 2
    } else {
        mut r = g_inter_size
    }
}

fn get_head_dim(layer_idx: i64) (r: i64) {
                let rem: i64 = layer_idx % g_layers_per_cycle
    let is_full: i64 = g_layers_per_cycle - 1 - rem
    if is_full == 0 {
        mut r = 512
    } else {
        mut r = 256
    }
}

// === Is full attention layer? ===
fn is_full_attention(layer_idx: i64) (r: i64) {
                let rem: i64 = layer_idx % g_layers_per_cycle
    let adjusted: i64 = g_layers_per_cycle - 1 - rem
    if adjusted == 0 {
        mut r = 1
    } else {
        mut r = 0
    }
}

// === Initialize string constants and buffers ===
fn alloc_workspace() {
                let h: i64 = g_hidden
                let nl: i64 = g_num_layers
                let nh: i64 = g_num_heads
                let nkv: i64 = g_num_kv_heads
                let mhd: i64 = g_max_head_dim
                let inter: i64 = g_inter_size
                let vs: i64 = g_vocab_size
                let mp: i64 = g_max_pos
    mut g_x = __malloc(h * 4)
    mut g_normed = __malloc(h * 4)
    mut g_q_buf = __malloc(nh * mhd * 4)
    mut g_k_buf = __malloc(nkv * mhd * 4)
    mut g_v_buf = __malloc(nkv * mhd * 4)
    mut g_attn_out = __malloc(nh * mhd * 4)
    mut g_o_out = __malloc(h * 4)
    // MLP buffers allocated in alloc_weights with double size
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
                let h: i64 = g_hidden
                let nh: i64 = g_num_heads
                let nkv: i64 = g_num_kv_heads
                let mhd: i64 = g_max_head_dim
                let inter: i64 = g_inter_size
                let pd: i64 = g_ple_dim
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
    mut g_w_gate = __malloc(inter * h * 4 * 2)
    mut g_w_up = __malloc(inter * h * 4 * 2)
    mut g_mlp_gate = __malloc(inter * 4 * 2)
    mut g_mlp_up = __malloc(inter * 4 * 2)
    mut g_mlp_inter = __malloc(inter * 4 * 2)
    mut g_w_down = __malloc(h * inter * 4 * 2)
    mut g_w_ple_gate = __malloc(pd * h * 4)
    mut g_w_ple_proj_layer = __malloc(h * pd * 4)
}

fn alloc_kv_cache() {
                let nl: i64 = g_num_layers
                let mp: i64 = g_max_pos
                let nkv: i64 = g_num_kv_heads
                let mhd: i64 = g_max_head_dim
                let sz: i64 = nl * mp * nkv * mhd * 4
    mut g_kv_k = __malloc(sz)
    mut g_kv_v = __malloc(sz)
    mut g_rope_cos = __malloc(512 * 4)
    mut g_rope_sin = __malloc(512 * 4)
}

fn alang_init() {
    if g_model_type == 1 {
        set_config_e4b()
    }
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
    mut g_bf16_buf = __malloc(4)
    mut g_bf16_scratch = __malloc(4)
    alloc_workspace()
    alloc_weights()
    alloc_kv_cache()
}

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
                let dlen: i64 = strlen(buf)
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
                let name: i64 = __malloc(64)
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
                let name: i64 = __malloc(64)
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
                let h: i64 = g_hidden
    mut g_embed_tokens = __malloc(h * 4)
    mut g_lm_head = 1
}

fn load_ple_proj() {
                let h: i64 = g_hidden
                let nl: i64 = g_num_layers
                let pd: i64 = g_ple_dim
let name: i64 = __malloc(64)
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
                let pd: i64 = g_ple_dim
                let name: i64 = __malloc(64)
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
                let h: i64 = g_hidden
                let name: i64 = __malloc(64)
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
                let st_info: i64 = __malloc(16)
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
                let s: i64 = __malloc(64)
    __mem_store(s + 0, b0)
    if b1 != 0 { __mem_store(s + 8, b1) }
    if b2 != 0 { __mem_store(s + 16, b2) }
    if b3 != 0 { __mem_store(s + 24, b3) }
    if b4 != 0 { __mem_store(s + 32, b4) }
                let n: i64 = tensor_name(idx, s)
    st_load_weight(n, dst, count)
}

fn alang_load_layer_weights(idx: i64) {
                let h: i64 = g_hidden
                let nh: i64 = g_num_heads
                let nkv: i64 = g_num_kv_heads
                let hd: i64 = get_head_dim(idx)
                let inter: i64 = get_inter_size(idx)
                let pd: i64 = g_ple_dim
    load_layer_scalar(idx)
    mut g_cur_inter_size = get_inter_size(idx)
    // Norms
    load_w(idx, 7020090872954908265, 3345455921126073721, 127991760381303, 0, 0, g_w_input_ln, h)
    load_w(idx, 8391439068301586288, 7809081703673392741, 7886488417635498337, 32765890657613614, 0, g_w_post_attn_ln, h)
    load_w(idx, 7234299866802123376, 6873744694215602022, 8245930880346448236, 8388068008349085293, 0, g_w_pre_ff_ln, h)
    load_w(idx, 7306358530640146288, 7237954716786714212, 8029480965801864287, 7523097587057847666, 116, g_w_post_ff_ln, h)
    load_w(idx, 8243118248249487216, 7592913276923636831, 8245930798993469550, 8388068008349085293, 0, g_w_post_ple_ln, h)

    // Attention
    load_w(idx, 8391439068066243955, 7669474517398400622, 32765890657613614, 0, 0, g_w_q_proj, nh * hd * h)
    if is_kv_shared(idx) == 0 {
        load_w(idx, 8391439068066243955, 7669474517398007406, 32765890657613614, 0, 0, g_w_k_proj, nkv * hd * h)
        load_w(idx, 8391439068066243955, 7669474517398728302, 32765890657613614, 0, 0, g_w_v_proj, nkv * hd * h)
        load_w(idx, 8391439068066243955, 7886488417317105262, 32765890657613614, 0, 0, g_w_k_norm, hd)
    }
    load_w(idx, 8391439068066243955, 7669474517398269550, 32765890657613614, 0, 0, g_w_o_proj, h * nh * hd)
    load_w(idx, 8391439068066243955, 7886488417317498478, 32765890657613614, 0, 0, g_w_q_norm, hd)

    // MLP
    load_w(idx, 7310575190917803117, 7311363554730471519, 1952999273, 0, 0, g_w_gate, inter * h)
    load_w(idx, 8097314303628045421, 7451598621015437170, 29800, 0, 0, g_w_up, inter * h)
    load_w(idx, 7959953342467173485, 7311363554730471519, 1952999273, 0, 0, g_w_down, h * inter)

    // PLE
    load_w(idx, 7311982588098405744, 6878251656650776434, 7594607387784536423, 7628903, 0, g_w_ple_gate, pd * h)
    load_w(idx, 7311982588098405744, 7162247809296523122, 7594607387935205748, 7628903, 0, g_w_ple_proj_layer, h * pd)
}

fn load_layer_scalar(idx: i64) {
                let s: i64 = __malloc(64)
    __mem_store(s + 0, 7166176377009955180)
    __mem_store(s + 8, 1918987361)
                let sn: i64 = tensor_name(idx, s)
    mut g_layer_scalar = st_load_scalar(sn)
}

fn scale_ple_ctx(count: i64) {
    let i_ptr: i64 = __malloc(8)
    __mem_store(i_ptr, 0)
    while __mem_load(i_ptr) < count {
        let i: i64 = __mem_load(i_ptr)
        let val: f32 = __mem_load_f32(g_ple_ctx + i * 4)
        let scaled: f32 = val * g_ple_proj_scale
        __mem_store_f32(g_ple_ctx + i * 4, to_bf16_val(scaled))
        let p: i64 = __mem_load(i_ptr)
        __mem_store(i_ptr, p + 1)
    }
}

fn forward_ple(token_id: i64) {
                let h: i64 = g_hidden
                let nl: i64 = g_num_layers
                let pd: i64 = g_ple_dim

    // Load PLE token embedding on demand
                let row_offset: i64 = g_ple_offset + token_id * nl * pd * 2
    sys_lseek(g_st_fp, row_offset, 0)
                let buf: i64 = __malloc(nl * pd * 2)
    let ple_total_ptr: i64 = __malloc(8)
    __mem_store(ple_total_ptr, 0)
    let ple_target: i64 = nl * pd * 2
    while __mem_load(ple_total_ptr) < ple_target {
        let cur_total3: i64 = __mem_load(ple_total_ptr)
        let n: i64 = sys_read(g_st_fp, buf + cur_total3, ple_target - cur_total3)
        if n <= 0 { __mem_store(ple_total_ptr, ple_target) }
        else {
            let prev3: i64 = __mem_load(ple_total_ptr)
            __mem_store(ple_total_ptr, prev3 + n)
        }
    }
    let ple_i_ptr: i64 = __malloc(8)
    __mem_store(ple_i_ptr, 0)
    while __mem_load(ple_i_ptr) < nl * pd {
        let i: i64 = __mem_load(ple_i_ptr)
        let val: f32 = __mem_load_bf16(buf + i * 2)
        let scaled_tok: f32 = val * g_ple_embed_scale
        __mem_store_f32(g_ple_tok + i * 4, to_bf16_val(scaled_tok))
        let pp: i64 = __mem_load(ple_i_ptr)
        __mem_store(ple_i_ptr, pp + 1)
    }

    // ple_ctx = (x @ ple_proj^T) * scale
    matmul_transpose_b(g_x, g_ple_proj, g_ple_ctx, 1, h, nl * pd)
    mut g_dbg_ple_ctx = __mem_load_f32(g_ple_ctx)
    scale_ple_ctx(nl * pd)

    // rmsnorm ple_ctx per layer
    let li_ptr: i64 = __malloc(8)
    __mem_store(li_ptr, 0)
    while __mem_load(li_ptr) < nl {
        let li: i64 = __mem_load(li_ptr)
        rmsnorm(g_ple_ctx + li * pd * 4, g_ple_norm, g_ple_ctx + li * pd * 4, pd, g_rms_eps)
        let p_li: i64 = __mem_load(li_ptr)
        __mem_store(li_ptr, p_li + 1)
    }

    // ple_input = (ple_ctx + ple_tok) * input_scale
    let i3_ptr: i64 = __malloc(8)
    __mem_store(i3_ptr, 0)
    while __mem_load(i3_ptr) < nl * pd {
        let i3: i64 = __mem_load(i3_ptr)
        let ctx: f32 = __mem_load_f32(g_ple_ctx + i3 * 4)
        let tok: f32 = __mem_load_f32(g_ple_tok + i3 * 4)
        let ple_in_val: f32 = (ctx + tok) * g_ple_input_scale
        __mem_store_f32(g_ple_input + i3 * 4, to_bf16_val(ple_in_val))
        let p3: i64 = __mem_load(i3_ptr)
        __mem_store(i3_ptr, p3 + 1)
    }
}

// === Copy residual ===
fn save_residual() {
    let h: i64 = g_hidden
    let d_ptr: i64 = __malloc(8)
    __mem_store(d_ptr, 0)
    while __mem_load(d_ptr) < h {
        let d: i64 = __mem_load(d_ptr)
        let val: f32 = __mem_load_f32(g_x + d * 4)
        __mem_store_f32(g_residual + d * 4, val)
        let p: i64 = __mem_load(d_ptr)
        __mem_store(d_ptr, p + 1)
    }
}

// === Add residual + normed to x ===
fn add_residual_normed() {
    let h: i64 = g_hidden
    let d_ptr: i64 = __malloc(8)
    __mem_store(d_ptr, 0)
    while __mem_load(d_ptr) < h {
        let d: i64 = __mem_load(d_ptr)
        let rv: f32 = __mem_load_f32(g_residual + d * 4)
        let nv: f32 = __mem_load_f32(g_normed + d * 4)
        __mem_store_f32(g_x + d * 4, rv + nv)
        let p: i64 = __mem_load(d_ptr)
        __mem_store(d_ptr, p + 1)
    }
}

// === Attention for one layer ===
fn compute_qkv(layer_idx: i64, pos: i64) {
                let h: i64 = g_hidden
                let nh: i64 = g_num_heads
                let nkv: i64 = g_num_kv_heads
                let hd: i64 = get_head_dim(layer_idx)
                let eps: f32 = g_rms_eps
    save_residual()
    rmsnorm(g_x, g_w_input_ln, g_normed, h, eps)
    matmul_transpose_b(g_normed, g_w_q_proj, g_q_buf, 1, h, nh * hd)
    let hh_ptr: i64 = __malloc(8)
    __mem_store(hh_ptr, 0)
    while __mem_load(hh_ptr) < nh {
        let hh: i64 = __mem_load(hh_ptr)
        rmsnorm(g_q_buf + hh * hd * 4, g_w_q_norm, g_q_buf + hh * hd * 4, hd, eps)
        let p: i64 = __mem_load(hh_ptr)
        __mem_store(hh_ptr, p + 1)
    }
    if is_kv_shared(layer_idx) == 0 {
        matmul_transpose_b(g_normed, g_w_k_proj, g_k_buf, 1, h, nkv * hd)
        matmul_transpose_b(g_normed, g_w_v_proj, g_v_buf, 1, h, nkv * hd)
        let hh2_ptr: i64 = __malloc(8)
        __mem_store(hh2_ptr, 0)
        while __mem_load(hh2_ptr) < nkv {
            let hh2: i64 = __mem_load(hh2_ptr)
            rmsnorm(g_k_buf + hh2 * hd * 4, g_w_k_norm, g_k_buf + hh2 * hd * 4, hd, eps)
            let p_hh2: i64 = __mem_load(hh2_ptr)
            __mem_store(hh2_ptr, p_hh2 + 1)
        }
    } else {
        // KV-shared layer: copy K/V from source layer's cache
        let src_layer: i64 = get_kv_source_layer(layer_idx)
        let src_hd: i64 = get_head_dim(src_layer)
        let kv_elem: i64 = nkv * src_hd
        let cache_stride: i64 = nkv * g_max_head_dim * 4
        let cache_off: i64 = src_layer * g_max_pos * cache_stride + pos * cache_stride
        let ci_ptr: i64 = __malloc(8)
        __mem_store(ci_ptr, 0)
        while __mem_load(ci_ptr) < kv_elem {
            let ci: i64 = __mem_load(ci_ptr)
            __mem_store_f32(g_k_buf + ci * 4, __mem_load_f32(g_kv_k + cache_off + ci * 4))
            __mem_store_f32(g_v_buf + ci * 4, __mem_load_f32(g_kv_v + cache_off + ci * 4))
            let pc: i64 = __mem_load(ci_ptr)
            __mem_store(ci_ptr, pc + 1)
        }
    }
}

fn apply_rope_and_vnorm(layer_idx: i64, pos: i64) {
    if is_kv_shared(layer_idx) == 1 {
        // KV-shared: K/V already have RoPE and V-norm from source layer
        return
    }
                let nh: i64 = g_num_heads
                let nkv: i64 = g_num_kv_heads
                let hd: i64 = get_head_dim(layer_idx)
                let eps: f32 = g_rms_eps
                let is_full: i64 = is_full_attention(layer_idx)
                let rt_ptr: i64 = __malloc(8)
                let pr_ptr: i64 = __malloc(8)
    __mem_store_f32(rt_ptr, 10000.0)
    __mem_store_f32(pr_ptr, 1.0)
    if is_full == 1 {
        __mem_store_f32(rt_ptr, 1000000.0)
        __mem_store_f32(pr_ptr, 0.25)
    }
    let rope_theta: f32 = __mem_load_f32(rt_ptr)
    let p_rot: f32 = __mem_load_f32(pr_ptr)
    apply_rope(g_q_buf, nh, hd, pos, rope_theta, p_rot)
    apply_rope(g_k_buf, nkv, hd, pos, rope_theta, p_rot)
    let hh3_ptr: i64 = __malloc(8)
    __mem_store(hh3_ptr, 0)
    while __mem_load(hh3_ptr) < nkv {
        let hh3: i64 = __mem_load(hh3_ptr)
        let base: i64 = g_v_buf + hh3 * hd * 4
        let ms_ptr: i64 = __malloc(8)
        __mem_store_f32(ms_ptr, 0.0)
        let di_ptr: i64 = __malloc(8)
        __mem_store(di_ptr, 0)
        while __mem_load(di_ptr) < hd {
            let di: i64 = __mem_load(di_ptr)
            let v1: f32 = __mem_load_f32(base + di * 4)
            let prev_ms: f32 = __mem_load_f32(ms_ptr)
            __mem_store_f32(ms_ptr, prev_ms + v1 * v1)
            let pd: i64 = __mem_load(di_ptr)
            __mem_store(di_ptr, pd + 1)
        }
        let ms: f32 = __mem_load_f32(ms_ptr)
        let ms_avg: f32 = ms / hd
        let scale: f32 = 1.0 / alang_sqrt(ms_avg + eps)
        let di2_ptr: i64 = __malloc(8)
        __mem_store(di2_ptr, 0)
        while __mem_load(di2_ptr) < hd {
            let di2: i64 = __mem_load(di2_ptr)
            let v2: f32 = __mem_load_f32(base + di2 * 4)
            __mem_store_f32(base + di2 * 4, v2 * scale)
            let pd2: i64 = __mem_load(di2_ptr)
            __mem_store(di2_ptr, pd2 + 1)
        }
        let ph3: i64 = __mem_load(hh3_ptr)
        __mem_store(hh3_ptr, ph3 + 1)
    }
}

fn copy_f32(src: i64, dst: i64, count: i64) {
    let i_ptr: i64 = __malloc(8)
    __mem_store(i_ptr, 0)
    while __mem_load(i_ptr) < count {
        let i: i64 = __mem_load(i_ptr)
        __mem_store_f32(dst + i * 4, __mem_load_f32(src + i * 4))
        let p: i64 = __mem_load(i_ptr)
        __mem_store(i_ptr, p + 1)
    }
}

fn store_kv_to_cache(layer_idx: i64, pos: i64) {
                let nkv: i64 = g_num_kv_heads
                let hd: i64 = get_head_dim(layer_idx)
                let kv_elem: i64 = nkv * hd
                let cache_stride: i64 = nkv * g_max_head_dim * 4
                let cache_off: i64 = layer_idx * g_max_pos * cache_stride + pos * cache_stride
    copy_f32(g_k_buf, g_kv_k + cache_off, kv_elem)
    copy_f32(g_v_buf, g_kv_v + cache_off, kv_elem)
}

fn build_kv_all(layer_idx: i64, pos: i64) {
    let nkv: i64 = g_num_kv_heads
    let hd: i64 = get_head_dim(layer_idx)
    let kv_elem: i64 = nkv * hd
    let kv_len: i64 = pos + 1
    let cache_stride: i64 = nkv * g_max_head_dim * 4
    let p2_ptr: i64 = __malloc(8)
    __mem_store(p2_ptr, 0)
    while __mem_load(p2_ptr) < kv_len {
        let p2: i64 = __mem_load(p2_ptr)
        let src: i64 = layer_idx * g_max_pos * cache_stride + p2 * cache_stride
        let dst: i64 = p2 * kv_elem * 4
        let ci2_ptr: i64 = __malloc(8)
        __mem_store(ci2_ptr, 0)
        while __mem_load(ci2_ptr) < kv_elem {
            let ci2: i64 = __mem_load(ci2_ptr)
            __mem_store_f32(g_k_all + dst + ci2 * 4, __mem_load_f32(g_kv_k + src + ci2 * 4))
            __mem_store_f32(g_v_all + dst + ci2 * 4, __mem_load_f32(g_kv_v + src + ci2 * 4))
            let pc2: i64 = __mem_load(ci2_ptr)
            __mem_store(ci2_ptr, pc2 + 1)
        }
        let pp2: i64 = __mem_load(p2_ptr)
        __mem_store(p2_ptr, pp2 + 1)
    }
}

fn store_kv_cache(layer_idx: i64, pos: i64) {
    store_kv_to_cache(layer_idx, pos)
    build_kv_all(layer_idx, pos)
}

fn gqa_expand(layer_idx: i64, pos: i64) {
                let nh: i64 = g_num_heads
                let nkv: i64 = g_num_kv_heads
                let hd: i64 = get_head_dim(layer_idx)
                let kv_len: i64 = pos + 1
                let n_rep: i64 = nh / nkv
    let p3_ptr: i64 = __malloc(8)
    __mem_store(p3_ptr, 0)
    while __mem_load(p3_ptr) < kv_len {
        let p3: i64 = __mem_load(p3_ptr)
        let hh4_ptr: i64 = __malloc(8)
        __mem_store(hh4_ptr, 0)
        while __mem_load(hh4_ptr) < nh {
            let hh4: i64 = __mem_load(hh4_ptr)
            let src_h: i64 = hh4 / n_rep
            let src2: i64 = (p3 * nkv + src_h) * hd * 4
            let dst2: i64 = (p3 * nh + hh4) * hd * 4
            let di3_ptr: i64 = __malloc(8)
            __mem_store(di3_ptr, 0)
            while __mem_load(di3_ptr) < hd {
                let di3: i64 = __mem_load(di3_ptr)
                __mem_store_f32(g_k_exp + dst2 + di3 * 4, __mem_load_f32(g_k_all + src2 + di3 * 4))
                __mem_store_f32(g_v_exp + dst2 + di3 * 4, __mem_load_f32(g_v_all + src2 + di3 * 4))
                let pd3: i64 = __mem_load(di3_ptr)
                __mem_store(di3_ptr, pd3 + 1)
            }
            let ph4: i64 = __mem_load(hh4_ptr)
            __mem_store(hh4_ptr, ph4 + 1)
        }
        let pp3: i64 = __mem_load(p3_ptr)
        __mem_store(p3_ptr, pp3 + 1)
    }
}

fn compute_attn_scores(layer_idx: i64, pos: i64) {
                let nh: i64 = g_num_heads
                let hd: i64 = get_head_dim(layer_idx)
                let kv_len: i64 = pos + 1
    let hh5_ptr: i64 = __malloc(8)
    __mem_store(hh5_ptr, 0)
    while __mem_load(hh5_ptr) < nh {
        let hh5: i64 = __mem_load(hh5_ptr)
        let p4_ptr: i64 = __malloc(8)
        __mem_store(p4_ptr, 0)
        while __mem_load(p4_ptr) < kv_len {
            let p4: i64 = __mem_load(p4_ptr)
            let score_off: i64 = hh5 * kv_len * 4 + p4 * 4
            __mem_store_f32(g_scores + score_off, 0.0)
            let di4_ptr: i64 = __malloc(8)
            __mem_store(di4_ptr, 0)
            while __mem_load(di4_ptr) < hd {
                let di4: i64 = __mem_load(di4_ptr)
                let q_val: f32 = __mem_load_f32(g_q_buf + hh5 * hd * 4 + di4 * 4)
                let k_val: f32 = __mem_load_f32(g_k_exp + (p4 * nh + hh5) * hd * 4 + di4 * 4)
                let prev_s: f32 = __mem_load_f32(g_scores + score_off)
                __mem_store_f32(g_scores + score_off, prev_s + q_val * k_val)
                let pd4: i64 = __mem_load(di4_ptr)
                __mem_store(di4_ptr, pd4 + 1)
            }
            let pp4: i64 = __mem_load(p4_ptr)
            __mem_store(p4_ptr, pp4 + 1)
        }
        softmax(g_scores + hh5 * kv_len * 4, kv_len)
        let ph5: i64 = __mem_load(hh5_ptr)
        __mem_store(hh5_ptr, ph5 + 1)
    }
}

fn compute_attn_output(layer_idx: i64, pos: i64) {
                let nh: i64 = g_num_heads
                let hd: i64 = get_head_dim(layer_idx)
                let h: i64 = g_hidden
                let eps: f32 = g_rms_eps
                let kv_len: i64 = pos + 1
    let hh6_ptr: i64 = __malloc(8)
    __mem_store(hh6_ptr, 0)
    while __mem_load(hh6_ptr) < nh {
        let hh6: i64 = __mem_load(hh6_ptr)
        let di5_ptr: i64 = __malloc(8)
        __mem_store(di5_ptr, 0)
        while __mem_load(di5_ptr) < hd {
            let di5: i64 = __mem_load(di5_ptr)
            let out_off: i64 = hh6 * hd * 4 + di5 * 4
            __mem_store_f32(g_attn_out + out_off, 0.0)
            let p5_ptr: i64 = __malloc(8)
            __mem_store(p5_ptr, 0)
            while __mem_load(p5_ptr) < kv_len {
                let p5: i64 = __mem_load(p5_ptr)
                let s_val: f32 = __mem_load_f32(g_scores + hh6 * kv_len * 4 + p5 * 4)
                let v_val: f32 = __mem_load_f32(g_v_exp + (p5 * nh + hh6) * hd * 4 + di5 * 4)
                let prev_o: f32 = __mem_load_f32(g_attn_out + out_off)
                __mem_store_f32(g_attn_out + out_off, prev_o + s_val * v_val)
                let pp5: i64 = __mem_load(p5_ptr)
                __mem_store(p5_ptr, pp5 + 1)
            }
            let pd5: i64 = __mem_load(di5_ptr)
            __mem_store(di5_ptr, pd5 + 1)
        }
        let ph6: i64 = __mem_load(hh6_ptr)
        __mem_store(hh6_ptr, ph6 + 1)
    }
    matmul_transpose_b(g_attn_out, g_w_o_proj, g_o_out, 1, nh * hd, h)
    rmsnorm(g_o_out, g_w_post_attn_ln, g_normed, h, eps)
    add_residual_normed()
}

fn forward_attention(layer_idx: i64, pos: i64) {
    compute_qkv(layer_idx, pos)
    apply_rope_and_vnorm(layer_idx, pos)
    store_kv_cache(layer_idx, pos)
    gqa_expand(layer_idx, pos)
    compute_attn_scores(layer_idx, pos)
    compute_attn_output(layer_idx, pos)
}

fn forward_mlp() {
                let h: i64 = g_hidden
                let inter: i64 = g_cur_inter_size

    save_residual()
    rmsnorm(g_x, g_w_pre_ff_ln, g_normed, h, g_rms_eps)
    matmul_transpose_b(g_normed, g_w_gate, g_mlp_gate, 1, h, inter)
    matmul_transpose_b(g_normed, g_w_up, g_mlp_up, 1, h, inter)
    gelu(g_mlp_gate, g_mlp_inter, inter)
    let i_ptr: i64 = __malloc(8)
    __mem_store(i_ptr, 0)
    while __mem_load(i_ptr) < inter {
        let i: i64 = __mem_load(i_ptr)
        let gv: f32 = __mem_load_f32(g_mlp_inter + i * 4)
        let uv: f32 = __mem_load_f32(g_mlp_up + i * 4)
        __mem_store_f32(g_mlp_inter + i * 4, gv * uv)
        let p: i64 = __mem_load(i_ptr)
        __mem_store(i_ptr, p + 1)
    }
    matmul_transpose_b(g_mlp_inter, g_w_down, g_mlp_out, 1, inter, h)
    rmsnorm(g_mlp_out, g_w_post_ff_ln, g_normed, h, g_rms_eps)
    add_residual_normed()
}

// === PLE layer ===
fn forward_ple_layer(layer_idx: i64) {
                let h: i64 = g_hidden
                let pd: i64 = g_ple_dim

    save_residual()
    matmul_transpose_b(g_x, g_w_ple_gate, g_ple_g, 1, h, pd)
    gelu(g_ple_g, g_ple_g, pd)
                let ple_base: i64 = g_ple_input + layer_idx * pd * 4
    let i_ptr2: i64 = __malloc(8)
    __mem_store(i_ptr2, 0)
    while __mem_load(i_ptr2) < pd {
        let i: i64 = __mem_load(i_ptr2)
        let gv: f32 = __mem_load_f32(g_ple_g + i * 4)
        let iv: f32 = __mem_load_f32(ple_base + i * 4)
        __mem_store_f32(g_ple_g + i * 4, gv * iv)
        let p2: i64 = __mem_load(i_ptr2)
        __mem_store(i_ptr2, p2 + 1)
    }
    matmul_transpose_b(g_ple_g, g_w_ple_proj_layer, g_ple_proj_out, 1, pd, h)
    rmsnorm(g_ple_proj_out, g_w_post_ple_ln, g_normed, h, g_rms_eps)
    add_residual_normed()
    let d_ptr2: i64 = __malloc(8)
    __mem_store(d_ptr2, 0)
    while __mem_load(d_ptr2) < h {
        let d: i64 = __mem_load(d_ptr2)
        let xd: f32 = __mem_load_f32(g_x + d * 4)
        __mem_store_f32(g_x + d * 4, xd * g_layer_scalar)
        let p3: i64 = __mem_load(d_ptr2)
        __mem_store(d_ptr2, p3 + 1)
    }
}

// === Main forward pass ===
// Truncate f32 to bf16 (zero lower 16 bits of f32 bit pattern)
fn to_bf16_val(val: f32) (r: f32) {
    let tmp1: f32 = __trunc_bf16(val)
    let tmp2: f32 = __trunc_bf16(tmp1)
    let tmp3: f32 = __trunc_bf16(tmp2)
    let tmp4: f32 = __trunc_bf16(tmp3)
    let tmp5: f32 = __trunc_bf16(tmp4)
    let tmp6: f32 = __trunc_bf16(tmp5)
    let tmp7: f32 = __trunc_bf16(tmp6)
    let tmp8: f32 = __trunc_bf16(tmp7)
    let tmp9: f32 = __trunc_bf16(tmp8)
    let tmp10: f32 = __trunc_bf16(tmp9)
    let tmp11: f32 = __trunc_bf16(tmp10)
    let tmp12: f32 = __trunc_bf16(tmp11)
    let tmp13: f32 = __trunc_bf16(tmp12)
    mut r = __trunc_bf16(tmp13)
}

fn convert_bf16_scaled(buf: i64, dst: i64, count: i64, scale: f32) {
    let i_ptr: i64 = __malloc(8)
    __mem_store(i_ptr, 0)
    while __mem_load(i_ptr) < count {
        let i: i64 = __mem_load(i_ptr)
        let val: f32 = __mem_load_bf16(buf + i * 2)
        let scaled: f32 = val * scale
        __mem_store_f32(dst + i * 4, to_bf16_val(scaled))
        let p: i64 = __mem_load(i_ptr)
        __mem_store(i_ptr, p + 1)
    }
}

fn load_embedding(token_id: i64) {
    let h: i64 = g_hidden
    let off: i64 = g_embed_offset + token_id * h * 2
    sys_lseek(g_st_fp, off, 0)
    let buf: i64 = __malloc(h * 2)
    let rp: i64 = __malloc(8)
    __mem_store(rp, 0)
    let tgt: i64 = h * 2
    while __mem_load(rp) < tgt {
        let cur: i64 = __mem_load(rp)
        let n: i64 = sys_read(g_st_fp, buf + cur, tgt - cur)
        if n <= 0 { __mem_store(rp, tgt) }
        else {
            let p: i64 = __mem_load(rp)
            __mem_store(rp, p + n)
        }
    }
    convert_bf16_scaled(buf, g_x, h, g_embed_scale)
}

fn compute_logits() {
                let h: i64 = g_hidden
                let vs: i64 = g_vocab_size
                let lm_row: i64 = __malloc(h * 4)
    let vi_ptr: i64 = __malloc(8)
    __mem_store(vi_ptr, 0)
    while __mem_load(vi_ptr) < vs {
        let vi: i64 = __mem_load(vi_ptr)
        st_load_bf16_row(g_st_fp, g_lm_head_offset, vi, h, lm_row)
        let lt_ptr: i64 = __malloc(8)
        __mem_store(lt_ptr, 0)
        while __mem_load(lt_ptr) < h {
            let lt: i64 = __mem_load(lt_ptr)
            let raw_val: f32 = __mem_load_f32(lm_row + lt * 4)
            let scaled1: f32 = to_bf16_val(raw_val * g_embed_scale)
            let unscaled: f32 = to_bf16_val(scaled1 / g_embed_scale)
            __mem_store_f32(lm_row + lt * 4, unscaled)
            let plt: i64 = __mem_load(lt_ptr)
            __mem_store(lt_ptr, plt + 1)
        }
        __mem_store_f32(g_logits + vi * 4, 0.0)
        let di_ptr: i64 = __malloc(8)
        __mem_store(di_ptr, 0)
        while __mem_load(di_ptr) < h {
            let di: i64 = __mem_load(di_ptr)
            let nval: f32 = to_bf16_val(__mem_load_f32(g_normed + di * 4))
            let lval: f32 = __mem_load_f32(lm_row + di * 4)
            let prev_l: f32 = __mem_load_f32(g_logits + vi * 4)
            __mem_store_f32(g_logits + vi * 4, prev_l + nval * lval)
            let pd: i64 = __mem_load(di_ptr)
            __mem_store(di_ptr, pd + 1)
        }
        let pv: i64 = __mem_load(vi_ptr)
        __mem_store(vi_ptr, pv + 1)
    }
}

fn apply_logit_softcapping() {
    let vs: i64 = g_vocab_size
    let i_ptr3: i64 = __malloc(8)
    __mem_store(i_ptr3, 0)
    while __mem_load(i_ptr3) < vs {
        let i: i64 = __mem_load(i_ptr3)
        let val: f32 = __mem_load_f32(g_logits + i * 4)
        let scaled: f32 = val / g_logit_softcapping
        let tanhed: f32 = alang_tanh(scaled)
        __mem_store_f32(g_logits + i * 4, tanhed * g_logit_softcapping)
        let p4: i64 = __mem_load(i_ptr3)
        __mem_store(i_ptr3, p4 + 1)
    }
}

fn alang_forward(token_id: i64, pos: i64) (r: i64) {
    let h: i64 = g_hidden
    let nl: i64 = g_num_layers
    let vs: i64 = g_vocab_size

    // Load embedding
    if g_embed_offset < 0 {
        mut r = 0
        return
    }
    load_embedding(token_id)
    forward_ple(token_id)
    let li_ptr: i64 = __malloc(8)
    __mem_store(li_ptr, 0)
    while __mem_load(li_ptr) < nl {
        let li: i64 = __mem_load(li_ptr)
        alang_load_layer_weights(li)
        forward_attention(li, pos)
        forward_mlp()
        forward_ple_layer(li)
        let p_li: i64 = __mem_load(li_ptr)
        __mem_store(li_ptr, p_li + 1)
    }

    mut g_dbg_embed = __mem_load(g_x)
    // Final norm + LM head
    rmsnorm(g_x, g_norm, g_normed, h, g_rms_eps)
    compute_logits()
    apply_logit_softcapping()
    mut r = argmax(g_logits, vs)
}

// === Reset KV cache ===
fn alang_reset_kv() {
                let nl: i64 = g_num_layers
                let nkv: i64 = g_num_kv_heads
                let mhd: i64 = g_max_head_dim
                let mp: i64 = g_max_pos
                let total: i64 = nl * mp * nkv * mhd * 4
    let i: i64 = 0
    while i < total {
        __mem_store_f32(g_kv_k + i * 4, 0.0)
        __mem_store_f32(g_kv_v + i * 4, 0.0)
        mut i = i + 1
    }
}
