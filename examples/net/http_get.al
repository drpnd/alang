// examples/net/http_get.al: the HTTP client (lib/httpc.al): ask a server
// for a page and print the answer.
//
//   http_get URL [METHOD [BODY]]
//
//   $ ./http_get https://example.com/
//   HTTP/2 200
//   content-type: text/html
//   ...
//
//   $ ./http_get http://127.0.0.1:8080/notes POST 'Buy milk'
//
// https:// goes over TLS 1.3, with the server's certificate checked
// against the roots of the system, and speaks HTTP/2 when the server does;
// http:// is plain TCP and HTTP/1.1.  The status and the headers go to
// the standard error, the body to the standard output; the exit status is
// 0 for an answer of 200 to 299.

import "lib/httpc.al"
import "lib/os.al"

// The parts of "http://host:port/path": host, port and path, and whether
// it is https.  false when the text is no such address.
struct Url {
    secure: bool,
    host: string,
    port: i64,
    path: string
}

fn url_read(text: string, u: *Url) (r: bool) {
    let at: i64 = 0
    mut r = false
    if str_starts(text, "https://") {
        mut u.secure = true
        mut u.port = 443
        mut at = 8
    } else if str_starts(text, "http://") {
        mut u.secure = false
        mut u.port = 80
        mut at = 7
    } else {
        return
    }
    // the host ends at ":" (a port follows) or at "/" (the path)
    let t: [u8] = str_bytes(text)
    let end: i64 = at
    while end < t.len && t[end] != ':' && t[end] != '/' {
        mut end = end + 1
    }
    if end == at { return }
    mut u.host = str_part(text, at, end)
    if end < t.len && t[end] == ':' {
        mut u.port = 0
        mut end = end + 1
        while end < t.len && t[end] >= '0' && t[end] <= '9' {
            mut u.port = u.port * 10 + t[end] - '0'
            mut end = end + 1
        }
    }
    mut u.path = "/"
    if end < t.len { mut u.path = str_part(text, end, t.len) }
    mut r = true
}

// Where the next zero byte of h is, from at on (h.len when there is none).
fn zero_from(h: [u8], at: i64) (r: i64) {
    mut r = at
    while r < h.len && h[r] != 0 {
        mut r = r + 1
    }
}

fn main(args: [string]) (r: i64) {
    let u = make(Url)
    mut r = 2
    if args.len < 2 || !url_read(args[1], u) {
        os_eprintln("usage: http_get http[s]://HOST[:PORT]/PATH [METHOD [BODY]]")
        return
    }
    let cfg: *TlsConfig = 0
    if u.secure {
        mut cfg = tls_config()
        tls_config_system_roots(cfg)
    }
    let method: string = "GET"
    if args.len > 2 { mut method = args[2] }
    let body: [u8] = make([u8], 0)
    if args.len > 3 { mut body = str_bytes(args[3]) }

    let c: *Hc = hc_new(cfg, u.host, u.port)
    let q: *HcReq = hc_request(c, method, u.path)
    hc_add(q, "user-agent", "alang-http-get")
    if body.len > 0 { hc_add(q, "content-type", "text/plain; charset=utf-8") }
    hc_send(c, q, body)
    // without coroutines: wait for the socket until the answer is whole
    while !hc_done(q) && hc_wait(c, 30000) { }

    mut r = 1
    if !hc_done(q) || hc_status(q) == 0 {
        os_eprintln("http_get: no answer from the server")
        if hc_error(q) == 0 - 2 { os_eprintln(g_tls_err) }
        return
    }
    if hc_protocol(c) == 2 { os_write_str(os_stderr(), "HTTP/2 ") } else { os_write_str(os_stderr(), "HTTP/1.1 ") }
    os_eprintln(str_of_int(hc_status(q)))
    // the headers: each name and each value ends with a zero byte
    let h: [u8] = hc_headers(q)
    let at: i64 = 0
    while at < h.len {
        let name_end: i64 = zero_from(h, at)
        let value_end: i64 = zero_from(h, name_end + 1)
        os_write_all(os_stderr(), h[at..name_end])
        os_write_str(os_stderr(), ": ")
        if name_end + 1 <= value_end { os_write_all(os_stderr(), h[name_end + 1..value_end]) }
        os_write_str(os_stderr(), "\n")
        mut at = value_end + 1
    }
    os_write_all(os_stdout(), hc_body(q))
    if hc_status(q) >= 200 && hc_status(q) < 300 { mut r = 0 }
    hc_free(c, q)
}
