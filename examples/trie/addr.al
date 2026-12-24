// examples/trie/addr.al: IP addresses and other words of a text.
//
// What the two demos read (poptrie_demo.al, palmtrie_demo.al).  A text
// is a [u8] and a place in it, and every function gives the place behind
// what it read.  An address is 128 bits as (hi, lo) with its first bit
// at the top of hi; an IPv4 address a is (a << 32, 0) (rib.al).
//
//   let text = str_bytes("10.1.2.0/24 7")
//   let (hi, lo, len, bits, next) = read_prefix(text, 0)
//   // hi = 0x0a01020000000000, len = 24, bits = 32, next = 11

import "lib/os.al"
import "lib/str.al"

// The place of the first byte from `at` on that is no blank (a space, a
// tab or a comma).
fn word_start(text: [u8], at: i64) (r: i64) {
    mut r = at
    while r < text.len && (text[r] == ' ' || text[r] == '\t' || text[r] == ',') {
        mut r = r + 1
    }
}

// The place behind the word that starts at `at`: the next blank or line
// end, or the end of the text.
fn word_end(text: [u8], at: i64) (r: i64) {
    mut r = at
    while r < text.len && text[r] != ' ' && text[r] != '\t' && text[r] != ',' && text[r] != '\n' && text[r] != '\r' {
        mut r = r + 1
    }
}

// true when the bytes of text from a up to b are the word w.
fn word_is(text: [u8], a: i64, b: i64, w: string) (yes: bool) {
    let n: i64 = str_len(w)
    mut yes = n == b - a
    if yes {
        for i in 0..n {
            if text[a + i] != str_at(w, i) {
                mut yes = false
            }
        }
    }
}

// The place of the start of the next line behind `at`.
fn line_end(text: [u8], at: i64) (r: i64) {
    mut r = at
    while r < text.len && text[r] != '\n' {
        mut r = r + 1
    }
    if r < text.len {
        mut r = r + 1
    }
}

// The number that the decimal digits at `at` are (-1 when there is no
// digit; never above 2^32) and the place behind them.
fn read_number(text: [u8], at: i64) (v: i64, next: i64) {
    mut v = -1
    mut next = at
    while next < text.len && text[next] >= '0' && text[next] <= '9' {
        if v < 0 {
            mut v = 0
        }
        mut v = v * 10 + (text[next] - '0')
        if v > 0x100000000 {
            mut v = 0x100000000
        }
        mut next = next + 1
    }
    return
}

// What the hexadecimal digit c is worth, -1 when it is none.
fn hex_digit(c: i64) (r: i64) {
    mut r = -1
    if c >= '0' && c <= '9' {
        mut r = c - '0'
    } else if c >= 'a' && c <= 'f' {
        mut r = c - 'a' + 10
    } else if c >= 'A' && c <= 'F' {
        mut r = c - 'A' + 10
    }
}

// An IPv4 address "a.b.c.d" at `at`: bits is 32, or 0 when it is none.
fn read_addr4(text: [u8], at: i64) (hi: u64, lo: u64, bits: i64, next: i64) {
    let a: u64 = 0
    mut next = at
    mut bits = 32
    for i in 0..4 {
        let (v, n) = read_number(text, next)
        if v < 0 || v > 255 {
            mut bits = 0
            mut v = 0
        }
        mut a = (a << 8) | u64(v)
        mut next = n
        if i < 3 {
            if next < text.len && text[next] == '.' {
                mut next = next + 1
            } else {
                mut bits = 0
            }
        }
    }
    mut hi = a << 32
    mut lo = 0
    return
}

// An IPv6 address at `at`, groups of up to four hexadecimal digits with
// colons between them and "::" once for the groups that are 0
// ("2001:db8::1"): bits is 128, or 0 when it is none.
fn read_addr6(text: [u8], at: i64) (hi: u64, lo: u64, bits: i64, next: i64) {
    let g: [u64] = make([u64], 8)
    let n: i64 = 0          // the groups that were read
    let gap: i64 = -1       // how many of them stand in front of the "::"
    let more: bool = true
    mut next = at
    mut bits = 128
    if next + 1 < text.len && text[next] == ':' && text[next + 1] == ':' {
        mut gap = 0
        mut next = next + 2
    }
    while more && n < 8 {
        let v: u64 = 0
        let digits: i64 = 0
        while next < text.len && digits < 4 && hex_digit(text[next]) >= 0 {
            mut v = v * 16 + u64(hex_digit(text[next]))
            mut next = next + 1
            mut digits = digits + 1
        }
        if digits == 0 {
            // (nothing behind a "::" is fine: "2001:db8::")
            if gap != n {
                mut bits = 0
            }
            mut more = false
        } else {
            mut g[n] = v
            mut n = n + 1
            if gap < 0 && next + 1 < text.len && text[next] == ':' && text[next + 1] == ':' {
                mut gap = n
                mut next = next + 2
            } else if n < 8 && next < text.len && text[next] == ':' {
                mut next = next + 1
            } else {
                mut more = false
            }
        }
    }
    if (gap < 0 && n != 8) || (gap >= 0 && n > 7) {
        mut bits = 0
    }
    // the groups behind the "::" are the last ones of the eight
    mut hi = 0
    mut lo = 0
    for i in 0..8 {
        let v: u64 = 0
        if gap < 0 || i < gap {
            mut v = g[i]
        } else if i >= 8 - (n - gap) {
            mut v = g[i - (8 - n)]
        }
        if i < 4 {
            mut hi = (hi << 16) | v
        } else {
            mut lo = (lo << 16) | v
        }
    }
    free(g)
    return
}

// An address of either kind at `at`: bits is 32 for IPv4, 128 for IPv6,
// 0 when it is none.
fn read_addr(text: [u8], at: i64) (hi: u64, lo: u64, bits: i64, next: i64) {
    let v6: bool = false
    let i: i64 = at
    while i < word_end(text, at) && text[i] != '/' {
        if text[i] == ':' {
            mut v6 = true
        }
        mut i = i + 1
    }
    if v6 {
        let (h, l, b, n) = read_addr6(text, at)
        mut hi = h
        mut lo = l
        mut bits = b
        mut next = n
    } else {
        let (h, l, b, n) = read_addr4(text, at)
        mut hi = h
        mut lo = l
        mut bits = b
        mut next = n
    }
    return
}

// A prefix "ADDRESS/LENGTH" at `at`: the address without the bits behind
// the length, the length, and bits as read_addr gives it (0 when it is
// no prefix).  A prefix of IPv4 is the first bits of hi, as the address
// is.
fn read_prefix(text: [u8], at: i64) (hi: u64, lo: u64, len: i64, bits: i64, next: i64) {
    let (h, l, b, n) = read_addr(text, at)
    mut hi = h
    mut lo = l
    mut bits = b
    mut next = n
    mut len = 0
    if next < text.len && text[next] == '/' {
        let (v, m) = read_number(text, next + 1)
        mut len = v
        mut next = m
        if v < 0 || v > bits {
            mut bits = 0
            mut len = 0
        }
    } else {
        mut bits = 0
    }
    if len < 64 {
        mut lo = 0
        if len == 0 {
            mut hi = 0
        } else {
            mut hi = (hi >> (64 - len)) << (64 - len)
        }
    } else if len < 128 {
        mut lo = (lo >> (128 - len)) << (128 - len)
    }
    return
}

// Everything that the standard input has.
fn read_stdin() (bytes: [u8]) {
    let cap: i64 = 65536
    let n: i64 = 0
    let more: bool = true
    mut bytes = make([u8], cap)
    while more {
        if n == cap {
            let bigger: [u8] = make([u8], cap * 2)
            for i in 0..n {
                mut bigger[i] = bytes[i]
            }
            free(bytes)
            mut bytes = bigger
            mut cap = cap * 2
        }
        let got: i64 = os_read(os_stdin(), bytes[n..cap])
        if got <= 0 {
            mut more = false
        } else {
            mut n = n + got
        }
    }
    mut bytes = bytes[0..n]
}
