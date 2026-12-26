// examples/mail/imap_client.al: a program that reads the mailboxes of a
// user at an IMAP server (lib/imap.al, lib/mime.al).
//
//   imap_client HOST PORT MODE USER PASSWORD COMMAND [--roots CA.pem]
//
// MODE is plain, starttls (143) or tls (993); the server's certificate is
// checked against the roots of the system, or those of --roots.  The
// commands:
//
//   list                     the mailboxes and their attributes
//   messages [BOX]           a line for each message: UID, flags, date, sender, subject
//   show BOX UID             the message: its fields and its text, decoded, and
//                            the names of its attachments
//   flag BOX UID +FLAG|-FLAG a flag added or taken away (\Seen, \Flagged, ...)
//   move BOX UID TO          the message into another mailbox
//   delete BOX UID           the message is gone (\Deleted and UID EXPUNGE)
//   create BOX               a new mailbox
//   watch BOX SECONDS        waits with IDLE and says when news come
//
//   $ ./imap_client 127.0.0.1 1143 plain ann 'ann password' messages
//   1 \Seen Fri, 26 Dec 2026 10:00:00 +0900 Bob <bob@example.org> Lunch
//
// It ends with 0, or with 1 when the server said no (the reason on the
// standard error).

import "lib/imap.al"
import "lib/mime.al"
import "lib/os.al"
import "lib/time.al"

let g_c: *Imap = 0

// Wait until the command m is done; false (and the reason) when the
// server did not take it.
fn run(m: *ImapCmd) (ok: bool) {
    while !imap_done(m) && imap_wait(g_c, 30000) { }
    mut ok = imap_ok(m)
    if !ok {
        print_err("imap_client: ")
        if imap_status(m) < 0 {
            os_eprintln(g_imap_err)
        } else {
            os_write_all(os_stderr(), imap_text(m))
            os_eprintln("")
        }
    }
}

fn print_err(s: string) {
    os_write_str(os_stderr(), s)
}

fn number(s: string) (r: i64) {
    mut r = 0
    for ch in str_bytes(s) {
        mut r = r * 10 + ch - '0'
    }
}

// A field of the header, decoded, on one line ("" when there is none).
fn field(h: *MailHead, name: string) {
    let b = make(Buf)
    buf_init(b, 128)
    mime_field(h, name, b)
    os_write_all(os_stdout(), buf_view(b))
    buf_free(b)
    free(b)
}

// The message UID of the selected mailbox: a new slice, empty when it
// could not be read.
fn fetch(uid: i64) (r: [u8]) {
    let f = imap_fetch(g_c, uid, 50000000)
    mut r = make([u8], 0)
    if run(f) {
        free(r)
        mut r = make([u8], imap_data(f).len)
        for i in 0..r.len {
            mut r[i] = imap_data(f)[i]
        }
    }
}

fn messages(box: string) (r: i64) {
    mut r = 1
    if !run(imap_examine(g_c, box)) { return }
    let s = imap_search(g_c, "ALL")
    if !run(s) { return }
    for uid in imap_uids(s) {
        let f = imap_fetch(g_c, uid, 50000000)
        if run(f) {
            let h = mail_head(imap_data(f), 1000)
            print(uid)
            print(" ")
            if imap_flags_of(f).len == 0 { print("-") } else { os_write_all(os_stdout(), imap_flags_of(f)) }
            print(" ")
            field(h, "date")
            print(" ")
            field(h, "from")
            print(" ")
            field(h, "subject")
            println("")
            mail_head_free(h)
        }
    }
    mut r = 0
}

fn show(box: string, uid: i64) (r: i64) {
    mut r = 1
    if !run(imap_examine(g_c, box)) { return }
    let msg = fetch(uid)
    if msg.len == 0 { return }
    let t = mime_parse(msg)
    let h = t.parts[0].head
    for name in ["From", "To", "Cc", "Date", "Subject"] {
        if mail_find(h, name, 0) >= 0 {
            print(name)
            print(": ")
            field(h, name)
            println("")
        }
    }
    println("")
    // the first part of plain text, in UTF-8; the attachments by name
    let shown = false
    let b = make(Buf)
    buf_init(b, 4096)
    for i in 0..t.count {
        let p = t.parts[i]
        if !shown && str_eq(str_from(p.type), "text/plain") && p.disposition != MIME_ATTACHMENT {
            buf_clear(b)
            if mime_text(t, i, b) >= 0 {
                // the lines with LF at their ends, as a terminal shows them
                let v = buf_view(b)
                let o = make(Buf)
                buf_init(o, v.len)
                for k in 0..v.len {
                    if !(v[k] == '\r' && k + 1 < v.len && v[k + 1] == '\n') { buf_byte(o, v[k]) }
                }
                os_write_all(os_stdout(), buf_view(o))
                buf_free(o)
                free(o)
                mut shown = true
            }
        } else if p.filename.len > 0 {
            buf_clear(b)
            let n = mime_body(t, i, b)
            print("[attachment ")
            os_write_all(os_stdout(), p.filename)
            print(", ")
            print(buf_len(b))
            println(" bytes]")
        }
    }
    buf_free(b)
    free(b)
    mime_free(t)
    free(msg)
    mut r = 0
}

fn watch(box: string, secs: i64) (r: i64) {
    mut r = 1
    if !run(imap_select(g_c, box)) { return }
    print(imap_exists(g_c))
    println(" messages")
    let idle = imap_idle(g_c)
    let until = time_now_ns() / 1000000 + secs * 1000
    let seen = imap_exists(g_c)
    while time_now_ns() / 1000000 < until && !imap_closed(g_c) {
        imap_wait(g_c, until - time_now_ns() / 1000000)
        if imap_news(g_c) > 0 && imap_exists(g_c) != seen {
            mut seen = imap_exists(g_c)
            print("now ")
            print(seen)
            println(" messages")
        }
    }
    imap_idle_done(g_c)
    run(idle)
    mut r = 0
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len < 7 {
        os_eprintln("usage: imap_client HOST PORT plain|starttls|tls USER PASSWORD list|messages|show|flag|move|delete|create|watch ... [--roots CA.pem]")
        return
    }
    let mode = IMAP_PLAIN
    if str_eq(args[3], "starttls") { mut mode = IMAP_STARTTLS }
    if str_eq(args[3], "tls") { mut mode = IMAP_TLS }
    // the arguments of the command, without --roots
    let words = make([string], args.len)
    let n = 0
    let roots: string = 0
    let i = 6
    while i < args.len {
        if str_eq(args[i], "--roots") && i + 1 < args.len {
            mut roots = args[i + 1]
            mut i = i + 1
        } else {
            mut words[n] = args[i]
            mut n = n + 1
        }
        mut i = i + 1
    }
    let cfg: *TlsConfig = 0
    if mode != IMAP_PLAIN {
        mut cfg = tls_config()
        if roots != 0 { tls_config_roots_file(cfg, roots) } else { tls_config_system_roots(cfg) }
    }
    mut g_c = imap_new(cfg, args[1], number(args[2]), mode)
    mut r = 1
    if !run(imap_login(g_c, args[4], args[5])) { return }
    let cmd = words[0]
    if str_eq(cmd, "list") {
        let l = imap_list(g_c, "", "*")
        if run(l) {
            for k in 0..imap_list_count(l) {
                os_write_all(os_stdout(), imap_list_name(l, k))
                print(" (")
                os_write_all(os_stdout(), imap_list_flags(l, k))
                println(")")
            }
            mut r = 0
        }
    } else if str_eq(cmd, "messages") {
        let box = "INBOX"
        if n > 1 { mut box = words[1] }
        mut r = messages(box)
    } else if str_eq(cmd, "show") && n > 2 {
        mut r = show(words[1], number(words[2]))
    } else if (str_eq(cmd, "flag") && n > 3) || (str_eq(cmd, "move") && n > 3) || (str_eq(cmd, "delete") && n > 2) {
        if run(imap_select(g_c, words[1])) {
            let uid = number(words[2])
            let m: *ImapCmd = 0
            if str_eq(cmd, "flag") {
                let f = str_bytes(words[3])
                let how = IMAP_ADD
                if f.len > 0 && f[0] == '-' { mut how = IMAP_REMOVE }
                let name = words[3]
                if f.len > 0 && (f[0] == '-' || f[0] == '+') { mut name = str_from(f[1..f.len]) }
                mut m = imap_flags(g_c, uid, how, name)
            } else if str_eq(cmd, "move") {
                mut m = imap_move(g_c, uid, words[3])
            } else {
                // \Deleted, then UID EXPUNGE of this message alone
                if run(imap_flags(g_c, uid, IMAP_ADD, "\\Deleted")) {
                    mut m = imap_command(g_c, str_cat("UID EXPUNGE ", str_of_int(uid)))
                }
            }
            if m != 0 && run(m) {
                println("done")
                mut r = 0
            }
        }
    } else if str_eq(cmd, "create") && n > 1 {
        let b = make(Buf)
        buf_init(b, 64)
        buf_str(b, "CREATE \"")
        buf_str(b, words[1])
        buf_str(b, "\"")
        if run(imap_command(g_c, str_from(buf_view(b)))) {
            println("done")
            mut r = 0
        }
    } else if str_eq(cmd, "watch") && n > 2 {
        mut r = watch(words[1], number(words[2]))
    } else {
        os_eprintln("imap_client: no such command, or too few words for it")
        mut r = 2
    }
    imap_logout(g_c)
    while !imap_closed(g_c) && imap_wait(g_c, 10000) { }
    imap_free(g_c)
}
