// Gemma-4 E2B/E4B Inference Engine — Pure alang implementation
// Forward pass implemented in alang, C helpers for math primitives
//
// Usage:
//   /tmp/gemma4_alang google/gemma-4-E2B --chat
//   /tmp/gemma4_alang google/gemma-4-E2B "Your prompt"

// === Syscalls ===
fn sys_write(fd: i64, buf: i64, len: i64) (r: i64) {
    mut r = __syscall(4, fd, buf, len)
}

// === Print helpers ===
fn print_str(s: i64) (r: i64) {
    let len: i64 = 0
    mut len = 0
    while __byte_load(s, len) != 0 {
        mut len = len + 1
    }
    mut r = sys_write(1, s, len)
}
fn print_line(s: i64) (r: i64) {
    mut r = print_str(s)
    let nl: i64 = 0
    mut nl = __cpu_str_nl()
    mut r = print_str(nl)
}
fn print_int(n: i64) (r: i64) {
    let buf: i64 = 0
    mut buf = __malloc(32)
    let i: i64 = 30
    mut i = 30
    __byte_store(buf, 30, 0)
    if n == 0 {
        __byte_store(buf, 29, 48)
        mut i = 28
    }
    while n > 0 {
        mut i = i - 1
        __byte_store(buf, i, 48 + n % 10)
        mut n = n / 10
    }
    if i == 30 {
        mut i = 29
    }
    mut r = sys_write(1, buf + i, 30 - i)
}

// === KV Cache globals ===
let g_kv_k: i64 = 0
let g_kv_v: i64 = 0
let g_kv_alloc: i64 = 0
let g_max_pos: i64 = 4096
let g_h: i64 = 0
let g_nl: i64 = 0
let g_nh: i64 = 0
let g_nkv: i64 = 0
let g_ple_d: i64 = 0
let g_vocab: i64 = 0
let g_eps: i64 = 0
let g_softcap: i64 = 0
let g_ple_input: i64 = 0

fn init_config() {
    mut g_h = __cpu_get_hidden()
    mut g_nl = __cpu_get_num_layers()
    mut g_nh = __cpu_get_num_heads()
    mut g_nkv = __cpu_get_kv_heads()
    mut g_ple_d = __cpu_get_ple_dim()
    mut g_vocab = __cpu_get_vocab_size()
    mut g_eps = __cpu_get_rms_eps()
    mut g_softcap = __cpu_get_logit_softcapping()
}

fn compute_logits(x: i64) (r: i64) {
    let norm_w: i64 = 0
    mut norm_w = __cpu_get_norm_ptr()
    let fnorm: i64 = 0
    mut fnorm = __cpu_rmsnorm_f32(x, norm_w, g_h, g_eps)
    let ci: i64 = 0
    mut ci = 0
    while ci < g_h {
        __mem_store_f32(fnorm + ci * 4, __cpu_to_bf16(__mem_load_f32(fnorm + ci * 4)))
        mut ci = ci + 1
    }
    let lm_head_w: i64 = 0
    mut lm_head_w = __cpu_get_lm_head_ptr()
    let logits: i64 = 0
    mut logits = __cpu_mm_t(fnorm, lm_head_w, g_h, g_vocab)
    let inv_sc: i64 = 0
    mut inv_sc = __cpu_inv_softcap(g_softcap)
    __cpu_scale_arr(logits, inv_sc, g_vocab)
    __cpu_tanh_f32(logits, g_vocab)
    __cpu_scale_arr(logits, g_softcap, g_vocab)
    mut r = __cpu_argmax_f32(logits, g_vocab)
}

// === PLE computation (split out to reduce function size) ===
fn compute_ple(x: i64, token_id: i64, h: i64, nl: i64, ple_d: i64, eps: i64) (r: i64) {
    let ple_embed_ptr: i64 = 0
    mut ple_embed_ptr = __cpu_get_ple_embed_ptr()
    let ple_tok: i64 = 0
    mut ple_tok = __cpu_load_embedding(ple_embed_ptr, token_id, nl * ple_d)

    let ple_proj_ptr: i64 = 0
    mut ple_proj_ptr = __cpu_get_ple_proj_ptr()
    let ple_proj_scale: i64 = 0
    mut ple_proj_scale = __cpu_get_ple_proj_scale()
    let ple_ctx: i64 = 0
    mut ple_ctx = __cpu_mm_t(x, ple_proj_ptr, h, nl * ple_d)
    __cpu_scale_arr(ple_ctx, ple_proj_scale, nl * ple_d)

    // rmsnorm each ple_ctx layer with ple_norm
    let ple_norm_ptr: i64 = 0
    mut ple_norm_ptr = __cpu_get_ple_norm_ptr()
    let ple_i: i64 = 0
    mut ple_i = 0
    while ple_i < nl {
        let lo: i64 = 0
        mut lo = ple_i * ple_d
        let normed: i64 = 0
        mut normed = __cpu_rmsnorm_f32(ple_ctx + lo * 4, ple_norm_ptr + lo * 4, ple_d, eps)
        let ci: i64 = 0
        mut ci = 0
        while ci < ple_d {
            __mem_store_f32(ple_ctx + (lo + ci) * 4, __mem_load_f32(normed + ci * 4))
            mut ci = ci + 1
        }
        mut ple_i = ple_i + 1
    }

    let ple_input_scale: i64 = 0
    mut ple_input_scale = __cpu_get_ple_input_scale()
    let ple_input: i64 = 0
    mut ple_input = __cpu_add_f32(ple_ctx, ple_tok, nl * ple_d)
    __cpu_scale_arr(ple_input, ple_input_scale, nl * ple_d)
    mut r = ple_input
}

// === Single layer computation (split out to reduce function size) ===
// compute_attention replaced by C implementation

// compute_mlp replaced by C implementation

// compute_ple_layer replaced by C implementation

fn compute_layer(x: i64, li: i64, pos: i64) (r: i64) {
    let x_attn: i64 = 0
    mut x_attn = __cpu_full_attention(x, li, pos, g_kv_k, g_kv_v, g_max_pos)
    let x_mlp: i64 = 0
    mut x_mlp = __cpu_full_mlp(x_attn, li)
    let x_ple: i64 = 0
    mut x_ple = __cpu_full_ple_layer(x_mlp, li, g_ple_input)
    mut r = x_ple
}

// === Forward pass ===
fn alang_forward(token_id: i64, pos: i64) (r: i64) {
    // 1. Embedding
    let embed_ptr: i64 = 0
    mut embed_ptr = __cpu_get_embed_ptr()
    let x: i64 = 0
    mut x = __cpu_load_embedding(embed_ptr, token_id, g_h)

    // 2. PLE
    mut g_ple_input = compute_ple(x, token_id, g_h, g_nl, g_ple_d, g_eps)

    // 3. Allocate KV cache
    if g_kv_alloc == 0 {
        mut g_kv_k = __malloc(g_nl * g_max_pos * g_nkv * 256 * 4 + 65536)
        mut g_kv_v = __malloc(g_nl * g_max_pos * g_nkv * 256 * 4 + 65536)
        mut g_kv_alloc = 1
    }

    // 4. Layer loop
    let li: i64 = 0
    mut li = 0
    while li < g_nl {
        mut x = compute_layer(x, li, pos)
        mut li = li + 1
    }

    // 5. Final norm + LM head
    mut r = compute_logits(x)
}

// === Stats ===
fn print_stats(gen: i64, elapsed_ms: i64) {
    let bo: i64 = 0
    mut bo = __cpu_str_bracket_open()
    print_str(bo)
    print_int(gen)
    let sp: i64 = 0
    mut sp = __cpu_str_sp()
    print_str(sp)
    if elapsed_ms > 0 {
        let tps: i64 = 0
        mut tps = gen * 1000 / elapsed_ms
        print_int(tps)
        let ts: i64 = 0
        mut ts = __cpu_str_tok_s()
        print_str(ts)
    }
    let bc: i64 = 0
    mut bc = __cpu_str_bracket_close()
    print_str(bc)
}

// === str_eq ===
fn str_eq(a: i64, b: i64) (r: i64) {
    let i: i64 = 0
    mut i = 0
    mut r = 1
    while __byte_load(a, i) != 0 {
        let ca: i64 = 0
        mut ca = __byte_load(a, i)
        let cb: i64 = 0
        mut cb = __byte_load(b, i)
        if ca >= 97 {
            if ca <= 122 {
                mut ca = ca - 32
            }
        }
        if cb >= 97 {
            if cb <= 122 {
                mut cb = cb - 32
            }
        }
        if ca != cb {
            mut r = 0
        }
        mut i = i + 1
    }
    if __byte_load(b, i) != 0 {
        mut r = 0
    }
}

// === Chat ===
fn run_chat(model_path: i64) (r: i64) {
    __mlx_terminal_init()
    let b1: i64 = 0
    mut b1 = __cpu_str_banner1()
    print_line(b1)
    let b2: i64 = 0
    mut b2 = __cpu_str_banner2()
    print_line(b2)
    print_line(b1)

    let hist: i64 = 0
    mut hist = __malloc(8 * 4096)
    let pos: i64 = 0
    mut pos = 0
    let gen: i64 = 0
    mut gen = 0
    let max_tok: i64 = 200
    mut max_tok = 200
    let inp: i64 = 0
    mut inp = __malloc(4096)
    let you: i64 = 0
    mut you = __cpu_str_you()
    let gem: i64 = 0
    mut gem = __cpu_str_gemma()
    let q_str: i64 = 0
    mut q_str = __cpu_str_quit()
    let e_str: i64 = 0
    mut e_str = __cpu_str_exit()
    let c_str: i64 = 0
    mut c_str = __cpu_str_clear()
    let mtype: i64 = 0
    mut mtype = __mlx_get_model_type()
    let bye: i64 = 0
    mut bye = __cpu_str_bye()

    while 1 {
        print_str(you)
        let len: i64 = 0
        mut len = __mlx_read_line(inp, 4096)
        if len < 0 {
            print_str(bye)
            mut r = 0
        }
        if str_eq(inp, q_str) == 1 {
            print_str(bye)
            mut r = 0
        }
        if str_eq(inp, e_str) == 1 {
            print_str(bye)
            mut r = 0
        }
        if str_eq(inp, c_str) == 1 {
            __mlx_reset_context()
            mut pos = 0
            mut gen = 0
        }

        // Tokenize
        let tok_n_ptr: i64 = 0
        mut tok_n_ptr = __malloc(8)
        let tokens: i64 = 0
        mut tokens = __mlx_tokenize(inp, tok_n_ptr)
        let n_tok: i64 = 0
        mut n_tok = __mem_load(tok_n_ptr)

        // Add turn tokens
        if mtype == 0 {
            __mem_store(hist + gen * 8, 105)
            mut gen = gen + 1
            let ti: i64 = 0
            mut ti = 0
            while ti < n_tok {
                __mem_store(hist + gen * 8, __mem_load(tokens + ti * 8))
                mut gen = gen + 1
                mut ti = ti + 1
            }
            __mem_store(hist + gen * 8, 106)
            mut gen = gen + 1
        } else {
            __mem_store(hist + gen * 8, 108)
            mut gen = gen + 1
            let ti: i64 = 0
            mut ti = 0
            while ti < n_tok {
                __mem_store(hist + gen * 8, __mem_load(tokens + ti * 8))
                mut gen = gen + 1
                mut ti = ti + 1
            }
            __mem_store(hist + gen * 8, 107)
            mut gen = gen + 1
        }

        // Process prompt tokens
        let pi: i64 = 0
        mut pi = pos
        while pi < gen {
            let tok: i64 = 0
            mut tok = __mem_load(hist + pi * 8)
            let lt: i64 = 0
            mut lt = alang_forward(tok, pi)
            mut pi = pi + 1
        }
        mut pos = gen

        // Generate
        print_str(gem)
        __mlx_disable_echo()
        let st: i64 = 0
        mut st = __mlx_get_time_ms()
        let ng: i64 = 0
        mut ng = 0
        while ng < max_tok {
            let lt: i64 = 0
            mut lt = alang_forward(__mem_load(hist + (gen - 1) * 8), pos)
            __mem_store(hist + gen * 8, lt)
            mut gen = gen + 1
            mut pos = pos + 1
            mut ng = ng + 1
            __mlx_detokenize(lt)
            // Check end tokens
            if lt == 107 {
                mut ng = max_tok
            }
            if lt == 106 {
                mut ng = max_tok
            }
        }
        let et: i64 = 0
        mut et = __mlx_get_time_ms()
        __mlx_restore_echo()
        print_stats(ng, et - st)
        let nl: i64 = 0
        mut nl = __cpu_str_nl()
        print_str(nl)
    }
    mut r = 0
}

fn run_single_prompt(prompt: i64) (r: i32) {
    let tok_n_ptr: i64 = 0
    mut tok_n_ptr = __malloc(8)
    let tokens: i64 = 0
    mut tokens = __mlx_tokenize(prompt, tok_n_ptr)
    let n_tok: i64 = 0
    mut n_tok = __mem_load(tok_n_ptr)
    let pt: i64 = 0
    mut pt = __cpu_str_prompt_tokens()
    print_str(pt)
    print_int(n_tok)
    let nl: i64 = 0
    mut nl = __cpu_str_nl()
    print_str(nl)
    let out_s: i64 = 0
    mut out_s = __cpu_str_output()
    print_str(out_s)

    let pos: i64 = 0
    mut pos = 0
    let ti: i64 = 0
    mut ti = 0
    while ti < n_tok {
        let tok: i64 = 0
        mut tok = __mem_load(tokens + ti * 8)
        let last: i64 = 0
        mut last = alang_forward(tok, pos)
        mut pos = pos + 1
        mut ti = ti + 1
    }

    let max_gen: i64 = 100
    mut max_gen = 100
    let last: i64 = 0
    mut last = __mem_load(tokens + (n_tok - 1) * 8)
    let gi: i64 = 0
    mut gi = 0
    let st: i64 = 0
    mut st = __mlx_get_time_ms()
    while gi < max_gen {
        mut last = alang_forward(last, pos)
        mut pos = pos + 1
        mut gi = gi + 1
        __mlx_detokenize(last)
        if last == 107 {
            mut gi = max_gen
        }
        if last == 106 {
            mut gi = max_gen
        }
    }
    let et: i64 = 0
    mut et = __mlx_get_time_ms()
    let nl2: i64 = 0
    mut nl2 = __cpu_str_nl()
    print_str(nl2)
    let done: i64 = 0
    mut done = __cpu_str_done()
    print_str(done)
    mut r = 0
}

fn main(argc: i32, argv: i64) (r: i32) {
    __mlx_terminal_init()
    let title: i64 = 0
    mut title = __cpu_str_title()
    print_str(title)
    let loading: i64 = 0
    mut loading = __cpu_str_loading()
    print_str(loading)

    let mp: i64 = 0
    mut mp = __mem_load(argv + 8)
    let model: i64 = 0
    mut model = __mlx_load_model(mp)
    init_config()

    let ok: i64 = 0
    mut ok = __cpu_str_ok()
    print_str(ok)

    // Check --chat flag
    let arg2: i64 = 0
    mut arg2 = __mem_load(argv + 16)
    let chat_s: i64 = 0
    mut chat_s = __cpu_str_chat()

    if str_eq(arg2, chat_s) == 1 {
        mut r = run_chat(mp)
    } else {
        mut r = run_single_prompt(arg2)
    }
    mut r = 0
}
