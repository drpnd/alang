// lib/http.al: the server side of HTTP/1.1 (RFC 9112) for coroutines.
//
// A connection is a record (http_open) with the bytes received and the
// bytes to send.  Nothing here waits: the coroutine of the connection
// reads with http_recv until http_ready says that a whole request is in,
// and sends with http_send until all is sent, waiting with __io_wait in
// between (lib/net.al):
//
//   let k: i64 = http_ready(c)
//   while k == 0 {
//       let e: i64 = __io_wait(http_fd(c), 1)
//       mut k = http_recv(c)
//       ...
//       mut k = http_ready(c)
//   }
//   ... the method, the target, the headers and the body of the request ...
//   mut k = http_respond(c, 200, "application/json", body, 0)
//   while http_send(c) == 0 {
//       let e: i64 = __io_wait(http_fd(c), 4)
//   }
//   mut k = http_next(c)
//
// Requests may come one after the other on a connection (keep-alive,
// and pipelined).  A body needs Content-Length (a chunked request is
// refused with 411).  A response has Content-Length, or is sent in chunks
// (http_head with the length -1, then http_chunk and http_chunk_end), as
// for server-sent events.  Every response allows any origin (CORS).
//
// The record (512 bytes from __malloc):
//   +0   the socket
//   +8   the bytes received: a buffer of lib/buf.al (three words)
//   +32  the bytes to send (a buffer), +56 how many of them were sent
//   +64  a buffer for the caller (an event before it becomes a chunk)
//   +88  0 until the head of the request is read; then where its body
//        starts in the bytes received
//   +96  the length of the body
//   +104 where the method starts, +112 its length
//   +120 where the target starts, +128 its length
//   +136 where the header lines start, +144 where they end
//   +152 1 when the connection stays open after the response
//   +160 how far the end of the head was looked for
//   +168 1 when the other end closed, 2 when sending failed
//   +176 the most bytes a request may have
//   +184 1 after "100 Continue" was sent for the request
//   +192 1 while the response goes in chunks
//
// Import it as import "lib/http.al" (it imports lib/buf.al and
// lib/net.al).

import "lib/buf.al"
import "lib/net.al"

let g_http_vlen: i64 = 0    // the length of the value http_header found

// A connection on the socket fd, for requests of up to max bytes (head
// and body); 0 without memory.
fn http_open(fd: i64, max: i64) (r: i64) {
    let c: i64 = __malloc(512)
    mut r = 0
    if c >= 4096 {
        __mem_store(c, fd)
        __mem_store(c + 176, max)
        let ok: i64 = buf_init(c + 8, 16384)
        if ok == 1 {
            mut ok = buf_init(c + 32, 16384)
        }
        if ok == 1 {
            mut ok = buf_init(c + 64, 4096)
        }
        if ok == 1 {
            mut r = c
        } else {
            mut ok = buf_free(c + 8)
            mut ok = buf_free(c + 32)
            mut ok = __release(c, 512)
        }
    }
}

// Close the socket and give the memory back.
fn http_close(c: i64) (r: i64) {
    mut r = net_close(__mem_load(c))
    mut r = buf_free(c + 8)
    mut r = buf_free(c + 32)
    mut r = buf_free(c + 64)
    mut r = __release(c, 512)
}

fn http_fd(c: i64) (r: i64) {
    mut r = __mem_load(c)
}

// The buffer for the caller (see the record).
fn http_scratch(c: i64) (r: i64) {
    mut r = c + 64
}

// 1 when the other end closed or a send failed.
fn http_broken(c: i64) (r: i64) {
    mut r = 0
    if __mem_load(c + 168) != 0 {
        mut r = 1
    }
}

// Read what came: the bytes read; 0 when the other end closed; -1 when
// nothing came yet (wait for data); -2 on an error; -3 when the request
// is longer than allowed.
fn http_recv(c: i64) (r: i64) {
    let b: i64 = c + 8
    let len: i64 = buf_len(b)
    let room: i64 = __mem_load(b + 16) - len
    mut r = 0
    if room < 4096 + 64 {
        if len >= __mem_load(c + 176) + 65536 {
            mut r = 0 - 3
        } else {
            if buf_room(b, 16384) == 0 {
                mut r = 0 - 2
            }
            mut room = __mem_load(b + 16) - len
        }
    }
    if r == 0 {
        // 64 bytes stay free behind the bytes received, so that a look
        // one byte or a name too far reads memory of the buffer
        let k: i64 = net_recv(__mem_load(c), buf_ptr(b) + len, room - 64)
        if k > 0 {
            __mem_store(b + 8, len + k)
            mut r = k
        } else {
            if k == 0 {
                __mem_store(c + 168, 1)
                mut r = 0
            } else {
                if net_again(k) == 1 {
                    mut r = 0 - 1
                } else {
                    __mem_store(c + 168, 1)
                    mut r = 0 - 2
                }
            }
        }
    }
}

// The byte c in lower case.
fn http_lower(c: i64) (r: i64) {
    mut r = c
    if c >= 'A' && c <= 'Z' {
        mut r = c + 32
    }
}

// 1 when the n bytes at p are the zero-ended string w in any case.
fn http_same(p: i64, n: i64, w: string) (r: i64) {
    let i: i64 = 0
    mut r = 1
    while i < n {
        if __byte_load(w, i) == 0 || http_lower(__byte_load(p, i)) != http_lower(__byte_load(w, i)) {
            mut r = 0
            mut i = n
        }
        mut i = i + 1
    }
    if r == 1 {
        if __byte_load(w, n) != 0 {
            mut r = 0
        }
    }
}

// 1 when the token w (lower case) stands in the comma list of n bytes at
// p, in any case ("keep-alive, Upgrade").
fn http_has_token(p: i64, n: i64, w: string) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < n {
        while i < n && (__byte_load(p, i) == ' ' || __byte_load(p, i) == ',' || __byte_load(p, i) == 9) {
            mut i = i + 1
        }
        let s: i64 = i
        while i < n && __byte_load(p, i) != ',' {
            mut i = i + 1
        }
        let e: i64 = i
        while e > s && (__byte_load(p, e - 1) == ' ' || __byte_load(p, e - 1) == 9) {
            mut e = e - 1
        }
        if e > s && http_same(p + s, e - s, w) == 1 {
            mut r = 1
        }
    }
}

// The value of the header name (any case) of the request: where it
// starts in the bytes received, its length in g_http_vlen (no spaces at
// either end); -1 when the request has none.  The first of several.
fn http_header(c: i64, name: string) (r: i64) {
    let p: i64 = buf_ptr(c + 8)
    let i: i64 = __mem_load(c + 136)
    let end: i64 = __mem_load(c + 144)
    let nl: i64 = buf_cstr_len(name)
    mut r = 0 - 1
    mut g_http_vlen = 0
    while i < end {
        // a line: from i to the line end
        let e: i64 = i
        while e < end && __byte_load(p, e) != 10 {
            mut e = e + 1
        }
        let le: i64 = e
        if le > i && __byte_load(p, le - 1) == 13 {
            mut le = le - 1
        }
        if r < 0 && le - i > nl && __byte_load(p, i + nl) == ':' {
            if http_same(p + i, nl, name) == 1 {
                let v: i64 = i + nl + 1
                while v < le && (__byte_load(p, v) == ' ' || __byte_load(p, v) == 9) {
                    mut v = v + 1
                }
                let ve: i64 = le
                while ve > v && (__byte_load(p, ve - 1) == ' ' || __byte_load(p, ve - 1) == 9) {
                    mut ve = ve - 1
                }
                mut r = v
                mut g_http_vlen = ve - v
            }
        }
        mut i = e + 1
    }
}

// 1 when the request has the header name and its value is the token w
// or a comma list with w in it (any case).
fn http_header_has(c: i64, name: string, w: string) (r: i64) {
    let v: i64 = http_header(c, name)
    mut r = 0
    if v >= 0 {
        mut r = http_has_token(buf_ptr(c + 8) + v, g_http_vlen, w)
    }
}

// A token character of RFC 9110 (in a method or a header name).
fn http_tchar(c: i64) (r: i64) {
    mut r = 0
    if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') {
        mut r = 1
    }
    if c == '!' || c == '#' || c == '$' || c == '%' || c == '&' || c == 39 || c == '*' {
        mut r = 1
    }
    if c == '+' || c == '-' || c == '.' || c == '^' || c == '_' || c == '`' || c == '|' || c == '~' {
        mut r = 1
    }
}

// Read the head that ends at he (the body starts there): the request
// line and the header lines.  0, or the status of the error.
fn http_parse_head(c: i64, he: i64) (r: i64) {
    let p: i64 = buf_ptr(c + 8)
    let i: i64 = 0
    mut r = 0
    // empty lines before the request line are allowed
    while i < he && (__byte_load(p, i) == 13 || __byte_load(p, i) == 10) {
        mut i = i + 1
    }
    let m: i64 = i
    while i < he && http_tchar(__byte_load(p, i)) == 1 {
        mut i = i + 1
    }
    __mem_store(c + 104, m)
    __mem_store(c + 112, i - m)
    if i == m || i >= he || __byte_load(p, i) != ' ' {
        mut r = 400
    } else {
        mut i = i + 1
        let t: i64 = i
        while i < he && __byte_load(p, i) > ' ' && __byte_load(p, i) < 127 {
            mut i = i + 1
        }
        __mem_store(c + 120, t)
        __mem_store(c + 128, i - t)
        if i == t || i + 9 > he || __byte_load(p, i) != ' ' {
            mut r = 400
        } else {
            mut i = i + 1
            // HTTP/1.x: another major version is 505, a minor version
            // above 1 counts as 1
            let major: i64 = __byte_load(p, i + 5)
            let minor: i64 = __byte_load(p, i + 7)
            if http_same(p + i, 5, "http/") == 0 || __byte_load(p, i + 6) != '.' || major < '0' || major > '9' || minor < '0' || minor > '9' {
                mut r = 400
            } else {
                if major != '1' {
                    mut r = 505
                }
                __mem_store(c + 152, 1)
                if minor == '0' {
                    __mem_store(c + 152, 0)
                }
                mut i = i + 8
                if __byte_load(p, i) == 13 {
                    mut i = i + 1
                }
                if __byte_load(p, i) != 10 {
                    mut r = 400
                }
                mut i = i + 1
            }
        }
    }
    __mem_store(c + 136, i)
    __mem_store(c + 144, he)
    __mem_store(c + 96, 0)
    if r == 0 {
        // every header line: a name of token characters and a colon (a
        // line that starts with a space is an old way to continue a line,
        // refused as the RFC allows)
        let j: i64 = i
        while j < he && r == 0 {
            let e: i64 = j
            while e < he && __byte_load(p, e) != 10 {
                mut e = e + 1
            }
            let le: i64 = e
            if le > j && __byte_load(p, le - 1) == 13 {
                mut le = le - 1
            }
            if le > j {
                let k: i64 = j
                while k < le && http_tchar(__byte_load(p, k)) == 1 {
                    mut k = k + 1
                }
                if k == j || k >= le || __byte_load(p, k) != ':' {
                    mut r = 400
                }
            }
            mut j = e + 1
        }
    }
    if r == 0 {
        let v: i64 = http_header(c, "transfer-encoding")
        if v >= 0 {
            mut r = 411
        }
        mut v = http_header(c, "content-length")
        if v >= 0 {
            let n: i64 = 0
            let k: i64 = 0
            if g_http_vlen == 0 || g_http_vlen > 15 {
                mut r = 400
            }
            while k < g_http_vlen {
                let d: i64 = __byte_load(p, v + k)
                if d < '0' || d > '9' {
                    mut r = 400
                }
                mut n = n * 10 + d - '0'
                mut k = k + 1
            }
            __mem_store(c + 96, n)
        }
        if http_header_has(c, "connection", "close") == 1 {
            __mem_store(c + 152, 0)
        }
        if http_header_has(c, "connection", "keep-alive") == 1 {
            __mem_store(c + 152, 1)
        }
        if r == 0 && he + __mem_load(c + 96) > __mem_load(c + 176) {
            mut r = 413
        }
    }
}

// 1 when a whole request is in; 0 when more must come; or the status of
// an error, negative (-400, -411, -413, -431, -505).  After an error the
// connection should be closed after the response.
fn http_ready(c: i64) (r: i64) {
    let p: i64 = buf_ptr(c + 8)
    let len: i64 = buf_len(c + 8)
    mut r = 0
    if __mem_load(c + 88) == 0 {
        // the end of the head: an empty line
        let i: i64 = __mem_load(c + 160)
        let he: i64 = 0
        while i < len && he == 0 {
            if __byte_load(p, i) == 10 {
                if i >= 1 && __byte_load(p, i - 1) == 10 {
                    mut he = i + 1
                }
                if i >= 2 && __byte_load(p, i - 1) == 13 && __byte_load(p, i - 2) == 10 {
                    mut he = i + 1
                }
            }
            mut i = i + 1
        }
        __mem_store(c + 160, i)
        if he == 0 {
            if len > 65536 {
                mut r = 0 - 431
            }
        } else {
            if he > 65536 {
                mut r = 0 - 431
            } else {
                mut r = http_parse_head(c, he)
                if r != 0 {
                    mut r = 0 - r
                } else {
                    __mem_store(c + 88, he)
                }
            }
        }
        if r < 0 {
            __mem_store(c + 152, 0)
        }
    }
    let he2: i64 = __mem_load(c + 88)
    if r == 0 && he2 > 0 {
        if len >= he2 + __mem_load(c + 96) {
            mut r = 1
        } else {
            if __mem_load(c + 184) == 0 && http_header_has(c, "expect", "100-continue") == 1 {
                mut r = buf_str(c + 32, "HTTP/1.1 100 Continue\r\n\r\n")
                __mem_store(c + 184, 1)
            }
            mut r = 0
        }
    }
}

// 1 when the method of the request is m.
fn http_method_is(c: i64, m: string) (r: i64) {
    let p: i64 = buf_ptr(c + 8) + __mem_load(c + 104)
    let n: i64 = __mem_load(c + 112)
    let i: i64 = 0
    mut r = 1
    while i < n {
        if __byte_load(p, i) != __byte_load(m, i) {
            mut r = 0
        }
        mut i = i + 1
    }
    if __byte_load(m, n) != 0 {
        mut r = 0
    }
}

// The target of the request ("/v1/models?x=1"), as a slice of the bytes
// received (valid until http_next).
fn http_target(c: i64) (r: [u8]) {
    mut r = view([u8], buf_ptr(c + 8) + __mem_load(c + 120), __mem_load(c + 128))
}

// The path of the target: without "?" and what follows.
fn http_path(c: i64) (r: [u8]) {
    let t: [u8] = http_target(c)
    let i: i64 = 0
    while i < t.len {
        if t[i] == '?' {
            mut t = t[..i]
        }
        mut i = i + 1
    }
    mut r = t
}

// The value of a hex digit, -1 for another byte.
fn http_hex(c: i64) (r: i64) {
    mut r = 0 - 1
    if c >= '0' && c <= '9' {
        mut r = c - '0'
    }
    if c >= 'A' && c <= 'F' {
        mut r = c - 'A' + 10
    }
    if c >= 'a' && c <= 'f' {
        mut r = c - 'a' + 10
    }
}

// The bytes of s with every %XX (RFC 3986) decoded, into out (s.len
// bytes are enough): how many.  A "%" without two hex digits stays.
fn http_unescape(s: [u8], out: [u8]) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < s.len {
        let c: i64 = s[i]
        let v: i64 = 0 - 1
        if c == '%' {
            if i + 2 < s.len {
                let h: i64 = http_hex(s[i + 1])
                let l: i64 = http_hex(s[i + 2])
                if h >= 0 && l >= 0 {
                    mut v = h * 16 + l
                }
            }
        }
        if v >= 0 {
            mut out[r] = v
            mut i = i + 3
        } else {
            mut out[r] = c
            mut i = i + 1
        }
        mut r = r + 1
    }
}

// The body of the request (valid until http_next).
fn http_body(c: i64) (r: [u8]) {
    mut r = view([u8], buf_ptr(c + 8) + __mem_load(c + 88), __mem_load(c + 96))
}

// 1 when the connection stays open after the response.
fn http_keep(c: i64) (r: i64) {
    mut r = __mem_load(c + 152)
}

// The connection ends after the response that comes next: it says
// "Connection: close", and http_keep is 0.
fn http_last(c: i64) (r: i64) {
    __mem_store(c + 152, 0)
    mut r = 0
}

// Done with the request: its bytes go, the next one may follow.
fn http_next(c: i64) (r: i64) {
    let n: i64 = __mem_load(c + 88) + __mem_load(c + 96)
    mut r = 0
    if __mem_load(c + 88) > 0 {
        mut r = buf_drop(c + 8, n)
    }
    __mem_store(c + 88, 0)
    __mem_store(c + 96, 0)
    __mem_store(c + 160, 0)
    __mem_store(c + 184, 0)
    __mem_store(c + 192, 0)
    mut r = 0
}

fn http_reason(status: i64) (r: string) {
    mut r = "Unknown"
    if status == 200 { mut r = "OK" }
    if status == 204 { mut r = "No Content" }
    if status == 400 { mut r = "Bad Request" }
    if status == 401 { mut r = "Unauthorized" }
    if status == 403 { mut r = "Forbidden" }
    if status == 404 { mut r = "Not Found" }
    if status == 405 { mut r = "Method Not Allowed" }
    if status == 411 { mut r = "Length Required" }
    if status == 413 { mut r = "Content Too Large" }
    if status == 429 { mut r = "Too Many Requests" }
    if status == 431 { mut r = "Request Header Fields Too Large" }
    if status == 500 { mut r = "Internal Server Error" }
    if status == 501 { mut r = "Not Implemented" }
    if status == 503 { mut r = "Service Unavailable" }
    if status == 505 { mut r = "HTTP Version Not Supported" }
}

// The head of a response: the status line, the type ctype (0: none) and
// the length of the body (-1: the body follows in chunks), whether the
// connection stays open, CORS, and the lines of extra (each ending with
// "\r\n"; 0: none).
fn http_head(c: i64, status: i64, ctype: string, len: i64, extra: string) (r: i64) {
    let b: i64 = c + 32
    mut r = buf_str(b, "HTTP/1.1 ")
    mut r = buf_num(b, status)
    mut r = buf_byte(b, ' ')
    mut r = buf_str(b, http_reason(status))
    mut r = buf_str(b, "\r\n")
    if ctype != 0 {
        mut r = buf_str(b, "Content-Type: ")
        mut r = buf_str(b, ctype)
        mut r = buf_str(b, "\r\n")
    }
    if len >= 0 {
        mut r = buf_str(b, "Content-Length: ")
        mut r = buf_num(b, len)
        mut r = buf_str(b, "\r\n")
    } else {
        mut r = buf_str(b, "Transfer-Encoding: chunked\r\n")
        __mem_store(c + 192, 1)
    }
    if __mem_load(c + 152) == 1 {
        mut r = buf_str(b, "Connection: keep-alive\r\n")
    } else {
        mut r = buf_str(b, "Connection: close\r\n")
    }
    mut r = buf_str(b, "Access-Control-Allow-Origin: *\r\n")
    if extra != 0 {
        mut r = buf_str(b, extra)
    }
    mut r = buf_str(b, "\r\n")
}

// A whole response with the body t.
fn http_respond(c: i64, status: i64, ctype: string, t: [u8], extra: string) (r: i64) {
    mut r = http_head(c, status, ctype, t.len, extra)
    mut r = buf_add(c + 32, t)
}

// One chunk of a body that goes in chunks (nothing for no bytes).
fn http_chunk(c: i64, t: [u8]) (r: i64) {
    mut r = 1
    if t.len > 0 {
        mut r = buf_hex(c + 32, t.len, 1)
        mut r = buf_str(c + 32, "\r\n")
        mut r = buf_add(c + 32, t)
        mut r = buf_str(c + 32, "\r\n")
    }
}

// The end of a body in chunks.
fn http_chunk_end(c: i64) (r: i64) {
    mut r = buf_str(c + 32, "0\r\n\r\n")
    __mem_store(c + 192, 0)
}

// Send what is to send: 1 when all is sent, 0 when the rest must wait
// for room, -1 when sending failed (the connection is broken).
fn http_send(c: i64) (r: i64) {
    let b: i64 = c + 32
    let sent: i64 = __mem_load(c + 56)
    let len: i64 = buf_len(b)
    mut r = 1
    let go: i64 = 1
    if __mem_load(c + 168) == 2 {
        mut r = 0 - 1
        mut go = 0
    }
    while go == 1 && sent < len {
        let k: i64 = net_send(__mem_load(c), buf_ptr(b) + sent, len - sent)
        if k > 0 {
            mut sent = sent + k
        } else {
            mut go = 0
            if net_again(k) == 1 {
                mut r = 0
            } else {
                __mem_store(c + 168, 2)
                mut r = 0 - 1
            }
        }
    }
    __mem_store(c + 56, sent)
    if sent >= len {
        mut r = buf_clear(b)
        __mem_store(c + 56, 0)
        mut r = 1
        if __mem_load(c + 168) == 2 {
            mut r = 0 - 1
        }
    }
}

// Bytes are waiting to be sent.
fn http_pending(c: i64) (r: i64) {
    mut r = 0
    if buf_len(c + 32) > __mem_load(c + 56) {
        mut r = 1
    }
}
