// alang_main.al — Entry point for pure alang Gemma-4 inference
fn sys_write(fd: i64, buf: i64, len: i64) (r: i64) {
    mut r = __syscall(g_sys_write, fd, buf, len)
}
fn print_str(s: i64) {
    let len: i64 = 0
    while __byte_load(s, len) != 0 { mut len = len + 1 }
    let w: i64 = sys_write(1, s, len)
}
fn print_int(n: i64) {
    let buf: i64 = __malloc(32)
    let i: i64 = 30
    __byte_store(buf, 30, 0)
    let isneg: i64 = 0
    if n < 0 { mut isneg = 1; mut n = 0 - n }
    if n == 0 { __byte_store(buf, 29, 48); mut i = 29 }
    while n > 0 {
        mut i = i - 1
        __byte_store(buf, i, 48 + n % 10)
        mut n = n / 10
    }
    if isneg == 1 { mut i = i - 1; __byte_store(buf, i, 45) }
    let w: i64 = sys_write(1, buf + i, 30 - i)
}
fn print_nl() {
    let nl: i64 = __malloc(2)
    __byte_store(nl, 0, 10)
    __byte_store(nl, 1, 0)
    let w: i64 = sys_write(1, nl, 1)
}
fn print_byte(c: i64) {
    let b: i64 = __malloc(1)
    __byte_store(b, 0, c)
    let w: i64 = sys_write(1, b, 1)
}

fn main(argc: i32, argv: i64) (r: i32) {
    let b: i64 = __malloc(16)
    __byte_store(b, 0, 71)
    __byte_store(b, 1, 0)
    print_str(b)
    print_nl()
    if argc < 2 {
        mut r = 1
        return
    }
    // Parse arguments: look for --e4b flag and model path
    let ai: i64 = 1
    let mp: i64 = 0
    while ai < argc {
        let argp: i64 = __mem_load(argv + ai * 8)
        // Check if arg starts with "--e4b"
        if __byte_load(argp) == 45 {
            if __byte_load(argp + 1) == 45 {
                if __byte_load(argp + 2) == 101 {
                    if __byte_load(argp + 3) == 52 {
                        if __byte_load(argp + 4) == 98 {
                            mut g_model_type = 1
                        }
                    }
                }
            }
        }
        if __byte_load(argp) != 45 {
            mut mp = argp
        }
        mut ai = ai + 1
    }
    if mp == 0 {
        mut r = 1
        return
    }
    __byte_store(b, 0, 76)
    __byte_store(b, 1, 0)
    print_str(b)
    print_nl()
    alang_init()
    // Debug: print "I" after init
    __byte_store(b, 0, 73)
    __byte_store(b, 1, 0)
    print_str(b)
    print_nl()
    alang_load_model(mp)
    // Debug: print "D" after load_model
    __byte_store(b, 0, 68)
    __byte_store(b, 1, 0)
    print_str(b)
    print_nl()
    alang_reset_kv()
    if g_embed_offset < 0 {
        __byte_store(b, 0, 70)
        __byte_store(b, 1, 0)
        print_str(b)
        print_nl()
        mut r = 1
        return
    }
    __byte_store(b, 0, 79)
    __byte_store(b, 1, 75)
    __byte_store(b, 2, 0)
    print_str(b)
    print_nl()
    // Print weight load stats
    print_int(g_weight_ok)
    print_byte(32)
    print_int(g_weight_fail)
    print_byte(10)

    // Prompt: BOS + "The capital of France is"
    // Token IDs: [2, 818, 5279, 529, 7001, 563]
    let tok_buf: i64 = __malloc(256 * 8)
    __mem_store(tok_buf, 2)       // BOS
    __mem_store(tok_buf + 8, 818)   // "The"
    __mem_store(tok_buf + 16, 5279) // " capital"
    __mem_store(tok_buf + 24, 529)  // " of"
    __mem_store(tok_buf + 32, 7001) // " France"
    __mem_store(tok_buf + 40, 563)  // " is"
    let n_prompt: i64 = 6
    // Process prompt tokens
    let pos: i64 = 0
    let pi: i64 = 0
    let last_tok: i64 = 0
    while pi < n_prompt {
        let ptok: i64 = __mem_load(tok_buf + pi * 8)
        mut last_tok = alang_forward(ptok, pos)
        mut pos = pos + 1
        mut pi = pi + 1
    }

    // Print first generated token
    print_int(last_tok)
    print_byte(32)
    // Generate 9 more tokens
    let gi: i64 = 0
    while gi < 2 {
        mut last_tok = alang_forward(last_tok, pos)
        mut pos = pos + 1
        print_int(last_tok)
        print_byte(32)
        mut gi = gi + 1
    }
    print_nl()
    mut r = 0
}
