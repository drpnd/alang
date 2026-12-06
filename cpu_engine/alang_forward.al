// ============================================================
// alang_forward.al — Pure alang Gemma-4 forward pass
// Uses alang_math.al functions. No C/C++ dependencies.
//
// Model state is stored in global variables.
// Weight tensors are loaded from safetensors files on demand.
// ============================================================

// === Model config globals ===
let g_hidden: i64 = 1536
let g_num_layers: i64 = 35
let g_num_heads: i64 = 8
let g_num_kv_heads: i64 = 1
let g_ple_dim: i64 = 256
let g_head_dim: i64 = 256
let g_vocab_size: i64 = 262144
let g_rms_eps: f32 = 0.00001
let g_inter_size: i64 = 6144

// === Model file state ===
let g_st_fp: i64 = 0          // safetensors file pointer
let g_st_header: i64 = 0      // header buffer pointer
let g_st_data_offset: i64 = 0 // data offset in safetensors file
let g_ple_fd: i64 = 0         // PLE embedding file descriptor
let g_ple_offset: i64 = 0     // PLE embedding offset in file

// === KV Cache ===
// Allocated as flat arrays: [num_layers][max_seq][nkv * head_dim]
let g_kv_k: i64 = 0
let g_kv_v: i64 = 0
let g_max_pos: i64 = 2048

// === Workspace buffers (reused across forward passes) ===
let g_x: i64 = 0              // hidden state [hidden]
let g_normed: i64 = 0         // normalized [hidden]
let g_q_buf: i64 = 0          // query [nh * hd]
let g_k_buf: i64 = 0          // key [nkv * hd]
let g_v_buf: i64 = 0          // value [nkv * hd]
let g_attn_out: i64 = 0       // attention output [nh * hd]
let g_o_out: i64 = 0          // O projection [hidden]
let g_mlp_gate: i64 = 0       // MLP gate [inter]
let g_mlp_up: i64 = 0         // MLP up [inter]
let g_mlp_inter: i64 = 0      // MLP intermediate [inter]
let g_mlp_out: i64 = 0        // MLP output [hidden]
let g_ple_ctx: i64 = 0        // PLE context [nl * ple_d]
let g_ple_input: i64 = 0      // PLE input [nl * ple_d]
let g_ple_tok: i64 = 0        // PLE token embedding [nl * ple_d]
let g_ple_g: i64 = 0          // PLE gate [ple_d]
let g_ple_proj_out: i64 = 0   // PLE projection output [hidden]
let g_logits: i64 = 0         // logits [vocab_size]
let g_scores: i64 = 0         // attention scores [nh * max_pos]
let g_k_all: i64 = 0          // all keys [max_pos * nkv * hd]
let g_v_all: i64 = 0          // all values [max_pos * nkv * hd]
let g_k_exp: i64 = 0          // expanded keys [max_pos * nh * hd]
let g_v_exp: i64 = 0          // expanded values [max_pos * nh * hd]
let g_residual: i64 = 0       // residual buffer [hidden]

// Initialize workspace buffers
fn alang_init_buffers() {
    let h: i64 = 0
    mut h = g_hidden
    let nl: i64 = 0
    mut nl = g_num_layers
    let nh: i64 = 0
    mut nh = g_num_heads
    let nkv: i64 = 0
    mut nkv = g_num_kv_heads
    let hd: i64 = 0
    mut hd = g_head_dim
    let pd: i64 = 0
    mut pd = g_ple_dim
    let inter: i64 = 0
    mut inter = g_inter_size
    let vs: i64 = 0
    mut vs = g_vocab_size
    let mp: i64 = 0
    mut mp = g_max_pos

    mut g_x = __malloc(h * 4)
    mut g_normed = __malloc(h * 4)
    mut g_q_buf = __malloc(nh * hd * 4)
    mut g_k_buf = __malloc(nkv * hd * 4)
    mut g_v_buf = __malloc(nkv * hd * 4)
    mut g_attn_out = __malloc(nh * hd * 4)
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
    mut g_k_all = __malloc(mp * nkv * hd * 4)
    mut g_v_all = __malloc(mp * nkv * hd * 4)
    mut g_k_exp = __malloc(mp * nh * hd * 4)
    mut g_v_exp = __malloc(mp * nh * hd * 4)
    mut g_residual = __malloc(h * 4)

    // KV cache
    mut g_kv_k = __malloc(nl * mp * nkv * hd * 4)
    mut g_kv_v = __malloc(nl * mp * nkv * hd * 4)
}

// Load a weight tensor from safetensors into a pre-allocated f32 buffer
// Converts bf16 to f32
fn st_load_weight(name_ptr: i64, dst: i64, count: i64) {
    let offset: i64 = 0
    mut offset = st_find_tensor(g_st_header, name_ptr, g_st_data_offset)
    if offset < 0 {
        return
    }
    st_load_bf16_to_f32(g_st_fp, offset, count, dst)
}

// Forward pass: takes token_id and position, returns next token id
fn alang_forward(token_id: i64, pos: i64) (r: i64) {
    let h: i64 = 0
    mut h = g_hidden
    let nl: i64 = 0
    mut nl = g_num_layers
    let nh: i64 = 0
    mut nh = g_num_heads
    let nkv: i64 = 0
    mut nkv = g_num_kv_heads
    let hd: i64 = 0
    mut hd = g_head_dim
    let pd: i64 = 0
    mut pd = g_ple_dim
    let inter: i64 = 0
    mut inter = g_inter_size
    let vs: i64 = 0
    mut vs = g_vocab_size

    // Load embedding: x = embed_tokens[token_id]
    // We need to load from safetensors: embed_tokens.weight[token_id * h]
    // For now, use a simpler approach: load the row on demand
    let embed_name: i64 = 0
    mut embed_name = __malloc(32)
    // "embed_tokens.weight"
    __byte_store(embed_name, 0, 101)  // e
    __byte_store(embed_name, 1, 109)  // m
    __byte_store(embed_name, 2, 98)   // b
    __byte_store(embed_name, 3, 101)  // e
    __byte_store(embed_name, 4, 100)  // d
    __byte_store(embed_name, 5, 95)   // _
    __byte_store(embed_name, 6, 116)  // t
    __byte_store(embed_name, 7, 111)  // o
    __byte_store(embed_name, 8, 107)  // k
    __byte_store(embed_name, 9, 101)  // e
    __byte_store(embed_name, 10, 110) // n
    __byte_store(embed_name, 11, 115) // s
    __byte_store(embed_name, 12, 46)  // .
    __byte_store(embed_name, 13, 119) // w
    __byte_store(embed_name, 14, 101) // e
    __byte_store(embed_name, 15, 105) // i
    __byte_store(embed_name, 16, 103) // g
    __byte_store(embed_name, 17, 104) // h
    __byte_store(embed_name, 18, 116) // t
    __byte_store(embed_name, 19, 0)

    let embed_offset: i64 = 0
    mut embed_offset = st_find_tensor(g_st_header, embed_name, g_st_data_offset)
    // Load just one row: token_id * h bf16 values
    st_load_bf16_row(g_st_fp, embed_offset, token_id, h, g_x)

    // For now, return token_id + 1 as placeholder
    // Full forward pass implementation continues here...
    // (This will be filled in with the complete transformer computation)

    mut r = token_id + 1
}
