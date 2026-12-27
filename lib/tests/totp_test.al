// lib/tests/totp_test.al: lib/totp.al, lib/base32.al, lib/sha1.al and the
// HMAC-SHA512 of lib/sha512.al by commands on the standard input, one per
// line, for lib/tests/totp_check.py.  Bytes are in hex ("-" for none);
// each command prints one line:
//
//   sha1 MSG                       SHA-1 of MSG, at once and in three pieces
//                                  (which must agree)
//   hmac ALG KEY MSG               HMAC of ALG (1 SHA-1, 2 SHA-256, 3 SHA-512),
//                                  at once and in pieces; the state is wiped
//   hotp ALG DIGITS KEY C          hotp(key, C, DIGITS, ALG)
//   totp ALG DIGITS PERIOD T0 KEY T
//                                  the code at T with Otp and with hotp and
//                                  totp_step (which must agree), its text and
//                                  o.left(T)
//   find ALG DIGITS KEY CODE FROM TO
//                                  hotp_find
//   verify HOTP ALG DIGITS PERIOD KEY COUNTER TEXT T WINDOW
//                                  o.verify(TEXT, T, WINDOW) of an Otp with
//                                  that counter: its result and the counter after
//   code TEXT DIGITS               totp_code
//   b32 PAD BYTES                  b32_put (PAD 1: with =)
//   unb32 TEXT                     b32_into: the bytes, or -1
//   uri TEXT                       Otp::parse: kind alg digits period counter
//                                  issuer account key, and its o.uri(); or err
//                                  and the text of the error
//   make HOTP ALG DIGITS PERIOD COUNTER ISSUER ACCOUNT KEY
//                                  o.uri() of an Otp of these
//   create ISSUER ACCOUNT          Otp::create: its uri and its key

import "lib/totp.al"
import "lib/os.al"

let g_in: [u8]
let g_at: i64 = 0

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

fn digit(c: i64) (r: i64) {
    mut r = c - '0'
    if c >= 'a' { mut r = c - 'a' + 10 }
}

// The bytes of the next word, in hex ("-" for none), in a slice of their own.
fn bytes() (r: [u8]) {
    let w: [u8] = word()
    if w.len == 1 && w[0] == '-' {
        mut r = make([u8], 0)
    } else {
        mut r = make([u8], w.len / 2)
        for i in 0..r.len {
            mut r[i] = digit(w[2 * i]) * 16 + digit(w[2 * i + 1])
        }
    }
}

// A whole number, maybe with a - in front.
fn num() (r: i64) {
    let w: [u8] = word()
    let neg: bool = w.len > 0 && w[0] == '-'
    mut r = 0
    for i in 0..w.len {
        if w[i] != '-' { mut r = r * 10 + w[i] - '0' }
    }
    if neg { mut r = -r }
}

fn is(w: [u8], s: string) (r: bool) {
    mut r = w.len == __str_len(s)
    for i in 0..w.len {
        if r && w[i] != __byte_load(s, i) { mut r = false }
    }
}

// The bytes of p in hex, "-" for none, and no line end.
fn hex(p: [u8]) (r: i64) {
    let out: [u8] = make([u8], p.len * 2 + 2)
    for i in 0..p.len {
        let v: i64 = p[i]
        mut out[i * 2] = (v >> 4) + '0' + ((v >> 4) / 10) * 39
        mut out[i * 2 + 1] = (v & 15) + '0' + ((v & 15) / 10) * 39
    }
    if p.len == 0 {
        mut out[0] = '-'
    }
    __print_str(out.ptr)
    free(out)
    mut r = 0
}

fn hex_str(s: string) (r: i64) {
    mut r = hex(view([u8], s, __str_len(s)))
}

// A new string of the bytes.
fn text_of(p: [u8]) (s: string) {
    mut s = str_from(p)
}

fn do_sha1() (r: i64) {
    let m: [u8] = bytes()
    let d: [u8] = make([u8], 20)
    let d2: [u8] = make([u8], 20)
    mut r = sha1(m, d)
    let st: i64 = __malloc(sha1_size())
    mut r = sha1_init(st)
    let a: i64 = m.len / 3
    let b: i64 = m.len - m.len / 5
    mut r = sha1_add(st, m.ptr, a)
    mut r = sha1_add(st, m.ptr + a, b - a)
    mut r = sha1_add(st, m.ptr + b, m.len - b)
    mut r = sha1_end(st, d2.ptr)
    let same: bool = true
    for i in 0..20 {
        if d[i] != d2[i] { mut same = false }
    }
    if same {
        mut r = hex(d)
        println("")
    } else {
        println("pieces differ")
    }
}

fn do_hmac() (r: i64) {
    let alg: i64 = num()
    let key: [u8] = bytes()
    let m: [u8] = bytes()
    let n: i64 = totp_mac_len(alg)
    let d: [u8] = make([u8], n)
    let d2: [u8] = make([u8], n)
    let st: i64 = __malloc(2976)
    let a: i64 = m.len / 3
    if alg == TOTP_SHA1 {
        mut r = hmac_sha1(key, m, d)
        mut r = hmac_sha1_init(st, key.ptr, key.len)
        mut r = hmac_sha1_add(st, m.ptr, a)
        mut r = hmac_sha1_add(st, m.ptr + a, m.len - a)
        mut r = hmac_sha1_end(st, d2.ptr)
    } else if alg == TOTP_SHA256 {
        mut r = hmac_sha256(key, m, d)
        mut r = hmac_sha256_init(st, key.ptr, key.len)
        mut r = hmac_sha256_add(st, m.ptr, a)
        mut r = hmac_sha256_add(st, m.ptr + a, m.len - a)
        mut r = hmac_sha256_end(st, d2.ptr)
    } else {
        mut r = hmac_sha512(key, m, d)
        mut r = hmac_sha512_init(st, key.ptr, key.len)
        mut r = hmac_sha512_add(st, m.ptr, a)
        mut r = hmac_sha512_add(st, m.ptr + a, m.len - a)
        mut r = hmac_sha512_end(st, d2.ptr)
    }
    let same: i64 = 1
    for i in 0..n {
        if d[i] != d2[i] { mut same = 0 }
    }
    let size: i64 = hmac_sha512_size()
    if alg == TOTP_SHA1 { mut size = hmac_sha1_size() }
    if alg == TOTP_SHA256 { mut size = hmac_sha256_size() }
    for i in 0..size {
        if __byte_load(st, i) != 0 { mut same = 2 }
    }
    if same == 1 {
        mut r = hex(d)
        println("")
    } else if same == 0 {
        println("pieces differ")
    } else {
        println("the state is not wiped")
    }
}

fn do_hotp() (r: i64) {
    let alg: i64 = num()
    let digits: i64 = num()
    let key: [u8] = bytes()
    let c: i64 = num()
    println(hotp(key, c, digits, alg))
    mut r = 0
}

fn do_totp() (r: i64) {
    let alg: i64 = num()
    let digits: i64 = num()
    let period: i64 = num()
    let t0: i64 = num()
    let key: [u8] = bytes()
    let t: i64 = num()
    let o = Otp::totp(key)
    mut o.alg = alg
    mut o.digits = digits
    mut o.period = period
    mut o.t0 = t0
    let code: i64 = o.code(t)
    let code2: i64 = hotp(key, totp_step(t, t0, period), digits, alg)
    if code != code2 {
        println("Otp and hotp differ")
    } else {
        let s: string = o.text(t)
        let left: i64 = o.left(t)
        println(format("{code} {s} {left}"))
        str_free(s)
    }
    o.free()
    mut r = 0
}

fn do_find() (r: i64) {
    let alg: i64 = num()
    let digits: i64 = num()
    let key: [u8] = bytes()
    let code: i64 = num()
    let from: i64 = num()
    let to: i64 = num()
    println(hotp_find(key, code, from, to, digits, alg))
    mut r = 0
}

fn do_verify() (r: i64) {
    let kind: i64 = num()
    let alg: i64 = num()
    let digits: i64 = num()
    let period: i64 = num()
    let key: [u8] = bytes()
    let counter: i64 = num()
    let text: [u8] = bytes()
    let t: i64 = num()
    let window: i64 = num()
    let o = Otp::totp(key)
    mut o.hotp = kind == 1
    mut o.alg = alg
    mut o.digits = digits
    mut o.period = period
    mut o.counter = counter
    let s: string = text_of(text)
    let c: i64 = o.verify(s, t, window)
    println(format("{c} {o.counter}"))
    str_free(s)
    o.free()
    mut r = 0
}

fn do_code() (r: i64) {
    let text: [u8] = bytes()
    let digits: i64 = num()
    println(totp_code(text, digits))
    mut r = 0
}

fn do_b32() (r: i64) {
    let pad: i64 = num()
    let p: [u8] = bytes()
    let b = make(Buf)
    mut r = buf_init(b, 16)
    mut r = b32_put(b, p, pad == 1)
    let t: [u8] = buf_view(b)
    if t.len == 0 {
        println("-")
    } else {
        mut r = os_write_all(1, t)
        println("")
    }
    mut r = buf_free(b)
    free(b)
}

fn do_unb32() (r: i64) {
    let t: [u8] = bytes()
    let out: [u8] = make([u8], b32_size(t))
    let n: i64 = b32_into(out, t)
    if n < 0 {
        println(n)
    } else {
        // the test prints the key: it is known
        mut r = hex(public(out[0..n]))
        println("")
    }
}

// The fields of an Otp on one line: kind alg digits period counter
// issuer account key (the names and the key in hex).
fn show(o: *Otp) (r: i64) {
    let kind: string = "totp"
    if o.hotp { mut kind = "hotp" }
    __print_str(format("{kind} {o.alg} {o.digits} {o.period} {o.counter} "))
    mut r = hex_str(o.issuer)
    __print_str(" ")
    mut r = hex_str(o.account)
    __print_str(" ")
    mut r = hex(public(o.key))
}

fn do_uri() (r: i64) {
    let t: [u8] = bytes()
    let s: string = text_of(t)
    match Otp::parse(s) {
        Ok(o) => {
            mut r = show(o)
            let u: string = o.uri()
            println(format(" {u}"))
            str_free(u)
            o.free()
        }
        Err(e) => {
            println(format("err {e}"))
        }
    }
    str_free(s)
    mut r = 0
}

fn do_make() (r: i64) {
    let kind: i64 = num()
    let alg: i64 = num()
    let digits: i64 = num()
    let period: i64 = num()
    let counter: i64 = num()
    let issuer: string = text_of(bytes())
    let account: string = text_of(bytes())
    let key: [u8] = bytes()
    let o = Otp::totp(key)
    if kind == 1 {
        free(o)
        mut o = Otp::hotp(key, counter)
    }
    mut o.alg = alg
    mut o.digits = digits
    mut o.period = period
    o.name(issuer, account)
    let u: string = o.uri()
    println(u)
    str_free(u)
    o.free()
    mut r = 0
}

fn do_create() (r: i64) {
    let issuer: string = text_of(bytes())
    let account: string = text_of(bytes())
    let Some(o) = Otp::create(issuer, account) else {
        println("no random bytes")
        return 0
    }
    let u: string = o.uri()
    __print_str(format("{u} "))
    str_free(u)
    let s: string = o.secret_text()
    __print_str(format("{s} "))
    str_free(s)
    mut r = hex(public(o.key))
    println("")
    o.free()
}

fn main() (r: i64) {
    let cap: i64 = 1 << 24
    mut g_in = make([u8], cap)
    let n: i64 = 0
    let k: i64 = 1
    while k > 0 && n < cap {
        mut k = __os_read(0, g_in.ptr + n, cap - n)
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
    let e: i64 = 0
    while g_at < g_in.len {
        let c: [u8] = word()
        if is(c, "sha1") {
            mut e = do_sha1()
        } else if is(c, "hmac") {
            mut e = do_hmac()
        } else if is(c, "hotp") {
            mut e = do_hotp()
        } else if is(c, "totp") {
            mut e = do_totp()
        } else if is(c, "find") {
            mut e = do_find()
        } else if is(c, "verify") {
            mut e = do_verify()
        } else if is(c, "code") {
            mut e = do_code()
        } else if is(c, "b32") {
            mut e = do_b32()
        } else if is(c, "unb32") {
            mut e = do_unb32()
        } else if is(c, "uri") {
            mut e = do_uri()
        } else if is(c, "make") {
            mut e = do_make()
        } else if is(c, "create") {
            mut e = do_create()
        } else if c.len > 0 {
            println("unknown command")
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
