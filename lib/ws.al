// lib/ws.al: the server side of WebSocket (RFC 6455) on a connection of
// lib/http.al.
//
// A page cannot open a plain socket; a WebSocket is a connection that
// begins as an HTTP request and then carries messages both ways.
//
//   if ws_asked(c) == 1 {
//       let e: i64 = ws_accept(c)            // answers 101
//       mut e = http_next(c)                 // the request is done
//       ...
//       mut k = ws_take(&c.got, max)         // a message came: its kind
//       ... g_ws_at, g_ws_len: where it lies in c.got ...
//       mut e = ws_drop(&c.got)              // done with it
//       mut e = ws_put(&c.out, 2, bytes)     // a message to send
//   }
//
// c.got and c.out are the buffers of the connection for what came and
// what is to be sent; http_recv and http_send move the bytes.
//
// Import it as import "lib/ws.al".

import "lib/buf.al"
import "lib/http.al"

let g_ws_at: i64 = 0        // the message that ws_take found: where it
let g_ws_len: i64 = 0       //   starts in the buffer and its length
let g_ws_end: i64 = 0       // where the next frame starts

// --- SHA-1 (only the handshake needs it) ---

fn ws_rot(x: i64, n: i64) (r: i64) {
    mut r = ((x << n) | (x >> (32 - n))) & 4294967295
}

// The digest of s, 20 bytes, into d.
fn ws_sha1(s: [u8], d: [u8]) (r: i64) {
    let blocks: i64 = (s.len + 9 + 63) / 64
    let m: [u8] = make([u8], blocks * 64)
    let w: [i64] = make([i64], 80)
    let h: [i64] = make([i64], 5)
    let i: i64 = 0
    let b: i64 = 0
    while i < s.len {
        mut m[i] = s[i]
        mut i = i + 1
    }
    mut m[s.len] = 128
    mut i = 0
    while i < 8 {
        mut m[blocks * 64 - 1 - i] = ((s.len * 8) >> (i * 8)) & 255
        mut i = i + 1
    }
    mut h[0] = 0x67452301
    mut h[1] = 0xEFCDAB89
    mut h[2] = 0x98BADCFE
    mut h[3] = 0x10325476
    mut h[4] = 0xC3D2E1F0
    while b < blocks {
        let a0: i64 = h[0]
        let a1: i64 = h[1]
        let a2: i64 = h[2]
        let a3: i64 = h[3]
        let a4: i64 = h[4]
        mut i = 0
        while i < 80 {
            let f: i64 = 0
            let k: i64 = 0
            if i < 16 {
                let q: i64 = b * 64 + i * 4
                mut w[i] = (m[q] << 24) | (m[q + 1] << 16) | (m[q + 2] << 8) | m[q + 3]
            } else {
                mut w[i] = ws_rot(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1)
            }
            if i < 20 {
                mut f = (a1 & a2) | ((a1 ^ 4294967295) & a3)
                mut k = 0x5A827999
            }
            if i >= 20 && i < 40 {
                mut f = a1 ^ a2 ^ a3
                mut k = 0x6ED9EBA1
            }
            if i >= 40 && i < 60 {
                mut f = (a1 & a2) | (a1 & a3) | (a2 & a3)
                mut k = 0x8F1BBCDC
            }
            if i >= 60 {
                mut f = a1 ^ a2 ^ a3
                mut k = 0xCA62C1D6
            }
            let t: i64 = (ws_rot(a0, 5) + f + a4 + k + w[i]) & 4294967295
            mut a4 = a3
            mut a3 = a2
            mut a2 = ws_rot(a1, 30)
            mut a1 = a0
            mut a0 = t
            mut i = i + 1
        }
        mut h[0] = (h[0] + a0) & 4294967295
        mut h[1] = (h[1] + a1) & 4294967295
        mut h[2] = (h[2] + a2) & 4294967295
        mut h[3] = (h[3] + a3) & 4294967295
        mut h[4] = (h[4] + a4) & 4294967295
        mut b = b + 1
    }
    mut i = 0
    while i < 20 {
        mut d[i] = (h[i / 4] >> (24 - i % 4 * 8)) & 255
        mut i = i + 1
    }
    mut r = __release(m.ptr, m.len)
    mut r = __release(w.ptr, 640)
    mut r = __release(h.ptr, 40)
}

// --- base64 ---

fn ws_digit(v: i64) (r: i64) {
    mut r = __byte_load("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/", v)
}

// The bytes s in base64 at the end of the buffer b.
fn ws_base64(b: *Buf, s: [u8]) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < s.len {
        let left: i64 = s.len - i
        let v: i64 = s[i] << 16
        if left > 1 { mut v = v | (s[i + 1] << 8) }
        if left > 2 { mut v = v | s[i + 2] }
        mut r = buf_byte(b, ws_digit(v >> 18))
        mut r = buf_byte(b, ws_digit((v >> 12) & 63))
        if left > 1 { mut r = buf_byte(b, ws_digit((v >> 6) & 63)) } else { mut r = buf_byte(b, '=') }
        if left > 2 { mut r = buf_byte(b, ws_digit(v & 63)) } else { mut r = buf_byte(b, '=') }
        mut i = i + 3
    }
}

// --- the handshake ---

// 1 when the request of c asks for a WebSocket.
fn ws_asked(c: *Http) (r: i64) {
    mut r = 0
    if http_method_is(c, "GET") == 1 && http_header_has(c, "upgrade", "websocket") == 1 {
        if http_header(c, "sec-websocket-key") >= 0 { mut r = 1 }
    }
}

// Answer the request with 101: what follows on the connection are
// messages.
fn ws_accept(c: *Http) (r: i64) {
    let at: i64 = http_header(c, "sec-websocket-key")
    let b = make(Buf)
    let d: [u8] = make([u8], 20)
    mut r = buf_bytes(b, c.got.ptr + at, g_http_vlen)
    mut r = buf_str(b, "258EAFA5-E914-47DA-95CA-C5AB0DC85B11")
    mut r = ws_sha1(buf_view(b), d)
    mut r = http_last(c)
    mut r = buf_str(&c.out, "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Accept: ")
    mut r = ws_base64(&c.out, d)
    mut r = buf_str(&c.out, "\r\n\r\n")
    mut r = buf_free(b)
    free(b)
    mut r = __release(d.ptr, 20)
}

// --- messages ---

// Look for a whole message at the start of the buffer b: 0 when more must
// come; its kind, 1 text, 2 bytes, 8 the end, 9 a ping, 10 a pong, and
// g_ws_at and g_ws_len say where it lies; -1 when the bytes are not right
// or the message is longer than max.  A message that comes in several
// frames is refused (browsers send one), and so is a frame of a kind that
// RFC 6455 does not have, or a ping, a pong or an end of more than 125
// bytes.
fn ws_take(b: *Buf, max: i64) (r: i64) {
    let s: [u8] = buf_view(b)
    let head: i64 = 2
    let n: i64 = 0
    let i: i64 = 0
    let kind: i64 = 0
    mut r = 0
    if s.len >= 2 {
        mut n = s[1] & 127
        mut kind = s[0] & 15
        if n == 126 { mut head = 4 }
        if n == 127 { mut head = 10 }
        // the last frame of its message, no extension, masked
        if (s[0] & 240) != 128 || s[1] < 128 {
            mut r = 0 - 1
        }
        // a kind of its own (a continuation would wait for ever)
        if kind != 1 && kind != 2 && kind != 8 && kind != 9 && kind != 10 {
            mut r = 0 - 1
        }
        if kind >= 8 && n > 125 {
            mut r = 0 - 1
        }
        if r == 0 && s.len >= head + 4 {
            if head > 2 {
                mut n = 0
                mut i = 2
                while i < head {
                    mut n = (n << 8) | s[i]
                    mut i = i + 1
                }
            }
            if n < 0 || n > max {
                mut r = 0 - 1
            } else {
                if s.len >= head + 4 + n {
                    mut r = s[0] & 15
                    mut g_ws_at = head + 4
                    mut g_ws_len = n
                    mut g_ws_end = head + 4 + n
                    mut i = 0
                    while i < n {
                        mut s[head + 4 + i] = s[head + 4 + i] ^ s[head + (i & 3)]
                        mut i = i + 1
                    }
                }
            }
        }
    }
}

// Done with the message that ws_take found.
fn ws_drop(b: *Buf) (r: i64) {
    mut r = buf_drop(b, g_ws_end)
}

// Add a message of the kind (1, 2, 8, 9, 10) to the buffer b.
fn ws_put(b: *Buf, kind: i64, t: [u8]) (r: i64) {
    mut r = buf_byte(b, 128 | kind)
    if t.len < 126 {
        mut r = buf_byte(b, t.len)
    } else {
        let k: i64 = 8
        if t.len < 65536 {
            mut k = 2
            mut r = buf_byte(b, 126)
        } else {
            mut r = buf_byte(b, 127)
        }
        while k > 0 {
            mut k = k - 1
            mut r = buf_byte(b, (t.len >> (k * 8)) & 255)
        }
    }
    mut r = buf_add(b, t)
}
