// lib/json.al and lib/sha256.al on several threads at once: par_for
// parses 96 JSON texts and hashes them on every processor, 40 times over,
// before anything was parsed or hashed on one thread (the first hash
// sets up nothing that a second thread could find half done); then one
// thread does it again, and every result must be the same.  A result is
// the SHA-256 of the tape, of the decoded strings, of what json_str_is
// and json_where say, and of the text.  Prints "threads: N of N" and the
// count of results that differ.

import "lib/json.al"
import "lib/sha256.al"

let g_texts: [[u8]]

// A JSON text for i, of some length, with escapes, long strings and
// nesting; every fourth one is broken at the end.
fn text(i: i64) (r: [u8]) {
    let b = make(Buf)
    let e: i64 = buf_init(b, 256)
    mut e = buf_str(b, "{\"id\": ")
    mut e = buf_num(b, i)
    mut e = buf_str(b, ", \"name\": \"n\\u00e9\\\"")
    mut e = buf_num(b, i * 7)
    mut e = buf_str(b, "\", \"list\": [")
    for k in 0..(i % 40) {
        if k > 0 { mut e = buf_str(b, ", ") }
        mut e = buf_num(b, k * i - 300)
    }
    mut e = buf_str(b, "], \"long\": \"")
    for k in 0..(i * 13 % 600) {
        if k % 50 == 7 { mut e = buf_str(b, "\\n") } else { mut e = buf_byte(b, 'a' + k % 26) }
    }
    mut e = buf_str(b, "\", \"deep\": ")
    for k in 0..(i % 9) { mut e = buf_str(b, "{\"k\": [") }
    mut e = buf_str(b, "true, false, null, 1.5e3")
    for k in 0..(i % 9) { mut e = buf_str(b, "]}") }
    if i % 4 == 3 {
        mut e = buf_str(b, ", \"bad\": [1, 2")
    } else {
        mut e = buf_str(b, "}")
    }
    let v: [u8] = buf_view(b)
    mut r = make([u8], v.len)
    for k in 0..v.len { mut r[k] = v[k] }
    mut e = buf_free(b)
    free(b)
}

// The result of text t: the first 8 bytes of a SHA-256 of all that
// lib/json.al says about it, and of the text.
fn result(t: [u8]) (r: i64) {
    let tape: [i64] = make([i64], json_tape_words(t.len))
    let n: i64 = json_parse(t, tape)
    let st: i64 = __alloca(sha256_size())
    let e: i64 = sha256_init(st)
    let w: i64 = __alloca(16)
    __mem_store(w, n)
    __mem_store(w + 8, json_where(tape))
    mut e = sha256_add(st, w, 16)
    if n > 0 {
        mut e = sha256_add(st, tape.ptr, n * 32)
        let name: i64 = json_member(t, tape, 0, "name")
        let long: i64 = json_member(t, tape, 0, "long")
        let dst: [u8] = make([u8], t.len)
        let k: i64 = json_str(t, tape, name, dst)
        mut e = sha256_add(st, dst.ptr, k)
        mut k = json_str(t, tape, long, dst)
        mut e = sha256_add(st, dst.ptr, k)
        // compare the long string with itself, decoded (the heap path of
        // json_str_is) and a short one (the stack path)
        __byte_store(dst.ptr, k, 0)
        __mem_store(w, json_str_is(t, tape, long, dst.ptr + 0) + 2 * json_str_is(t, tape, name, "n\xc3\xa9\"0"))
        mut e = sha256_add(st, w, 8)
        free(dst)
    }
    let d: [u8] = make([u8], 32)
    mut e = sha256_end(st, d.ptr)
    let h: [u8] = make([u8], 32)
    mut e = sha256(t, h)
    mut r = 0
    for k in 0..8 { mut r = (r << 8) | (d[k] ^ h[k]) }
    free(d)
    free(h)
    free(tape)
}

fn part(start: i64, end: i64, out: i64) (r: i64) {
    for i in start..end {
        __mem_store(out + i * 8, result(g_texts[i % g_texts.len]))
    }
    mut r = 0
}

fn main() (r: i64) {
    let n: i64 = 96
    mut g_texts = make([[u8]], n)
    for i in 0..n { mut g_texts[i] = text(i) }
    let rounds: i64 = 40
    let out: [i64] = make([i64], n * rounds)
    par_set_workers(0)
    par_for(n * rounds, part, out.ptr)
    let same: i64 = 0
    for i in 0..n * rounds {
        if out[i] == result(g_texts[i % n]) { mut same = same + 1 }
    }
    print("threads: ")
    print(same)
    print(" of ")
    println(n * rounds)
    println(n * rounds - same)
    mut r = 0
}
