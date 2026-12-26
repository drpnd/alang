// examples/mail/smtp_server.al: a small mail server that takes mail for
// the users of an LDIF file and puts it into their mailboxes (lib/smtp.al,
// lib/mailbox.al, lib/ldap.al).
//
//   smtp_server USERS.ldif MAILROOT PORT [--listen ADDRESS] [--cert CHAIN.pem KEY.pem] [--mbox]
//
// It takes a message only for an address that is the mail of a user of
// USERS (so it relays nothing), and delivers it with its trace fields
// (Return-Path, Received) into the Maildir MAILROOT/UID of each user it is
// for, or with --mbox into the mbox file MAILROOT/UID.mbox.  With a
// certificate it offers STARTTLS.  Connections are served at once, a
// coroutine for each; it listens on 127.0.0.1 unless --listen says
// otherwise, and prints a line for each message it delivers.
//
//   $ ./smtp_server examples/mail/users.ldif /tmp/mail 2525 &
//   $ echo 'At one?' | ./smtp_client 127.0.0.1 2525 plain bob@example.org ann@example.org Lunch
//
// A real server wants more: a queue that tries again when a mailbox
// cannot be written, the checks of the sender (lib/mailauth.al), limits for
// each client, and port 25 with the MX record of the domain.

import "lib/smtp.al"
import "lib/spawn.al"
import "examples/mail/users.al"

let g_root: string = ""
let g_mbox: bool = false
let g_cfg: *TlsConfig = 0

// smtpd asks about every recipient: 1 for an address of a user.
fn local_rcpt(address: string) (r: i64) {
    mut r = 0
    let uid = users_uid_of(str_bytes(address))
    if uid != 0 {
        mut r = 1
        str_free(uid)
    }
}

// The message that s holds into the mailbox of each of its recipients:
// true when every one got it.
fn deliver(s: *Smtpd) (ok: bool) {
    mut ok = true
    // the trace fields, then the message as it came
    let text = make(Buf)
    buf_init(text, smtpd_data(s).len + 512)
    smtpd_received(s, text)
    buf_add(text, smtpd_data(s))
    for i in 0..smtpd_rcpt_count(s) {
        let uid = users_uid_of(smtpd_rcpt(s, i))
        if uid != 0 {
            let done = false
            if g_mbox {
                let dir = mb_join_str(g_root, uid)
                let path = str_cat(dir, ".mbox")
                mut done = mbox_append(path, MBOX_RD, smtpd_from(s), time_now_s(), buf_view(text)) == 0
                str_free(path)
                str_free(dir)
            } else {
                let path = users_maildir(g_root, str_bytes(uid))
                if maildir_make(path) == 0 {
                    let name = maildir_deliver(path, buf_view(text), "")
                    mut done = name != 0
                    if done { str_free(name) }
                }
                str_free(path)
            }
            print("delivered ")
            os_write_all(os_stdout(), smtpd_from(s))
            print(" -> ")
            print(uid)
            print(" (")
            print(smtpd_data(s).len)
            if done { println(" bytes)") } else { println(" bytes): FAILED") }
            if !done { mut ok = false }
            str_free(uid)
        }
    }
    buf_free(text)
    free(text)
}

// One connection, until the client leaves or says nothing for a minute.
coro conn(fd: i64) {
    let s = smtpd_open(fd, g_cfg, "localhost", 10485760)
    smtpd_on_rcpt(s, local_rcpt)
    let go = true
    while go {
        let k = smtpd_step(s)
        if k == SMTPD_MESSAGE {
            if deliver(s) {
                smtpd_accept(s)
            } else {
                smtpd_reject(s, 451, "4.3.0 a mailbox cannot be written now, try again later")
            }
        } else if k == SMTPD_CLOSED {
            mut go = false
        } else if smtpd_events(s) == 4 {
            io_wait_write(fd)
        } else if io_wait_read_for(fd, 60000) == 0 {
            mut go = false
        }
    }
    smtpd_close(s)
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
        os_eprintln("usage: smtp_server USERS.ldif MAILROOT PORT [--listen ADDRESS] [--cert CHAIN.pem KEY.pem] [--mbox]")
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
                os_eprintln("smtp_server: the certificate or its key cannot be read")
                return
            }
            mut i = i + 2
        } else if str_eq(args[i], "--mbox") {
            mut g_mbox = true
        }
        mut i = i + 1
    }
    let address = make(NetIp)
    if net_ip_parse(str_bytes(listen), address) < 0 {
        os_eprintln("smtp_server: that is no address")
        return
    }
    let sfd = net_listen_at(address, port, 64)
    if sfd < 0 {
        os_eprintln("smtp_server: cannot listen at this address and port")
        return
    }
    println("listening")
    let q = sched_new()
    sched_spawn(q, coro_new(listener, q, sfd))
    sched_run(q)
    mut r = 0
}
