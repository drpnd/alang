// The test server of lib/imapd.al, which lib/tests/imapd_check.py drives.
//
//   imapd_test MODE PORT ROOT [CHAIN.pem KEY.pem]
//
// MODE: plain (no TLS, passwords in plain text), starttls (STARTTLS with
// the certificate, passwords only after it) or tls (TLS from the first
// byte).  It serves many connections at once, a coroutine for each, on
// 127.0.0.1, until it is stopped; it prints "listening" when it is ready.
// The users: ann with the password "secret" and bob with "pass word", whose
// Maildirs are ROOT/ann and ROOT/bob; logins by a token are taken too
// (imapd_tokens), the tokens "ann-token" and "bob-token".

import "lib/imapd.al"
import "lib/spawn.al"

let g_cfg: *TlsConfig = 0
let g_tls: bool = false
let g_root: string = ""

fn same(a: [u8], b: string) (r: bool) {
    mut r = a.len == str_len(b)
    for i in 0..a.len {
        if r && a[i] != str_at(b, i) { mut r = false }
    }
}

// The Maildir of a user whose password (or token) is right, or 0.
fn user_root(user: [u8], pass: [u8], token: bool) (r: string) {
    mut r = 0
    let ok = (same(user, "ann") && same(pass, "secret")) || (same(user, "bob") && same(pass, "pass word"))
    if token { mut ok = (same(user, "ann") && same(pass, "ann-token")) || (same(user, "bob") && same(pass, "bob-token")) }
    if ok { mut r = mb_join(g_root, user) }
}

coro conn(fd: i64) {
    let s = imapd_open(fd, g_cfg, "localhost")
    if g_tls { imapd_tls_now(s) }
    imapd_tokens(s, true)
    let go = true
    while go {
        let k = imapd_step(s)
        if k == IMAPD_LOGIN {
            let root = user_root(imapd_user(s), imapd_password(s), imapd_by_token(s))
            if root == 0 {
                imapd_deny(s)
            } else {
                imapd_allow(s, root)
                str_free(root)
            }
        } else if k == IMAPD_CLOSED {
            mut go = false
        } else if imapd_events(s) == 4 {
            io_wait_write(fd)
        } else {
            io_wait_read_for(fd, imapd_due(s))
        }
    }
    imapd_close(s)
}

coro listener(q: i64, sfd: i64) {
    while true {
        io_wait_read(sfd)
        let fd = net_accept(sfd)
        while fd >= 0 {
            spawn(q, coro_new(conn, fd))
            mut fd = net_accept(sfd)
        }
    }
}

fn main(args: [string]) (r: i64) {
    mut r = 1
    if args.len < 4 {
        os_eprintln("usage: imapd_test plain|starttls|tls PORT ROOT [CHAIN.pem KEY.pem]")
        return
    }
    let port = 0
    for ch in str_bytes(args[2]) {
        mut port = port * 10 + ch - '0'
    }
    mut g_root = args[3]
    if !str_eq(args[1], "plain") {
        mut g_cfg = tls_config()
        if args.len < 6 || tls_config_files(g_cfg, args[4], args[5]) != 1 {
            os_eprintln("imapd_test: the certificate or its key cannot be read")
            return
        }
        mut g_tls = str_eq(args[1], "tls")
    }
    let sfd = net_listen(net_ipv4("127.0.0.1"), port, 64)
    if sfd < 0 {
        os_eprintln("imapd_test: cannot listen at this port")
        return
    }
    println("listening")
    let q = sched_new()
    sched_spawn(q, coro_new(listener, q, sfd))
    sched_run(q)
    mut r = 0
}
