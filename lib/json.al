// lib/json.al: JSON (RFC 8259) read into a tape of nodes, and written
// into byte buffers (lib/buf.al).
//
// Reading.  json_parse(s, tape) reads the JSON text s into the slice
// tape, four words for every value, in the order the values stand in the
// text:
//
//   kind   1 null, 2 false, 3 true, 4 number, 5 string, 6 array, 7 object
//   start  where the value starts in s (a string: behind its quote)
//   end    where it ends (a string: at its closing quote; an array or an
//          object: behind its bracket)
//   next   the node behind the value and everything in it
//
// The values of an array follow its node; the members of an object
// follow its node as pairs of nodes, the name (a string) and the value.
// The result is the number of nodes; -1 when s is not JSON
// (json_where(tape) is then where reading stopped), -2 when the tape is
// full or the values nest deeper than 64.  A tape of json_tape_words(s.len)
// words always has room.  Nothing is copied: strings are decoded when
// they are asked for (json_str, json_str_is).
//
// The library keeps nothing between calls: what a parse needs is in the
// tape and on the stack, so threads parse and read at the same time, each
// with a tape of its own (and they may read one tape together).
//
//   let n: i64 = json_parse(body, tape)
//   let m: i64 = json_member(body, tape, 0, "messages")
//   let k: i64 = json_count(tape, m)
//
// Writing.  json_put_str(b, t) adds t to the buffer b as a JSON string,
// in quotes, with what must be escaped escaped.
//
// Import it as import "lib/json.al" (it imports lib/buf.al).

import "lib/buf.al"


// The words a tape needs for any JSON text of n bytes: n bytes hold at
// most (n + 1) / 2 values and names.
fn json_tape_words(n: i64) (r: i64) {
    mut r = ((n + 1) / 2 + 2) * 4
}

// The byte at i, or -1 outside of s, so that a test of a byte needs no
// test of i beside it.
fn json_at(s: [u8], i: i64) (r: i64) {
    mut r = 0 - 1
    if i >= 0 && i < s.len {
        mut r = s[i]
    }
}

fn json_ws(s: [u8], p: i64) (r: i64) {
    mut r = p
    let go: i64 = 1
    while go == 1 {
        mut go = 0
        if r < s.len {
            let c: i64 = s[r]
            if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
                mut r = r + 1
                mut go = 1
            }
        }
    }
}

// A parse under way keeps two words at cx: the number of nodes so far,
// and where reading stopped.

// A new node: its number, or -2 when the tape is full.
fn json_node(tape: [i64], cx: i64, kind: i64, start: i64, end: i64) (r: i64) {
    let n: i64 = __mem_load(cx)
    mut r = 0 - 2
    if (n + 1) * 4 <= tape.len {
        mut r = n
        mut tape[r * 4] = kind
        mut tape[r * 4 + 1] = start
        mut tape[r * 4 + 2] = end
        mut tape[r * 4 + 3] = r + 1
        __mem_store(cx, n + 1)
    }
}

fn json_hex(c: i64) (r: i64) {
    mut r = 0 - 1
    if c >= 48 && c <= 57 {
        mut r = c - 48
    }
    if c >= 65 && c <= 70 {
        mut r = c - 55
    }
    if c >= 97 && c <= 102 {
        mut r = c - 87
    }
}

// The number of the four hex digits at p, or -1.
fn json_hex4(s: [u8], p: i64) (r: i64) {
    mut r = 0 - 1
    if p + 4 <= s.len {
        let a: i64 = json_hex(s[p])
        let b: i64 = json_hex(s[p + 1])
        let c: i64 = json_hex(s[p + 2])
        let d: i64 = json_hex(s[p + 3])
        if a >= 0 && b >= 0 && c >= 0 && d >= 0 {
            mut r = a * 4096 + b * 256 + c * 16 + d
        }
    }
}

// The closing quote of the string whose quote is at p, or -1.
fn json_str_end(s: [u8], p: i64) (r: i64) {
    let i: i64 = p + 1
    mut r = 0 - 1
    while i < s.len {
        let c: i64 = s[i]
        if c == '"' {
            mut r = i
            mut i = s.len
        } else {
            if c < ' ' {
                mut i = s.len
            } else {
                if c == '\\' {
                    let e: i64 = 0
                    if i + 1 < s.len {
                        mut e = s[i + 1]
                    }
                    if e == '"' || e == '\\' || e == '/' || e == 'b' || e == 'f' || e == 'n' || e == 'r' || e == 't' {
                        mut i = i + 2
                    } else {
                        if e == 'u' && json_hex4(s, i + 2) >= 0 {
                            mut i = i + 6
                        } else {
                            mut i = s.len
                        }
                    }
                } else {
                    mut i = i + 1
                }
            }
        }
    }
}

fn json_digits(s: [u8], p: i64) (r: i64) {
    mut r = p
    while r < s.len && r >= 0 {
        if s[r] >= '0' && s[r] <= '9' {
            mut r = r + 1
        } else {
            mut r = 0 - 1 - r
        }
    }
    if r < 0 {
        mut r = 0 - 1 - r
    }
}

// Where the number at p ends, or -1:
// -? (0 | [1-9][0-9]*) (. [0-9]+)? ([eE] [+-]? [0-9]+)?
fn json_num_end(s: [u8], p: i64) (r: i64) {
    let i: i64 = p
    let ok: i64 = 1
    if json_at(s, i) == '-' {
        mut i = i + 1
    }
    if i >= s.len {
        mut ok = 0
    } else {
        if s[i] == '0' {
            mut i = i + 1
        } else {
            let e: i64 = json_digits(s, i)
            if e == i {
                mut ok = 0
            }
            mut i = e
        }
    }
    if ok == 1 && json_at(s, i) == '.' {
        let e: i64 = json_digits(s, i + 1)
        if e == i + 1 {
            mut ok = 0
        }
        mut i = e
    }
    if ok == 1 && (json_at(s, i) == 'e' || json_at(s, i) == 'E') {
        mut i = i + 1
        if json_at(s, i) == '+' || json_at(s, i) == '-' {
            mut i = i + 1
        }
        let e: i64 = json_digits(s, i)
        if e == i {
            mut ok = 0
        }
        mut i = e
    }
    mut r = i
    if ok == 0 {
        mut r = 0 - 1
    }
}

// The word w (a string of n bytes) at p: where it ends, or -1.
fn json_word(s: [u8], p: i64, w: string, n: i64) (r: i64) {
    mut r = p + n
    if p + n > s.len {
        mut r = 0 - 1
    } else {
        let i: i64 = 0
        while i < n {
            if s[p + i] != __byte_load(w, i) {
                mut r = 0 - 1
            }
            mut i = i + 1
        }
    }
}

// Read the value at p (after spaces) into the tape: where it ends, or
// a negative number (see json_parse).
fn json_value(s: [u8], p0: i64, tape: [i64], depth: i64, cx: i64) (r: i64) {
    let p: i64 = json_ws(s, p0)
    mut r = 0 - 1
    __mem_store(cx + 8, p)
    if depth > 64 {
        mut r = 0 - 2
    } else {
    if p < s.len {
        let c: i64 = s[p]
        if c == '{' || c == '[' {
            // an object or an array: its members or values, then the
            // node behind them is its next
            let kind: i64 = 6
            let close: i64 = 93
            if c == '{' {
                mut kind = 7
                mut close = 125
            }
            let me: i64 = json_node(tape, cx, kind, p, 0)
            mut r = me
            let q: i64 = json_ws(s, p + 1)
            let go: i64 = 1
            if me >= 0 && json_at(s, q) == close {
                mut go = 0
                mut r = q + 1
            }
            while go == 1 && r >= 0 {
                if kind == 7 {
                    // a name and a colon
                    if json_at(s, q) == '"' {
                        let e: i64 = json_str_end(s, q)
                        if e < 0 {
                            __mem_store(cx + 8, q)
                            mut r = 0 - 1
                        } else {
                            mut r = json_node(tape, cx, 5, q + 1, e)
                            mut q = json_ws(s, e + 1)
                            if r >= 0 {
                                if json_at(s, q) == ':' {
                                    mut q = q + 1
                                } else {
                                    __mem_store(cx + 8, q)
                                    mut r = 0 - 1
                                }
                            }
                        }
                    } else {
                        __mem_store(cx + 8, q)
                        mut r = 0 - 1
                    }
                }
                if r >= 0 {
                    mut r = json_value(s, q, tape, depth + 1, cx)
                }
                if r >= 0 {
                    mut q = json_ws(s, r)
                    if json_at(s, q) == ',' {
                        mut q = json_ws(s, q + 1)
                    } else {
                        if json_at(s, q) == close {
                            mut go = 0
                            mut r = q + 1
                        } else {
                            __mem_store(cx + 8, q)
                            mut r = 0 - 1
                        }
                    }
                }
            }
            if r >= 0 {
                mut tape[me * 4 + 2] = r
                mut tape[me * 4 + 3] = __mem_load(cx)
            }
        } else {
            let kind: i64 = 0
            let a: i64 = p
            let e: i64 = 0 - 1
            if c == '"' {
                mut kind = 5
                mut a = p + 1
                mut e = json_str_end(s, p)
                mut r = e + 1
            }
            if c == 't' {
                mut kind = 3
                mut e = json_word(s, p, "true", 4)
                mut r = e
            }
            if c == 'f' {
                mut kind = 2
                mut e = json_word(s, p, "false", 5)
                mut r = e
            }
            if c == 'n' {
                mut kind = 1
                mut e = json_word(s, p, "null", 4)
                mut r = e
            }
            if c == '-' || (c >= '0' && c <= '9') {
                mut kind = 4
                mut e = json_num_end(s, p)
                mut r = e
            }
            if kind == 0 || e < 0 {
                mut r = 0 - 1
            } else {
                let k: i64 = json_node(tape, cx, kind, a, e)
                if k < 0 {
                    mut r = k
                }
            }
        }
    }
    }
}

// Read the JSON text s into tape: the number of nodes, -1 when s is not
// JSON (json_where(tape) says where reading stopped), -2 when the tape is
// full or the values nest too deep.
fn json_parse(s: [u8], tape: [i64]) (r: i64) {
    let cx: i64 = __alloca(16)
    __mem_store(cx, 0)
    __mem_store(cx + 8, 0)
    mut r = json_value(s, 0, tape, 0, cx)
    if r >= 0 {
        let e: i64 = json_ws(s, r)
        if e != s.len {
            __mem_store(cx + 8, e)
            mut r = 0 - 1
        } else {
            mut r = __mem_load(cx)
        }
    }
    // not JSON: node 0 is none (kind 0), and its start is where reading
    // stopped
    if r == 0 - 1 && tape.len >= 2 {
        mut tape[0] = 0
        mut tape[1] = __mem_load(cx + 8)
    }
}

// Where reading stopped, after json_parse(s, tape) gave -1 (a place in
// s); -1 when it did not.
fn json_where(tape: [i64]) (r: i64) {
    mut r = 0 - 1
    if tape.len >= 2 && tape[0] == 0 {
        mut r = tape[1]
    }
}

fn json_kind(tape: [i64], n: i64) (r: i64) {
    mut r = 0
    if n >= 0 && n * 4 < tape.len {
        mut r = tape[n * 4]
    }
}

fn json_next(tape: [i64], n: i64) (r: i64) {
    mut r = tape[n * 4 + 3]
}

// The values of an array, or the members of an object.
fn json_count(tape: [i64], n: i64) (r: i64) {
    let kind: i64 = json_kind(tape, n)
    mut r = 0
    if kind == 6 || kind == 7 {
        let k: i64 = n + 1
        let end: i64 = json_next(tape, n)
        while k < end {
            if kind == 7 {
                mut k = k + 1
            }
            mut k = json_next(tape, k)
            mut r = r + 1
        }
    }
}

// Value i of the array n, or -1.
fn json_item(tape: [i64], n: i64, i: i64) (r: i64) {
    mut r = 0 - 1
    if json_kind(tape, n) == 6 {
        let k: i64 = n + 1
        let end: i64 = json_next(tape, n)
        let j: i64 = 0
        while k < end {
            if j == i {
                mut r = k
                mut k = end
            } else {
                mut k = json_next(tape, k)
                mut j = j + 1
            }
        }
    }
}

// The value of the member named name (a zero-ended string) of the
// object n, or -1.  The last of equal names counts, as in most readers.
fn json_member(s: [u8], tape: [i64], n: i64, name: string) (r: i64) {
    mut r = 0 - 1
    if json_kind(tape, n) == 7 {
        let k: i64 = n + 1
        let end: i64 = json_next(tape, n)
        while k < end {
            if json_str_is(s, tape, k, name) == 1 {
                mut r = k + 1
            }
            mut k = json_next(tape, k + 1)
        }
    }
}

// Put the code point cp as UTF-8 into dst at i: the bytes.
fn json_utf8(dst: [u8], i: i64, cp: i64) (r: i64) {
    if cp < 128 {
        mut dst[i] = cp
        mut r = 1
    } else {
        if cp < 2048 {
            mut dst[i] = 192 | (cp >> 6)
            mut dst[i + 1] = 128 | (cp & 63)
            mut r = 2
        } else {
            if cp < 65536 {
                mut dst[i] = 224 | (cp >> 12)
                mut dst[i + 1] = 128 | ((cp >> 6) & 63)
                mut dst[i + 2] = 128 | (cp & 63)
                mut r = 3
            } else {
                mut dst[i] = 240 | (cp >> 18)
                mut dst[i + 1] = 128 | ((cp >> 12) & 63)
                mut dst[i + 2] = 128 | ((cp >> 6) & 63)
                mut dst[i + 3] = 128 | (cp & 63)
                mut r = 4
            }
        }
    }
}

// The string node n of s, decoded into dst (which needs at most as many
// bytes as the string has in the text): the bytes, or -1 when n is no
// string or dst too short.  \uD800 to \uDFFF that are not a pair become
// U+FFFD.
fn json_str(s: [u8], tape: [i64], n: i64, dst: [u8]) (r: i64) {
    mut r = 0 - 1
    if json_kind(tape, n) == 5 {
        let i: i64 = tape[n * 4 + 1]
        let end: i64 = tape[n * 4 + 2]
        if dst.len >= end - i {
            mut r = 0
            while i < end {
                let c: i64 = s[i]
                if c == '\\' {
                    let e: i64 = s[i + 1]
                    mut i = i + 2
                    if e == 'u' {
                        let cp: i64 = json_hex4(s, i)
                        mut i = i + 4
                        if cp >= 55296 && cp <= 57343 {
                            let lo: i64 = 0 - 1
                            if cp <= 56319 && i + 6 <= end && json_at(s, i) == '\\' && json_at(s, i + 1) == 'u' {
                                mut lo = json_hex4(s, i + 2)
                            }
                            if lo >= 56320 && lo <= 57343 {
                                mut cp = 65536 + ((cp - 55296) << 10) + (lo - 56320)
                                mut i = i + 6
                            } else {
                                mut cp = 65533
                            }
                        }
                        mut r = r + json_utf8(dst, r, cp)
                    } else {
                        let d: i64 = e
                        if e == 'b' {
                            mut d = 8
                        }
                        if e == 'f' {
                            mut d = 12
                        }
                        if e == 'n' {
                            mut d = '\n'
                        }
                        if e == 'r' {
                            mut d = '\r'
                        }
                        if e == 't' {
                            mut d = '\t'
                        }
                        mut dst[r] = d
                        mut r = r + 1
                    }
                } else {
                    mut dst[r] = c
                    mut r = r + 1
                    mut i = i + 1
                }
            }
        }
    }
}

// The most bytes the string node n decodes to.
fn json_str_max(tape: [i64], n: i64) (r: i64) {
    mut r = 0
    if json_kind(tape, n) == 5 {
        mut r = tape[n * 4 + 2] - tape[n * 4 + 1]
    }
}

// 1 when the string node n is the zero-ended string w.
fn json_str_is(s: [u8], tape: [i64], n: i64, w: string) (r: i64) {
    mut r = 0
    if json_kind(tape, n) == 5 {
        let a: i64 = tape[n * 4 + 1]
        let e: i64 = tape[n * 4 + 2]
        let t: [u8] = s[a..e]
        let esc: i64 = 0
        for c in t {
            if c == 92 {
                mut esc = 1
            }
        }
        // a string with escapes is decoded into memory of its own (at
        // most as long), on the stack when it is short
        let tmp: [u8] = t[0..0]
        let heap: i64 = 0
        if esc == 1 {
            if t.len <= 256 {
                let at: i64 = __alloca(256)
                mut tmp = view([u8], at, t.len)
            } else {
                mut tmp = make([u8], t.len)
                mut heap = 1
            }
            let k: i64 = json_str(s, tape, n, tmp)
            mut t = tmp[..k]
        }
        mut r = 1
        let i: i64 = 0
        while i < t.len {
            if t[i] != __byte_load(w, i) || t[i] == 0 {
                mut r = 0
                mut i = t.len
            }
            mut i = i + 1
        }
        if r == 1 && __byte_load(w, t.len) != 0 {
            mut r = 0
        }
        if heap == 1 {
            free(tmp)
        }
    }
}

// The number node n as a float (0 when n is no number).
fn json_f64(s: [u8], tape: [i64], n: i64) (r: f64) {
    mut r = 0.0
    if json_kind(tape, n) == 4 {
        let i: i64 = tape[n * 4 + 1]
        let end: i64 = tape[n * 4 + 2]
        let neg: i64 = 0
        let mant: i64 = 0
        let digits: i64 = 0
        let e10: i64 = 0
        if s[i] == '-' {
            mut neg = 1
            mut i = i + 1
        }
        let frac: i64 = 0
        let go: i64 = 1
        while i < end && go == 1 {
            let c: i64 = s[i]
            if c >= '0' && c <= '9' {
                // up to 18 digits count; the rest only move the point
                if digits < 18 {
                    mut mant = mant * 10 + c - 48
                    if mant > 0 {
                        mut digits = digits + 1
                    }
                    if frac == 1 {
                        mut e10 = e10 - 1
                    }
                } else {
                    if frac == 0 {
                        mut e10 = e10 + 1
                    }
                }
                mut i = i + 1
            } else {
                if c == '.' {
                    mut frac = 1
                    mut i = i + 1
                } else {
                    mut go = 0
                }
            }
        }
        if i < end {
            // the exponent
            mut i = i + 1
            let eneg: i64 = 0
            if s[i] == '-' {
                mut eneg = 1
            }
            if s[i] == '-' || s[i] == '+' {
                mut i = i + 1
            }
            let ev: i64 = 0
            while i < end {
                if ev < 100000 {
                    mut ev = ev * 10 + s[i] - 48
                }
                mut i = i + 1
            }
            if eneg == 1 {
                mut e10 = e10 - ev
            } else {
                mut e10 = e10 + ev
            }
        }
        let v: f64 = mant
        if e10 > 400 {
            mut e10 = 400
        }
        // first by a power of ten that a float holds exactly (up to
        // 10^22), in one step: the nearest float to the number when its
        // digits fit a float too (1e-06 is the float of 0.000001, not the
        // one next to it); what is left of the exponent step by step
        let p: f64 = 1.0
        let k: i64 = 0
        if e10 > 0 {
            while k < e10 && k < 22 {
                mut p = p * 10.0
                mut k = k + 1
            }
            mut v = v * p
            mut e10 = e10 - k
        } else if e10 < 0 {
            while k < 0 - e10 && k < 22 {
                mut p = p * 10.0
                mut k = k + 1
            }
            mut v = v / p
            mut e10 = e10 + k
        }
        while e10 > 0 {
            mut v = v * 10.0
            mut e10 = e10 - 1
        }
        while e10 < 0 && v > 0.0 {
            mut v = v / 10.0
            mut e10 = e10 + 1
        }
        if neg == 1 {
            mut v = 0.0 - v
        }
        mut r = v
    }
}

// The number node n as a whole number (the fraction cut off; 0 when n is
// no number).
fn json_int(s: [u8], tape: [i64], n: i64) (r: i64) {
    mut r = 0
    if json_kind(tape, n) == 4 {
        let a: i64 = tape[n * 4 + 1]
        let e: i64 = tape[n * 4 + 2]
        let whole: i64 = 1
        for c in s[a..e] {
            if c == 46 || c == 101 || c == 69 {
                mut whole = 0
            }
        }
        if whole == 1 {
            let i: i64 = a
            let neg: i64 = 0
            if s[i] == '-' {
                mut neg = 1
                mut i = i + 1
            }
            while i < e {
                if r < 922337203685477580 {
                    mut r = r * 10 + s[i] - 48
                }
                mut i = i + 1
            }
            if neg == 1 {
                mut r = 0 - r
            }
        } else {
            let v: f64 = json_f64(s, tape, n)
            if v > 9.0e18 {
                mut v = 9.0e18
            }
            if v < -9.0e18 {
                mut v = -9.0e18
            }
            mut r = __f2i(v)
        }
    }
}

// 1 for true, 0 for false, -1 for anything else.
fn json_bool(tape: [i64], n: i64) (r: i64) {
    let k: i64 = json_kind(tape, n)
    mut r = 0 - 1
    if k == 3 {
        mut r = 1
    }
    if k == 2 {
        mut r = 0
    }
}

// === Writing ===

// t as a JSON string, in quotes: the quote, the backslash and the bytes
// below 32 are escaped, every other byte is written as it is (UTF-8 stays
// UTF-8).
fn json_put_str(b: *Buf, t: [u8]) (r: i64) {
    let i: i64 = 0
    let run: i64 = 0
    mut r = buf_byte(b, 34)
    while i < t.len {
        let c: i64 = t[i]
        if c == 34 || c == 92 || c < 32 {
            mut r = buf_bytes(b, t.ptr + run, i - run)
            mut r = buf_byte(b, 92)
            if c == 34 || c == 92 {
                mut r = buf_byte(b, c)
            } else {
                if c == 10 {
                    mut r = buf_byte(b, 110)
                } else {
                    if c == 13 {
                        mut r = buf_byte(b, 114)
                    } else {
                        if c == 9 {
                            mut r = buf_byte(b, 116)
                        } else {
                            mut r = buf_str(b, "u00")
                            mut r = buf_hex(b, c, 2)
                        }
                    }
                }
            }
            mut run = i + 1
        }
        mut i = i + 1
    }
    mut r = buf_bytes(b, t.ptr + run, t.len - run)
    mut r = buf_byte(b, 34)
}

// A zero-ended string as a JSON string.
fn json_put_cstr(b: *Buf, s: string) (r: i64) {
    mut r = json_put_str(b, view([u8], s, buf_cstr_len(s)))
}

// "name": (a name that needs no escape).
fn json_put_key(b: *Buf, name: string) (r: i64) {
    mut r = buf_byte(b, 34)
    mut r = buf_str(b, name)
    mut r = buf_bytes(b, "\":", 2)
}

// The node n of s written again into b: names and strings decoded and
// escaped again, numbers as they stand, no spaces.  The node behind n.
fn json_put_node(b: *Buf, s: [u8], tape: [i64], n: i64) (r: i64) {
    let kind: i64 = json_kind(tape, n)
    mut r = json_next(tape, n)
    if kind == 1 {
        mut r = buf_str(b, "null")
    }
    if kind == 2 {
        mut r = buf_str(b, "false")
    }
    if kind == 3 {
        mut r = buf_str(b, "true")
    }
    if kind == 4 {
        mut r = buf_add(b, s[tape[n * 4 + 1]..tape[n * 4 + 2]])
    }
    if kind == 5 {
        let t: [u8] = make([u8], 0)
        let m: i64 = json_str_max(tape, n)
        if m > 0 {
            mut t = view([u8], __malloc(m), m)
            let k: i64 = json_str(s, tape, n, t)
            mut r = json_put_str(b, t[..k])
            mut r = __release(t.ptr, m)
        } else {
            mut r = buf_str(b, "\"\"")
        }
    }
    if kind == 6 || kind == 7 {
        let end: i64 = json_next(tape, n)
        let k: i64 = n + 1
        if kind == 6 {
            mut r = buf_byte(b, '[')
        } else {
            mut r = buf_byte(b, '{')
        }
        while k < end {
            if k > n + 1 {
                mut r = buf_byte(b, ',')
            }
            if kind == 7 {
                mut k = json_put_node(b, s, tape, k)
                mut r = buf_byte(b, ':')
            }
            mut k = json_put_node(b, s, tape, k)
        }
        if kind == 6 {
            mut r = buf_byte(b, ']')
        } else {
            mut r = buf_byte(b, '}')
        }
    }
    mut r = json_next(tape, n)
}
