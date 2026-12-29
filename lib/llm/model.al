// The LLM library (lib/llm): what the CPU engine knows of a model.
//
// A model is a stack of layers; a layer is an attention and a
// feed-forward part, each of a kind, with the norms around them.  The
// families (gemma4.al, glm5.al, decoder.al) fill these tables from the
// model's config.json and the shapes of its tensors; the engine
// (engine.al, attn.al, mla.al, linear.al, ffn.al) computes from them and
// knows no family.

// === Kinds ===

const FAM_GEMMA4 = 1    // Gemma 4: E2B, E4B, 12B, 26B-A4B, 31B
const FAM_GLM5 = 2      // GLM-5, 5.2, 5.3 (glm_moe_dsa) and DeepSeek-V3, V3.2
const FAM_DECODER = 3   // Llama, Qwen, Mistral, GLM-4.5 and their like
const FAM_GLIMMER = 4   // Muse Glimmer (muse_glimmer)

const ATT_STD = 0       // q, k, v and o matrices; keys and values per head
const ATT_MLA = 1       // latent attention: keys and values from one small vector
const ATT_LINEAR = 2    // linear attention (Gated DeltaNet): a state of a fixed
                        // size per head in place of a cache of positions

const FFN_MLP = 0       // gate, up, down
const FFN_GEMMA_MOE = 1 // an MLP, and experts that a softmax router picks
const FFN_DS_MOE = 2    // experts that a sigmoid router picks, and a shared one

const ACT_GELU = 0      // gelu with tanh
const ACT_SILU = 1      // x * sigmoid(x)

const ROPE_SPLIT = 0    // pair i is (x[i], x[i + fh])
const ROPE_PAIRS = 1    // pair i is (x[2 i], x[2 i + 1]); written back split

// === The model ===

let g_family: i64 = 0
let g_h: i64 = 0        // hidden size
let g_nl: i64 = 0       // layers
let g_nh: i64 = 0       // query heads
let g_window: i64 = 512 // the sliding window of the local layers
let g_act: i64 = 0      // ACT_*, of every MLP and expert
let g_eps: f64 = 0.000001          // of the norms
let g_embed_scale: f64 = 1.0       // the embeddings times this
let g_embed_norm: i64 = 0          // 1: the embeddings get a norm without weights
let g_logit_scale: f64 = 1.0       // the logits times this, before the cap
let g_softcap: f64 = 0.0           // logits = cap * tanh(logits / cap); 0: none

let g_embed: i64 = 0        // embed_tokens: g_vocab rows of g_h
let g_embed_ty: i64 = 0     // their type (ST_*)
let g_head: i64 = 0         // the output layer: a matrix of g_vocab rows of g_h
let g_final_norm: i64 = 0   // f32

// the largest sizes over all layers, for the buffers
let g_max_hd: i64 = 0       // head size
let g_qn: i64 = 0           // all query heads of a token
let g_kvn: i64 = 0          // all key (or value) heads of a token
let g_max_inter: i64 = 0    // the middle of an MLP or a shared expert

// Per-layer inputs (Gemma 4 E2B and E4B): 0 when the model has none.
let g_pd: i64 = 0           // size of a per-layer input
let g_ple_embed: i64 = 0    // embed_tokens_per_layer: g_vocab rows of g_nl * g_pd
let g_ple_embed_ty: i64 = 0
let g_ple_proj: i64 = 0     // per_layer_model_projection: a matrix
let g_ple_norm: i64 = 0     // f32
let g_ple_embed_scale: f64 = 16.0
let g_ple_proj_scale: f64 = 0.0
let g_ple_in_scale: f64 = 0.7071067811865476   // 1 / sqrt(2)

// Experts.
let g_ne: i64 = 0           // experts of a layer
let g_topk: i64 = 0         // experts a token takes
let g_moe_inter: i64 = 0    // the middle of an expert
let g_route_scale: f64 = 1.0    // FFN_DS_MOE: the weights times this
let g_route_norm: i64 = 1       // FFN_DS_MOE: 1 when the weights are made to sum to 1
let g_route_groups: i64 = 1     // FFN_DS_MOE: groups of experts,
let g_route_top_groups: i64 = 1 // and how many of them a token may take from

// Latent attention (ATT_MLA).
let g_q_rank: i64 = 0       // the size of the query's small vector
let g_kv_rank: i64 = 0      // the size of the latent of keys and values
let g_nope: i64 = 0         // the part of a key head that is not rotated
let g_rope_dim: i64 = 0     // the part that is (one for all heads)
let g_vd: i64 = 0           // the size of a value head
let g_idx_heads: i64 = 0    // the index: heads,
let g_idx_hd: i64 = 0       // head size,
let g_idx_topk: i64 = 0     // and the positions a token attends to
let g_idx_pairs: i64 = 1    // 1: the index rotates pairs (GLM); 0: halves (DeepSeek)

// Linear attention (ATT_LINEAR, linear.al): the same sizes in every such
// layer.
let g_ln_nk: i64 = 0        // key heads (and query heads)
let g_ln_nv: i64 = 0        // value heads: a multiple of g_ln_nk
let g_ln_dk: i64 = 0        // the size of a key head
let g_ln_dv: i64 = 0        // of a value head
let g_ln_kern: i64 = 0      // the width of the convolution over positions
let g_ln_cd: i64 = 0        // its channels: the queries, keys and values of a
                            // token, 2 * g_ln_nk * g_ln_dk + g_ln_nv * g_ln_dv

// A layer.
struct Layer {
    att: i64,           // ATT_*
    ffn: i64,           // FFN_*
    // the norms before and behind the two parts: f32 weights, 0 for none
    n_att_in: i64,
    n_att_out: i64,
    n_ffn_in: i64,
    n_ffn_out: i64,
    scalar: f64,        // the output of the layer times this (1.0: none)
    post_eps: f64,      // the eps of the norms behind the two parts (0.0:
                        // g_eps, as every other norm)

    // ATT_STD
    hd: i64,            // head size
    nkv: i64,           // key and value heads
    full: i64,          // 1: every position; 0: the last g_window
    rope: i64,          // its rotation: an index of g_ropes
    shared: i64,        // 1: it takes the keys and values of layer kv_src
    kv_src: i64,
    k_eq_v: i64,        // 1: the values are the keys before their norm
    head_norm: i64,     // 1: q_norm and k_norm
    v_norm: i64,        // 1: the values get a norm without weights
    gated: i64,         // 1: the q matrix gives each head's query and then a
                        // gate as large; 2: the matrix g_proj gives the
                        // gates; the attention times sigmoid(gate)
    g_proj: i64,        // gated == 2: the matrix of the gates (Muse Glimmer)
    att_scale: f64,     // the scores times this (1.0: none)
    q: i64,             // matrices (mat.al)
    k: i64,
    v: i64,
    o: i64,
    q_bias: i64,        // f32, 0 for none
    k_bias: i64,
    v_bias: i64,
    o_bias: i64,
    q_norm: i64,        // f32
    k_norm: i64,
    kc: i64,            // the cache of keys: kv_rows(li) rows of hd numbers
    vc: i64,            // for each of nkv heads, and of values (cache.al)

    // ATT_MLA
    qa: i64,            // q_a_proj: g_q_rank rows of g_h
    qa_norm: i64,       // f32
    qb: i64,            // q_b_proj: g_nh * (g_nope + g_rope_dim) rows of g_q_rank
    kva: i64,           // kv_a_proj_with_mqa: g_kv_rank + g_rope_dim rows of g_h
    kva_norm: i64,      // f32
    kbt: i64,           // per head, the key rows of kv_b_proj turned over:
                        // g_nh * g_kv_rank rows of g_nope
    vb: i64,            // per head, its value rows: g_nh * g_vd rows of g_kv_rank
    lat: i64,           // the cache: g_max_pos * (g_kv_rank + g_rope_dim) floats
    idx: i64,           // 1: it has an index; 2: it takes the positions the
                        // last index chose; 0: it attends to every position
    iq: i64,            // index: wq_b, g_idx_heads * g_idx_hd rows of g_q_rank
    ik: i64,            // wk: g_idx_hd rows of g_h
    iw: i64,            // weights_proj: g_idx_heads rows of g_h
    ik_norm: i64,       // f32: the weights and
    ik_bias: i64,       // the biases of the norm of its keys
    ikc: i64,           // the cache of its keys: g_max_pos * g_idx_hd floats

    // ATT_LINEAR (the output matrix is o)
    lqkv: i64,          // in_proj_qkv: g_ln_cd rows of g_h
    lz: i64,            // in_proj_z: the gates of the output, nv * dv rows
    lb: i64,            // in_proj_b: g_ln_nv rows (beta, how much a token writes)
    la: i64,            // in_proj_a: g_ln_nv rows (how fast the state fades)
    lconv: i64,         // f32: the convolution's weights turned over:
                        // g_ln_kern vectors of g_ln_cd, the oldest position first
    lneg_a: i64,        // f32, g_ln_nv: -exp(A_log)
    ldt: i64,           // f32, g_ln_nv: dt_bias
    lnorm: i64,         // f32, g_ln_dv: the norm of a value head's output
    lstate: i64,        // its state in g_ls (linear.al): the offset of its
                        // floats, the last g_ln_kern - 1 inputs of the
                        // convolution and then the heads' matrices

    // the MLP (FFN_MLP, FFN_GEMMA_MOE) or the shared expert (FFN_DS_MOE)
    inter: i64,
    gate: i64,
    up: i64,
    down: i64,

    // per-layer inputs (Gemma 4)
    ple_gate: i64,      // per_layer_input_gate: a matrix, 0 for none
    ple_proj: i64,      // per_layer_projection
    n_ple: i64,         // post_per_layer_input_norm, f32

    // experts
    router: i64,        // a matrix of g_ne rows of g_h
    r_scale: i64,       // FFN_GEMMA_MOE: f32, g_h
    r_expert: i64,      // FFN_GEMMA_MOE: f32, g_ne: per_expert_scale
    r_bias: i64,        // FFN_DS_MOE: f32, g_ne: added to choose, not to weigh
    n_moe_in: i64,      // FFN_GEMMA_MOE: pre_feedforward_layernorm_2
    n_mlp_out: i64,     //   post_feedforward_layernorm_1
    n_moe_out: i64,     //   post_feedforward_layernorm_2
    e_first: i64        // its first expert's matrices: 3 for every expert
                        // (gate, up, down), one after the other
}

let g_layers: [Layer]

// A rotation of positions: pair i of a head turns by pos * theta^(-i /
// den), for the first half pairs of the head (or of its rotated part).
struct Rope {
    kind: i64,          // ROPE_*
    half: i64,          // the pairs that turn
    fh: i64,            // ROPE_SPLIT: the second element of a pair lies fh further
    den: f64,
    ln_theta: f64,
    freqs: i64          // 0, or the address of half f64: what pair i
                        // turns by for a position, in place of the rule
}

let g_ropes: [Rope]
let g_nropes: i64 = 0
let g_rope_m: i64 = 0       // the most pairs of a rotation

// A new rotation, or the one like it that is there: its index.
fn rope_new(kind: i64, half: i64, fh: i64, den: f64, ln_theta: f64) (r: i64) {
    if g_ropes.len == 0 {
        mut g_ropes = make([Rope], 8)
    }
    let i: i64 = 0
    while i < g_nropes {
        if g_ropes[i].freqs == 0 && g_ropes[i].kind == kind && g_ropes[i].half == half && g_ropes[i].fh == fh && g_ropes[i].den == den && g_ropes[i].ln_theta == ln_theta {
            return i
        }
        mut i = i + 1
    }
    if g_nropes >= g_ropes.len {
        mut r = fail("too many kinds of rotations")
    }
    mut g_ropes[g_nropes] = Rope { kind: kind, half: half, fh: fh, den: den, ln_theta: ln_theta }
    if half > g_rope_m {
        mut g_rope_m = half
    }
    mut g_nropes = g_nropes + 1
    mut r = g_nropes - 1
}

// A new rotation whose pairs turn by the half numbers at freqs (f64) for
// a position: its index.
fn rope_new_freqs(kind: i64, half: i64, fh: i64, freqs: i64) (r: i64) {
    if g_ropes.len == 0 {
        mut g_ropes = make([Rope], 8)
    }
    if g_nropes >= g_ropes.len {
        mut r = fail("too many kinds of rotations")
    }
    mut g_ropes[g_nropes] = Rope { kind: kind, half: half, fh: fh, den: 1.0, ln_theta: 0.0, freqs: freqs }
    if half > g_rope_m {
        mut g_rope_m = half
    }
    mut g_nropes = g_nropes + 1
    mut r = g_nropes - 1
}

// The natural logarithm of x > 0 (for the bases of rotations).
fn ln64(x: f64) (r: f64) {
    // the two bases of Gemma 4, to the last bit
    if x == 10000.0 {
        return 9.210340371976184
    }
    if x == 1000000.0 {
        return 13.815510557964274
    }
    // x = m * 2^k with m in [1, 2); ln m by the series of atanh
    let k: i64 = 0
    while x >= 2.0 {
        mut x = x * 0.5
        mut k = k + 1
    }
    while x < 1.0 {
        mut x = x * 2.0
        mut k = k - 1
    }
    let y: f64 = (x - 1.0) / (x + 1.0)
    let y2: f64 = y * y
    let s: f64 = 0.0
    let n: i64 = 59
    while n >= 1 {
        let nf: f64 = n
        mut s = 1.0 / nf + y2 * s
        mut n = n - 2
    }
    let kf: f64 = k
    mut r = 2.0 * y * s + kf * 0.6931471805599453
}
