// Gemma 4 E2B and E4B on the CPU, in alang, with every core.
//
//   gemma4_fast MODEL [--tokens N] [--prompt T,T,...] [--workers W]
//               [--bf16] [--alang-kernels] [--batch B] [--block-kib K]
//               [--max-pos P] [--shared S] [--trace]
//   gemma4_fast MODEL --chat [--system TEXT] [--reply N] [--tokenizer FILE]
//               [--workers W] [--max-pos P] ...
//   gemma4_fast MODEL --serve [--host H] [--port P] [--api-key KEY]
//               [--model-name NAME] [--system TEXT] [--reply N] ...
//   gemma4_fast --tokenizer FILE --encode TEXTS | --decode
//
// This file is the backend of a program of the LLM library
// (examples/llm): the forward pass of Gemma 4 on the CPU (be_start,
// be_forward and the options below).  The library has the rest: main
// and the options of every program (examples/llm/main.al), the
// safetensors file, the tokenizer, the chat, the server; the turns are
// Gemma 4's (examples/llm/gemma4_turns.al).
//
// MODEL is the model.safetensors file of google/gemma-4-E2B or -E4B.
// The program maps the whole file into memory.  At the start every
// matrix that multiplies a vector becomes 8-bit (q8: a scale for every
// block of 32 weights and one signed byte per weight, dfvm/ASSEMBLY.md,
// "8-bit vectors"), half the bytes to read per token; the vector is made
// q8 too before each product.  With --bf16 the program computes with the
// bf16 weights where they lie in the file instead, never converted, never
// copied.  The embeddings are read from the file as bf16 either way, and
// the norms, a few thousand floats, become f32 at the start.  Each matrix
// times a vector is one task of blocks of rows; every worker takes the
// next block from a counter until none is left, so fast and slow cores
// share a matrix by how fast they are.  Everything else is one vector
// kernel of the DFVM assembler per step (dfvm/ASSEMBLY.md, "Vector
// kernels"); no loop of this file runs over the elements of a vector.
//
// The prompt goes through the layers in blocks of up to 32 tokens (see
// "Blocks of tokens"): each matrix then multiplies the vectors of all the
// tokens of the block at once, by kmatmul_q8 or kmatmul_bf16 of
// examples/kernels.al (kernel functions written in alang), which read a
// block of rows once for all the tokens while it is in the cache.  The
// attention of the tokens of the block (a head of a token on each
// worker) and the norms and rotations of their heads are tasks too.
// Every token gets the bits that it gets alone, one forward pass per
// token, so the tokens are the same; only the time to the first token
// is shorter, several times on the real models.  The answer comes one
// token at a time as before.
// The vectors, the header of the file, the tokenizer and the texts are
// slices, so every index is checked; only the weights in the mapped file
// and the kernels' memory are addresses.
//
// The steps are those of examples/gemma4_cpu/alang_forward.al (the first engine,
// built by the C bootstrap): the same weights, norms, rotations, shared
// keys and values, per-layer inputs and layer scalars.  Without --chat or
// --serve the prompt is "The capital of France is" ([2, 818, 5279, 529,
// 7001, 563]) unless --prompt gives other token numbers, and the last
// line of the output is the N tokens that follow it (3 by default), like
// the first engine prints them; the speeds go to the standard error.
//
// The options of every program of the library (--tokens, --prompt,
// --batch, --max-pos, --trace, --chat, --serve, --tokenizer, --encode,
// --decode) are described in examples/llm/main.al and serve.al; --batch
// is 32 here (1: one token at a time; the same bits either way).  The
// backend's own:
//
//   --bf16        compute with the bf16 weights of the file (no 8-bit
//                 copies: slower, less memory, the numbers of the model)
//   --alang-kernels  every matrix times a vector by the kernel functions
//                 of examples/kernels.al (kmatvec_q8, kmatvec_bf16), which
//                 are written in alang, in place of the assembler's
//                 kernels: the same bits, so the same tokens
//   --workers W   use W threads (default: one per processor, less two
//                 when there are 8 or more)
//   --block-kib K a worker takes K KiB of weights at a time (default:
//                 1/8 of its share of a matrix, 128 to 1024 KiB)
//   --shared S    the last S layers take their keys and values from an
//                 earlier layer (default 18 when the hidden size is 2560,
//                 E4B, and 20 otherwise, E2B)
//
// Built by the self-hosting compiler and the DFVM assembler
// (examples/gemma4_cpu/fast/build.sh, from the top of the repository: the
// imports below name paths from there).
//
// gemma4_mlx (examples/gemma4_mlx/gemma4_mlx.al) is the other backend of
// the library: the same program with the forward pass on Apple's GPU.

import "examples/kernels.al"
import "examples/llm/llm.al"
import "examples/llm/gemma4_turns.al"


// === The model ===

let g_h: i64 = 0        // hidden size
let g_nl: i64 = 0       // layers
let g_nh: i64 = 0       // query heads
let g_nkv: i64 = 0      // key and value heads
let g_pd: i64 = 0       // size of a per-layer input
let g_nshared: i64 = -1 // the last g_nshared layers share keys and values
                        // (--shared; -1: 18 for E4B, 20 for E2B)
let g_window: i64 = 512 // the sliding window of the local layers
let g_max_hd: i64 = 0
let g_hd_local: i64 = 0 // the head size of the local layers
let g_max_inter: i64 = 0

let g_embed: i64 = 0      // embed_tokens: g_vocab rows of g_h (also the output layer)
let g_ple_embed: i64 = 0  // embed_tokens_per_layer: g_vocab rows of g_nl * g_pd
let g_ple_proj: i64 = 0   // per_layer_model_projection: g_nl * g_pd rows of g_h
let g_ple_norm: i64 = 0   // f32
let g_final_norm: i64 = 0 // f32

let g_eps: f64 = 0.000001
let g_embed_scale: f64 = 0.0
let g_ple_embed_scale: f64 = 16.0
let g_ple_proj_scale: f64 = 0.0
let g_ple_in_scale: f64 = 0.7071067811865476   // 1 / sqrt(2)
let g_softcap: f64 = 30.0

// Layer i has 32 words at g_layers + 256 i:
//  0 q_proj  1 k_proj  2 v_proj  3 o_proj  4 gate_proj  5 up_proj
//  6 down_proj  7 per_layer_input_gate  8 per_layer_projection (bf16)
//  9 input_layernorm  10 post_attention_layernorm
//  11 pre_feedforward_layernorm  12 post_feedforward_layernorm
//  13 post_per_layer_input_norm  14 q_norm  15 k_norm (f32)
//  16 layer_scalar (an f32 in the word)  17 head size  18 MLP size
//  19 1 for a global layer, 0 for a local (sliding) one  20 1 when it
//  takes the keys and values of layer 21  22 its cache of keys
//  23 its cache of values
let g_layers: i64 = 0

fn lw(i: i64, f: i64) (r: i64) {
    mut r = __mem_load(g_layers + i * 256 + f * 8)
}

fn lset(i: i64, f: i64, v: i64) (r: i64) {
    __mem_store(g_layers + i * 256 + f * 8, v)
    mut r = 0
}

// "model.language_model.layers.I.SUFFIX"
fn nm_layer(i: i64, suffix: string) (r: i64) {
    mut r = nm_start("model.language_model.layers.")
    mut r = nm_num(i)
    mut r = nm_add(".")
    mut r = nm_add(suffix)
}

fn layer_tensor(i: i64, suffix: string, d0: i64, d1: i64) (r: i64) {
    mut r = nm_layer(i, suffix)
    mut r = need(d0, d1)
}

fn layer_norm(i: i64, suffix: string, n: i64) (r: i64) {
    mut r = nm_layer(i, suffix)
    mut r = need_f32(n)
}

// The size of tensor SUFFIX of layer i (dimension k), or 0.
fn layer_dim(i: i64, suffix: string, k: i64) (r: i64) {
    mut r = nm_layer(i, suffix)
    let t: i64 = find_tensor()
    mut r = 0
    if t >= 0 {
        mut r = g_tab[t + 6 + k]
    }
}

fn setup_model() (r: i64) {
    mut r = nm_start("model.language_model.embed_tokens.weight")
    let t: i64 = find_tensor()
    if t < 0 {
        mut r = fail("model.language_model.embed_tokens.weight is not in the file")
    }
    mut g_vocab = g_tab[t + 6]
    mut g_h = g_tab[t + 7]
    mut g_embed = need(g_vocab, g_h)
    mut g_nl = 0
    while layer_dim(g_nl, "input_layernorm.weight", 0) == g_h {
        mut g_nl = g_nl + 1
    }
    if g_nl == 0 {
        mut r = fail("no layers in the file")
    }
    mut r = nm_start("model.language_model.per_layer_projection_norm.weight")
    let tp: i64 = find_tensor()
    if tp < 0 {
        mut r = fail("model.language_model.per_layer_projection_norm.weight is not in the file")
    }
    mut g_pd = g_tab[tp + 6]
    mut g_ple_norm = need_f32(g_pd)
    mut r = nm_start("model.language_model.embed_tokens_per_layer.weight")
    mut g_ple_embed = need(g_vocab, g_nl * g_pd)
    mut r = nm_start("model.language_model.per_layer_model_projection.weight")
    mut g_ple_proj = need(g_nl * g_pd, g_h)
    mut r = nm_start("model.language_model.norm.weight")
    mut g_final_norm = need_f32(g_h)
    if g_nshared < 0 {
        mut g_nshared = 20
        if g_h == 2560 {
            mut g_nshared = 18
        }
    }
    if g_nshared >= g_nl {
        mut r = fail("--shared must be below the number of layers")
    }

    // head sizes: the global layers have the larger one
    let hd_min: i64 = 0
    let i: i64 = 0
    mut g_max_hd = 0
    while i < g_nl {
        let hd: i64 = layer_dim(i, "self_attn.q_norm.weight", 0)
        if hd > g_max_hd {
            mut g_max_hd = hd
        }
        if i == 0 {
            mut hd_min = hd
        }
        if hd < hd_min {
            mut hd_min = hd
        }
        mut i = i + 1
    }
    let hd0: i64 = layer_dim(0, "self_attn.q_norm.weight", 0)
    mut g_nh = layer_dim(0, "self_attn.q_proj.weight", 0) / hd0
    mut g_nkv = layer_dim(0, "self_attn.k_proj.weight", 0) / hd0
    mut g_hd_local = hd_min
    if g_nh == 0 {
        mut r = fail("cannot tell the number of heads")
    }
    if g_nkv == 0 {
        mut r = fail("cannot tell the number of key and value heads")
    }

    mut g_layers = __malloc(g_nl * 256)
    let first_shared: i64 = g_nl - g_nshared
    mut g_max_inter = 0
    mut i = 0
    while i < g_nl {
        let hd: i64 = layer_dim(i, "self_attn.q_norm.weight", 0)
        let inter: i64 = layer_dim(i, "mlp.gate_proj.weight", 0)
        if inter > g_max_inter {
            mut g_max_inter = inter
        }
        let full: i64 = 0
        if hd == g_max_hd {
            if hd != hd_min {
                mut full = 1
            }
        }
        mut r = lset(i, 17, hd)
        mut r = lset(i, 18, inter)
        mut r = lset(i, 19, full)
        mut r = lset(i, 0, layer_tensor(i, "self_attn.q_proj.weight", g_nh * hd, g_h))
        mut r = lset(i, 3, layer_tensor(i, "self_attn.o_proj.weight", g_h, g_nh * hd))
        mut r = lset(i, 4, layer_tensor(i, "mlp.gate_proj.weight", inter, g_h))
        mut r = lset(i, 5, layer_tensor(i, "mlp.up_proj.weight", inter, g_h))
        mut r = lset(i, 6, layer_tensor(i, "mlp.down_proj.weight", g_h, inter))
        mut r = lset(i, 7, layer_tensor(i, "per_layer_input_gate.weight", g_pd, g_h))
        mut r = lset(i, 8, layer_tensor(i, "per_layer_projection.weight", g_h, g_pd))
        mut r = lset(i, 9, layer_norm(i, "input_layernorm.weight", g_h))
        mut r = lset(i, 10, layer_norm(i, "post_attention_layernorm.weight", g_h))
        mut r = lset(i, 11, layer_norm(i, "pre_feedforward_layernorm.weight", g_h))
        mut r = lset(i, 12, layer_norm(i, "post_feedforward_layernorm.weight", g_h))
        mut r = lset(i, 13, layer_norm(i, "post_per_layer_input_norm.weight", g_h))
        mut r = lset(i, 14, layer_norm(i, "self_attn.q_norm.weight", hd))
        // the layer scalar: one bf16 value, kept as an f32 in word 16
        let sc: i64 = layer_tensor(i, "layer_scalar", 1, 1)
        mut r = __vec_bf16_to_f32(g_layers + i * 256 + 16 * 8, sc, 1)
        if i < first_shared {
            mut r = lset(i, 20, 0)
            mut r = lset(i, 21, i)
            mut r = lset(i, 1, layer_tensor(i, "self_attn.k_proj.weight", g_nkv * hd, g_h))
            mut r = lset(i, 2, layer_tensor(i, "self_attn.v_proj.weight", g_nkv * hd, g_h))
            mut r = lset(i, 15, layer_norm(i, "self_attn.k_norm.weight", hd))
            mut r = lset(i, 22, __malloc(g_max_pos * g_nkv * hd * 4 + 64))
            mut r = lset(i, 23, __malloc(g_max_pos * g_nkv * hd * 4 + 64))
        } else {
            // the last layer before the shared ones that is of the same kind
            let src: i64 = first_shared - 1
            while lw(src, 19) != full {
                mut src = src - 1
                if src < 0 {
                    mut r = fail("no layer to take keys and values from")
                }
            }
            mut r = lset(i, 20, 1)
            mut r = lset(i, 21, src)
            mut r = lset(i, 22, lw(src, 22))
            mut r = lset(i, 23, lw(src, 23))
        }
        mut i = i + 1
    }
    mut r = 0
}

// === Work for all cores: matrices times vectors ===
//
// A job is up to 4 tasks of rows; the workers take pieces of rows from
// a counter until none is left.  g_job: +0 the counter, +8 the rows of
// all tasks, +16 the number of tasks, +24 the bytes of weights times the
// vectors, +32 the rows done; task t at +64 + 128 t: +0 kind, +8 dst,
// +16 w, +24 x, +32 rows, +40 columns, +48 the bytes of weights of a
// row, +56 its first row in the job, +64 the q8 copy of x (0: the
// matrices are bf16), +72 the up matrix, +80 its results, +88 the
// output, +96 the bytes from one vector of results (of dst, the up
// results and the output) to the next, +104 the same for x, +112 the
// number of vectors.
//
// Kind 0: dst = w x.  Kind 1, the first half of an MLP: dst = w x (the
// gate), up results = up x, output = gelu(dst) * up results, piece by
// piece on the worker that computed it.  Kind 2: dst = the q8 copy of
// the bf16 matrix w (rows of x.len, see to_q8).  Kind 3: the attention
// of a layer, a row for each head of each token (job_add_att).  Kind 4:
// the norms and rotations of the heads of a layer, a row for each head
// of each token (job_add_heads).  A row of kinds 3 and 4 counts the bytes
// it reads as its bytes of weights, so that a job of a few short rows
// runs on the thread that makes it (job_run).
//
// A task of kind 0 or 1 multiplies its matrix with every vector of x
// (the tokens of a block of the prompt, "Blocks of tokens" below): one
// vector by the matrix times a vector, several by kmatmul_q8 or
// kmatmul_bf16 of examples/kernels.al, which read a row of weights from
// memory once for all of them and give the bits of the matrix times
// each vector.
//
// With 8-bit weights (g_q8) the matrices of kinds 0 and 1 are q8 and
// job_add makes x q8 once for the tasks that share it (g_xq: room for the
// q8 copies of 4 tasks' vectors, g_bmax vectors each, g_xq_size bytes
// apart).
//
// The counter is the generation of the job times 2^24 plus the next row
// to take (job_take).  Every job has a generation of its own, and while a
// job is being made its counter says that no row is left.  So a worker
// that comes late, still with the generation of an earlier job, takes
// nothing from the next one, and no worker takes a row of a job that is
// not complete.  The thread that runs the job waits until all its rows
// are done, not until every worker has looked at it: a worker that the
// system has stopped for a while holds nothing up unless it holds rows.
//
// A piece is 1/(2 W) of the rows left (W workers), at least 64 KiB of
// weights and at most 1 MiB (--block-kib: always that much).  The pieces
// are large while much is left and small at the end, so a slow core that
// takes one of the last pieces is done about when the fast ones are.

let g_job: i64 = 0
let g_gen: i64 = 0        // the generation of the last job
let g_workers: i64 = 0
let g_workers_opt: i64 = 0 // --workers (0: the default)
let g_block_bytes: i64 = 0
let g_q8: i64 = 1         // 1: 8-bit weights; 0: bf16 (--bf16)
let g_alang_k: i64 = 0    // 1: the kernels of examples/kernels.al
let g_xq: i64 = 0
let g_xq_size: i64 = 0

// The bytes of a q8 vector of n values.
fn q8_size(n: i64) (r: i64) {
    mut r = (n + 31) / 32 * 4 + n
}

fn job_clear() (r: i64) {
    mut g_gen = g_gen + 1
    __atomic_store(g_job, g_gen * 16777216 + 16777215)
    __mem_store(g_job + 8, 0)
    __mem_store(g_job + 16, 0)
    __mem_store(g_job + 24, 0)
    __atomic_store(g_job + 32, 0)
    mut r = 0
}

// Task kind of the job for nt vectors at x, xs bytes apart, and their
// results at dst, ds bytes apart (as the up results and the output).
fn job_add(kind: i64, dst: i64, w: i64, x: i64, rows: i64, cols: i64, upw: i64, upd: i64, out: i64, nt: i64, ds: i64, xs: i64) (r: i64) {
    let n: i64 = __mem_load(g_job + 16)
    let t: i64 = g_job + 64 + n * 128
    let row_bytes: i64 = cols * 2
    let xq: i64 = 0
    if nt < 1 || nt > g_bmax {
        mut r = fail("a job has too many vectors")
    }
    if g_q8 == 1 && kind < 2 {
        mut row_bytes = q8_size(cols)
        // the q8 copies of x: those of an earlier task with the same x,
        // or new ones
        let j: i64 = 0
        while j < n {
            let tj: i64 = g_job + 64 + j * 128
            if __mem_load(tj + 24) == x && __mem_load(tj + 40) == cols && __mem_load(tj + 104) == xs && __mem_load(tj + 112) == nt {
                mut xq = __mem_load(tj + 64)
            }
            mut j = j + 1
        }
        if xq == 0 {
            if q8_size(cols) > g_xq_size {
                mut r = fail("a vector is too long for its q8 copy")
            }
            mut xq = g_xq + n * g_bmax * g_xq_size
            let b: i64 = 0
            while b < nt {
                mut r = __vec_f32_to_q8(xq + b * g_xq_size, x + b * xs, cols)
                mut b = b + 1
            }
        }
    }
    if kind == 1 {
        mut row_bytes = row_bytes * 2
    }
    __mem_store(t, kind)
    __mem_store(t + 8, dst)
    __mem_store(t + 16, w)
    __mem_store(t + 24, x)
    __mem_store(t + 32, rows)
    __mem_store(t + 40, cols)
    __mem_store(t + 48, row_bytes)
    __mem_store(t + 56, __mem_load(g_job + 8))
    __mem_store(t + 64, xq)
    __mem_store(t + 72, upw)
    __mem_store(t + 80, upd)
    __mem_store(t + 88, out)
    __mem_store(t + 96, ds)
    __mem_store(t + 104, xs)
    __mem_store(t + 112, nt)
    __mem_store(g_job + 8, __mem_load(g_job + 8) + rows)
    __mem_store(g_job + 16, n + 1)
    __mem_store(g_job + 24, __mem_load(g_job + 24) + rows * row_bytes * nt)
    if __mem_load(g_job + 8) >= 16777215 {
        mut r = fail("a job has too many rows")
    }
    mut r = 0
}

// The norms and rotations of the heads of layer li for the tokens of the
// block as a task: row u is head u % hn of token u / hn (heads), hn the
// query heads and, unless the layer takes them from another, the key
// and value heads.  Its fields: +8 g_q, +16 g_k, +24 g_v, +32 the rows,
// +40 the head size, +48 the bytes of a row, +56 its first row, +64 the
// layer, +72 hn, +80 1 for a global layer, +88 the position of the
// first token, +112 the tokens.
fn job_add_heads(li: i64) (r: i64) {
    let n: i64 = __mem_load(g_job + 16)
    let t: i64 = g_job + 64 + n * 128
    let hn: i64 = g_nh
    if lw(li, 20) == 0 {
        mut hn = g_nh + g_nkv
    }
    let rows: i64 = g_bn * hn
    let hd: i64 = lw(li, 17)
    let rb: i64 = hd * 32
    if g_nh * hd > g_qn || g_nkv * hd > g_kvn || rows > g_head_units {
        mut r = fail("the heads do not fit")
    }
    __mem_store(t, 4)
    __mem_store(t + 8, g_q.ptr)
    __mem_store(t + 16, g_k.ptr)
    __mem_store(t + 24, g_v.ptr)
    __mem_store(t + 32, rows)
    __mem_store(t + 40, hd)
    __mem_store(t + 48, rb)
    __mem_store(t + 56, __mem_load(g_job + 8))
    __mem_store(t + 64, li)
    __mem_store(t + 72, hn)
    __mem_store(t + 80, lw(li, 19))
    __mem_store(t + 88, g_bpos)
    __mem_store(t + 112, g_bn)
    __mem_store(g_job + 8, __mem_load(g_job + 8) + rows)
    __mem_store(g_job + 16, n + 1)
    __mem_store(g_job + 24, __mem_load(g_job + 24) + rows * rb)
    mut r = 0
}

// Row u of the heads task t: a query head of a token gets its norm and
// its rotation; a key head the same, and the value head of the same
// number its norm, and both go into the caches at the token's position.
// Each row has scratch of its own for the rotation (row u of g_head_tmp).
fn heads(t: i64, u: i64) (r: i64) {
    let hn: i64 = __mem_load(t + 72)
    let b: i64 = u / hn
    let i: i64 = u % hn
    let li: i64 = __mem_load(t + 64)
    let hd: i64 = __mem_load(t + 40)
    let full: i64 = __mem_load(t + 80)
    let tmp: [f32] = g_head_tmp[u * 4 * g_max_hd..(u + 1) * 4 * g_max_hd]
    if i < g_nh {
        let qh: [f32] = g_q[b * g_qn + i * hd..b * g_qn + (i + 1) * hd]
        mut r = rmsnorm(qh, qh, lw(li, 14))
        mut r = rope_head(qh, full, b, tmp)
    } else {
        let h: i64 = i - g_nh
        let kvn: i64 = g_nkv * hd
        let pos: i64 = __mem_load(t + 88) + b
        let kh: [f32] = g_k[b * g_kvn + h * hd..b * g_kvn + (h + 1) * hd]
        let vh: [f32] = g_v[b * g_kvn + h * hd..b * g_kvn + (h + 1) * hd]
        mut r = rmsnorm(kh, kh, lw(li, 15))
        mut r = rope_head(kh, full, b, tmp)
        mut r = rmsnorm(vh, vh, 0)
        let kc: [f32] = view([f32], lw(li, 22), g_max_pos * kvn)
        let vc: [f32] = view([f32], lw(li, 23), g_max_pos * kvn)
        let o: i64 = pos * kvn + h * hd
        mut r = v_scale(kc[o..o + hd], kh, 1.0)
        mut r = v_scale(vc[o..o + hd], vh, 1.0)
    }
    mut r = 0
}

// The attention of layer li for the tokens of the block as a task: row u
// is head u % g_nh of token u / g_nh (attend).  Its fields: +8 g_att,
// +16 the cache of keys, +24 g_q, +32 the rows, +40 the head size, +48
// the bytes of a row (the keys and values the last token reads), +72 the
// cache of values, +80 1 for a global layer, +88 the position of the
// first token, +96 the bytes from the vector of one token to the next in
// g_q and g_att, +112 the tokens.
fn job_add_att(li: i64) (r: i64) {
    let n: i64 = __mem_load(g_job + 16)
    let t: i64 = g_job + 64 + n * 128
    let rows: i64 = g_bn * g_nh
    let hd: i64 = lw(li, 17)
    let rb: i64 = (g_bpos + g_bn) * hd * 8
    if lw(li, 19) == 0 && g_bpos + g_bn > g_window {
        mut rb = g_window * hd * 8
    }
    if g_nh * hd > g_qn || rows > g_att_units {
        mut r = fail("the attention does not fit")
    }
    __mem_store(t, 3)
    __mem_store(t + 8, g_att.ptr)
    __mem_store(t + 16, lw(li, 22))
    __mem_store(t + 24, g_q.ptr)
    __mem_store(t + 32, rows)
    __mem_store(t + 40, hd)
    __mem_store(t + 48, rb)
    __mem_store(t + 56, __mem_load(g_job + 8))
    __mem_store(t + 64, 0)
    __mem_store(t + 72, lw(li, 23))
    __mem_store(t + 80, lw(li, 19))
    __mem_store(t + 88, g_bpos)
    __mem_store(t + 96, g_qn * 4)
    __mem_store(t + 104, 0)
    __mem_store(t + 112, g_bn)
    __mem_store(g_job + 8, __mem_load(g_job + 8) + rows)
    __mem_store(g_job + 16, n + 1)
    __mem_store(g_job + 24, __mem_load(g_job + 24) + rows * rb)
    mut r = 0
}

// Row u of the attention task t: head h = u % g_nh of token b = u / g_nh
// reads the cache up to the token's position, as one token alone does,
// with scratch of its own (row u of g_att_sc and g_att_tmp).
fn attend(t: i64, u: i64) (r: i64) {
    let b: i64 = u / g_nh
    let h: i64 = u % g_nh
    let hd: i64 = __mem_load(t + 40)
    let kvn: i64 = g_nkv * hd
    let pos: i64 = __mem_load(t + 88) + b
    let ds: i64 = __mem_load(t + 96)
    let kc: [f32] = view([f32], __mem_load(t + 16), g_max_pos * kvn)
    let vc: [f32] = view([f32], __mem_load(t + 72), g_max_pos * kvn)
    let qh: [f32] = view([f32], __mem_load(t + 24) + b * ds + h * hd * 4, hd)
    let oh: [f32] = view([f32], __mem_load(t + 8) + b * ds + h * hd * 4, hd)
    let start: i64 = 0
    if __mem_load(t + 80) == 0 {
        if pos >= g_window {
            mut start = pos - g_window + 1
        }
    }
    let sc = g_att_sc[u * g_max_pos..u * g_max_pos + pos - start + 1]
    let kvh: i64 = h / (g_nh / g_nkv)
    let p: i64 = start
    while p <= pos {
        let ko: i64 = p * kvn + kvh * hd
        mut sc[p - start] = v_dot(qh, kc[ko..ko + hd])
        mut p = p + 1
    }
    mut r = softmax(sc, g_att_tmp[u * g_max_pos..u * g_max_pos + sc.len])
    mut r = v_fill(oh, 0.0)
    mut p = start
    while p <= pos {
        let vo: i64 = p * kvn + kvh * hd
        mut r = v_axpy(oh, sc[p - start], vc[vo..vo + hd])
        mut p = p + 1
    }
    mut r = 0
}

// The vectors of a block buffer s for the job: nt vectors of n floats,
// one every stride floats from the first; stops the program when s is
// too short.
fn blk_check(s: [f32], nt: i64, stride: i64, n: i64) (r: i64) {
    if n > stride || (nt - 1) * stride + n > s.len {
        mut r = fail("a block buffer is too short")
    }
    mut r = 0
}

// dst = w x for the g_mnt vectors of x (cols floats, xs apart) into
// those of dst (rows floats, ds apart): the matrix at w (q8 or bf16, see
// g_q8) has rows of cols.
fn mv(dst: [f32], ds: i64, rows: i64, w: i64, x: [f32], xs: i64, cols: i64) (r: i64) {
    mut r = blk_check(dst, g_mnt, ds, rows)
    mut r = blk_check(x, g_mnt, xs, cols)
    mut r = job_add(0, dst.ptr, w, x.ptr, rows, cols, 0, 0, 0, g_mnt, ds * 4, xs * 4)
}

// The first half of an MLP for the g_mnt vectors of x: gate = wg x, up =
// wu x, out = gelu(gate) * up, piece by piece on the worker that
// computed it; gate, up and out have rows floats a vector, ds apart.
fn mv_gelu(gate: [f32], wg: i64, up: [f32], wu: i64, out: [f32], ds: i64, rows: i64, x: [f32], xs: i64, cols: i64) (r: i64) {
    mut r = blk_check(gate, g_mnt, ds, rows)
    mut r = blk_check(up, g_mnt, ds, rows)
    mut r = blk_check(out, g_mnt, ds, rows)
    mut r = blk_check(x, g_mnt, xs, cols)
    mut r = job_add(1, gate.ptr, wg, x.ptr, rows, cols, wu, up.ptr, out.ptr, g_mnt, ds * 4, xs * 4)
}

// The task of row v of the job.  It looks at 4 tasks at most: job_piece
// may ask while the job is being made anew (see job_take).
fn job_task(job: i64, v: i64) (r: i64) {
    mut r = job + 64
    let i: i64 = 1
    while i < 4 && v >= __mem_load(r + 56) + __mem_load(r + 32) {
        mut r = r + 128
        mut i = i + 1
    }
}

// The number of rows of the next piece when the job's next row is v.
// While the job is being made anew the numbers it reads may be any, and
// so may the result; job_take then does not use it.
fn job_piece(job: i64, v: i64) (r: i64) {
    let t: i64 = job_task(job, v)
    let rb: i64 = __mem_load(t + 48)
    if rb < 1 {
        mut rb = 1
    }
    let lo: i64 = 65536 / rb
    let hi: i64 = 1048576 / rb
    if g_block_bytes > 0 {
        mut lo = g_block_bytes / rb
        mut hi = lo
    }
    mut r = (__mem_load(job + 8) - v) / (2 * g_workers)
    if r > hi {
        mut r = hi
    }
    if r < lo {
        mut r = lo
    }
    if r < 1 {
        mut r = 1
    }
    // a piece ends with its task
    let left: i64 = __mem_load(t + 56) + __mem_load(t + 32) - v
    if r > left {
        mut r = left
    }
}

// Take the next piece of job generation gen: the result is its first
// row times 2^24 plus its number of rows, or -1 when nothing is left.
fn job_take(job: i64, gen: i64) (r: i64) {
    mut r = 0 - 2
    while r == 0 - 2 {
        let c: i64 = __atomic_load(job)
        if c / 16777216 != gen {
            mut r = 0 - 1
        } else {
            let v: i64 = c % 16777216
            if v >= __mem_load(job + 8) {
                mut r = 0 - 1
            } else {
                // c holds rows of this generation, so the job is complete
                // unless the thread that runs it has moved on to the next
                // one meanwhile; then the counter has changed and the
                // exchange fails
                let n: i64 = job_piece(job, v)
                if __atomic_cas(job, c, c + n) == c {
                    mut r = v * 16777216 + n
                }
            }
        }
    }
}

// Rows v .. v + n of the job (all of one task).
fn job_rows(job: i64, v: i64, n: i64) (r: i64) {
    let t: i64 = job_task(job, v)
    let kind: i64 = __mem_load(t)
    let cols: i64 = __mem_load(t + 40)
    let r0: i64 = v - __mem_load(t + 56)
    let x: i64 = __mem_load(t + 24)
    let xq: i64 = __mem_load(t + 64)
    let qs: i64 = q8_size(cols)
    if kind == 3 {
        let u: i64 = r0
        while u < r0 + n {
            mut r = attend(t, u)
            mut u = u + 1
        }
    }
    if kind == 4 {
        let u: i64 = r0
        while u < r0 + n {
            mut r = heads(t, u)
            mut u = u + 1
        }
    }
    if kind == 2 {
        let i: i64 = r0
        while i < r0 + n {
            mut r = __vec_bf16_to_q8(__mem_load(t + 8) + i * qs, __mem_load(t + 16) + i * cols * 2, cols)
            mut i = i + 1
        }
    }
    if kind < 2 {
        let dst: i64 = __mem_load(t + 8) + r0 * 4
        let ud: i64 = __mem_load(t + 80) + r0 * 4
        let nt: i64 = __mem_load(t + 112)
        let ds: i64 = __mem_load(t + 96)
        if nt > 1 {
            mut r = job_rows_block(t, dst, ud, r0, n)
        } else {
        if g_alang_k == 1 {
            mut r = job_rows_alang(t, dst, ud, r0, n)
        } else {
        if xq != 0 {
            mut r = __vec_matvec_q8(dst, __mem_load(t + 16) + r0 * qs, xq, n, cols)
            if kind == 1 {
                mut r = __vec_matvec_q8(ud, __mem_load(t + 72) + r0 * qs, xq, n, cols)
            }
        } else {
            mut r = __vec_matvec_bf16_f32(dst, __mem_load(t + 16) + r0 * cols * 2, x, n, cols)
            if kind == 1 {
                mut r = __vec_matvec_bf16_f32(ud, __mem_load(t + 72) + r0 * cols * 2, x, n, cols)
            }
        }
        }
        }
        if kind == 1 {
            let b: i64 = 0
            while b < nt {
                let db: i64 = dst + b * ds
                mut r = __vec_gelu_tanh_f32(db, db, n)
                mut r = __vec_mul_f32(__mem_load(t + 88) + r0 * 4 + b * ds, db, ud + b * ds, n)
                mut b = b + 1
            }
        }
    }
    mut r = 0
}

// The products of job_rows for several vectors: rows r0 .. r0 + n of the
// matrix of task t (and of its second matrix, for gate and up) times
// every vector of the task, by kmatmul_q8 or kmatmul_bf16 of
// examples/kernels.al, on slices over the weights and the vectors.
fn job_rows_block(t: i64, dst: i64, ud: i64, r0: i64, n: i64) (r: i64) {
    let cols: i64 = __mem_load(t + 40)
    let xq: i64 = __mem_load(t + 64)
    let qs: i64 = q8_size(cols)
    let nt: i64 = __mem_load(t + 112)
    let os: i64 = __mem_load(t + 96) / 4
    let o: [f32] = view([f32], dst, (nt - 1) * os + n)
    let u: [f32] = view([f32], ud, (nt - 1) * os + n)
    if xq != 0 {
        let xs: [i8] = view([i8], xq, (nt - 1) * g_xq_size + qs)
        mut r = kmatmul_q8(o, os, view([i8], __mem_load(t + 16) + r0 * qs, n * qs), xs, g_xq_size, nt, cols)
        if __mem_load(t) == 1 {
            mut r = kmatmul_q8(u, os, view([i8], __mem_load(t + 72) + r0 * qs, n * qs), xs, g_xq_size, nt, cols)
        }
    } else {
        let xf: i64 = __mem_load(t + 104) / 4
        let xv: [f32] = view([f32], __mem_load(t + 24), (nt - 1) * xf + cols)
        mut r = kmatmul_bf16(o, os, view([bf16], __mem_load(t + 16) + r0 * cols * 2, n * cols), xv, xf, nt, cols)
        if __mem_load(t) == 1 {
            mut r = kmatmul_bf16(u, os, view([bf16], __mem_load(t + 72) + r0 * cols * 2, n * cols), xv, xf, nt, cols)
        }
    }
    mut r = 0
}

// The products of job_rows with --alang-kernels: rows r0 .. r0 + n of
// the matrix of task t (and of its second matrix, for gate and up) times
// the vector, by kmatvec_q8 or kmatvec_bf16 of examples/kernels.al, on
// slices over the weights and the vectors.
fn job_rows_alang(t: i64, dst: i64, ud: i64, r0: i64, n: i64) (r: i64) {
    let cols: i64 = __mem_load(t + 40)
    let xq: i64 = __mem_load(t + 64)
    let qs: i64 = q8_size(cols)
    let o: [f32] = view([f32], dst, n)
    let u: [f32] = view([f32], ud, n)
    if xq != 0 {
        let xs: [i8] = view([i8], xq, qs)
        mut r = kmatvec_q8(o, view([i8], __mem_load(t + 16) + r0 * qs, n * qs), xs, cols)
        if __mem_load(t) == 1 {
            mut r = kmatvec_q8(u, view([i8], __mem_load(t + 72) + r0 * qs, n * qs), xs, cols)
        }
    } else {
        let xf: [f32] = view([f32], __mem_load(t + 24), cols)
        mut r = kmatvec_bf16(o, view([bf16], __mem_load(t + 16) + r0 * cols * 2, n * cols), xf)
        if __mem_load(t) == 1 {
            mut r = kmatvec_bf16(u, view([bf16], __mem_load(t + 72) + r0 * cols * 2, n * cols), xf)
        }
    }
    mut r = 0
}

// One worker on job generation gen: pieces until none is left.
fn job_part(job: i64, gen: i64) (r: i64) {
    let p: i64 = job_take(job, gen)
    while p >= 0 {
        let n: i64 = p % 16777216
        mut r = job_rows(job, p / 16777216, n)
        mut r = __atomic_add(job + 32, n)
        mut p = job_take(job, gen)
    }
    mut r = 0
}

// === The team of workers ===
//
// g_workers - 1 threads that wait for jobs: g_team +0 the generation of
// the last job given to the team, +8 the number of workers asleep.  A
// worker looks at the generation g_team_spin times (about a millisecond)
// before it sleeps on it; the thread that gives a job wakes the sleepers,
// if there are any.  So between the matrices of a forward pass the
// workers are awake, and between the messages of a chat they sleep.
// (__par_for starts and ends every part on a thread from its list of
// idle threads, which cost about 70 to 100 microseconds per matrix here,
// a fourth of the time of a token.)

let g_team: i64 = 0
let g_team_n: i64 = 0
let g_team_spin: i64 = 200000

fn team_worker(k: i64) (r: i64) {
    let seen: i64 = 0
    let n: i64 = 0
    let g: i64 = 0
    while k > 0 {
        mut n = 0
        mut g = __atomic_load(g_team)
        while g == seen {
            mut n = n + 1
            if n > g_team_spin {
                // count this worker as asleep, then sleep while the
                // generation is still the one seen (job_run looks at the
                // count after it has stored the generation)
                mut r = __atomic_add(g_team + 8, 1)
                mut r = __thread_wait(g_team, seen)
                mut r = __atomic_add(g_team + 8, 0 - 1)
                mut n = 0
            }
            mut g = __atomic_load(g_team)
        }
        mut seen = g
        mut r = job_part(g_job, g)
    }
}

fn team_start() (r: i64) {
    mut g_team = __malloc(64)
    mut g_team_n = 0
    let k: i64 = 1
    while k < g_workers {
        if __thread_spawn(team_worker, k) == 1 {
            mut g_team_n = g_team_n + 1
        }
        mut k = k + 1
    }
    mut r = 0
}

// Run the job: on this thread alone when it is small.
fn job_run() (r: i64) {
    let total: i64 = __mem_load(g_job + 8)
    __atomic_store(g_job, g_gen * 16777216)
    if g_team_n == 0 {
        mut r = job_part(g_job, g_gen)
    } else {
        if __mem_load(g_job + 24) < 262144 {
            mut r = job_part(g_job, g_gen)
        } else {
            __atomic_store(g_team, g_gen)
            if __atomic_load(g_team + 8) > 0 {
                mut r = __thread_wake(g_team, 1024)
            }
            mut r = job_part(g_job, g_gen)
            while __atomic_load(g_job + 32) < total {
                mut r = r + 1
            }
        }
    }
    mut r = 0
}

// === 8-bit weights ===
//
// At the start every matrix that multiplies a vector gets a q8 copy, made
// by the whole team (one job per matrix), and the layers point to the
// copies.  The embeddings stay bf16 in the file for their rows; the
// output layer, the same matrix as embed_tokens, gets a copy of its own
// (g_embed_out).

let g_embed_out: i64 = 0  // the output layer: g_embed or its q8 copy
let g_q8_bytes: i64 = 0

// The q8 copy of the bf16 matrix at w of rows of cols.
fn to_q8(w: i64, rows: i64, cols: i64) (r: i64) {
    let bytes: i64 = rows * q8_size(cols)
    let q: i64 = __malloc(bytes + 64)
    if q <= 0 {
        mut r = fail("no memory for the 8-bit weights (--bf16 needs none)")
    }
    mut g_q8_bytes = g_q8_bytes + bytes
    mut r = job_clear()
    mut r = job_add(2, q, w, 0, rows, cols, 0, 0, 0, 1, 0, 0)
    mut r = job_run()
    mut r = q
}

// Field f of layer li becomes the q8 copy of its matrix of rows of cols.
fn layer_q8(li: i64, f: i64, rows: i64, cols: i64) (r: i64) {
    mut r = lset(li, f, to_q8(lw(li, f), rows, cols))
}

fn weights_q8() (r: i64) {
    let li: i64 = 0
    while li < g_nl {
        let hd: i64 = lw(li, 17)
        let inter: i64 = lw(li, 18)
        mut r = layer_q8(li, 0, g_nh * hd, g_h)
        if lw(li, 20) == 0 {
            mut r = layer_q8(li, 1, g_nkv * hd, g_h)
            mut r = layer_q8(li, 2, g_nkv * hd, g_h)
        }
        mut r = layer_q8(li, 3, g_h, g_nh * hd)
        mut r = layer_q8(li, 4, inter, g_h)
        mut r = layer_q8(li, 5, inter, g_h)
        mut r = layer_q8(li, 6, g_h, inter)
        mut r = layer_q8(li, 7, g_pd, g_h)
        mut r = layer_q8(li, 8, g_h, g_pd)
        mut li = li + 1
    }
    mut g_ple_proj = to_q8(g_ple_proj, g_nl * g_pd, g_h)
    mut g_embed_out = to_q8(g_embed, g_vocab, g_h)
    mut r = 0
}

// === The steps of a forward pass ===
//
// Blocks of tokens.  The prompt runs up to g_bmax tokens at a time
// (--batch): every matrix multiplies the vectors of all the tokens of
// the block in one job, so its weights come from memory once for the
// block instead of once per token.  The norms and rotations of the heads
// and the attention are jobs too, with a row for each head of each token
// (all the keys and values of the block go into the cache before any
// attention starts); the rest runs token by token.  Every step of a token
// is the one it would have alone: the same kernels on the same numbers,
// and a token's attention reads the cache only up to its own position.
// So a block gives the bits of its tokens one at a time; a token that is
// generated is a block of one.
//
// The buffers hold one vector per token of a block: token b's at b times
// the stride of the buffer (g_h for g_x, g_xn and g_o; g_qn for g_q and
// g_att; g_kvn for g_k and g_v; g_max_inter for g_gate, g_up and g_mid;
// g_pd for g_pg; g_nl * g_pd for the per-layer inputs; g_max_hd for the
// rotations; g_vocab for the logits, of which there are g_bmax vectors
// with --trace and one otherwise).

let g_bn: i64 = 0       // the tokens of this block
let g_bpos: i64 = 0     // the position of its first token
let g_mnt: i64 = 1      // the vectors of the next mv or mv_gelu
let g_lrows: i64 = 1    // the vectors of logits room has been made for
let g_qn: i64 = 0
let g_kvn: i64 = 0

let g_x: [f32]          // the hidden states
let g_xn: [f32]         // normed copies
let g_q: [f32]
let g_k: [f32]
let g_v: [f32]
let g_att: [f32]        // the attention of every head
let g_o: [f32]          // the output of a part of a layer
let g_gate: [f32]
let g_up: [f32]
let g_mid: [f32]        // gelu(gate) * up
let g_pg: [f32]         // the per-layer gates
let g_ple_tok: [f32]
let g_ple_ctx: [f32]
let g_ple_in: [f32]     // the per-layer inputs of all layers
let g_att_sc: [f32]     // g_max_pos for each head of each token
let g_att_tmp: [f32]
let g_att_units: i64 = 0
let g_head_tmp: [f32]   // 4 * g_max_hd for each head of each token
let g_head_units: i64 = 0

// the rotations of the positions of the block: local layers (g_half_l
// pairs, the second element of a pair g_fh_l further) and global layers
let g_cos_l: [f32]
let g_sin_l: [f32]
let g_cos_g: [f32]
let g_sin_g: [f32]
let g_half_l: i64 = 0
let g_fh_l: i64 = 0
let g_half_g: i64 = 0
let g_fh_g: i64 = 0
let g_ln_theta_l: f64 = 9.210340371976184   // ln 10000
let g_ln_theta_g: f64 = 13.815510557964274  // ln 1000000

// lrows: the vectors of logits a block computes at most.
fn alloc_buffers(lrows: i64) (r: i64) {
    let nb: i64 = g_bmax
    mut g_qn = g_nh * g_max_hd
    mut g_kvn = g_nkv * g_max_hd
    mut g_x = f32s(nb * g_h)
    mut g_xn = f32s(nb * g_h)
    mut g_q = f32s(nb * g_qn)
    mut g_k = f32s(nb * g_kvn)
    mut g_v = f32s(nb * g_kvn)
    mut g_att = f32s(nb * g_qn)
    mut g_o = f32s(nb * g_h)
    mut g_gate = f32s(nb * g_max_inter)
    mut g_up = f32s(nb * g_max_inter)
    mut g_mid = f32s(nb * g_max_inter)
    mut g_pg = f32s(nb * g_pd)
    mut g_ple_tok = f32s(nb * g_nl * g_pd)
    mut g_ple_ctx = f32s(nb * g_nl * g_pd)
    mut g_ple_in = f32s(nb * g_nl * g_pd)
    mut g_att_units = nb * g_nh
    mut g_att_sc = f32s(g_att_units * g_max_pos)
    mut g_att_tmp = f32s(g_att_units * g_max_pos)
    mut g_head_units = nb * (g_nh + g_nkv)
    mut g_head_tmp = f32s(g_head_units * 4 * g_max_hd)
    mut g_cos_l = f32s(nb * g_max_hd)
    mut g_sin_l = f32s(nb * g_max_hd)
    mut g_cos_g = f32s(nb * g_max_hd)
    mut g_sin_g = f32s(nb * g_max_hd)
    mut g_lrows = lrows
    mut g_logits = f32s(lrows * g_vocab)
    mut g_bout = make([i64], nb)
    mut g_btop = make([i64], nb)
    mut g_one = make([i64], 1)
    mut g_job = __malloc(1024)
    // room for the q8 copies of the vectors of 4 tasks: the longest
    // vector a matrix multiplies is the hidden state, the heads, an MLP's
    // middle or a per-layer input
    let longest: i64 = g_h
    if g_qn > longest {
        mut longest = g_qn
    }
    if g_max_inter > longest {
        mut longest = g_max_inter
    }
    if g_pd > longest {
        mut longest = g_pd
    }
    mut g_xq_size = (q8_size(longest) + 63) / 64 * 64
    mut g_xq = __malloc(4 * nb * g_xq_size + 64)
    mut g_embed_out = g_embed
    mut r = 0
}

// dst = x / sqrt(mean of x * x + eps) * w, w the address of x.len f32
// weights; no w when it is 0.
fn rmsnorm(dst: [f32], x: [f32], w: i64) (r: i64) {
    let nf: f64 = x.len
    let s: f64 = 1.0 / __fsqrt(v_sumsq(x) / nf + g_eps)
    mut r = v_scale(dst, x, s)
    if w != 0 {
        mut r = v_mul(dst, dst, view([f32], w, x.len))
    }
}

// rmsnorm of the hidden state of every token of the block into g_xn.
fn norm_block(w: i64) (r: i64) {
    let b: i64 = 0
    while b < g_bn {
        mut r = rmsnorm(tv(g_xn, b, g_h, g_h), tv(g_x, b, g_h, g_h), w)
        mut b = b + 1
    }
}

// For every token of the block: o = rmsnorm(o, w), x = x + o.
fn add_block(w: i64) (r: i64) {
    let b: i64 = 0
    while b < g_bn {
        let o: [f32] = tv(g_o, b, g_h, g_h)
        mut r = rmsnorm(o, o, w)
        mut r = v_add(tv(g_x, b, g_h, g_h), tv(g_x, b, g_h, g_h), o)
        mut b = b + 1
    }
}

// The cos and sin of the rotations at position pos: pair i of a head of
// hd turns by pos * theta^(-i / (hd / 2)), for the first half pairs.
fn rope_table(cs: [f32], sn: [f32], half: i64, fh: i64, ln_theta: f64, pos: i64) (r: i64) {
    let i: i64 = 0
    let fhf: f64 = fh
    let posf: f64 = pos
    while i < half {
        let fi: f64 = i
        let freq: f64 = exp64(0.0 - fi / fhf * ln_theta)
        mut r = sincos(posf * freq)
        mut cs[i] = g_cos
        mut sn[i] = g_sin
        mut i = i + 1
    }
    mut r = 0
}

// The rotations of the positions of the tokens of the block.
fn rope_tables() (r: i64) {
    let b: i64 = 0
    while b < g_bn {
        let m: i64 = g_max_hd
        mut r = rope_table(tv(g_cos_l, b, m, m), tv(g_sin_l, b, m, m), g_half_l, g_fh_l, g_ln_theta_l, g_bpos + b)
        mut r = rope_table(tv(g_cos_g, b, m, m), tv(g_sin_g, b, m, m), g_half_g, g_fh_g, g_ln_theta_g, g_bpos + b)
        mut b = b + 1
    }
}

// Rotate one head x: (x1, x2) = (x1 c - x2 s, x1 s + x2 c), x1 the first
// half elements, x2 those fh further; tmp is scratch of 4 * g_max_hd.
fn rope(x: [f32], half: i64, fh: i64, cs: [f32], sn: [f32], tmp: [f32]) (r: i64) {
    let x1 = x[..half]
    let x2 = x[fh..fh + half]
    let c = cs[..half]
    let s = sn[..half]
    let m: i64 = g_max_hd
    let t1 = tmp[..half]
    let t2 = tmp[m..m + half]
    let t3 = tmp[2 * m..2 * m + half]
    let t4 = tmp[3 * m..3 * m + half]
    mut r = v_mul(t1, x1, c)
    mut r = v_mul(t2, x2, s)
    mut r = v_mul(t3, x1, s)
    mut r = v_mul(t4, x2, c)
    mut r = v_sub(x1, t1, t2)
    mut r = v_add(x2, t3, t4)
}

// Rotate head x of token b of the block (tmp: scratch for rope).
fn rope_head(x: [f32], full: i64, b: i64, tmp: [f32]) (r: i64) {
    let m: i64 = g_max_hd
    if full == 1 {
        mut r = rope(x, g_half_g, g_fh_g, tv(g_cos_g, b, m, m), tv(g_sin_g, b, m, m), tmp)
    } else {
        mut r = rope(x, g_half_l, g_fh_l, tv(g_cos_l, b, m, m), tv(g_sin_l, b, m, m), tmp)
    }
}

// s = softmax(s), with t (of s.len floats) as scratch
fn softmax(s: [f32], t: [f32]) (r: i64) {
    mut r = v_fill(t, v_max(s))
    mut r = v_sub(s, s, t)
    mut r = v_exp(s, s)
    mut r = v_scale(s, s, 1.0 / v_sum(s))
}

// The attention of layer li for the tokens of the block.
fn attention(li: i64) (r: i64) {
    let hd: i64 = lw(li, 17)
    let kvn: i64 = g_nkv * hd
    let qn: i64 = g_nh * hd
    mut r = norm_block(lw(li, 9))
    mut r = job_clear()
    mut r = mv(g_q, g_qn, qn, lw(li, 0), g_xn, g_h, g_h)
    if lw(li, 20) == 0 {
        mut r = mv(g_k, g_kvn, kvn, lw(li, 1), g_xn, g_h, g_h)
        mut r = mv(g_v, g_kvn, kvn, lw(li, 2), g_xn, g_h, g_h)
    }
    mut r = job_run()
    // the norms and rotations of the heads; the keys and values into the
    // caches
    mut r = job_clear()
    mut r = job_add_heads(li)
    mut r = job_run()
    // every token reads the cache up to its own position: a head of a
    // token on each worker
    mut r = job_clear()
    mut r = job_add_att(li)
    mut r = job_run()
    mut r = job_clear()
    mut r = mv(g_o, g_h, g_h, lw(li, 3), g_att, g_qn, qn)
    mut r = job_run()
    mut r = add_block(lw(li, 10))
}

fn mlp(li: i64) (r: i64) {
    let inter: i64 = lw(li, 18)
    let m: i64 = g_max_inter
    mut r = norm_block(lw(li, 11))
    mut r = job_clear()
    mut r = mv_gelu(g_gate, lw(li, 4), g_up, lw(li, 5), g_mid, m, inter, g_xn, g_h, g_h)
    mut r = job_run()
    mut r = job_clear()
    mut r = mv(g_o, g_h, g_h, lw(li, 6), g_mid, m, inter)
    mut r = job_run()
    mut r = add_block(lw(li, 12))
}

// The layer scalar of layer li (an f32 in word 16 of the layer).
fn layer_scalar(li: i64) (r: f64) {
    mut r = view([f32], g_layers + li * 256 + 16 * 8, 1)[0]
}

fn per_layer(li: i64) (r: i64) {
    let n: i64 = g_nl * g_pd
    let b: i64 = 0
    mut r = job_clear()
    mut r = mv(g_pg, g_pd, g_pd, lw(li, 7), g_x, g_h, g_h)
    mut r = job_run()
    while b < g_bn {
        let pg: [f32] = tv(g_pg, b, g_pd, g_pd)
        mut r = v_gelu(pg, pg)
        mut r = v_mul(pg, pg, g_ple_in[b * n + li * g_pd..b * n + (li + 1) * g_pd])
        mut b = b + 1
    }
    mut r = job_clear()
    mut r = mv(g_o, g_h, g_h, lw(li, 8), g_pg, g_pd, g_pd)
    mut r = job_run()
    mut r = add_block(lw(li, 13))
    mut b = 0
    while b < g_bn {
        let x: [f32] = tv(g_x, b, g_h, g_h)
        mut r = v_scale(x, x, layer_scalar(li))
        mut b = b + 1
    }
}

// The per-layer inputs of all layers for the tokens toks of the block
// (g_x holds their embeddings).
fn per_layer_inputs(toks: [i64]) (r: i64) {
    let n: i64 = g_nl * g_pd
    let b: i64 = 0
    while b < g_bn {
        let pt: [f32] = tv(g_ple_tok, b, n, n)
        mut r = v_from_bf16(pt, view([bf16], g_ple_embed + toks[b] * n * 2, n))
        mut r = v_scale(pt, pt, g_ple_embed_scale)
        mut b = b + 1
    }
    mut r = job_clear()
    mut r = mv(g_ple_ctx, n, n, g_ple_proj, g_x, g_h, g_h)
    mut r = job_run()
    mut b = 0
    while b < g_bn {
        let ctx: [f32] = tv(g_ple_ctx, b, n, n)
        mut r = v_scale(ctx, ctx, g_ple_proj_scale)
        let l: i64 = 0
        while l < g_nl {
            let c = ctx[l * g_pd..(l + 1) * g_pd]
            mut r = rmsnorm(c, c, g_ple_norm)
            mut l = l + 1
        }
        let pin: [f32] = tv(g_ple_in, b, n, n)
        mut r = v_add(pin, ctx, tv(g_ple_tok, b, n, n))
        mut r = v_scale(pin, pin, g_ple_in_scale)
        mut b = b + 1
    }
}

let g_top: f64 = 0.0

// The backend's forward pass (examples/llm/backend.al): the tokens toks
// at the positions pos .. pos + toks.len - 1.  g_bout[b] is the token
// after token b and g_btop[b] its logit times 10^6, for b from lf (the
// logits of the tokens before lf are not computed).  Returns the token
// after the last one.
fn be_forward(toks: [i64], pos: i64, lf: i64) (r: i64) {
    mut g_bn = toks.len
    mut g_bpos = pos
    if g_bn < 1 || g_bn > g_bmax || lf < 0 || lf >= g_bn || g_bn - lf > g_lrows {
        mut r = fail("a block of tokens does not fit")
    }
    mut g_mnt = g_bn
    let b: i64 = 0
    while b < g_bn {
        let x: [f32] = tv(g_x, b, g_h, g_h)
        mut r = v_from_bf16(x, view([bf16], g_embed + toks[b] * g_h * 2, g_h))
        mut r = v_scale(x, x, g_embed_scale)
        mut b = b + 1
    }
    mut r = per_layer_inputs(toks)
    mut r = rope_tables()
    let li: i64 = 0
    while li < g_nl {
        mut r = attention(li)
        mut r = mlp(li)
        mut r = per_layer(li)
        mut li = li + 1
    }
    mut r = norm_block(g_final_norm)
    mut g_mnt = g_bn - lf
    mut r = job_clear()
    mut r = mv(g_logits, g_vocab, g_vocab, g_embed_out, g_xn[lf * g_h..], g_h, g_h)
    mut r = job_run()
    mut b = lf
    while b < g_bn {
        let lg: [f32] = tv(g_logits, b - lf, g_vocab, g_vocab)
        mut r = v_scale(lg, lg, 1.0 / g_softcap)
        mut r = v_tanh(lg, lg)
        mut r = v_scale(lg, lg, g_softcap)
        mut g_top = v_max(lg)
        mut g_btop[b] = __f2i(g_top * 1000000.0)
        mut g_bout[b] = v_argmax(lg)
        mut b = b + 1
    }
    mut r = g_bout[g_bn - 1]
}

// The backend's start (examples/llm/backend.al): map MODEL, read its
// header, make the buffers (lrows vectors of logits), start the workers
// and the 8-bit copies, and say so; returns MODEL.
fn be_start(model: i64, lrows: i64, t0: i64) (r: i64) {
    let workers: i64 = g_workers_opt
    if workers > 0 {
        mut r = __par_set_workers(workers)
    }
    mut g_workers = __par_workers()
    if workers == 0 {
        // two processors stay for the rest of the system: a worker that
        // the system stops while it holds rows holds up the whole matrix
        if g_workers >= 8 {
            mut g_workers = g_workers - 2
        }
    }

    // map the file and read its header
    mut r = st_open(model)
    mut r = setup_model()
    let hf: f64 = g_h
    mut g_embed_scale = __fsqrt(hf)
    mut g_ple_proj_scale = 1.0 / __fsqrt(hf)
    // local layers turn every pair of a head, global layers a quarter of
    // the head (the first half / 4 pairs) at the frequencies of the whole
    mut g_half_l = g_hd_local / 2
    mut g_fh_l = g_hd_local / 2
    mut g_fh_g = g_max_hd / 2
    mut g_half_g = (g_max_hd / 4) / 2
    mut r = alloc_buffers(lrows)
    mut r = team_start()
    let tq: i64 = __clock_ns()
    if g_q8 == 1 {
        mut r = weights_q8()
    }
    let t1: i64 = __clock_ns()

    mut r = put_str(2, be_name())
    mut r = put_str(2, ": ")
    mut r = put_num(2, g_nl)
    mut r = put_str(2, " layers, hidden ")
    mut r = put_num(2, g_h)
    mut r = put_str(2, ", heads ")
    mut r = put_num(2, g_nh)
    mut r = put_str(2, "/")
    mut r = put_num(2, g_nkv)
    mut r = put_str(2, ", vocabulary ")
    mut r = put_num(2, g_vocab)
    mut r = put_str(2, ", ")
    mut r = put_num(2, g_nshared)
    mut r = put_str(2, " shared layers, ")
    mut r = put_num(2, g_workers)
    mut r = put_str(2, " workers; ready in ")
    let ms: f64 = (t1 - t0) / 1000000.0
    mut r = put_fixed1(2, ms)
    mut r = put_str(2, " ms")
    if g_q8 == 1 {
        mut r = put_str(2, " (8-bit weights: ")
        mut r = put_num(2, g_q8_bytes / 1048576)
        mut r = put_str(2, " MiB in ")
        let qms: f64 = (t1 - tq) / 1000000.0
        mut r = put_fixed1(2, qms)
        mut r = put_str(2, " ms)")
    } else {
        mut r = put_str(2, " (bf16 weights)")
    }
    mut r = put_char(2, 10)
    mut r = model
}

fn be_name() (r: string) {
    mut r = "gemma4_fast"
}

// The backend's options (examples/llm/backend.al).
fn be_option(a: i64, v: i64) (r: i64) {
    mut r = 0
    if arg_is(a, "--bf16") == 1 {
        mut g_q8 = 0
        mut r = 1
    }
    if arg_is(a, "--alang-kernels") == 1 {
        mut g_alang_k = 1
        mut r = 1
    }
    if arg_is(a, "--workers") == 1 {
        mut g_workers_opt = arg_num(v)
        mut r = 2
    }
    if arg_is(a, "--block-kib") == 1 {
        mut g_block_bytes = arg_num(v) * 1024
        mut r = 2
    }
    if arg_is(a, "--shared") == 1 {
        mut g_nshared = arg_num(v)
        mut r = 2
    }
}

fn be_usage() (r: string) {
    mut r = " [--workers W] [--bf16] [--alang-kernels] [--block-kib K] [--shared S]"
}
