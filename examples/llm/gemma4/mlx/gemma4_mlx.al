// Gemma 4 E2B and E4B on Apple's GPU through MLX: a program of the LLM
// library (lib/llm) whose backend is the MLX bridge
// (mlx_bridge.cpp, mlx_bridge.h).
//
//   gemma4_mlx MODEL [--tokens N] [--prompt T,T,...] [--batch B]
//              [--max-pos P] [--trace]
//   gemma4_mlx MODEL --chat [--system TEXT] [--reply N] ...
//   gemma4_mlx MODEL --serve [--host H]... [--port P] ...
//   gemma4_mlx --tokenizer FILE --encode TEXTS | --decode
//
// The command line is gemma4_fast's (examples/llm/gemma4/cpu), the
// library's: the options, the tokenizer, the chat, the server, the
// sampling and the output are the same code.  This file is the backend:
// be_start reads the model with the bridge, be_forward runs a block of
// tokens on the GPU.  gemma4_fast's own options (--bf16,
// --alang-kernels, --workers, --block-kib, --shared) are taken and
// change nothing, so that one program can take the other's place.
//
// examples/llm/gemma4/mlx/build.sh compiles it with the self-hosting compiler,
// assembles it into an object file (dfvm-as --object) and links it with
// the bridge.  The program is DFVM machine code, which passes arguments
// on its stack; the shims of dfvm_shims.s load them into the registers of
// the C functions.  Every argument is an i64 (a slice passes its .ptr).

import "lib/llm/llm.al"
import "lib/llm/gemma4_turns.al"

extern fn gm_load(model: i64, max_pos: i64) (r: i64) needs(mlx)
extern fn gm_dims(out: i64) (r: i64) needs(mlx)
extern fn gm_model_file() (r: i64) needs(mlx)
extern fn gm_forward_rows(ids: i64, n: i64, pos: i64, first: i64, out: i64, top: i64, last: i64) (r: i64) needs(mlx)

fn be_name() (r: string) {
    mut r = "gemma4_mlx"
}

// gemma4_fast's options, which do not apply here: the weights stay bf16
// on the GPU, and the model's config.json says which layers share keys
// and values.
fn be_option(a: i64, v: i64) (r: i64) {
    mut r = 0
    if arg_is(a, "--bf16") == 1 || arg_is(a, "--alang-kernels") == 1 {
        mut r = 1
    }
    if arg_is(a, "--workers") == 1 || arg_is(a, "--block-kib") == 1 || arg_is(a, "--shared") == 1 {
        mut r = 2
    }
}

fn be_usage() (r: string) {
    mut r = ""
}

// The backend's start (lib/llm/backend.al).  MODEL is a
// model.safetensors, its folder or a Hugging Face id in the local cache;
// returns the path of the file.  The GPU's cache of keys and values has
// room for g_max_pos positions.  A block is 512 tokens unless --batch
// says otherwise: the GPU reads a block of 512 about as fast as one of
// 32.  Only the last token's logits come back (g_logits), whatever lrows.
fn be_start(model: i64, lrows: i64, t0: i64) (r: i64) {
    if gm_load(model, g_max_pos) != 0 {
        mut r = fail("cannot read the model")
    }
    if g_bmax_set == 0 {
        mut g_bmax = 512
    }
    // layers, hidden, heads, kv heads, vocabulary, shared layers,
    // positions, MiB of the GPU's memory
    let d: [i64] = make([i64], 8)
    mut r = gm_dims(d.ptr)
    mut g_vocab = d[4]
    mut g_logits = f32s(g_vocab)
    mut g_bout = make([i64], g_bmax)
    mut g_btop = make([i64], g_bmax)
    mut g_one = make([i64], 1)
    let t1: i64 = __clock_ns()

    mut r = put_str(2, be_name())
    mut r = put_str(2, ": ")
    mut r = put_num(2, d[0])
    mut r = put_str(2, " layers, hidden ")
    mut r = put_num(2, d[1])
    mut r = put_str(2, ", heads ")
    mut r = put_num(2, d[2])
    mut r = put_str(2, "/")
    mut r = put_num(2, d[3])
    mut r = put_str(2, ", vocabulary ")
    mut r = put_num(2, g_vocab)
    mut r = put_str(2, ", ")
    mut r = put_num(2, d[5])
    mut r = put_str(2, " shared layers, on the GPU; ready in ")
    let ms: f64 = (t1 - t0) / 1000000.0
    mut r = put_fixed1(2, ms)
    mut r = put_str(2, " ms (bf16 weights: ")
    mut r = put_num(2, d[7])
    mut r = put_str(2, " MiB of the GPU's memory)\n")
    mut r = gm_model_file()
}

// The backend's forward pass (lib/llm/backend.al): the block toks at
// position pos.  g_bout and g_btop get the token after each token from lf
// on and its logit times 10^6 (as gemma4_fast computes them), g_logits
// the logits after the last token.
//
// The GPU multiplies a block of one token in another order than a longer
// block, so the logits of a token differ a little with the block it comes
// in; the CPU gives every token the bits it gets alone.  When only the
// last token's logits are wanted (a prompt, a message), that token runs
// alone after the others: an answer is then the same whether the cache
// had the start of its prompt (--serve runs only the rest) or not, and
// the same seed gives the same answer.
fn be_forward(toks: [i64], pos: i64, lf: i64) (r: i64) {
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
