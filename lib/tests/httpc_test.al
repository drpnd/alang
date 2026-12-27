// lib/tests/httpc_test.al: lib/httpc.al by commands on the standard input,
// one per line, for lib/tests/httpc_check.py:
//
//   new PORT WANT ROOTS     a client of localhost:PORT over TLS, the roots of
//                           the file ROOTS; WANT 3 either protocol, 1
//                           HTTP/1.1, 2 HTTP/2
//   plain PORT WANT         the same over plain TCP
//   req METHOD PATH BODY [NAME VALUE]...   a request (BODY in hex, "-" for
//                           none; a header value "-" for empty)
//   wait                    wait (hc_wait) until every request is done, and
//                           print one line for each, in their order:
//                           NUMBER STATUS ERROR LENGTH FNV X-ECHO X-LENGTH
//                           (FNV: FNV-1a of 64 bits of the body, in hex)
//   cowait                  the same, waiting in a coroutine (io_wait_read,
//                           io_wait_write, hc_step)
//   ping                    hc_ping, then "pong N" when it is answered
//   proto                   the protocol of the connection: 1 or 2
//   close                   hc_close
//   world HOST PATH         GET https://HOST/PATH with the system's roots:
//                           PROTOCOL STATUS LENGTH
//   apns DEVICE             a push to the device in Apple's sandbox, with a
//                           token of ES256 from APNS_KEY_FILE (the .p8),
//                           APNS_KEY_ID, APNS_TEAM_ID; to APNS_TOPIC; no
//                           key: no token.  STATUS BODY
//   token KEYFILE KID TEAM  the token of ES256 that apns sends

import "lib/httpc.al"
import "lib/os.al"
import "lib/str.al"

let g_in: [u8]
let g_at: i64 = 0

fn word() (r: [u8]) {
    while g_at < g_in.len && g_in[g_at] == ' ' {
        mut g_at = g_at + 1
    }
    let start: i64 = g_at
    while g_at < g_in.len && g_in[g_at] != ' ' && g_in[g_at] != '\n' {
        mut g_at = g_at + 1
    }
    mut r = g_in[start..g_at]
}

fn digit(c: i64) (r: i64) {
    mut r = c - '0'
    if c >= 'a' { mut r = c - 87 }
}

fn bytes() (r: [u8]) {
    let w: [u8] = word()
    mut r = make([u8], w.len / 2)
    for i in 0..r.len {
        mut r[i] = digit(w[2 * i]) * 16 + digit(w[2 * i + 1])
    }
}

fn line(p: [u8]) (r: i64) {
    let out: [u8] = make([u8], p.len * 2 + 2)
    for i in 0..p.len {
        let v: i64 = p[i]
        mut out[i * 2] = (v >> 4) + 48 + ((v >> 4) / 10) * 39
        mut out[i * 2 + 1] = (v & 15) + 48 + ((v & 15) / 10) * 39
    }
    __print_str_ln(out.ptr)
    free(out)
    mut r = 0
}

fn is(w: [u8], s: string) (r: bool) {
    mut r = w.len == __str_len(s)
    for i in 0..w.len {
        if r && w[i] != __str_at(s, i) { mut r = false }
    }
}

let g_c: *Hc = 0
let g_reqs: [*HcReq]
let g_n: i64 = 0
let g_done: i64 = 0

fn num() (r: i64) {
    let w: [u8] = word()
    mut r = 0
    for i in 0..w.len {
        mut r = r * 10 + w[i] - '0'
    }
}

fn hex16(v: i64) (r: string) {
    let b: [u8] = make([u8], 16)
    for i in 0..16 {
        let d: i64 = (v >> (60 - 4 * i)) & 15
        if d < 10 { mut b[i] = u8(48 + d) } else { mut b[i] = u8(87 + d) }
    }
    mut r = str_from(b)
    free(b)
}

fn all_done() (r: bool) {
    mut r = true
    for i in g_done..g_n {
        if !hc_done(g_reqs[i]) { mut r = false }
    }
}

fn report() (r: i64) {
    for i in g_done..g_n {
        let q: *HcReq = g_reqs[i]
        let body: [u8] = hc_body(q)
        // FNV-1a, 64 bits
        let h: i64 = 0xcbf29ce484222325
        for k in 0..body.len {
            mut h = (h ^ body[k]) * 0x100000001b3
        }
        print(i)
        print(" ")
        print(hc_status(q))
        print(" ")
        print(hc_error(q))
        print(" ")
        print(body.len)
        print(" ")
        __print_str(hex16(h))
        let echo: [u8] = hc_get(q, "x-echo")
        let len: [u8] = hc_get(q, "x-length")
        print(" ")
        if echo.len > 0 { __print_str(str_from(echo)) } else { print("-") }
        print(" ")
        if len.len > 0 { __print_str_ln(str_from(len)) } else { println("-") }
        hc_free(g_c, q)
    }
    mut g_done = g_n
    mut r = 0
}

// base64url without padding.
fn b64url(p: [u8], out: *Buf) (r: i64) {
    let t: string = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    mut r = 0
    let i: i64 = 0
    while i < p.len {
        let v: i64 = p[i] << 16
        if i + 1 < p.len { mut v = v | (p[i + 1] << 8) }
        if i + 2 < p.len { mut v = v | p[i + 2] }
        let n: i64 = 4
        if i + 1 >= p.len { mut n = 2 }
        if i + 2 >= p.len && i + 1 < p.len { mut n = 3 }
        for k in 0..n {
            mut r = buf_byte(out, str_at(t, (v >> (18 - 6 * k)) & 63))
        }
        mut i = i + 3
    }
}

// The token of APNs: ES256 of the header and the claims (RFC 7519), with
// the key of the PEM file (PKCS #8, as Apple gives it).
fn apns_token(keyfile: string, kid: string, team: string) (r: string) {
    mut r = ""
    let pem: [u8] = os_read_file(keyfile)
    let der: *Buf = make(Buf)
    let e: i64 = buf_init(der, 1024)
    let d: [u8] = make([u8], 32)
    if tls_pem(pem, 0, der) < 0 || tls_ec_key(buf_view(der), d.ptr) == 0 {
        os_eprintln("apns: no key of P-256 in the file")
        return
    }
    let tok: *Buf = make(Buf)
    mut e = buf_init(tok, 512)
    mut e = b64url(str_bytes(str_cat(str_cat("{\"alg\":\"ES256\",\"kid\":\"", kid), "\"}")), tok)
    mut e = buf_byte(tok, '.')
    let now: i64 = __time_ns() / 1000000000
    mut e = b64url(str_bytes(str_cat(str_cat(str_cat(str_cat("{\"iss\":\"", team), "\",\"iat\":"), str_of_int(now)), "}")), tok)
    let h: [u8] = make([u8], 32)
    mut e = sha256(buf_view(tok), h)
    let sig: [u8] = make([u8], 64)
    mut e = p256_sign(sig, d, h)
    mut e = buf_byte(tok, '.')
    mut e = b64url(sig, tok)
    mut r = str_from(buf_view(tok))
}

coro drive(c: *Hc) (r: stream<i32>) {
    let guard: i64 = 0
    while !all_done() && guard < 100000 {
        if hc_fd(c) < 0 {
            let e: i64 = hc_step(c)
        } else {
            if hc_events(c) == 4 { let e: i64 = io_wait_write(hc_fd(c)) } else { let e: i64 = io_wait_read(hc_fd(c)) }
            let e: i64 = hc_step(c)
        }
        mut guard = guard + 1
    }
    yield 0
}

fn main() (r: i64) {
    let cap: i64 = 1 << 24
    mut g_in = make([u8], cap)
    let n: i64 = 0
    let k: i64 = 1
    while k > 0 && n < cap {
        mut k = os_read(0, g_in[n..cap])
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
    mut g_reqs = make([*HcReq], 4096)
    let e: i64 = 0
    while g_at < g_in.len {
        let c: [u8] = word()
        if is(c, "new") || is(c, "plain") {
            let port: i64 = num()
            let want: i64 = num()
            let cfg: *TlsConfig = 0
            if is(c, "new") {
                mut cfg = tls_config()
                let roots: [u8] = word()
                mut e = tls_config_roots_file(cfg, str_from(roots))
            }
            mut g_c = hc_new(cfg, "localhost", port)
            mut e = hc_protocols(g_c, want)
        }
        if is(c, "req") {
            let method: string = str_from(word())
            let path: string = str_from(word())
            let body: [u8] = bytes()
            let q: *HcReq = hc_request(g_c, method, path)
            while g_at < g_in.len && g_in[g_at] != '\n' {
                let name: [u8] = word()
                let value: [u8] = word()
                if name.len > 0 {
                    if value.len == 1 && value[0] == '-' { mut value = value[0..0] }
                    hc_add(q, str_from(name), str_from(value))
                }
            }
            mut g_reqs[g_n] = q
            mut g_n = g_n + 1
            mut e = hc_send(g_c, q, body)
        }
        if is(c, "wait") {
            let guard: i64 = 0
            while !all_done() && guard < 1000 {
                let x: bool = hc_wait(g_c, 1000)
                mut guard = guard + 1
            }
            mut e = report()
        }
        if is(c, "cowait") {
            let s: i64 = sched_new()
            sched_spawn(s, coro_new(drive, g_c))
            sched_run(s)
            mut e = report()
        }
        if is(c, "ping") {
            let before: i64 = hc_pings(g_c)
            mut e = hc_ping(g_c)
            let guard: i64 = 0
            while hc_pings(g_c) == before && guard < 50 {
                let x: bool = hc_wait(g_c, 100)
                mut guard = guard + 1
            }
            print("pong ")
            println(hc_pings(g_c) - before)
        }
        if is(c, "proto") {
            println(hc_protocol(g_c))
        }
        if is(c, "close") {
            mut e = hc_close(g_c)
        }
        if is(c, "world") {
            let cfg: *TlsConfig = tls_config()
            mut e = tls_config_system_roots(cfg)
            let host: string = str_from(word())
            let path: string = str_from(word())
            let w: *Hc = hc_new(cfg, host, 443)
            let q: *HcReq = hc_request(w, "GET", path)
            hc_add(q, "user-agent", "alang-httpc-test")
            mut e = hc_send(w, q, str_bytes(""))
            while !hc_done(q) && hc_wait(w, 10000) { }
            print(hc_protocol(w))
            print(" ")
            print(hc_status(q))
            print(" ")
            println(hc_body(q).len)
        }
        if is(c, "token") {
            let keyfile: string = str_from(word())
            let kid: string = str_from(word())
            let team: string = str_from(word())
            __print_str_ln(apns_token(keyfile, kid, team))
        }
        if is(c, "token") {
            let keyfile: string = str_from(word())
            let kid: string = str_from(word())
            let team: string = str_from(word())
            __print_str_ln(apns_token(keyfile, kid, team))
        }
        if is(c, "apns") {
            let device: string = str_from(word())
            let cfg: *TlsConfig = tls_config()
            mut e = tls_config_system_roots(cfg)
            let w: *Hc = hc_new(cfg, "api.sandbox.push.apple.com", 443)
            mut e = hc_protocols(w, 2)
            let q: *HcReq = hc_request(w, "POST", str_cat("/3/device/", device))
            let keyfile: string = os_env("APNS_KEY_FILE")
            if str_len(keyfile) > 0 {
                let tok: string = apns_token(keyfile, os_env("APNS_KEY_ID"), os_env("APNS_TEAM_ID"))
                hc_add(q, "authorization", str_cat("bearer ", tok))
            }
            let topic: string = os_env("APNS_TOPIC")
            if str_len(topic) == 0 { mut topic = "com.example.alang" }
            hc_add(q, "apns-topic", topic)
            hc_add(q, "apns-push-type", "background")
            hc_add(q, "apns-priority", "5")
            mut e = hc_send(w, q, str_bytes("{\"aps\":{\"content-available\":1}}"))
            while !hc_done(q) && hc_wait(w, 10000) { }
            print(hc_status(q))
            print(" ")
            __print_str_ln(str_from(hc_body(q)))
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
