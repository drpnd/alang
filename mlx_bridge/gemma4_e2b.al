// Gemma-4-E2B Inference in alang with MLX GPU backend
//
// alang handles: argument parsing, generation loop, I/O
// MLX bridge handles: model loading, forward pass (GPU), tokenization
//
// Usage:
//   ./mlx_bridge/build.sh run "Your prompt here"
//   Or: /tmp/gemma4_e2b model.safetensors "Your prompt here"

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
    mut nl = __malloc(2)
    __byte_store(nl, 0, 10)
    __byte_store(nl, 1, 0)
    mut r = sys_write(1, nl, 1)
}

fn print_int(n: i64) (r: i64) {
    let buf: i64 = 0
    mut buf = __malloc(32)
    let i: i64 = 30
    mut i = 30
    __byte_store(buf, 30, 10)
    mut i = 29
    if n == 0 {
        __byte_store(buf, 29, 48)
        mut i = 28
    }
    while n > 0 {
        __byte_store(buf, i, 48 + n % 10)
        mut n = n / 10
        mut i = i - 1
    }
    mut r = sys_write(1, buf + i + 1, 30 - i)
}

// === Main ===
fn main(argc: i32, argv: i64) (r: i32) {
    mut r = print_line("Gemma-4-E2B Inference (alang + MLX GPU backend)")

    if argc < 2 {
        mut r = print_line("Usage: gemma4_e2b <model.safetensors> [prompt]")
        mut r = 1
    } else {
        let model_path: i64 = 0
        mut model_path = __mem_load(argv + 8)

        // Load model via MLX bridge
        mut r = print_str("Loading model... ")
        let model: i64 = 0
        mut model = __mlx_load_model(model_path)
        if model < 0 {
            mut r = print_line("Failed!")
            mut r = 1
        } else {
            mut r = print_line("OK (GPU)")

            // Allocate token buffer
            let tokens: i64 = 0
            mut tokens = __malloc(256 * 8)
            let n_tokens: i64 = 0
            mut n_tokens = 0

            // Add BOS token (id=2)
            mut r = __mem_store(tokens, 2)
            mut n_tokens = 1

            // Tokenize prompt using Gemma tokenizer (via MLX bridge)
            if argc > 2 {
                let prompt: i64 = 0
                mut prompt = __mem_load(argv + 16)
                mut r = print_str("Tokenizing prompt... ")
                // mlx_tokenize returns pointer to token IDs, writes count to n_out
                let tok_ptr: i64 = 0
                mut tok_ptr = __malloc(8)  // for n_out
                let tok_result: i64 = 0
                mut tok_result = __mlx_tokenize(prompt, tok_ptr)
                let n_tok: i64 = 0
                mut n_tok = __mem_load(tok_ptr)
                mut r = print_int(n_tok)
                mut r = print_line(" tokens")

                // Copy tokens into our buffer (skip BOS if tokenizer already added it)
                let ti: i64 = 0
                mut ti = 0
                while ti < n_tok {
                    let tok: i64 = 0
                    mut tok = __mem_load(tok_result + ti * 8)
                    // Skip BOS (id=2) if it's the first token from tokenizer
                    if ti == 0 {
                        if tok == 2 {
                            // Tokenizer already added BOS, skip it
                        } else {
                            mut r = __mem_store(tokens + n_tokens * 8, tok)
                            mut n_tokens = n_tokens + 1
                        }
                    } else {
                        mut r = __mem_store(tokens + n_tokens * 8, tok)
                        mut n_tokens = n_tokens + 1
                    }
                    mut ti = ti + 1
                }
            }

            mut r = print_str("Prompt tokens: ")
            mut r = print_int(n_tokens)
            mut r = print_line("")
            mut r = print_line("Output:")

            // Process prompt tokens through the model
            let pos: i64 = 0
            mut pos = 0
            let pi: i64 = 0
            mut pi = 0
            let cur_token: i64 = 0
            mut cur_token = 2
            while pi < n_tokens {
                mut cur_token = __mem_load(tokens + pi * 8)
                let next_tok: i64 = 0
                mut next_tok = __mlx_forward(cur_token, pos)
                mut pos = pos + 1
                mut pi = pi + 1
            }

            // Generate tokens
            let max_gen: i64 = 0
            mut max_gen = 100
            let gen: i64 = 0
            mut gen = 0
            // First generated token
            mut cur_token = __mlx_forward(__mem_load(tokens + (n_tokens - 1) * 8), pos)
            mut pos = pos + 1
            while gen < max_gen {
                if cur_token == 1 {
                    // EOS
                    mut gen = max_gen
                } else {
                    // Decode token using Gemma tokenizer
                    let text_len: i64 = 0
                    mut text_len = __mlx_detokenize(cur_token)
                    // Check for newline (end of response)
                    if cur_token == 108 {
                        mut gen = max_gen
                    } else {
                        let nt: i64 = 0
                        mut nt = __mlx_forward(cur_token, pos)
                        mut cur_token = nt
                        mut pos = pos + 1
                        mut gen = gen + 1
                    }
                }
            }
            mut r = print_line("")
            mut r = print_line("Done.")
            mut r = 0
        }
    }
}
