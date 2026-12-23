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
// c is the address of a struct Http, below.
//
// Requests may come one after the other on a connection (keep-alive,
// and pipelined).  A body needs Content-Length (a chunked request is
// refused with 411).  A response has Content-Length, or is sent in chunks
// (http_head with the length -1, then http_chunk and http_chunk_end), as
// for server-sent events.  A response allows any origin (CORS: the header
// Access-Control-Allow-Origin: *) unless the server says otherwise with
// http_cors: no origin, or the one in the request.
//
// A server that wants to look at the head of a request before its body is
// read, to refuse a client that may not send one, calls http_hold once
// after http_open.  Then http_ready gives 2 when the head of a request is
// in: the method, the target and the headers can be asked, the body not.
// http_go_on reads on (a client that waits for "100 Continue" gets it
// now); an answer at once followed by http_last refuses the body.
//
// lib/tls.al puts TLS between the socket and these functions: tls_http(c,
// t) after http_open, and http_recv, http_send and http_close go through
// it (the fields via, io_recv, io_send, io_close).
//
// Import it as import "lib/http.al" (it imports lib/buf.al and
// lib/net.al).

import "lib/buf.al"
import "lib/net.al"

struct Http {
    fd: i64,            // the socket
    got: Buf,           // the bytes received
    out: Buf,           // the bytes to send
    sent: i64,          // how many of them were sent
    scratch: Buf,       // for the caller (an event before it becomes a chunk)
    head: i64,          // 0 until the head of the request is read; then where
                        // its body starts in the bytes received
    body_len: i64,      // the length of the body
    method: i64,        // where the method starts in the bytes received
    method_len: i64,
    target: i64,        // where the target starts
    target_len: i64,
    lines: i64,         // where the header lines start
    lines_end: i64,
    keep: i64,          // 1 when the connection stays open after the response
    looked: i64,        // how far the end of the head was looked for
    broken: i64,        // 1 when the other end closed, 2 when sending failed
    max: i64,           // the most bytes a request may have
    continued: i64,     // 1 after "100 Continue" was sent for the request
    chunks: i64,        // 1 while the response goes in chunks
    mine: i64,          // two words for the caller, 0 at the start
    mine2: i64,
    hold: i64,          // 0, or 1 when http_ready stops after the head
                        // (http_hold), 2 when the caller goes on with it
    cors: i64,          // what the responses say about origins: 0 any (*),
                        // 1 nothing, 2 the Origin of the request (http_cors)
    via: i64,           // 0, or a layer between the socket and the bytes
                        // (lib/tls.al: tls_http), which these three
    io_recv: i64,       // functions of it do in place of http_recv,
    io_send: i64,       // http_send and the close in http_close; each takes
    io_close: i64       // the connection
}

let g_http_vlen: i64 = 0    // the length of the value http_header found
let g_http_after: i64 = 0   // where the line after it starts (http_header_at)

// A connection on the socket fd, for requests of up to max bytes (head
// and body); 0 without memory.
fn http_open(fd: i64, max: i64) (r: *Http) {
    let c = make(Http)
    if c != 0 {
        mut c.fd = fd
        mut c.max = max
        if buf_init(&c.got, 16384) == 1 && buf_init(&c.out, 16384) == 1 && buf_init(&c.scratch, 4096) == 1 {
            mut r = c
        } else {
            http_free(c)
        }
    }
}

fn http_free(c: *Http) {
    buf_free(&c.got)
    buf_free(&c.out)
    buf_free(&c.scratch)
    free(c)
}

// Close the socket and give the memory back.
fn http_close(c: *Http) (r: i64) {
    if c.io_close != 0 {
        mut r = __call_fn(c.io_close, i64(c))
    }
    mut r = net_close(c.fd)
    http_free(c)
}

fn http_fd(c: *Http) (r: i64) {
    mut r = c.fd
}

// The buffer for the caller.
fn http_scratch(c: *Http) (r: *Buf) {
    mut r = &c.scratch
}

// 1 when the other end closed or a send failed.
fn http_broken(c: *Http) (r: i64) {
    mut r = 0
    if c.broken != 0 {
        mut r = 1
    }
}

// Read what came: the bytes read; 0 when the other end closed; -1 when
// nothing came yet (wait for data); -2 on an error; -3 when the request
// is longer than allowed.
fn http_recv(c: *Http) (r: i64) {
    if c.io_recv != 0 {
        mut r = __call_fn(c.io_recv, i64(c))
        return
    }
    let b = &c.got
    let len: i64 = buf_len(b)
    let room: i64 = b.cap - len
    mut r = 0
    if room < 4096 + 64 {
        if len >= c.max + 65536 {
            mut r = 0 - 3
        } else {
            if buf_room(b, 16384) == 0 {
                mut r = 0 - 2
            }
            mut room = b.cap - len
        }
    }
    if r == 0 {
        // 64 bytes stay free behind the bytes received, so that a look
        // one byte or a name too far reads memory of the buffer
        let k: i64 = net_recv(c.fd, buf_ptr(b) + len, room - 64)
        if k > 0 {
            mut b.len = len + k
            mut r = k
        } else {
            if k == 0 {
                mut c.broken = 1
                mut r = 0
            } else {
                if net_again(k) == 1 {
                    mut r = 0 - 1
                } else {
                    mut c.broken = 1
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
        while i < n && (__byte_load(p, i) == ' ' || __byte_load(p, i) == ',' || __byte_load(p, i) == '\t') {
            mut i = i + 1
        }
        let s: i64 = i
        while i < n && __byte_load(p, i) != ',' {
            mut i = i + 1
        }
        let e: i64 = i
        while e > s && (__byte_load(p, e - 1) == ' ' || __byte_load(p, e - 1) == '\t') {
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
fn http_header(c: *Http, name: string) (r: i64) {
    mut r = http_header_at(c, name, c.lines)
}

// The same from the line that starts at from on; g_http_after is where
// the line after the one found starts (for the next of several).
fn http_header_at(c: *Http, name: string, from: i64) (r: i64) {
    let p: i64 = c.got.ptr
    let i: i64 = from
    let end: i64 = c.lines_end
    let nl: i64 = buf_cstr_len(name)
    mut r = 0 - 1
    mut g_http_vlen = 0
    while i < end {
        // a line: from i to the line end
        let e: i64 = i
        while e < end && __byte_load(p, e) != '\n' {
            mut e = e + 1
        }
        let le: i64 = e
        if le > i && __byte_load(p, le - 1) == '\r' {
            mut le = le - 1
        }
        if le - i > nl && __byte_load(p, i + nl) == ':' {
            if http_same(p + i, nl, name) == 1 {
                let v: i64 = i + nl + 1
                while v < le && (__byte_load(p, v) == ' ' || __byte_load(p, v) == '\t') {
                    mut v = v + 1
                }
                let ve: i64 = le
                while ve > v && (__byte_load(p, ve - 1) == ' ' || __byte_load(p, ve - 1) == '\t') {
                    mut ve = ve - 1
                }
                mut r = v
                mut g_http_vlen = ve - v
                mut g_http_after = e + 1
                mut e = end
            }
        }
        mut i = e + 1
    }
}

// 1 when the request has the header name and its value is the token w
// or a comma list with w in it (any case).
fn http_header_has(c: *Http, name: string, w: string) (r: i64) {
    let v: i64 = http_header(c, name)
    mut r = 0
    if v >= 0 {
        mut r = http_has_token(c.got.ptr + v, g_http_vlen, w)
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
fn http_parse_head(c: *Http, he: i64) (r: i64) {
    let p: i64 = c.got.ptr
    let i: i64 = 0
    mut r = 0
    // empty lines before the request line are allowed
    while i < he && (__byte_load(p, i) == '\r' || __byte_load(p, i) == '\n') {
        mut i = i + 1
    }
    let m: i64 = i
    while i < he && http_tchar(__byte_load(p, i)) == 1 {
        mut i = i + 1
    }
    mut c.method = m
    mut c.method_len = i - m
    if i == m || i >= he || __byte_load(p, i) != ' ' {
        mut r = 400
    } else {
        mut i = i + 1
        let t: i64 = i
        while i < he && __byte_load(p, i) > ' ' && __byte_load(p, i) < 127 {
            mut i = i + 1
        }
        mut c.target = t
        mut c.target_len = i - t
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
                mut c.keep = 1
                if minor == '0' {
                    mut c.keep = 0
                }
                mut i = i + 8
                if __byte_load(p, i) == '\r' {
                    mut i = i + 1
                }
                if __byte_load(p, i) != '\n' {
                    mut r = 400
                }
                mut i = i + 1
            }
        }
    }
    mut c.lines = i
    mut c.lines_end = he
    mut c.body_len = 0
    if r == 0 {
        // every header line: a name of token characters and a colon (a
        // line that starts with a space is an old way to continue a line,
        // refused as the RFC allows)
        let j: i64 = i
        while j < he && r == 0 {
            let e: i64 = j
            while e < he && __byte_load(p, e) != '\n' {
                mut e = e + 1
            }
            let le: i64 = e
            if le > j && __byte_load(p, le - 1) == '\r' {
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
                // no control character in a value but the tab: a lone
                // CR, or a zero byte, is refused (RFC 9110 5.5)
                while k < le {
                    let b: i64 = __byte_load(p, k)
                    if (b < ' ' && b != '\t') || b == 127 {
                        mut r = 400
                    }
                    mut k = k + 1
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
            let len: i64 = g_http_vlen
            if len == 0 || len > 15 {
                mut r = 400
            }
            while k < len {
                let d: i64 = __byte_load(p, v + k)
                if d < '0' || d > '9' {
                    mut r = 400
                }
                mut n = n * 10 + d - '0'
                mut k = k + 1
            }
            mut c.body_len = n
            // another Content-Length with another value: where the body
            // ends is not clear, and a proxy in front may have taken the
            // other one (RFC 9112 6.3)
            let w: i64 = http_header_at(c, "content-length", g_http_after)
            while w >= 0 {
                if g_http_vlen != len {
                    mut r = 400
                } else {
                    mut k = 0
                    while k < len {
                        if __byte_load(p, w + k) != __byte_load(p, v + k) {
                            mut r = 400
                        }
                        mut k = k + 1
                    }
                }
                mut w = http_header_at(c, "content-length", g_http_after)
            }
        }
        if http_header_has(c, "connection", "close") == 1 {
            mut c.keep = 0
        }
        if http_header_has(c, "connection", "keep-alive") == 1 {
            mut c.keep = 1
        }
        if r == 0 && he + c.body_len > c.max {
            mut r = 413
        }
    }
}

// 1 when a whole request is in; 0 when more must come; 2 after http_hold
// when its head is in and the caller has not said http_go_on yet; or the
// status of an error, negative (-400, -411, -413, -431, -505).  After an
// error the connection should be closed after the response.
fn http_ready(c: *Http) (r: i64) {
    let p: i64 = c.got.ptr
    let len: i64 = c.got.len
    mut r = 0
    if c.head == 0 {
        // the end of the head: an empty line
        let i: i64 = c.looked
        let he: i64 = 0
        while i < len && he == 0 {
            if __byte_load(p, i) == '\n' {
                if i >= 1 && __byte_load(p, i - 1) == '\n' {
                    mut he = i + 1
                }
                if i >= 2 && __byte_load(p, i - 1) == '\r' && __byte_load(p, i - 2) == '\n' {
                    mut he = i + 1
                }
            }
            mut i = i + 1
        }
        mut c.looked = i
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
                    mut c.head = he
                }
            }
        }
        if r < 0 {
            mut c.keep = 0
        }
    }
    let he2: i64 = c.head
    if r == 0 && he2 > 0 && c.hold == 1 {
        mut r = 2
    }
    if r == 0 && he2 > 0 {
        if len >= he2 + c.body_len {
            mut r = 1
        } else {
            if c.continued == 0 && http_header_has(c, "expect", "100-continue") == 1 {
                mut r = buf_str(&c.out, "HTTP/1.1 100 Continue\r\n\r\n")
                mut c.continued = 1
            }
            mut r = 0
        }
    }
}

// http_ready stops after the head of every request, until http_go_on.
fn http_hold(c: *Http) (r: i64) {
    mut c.hold = 1
    mut r = 0
}

// Read the body of the request whose head http_ready has given.
fn http_go_on(c: *Http) (r: i64) {
    if c.hold == 1 {
        mut c.hold = 2
    }
    mut r = 0
}

// The length of the body of the request, also before it is in.
fn http_body_len(c: *Http) (r: i64) {
    mut r = c.body_len
}

// 1 when the method of the request is m.  The bytes of m are read up to
// its zero byte only, whatever the length of the method (up to 64 KiB).
fn http_method_is(c: *Http, m: string) (r: i64) {
    let p: i64 = c.got.ptr + c.method
    let n: i64 = c.method_len
    let i: i64 = 0
    mut r = 1
    while i < n {
        if __byte_load(m, i) == 0 || __byte_load(p, i) != __byte_load(m, i) {
            mut r = 0
            mut i = n
        }
        mut i = i + 1
    }
    if r == 1 && __byte_load(m, n) != 0 {
        mut r = 0
    }
}

// The target of the request ("/v1/models?x=1"), as a slice of the bytes
// received (valid until http_next).
fn http_target(c: *Http) (r: [u8]) {
    mut r = view([u8], c.got.ptr + c.target, c.target_len)
}

// The path of the target: without "?" and what follows.
fn http_path(c: *Http) (r: [u8]) {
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
fn http_body(c: *Http) (r: [u8]) {
    mut r = view([u8], c.got.ptr + c.head, c.body_len)
}

// 1 when the connection stays open after the response.
fn http_keep(c: *Http) (r: i64) {
    mut r = c.keep
}

// The connection ends after the response that comes next: it says
// "Connection: close", and http_keep is 0.
fn http_last(c: *Http) (r: i64) {
    mut c.keep = 0
    mut r = 0
}

// Done with the request: its bytes go, the next one may follow.
fn http_next(c: *Http) (r: i64) {
    let n: i64 = c.head + c.body_len
    mut r = 0
    if c.head > 0 {
        mut r = buf_drop(&c.got, n)
    }
    mut c.head = 0
    mut c.body_len = 0
    // the headers are gone: http_header finds none until the next head
    mut c.lines = 0
    mut c.lines_end = 0
    mut c.looked = 0
    mut c.continued = 0
    mut c.chunks = 0
    if c.hold == 2 {
        mut c.hold = 1
    }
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
    if status == 408 { mut r = "Request Timeout" }
    if status == 409 { mut r = "Conflict" }
    if status == 411 { mut r = "Length Required" }
    if status == 413 { mut r = "Content Too Large" }
    if status == 429 { mut r = "Too Many Requests" }
    if status == 431 { mut r = "Request Header Fields Too Large" }
    if status == 500 { mut r = "Internal Server Error" }
    if status == 501 { mut r = "Not Implemented" }
    if status == 502 { mut r = "Bad Gateway" }
    if status == 503 { mut r = "Service Unavailable" }
    if status == 504 { mut r = "Gateway Timeout" }
    if status == 505 { mut r = "HTTP Version Not Supported" }
}

// The head of a response: the status line, the type ctype (0: none) and
// the length of the body (-1: the body follows in chunks), whether the
// connection stays open, CORS (http_cors), and the lines of extra (each ending with
// "\r\n"; 0: none).
fn http_head(c: *Http, status: i64, ctype: string, len: i64, extra: string) (r: i64) {
    let b = &c.out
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
        mut c.chunks = 1
    }
    if c.keep == 1 {
        mut r = buf_str(b, "Connection: keep-alive\r\n")
    } else {
        mut r = buf_str(b, "Connection: close\r\n")
    }
    if c.cors == 0 {
        mut r = buf_str(b, "Access-Control-Allow-Origin: *\r\n")
    }
    if c.cors == 2 {
        let v: i64 = http_header(c, "origin")
        if v >= 0 {
            mut r = buf_str(b, "Access-Control-Allow-Origin: ")
            mut r = buf_bytes(b, c.got.ptr + v, g_http_vlen)
            mut r = buf_str(b, "\r\nVary: Origin\r\n")
        }
    }
    if extra != 0 {
        mut r = buf_str(b, extra)
    }
    mut r = buf_str(b, "\r\n")
}

// What the responses of c say to a page of another origin that the
// browser asks whether it may read them (CORS): how 0, any origin
// (Access-Control-Allow-Origin: *, as at the start); 1, nothing, so the
// browser keeps them from the page; 2, the origin of the request (its
// header Origin, with Vary: Origin), for a server that has looked at it.
fn http_cors(c: *Http, how: i64) (r: i64) {
    mut c.cors = how
    mut r = 0
}

// A whole response with the body t.
fn http_respond(c: *Http, status: i64, ctype: string, t: [u8], extra: string) (r: i64) {
    mut r = http_head(c, status, ctype, t.len, extra)
    mut r = buf_add(&c.out, t)
}

// One chunk of a body that goes in chunks (nothing for no bytes).
fn http_chunk(c: *Http, t: [u8]) (r: i64) {
    mut r = 1
    if t.len > 0 {
        mut r = buf_hex(&c.out, t.len, 1)
        mut r = buf_str(&c.out, "\r\n")
        mut r = buf_add(&c.out, t)
        mut r = buf_str(&c.out, "\r\n")
    }
}

// The end of a body in chunks.
fn http_chunk_end(c: *Http) (r: i64) {
    mut r = buf_str(&c.out, "0\r\n\r\n")
    mut c.chunks = 0
}

// Send what is to send: 1 when all is sent, 0 when the rest must wait
// for room, -1 when sending failed (the connection is broken).
fn http_send(c: *Http) (r: i64) {
    if c.io_send != 0 {
        mut r = __call_fn(c.io_send, i64(c))
        return
    }
    let b = &c.out
    let sent: i64 = c.sent
    let len: i64 = buf_len(b)
    mut r = 1
    let go: i64 = 1
    if c.broken == 2 {
        mut r = 0 - 1
        mut go = 0
    }
    while go == 1 && sent < len {
        let k: i64 = net_send(c.fd, buf_ptr(b) + sent, len - sent)
        if k > 0 {
            mut sent = sent + k
        } else {
            mut go = 0
            if net_again(k) == 1 {
                mut r = 0
            } else {
                mut c.broken = 2
                mut r = 0 - 1
            }
        }
    }
    mut c.sent = sent
    if sent >= len {
        mut r = buf_clear(b)
        mut c.sent = 0
        mut r = 1
        if c.broken == 2 {
            mut r = 0 - 1
        }
    }
}

// Bytes are waiting to be sent.
fn http_pending(c: *Http) (r: i64) {
    mut r = 0
    if c.out.len > c.sent {
        mut r = 1
    }
}
