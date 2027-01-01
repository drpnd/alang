// examples/mail/smtp_client.al: a program that writes a mail with MIME and
// hands it to a mail server (lib/mime.al, lib/smtp.al).
//
//   smtp_client HOST PORT MODE FROM TO SUBJECT [--attach FILE]... [--login USER PASSWORD]
//               [--token USER FILE] [--roots CA.pem] < TEXT
//
// MODE is plain (no encryption: for a server on this machine), starttls
// (ports 587 and 25) or tls (port 465).  TO is an address, or several with
// commas between them.  The text of the mail is the standard input, in
// UTF-8; the subject may be UTF-8 too.  The mail gets a Date and a
// Message-ID, its text goes as 7bit or quoted-printable, each --attach
// FILE as an attachment in base64.  The server's certificate is checked
// against the roots of the system, or those of --roots.  --token logs in
// with a bearer token of OAuth 2.0 that the file holds (OAUTHBEARER or
// XOAUTH2, as Gmail and Microsoft 365 want it); a token that the server
// refuses says "not sent: the server refused the token: ..." with the
// server's answer.  It prints "sent: CODE TEXT" and ends with 0, or
// "not sent: ..." and 1.
//
//   $ echo 'At one?' | ./smtp_client 127.0.0.1 2525 plain bob@example.org ann@example.org 'Lunch'
//   sent: 250 2.0.0 OK

import "lib/smtp.al"
import "lib/mime.al"
import "lib/os.al"

// All of the standard input.
fn read_all() (r: [u8]) {
    let b = make(Buf)
    buf_init(b, 4096)
    let part = make([u8], 4096)
    let n = os_read(os_stdin(), part)
    while n > 0 {
        buf_add(b, part[0..n])
        mut n = os_read(os_stdin(), part)
    }
    free(part)
    mut r = buf_view(b)
}

// The last part of a path: the name of the file.
fn base_name(path: string) (r: [u8]) {
    let p = str_bytes(path)
    let a = p.len
    while a > 0 && p[a - 1] != '/' { mut a = a - 1 }
    mut r = p[a..p.len]
}

// The domain of an address, for the Message-ID.
fn domain_of(addr: string) (r: string) {
    let p = str_bytes(addr)
    let at = 0
    for i in 0..p.len {
        if p[i] == '@' { mut at = i + 1 }
    }
    mut r = str_from(p[at..p.len])
    if at == 0 { mut r = "localhost" }
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len < 7 {
        os_eprintln("usage: smtp_client HOST PORT plain|starttls|tls FROM TO SUBJECT [--attach FILE]... [--login USER PASSWORD] [--token USER FILE] [--roots CA.pem] < TEXT")
        return
    }
    let mode = SMTP_PLAIN
    if str_eq(args[3], "starttls") { mut mode = SMTP_STARTTLS }
    if str_eq(args[3], "tls") { mut mode = SMTP_TLS }
    let port = 0
    for ch in str_bytes(args[2]) {
        mut port = port * 10 + ch - '0'
    }
    // the mail: its fields, its text, its attachments
    let w = mime_new()
    mime_set(w, "From", str_bytes(args[4]))
    mime_set(w, "To", str_bytes(args[5]))
    mime_set(w, "Subject", str_bytes(args[6]))
    mime_add_text(w, "plain", read_all())
    let user: string = 0
    let pass: string = 0
    let token: bool = false
    let roots: string = 0
    let i = 7
    while i < args.len {
        if str_eq(args[i], "--attach") && i + 1 < args.len {
            let data = os_read_file(args[i + 1])
            if g_os_err < 0 {
                os_eprintln("smtp_client: the file cannot be read")
                mut r = 1
                return
            }
            mime_add_file(w, "application/octet-stream", base_name(args[i + 1]), data)
            mut i = i + 1
        } else if str_eq(args[i], "--login") && i + 2 < args.len {
            mut user = args[i + 1]
            mut pass = args[i + 2]
            mut i = i + 2
        } else if str_eq(args[i], "--token") && i + 2 < args.len {
            // the token from a file, not from the command line that
            // other users of the machine may see; no line end behind it
            let t = os_read_file(args[i + 2])
            if g_os_err < 0 {
                os_eprintln("smtp_client: the file of the token cannot be read")
                mut r = 1
                return
            }
            let n = t.len
            while n > 0 && (t[n - 1] == '\n' || t[n - 1] == '\r' || t[n - 1] == ' ') { mut n = n - 1 }
            mut user = args[i + 1]
            mut pass = str_from(t[0..n])
            mut token = true
            mut i = i + 2
        } else if str_eq(args[i], "--roots") && i + 1 < args.len {
            mut roots = args[i + 1]
            mut i = i + 1
        }
        mut i = i + 1
    }
    let text = make(Buf)
    buf_init(text, 4096)
    mime_write(w, domain_of(args[4]), text)
    let cfg: *TlsConfig = 0
    if mode != SMTP_PLAIN {
        mut cfg = tls_config()
        if roots != 0 { tls_config_roots_file(cfg, roots) } else { tls_config_system_roots(cfg) }
    }
    let c = smtp_new(cfg, args[1], port, mode)
    if user != 0 && token {
        smtp_oauth(c, user, pass)
    } else if user != 0 {
        smtp_auth(c, user, pass)
    }
    let m = smtp_mail(c, args[4], args[5], buf_view(text))
    smtp_quit(c)
    // without coroutines: wait for the socket until the session is over
    while !smtp_closed(c) && smtp_wait(c, 30000) { }
    mut r = 1
    if smtp_ok(m) {
        print("sent: ")
        mut r = 0
    } else {
        print("not sent: ")
    }
    if smtp_code(m) < 0 && smtp_text(m).len > 0 {
        // why, with the server's words for a login it refused
        println(str_from(smtp_text(m)))
    } else if smtp_code(m) < 0 {
        println(g_smtp_err)
    } else {
        print(smtp_code(m))
        print(" ")
        println(str_from(smtp_text(m)))
    }
    smtp_free(c)
}
