// lib/tests/input.al: what the test programs of this folder share.  Most
// of them read commands from their standard input, one per line, words
// with spaces between them, and print one line for each (the check in
// Python beside each program sends the commands and compares the lines):
//
//   input_read(cap)   reads the standard input, at most cap bytes
//   word()            the next word of the line (empty at its end)
//   num()             the next word as a whole number, -12 too
//   bytes()           the next word, bytes in hex ("-" for none)
//   is(w, "name")     true when the word w is this text
//   line(p)           prints the bytes p in hex and ends the line
//   line_dash(p)      the same, "-" for no bytes
//
// g_in is the input and g_at the place in it; the loop of a program is
//
//   input_read(1 << 20)
//   while g_at < g_in.len {
//       let w: [u8] = word()
//       if is(w, "add") { println(num() + num()) }
//       ...
//       while g_at < g_in.len && g_in[g_at] != '\n' { mut g_at = g_at + 1 }
//       mut g_at = g_at + 1
//   }

let g_in: [u8]
let g_at: i64 = 0

fn input_read(cap: i64) {
    mut g_in = make([u8], cap)
    let n: i64 = 0
    let k: i64 = 1
    while k > 0 && n < cap {
        mut k = __os_read(0, g_in.ptr + n, cap - n)
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
}

fn word() (r: [u8]) {
    while g_at < g_in.len && g_in[g_at] == ' ' {
        mut g_at = g_at + 1
    }
    let start: i64 = g_at
    while g_at < g_in.len && g_in[g_at] != ' ' && g_in[g_at] != '\n' {
        mut g_at = g_at + 1
    }
    mut r = g_in[start..g_at]
}

// The value of a hex digit (small letters).
fn digit(c: i64) (r: i64) {
    mut r = c - '0'
    if c >= 'a' { mut r = c - 'a' + 10 }
}

// The whole number that the digits of w spell, with a - before them or
// without.
fn num_of(w: [u8]) (r: i64) {
    let neg: bool = w.len > 0 && w[0] == '-'
    mut r = 0
    for c in w {
        if c >= '0' && c <= '9' { mut r = r * 10 + c - '0' }
    }
    if neg { mut r = -r }
}

fn num() (r: i64) {
    mut r = num_of(word())
}

fn bytes() (r: [u8]) {
    let w: [u8] = word()
    mut r = make([u8], w.len / 2)
    for i in 0..r.len {
        mut r[i] = digit(w[2 * i]) * 16 + digit(w[2 * i + 1])
    }
}

fn is(w: [u8], s: string) (r: bool) {
    mut r = w.len == str_len(s)
    for i in 0..w.len {
        if r && w[i] != str_at(s, i) { mut r = false }
    }
}

fn line(p: [u8]) (r: i64) {
    let out: [u8] = make([u8], p.len * 2 + 2)
    for i in 0..p.len {
        let v: i64 = p[i]
        mut out[i * 2] = (v >> 4) + 48 + ((v >> 4) / 10) * 39
        mut out[i * 2 + 1] = (v & 15) + 48 + ((v & 15) / 10) * 39
    }
    __print_str_ln(out.ptr)
    free(out)
    mut r = 0
}

fn line_dash(p: [u8]) (r: i64) {
    if p.len == 0 {
        println("-")
    } else {
        mut r = line(p)
    }
    mut r = 0
}
