// The LLM library (lib/llm): the program.
//
//   PROGRAM MODEL [--tokens N] [--prompt T,T,...] [--batch B]
//           [--max-pos P] [--trace] [the backend's options]
//   PROGRAM MODEL --chat [--system TEXT] [--reply N] [--history FILE]
//           [--tokenizer FILE] ...
//   PROGRAM MODEL --serve [--host H]... [--port P] [--allow NETS]...
//           [--deny NETS]... [--api-key KEY] [--origin ORIGINS]...
//           [--model-name NAME] [--read S] [--system TEXT] [--reply N] ...
//   PROGRAM --tokenizer FILE --encode TEXTS | --decode
//
// MODEL is what the backend reads (be_start, backend.al): for the CPU
// engine the folder of a model, or its safetensors file.  Without --chat
// or --serve the program runs the prompt (the template's, tpl_prompt,
// unless --prompt gives token numbers), then N - 1 more tokens one at a
// time, the greedy ones; the last line of the output is the N tokens
// after the prompt, the speeds go to the standard error.
//
//   --tokens N    print N tokens (the first comes from the prompt; 3)
//   --prompt T,T,...  the tokens of the prompt (any bytes between the
//                 numbers); --prompt @FILE: the numbers of the file, for
//                 a prompt longer than a command line takes
//   --batch B     the prompt in blocks of up to B tokens (default 32,
//                 unless the backend chooses another)
//   --max-pos P   room for P positions in the cache of keys and values
//                 (default 1024, with --chat and --serve 4096)
//   --trace       print one line per position: the position, the token
//                 in, the token out and the largest logit times 10^6
//                 (with --chat: "in T" on the standard error for every
//                 token run)
//   --chat        a conversation in the template's turns: a message
//                 typed on the terminal with the keys of a shell and
//                 several lines if wanted (lib/lineedit.al), or one per
//                 line of the standard input, the answer as it comes
//                 (chat.al; --system TEXT adds a system turn, --reply N
//                 ends an answer after N tokens, default 2048, Ctrl-C
//                 ends it at once; --history FILE keeps the messages
//                 for Up, Down and Ctrl-R from run to run)
//   --serve       an HTTP server with OpenAI's chat completions (serve.al,
//                 which has its options)
//   --logits F    write the logits after the last token of the run into
//                 the file F (g_vocab floats of 4 bytes), for the tests
//   --tokenizer F the tokenizer.json (default: the one next to MODEL; for
//                 a GGUF file without one, the tokens and merges in it)
//   --encode F    the ids of the texts of file F (separated by zero bytes),
//                 one line each; --decode writes the text of the ids on
//                 each line of the standard input (for the tests)
//
// Any other option that starts with "-" goes to the backend (be_option),
// then to the template (tpl_option), then to the server (srv_option).


fn main(args: [string]) (r: i64) {
    mut g_out = __malloc(64)
    let t0: i64 = __clock_ns()

    let model: i64 = 0
    let ntok: i64 = 3
    let trace: i64 = 0
    let prompt: [i64] = make([i64], 4096)
    let np: i64 = -1     // -1: the template's prompt (no --prompt)
    let chat_mode: i64 = 0
    let tokenizer: i64 = 0
    let system: i64 = 0
    let reply_max: i64 = 2048
    let history: i64 = 0
    let encode: i64 = 0
    let decode: i64 = 0
    let maxpos_given: i64 = 0
    let logits_to: i64 = 0
    let i: i64 = 1
    while i < args.len {
        // the options of the backend and of the server keep their texts
        // as addresses
        let a: i64 = i64(args[i])
        let v: i64 = 0
        if i + 1 < args.len {
            mut v = i64(args[i + 1])
        }
        if arg_is(a, "--tokens") == 1 {
            mut ntok = arg_num(v)
            mut i = i + 1
        } else if arg_is(a, "--batch") == 1 {
            mut g_bmax = arg_num(v)
            mut g_bmax_set = 1
            mut i = i + 1
            if g_bmax < 1 {
                mut r = fail("--batch takes a number from 1")
            }
        } else if arg_is(a, "--max-pos") == 1 {
            mut g_max_pos = arg_num(v)
            mut maxpos_given = 1
            mut i = i + 1
        } else if arg_is(a, "--chat") == 1 {
            mut chat_mode = 1
        } else if arg_is(a, "--tokenizer") == 1 {
            mut tokenizer = v
            mut i = i + 1
        } else if arg_is(a, "--system") == 1 {
            mut system = v
            mut i = i + 1
        } else if arg_is(a, "--reply") == 1 {
            mut reply_max = arg_num(v)
            mut i = i + 1
        } else if arg_is(a, "--history") == 1 {
            if v == 0 {
                mut r = fail("--history takes a file")
            }
            mut history = v
            mut i = i + 1
        } else if arg_is(a, "--encode") == 1 {
            mut encode = v
            mut i = i + 1
        } else if arg_is(a, "--decode") == 1 {
            mut decode = 1
        } else if arg_is(a, "--logits") == 1 {
            mut logits_to = v
            mut i = i + 1
        } else if arg_is(a, "--trace") == 1 {
            mut trace = 1
        } else if arg_is(a, "--prompt") == 1 {
            // whole numbers with anything between them, in the argument
            // or (@FILE) in the file
            if v == 0 {
                mut r = fail("--prompt takes T,T,... or @FILE")
            }
            mut np = 0
            let pv: [u8] = cs(v)
            if pv.len > 1 && pv[0] == '@' {
                // (config.al)
                mut pv = file_bytes(v + 1)
                if pv.len == 0 {
                    mut r = fail_about(v + 1, ": no numbers in the file, or no such file")
                }
            }
            let nn: i64 = 0
            let p: i64 = 0
            while p < pv.len {
                if is_digit(pv[p]) == 1 && (p == 0 || is_digit(pv[p - 1]) == 0) {
                    mut nn = nn + 1
                }
                mut p = p + 1
            }
            if nn > prompt.len {
                mut prompt = make([i64], nn)
            }
            mut p = 0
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
        } else if __byte_load(a, 0) == '-' {
            // the backend's options, then those
            // of --serve (serve.al)
            let so: i64 = be_option(a, v)
            if so == 0 {
                mut so = tpl_option(a, v)
            }
            if so == 0 {
                mut so = srv_option(a, v)
            }
            if so == 0 {
                mut r = fail_about(a, ": unknown option")
            }
            mut i = i + so - 1
        } else {
            mut model = a
        }
        mut i = i + 1
    }
    if encode != 0 {
        if tokenizer == 0 {
            mut r = fail("--encode needs --tokenizer FILE")
        }
        mut r = tk_open(tokenizer)
        mut r = encode_file(encode)
        __os_exit(0)
    }
    if decode != 0 {
        if tokenizer == 0 {
            mut r = fail("--decode needs --tokenizer FILE")
        }
        mut r = tk_open(tokenizer)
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
        mut r = put_str(2, be_name())
        mut r = put_str(2, ": usage: ")
        mut r = put_str(2, be_name())
        mut r = put_str(2, " MODEL [--chat | --serve [--host H]... [--port P] [--allow NETS]... [--deny NETS]... [--api-key KEY] [--model-name NAME]] [--system TEXT] [--reply N] [--history FILE] [--tokenizer FILE] [--template NAME] [--tokens N] [--prompt T,T,...] [--batch B] [--max-pos P] [--trace]")
        mut r = fail_bare(be_usage())
    }
    if np == 0 {
        mut r = fail("the prompt has no tokens")
    }
    if np > 0 && np + ntok > g_max_pos {
        mut r = fail("prompt and tokens do not fit into --max-pos")
    }
    let lrows: i64 = 1
    if trace == 1 && chat_mode == 0 {
        mut lrows = g_bmax
    }
    // the backend reads the model; MODEL is its file from here on
    mut model = be_start(model, lrows, t0)
    let t1: i64 = __clock_ns()
    if np < 0 && chat_mode == 0 {
        // the template's prompt, now that the model's vocabulary is known
        mut np = tpl_prompt(prompt)
        if np == 0 {
            mut r = fail("the tokens of the prompt must be given for this model: --prompt T,T,...")
        }
        if np + ntok > g_max_pos {
            mut r = fail("prompt and tokens do not fit into --max-pos")
        }
    }

    if chat_mode == 1 {
        if tokenizer == 0 {
            // tokenizer.json next to the model file
            let mv: [u8] = cs(model)
            let sl: i64 = mv.len
            while sl > 0 {
                if mv[sl - 1] == '/' {
                    mut sl = 0 - sl
                } else {
                    mut sl = sl - 1
                }
            }
            mut sl = 0 - sl
            let tp: [u8] = make([u8], mv.len + 64)
            mut r = mem_copy(tp, mv[..sl])
            mut r = mem_copy(tp[sl..], view([u8], "tokenizer.json", 15))
            // (of a model of the store: the file the store has for it)
            mut tokenizer = st_file(i64(tp.ptr))
            // a GGUF file without one beside it: the file's own
            if g_gguf == 1 {
                let fd: i64 = __os_open(tokenizer, 0)
                if fd >= 0 {
                    mut r = __os_close(fd)
                } else {
                    mut tokenizer = -1
                }
            }
        }
        let tt0: i64 = __clock_ns()
        if tokenizer == -1 || (g_gguf == 1 && gguf_is(tokenizer) == 1) {
            // (the tokenizer of the model's own GGUF file)
            mut r = tk_load_text(gguf_tokenizer())
        } else {
            mut r = tk_load(tokenizer)
        }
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
            mut r = chat(system, reply_max, history)
        }
        __os_exit(0)
    }

    // the prompt, then the tokens that follow it
    let out: [i64] = make([i64], ntok + 1)
    let pos: i64 = 0
    let next: i64 = 0
    let t_first: i64 = 0
    let last_row: i64 = 0   // the row of g_logits of the last token run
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
            mut next = be_forward(prompt[pos..pos + n], pos, lf)
            mut last_row = n - 1 - lf
        } else {
            mut g_one[0] = next
            mut next = be_forward(g_one, pos, 0)
            mut last_row = 0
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
    if logits_to != 0 {
        let lfd: i64 = __os_create(logits_to, 420)
        if lfd < 0 {
            mut r = fail_about(logits_to, ": cannot write the file")
        }
        mut r = __os_write(lfd, g_logits.ptr + last_row * g_vocab * 4, g_vocab * 4)
        mut r = __os_close(lfd)
    }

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

// The tokenizer of --encode and --decode: a tokenizer.json, or the
// tokenizer in a GGUF file (the file is mapped, its weights are not read).
fn tk_open(path: i64) (r: i64) {
    if gguf_is(path) == 1 {
        mut r = gguf_read(path, 0)
        mut r = tk_load_text(gguf_tokenizer())
    } else {
        mut r = tk_load(path)
    }
}
