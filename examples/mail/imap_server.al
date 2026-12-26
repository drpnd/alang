// examples/mail/imap_server.al: a small IMAP server for the mailboxes that
// smtp_server.al fills (lib/imapd.al), whose users log in with the
// passwords of an LDIF file, or of an LDAP server (lib/ldap.al).
//
//   imap_server USERS.ldif MAILROOT PORT [--listen ADDRESS] [--cert CHAIN.pem KEY.pem]
//               [--tls] [--ldap HOST PORT BASE [--ldap-starttls CA.pem]]
//
// A user's mailboxes are the Maildir MAILROOT/UID and its folders (INBOX,
// Sent, ...).  With a certificate it offers STARTTLS and takes passwords
// only after it; --tls is TLS from the first byte (port 993).  With
// --ldap the password is checked by a bind to the LDAP server as
// uid=NAME,BASE (ldap_server.al serves one), after StartTLS with the roots
// of CA.pem when --ldap-starttls says so (a server with a certificate
// takes no password without it), else against userPassword of USERS.  Connections are served at once, a coroutine for each; the
// waits, also for the LDAP server, are all in the body of the coroutine.
//
//   $ ./imap_server examples/mail/users.ldif /tmp/mail 1143 &
//   $ ./imap_client 127.0.0.1 1143 plain ann 'ann password' messages

import "lib/imapd.al"
import "lib/spawn.al"
import "examples/mail/users.al"

let g_root: string = ""
let g_cfg: *TlsConfig = 0
let g_tls: bool = false
let g_ldap_host: string = 0
let g_ldap_port: i64 = 0
let g_ldap_base: string = ""
let g_ldap_cfg: *TlsConfig = 0

// The DN of a user for the bind: uid=NAME,BASE, NAME with the escapes of a
// DN (a new string).
fn user_dn(user: [u8]) (r: string) {
    let b = make(Buf)
    buf_init(b, user.len + 64)
    buf_str(b, "uid=")
    for c in user {
        if c == ',' || c == '+' || c == '"' || c == '\\' || c == '<' || c == '>' || c == ';' || c == '=' {
            buf_byte(b, '\\')
        }
        buf_byte(b, c)
    }
    buf_byte(b, ',')
    buf_str(b, g_ldap_base)
    mut r = str_from(buf_view(b))
    buf_free(b)
    free(b)
}

// true for a name that can be a directory of MAILROOT.
fn name_ok(user: [u8]) (r: bool) {
    mut r = user.len > 0 && user.len < 64 && user[0] != '.'
    for c in user {
        if c == '/' || c < ' ' { mut r = false }
    }
}

coro conn(fd: i64) {
    let s = imapd_open(fd, g_cfg, "localhost")
    if g_tls { imapd_tls_now(s) }
    let go = true
    while go {
        let k = imapd_step(s)
        if k == IMAPD_LOGIN {
            let user = imapd_user(s)
            let ok = false
            if !name_ok(user) {
                mut ok = false
            } else if g_ldap_host != 0 {
                // a bind to the LDAP server, waited for here
                let mode = LDAP_PLAIN
                if g_ldap_cfg != 0 { mut mode = LDAP_STARTTLS }
                let c = ldap_new(g_ldap_cfg, g_ldap_host, g_ldap_port, mode)
                let dn = user_dn(user)
                let pw = str_from(imapd_password(s))
                let b = ldap_bind(c, dn, pw)
                ldap_unbind(c)
                ldap_step(c)
                let quiet = 0
                while !ldap_closed(c) && quiet < 3 {
                    let w = 0
                    if ldap_events(c) == 4 {
                        mut w = io_wait_write_for(ldap_fd(c), 10000)
                    } else {
                        mut w = io_wait_read_for(ldap_fd(c), 10000)
                    }
                    if w == 0 { mut quiet = quiet + 1 }
                    ldap_step(c)
                }
                mut ok = ldap_ok(b)
                ldap_free(c)
                str_free(dn)
                str_free(pw)
            } else {
                mut ok = users_check(user, imapd_password(s))
            }
            if ok {
                let root = users_maildir(g_root, user)
                imapd_allow(s, root)
                str_free(root)
            } else {
                imapd_deny(s)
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
    mut r = 2
    if args.len < 4 {
        os_eprintln("usage: imap_server USERS.ldif MAILROOT PORT [--listen ADDRESS] [--cert CHAIN.pem KEY.pem] [--tls] [--ldap HOST PORT BASE [--ldap-starttls CA.pem]]")
        return
    }
    mut r = 1
    if !users_load(args[1]) {
        os_eprintln(g_ldap_err)
        return
    }
    mut g_root = args[2]
    let port = users_number(args[3])
    let listen = "127.0.0.1"
    let i = 4
    while i < args.len {
        if str_eq(args[i], "--listen") && i + 1 < args.len {
            mut listen = args[i + 1]
            mut i = i + 1
        } else if str_eq(args[i], "--cert") && i + 2 < args.len {
            mut g_cfg = tls_config()
            if tls_config_files(g_cfg, args[i + 1], args[i + 2]) != 1 {
                os_eprintln("imap_server: the certificate or its key cannot be read")
                return
            }
            mut i = i + 2
        } else if str_eq(args[i], "--tls") {
            mut g_tls = true
        } else if str_eq(args[i], "--ldap") && i + 3 < args.len {
            mut g_ldap_host = args[i + 1]
            mut g_ldap_port = users_number(args[i + 2])
            mut g_ldap_base = args[i + 3]
            mut i = i + 3
        } else if str_eq(args[i], "--ldap-starttls") && i + 1 < args.len {
            mut g_ldap_cfg = tls_config()
            tls_config_roots_file(g_ldap_cfg, args[i + 1])
            mut i = i + 1
        }
        mut i = i + 1
    }
    if g_tls && g_cfg == 0 {
        os_eprintln("imap_server: --tls needs --cert")
        return
    }
    let address = make(NetIp)
    if net_ip_parse(str_bytes(listen), address) < 0 {
        os_eprintln("imap_server: that is no address")
        return
    }
    let sfd = net_listen_at(address, port, 64)
    if sfd < 0 {
        os_eprintln("imap_server: cannot listen at this address and port")
        return
    }
    println("listening")
    let q = sched_new()
    sched_spawn(q, coro_new(listener, q, sfd))
    sched_run(q)
    mut r = 0
}
