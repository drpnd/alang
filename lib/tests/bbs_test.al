// lib/tests/bbs_test.al: lib/bbs.al by commands on the standard input,
// one per line, bytes in hex ("-" for none), for lib/tests/bbs_check.py.
// Each prints one line:
//
//   keygen MATERIAL INFO DST    the secret key
//   pk SK                       its public key
//   msg M                       the scalar of the message M
//   sign SK PK HEADER M...      a signature of the messages
//   verify PK SIG HEADER M...   1 when right, else 0
//   prove PK SIG HEADER PH RAND SHOWN M...     a proof (SHOWN: indexes
//                               as 0,2,4 or "-"), or -1
//   pverify PK PROOF HEADER PH SHOWN M...       1 or 0 (the shown messages)
//   time L                      the milliseconds of the operations for L
//                               messages, one shown

import "lib/bbs.al"
import "lib/os.al"
import "lib/time.al"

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
    if c >= 'a' { mut r = c - 87 }
}

fn bytes() (r: [u8]) {
    let w: [u8] = word()
    mut r = make([u8], w.len / 2)
    for i in 0..r.len {
        mut r[i] = digit(w[2 * i]) * 16 + digit(w[2 * i + 1])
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

fn is(w: [u8], s: string) (r: bool) {
    mut r = w.len == __str_len(s)
    for i in 0..w.len {
        if r && w[i] != __str_at(s, i) { mut r = false }
    }
}

// the indexes of a word as 0,2,4 ("-": none)
fn indexes() (r: [i64]) {
    let w: [u8] = word()
    let n: i64 = 0
    if !(w.len == 1 && w[0] == '-') {
        mut n = 1
        for i in 0..w.len {
            if w[i] == ',' { mut n = n + 1 }
        }
    }
    mut r = make([i64], n + 1)
    mut r = r[0..n]
    let k: i64 = 0
    let v: i64 = 0
    if n > 0 {
        for i in 0..w.len {
            if w[i] == ',' {
                mut r[k] = v
                mut k = k + 1
                mut v = 0
            } else {
                mut v = v * 10 + w[i] - '0'
            }
        }
        mut r[k] = v
    }
}

// the rest of the line: messages as bytes, into their scalars
fn messages(c: i64) (r: [u8]) {
    let at: i64 = g_at
    let n: i64 = 0
    while g_at < g_in.len && g_in[g_at] != '\n' {
        while g_at < g_in.len && g_in[g_at] == ' ' { mut g_at = g_at + 1 }
        if g_at < g_in.len && g_in[g_at] != '\n' {
            mut n = n + 1
            while g_at < g_in.len && g_in[g_at] != ' ' && g_in[g_at] != '\n' { mut g_at = g_at + 1 }
        }
    }
    mut g_at = at
    mut r = make([u8], 32 * n + 1)
    mut r = r[0..32 * n]
    for i in 0..n {
        let m: [u8] = bytes()
        let e: i64 = bbs_message(c, r[32 * i..32 * i + 32], m)
    }
}

fn ms(t0: i64, n: i64) (r: i64) {
    mut r = (time_clock_ns() - t0) / n / 1000
}

fn main() (r: i64) {
    let cap: i64 = 1 << 22
    mut g_in = make([u8], cap)
    let n: i64 = 0
    let k: i64 = 1
    while k > 0 && n < cap {
        mut k = os_read(os_stdin(), g_in[n..cap])
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
    let c: i64 = bbs_new()
    let e: i64 = 0
    let sk: [u8] = make([u8], 32)
    let pk: [u8] = make([u8], 96)
    let sig: [u8] = make([u8], 80)
    while g_at < g_in.len {
        let w: [u8] = word()
        if is(w, "keygen") {
            let km: [u8] = bytes()
            let i: [u8] = bytes()
            let d: [u8] = bytes()
            mut e = bbs_keygen(c, public(sk), km, i, d)
            if e == 0 { mut e = line(sk) } else { println(e) }
        }
        if is(w, "pk") {
            let s: [u8] = bytes()
            mut e = bbs_public_key(c, pk, s)
            mut e = line(pk)
        }
        if is(w, "msg") {
            let mm: [u8] = bytes()
            let out: [u8] = make([u8], 32)
            mut e = bbs_message(c, out, mm)
            mut e = line(out)
        }
        if is(w, "sign") {
            let s: [u8] = bytes()
            let p: [u8] = bytes()
            let h: [u8] = bytes()
            let sm: [u8] = messages(c)
            mut e = bbs_sign(c, public(sig), s, p, h, sm)
            if e == 0 { mut e = line(sig) } else { println(e) }
        }
        if is(w, "verify") {
            let p: [u8] = bytes()
            let s: [u8] = bytes()
            let h: [u8] = bytes()
            let vm: [u8] = messages(c)
            println(bbs_verify(c, p, s, h, vm))
        }
        if is(w, "prove") {
            let p: [u8] = bytes()
            let s: [u8] = bytes()
            let h: [u8] = bytes()
            let ph: [u8] = bytes()
            let rnd: [u8] = bytes()
            let shown: [i64] = indexes()
            let qm: [u8] = messages(c)
            let u: i64 = qm.len / 32 - shown.len
            if u < 0 { mut u = 0 }
            let proof: [u8] = make([u8], bbs_proof_size(u))
            mut e = bbs_proof_gen(c, public(proof), p, s, h, ph, qm, shown, rnd)
            if e == 0 { mut e = line(proof) } else { println(e) }
        }
        if is(w, "pverify") {
            let p: [u8] = bytes()
            let proof: [u8] = bytes()
            let h: [u8] = bytes()
            let ph: [u8] = bytes()
            let shown: [i64] = indexes()
            let dm: [u8] = messages(c)
            println(bbs_proof_verify(c, p, proof, h, ph, dm, shown))
        }
        if is(w, "time") {
            let l: i64 = 0
            let d: [u8] = word()
            for i in 0..d.len { mut l = l * 10 + d[i] - '0' }
            let mat: [u8] = make([u8], 32)
            for i in 0..32 { mut mat[i] = i }
            let sk2: [u8] = make([u8], 32)
            let pk2: [u8] = make([u8], 96)
            let sig2: [u8] = make([u8], 80)
            mut e = bbs_keygen(c, sk2, mat, mat[0..0], mat[0..0])
            mut e = bbs_public_key(c, pk2, sk2)
            let tm: [u8] = make([u8], 32 * l)
            for i in 0..l { mut tm[32 * i + 31] = i + 1 }
            let hd: [u8] = make([u8], 16)
            let shown: [i64] = [0]
            let proof: [u8] = make([u8], bbs_proof_size(l - 1))
            let t0: i64 = time_clock_ns()
            mut e = bbs_sign(c, public(sig2), sk2, pk2, hd, tm)
            print("sign ")
            print(ms(t0, 1))
            mut t0 = time_clock_ns()
            mut e = bbs_sign(c, public(sig2), sk2, pk2, hd, tm)
            print(" us (")
            print(ms(t0, 1))
            mut t0 = time_clock_ns()
            print(" again), verify ")
            mut e = bbs_verify(c, pk2, sig2, hd, tm)
            print(ms(t0, 1))
            mut t0 = time_clock_ns()
            mut e = bbs_proof_gen(c, public(proof), pk2, sig2, hd, hd, tm, shown, mat[0..0])
            print(" us, prove ")
            print(ms(t0, 1))
            mut t0 = time_clock_ns()
            mut e = bbs_proof_verify(c, pk2, proof, hd, hd, tm[0..32], shown)
            print(" us, check the proof ")
            print(ms(t0, 1))
            print(" us; ")
            print(e)
            print(" ")
            print(proof.len)
            println(" bytes")
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut e = bbs_free(c)
    mut r = 0
}
