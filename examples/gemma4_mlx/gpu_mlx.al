// The GPU of gemma4_fast.al: Apple's GPU, through MLX.  The program is
// gemma4_mlx.
//
// examples/gemma4_mlx/build.sh compiles examples/gemma4_cpu/fast/gemma4_fast.al
// with this file in place of its last import (gpu_none.al), assembles it
// into an object file and links it with the MLX bridge (mlx_bridge.cpp,
// mlx_bridge.h).  The functions below are all that differs: the options,
// the tokenizer, the chat, the server, the sampling and the output are
// gemma4_fast's.
//
// The code of the program is DFVM machine code, which passes arguments on
// its stack; the shims of dfvm_shims.s load them into the registers of
// the C functions.  Every argument is an i64 (a slice passes its .ptr).

extern fn gm_load(model: i64, max_pos: i64) (r: i64)
extern fn gm_dims(out: i64) (r: i64)
extern fn gm_model_file() (r: i64)
extern fn gm_forward_rows(ids: i64, n: i64, pos: i64, first: i64, out: i64, top: i64, last: i64) (r: i64)

fn prog_name() (r: i64) {
    mut r = "gemma4_mlx"
}

fn gpu_on() (r: i64) {
    mut r = 1
}

// MODEL is a model.safetensors, its folder or a Hugging Face id in the
// local cache.  The GPU's cache of keys and values has room for g_max_pos
// positions.  A block is 512 tokens unless --batch says otherwise: the
// GPU reads a block of 512 about as fast as one of 32.  --bf16,
// --alang-kernels, --workers, --block-kib and --shared do not apply: the
// weights stay bf16 on the GPU, and the model's config.json says which
// layers share keys and values.
fn gpu_start(model: i64, t0: i64) (r: i64) {
    if gm_load(model, g_max_pos) != 0 {
        mut r = fail("cannot read the model")
    }
    if g_bmax_set == 0 {
        mut g_bmax = 512
    }
    let d: [i64] = make([i64], 8)
    mut r = gm_dims(d.ptr)
    mut g_nl = d[0]
    mut g_h = d[1]
    mut g_nh = d[2]
    mut g_nkv = d[3]
    mut g_vocab = d[4]
    mut g_nshared = d[5]
    mut g_logits = f32s(g_vocab)
    mut g_bout = make([i64], g_bmax)
    mut g_btop = make([i64], g_bmax)
    mut g_one = make([i64], 1)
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
    mut r = put_str(2, " shared layers, on the GPU; ready in ")
    let ms: f64 = (t1 - t0) / 1000000.0
    mut r = put_fixed1(2, ms)
    mut r = put_str(2, " ms (bf16 weights: ")
    mut r = put_num(2, d[7])
    mut r = put_str(2, " MiB of the GPU's memory)\n")
    mut r = gm_model_file()
}

// The block toks at position pos: g_bout and g_btop get the token after
// each token from lf on and its logit times 10^6 (as forward_cpu computes
// them), g_logits the logits after the last token.
//
// The GPU multiplies a block of one token in another order than a longer
// block, so the logits of a token differ a little with the block it comes
// in; the CPU gives every token the bits it gets alone.  When only the
// last token's logits are wanted (a prompt, a message), that token runs
// alone after the others: an answer is then the same whether the cache
// had the start of its prompt (--serve runs only the rest) or not, and
// the same seed gives the same answer.
fn gpu_forward(toks: [i64], pos: i64, lf: i64) (r: i64) {
    let n: i64 = toks.len
    if n < 1 || n > g_bmax || lf < 0 || lf >= n {
        mut r = fail("a block of tokens does not fit")
    }
    let ok: i64 = 0
    if lf == n - 1 && n > 1 {
        // the cache for all but the last, then the last alone
        mut ok = gm_forward_rows(toks.ptr, n - 1, pos, n - 1, 0, 0, 0)
        if ok == 0 {
            mut ok = gm_forward_rows(toks[n - 1..].ptr, 1, pos + n - 1, 0, g_bout[n - 1..].ptr, g_btop[n - 1..].ptr, g_logits.ptr)
        }
    } else {
        mut ok = gm_forward_rows(toks.ptr, n, pos, lf, g_bout.ptr, g_btop.ptr, g_logits.ptr)
    }
    if ok != 0 {
        mut r = fail("the forward pass failed")
    }
    mut r = g_bout[n - 1]
}
