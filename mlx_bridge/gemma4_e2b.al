// Gemma-4-E2B Inference in alang with MLX GPU backend
//
// This alang program loads the Gemma-4-E2B model and generates text
// using Apple MLX for GPU-accelerated computation.
//
// The alang code handles:
//   - Command-line argument parsing
//   - Model loading (calls mlx_load_model bridge function)
//   - Tokenization (byte-level, with BOS token)
//   - Generation loop (calls mlx_forward for each token)
//   - Output printing
//
// The MLX bridge (mlx_bridge.cpp) handles:
//   - Parsing safetensors format
//   - Loading all weight tensors as MLX arrays (bf16)
//   - The full 35-layer transformer forward pass on Metal GPU
//   - KV cache management
//   - All ML operations: matmul, rmsnorm, gelu, softmax, RoPE, attention
//
// Usage:
//   ./build.sh run --weights model.safetensors --prompt "Hello"
//   Or directly: ./gemma4_e2b model.safetensors "Hello"

// === Syscall wrappers ===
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

fn print_char(c: i64) (r: i64) {
    let buf: i64 = 0
    mut buf = __malloc(2)
    __byte_store(buf, 0, c)
    __byte_store(buf, 1, 0)
    mut r = sys_write(1, buf, 1)
}

// === Byte-level tokenizer ===
// Tokenizes input text into byte-level tokens.
// BOS token (2) is prepended.
fn tokenize(text: i64, tokens: i64) (r: i64) {
    let i: i64 = 0
    mut i = 0
    let n: i64 = 0
    mut n = 0
    let done: i64 = 0
    mut done = 0
    while done == 0 {
        let c: i64 = 0
        mut c = __byte_load(text, i)
        if c == 0 {
            mut done = 1
        } else {
            mut r = __mem_store(tokens + n * 8, c)
            mut n = n + 1
            mut i = i + 1
        }
    }
    mut r = n
}

// === Main ===
// Usage: gemma4_e2b <safetensors_path> [prompt]
fn main(argc: i32, argv: i64) (r: i32) {
    mut r = print_line("Gemma-4-E2B Inference (alang + MLX GPU backend)")

    if argc < 2 {
        mut r = print_line("Usage: gemma4_e2b <model.safetensors> [prompt]")
        mut r = 1
    } else {
        // Get model path from argv[1]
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
            mut r = print_str("  Model handle: ")
            mut r = print_int(model)
            mut r = print_line("")

            // Tokenize prompt
            let bos: i64 = 2
            let eos: i64 = 1
            let tokens: i64 = 0
            mut tokens = __malloc(256 * 8)
            mut r = __mem_store(tokens, bos)
            let n_tokens: i64 = 0
            mut n_tokens = 1

            if argc > 2 {
                let prompt: i64 = 0
                mut prompt = __mem_load(argv + 16)
                let n_prompt: i64 = 0
                mut n_prompt = tokenize(prompt, tokens + 8)
                mut n_tokens = n_tokens + n_prompt
            }

            mut r = print_str("Prompt tokens: ")
            mut r = print_int(n_tokens)
            mut r = print_line("")
            mut r = print_line("Output:")

            // Process prompt tokens through the model
            let pos: i64 = 0
            mut pos = 0
            let ti: i64 = 0
            mut ti = 0
            let cur_token: i64 = 0
            mut cur_token = bos
            while ti < n_tokens {
                mut cur_token = __mem_load(tokens + ti * 8)
                let next_tok: i64 = 0
                mut next_tok = __mlx_forward(cur_token, pos)
                mut pos = pos + 1
                mut ti = ti + 1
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
                if cur_token == eos {
                    mut gen = max_gen
                } else {
                    // Print token as character (byte-level)
                    if cur_token < 256 {
                        if cur_token >= 32 {
                            mut r = print_char(cur_token)
                        }
                        if cur_token == 10 {
                            mut gen = max_gen
                        }
                    } else {
                        mut r = print_str("[T")
                        mut r = print_int(cur_token)
                        mut r = print_str("]")
                    }
                    // Next token
                    let nt: i64 = 0
                    mut nt = __mlx_forward(cur_token, pos)
                    mut cur_token = nt
                    mut pos = pos + 1
                    mut gen = gen + 1
                }
            }
            mut r = print_line("")
            mut r = print_line("Done.")
            mut r = 0
        }
    }
}
