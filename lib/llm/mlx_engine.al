// The LLM library (lib/llm): the engine on Apple's GPU, through MLX
// (lib/mlx.al).  The backend that --backend mlx chooses (cpu_mlx.al).
//
//   PROGRAM MODEL --backend mlx [--bf16] [--mlx-bits B] [--batch B]
//           [--max-pos P] [--trace] [--chat | --serve ...] ...
//
// It reads the model as the CPU engine does (model_read, engine.al: the
// family's file fills the tables of model.al from config.json and the
// shapes of the tensors), and runs the same layers with the arrays of
// MLX, which the GPU computes: each step of a block of tokens is an
// operation on arrays (a product of matrices, a norm, a rotation, the
// attention), and a block is computed at once when its next tokens are
// read.  What it runs: layers of attention with keys and values per head
// (ATT_STD) and an MLP (FFN_MLP), with everything model.al says of them:
// Gemma 4 E2B, E4B, 12B and 31B (the per-layer inputs, the layers that
// share keys and values, k = v, the windows of the local layers, the two
// rotations, the scalars of the layers, the cap of the logits), Llama,
// Mistral and Qwen 2 and 3 (biases, norms of the heads, windows, the
// rotation of Llama 3.1).  Experts (Gemma 4 26B-A4B, GLM-4.5, GLM-5,
// DeepSeek) and latent attention are the CPU engine's alone.
//
// The weights.  At the start every matrix goes onto the GPU:
//
//   (default)      8-bit (mlx_quantize: a scale and a bias, of the type
//                  of the file, for every 64 weights of a row); the
//                  vectors that multiply them stay f32
//   --mlx-bits B   B bits in place of 8 (2 to 6: faster, coarser)
//   --mlx-group G  a scale and a bias for every G weights (32, 64, 128):
//                  32 is closer to the file's numbers, 64 faster
//   --bf16         the values of the file (bf16); a vector becomes bf16
//                  to multiply one, as transformers computes a bf16
//                  model, and the product f32 again
//
// The embeddings and the per-layer inputs (Gemma 4 E2B and E4B) stay in
// the file: the rows of a block's tokens are read there and sent to the
// GPU, as on the CPU.  The output layer is a matrix like the others.
// The hidden states, the norms, the rotations, the attention and the
// cache of keys and values are f32 (the cache: g_max_pos positions of
// every layer that has keys and values of its own).
//
// Blocks.  The prompt runs in blocks of 512 tokens unless --batch says
// otherwise (the GPU computes a block of 512 about as fast as one of 32;
// with --trace the blocks are those of the CPU, 32).  The GPU multiplies
// a block in another order than one token, so the logits of a token
// differ a little with the block it comes in; when only the last token's
// logits are wanted (a prompt, a message), the last token runs alone
// after the others, so that an answer is the same whether the server had
// the start of its prompt in the cache or not.
//
// MLX and the bridge of lib/mlx.al (tools/mlx/alang_mlx.cpp) are linked
// into the program: tools/mlx/build.sh builds it.  A program built
// without them (dfvm-as --exec --host-stubs: Linux, FreeBSD, or a Mac
// without MLX) ends at the first call of MLX with "this host has no
// function amx_...".

import "lib/mlx.al"

let g_mx_bits: i64 = 8      // the bits of a weight on the GPU; 16: the file's (--bf16)
let g_mx_group: i64 = 64    // the weights of a scale (--mlx-group)

// === The model on the GPU ===

// A matrix of the model (an entry of g_mats, team.al) on the GPU: the
// file's values, turned over (a view: cols rows of rows), or in fewer
// bits.
struct MxMat {
    w: MlxArray,        // [cols, rows]: x w is the product (--bf16)
    q: MlxQuant,        // the weights in g_mx_bits (q.w.id 0: none)
    ty: i64,            // MLX_*: the type of w, which a vector takes to multiply it
    made: i64           // 1 when it is on the GPU
}

// A layer's vectors (f32, id 0: none) and the caches of its keys and
// values: [1, nkv, g_max_pos, hd] (id 0 for a layer that takes them from
// layer kv_src).
struct MxLayer {
    n_att_in: MlxArray,
    n_att_out: MlxArray,
    n_ffn_in: MlxArray,
    n_ffn_out: MlxArray,
    q_norm: MlxArray,
    k_norm: MlxArray,
    n_ple: MlxArray,
    q_bias: MlxArray,
    k_bias: MlxArray,
    v_bias: MlxArray,
    o_bias: MlxArray,
    scalar: MlxArray,   // the layer's scalar, f32 (when it is not 1)
    kc: MlxArray,
    vc: MlxArray
}

// A rotation of positions (g_ropes) as MLX turns heads: the first dims
// values of a head, the pairs (i, i + dims / 2), or (2i, 2i + 1) when
// traditional, pair i by the position over freqs[i].
struct MxRope {
    dims: i64,
    traditional: bool,
    freqs: MlxArray     // dims / 2 numbers, f32
}

let g_mxm: [MxMat]          // by the number of the matrix in g_mats
let g_mxl: [MxLayer]
let g_mxr: [MxRope]         // by the number of the rotation in g_ropes
let g_mx_final: MlxArray    // the last norm
let g_mx_ple_norm: MlxArray // per_layer_projection_norm (g_pd > 0)
let g_mx_bytes: i64 = 0     // the bytes of the matrices on the GPU

// The buffers of a block, on the CPU: its embeddings, the per-layer
// inputs of its tokens, the window of its local layers (a mask), and what
// the GPU answers.
let g_mx_x: [f32]
let g_mx_pt: [f32]
let g_mx_mask: [u8]
let g_mx_best: [i32]
let g_mx_top: [f32]

// Room for the numbers of shapes, starts and stops of the calls of MLX
// (a slice literal would be new memory each time).
let g_mx_a: [i64]
let g_mx_b: [i64]

// The arrays a block computes at the end: the caches and the answers.
let g_mx_out: [MlxArray]

// === Shapes ===

fn mx_reshape2(a: MlxArray, d0: i64, d1: i64) (r: MlxArray) {
    mut g_mx_a[0] = d0
    mut g_mx_a[1] = d1
    mut r = a.reshape(g_mx_a[..2])
}

fn mx_reshape3(a: MlxArray, d0: i64, d1: i64, d2: i64) (r: MlxArray) {
    mut g_mx_a[0] = d0
    mut g_mx_a[1] = d1
    mut g_mx_a[2] = d2
    mut r = a.reshape(g_mx_a[..3])
}

fn mx_reshape4(a: MlxArray, d0: i64, d1: i64, d2: i64, d3: i64) (r: MlxArray) {
    mut g_mx_a[0] = d0
    mut g_mx_a[1] = d1
    mut g_mx_a[2] = d2
    mut g_mx_a[3] = d3
    mut r = a.reshape(g_mx_a[..4])
}

// [B, T, H, D] as [B, H, T, D], and back.
fn mx_swap12(a: MlxArray) (r: MlxArray) {
    mut g_mx_a[0] = 0
    mut g_mx_a[1] = 2
    mut g_mx_a[2] = 1
    mut g_mx_a[3] = 3
    mut r = a.transpose(g_mx_a[..4])
}

// The rows lo .. hi of a matrix of cols columns.
fn mx_rows(a: MlxArray, lo: i64, hi: i64, cols: i64) (r: MlxArray) {
    mut g_mx_a[0] = lo
    mut g_mx_a[1] = 0
    mut g_mx_b[0] = hi
    mut g_mx_b[1] = cols
    mut r = a.slice(g_mx_a[..2], g_mx_b[..2])
}

// The positions lo .. hi of a cache [1, nkv, P, hd].
fn mx_positions(c: MlxArray, nkv: i64, lo: i64, hi: i64, hd: i64) (r: MlxArray) {
    mut g_mx_a[0] = 0
    mut g_mx_a[1] = 0
    mut g_mx_a[2] = lo
    mut g_mx_a[3] = 0
    mut g_mx_b[0] = 1
    mut g_mx_b[1] = nkv
    mut g_mx_b[2] = hi
    mut g_mx_b[3] = hd
    mut r = c.slice(g_mx_a[..4], g_mx_b[..4])
}

// The cache c with the positions pos .. pos + T of u [1, nkv, T, hd]: a
// new array that takes the place of c (c's handle is freed, so that the
// new one may take its memory).
fn mx_cache_put(c: MlxArray, u: MlxArray, nkv: i64, pos: i64, n: i64, hd: i64) (r: MlxArray) {
    mut g_mx_a[0] = 0
    mut g_mx_a[1] = 0
    mut g_mx_a[2] = pos
    mut g_mx_a[3] = 0
    mut g_mx_b[0] = 1
    mut g_mx_b[1] = nkv
    mut g_mx_b[2] = pos + n
    mut g_mx_b[3] = hd
    mut r = c.slice_update(u, g_mx_a[..4], g_mx_b[..4])
    c.free()
    mut r = r.keep()
}

// The array 0: none.
fn mx_none() (r: MlxArray) {
    mut r = MlxArray { id: 0 }
}

// Stop with the reason of MLX when an array is not there.
fn mx_need(a: MlxArray, what: string) (r: MlxArray) {
    if !a.ok() {
        let k = put_str(2, be_name())
        mut k = put_str(2, ": ")
        mut k = put_str(2, what)
        mut k = put_str(2, ": ")
        mut k = fail_bare(mlx_error())
    }
    mut r = a
}

// === The weights onto the GPU ===

// The MLX type of a type of the file.
fn mx_type(ty: i64) (t: i64) {
    if ty == ST_BF16 {
        mut t = MLX_BF16
    } else if ty == ST_F32 {
        mut t = MLX_F32
    } else if ty == ST_F16 {
        mut t = MLX_F16
    } else {
        mut t = -1
        let k = fail("the MLX backend reads matrices of bf16, f16 and f32 (not fp8): --backend cpu")
    }
}

// Matrix m (g_mats) onto the GPU, unless it is there.
fn mx_mat(m: i64) {
    if m <= 0 || m >= g_nmats {
        let k = fail("no such matrix")
    }
    if g_mxm[m].made == 1 {
        return
    }
    let rows = g_mats[m].rows
    let cols = g_mats[m].cols
    let ty = g_mats[m].ty
    let t = mx_type(ty)
    let bytes = rows * cols * st_type_bytes(ty)
    mut g_mx_a[0] = rows
    mut g_mx_a[1] = cols
    let w = mx_need(mlx_from_bytes(view([u8], g_mats[m].src, bytes), g_mx_a[..2], t), "a matrix onto the GPU")
    mut g_mxm[m].ty = t
    if g_mx_bits < 16 && cols % g_mx_group == 0 {
        let q = mlx_quantize(w, g_mx_group, g_mx_bits)
        if !q.ok() {
            let k = mx_need(mx_none(), "a matrix in fewer bits")
        }
        let parts = q.parts()
        if !mlx_eval_all(parts) {
            let k = mx_need(mx_none(), "a matrix in fewer bits")
        }
        free(parts)
        w.free()
        mut g_mxm[m].q = q.keep()
        // the packed weights, and a scale and a bias for every group
        mut g_mx_bytes = g_mx_bytes + rows * cols * g_mx_bits / 8 + 2 * rows * (cols / g_mx_group) * st_type_bytes(ty)
    } else {
        if !w.eval() {
            let k = mx_need(mx_none(), "a matrix onto the GPU")
        }
        mut g_mxm[m].w = w.transpose(g_mx_b[..0]).keep()
        w.free()
        mut g_mx_bytes = g_mx_bytes + bytes
    }
    mut g_mxm[m].made = 1
}

// n f32 at addr (a vector of the model: a norm's weights, a bias) on the
// GPU; addr 0: none.
fn mx_vec(addr: i64, n: i64) (r: MlxArray) {
    mut r = mx_none()
    if addr != 0 {
        mut g_mx_a[0] = n
        mut r = mx_need(mlx_array(view([f32], addr, n), g_mx_a[..1]), "a vector onto the GPU").keep()
    }
}

// x times matrix m: x [T, cols] (f32) to [T, rows] (f32).
fn mx_lin(x: MlxArray, m: i64) (r: MlxArray) {
    if g_mxm[m].q.w.id != 0 {
        mut r = x.qmatmul(g_mxm[m].q)
    } else {
        let t = g_mxm[m].ty
        if t == MLX_F32 {
            mut r = x.matmul(g_mxm[m].w)
        } else {
            mut r = x.as_type(t).matmul(g_mxm[m].w).as_type(MLX_F32)
        }
    }
}

// The rotations of g_ropes as MLX makes them.
fn mx_ropes() {
    mut g_mxr = make([MxRope], g_nropes + 1)
    let zero: f64 = 0.0
    let inf: f64 = 1.0 / zero
    for s in 0..g_nropes {
        let half = g_ropes[s].half
        let n = half
        let trad = true
        if g_ropes[s].kind == ROPE_SPLIT {
            // pair i is (i, i + fh): MLX turns (i, i + dims / 2) of the
            // first dims, so dims is 2 fh, and the pairs from half on do
            // not turn
            mut n = g_ropes[s].fh
            mut trad = false
        }
        let f = make([f32], n)
        for i in 0..n {
            let freq: f64 = 0.0
            if i < half {
                if g_ropes[s].freqs != 0 {
                    mut freq = view([f64], g_ropes[s].freqs, half)[i]
                } else {
                    let fi: f64 = i
                    mut freq = exp64(0.0 - fi / g_ropes[s].den * g_ropes[s].ln_theta)
                }
            }
            // MLX divides the position by its numbers
            if freq == 0.0 {
                mut f[i] = inf
            } else {
                mut f[i] = 1.0 / freq
            }
        }
        mut g_mx_a[0] = n
        let fa = mx_need(mlx_array(f, g_mx_a[..1]), "the rotations").keep()
        mut g_mxr[s] = MxRope { dims: 2 * n, traditional: trad, freqs: fa }
        free(f)
    }
}

// The heads x [1, H, T, hd] of the block at pos turned by rotation s.
fn mx_rope(x: MlxArray, s: i64, pos: i64) (r: MlxArray) {
    mut r = x.rope_freqs(g_mxr[s].dims, g_mxr[s].traditional, 1.0, pos, g_mxr[s].freqs)
}

// Stop unless the engine runs the model: every layer of attention per
// head and an MLP.
fn mx_check_model() {
    for li in 0..g_nl {
        if g_layers[li].att != ATT_STD {
            let k = fail("the MLX backend does not run latent attention (GLM-5, DeepSeek): --backend cpu")
        }
        if g_layers[li].ffn != FFN_MLP {
            let k = fail("the MLX backend does not run experts (Gemma 4 26B-A4B, GLM-4.5, GLM-5, DeepSeek): --backend cpu")
        }
        let nkv = g_layers[li].nkv
        if nkv < 1 || g_nh % nkv != 0 {
            let k = fail("the key heads do not divide the query heads")
        }
    }
    if g_act != ACT_GELU && g_act != ACT_SILU {
        let k = fail("an activation the MLX backend does not have")
    }
}

// The backend's start (be_start, backend.al) on the GPU: read the model
// (model_read), put its weights onto the GPU, make the caches, and say
// so; returns the path of the model's file.
fn mlxe_start(model: i64, lrows: i64, t0: i64) (r: i64) {
    if __target_os() != 0 {
        mut r = fail("the MLX backend runs on macOS with Apple silicon: --backend cpu")
    }
    // the first call of MLX: in a program built without it, the end
    if !mlx_gpu() {
        mut r = fail("MLX has no GPU here (Metal)")
    }
    let file = model_read(model)
    mx_check_model()
    // freed buffers that MLX keeps for the next arrays: 1 GiB at most
    let old = mlx_set_cache_limit(1073741824)
    if g_q8 == 0 {
        mut g_mx_bits = 16
    }
    if g_mx_bits < 16 && g_mx_bits != 2 && g_mx_bits != 3 && g_mx_bits != 4 && g_mx_bits != 5 && g_mx_bits != 6 && g_mx_bits != 8 {
        mut r = fail("--mlx-bits takes 2, 3, 4, 5, 6 or 8")
    }
    // a prompt in blocks of 512, but with --trace in those of the CPU
    if g_bmax_set == 0 && lrows == 1 {
        mut g_bmax = 512
    }
    if lrows > g_bmax {
        mut lrows = g_bmax
    }
    mut g_logits = f32s(lrows * g_vocab)
    mut g_bout = make([i64], g_bmax)
    mut g_btop = make([i64], g_bmax)
    mut g_one = make([i64], 1)
    mut g_mx_x = f32s(g_bmax * g_h)
    if g_pd > 0 {
        mut g_mx_pt = f32s(g_bmax * g_nl * g_pd)
    }
    mut g_mx_best = make([i32], g_bmax)
    mut g_mx_top = f32s(g_bmax)
    mut g_mx_a = make([i64], 8)
    mut g_mx_b = make([i64], 8)
    mut g_mx_out = make([MlxArray], 2 * g_nl + 4)

    // the weights
    mut g_mxm = make([MxMat], g_nmats + 1)
    mut g_mxl = make([MxLayer], g_nl)
    for li in 0..g_nl {
        let ly = g_layers[li]
        let hd = ly.hd
        let nkv = ly.nkv
        mx_mat(ly.q)
        mx_mat(ly.o)
        if ly.shared == 0 {
            mx_mat(ly.k)
            if ly.k_eq_v == 0 {
                mx_mat(ly.v)
            }
        }
        mx_mat(ly.gate)
        mx_mat(ly.up)
        mx_mat(ly.down)
        if ly.ple_gate != 0 {
            mx_mat(ly.ple_gate)
            mx_mat(ly.ple_proj)
        }
        mut g_mxl[li].n_att_in = mx_vec(ly.n_att_in, g_h)
        mut g_mxl[li].n_att_out = mx_vec(ly.n_att_out, g_h)
        mut g_mxl[li].n_ffn_in = mx_vec(ly.n_ffn_in, g_h)
        mut g_mxl[li].n_ffn_out = mx_vec(ly.n_ffn_out, g_h)
        mut g_mxl[li].n_ple = mx_vec(ly.n_ple, g_h)
        if ly.head_norm == 1 {
            mut g_mxl[li].q_norm = mx_vec(ly.q_norm, hd)
            mut g_mxl[li].k_norm = mx_vec(ly.k_norm, hd)
        }
        mut g_mxl[li].q_bias = mx_vec(ly.q_bias, g_nh * hd)
        mut g_mxl[li].k_bias = mx_vec(ly.k_bias, nkv * hd)
        mut g_mxl[li].v_bias = mx_vec(ly.v_bias, nkv * hd)
        mut g_mxl[li].o_bias = mx_vec(ly.o_bias, g_h)
        if ly.scalar != 1.0 {
            mut g_mxl[li].scalar = mx_need(mlx_scalar(ly.scalar), "a scalar onto the GPU").keep()
        }
        if ly.shared == 0 {
            mut g_mx_a[0] = 1
            mut g_mx_a[1] = nkv
            mut g_mx_a[2] = g_max_pos
            mut g_mx_a[3] = hd
            mut g_mxl[li].kc = mx_need(mlx_zeros(g_mx_a[..4]), "the cache of keys (--max-pos)").keep()
            mut g_mxl[li].vc = mx_need(mlx_zeros(g_mx_a[..4]), "the cache of values (--max-pos)").keep()
        }
    }
    mx_mat(g_head)
    if g_pd > 0 {
        mx_mat(g_ple_proj)
        mut g_mx_ple_norm = mx_vec(g_ple_norm, g_pd)
    }
    mut g_mx_final = mx_vec(g_final_norm, g_h)
    mx_ropes()
    // the caches, all at once
    let n = 0
    for li in 0..g_nl {
        if g_mxl[li].kc.id != 0 {
            mut g_mx_out[n] = g_mxl[li].kc
            mut g_mx_out[n + 1] = g_mxl[li].vc
            mut n = n + 2
        }
    }
    if !mlx_eval_all(g_mx_out[..n]) {
        let k = mx_need(mx_none(), "the caches of keys and values (--max-pos)")
    }
    mlx_clear_cache()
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
    mut r = put_str(2, mlx_device_name())
    mut r = put_str(2, ", MLX ")
    mut r = put_str(2, mlx_version())
    mut r = put_str(2, "); ready in ")
    let ms: f64 = (t1 - t0) / 1000000.0
    mut r = put_fixed1(2, ms)
    mut r = put_str(2, " ms (")
    if g_mx_bits < 16 {
        mut r = put_num(2, g_mx_bits)
        mut r = put_str(2, "-bit weights: ")
    } else {
        mut r = put_str(2, "the weights of the file: ")
    }
    mut r = put_num(2, g_mx_bytes / 1048576)
    mut r = put_str(2, " MiB; ")
    mut r = put_num(2, mlx_memory() / 1048576)
    mut r = put_str(2, " MiB of the GPU's memory in all)\n")
    mut r = file
}

// === A block of tokens ===

// The per-layer inputs of the block's tokens toks (Gemma 4 E2B and E4B):
// [T, nl, pd], from x [T, h], their embeddings.
fn mx_per_layer_inputs(toks: [i64], x: MlxArray) (r: MlxArray) {
    let n = toks.len
    let w = g_nl * g_pd
    for b in 0..n {
        let pt = tv(g_mx_pt, b, w, w)
        let k = embed_row(pt, g_ple_embed, g_ple_embed_ty, toks[b])
        mut k = v_scale(pt, pt, g_ple_embed_scale)
    }
    let tok = mx_reshape3(mx_upload(g_mx_pt[..n * w], n, w), n, g_nl, g_pd)
    let ctx = mx_lin(x, g_ple_proj).mul_s(g_ple_proj_scale)
    mut ctx = mx_reshape3(ctx, n, g_nl, g_pd).rms_norm(g_mx_ple_norm, g_eps)
    mut r = ctx.add(tok).mul_s(g_ple_in_scale)
}

// An array of the n values f of the CPU in the given shape.
fn mx_upload(f: [f32], d0: i64, d1: i64) (r: MlxArray) {
    mut g_mx_a[0] = d0
    mut g_mx_a[1] = d1
    mut r = mlx_array(f, g_mx_a[..2])
}

// The window of the local layers for the block of n tokens at pos, whose
// keys are the positions lo .. pos + n: true where token t sees the key.
fn mx_window_mask(n: i64, pos: i64, lo: i64) (r: MlxArray) {
    let len = pos + n - lo
    if g_mx_mask.len < n * len {
        if g_mx_mask.len > 0 {
            free(g_mx_mask)
        }
        mut g_mx_mask = make([u8], n * len)
    }
    for t in 0..n {
        let q = pos + t
        for j in 0..len {
            let kp = lo + j
            let see: u8 = 0
            if kp <= q && q - kp < g_window {
                mut see = 1
            }
            mut g_mx_mask[t * len + j] = see
        }
    }
    mut g_mx_a[0] = n
    mut g_mx_a[1] = len
    mut r = mlx_from_bytes(g_mx_mask[..n * len], g_mx_a[..2], MLX_BOOL)
}

// The attention of layer li for the block's n tokens at pos: x [n, h]
// in, the new x out.  wmask: the window's mask (id 0: none needed).
fn mx_attention(li: i64, x: MlxArray, n: i64, pos: i64, wmask: MlxArray) (r: MlxArray) {
    let ly = g_layers[li]
    let hd = ly.hd
    let nkv = ly.nkv
    let xn = x.rms_norm(g_mxl[li].n_att_in, g_eps)
    let q = mx_lin(xn, ly.q)
    if g_mxl[li].q_bias.id != 0 {
        mut q = q.add(g_mxl[li].q_bias)
    }
    mut q = mx_reshape4(q, 1, n, g_nh, hd)
    if ly.head_norm == 1 {
        mut q = q.rms_norm(g_mxl[li].q_norm, g_eps)
    }
    mut q = mx_rope(mx_swap12(q), ly.rope, pos)
    if ly.shared == 0 {
        let k = mx_lin(xn, ly.k)
        if g_mxl[li].k_bias.id != 0 {
            mut k = k.add(g_mxl[li].k_bias)
        }
        let v = k
        if ly.k_eq_v == 0 {
            mut v = mx_lin(xn, ly.v)
            if g_mxl[li].v_bias.id != 0 {
                mut v = v.add(g_mxl[li].v_bias)
            }
        }
        mut k = mx_reshape4(k, 1, n, nkv, hd)
        if ly.head_norm == 1 {
            mut k = k.rms_norm(g_mxl[li].k_norm, g_eps)
        }
        mut k = mx_rope(mx_swap12(k), ly.rope, pos)
        mut v = mx_reshape4(v, 1, n, nkv, hd)
        if ly.v_norm == 1 {
            mut v = v.rms_norm(mx_none(), g_eps)
        }
        mut v = mx_swap12(v)
        mut g_mxl[li].kc = mx_cache_put(g_mxl[li].kc, k, nkv, pos, n, hd)
        mut g_mxl[li].vc = mx_cache_put(g_mxl[li].vc, v, nkv, pos, n, hd)
    }
    // the keys the block sees: all up to its last token, or the window
    let src = ly.kv_src
    let lo = 0
    if ly.full == 0 && pos >= g_window {
        mut lo = pos - g_window + 1
    }
    let keys = mx_positions(g_mxl[src].kc, nkv, lo, pos + n, hd)
    let vals = mx_positions(g_mxl[src].vc, nkv, lo, pos + n, hd)
    let a = mx_none()
    if n == 1 {
        mut a = mlx_sdpa(q, keys, vals, ly.att_scale, mx_none())
    } else if ly.full == 0 && wmask.id != 0 {
        mut a = mlx_sdpa(q, keys, vals, ly.att_scale, wmask)
    } else {
        mut a = mlx_sdpa_causal(q, keys, vals, ly.att_scale)
    }
    mut a = mx_reshape2(mx_swap12(a), n, g_nh * hd)
    let o = mx_lin(a, ly.o)
    if g_mxl[li].o_bias.id != 0 {
        mut o = o.add(g_mxl[li].o_bias)
    }
    if g_mxl[li].n_att_out.id != 0 {
        mut o = o.rms_norm(g_mxl[li].n_att_out, g_eps)
    }
    mut r = x.add(o)
}

// act(g) * u: the middle of an MLP.
fn mx_gated(g: MlxArray, u: MlxArray) (r: MlxArray) {
    if g_act == ACT_GELU {
        mut r = g.geglu(u)
    } else {
        mut r = g.swiglu(u)
    }
}

// Layer li for the block: x in, the new x out.  ple: the per-layer
// inputs [n, nl, pd] (id 0: none).
fn mx_layer(li: i64, x: MlxArray, n: i64, pos: i64, wmask: MlxArray, ple: MlxArray) (r: MlxArray) {
    let ly = g_layers[li]
    let y = mx_attention(li, x, n, pos, wmask)
    let xn = y.rms_norm(g_mxl[li].n_ffn_in, g_eps)
    let mid = mx_gated(mx_lin(xn, ly.gate), mx_lin(xn, ly.up))
    let d = mx_lin(mid, ly.down)
    if g_mxl[li].n_ffn_out.id != 0 {
        mut d = d.rms_norm(g_mxl[li].n_ffn_out, g_eps)
    }
    mut y = y.add(d)
    if ly.ple_gate != 0 {
        mut g_mx_a[0] = 0
        mut g_mx_a[1] = li
        mut g_mx_a[2] = 0
        mut g_mx_b[0] = n
        mut g_mx_b[1] = li + 1
        mut g_mx_b[2] = g_pd
        let pin = mx_reshape2(ple.slice(g_mx_a[..3], g_mx_b[..3]), n, g_pd)
        let pg = mx_lin(y, ly.ple_gate).geglu(pin)
        let p = mx_lin(pg, ly.ple_proj).rms_norm(g_mxl[li].n_ple, g_eps)
        mut y = y.add(p)
    }
    if ly.scalar != 1.0 {
        mut y = y.mul(g_mxl[li].scalar)
    }
    mut r = y
}

// The block toks at pos through every layer.  lf < 0: only the caches;
// else the logits of the tokens from lf on: g_bout[at + b] and g_btop[at +
// b] for token b, and the logits of the last token as row lrow of
// g_logits.
fn mx_run(toks: [i64], pos: i64, lf: i64, at: i64, lrow: i64) {
    let n = toks.len
    let mark = mlx_mark()
    for b in 0..n {
        let row = tv(g_mx_x, b, g_h, g_h)
        let k = embed_row(row, g_embed, g_embed_ty, toks[b])
        if g_embed_scale != 1.0 {
            mut k = v_scale(row, row, g_embed_scale)
        }
    }
    let x = mx_upload(g_mx_x[..n * g_h], n, g_h)
    let ple = mx_none()
    if g_pd > 0 {
        mut ple = mx_per_layer_inputs(toks, x)
    }
    // the window, when a local layer's keys reach beyond it
    let wmask = mx_none()
    if n > 1 && pos + n > g_window {
        let lo = 0
        if pos >= g_window {
            mut lo = pos - g_window + 1
        }
        let any = 0
        for li in 0..g_nl {
            if g_layers[li].full == 0 {
                mut any = 1
            }
        }
        if any == 1 {
            mut wmask = mx_window_mask(n, pos, lo)
        }
    }
    for li in 0..g_nl {
        mut x = mx_layer(li, x, n, pos, wmask, ple)
    }
    // the caches, and the answers
    let ne = 0
    for li in 0..g_nl {
        if g_mxl[li].kc.id != 0 {
            mut g_mx_out[ne] = g_mxl[li].kc
            mut g_mx_out[ne + 1] = g_mxl[li].vc
            mut ne = ne + 2
        }
    }
    if lf < 0 {
        if !mlx_eval_all(g_mx_out[..ne]) {
            let k = mx_need(mx_none(), "the forward pass")
        }
        let k = mlx_release(mark)
        return
    }
    let rows = n - lf
    let xn = x.rms_norm(g_mx_final, g_eps)
    if lf > 0 {
        mut xn = mx_rows(xn, lf, n, g_h)
    }
    let lg = mx_lin(xn, g_head)
    if g_softcap > 0.0 {
        mut lg = lg.mul_s(1.0 / g_softcap).tanh().mul_s(g_softcap)
    }
    let best = lg.argmax(-1)
    let top = lg.reduce(MLX_MAX, -1, false)
    let last = mx_rows(lg, rows - 1, rows, g_vocab)
    mut g_mx_out[ne] = best
    mut g_mx_out[ne + 1] = top
    mut g_mx_out[ne + 2] = last
    if !mlx_eval_all(g_mx_out[..ne + 3]) {
        let k = mx_need(mx_none(), "the forward pass")
    }
    let nb = best.read_i32(g_mx_best[..rows])
    let nt = top.read(g_mx_top[..rows])
    let nl = last.read(g_logits[lrow * g_vocab..(lrow + 1) * g_vocab])
    if nb != rows || nt != rows || nl != g_vocab {
        let k = mx_need(mx_none(), "the logits")
    }
    for b in 0..rows {
        mut g_bout[at + lf + b] = i64(g_mx_best[b])
        let t: f64 = g_mx_top[b]
        mut g_btop[at + lf + b] = __f2i(t * 1000000.0)
    }
    let k = mlx_release(mark)
}

// The backend's forward pass (be_forward, backend.al) on the GPU.
fn mlxe_forward(toks: [i64], pos: i64, lf: i64) (r: i64) {
    let n = toks.len
    if n < 1 || n > g_bmax || lf < 0 || lf >= n {
        mut r = fail("a block of tokens does not fit")
    }
    if pos < 0 || pos + n > g_max_pos {
        mut r = fail("the positions do not fit into --max-pos")
    }
    if lf == n - 1 && n > 1 {
        // the cache for all but the last, then the last alone
        mx_run(toks[..n - 1], pos, -1, 0, 0)
        mx_run(toks[n - 1..], pos + n - 1, 0, n - 1, 0)
    } else {
        mx_run(toks, pos, lf, 0, n - 1 - lf)
    }
    mut r = g_bout[n - 1]
}

// 1 when the text at a starts with s.
fn arg_starts(a: i64, s: string) (r: i64) {
    mut r = 1
    let i = 0
    while __byte_load(s, i) != 0 {
        if __byte_load(a, i) != __byte_load(s, i) {
            mut r = 0
            return
        }
        mut i = i + 1
    }
}

// The engine's own options (be_option, backend.al); --bf16 is the CPU
// engine's (g_q8), and means the weights of the file here too.
fn mlxe_option(a: i64, v: i64) (r: i64) {
    mut r = 0
    if arg_is(a, "--mlx-bits") == 1 {
        mut g_mx_bits = arg_num(v)
        mut r = 2
    } else if arg_is(a, "--mlx-group") == 1 {
        mut g_mx_group = arg_num(v)
        if g_mx_group != 32 && g_mx_group != 64 && g_mx_group != 128 {
            mut r = fail("--mlx-group takes 32, 64 or 128")
        }
        mut r = 2
    }
}

fn mlxe_usage() (r: string) {
    mut r = " [--mlx-bits B] [--mlx-group G]"
}
