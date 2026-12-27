// lib/tests/zkp_test.al: lib/zkp.al by commands on the standard input, one
// per line, bytes in hex ("-" for none), for lib/tests/zkp_check.py.  The
// first word of each is the group: r (ristretto255) or g (G1 of
// BLS12-381).  Each prints one line:
//
//   G commit V R                     V G + R H, encoded
//   G h                              H, encoded
//   G linprove M N LABEL BASES YS XS RAND     a proof, or -1
//   G linverify M N LABEL BASES YS PROOF      1 or 0
//   G rangeprove N LABEL V VALUE GAMMA RAND   a proof (VALUE a number)
//   G rangeverify N LABEL V PROOF             1 or 0
//   G time N                         milliseconds of a range proof

import "lib/zkp.al"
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

fn num() (r: i64) {
    let w: [u8] = word()
    mut r = 0
    for i in 0..w.len {
        mut r = r * 10 + w[i] - '0'
    }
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
    let zr: i64 = zkp_new(ZKP_RISTRETTO)
    let zg: i64 = zkp_new(ZKP_BLS12381_G1)
    let e: i64 = 0
    while g_at < g_in.len {
        let gw: [u8] = word()
        let z: i64 = zr
        if is(gw, "g") { mut z = zg }
        let w: [u8] = word()
        if is(w, "commit") {
            let v: [u8] = bytes()
            let rb: [u8] = bytes()
            let out: [u8] = make([u8], zkp_point_bytes(z))
            mut e = zkp_commit(z, out, v, rb)
            if e == 0 { mut e = line(out) } else { println(e) }
        }
        if is(w, "h") {
            let out: [u8] = make([u8], zkp_point_bytes(z))
            mut e = zkp_h(z, out)
            mut e = line(out)
        }
        if is(w, "linprove") || is(w, "linverify") {
            let m: i64 = num()
            let nn: i64 = num()
            let label: [u8] = bytes()
            let bases: [u8] = bytes()
            let ys: [u8] = bytes()
            let t: i64 = zkp_transcript_new(label)
            if is(w, "linprove") {
                let xs: [u8] = bytes()
                let rnd: [u8] = bytes()
                let proof: [u8] = make([u8], 32 * (nn + 1))
                mut e = zkp_lin_prove(z, t, public(proof), bases, ys, xs, m, nn, rnd)
                if e == 0 { mut e = line(proof) } else { println(e) }
            } else {
                let proof: [u8] = bytes()
                println(zkp_lin_verify(z, t, proof, bases, ys, m, nn))
            }
            mut e = zkp_transcript_free(t)
        }
        if is(w, "rangeprove") || is(w, "rangeverify") {
            let bits: i64 = num()
            let label: [u8] = bytes()
            let cv: [u8] = bytes()
            let t: i64 = zkp_transcript_new(label)
            if is(w, "rangeprove") {
                let value: i64 = num()
                let gamma: [u8] = bytes()
                let rnd: [u8] = bytes()
                let proof: [u8] = make([u8], zkp_range_size(z, bits))
                mut e = zkp_range_prove(z, t, public(proof), cv, value, gamma, bits, rnd)
                if e == 0 { mut e = line(proof) } else { println(e) }
            } else {
                let proof: [u8] = bytes()
                println(zkp_range_verify(z, t, proof, cv, bits))
            }
            mut e = zkp_transcript_free(t)
        }
        if is(w, "time") {
            let bits: i64 = num()
            let gamma: [u8] = make([u8], 32)
            mut gamma[5] = 7
            let vb: [u8] = make([u8], 32)
            if z == zr { mut vb[0] = 200 } else { mut vb[31] = 200 }
            let cv: [u8] = make([u8], zkp_point_bytes(z))
            mut e = zkp_commit(z, cv, vb, gamma)
            let proof: [u8] = make([u8], zkp_range_size(z, bits))
            let none: [u8] = make([u8], 0)
            let t: i64 = zkp_transcript_new(none)
            let t0: i64 = time_clock_ns()
            mut e = zkp_range_prove(z, t, public(proof), cv, 200, gamma, bits, none)
            let made: i64 = (time_clock_ns() - t0) / 1000000
            let t2: i64 = zkp_transcript_new(none)
            mut t0 = time_clock_ns()
            let ok: i64 = zkp_range_verify(z, t2, proof, cv, bits)
            print("prove ")
            print(made)
            print(" ms, verify ")
            print((time_clock_ns() - t0) / 1000000)
            print(" ms, ")
            print(proof.len)
            print(" bytes, ")
            println(ok)
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut e = zkp_free(zr)
    mut e = zkp_free(zg)
    mut r = 0
}
