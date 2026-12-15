// Gemma 4 E2B and E4B on Apple's GPU: a chat written in alang over the
// MLX bridge (mlx_bridge.h).
//
//   gemma4_mlx MODEL [--system TEXT] [--reply N] [--max-pos P] [PROMPT]
//   gemma4_mlx MODEL --raw TEXT [--tokens N] [--max-pos P]
//
// MODEL is a model.safetensors file, its folder, or a Hugging Face id in
// the local cache (google/gemma-4-E4B-it).  Use the instruction-tuned
// models (-it) for a chat; the base models do not know the turn format.
//
// With PROMPT the program answers that one message and ends.  Without it,
// it is a chat: one message per line of the standard input, each answer
// printed as it comes.  In a chat, /clear starts a new conversation and
// /quit or /exit (or the end of the input) ends it; Ctrl-C stops an
// answer and keeps the conversation.  The speed of each answer goes to
// the standard error.
//
//   --system TEXT  a system turn at the start of each conversation
//   --reply N      an answer ends after N tokens (default 2048)
//   --max-pos P    room for P tokens of conversation (default 8192)
//   --raw TEXT     no turn format: the N tokens (--tokens, default 32) that
//                  follow <bos>TEXT, for the base models ("The capital of
//                  France is")
//
// The turn format of Gemma 4 (the chat_template.jinja of the -it models):
//
//   <bos><|turn>system\n{system}<turn|>\n
//   <|turn>user\n{message}<turn|>\n<|turn>model\n{answer}<turn|>\n
//   <|turn>user\n{message}<turn|>\n<|turn>model\n ...
//
// The program writes each turn as this text and gives it to the tokenizer
// as one string, the special tokens with it, as transformers tokenizes
// the template's text.  An answer ends at <turn|> (or another of the
// model's eos_token_id); its <turn|> and "\n" go in front of the next
// message, also when --reply or Ctrl-C cut the answer.  Every token of an
// answer is printed and then run through the model, so the cache always
// holds exactly the conversation so far.
//
// Built by build.sh with the C bootstrap, linked with mlx_bridge.cpp and
// terminal.cpp.

extern fn gm_load(model: i64, max_pos: i64) (r: i64)
extern fn gm_max_pos() (r: i64)
extern fn gm_forward(ids: i64, n: i64, pos: i64) (r: i64)
extern fn gm_is_stop(id: i64) (r: i64)
extern fn gm_tokenize(text: i64, len: i64, out: i64, max: i64) (r: i64)
extern fn gm_print_token(id: i64) (r: i64)
extern fn gm_print_end() (r: i64)
extern fn gm_read_line(buf: i64, max: i64, prompt: i64) (r: i64)
extern fn gm_answer_begin() (r: i64)
extern fn gm_answer_end() (r: i64)
extern fn gm_interrupted() (r: i64)
extern fn gm_time_ms() (r: i64)

let g_line_max: i64 = 65536

let g_text: i64 = 0       // the text of the turn for the tokenizer
let g_text_len: i64 = 0
let g_text_cap: i64 = 0
let g_ids: i64 = 0        // its tokens (i64 each)
let g_ids_cap: i64 = 0
let g_one: i64 = 0        // room for one token
let g_line: i64 = 0       // a line of the standard input

let g_pos: i64 = 0        // the next position of the conversation
let g_open: i64 = 0       // 1 when the last answer still needs <turn|>\n
let g_max_pos: i64 = 0
let g_reply: i64 = 2048
let g_system: i64 = 0     // the system text, or 0

// === Text ===

fn str_len(s: i64) (r: i64) {
    mut r = 0
    while __byte_load(s, r) != 0 {
        mut r = r + 1
    }
}

fn str_eq(a: i64, b: i64) (r: i64) {
    let i: i64 = 0
    mut r = 1
    let go: i64 = 1
    while go == 1 {
        let ca: i64 = __byte_load(a, i)
        let cb: i64 = __byte_load(b, i)
        if ca != cb {
            mut r = 0
            mut go = 0
        } else if ca == 0 {
            mut go = 0
        }
        mut i = i + 1
    }
}

// The number written in s, or -1.
fn parse_num(s: i64) (r: i64) {
    mut r = 0
    let i: i64 = 0
    let c: i64 = __byte_load(s, 0)
    if c == 0 {
        mut r = -1
    }
    while c != 0 {
        if c < 48 || c > 57 {
            mut r = -1
            mut c = 0
        } else {
            mut r = r * 10 + c - 48
            mut i = i + 1
            mut c = __byte_load(s, i)
        }
    }
}

fn write_all(fd: i64, p: i64, n: i64) (r: i64) {
    mut r = 0
    while r < n {
        let w: i64 = __syscall(4, fd, p + r, n - r)
        if w <= 0 {
            mut n = r
        } else {
            mut r = r + w
        }
    }
}

fn put(s: i64) (r: i64) {
    mut r = write_all(1, s, str_len(s))
}

fn eput(s: i64) (r: i64) {
    mut r = write_all(2, s, str_len(s))
}

// n in decimal on fd.
fn put_num(fd: i64, n: i64) (r: i64) {
    let buf: i64 = __malloc(32)
    let i: i64 = 31
    if n < 0 {
        mut r = write_all(fd, "-", 1)
        mut n = 0 - n
    }
    if n == 0 {
        mut i = i - 1
        __byte_store(buf, i, 48)
    }
    while n > 0 {
        mut i = i - 1
        __byte_store(buf, i, 48 + n % 10)
        mut n = n / 10
    }
    mut r = write_all(fd, buf + i, 31 - i)
}

fn text_reset() (r: i64) {
    mut g_text_len = 0
    mut r = 0
}

// Add the n bytes at p to the turn's text (0 when there is no room).
fn text_add_n(p: i64, n: i64) (r: i64) {
    mut r = 0
    if g_text_len + n <= g_text_cap {
        let i: i64 = 0
        while i < n {
            __byte_store(g_text, g_text_len + i, __byte_load(p, i))
            mut i = i + 1
        }
        mut g_text_len = g_text_len + n
        mut r = 1
    }
}

fn text_add(s: i64) (r: i64) {
    mut r = text_add_n(s, str_len(s))
}

// === Running the model ===

// Run the turn's text through the model at g_pos.  Returns the token
// after it, -1 when it does not fit or the model failed, -2 when the
// conversation is too long (nothing was run).
fn run_text() (r: i64) {
    let n: i64 = gm_tokenize(g_text, g_text_len, g_ids, g_ids_cap)
    if n < 0 || n > g_ids_cap {
        mut r = eput("gemma4_mlx: the tokenizer failed\n")
        mut r = -1
    } else if g_pos + n + 3 > g_max_pos {
        mut r = eput("(the conversation is too long: /clear starts a new one)\n")
        mut r = -2
    } else {
        mut r = gm_forward(g_ids, n, g_pos)
        if r >= 0 {
            mut g_pos = g_pos + n
        }
    }
}

// Print the answer that begins with token next, at most limit tokens.
// Returns the number of tokens printed, or -1 when the model failed.
fn answer(next: i64, limit: i64) (r: i64) {
    let start: i64 = gm_time_ms()
    let n: i64 = 0
    let go: i64 = 1
    let full: i64 = 0
    while go == 1 {
        if gm_is_stop(next) == 1 {
            mut go = 0
        } else if n >= limit {
            mut go = 0
        } else if gm_interrupted() == 1 {
            mut go = 0
        } else if g_pos + 3 > g_max_pos {
            mut full = 1
            mut go = 0
        } else {
            mut r = gm_print_token(next)
            mut n = n + 1
            __mem_store(g_one, next)
            mut next = gm_forward(g_one, 1, g_pos)
            mut g_pos = g_pos + 1
            if next < 0 {
                mut go = 0
            }
        }
    }
    mut r = gm_print_end()
    mut r = put("\n")
    if full == 1 {
        mut r = eput("(the conversation is full: /clear starts a new one)\n")
    }
    let ms: i64 = gm_time_ms() - start
    if ms < 1 {
        mut ms = 1
    }
    mut r = eput("[")
    mut r = put_num(2, n)
    mut r = eput(" tokens, ")
    let tenths: i64 = n * 10000 / ms
    mut r = put_num(2, tenths / 10)
    mut r = eput(".")
    mut r = put_num(2, tenths % 10)
    mut r = eput(" tokens/s]\n")
    mut r = n
    if next < 0 {
        mut r = -1
    }
}

// One message of the conversation and its answer.
fn turn(msg: i64, len: i64) (r: i64) {
    mut r = text_reset()
    if g_pos == 0 {
        mut r = text_add("<bos>")
        if g_system != 0 {
            mut r = text_add("<|turn>system\n")
            mut r = text_add(g_system)
            mut r = text_add("<turn|>\n")
        }
    }
    if g_open == 1 {
        mut r = text_add("<turn|>\n")
    }
    mut r = text_add("<|turn>user\n")
    mut r = text_add_n(msg, len)
    if text_add("<turn|>\n<|turn>model\n") == 0 {
        mut r = eput("(the message is too long)\n")
    } else {
        mut r = gm_answer_begin()
        let next: i64 = run_text()
        if next >= 0 {
            mut g_open = 1
            mut next = answer(next, g_reply)
        }
        if next == -1 {
            mut r = eput("(the model failed: a new conversation starts)\n")
            mut g_pos = 0
            mut g_open = 0
        }
        mut r = gm_answer_end()
    }
}

fn chat() (r: i64) {
    let go: i64 = 1
    while go == 1 {
        let n: i64 = gm_read_line(g_line, g_line_max, "> ")
        if n == -1 {
            mut go = 0
        } else if n > 0 {
            if str_eq(g_line, "/quit") == 1 || str_eq(g_line, "/exit") == 1 {
                mut go = 0
            } else if str_eq(g_line, "/clear") == 1 {
                mut g_pos = 0
                mut g_open = 0
                mut r = eput("(a new conversation)\n")
            } else {
                mut r = turn(g_line, n)
            }
        }
    }
    mut r = 0
}

// <bos>text and the tokens after it, without the turn format.
fn raw(text: i64, tokens: i64) (r: i64) {
    mut r = text_reset()
    mut r = text_add("<bos>")
    if text_add(text) == 0 {
        mut r = eput("(the text is too long)\n")
        mut r = 1
    } else {
        mut r = gm_answer_begin()
        let next: i64 = run_text()
        if next >= 0 {
            mut next = answer(next, tokens)
        }
        mut r = gm_answer_end()
        mut r = 0
        if next < 0 {
            mut r = 1
        }
    }
}

fn usage() (r: i64) {
    mut r = eput("usage: gemma4_mlx MODEL [--system TEXT] [--reply N] [--max-pos P] [PROMPT]\n")
    mut r = eput("       gemma4_mlx MODEL --raw TEXT [--tokens N] [--max-pos P]\n")
    mut r = 2
}

fn main(argc: i32, argv: i64) (r: i32) {
    let n_args: i64 = argc
    let model: i64 = 0
    let prompt: i64 = 0
    let raw_text: i64 = 0
    let tokens: i64 = 32
    let max_pos: i64 = 8192
    let bad: i64 = 0
    let i: i64 = 1
    while i < n_args {
        let a: i64 = __mem_load(argv + i * 8)
        let v: i64 = 0
        if i + 1 < n_args {
            mut v = __mem_load(argv + i * 8 + 8)
        }
        if str_eq(a, "--system") == 1 && v != 0 {
            mut g_system = v
            mut i = i + 1
        } else if str_eq(a, "--reply") == 1 && v != 0 {
            mut g_reply = parse_num(v)
            if g_reply < 1 {
                mut bad = 1
            }
            mut i = i + 1
        } else if str_eq(a, "--tokens") == 1 && v != 0 {
            mut tokens = parse_num(v)
            if tokens < 1 {
                mut bad = 1
            }
            mut i = i + 1
        } else if str_eq(a, "--max-pos") == 1 && v != 0 {
            mut max_pos = parse_num(v)
            if max_pos < 64 {
                mut bad = 1
            }
            mut i = i + 1
        } else if str_eq(a, "--raw") == 1 && v != 0 {
            mut raw_text = v
            mut i = i + 1
        } else if __byte_load(a, 0) == 45 {
            mut bad = 1
        } else if model == 0 {
            mut model = a
        } else if prompt == 0 {
            mut prompt = a
        } else {
            mut bad = 1
        }
        mut i = i + 1
    }
    if model == 0 || bad == 1 || (prompt != 0 && raw_text != 0) {
        mut r = usage()
    } else if gm_load(model, max_pos) != 0 {
        mut r = 1
    } else {
        mut g_max_pos = gm_max_pos()
        mut g_line = __malloc(g_line_max)
        mut g_text_cap = g_line_max + 256
        if g_system != 0 {
            mut g_text_cap = g_text_cap + str_len(g_system)
        }
        if prompt != 0 {
            mut g_text_cap = g_text_cap + str_len(prompt)
        }
        if raw_text != 0 {
            mut g_text_cap = g_text_cap + str_len(raw_text)
        }
        mut g_text = __malloc(g_text_cap)
        mut g_ids_cap = g_text_cap + 16
        mut g_ids = __malloc(g_ids_cap * 8)
        mut g_one = __malloc(8)
        if raw_text != 0 {
            mut r = raw(raw_text, tokens)
        } else if prompt != 0 {
            mut r = turn(prompt, str_len(prompt))
            mut r = 0
        } else {
            mut r = eput("Gemma 4 on the GPU (MLX).  /clear starts a new conversation, /quit ends.\n")
            mut r = chat()
        }
    }
}
