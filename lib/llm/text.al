// The LLM library (lib/llm): text, numbers in text, the output,
// the end of the program with a message, and the arguments.
//
// Texts are slices [u8] where they can be; a C string (an address of
// bytes that end with a zero byte, as literals and argv give them) is
// made a slice by cs.  The program's name in messages is the backend's
// (be_name, backend.al).

import "lib/term.al"

// === Printing ===

let g_out: i64 = 0      // a buffer for one line of output

fn str_len(s: string) (r: i64) {
    mut r = 0
    while __byte_load(s, r) != 0 {
        mut r = r + 1
    }
}

fn put_str(fd: i64, s: string) (r: i64) {
    mut r = __os_write(fd, s, str_len(s))
}

// The digits of n.
fn put_num(fd: i64, n: i64) (r: i64) {
    let i: i64 = 30
    let neg: i64 = 0
    if n < 0 {
        mut neg = 1
        mut n = 0 - n
    }
    if n == 0 {
        __byte_store(g_out, i, '0')
        mut i = i - 1
    }
    while n > 0 {
        __byte_store(g_out, i, 48 + n % 10)
        mut n = n / 10
        mut i = i - 1
    }
    if neg == 1 {
        __byte_store(g_out, i, '-')
        mut i = i - 1
    }
    mut r = __os_write(fd, g_out + i + 1, 30 - i)
}

// x with one digit after the point (x >= 0).
fn put_fixed1(fd: i64, x: f64) (r: i64) {
    let t: i64 = __f2i(x * 10.0 + 0.5)
    mut r = put_num(fd, t / 10)
    mut r = put_str(fd, ".")
    mut r = put_num(fd, t % 10)
}

fn put_char(fd: i64, c: i64) (r: i64) {
    __byte_store(g_out, 40, c)
    mut r = __os_write(fd, g_out + 40, 1)
}

// "NAME: msg" and a newline on the standard error (NAME the program's),
// then the end of the program with status 1.  (The terminal gives whole
// lines again, should the chat have had its keys: lib/term.al.)
fn fail(msg: string) (r: i64) {
    mut r = put_str(2, be_name())
    mut r = put_str(2, ": ")
    mut r = put_str(2, msg)
    mut r = put_char(2, 10)
    term_end()
    __os_exit(1)
}

// msg and a newline on the standard error, then the end of the program.
fn fail_bare(msg: string) (r: i64) {
    mut r = put_str(2, msg)
    mut r = put_char(2, 10)
    term_end()
    __os_exit(1)
}

// "NAME: what msg" (what a C string, such as a path) and the end.
fn fail_about(what: string, msg: string) (r: i64) {
    mut r = put_str(2, be_name())
    mut r = put_str(2, ": ")
    mut r = put_str(2, what)
    mut r = fail_bare(msg)
}

fn is_digit(c: i64) (r: i64) {
    mut r = 0
    if c >= '0' {
        if c <= '9' {
            mut r = 1
        }
    }
}

// The text s (ending with a zero byte) as a slice of its bytes.
fn cs(s: string) (r: [u8]) {
    mut r = view([u8], s, str_len(s))
}

// 1 when a and b hold the same bytes.
fn same(a: [u8], b: [u8]) (r: i64) {
    mut r = 0
    if a.len == b.len {
        mut r = 1
        let i: i64 = 0
        while i < a.len {
            if a[i] != b[i] {
                mut r = 0
                mut i = a.len
            }
            mut i = i + 1
        }
    }
}

// The first place at or after p in s where the text pat (ending with a
// zero byte) starts, or -1.
fn find_text(s: [u8], p: i64, pat: string) (r: i64) {
    let t: [u8] = cs(pat)
    mut r = -1
    while p + t.len <= s.len {
        if s[p] == t[0] {
            if same(s[p..p + t.len], t) == 1 {
                mut r = p
                mut p = s.len
            }
        }
        mut p = p + 1
    }
}

// The first place at or after p in s that holds the byte c, or -1.
fn find_byte(s: [u8], p: i64, c: i64) (r: i64) {
    mut r = -1
    while p < s.len {
        if s[p] == c {
            mut r = p
            mut p = s.len
        }
        mut p = p + 1
    }
}

// 1 when the text at p in s is word and a quote follows.
fn quoted_is(s: [u8], p: i64, word: string) (r: i64) {
    let t: [u8] = cs(word)
    mut r = 0
    if p >= 0 {
        if p + t.len < s.len {
            if same(s[p..p + t.len], t) == 1 {
                if s[p + t.len] == '"' {
                    mut r = 1
                }
            }
        }
    }
}

let g_num_end: i64 = 0

// The whole number that starts at the first digit at or after p in s;
// g_num_end is the place behind it (0 at s.len when there is none).
fn read_num(s: [u8], p: i64) (r: i64) {
    let go: i64 = 1
    while go == 1 {
        mut go = 0
        if p < s.len {
            if is_digit(s[p]) == 0 {
                mut p = p + 1
                mut go = 1
            }
        }
    }
    mut r = 0
    mut go = 1
    while go == 1 {
        mut go = 0
        if p < s.len {
            if is_digit(s[p]) == 1 {
                mut r = r * 10 + s[p] - '0'
                mut p = p + 1
                mut go = 1
            }
        }
    }
    mut g_num_end = p
}

// The bytes of src into dst from its start; their number.
fn mem_copy(dst: [u8], src: [u8]) (r: i64) {
    let i: i64 = 0
    let d: [u8] = dst[..src.len]
    for c in src {
        mut d[i] = c
        mut i = i + 1
    }
    mut r = src.len
}

// 1 when the text t is the text s (ending with a zero byte).
fn text_is(t: [u8], s: string) (r: i64) {
    mut r = same(t, cs(s))
}

fn is_space(c: i64) (r: i64) {
    mut r = 0
    if c == ' ' {
        mut r = 1
    }
    if c == '\t' {
        mut r = 1
    }
    if c == '\n' {
        mut r = 1
    }
    if c == '\r' {
        mut r = 1
    }
}

// t without spaces at either end (as the template's trim).
fn trim(t: [u8]) (r: [u8]) {
    let a: i64 = 0
    let b: i64 = t.len
    let go: i64 = 1
    while go == 1 {
        mut go = 0
        if a < b {
            if is_space(t[a]) == 1 {
                mut a = a + 1
                mut go = 1
            }
        }
    }
    mut go = 1
    while go == 1 {
        mut go = 0
        if b > a {
            if is_space(t[b - 1]) == 1 {
                mut b = b - 1
                mut go = 1
            }
        }
    }
    mut r = t[a..b]
}

// === Arguments ===

fn arg_is(a: i64, s: string) (r: i64) {
    let i: i64 = 0
    mut r = 1
    while __byte_load(s, i) != 0 {
        if __byte_load(a, i) != __byte_load(s, i) {
            mut r = 0
        }
        mut i = i + 1
    }
    if __byte_load(a, i) != 0 {
        mut r = 0
    }
}

fn arg_num(a: i64) (r: i64) {
    mut r = read_num(cs(a), 0)
}
