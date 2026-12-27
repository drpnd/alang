// lib/tests/blake3_test.al: lib/blake3.al by commands on the standard
// input, one per line, the bytes in hex ("-" for none), for
// lib/tests/blake3_check.py.  MODE is p (plain), k (with the key ARG) or
// d (a key derived for the context ARG).
//
//   vec LEN OUTLEN KEY CONTEXT
//                     the input of the official test vectors (LEN bytes 0,
//                     1, ... 250, 0, 1, ...): three lines, its hash plain,
//                     with the key and as a key derived for the context,
//                     OUTLEN bytes each.  Each is computed at once, in
//                     pieces through a state, and as a stream; a line
//                     says "pieces differ" or "stream differs" when they
//                     do not agree
//   msg MODE ARG OUTLEN MSG
//                     the hash of MSG
//   tree MODE ARG LEN SEED
//                     LEN bytes made from SEED: the hash, and on a second
//                     line the outboard, by blake3_tree; "stream differs"
//                     when the stream gives another hash or outboard
//   range MODE ARG LEN SEED GA GB WHAT AT
//                     the proof of the groups GA..GB of those bytes and
//                     its check: "ok PROOF" or "bad PROOF".  WHAT is "-"
//                     (nothing is changed), "data" (the byte AT of the
//                     groups is changed before the check), "node" (the
//                     byte AT of the proof), "short" (the proof without
//                     its last node), "id" (byte AT of the hash) or "len"
//                     (the check is told LEN + AT bytes)
//   speed MIB         hashes MIB MiB of zeros with one processor at a
//                     time and with all: two lines, MB/s (not in the
//                     checks: the numbers are for a person)

import "lib/blake3.al"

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
    if w.len == 1 && w[0] == '-' {
        return make([u8], 0)
    }
    mut r = make([u8], w.len / 2)
    for i in 0..r.len {
        mut r[i] = digit(w[2 * i]) * 16 + digit(w[2 * i + 1])
    }
}

fn hex_of(p: [u8]) (out: [u8]) {
    mut out = make([u8], p.len * 2 + 1)
    for i in 0..p.len {
        let v: i64 = p[i]
        mut out[i * 2] = (v >> 4) + 48 + ((v >> 4) / 10) * 39
        mut out[i * 2 + 1] = (v & 15) + 48 + ((v & 15) / 10) * 39
    }
}

fn line(p: [u8]) {
    if p.len == 0 {
        println("-")
        return
    }
    let out: [u8] = hex_of(p)
    println(string(i64(out.ptr)))
    free(out)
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
    for c in w {
        mut r = r * 10 + c - '0'
    }
}

fn same(a: [u8], b: [u8]) (r: bool) {
    mut r = a.len == b.len
    if r {
        for i in 0..a.len {
            if a[i] != b[i] { mut r = false }
        }
    }
}

// The key and the flags of a mode: 0 plain, 1 with the key arg, 2 a key
// derived for the context arg.
fn mode(key: [u32], m: i64, arg: [u8]) (flags: i64) {
    if m == 1 {
        mut flags = blake3_mode_keyed(key, arg)
    } else if m == 2 {
        mut flags = blake3_mode_derive(key, arg)
    } else {
        mut flags = blake3_mode_plain(key)
    }
}

fn mode_of(w: [u8]) (m: i64) {
    mut m = 0
    if is(w, "k") { mut m = 1 }
    if is(w, "d") { mut m = 2 }
}

// The hash of msg in a mode, at once.
fn once(out: [u8], m: i64, arg: [u8], msg: [u8]) {
    if m == 1 {
        blake3_keyed(out, arg, msg)
    } else if m == 2 {
        let c: [u8] = make([u8], arg.len + 1)
        for i in 0..arg.len {
            mut c[i] = arg[i]
        }
        blake3_derive_key(out, string(i64(c.ptr)), msg)
        free(c)
    } else {
        blake3(out, msg)
    }
}

// The same through a state, the message in pieces of many lengths; the
// state gives its hash twice, once before the last piece of nothing.
fn pieces(out: [u8], m: i64, arg: [u8], msg: [u8], turn: i64) {
    let st: i64 = __alloca(blake3_size())
    if m == 1 {
        blake3_init_keyed(st, arg)
    } else if m == 2 {
        blake3_init_derive(st, arg)
    } else {
        blake3_init(st)
    }
    let sizes: [i64] = [1, 63, 64, 65, 1023, 1024, 1025, 3000, 8192, 8193, 9000, 20000, 70000, 0, 131072]
    let at: i64 = 0
    let k: i64 = turn
    while at < msg.len {
        let n: i64 = sizes[k % sizes.len]
        if n > msg.len - at {
            mut n = msg.len - at
        }
        blake3_add(st, i64(msg.ptr) + at, n)
        mut at = at + n
        mut k = k + 1
    }
    blake3_end(st, out)
    blake3_add(st, i64(msg.ptr), 0)
    let again: [u8] = make([u8], out.len)
    blake3_end(st, again)
    if !same(out, again) {
        mut out[0] = out[0] ^ 255
    }
    free(again)
    free(sizes)
}

// The first 32 bytes through a stream, and its outboard (a new slice).
fn stream(id: [u8], m: i64, arg: [u8], msg: [u8], turn: i64) (ob: [u8]) {
    let key: [u32] = make([u32], 8)
    let flags: i64 = mode(key, m, arg)
    let s = blake3_stream_new(key, flags)
    let sizes: [i64] = [70000, 1, 65535, 65536, 65537, 3, 131072, 200000, 0, 1024]
    let at: i64 = 0
    let k: i64 = turn
    while at < msg.len {
        let n: i64 = sizes[k % sizes.len]
        if n > msg.len - at {
            mut n = msg.len - at
        }
        blake3_stream_add(s, i64(msg.ptr) + at, n)
        mut at = at + n
        mut k = k + 1
    }
    mut ob = make([u8], blake3_stream_outboard(s))
    blake3_stream_end(s, id, ob)
    free(key)
    free(sizes)
}

// n bytes made from the seed (xorshift of 64 bits, its low byte), with
// two groups of zeros behind them in the same memory.
fn made(n: i64, seed: i64) (r: [u8]) {
    mut r = make([u8], n + 131072)
    let x: u64 = u64(seed) * 2 + 1
    for i in 0..n {
        mut x = x ^ (x << 13)
        mut x = x ^ (x >> 7)
        mut x = x ^ (x << 17)
        mut r[i] = u8(x & 255)
    }
    mut r = r[..n]
}

fn do_vec() {
    let n: i64 = num()
    let outlen: i64 = num()
    let key: [u8] = bytes()
    let context: [u8] = bytes()
    let msg: [u8] = make([u8], n)
    for i in 0..n {
        mut msg[i] = i % 251
    }
    let out: [u8] = make([u8], outlen)
    let two: [u8] = make([u8], outlen)
    let id: [u8] = make([u8], 32)
    for m in 0..3 {
        let arg: [u8] = key
        if m == 2 { mut arg = context }
        once(out, m, arg, msg)
        let fine: bool = true
        for turn in 0..4 {
            pieces(two, m, arg, msg, turn * 3)
            if !same(out, two) { mut fine = false }
        }
        let ob: [u8] = stream(id, m, arg, msg, m)
        free(ob)
        if !fine {
            println("pieces differ")
        } else if outlen >= 32 && !same(out[..32], id) {
            println("stream differs")
        } else {
            line(out)
        }
    }
    free(msg)
    free(out)
    free(two)
    free(id)
}

fn do_msg() {
    let m: i64 = mode_of(word())
    let arg: [u8] = bytes()
    let outlen: i64 = num()
    let msg: [u8] = bytes()
    let out: [u8] = make([u8], outlen)
    let two: [u8] = make([u8], outlen)
    once(out, m, arg, msg)
    pieces(two, m, arg, msg, 0)
    if same(out, two) {
        line(out)
    } else {
        println("pieces differ")
    }
    free(out)
    free(two)
}

fn do_tree() {
    let m: i64 = mode_of(word())
    let arg: [u8] = bytes()
    let n: i64 = num()
    let seed: i64 = num()
    let msg: [u8] = made(n, seed)
    let key: [u32] = make([u32], 8)
    let flags: i64 = mode(key, m, arg)
    let id: [u8] = make([u8], 32)
    let ob: [u8] = make([u8], blake3_outboard_size(n))
    blake3_tree(id, ob, i64(msg.ptr), n, key, flags)
    let id2: [u8] = make([u8], 32)
    let fine: bool = true
    for turn in 0..3 {
        let ob2: [u8] = stream(id2, m, arg, msg, turn)
        if !same(id, id2) || !same(ob, ob2) { mut fine = false }
        free(ob2)
    }
    if fine {
        line(id)
        line(ob)
    } else {
        println("stream differs")
        println("-")
    }
}

fn do_range() {
    let m: i64 = mode_of(word())
    let arg: [u8] = bytes()
    let n: i64 = num()
    let seed: i64 = num()
    let ga: i64 = num()
    let gb: i64 = num()
    let what: [u8] = word()
    let at: i64 = num()
    let msg: [u8] = made(n, seed)
    let key: [u32] = make([u32], 8)
    let flags: i64 = mode(key, m, arg)
    let id: [u8] = make([u8], 32)
    let ob: [u8] = make([u8], blake3_outboard_size(n))
    blake3_tree(id, ob, i64(msg.ptr), n, key, flags)
    let g: i64 = blake3_groups(n)
    let size: i64 = blake3_proof(make([u8], 0), ob, g, ga, gb)
    let proof: [u8] = make([u8], size)
    let wrote: i64 = blake3_proof(proof, ob, g, ga, gb)
    let shown: [u8] = hex_of(proof)
    let len: i64 = n
    let nodes: [u8] = proof
    if is(what, "data") {
        mut msg[ga * 65536 + at] = msg[ga * 65536 + at] ^ 1
    } else if is(what, "node") {
        mut proof[at] = proof[at] ^ 128
    } else if is(what, "short") {
        mut nodes = proof[..proof.len - 64]
    } else if is(what, "id") {
        mut id[at] = id[at] ^ 4
    } else if is(what, "len") {
        mut len = n + at
    }
    let ok: bool = wrote == size
        && blake3_range_ok(id, len, ga, gb, nodes, i64(msg.ptr) + ga * 65536, key, flags)
    if ok {
        print("ok ")
    } else {
        print("bad ")
    }
    if proof.len == 0 {
        println("-")
    } else {
        println(string(i64(shown.ptr)))
    }
}

fn do_speed() {
    let mib: i64 = num()
    let n: i64 = mib * 1048576
    let msg: [u8] = make([u8], n)
    for i in 0..n / 4096 {
        mut msg[i * 4096] = i
    }
    let key: [u32] = make([u32], 8)
    let flags: i64 = blake3_mode_plain(key)
    let id: [u8] = make([u8], 32)
    let none: [u8] = make([u8], 0)
    let workers: i64 = __par_workers()
    for round in 0..2 {
        if round == 0 {
            __par_set_workers(1)
        } else {
            __par_set_workers(workers)
        }
        let best: i64 = 0
        for k in 0..5 {
            let t0: i64 = __clock_ns()
            blake3_tree(id, none, i64(msg.ptr), n, key, flags)
            let dt: i64 = __clock_ns() - t0
            if best == 0 || dt < best { mut best = dt }
        }
        print(__par_workers())
        print(" threads: ")
        print(n * 1000 / best)
        println(" MB/s")
    }
    let st: i64 = __alloca(blake3_size())
    let t1: i64 = __clock_ns()
    blake3_init(st)
    blake3_add(st, i64(msg.ptr), n)
    blake3_end(st, id)
    print("a state: ")
    print(n * 1000 / (__clock_ns() - t1))
    println(" MB/s")
    line(id)
}

fn main() (r: i64) {
    let room: i64 = 1 << 26
    mut g_in = make([u8], room)
    let got: i64 = 0
    let k: i64 = __os_read(0, g_in.ptr, room)
    while k > 0 {
        mut got = got + k
        mut k = __os_read(0, g_in.ptr + got, room - got)
    }
    mut g_in = g_in[..got]
    while g_at < g_in.len {
        let w: [u8] = word()
        if is(w, "vec") {
            do_vec()
        } else if is(w, "msg") {
            do_msg()
        } else if is(w, "tree") {
            do_tree()
        } else if is(w, "range") {
            do_range()
        } else if is(w, "speed") {
            do_speed()
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
