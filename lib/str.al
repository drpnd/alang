// lib/str.al: more on strings, without calls of builtins.
//
// A string is the address of bytes that end with a zero byte; 0 is no
// string, whose length is 0.  The compiler has names for the builtins of
// strings: str_len(s), str_cmp(a, b), str_at(s, i), str_cat(a, b),
// str_of_int(n), str_of_u64(n), str_of_f64(x), str_of_f32(x), and
// format("n = {n}") (SYNTAX.md, "Formatting"), with no import (a string
// that str_cat or format makes in a region { } comes from the region).
// This file adds a bool for equal strings, the bytes of a string as a
// [u8] that it lends, strings of bytes, search, and str_free, which gives
// back a string that str_cat, str_of_*, format, str_from or str_part made
// outside a region.
//
//   import "lib/str.al"
//
//   let s = str_cat("count: ", str_of_int(42))
//   println(s)                           // count: 42
//   println(str_starts(s, "count"))      // true
//   println(str_find(s, "42", 0))        // 7
//   str_free(s)

// true when a and b have the same bytes (a == b says the same).
fn str_eq(a: string, b: string) (yes: bool) { mut yes = __str_eq(a, b) != 0 }

// The bytes of s as a slice, without its zero byte and without a copy:
// good as long as s is.
fn str_bytes(s: string) (bytes: [u8]) { mut bytes = view([u8], s, __str_len(s)) }

// A new string of the bytes (a zero byte among them ends it early).
fn str_from(bytes: [u8]) (s: string) {
    let p = __malloc(bytes.len + 1)
    for i in 0..bytes.len {
        __byte_store(p, i, bytes[i])
    }
    __byte_store(p, bytes.len, 0)
    mut s = p
}

// A new string of the bytes from a to b - 1 of s.
fn str_part(s: string, a: i64, b: i64) (r: string) {
    mut r = str_from(view([u8], s + a, b - a))
}

// Gives back the memory of a string that str_cat, str_of_*, str_from or
// str_part gave outside a region; not of a string in the source.
fn str_free(s: string) {
    if s != 0 { __release(s, __str_len(s) + 1) }
}

// true when s begins with, or ends with, the bytes of t.
fn str_starts(s: string, t: string) (yes: bool) {
    let n = __str_len(t)
    mut yes = __str_len(s) >= n
    let i = 0
    while yes && i < n {
        if __byte_load(s, i) != __byte_load(t, i) { mut yes = false }
        mut i = i + 1
    }
}

fn str_ends(s: string, t: string) (yes: bool) {
    let n = __str_len(t)
    let m = __str_len(s)
    mut yes = m >= n
    let i = 0
    while yes && i < n {
        if __byte_load(s, m - n + i) != __byte_load(t, i) { mut yes = false }
        mut i = i + 1
    }
}

// The place of the first t in s from byte from on, or -1.
fn str_find(s: string, t: string, from: i64) (at: i64) {
    let n = __str_len(t)
    let m = __str_len(s)
    mut at = -1
    let i = from
    while at < 0 && i + n <= m {
        let j = 0
        while j < n && __byte_load(s, i + j) == __byte_load(t, j) {
            mut j = j + 1
        }
        if j == n { mut at = i }
        mut i = i + 1
    }
}
