// lib/base32.al: base32 (RFC 4648, section 6), written and read: the
// letters A to Z and the digits 2 to 7, five bits each.  It is how the
// secrets of one-time passwords are written (lib/totp.al), for a person
// to type into an authenticator app or in an otpauth:// URI.
//
//   import "lib/base32.al"
//
//   let b = make(Buf)
//   buf_init(b, 64)
//   b32_put(b, bytes, true)               // the text, with = up to 8 digits
//   b32_put(b, bytes, false)              // without the =, as URIs have it
//   let n: i64 = b32_into(out, text)      // the bytes of a text: how many, or -1
//   let k: i64 = b32_size(text)           // how many bytes b32_into needs at most
//
// The reading takes the text as people and apps write it: small letters
// as capital ones; spaces, tabs, line ends and - anywhere (a secret shown
// in groups, JBSW Y3DP EHPK 3PXP); the = at the end there or not.  -1 is a
// text that is not base32: another character, a digit after an =, a last
// group of 1, 3 or 6 digits (they make no whole byte), or = that do not
// fill the last group of 8.  The bits that the last digit has beyond the
// bytes are not checked (RFC 4648 lets a reader take them).
//
// b32_into reads a secret: its time does not depend on the digits of the
// text, only on where the spaces and the = are, and the compiler checks
// that (secret s; SYNTAX.md, "Secrets and time").  A text that the
// program also reads in other ways goes in as b32_into(out, public(t)),
// and out holds the secret.  b32_put is written in the same way, but is
// not checked: what it writes into a Buf is for others to read, so give
// it public(key) where the protocol shows the secret.
//
// Import it as import "lib/base32.al" (it imports lib/buf.al).

import "lib/buf.al"

// The digit of base32 for the value v (0 to 31): A to Z, then 2 to 7,
// with no branch.
fn b32_digit(v: i64) (r: i64) {
    let x = v & 31
    // 'A' + x up to 25; from 26 on '2' + x - 26, 41 less
    mut r = 'A' + x - (((25 - x) >> 63) & 41)
}

// -1 when c lies in a .. b, else 0, with no branch.
fn b32_in(c: i64, a: i64, b: i64) (m: i64) {
    mut m = (((c - a) | (b - c)) >> 63) ^ -1
}

// The value of the character c as a digit of base32 (a small letter as
// its capital), or -1 for another character; with no branch.
fn b32_value(c: i64) (r: i64) {
    let up = b32_in(c, 'A', 'Z')
    let lo = b32_in(c, 'a', 'z')
    let dg = b32_in(c, '2', '7')
    mut r = ((c - 'A') & up) | ((c - 'a') & lo) | ((c - '2' + 26) & dg) | ((up | lo | dg) ^ -1)
}

// The characters of the text of n bytes: with the =, a multiple of 8.
fn b32_len(n: i64, pad: bool) (r: i64) {
    mut r = (n * 8 + 4) / 5
    if pad {
        mut r = (n + 4) / 5 * 8
    }
}

// The text of the bytes s in base32 at the end of b, with = up to a
// multiple of 8 characters when pad is true: 1, or 0 without memory.
fn b32_put(b: *Buf, s: [u8], pad: bool) (r: i64) {
    mut r = buf_room(b, b32_len(s.len, true))
    if r == 0 { return }
    let acc = 0
    let bits = 0
    let k = 0
    for i in 0..s.len {
        mut acc = ((acc << 8) | s[i]) & 4095
        mut bits = bits + 8
        while bits >= 5 {
            mut bits = bits - 5
            mut k = buf_byte(b, b32_digit(acc >> bits))
        }
    }
    if bits > 0 {
        mut k = buf_byte(b, b32_digit(acc << (5 - bits)))
    }
    if pad {
        let n = b32_len(s.len, false)
        while n % 8 != 0 {
            mut k = buf_byte(b, '=')
            mut n = n + 1
        }
    }
}

// The most bytes that the text s stands for (what b32_into needs).
fn b32_size(s: [u8]) (r: i64) {
    mut r = s.len * 5 / 8 + 1
}

// The bytes that the base32 text s stands for into out (b32_size(s) is
// enough): how many, or -1 when s is not base32 or out is too short.
fn b32_into(out: [u8], s: [u8]) (r: i64) secret s {
    let acc: i64 = 0        // the bits not yet in a byte: a secret
    let bad: i64 = 0        // -1 once a character was not a digit: a secret
    let bits = 0            // how many there are: where the digits are is no secret
    let digits = 0
    let pads = 0
    let late = false        // a digit after an =
    let n = 0
    for i in 0..s.len {
        let c: i64 = s[i]
        // which characters are spaces and = says nothing of the digits
        let skip = public(b32_in(c, ' ', ' ') | b32_in(c, '\t', '\t') | b32_in(c, '\n', '\n') | b32_in(c, '\r', '\r') | b32_in(c, '-', '-'))
        let eq = public(b32_in(c, '=', '='))
        if skip != 0 {
        } else if eq != 0 {
            mut pads = pads + 1
        } else {
            if pads > 0 { mut late = true }
            let v = b32_value(c)
            mut bad = bad | (v >> 63)
            mut acc = ((acc << 5) | (v & 31)) & 8191
            mut bits = bits + 5
            mut digits = digits + 1
            if bits >= 8 {
                mut bits = bits - 8
                if n < out.len {
                    mut out[n] = (acc >> bits) & 255
                }
                mut n = n + 1
            }
        }
    }
    let rest = digits % 8
    // whether the text was base32 is the answer: no secret
    let ok = public(bad == 0)
    mut r = n
    if !ok || late || rest == 1 || rest == 3 || rest == 6 || n > out.len {
        mut r = -1
    } else if pads > 0 && (digits + pads) % 8 != 0 {
        mut r = -1
    }
}
