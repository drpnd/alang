// lib/tests/mailtext_test.al: lib/mailtext.al by commands on the standard
// input, for lib/tests/mailtext_check.py.  Bytes are in hex ("-" for
// none); every command prints one line.
//
//   read HEX MAX        mailtext_read of the message: its fields as a JSON object
//   html HEX            mailtext_html: the text in hex
//   tidy HEX            mailtext_tidy: the text in hex
//   unquote HEX         mailtext_unquote: "LINES BODY QUOTE", the two in hex
//   key HEX             mailtext_subject_key: "FORWARD KEY" (0 or 1, hex)
//   date HEX            mailtext_date: "TIME ZONE"
//   day HEX             mailtext_day: the days, or -1
//   putday DAYS         mailtext_put_day and mailtext_weekday: "2026-12-24 Thursday"
//   puttime TIME ZONE   mailtext_put_time: "2026-12-24 10:05"
//   fit HEX MAX         mailtext_fit: the bytes that stay
//   line HEX            mailtext_line: the line in hex

import "lib/mailtext.al"
import "lib/json.al"
import "lib/os.al"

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
    if c >= 'a' { mut r = c - 'a' + 10 }
}

// The bytes of a word in hex, a new slice.
fn unhex() (r: [u8]) {
    let w: [u8] = word()
    let n: i64 = w.len / 2
    if w.len == 1 && w[0] == '-' { mut n = 0 }
    let t: [u8] = make([u8], n + 1)
    for i in 0..n {
        mut t[i] = u8(digit(w[2 * i]) * 16 + digit(w[2 * i + 1]))
    }
    mut r = t[0..n]
}

fn num() (r: i64) {
    let w: [u8] = word()
    let neg: bool = w.len > 0 && w[0] == '-'
    mut r = 0
    for c in w {
        if c >= '0' && c <= '9' { mut r = r * 10 + c - '0' }
    }
    if neg { mut r = 0 - r }
}

fn hex(b: *Buf, p: [u8]) {
    if p.len == 0 { buf_byte(b, '-') }
    for c in p {
        buf_hex(b, c, 2)
    }
}

fn is(w: [u8], s: string) (r: bool) {
    mut r = mail_is(w, s)
}

fn member(b: *Buf, name: string, v: string) {
    if b.len > 1 { buf_byte(b, ',') }
    json_put_key(b, name)
    json_put_cstr(b, v)
}

fn member_num(b: *Buf, name: string, v: i64) {
    if b.len > 1 { buf_byte(b, ',') }
    json_put_key(b, name)
    buf_num(b, v)
}

fn main() (r: i64) {
    // the whole standard input (a pipe has no size to ask for)
    let all = make(Buf)
    let piece: [u8] = make([u8], 65536)
    let k: i64 = os_read(os_stdin(), piece)
    while k > 0 {
        buf_add(all, piece[0..k])
        mut k = os_read(os_stdin(), piece)
    }
    mut g_in = buf_view(all)
    let out = make(Buf)
    buf_init(out, 65536)
    while g_at < g_in.len {
        let w: [u8] = word()
        buf_clear(out)
        if is(w, "read") {
            let msg: [u8] = unhex()
            let m: *MailText = mailtext_read(msg, num())
            buf_byte(out, '{')
            member(out, "from", m.from)
            member(out, "to", m.to)
            member(out, "cc", m.cc)
            member(out, "reply_to", m.reply_to)
            member(out, "subject", m.subject)
            member(out, "date", m.date)
            member(out, "addr", m.addr)
            member(out, "id", m.id)
            member(out, "parent", m.parent)
            member(out, "thread", m.thread)
            member_num(out, "time", m.time)
            member_num(out, "zone", m.zone)
            member(out, "text", m.text)
            member(out, "quote", m.quote)
            member_num(out, "kind", m.kind)
            member_num(out, "quoted", m.quoted)
            member_num(out, "cut", m.cut)
            member(out, "files", m.files)
            member_num(out, "nfiles", m.nfiles)
            member_num(out, "forward", m.forward)
            member_num(out, "automatic", m.automatic)
            member_num(out, "bad", m.bad)
            buf_byte(out, '}')
            mailtext_free(m)
            free(msg)
        } else if is(w, "html") || is(w, "tidy") || is(w, "line") {
            let v: [u8] = unhex()
            let b = make(Buf)
            if is(w, "html") {
                mailtext_html(b, v)
            } else if is(w, "tidy") {
                mailtext_tidy(b, v)
            } else {
                mailtext_line(b, v)
            }
            hex(out, buf_view(b))
            buf_free(b)
            free(b)
            free(v)
        } else if is(w, "unquote") {
            let v: [u8] = unhex()
            let body = make(Buf)
            let quote = make(Buf)
            buf_num(out, mailtext_unquote(v, body, quote))
            buf_byte(out, ' ')
            hex(out, buf_view(body))
            buf_byte(out, ' ')
            hex(out, buf_view(quote))
            buf_free(body)
            free(body)
            buf_free(quote)
            free(quote)
            free(v)
        } else if is(w, "key") {
            let v: [u8] = unhex()
            let b = make(Buf)
            let forward: bool = mailtext_subject_key(b, v)
            buf_num(out, forward)
            buf_byte(out, ' ')
            hex(out, buf_view(b))
            buf_free(b)
            free(b)
            free(v)
        } else if is(w, "date") {
            let v: [u8] = unhex()
            let (t, zone) = mailtext_date(v)
            buf_num(out, t)
            buf_byte(out, ' ')
            buf_num(out, zone)
            free(v)
        } else if is(w, "day") {
            let v: [u8] = unhex()
            buf_num(out, mailtext_day(v))
            free(v)
        } else if is(w, "putday") {
            let days: i64 = num()
            mailtext_put_day(out, days)
            buf_byte(out, ' ')
            buf_str(out, mailtext_weekday(days))
        } else if is(w, "puttime") {
            let t: i64 = num()
            mailtext_put_time(out, t, num())
        } else if is(w, "fit") {
            let v: [u8] = unhex()
            buf_num(out, mailtext_fit(v, num()))
            free(v)
        } else {
            buf_str(out, "unknown")
        }
        buf_byte(out, '\n')
        os_write_all(os_stdout(), buf_view(out))
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
