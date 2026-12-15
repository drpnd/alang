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
// keys and values, per-layer inputs and layer scalars.  The prompt is
// "The capital of France is" ([2, 818, 5279, 529, 7001, 563]) unless
// --prompt gives other token numbers.  The last line of the output is
// the N tokens that follow the prompt (3 by default), like the first
// engine prints them; the speeds go to the standard error.
//
//   --tokens N    print N tokens (the first comes from the prompt)
//   --bf16        compute with the bf16 weights of the file (no 8-bit
//                 copies: slower, less memory, the numbers of the model)
//   --alang-kernels  every matrix times a vector by the kernel functions
//                 of examples/kernels.al (kmatvec_q8, kmatvec_bf16), which
//                 are written in alang, in place of the assembler's
//                 kernels: the same bits, so the same tokens
//   --batch B     the prompt in blocks of up to B tokens (default 32;
//                 1: one token at a time; the same bits either way)
//   --workers W   use W threads (default: one per processor, less two
//                 when there are 8 or more)
//   --block-kib K a worker takes K KiB of weights at a time (default:
//                 1/8 of its share of a matrix, 128 to 1024 KiB)
//   --max-pos P   room for P positions in the cache of keys and values
//                 (default 1024, with --chat 4096)
//   --shared S    the last S layers take their keys and values from an
//                 earlier layer (default 18 when the hidden size is 2560,
//                 E4B, and 20 otherwise, E2B)
//   --trace       print one line per forward pass: the position, the
//                 token in, the token out and the largest logit times 10^6
//                 (with --chat: "in T" on the standard error)
//   --chat        a conversation in Gemma 4's turn format: one message per
//                 line of the standard input, the answer as it comes (see
//                 "Chat" below; --system TEXT adds a system turn, --reply N
//                 ends an answer after N tokens, default 2048)
//   --serve       an HTTP server with OpenAI's chat completions
//                 (POST /v1/chat/completions, GET /v1/models, see
//                 serve.al): --host H (default 127.0.0.1; IPv4 or IPv6,
//                 [::1]:8081 with a port of its own; repeat it or write a
//                 list, 127.0.0.1,::1) and --port P (8080) where it
//                 listens, --allow NETS and --deny NETS the clients that
//                 may come in (10.0.0.0/8, ::1, all; the first that holds
//                 the client's address decides), --api-key KEY the bearer
//                 token that requests must have, --model-name NAME the model's
//                 id (default: from the path, google/gemma-4-E4B-it in
//                 the cache of Hugging Face); --system TEXT when a request
//                 has no system message, --reply N max_tokens when it gives
//                 none, --max-pos P (default 4096) the room of the cache
//   --tokenizer F the tokenizer.json (default: the one next to MODEL)
//   --encode F    the ids of the texts of file F (separated by zero bytes),
//                 one line each; --decode writes the text of the ids on
//                 each line of the standard input (for the tests)
//
// Built by the self-hosting compiler and the DFVM assembler
// (examples/gemma4_cpu/fast/build.sh, from the top of the repository: the import
// below names a path from there).
//
// gemma4_mlx (examples/gemma4_mlx) is this program with the forward pass
// on Apple's GPU: its build.sh compiles this file with gpu_mlx.al in place
// of gpu_none.al (the last import), which hands forward() to the MLX
// bridge.  The options, the chat, the server and the output are the same.

import "examples/kernels.al"

// === Printing ===

let g_out: i64 = 0      // a buffer for one line of output

fn str_len(s: i64) (r: i64) {
    mut r = 0
    while __byte_load(s, r) != 0 {
        mut r = r + 1
    }
}

fn put_str(fd: i64, s: i64) (r: i64) {
    mut r = __os_write(fd, s, str_len(s))
}

// The digits of n.
fn put_num(fd: i64, n: i64) (r: i64) {
    let i: i64 = 30
    let neg: i64 = 0
    if n < 0 {
        mut neg = 1
        mut n = 0 - n
    }
    if n == 0 {
        __byte_store(g_out, i, 48)
        mut i = i - 1
    }
    while n > 0 {
        __byte_store(g_out, i, 48 + n % 10)
        mut n = n / 10
        mut i = i - 1
    }
    if neg == 1 {
        __byte_store(g_out, i, 45)
        mut i = i - 1
    }
    mut r = __os_write(fd, g_out + i + 1, 30 - i)
}

// x with one digit after the point (x >= 0).
fn put_fixed1(fd: i64, x: f64) (r: i64) {
    let t: i64 = __f2i(x * 10.0 + 0.5)
    mut r = put_num(fd, t / 10)
    mut r = put_str(fd, ".")
    mut r = put_num(fd, t % 10)
}

fn put_char(fd: i64, c: i64) (r: i64) {
    __byte_store(g_out, 40, c)
    mut r = __os_write(fd, g_out + 40, 1)
}

fn fail(msg: i64) (r: i64) {
    mut r = put_str(2, prog_name())
    mut r = put_str(2, ": ")
    mut r = put_str(2, msg)
    mut r = put_char(2, 10)
    __os_exit(1)
}

// msg and a newline on the standard error, then the end of the program.
fn fail_bare(msg: i64) (r: i64) {
    mut r = put_str(2, msg)
    mut r = put_char(2, 10)
    __os_exit(1)
}

// === Numbers in f64 for the tables of the rotations ===

let g_pi_half: f64 = 1.5707963267948966
let g_two_over_pi: f64 = 0.6366197723675814
let g_ln2: f64 = 0.6931471805599453
let g_sin: f64 = 0.0
let g_cos: f64 = 0.0

// e to the power x, for |x| below 700.
fn exp64(x: f64) (r: f64) {
    let k: i64 = 0
    if x >= 0.0 {
        mut k = __f2i(x / g_ln2 + 0.5)
    } else {
        mut k = __f2i(x / g_ln2 - 0.5)
    }
    let kf: f64 = k
    let t: f64 = x - kf * g_ln2
    // 1 + t (1 + t/2 (1 + t/3 (...))), 24 terms: |t| <= 0.35
    let p: f64 = 1.0
    let n: i64 = 24
    while n > 0 {
        let nf: f64 = n
        mut p = 1.0 + t * p / nf
        mut n = n - 1
    }
    while k > 0 {
        mut p = p * 2.0
        mut k = k - 1
    }
    while k < 0 {
        mut p = p * 0.5
        mut k = k + 1
    }
    mut r = p
}

// g_sin and g_cos of a >= 0.
fn sincos(a: f64) (r: i64) {
    let q: i64 = __f2i(a * g_two_over_pi + 0.5)
    let qf: f64 = q
    let t: f64 = a - qf * g_pi_half
    let t2: f64 = t * t
    let s: f64 = 1.0
    let c: f64 = 1.0
    let k: i64 = 9
    while k > 0 {
        let d1: f64 = (2 * k) * (2 * k + 1)
        let d2: f64 = (2 * k - 1) * (2 * k)
        mut s = 1.0 - t2 / d1 * s
        mut c = 1.0 - t2 / d2 * c
        mut k = k - 1
    }
    mut s = t * s
    let m: i64 = q % 4
    if m == 0 {
        mut g_sin = s
        mut g_cos = c
    }
    if m == 1 {
        mut g_sin = c
        mut g_cos = 0.0 - s
    }
    if m == 2 {
        mut g_sin = 0.0 - s
        mut g_cos = 0.0 - c
    }
    if m == 3 {
        mut g_sin = 0.0 - c
        mut g_cos = s
    }
    mut r = 0
}

// === The safetensors file ===
//
// The file is 8 bytes (the size of the header), the header (JSON: for
// every tensor its type, shape and the place of its bytes behind the
// header), then the bytes of the tensors.  g_hdr is the header.  The
// table g_tab has 8 words for every tensor: +0 where its name starts in
// g_hdr, +1 the length of the name, +2 the address of its first byte, +3
// its size in bytes, +4 the type (1 BF16, 2 F32, 3 F16, 0 another), +5
// the number of dimensions, +6 and +7 the first two dimensions (1 when it
// has fewer).

let g_hdr: [u8]
let g_tab: [i64]
let g_ntab: i64 = 0
let g_data: i64 = 0
let g_nm: [u8]          // a tensor name being built, a zero byte behind it
let g_nm_len: i64 = 0

fn is_digit(c: i64) (r: i64) {
    mut r = 0
    if c >= 48 {
        if c <= 57 {
            mut r = 1
        }
    }
}

// The text s (ending with a zero byte) as a slice of its bytes.
fn cs(s: i64) (r: [u8]) {
    mut r = view([u8], s, str_len(s))
}

// 1 when a and b hold the same bytes.
fn same(a: [u8], b: [u8]) (r: i64) {
    mut r = 0
    if a.len == b.len {
        mut r = 1
        let i: i64 = 0
        while i < a.len {
            if a[i] != b[i] {
                mut r = 0
                mut i = a.len
            }
            mut i = i + 1
        }
    }
}

// The first place at or after p in s where the text pat (ending with a
// zero byte) starts, or -1.
fn find_text(s: [u8], p: i64, pat: i64) (r: i64) {
    let t: [u8] = cs(pat)
    mut r = 0 - 1
    while p + t.len <= s.len {
        if s[p] == t[0] {
            if same(s[p..p + t.len], t) == 1 {
                mut r = p
                mut p = s.len
            }
        }
        mut p = p + 1
    }
}

// The first place at or after p in s that holds the byte c, or -1.
fn find_byte(s: [u8], p: i64, c: i64) (r: i64) {
    mut r = 0 - 1
    while p < s.len {
        if s[p] == c {
            mut r = p
            mut p = s.len
        }
        mut p = p + 1
    }
}

// 1 when the text at p in s is word and a quote follows.
fn quoted_is(s: [u8], p: i64, word: i64) (r: i64) {
    let t: [u8] = cs(word)
    mut r = 0
    if p >= 0 {
        if p + t.len < s.len {
            if same(s[p..p + t.len], t) == 1 {
                if s[p + t.len] == 34 {
                    mut r = 1
                }
            }
        }
    }
}

let g_num_end: i64 = 0

// The whole number that starts at the first digit at or after p in s;
// g_num_end is the place behind it (0 at s.len when there is none).
fn read_num(s: [u8], p: i64) (r: i64) {
    let go: i64 = 1
    while go == 1 {
        mut go = 0
        if p < s.len {
            if is_digit(s[p]) == 0 {
                mut p = p + 1
                mut go = 1
            }
        }
    }
    mut r = 0
    mut go = 1
    while go == 1 {
        mut go = 0
        if p < s.len {
            if is_digit(s[p]) == 1 {
                mut r = r * 10 + s[p] - 48
                mut p = p + 1
                mut go = 1
            }
        }
    }
    mut g_num_end = p
}

// The place of the "}" that closes the object whose "{" is at p, or
// s.len.
fn object_end(s: [u8], p: i64) (r: i64) {
    let depth: i64 = 0
    let instr: i64 = 0
    mut r = s.len
    while p < s.len {
        let c: i64 = s[p]
        if instr == 1 {
            if c == 92 {
                mut p = p + 1
            } else {
                if c == 34 {
                    mut instr = 0
                }
            }
        } else {
            if c == 34 {
                mut instr = 1
            }
            if c == 123 {
                mut depth = depth + 1
            }
            if c == 125 {
                mut depth = depth - 1
                if depth == 0 {
                    mut r = p
                    mut p = s.len
                }
            }
        }
        mut p = p + 1
    }
}

// One entry of the header: the name starts at np in g_hdr (nl bytes), its
// value object is vs .. ve.
fn add_tensor(np: i64, nl: i64, vs: i64, ve: i64) (r: i64) {
    let v: [u8] = g_hdr[..ve]
    let off: i64 = find_text(v, vs, "data_offsets")
    mut r = 0
    if off >= 0 {
        let t: i64 = g_ntab * 8
        let s: i64 = read_num(v, off + 12)
        let e: i64 = read_num(v, g_num_end)
        mut g_tab[t] = np
        mut g_tab[t + 1] = nl
        mut g_tab[t + 2] = g_data + s
        mut g_tab[t + 3] = e - s
        let ty: i64 = 0
        // "dtype":"BF16": the value starts at the third quote
        let dt: i64 = find_text(v, vs, "dtype")
        if dt >= 0 {
            let q: i64 = find_byte(v, dt + 6, 34) + 1
            if quoted_is(v, q, "BF16") == 1 {
                mut ty = 1
            }
            if quoted_is(v, q, "F32") == 1 {
                mut ty = 2
            }
            if quoted_is(v, q, "F16") == 1 {
                mut ty = 3
            }
        }
        mut g_tab[t + 4] = ty
        let nd: i64 = 0
        mut g_tab[t + 6] = 1
        mut g_tab[t + 7] = 1
        let sh: i64 = find_text(v, vs, "shape")
        if sh >= 0 {
            let p: i64 = find_text(v, sh, "[")
            let q2: i64 = find_text(v, sh, "]")
            if p >= 0 && q2 >= 0 {
                let dims: [u8] = v[..q2]
                mut p = p + 1
                while p < q2 {
                    if is_digit(dims[p]) == 1 {
                        let d: i64 = read_num(dims, p)
                        if nd < 2 {
                            mut g_tab[t + 6 + nd] = d
                        }
                        mut nd = nd + 1
                        mut p = g_num_end
                    } else {
                        mut p = p + 1
                    }
                }
            }
        }
        mut g_tab[t + 5] = nd
        mut g_ntab = g_ntab + 1
    }
}

// Read the header h into the table.
fn parse_header(h: [u8]) (r: i64) {
    mut g_hdr = h
    mut g_tab = make([i64], (h.len / 32 + 64) * 8)
    mut g_ntab = 0
    let p: i64 = find_text(h, 0, "{") + 1
    while p < h.len {
        if h[p] == 34 {
            let ke: i64 = find_byte(h, p + 1, 34)
            let vs: i64 = 0 - 1
            if ke >= 0 {
                mut vs = find_text(h, ke, "{")
            }
            if vs < 0 {
                mut p = h.len
            } else {
                let ve: i64 = object_end(h, vs)
                mut r = add_tensor(p + 1, ke - p - 1, vs, ve)
                mut p = ve + 1
            }
        } else {
            mut p = p + 1
        }
    }
    mut r = g_ntab
}

fn nm_start(s: i64) (r: i64) {
    mut g_nm_len = 0
    mut r = nm_add(s)
}

fn nm_add(s: i64) (r: i64) {
    for c in cs(s) {
        mut g_nm[g_nm_len] = c
        mut g_nm_len = g_nm_len + 1
    }
    mut g_nm[g_nm_len] = 0
    mut r = 0
}

fn nm_num(n: i64) (r: i64) {
    let d: i64 = 1
    while d * 10 <= n {
        mut d = d * 10
    }
    while d > 0 {
        mut g_nm[g_nm_len] = 48 + (n / d) % 10
        mut g_nm_len = g_nm_len + 1
        mut d = d / 10
    }
    mut g_nm[g_nm_len] = 0
    mut r = 0
}

// "model.language_model.layers.I.SUFFIX"
fn nm_layer(i: i64, suffix: i64) (r: i64) {
    mut r = nm_start("model.language_model.layers.")
    mut r = nm_num(i)
    mut r = nm_add(".")
    mut r = nm_add(suffix)
}

// Where the entry of the tensor named in g_nm starts in g_tab, or -1.
fn find_tensor() (r: i64) {
    let i: i64 = 0
    let name: [u8] = g_nm[..g_nm_len]
    mut r = 0 - 1
    while i < g_ntab {
        let t: i64 = i * 8
        if same(g_hdr[g_tab[t]..g_tab[t] + g_tab[t + 1]], name) == 1 {
            mut r = t
            mut i = g_ntab
        }
        mut i = i + 1
    }
}

// The address of the bf16 tensor named in g_nm with d0 rows of d1 (d1 is
// 1 for a vector); the program stops when it is missing or different.
fn need(d0: i64, d1: i64) (r: i64) {
    let t: i64 = find_tensor()
    if t < 0 {
        mut r = put_str(2, g_nm.ptr)
        mut r = fail("is not in the file")
    }
    if g_tab[t + 4] != 1 {
        mut r = put_str(2, g_nm.ptr)
        mut r = fail("is not bf16")
    }
    if g_tab[t + 6] * g_tab[t + 7] != d0 * d1 {
        mut r = put_str(2, g_nm.ptr)
        mut r = put_str(2, ": ")
        mut r = put_num(2, g_tab[t + 6])
        mut r = put_str(2, " x ")
        mut r = put_num(2, g_tab[t + 7])
        mut r = fail(" is not the expected shape")
    }
    if g_tab[t + 3] != d0 * d1 * 2 {
        mut r = put_str(2, g_nm.ptr)
        mut r = fail("has the wrong number of bytes")
    }
    mut r = g_tab[t + 2]
}

// A bf16 vector of n made into a new f32 vector.
fn need_f32(n: i64) (r: i64) {
    let w: i64 = need(n, 1)
    mut r = __malloc(n * 4 + 16)
    let x: i64 = __vec_bf16_to_f32(r, w, n)
}

// === The model ===

let g_h: i64 = 0        // hidden size
let g_nl: i64 = 0       // layers
let g_nh: i64 = 0       // query heads
let g_nkv: i64 = 0      // key and value heads
let g_pd: i64 = 0       // size of a per-layer input
let g_vocab: i64 = 0
let g_nshared: i64 = 0  // the last g_nshared layers share keys and values
let g_window: i64 = 512 // the sliding window of the local layers
let g_max_pos: i64 = 1024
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

fn layer_tensor(i: i64, suffix: i64, d0: i64, d1: i64) (r: i64) {
    mut r = nm_layer(i, suffix)
    mut r = need(d0, d1)
}

fn layer_norm(i: i64, suffix: i64, n: i64) (r: i64) {
    mut r = nm_layer(i, suffix)
    mut r = need_f32(n)
}

// The size of tensor SUFFIX of layer i (dimension k), or 0.
fn layer_dim(i: i64, suffix: i64, k: i64) (r: i64) {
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

// === Vectors as slices ===
//
// The vector kernels of the DFVM assembler take addresses and a length.
// These take slices [f32] and check that the lengths agree: a wrong part
// of a buffer stops the program with the name of the operation instead
// of reading or writing the wrong memory.

fn same_len(a: i64, b: i64, what: i64) (r: i64) {
    if a != b {
        mut r = put_str(2, what)
        mut r = fail(": the vectors differ in length")
    }
    mut r = 0
}

// d = a + b, d = a - b, d = a * b (element by element)
fn v_add(d: [f32], a: [f32], b: [f32]) (r: i64) {
    mut r = same_len(d.len, a.len, "v_add")
    mut r = same_len(d.len, b.len, "v_add")
    mut r = __vec_add_f32(d.ptr, a.ptr, b.ptr, d.len)
}

fn v_sub(d: [f32], a: [f32], b: [f32]) (r: i64) {
    mut r = same_len(d.len, a.len, "v_sub")
    mut r = same_len(d.len, b.len, "v_sub")
    mut r = __vec_sub_f32(d.ptr, a.ptr, b.ptr, d.len)
}

fn v_mul(d: [f32], a: [f32], b: [f32]) (r: i64) {
    mut r = same_len(d.len, a.len, "v_mul")
    mut r = same_len(d.len, b.len, "v_mul")
    mut r = __vec_mul_f32(d.ptr, a.ptr, b.ptr, d.len)
}

// d = a * s
fn v_scale(d: [f32], a: [f32], s: f64) (r: i64) {
    mut r = same_len(d.len, a.len, "v_scale")
    mut r = __vec_scale_f32(d.ptr, a.ptr, s, d.len)
}

// y = y + s * x
fn v_axpy(y: [f32], s: f64, x: [f32]) (r: i64) {
    mut r = same_len(y.len, x.len, "v_axpy")
    mut r = __vec_axpy_f32(y.ptr, s, x.ptr, y.len)
}

fn v_fill(d: [f32], s: f64) (r: i64) {
    mut r = __vec_fill_f32(d.ptr, s, d.len)
}

// d = exp(a), tanh(a), gelu(a) with tanh
fn v_exp(d: [f32], a: [f32]) (r: i64) {
    mut r = same_len(d.len, a.len, "v_exp")
    mut r = __vec_exp_f32(d.ptr, a.ptr, d.len)
}

fn v_tanh(d: [f32], a: [f32]) (r: i64) {
    mut r = same_len(d.len, a.len, "v_tanh")
    mut r = __vec_tanh_f32(d.ptr, a.ptr, d.len)
}

fn v_gelu(d: [f32], a: [f32]) (r: i64) {
    mut r = same_len(d.len, a.len, "v_gelu")
    mut r = __vec_gelu_tanh_f32(d.ptr, a.ptr, d.len)
}

// d = the bf16 values w as f32
fn v_from_bf16(d: [f32], w: [bf16]) (r: i64) {
    mut r = same_len(d.len, w.len, "v_from_bf16")
    mut r = __vec_bf16_to_f32(d.ptr, w.ptr, d.len)
}

fn v_dot(a: [f32], b: [f32]) (r: f64) {
    let c: i64 = same_len(a.len, b.len, "v_dot")
    mut r = __vec_dot_f32(a.ptr, b.ptr, a.len)
}

fn v_sum(a: [f32]) (r: f64) {
    mut r = __vec_sum_f32(a.ptr, a.len)
}

fn v_sumsq(a: [f32]) (r: f64) {
    mut r = __vec_sumsq_f32(a.ptr, a.len)
}

fn v_max(a: [f32]) (r: f64) {
    mut r = __vec_max_f32(a.ptr, a.len)
}

fn v_argmax(a: [f32]) (r: i64) {
    mut r = __vec_argmax_f32(a.ptr, a.len)
}

// n floats of new memory, with 64 bytes behind them as the buffers have
// always had.
fn f32s(n: i64) (r: [f32]) {
    mut r = make([f32], n + 16)[..n]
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

let g_bmax: i64 = 32    // the most tokens of a block (--batch)
let g_bmax_set: i64 = 0 // 1 when --batch gave it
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
let g_logits: [f32]
let g_bout: [i64]       // the next token after each token of the block
let g_btop: [i64]       // and its logit times 10^6 (where computed)
let g_one: [i64]        // a block of one token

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

// Token b's vector of the block buffer s: n floats from b * stride.
fn tv(s: [f32], b: i64, stride: i64, n: i64) (r: [f32]) {
    mut r = s[b * stride .. b * stride + n]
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

// The forward pass of the tokens toks at the positions pos .. pos +
// toks.len - 1: g_bout[b] is the token after token b and g_btop[b] its
// logit times 10^6, for b from lf (the logits of the tokens before lf are
// not computed).  Returns the token after the last one.
fn forward(toks: [i64], pos: i64, lf: i64) (r: i64) {
    if gpu_on() == 1 {
        mut r = gpu_forward(toks, pos, lf)
    } else {
        mut r = forward_cpu(toks, pos, lf)
    }
}

fn forward_cpu(toks: [i64], pos: i64, lf: i64) (r: i64) {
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

// === Tokenizer ===
//
// Gemma's tokenizer.json (Hugging Face tokenizers): BPE with byte
// fallback.  The normalizer writes every space as U+2581 ("▁"), and the
// pre-tokenizer splits at spaces, of which there are none after that, so
// a whole text is one word.  tk_encode does what tokenizers' BPE does with
// a word: it starts from the characters (a character that is no token
// becomes the <0xHH> tokens of its bytes), then merges, again and again,
// the neighbouring pair whose merge comes first in the list of merges, the
// leftmost one of equal pairs.  Decoding writes "▁" as a space, a <0xHH>
// token as its byte, and nothing for a special token.
//
// The file, the texts and the tables are slices: the JSON is read with
// places in the slice of the file (a part s[..e] where a value ends at e),
// and every index is checked.

let g_tk_n: i64 = 0        // ids 0 .. g_tk_n - 1
let g_tk_off: [i64]        // per id: where its text starts in g_tk_text
let g_tk_len: [i64]        // per id: the bytes of its text (-1: no token)
let g_tk_text: [u8]        // the texts of the tokens, unescaped
let g_tk_used: i64 = 0
let g_tk_flags: [u8]       // per id: 1 special, 2 a byte token
let g_tk_bval: [u8]        // per id: the byte of a byte token
let g_tk_byte: [i64]       // per byte value: the id of <0xHH>
let g_tk_hash: [i64]       // texts -> ids: id + 1 per slot, 0 empty
let g_tk_hmask: i64 = 0
let g_tk_pairs: [i64]      // merges: two words per slot, a * 2^20 + b + 1
let g_tk_pmask: i64 = 0    // and rank * 2^20 + the merged id
let g_tk_nmerges: i64 = 0
let g_tk_bad: i64 = 0      // merges whose tokens are missing
let g_tk_unk: i64 = 0
let g_tk_ignore_merges: i64 = 0
let g_tk_tmp: [u8]         // room for three token texts
let g_js_end: i64 = 0

// The ids the chat needs, found by name.
let g_id_bos: i64 = 0
let g_id_eos: i64 = 0
let g_id_turn: i64 = 0     // <|turn>
let g_id_end: i64 = 0      // <turn|>

// Room for tk_encode: the symbols and the heap of pairs.
let g_sy_cap: i64 = 0
let g_sy_id: [i64]
let g_sy_prev: [i64]
let g_sy_next: [i64]
let g_hp: [i64]
let g_hn: i64 = 0
let g_norm: [u8]

// The bytes of src into dst from its start; their number.
fn mem_copy(dst: [u8], src: [u8]) (r: i64) {
    let i: i64 = 0
    let d: [u8] = dst[..src.len]
    for c in src {
        mut d[i] = c
        mut i = i + 1
    }
    mut r = src.len
}

fn text_hash(t: [u8]) (r: i64) {
    let h: i64 = 5381
    for c in t {
        mut h = (h ^ c) * 1099511628211
    }
    mut r = h ^ (h >> 29)
}

// The text of token id.
fn tk_text(id: i64) (r: [u8]) {
    let o: i64 = g_tk_off[id]
    mut r = g_tk_text[o..o + g_tk_len[id]]
}

// The id of the token whose text is t, or -1.
fn tk_find(t: [u8]) (r: i64) {
    let i: i64 = text_hash(t) & g_tk_hmask
    mut r = 0 - 1
    let id: i64 = g_tk_hash[i]
    while id != 0 {
        mut id = id - 1
        if g_tk_len[id] == t.len {
            if same(tk_text(id), t) == 1 {
                mut r = id
                mut i = 0 - 1
            }
        }
        if i < 0 {
            mut id = 0
        } else {
            mut i = (i + 1) & g_tk_hmask
            mut id = g_tk_hash[i]
        }
    }
}

fn tk_find_str(s: i64) (r: i64) {
    mut r = tk_find(cs(s))
}

fn tk_hash_put(id: i64) (r: i64) {
    let i: i64 = text_hash(tk_text(id)) & g_tk_hmask
    while g_tk_hash[i] != 0 {
        mut i = (i + 1) & g_tk_hmask
    }
    mut g_tk_hash[i] = id + 1
    mut r = i
}

fn pair_slot(key: i64) (r: i64) {
    let x: i64 = key * 2654435761
    mut r = (x ^ (x >> 31)) & g_tk_pmask
}

// rank * 2^20 + merged id of the merge of a and b, or -1.
fn tk_pair(a: i64, b: i64) (r: i64) {
    let key: i64 = a * 1048576 + b + 1
    let i: i64 = pair_slot(key)
    mut r = 0 - 1
    let k: i64 = g_tk_pairs[i * 2]
    while k != 0 {
        if k == key {
            mut r = g_tk_pairs[i * 2 + 1]
            mut k = 0
        } else {
            mut i = (i + 1) & g_tk_pmask
            mut k = g_tk_pairs[i * 2]
        }
    }
}

// A later merge of the same pair replaces an earlier one, as in
// tokenizers' map of merges.
fn tk_pair_put(a: i64, b: i64, v: i64) (r: i64) {
    let key: i64 = a * 1048576 + b + 1
    let i: i64 = pair_slot(key)
    let k: i64 = g_tk_pairs[i * 2]
    while k != 0 {
        if k == key {
            mut k = 0
        } else {
            mut i = (i + 1) & g_tk_pmask
            mut k = g_tk_pairs[i * 2]
        }
    }
    mut g_tk_pairs[i * 2] = key
    mut g_tk_pairs[i * 2 + 1] = v
    mut r = i
}

// --- JSON ---

// The first place at or after p in s that is not white space, or s.len
// (p when p is at or behind the end).
fn js_ws(s: [u8], p: i64) (r: i64) {
    mut r = p
    let go: i64 = 1
    while go == 1 {
        if r >= s.len {
            mut go = 0
        } else {
            if s[r] > 32 {
                mut go = 0
            } else {
                mut r = r + 1
            }
        }
    }
}

// The place behind the string whose quote is at p.
fn js_str_end(s: [u8], p: i64) (r: i64) {
    let q: i64 = p + 1
    let go: i64 = 1
    while go == 1 {
        if q >= s.len {
            mut go = 0
        } else {
            let c: i64 = s[q]
            if c == 92 {
                mut q = q + 2
            } else {
                if c == 34 {
                    mut go = 0
                } else {
                    mut q = q + 1
                }
            }
        }
    }
    mut r = q + 1
}

// The place behind the value that starts at p.
fn js_skip(s: [u8], p: i64) (r: i64) {
    let depth: i64 = 0
    let q: i64 = p
    let go: i64 = 1
    let close: i64 = 0
    while go == 1 {
        if q >= s.len {
            mut go = 0
        } else {
            let c: i64 = s[q]
            if c == 34 {
                mut q = js_str_end(s, q)
                if depth == 0 {
                    mut go = 0
                }
            } else {
                if c == 123 || c == 91 {
                    mut depth = depth + 1
                    mut q = q + 1
                } else {
                    mut close = 0
                    if c == 125 || c == 93 {
                        mut close = 1
                    }
                    if close == 1 {
                        if depth == 0 {
                            mut go = 0
                        } else {
                            mut depth = depth - 1
                            mut q = q + 1
                            if depth == 0 {
                                mut go = 0
                            }
                        }
                    } else {
                        if depth == 0 {
                            if c == 44 || c <= 32 {
                                mut go = 0
                            } else {
                                mut q = q + 1
                            }
                        } else {
                            mut q = q + 1
                        }
                    }
                }
            }
        }
    }
    mut r = q
}

fn hex_val(c: i64) (r: i64) {
    mut r = 0 - 1
    if c >= 48 && c <= 57 {
        mut r = c - 48
    }
    if c >= 65 && c <= 70 {
        mut r = c - 55
    }
    if c >= 97 && c <= 102 {
        mut r = c - 87
    }
}

// The four hexadecimal digits at p in s.
fn hex4(s: [u8], p: i64) (r: i64) {
    let h: [u8] = s[p..p + 4]
    mut r = hex_val(h[0]) * 4096 + hex_val(h[1]) * 256
    mut r = r + hex_val(h[2]) * 16 + hex_val(h[3])
}

// The UTF-8 bytes of the code point cp at the start of dst; their number.
fn put_utf8(dst: [u8], cp: i64) (r: i64) {
    if cp < 128 {
        mut dst[0] = cp
        mut r = 1
    } else {
        if cp < 2048 {
            mut dst[0] = 192 + (cp >> 6)
            mut dst[1] = 128 + (cp & 63)
            mut r = 2
        } else {
            if cp < 65536 {
                mut dst[0] = 224 + (cp >> 12)
                mut dst[1] = 128 + ((cp >> 6) & 63)
                mut dst[2] = 128 + (cp & 63)
                mut r = 3
            } else {
                mut dst[0] = 240 + (cp >> 18)
                mut dst[1] = 128 + ((cp >> 12) & 63)
                mut dst[2] = 128 + ((cp >> 6) & 63)
                mut dst[3] = 128 + (cp & 63)
                mut r = 4
            }
        }
    }
}

// The string whose quote is at p in s, unescaped, at the start of dst;
// the number of bytes.  g_js_end is the place behind it.
fn js_str(s: [u8], p: i64, dst: [u8]) (r: i64) {
    let q: i64 = p + 1
    let n: i64 = 0
    let go: i64 = 1
    while go == 1 {
        if q >= s.len {
            mut go = 0
        } else {
            let c: i64 = s[q]
            if c == 34 {
                mut go = 0
            } else {
                if c == 92 {
                    let d: i64 = s[q + 1]
                    mut q = q + 2
                    if d == 117 {
                        let cp: i64 = hex4(s, q)
                        mut q = q + 4
                        if cp >= 55296 && cp < 56320 && q + 6 <= s.len {
                            if s[q] == 92 && s[q + 1] == 117 {
                                let lo: i64 = hex4(s, q + 2)
                                mut q = q + 6
                                mut cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
                            }
                        }
                        mut n = n + put_utf8(dst[n..], cp)
                    } else {
                        let v: i64 = d
                        if d == 110 {
                            mut v = 10
                        }
                        if d == 116 {
                            mut v = 9
                        }
                        if d == 114 {
                            mut v = 13
                        }
                        if d == 98 {
                            mut v = 8
                        }
                        if d == 102 {
                            mut v = 12
                        }
                        mut dst[n] = v
                        mut n = n + 1
                    }
                } else {
                    mut dst[n] = c
                    mut n = n + 1
                    mut q = q + 1
                }
            }
        }
    }
    mut g_js_end = q + 1
    mut r = n
}

// 1 when the text t is the text s (ending with a zero byte).
fn text_is(t: [u8], s: i64) (r: i64) {
    mut r = same(t, cs(s))
}

// --- Loading tokenizer.json ---

// The member of the object at p in s whose key is k: the place of its
// value, or -1.
fn js_member(s: [u8], p: i64, k: i64) (r: i64) {
    mut r = 0 - 1
    let q: i64 = js_ws(s, p + 1)
    while q < s.len {
        if s[q] != 34 {
            mut q = s.len
        } else {
            let n: i64 = js_str(s, q, g_tk_tmp)
            let v: i64 = js_ws(s, js_ws(s, g_js_end) + 1)
            if text_is(g_tk_tmp[..n], k) == 1 {
                mut r = v
                mut q = s.len
            } else {
                mut q = js_ws(s, js_skip(s, v))
                if q < s.len {
                    if s[q] == 44 {
                        mut q = js_ws(s, q + 1)
                    } else {
                        mut q = s.len
                    }
                }
            }
        }
    }
}

// The vocabulary: an object of texts and ids.
fn tk_vocab(s: [u8], p: i64) (r: i64) {
    // first the largest id, for the size of the tables
    let q: i64 = js_ws(s, p + 1)
    let most: i64 = 0
    let count: i64 = 0
    while s[q] == 34 {
        mut q = js_str_end(s, q)
        let id: i64 = read_num(s, q)
        if id > most {
            mut most = id
        }
        mut count = count + 1
        mut q = js_ws(s, g_num_end)
        if s[q] == 44 {
            mut q = js_ws(s, q + 1)
        }
    }
    let vend: i64 = q
    mut g_tk_n = most + 1
    mut g_tk_off = make([i64], g_tk_n)
    mut g_tk_len = make([i64], g_tk_n)
    mut g_tk_flags = make([u8], g_tk_n)
    mut g_tk_bval = make([u8], g_tk_n)
    let i: i64 = 0
    while i < g_tk_n {
        mut g_tk_len[i] = 0 - 1
        mut i = i + 1
    }
    let hs: i64 = 1024
    while hs < count * 2 {
        mut hs = hs * 2
    }
    mut g_tk_hash = make([i64], hs)
    mut g_tk_hmask = hs - 1
    mut g_tk_text = make([u8], vend - p + 64)
    mut g_tk_used = 0
    mut q = js_ws(s, p + 1)
    while s[q] == 34 {
        let n: i64 = js_str(s, q, g_tk_text[g_tk_used..])
        let id: i64 = read_num(s, g_js_end)
        mut g_tk_off[id] = g_tk_used
        mut g_tk_len[id] = n
        mut g_tk_used = g_tk_used + n
        mut r = tk_hash_put(id)
        mut q = js_ws(s, g_num_end)
        if s[q] == 44 {
            mut q = js_ws(s, q + 1)
        }
    }
    mut r = count
}

// The merges: "a b" strings or ["a", "b"] arrays.
fn tk_merges(s: [u8], p: i64) (r: i64) {
    let q: i64 = js_ws(s, p + 1)
    let count: i64 = 0
    while q < s.len {
        if s[q] == 93 {
            mut q = s.len
        } else {
            mut q = js_ws(s, js_skip(s, q))
            mut count = count + 1
            if s[q] == 44 {
                mut q = js_ws(s, q + 1)
            }
        }
    }
    let ps: i64 = 1024
    while ps < count * 2 {
        mut ps = ps * 2
    }
    mut g_tk_pairs = make([i64], ps * 2)
    mut g_tk_pmask = ps - 1
    let a: [u8] = g_tk_tmp[..65536]
    let b: [u8] = g_tk_tmp[65536..131072]
    let ab: [u8] = g_tk_tmp[131072..]
    let rank: i64 = 0
    mut q = js_ws(s, p + 1)
    while rank < count {
        let na: i64 = 0
        let nb: i64 = 0
        if s[q] == 91 {
            mut na = js_str(s, js_ws(s, q + 1), a)
            mut q = js_ws(s, js_ws(s, g_js_end) + 1)
            mut nb = js_str(s, q, b)
            mut q = js_ws(s, g_js_end) + 1
        } else {
            let n: i64 = js_str(s, q, ab)
            mut q = g_js_end
            let sp: i64 = 0
            while sp < n {
                if ab[sp] == 32 {
                    mut na = sp
                    mut sp = n
                }
                mut sp = sp + 1
            }
            mut r = mem_copy(a, ab[..na])
            mut nb = n - na - 1
            mut r = mem_copy(b, ab[na + 1..n])
        }
        let ia: i64 = tk_find(a[..na])
        let ib: i64 = tk_find(b[..nb])
        mut r = mem_copy(ab, a[..na])
        mut r = mem_copy(ab[na..], b[..nb])
        let iab: i64 = tk_find(ab[..na + nb])
        if ia >= 0 && ib >= 0 && iab >= 0 {
            mut r = tk_pair_put(ia, ib, rank * 1048576 + iab)
        } else {
            mut g_tk_bad = g_tk_bad + 1
        }
        mut rank = rank + 1
        mut q = js_ws(s, q)
        if s[q] == 44 {
            mut q = js_ws(s, q + 1)
        }
    }
    mut g_tk_nmerges = count
    mut r = count
}

// The added tokens: mark the special ones.
fn tk_added(s: [u8], p: i64) (r: i64) {
    let q: i64 = js_ws(s, p + 1)
    mut r = 0
    while s[q] == 123 {
        let end: i64 = js_skip(s, q)
        let o: [u8] = s[..end]
        let v: i64 = js_member(o, q, "id")
        let sp: i64 = js_member(o, q, "special")
        if v >= 0 && sp >= 0 {
            let id: i64 = read_num(o, v)
            if id < g_tk_n {
                if o[sp] == 116 {
                    mut g_tk_flags[id] = g_tk_flags[id] | 1
                    mut r = r + 1
                }
            }
        }
        mut q = js_ws(s, end)
        if s[q] == 44 {
            mut q = js_ws(s, q + 1)
        }
    }
}

let g_tk_nspecial: i64 = 0

fn tk_load(path: i64) (r: i64) {
    let fd: i64 = __os_open(path, 0)
    if fd < 0 {
        mut r = put_str(2, path)
        mut r = fail(": cannot open the tokenizer (give --tokenizer FILE)")
    }
    let size: i64 = __os_seek(fd, 0, 2)
    let m: i64 = __os_map_file(fd, size)
    if m <= 0 {
        mut r = fail("cannot map the tokenizer")
    }
    mut r = __os_close(fd)
    let s: [u8] = view([u8], m, size)
    mut g_tk_tmp = make([u8], 65536 * 3)
    let top: i64 = js_ws(s, 0)
    let model: i64 = js_member(s, top, "model")
    if model < 0 {
        mut r = fail("the tokenizer has no model")
    }
    let ty: i64 = js_member(s, model, "type")
    if ty < 0 {
        mut r = fail("the tokenizer model has no type")
    }
    if quoted_is(s, ty + 1, "BPE") == 0 {
        mut r = fail("the tokenizer model is not BPE")
    }
    let im: i64 = js_member(s, model, "ignore_merges")
    if im >= 0 {
        if s[im] == 116 {
            mut g_tk_ignore_merges = 1
        }
    }
    let vocab: i64 = js_member(s, model, "vocab")
    if vocab < 0 {
        mut r = fail("the tokenizer has no vocabulary")
    }
    mut r = tk_vocab(s, vocab)
    let merges: i64 = js_member(s, model, "merges")
    if merges < 0 {
        mut r = fail("the tokenizer has no merges")
    }
    mut r = tk_merges(s, merges)
    let added: i64 = js_member(s, top, "added_tokens")
    if added >= 0 {
        mut g_tk_nspecial = tk_added(s, added)
    }
    // the byte tokens <0x00> .. <0xFF>
    mut g_tk_byte = make([i64], 256)
    let hx: [u8] = cs("0123456789ABCDEF")
    let t: [u8] = g_tk_tmp[..6]
    let b: i64 = 0
    while b < 256 {
        mut t[0] = 60
        mut t[1] = 48
        mut t[2] = 120
        mut t[3] = hx[b >> 4]
        mut t[4] = hx[b & 15]
        mut t[5] = 62
        let id: i64 = tk_find(t)
        mut g_tk_byte[b] = id
        if id >= 0 {
            mut g_tk_flags[id] = g_tk_flags[id] | 2
            mut g_tk_bval[id] = b
        }
        mut b = b + 1
    }
    mut g_tk_unk = tk_find_str("<unk>")
    mut g_id_bos = tk_find_str("<bos>")
    mut g_id_eos = tk_find_str("<eos>")
    mut g_id_turn = tk_find_str("<|turn>")
    mut g_id_end = tk_find_str("<turn|>")
    if g_id_turn < 0 {
        mut g_id_turn = tk_find_str("<start_of_turn>")
        mut g_id_end = tk_find_str("<end_of_turn>")
    }
    mut r = 0
}

// --- Encoding ---

fn hp_push(k: i64) (r: i64) {
    let i: i64 = g_hn
    mut g_hn = g_hn + 1
    let go: i64 = 1
    while go == 1 {
        if i == 0 {
            mut go = 0
        } else {
            let up: i64 = (i - 1) / 2
            let ku: i64 = g_hp[up]
            if ku > k {
                mut g_hp[i] = ku
                mut i = up
            } else {
                mut go = 0
            }
        }
    }
    mut g_hp[i] = k
    mut r = i
}

// (A function's last statement must not be a call or a store: its value
// would become the result.)
fn hp_pop() (r: i64) {
    let top: i64 = g_hp[0]
    mut g_hn = g_hn - 1
    let k: i64 = g_hp[g_hn]
    let i: i64 = 0
    let go: i64 = 1
    while go == 1 {
        let c: i64 = i * 2 + 1
        if c >= g_hn {
            mut go = 0
        } else {
            if c + 1 < g_hn {
                if g_hp[c + 1] < g_hp[c] {
                    mut c = c + 1
                }
            }
            let kc: i64 = g_hp[c]
            if kc < k {
                mut g_hp[i] = kc
                mut i = c
            } else {
                mut go = 0
            }
        }
    }
    mut g_hp[i] = k
    mut r = top
}

// The pair of the symbol at i and the one after it into the heap.
fn tk_push_pair(i: i64) (r: i64) {
    mut r = 0
    let j: i64 = g_sy_next[i]
    if j >= 0 {
        let v: i64 = tk_pair(g_sy_id[i], g_sy_id[j])
        if v >= 0 {
            mut r = hp_push((v >> 20) * 16777216 + i)
        }
    }
}

fn tk_room(n: i64) (r: i64) {
    if n > g_sy_cap {
        mut g_sy_cap = n * 2 + 1024
        mut g_sy_id = make([i64], g_sy_cap)
        mut g_sy_prev = make([i64], g_sy_cap)
        mut g_sy_next = make([i64], g_sy_cap)
        mut g_hp = make([i64], g_sy_cap * 3)
        mut g_norm = make([u8], g_sy_cap * 3)
    }
    mut r = g_sy_cap
}

// The bytes in a UTF-8 character that starts with the byte c.
fn utf8_size(c: i64) (r: i64) {
    mut r = 1
    if c >= 192 {
        mut r = 2
    }
    if c >= 224 {
        mut r = 3
    }
    if c >= 240 {
        mut r = 4
    }
}

// The ids of the text s, at the start of out; their number.
fn tk_encode(s: [u8], out: [i64]) (r: i64) {
    mut r = tk_room(s.len * 3)
    // spaces as U+2581
    let m: i64 = 0
    for c in s {
        if c == 32 {
            mut g_norm[m] = 226
            mut g_norm[m + 1] = 150
            mut g_norm[m + 2] = 129
            mut m = m + 3
        } else {
            mut g_norm[m] = c
            mut m = m + 1
        }
    }
    let norm: [u8] = g_norm[..m]
    mut r = 0
    let whole: i64 = 0 - 1
    if g_tk_ignore_merges == 1 {
        mut whole = tk_find(norm)
    }
    if whole >= 0 {
        mut out[0] = whole
        mut r = 1
    } else {
        if m > 0 {
            // the characters, or the bytes of those that are no token
            let ns: i64 = 0
            let i: i64 = 0
            while i < m {
                let csz: i64 = utf8_size(norm[i])
                if i + csz > m {
                    mut csz = m - i
                }
                let ch: [u8] = norm[i..i + csz]
                let id: i64 = tk_find(ch)
                if id >= 0 {
                    mut g_sy_id[ns] = id
                    mut ns = ns + 1
                } else {
                    for c in ch {
                        let bid: i64 = g_tk_byte[c]
                        if bid < 0 {
                            mut bid = g_tk_unk
                        }
                        mut g_sy_id[ns] = bid
                        mut ns = ns + 1
                    }
                }
                mut i = i + csz
            }
            mut i = 0
            while i < ns {
                mut g_sy_prev[i] = i - 1
                mut g_sy_next[i] = i + 1
                mut i = i + 1
            }
            mut g_sy_next[ns - 1] = 0 - 1
            // merge the pair that comes first, again and again
            mut g_hn = 0
            mut i = 0
            while i < ns - 1 {
                mut r = tk_push_pair(i)
                mut i = i + 1
            }
            while g_hn > 0 {
                let hk: i64 = hp_pop()
                let p: i64 = hk & 16777215
                let rank: i64 = hk >> 24
                let a: i64 = g_sy_id[p]
                let q: i64 = g_sy_next[p]
                if a >= 0 && q >= 0 {
                    let v: i64 = tk_pair(a, g_sy_id[q])
                    if v >= 0 && (v >> 20) == rank {
                        mut g_sy_id[p] = v & 1048575
                        mut g_sy_id[q] = 0 - 1
                        let q2: i64 = g_sy_next[q]
                        mut g_sy_next[p] = q2
                        if q2 >= 0 {
                            mut g_sy_prev[q2] = p
                        }
                        let pp: i64 = g_sy_prev[p]
                        if pp >= 0 {
                            mut r = tk_push_pair(pp)
                        }
                        mut r = tk_push_pair(p)
                    }
                }
            }
            mut r = 0
            mut i = 0
            while i >= 0 {
                mut out[r] = g_sy_id[i]
                mut r = r + 1
                mut i = g_sy_next[i]
            }
        }
    }
}

// --- Decoding ---

// The text of token id at the start of dst (nothing for a special
// token); its bytes.
fn tk_piece(id: i64, dst: [u8]) (r: i64) {
    mut r = 0
    if id >= 0 && id < g_tk_n {
        let f: i64 = g_tk_flags[id]
        if (f & 2) != 0 {
            mut dst[0] = g_tk_bval[id]
            mut r = 1
        } else {
            if (f & 1) == 0 {
                let t: [u8] = tk_text(id)
                let i: i64 = 0
                while i < t.len {
                    let c: i64 = t[i]
                    if c == 226 && i + 2 < t.len {
                        if t[i + 1] == 150 && t[i + 2] == 129 {
                            mut c = 32
                            mut i = i + 2
                        }
                    }
                    mut dst[r] = c
                    mut r = r + 1
                    mut i = i + 1
                }
            }
        }
    }
}

// --- Writing tokens as text ---
//
// As the decoder of tokenizers does (ByteFallback): a run of byte tokens
// is written as its bytes when they are UTF-8, else as one U+FFFD for each
// byte.  So the bytes of a token wait until the next token that is not a
// byte token, or the end of the answer.

let g_pend: [u8]           // the bytes of the byte tokens so far
let g_pend_n: i64 = 0
let g_piece: [u8]          // the text of one token

fn utf8_cont(t: [u8], i: i64, lo: i64, hi: i64) (r: i64) {
    let c: i64 = t[i]
    mut r = 0
    if c >= lo && c <= hi {
        mut r = 1
    }
}

// 1 when the bytes of t are UTF-8.
fn utf8_ok(t: [u8]) (r: i64) {
    let i: i64 = 0
    mut r = 1
    while i < t.len {
        let c: i64 = t[i]
        let k: i64 = 0
        let lo: i64 = 128
        let hi: i64 = 191
        if c < 128 {
            mut k = 1
        }
        if c >= 194 && c <= 223 {
            mut k = 2
        }
        if c >= 224 && c <= 239 {
            mut k = 3
            if c == 224 {
                mut lo = 160
            }
            if c == 237 {
                mut hi = 159
            }
        }
        if c >= 240 && c <= 244 {
            mut k = 4
            if c == 240 {
                mut lo = 144
            }
            if c == 244 {
                mut hi = 143
            }
        }
        if k == 0 {
            mut r = 0
        } else {
            if i + k > t.len {
                mut r = 0
            } else {
                if k >= 2 {
                    if utf8_cont(t, i + 1, lo, hi) == 0 {
                        mut r = 0
                    }
                }
                if k >= 3 {
                    if utf8_cont(t, i + 2, 128, 191) == 0 {
                        mut r = 0
                    }
                }
                if k == 4 {
                    if utf8_cont(t, i + 3, 128, 191) == 0 {
                        mut r = 0
                    }
                }
            }
        }
        if r == 0 {
            mut i = t.len
        } else {
            mut i = i + k
        }
    }
}

fn out_flush(fd: i64) (r: i64) {
    mut r = 0
    if g_pend_n > 0 {
        if utf8_ok(g_pend[..g_pend_n]) == 1 {
            mut r = __os_write(fd, g_pend.ptr, g_pend_n)
        } else {
            let i: i64 = 0
            while i < g_pend_n {
                __byte_store(g_out, 50, 239)
                __byte_store(g_out, 51, 191)
                __byte_store(g_out, 52, 189)
                mut r = __os_write(fd, g_out + 50, 3)
                mut i = i + 1
            }
        }
        mut g_pend_n = 0
    }
}

fn out_token(fd: i64, id: i64) (r: i64) {
    mut r = 0
    if g_pend.len == 0 {
        mut g_pend = make([u8], 4096)
    }
    if id >= 0 && id < g_tk_n {
        if (g_tk_flags[id] & 2) != 0 {
            if g_pend_n == g_pend.len {
                mut r = out_flush(fd)
            }
            mut g_pend[g_pend_n] = g_tk_bval[id]
            mut g_pend_n = g_pend_n + 1
        } else {
            let k: i64 = tk_piece(id, g_piece)
            if k > 0 {
                mut r = out_flush(fd)
                mut r = __os_write(fd, g_piece.ptr, k)
            }
        }
    }
}

// === Chat ===
//
// gemma4_fast MODEL --chat reads one message per line from the standard
// input and writes the answer as it comes, in Gemma 4's turn format
// (as the chat template of the instruction-tuned models writes it):
//
//   <bos><|turn>user\n{message}<turn|>\n<|turn>model\n{answer}<turn|>\n
//   <|turn>user\n...
//
// The cache keeps the whole conversation, so each message only runs its
// own tokens.  /clear starts over, /quit (or the end of the input) ends.

let g_in: [u8]             // the standard input, read so far
let g_in_n: i64 = 0
let g_in_pos: i64 = 0
let g_in_eof: i64 = 0
let g_line_ok: i64 = 0

// The next line of the standard input, without its newline: a part of
// g_in, good until the next call.  g_line_ok is 0 at the end of the input.
fn read_line() (r: [u8]) {
    let go: i64 = 1
    mut g_line_ok = 0
    while go == 1 {
        let i: i64 = g_in_pos
        while i < g_in_n {
            if g_in[i] == 10 {
                mut r = g_in[g_in_pos..i]
                mut g_line_ok = 1
                mut g_in_pos = i + 1
                mut i = g_in_n
                mut go = 0
            }
            mut i = i + 1
        }
        if go == 1 {
            if g_in_eof == 1 {
                if g_in_pos < g_in_n {
                    mut r = g_in[g_in_pos..g_in_n]
                    mut g_line_ok = 1
                    mut g_in_pos = g_in_n
                }
                mut go = 0
            } else {
                // keep what is left of the line, then read more
                if g_in_pos > 0 {
                    mut g_in_n = mem_copy(g_in, g_in[g_in_pos..g_in_n])
                    mut g_in_pos = 0
                }
                if g_in_n == g_in.len {
                    let bigger: [u8] = make([u8], g_in.len * 2)
                    let k2: i64 = mem_copy(bigger, g_in[..g_in_n])
                    mut g_in = bigger
                }
                let got: i64 = __os_read(0, g_in.ptr + g_in_n, g_in.len - g_in_n)
                if got <= 0 {
                    mut g_in_eof = 1
                } else {
                    mut g_in_n = g_in_n + got
                }
            }
        }
    }
}

// --- The tokens of a turn ---

let g_tt: [i64]            // the tokens to run
let g_tt_n: i64 = 0
let g_seg: [u8]            // a text to encode
let g_seg_n: i64 = 0

fn tt_add(id: i64) (r: i64) {
    mut g_tt[g_tt_n] = id
    mut g_tt_n = g_tt_n + 1
    mut r = g_tt_n
}

fn seg_start(s: i64) (r: i64) {
    mut g_seg_n = mem_copy(g_seg, cs(s))
    mut r = g_seg_n
}

fn seg_byte(c: i64) (r: i64) {
    mut g_seg[g_seg_n] = c
    mut g_seg_n = g_seg_n + 1
    mut r = g_seg_n
}

fn seg_text(t: [u8]) (r: i64) {
    mut r = mem_copy(g_seg[g_seg_n..], t)
    mut g_seg_n = g_seg_n + t.len
}

fn seg_encode() (r: i64) {
    mut r = tk_encode(g_seg[..g_seg_n], g_tt[g_tt_n..])
    mut g_tt_n = g_tt_n + r
}

// <|turn>{role}\n{the text t}<turn|> and "\n", as tokens.
fn tt_turn(role: i64, t: [u8]) (r: i64) {
    mut r = tt_add(g_id_turn)
    mut r = seg_start(role)
    mut r = seg_byte(10)
    mut r = seg_text(t)
    mut r = seg_encode()
    mut r = tt_add(g_id_end)
    mut r = seg_start("")
    mut r = seg_byte(10)
    mut r = seg_encode()
}

fn is_space(c: i64) (r: i64) {
    mut r = 0
    if c == 32 {
        mut r = 1
    }
    if c == 9 {
        mut r = 1
    }
    if c == 10 {
        mut r = 1
    }
    if c == 13 {
        mut r = 1
    }
}

// t without spaces at either end (as the template's trim).
fn trim(t: [u8]) (r: [u8]) {
    let a: i64 = 0
    let b: i64 = t.len
    let go: i64 = 1
    while go == 1 {
        mut go = 0
        if a < b {
            if is_space(t[a]) == 1 {
                mut a = a + 1
                mut go = 1
            }
        }
    }
    mut go = 1
    while go == 1 {
        mut go = 0
        if b > a {
            if is_space(t[b - 1]) == 1 {
                mut b = b - 1
                mut go = 1
            }
        }
    }
    mut r = t[a..b]
}

// --- The conversation ---

let g_pos: i64 = 0         // the next position
let g_next: i64 = 0        // the token the last pass gave
let g_open: i64 = 0        // 1 when an answer still needs its <turn|>

let g_trace: i64 = 0

// Run token tok at the next position (with --trace, "in T" on stderr).
fn step(tok: i64) (r: i64) {
    if g_trace == 1 {
        mut r = put_str(2, "in ")
        mut r = put_num(2, tok)
        mut r = put_char(2, 10)
    }
    mut g_one[0] = tok
    mut g_next = forward(g_one, g_pos, 0)
    mut g_pos = g_pos + 1
    mut r = g_next
}

// Run the turn's tokens, g_bmax at a time; 1 when they fit.
fn run_turn() (r: i64) {
    mut r = 0
    if g_pos + g_tt_n < g_max_pos {
        let i: i64 = 0
        while i < g_tt_n {
            let n: i64 = g_tt_n - i
            if n > g_bmax {
                mut n = g_bmax
            }
            if g_trace == 1 {
                for tok in g_tt[i..i + n] {
                    mut r = put_str(2, "in ")
                    mut r = put_num(2, tok)
                    mut r = put_char(2, 10)
                }
            }
            mut g_next = forward(g_tt[i..i + n], g_pos, n - 1)
            mut g_pos = g_pos + n
            mut i = i + n
        }
        mut r = 1
    }
}

// One message (the text t) and its answer.
fn answer(system: i64, t: [u8], reply_max: i64) (r: i64) {
    let need: i64 = (t.len + 64) * 3 + 64
    if system != 0 {
        mut need = need + str_len(system) * 3
    }
    if need > g_tt.len {
        mut g_tt = make([i64], need * 2)
    }
    mut g_tt_n = 0
    if g_pos == 0 {
        mut r = tt_add(g_id_bos)
        if system != 0 {
            let st: [u8] = cs(system)
            if st.len > 0 {
                mut r = tt_turn("system", st)
            }
        }
    }
    if g_open == 1 {
        // close the last answer as the template does: <turn|> and "\n"
        mut r = tt_add(g_id_end)
        mut r = seg_start("")
        mut r = seg_byte(10)
        mut r = seg_encode()
    }
    mut r = tt_turn("user", t)
    mut r = tt_add(g_id_turn)
    mut r = seg_start("model")
    mut r = seg_byte(10)
    mut r = seg_encode()
    let t0: i64 = __clock_ns()
    if run_turn() == 0 {
        mut r = put_str(2, "(the conversation is full: /clear starts over, --max-pos makes room)\n")
    } else {
        mut g_open = 1
        let t1: i64 = __clock_ns()
        let count: i64 = 0
        let go: i64 = 1
        while go == 1 {
            let tok: i64 = g_next
            if tok == g_id_end {
                mut go = 0
            }
            if tok == g_id_eos {
                mut go = 0
            }
            if tok == g_id_turn {
                mut go = 0
            }
            if go == 1 {
                if count >= reply_max {
                    mut go = 0
                } else {
                    if g_pos + 2 >= g_max_pos {
                        mut go = 0
                        mut r = put_str(2, " (the conversation is full)")
                    }
                }
            }
            if go == 1 {
                // every token written is also run, so the cache holds it
                mut r = out_token(1, tok)
                mut count = count + 1
                mut r = step(tok)
            }
        }
        let t2: i64 = __clock_ns()
        mut r = out_flush(1)
        mut r = put_char(1, 10)
        let pms: f64 = (t1 - t0) / 1000000.0
        let gms: f64 = (t2 - t1) / 1000000.0
        mut r = put_str(2, "[")
        mut r = put_num(2, g_tt_n)
        mut r = put_str(2, " tokens read in ")
        mut r = put_fixed1(2, pms / 1000.0)
        mut r = put_str(2, " s, ")
        mut r = put_num(2, count)
        mut r = put_str(2, " written")
        if count > 1 {
            let cf: f64 = count - 1
            mut r = put_str(2, " at ")
            mut r = put_fixed1(2, cf * 1000.0 / gms)
            mut r = put_str(2, " tokens/s")
        }
        mut r = put_str(2, "; ")
        mut r = put_num(2, g_pos)
        mut r = put_str(2, " of ")
        mut r = put_num(2, g_max_pos)
        mut r = put_str(2, " positions used]\n")
    }
}


fn chat(system: i64, reply_max: i64) (r: i64) {
    mut g_tt = make([i64], 65536)
    mut g_seg = make([u8], 65536)
    mut g_piece = make([u8], 1024)
    mut g_in = make([u8], 65536)
    if system != 0 {
        if str_len(system) + 64 > g_seg.len {
            mut g_seg = make([u8], str_len(system) * 2 + 64)
        }
    }
    if g_id_turn < 0 {
        mut r = fail("the tokenizer has no turn tokens")
    }
    mut r = put_str(2, "Type a message and press Enter.  /clear starts over, /quit ends.\n")
    mut g_pos = 0
    mut g_open = 0
    let go: i64 = 1
    while go == 1 {
        mut r = put_str(1, "> ")
        let line: [u8] = read_line()
        if g_line_ok == 0 {
            mut go = 0
            mut r = put_char(1, 10)
        } else {
            let t: [u8] = trim(line)
            if text_is(t, "/quit") == 1 {
                mut go = 0
            } else {
                if text_is(t, "/exit") == 1 {
                    mut go = 0
                } else {
                    if text_is(t, "/clear") == 1 {
                        mut g_pos = 0
                        mut g_open = 0
                        mut r = put_str(2, "(the conversation starts over)\n")
                    } else {
                        if t.len > 0 {
                            if t.len + 64 > g_seg.len {
                                mut g_seg = make([u8], t.len * 2 + 64)
                            }
                            mut r = answer(system, t, reply_max)
                        }
                    }
                }
            }
        }
    }
    mut r = 0
}

// --encode FILE: the texts of the file, separated by zero bytes, as ids:
// one line of ids per text (for the tests; no model needed).
fn encode_file(path: i64) (r: i64) {
    let fd: i64 = __os_open(path, 0)
    if fd < 0 {
        mut r = put_str(2, path)
        mut r = fail(": cannot open the file")
    }
    let size: i64 = __os_seek(fd, 0, 2)
    let ids: [i64] = make([i64], size * 3 + 16)
    let m: [u8] = make([u8], 0)
    if size > 0 {
        mut m = view([u8], __os_map_file(fd, size), size)
    }
    mut r = __os_close(fd)
    let s: i64 = 0
    let i: i64 = 0
    while i <= size {
        let end: i64 = 0
        if i == size {
            mut end = 1
        } else {
            if m[i] == 0 {
                mut end = 1
            }
        }
        if end == 1 {
            let n: i64 = tk_encode(m[s..i], ids)
            let j: i64 = 0
            for id in ids[..n] {
                if j > 0 {
                    mut r = put_char(1, 32)
                }
                mut r = put_num(1, id)
                mut j = j + 1
            }
            mut r = put_char(1, 10)
            mut s = i + 1
        }
        mut i = i + 1
    }
    mut r = 0
}

// --decode: the ids on each line of the standard input as text, with a
// zero byte after each line's text.
fn decode_lines() (r: i64) {
    mut g_in = make([u8], 65536)
    mut g_piece = make([u8], 1024)
    let line: [u8] = read_line()
    while g_line_ok == 1 {
        let p: i64 = 0
        while p < line.len {
            if is_digit(line[p]) == 1 {
                mut r = out_token(1, read_num(line, p))
                mut p = g_num_end
            } else {
                mut p = p + 1
            }
        }
        mut r = out_flush(1)
        mut r = put_char(1, 0)
        mut line = read_line()
    }
    mut r = 0
}

// === Arguments ===

fn arg_is(a: i64, s: i64) (r: i64) {
    let i: i64 = 0
    mut r = 1
    while __byte_load(s, i) != 0 {
        if __byte_load(a, i) != __byte_load(s, i) {
            mut r = 0
        }
        mut i = i + 1
    }
    if __byte_load(a, i) != 0 {
        mut r = 0
    }
}

fn arg_num(a: i64) (r: i64) {
    mut r = read_num(cs(a), 0)
}

// Map MODEL, read its header, make the buffers (lrows vectors of logits),
// start the workers and the 8-bit copies, and say so; returns the time it
// was ready.
fn cpu_start(model: i64, workers: i64, lrows: i64, t0: i64) (r: i64) {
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
    let fd: i64 = __os_open(model, 0)
    if fd < 0 {
        mut r = put_str(2, model)
        mut r = fail(": cannot open the file")
    }
    let size: i64 = __os_seek(fd, 0, 2)
    let m: i64 = __os_map_file(fd, size)
    if m < 0 {
        mut r = fail("cannot map the file")
    }
    if m == 0 {
        mut r = fail("cannot map the file")
    }
    mut r = __os_close(fd)
    let hlen: i64 = __mem_load(m)
    if hlen <= 0 {
        mut r = fail("not a safetensors file")
    }
    if hlen > size - 8 {
        mut r = fail("not a safetensors file")
    }
    mut g_data = m + 8 + hlen
    mut r = parse_header(view([u8], m + 8, hlen))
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

    mut r = put_str(2, prog_name())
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
    mut r = t1
}

fn main(argc: i64, argv: i64) (r: i64) {
    mut g_out = __malloc(64)
    mut g_nm = make([u8], 512)
    let t0: i64 = __clock_ns()

    let model: i64 = 0
    let ntok: i64 = 3
    let trace: i64 = 0
    let prompt: [i64] = make([i64], 4096)
    let np: i64 = 6
    mut prompt[0] = 2
    mut prompt[1] = 818
    mut prompt[2] = 5279
    mut prompt[3] = 529
    mut prompt[4] = 7001
    mut prompt[5] = 563
    mut g_nshared = 0 - 1
    let workers: i64 = 0
    let chat_mode: i64 = 0
    let tokenizer: i64 = 0
    let system: i64 = 0
    let reply_max: i64 = 2048
    let encode: i64 = 0
    let decode: i64 = 0
    let maxpos_given: i64 = 0
    let i: i64 = 1
    while i < argc {
        let a: i64 = __mem_load(argv + i * 8)
        let v: i64 = 0
        if i + 1 < argc {
            mut v = __mem_load(argv + i * 8 + 8)
        }
        if arg_is(a, "--tokens") == 1 {
            mut ntok = arg_num(v)
            mut i = i + 1
        } else {
        if arg_is(a, "--bf16") == 1 {
            mut g_q8 = 0
        } else {
        if arg_is(a, "--alang-kernels") == 1 {
            mut g_alang_k = 1
        } else {
        if arg_is(a, "--batch") == 1 {
            mut g_bmax = arg_num(v)
            mut g_bmax_set = 1
            mut i = i + 1
            if g_bmax < 1 {
                mut r = fail("--batch takes a number from 1")
            }
        } else {
            if arg_is(a, "--workers") == 1 {
                mut workers = arg_num(v)
                mut i = i + 1
            } else {
                if arg_is(a, "--block-kib") == 1 {
                    mut g_block_bytes = arg_num(v) * 1024
                    mut i = i + 1
                } else {
                if arg_is(a, "--max-pos") == 1 {
                    mut g_max_pos = arg_num(v)
                    mut maxpos_given = 1
                    mut i = i + 1
                } else {
                if arg_is(a, "--chat") == 1 {
                    mut chat_mode = 1
                } else {
                if arg_is(a, "--tokenizer") == 1 {
                    mut tokenizer = v
                    mut i = i + 1
                } else {
                if arg_is(a, "--system") == 1 {
                    mut system = v
                    mut i = i + 1
                } else {
                if arg_is(a, "--reply") == 1 {
                    mut reply_max = arg_num(v)
                    mut i = i + 1
                } else {
                if arg_is(a, "--encode") == 1 {
                    mut encode = v
                    mut i = i + 1
                } else {
                if arg_is(a, "--decode") == 1 {
                    mut decode = 1
                } else {
                    if arg_is(a, "--shared") == 1 {
                        mut g_nshared = arg_num(v)
                        mut i = i + 1
                    } else {
                        if arg_is(a, "--trace") == 1 {
                            mut trace = 1
                        } else {
                            if arg_is(a, "--prompt") == 1 {
                                // whole numbers with anything between them
                                mut np = 0
                                let pv: [u8] = cs(v)
                                let p: i64 = 0
                                while p < pv.len {
                                    if is_digit(pv[p]) == 1 {
                                        mut prompt[np] = read_num(pv, p)
                                        mut np = np + 1
                                        mut p = g_num_end
                                    } else {
                                        mut p = p + 1
                                    }
                                }
                                mut i = i + 1
                            } else {
                                if __byte_load(a, 0) == 45 {
                                    // the options of --serve (serve.al)
                                    let so: i64 = srv_option(a, v)
                                    if so == 0 {
                                        mut r = put_str(2, a)
                                        mut r = fail(": unknown option")
                                    }
                                    mut i = i + so - 1
                                } else {
                                    mut model = a
                                }
                            }
                        }
                    }
                }
                }
                }
                }
                }
                }
                }
                }
            }
        }
        }
        }
        }
        mut i = i + 1
    }
    if encode != 0 {
        if tokenizer == 0 {
            mut r = fail("--encode needs --tokenizer FILE")
        }
        mut r = tk_load(tokenizer)
        mut r = encode_file(encode)
        __os_exit(0)
    }
    if decode != 0 {
        if tokenizer == 0 {
            mut r = fail("--decode needs --tokenizer FILE")
        }
        mut r = tk_load(tokenizer)
        mut r = decode_lines()
        __os_exit(0)
    }
    if g_srv_on == 1 {
        mut chat_mode = 1
    }
    if chat_mode == 1 {
        if maxpos_given == 0 {
            mut g_max_pos = 4096
        }
        mut ntok = 1
    }
    if model == 0 {
        mut r = put_str(2, prog_name())
        mut r = put_str(2, ": usage: ")
        mut r = put_str(2, prog_name())
        mut r = fail_bare(" MODEL.safetensors [--chat | --serve [--host H]... [--port P] [--allow NETS]... [--deny NETS]... [--api-key KEY] [--model-name NAME]] [--system TEXT] [--reply N] [--tokenizer FILE] [--tokens N] [--prompt T,T,...] [--workers W] [--bf16] [--block-kib K] [--max-pos P] [--shared S] [--trace]")
    }
    if np == 0 {
        mut r = fail("the prompt has no tokens")
    }
    if np + ntok > g_max_pos {
        mut r = fail("prompt and tokens do not fit into --max-pos")
    }
    let lrows: i64 = 1
    if trace == 1 && chat_mode == 0 {
        mut lrows = g_bmax
    }
    let t1: i64 = 0
    if gpu_on() == 1 {
        // the forward pass on the GPU (gpu_mlx.al); MODEL may be a folder
        // or a Hugging Face id there, and is the file from here on
        mut model = gpu_start(model, t0)
        mut t1 = __clock_ns()
    } else {
        mut t1 = cpu_start(model, workers, lrows, t0)
    }

    if chat_mode == 1 {
        if tokenizer == 0 {
            // tokenizer.json next to the model file
            let mv: [u8] = cs(model)
            let sl: i64 = mv.len
            while sl > 0 {
                if mv[sl - 1] == 47 {
                    mut sl = 0 - sl
                } else {
                    mut sl = sl - 1
                }
            }
            mut sl = 0 - sl
            let tp: [u8] = make([u8], mv.len + 64)
            mut r = mem_copy(tp, mv[..sl])
            mut r = mem_copy(tp[sl..], view([u8], "tokenizer.json", 15))
            mut tokenizer = tp.ptr
        }
        let tt0: i64 = __clock_ns()
        mut r = tk_load(tokenizer)
        let tt1: i64 = __clock_ns()
        mut r = put_str(2, "tokenizer: ")
        mut r = put_num(2, g_tk_n)
        mut r = put_str(2, " tokens, ")
        mut r = put_num(2, g_tk_nmerges)
        mut r = put_str(2, " merges")
        if g_tk_bad > 0 {
            mut r = put_str(2, " (")
            mut r = put_num(2, g_tk_bad)
            mut r = put_str(2, " with missing tokens)")
        }
        mut r = put_str(2, "; read in ")
        let tms: f64 = (tt1 - tt0) / 1000000.0
        mut r = put_fixed1(2, tms)
        mut r = put_str(2, " ms; ")
        mut r = put_num(2, g_max_pos)
        mut r = put_str(2, " positions\n")
        mut g_trace = trace
        if g_srv_on == 1 {
            mut r = srv_serve(model, reply_max, system)
        } else {
            mut r = chat(system, reply_max)
        }
        __os_exit(0)
    }

    // the prompt, then the tokens that follow it
    let out: [i64] = make([i64], ntok + 1)
    let pos: i64 = 0
    let next: i64 = 0
    let t_first: i64 = 0
    while pos < np + ntok - 1 {
        // the prompt in blocks of up to g_bmax tokens, then one token at
        // a time
        let n: i64 = 1
        if pos < np {
            mut n = np - pos
            if n > g_bmax {
                mut n = g_bmax
            }
            // with --trace the logits of every token, else of the last
            let lf: i64 = n - 1
            if trace == 1 {
                mut lf = 0
            }
            mut next = forward(prompt[pos..pos + n], pos, lf)
        } else {
            mut g_one[0] = next
            mut next = forward(g_one, pos, 0)
        }
        if trace == 1 {
            let b: i64 = 0
            while b < n {
                mut r = put_str(1, "pos ")
                mut r = put_num(1, pos + b)
                mut r = put_str(1, " in ")
                if pos + b < np {
                    mut r = put_num(1, prompt[pos + b])
                } else {
                    mut r = put_num(1, g_one[0])
                }
                mut r = put_str(1, " out ")
                mut r = put_num(1, g_bout[b])
                mut r = put_str(1, " top ")
                mut r = put_num(1, g_btop[b])
                mut r = put_char(1, 10)
                mut b = b + 1
            }
        }
        mut pos = pos + n
        if pos >= np {
            mut out[pos - np] = next
        }
        if pos == np {
            mut t_first = __clock_ns()
        }
    }
    let t2: i64 = __clock_ns()

    mut i = 0
    while i < ntok {
        if i > 0 {
            mut r = put_char(1, 32)
        }
        mut r = put_num(1, out[i])
        mut i = i + 1
    }
    mut r = put_char(1, 10)

    let pms: f64 = (t_first - t1) / 1000000.0
    let npf: f64 = np
    mut r = put_str(2, "prompt: ")
    mut r = put_num(2, np)
    mut r = put_str(2, " tokens in ")
    mut r = put_fixed1(2, pms)
    mut r = put_str(2, " ms (")
    mut r = put_fixed1(2, pms / npf)
    mut r = put_str(2, " ms per token)\n")
    if ntok > 1 {
        let gms: f64 = (t2 - t_first) / 1000000.0
        let ngf: f64 = ntok - 1
        mut r = put_str(2, "generation: ")
        mut r = put_num(2, ntok - 1)
        mut r = put_str(2, " tokens in ")
        mut r = put_fixed1(2, gms)
        mut r = put_str(2, " ms (")
        mut r = put_fixed1(2, gms / ngf)
        mut r = put_str(2, " ms per token, ")
        mut r = put_fixed1(2, ngf * 1000.0 / gms)
        mut r = put_str(2, " tokens per second)\n")
    }
    mut r = 0
}

// The server of --serve (an HTTP server with OpenAI's chat completions),
// with the libraries it imports (lib/http.al, lib/json.al).
import "examples/gemma4_cpu/fast/serve.al"

// The forward pass on a GPU: none here.  examples/gemma4_mlx/build.sh
// builds this file with examples/gemma4_mlx/gpu_mlx.al in place of this
// line (it must stay as it is): prog_name, gpu_on, gpu_start, gpu_forward.
import "examples/gemma4_cpu/fast/gpu_none.al"
