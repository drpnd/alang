// alang_main.al — Entry point for pure alang Gemma-4 inference
// Multi-token generation loop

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
    if n < 0 {
        mut isneg = 1
        mut n = 0 - n
    }
    if n == 0 {
        __byte_store(buf, 29, 48)
        mut i = 29
    }
    while n > 0 {
        mut i = i - 1
        __byte_store(buf, i, 48 + n % 10)
        mut n = n / 10
    }
    if isneg == 1 {
        mut i = i - 1
        __byte_store(buf, i, 45)
    }
    let w: i64 = sys_write(1, buf + i, 30 - i)
}

fn print_f32(val: f32) {
    let scaled: i64 = val * 1000
    print_int(scaled)
}

fn print_nl() {
    let nl: i64 = __malloc(2)
    __byte_store(nl, 0, 10)
    __byte_store(nl, 1, 0)
    let w: i64 = sys_write(1, nl, 1)
}

fn print_tok(tok: i64) {
    // Print token as "T:NNNN "
    let b: i64 = __malloc(16)
    __byte_store(b, 0, 84)  // T
    __byte_store(b, 1, 58)  // :
    __byte_store(b, 2, 0)
    print_str(b)
    print_int(tok)
    __byte_store(b, 0, 32)  // space
    __byte_store(b, 1, 0)
    print_str(b)
}

fn main(argc: i32, argv: i64) (r: i32) {
    let b: i64 = __malloc(32)
    __byte_store(b, 0, 71)  // G
    __byte_store(b, 1, 101) // e
    __byte_store(b, 2, 109) // m
    __byte_store(b, 3, 109) // m
    __byte_store(b, 4, 97)  // a
    __byte_store(b, 5, 45)  // -
    __byte_store(b, 6, 52)  // 4
    __byte_store(b, 7, 0)
    print_str(b)
    print_nl()

    if argc < 2 {
        mut r = 1
        return
    }

    let mp: i64 = __mem_load(argv + 8)

    // Check for --e4b flag
    if argc > 2 {
        let arg2: i64 = __mem_load(argv + 16)
        // Check if arg2 starts with "--e4b"
        if __byte_load(arg2, 0) == 45 {
            if __byte_load(arg2, 1) == 45 {
                if __byte_load(arg2, 2) == 101 {
                    if __byte_load(arg2, 3) == 52 {
                        if __byte_load(arg2, 4) == 98 {
                            mut g_model_type = 1
                        }
                    }
                }
            }
        }
    }
    __byte_store(b, 0, 76)  // L
    __byte_store(b, 1, 111) // o
    __byte_store(b, 2, 97)  // a
    __byte_store(b, 3, 100) // d
    __byte_store(b, 4, 105) // i
    __byte_store(b, 5, 110) // n
    __byte_store(b, 6, 103) // g
    __byte_store(b, 7, 0)
    print_str(b)
    print_nl()

    alang_init()
    alang_load_model(mp)
    alang_reset_kv()

    if g_embed_offset < 0 {
        __byte_store(b, 0, 70)  // F
        __byte_store(b, 1, 97)  // a
        __byte_store(b, 2, 105) // i
        __byte_store(b, 3, 108) // l
        __byte_store(b, 4, 0)
        print_str(b)
        print_nl()
        mut r = 1
        return
    }

    __byte_store(b, 0, 79)  // O
    __byte_store(b, 1, 75)  // K
    __byte_store(b, 2, 0)
    print_str(b)
    print_nl()

    // Generation loop: start with BOS token (2), generate 10 tokens
    let pos: i64 = 0
    let tok: i64 = 2
    let n_gen: i64 = 10
    let gi: i64 = 0
    while gi < n_gen {
        let next_tok: i64 = alang_forward(tok, pos)
        // Debug: print first hidden state value and logit[0]
        let dbg: i64 = __malloc(16)
        __byte_store(dbg, 0, 72)  // H
        __byte_store(dbg, 1, 58)  // :
        __byte_store(dbg, 2, 0)
        print_str(dbg)
        print_int(g_dbg_embed)
        __byte_store(dbg, 0, 32)  // space
        print_str(dbg)
        __byte_store(dbg, 0, 80)  // P
        __byte_store(dbg, 1, 58)  // :
        print_str(dbg)
        print_f32(g_dbg_ple_ctx)
        print_str(dbg)
        print_tok(next_tok)
        mut tok = next_tok
        mut pos = pos + 1
        mut gi = gi + 1
    }
    print_nl()

    mut r = 0
}
