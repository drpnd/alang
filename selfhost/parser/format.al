// alang self-hosting compiler (selfhost/parser.al): format, the text of values.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Formatting ===
//
// format("n = {n}, at {p.x:>8.3}") gives a new string of the text with
// the values of the names in the braces; buf_format(b, "...") writes the
// same into the Buf b of lib/buf.al and gives 1, or 0 when memory ran
// out; print(format(...)) and println(format(...)) write it with no
// string (SYNTAX.md, "Formatting").  In the braces stands a name, a field
// of one (p.x, a.b.c), or nothing, which takes the next value after the
// text; after a : the spec, as in Rust:
// [[fill]align][+][#][0][width][.precision][x|X|o|b|?].  {{ and }} are
// one brace.
//
// The pass "Names and types" reads the text (fm_call), where the names in
// the braces are known, and the call becomes calls of the functions of
// the format text below, one for each piece of the text, by the type of
// its value:
//
//   format("n = {n:5}!")
//   __fmt_end(__fmt_put(__fmt_i(__fmt_put(__fmt_new(N), "n = ", 4), n, SPEC), "!", 1), 0)
//
// with region_arena() for the 0 in a region block, so that the string is
// the region's.  SPEC is one word (FS_ in names.al).  The format text is
// read after the prelude only when the parser saw a call of format or
// buf_format (fm_note, fm_read): other programs do not have its
// functions.

// The format text: what the calls of a format become.  Its strings and
// characters are written here with \\ and \" for \ and ".
fn fm_text() (r: string)
{
    mut r = "// The format text: the functions that format(...) and buf_format(...)
// become (SYNTAX.md, \"Formatting\").  A program that formats has them
// without an import.
//
// The text goes into a builder at the address f, laid out as the struct
// Buf of lib/buf.al: the address of the bytes, how many are used, how
// many fit.  The bytes come from __malloc and go back with __release.
// format makes a builder of its own (__fmt_new) and makes a string of its
// bytes at the end (__fmt_end); buf_format writes into a Buf.  Every step
// gives the builder back, with its bit 1 set when memory ran out; then no
// step writes more.
//
// The spec of a value is one word: the fill (bits 0 to 20, 0 for a
// space), the alignment (21 and 22: 1 <, 2 >, 3 ^), + (23), # (24), 0
// (25), whether there is a precision (26), the kind (27 to 29: 1 x, 2 X,
// 3 o, 4 b, 5 ?), the bits of a whole number with a sign (30 and 31: 1
// for 8, 2 for 16, 3 for 32, 0 for 64), the width (32 to 47) and the
// precision (48 to 62).

// A builder with room for n bytes.
fn __fmt_new(n: i64) (f: i64) {
    mut f = __malloc(24)
    if f <= 0 {
        mut f = 1
    } else {
        let p = __malloc(n)
        if p > 0 {
            __mem_store(f, p)
            __mem_store(f + 16, n)
        }
    }
}

// n bytes from the address p to the address d.
fn __fmt_copy(d: i64, p: i64, n: i64) {
    let i = 0
    while i + 8 <= n {
        __mem_store(d + i, __mem_load(p + i))
        mut i = i + 8
    }
    while i < n {
        __byte_store(d, i, __byte_load(p, i))
        mut i = i + 1
    }
}

// Room for n more bytes in the builder f: true, or false when there is
// no memory.  It grows as a Buf does (buf_room).
fn __fmt_room(f: i64, n: i64) (ok: bool) {
    let len = __mem_load(f + 8)
    let cap = __mem_load(f + 16)
    mut ok = true
    if len + n > cap {
        let c = cap * 2
        if c < 64 { mut c = 64 }
        while c < len + n { mut c = c * 2 }
        let p = __malloc(c)
        if p <= 0 {
            mut ok = false
        } else {
            let old = __mem_load(f)
            if len > 0 { __fmt_copy(p, old, len) }
            if cap > 0 { __release(old, cap) }
            __mem_store(f, p)
            __mem_store(f + 16, c)
        }
    }
}

// n bytes from the address p.
fn __fmt_put(f: i64, p: string, n: i64) (r: i64) {
    mut r = f
    if n > 0 && (f & 1) == 0 {
        if __fmt_room(f, n) {
            let len = __mem_load(f + 8)
            __fmt_copy(__mem_load(f) + len, p + 0, n)
            __mem_store(f + 8, len + n)
        } else {
            mut r = f | 1
        }
    }
}

// The code point c, n times.
fn __fmt_fill(f: i64, c: i64, n: i64) (r: i64) {
    let t: i64 = __alloca(8)
    let k = 1
    if c < 128 {
        __byte_store(t, 0, c)
    } else if c < 2048 {
        __byte_store(t, 0, 192 | (c >> 6))
        __byte_store(t, 1, 128 | (c & 63))
        mut k = 2
    } else if c < 65536 {
        __byte_store(t, 0, 224 | (c >> 12))
        __byte_store(t, 1, 128 | ((c >> 6) & 63))
        __byte_store(t, 2, 128 | (c & 63))
        mut k = 3
    } else {
        __byte_store(t, 0, 240 | (c >> 18))
        __byte_store(t, 1, 128 | ((c >> 12) & 63))
        __byte_store(t, 2, 128 | ((c >> 6) & 63))
        __byte_store(t, 3, 128 | (c & 63))
        mut k = 4
    }
    mut r = f
    let i = 0
    while i < n {
        mut r = __fmt_put(r, t, k)
        mut i = i + 1
    }
}

// The text of one value: the sign, sn bytes at s (with the 0x of #),
// then n bytes at p, which are k code points, in the width of the spec.
// right is the alignment when the spec has none: numbers go to the
// right, text to the left.  With the 0 of the spec zeros come between
// the sign and the digits.
fn __fmt_pad(f: i64, s: i64, sn: i64, p: i64, n: i64, k: i64, spec: i64, right: bool) (r: i64) {
    let fill = spec & 2097151
    if fill == 0 { mut fill = ' ' }
    let align = (spec >> 21) & 3
    if align == 0 {
        if right { mut align = 2 } else { mut align = 1 }
    }
    let pad = ((spec >> 32) & 65535) - sn - k
    if pad < 0 { mut pad = 0 }
    if ((spec >> 25) & 1) == 1 {
        mut r = __fmt_put(f, s, sn)
        mut r = __fmt_fill(r, '0', pad)
        mut r = __fmt_put(r, p, n)
    } else {
        let before = 0
        if align == 2 {
            mut before = pad
        } else if align == 3 {
            mut before = pad / 2
        }
        mut r = __fmt_fill(f, fill, before)
        mut r = __fmt_put(r, s, sn)
        mut r = __fmt_put(r, p, n)
        mut r = __fmt_fill(r, fill, pad - before)
    }
}

// A whole number with a sign: in decimal, or with x, X, o or b in the
// bits of its type (-1 of an i8 is ff).
fn __fmt_i(f: i64, v: i64, spec: i64) (r: i64) {
    let t: i64 = __alloca(32)
    let kind = (spec >> 27) & 7
    let u = u64(v)
    let nb = (spec >> 30) & 3
    mut r = f
    if (f & 1) == 1 {
        mut r = f
    } else if kind >= 1 && kind <= 4 {
        if nb == 1 {
            mut u = u & 255
        } else if nb == 2 {
            mut u = u & 65535
        } else if nb == 3 {
            mut u = u & 4294967295
        }
        mut r = __fmt_radix(f, u, spec)
    } else {
        // the digits of -|v|, so that the smallest i64 has its own
        let i = 32
        let n = v
        if n > 0 { mut n = 0 - n }
        if n == 0 {
            mut i = i - 1
            __byte_store(t, i, '0')
        }
        while n != 0 {
            mut i = i - 1
            __byte_store(t, i, '0' - n % 10)
            mut n = n / 10
        }
        let sn = 0
        if v < 0 {
            __byte_store(t, 0, '-')
            mut sn = 1
        } else if ((spec >> 23) & 1) == 1 {
            __byte_store(t, 0, '+')
            mut sn = 1
        }
        mut r = __fmt_pad(f, t, sn, t + i, 32 - i, 32 - i, spec, true)
    }
}

// A whole number without a sign.
fn __fmt_u(f: i64, v: u64, spec: i64) (r: i64) {
    let t: i64 = __alloca(32)
    let kind = (spec >> 27) & 7
    mut r = f
    if (f & 1) == 1 {
        mut r = f
    } else if kind >= 1 && kind <= 4 {
        mut r = __fmt_radix(f, v, spec)
    } else {
        let i = 32
        let n = v
        if n == 0 {
            mut i = i - 1
            __byte_store(t, i, '0')
        }
        while n != 0 {
            mut i = i - 1
            __byte_store(t, i, i64(n % 10) + '0')
            mut n = n / 10
        }
        let sn = 0
        if ((spec >> 23) & 1) == 1 {
            __byte_store(t, 0, '+')
            mut sn = 1
        }
        mut r = __fmt_pad(f, t, sn, t + i, 32 - i, 32 - i, spec, true)
    }
}

// v in hexadecimal (x, X), octal (o) or binary (b); # puts 0x, 0o or 0b
// in front.
fn __fmt_radix(f: i64, v: u64, spec: i64) (r: i64) {
    let t: i64 = __alloca(80)
    let kind = (spec >> 27) & 7
    let shift = 4
    let pre = 'x'
    if kind == 3 {
        mut shift = 3
        mut pre = 'o'
    } else if kind == 4 {
        mut shift = 1
        mut pre = 'b'
    }
    let a = 'a'
    if kind == 2 { mut a = 'A' }
    let mask = (1 << shift) - 1
    let i = 80
    let n = v
    if n == 0 {
        mut i = i - 1
        __byte_store(t, i, '0')
    }
    while n != 0 {
        let d = i64(n) & mask
        mut i = i - 1
        if d < 10 {
            __byte_store(t, i, '0' + d)
        } else {
            __byte_store(t, i, a + d - 10)
        }
        mut n = n >> shift
    }
    let sn = 0
    if ((spec >> 23) & 1) == 1 {
        __byte_store(t, 0, '+')
        mut sn = 1
    }
    if ((spec >> 24) & 1) == 1 {
        __byte_store(t, sn, '0')
        __byte_store(t, sn + 1, pre)
        mut sn = sn + 2
    }
    mut r = __fmt_pad(f, t, sn, t + i, 80 - i, 80 - i, spec, true)
}

// A bool: true or false.
fn __fmt_b(f: i64, v: bool, spec: i64) (r: i64) {
    if v {
        mut r = __fmt_s(f, \"true\", spec)
    } else {
        mut r = __fmt_s(f, \"false\", spec)
    }
}

// A string; with a precision at most that many code points of it, and
// with ? in quotes, with escapes.
fn __fmt_s(f: i64, s: string, spec: i64) (r: i64) {
    let n = __str_len(s)
    mut r = f
    if (f & 1) == 1 {
        mut r = f
    } else if spec == 0 {
        mut r = __fmt_put(f, s, n)
    } else if ((spec >> 27) & 7) == 5 {
        mut r = __fmt_quote(f, s, spec)
    } else {
        let most = -1
        if ((spec >> 26) & 1) == 1 { mut most = (spec >> 48) & 32767 }
        let k = 0
        let i = 0
        let cut = n
        while i < n {
            if (__byte_load(s, i) & 192) != 128 {
                if k == most {
                    mut cut = i
                    mut i = n
                } else {
                    mut k = k + 1
                }
            }
            mut i = i + 1
        }
        mut r = __fmt_pad(f, 0, 0, s + 0, cut, k, spec, false)
    }
}

// s in quotes, with \\\" \\\\ \\n \\r \\t and \\xHH for the other bytes below 32
// and for 127.
fn __fmt_quote(f: i64, s: string, spec: i64) (r: i64) {
    let t: i64 = __alloca(8)
    let q = __fmt_new(__str_len(s) + 8)
    let i = 0
    let c = 0
    let k = 2
    __byte_store(t, 0, '\"')
    mut q = __fmt_put(q, t, 1)
    mut c = __byte_load(s, 0)
    while c != 0 {
        __byte_store(t, 0, '\\\\')
        let n = 2
        if c == '\"' || c == '\\\\' {
            __byte_store(t, 1, c)
        } else if c == '\\n' {
            __byte_store(t, 1, 'n')
        } else if c == '\\r' {
            __byte_store(t, 1, 'r')
        } else if c == '\\t' {
            __byte_store(t, 1, 't')
        } else if c < 32 || c == 127 {
            __byte_store(t, 1, 'x')
            __byte_store(t, 2, '0' + (c >> 4))
            if (c & 15) < 10 {
                __byte_store(t, 3, '0' + (c & 15))
            } else {
                __byte_store(t, 3, 'a' + (c & 15) - 10)
            }
            mut n = 4
        } else {
            __byte_store(t, 0, c)
            mut n = 1
        }
        mut q = __fmt_put(q, t, n)
        if (c & 192) != 128 { mut k = k + n }
        mut i = i + 1
        mut c = __byte_load(s, i)
    }
    __byte_store(t, 0, '\"')
    mut q = __fmt_put(q, t, 1)
    if (q & 1) == 1 {
        mut r = f | 1
    } else {
        mut r = __fmt_pad(f, 0, 0, __mem_load(q), __mem_load(q + 8), k, spec, false)
    }
    __fmt_free(q)
}

// The builder f of format goes back, with its bytes.
fn __fmt_free(f: i64) {
    let b = f - (f & 1)
    if b != 0 {
        if __mem_load(b + 16) > 0 { __release(__mem_load(b), __mem_load(b + 16)) }
        __release(b, 24)
    }
}

// A float as print writes it, or with the digits of a precision.
fn __fmt_f(f: i64, x: f64, spec: i64) (r: i64) {
    mut r = f
    if (f & 1) == 1 {
        mut r = f
    } else if ((spec >> 26) & 1) == 1 {
        mut r = __fmt_fixed(f, x, spec)
    } else {
        mut r = __fmt_ftext(f, __str_fmt_f64(x), spec)
    }
}

fn __fmt_f32(f: i64, x: f32, spec: i64) (r: i64) {
    mut r = f
    if (f & 1) == 1 {
        mut r = f
    } else if ((spec >> 26) & 1) == 1 {
        mut r = __fmt_fixed(f, f64(x), spec)
    } else {
        mut r = __fmt_ftext(f, __str_fmt_f32(x), spec)
    }
}

// The text s of a float (a new string, which goes back here), with its
// sign apart for + and 0; inf and NaN are padded with the fill.
fn __fmt_ftext(f: i64, s: string, spec: i64) (r: i64) {
    let t: i64 = __alloca(8)
    let n = __str_len(s)
    let p = s + 0
    let sn = 0
    let sp = spec
    if __byte_load(s, 0) == '-' {
        __byte_store(t, 0, '-')
        mut sn = 1
        mut p = p + 1
        mut n = n - 1
    } else if ((spec >> 23) & 1) == 1 {
        __byte_store(t, 0, '+')
        mut sn = 1
    }
    if __byte_load(p, 0) == 'i' || __byte_load(p, 0) == 'N' {
        if ((sp >> 25) & 1) == 1 { mut sp = sp - 33554432 }
    }
    mut r = __fmt_pad(f, t, sn, p, n, n, sp, true)
    __release(s, __str_len(s) + 1)
}

// x with p digits behind the point, rounded to the nearest, a tie to
// the even digit: the exact value of x times 10^p, a big number of
// 32-bit words in a, shifted by the exponent of x.
fn __fmt_fixed(f: i64, x: f64, spec: i64) (r: i64) {
    let t: i64 = __alloca(8)
    let p = (spec >> 48) & 32767
    let bits = __f64_bits(x)
    let e = (bits >> 52) & 2047
    let m = bits & 4503599627370495
    let sn = 0
    if bits < 0 {
        __byte_store(t, 0, '-')
        mut sn = 1
    } else if ((spec >> 23) & 1) == 1 {
        __byte_store(t, 0, '+')
        mut sn = 1
    }
    let sp = spec
    if ((sp >> 25) & 1) == 1 && e == 2047 { mut sp = sp - 33554432 }
    if e == 2047 && m != 0 {
        mut r = __fmt_pad(f, t, 0, \"NaN\" + 0, 3, 3, sp, true)
    } else if e == 2047 {
        mut r = __fmt_pad(f, t, sn, \"inf\" + 0, 3, 3, sp, true)
    } else {
        if e == 0 {
            mut e = 1
        } else {
            mut m = m | 4503599627370496
        }
        mut e = e - 1075
        // m times 10^p has at most 53 + 4p bits, and the shift adds e
        let up = 0
        if e > 0 { mut up = e }
        let cap = (53 + 4 * p + up) / 32 + 4
        let a = __malloc(cap * 8)
        __mem_store(a, m & 4294967295)
        __mem_store(a + 8, m >> 32)
        let n = 2
        let q = p
        while q > 0 {
            let k = q
            if k > 9 { mut k = 9 }
            let mul = 1
            let j = 0
            while j < k {
                mut mul = mul * 10
                mut j = j + 1
            }
            mut n = __fmt_mul(a, n, mul)
            mut q = q - k
        }
        if e > 0 { mut n = __fmt_shl(a, n, e) }
        if e < 0 { mut n = __fmt_shr(a, n, 0 - e) }
        while n > 0 && __mem_load(a + (n - 1) * 8) == 0 { mut n = n - 1 }
        // the digits, nine at a time from the last, and at least p + 1
        let dn = n * 10 + p + 16
        let d = __malloc(dn)
        let i = dn
        while n > 0 {
            let c = __fmt_div(a, n, 1000000000)
            while n > 0 && __mem_load(a + (n - 1) * 8) == 0 { mut n = n - 1 }
            let j = 0
            while j < 9 {
                mut i = i - 1
                __byte_store(d, i, '0' + c % 10)
                mut c = c / 10
                mut j = j + 1
            }
        }
        while i < dn - p - 1 && __byte_load(d, i) == '0' { mut i = i + 1 }
        while dn - i < p + 1 {
            mut i = i - 1
            __byte_store(d, i, '0')
        }
        // the point before the last p digits
        if p > 0 {
            let j = i
            while j < dn - p {
                __byte_store(d, j - 1, __byte_load(d, j))
                mut j = j + 1
            }
            mut i = i - 1
            __byte_store(d, dn - p - 1, '.')
        }
        mut r = __fmt_pad(f, t, sn, d + i, dn - i, dn - i, spec, true)
        __release(d, dn)
        __release(a, cap * 8)
    }
}

// The big number of the n words at a times k (at most 10^9): the number
// of its words.
fn __fmt_mul(a: i64, n: i64, k: i64) (r: i64) {
    let c = 0
    let i = 0
    while i < n {
        let v = __mem_load(a + i * 8) * k + c
        __mem_store(a + i * 8, v & 4294967295)
        mut c = v >> 32
        mut i = i + 1
    }
    mut r = n
    if c > 0 {
        __mem_store(a + n * 8, c)
        mut r = n + 1
    }
}

// The big number times 2^e: the number of its words.
fn __fmt_shl(a: i64, n: i64, e: i64) (r: i64) {
    let w = e / 32
    let b = e % 32
    let k = n + w
    while k >= w {
        let hi = 0
        let lo = 0
        if k - w < n { mut hi = __mem_load(a + (k - w) * 8) }
        if k - w - 1 >= 0 { mut lo = __mem_load(a + (k - w - 1) * 8) }
        __mem_store(a + k * 8, ((hi << b) | (lo >> (32 - b))) & 4294967295)
        mut k = k - 1
    }
    while k >= 0 {
        __mem_store(a + k * 8, 0)
        mut k = k - 1
    }
    mut r = n + w + 1
}

// The big number over 2^e, rounded to the nearest, a tie to even: the
// number of its words.
fn __fmt_shr(a: i64, n: i64, e: i64) (r: i64) {
    let h = e - 1
    let half = 0
    let rest = false
    let i = 0
    if h / 32 < n {
        mut half = (__mem_load(a + (h / 32) * 8) >> (h % 32)) & 1
        if (__mem_load(a + (h / 32) * 8) & ((1 << (h % 32)) - 1)) != 0 { mut rest = true }
    }
    while i < h / 32 && i < n {
        if __mem_load(a + i * 8) != 0 { mut rest = true }
        mut i = i + 1
    }
    let w = e / 32
    let b = e % 32
    mut r = n - w
    if r < 0 { mut r = 0 }
    mut i = 0
    while i < r {
        let lo = __mem_load(a + (i + w) * 8)
        let hi = 0
        if i + w + 1 < n { mut hi = __mem_load(a + (i + w + 1) * 8) }
        __mem_store(a + i * 8, ((lo >> b) | (hi << (32 - b))) & 4294967295)
        mut i = i + 1
    }
    if r == 0 { __mem_store(a, 0) }
    if half == 1 && (rest || (__mem_load(a) & 1) == 1) {
        mut i = 0
        let more = true
        while more {
            if i >= r {
                __mem_store(a + i * 8, 1)
                mut r = i + 1
                mut more = false
            } else {
                let v = __mem_load(a + i * 8) + 1
                if v < 4294967296 {
                    __mem_store(a + i * 8, v)
                    mut more = false
                } else {
                    __mem_store(a + i * 8, 0)
                    mut i = i + 1
                }
            }
        }
    }
}

// The big number over k (at most 10^9), in its place: the rest.
fn __fmt_div(a: i64, n: i64, k: i64) (r: i64) {
    let i = n - 1
    mut r = 0
    while i >= 0 {
        let c = (r << 32) | __mem_load(a + i * 8)
        __mem_store(a + i * 8, c / k)
        mut r = c % k
        mut i = i - 1
    }
}

// The bytes of f as a new string, from the arena a of a region block or
// from the heap; f goes back.  0 when memory ran out.
fn __fmt_end(f: i64, a: *u8) (s: string) {
    let b = f - (f & 1)
    mut s = 0
    if b != 0 && (f & 1) == 0 {
        let n = __mem_load(b + 8)
        let p = 0
        if a != 0 {
            mut p = __arena_take(a, n + 1)
        } else {
            mut p = __malloc(n + 1)
        }
        if p > 0 {
            __fmt_copy(p, __mem_load(b), n)
            __byte_store(p, n, 0)
            mut s = p
        }
    }
    __fmt_free(f)
}

// print or println of the bytes of f, which goes back.
fn __fmt_print(f: i64, line: bool) {
    let b = f - (f & 1)
    if b != 0 {
        if __fmt_room(b, 1) {
            let p = __mem_load(b)
            __byte_store(p, __mem_load(b + 8), 0)
            if line {
                __print_str_ln(p)
            } else {
                __print_str(p)
            }
        }
    }
    __fmt_free(f)
}

// What buf_format gives: 1, or 0 when memory ran out.
fn __fmt_done(f: i64) (ok: i64) {
    mut ok = 1 - (f & 1)
}
"
}

let g_fm_rest: i64 = 0      // the values after the text that its {} take
let g_fm_n: i64 = 0         // the bytes that the text may take

// A call of name, whose arguments start at the tokens t0 and t1 (0 for
// none): format and buf_format need the format text, and the token of
// their string literal is noted, for the names that a closure uses
// (clo_free_names, fm_free_names).
fn fm_note(name: i64, t0: i64, t1: i64) (r: i64)
{
    let t: i64 = 0
    mut r = 0
    if my_str_eq(name, "format") == 1 { mut t = t0 }
    if my_str_eq(name, "buf_format") == 1 { mut t = t1 }
    if my_str_eq(name, "format") + my_str_eq(name, "buf_format") > 0 { mut g_fm_used = 1 }
    if t > 0 && __mem_load(g_tok_type + t * 8) == TK_STR {
        if g_fm_toks == 0 { mut g_fm_toks = eg_mnew() }
        mut r = eg_mput(g_fm_toks, t, 1)
    }
}

// The names that the braces of the text s of a format begin with, on the
// list of names that a closure uses (clo_free_names), when they are not
// its parameters, its results, or on the list already.
fn fm_free_names(s: string, list: i64, params: i64, rets: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let q: i64 = 0
    let skip: i64 = 0
    let nm: string = 0
    mut r = list
    while __byte_load(s, i) != 0 {
        if __byte_load(s, i) == '{' && __byte_load(s, i + 1) == '{' {
            mut i = i + 2
        } else if __byte_load(s, i) == '{' {
            mut j = i + 1
            if is_alpha(__byte_load(s, j)) == 1 {
                while is_ident_char(__byte_load(s, j)) == 1 {
                    mut j = j + 1
                }
                mut nm = str_dup_n(s + i + 1, j - i - 1)
                mut skip = clo_name_in(params, nm + 0) + clo_name_in(rets, nm + 0)
                mut q = r
                while q > 0 {
                    if my_str_eq(__mem_load(g_ast_val + __mem_load(g_ast_a + q * 8) * 8), nm) == 1 { mut skip = 1 }
                    mut q = __mem_load(g_ast_b + q * 8)
                }
                if skip == 0 { mut r = emit_stmtlist(emit_ident(nm), r) }
            }
            mut i = j
        } else {
            mut i = i + 1
        }
    }
}

// The functions of the format text go into the program, behind those of
// its files and of the prelude, as import_file does with a file; once,
// and only when the program formats.
fn fm_read() (r: i64)
{
    let saved_src: i64 = 0
    let saved_size: i64 = 0
    let saved_pos: i64 = 0
    let saved_tok_idx: i64 = 0
    let saved_line: i64 = 0
    let saved_start_line: i64 = 0
    let saved_file: i64 = 0
    let text: string = 0
    let n: i64 = 0
    mut r = 0
    if g_fm_used == 1 && g_fm_file < 0 {
        mut text = fm_text()
        while __byte_load(text, n) != 0 {
            mut n = n + 1
        }
        mut saved_src = g_src
        mut saved_size = g_size
        mut saved_pos = g_pos
        mut saved_tok_idx = g_tok_idx
        mut saved_line = g_line
        mut saved_start_line = g_tok_start_line
        mut g_src = text + 0
        mut g_size = n
        mut g_pos = 0
        mut g_line = 1
        mut g_tok_start_line = 1
        mut saved_file = file_add("format")
        mut g_fm_file = g_cur_file
        mut g_tok_idx = g_tok_count
        mut r = lex()
        mut g_fm_on = 1
        mut r = parse_program()
        mut g_fm_on = 0
        mut g_cur_file = saved_file
        mut g_src = saved_src
        mut g_size = saved_size
        mut g_pos = saved_pos
        mut g_tok_idx = saved_tok_idx
        mut g_line = saved_line
        mut g_tok_start_line = saved_start_line
        mut r = 0
    }
}

// The node nd, made here, at the place line.
fn fm_at(nd: i64, line: i64) (r: i64)
{
    __mem_store(g_ast_line + nd * 8, line)
    mut r = nd
}

// The call name(a, b, c) at line; 0 for an argument that is not there.
fn fm_call_of(name: string, a: i64, b: i64, c: i64, line: i64) (r: i64)
{
    let w: i64 = 0
    mut r = fm_at(emit_call(name, gp_args(a, b, c)), line)
    mut w = ast_field(r, g_ast_a)
    while w > 0 {
        mut w = ast_field(fm_at(w, line), g_ast_b)
    }
}

// The call nd of format, of buf_format, or of print, puts or println of
// a format, whose arguments are args, when no function or variable of
// the program has its name.  0 when it is no such call; 1 when nd is
// now the last call of the format text that writes it (its name and its
// arguments changed); 2 when it has no code: an error, or the template
// of a generic function, which is checked only.  Then g_fm_type is the
// type of nd.
fn fm_call(nd: i64, name: i64, args: i64) (r: i64)
{
    let mode: i64 = 0
    let line: i64 = 0
    let a0: i64 = 0
    let buf: i64 = 0
    let lit: i64 = 0
    let f: i64 = 0
    let cap: i64 = 0
    let w: i64 = 0
    let errs: i64 = 0
    let last: string = 0
    let e: i64 = 0
    mut r = 0
    mut line = ast_line(nd)
    if my_str_eq(name, "format") == 1 { mut mode = 1 }
    if my_str_eq(name, "buf_format") == 1 { mut mode = 2 }
    // print(format(...)): its one argument is a call of format, which
    // names nothing of the program
    if dfvm_is_print_name(name) > 0 && args > 0 {
        mut a0 = ast_field(args, g_ast_a)
        if ast_field(args, g_ast_b) == 0 && ast_field(a0, g_ast_kind) == ND_CALL && ty_at(a0) < 0 {
            if my_str_eq(ast_field(a0, g_ast_val), "format") == 1 && ck_find(ast_field(a0, g_ast_val)) < 0 && eg_mget(g_ck_fns, str_hash("format")) < 0 {
                mut mode = 2 + dfvm_is_print_name(name)
                mut args = ast_field(a0, g_ast_a)
                mut line = ast_line(a0)
            }
        }
    }
    if mode > 0 {
        mut r = 1
        mut errs = g_compile_errors
        if g_ck_kern == 1 && mode > 2 {
            mut e = error_at(line, "a kernel fn calls no function", "format")
        } else if g_ck_kern == 1 {
            mut e = error_at(line, "a kernel fn calls no function", name)
        }
        // buf_format(b, TEXT): b is a *Buf of lib/buf.al
        if mode == 2 && args > 0 {
            mut buf = ck_value(ast_field(args, g_ast_a))
            put_a(args, buf)
            mut e = fm_buf_type(ty_at(buf), line)
            mut args = ast_field(args, g_ast_b)
        }
        if args > 0 { mut lit = ast_field(args, g_ast_a) }
        if lit == 0 || ast_field(lit, g_ast_kind) != ND_STR {
            if mode == 2 {
                mut e = error_at(line, "buf_format takes a *Buf and a string literal, whose braces name the values: buf_format(b, \"n = {n}\")", 0)
            } else {
                mut e = error_at(line, "format takes a string literal, whose braces name the values: format(\"n = {n}\")", 0)
            }
            if args > 0 { mut args = ast_field(args, g_ast_b) }
            while args > 0 {
                mut e = ck_value(ast_field(args, g_ast_a))
                mut args = ast_field(args, g_ast_b)
            }
        } else {
            if mode == 2 {
                mut f = fm_call_of("i64", buf, 0, 0, line)
            } else {
                mut cap = fm_at(emit_int(16), line)
                mut f = fm_call_of("__fmt_new", cap, 0, 0, line)
            }
            mut g_fm_rest = ast_field(args, g_ast_b)
            mut g_fm_n = 0
            mut f = fm_text_of(ast_field(lit, g_ast_val), f, line)
            if g_fm_rest > 0 {
                mut e = error_at(line, "format has more values after its text than {} in it", 0)
                while g_fm_rest > 0 {
                    mut e = ck_value(ast_field(g_fm_rest, g_ast_a))
                    mut g_fm_rest = ast_field(g_fm_rest, g_ast_b)
                }
            }
            // room for the text and 16 bytes of each value, from 16
            if cap > 0 && g_fm_n > 16 { put_val(cap, g_fm_n) }
            if g_compile_errors == errs && g_ck_tmpl == 0 {
                if mode == 1 {
                    // in a region block the string comes from its arena
                    if g_ck_rgn > g_ck_floor {
                        mut a0 = fm_call_of("region_arena", 0, 0, 0, line)
                    } else {
                        mut a0 = fm_at(emit_int(0), line)
                    }
                    mut last = "__fmt_end"
                    mut w = gp_args(f, a0, 0)
                } else if mode == 2 {
                    mut last = "__fmt_done"
                    mut w = gp_args(f, 0, 0)
                } else {
                    mut a0 = fm_at(emit_node(ND_INT, mode - 3, 1, 0, 0), line)
                    mut last = "__fmt_print"
                    mut w = gp_args(f, a0, 0)
                }
                mut e = put_name(nd, last)
                mut e = put_a(nd, w)
                while w > 0 {
                    mut w = ast_field(fm_at(w, line), g_ast_b)
                }
            }
        }
        if g_compile_errors > errs || g_ck_tmpl == 1 { mut r = 2 }
        // (a format among the values set it too)
        mut g_fm_type = TY_STR
        if mode == 2 { mut g_fm_type = TY_I64 }
        if mode > 2 { mut g_fm_type = TY_NONE }
    }
}

// The type t of the first value of buf_format: *Buf, the struct of
// lib/buf.al (its fields ptr, len and cap first).
fn fm_buf_type(t: i64, line: i64) (r: i64)
{
    let st: i64 = 0
    let first: i64 = 0
    mut r = 0
    if ty_kind(t) == TYK_PTR {
        if ty_kind(ty_of(t)) == TYK_STRUCT {
            mut st = ty_of(ty_of(t))
            mut first = __mem_load(g_st_first + st * 8)
            if my_str_eq(ty_name(ty_of(t)), "Buf") == 1 && ck_sf(st, "ptr" + 0) == first && ck_sf(st, "len" + 0) == first + 1 && ck_sf(st, "cap" + 0) == first + 2 {
                mut r = 1
            }
        }
    }
    if r == 0 && ty_is_any(t) == 0 {
        mut r = error_at(line, "buf_format writes into a *Buf of lib/buf.al (import \"lib/buf.al\"; let b = make(Buf)), and this is", ty_name(t))
    }
    mut r = 0
}

// The text s of a format: the calls that write it, after those of f.
// Each {} takes the value of the list g_fm_rest, and g_fm_n counts the
// bytes that the text may take.
fn fm_text_of(s: string, f: i64, line: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let c: i64 = 0
    let n: i64 = 0
    let lit: i64 = 0
    let e: i64 = 0
    let len: i64 = 0
    mut r = f
    while __byte_load(s, len) != 0 {
        mut len = len + 1
    }
    mut lit = malloc(len + 1)
    mut c = __byte_load(s, 0)
    while c != 0 {
        if c == '{' && __byte_load(s, i + 1) == '{' {
            __byte_store(lit, n, c)
            mut n = n + 1
            mut i = i + 2
        } else if c == '}' && __byte_load(s, i + 1) == '}' {
            __byte_store(lit, n, c)
            mut n = n + 1
            mut i = i + 2
        } else if c == '}' {
            mut e = error_at(line, "a } of format stands alone: }} writes one", 0)
            mut i = i + 1
        } else if c == '{' {
            mut j = i + 1
            while __byte_load(s, j) != 0 && __byte_load(s, j) != '}' && __byte_load(s, j) != '{' {
                mut j = j + 1
            }
            if __byte_load(s, j) != '}' {
                mut e = error_at(line, "a { of format has no } after it: {{ writes one", 0)
                mut j = len - 1
            } else {
                mut r = fm_lit(r, lit, n, line)
                mut n = 0
                mut r = fm_value(r, s, i + 1, j, line)
            }
            mut i = j + 1
        } else {
            __byte_store(lit, n, c)
            mut n = n + 1
            mut i = i + 1
        }
        mut c = __byte_load(s, i)
    }
    mut r = fm_lit(r, lit, n, line)
}

// The n bytes at lit as they are, after f.
fn fm_lit(f: i64, lit: i64, n: i64, line: i64) (r: i64)
{
    let s: string = 0
    mut r = f
    if n > 0 {
        mut s = str_dup_n(lit, n)
        mut r = fm_call_of("__fmt_put", f, fm_at(emit_str(s), line), fm_at(emit_int(n), line), line)
        mut g_fm_n = g_fm_n + n
    }
}

// The value in the braces from a to b of s (without them), after f: a
// name or a field before the :, or none, then the spec.
fn fm_value(f: i64, s: string, a: i64, b: i64, line: i64) (r: i64)
{
    let k: i64 = 0
    let e: i64 = 0
    let t: i64 = 0
    let spec: i64 = 0
    let errs: i64 = 0
    let fname: string = 0
    let w: i64 = 0
    let rest: i64 = 0
    let n: i64 = 0
    mut r = f
    mut errs = g_compile_errors
    mut k = a
    while k < b && __byte_load(s, k) != ':' {
        mut k = k + 1
    }
    if k == a {
        if g_fm_rest == 0 {
            mut w = error_at(line, "format has fewer values after its text than {} in it", 0)
        } else {
            mut e = ast_field(g_fm_rest, g_ast_a)
            mut g_fm_rest = ast_field(g_fm_rest, g_ast_b)
        }
    } else {
        mut e = fm_path(s, a, k, line)
    }
    if e > 0 {
        // (a format among the values has a text of its own)
        mut rest = g_fm_rest
        mut n = g_fm_n
        mut e = ck_value(e)
        mut g_fm_rest = rest
        mut g_fm_n = n
        mut t = ty_at(e)
        // a whole number of the source from 2^63 on is a u64
        if ast_field(e, g_ast_kind) == ND_INT && ast_field(e, g_ast_val) < 0 && t == TY_INT { mut t = TY_U64 }
        if k < b { mut spec = fm_spec(s, k + 1, b, t, line) }
        if t == TY_STR {
            mut fname = "__fmt_s"
        } else if t == TY_BOOL {
            mut fname = "__fmt_b"
        } else if t == TY_F32 {
            mut fname = "__fmt_f32"
        } else if ty_is_float(t) == 1 {
            mut fname = "__fmt_f"
        } else if ty_is_int(t) == 1 && ty_unsigned(t) == 1 {
            mut fname = "__fmt_u"
        } else if ty_is_int(t) == 1 {
            mut fname = "__fmt_i"
        } else if g_ck_tmpl == 1 && (ty_kind(t) == TYK_PARAM || ty_kind(t) == TYK_APP) {
            mut w = ck_tp_op(line, t, GK_EQ, "format", "Display")
        } else if ty_is_any(t) == 0 {
            mut w = error_at(line, str_join("format writes numbers, bool and strings, and this is ", ty_name(t)), 0)
        }
        if fname != 0 && g_compile_errors == errs {
            mut r = fm_call_of(fname, f, e, fm_at(emit_int(spec), line), line)
            mut g_fm_n = g_fm_n + 16
        }
    }
}

// The name or the field from a to k of s: its node, which the pass of
// names and types has not seen; 0 after an error.
fn fm_path(s: string, a: i64, k: i64, line: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let bad: i64 = 0
    let name: string = 0
    let e: i64 = 0
    mut r = 0
    mut i = a
    while i < k && bad == 0 {
        mut j = i
        if is_alpha(__byte_load(s, i)) == 0 { mut bad = 1 }
        while i < k && is_ident_char(__byte_load(s, i)) == 1 {
            mut i = i + 1
        }
        if bad == 0 {
            mut name = str_dup_n(s + j, i - j)
            if r == 0 {
                mut r = fm_at(emit_ident(name), line)
            } else {
                mut r = fm_at(emit_field(name, r), line)
            }
            if i < k {
                if __byte_load(s, i) != '.' || i + 1 == k { mut bad = 1 }
                mut i = i + 1
            }
        }
    }
    if bad == 1 {
        mut e = error_at(line, "in the braces of format stands a name, a field of one (p.x) or nothing, and this is", str_dup_n(s + a, k - a))
        mut r = 0
    }
}

// The spec from a to b of s, after the : in the braces, of a value of
// the type t: its word (FS_ in names.al).
fn fm_spec(s: string, a: i64, b: i64, t: i64, line: i64) (r: i64)
{
    let i: i64 = 0
    let c: i64 = 0
    let n: i64 = 0
    let cp: i64 = 0
    let v: i64 = 0
    let kind: i64 = 0
    let num: i64 = 0
    let e: i64 = 0
    let e0: i64 = 0
    mut r = 0
    mut i = a
    // a fill (one code point) before < ^ or >, or one of them alone
    mut c = __byte_load(s, i)
    mut n = 1
    mut cp = c
    if c >= 240 {
        mut n = 4
        mut cp = c & 7
    } else if c >= 224 {
        mut n = 3
        mut cp = c & 15
    } else if c >= 192 {
        mut n = 2
        mut cp = c & 31
    }
    mut v = 1
    while v < n && i + v < b {
        mut cp = (cp << 6) | (__byte_load(s, i + v) & 63)
        mut v = v + 1
    }
    if i + n < b && fm_align(__byte_load(s, i + n)) > 0 {
        mut r = cp + fm_align(__byte_load(s, i + n))
        mut i = i + n + 1
    } else if i < b && fm_align(c) > 0 {
        mut r = fm_align(c)
        mut i = i + 1
    }
    if i < b && __byte_load(s, i) == '+' {
        mut r = r | FS_PLUS
        mut i = i + 1
    }
    if i < b && __byte_load(s, i) == '#' {
        mut r = r | FS_ALT
        mut i = i + 1
    }
    if i < b && __byte_load(s, i) == '0' {
        mut r = r | FS_ZERO
        mut i = i + 1
    }
    mut v = 0
    while i < b && is_digit(__byte_load(s, i)) == 1 && v <= 65535 {
        mut v = v * 10 + __byte_load(s, i) - '0'
        mut i = i + 1
    }
    if v > 65535 {
        mut e = error_at(line, "the width of a value of format is at most 65535", 0)
        mut v = 0
    }
    mut r = r + v * FS_WIDTH
    if i < b && __byte_load(s, i) == '.' {
        mut i = i + 1
        mut v = 0
        mut e0 = g_compile_errors
        if i == b || is_digit(__byte_load(s, i)) == 0 {
            mut e = error_at(line, "a . in the spec of a value of format comes before the digits of its precision, as in {x:.3}", 0)
        }
        while i < b && is_digit(__byte_load(s, i)) == 1 && v <= 32767 {
            mut v = v * 10 + __byte_load(s, i) - '0'
            mut i = i + 1
        }
        if v > 32767 {
            mut e = error_at(line, "the precision of a value of format is at most 32767", 0)
            mut v = 0
        }
        if g_compile_errors == e0 {
            mut r = r | FS_PREC
            mut r = r + v * FS_PRECISION
        }
    }
    if i < b {
        mut c = __byte_load(s, i)
        if c == 'x' { mut kind = 1 }
        if c == 'X' { mut kind = 2 }
        if c == 'o' { mut kind = 3 }
        if c == 'b' { mut kind = 4 }
        if c == '?' { mut kind = 5 }
        if kind > 0 { mut i = i + 1 }
    }
    if i < b {
        mut e = error_at(line, "the spec of a value of format is [[fill]align][+][#][0][width][.precision][x|X|o|b|?], and this is", str_dup_n(s + a, b - a))
    } else if ty_is_any(t) == 0 {
        // what the spec asks of the type of the value
        mut num = ty_is_int(t) + ty_is_float(t)
        if kind >= 1 && kind <= 4 && ty_is_int(t) == 0 {
            mut e = error_at(line, str_join("x, X, o and b write whole numbers, and this is ", ty_name(t)), 0)
        }
        if (r & FS_PREC) != 0 && ty_is_float(t) == 0 && t != TY_STR {
            mut e = error_at(line, str_join("a precision (.3) is for floats and strings, and this is ", ty_name(t)), 0)
        }
        if (r & FS_PLUS) != 0 && num == 0 {
            mut e = error_at(line, str_join("+ is for numbers, and this is ", ty_name(t)), 0)
        }
        if (r & FS_ZERO) != 0 && num == 0 {
            mut e = error_at(line, str_join(str_join("0 pads numbers, and this is ", ty_name(t)), "; a fill pads anything, as in {s:0>8}"), 0)
        }
        if (r & FS_ALT) != 0 && (kind < 1 || kind > 4) {
            mut e = error_at(line, "# puts 0x, 0o or 0b before a number of x, X, o or b, as in {n:#x}", 0)
        }
        // ? quotes a string; the other values are as they are
        if kind == 5 && t != TY_STR { mut kind = 0 }
        mut r = r + kind * FS_KIND
        // a narrow number with a sign has the bits of its type in hex
        if kind >= 1 && kind <= 4 && ty_unsigned(t) == 0 {
            if ty_bits(t) == 8 { mut r = r + FS_BITS }
            if ty_bits(t) == 16 { mut r = r + 2 * FS_BITS }
            if ty_bits(t) == 32 { mut r = r + 3 * FS_BITS }
        }
    }
}

// The bits of the alignment c of a spec (< ^ >), 0 for another
// character.
fn fm_align(c: i64) (r: i64)
{
    mut r = 0
    if c == '<' { mut r = FS_LEFT }
    if c == '>' { mut r = FS_RIGHT }
    if c == '^' { mut r = FS_CENTER }
}
