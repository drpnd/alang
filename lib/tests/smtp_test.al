// The test program of lib/smtp.al, which lib/tests/smtp_check.py drives.
//
//   smtp_test send HOST PORT MODE ROOTS USER PASS FROM TO FILE [FROM TO FILE]...
//       The client: every FILE as a message from FROM to TO (addresses
//       with commas), then QUIT.  MODE is plain, starttls or tls; ROOTS a
//       PEM file of the roots it trusts (- for none); USER and PASS a
//       login (- for none), PASS token:TOKEN one by a token (smtp_oauth).
//       One line for each message:
//       "ok CODE TAKEN TEXT" or "failed CODE TEXT", and at the end
//       "error WHY" when the connection failed.  On the standard error
//       "last CODE TEXT" (smtp_last, smtp_last_text) and "size N"
//       (smtp_size).
//   smtp_test serve PORT COUNT CHAIN KEY [auth] [tls]
//       The server on 127.0.0.1: COUNT connections, one after the other.
//       CHAIN and KEY are the PEM files of its certificate (- for none);
//       auth: mail only after a login (user "user", password "secret");
//       tls: TLS from the first byte; token: logins by a token
//       (smtpd_on_token), user "user" with the token "tok-en.1" or one of
//       2000 bytes or more that starts with "ya29.", and mail only after
//       one.  A recipient that starts with "no"
//       is refused; a message whose text has "REFUSE" gets 550, one with
//       "LATER" 451.  For each message it prints
//       "message FROM RCPT,RCPT BYTES" and the text, then "end", then
//       "received " and its trace fields (smtpd_received) on one line.

import "lib/smtp.al"
import "lib/os.al"

fn number(s: string) (r: i64) {
    let p: [u8] = str_bytes(s)
    mut r = 0
    for i in 0..p.len {
        mut r = r * 10 + p[i] - '0'
    }
}

fn put(s: string) {
    let n: i64 = os_write_str(1, s)
}

fn put_bytes(b: [u8]) {
    let n: i64 = os_write_all(1, b)
}

fn put_num(v: i64) {
    let b = make(Buf)
    let e: i64 = buf_init(b, 32)
    mut e = buf_num(b, v)
    put_bytes(buf_view(b))
    buf_free(b)
    free(b)
}

// The text of an answer on one line: its line breaks as " | ".
fn put_line(b: [u8]) {
    let o = make(Buf)
    let e: i64 = buf_init(o, b.len + 16)
    for i in 0..b.len {
        if b[i] == '\n' {
            mut e = buf_str(o, " | ")
        } else {
            mut e = buf_byte(o, b[i])
        }
    }
    put_bytes(buf_view(o))
    buf_free(o)
    free(o)
}

fn send(args: [string]) (r: i64) {
    let mode: i64 = SMTP_PLAIN
    if str_eq(args[4], "starttls") { mut mode = SMTP_STARTTLS }
    if str_eq(args[4], "tls") { mut mode = SMTP_TLS }
    let cfg: *TlsConfig = 0
    if !str_eq(args[5], "-") {
        mut cfg = tls_config()
        let n: i64 = tls_config_roots_file(cfg, args[5])
    }
    let c: *Smtp = smtp_new(cfg, args[2], number(args[3]), mode)
    smtp_hello(c, "client.test")
    if str_starts(args[7], "token:") {
        let t: [u8] = str_bytes(args[7])
        smtp_oauth(c, args[6], str_from(t[6..t.len]))
    } else if !str_eq(args[6], "-") {
        smtp_auth(c, args[6], args[7])
    }
    let msgs: [i64] = make([i64], 16)
    let count: i64 = 0
    let k: i64 = 8
    while k + 2 < args.len && count < 16 {
        let text: [u8] = os_read_file(args[k + 2])
        let m: *SmtpMsg = smtp_mail(c, args[k], args[k + 1], text)
        mut msgs[count] = i64(m)
        mut count = count + 1
        mut k = k + 3
    }
    smtp_quit(c)
    let turns: i64 = 0
    while !smtp_closed(c) && turns < 2000 {
        let w: bool = smtp_wait(c, 5000)
        mut turns = turns + 1
    }
    mut r = 0
    for i in 0..count {
        let m: *SmtpMsg = msgs[i]
        if smtp_ok(m) {
            put("ok ")
            put_num(smtp_code(m))
            put(" ")
            put_num(smtp_taken(m))
        } else {
            put("failed ")
            put_num(smtp_code(m))
            mut r = 1
        }
        put(" ")
        put_line(smtp_text(m))
        put("\n")
    }
    if !smtp_closed(c) {
        put("error the client did not finish\n")
        mut r = 2
    }
    let e: i64 = os_write_str(2, "last ")
    let b = make(Buf)
    mut e = buf_init(b, 64)
    mut e = buf_num(b, smtp_last(c))
    mut e = buf_byte(b, ' ')
    for ch in smtp_last_text(c) {
        if ch == '\n' { mut e = buf_str(b, " | ") } else { mut e = buf_byte(b, ch) }
    }
    mut e = buf_str(b, "\nsize ")
    mut e = buf_num(b, smtp_size(c))
    mut e = buf_byte(b, '\n')
    mut e = os_write_all(2, buf_view(b))
    buf_free(b)
    free(b)
    smtp_free(c)
}

fn rcpt_ok(a: string) (r: i64) {
    mut r = 1
    if str_starts(a, "no") { mut r = 0 }
}

fn login_ok(user: string, pass: string) (r: i64) {
    mut r = 0
    if str_eq(user, "user") && str_eq(pass, "secret") { mut r = 1 }
}

fn token_ok(user: string, token: string) (r: i64) {
    mut r = 0
    if str_eq(user, "user") && (str_eq(token, "tok-en.1") || (str_starts(token, "ya29.") && str_len(token) >= 2000)) { mut r = 1 }
}

fn has(text: [u8], w: string) (r: bool) {
    let n: i64 = __str_len(w)
    mut r = false
    let i: i64 = 0
    while !r && i + n <= text.len {
        let same: bool = true
        for k in 0..n {
            if text[i + k] != __byte_load(w, k) { mut same = false }
        }
        if same { mut r = true }
        mut i = i + 1
    }
}

fn serve(args: [string]) (r: i64) {
    let port: i64 = number(args[2])
    let count: i64 = number(args[3])
    let cfg: *TlsConfig = 0
    if !str_eq(args[4], "-") {
        mut cfg = tls_config()
        if tls_config_files(cfg, args[4], args[5]) != 1 {
            put("error the certificate\n")
            mut r = 1
            return
        }
    }
    let auth: bool = false
    let tls_first: bool = false
    let tokens: bool = false
    for i in 6..args.len {
        if str_eq(args[i], "auth") { mut auth = true }
        if str_eq(args[i], "tls") { mut tls_first = true }
        if str_eq(args[i], "token") { mut tokens = true }
    }
    let sfd: i64 = net_listen(net_ipv4("127.0.0.1"), port, 16)
    if sfd < 0 {
        put("error listen\n")
        mut r = 1
        return
    }
    put("listening\n")
    let served: i64 = 0
    while served < count {
        let w: bool = net_wait(sfd, 1, 20000)
        let fd: i64 = net_accept(sfd)
        if fd >= 0 {
            let s: *Smtpd = smtpd_open(fd, cfg, "server.test", 20000)
            smtpd_on_rcpt(s, rcpt_ok)
            if tokens {
                smtpd_on_token(s, token_ok, true)
            } else if auth {
                smtpd_on_auth(s, login_ok, true)
            } else {
                smtpd_on_auth(s, login_ok, false)
            }
            if tls_first { let e: i64 = smtpd_tls_now(s) }
            let go: bool = true
            let idle: i64 = 0
            while go && idle < 4 {
                let k: i64 = smtpd_step(s)
                if k == SMTPD_MESSAGE {
                    put("message ")
                    put_bytes(smtpd_from(s))
                    put(" ")
                    for i in 0..smtpd_rcpt_count(s) {
                        if i > 0 { put(",") }
                        put_bytes(smtpd_rcpt(s, i))
                    }
                    put(" ")
                    put_num(smtpd_data(s).len)
                    put("\n")
                    put_bytes(smtpd_data(s))
                    put("end\n")
                    let tr = make(Buf)
                    let e0: i64 = buf_init(tr, 256)
                    let e1: i64 = smtpd_received(s, tr)
                    put("received ")
                    put_line(buf_view(tr))
                    put("\n")
                    buf_free(tr)
                    free(tr)
                    if has(smtpd_data(s), "REFUSE") {
                        let e: i64 = smtpd_reject(s, 550, "5.7.1 this text is not taken")
                    } else if has(smtpd_data(s), "LATER") {
                        let e: i64 = smtpd_reject(s, 451, "4.3.0 try again later")
                    } else {
                        let e: i64 = smtpd_accept(s)
                    }
                } else if k == SMTPD_CLOSED {
                    mut go = false
                } else if net_wait(smtpd_fd(s), smtpd_events(s), 5000) { mut idle = 0 } else { mut idle = idle + 1 }
            }
            let e: i64 = smtpd_close(s)
            mut served = served + 1
            put("closed\n")
        }
    }
    mut r = net_close(sfd)
    mut r = 0
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len > 9 && str_eq(args[1], "send") { mut r = send(args) }
    if args.len > 5 && str_eq(args[1], "serve") { mut r = serve(args) }
}
