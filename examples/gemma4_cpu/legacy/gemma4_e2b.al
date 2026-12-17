// Gemma-4-E2B Interactive Chat in alang with MLX GPU backend
//
// Usage:
//   /tmp/gemma4_e2b google/gemma-4-E2B --chat          (interactive)
//   /tmp/gemma4_e2b google/gemma-4-E2B "Your prompt"    (single)

// === Syscalls ===
fn sys_write(fd: i64, buf: string, len: i64) (r: i64) {
    mut r = __syscall(4, fd, buf, len)
}
fn sys_read(fd: i64, buf: i64, len: i64) (r: i64) {
    mut r = __syscall(3, fd, buf, len)
}

// === Print helpers ===
fn print_str(s: string) (r: i64) {
    let len: i64 = 0
    mut len = 0
    while __byte_load(s, len) != 0 {
        mut len = len + 1
    }
    mut r = sys_write(1, s, len)
}
fn print_line(s: string) (r: i64) {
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

// Write a single byte to stdout
fn write_byte(ch: i64) {
    let buf: i64 = 0
    mut buf = __malloc(2)
    __byte_store(buf, 0, ch)
    __byte_store(buf, 1, 0)
    sys_write(1, buf, 1)
}

// Read a line from stdin with line editing support.
// Handles: Backspace (8), Ctrl-H (8), Delete (127), Enter (10)
// Returns length, or -1 on EOF.
// Read a line from stdin. Returns length, or -1 on EOF.
// Uses the C++ bridge which ensures proper terminal state (ICANON + ECHO)
// so backspace, arrow keys, and line editing work correctly.
fn read_line(buf: i64, maxlen: i64) (len: i64) {
    mut len = __mlx_read_line(buf, maxlen)
}

// Case-insensitive string compare. Returns 1 if equal.
fn str_eq(a: i64, b: i64) (r: i64) {
    let i: i64 = 0
    mut i = 0
    mut r = 1
    while __byte_load(a, i) != 0 {
        let ca: i64 = 0
        mut ca = __byte_load(a, i)
        let cb: i64 = 0
        mut cb = __byte_load(b, i)
        if ca >= 65 {
            if ca <= 90 {
                mut ca = ca + 32
            }
        }
        if cb >= 65 {
            if cb <= 90 {
                mut cb = cb + 32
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

// Check if the last n tokens appear anywhere earlier in history
fn check_repeat(history: i64, gen: i64, n: i64) (r: i64) {
    mut r = 0
    if gen >= n * 2 {
        let j: i64 = 0
        mut j = 0
        while j <= gen - n * 2 {
            let i: i64 = 0
            mut i = 0
            let ok: i64 = 1
            mut ok = 1
            while i < n {
                let a: i64 = 0
                mut a = __mem_load(history + (j + i) * 8)
                let b: i64 = 0
                mut b = __mem_load(history + (gen - n + i) * 8)
                if a != b {
                    mut ok = 0
                }
                mut i = i + 1
            }
            if ok == 1 {
                mut r = 1
            }
            mut j = j + 1
        }
    }
}

// Check if the same token appears consecutively count times
fn check_consecutive(history: i64, gen: i64, count: i64) (r: i64) {
    mut r = 0
    if gen >= count {
        let last: i64 = 0
        mut last = __mem_load(history + (gen - 1) * 8)
        mut r = 1
        let i: i64 = 2
        mut i = 2
        while i <= count {
            let tok: i64 = 0
            mut tok = __mem_load(history + (gen - i) * 8)
            if tok != last {
                mut r = 0
            }
            mut i = i + 1
        }
    }
}

// Print stats: N tokens, X tok/s
fn print_stats(gen: i64, elapsed_ms: i64) {
    if gen == 0 {
        return
    }
    // Print: " [N tokens, X tok/s]"
    write_byte(32)
    write_byte(91)
    print_int(gen)
    let sp_str: i64 = 0
    mut sp_str = __malloc(16)
    __byte_store(sp_str, 0, 32)
    __byte_store(sp_str, 1, 116)
    __byte_store(sp_str, 2, 111)
    __byte_store(sp_str, 3, 107)
    __byte_store(sp_str, 4, 115)
    __byte_store(sp_str, 5, 44)
    __byte_store(sp_str, 6, 32)
    __byte_store(sp_str, 7, 0)
    print_str(sp_str)
    if elapsed_ms > 0 {
        let tps: i64 = 0
        mut tps = gen * 1000 / elapsed_ms
        print_int(tps)
        let tps_str: i64 = 0
        mut tps_str = __malloc(16)
        __byte_store(tps_str, 0, 32)
        __byte_store(tps_str, 1, 116)
        __byte_store(tps_str, 2, 111)
        __byte_store(tps_str, 3, 107)
        __byte_store(tps_str, 4, 47)
        __byte_store(tps_str, 5, 115)
        __byte_store(tps_str, 6, 93)
        __byte_store(tps_str, 7, 0)
        print_str(tps_str)
    }
}

// Terminal echo control via C++ bridge
fn disable_echo() {
    __mlx_disable_echo()
}
fn restore_echo() {
    __mlx_restore_echo()
}

// === Chat mode ===
fn run_chat(model_path: i64) (r: i64) {
    __mlx_terminal_init()
    mut r = print_line("")
    mut r = print_line("==========================================================")
    mut r = print_line("  Gemma-4-E2B Interactive Chat (alang + MLX GPU backend)")
    mut r = print_line("  Type 'quit' or 'exit' to leave. 'clear' to reset.")
    mut r = print_line("==========================================================")
    mut r = print_line("")

    let pos: i64 = 0
    mut pos = 0
    let last_token: i64 = 0
    mut last_token = __mlx_forward(2, pos)
    mut pos = 1

    let input_buf: i64 = 0
    mut input_buf = __malloc(4096)

    // Token history buffer for repetition detection
    let hist: i64 = 0
    mut hist = __malloc(512 * 8)

    let quit_str: i64 = 0
    mut quit_str = __malloc(8)
    __byte_store(quit_str, 0, 113)
    __byte_store(quit_str, 1, 117)
    __byte_store(quit_str, 2, 105)
    __byte_store(quit_str, 3, 116)
    __byte_store(quit_str, 4, 0)

    let exit_str: i64 = 0
    mut exit_str = __malloc(8)
    __byte_store(exit_str, 0, 101)
    __byte_store(exit_str, 1, 120)
    __byte_store(exit_str, 2, 105)
    __byte_store(exit_str, 3, 116)
    __byte_store(exit_str, 4, 0)

    let clear_str: i64 = 0
    mut clear_str = __malloc(8)
    __byte_store(clear_str, 0, 99)
    __byte_store(clear_str, 1, 108)
    __byte_store(clear_str, 2, 101)
    __byte_store(clear_str, 3, 97)
    __byte_store(clear_str, 4, 114)
    __byte_store(clear_str, 5, 0)

    let chatting: i64 = 1
    mut chatting = 1
    while chatting == 1 {
        mut r = print_str("You> ")
        let input_len: i64 = 0
        mut input_len = read_line(input_buf, 4096)

        if input_len < 0 {
            if input_len == -2 {
                mut r = print_line("Interrupted")
            }
            mut chatting = 0
        } else {
            if input_len == 0 {
                mut chatting = chatting
            } else {
                if str_eq(input_buf, quit_str) == 1 {
                    mut chatting = 0
                } else {
                    if str_eq(input_buf, exit_str) == 1 {
                        mut chatting = 0
                    } else {
                        if str_eq(input_buf, clear_str) == 1 {
                            mut r = print_str("Resetting... ")
                            mut r = __mlx_load_model(model_path)
                            mut r = print_line("OK")
                            mut pos = 0
                            mut last_token = __mlx_forward(2, pos)
                            mut pos = 1
                        } else {
                            let tok_n_ptr: i64 = 0
                            mut tok_n_ptr = __malloc(8)
                            let tok_result: i64 = 0
                            mut tok_result = __mlx_tokenize(input_buf, tok_n_ptr)
                            let n_tok: i64 = 0
                            mut n_tok = __mem_load(tok_n_ptr)
                            if n_tok > 0 {
                                // Detect model type: 0=E2B, 1=E4B
                                let mt: i64 = 0
                                mut mt = __mlx_get_model_type()
                                // E2B uses Gemma chat template; E4B uses Q:/A: format
                                if mt == 0 {
                                    mut last_token = __mlx_forward(105, pos)
                                    mut pos = pos + 1
                                    mut last_token = __mlx_forward(2364, pos)
                                    mut pos = pos + 1
                                    mut last_token = __mlx_forward(108, pos)
                                    mut pos = pos + 1
                                } else {
                                    // E4B: feed newline A: after user questionQ: " prefix
                                    // Q=3689, :=236761, space=236743
                                    mut last_token = __mlx_forward(3689, pos)
                                    mut pos = pos + 1
                                    mut last_token = __mlx_forward(236787, pos)
                                    mut pos = pos + 1
                                    mut last_token = __mlx_forward(236743, pos)
                                    mut pos = pos + 1
                                }
                                // Feed user tokens (skip BOS)
                                let ti: i64 = 0
                                mut ti = 0
                                while ti < n_tok {
                                    let tok: i64 = 0
                                    mut tok = __mem_load(tok_result + ti * 8)
                                    if ti == 0 {
                                        if tok == 2 {
                                            // Skip BOS
                                        } else {
                                            mut last_token = __mlx_forward(tok, pos)
                                            mut pos = pos + 1
                                        }
                                    } else {
                                        mut last_token = __mlx_forward(tok, pos)
                                        mut pos = pos + 1
                                    }
                                    mut ti = ti + 1
                                }
                                if mt == 0 {
                                    mut last_token = __mlx_forward(106, pos)
                                    mut pos = pos + 1
                                    mut last_token = __mlx_forward(108, pos)
                                    mut pos = pos + 1
                                    mut last_token = __mlx_forward(105, pos)
                                    mut pos = pos + 1
                                    mut last_token = __mlx_forward(4368, pos)
                                    mut pos = pos + 1
                                    mut last_token = __mlx_forward(108, pos)
                                    mut pos = pos + 1
                                } else {
                                    // E4B: feed newline A: suffix
                                    mut last_token = __mlx_forward(107, pos)
                                    mut pos = pos + 1
                                    mut last_token = __mlx_forward(236776, pos)
                                    mut pos = pos + 1
                                    mut last_token = __mlx_forward(236787, pos)
                                    mut pos = pos + 1
                                }

                                mut r = print_str("Gemma> ")
                                disable_echo()

                                let max_gen: i64 = 200
                                mut max_gen = 200
                                let gen: i64 = 0
                                mut gen = 0
                                let actual_gen: i64 = 0
                                mut actual_gen = 0
                                let start_time: i64 = 0
                                let start_time: i64 = 0
                                mut start_time = __mlx_get_time_ms()

                                while gen < max_gen {
                                    if last_token == 1 {
                                        mut gen = max_gen
                                    } else {
                                        if last_token == 106 {
                                            mut gen = max_gen
                                        } else {
                                            // E4B: stop on newline FIRST (before repetition check)
                                            // This ensures complete responses stay in context
                                            if mt == 1 {
                                                if gen > 0 {
                                                    if last_token == 107 {
                                                        mut gen = max_gen
                                                    }
                                                }
                                                if gen >= 20 {
                                                    mut gen = max_gen
                                                }
                                            }
                                            if gen < max_gen {
                                                __mem_store(hist + gen * 8, last_token)
                                                let text_len: i64 = 0
                                                mut text_len = __mlx_detokenize(last_token)
                                                // Repetition: only for E2B or as fallback for E4B
                                                if mt == 0 {
                                                    if gen >= 3 {
                                                        if check_consecutive(hist, gen + 1, 4) == 1 {
                                                            mut gen = max_gen
                                                        }
                                                    }
                                                    if gen < max_gen {
                                                        if gen >= 9 {
                                                            if check_repeat(hist, gen + 1, 3) == 1 {
                                                                mut gen = max_gen
                                                            }
                                                        }
                                                    }
                                                    if gen < max_gen {
                                                        if gen >= 12 {
                                                            if check_repeat(hist, gen + 1, 4) == 1 {
                                                                mut gen = max_gen
                                                            }
                                                        }
                                                    }
                                                } else {
                                                    // E4B: only consecutive(5) as fallback
                                                    if gen >= 5 {
                                                        if check_consecutive(hist, gen + 1, 5) == 1 {
                                                            mut gen = max_gen
                                                        }
                                                    }
                                                }
                                            }
                                            if gen < max_gen {
                                                let nt: i64 = 0
                                                mut nt = __mlx_forward(last_token, pos)
                                                mut last_token = nt
                                                mut pos = pos + 1
                                                mut gen = gen + 1
                                                mut actual_gen = actual_gen + 1
                                            }
                                        }
                                    }
                                }
                                let end_time: i64 = 0
                                let end_time: i64 = 0
                                mut end_time = __mlx_get_time_ms()
                                restore_echo()
                                let elapsed_ms: i64 = 0
                                mut elapsed_ms = end_time - start_time
                                if elapsed_ms < 1 {
                                    mut elapsed_ms = 1
                                }
                                print_stats(actual_gen, elapsed_ms)
                                mut r = print_line("")
                            }
                        }
                    }
                }
            }
        }
    }
    mut r = print_line("Bye!")
}

// === Main ===
fn main(argc: i32, argv: i64) (r: i32) {
    mut r = print_line("Gemma-4-E2B Inference (alang + MLX GPU backend)")

    if argc < 2 {
        mut r = print_line("Usage: gemma4_e2b <model.safetensors> [--chat] [prompt]")
        mut r = 1
    } else {
        let model_path: i64 = 0
        mut model_path = __mem_load(argv + 8)

        mut r = print_str("Loading model... ")
        let model: i64 = 0
        mut model = __mlx_load_model(model_path)
        if model < 0 {
            mut r = print_line("Failed!")
            mut r = 1
        } else {
            mut r = print_line("OK (GPU)")

            let chat_mode: i64 = 0
            mut chat_mode = 0
            if argc > 2 {
                let arg2: i64 = 0
                mut arg2 = __mem_load(argv + 16)
                let dash_chat: i64 = 0
                mut dash_chat = __malloc(8)
                __byte_store(dash_chat, 0, 45)
                __byte_store(dash_chat, 1, 45)
                __byte_store(dash_chat, 2, 99)
                __byte_store(dash_chat, 3, 104)
                __byte_store(dash_chat, 4, 97)
                __byte_store(dash_chat, 5, 116)
                __byte_store(dash_chat, 6, 0)
                if str_eq(arg2, dash_chat) == 1 {
                    mut chat_mode = 1
                }
            }

            if chat_mode == 1 {
                mut r = run_chat(model_path)
                mut r = 0
            } else {
                // Single prompt mode
                let prompt_ptr: i64 = 0
                mut prompt_ptr = 0
                if argc > 2 {
                    mut prompt_ptr = __mem_load(argv + 16)
                }
                let tokens: i64 = 0
                mut tokens = __malloc(256 * 8)
                let n_tokens: i64 = 0
                mut n_tokens = 0
                __mem_store(tokens, 2)
                mut n_tokens = 1
                if argc > 2 {
                    mut r = print_str("Tokenizing prompt... ")
                    let tok_ptr: i64 = 0
                    mut tok_ptr = __malloc(8)
                    let tok_result: i64 = 0
                    mut tok_result = __mlx_tokenize(prompt_ptr, tok_ptr)
                    let n_tok: i64 = 0
                    mut n_tok = __mem_load(tok_ptr)
                    mut r = print_int(n_tok)
                    mut r = print_line(" tokens")
                    let ti: i64 = 0
                    mut ti = 0
                    while ti < n_tok {
                        let tok: i64 = 0
                        mut tok = __mem_load(tok_result + ti * 8)
                        if ti == 0 {
                            if tok == 2 {
                                // Skip BOS
                            } else {
                                __mem_store(tokens + n_tokens * 8, tok)
                                mut n_tokens = n_tokens + 1
                            }
                        } else {
                            __mem_store(tokens + n_tokens * 8, tok)
                            mut n_tokens = n_tokens + 1
                        }
                        mut ti = ti + 1
                    }
                }
                mut r = print_str("Prompt tokens: ")
                mut r = print_int(n_tokens)
                mut r = print_line("")
                mut r = print_line("Output:")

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

                let hist: i64 = 0
                mut hist = __malloc(512 * 8)
                let max_gen: i64 = 200
                mut max_gen = 200
                let gen: i64 = 0
                mut gen = 0
                let actual_gen: i64 = 0
                mut actual_gen = 0
                let start_time: i64 = 0
                let start_time: i64 = 0
                mut start_time = __mlx_get_time_ms()
                mut cur_token = __mlx_forward(__mem_load(tokens + (n_tokens - 1) * 8), pos)
                mut pos = pos + 1
                while gen < max_gen {
                    if cur_token == 1 {
                        mut gen = max_gen
                    } else {
                        __mem_store(hist + gen * 8, cur_token)
                        let text_len: i64 = 0
                        mut text_len = __mlx_detokenize(cur_token)
                        if gen >= 3 {
                            if check_consecutive(hist, gen + 1, 4) == 1 {
                                mut gen = max_gen
                            }
                        }
                        if gen < max_gen {
                            if gen >= 9 {
                                if check_repeat(hist, gen + 1, 3) == 1 {
                                    mut gen = max_gen
                                }
                            }
                        }
                        if gen < max_gen {
                            if gen >= 12 {
                                if check_repeat(hist, gen + 1, 4) == 1 {
                                    mut gen = max_gen
                                }
                            }
                        }
                        if gen < max_gen {
                            let nt: i64 = 0
                            mut nt = __mlx_forward(cur_token, pos)
                            mut cur_token = nt
                            mut pos = pos + 1
                            mut gen = gen + 1
                            mut actual_gen = actual_gen + 1
                        }
                    }
                }
                let end_time: i64 = 0
                let end_time: i64 = 0
                mut end_time = __mlx_get_time_ms()
                let elapsed_ms: i64 = 0
                mut elapsed_ms = end_time - start_time
                if elapsed_ms < 1 {
                    mut elapsed_ms = 1
                }
                print_stats(actual_gen, elapsed_ms)
                mut r = print_line("")
                mut r = print_line("Done.")
                mut r = 0
            }
        }
    }
}
