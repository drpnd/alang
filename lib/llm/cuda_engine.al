// The LLM library (lib/llm): the engine on NVIDIA's GPUs, through CUDA
// (lib/cuda.al).  The backend that --backend cuda chooses (cpu_mlx.al).
//
//   PROGRAM MODEL --backend cuda [--bf16] [--batch B] [--max-pos P]
//           [--cache bf16|f32] [--trace] [--chat | --serve ...] ...
//
// It reads the model as the CPU engine does (model_read, engine.al) and
// runs the same layers with kernels of its own on the GPU
// (cuda_kernels.cu, which cuda_embed.sh turns into the PTX of
// cuda_kernels.al): layers of attention with keys and values per head
// (ATT_STD) and an MLP (FFN_MLP), with everything model.al says of them:
// Gemma 4 E2B, E4B, 12B and 31B (the per-layer inputs, the layers that
// share keys and values, k = v, the windows of the local layers, the two
// rotations, the scalars of the layers, the cap of the logits), Llama,
// Mistral, Qwen 2 and 3 (biases, norms of the heads, windows) and Muse
// Glimmer (the gates of the attention, the norms of the embeddings, the
// layers without a rotation), from safetensors files or from the blocks
// of a GGUF file.  Experts, latent attention and linear attention are the
// CPU engine's (and linear attention MLX's too).
//
// The weights.  At the start every matrix goes onto the GPU:
//
//   (default)      8-bit: bf16, f16 and f32 weights become q8 on the GPU
//                  (a scale for every 32 weights of a row: the numbers of
//                  the CPU engine's 8-bit copies, to the bit), and the
//                  Q4_K, Q6_K and Q4_0 blocks of a GGUF file stay blocks;
//                  a vector becomes q8 or q8k before each product
//   --bf16         the values of the file (bf16 or f32), times f32 vectors
//
// Every product of an 8-bit matrix is the CPU engine's to the last bit
// (cuda_kernels.cu), and every kernel computes a token's numbers as it
// would alone, whatever the block: the norms, the attention (by pieces of
// 64 positions) and the products.  So a token is the same whether it came
// in a prompt of 512 or alone, as on the CPU; the two engines differ only
// in the norms, the exponentials and the attention's sums.
//
// The embeddings and the per-layer inputs (Gemma 4 E2B and E4B) stay in
// the file: the rows of a block's tokens are read there and sent to the
// GPU, as by the engine of MLX.  The hidden states, the norms and the
// attention are f32; the caches of keys and values bf16 (--cache f32:
// f32), with the rows of cache.al, and a slot of states.al keeps a copy
// of the windows on the GPU.  The prompt runs in blocks of 512 tokens
// unless --batch says otherwise (with --trace in those of the CPU, 32).
//
// The GPU is reached through the relay of lib/cuda.al (tools/cuda/build.sh
// builds it: alang-cuda-relay, with cc, without the CUDA toolkit); a
// block's launches go to it in one batch.  ALANG_CUDA_DEVICE chooses the
// GPU.

import "lib/target.al"
import "lib/buf.al"
import "lib/cuda.al"
import "lib/llm/cuda_kernels.al"

// === The kernels ===

const CU_THREADS = 128          // the threads of most blocks
const CU_TT = 4                 // the tokens a warp of a product takes at once
const CU_PIECE = 64             // the positions of a piece of the attention (ATT_PIECE)
const CU_STAGE = 67108864       // the bytes of the staging memory for the weights
const CU_PART_MAX = 536870912   // the most bytes of the pieces of the attention
const CU_Q6K_PAD = 224          // a Q6_K block on the GPU
const CU_LOGIT_PIECE = 4096     // the logits a block of k_logits takes
const CU_TC_MIN = 16            // from this many tokens, 8-bit and Q4_K, Q6_K products on the tensor cores

// The kinds of the source of k_wq8 (cuda_kernels.cu).
const CU_SRC_BF16 = 0
const CU_SRC_F16 = 1
const CU_SRC_F32 = 2

// The bits of k_heads's flags.
const CU_HEAD_NORM = 1
const CU_HEAD_KV = 2            // k = v
const CU_HEAD_VNORM = 4
const CU_HEAD_F32 = 8           // the caches are f32

let g_cuk_post: i64 = 0
let g_cuk_q8: i64 = 0
let g_cuk_wq8: i64 = 0
let g_cuk_q8k: i64 = 0
let g_cuk_mm_q8: i64 = 0
let g_cuk_mm_q8_tc: i64 = 0
let g_cuk_mm_parts: i64 = 0
let g_cuk_mm_q40: i64 = 0
let g_cuk_mm_q4k: i64 = 0
let g_cuk_mm_q4k_tc: i64 = 0
let g_cuk_mm_q6k_tc: i64 = 0
let g_cuk_mm_q6k: i64 = 0
let g_cuk_q6k_pad: i64 = 0
let g_cuk_q40_split: i64 = 0
let g_cuk_q80_split: i64 = 0
let g_cuk_mm_bf16: i64 = 0
let g_cuk_mm_f32: i64 = 0
let g_cuk_heads: i64 = 0
let g_cuk_att_part: i64 = 0
let g_cuk_att_join: i64 = 0
let g_cuk_act: i64 = 0
let g_cuk_bias: i64 = 0
let g_cuk_ple_in: i64 = 0
let g_cuk_ple_gate: i64 = 0
let g_cuk_logits: i64 = 0
let g_cuk_logits_join: i64 = 0

// === The model on the GPU ===

// A matrix of the model (an entry of g_mats, team.al) on the GPU.
struct CuMat {
    form: i64,      // MF_Q8, MF_Q40, MF_Q4K, MF_Q6K, MF_BF16, MF_F32
    w: i64,         // the bytes of the weights (q8, Q4_0: rows * cols and
                    // rows * cols / 2; Q4_K: the blocks; Q6_K: the blocks
                    // in CU_Q6K_PAD bytes each; bf16, f32: the values)
    s: i64,         // q8, Q4_0: the scales, f32, rows * cols / 32
    made: i64
}

// A layer's vectors on the GPU (0: none), and the caches of its keys and
// values (those of layer kv_src for a layer that shares them).
struct CuLayer {
    n_att_in: i64,
    n_att_out: i64,
    n_ffn_in: i64,
    n_ffn_out: i64,
    q_norm: i64,
    k_norm: i64,
    n_ple: i64,
    q_bias: i64,
    k_bias: i64,
    v_bias: i64,
    o_bias: i64,
    kc: i64,
    vc: i64
}

let g_cum: [CuMat]
let g_cul: [CuLayer]
// Per layer: the tables of k_mm_parts for its queries, gates, keys and
// values, and for the gate and up of its MLP (0: none, one launch for
// each matrix), and their rows in all.
let g_cu_att_parts: [i64]
let g_cu_att_np: [i64]
let g_cu_att_rows: [i64]
let g_cu_mlp_parts: [i64]
let g_cu_mlp_rows: [i64]
let g_cu_final: i64 = 0     // the last norm
let g_cu_ple_norm: i64 = 0
let g_cu_bytes: i64 = 0     // the bytes of the matrices on the GPU
let g_cu_q8_x: i64 = 0      // what is now in the q8 buffers (cu_prep)
let g_cu_q8_cols: i64 = 0
let g_cu_q8_n: i64 = 0
let g_cu_q8k_x: i64 = 0     // and in the q8k buffer
let g_cu_q8k_cols: i64 = 0
let g_cu_q8k_n: i64 = 0

// The buffers of a block on the GPU (addresses).
let g_cud_x: i64 = 0        // the hidden states, g_h a token
let g_cud_xn: i64 = 0       // normed
let g_cud_xb: i64 = 0       // a q8 vector's bytes, g_cu_cols a token
let g_cud_xs: i64 = 0       // and its scales
let g_cud_xk: i64 = 0       // a q8k vector
let g_cud_q: i64 = 0        // the queries, g_qn a token
let g_cud_qg: i64 = 0       // gated 1: the queries and gates, 2 g_qn
let g_cud_gt: i64 = 0       // the gates, g_qn
let g_cud_k: i64 = 0        // the keys and values, g_kvn
let g_cud_v: i64 = 0
let g_cud_att: i64 = 0      // the attention, g_qn
let g_cud_o: i64 = 0        // the output of a part, g_h
let g_cud_gate: i64 = 0     // the MLP, g_max_inter
let g_cud_up: i64 = 0
let g_cud_ptok: i64 = 0     // per-layer inputs: the tokens' rows,
let g_cud_pctx: i64 = 0     // the projection,
let g_cud_pin: i64 = 0      // the inputs, g_nl * g_pd a token,
let g_cud_pg: i64 = 0       // and a layer's gates, g_pd
let g_cud_rc: i64 = 0       // the rotations: cos and sin, as g_rcos (attn.al)
let g_cud_rs: i64 = 0
let g_cud_part: i64 = 0     // the pieces of the attention
let g_cud_lg: i64 = 0       // the logits, g_vocab a row
let g_cud_best: i64 = 0     // the best token of each row (i32)
let g_cud_top: i64 = 0      // and its logit (f32)
let g_cud_pbest: i64 = 0    // the same for each piece of each row
let g_cud_ptop: i64 = 0
let g_cud_stage: i64 = 0    // the weights on their way
let g_cu_cols: i64 = 0      // the most columns of a matrix
let g_cu_group: i64 = 1     // the tokens of the attention at once
let g_cu_pieces: i64 = 0    // the most pieces a token's attention has

// The same on the CPU, on their way to the GPU and back.
let g_cuh_x: [f32]
let g_cuh_pt: [f32]
let g_cuh_best: [i32]
let g_cuh_top: [f32]
let g_cua: [i64]            // the parameters of a launch

// The windows of the caches of every slot of states.al (0: none yet).
let g_cu_slot: [i64]

// === Launches ===

fn cu_go(k: i64, gx: i64, gy: i64, gz: i64, threads: i64, n: i64) {
    if g_cu_prof > 0 {
        cuda_mark(2)
        cuda_launch(k, gx, gy, gz, threads, 1, 1, 0, g_cua[..n])
        cuda_mark(3)
        let ns = cuda_elapsed(2, 3)
        if k < g_cu_prof_ns.len {
            mut g_cu_prof_ns[k] = g_cu_prof_ns[k] + ns
            mut g_cu_prof_n[k] = g_cu_prof_n[k] + 1
        }
        return
    }
    cuda_launch(k, gx, gy, gz, threads, 1, 1, 0, g_cua[..n])
}

// ALANG_CUDA_PROFILE=N: every launch timed alone (the GPU waits for each),
// and after N forward passes the time of each kernel on the standard
// error.
let g_cu_prof: i64 = 0
let g_cu_prof_left: i64 = 0
let g_cu_prof_ns: [i64]
let g_cu_prof_n: [i64]
let g_cu_prof_names: [string]

let g_cu_span: i64 = 0      // ALANG_CUDA_SPAN=1: the GPU's and the host's time of each forward pass

fn cu_prof_start() {
    if host_env("ALANG_CUDA_SPAN") != 0 {
        mut g_cu_span = 1
    }
    let v = host_env("ALANG_CUDA_PROFILE")
    if v == 0 {
        return
    }
    let n = 0
    let i = 0
    while __byte_load(v, i) >= '0' && __byte_load(v, i) <= '9' {
        mut n = n * 10 + __byte_load(v, i) - '0'
        mut i = i + 1
    }
    mut g_cu_prof = n
    mut g_cu_prof_left = n
    mut g_cu_prof_ns = make([i64], 64)
    mut g_cu_prof_n = make([i64], 64)
    mut g_cu_prof_names = make([string], 64)
}

fn cu_prof_name(k: i64, name: string) {
    if g_cu_prof > 0 && k < 64 {
        mut g_cu_prof_names[k] = name
    }
}

// After a forward pass: the table, after the N-th.
fn cu_prof_step() {
    if g_cu_prof == 0 {
        return
    }
    mut g_cu_prof_left = g_cu_prof_left - 1
    if g_cu_prof_left > 0 {
        return
    }
    let total = 0
    for k in 0..64 {
        mut total = total + g_cu_prof_ns[k]
    }
    let p = g_cu_prof
    let ms: f64 = total / 1000000.0
    let k = put_str(2, format("GPU time of the kernels over {p} forward passes: "))
    mut k = put_fixed1(2, ms)
    mut k = put_str(2, " ms\n")
    for j in 0..64 {
        if g_cu_prof_n[j] > 0 {
            let name = g_cu_prof_names[j]
            let c = g_cu_prof_n[j]
            let us = g_cu_prof_ns[j] / 1000
            let each = g_cu_prof_ns[j] / c
            mut k = put_str(2, format("  {name}: {c} launches, {us} us, {each} ns each\n"))
            mut g_cu_prof_ns[j] = 0
            mut g_cu_prof_n[j] = 0
        }
    }
    mut g_cu_prof_left = g_cu_prof
}

// Stop with the reason of CUDA when something failed.
fn cu_need(what: string) {
    if !cuda_ok() {
        let k = put_str(2, be_name())
        mut k = put_str(2, ": ")
        mut k = put_str(2, what)
        mut k = put_str(2, ": ")
        mut k = fail_bare(cuda_error())
    }
}

fn cu_alloc(bytes: i64, what: string) (d: i64) {
    mut d = cuda_alloc(bytes)
    if d == 0 {
        cu_need(what)
    }
}

// The kernels of cuda_kernels.al.
fn cu_kernels() {
    let b = make(Buf)
    let k = cuda_kernels_ptx(b)
    let m = cuda_module_bytes(buf_view(b))
    buf_free(b)
    cu_need("the kernels of the GPU")
    mut g_cuk_post = cuda_kernel(m, "k_post")
    mut g_cuk_q8 = cuda_kernel(m, "k_q8")
    mut g_cuk_wq8 = cuda_kernel(m, "k_wq8")
    mut g_cuk_q8k = cuda_kernel(m, "k_q8k")
    mut g_cuk_mm_q8 = cuda_kernel(m, "k_mm_q8")
    mut g_cuk_mm_q8_tc = cuda_kernel(m, "k_mm_q8_tc")
    mut g_cuk_mm_parts = cuda_kernel(m, "k_mm_parts")
    mut g_cuk_mm_q40 = cuda_kernel(m, "k_mm_q40")
    mut g_cuk_mm_q4k = cuda_kernel(m, "k_mm_q4k")
    mut g_cuk_mm_q4k_tc = cuda_kernel(m, "k_mm_q4k_tc")
    mut g_cuk_mm_q6k_tc = cuda_kernel(m, "k_mm_q6k_tc")
    mut g_cuk_mm_q6k = cuda_kernel(m, "k_mm_q6k")
    mut g_cuk_q6k_pad = cuda_kernel(m, "k_q6k_pad")
    mut g_cuk_q40_split = cuda_kernel(m, "k_q40_split")
    mut g_cuk_q80_split = cuda_kernel(m, "k_q80_split")
    mut g_cuk_mm_bf16 = cuda_kernel(m, "k_mm_bf16")
    mut g_cuk_mm_f32 = cuda_kernel(m, "k_mm_f32")
    mut g_cuk_heads = cuda_kernel(m, "k_heads")
    mut g_cuk_att_part = cuda_kernel(m, "k_att_part")
    mut g_cuk_att_join = cuda_kernel(m, "k_att_join")
    mut g_cuk_act = cuda_kernel(m, "k_act")
    mut g_cuk_bias = cuda_kernel(m, "k_bias")
    mut g_cuk_ple_in = cuda_kernel(m, "k_ple_in")
    mut g_cuk_ple_gate = cuda_kernel(m, "k_ple_gate")
    mut g_cuk_logits = cuda_kernel(m, "k_logits")
    mut g_cuk_logits_join = cuda_kernel(m, "k_logits_join")
    cu_need("the kernels of the GPU")
    cu_prof_start()
    cu_prof_name(g_cuk_post, "k_post")
    cu_prof_name(g_cuk_q8, "k_q8")
    cu_prof_name(g_cuk_wq8, "k_wq8")
    cu_prof_name(g_cuk_q8k, "k_q8k")
    cu_prof_name(g_cuk_mm_q8, "k_mm_q8")
    cu_prof_name(g_cuk_mm_q8_tc, "k_mm_q8_tc")
    cu_prof_name(g_cuk_mm_parts, "k_mm_parts")
    cu_prof_name(g_cuk_mm_q40, "k_mm_q40")
    cu_prof_name(g_cuk_mm_q4k, "k_mm_q4k")
    cu_prof_name(g_cuk_mm_q4k_tc, "k_mm_q4k_tc")
    cu_prof_name(g_cuk_mm_q6k_tc, "k_mm_q6k_tc")
    cu_prof_name(g_cuk_mm_q6k, "k_mm_q6k")
    cu_prof_name(g_cuk_q6k_pad, "k_q6k_pad")
    cu_prof_name(g_cuk_q40_split, "k_q40_split")
    cu_prof_name(g_cuk_q80_split, "k_q80_split")
    cu_prof_name(g_cuk_mm_bf16, "k_mm_bf16")
    cu_prof_name(g_cuk_mm_f32, "k_mm_f32")
    cu_prof_name(g_cuk_heads, "k_heads")
    cu_prof_name(g_cuk_att_part, "k_att_part")
    cu_prof_name(g_cuk_att_join, "k_att_join")
    cu_prof_name(g_cuk_act, "k_act")
    cu_prof_name(g_cuk_bias, "k_bias")
    cu_prof_name(g_cuk_ple_in, "k_ple_in")
    cu_prof_name(g_cuk_ple_gate, "k_ple_gate")
    cu_prof_name(g_cuk_logits, "k_logits")
    cu_prof_name(g_cuk_logits_join, "k_logits_join")
}

// The kinds of 8-bit vectors that the kernels make (QM_* of
// cuda_kernels.cu).
const CU_QM_NONE = 0
const CU_QM_Q8 = 1
const CU_QM_Q8K = 2

// The kind of 8-bit vector that matrix m takes (CU_QM_NONE: floats).
fn cu_qmode(m: i64) (r: i64) {
    mut r = CU_QM_NONE
    let form = g_cum[m].form
    if form == MF_Q8 || form == MF_Q40 {
        mut r = CU_QM_Q8
    } else if form == MF_Q4K || form == MF_Q6K {
        mut r = CU_QM_Q8K
    }
}

// What the buffers of 8-bit vectors hold now: the vector at x, of cols
// values, n tokens, made as qmode.
fn cu_made(qmode: i64, x: i64, cols: i64, n: i64) {
    if qmode == CU_QM_Q8 {
        mut g_cu_q8_x = x
        mut g_cu_q8_cols = cols
        mut g_cu_q8_n = n
    } else if qmode == CU_QM_Q8K {
        mut g_cu_q8k_x = x
        mut g_cu_q8k_cols = cols
        mut g_cu_q8k_n = n
    }
}

// The end of a part of a layer and the start of the next, for rows rows
// of g_h values at x (k_post): when o is not 0, x = (x + rmsnorm(o)
// times wo (no norm when wo is 0, eps eo)) times scale; then y =
// rmsnorm(x) times wn (when norm is 1; no weights when wn is 0), or y = x
// (y 0: not written), made 8-bit as matrix m takes it (m 0: not).
fn cu_post(x: i64, o: i64, wo: i64, eo: f64, scale: f64, norm: i64, wn: i64, y: i64, m: i64, rows: i64) {
    if eo == 0.0 {
        mut eo = g_eps
    }
    let qm = CU_QM_NONE
    if m != 0 {
        mut qm = cu_qmode(m)
        if qm == CU_QM_Q8K && g_h % 256 != 0 {
            mut qm = CU_QM_NONE
        }
    }
    mut g_cua[0] = x
    mut g_cua[1] = o
    mut g_cua[2] = wo
    mut g_cua[3] = cuda_f64(eo)
    mut g_cua[4] = cuda_f32(scale)
    mut g_cua[5] = norm
    mut g_cua[6] = wn
    mut g_cua[7] = cuda_f64(g_eps)
    mut g_cua[8] = y
    mut g_cua[9] = qm
    mut g_cua[10] = g_cud_xb
    mut g_cua[11] = g_cud_xs
    mut g_cua[12] = g_cud_xk
    mut g_cua[13] = g_h
    mut g_cua[14] = g_h
    cu_go(g_cuk_post, rows, 1, 1, cu_post_threads(g_h), 15)
    cu_dirty()
    let src = y
    if src == 0 {
        mut src = x
    }
    cu_made(qm, src, g_h, rows)
}

// The threads of a block for rows of n values: 128 to 1024.
fn cu_threads(n: i64) (r: i64) {
    mut r = 128
    while r < 1024 && r * 4 < n {
        mut r = r * 2
    }
}

// The threads of k_post for rows of n values: 256 or 512, with at most
// 16 values a thread (PV).
fn cu_post_threads(n: i64) (r: i64) {
    mut r = 256
    if r * 16 < n {
        mut r = 512
    }
    if r * 16 < n {
        let k = fail("the hidden size is too large for the CUDA backend (8192 at most)")
    }
}

// The vector x (n tokens of cols values, xstride apart) as matrix m
// multiplies it: q8 or q8k into the buffers, unless they hold it.  The
// engine forgets what they hold (cu_dirty) whenever a vector may change.
fn cu_prep(x: i64, xstride: i64, cols: i64, n: i64, form: i64) {
    if form == MF_Q8 || form == MF_Q40 {
        if g_cu_q8_x == x && g_cu_q8_cols == cols && g_cu_q8_n == n {
            return
        }
        if xstride != cols && x % 4 != 0 {
            let k = fail("a vector of the GPU is not aligned")
        }
        mut g_cua[0] = g_cud_xb
        mut g_cua[1] = g_cud_xs
        mut g_cua[2] = x
        mut g_cua[3] = cols
        mut g_cua[4] = xstride
        cu_go(g_cuk_q8, ((cols + 31) / 32 + 3) / 4, n, 1, CU_THREADS, 5)
        mut g_cu_q8_x = x
        mut g_cu_q8_cols = cols
        mut g_cu_q8_n = n
    } else if form == MF_Q4K || form == MF_Q6K {
        if g_cu_q8k_x == x && g_cu_q8k_cols == cols && g_cu_q8k_n == n {
            return
        }
        mut g_cua[0] = g_cud_xk
        mut g_cua[1] = x
        mut g_cua[2] = cols
        mut g_cua[3] = xstride
        cu_go(g_cuk_q8k, (cols / 256 + 3) / 4, n, 1, CU_THREADS, 4)
        mut g_cu_q8k_x = x
        mut g_cu_q8k_cols = cols
        mut g_cu_q8k_n = n
    }
}

fn cu_dirty() {
    mut g_cu_q8_x = 0
    mut g_cu_q8k_x = 0
}

// dst (dstride a token) = matrix m times the n vectors at x (xstride a
// token, f32).
fn cu_mm(dst: i64, dstride: i64, m: i64, x: i64, xstride: i64, n: i64) {
    let rows = g_mats[m].rows
    let cols = g_mats[m].cols
    let form = g_cum[m].form
    cu_prep(x, xstride, cols, n, form)
    let gy = (n + CU_TT - 1) / CU_TT
    if gy > 65535 {
        mut gy = 65535
    }
    let gx = (rows + 3) / 4
    mut g_cua[0] = dst
    if form == MF_Q8 || form == MF_Q40 {
        mut g_cua[1] = g_cum[m].w
        mut g_cua[2] = g_cum[m].s
        mut g_cua[3] = g_cud_xb
        mut g_cua[4] = g_cud_xs
        mut g_cua[5] = rows
        mut g_cua[6] = cols
        mut g_cua[7] = n
        mut g_cua[8] = dstride
        if form == MF_Q8 && n >= CU_TC_MIN {
            // many tokens: on the tensor cores, the same bits
            cu_go(g_cuk_mm_q8_tc, (rows + 63) / 64, (n + 31) / 32, 1, CU_THREADS, 9)
        } else if form == MF_Q8 {
            cu_go(g_cuk_mm_q8, gx, gy, 1, CU_THREADS, 9)
        } else {
            cu_go(g_cuk_mm_q40, gx, gy, 1, CU_THREADS, 9)
        }
    } else if form == MF_Q4K || form == MF_Q6K {
        mut g_cua[1] = g_cum[m].w
        mut g_cua[2] = g_cud_xk
        mut g_cua[3] = rows
        mut g_cua[4] = cols
        mut g_cua[5] = n
        mut g_cua[6] = dstride
        if form == MF_Q4K && n >= CU_TC_MIN {
            cu_go(g_cuk_mm_q4k_tc, (rows + 63) / 64, (n + 31) / 32, 1, CU_THREADS, 7)
        } else if form == MF_Q4K {
            cu_go(g_cuk_mm_q4k, gx, gy, 1, CU_THREADS, 7)
        } else if n >= CU_TC_MIN {
            cu_go(g_cuk_mm_q6k_tc, (rows + 63) / 64, (n + 31) / 32, 1, CU_THREADS, 7)
        } else {
            cu_go(g_cuk_mm_q6k, gx, gy, 1, CU_THREADS, 7)
        }
    } else {
        let gt = n
        if gt > 65535 {
            mut gt = 65535
        }
        mut g_cua[1] = g_cum[m].w
        mut g_cua[2] = x
        mut g_cua[3] = rows
        mut g_cua[4] = cols
        mut g_cua[5] = n
        mut g_cua[6] = dstride
        mut g_cua[7] = xstride
        if form == MF_BF16 {
            cu_go(g_cuk_mm_bf16, gx, gt, 1, CU_THREADS, 8)
        } else {
            cu_go(g_cuk_mm_f32, gx, gt, 1, CU_THREADS, 8)
        }
    }
}

// The form of matrix m as k_mm_parts has it, or 0 when it takes floats.
fn cu_part_form(m: i64) (r: i64) {
    mut r = 0
    let f = g_cum[m].form
    if f == MF_Q8 {
        mut r = 1
    } else if f == MF_Q40 {
        mut r = 4
    } else if f == MF_Q4K {
        mut r = 5
    } else if f == MF_Q6K {
        mut r = 6
    }
}

// A table of k_mm_parts on the GPU for the n matrices ms, with their
// products at dsts, dstrides apart: its address, and the rows in all; 0
// when one of them takes floats or their columns differ.
fn cu_parts(ms: [i64], dsts: [i64], dstrides: [i64], n: i64) (d: i64, rows: i64) {
    mut d = 0
    mut rows = 0
    let t = make([i64], 6 * n)
    for i in 0..n {
        let m = ms[i]
        if cu_part_form(m) == 0 || g_mats[m].cols != g_mats[ms[0]].cols {
            free(t)
            mut rows = 0
            return
        }
        mut t[6 * i] = cu_part_form(m)
        mut t[6 * i + 1] = g_cum[m].w
        mut t[6 * i + 2] = g_cum[m].s
        mut t[6 * i + 3] = g_mats[m].rows
        mut t[6 * i + 4] = dsts[i]
        mut t[6 * i + 5] = dstrides[i]
        mut rows = rows + g_mats[m].rows
    }
    mut d = cu_alloc(6 * n * 8, "a table of the GPU")
    cuda_put(d, t.ptr, 6 * n * 8)
    free(t)
}

let g_cu_mq: [i64]          // the matrices of a launch of k_mm_parts

// The matrices of layer li's table into g_cu_mq: how many.
fn cu_att_mats(li: i64) (n: i64) {
    let ly = g_layers[li]
    mut g_cu_mq[0] = ly.q
    mut n = 1
    if ly.gated == 2 {
        mut g_cu_mq[n] = ly.g_proj
        mut n = n + 1
    }
    if ly.shared == 0 {
        mut g_cu_mq[n] = ly.k
        mut n = n + 1
        if ly.k_eq_v == 0 {
            mut g_cu_mq[n] = ly.v
            mut n = n + 1
        }
    }
}

// The tables of every layer (after the weights are on the GPU).
fn cu_parts_setup() {
    mut g_cu_att_parts = make([i64], g_nl)
    mut g_cu_att_np = make([i64], g_nl)
    mut g_cu_att_rows = make([i64], g_nl)
    mut g_cu_mlp_parts = make([i64], g_nl)
    mut g_cu_mlp_rows = make([i64], g_nl)
    let ms = make([i64], 4)
    let ds = make([i64], 4)
    let st = make([i64], 4)
    for li in 0..g_nl {
        let ly = g_layers[li]
        let n = 1
        mut ms[0] = ly.q
        mut ds[0] = g_cud_q
        mut st[0] = g_qn
        if ly.gated == 1 {
            mut ds[0] = g_cud_qg
            mut st[0] = 2 * g_qn
        }
        if ly.gated == 2 {
            mut ms[n] = ly.g_proj
            mut ds[n] = g_cud_gt
            mut st[n] = g_qn
            mut n = n + 1
        }
        if ly.shared == 0 {
            mut ms[n] = ly.k
            mut ds[n] = g_cud_k
            mut st[n] = g_kvn
            mut n = n + 1
            if ly.k_eq_v == 0 {
                mut ms[n] = ly.v
                mut ds[n] = g_cud_v
                mut st[n] = g_kvn
                mut n = n + 1
            }
        }
        if n > 1 {
            let (d, rows) = cu_parts(ms, ds, st, n)
            mut g_cu_att_parts[li] = d
            mut g_cu_att_np[li] = n
            mut g_cu_att_rows[li] = rows
        }
        mut ms[0] = ly.gate
        mut ms[1] = ly.up
        mut ds[0] = g_cud_gate
        mut ds[1] = g_cud_up
        mut st[0] = g_max_inter
        mut st[1] = g_max_inter
        let (d2, rows2) = cu_parts(ms, ds, st, 2)
        mut g_cu_mlp_parts[li] = d2
        mut g_cu_mlp_rows[li] = rows2
    }
    free(ms)
    free(ds)
    free(st)
}

// The matrices of the table parts (np of them, rows in all) times the n
// vectors at x (cols values, g_h apart), in one launch.  m: one of them,
// and m2 another, for the kinds of 8-bit vectors they take.
fn cu_mm_parts(parts: i64, np: i64, rows: i64, x: i64, cols: i64, n: i64, ms: [i64]) {
    for i in 0..ms.len {
        cu_prep(x, g_h, cols, n, g_cum[ms[i]].form)
    }
    let gy = (n + CU_TT - 1) / CU_TT
    mut g_cua[0] = parts
    mut g_cua[1] = np
    mut g_cua[2] = g_cud_xb
    mut g_cua[3] = g_cud_xs
    mut g_cua[4] = g_cud_xk
    mut g_cua[5] = cols
    mut g_cua[6] = n
    cu_go(g_cuk_mm_parts, (rows + 3) / 4, gy, 1, CU_THREADS, 7)
}

// x += bias (n values, stride a token) for the block's tokens.
fn cu_bias(x: i64, bias: i64, n: i64, stride: i64, ntok: i64) {
    if bias == 0 {
        return
    }
    mut g_cua[0] = x
    mut g_cua[1] = bias
    mut g_cua[2] = n
    mut g_cua[3] = stride
    cu_go(g_cuk_bias, (n + 255) / 256, ntok, 1, 256, 4)
}

// === The weights onto the GPU ===

// The kind of the source of k_wq8 for a type of the file, or -1.
fn cu_src(ty: i64) (r: i64) {
    mut r = -1
    if ty == ST_BF16 {
        mut r = CU_SRC_BF16
    } else if ty == ST_F16 {
        mut r = CU_SRC_F16
    } else if ty == ST_F32 {
        mut r = CU_SRC_F32
    }
}

// rows of bytes rb each from src through the staging memory: for each
// piece of rows, put and then launch(first row, rows) (cu_stage_launch).
// Returns the rows of a piece.
fn cu_stage_rows(rb: i64) (r: i64) {
    mut r = CU_STAGE / rb
    if r < 1 {
        let k = fail("a row of a matrix is larger than the staging memory of the GPU")
    }
    // (a row a block of the grid's second dimension)
    if r > 32768 {
        mut r = 32768
    }
}

// Matrix m (g_mats) onto the GPU, unless it is there.
fn cu_mat(m: i64) {
    if m <= 0 || m >= g_nmats {
        let k = fail("no such matrix")
    }
    if g_cum[m].made == 1 {
        return
    }
    let rows = g_mats[m].rows
    let cols = g_mats[m].cols
    let ty = g_mats[m].ty
    let src = g_mats[m].src
    let s = cu_src(ty)
    if g_q8 == 1 && ty == ST_Q4_K {
        // the blocks as they are
        let bytes = rows * st_span(ty, cols)
        mut g_cum[m].form = MF_Q4K
        mut g_cum[m].w = cu_alloc(bytes, "a matrix onto the GPU")
        cuda_put(g_cum[m].w, src, bytes)
        mut g_cu_bytes = g_cu_bytes + bytes
    } else if g_q8 == 1 && ty == ST_Q6_K {
        let nb = rows * (cols / 256)
        mut g_cum[m].form = MF_Q6K
        mut g_cum[m].w = cu_alloc(nb * CU_Q6K_PAD, "a matrix onto the GPU")
        let per = cu_stage_rows(st_span(ty, cols))
        let r0 = 0
        while r0 < rows {
            let n = rows - r0
            if n > per {
                mut n = per
            }
            cuda_put(g_cud_stage, src + r0 * st_span(ty, cols), n * st_span(ty, cols))
            let blocks = n * (cols / 256)
            mut g_cua[0] = g_cum[m].w + r0 * (cols / 256) * CU_Q6K_PAD
            mut g_cua[1] = g_cud_stage
            mut g_cua[2] = blocks
            cu_go(g_cuk_q6k_pad, (blocks + 8) / 9, 1, 1, 126, 3)
            mut r0 = r0 + n
        }
        mut g_cu_bytes = g_cu_bytes + nb * CU_Q6K_PAD
    } else if g_q8 == 1 && ty == ST_Q4_0 {
        let nb = rows * (cols / 32)
        mut g_cum[m].form = MF_Q40
        mut g_cum[m].w = cu_alloc(nb * 16, "a matrix onto the GPU")
        mut g_cum[m].s = cu_alloc(nb * 4, "a matrix onto the GPU")
        let per = cu_stage_rows(st_span(ty, cols))
        let r0 = 0
        while r0 < rows {
            let n = rows - r0
            if n > per {
                mut n = per
            }
            cuda_put(g_cud_stage, src + r0 * st_span(ty, cols), n * st_span(ty, cols))
            let blocks = n * (cols / 32)
            let first = r0 * (cols / 32)
            mut g_cua[0] = g_cum[m].w + first * 16
            mut g_cua[1] = g_cum[m].s + first * 4
            mut g_cua[2] = g_cud_stage
            mut g_cua[3] = blocks
            cu_go(g_cuk_q40_split, (blocks + 255) / 256, 1, 1, 256, 4)
            mut r0 = r0 + n
        }
        mut g_cu_bytes = g_cu_bytes + nb * 20
    } else if g_q8 == 1 && ty == ST_Q8_0 {
        // the blocks' bytes, and their d as the scales: the CPU engine's
        // copy of them, to the bit
        let nb = rows * (cols / 32)
        mut g_cum[m].form = MF_Q8
        mut g_cum[m].w = cu_alloc(nb * 32, "a matrix onto the GPU")
        mut g_cum[m].s = cu_alloc(nb * 4, "a matrix onto the GPU")
        let per = cu_stage_rows(st_span(ty, cols))
        let r0 = 0
        while r0 < rows {
            let n = rows - r0
            if n > per {
                mut n = per
            }
            cuda_put(g_cud_stage, src + r0 * st_span(ty, cols), n * st_span(ty, cols))
            let blocks = n * (cols / 32)
            mut g_cua[0] = g_cum[m].w
            mut g_cua[1] = g_cum[m].s
            mut g_cua[2] = g_cud_stage
            mut g_cua[3] = blocks
            mut g_cua[4] = r0 * (cols / 32)
            cu_go(g_cuk_q80_split, (blocks + 255) / 256, 1, 1, 256, 5)
            mut r0 = r0 + n
        }
        mut g_cu_bytes = g_cu_bytes + nb * 36
    } else if g_q8 == 1 && g_mats[m].keep == 0 && s >= 0 {
        // q8 on the GPU, as the CPU engine makes it
        cu_q8_alloc(m)
        let rb = cols * st_type_bytes(ty)
        let per = cu_stage_rows(rb)
        let r0 = 0
        while r0 < rows {
            let n = rows - r0
            if n > per {
                mut n = per
            }
            cuda_put(g_cud_stage, src + r0 * rb, n * rb)
            cu_wq8(m, s, r0, n)
            mut r0 = r0 + n
        }
    } else if ty == ST_BF16 || ty == ST_F32 {
        // the values of the file
        let bytes = rows * cols * st_type_bytes(ty)
        mut g_cum[m].form = MF_F32
        if ty == ST_BF16 {
            mut g_cum[m].form = MF_BF16
        }
        mut g_cum[m].w = cu_alloc(bytes, "a matrix onto the GPU")
        cuda_put(g_cum[m].w, src, bytes)
        mut g_cu_bytes = g_cu_bytes + bytes
    } else {
        // any other type (f16, fp8 with its scales, the blocks of a GGUF
        // file with --bf16): its rows as f32 on the CPU (mat_row_f32),
        // then q8 as the CPU engine makes them, or f32
        let q8 = g_q8 == 1 && g_mats[m].keep == 0
        if q8 {
            cu_q8_alloc(m)
        } else {
            mut g_cum[m].form = MF_F32
            mut g_cum[m].w = cu_alloc(rows * cols * 4, "a matrix onto the GPU")
            mut g_cu_bytes = g_cu_bytes + rows * cols * 4
        }
        let per = cu_stage_rows(cols * 4)
        let host = f32s(per * cols)
        let r0 = 0
        while r0 < rows {
            let n = rows - r0
            if n > per {
                mut n = per
            }
            for i in 0..n {
                let k = mat_row_f32(host.ptr + i * cols * 4, m, r0 + i, 0, cols)
            }
            if q8 {
                cuda_put(g_cud_stage, host.ptr, n * cols * 4)
                cu_wq8(m, CU_SRC_F32, r0, n)
                let ok = cuda_flush()
            } else {
                cuda_put(g_cum[m].w + r0 * cols * 4, host.ptr, n * cols * 4)
            }
            mut r0 = r0 + n
        }
        free(host)
    }
    // the staging memory is free again once the GPU has used it
    let ok = cuda_flush()
    cu_need("a matrix onto the GPU")
    mut g_cum[m].made = 1
}

// The memory of matrix m as q8 (the layout of k_q8: rows of whole blocks
// of 32 bytes, and a scale for each).
fn cu_q8_alloc(m: i64) {
    let rows = g_mats[m].rows
    let nb = (g_mats[m].cols + 31) / 32
    mut g_cum[m].form = MF_Q8
    mut g_cum[m].w = cu_alloc(rows * nb * 32, "a matrix onto the GPU")
    mut g_cum[m].s = cu_alloc(rows * nb * 4, "a matrix onto the GPU")
    mut g_cu_bytes = g_cu_bytes + rows * nb * 36
}

// Rows r0 .. r0 + n of matrix m from the staging memory (values of the
// kind s, CU_SRC_*) as q8.
fn cu_wq8(m: i64, s: i64, r0: i64, n: i64) {
    let cols = g_mats[m].cols
    mut g_cua[0] = g_cum[m].w
    mut g_cua[1] = g_cum[m].s
    mut g_cua[2] = g_cud_stage
    mut g_cua[3] = s
    mut g_cua[4] = cols
    mut g_cua[5] = r0
    cu_go(g_cuk_wq8, ((cols + 31) / 32 + 3) / 4, n, 1, CU_THREADS, 6)
}

// n f32 at addr (a vector of the model) on the GPU; addr 0: none.
fn cu_vec(addr: i64, n: i64) (d: i64) {
    mut d = 0
    if addr != 0 {
        mut d = cu_alloc(n * 4, "a vector onto the GPU")
        cuda_put(d, addr, n * 4)
    }
}

// Stop unless the engine runs the model.
fn cu_check_model() {
    for li in 0..g_nl {
        if g_layers[li].att == ATT_MLA {
            let k = fail("the CUDA backend does not run latent attention (GLM-5, DeepSeek): --backend cpu")
        }
        if g_layers[li].att == ATT_LINEAR {
            let k = fail("the CUDA backend does not run linear attention (Qwen 3.5): --backend cpu")
        }
        if g_layers[li].ffn != FFN_MLP {
            let k = fail("the CUDA backend does not run experts (Gemma 4 26B-A4B, GLM-4.5, GLM-5, DeepSeek): --backend cpu")
        }
        let nkv = g_layers[li].nkv
        if nkv < 1 || g_nh % nkv != 0 {
            let k = fail("the key heads do not divide the query heads")
        }
        if g_layers[li].hd > 1024 || g_layers[li].hd % 8 != 0 {
            let k = fail("the CUDA backend takes heads of 8 to 1024 values, in eights")
        }
    }
    if g_act != ACT_GELU && g_act != ACT_SILU {
        let k = fail("an activation the CUDA backend does not have")
    }
}

// The largest sizes over all layers (std_sizes of engine.al, without the
// CPU's caches).
fn cu_sizes() {
    for li in 0..g_nl {
        let hd = g_layers[li].hd
        if hd > g_max_hd {
            mut g_max_hd = hd
        }
        if g_nh * hd > g_qn {
            mut g_qn = g_nh * hd
        }
        if g_layers[li].nkv * hd > g_kvn {
            mut g_kvn = g_layers[li].nkv * hd
        }
        if g_layers[li].inter > g_max_inter {
            mut g_max_inter = g_layers[li].inter
        }
    }
}

// The most columns of the matrices of the model.
fn cu_max_cols() (r: i64) {
    mut r = 0
    for m in 1..g_nmats {
        if g_mats[m].cols > r {
            mut r = g_mats[m].cols
        }
    }
}

// The backend's start (be_start, backend.al) on the GPU: read the model,
// put its weights onto the GPU, make the caches and the buffers, and say
// so; returns the path of the model's file.
fn cudae_start(model: i64, lrows: i64, t0: i64) (r: i64) {
    if !cuda_open() {
        let k = put_str(2, be_name())
        mut k = put_str(2, ": the CUDA backend: ")
        mut r = fail_bare(cuda_error())
    }
    let file = model_read(model)
    cu_check_model()
    cu_sizes()
    cu_kernels()
    mut g_cua = make([i64], 32)
    // a prompt in blocks of 512, but with --trace in those of the CPU
    if g_bmax_set == 0 && lrows == 1 {
        mut g_bmax = 512
    }
    if lrows > g_bmax {
        mut lrows = g_bmax
    }
    mut g_lrows = lrows
    mut g_logits = f32s(lrows * g_vocab)
    mut g_bout = make([i64], g_bmax)
    mut g_btop = make([i64], g_bmax)
    mut g_one = make([i64], 1)
    let rv = kv_setup()
    let rk = rs_setup()
    mut g_cu_slot = make([i64], RS_SLOTS)

    // the buffers
    let nb = g_bmax
    mut g_cu_cols = cu_max_cols()
    if g_cu_cols < g_h {
        mut g_cu_cols = g_h
    }
    mut g_cu_cols = (g_cu_cols + 255) / 256 * 256
    mut g_cud_stage = cu_alloc(CU_STAGE, "the staging memory of the GPU")
    mut g_cud_x = cu_alloc(nb * g_h * 4, "the buffers of the GPU")
    mut g_cud_xn = cu_alloc(nb * g_h * 4, "the buffers of the GPU")
    mut g_cud_xb = cu_alloc(nb * g_cu_cols, "the buffers of the GPU")
    mut g_cud_xs = cu_alloc(nb * g_cu_cols / 32 * 4, "the buffers of the GPU")
    mut g_cud_xk = cu_alloc(nb * g_cu_cols / 256 * 304, "the buffers of the GPU")
    mut g_cud_q = cu_alloc(nb * g_qn * 4, "the buffers of the GPU")
    mut g_cud_gt = cu_alloc(nb * g_qn * 4, "the buffers of the GPU")
    mut g_cud_k = cu_alloc(nb * g_kvn * 4, "the buffers of the GPU")
    mut g_cud_v = cu_alloc(nb * g_kvn * 4, "the buffers of the GPU")
    mut g_cud_att = cu_alloc(nb * g_qn * 4, "the buffers of the GPU")
    mut g_cud_o = cu_alloc(nb * g_h * 4, "the buffers of the GPU")
    mut g_cud_gate = cu_alloc(nb * g_max_inter * 4, "the buffers of the GPU")
    mut g_cud_up = cu_alloc(nb * g_max_inter * 4, "the buffers of the GPU")
    for li in 0..g_nl {
        if g_layers[li].gated == 1 && g_cud_qg == 0 {
            mut g_cud_qg = cu_alloc(nb * 2 * g_qn * 4, "the buffers of the GPU")
        }
    }
    if g_pd > 0 {
        mut g_cud_ptok = cu_alloc(nb * g_nl * g_pd * 4, "the buffers of the GPU")
        mut g_cud_pctx = cu_alloc(nb * g_nl * g_pd * 4, "the buffers of the GPU")
        mut g_cud_pin = cu_alloc(nb * g_nl * g_pd * 4, "the buffers of the GPU")
        mut g_cud_pg = cu_alloc(nb * g_pd * 4, "the buffers of the GPU")
        mut g_cuh_pt = f32s(nb * g_nl * g_pd)
    }
    let rn = g_nropes * nb * g_rope_m
    if rn < 1 {
        mut rn = 1
    }
    mut g_rcos = f32s(rn)
    mut g_rsin = f32s(rn)
    mut g_cud_rc = cu_alloc(rn * 4, "the buffers of the GPU")
    mut g_cud_rs = cu_alloc(rn * 4, "the buffers of the GPU")
    mut g_cud_lg = cu_alloc(lrows * g_vocab * 4, "the logits on the GPU")
    mut g_cud_best = cu_alloc(nb * 4, "the buffers of the GPU")
    mut g_cud_top = cu_alloc(nb * 4, "the buffers of the GPU")
    let lp = lrows * ((g_vocab + CU_LOGIT_PIECE - 1) / CU_LOGIT_PIECE)
    mut g_cud_pbest = cu_alloc(lp * 4, "the buffers of the GPU")
    mut g_cud_ptop = cu_alloc(lp * 4, "the buffers of the GPU")
    mut g_cuh_x = f32s(nb * g_h)
    mut g_cuh_best = make([i32], nb)
    mut g_cuh_top = f32s(nb)
    // the pieces of the attention: a group of tokens at a time
    let hd = g_max_hd
    let full = 0
    for li in 0..g_nl {
        if g_layers[li].full == 1 {
            mut full = 1
        }
    }
    let reach = g_window + nb
    if full == 1 || reach > g_max_pos {
        mut reach = g_max_pos
    }
    mut g_cu_pieces = reach / CU_PIECE + 2
    let per = g_nh * g_cu_pieces * (hd + 2) * 4
    mut g_cu_group = CU_PART_MAX / per
    if g_cu_group > nb {
        mut g_cu_group = nb
    }
    if g_cu_group < 1 {
        mut g_cu_group = 1
    }
    if g_cu_group > 65535 {
        mut g_cu_group = 65535
    }
    mut g_cud_part = cu_alloc(g_cu_group * per, "the attention's memory on the GPU (--max-pos)")

    // the weights
    mut g_cum = make([CuMat], g_nmats + 1)
    mut g_cul = make([CuLayer], g_nl)
    for li in 0..g_nl {
        let ly = g_layers[li]
        let hd2 = ly.hd
        let nkv = ly.nkv
        cu_mat(ly.q)
        cu_mat(ly.o)
        if ly.gated == 2 {
            cu_mat(ly.g_proj)
        }
        if ly.shared == 0 {
            cu_mat(ly.k)
            if ly.k_eq_v == 0 {
                cu_mat(ly.v)
            }
        }
        cu_mat(ly.gate)
        cu_mat(ly.up)
        cu_mat(ly.down)
        if ly.ple_gate != 0 {
            cu_mat(ly.ple_gate)
            cu_mat(ly.ple_proj)
        }
        mut g_cul[li].n_att_in = cu_vec(ly.n_att_in, g_h)
        mut g_cul[li].n_att_out = cu_vec(ly.n_att_out, g_h)
        mut g_cul[li].n_ffn_in = cu_vec(ly.n_ffn_in, g_h)
        mut g_cul[li].n_ffn_out = cu_vec(ly.n_ffn_out, g_h)
        mut g_cul[li].n_ple = cu_vec(ly.n_ple, g_h)
        if ly.head_norm == 1 {
            mut g_cul[li].q_norm = cu_vec(ly.q_norm, hd2)
            mut g_cul[li].k_norm = cu_vec(ly.k_norm, hd2)
        }
        let qb = g_nh * hd2
        if ly.gated == 1 {
            mut qb = 2 * qb
        }
        mut g_cul[li].q_bias = cu_vec(ly.q_bias, qb)
        mut g_cul[li].k_bias = cu_vec(ly.k_bias, nkv * hd2)
        mut g_cul[li].v_bias = cu_vec(ly.v_bias, nkv * hd2)
        mut g_cul[li].o_bias = cu_vec(ly.o_bias, g_h)
        if ly.shared == 0 {
            let bytes = kv_rows(li) * nkv * hd2 * kv_esize()
            mut g_cul[li].kc = cu_alloc(bytes, "the cache of keys (--max-pos)")
            mut g_cul[li].vc = cu_alloc(bytes, "the cache of values (--max-pos)")
            cuda_zero(g_cul[li].kc, bytes)
            cuda_zero(g_cul[li].vc, bytes)
        }
    }
    for li in 0..g_nl {
        if g_layers[li].shared == 1 {
            let src = g_layers[li].kv_src
            mut g_cul[li].kc = g_cul[src].kc
            mut g_cul[li].vc = g_cul[src].vc
        }
    }
    cu_mat(g_head)
    if g_pd > 0 {
        cu_mat(g_ple_proj)
        mut g_cu_ple_norm = cu_vec(g_ple_norm, g_pd)
    }
    mut g_cu_final = cu_vec(g_final_norm, g_h)
    mut g_cu_mq = make([i64], 4)
    cu_parts_setup()
    let ok = cuda_sync()
    cu_need("the model onto the GPU")
    let t1 = __clock_ns()

    mut r = put_str(2, be_name())
    mut r = put_str(2, ": ")
    mut r = put_str(2, g_fam)
    mut r = put_str(2, ", ")
    mut r = put_num(2, g_nl)
    mut r = put_str(2, " layers, hidden ")
    mut r = put_num(2, g_h)
    mut r = put_str(2, ", heads ")
    mut r = put_num(2, g_nh)
    mut r = put_str(2, ", vocabulary ")
    mut r = put_num(2, g_vocab)
    mut r = put_str(2, ", on the GPU (")
    mut r = put_str(2, cuda_device_name())
    mut r = put_str(2, ", CUDA ")
    mut r = put_num(2, cuda_info(CUDA_DRIVER) / 1000)
    mut r = put_str(2, ".")
    mut r = put_num(2, cuda_info(CUDA_DRIVER) % 1000 / 10)
    mut r = put_str(2, "); ready in ")
    let ms: f64 = (t1 - t0) / 1000000.0
    mut r = put_fixed1(2, ms)
    mut r = put_str(2, " ms (")
    if g_q8 == 1 {
        mut r = put_str(2, "8-bit weights: ")
    } else {
        mut r = put_str(2, "the weights of the file: ")
    }
    mut r = put_num(2, g_cu_bytes / 1048576)
    mut r = put_str(2, " MiB)\n")
    mut r = file
}

// === The caches with windows on the GPU (cache.al) ===

// The rows rows of hd numbers at src to dst, of every head of the caches
// kc and vc (nkv heads of hrows rows), j going up, in pieces that do not
// reach their own source.
fn cu_kv_move(kc: i64, vc: i64, nkv: i64, hrows: i64, hd: i64, src: i64, dst: i64, rows: i64) {
    let es = kv_esize()
    let step = rows
    if dst < src && src - dst < step {
        mut step = src - dst
    }
    for h in 0..nkv {
        let j = 0
        while j < rows {
            let n = rows - j
            if n > step {
                mut n = step
            }
            let a = (h * hrows + src + j) * hd * es
            let b = (h * hrows + dst + j) * hd * es
            cuda_copy(kc + b, kc + a, n * hd * es)
            cuda_copy(vc + b, vc + a, n * hd * es)
            mut j = j + n
        }
    }
}

// Before a block of n tokens at pos: the positions its windows need down
// to the first rows (kv_cpu_room).
fn cu_kv_room(pos: i64, n: i64) {
    let nb = kv_room(pos, n)
    if nb < 0 {
        return
    }
    for li in 0..g_nl {
        if kv_ring(li) == 1 && g_layers[li].shared == 0 {
            cu_kv_move(g_cul[li].kc, g_cul[li].vc, g_layers[li].nkv, g_ring, g_layers[li].hd, nb - g_ring_base, 0, pos - nb)
        }
    }
    mut g_ring_base = nb
}

// The windows before a block at pos into slot s (kv_save).
fn cu_kv_save(s: i64, pos: i64) {
    if g_ring == 0 {
        return
    }
    if g_cu_slot[s] == 0 {
        mut g_cu_slot[s] = cu_alloc(kv_slot_bytes() + 64, "a copy of the windows of the caches")
    }
    let from = kv_window_start(pos)
    let rows = pos - from
    let es = kv_esize()
    let at = g_cu_slot[s]
    for li in 0..g_nl {
        if kv_ring(li) == 1 && g_layers[li].shared == 0 {
            let hd = g_layers[li].hd
            let nkv = g_layers[li].nkv
            for h in 0..nkv {
                let a = (h * g_ring + from - g_ring_base) * hd * es
                let b = at + h * (g_window - 1) * hd * es
                cuda_copy(b, g_cul[li].kc + a, rows * hd * es)
                cuda_copy(b + nkv * (g_window - 1) * hd * es, g_cul[li].vc + a, rows * hd * es)
            }
            mut at = at + 2 * nkv * (g_window - 1) * hd * es
        }
    }
    mut g_kv_slot_base[s] = from
}

// The windows of slot s, whose position is pos, back into the first
// rows; for s < 0 those at position 0 (kv_load).
fn cu_kv_load(s: i64, pos: i64) {
    mut g_ring_base = 0
    if g_ring == 0 || s < 0 {
        return
    }
    let from = g_kv_slot_base[s]
    let rows = pos - from
    let es = kv_esize()
    let at = g_cu_slot[s]
    for li in 0..g_nl {
        if kv_ring(li) == 1 && g_layers[li].shared == 0 {
            let hd = g_layers[li].hd
            let nkv = g_layers[li].nkv
            for h in 0..nkv {
                let a = (h * g_ring) * hd * es
                let b = at + h * (g_window - 1) * hd * es
                cuda_copy(g_cul[li].kc + a, b, rows * hd * es)
                cuda_copy(g_cul[li].vc + a, b + nkv * (g_window - 1) * hd * es, rows * hd * es)
            }
            mut at = at + 2 * nkv * (g_window - 1) * hd * es
        }
    }
    mut g_ring_base = from
}

// === A block of tokens ===

// The attention of layer li for the block's n tokens at pos: g_cud_xn in,
// g_cud_x out.
fn cu_attention(li: i64, n: i64, pos: i64) {
    let ly = g_layers[li]
    let hd = ly.hd
    let nkv = ly.nkv
    let qn = g_nh * hd
    let kvn = nkv * hd
    let qsrc = g_cud_q
    let qss = g_qn
    // the products, in one launch for a few tokens (the same bits)
    let one = g_cu_att_parts[li] != 0 && n < CU_TC_MIN
    if one {
        cu_mm_parts(g_cu_att_parts[li], g_cu_att_np[li], g_cu_att_rows[li], g_cud_xn, g_h, n, g_cu_mq[..cu_att_mats(li)])
    }
    if ly.gated == 1 {
        mut qsrc = g_cud_qg
        mut qss = 2 * g_qn
        if !one { cu_mm(g_cud_qg, 2 * g_qn, ly.q, g_cud_xn, g_h, n) }
        cu_bias(g_cud_qg, g_cul[li].q_bias, 2 * qn, 2 * g_qn, n)
    } else {
        if !one { cu_mm(g_cud_q, g_qn, ly.q, g_cud_xn, g_h, n) }
        cu_bias(g_cud_q, g_cul[li].q_bias, qn, g_qn, n)
    }
    if ly.gated == 2 && !one {
        cu_mm(g_cud_gt, g_qn, ly.g_proj, g_cud_xn, g_h, n)
    }
    if ly.shared == 0 {
        if !one { cu_mm(g_cud_k, g_kvn, ly.k, g_cud_xn, g_h, n) }
        cu_bias(g_cud_k, g_cul[li].k_bias, kvn, g_kvn, n)
        if ly.k_eq_v == 0 {
            if !one { cu_mm(g_cud_v, g_kvn, ly.v, g_cud_xn, g_h, n) }
            cu_bias(g_cud_v, g_cul[li].v_bias, kvn, g_kvn, n)
        }
    }
    // the norms and rotations of the heads; the keys and values into the
    // caches
    let flags = 0
    if ly.head_norm == 1 {
        mut flags = flags | CU_HEAD_NORM
    }
    if ly.k_eq_v == 1 {
        mut flags = flags | CU_HEAD_KV
    }
    if ly.v_norm == 1 {
        mut flags = flags | CU_HEAD_VNORM
    }
    if g_kv_f32 == 1 {
        mut flags = flags | CU_HEAD_F32
    }
    let heads = g_nh
    if ly.shared == 0 {
        mut heads = g_nh + nkv
    }
    let rs = ly.rope
    let gate = 0
    if ly.gated == 1 {
        mut gate = g_cud_gt
    }
    mut g_cua[0] = qsrc
    mut g_cua[1] = qss
    mut g_cua[2] = g_cud_q
    mut g_cua[3] = g_qn
    mut g_cua[4] = gate
    mut g_cua[5] = g_cud_k
    mut g_cua[6] = g_cud_v
    mut g_cua[7] = g_kvn
    mut g_cua[8] = g_cul[li].q_norm
    mut g_cua[9] = g_cul[li].k_norm
    mut g_cua[10] = flags
    mut g_cua[11] = g_nh
    mut g_cua[12] = nkv
    if ly.shared == 1 {
        mut g_cua[12] = 0
    }
    mut g_cua[13] = hd
    mut g_cua[14] = g_cud_rc + rs * g_bmax * g_rope_m * 4
    mut g_cua[15] = g_cud_rs + rs * g_bmax * g_rope_m * 4
    mut g_cua[16] = g_rope_m
    mut g_cua[17] = g_ropes[rs].kind
    mut g_cua[18] = g_ropes[rs].half
    mut g_cua[19] = g_ropes[rs].fh
    mut g_cua[20] = g_cul[li].kc
    mut g_cua[21] = g_cul[li].vc
    mut g_cua[22] = kv_rows(li)
    mut g_cua[23] = pos - kv_base(li)
    mut g_cua[24] = cuda_f64(g_eps)
    cu_go(g_cuk_heads, heads, n, 1, CU_THREADS, 25)
    // every token's attention, a group of tokens at a time
    let src = ly.kv_src
    let window = 0
    if ly.full == 0 {
        mut window = g_window
    }
    let f32 = 0
    if g_kv_f32 == 1 {
        mut f32 = 1
    }
    let gt = 0
    if ly.gated != 0 {
        mut gt = g_cud_gt
    }
    // the attention made q8 for o where a block of 32 lies in a head
    let q8 = 0
    if cu_qmode(ly.o) == CU_QM_Q8 && hd % 32 == 0 {
        mut q8 = 1
    }
    let b0 = 0
    while b0 < n {
        let g = n - b0
        if g > g_cu_group {
            mut g = g_cu_group
        }
        // the pieces from the first token's window to the last position
        let lo = 0
        if window > 0 && pos + b0 >= window {
            mut lo = pos + b0 - window + 1
        }
        let pieces = (pos + b0 + g - 1) / CU_PIECE - lo / CU_PIECE + 1
        if pieces > g_cu_pieces {
            let k = fail("the attention has more positions than its memory on the GPU")
        }
        mut g_cua[0] = g_cud_part
        mut g_cua[1] = g_cud_q
        mut g_cua[2] = g_qn
        mut g_cua[3] = g_cul[src].kc
        mut g_cua[4] = g_cul[src].vc
        mut g_cua[5] = f32
        mut g_cua[6] = kv_rows(src)
        mut g_cua[7] = kv_base(src)
        mut g_cua[8] = g_nh
        mut g_cua[9] = nkv
        mut g_cua[10] = hd
        mut g_cua[11] = pos
        mut g_cua[12] = b0
        mut g_cua[13] = window
        mut g_cua[14] = cuda_f32(ly.att_scale)
        mut g_cua[15] = pieces
        cu_go(g_cuk_att_part, pieces, g_nh, g, CU_THREADS, 16)
        mut g_cua[0] = g_cud_att
        mut g_cua[1] = g_qn
        mut g_cua[2] = g_cud_part
        mut g_cua[3] = gt
        mut g_cua[4] = g_qn
        mut g_cua[5] = g_nh
        mut g_cua[6] = hd
        mut g_cua[7] = pieces
        mut g_cua[8] = b0
        mut g_cua[9] = q8
        mut g_cua[10] = g_cud_xb
        mut g_cua[11] = g_cud_xs
        mut g_cua[12] = qn
        cu_go(g_cuk_att_join, g_nh, g, 1, CU_THREADS, 13)
        mut b0 = b0 + g
    }
    cu_dirty()
    if q8 == 1 {
        cu_made(CU_QM_Q8, g_cud_att, qn, n)
    }
    cu_mm(g_cud_o, g_h, ly.o, g_cud_att, g_qn, n)
    cu_bias(g_cud_o, g_cul[li].o_bias, g_h, g_h, n)
}

// Layer li for the block: g_cud_x in and out.  The norm of its input is
// in g_cud_xn already (and made 8-bit for q), by the end of the layer
// before or the start of the block (cu_post); the end of this layer
// makes the next one's, or none after the last.
fn cu_layer(li: i64, n: i64, pos: i64) {
    let ly = g_layers[li]
    cu_attention(li, n, pos)
    // x = x + norm(o); the MLP's input
    cu_post(g_cud_x, g_cud_o, g_cul[li].n_att_out, ly.post_eps, 1.0, 1, g_cul[li].n_ffn_in, g_cud_xn, ly.gate, n)
    let inter = ly.inter
    if g_cu_mlp_parts[li] != 0 && n < CU_TC_MIN {
        mut g_cu_mq[0] = ly.gate
        mut g_cu_mq[1] = ly.up
        cu_mm_parts(g_cu_mlp_parts[li], 2, g_cu_mlp_rows[li], g_cud_xn, g_h, n, g_cu_mq[..2])
    } else {
        cu_mm(g_cud_gate, g_max_inter, ly.gate, g_cud_xn, g_h, n)
        cu_mm(g_cud_up, g_max_inter, ly.up, g_cud_xn, g_h, n)
    }
    let qm = cu_qmode(ly.down)
    if qm == CU_QM_Q8K && inter % 256 != 0 {
        mut qm = CU_QM_NONE
    }
    mut g_cua[0] = g_cud_gate
    mut g_cua[1] = g_cud_up
    mut g_cua[2] = inter
    mut g_cua[3] = g_max_inter
    mut g_cua[4] = ACT_SILU
    if g_act == ACT_GELU {
        mut g_cua[4] = ACT_GELU
    }
    mut g_cua[5] = qm
    mut g_cua[6] = g_cud_xb
    mut g_cua[7] = g_cud_xs
    mut g_cua[8] = g_cud_xk
    cu_go(g_cuk_act, (inter + 255) / 256, n, 1, 256, 9)
    cu_dirty()
    cu_made(qm, g_cud_gate, inter, n)
    cu_mm(g_cud_o, g_h, ly.down, g_cud_gate, g_max_inter, n)
    // the end of the layer: x = (x + norm(o)) times its scalar, and the
    // next layer's input normed
    let wo = g_cul[li].n_ffn_out
    let eo = ly.post_eps
    if ly.ple_gate != 0 {
        // x = x + norm(down); then x = x + norm(proj(gelu(gate x) * the
        // layer's input))
        cu_post(g_cud_x, g_cud_o, wo, eo, 1.0, 0, 0, 0, ly.ple_gate, n)
        cu_mm(g_cud_pg, g_pd, ly.ple_gate, g_cud_x, g_h, n)
        let pq = cu_qmode(ly.ple_proj)
        if pq == CU_QM_Q8K && g_pd % 256 != 0 {
            mut pq = CU_QM_NONE
        }
        mut g_cua[0] = g_cud_pg
        mut g_cua[1] = g_cud_pin
        mut g_cua[2] = li
        mut g_cua[3] = g_nl
        mut g_cua[4] = g_pd
        mut g_cua[5] = pq
        mut g_cua[6] = g_cud_xb
        mut g_cua[7] = g_cud_xs
        mut g_cua[8] = g_cud_xk
        cu_go(g_cuk_ple_gate, (g_pd + 255) / 256, n, 1, 256, 9)
        cu_dirty()
        cu_made(pq, g_cud_pg, g_pd, n)
        cu_mm(g_cud_o, g_h, ly.ple_proj, g_cud_pg, g_pd, n)
        mut wo = g_cul[li].n_ple
        mut eo = 0.0
    }
    if li + 1 < g_nl {
        cu_post(g_cud_x, g_cud_o, wo, eo, ly.scalar, 1, g_cul[li + 1].n_att_in, g_cud_xn, g_layers[li + 1].q, n)
    } else {
        cu_post(g_cud_x, g_cud_o, wo, eo, ly.scalar, 0, 0, 0, 0, n)
    }
}

// The block toks at pos through every layer.  lf < 0: only the caches;
// else the logits of the tokens from lf on: g_bout[at + b] and g_btop[at +
// b] for token b, and their logits as rows lrow0 on of g_logits.
fn cu_run(toks: [i64], pos: i64, lf: i64) {
    let n = toks.len
    let t0 = __clock_ns()
    if g_cu_span == 1 {
        cuda_mark(4)
    }
    cu_kv_room(pos, n)
    // the embeddings, on the CPU from the file
    for b in 0..n {
        let row = tv(g_cuh_x, b, g_h, g_h)
        let k = embed_row(row, g_embed, g_embed_ty, toks[b])
        if g_embed_scale != 1.0 {
            mut k = v_scale(row, row, g_embed_scale)
        }
    }
    cuda_put(g_cud_x, g_cuh_x.ptr, n * g_h * 4)
    if g_embed_norm == 1 {
        cu_post(g_cud_x, 0, 0, 0.0, 1.0, 1, 0, g_cud_x, 0, n)
    }
    cu_dirty()
    if g_pd > 0 {
        let w = g_nl * g_pd
        for b in 0..n {
            let pt = tv(g_cuh_pt, b, w, w)
            let k = embed_row(pt, g_ple_embed, g_ple_embed_ty, toks[b])
            mut k = v_scale(pt, pt, g_ple_embed_scale)
        }
        cuda_put(g_cud_ptok, g_cuh_pt.ptr, n * w * 4)
        cu_mm(g_cud_pctx, w, g_ple_proj, g_cud_x, g_h, n)
        mut g_cua[0] = g_cud_pin
        mut g_cua[1] = g_cud_pctx
        mut g_cua[2] = g_cud_ptok
        mut g_cua[3] = g_cu_ple_norm
        mut g_cua[4] = g_nl
        mut g_cua[5] = g_pd
        mut g_cua[6] = cuda_f32(g_ple_proj_scale)
        mut g_cua[7] = cuda_f64(g_eps)
        mut g_cua[8] = cuda_f32(g_ple_in_scale)
        cu_go(g_cuk_ple_in, g_nl, n, 1, cu_threads(g_pd), 9)
    }
    // the rotations of the block's positions, on the CPU as attn.al makes them
    mut g_bn = n
    mut g_bpos = pos
    let rk = rope_tables()
    for s in 0..g_nropes {
        let at = s * g_bmax * g_rope_m * 4
        cuda_put(g_cud_rc + at, g_rcos.ptr + at, n * g_rope_m * 4)
        cuda_put(g_cud_rs + at, g_rsin.ptr + at, n * g_rope_m * 4)
    }
    if g_cu_span == 1 {
        cuda_clock()
    }
    // the first layer's input
    cu_post(g_cud_x, 0, 0, 0.0, 1.0, 1, g_cul[0].n_att_in, g_cud_xn, g_layers[0].q, n)
    for li in 0..g_nl {
        cu_layer(li, n, pos)
    }
    if lf < 0 {
        let ok = cuda_flush()
        cu_need("the forward pass")
        return
    }
    let rows = n - lf
    cu_post(g_cud_x + lf * g_h * 4, 0, 0, 0.0, 1.0, 1, g_cu_final, g_cud_xn, g_head, rows)
    cu_mm(g_cud_lg, g_vocab, g_head, g_cud_xn, g_h, rows)
    let pieces = (g_vocab + CU_LOGIT_PIECE - 1) / CU_LOGIT_PIECE
    mut g_cua[0] = g_cud_lg
    mut g_cua[1] = g_vocab
    mut g_cua[2] = cuda_f32(g_logit_scale)
    mut g_cua[3] = cuda_f32(g_softcap)
    mut g_cua[4] = CU_LOGIT_PIECE
    mut g_cua[5] = g_cud_pbest
    mut g_cua[6] = g_cud_ptop
    cu_go(g_cuk_logits, pieces, rows, 1, 256, 7)
    mut g_cua[0] = g_cud_pbest
    mut g_cua[1] = g_cud_ptop
    mut g_cua[2] = pieces
    mut g_cua[3] = g_cud_best
    mut g_cua[4] = g_cud_top
    cu_go(g_cuk_logits_join, rows, 1, 1, 32, 5)
    let t1 = __clock_ns()
    let relay = 0
    if g_cu_span == 1 {
        cuda_mark(5)
        cuda_clock()
        let ok = cuda_flush()
        mut relay = (cuda_result(1) - cuda_result(0)) / 1000
    }
    let ok = cuda_get(g_cuh_best.ptr, g_cud_best, rows * 4)
    mut ok = cuda_get(g_cuh_top.ptr, g_cud_top, rows * 4)
    mut ok = cuda_get(g_logits.ptr, g_cud_lg, rows * g_vocab * 4)
    cu_need("the forward pass")
    if g_cu_span == 1 {
        let t2 = __clock_ns()
        let gpu = cuda_elapsed(4, 5) / 1000
        let host = (t1 - t0) / 1000
        let wall = (t2 - t0) / 1000
        let k = put_str(2, format("span: {n} tokens: GPU {gpu} us, host {host} us, relay {relay} us before the answer, {wall} us in all\n"))
    }
    for b in 0..rows {
        mut g_bout[lf + b] = i64(g_cuh_best[b])
        let t: f64 = g_cuh_top[b]
        mut g_btop[lf + b] = __f2i(t * 1000000.0)
    }
}

// Back to the windows at pos, before the end of the last block
// (states.al): from the latest slot at or before pos, the tokens from
// there to pos run again.  Returns 1.
fn cu_back(pos: i64) (r: i64) {
    let s = rs_from(pos)
    let from = 0
    if s >= 0 {
        mut from = g_rs_pos[s]
    }
    cu_kv_load(s, from)
    while from < pos {
        let n = pos - from
        if n > g_bmax {
            mut n = g_bmax
        }
        cu_run(g_rs_hist[from..from + n], from, -1)
        mut from = from + n
    }
    mut r = 1
}

// The backend's forward pass (be_forward, backend.al) on the GPU.
fn cudae_forward(toks: [i64], pos: i64, lf: i64) (r: i64) {
    let n = toks.len
    if n < 1 || n > g_bmax || lf < 0 || lf >= n || n - lf > g_lrows {
        mut r = fail("a block of tokens does not fit")
    }
    if pos < 0 || pos + n > g_max_pos {
        mut r = fail("the positions do not fit into --max-pos")
    }
    if g_rs_on == 1 {
        let back = 0
        if pos < g_rs_end {
            mut back = 1
            if rs_must_back(pos) == 1 {
                mut r = cu_back(pos)
            } else {
                mut r = rs_forget(pos)
            }
        }
        let s = rs_take(n, pos, back)
        if s >= 0 {
            cu_kv_save(s, pos)
        }
    }
    cu_run(toks, pos, lf)
    if g_rs_on == 1 {
        mut r = rs_ran(toks, pos)
    }
    cu_prof_step()
    mut r = g_bout[n - 1]
}

// The engine's own options (be_option): none yet; --bf16 is the CPU
// engine's (g_q8), and means the weights of the file here too.
fn cudae_option(a: i64, v: i64) (r: i64) {
    mut r = 0
}
