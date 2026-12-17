// The LLM library (examples/llm): a conversation.
//
//   chat(system, reply_max)    --chat: one message per line of the
//                              standard input, the answer as it comes
//   answer(system, t, n)       one message and its answer
//   step(tok), run_turn()      run tokens at the next positions
//   tt_add, seg_*              the tokens of a turn, for the template
//   encode_file, decode_lines  --encode and --decode (for the tests)
//
// The template of the model's turns (tpl_*, gemma4_turns.al for Gemma
// 4) writes the tokens of each turn into g_tt; the backend runs them
// (be_forward, backend.al).

// === Chat ===
//
// PROGRAM MODEL --chat reads one message per line from the standard
// input and writes the answer as it comes, in the turns of the model's
// template; for Gemma 4 (gemma4_turns.al):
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

fn seg_start(s: string) (r: i64) {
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
    mut g_next = be_forward(g_one, g_pos, 0)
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
            mut g_next = be_forward(g_tt[i..i + n], g_pos, n - 1)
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
        mut r = tpl_begin()
        if system != 0 {
            let st: [u8] = cs(system)
            if st.len > 0 {
                mut r = tpl_turn("system", st)
            }
        }
    }
    if g_open == 1 {
        // close the last answer as the template does
        mut r = tpl_close()
    }
    mut r = tpl_turn("user", t)
    mut r = tpl_reply()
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
            if tpl_stop(tok) == 1 {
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
    if tpl_ready() == 0 {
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
        mut r = fail_about(path, ": cannot open the file")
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
