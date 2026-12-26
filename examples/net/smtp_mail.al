// examples/net/smtp_mail.al: mail (lib/smtp.al), a program that hands one
// message to a mail server, and a server that takes messages in and
// prints them.
//
//   smtp_mail send HOST PORT MODE FROM TO SUBJECT [USER PASSWORD]
//       MODE: plain (no encryption: for tests on this machine), starttls
//       (ports 587 and 25) or tls (port 465).  TO: one address, or
//       several with commas between them.  The text of the message is
//       read from the standard input.  With USER and PASSWORD it logs
//       in.  The server's certificate is checked against the roots of
//       the system.
//   smtp_mail serve PORT [CHAIN.pem KEY.pem]
//       Takes mail for anybody on 127.0.0.1 and prints each message;
//       with a certificate it offers STARTTLS.  It runs until it is
//       stopped, one connection after the other.
//
//   $ ./smtp_mail serve 2525 &
//   $ echo 'At one?' | ./smtp_mail send 127.0.0.1 2525 plain ann@example.org bob@example.net Lunch
//   sent: 250 2.0.0 OK
//
// A real server wants more than this: a Date and a Message-ID in the
// message (here the server that takes it is trusted to add them), and for
// mail to other domains the MX records of the domain, queues and retries,
// which lib/smtp.al does not have.

import "lib/smtp.al"
import "lib/os.al"

fn number(s: string) (r: i64) {
    mut r = 0
    for ch in str_bytes(s) {
        mut r = r * 10 + ch - '0'
    }
}

// All of the standard input.
fn read_all() (r: [u8]) {
    let b = make(Buf)
    buf_init(b, 4096)
    let part: [u8] = make([u8], 4096)
    let n: i64 = os_read(os_stdin(), part)
    while n > 0 {
        buf_add(b, part[0..n])
        mut n = os_read(os_stdin(), part)
    }
    free(part)
    mut r = buf_view(b)
}

fn send(args: [string]) (r: i64) {
    let mode: i64 = SMTP_PLAIN
    let cfg: *TlsConfig = 0
    mut r = 1
    if str_eq(args[4], "starttls") { mut mode = SMTP_STARTTLS }
    if str_eq(args[4], "tls") { mut mode = SMTP_TLS }
    if mode != SMTP_PLAIN {
        mut cfg = tls_config()
        tls_config_system_roots(cfg)
    }
    // the message: its header lines, an empty line, the text
    let text = make(Buf)
    buf_init(text, 4096)
    buf_str(text, "From: ")
    buf_str(text, args[5])
    buf_str(text, "\nTo: ")
    buf_str(text, args[6])
    buf_str(text, "\nSubject: ")
    buf_str(text, args[7])
    buf_str(text, "\n\n")
    buf_add(text, read_all())

    let c: *Smtp = smtp_new(cfg, args[2], number(args[3]), mode)
    if args.len > 9 { smtp_auth(c, args[8], args[9]) }
    let m: *SmtpMsg = smtp_mail(c, args[5], args[6], buf_view(text))
    smtp_quit(c)
    // without coroutines: wait for the socket until the session is over
    while !smtp_closed(c) && smtp_wait(c, 30000) { }
    if smtp_ok(m) {
        print("sent: ")
        mut r = 0
    } else {
        print("not sent: ")
    }
    if smtp_code(m) < 0 {
        // no answer of the server: why (-1 the connection ended, -3 the
        // server cannot be reached, ...)
        println(g_smtp_err)
    } else {
        print(smtp_code(m))
        print(" ")
        println(str_from(smtp_text(m)))
    }
    smtp_free(c)
}

fn serve(args: [string]) (r: i64) {
    let cfg: *TlsConfig = 0
    mut r = 1
    if args.len > 4 {
        mut cfg = tls_config()
        if tls_config_files(cfg, args[3], args[4]) != 1 {
            os_eprintln("smtp_mail: the certificate or its key cannot be read")
            return
        }
    }
    let sfd: i64 = net_listen(net_ipv4("127.0.0.1"), number(args[2]), 16)
    if sfd < 0 {
        os_eprintln("smtp_mail: cannot listen at this port")
        return
    }
    println("listening")
    while true {
        let w: bool = net_wait(sfd, 1, 1000)
        let fd: i64 = net_accept(sfd)
        if fd >= 0 {
            // one session: messages of at most 1 MiB, until the client
            // leaves or says nothing for a minute
            let s: *Smtpd = smtpd_open(fd, cfg, "localhost", 1048576)
            let open: bool = true
            while open {
                let k: i64 = smtpd_step(s)
                if k == SMTPD_MESSAGE {
                    print("--- from ")
                    print(str_from(smtpd_from(s)))
                    for i in 0..smtpd_rcpt_count(s) {
                        print(" to ")
                        print(str_from(smtpd_rcpt(s, i)))
                    }
                    println("")
                    os_write_all(os_stdout(), smtpd_data(s))
                    println("---")
                    smtpd_accept(s)
                } else if k == SMTPD_CLOSED {
                    mut open = false
                } else if !net_wait(smtpd_fd(s), smtpd_events(s), 60000) {
                    mut open = false
                }
            }
            smtpd_close(s)
        }
    }
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len >= 8 && str_eq(args[1], "send") {
        mut r = send(args)
    } else if args.len >= 3 && str_eq(args[1], "serve") {
        mut r = serve(args)
    } else {
        os_eprintln("usage: smtp_mail send HOST PORT plain|starttls|tls FROM TO SUBJECT [USER PASSWORD] < TEXT | smtp_mail serve PORT [CHAIN.pem KEY.pem]")
    }
}
