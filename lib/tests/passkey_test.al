// lib/tests/passkey_test.al: lib/passkey.al by commands on the standard
// input, one per line, for lib/tests/passkey_check.py.  Bytes are in hex
// ("-" for none), JSON too (it has spaces).  Each command prints one
// line:
//
//   rp ID ORIGIN VERIFY ATTEST    a new relying party (rp.verify and
//                                 rp.attestation), without passkeys: "ok"
//   origin ORIGIN                 another origin: "ok"
//   algs N...                     rp.algs: "ok"
//   roots PEM                     rp.roots: how many certificates
//   challenge KIND HEX USER       a challenge as if options of KIND
//                                 (register, login) had made it: "ok"
//   expire                        every challenge's time is over: "ok"
//   options register USER NAME    the JSON of the options (NAME in hex)
//   options login USER ALLOW      ALLOW: a credential ID, or "-"
//   register JSON                 passkey_register: "ok I ALG COUNT FLAGS
//                                 ATT AAGUID USER TRANSPORTS" (I: the
//                                 place of the passkey here), or "fail
//                                 CODE WHY"
//   login JSON                    passkey_login_read, then passkey_login
//                                 with the passkey of that id: "ok I COUNT
//                                 FLAGS", "fail CODE WHY", or "unknown"
//                                 when there is no such passkey here
//   keep I                        passkey_cred_put of passkey I, read back
//                                 by passkey_cred_read and put again:
//                                 "same" and the JSON, or "differs"
//   apple ID...                   passkey_apple_site

import "lib/passkey.al"
import "lib/str.al"

let g_in: [u8]
let g_at: i64 = 0
let g_rp: *PasskeyRp
let g_creds: [PasskeyCred]
let g_count: i64 = 0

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
    if c >= 'a' { mut r = c - 'a' + 10 }
}

fn bytes() (r: [u8]) {
    let w: [u8] = word()
    if w.len == 1 && w[0] == '-' { mut w = w[0..0] }
    mut r = make([u8], w.len / 2)
    for i in 0..r.len {
        mut r[i] = u8(digit(w[2 * i]) * 16 + digit(w[2 * i + 1]))
    }
}

fn is(w: [u8], s: string) (r: bool) {
    mut r = w.len == __str_len(s)
    for i in 0..w.len {
        if r && w[i] != __str_at(s, i) { mut r = false }
    }
}

fn num(w: [u8]) (r: i64) {
    mut r = 0
    let neg: bool = w.len > 0 && w[0] == '-'
    let i: i64 = 0
    if neg { mut i = 1 }
    while i < w.len {
        mut r = r * 10 + w[i] - '0'
        mut i = i + 1
    }
    if neg { mut r = -r }
}

fn hex(b: *Buf, p: [u8]) {
    if p.len == 0 { buf_byte(b, '-') }
    for i in 0..p.len {
        buf_hex(b, p[i], 2)
    }
}

fn say(b: *Buf) {
    buf_byte(b, 0)
    let s: string = b.ptr
    println(s)
    buf_clear(b)
}

fn fail(b: *Buf, code: i64) {
    buf_str(b, "fail ")
    buf_num(b, code)
    buf_byte(b, ' ')
    buf_str(b, g_rp.why)
    say(b)
}

// The passkey here whose credential ID is id, or -1.
fn find(id: [u8]) (r: i64) {
    mut r = -1
    for i in 0..g_count {
        if pk_same(g_creds[i].id, id) { mut r = i }
    }
}

fn register(b: *Buf, json: [u8]) {
    let c = make(PasskeyCred)
    let e: i64 = passkey_register(g_rp, json, c)
    if e != PK_OK {
        fail(b, e)
    } else {
        mut g_creds[g_count] = *c
        buf_str(b, "ok ")
        buf_num(b, g_count)
        buf_byte(b, ' ')
        buf_num(b, c.alg)
        buf_byte(b, ' ')
        buf_num(b, c.count)
        buf_byte(b, ' ')
        buf_num(b, c.flags)
        buf_byte(b, ' ')
        buf_num(b, c.attestation)
        buf_byte(b, ' ')
        hex(b, c.aaguid)
        buf_byte(b, ' ')
        hex(b, c.user)
        buf_byte(b, ' ')
        if __str_len(c.transports) == 0 {
            buf_byte(b, '-')
        } else {
            buf_str(b, c.transports)
        }
        say(b)
        mut g_count = g_count + 1
    }
    free(c)
}

fn login(b: *Buf, json: [u8]) {
    let a = make(PasskeyAssertion)
    let e: i64 = passkey_login_read(g_rp, json, a)
    if e != PK_OK {
        fail(b, e)
    } else {
        let i: i64 = find(a.id)
        if i < 0 {
            println("unknown")
        } else {
            mut e = passkey_login(g_rp, a, &g_creds[i])
            if e != PK_OK {
                fail(b, e)
            } else {
                buf_str(b, "ok ")
                buf_num(b, i)
                buf_byte(b, ' ')
                buf_num(b, g_creds[i].count)
                buf_byte(b, ' ')
                buf_num(b, g_creds[i].flags)
                say(b)
            }
        }
    }
    passkey_assertion_free(a)
    free(a)
}

fn keep(b: *Buf, i: i64) {
    let one = make(Buf)
    buf_init(one, 256)
    passkey_cred_put(one, &g_creds[i])
    let c = make(PasskeyCred)
    if !passkey_cred_read(buf_view(one), c) {
        println("differs: not read")
    } else {
        let two = make(Buf)
        buf_init(two, 256)
        passkey_cred_put(two, c)
        if pk_same(buf_view(one), buf_view(two)) {
            buf_str(b, "same ")
            buf_add(b, buf_view(one))
            say(b)
        } else {
            println("differs")
        }
        buf_free(two)
        free(two)
        passkey_cred_free(c)
    }
    free(c)
    buf_free(one)
    free(one)
}

// The next line of the standard input into g_in (up to its end), read
// as it comes, for a checker that answers each line: false at the end.
let g_buf: [u8]
let g_len: i64 = 0

fn next_line() (ok: bool) {
    // what is left of the line before moves to the front
    let from: i64 = g_at
    if from > g_len { mut from = g_len }
    for i in from..g_len {
        mut g_buf[i - from] = g_buf[i]
    }
    mut g_len = g_len - from
    mut g_at = 0
    mut ok = false
    let go: bool = true
    while go {
        let nl: bool = false
        for i in 0..g_len {
            if g_buf[i] == '\n' { mut nl = true }
        }
        if nl {
            mut go = false
            mut ok = true
        } else {
            let k: i64 = __os_read(0, g_buf.ptr + g_len, g_buf.len - g_len)
            if k > 0 {
                mut g_len = g_len + k
            } else {
                mut go = false
                mut ok = g_len > 0
            }
        }
    }
    mut g_in = g_buf[0..g_len]
}

fn main() (r: i64) {
    mut g_buf = make([u8], 1 << 24)
    mut g_creds = make([PasskeyCred], 1000)
    mut g_rp = passkey_rp("example.org", "Example", "https://example.org")
    let b = make(Buf)
    buf_init(b, 4096)
    while next_line() {
        let c: [u8] = word()
        if is(c, "rp") {
            let id: string = str_from(word())
            let origin: string = str_from(word())
            let v: i64 = num(word())
            let att: i64 = num(word())
            mut g_rp = passkey_rp(id, "Example", origin)
            mut g_rp.verify = v
            mut g_rp.attestation = att
            for i in 0..g_count {
                passkey_cred_free(&g_creds[i])
            }
            mut g_count = 0
            println("ok")
        } else if is(c, "origin") {
            println(passkey_rp_origin(g_rp, str_from(word())))
        } else if is(c, "algs") {
            let list: [i64] = make([i64], 8)
            let m: i64 = 0
            let w: [u8] = word()
            while w.len > 0 && m < 8 {
                mut list[m] = num(w)
                mut m = m + 1
                mut w = word()
            }
            mut g_rp.algs = list[0..m]
            println("ok")
        } else if is(c, "roots") {
            let pem: [u8] = bytes()
            mut g_rp.roots = x509_store()
            println(x509_store_pem(g_rp.roots, pem))
        } else if is(c, "challenge") {
            let kind: [u8] = word()
            let ch: [u8] = bytes()
            let user: [u8] = bytes()
            let want: i64 = PK_REGISTER
            if is(kind, "login") { mut want = PK_LOGIN }
            // the challenge of a test, of any length, in place of the one
            // that was made
            let made: [u8] = pk_pending_add(g_rp, want, user)
            for i in 0..g_rp.pending.len {
                let p: *PasskeyPending = &g_rp.pending[i]
                if p.kind != 0 && p.challenge.ptr == made.ptr {
                    free(p.challenge)
                    mut p.challenge = ch
                }
            }
            println("ok")
        } else if is(c, "expire") {
            for i in 0..g_rp.pending.len {
                mut g_rp.pending[i].until = 0
            }
            println("ok")
        } else if is(c, "options") {
            let kind: [u8] = word()
            let user: [u8] = bytes()
            if is(kind, "register") {
                let name: string = str_from(bytes())
                let none: [[u8]] = make([[u8]], g_count)
                for i in 0..g_count {
                    mut none[i] = g_creds[i].id
                }
                if passkey_register_options(g_rp, b, user, name, "Ann Example", none) != 0 {
                    buf_str(b, "fail")
                }
            } else {
                let allow: [u8] = bytes()
                let list: [[u8]] = make([[u8]], 1)
                mut list[0] = allow
                if allow.len == 0 { mut list = list[0..0] }
                if passkey_login_options(g_rp, b, user, list) != 0 {
                    buf_str(b, "fail")
                }
            }
            say(b)
        } else if is(c, "register") {
            register(b, bytes())
        } else if is(c, "login") {
            login(b, bytes())
        } else if is(c, "keep") {
            keep(b, num(word()))
        } else if is(c, "apple") {
            let apps: [string] = make([string], 4)
            let m: i64 = 0
            let w: [u8] = word()
            while w.len > 0 && m < 4 {
                mut apps[m] = str_from(w)
                mut m = m + 1
                mut w = word()
            }
            passkey_apple_site(b, apps[0..m])
            say(b)
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
