// lib/base64.al: base64 (RFC 4648, section 4), written and read, for mail
// (DKIM, MIME, the logins of SMTP and IMAP) and anything else.
//
//   import "lib/base64.al"
//
//   let b = make(Buf)
//   buf_init(b, 64)
//   b64_put(b, bytes)                  // the text of the bytes, with =
//   let n: i64 = b64_get(b, text)      // the bytes of a text: how many, or -1
//   let k: i64 = b64_size(text)        // how many bytes b64_into needs at most
//   let m: i64 = b64_into(out, text)   // the bytes into a slice: how many, or -1
//
// and base64url (section 5), the alphabet of URLs with - and _ for + and
// /, which WebAuthn (lib/passkey.al) and JWT write without = at the end:
//
//   b64url_put(b, bytes)               // the text, without =
//   let n: i64 = b64url_get(b, text)   // the bytes: how many, or -1
//   let m: i64 = b64url_into(out, text)
//
// The reading takes the text as MIME and DKIM write it: spaces, tabs and
// the ends of lines anywhere are passed over, and the = at its end may be
// there or not.  -1 is a text that is not base64: another character, an =
// before the last digit, a digit after the =, or a last group of one
// digit.  The bits that the last digit has beyond the bytes are not
// checked (RFC 4648 lets a reader take them).  base64url is read strictly,
// as a token in a URL or JSON is: no spaces, and = only where it would
// end base64 (a writer of WebAuthn leaves them out).
//
// Import it as import "lib/base64.al" (it imports lib/buf.al).

import "lib/buf.al"

// The digit of base64 for the value v (0 to 63).
fn b64_digit(v: i64) (r: i64) {
    mut r = __byte_load("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/", v & 63)
}

// The value of the character c as a digit of base64, -1 for another one.
fn b64_value(c: i64) (r: i64) {
    mut r = 0 - 1
    if c >= 'A' && c <= 'Z' {
        mut r = c - 'A'
    } else if c >= 'a' && c <= 'z' {
        mut r = c - 'a' + 26
    } else if c >= '0' && c <= '9' {
        mut r = c - '0' + 52
    } else if c == '+' {
        mut r = 62
    } else if c == '/' {
        mut r = 63
    }
}

// true for a character that a reader passes over: space, tab, CR, LF.
fn b64_space(c: i64) (r: bool) {
    mut r = c == ' ' || c == '\t' || c == '\r' || c == '\n'
}

// The text of the bytes s in base64 at the end of b, with = at its end:
// 1, or 0 without memory.
fn b64_put(b: *Buf, s: [u8]) (r: i64) {
    mut r = buf_room(b, (s.len + 2) / 3 * 4)
    if r == 0 { return }
    let i: i64 = 0
    while i < s.len {
        let left: i64 = s.len - i
        let v: i64 = s[i] << 16
        if left > 1 { mut v = v | (s[i + 1] << 8) }
        if left > 2 { mut v = v | s[i + 2] }
        let k: i64 = buf_byte(b, b64_digit(v >> 18))
        mut k = buf_byte(b, b64_digit(v >> 12))
        if left > 1 { mut k = buf_byte(b, b64_digit(v >> 6)) } else { mut k = buf_byte(b, '=') }
        if left > 2 { mut k = buf_byte(b, b64_digit(v)) } else { mut k = buf_byte(b, '=') }
        mut i = i + 3
    }
}

// The most bytes that the text s stands for (what b64_into needs).
fn b64_size(s: [u8]) (r: i64) {
    mut r = s.len / 4 * 3 + 3
}

// The bytes that the base64 text s stands for into out (b64_size(s) is
// enough): how many, or -1 when s is not base64 or out too short.
fn b64_into(out: [u8], s: [u8]) (r: i64) {
    let acc: i64 = 0
    let bits: i64 = 0
    let digits: i64 = 0
    let pads: i64 = 0
    mut r = 0
    let i: i64 = 0
    while i < s.len && r >= 0 {
        let c: i64 = s[i]
        if c == '=' {
            mut pads = pads + 1
            if pads > 2 || digits % 4 < 2 { mut r = 0 - 1 }
        } else if !b64_space(c) {
            let v: i64 = b64_value(c)
            if v < 0 || pads > 0 {
                mut r = 0 - 1
            } else {
                mut acc = ((acc << 6) | v) & 16777215
                mut bits = bits + 6
                mut digits = digits + 1
                if bits >= 8 {
                    mut bits = bits - 8
                    if r >= out.len {
                        mut r = 0 - 1
                    } else {
                        mut out[r] = u8((acc >> bits) & 255)
                        mut r = r + 1
                    }
                }
            }
        }
        mut i = i + 1
    }
    // a last group of one digit is no byte
    if r >= 0 && digits % 4 == 1 { mut r = 0 - 1 }
    // as many = as the last group lacks, or none
    if r >= 0 && pads > 0 && (digits + pads) % 4 != 0 { mut r = 0 - 1 }
}

// The bytes that the base64 text s stands for at the end of b: how many,
// or -1 when s is not base64 (then b is as it was) or there was no memory.
fn b64_get(b: *Buf, s: [u8]) (r: i64) {
    mut r = 0 - 1
    if buf_room(b, b64_size(s)) == 0 { return }
    let out: [u8] = view([u8], b.ptr + b.len, b.cap - b.len)
    mut r = b64_into(out, s)
    if r > 0 { mut b.len = b.len + r }
}

// --- base64url (RFC 4648, section 5) ---

// The value of the character c as a digit of base64url, -1 for another
// one.
fn b64url_value(c: i64) (r: i64) {
    mut r = -1
    if c == '-' {
        mut r = 62
    } else if c == '_' {
        mut r = 63
    } else if c != '+' && c != '/' {
        mut r = b64_value(c)
    }
}

// The text of the bytes s in base64url at the end of b, without =: 1, or
// 0 without memory.
fn b64url_put(b: *Buf, s: [u8]) (r: i64) {
    mut r = buf_room(b, (s.len + 2) / 3 * 4)
    if r == 0 { return }
    let abc: string = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    let i: i64 = 0
    while i < s.len {
        let left: i64 = s.len - i
        let v: i64 = s[i] << 16
        if left > 1 { mut v = v | (s[i + 1] << 8) }
        if left > 2 { mut v = v | s[i + 2] }
        buf_byte(b, __byte_load(abc, (v >> 18) & 63))
        buf_byte(b, __byte_load(abc, (v >> 12) & 63))
        if left > 1 { buf_byte(b, __byte_load(abc, (v >> 6) & 63)) }
        if left > 2 { buf_byte(b, __byte_load(abc, v & 63)) }
        mut i = i + 3
    }
}

// The bytes that the base64url text s stands for into out (b64_size(s)
// is enough): how many, or -1 when s is not base64url (another character,
// a space, a last group of one digit, = that is not at the end of a
// group) or out is too short.
fn b64url_into(out: [u8], s: [u8]) (r: i64) {
    let acc: i64 = 0
    let bits: i64 = 0
    let digits: i64 = 0
    let pads: i64 = 0
    mut r = 0
    let i: i64 = 0
    while i < s.len && r >= 0 {
        let c: i64 = s[i]
        if c == '=' {
            mut pads = pads + 1
            if pads > 2 || digits % 4 < 2 { mut r = -1 }
        } else {
            let v: i64 = b64url_value(c)
            if v < 0 || pads > 0 {
                mut r = -1
            } else {
                mut acc = ((acc << 6) | v) & 16777215
                mut bits = bits + 6
                mut digits = digits + 1
                if bits >= 8 {
                    mut bits = bits - 8
                    if r >= out.len {
                        mut r = -1
                    } else {
                        mut out[r] = u8((acc >> bits) & 255)
                        mut r = r + 1
                    }
                }
            }
        }
        mut i = i + 1
    }
    if r >= 0 && digits % 4 == 1 { mut r = -1 }
    if r >= 0 && pads > 0 && (digits + pads) % 4 != 0 { mut r = -1 }
}

// The bytes that the base64url text s stands for at the end of b: how
// many, or -1 when s is not base64url (then b is as it was) or there was
// no memory.
fn b64url_get(b: *Buf, s: [u8]) (r: i64) {
    mut r = -1
    if buf_room(b, b64_size(s)) == 0 { return }
    let out: [u8] = view([u8], b.ptr + b.len, b.cap - b.len)
    mut r = b64url_into(out, s)
    if r > 0 { mut b.len = b.len + r }
}
