// lib/smtp.al: mail over SMTP (RFC 5321): a client that hands messages to
// a server, and the server side that takes them in.  Both work over plain
// TCP, over TLS from the first byte (port 465, RFC 8314) and with STARTTLS
// (RFC 3207; lib/tls.al), with coroutines or without, and neither blocks.
//
// The client:
//
//   let cfg: *TlsConfig = tls_config()
//   let n: i64 = tls_config_system_roots(cfg)
//   let c: *Smtp = smtp_new(cfg, "smtp.example.com", 587, SMTP_STARTTLS)
//   smtp_auth(c, "me@example.com", "password")        // AUTH PLAIN or LOGIN
//   ... or smtp_oauth(c, "me@example.com", token)     // OAUTHBEARER or XOAUTH2
//   let m: *SmtpMsg = smtp_mail(c, "me@example.com", "you@example.org,he@example.net", text)
//   smtp_quit(c)                                      // QUIT after the last one
//   ... without coroutines:
//   while !smtp_closed(c) && smtp_wait(c, 10000) { }
//   ... or in a coroutine:
//   while !smtp_closed(c) {
//       if smtp_events(c) == 4 { io_wait_write(smtp_fd(c)) } else { io_wait_read(smtp_fd(c)) }
//       let e: i64 = smtp_step(c)
//   }
//   smtp_ok(m), smtp_code(m), smtp_text(m)            // 250, "2.0.0 OK ..."
//   smtp_last(c), smtp_last_text(c), smtp_size(c)     // the last answer; SIZE of EHLO
//   smtp_free(c)
//
// text is the whole message: its header lines (From, To, Subject, Date,
// Message-ID), an empty line and the body.  smtp_mail makes every line end
// in CR LF and doubles a dot at the start of a line; the addresses of the
// envelope are those given to it, not those of the header lines.  A
// message is refused (smtp_ok false) when the server refuses its sender,
// all of its recipients or its text; smtp_code is the server's last
// number then, or SMTP_E_ENDED (-1) when the connection ended,
// SMTP_E_ADDRESS (-2) for an address that cannot be one, SMTP_E_REACH
// (-3) when the server cannot be reached, SMTP_E_LOGIN (-4) when it has
// no STARTTLS or no login this client can do or refused the login,
// SMTP_E_TOKEN (-5) when it refused the token of smtp_oauth, and
// g_smtp_err says why.
//
// smtp_oauth logs in with a bearer token of OAuth 2.0, as Google's and
// Microsoft's servers want it: AUTH OAUTHBEARER (RFC 7628) where the
// server offers it, else AUTH XOAUTH2.  The token goes on the line of
// AUTH when that line stays within the 512 bytes of RFC 5321, else after
// the server's 334 (RFC 4954).  A token that the server refuses (it
// answers with the JSON of RFC 7628 or of XOAUTH2, or with 535) fails the
// messages with SMTP_E_TOKEN, their text the server's answer and that
// JSON: the caller gets a new token (a refresh token gives one), gives it
// by smtp_oauth and sends the messages again.  Any other refusal (454 for
// now, 534, 538) is SMTP_E_LOGIN with the server's answer.  Getting the
// token is not here.  The responses are those of lib/sasl.al.
//
// smtp_last(c) is the number of the last answer that the client read on
// its connection, whatever it answered, and smtp_last_text(c) its words:
// a connection that ended before 354 sent nothing of the message's text
// (it may be handed over again), one that ended after it may have, and
// 421 says that the server ended it.  smtp_size(c) is the most bytes of a
// message that the server names in its answer to EHLO (SIZE, RFC 1870),
// 0 where it names none; both are of the connection (0 before it).
//
// With a TlsConfig the server's certificate is checked against its roots
// and the name host (lib/x509.al).  A password or a token goes out only
// when the connection has TLS, unless the mode is SMTP_PLAIN; its bytes
// are cleared when the client is given back or gets another.
//
// The server side takes one connection (a socket of lib/net.al):
//
//   let s: *Smtpd = smtpd_open(fd, cfg, "mail.example.org", 10485760)
//   ... after each wait for smtpd_fd(s) (smtpd_events says for what):
//   let k: i64 = smtpd_step(s)
//   if k == SMTPD_MESSAGE {
//       smtpd_from(s), smtpd_rcpt_count(s), smtpd_rcpt(s, 0), smtpd_data(s)
//       smtpd_accept(s)        // 250, or smtpd_reject(s, 550, "no such user")
//   }
//   if k == SMTPD_CLOSED { smtpd_close(s) }
//
// cfg is a TlsConfig with a certificate (tls_config_add) for STARTTLS, or 0
// for none; smtpd_tls_now(s) starts TLS before the greeting (port 465).
// smtpd_on_rcpt(s, f) asks f(address: string) for every recipient (1 takes
// it, 0 refuses with 550); smtpd_on_auth(s, f, true) offers AUTH PLAIN and
// LOGIN once the connection has TLS, asks f(user: string, password:
// string) (1 lets in) and takes mail only after a login;
// smtpd_on_token(s, f, true) offers AUTH OAUTHBEARER and XOAUTH2 and asks
// f(user: string, token: string), and a token that it refuses gets the
// JSON of a refusal, then 535 (lib/sasl.al).  A message
// larger than the limit is refused with 552.  The text of a message
// comes with its lines ending in CR LF and without the dots that the
// client doubled.
//
// smtpd_received writes the trace fields Return-Path and Received that a
// server puts in front of a message it takes in.  Addresses with UTF-8
// go both ways with SMTPUTF8 (RFC 6531): the client asks for it when an
// address of the envelope has UTF-8 (and fails the message, -2, at a
// server that does not offer it); the server takes such addresses after
// MAIL FROM:<...> SMTPUTF8 (smtpd_utf8).  Its answers have the codes of
// RFC 3463 (ENHANCEDSTATUSCODES).
//
// The checks of who sent a message that came in (SPF, DKIM, DMARC) are
// lib/mailauth.al.  Not here: sending to the MX records of a domain (the
// client goes to the server it is given; dns_mx of lib/dns.al gives them),
// queues and retries, CHUNKING.
//
// Import it as import "lib/smtp.al" (it imports lib/tls.al, lib/dns.al,
// lib/sasl.al and the libraries they import).

import "lib/buf.al"
import "lib/net.al"
import "lib/dns.al"
import "lib/tls.al"
import "lib/str.al"
import "lib/sasl.al"

// How the client's connection is protected.
const SMTP_PLAIN = 0        // not at all
const SMTP_STARTTLS = 1     // STARTTLS after the first EHLO (port 587, 25)
const SMTP_TLS = 2          // TLS from the first byte (port 465)

// What smtp_code says of a message that did not go, where the server
// gave no number for it (its numbers are 200 and above).
const SMTP_E_ENDED = -1     // the connection ended
const SMTP_E_ADDRESS = -2   // an address of the envelope cannot be one
const SMTP_E_REACH = -3     // the server cannot be reached
const SMTP_E_LOGIN = -4     // no STARTTLS, no login this client can do, or the login was refused
const SMTP_E_TOKEN = -5     // the server refused the token of smtp_oauth: a new one may do

// What smtpd_step says.
const SMTPD_MORE = 0        // nothing to do: wait for the socket
const SMTPD_MESSAGE = 1     // a message is in and waits for its answer
const SMTPD_CLOSED = -1     // the connection has ended

let g_smtp_err: string = ""     // why the last failure of a client happened

// === The connection: plain or through TLS ===

struct SmtpIo {
    fd: i64,
    t: *Tls,            // 0: plain
    inb: Buf,           // the bytes that came
    out: Buf,           // the bytes to send
    ended: i64          // 1 once the other end closed or the socket failed
}

fn smtp_io_init(io: *SmtpIo, fd: i64) (r: i64) {
    mut io.fd = fd
    mut io.t = 0
    mut io.ended = 0
    mut r = 0
    if buf_init(&io.inb, 4096) == 1 && buf_init(&io.out, 4096) == 1 { mut r = 1 }
}

fn smtp_io_free(io: *SmtpIo) {
    if io.t != 0 { tls_free(io.t) }
    buf_free(&io.inb)
    buf_free(&io.out)
}

// Read what came into io.inb: 1 when bytes came, 0 when none did, -1 when
// the connection has ended.
fn smtp_io_read(io: *SmtpIo) (r: i64) {
    mut r = 0
    if io.t != 0 {
        let k: i64 = tls_recv(io.t, io.fd, &io.inb)
        if k > 0 { mut r = 1 }
        if k == 0 || k == -2 { mut r = -1 }
    } else {
        let go: bool = true
        while go {
            let e: i64 = buf_need(&io.inb, 4096)
            let k: i64 = net_recv(io.fd, buf_ptr(&io.inb) + buf_len(&io.inb), 4096)
            if k > 0 {
                mut io.inb.len = io.inb.len + k
                mut r = 1
            } else {
                mut go = false
                if k == 0 || net_again(k) == 0 { mut r = -1 }
            }
        }
    }
    if r < 0 { mut io.ended = 1 }
}

// Send what waits in io.out, as far as the socket takes it: 0, or -1 when
// the socket failed.
fn smtp_io_flush(io: *SmtpIo) (r: i64) {
    mut r = 0
    let n: i64 = buf_len(&io.out)
    if io.t != 0 {
        if n > 0 && tls_ready(io.t) == 1 {
            mut r = tls_send(io.t, io.fd, buf_ptr(&io.out), n)
            let e: i64 = buf_clear(&io.out)
            if r > 0 { mut r = 0 }
        } else {
            mut r = tls_push(io.t, io.fd)
            if r > 0 { mut r = 0 }
        }
    } else if n > 0 {
        let k: i64 = net_send(io.fd, buf_ptr(&io.out), n)
        if k > 0 { let e: i64 = buf_drop(&io.out, k) }
        if k < 0 && net_again(k) == 0 { mut r = -1 }
    }
    if r < 0 { mut io.ended = 1 }
}

// 1 when bytes still wait to go out.
fn smtp_io_unsent(io: *SmtpIo) (r: bool) {
    mut r = buf_len(&io.out) > 0
    if io.t != 0 && tls_left(io.t) > 0 { mut r = true }
}

// Where the line that starts at from ends in io.inb: the place of its LF,
// or -1 when the line is not all there yet.
fn smtp_line_end(io: *SmtpIo, from: i64) (r: i64) {
    let p: [u8] = buf_view(&io.inb)
    let i: i64 = from
    mut r = -1
    while i < p.len && r < 0 {
        if p[i] == '\n' { mut r = i }
        mut i = i + 1
    }
}

// --- text ---

fn smtp_lower(c: i64) (r: i64) {
    mut r = c
    if c >= 'A' && c <= 'Z' { mut r = c + 32 }
}

// true when the bytes of p from at on begin with the word w, in any case.
fn smtp_has(p: [u8], at: i64, w: string) (r: bool) {
    let n: i64 = __str_len(w)
    mut r = at + n <= p.len
    let i: i64 = 0
    while r && i < n {
        if smtp_lower(p[at + i]) != smtp_lower(__byte_load(w, i)) { mut r = false }
        mut i = i + 1
    }
}

// true when the bytes of p from at on, up to end, are the word w in any
// case, with a blank or the end before and behind it.
fn smtp_word(p: [u8], at: i64, end: i64, w: string) (r: bool) {
    let n: i64 = __str_len(w)
    mut r = at + n <= end && smtp_has(p, at, w)
    if r && at > 0 && p[at - 1] != ' ' && p[at - 1] != '=' && p[at - 1] != '\n' { mut r = false }
    if r && at + n < end && p[at + n] != ' ' && p[at + n] != '\r' { mut r = false }
}

// true when the bytes s can be an address of an envelope: no blank, no
// control character and no angle bracket, which could end the command.
fn smtp_addr_ok(s: [u8]) (r: bool) {
    mut r = smtp_addr_ok8(s, false)
}

// The same, with the bytes of UTF-8 (SMTPUTF8, RFC 6531) when utf8.
fn smtp_addr_ok8(s: [u8], utf8: bool) (r: bool) {
    mut r = s.len < 320
    for i in 0..s.len {
        let c: i64 = s[i]
        if c <= ' ' || c == '<' || c == '>' || c == 127 { mut r = false }
        if c > 127 && !utf8 { mut r = false }
    }
}

// true when the bytes s have one above 127 (an address of UTF-8).
fn smtp_8bit(s: [u8]) (r: bool) {
    mut r = false
    for c in s {
        if c > 127 { mut r = true }
    }
}

// The time t (seconds since 1970) as a date of RFC 5322 in UTC at the end
// of b: "Fri, 26 Dec 2026 01:02:03 +0000".
fn smtp_date(b: *Buf, t: i64) {
    let days = t / 86400
    let secs = t - days * 86400
    // the civil date of the days (Howard Hinnant's algorithm)
    let z = days + 719468
    let era = z / 146097
    let doe = z - era * 146097
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    let y = yoe + era * 400
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    let d = doy - (153 * mp + 2) / 5 + 1
    let m = mp + 3
    if mp >= 10 { mut m = mp - 9 }
    if m <= 2 { mut y = y + 1 }
    let wd = (days + 4) % 7
    buf_add(b, str_bytes("Sun, Mon, Tue, Wed, Thu, Fri, Sat, ")[wd * 5..wd * 5 + 5])
    buf_num(b, d)
    buf_byte(b, ' ')
    buf_add(b, str_bytes("JanFebMarAprMayJunJulAugSepOctNovDec")[(m - 1) * 3..m * 3])
    buf_byte(b, ' ')
    buf_num(b, y)
    buf_byte(b, ' ')
    let parts = [secs / 3600, (secs / 60) % 60, secs % 60]
    for k in 0..3 {
        if k > 0 { buf_byte(b, ':') }
        if parts[k] < 10 { buf_byte(b, '0') }
        buf_num(b, parts[k])
    }
    buf_str(b, " +0000")
}

fn smtp_b64_digit(v: i64) (r: i64) {
    mut r = __byte_load("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/", v)
}

// The bytes s in base64 at the end of the buffer b.
fn smtp_b64(b: *Buf, s: [u8]) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < s.len {
        let left: i64 = s.len - i
        let v: i64 = s[i] << 16
        if left > 1 { mut v = v | (s[i + 1] << 8) }
        if left > 2 { mut v = v | s[i + 2] }
        mut r = buf_byte(b, smtp_b64_digit(v >> 18))
        mut r = buf_byte(b, smtp_b64_digit((v >> 12) & 63))
        if left > 1 { mut r = buf_byte(b, smtp_b64_digit((v >> 6) & 63)) } else { mut r = buf_byte(b, '=') }
        if left > 2 { mut r = buf_byte(b, smtp_b64_digit(v & 63)) } else { mut r = buf_byte(b, '=') }
        mut i = i + 3
    }
}

// The value of a digit of base64, -1 for another character.
fn smtp_b64_value(c: i64) (r: i64) {
    mut r = -1
    if c >= 'A' && c <= 'Z' { mut r = c - 'A' }
    if c >= 'a' && c <= 'z' { mut r = c - 'a' + 26 }
    if c >= '0' && c <= '9' { mut r = c - '0' + 52 }
    if c == '+' { mut r = 62 }
    if c == '/' { mut r = 63 }
}

// The bytes that the base64 text s stands for, at the end of b: how many,
// or -1 when s is not base64.
fn smtp_unb64(b: *Buf, s: [u8]) (r: i64) {
    let acc: i64 = 0
    let bits: i64 = 0
    let e: i64 = 0
    mut r = 0
    for i in 0..s.len {
        let c: i64 = s[i]
        if c != '=' && c != '\r' && r >= 0 {
            let v: i64 = smtp_b64_value(c)
            if v < 0 {
                mut r = -1
            } else {
                mut acc = (acc << 6) | v
                mut bits = bits + 6
                if bits >= 8 {
                    mut bits = bits - 8
                    mut e = buf_byte(b, (acc >> bits) & 255)
                    mut r = r + 1
                }
            }
        }
    }
}

// === The client ===

// The steps of a client's connection.
const SMTP_AT_NONE = 0          // no connection yet
const SMTP_AT_CONNECT = 1       // the socket connects
const SMTP_AT_TLS = 2           // the handshake of TLS
const SMTP_AT_GREETING = 3      // waits for the server's 220
const SMTP_AT_EHLO = 4          // waits for the answer to EHLO
const SMTP_AT_STARTTLS = 5      // ... to STARTTLS
const SMTP_AT_AUTH = 6          // ... to AUTH PLAIN or the password
const SMTP_AT_AUTH_USER = 7     // ... to AUTH LOGIN: the name is next
const SMTP_AT_AUTH_PASS = 8     // ... the password is next
const SMTP_AT_TOKEN_GO = 9      // ... to AUTH with a token: it asks for the token
const SMTP_AT_TOKEN = 10        // ... to the token
const SMTP_AT_TOKEN_END = 11    // ... to the end of an exchange whose token it refused
const SMTP_AT_READY = 12        // between two messages
const SMTP_AT_MAIL = 13         // waits for the answer to MAIL FROM
const SMTP_AT_RCPT = 14         // ... to a RCPT TO
const SMTP_AT_DATA = 15         // ... to DATA
const SMTP_AT_TEXT = 16         // ... to the text of the message
const SMTP_AT_RSET = 17         // ... to RSET after a message that failed
const SMTP_AT_QUIT = 18         // ... to QUIT
const SMTP_AT_CLOSED = 19       // the connection has ended for good

// What a server says it can do (the lines of its answer to EHLO).
const SMTP_CAN_STARTTLS = 1
const SMTP_CAN_PLAIN = 2
const SMTP_CAN_LOGIN = 4
const SMTP_CAN_UTF8 = 8         // SMTPUTF8 (RFC 6531)
const SMTP_CAN_OAUTHBEARER = 16 // AUTH OAUTHBEARER (RFC 7628)
const SMTP_CAN_XOAUTH2 = 32     // AUTH XOAUTH2 (Google's and Microsoft's)

// The longest command line of RFC 5321: a token whose AUTH line would be
// longer goes after the server's 334 (RFC 4954, section 4).
const SMTP_LINE_MAX = 512

struct SmtpMsg {
    from: Buf,          // the sender of the envelope
    rcpts: Buf,         // the recipients, each ended by a zero byte
    count: i64,         // how many
    at: i64,            // where the next one to send starts in rcpts
    taken: i64,         // how many the server took
    data: Buf,          // the text as it goes out, with its last line "."
    done: i64,          // 0 waits or goes out, 1 the server took it, 2 failed
    code: i64,          // the number of the server's last answer about it
    text: Buf,          // and its text
    utf8: bool,         // an address of the envelope has UTF-8: SMTPUTF8
    next: *SmtpMsg
}

struct Smtp {
    cfg: *TlsConfig,    // 0: no TLS
    host: string,
    port: i64,
    mode: i64,          // SMTP_PLAIN, SMTP_STARTTLS or SMTP_TLS
    name: string,       // what it calls itself in EHLO
    user: string,       // 0: no login
    pass: string,       // the password, or the token when token is true
    token: bool,        // the login is by a bearer token of OAuth 2.0
    mech: i64,          // SASL_OAUTHBEARER or SASL_XOAUTH2: how the token goes
    chal: Buf,          // why the server refused the token (its JSON)
    io: SmtpIo,
    at: i64,            // SMTP_AT_...
    secure: i64,        // 1 once the connection has TLS
    can: i64,           // SMTP_CAN_...
    size: i64,          // the most bytes of a message that the server names (SIZE), 0: none
    authed: i64,
    first: *SmtpMsg,    // the messages, in the order they were given
    last: *SmtpMsg,
    cur: *SmtpMsg,      // the one that goes out
    quit: i64,          // 1: QUIT when no message waits
    code: i64,          // the number of the last answer
    reply: Buf,         // its text, the lines joined by LF
    seen: i64           // how far io.inb was looked through for an answer
}

fn smtp_copy(s: string) (r: string) {
    let n: i64 = __str_len(s)
    let p: i64 = __malloc(n + 1)
    buf_copy(p, s, n)
    __byte_store(p, n, 0)
    mut r = p
}

// A client of the server host at port.  cfg is a TlsConfig with roots for
// SMTP_STARTTLS and SMTP_TLS, and may be 0 for SMTP_PLAIN.
fn smtp_new(cfg: *TlsConfig, host: string, port: i64, mode: i64) (r: *Smtp) {
    let c = make(Smtp)
    mut c.cfg = cfg
    mut c.host = smtp_copy(host)
    mut c.port = port
    mut c.mode = mode
    mut c.name = smtp_copy("localhost")
    mut c.io.fd = -1
    let e: i64 = smtp_io_init(&c.io, -1)
    mut e = buf_init(&c.reply, 512)
    mut e = buf_init(&c.chal, 64)
    mut r = c
}

// The name the client gives in EHLO: the name of this machine, or its
// address in brackets ("[192.0.2.1]").  "localhost" when it is not set.
fn smtp_hello(c: *Smtp, name: string) {
    __release(c.name, __str_len(c.name) + 1)
    mut c.name = smtp_copy(name)
}

// Log in with this name and password before the first message.
fn smtp_auth(c: *Smtp, user: string, pass: string) {
    smtp_forget(c)
    mut c.user = smtp_copy(user)
    mut c.pass = smtp_copy(pass)
    mut c.token = false
}

// Log in with this name and a bearer token of OAuth 2.0 before the first
// message: AUTH OAUTHBEARER (RFC 7628) where the server offers it, else
// AUTH XOAUTH2.  A message fails with SMTP_E_TOKEN when the server
// refuses the token; a new one goes in by smtp_oauth again.
fn smtp_oauth(c: *Smtp, user: string, token: string) {
    smtp_forget(c)
    mut c.user = smtp_copy(user)
    mut c.pass = smtp_copy(token)
    mut c.token = true
}

// The name and the secret of the login given back; the secret's bytes
// are cleared first.
fn smtp_forget(c: *Smtp) {
    if c.user != 0 { __release(c.user, __str_len(c.user) + 1) }
    if c.pass != 0 {
        let n: i64 = __str_len(c.pass)
        for i in 0..n {
            __byte_store(c.pass, i, 0)
        }
        __release(c.pass, n + 1)
    }
    mut c.user = 0
    mut c.pass = 0
}

fn smtp_fd(c: *Smtp) (r: i64) {
    mut r = c.io.fd
}

// What to wait for on smtp_fd: 4 room to write, else 1 something to read.
fn smtp_events(c: *Smtp) (r: i64) {
    mut r = 1
    if c.at == SMTP_AT_CONNECT || smtp_io_unsent(&c.io) { mut r = 4 }
}

fn smtp_closed(c: *Smtp) (r: bool) {
    mut r = c.at == SMTP_AT_CLOSED
}

// The message text as it goes over the wire, at the end of d: every line
// ends in CR LF, a line that starts with a dot gets one more, and the
// line "." ends it.
fn smtp_wire(d: *Buf, text: [u8]) (r: i64) {
    let start: bool = true
    mut r = 0
    for i in 0..text.len {
        let c: i64 = text[i]
        if start && c == '.' { mut r = buf_byte(d, '.') }
        mut start = false
        if c == '\n' {
            if i == 0 || text[i - 1] != '\r' { mut r = buf_byte(d, '\r') }
            mut start = true
        }
        mut r = buf_byte(d, c)
    }
    if !start { mut r = buf_str(d, "\r\n") }
    mut r = buf_str(d, ".\r\n")
}

// One more message for the server: from the sender, to the recipients
// (addresses with commas between them), with the text.  It goes out when
// those before it are done.
fn smtp_mail(c: *Smtp, from: string, to: string, text: [u8]) (r: *SmtpMsg) {
    let m = make(SmtpMsg)
    let e: i64 = buf_init(&m.from, 64)
    mut e = buf_init(&m.rcpts, 128)
    mut e = buf_init(&m.data, text.len + text.len / 32 + 64)
    mut e = buf_init(&m.text, 128)
    mut m.utf8 = smtp_8bit(str_bytes(from)) || smtp_8bit(str_bytes(to))
    let ok: bool = smtp_addr_ok8(str_bytes(from), m.utf8)
    mut e = buf_str(&m.from, from)
    let t: [u8] = str_bytes(to)
    let a: i64 = 0
    for i in 0..t.len + 1 {
        if i == t.len || t[i] == ',' {
            // one address, without the blanks around it
            let lo: i64 = a
            let hi: i64 = i
            while lo < hi && t[lo] == ' ' { mut lo = lo + 1 }
            while hi > lo && t[hi - 1] == ' ' { mut hi = hi - 1 }
            if hi > lo {
                if !smtp_addr_ok8(t[lo..hi], m.utf8) { mut ok = false }
                mut e = buf_add(&m.rcpts, t[lo..hi])
                mut e = buf_byte(&m.rcpts, 0)
                mut m.count = m.count + 1
            }
            mut a = i + 1
        }
    }
    if !ok || m.count == 0 {
        mut m.done = 2
        mut m.code = SMTP_E_ADDRESS
        mut g_smtp_err = "an address of the envelope cannot be one"
    } else {
        mut e = smtp_wire(&m.data, text)
    }
    if c.last == 0 { mut c.first = m } else { mut c.last.next = m }
    mut c.last = m
    // a connection that has ended opens again for it
    if c.at == SMTP_AT_CLOSED && m.done == 0 && c.quit == 0 { mut c.at = SMTP_AT_NONE }
    mut r = m
}

// true once the server has answered for the message, or it failed.
fn smtp_done(m: *SmtpMsg) (r: bool) {
    mut r = m.done != 0
}

// true when the server took the message for at least one recipient.
fn smtp_ok(m: *SmtpMsg) (r: bool) {
    mut r = m.done == 1
}

fn smtp_code(m: *SmtpMsg) (r: i64) {
    mut r = m.code
}

// The text of the server's last answer about the message.
fn smtp_text(m: *SmtpMsg) (r: [u8]) {
    mut r = buf_view(&m.text)
}

// How many of its recipients the server took.
fn smtp_taken(m: *SmtpMsg) (r: i64) {
    mut r = m.taken
}

// The number of the last answer that the client read on its connection,
// whatever it answered (0 before the first of a connection): a client
// whose connection ended tells by it whether the server had said 354 to
// DATA (the text of the message went, or some of it) or not yet (nothing
// of it went: the message may be handed over again), and 421 when the
// server ended it.
fn smtp_last(c: *Smtp) (r: i64) {
    mut r = c.code
}

// The words of that answer, its lines joined by LF.
fn smtp_last_text(c: *Smtp) (r: [u8]) {
    mut r = buf_view(&c.reply)
}

// The most bytes of a message that the server takes, as its answer to
// EHLO names them (SIZE, RFC 1870): 0 when it names none, or before the
// answer to EHLO of a connection.
fn smtp_size(c: *Smtp) (r: i64) {
    mut r = c.size
}

// QUIT once no message waits; the connection ends then (smtp_closed).
fn smtp_quit(c: *Smtp) {
    mut c.quit = 1
}

// Give the client, its messages and its socket back.
fn smtp_free(c: *Smtp) {
    let m: *SmtpMsg = c.first
    while m != 0 {
        let nx: *SmtpMsg = m.next
        buf_free(&m.from)
        buf_free(&m.rcpts)
        buf_free(&m.data)
        buf_free(&m.text)
        free(m)
        mut m = nx
    }
    if c.io.fd >= 0 { let e: i64 = net_close(c.io.fd) }
    smtp_io_free(&c.io)
    buf_free(&c.reply)
    buf_free(&c.chal)
    __release(c.host, __str_len(c.host) + 1)
    __release(c.name, __str_len(c.name) + 1)
    smtp_forget(c)
    free(c)
}

// The message m is done: taken (done 1) or failed (2), with the last
// answer.
fn smtp_msg_end(c: *Smtp, m: *SmtpMsg, done: i64) (r: i64) {
    mut m.done = done
    mut m.code = c.code
    mut r = buf_clear(&m.text)
    mut r = buf_add(&m.text, buf_view(&c.reply))
    if c.cur == m { mut c.cur = 0 }
}

// The connection has ended: every message that is not done fails with the
// code, and the client stops.
fn smtp_fail(c: *Smtp, code: i64, why: string) (r: i64) {
    mut r = smtp_fail_with(c, code, why, view([u8], "", 0))
}

// The same, with more (the server's words) behind why in the text of
// each message: "why: more".
fn smtp_fail_with(c: *Smtp, code: i64, why: string, more: [u8]) (r: i64) {
    mut g_smtp_err = why
    let m: *SmtpMsg = c.first
    while m != 0 {
        if m.done == 0 {
            mut m.done = 2
            mut m.code = code
            mut r = buf_clear(&m.text)
            mut r = buf_str(&m.text, why)
            if more.len > 0 {
                mut r = buf_str(&m.text, ": ")
                mut r = buf_add(&m.text, more)
            }
        }
        mut m = m.next
    }
    mut c.cur = 0
    if c.io.fd >= 0 {
        mut r = net_close(c.io.fd)
        mut c.io.fd = -1
    }
    mut c.at = SMTP_AT_CLOSED
    mut r = -1
}

// A command line: the words, then CR LF.
fn smtp_cmd(c: *Smtp, a: string, b: [u8], z: string) (r: i64) {
    mut r = buf_str(&c.io.out, a)
    mut r = buf_add(&c.io.out, b)
    mut r = buf_str(&c.io.out, z)
    mut r = buf_str(&c.io.out, "\r\n")
}

// The first message that waits, or 0.
fn smtp_waiting(c: *Smtp) (r: *SmtpMsg) {
    let m: *SmtpMsg = c.first
    mut r = 0
    while m != 0 && r == 0 {
        if m.done == 0 { mut r = m }
        mut m = m.next
    }
}

// Between two messages: the next one starts, or QUIT, or nothing.
fn smtp_next(c: *Smtp) (r: i64) {
    mut r = 0
    mut c.at = SMTP_AT_READY
    let m: *SmtpMsg = smtp_waiting(c)
    if m != 0 && m.utf8 && c.can & SMTP_CAN_UTF8 == 0 {
        // an address of UTF-8 to a server without SMTPUTF8: this message
        // cannot go
        mut m.done = 2
        mut m.code = SMTP_E_ADDRESS
        mut r = buf_clear(&m.text)
        mut r = buf_str(&m.text, "the server has no SMTPUTF8 for an address of UTF-8")
        mut g_smtp_err = "the server has no SMTPUTF8 for an address of UTF-8"
        mut r = smtp_next(c)
    } else if m != 0 {
        mut c.cur = m
        mut m.at = 0
        mut m.taken = 0
        if m.utf8 {
            mut r = smtp_cmd(c, "MAIL FROM:<", buf_view(&m.from), "> SMTPUTF8")
        } else {
            mut r = smtp_cmd(c, "MAIL FROM:<", buf_view(&m.from), ">")
        }
        mut c.at = SMTP_AT_MAIL
    } else if c.quit == 1 {
        mut r = buf_str(&c.io.out, "QUIT\r\n")
        mut c.at = SMTP_AT_QUIT
    }
}

// The next recipient of the message, or DATA after the last one.
fn smtp_rcpt_next(c: *Smtp, m: *SmtpMsg) (r: i64) {
    let p: [u8] = buf_view(&m.rcpts)
    if m.at < p.len {
        let e: i64 = m.at
        while p[e] != 0 { mut e = e + 1 }
        mut r = smtp_cmd(c, "RCPT TO:<", p[m.at..e], ">")
        mut m.at = e + 1
        mut c.at = SMTP_AT_RCPT
    } else if m.taken > 0 {
        mut r = buf_str(&c.io.out, "DATA\r\n")
        mut c.at = SMTP_AT_DATA
    } else {
        // the server took no recipient: the message fails with the answer
        // to the last one
        mut r = smtp_msg_end(c, m, 2)
        mut r = buf_str(&c.io.out, "RSET\r\n")
        mut c.at = SMTP_AT_RSET
    }
}

// The response of SASL that carries the token, at the end of b, in the
// way of c.mech (lib/sasl.al).
fn smtp_token_response(c: *Smtp, b: *Buf) (r: i64) {
    mut r = sasl_bearer_put(b, c.mech, str_bytes(c.user), str_bytes(c.host), c.port, str_bytes(c.pass))
}

// The token in base64 at the end of the line that goes out (and no copy
// of it left in the buffer it was made in).
fn smtp_put_token(c: *Smtp) (r: i64) {
    let b = make(Buf)
    mut r = buf_init(b, __str_len(c.pass) + __str_len(c.user) * 3 + __str_len(c.host) + 64)
    mut r = smtp_token_response(c, b)
    mut r = smtp_b64(&c.io.out, buf_view(b))
    for i in 0..b.len {
        __byte_store(b.ptr, i, 0)
    }
    buf_free(b)
    free(b)
}

// AUTH with the token: OAUTHBEARER where the server offers it, else
// XOAUTH2.  The token goes on the line of AUTH when that line stays
// within SMTP_LINE_MAX, else after the server asks for it (334).
fn smtp_token(c: *Smtp) (r: i64) {
    mut r = 0
    let name: string = "XOAUTH2"
    if c.can & SMTP_CAN_OAUTHBEARER != 0 {
        mut c.mech = SASL_OAUTHBEARER
        mut name = "OAUTHBEARER"
    } else if c.can & SMTP_CAN_XOAUTH2 != 0 {
        mut c.mech = SASL_XOAUTH2
    } else {
        mut r = smtp_fail(c, SMTP_E_LOGIN, "the server has no login by a token (AUTH OAUTHBEARER or XOAUTH2)")
        return
    }
    mut r = buf_clear(&c.chal)
    // the most bytes the response can have, and its line in base64
    let n: i64 = __str_len(c.user) * 3 + __str_len(c.host) + __str_len(c.pass) + 48
    let line: i64 = 5 + __str_len(name) + 1 + (n + 2) / 3 * 4 + 2
    mut r = buf_str(&c.io.out, "AUTH ")
    mut r = buf_str(&c.io.out, name)
    if line <= SMTP_LINE_MAX {
        mut r = buf_byte(&c.io.out, ' ')
        mut r = smtp_put_token(c)
        mut c.at = SMTP_AT_TOKEN
    } else {
        mut c.at = SMTP_AT_TOKEN_GO
    }
    mut r = buf_str(&c.io.out, "\r\n")
}

// The server did not take the token.  When it said that the token is
// what is wrong (the JSON of RFC 7628 or of XOAUTH2 came, or 535: the
// credentials are not right, RFC 4954) the messages fail with
// SMTP_E_TOKEN, else (454 for now, 534, 538 and the like) with
// SMTP_E_LOGIN; their text is the server's answer, and the JSON.
fn smtp_token_failed(c: *Smtp) (r: i64) {
    let t = make(Buf)
    mut r = buf_init(t, c.reply.len + c.chal.len + 16)
    mut r = buf_num(t, c.code)
    if c.reply.len > 0 {
        mut r = buf_byte(t, ' ')
        mut r = buf_add(t, buf_view(&c.reply))
    }
    if c.chal.len > 0 {
        mut r = buf_byte(t, '\n')
        for ch in buf_view(&c.chal) {
            // what is no text of the JSON is not shown
            if ch >= ' ' && ch < 127 { mut r = buf_byte(t, ch) }
        }
    }
    if c.chal.len > 0 || c.code == 535 {
        mut r = smtp_fail_with(c, SMTP_E_TOKEN, "the server refused the token", buf_view(t))
    } else {
        mut r = smtp_fail_with(c, SMTP_E_LOGIN, "the server refused the login", buf_view(t))
    }
    buf_free(t)
    free(t)
}

// After EHLO: the login, or the first message.
fn smtp_after_ehlo(c: *Smtp) (r: i64) {
    mut r = 0
    if c.user != 0 && c.authed == 0 {
        if c.secure == 0 && c.mode != SMTP_PLAIN {
            if c.token {
                mut r = smtp_fail(c, SMTP_E_LOGIN, "no TLS: the token is not sent")
            } else {
                mut r = smtp_fail(c, SMTP_E_LOGIN, "no TLS: the password is not sent")
            }
        } else if c.token {
            mut r = smtp_token(c)
        } else if c.can & SMTP_CAN_PLAIN != 0 {
            // AUTH PLAIN: a zero byte, the name, a zero byte, the password
            let b = make(Buf)
            let e: i64 = buf_init(b, 128)
            mut e = buf_byte(b, 0)
            mut e = buf_str(b, c.user)
            mut e = buf_byte(b, 0)
            mut e = buf_str(b, c.pass)
            mut e = buf_str(&c.io.out, "AUTH PLAIN ")
            mut e = smtp_b64(&c.io.out, buf_view(b))
            mut e = buf_str(&c.io.out, "\r\n")
            buf_free(b)
            free(b)
            mut c.at = SMTP_AT_AUTH
        } else if c.can & SMTP_CAN_LOGIN != 0 {
            mut r = buf_str(&c.io.out, "AUTH LOGIN\r\n")
            mut c.at = SMTP_AT_AUTH_USER
        } else {
            mut r = smtp_fail(c, SMTP_E_LOGIN, "the server has no login that this client can do (AUTH PLAIN or LOGIN)")
        }
    } else {
        mut r = smtp_next(c)
    }
}

// What the server can do, from the lines of its answer to EHLO.
fn smtp_ehlo_lines(c: *Smtp) (r: i64) {
    let p: [u8] = buf_view(&c.reply)
    let a: i64 = 0
    mut c.can = 0
    mut c.size = 0
    for i in 0..p.len + 1 {
        if i == p.len || p[i] == '\n' {
            if smtp_has(p, a, "size") && (a + 4 == i || p[a + 4] == ' ') {
                // SIZE and the most bytes of a message (RFC 1870), at
                // most 18 digits
                let k: i64 = a + 4
                while k < i && p[k] == ' ' { mut k = k + 1 }
                let n: i64 = 0
                let digits: i64 = 0
                while k < i && p[k] >= '0' && p[k] <= '9' && digits < 18 {
                    mut n = n * 10 + p[k] - '0'
                    mut k = k + 1
                    mut digits = digits + 1
                }
                mut c.size = n
            }
            if smtp_has(p, a, "starttls") { mut c.can = c.can | SMTP_CAN_STARTTLS }
            if smtp_has(p, a, "smtputf8") { mut c.can = c.can | SMTP_CAN_UTF8 }
            if smtp_has(p, a, "auth") {
                let k: i64 = a + 4
                while k < i {
                    if smtp_has(p, k, "plain") { mut c.can = c.can | SMTP_CAN_PLAIN }
                    if smtp_has(p, k, "login") { mut c.can = c.can | SMTP_CAN_LOGIN }
                    if smtp_word(p, k, i, "oauthbearer") { mut c.can = c.can | SMTP_CAN_OAUTHBEARER }
                    if smtp_word(p, k, i, "xoauth2") { mut c.can = c.can | SMTP_CAN_XOAUTH2 }
                    mut k = k + 1
                }
            }
            mut a = i + 1
        }
    }
    mut r = 0
}

// The server answered with c.code and c.reply.
fn smtp_answer(c: *Smtp) (r: i64) {
    let code: i64 = c.code
    let m: *SmtpMsg = c.cur
    mut r = 0
    if code == 421 {
        // the server ends the connection
        mut r = smtp_fail(c, SMTP_E_ENDED, "the server ended the connection (421)")
    } else if c.at == SMTP_AT_GREETING {
        if code == 220 {
            mut r = smtp_cmd(c, "EHLO ", str_bytes(c.name), "")
            mut c.at = SMTP_AT_EHLO
        } else {
            mut r = smtp_fail(c, SMTP_E_REACH, "the server does not take mail now")
        }
    } else if c.at == SMTP_AT_EHLO {
        if code != 250 {
            mut r = smtp_fail(c, SMTP_E_REACH, "the server refused EHLO")
        } else {
            mut r = smtp_ehlo_lines(c)
            if c.mode == SMTP_STARTTLS && c.secure == 0 {
                if c.can & SMTP_CAN_STARTTLS != 0 && c.cfg != 0 {
                    mut r = buf_str(&c.io.out, "STARTTLS\r\n")
                    mut c.at = SMTP_AT_STARTTLS
                } else {
                    mut r = smtp_fail(c, SMTP_E_LOGIN, "the server has no STARTTLS")
                }
            } else {
                mut r = smtp_after_ehlo(c)
            }
        }
    } else if c.at == SMTP_AT_STARTTLS {
        if code == 220 {
            // what came in plain text behind the answer is not trusted
            mut r = buf_clear(&c.io.inb)
            mut c.seen = 0
            mut c.io.t = tls_client(c.cfg, c.host)
            if c.io.t == 0 {
                mut r = smtp_fail(c, SMTP_E_REACH, g_tls_err)
            } else {
                mut r = tls_push(c.io.t, c.io.fd)
                mut c.at = SMTP_AT_TLS
                mut r = 0
            }
        } else {
            mut r = smtp_fail(c, SMTP_E_LOGIN, "the server refused STARTTLS")
        }
    } else if c.at == SMTP_AT_AUTH_USER {
        if code == 334 {
            mut r = smtp_b64(&c.io.out, str_bytes(c.user))
            mut r = buf_str(&c.io.out, "\r\n")
            mut c.at = SMTP_AT_AUTH_PASS
        } else {
            mut r = smtp_fail(c, SMTP_E_LOGIN, "the server refused the login")
        }
    } else if c.at == SMTP_AT_AUTH_PASS {
        if code == 334 {
            mut r = smtp_b64(&c.io.out, str_bytes(c.pass))
            mut r = buf_str(&c.io.out, "\r\n")
            mut c.at = SMTP_AT_AUTH
        } else {
            mut r = smtp_fail(c, SMTP_E_LOGIN, "the server refused the login")
        }
    } else if c.at == SMTP_AT_AUTH {
        if code == 235 {
            mut c.authed = 1
            mut r = smtp_next(c)
        } else {
            mut r = smtp_fail(c, SMTP_E_LOGIN, "the server refused the login")
        }
    } else if c.at == SMTP_AT_TOKEN_GO {
        if code == 334 {
            mut r = smtp_put_token(c)
            mut r = buf_str(&c.io.out, "\r\n")
            mut c.at = SMTP_AT_TOKEN
        } else {
            mut r = smtp_token_failed(c)
        }
    } else if c.at == SMTP_AT_TOKEN {
        if code == 235 {
            mut c.authed = 1
            mut r = smtp_next(c)
        } else if code == 334 {
            // the server refused the token and says why in JSON, in
            // base64; the client ends the exchange: a byte 1 for
            // OAUTHBEARER (RFC 7628), an empty line for XOAUTH2
            mut r = buf_clear(&c.chal)
            let p: [u8] = buf_view(&c.reply)
            if p.len > 4096 { mut p = p[0..4096] }
            if smtp_unb64(&c.chal, p) < 0 { mut r = buf_clear(&c.chal) }
            if c.chal.len == 0 { mut r = buf_str(&c.chal, "(no reason)") }
            if c.mech == SASL_OAUTHBEARER {
                mut r = buf_str(&c.io.out, "AQ==\r\n")
            } else {
                mut r = buf_str(&c.io.out, "\r\n")
            }
            mut c.at = SMTP_AT_TOKEN_END
        } else {
            mut r = smtp_token_failed(c)
        }
    } else if c.at == SMTP_AT_TOKEN_END {
        mut r = smtp_token_failed(c)
    } else if c.at == SMTP_AT_MAIL {
        if code == 250 {
            mut r = smtp_rcpt_next(c, m)
        } else {
            mut r = smtp_msg_end(c, m, 2)
            mut r = smtp_next(c)
        }
    } else if c.at == SMTP_AT_RCPT {
        if code == 250 || code == 251 { mut m.taken = m.taken + 1 }
        mut r = smtp_rcpt_next(c, m)
    } else if c.at == SMTP_AT_DATA {
        if code == 354 {
            mut r = buf_add(&c.io.out, buf_view(&m.data))
            mut c.at = SMTP_AT_TEXT
        } else {
            mut r = smtp_msg_end(c, m, 2)
            mut r = smtp_next(c)
        }
    } else if c.at == SMTP_AT_TEXT {
        if code == 250 {
            mut r = smtp_msg_end(c, m, 1)
        } else {
            mut r = smtp_msg_end(c, m, 2)
        }
        mut r = smtp_next(c)
    } else if c.at == SMTP_AT_RSET {
        mut r = smtp_next(c)
    } else if c.at == SMTP_AT_QUIT {
        mut r = net_close(c.io.fd)
        mut c.io.fd = -1
        mut c.at = SMTP_AT_CLOSED
        mut r = -1
    }
}

// Take the answers that are whole out of io.inb: a number of three digits
// on every line, a "-" behind it on all lines but the last.
fn smtp_answers(c: *Smtp) (r: i64) {
    mut r = 0
    let go: bool = true
    while go && c.at != SMTP_AT_CLOSED && c.at != SMTP_AT_TLS {
        let e: i64 = smtp_line_end(&c.io, c.seen)
        if e < 0 {
            mut go = false
            if buf_len(&c.io.inb) > 65536 { mut r = smtp_fail(c, SMTP_E_ENDED, "the server's answer is too long") }
        } else {
            let p: [u8] = buf_view(&c.io.inb)
            let a: i64 = c.seen
            let hi: i64 = e
            if hi > a && p[hi - 1] == '\r' { mut hi = hi - 1 }
            let ok: bool = hi - a >= 3
            let code: i64 = 0
            if ok {
                for i in 0..3 {
                    let d: i64 = p[a + i]
                    if d < '0' || d > '9' { mut ok = false }
                    mut code = code * 10 + d - '0'
                }
            }
            if !ok {
                mut go = false
                mut r = smtp_fail(c, SMTP_E_ENDED, "the server does not speak SMTP")
            } else {
                if c.seen == 0 { let x: i64 = buf_clear(&c.reply) }
                if buf_len(&c.reply) > 0 { let x: i64 = buf_byte(&c.reply, '\n') }
                if hi > a + 4 { let x: i64 = buf_add(&c.reply, p[a + 4..hi]) }
                if hi > a + 3 && p[a + 3] == '-' {
                    mut c.seen = e + 1
                } else {
                    // the last line of the answer
                    let x: i64 = buf_drop(&c.io.inb, e + 1)
                    mut c.seen = 0
                    mut c.code = code
                    mut r = smtp_answer(c)
                }
            }
        }
    }
}

// The socket of a new connection to the server: 0, or -1.
fn smtp_connect(c: *Smtp) (r: i64) {
    mut r = -1
    let addrs: [NetIp] = make([NetIp], 8)
    let n: i64 = dns_lookup(c.host, 0, addrs)
    if n <= 0 {
        mut g_smtp_err = g_dns_err
    } else {
        mut c.io.fd = net_connect(&addrs[0], c.port)
        if c.io.fd < 0 {
            mut g_smtp_err = "no connection"
        } else {
            mut c.at = SMTP_AT_CONNECT
            mut r = 0
        }
    }
    free(addrs)
}

// Go on as far as it can without waiting: connect, the handshake of TLS,
// the answers of the server and the next commands.  0, or -1 once the
// connection has ended (smtp_closed).
fn smtp_step(c: *Smtp) (r: i64) {
    mut r = 0
    let e: i64 = 0
    if c.at == SMTP_AT_CLOSED {
        mut r = -1
        return
    }
    if c.at == SMTP_AT_NONE {
        if smtp_waiting(c) == 0 {
            // nothing to send: no connection is opened for a QUIT
            if c.quit == 1 {
                mut c.at = SMTP_AT_CLOSED
                mut r = -1
            }
            return
        }
        if smtp_connect(c) < 0 {
            mut r = smtp_fail(c, SMTP_E_REACH, g_smtp_err)
            return
        }
    }
    if c.at == SMTP_AT_CONNECT {
        if net_wait(c.io.fd, 4, 0) {
            if net_connected(c.io.fd) != 0 {
                mut r = smtp_fail(c, SMTP_E_REACH, "no connection")
                return
            }
            mut c.secure = 0
            mut c.authed = 0
            mut c.seen = 0
            // what smtp_last says is of this connection
            mut c.code = 0
            mut c.size = 0
            mut e = buf_clear(&c.reply)
            mut e = buf_clear(&c.io.inb)
            mut e = buf_clear(&c.io.out)
            mut c.at = SMTP_AT_GREETING
            if c.mode == SMTP_TLS {
                mut c.io.t = 0
                if c.cfg != 0 { mut c.io.t = tls_client(c.cfg, c.host) }
                if c.io.t == 0 {
                    mut r = smtp_fail(c, SMTP_E_REACH, "SMTP_TLS needs a TlsConfig")
                    return
                }
                mut e = tls_push(c.io.t, c.io.fd)
                mut c.at = SMTP_AT_TLS
            }
        }
    }
    if c.at == SMTP_AT_TLS {
        let k: i64 = tls_recv(c.io.t, c.io.fd, &c.io.inb)
        if tls_ready(c.io.t) == 1 {
            mut c.secure = 1
            if c.mode == SMTP_TLS {
                mut c.at = SMTP_AT_GREETING
            } else {
                // after STARTTLS the client says EHLO again
                mut e = smtp_cmd(c, "EHLO ", str_bytes(c.name), "")
                mut c.at = SMTP_AT_EHLO
            }
        } else if k == 0 || k == -2 {
            mut r = smtp_fail(c, SMTP_E_REACH, g_tls_err)
            return
        }
    }
    if c.at >= SMTP_AT_GREETING && c.at < SMTP_AT_CLOSED {
        let k: i64 = smtp_io_read(&c.io)
        mut e = smtp_answers(c)
        if c.at != SMTP_AT_CLOSED {
            mut e = smtp_io_flush(&c.io)
            if k < 0 || e < 0 {
                if c.at == SMTP_AT_QUIT {
                    // the server hung up in place of its 221
                    mut e = net_close(c.io.fd)
                    mut c.io.fd = -1
                    mut c.at = SMTP_AT_CLOSED
                } else {
                    mut e = smtp_fail(c, SMTP_E_ENDED, "the connection ended")
                }
            }
        }
        if c.at == SMTP_AT_CLOSED { mut r = -1 }
    }
}

// Wait up to ms milliseconds for the connection (poll; it holds the
// thread) and go on: false when the client has stopped or the time ran
// out without anything to do.
fn smtp_wait(c: *Smtp, ms: i64) (r: bool) {
    let e: i64 = smtp_step(c)
    mut r = c.io.fd >= 0 && c.at != SMTP_AT_CLOSED
    if r {
        mut r = net_wait(c.io.fd, smtp_events(c), ms)
        mut e = smtp_step(c)
    }
}

// === The server side ===

// The steps of a connection of the server.
const SMTPD_AT_GREETING = 0     // the 220 is still to send
const SMTPD_AT_COMMAND = 1      // reads commands
const SMTPD_AT_TEXT = 2         // reads the text of a message
const SMTPD_AT_TLS = 3          // the handshake of TLS
const SMTPD_AT_ANSWER = 4       // a message waits for smtpd_accept
const SMTPD_AT_LOGIN_USER = 5   // AUTH LOGIN: the name is next
const SMTPD_AT_LOGIN_PASS = 6   // ... the password
const SMTPD_AT_BYE = 7          // sends its last line, then closes
const SMTPD_AT_CLOSED = 8
const SMTPD_AT_TOKEN = 9        // AUTH OAUTHBEARER or XOAUTH2: the token is next
const SMTPD_AT_TOKEN_END = 10   // the token was refused: the client's end is next

const SMTPD_LINE_MAX = 4096         // the longest command line taken
const SMTPD_AUTH_LINE_MAX = 12288   // ... of AUTH and its answers (RFC 4954)

struct Smtpd {
    io: SmtpIo,
    cfg: *TlsConfig,    // a certificate for STARTTLS, or 0
    name: string,       // the name of this server
    max: i64,           // the most bytes a message may have
    at: i64,            // SMTPD_AT_...
    secure: i64,        // 1 once the connection has TLS
    implicit: i64,      // 1: TLS comes before the greeting (smtpd_tls_now)
    hello: Buf,         // what the client called itself
    from: Buf,          // the sender of the envelope
    has_from: i64,
    utf8: bool,         // MAIL had SMTPUTF8: addresses of UTF-8 are taken
    rcpts: Buf,         // the recipients, each ended by a zero byte
    count: i64,
    data: Buf,          // the text of the message
    line_start: i64,    // 1 while the next byte of the text starts a line
    too_big: i64,       // 1 when the text went over max: the rest is dropped
    on_rcpt: i64,       // f(address: string) (i64), or 0: every one is taken
    on_auth: i64,       // f(user: string, password: string) (i64), or 0
    on_token: i64,      // f(user: string, token: string) (i64), or 0
    mech: i64,          // SASL_... of the token that is next
    need_auth: i64,     // 1: MAIL only after a login
    authed: i64,
    user: Buf,          // AUTH LOGIN: the name, until the password comes
    bad: i64            // commands in a row that it did not take
}

// The server side of the connection on the socket fd.  cfg: a TlsConfig
// with a certificate for STARTTLS, or 0.  name: the name of this server.
// max: the most bytes a message may have.
fn smtpd_open(fd: i64, cfg: *TlsConfig, name: string, max: i64) (r: *Smtpd) {
    let s = make(Smtpd)
    let e: i64 = smtp_io_init(&s.io, fd)
    mut e = buf_init(&s.hello, 64)
    mut e = buf_init(&s.from, 64)
    mut e = buf_init(&s.rcpts, 128)
    mut e = buf_init(&s.data, 4096)
    mut e = buf_init(&s.user, 64)
    mut s.cfg = cfg
    mut s.name = smtp_copy(name)
    mut s.max = max
    mut s.at = SMTPD_AT_GREETING
    mut r = s
}

// TLS from the first byte (port 465): call it right after smtpd_open.
fn smtpd_tls_now(s: *Smtpd) (r: i64) {
    mut r = -1
    if s.cfg != 0 && s.io.t == 0 {
        mut s.io.t = tls_new(s.cfg)
        if s.io.t != 0 {
            mut s.at = SMTPD_AT_TLS
            mut s.implicit = 1
            mut r = 0
        }
    }
}

// f(address: string) (i64) decides about every recipient: 1 takes it.
fn smtpd_on_rcpt(s: *Smtpd, f: i64) {
    mut s.on_rcpt = f
}

// f(user: string, password: string) (i64) decides about a login: 1 lets
// in.  With required, mail is taken only after one.
fn smtpd_on_auth(s: *Smtpd, f: i64, required: bool) {
    mut s.on_auth = f
    mut s.need_auth = 0
    if required { mut s.need_auth = 1 }
}

// f(user: string, token: string) (i64) decides about a login by a bearer
// token of OAuth 2.0 (AUTH OAUTHBEARER and XOAUTH2, lib/sasl.al): 1 lets
// in.  A token that it refuses gets the JSON of RFC 7628 or of XOAUTH2,
// then 535.  With required, mail is taken only after a login.
fn smtpd_on_token(s: *Smtpd, f: i64, required: bool) {
    mut s.on_token = f
    if required { mut s.need_auth = 1 }
}

fn smtpd_fd(s: *Smtpd) (r: i64) {
    mut r = s.io.fd
}

// What to wait for on smtpd_fd: 4 room to write, else 1 something to read.
fn smtpd_events(s: *Smtpd) (r: i64) {
    mut r = 1
    if smtp_io_unsent(&s.io) { mut r = 4 }
}

fn smtpd_from(s: *Smtpd) (r: [u8]) {
    mut r = buf_view(&s.from)
}

fn smtpd_hello(s: *Smtpd) (r: [u8]) {
    mut r = buf_view(&s.hello)
}

fn smtpd_rcpt_count(s: *Smtpd) (r: i64) {
    mut r = s.count
}

// The recipient number i, from 0.
fn smtpd_rcpt(s: *Smtpd, i: i64) (r: [u8]) {
    let p: [u8] = buf_view(&s.rcpts)
    let a: i64 = 0
    let k: i64 = 0
    while k < i && a < p.len {
        while p[a] != 0 { mut a = a + 1 }
        mut a = a + 1
        mut k = k + 1
    }
    let e: i64 = a
    while e < p.len && p[e] != 0 { mut e = e + 1 }
    mut r = p[a..e]
}

// The text of the message: header lines, an empty line, the body.
fn smtpd_data(s: *Smtpd) (r: [u8]) {
    mut r = buf_view(&s.data)
}

// true when the message came with SMTPUTF8: its addresses may have UTF-8.
fn smtpd_utf8(s: *Smtpd) (r: bool) {
    mut r = s.utf8
}

// The address of the client as text ("192.0.2.1", "2001:db8::1") at the
// end of b; nothing when it is not known.
fn smtpd_peer(s: *Smtpd, b: *Buf) (r: i64) {
    let a = make(NetIp)
    mut r = net_peer(s.io.fd, a)
    if r >= 0 {
        let t: [u8] = make([u8], 64)
        let n: i64 = net_ip_text(a, t)
        if n > 0 { mut r = buf_add(b, t[0..n]) }
        free(t)
    }
    free(a)
}

// The trace fields that a server puts in front of a message it takes in
// (RFC 5321, 4.4), at the end of b, lines in CR LF:
//
//   Return-Path: <ann@example.org>
//   Received: from client.example.org ([192.0.2.1])
//       by mail.example.org with ESMTPS; Fri, 26 Dec 2026 01:02:03 +0000
//
// ESMTP, ESMTPS with TLS, ESMTPA after a login, ESMTPSA with both (RFC
// 3848), UTF8SMTP... for a message with SMTPUTF8 (RFC 6531); "for
// <address>" when it has one recipient.
fn smtpd_received(s: *Smtpd, b: *Buf) (r: i64) {
    mut r = buf_str(b, "Return-Path: <")
    mut r = buf_add(b, buf_view(&s.from))
    mut r = buf_str(b, ">\r\nReceived: from ")
    let h: [u8] = buf_view(&s.hello)
    if h.len == 0 { mut r = buf_str(b, "unknown") }
    for c in h {
        // the name the client gave, without what could break the field
        if c > ' ' && c != '(' && c != ')' && c != 127 { mut r = buf_byte(b, c) }
    }
    mut r = buf_str(b, " ([")
    mut r = smtpd_peer(s, b)
    mut r = buf_str(b, "])\r\n\tby ")
    mut r = buf_str(b, s.name)
    mut r = buf_str(b, " with ")
    if s.utf8 { mut r = buf_str(b, "UTF8SMTP") } else { mut r = buf_str(b, "ESMTP") }
    if s.secure == 1 { mut r = buf_byte(b, 'S') }
    if s.authed == 1 { mut r = buf_byte(b, 'A') }
    if s.count == 1 {
        mut r = buf_str(b, "\r\n\tfor <")
        mut r = buf_add(b, smtpd_rcpt(s, 0))
        mut r = buf_byte(b, '>')
    }
    mut r = buf_str(b, "; ")
    smtp_date(b, __time_ns() / 1000000000)
    mut r = buf_str(b, "\r\n")
}

// 1 when the connection has TLS, 1 when the client has logged in.
fn smtpd_secure(s: *Smtpd) (r: bool) {
    mut r = s.secure == 1
}

fn smtpd_authed(s: *Smtpd) (r: bool) {
    mut r = s.authed == 1
}

// One line of an answer: the number, the text, CR LF.
fn smtpd_say(s: *Smtpd, code: i64, text: string) (r: i64) {
    mut r = buf_num(&s.io.out, code)
    mut r = buf_byte(&s.io.out, ' ')
    mut r = buf_str(&s.io.out, text)
    mut r = buf_str(&s.io.out, "\r\n")
}

// Forget the message that was being given.
fn smtpd_reset(s: *Smtpd) (r: i64) {
    mut s.utf8 = false
    mut r = buf_clear(&s.from)
    mut r = buf_clear(&s.rcpts)
    mut r = buf_clear(&s.data)
    mut s.has_from = 0
    mut s.count = 0
    mut s.too_big = 0
}

// The message is taken: 250, and the next one may come.
fn smtpd_accept(s: *Smtpd) (r: i64) {
    mut r = 0
    if s.at == SMTPD_AT_ANSWER {
        mut r = smtpd_say(s, 250, "2.0.0 OK")
        mut r = smtpd_reset(s)
        mut s.at = SMTPD_AT_COMMAND
    }
}

// The message is refused with the number (a 4xx for "later", a 5xx for
// "never") and the text.
fn smtpd_reject(s: *Smtpd, code: i64, text: string) (r: i64) {
    mut r = 0
    if s.at == SMTPD_AT_ANSWER {
        mut r = smtpd_say(s, code, text)
        mut r = smtpd_reset(s)
        mut s.at = SMTPD_AT_COMMAND
    }
}

// Close the socket and give the memory back.
fn smtpd_close(s: *Smtpd) (r: i64) {
    mut r = net_close(s.io.fd)
    smtp_io_free(&s.io)
    buf_free(&s.hello)
    buf_free(&s.from)
    buf_free(&s.rcpts)
    buf_free(&s.data)
    buf_free(&s.user)
    __release(s.name, __str_len(s.name) + 1)
    free(s)
}

// The address of MAIL FROM:<a> or RCPT TO:<a> in the line p from at on,
// at the end of b: 1, or 0 when there is none.
fn smtpd_path(p: [u8], at: i64, b: *Buf, utf8: bool) (r: i64) {
    let i: i64 = at
    while i < p.len && p[i] == ' ' { mut i = i + 1 }
    mut r = 0
    if i < p.len && p[i] == '<' {
        let e: i64 = i + 1
        while e < p.len && p[e] != '>' { mut e = e + 1 }
        if e < p.len {
            // a route in front ("@a,@b:user@c") is left out
            let a: i64 = i + 1
            for k in i + 1..e {
                if p[k] == ':' { mut a = k + 1 }
            }
            if smtp_addr_ok8(p[a..e], utf8) {
                mut r = buf_add(b, p[a..e])
                mut r = 1
            }
        }
    }
}

// The number behind SIZE= in the parameters of MAIL, or 0.
fn smtpd_size(p: [u8]) (r: i64) {
    mut r = 0
    for i in 0..p.len {
        if smtp_has(p, i, " size=") {
            let k: i64 = i + 6
            while k < p.len && p[k] >= '0' && p[k] <= '9' && r < 1000000000000 {
                mut r = r * 10 + p[k] - '0'
                mut k = k + 1
            }
        }
    }
}

// The answer to EHLO: the name and what this server can do.
fn smtpd_ehlo(s: *Smtpd) (r: i64) {
    let o: *Buf = &s.io.out
    mut r = buf_str(o, "250-")
    mut r = buf_str(o, s.name)
    mut r = buf_str(o, "\r\n250-SIZE ")
    mut r = buf_num(o, s.max)
    mut r = buf_str(o, "\r\n250-8BITMIME\r\n250-PIPELINING\r\n250-SMTPUTF8\r\n250-ENHANCEDSTATUSCODES\r\n")
    if s.cfg != 0 && s.secure == 0 { mut r = buf_str(o, "250-STARTTLS\r\n") }
    if (s.on_auth != 0 || s.on_token != 0) && s.secure == 1 {
        mut r = buf_str(o, "250-AUTH")
        if s.on_auth != 0 { mut r = buf_str(o, " PLAIN LOGIN") }
        if s.on_token != 0 { mut r = buf_str(o, " OAUTHBEARER XOAUTH2") }
        mut r = buf_str(o, "\r\n")
    }
    mut r = buf_str(o, "250 HELP\r\n")
}

// A login with the name and the password (zero-ended strings at u and p).
fn smtpd_login(s: *Smtpd, u: i64, p: i64) (r: i64) {
    mut r = 0
    if __call_fn(s.on_auth, u, p) == 1 {
        mut s.authed = 1
        mut r = smtpd_say(s, 235, "2.7.0 logged in")
    } else {
        mut r = smtpd_say(s, 535, "5.7.8 the name or the password is wrong")
        mut s.bad = s.bad + 5
    }
}

// The token of AUTH OAUTHBEARER or XOAUTH2 (s.mech) in the base64 text b:
// the program's function decides; a token that it refuses gets the JSON
// of a refusal, and 535 after the client's end.
fn smtpd_token(s: *Smtpd, b: [u8]) (r: i64) {
    let d = make(Buf)
    let user = make(Buf)
    let token = make(Buf)
    mut r = buf_init(d, b.len + 16)
    mut r = buf_init(user, 64)
    mut r = buf_init(token, 256)
    if smtp_unb64(d, b) < 0 {
        mut r = smtpd_say(s, 501, "5.5.2 this is not base64")
        mut s.bad = s.bad + 1
    } else if !sasl_bearer_read(buf_view(d), s.mech, user, token) {
        mut r = smtpd_say(s, 501, "5.5.2 this is no login by a token")
        mut s.bad = s.bad + 1
    } else {
        mut r = buf_byte(user, 0)
        mut r = buf_byte(token, 0)
        if __call_fn(s.on_token, buf_ptr(user), buf_ptr(token)) == 1 {
            mut s.authed = 1
            mut r = smtpd_say(s, 235, "2.7.0 logged in")
        } else {
            let j = make(Buf)
            mut r = buf_init(j, 64)
            mut r = sasl_bearer_error(j, s.mech)
            mut r = buf_str(&s.io.out, "334 ")
            mut r = smtp_b64(&s.io.out, buf_view(j))
            mut r = buf_str(&s.io.out, "\r\n")
            buf_free(j)
            free(j)
            mut s.at = SMTPD_AT_TOKEN_END
            mut s.bad = s.bad + 5
        }
    }
    sasl_wipe(d, 0)
    sasl_wipe(token, 0)
    buf_free(d)
    free(d)
    buf_free(user)
    free(user)
    buf_free(token)
    free(token)
}

// AUTH PLAIN with the base64 text b: a zero byte, the name, a zero byte,
// the password (an identity in front of the first zero byte is not used).
fn smtpd_auth_plain(s: *Smtpd, b: [u8]) (r: i64) {
    let d = make(Buf)
    let e: i64 = buf_init(d, 256)
    let n: i64 = smtp_unb64(d, b)
    mut e = buf_byte(d, 0)
    let p: [u8] = buf_view(d)
    let z1: i64 = 0
    while z1 < n && p[z1] != 0 { mut z1 = z1 + 1 }
    let z2: i64 = z1 + 1
    while z2 < n && p[z2] != 0 { mut z2 = z2 + 1 }
    if n < 0 || z1 >= n || z2 >= n {
        mut r = smtpd_say(s, 501, "5.5.2 this is not a login of AUTH PLAIN")
    } else {
        mut r = smtpd_login(s, buf_ptr(d) + z1 + 1, buf_ptr(d) + z2 + 1)
    }
    buf_free(d)
    free(d)
}

// The longest line that may come now: a line of AUTH, or an answer in
// its exchange, may be as long as RFC 4954 says, as a token is long.
fn smtpd_line_max(s: *Smtpd) (r: i64) {
    mut r = SMTPD_LINE_MAX
    if s.at != SMTPD_AT_COMMAND || smtp_has(buf_view(&s.io.inb), 0, "auth ") { mut r = SMTPD_AUTH_LINE_MAX }
}

// One command line (without its CR LF).
fn smtpd_command(s: *Smtpd, p: [u8]) (r: i64) {
    mut r = 0
    let ok: bool = true
    if smtp_has(p, 0, "ehlo") || smtp_has(p, 0, "helo") {
        mut r = buf_clear(&s.hello)
        if p.len > 5 { mut r = buf_add(&s.hello, p[5..p.len]) }
        mut r = smtpd_reset(s)
        if smtp_has(p, 0, "ehlo") {
            mut r = smtpd_ehlo(s)
        } else {
            mut r = smtpd_say(s, 250, s.name)
        }
    } else if smtp_has(p, 0, "starttls") {
        if s.cfg == 0 || s.secure == 1 {
            mut r = smtpd_say(s, 502, "5.5.1 no STARTTLS here")
            mut ok = false
        } else {
            mut r = smtpd_say(s, 220, "2.0.0 ready for TLS")
            mut s.at = SMTPD_AT_TLS
        }
    } else if smtp_has(p, 0, "auth") {
        // the mechanism, and what follows it (a response in base64)
        let ma: i64 = 4
        while ma < p.len && p[ma] == ' ' { mut ma = ma + 1 }
        let mz: i64 = ma
        while mz < p.len && p[mz] != ' ' { mut mz = mz + 1 }
        let mech: i64 = sasl_mech(p[ma..mz])
        let ir: i64 = mz
        while ir < p.len && p[ir] == ' ' { mut ir = ir + 1 }
        if (s.on_auth == 0 && s.on_token == 0) || s.secure == 0 {
            mut r = smtpd_say(s, 502, "5.5.1 no login here (it needs TLS)")
            mut ok = false
        } else if s.authed == 1 {
            mut r = smtpd_say(s, 503, "5.5.1 logged in already")
        } else if s.on_auth != 0 && smtp_has(p, 4, " plain ") {
            mut r = smtpd_auth_plain(s, p[11..p.len])
        } else if s.on_auth != 0 && smtp_has(p, 4, " login") {
            // "Username:" in base64
            mut r = smtpd_say(s, 334, "VXNlcm5hbWU6")
            mut s.at = SMTPD_AT_LOGIN_USER
        } else if s.on_token != 0 && mech != 0 {
            mut s.mech = mech
            if ir < p.len {
                mut r = smtpd_token(s, p[ir..p.len])
            } else {
                mut r = smtpd_say(s, 334, "")
                mut s.at = SMTPD_AT_TOKEN
            }
        } else if s.on_auth != 0 {
            mut r = smtpd_say(s, 504, "5.5.4 AUTH PLAIN and AUTH LOGIN are the logins here")
            mut ok = false
        } else {
            mut r = smtpd_say(s, 504, "5.5.4 AUTH OAUTHBEARER and XOAUTH2 are the logins here")
            mut ok = false
        }
    } else if smtp_has(p, 0, "mail from:") {
        if s.need_auth == 1 && s.authed == 0 {
            mut r = smtpd_say(s, 530, "5.7.0 log in first")
            mut ok = false
        } else if s.has_from == 1 {
            mut r = smtpd_say(s, 503, "5.5.1 one MAIL for a message")
            mut ok = false
        } else if smtpd_size(p) > s.max {
            mut r = smtpd_say(s, 552, "5.3.4 the message is larger than this server takes")
        } else {
            mut r = buf_clear(&s.from)
            // the parameter SMTPUTF8 lets the addresses have UTF-8
            mut s.utf8 = false
            for k in 10..p.len {
                if smtp_has(p, k, " smtputf8") && (k + 9 == p.len || p[k + 9] == ' ') { mut s.utf8 = true }
            }
            // <> is the sender of a report: no address
            let e: i64 = 10
            while e < p.len && p[e] == ' ' { mut e = e + 1 }
            if e + 1 < p.len && p[e] == '<' && p[e + 1] == '>' {
                mut s.has_from = 1
            } else if smtpd_path(p, 10, &s.from, s.utf8) == 1 {
                mut s.has_from = 1
            }
            if s.has_from == 1 {
                mut r = smtpd_say(s, 250, "2.1.0 OK")
            } else {
                mut r = smtpd_say(s, 501, "5.1.7 MAIL FROM:<address>")
                mut ok = false
            }
        }
    } else if smtp_has(p, 0, "rcpt to:") {
        if s.has_from == 0 {
            mut r = smtpd_say(s, 503, "5.5.1 MAIL first")
            mut ok = false
        } else if s.count >= 100 {
            mut r = smtpd_say(s, 452, "4.5.3 too many recipients")
        } else {
            let before: i64 = buf_len(&s.rcpts)
            if smtpd_path(p, 8, &s.rcpts, s.utf8) == 1 {
                mut r = buf_byte(&s.rcpts, 0)
                let take: i64 = 1
                if s.on_rcpt != 0 { mut take = __call_fn(s.on_rcpt, buf_ptr(&s.rcpts) + before) }
                if take == 1 {
                    mut s.count = s.count + 1
                    mut r = smtpd_say(s, 250, "2.1.5 OK")
                } else {
                    mut r = buf_cut(&s.rcpts, before)
                    mut r = smtpd_say(s, 550, "5.1.1 no such recipient here")
                }
            } else {
                mut r = buf_cut(&s.rcpts, before)
                mut r = smtpd_say(s, 501, "5.1.3 RCPT TO:<address>")
                mut ok = false
            }
        }
    } else if smtp_has(p, 0, "data") {
        if s.count == 0 {
            mut r = smtpd_say(s, 503, "5.5.1 MAIL and RCPT first")
            mut ok = false
        } else {
            mut r = smtpd_say(s, 354, "the text, then a line with a dot")
            mut r = buf_clear(&s.data)
            mut s.line_start = 1
            mut s.too_big = 0
            mut s.at = SMTPD_AT_TEXT
        }
    } else if smtp_has(p, 0, "rset") {
        mut r = smtpd_reset(s)
        mut r = smtpd_say(s, 250, "2.0.0 OK")
    } else if smtp_has(p, 0, "noop") {
        mut r = smtpd_say(s, 250, "2.0.0 OK")
    } else if smtp_has(p, 0, "vrfy") {
        mut r = smtpd_say(s, 252, "2.1.5 send the message and see")
    } else if smtp_has(p, 0, "help") {
        mut r = smtpd_say(s, 214, "2.0.0 EHLO STARTTLS AUTH MAIL RCPT DATA RSET NOOP QUIT")
    } else if smtp_has(p, 0, "quit") {
        mut r = smtpd_say(s, 221, "2.0.0 bye")
        mut s.at = SMTPD_AT_BYE
    } else {
        mut r = smtpd_say(s, 500, "5.5.2 no such command")
        mut ok = false
    }
    if ok {
        mut s.bad = 0
    } else {
        mut s.bad = s.bad + 1
    }
    if s.bad > 20 && s.at != SMTPD_AT_BYE {
        mut r = smtpd_say(s, 421, "4.7.0 too many commands that this server does not take")
        mut s.at = SMTPD_AT_BYE
    }
}

// The bytes of the text of a message, as far as they have come: 1 when
// the line with the dot came (the bytes behind it stay in io.inb).
fn smtpd_text(s: *Smtpd) (r: i64) {
    let p: [u8] = buf_view(&s.io.inb)
    let i: i64 = 0
    let used: i64 = 0
    let e: i64 = 0
    mut r = 0
    while r == 0 && i < p.len {
        // a whole line, or the piece of one that is there
        let nl: i64 = i
        while nl < p.len && p[nl] != '\n' { mut nl = nl + 1 }
        if s.line_start == 1 && nl >= p.len && nl - i < 3 {
            // too short to tell a line with a dot from another one
            mut i = p.len
        } else {
            let a: i64 = i
            if s.line_start == 1 && p[a] == '.' {
                if nl < p.len && (nl == a + 1 || (nl == a + 2 && p[a + 1] == '\r')) {
                    // the end of the text
                    mut r = 1
                    mut used = nl + 1
                } else {
                    // a dot that the client doubled
                    mut a = a + 1
                }
            }
            if r == 0 {
                let hi: i64 = nl
                if nl < p.len { mut hi = nl + 1 }
                if buf_len(&s.data) + hi - a > s.max {
                    mut s.too_big = 1
                } else {
                    mut e = buf_add(&s.data, p[a..hi])
                }
                mut s.line_start = 0
                if nl < p.len { mut s.line_start = 1 }
                mut used = hi
                mut i = hi
            }
        }
    }
    mut e = buf_drop(&s.io.inb, used)
}

// Go on as far as it can without waiting.  SMTPD_MESSAGE: a message is in
// (smtpd_from, smtpd_rcpt, smtpd_data) and waits for smtpd_accept or
// smtpd_reject; SMTPD_CLOSED: the connection has ended (smtpd_close);
// SMTPD_MORE: wait for the socket.
fn smtpd_step(s: *Smtpd) (r: i64) {
    mut r = SMTPD_MORE
    let e: i64 = 0
    if s.at == SMTPD_AT_CLOSED {
        mut r = SMTPD_CLOSED
        return
    }
    if s.at == SMTPD_AT_TLS {
        // the line "220 ready" goes out in plain text first
        if s.io.t == 0 {
            mut e = smtp_io_flush(&s.io)
            if buf_len(&s.io.out) == 0 {
                mut s.io.t = tls_new(s.cfg)
                // what came in plain text behind STARTTLS is not trusted
                mut e = buf_clear(&s.io.inb)
            }
        }
        if s.io.t != 0 {
            let k: i64 = tls_recv(s.io.t, s.io.fd, &s.io.inb)
            if tls_ready(s.io.t) == 1 {
                // a connection that began with TLS gets its greeting now
                mut s.at = SMTPD_AT_COMMAND
                if s.implicit == 1 {
                    mut s.at = SMTPD_AT_GREETING
                    mut s.implicit = 0
                }
                mut s.secure = 1
                // a client says EHLO again; what it said before is gone
                mut e = buf_clear(&s.hello)
                mut e = smtpd_reset(s)
            } else if k == 0 || k == -2 {
                mut s.at = SMTPD_AT_CLOSED
                mut r = SMTPD_CLOSED
                return
            }
        }
    }
    if s.at == SMTPD_AT_GREETING {
        mut e = buf_str(&s.io.out, "220 ")
        mut e = buf_str(&s.io.out, s.name)
        mut e = buf_str(&s.io.out, " ESMTP\r\n")
        mut s.at = SMTPD_AT_COMMAND
    }
    if s.at != SMTPD_AT_TLS && s.at != SMTPD_AT_ANSWER {
        let k: i64 = 0
        if s.at != SMTPD_AT_BYE { mut k = smtp_io_read(&s.io) }
        let go: bool = true
        while go {
            mut go = false
            if s.at == SMTPD_AT_TEXT {
                if smtpd_text(s) == 1 {
                    if s.too_big == 1 {
                        mut e = smtpd_say(s, 552, "5.3.4 the message is larger than this server takes")
                        mut e = smtpd_reset(s)
                        mut s.at = SMTPD_AT_COMMAND
                        mut go = true
                    } else {
                        mut s.at = SMTPD_AT_ANSWER
                        mut r = SMTPD_MESSAGE
                    }
                }
            } else if s.at == SMTPD_AT_COMMAND || s.at == SMTPD_AT_LOGIN_USER || s.at == SMTPD_AT_LOGIN_PASS || s.at == SMTPD_AT_TOKEN || s.at == SMTPD_AT_TOKEN_END {
                let nl: i64 = smtp_line_end(&s.io, 0)
                if nl >= 0 {
                    let p: [u8] = buf_view(&s.io.inb)
                    let hi: i64 = nl
                    if hi > 0 && p[hi - 1] == '\r' { mut hi = hi - 1 }
                    if s.at == SMTPD_AT_COMMAND {
                        mut e = smtpd_command(s, p[0..hi])
                    } else if s.at == SMTPD_AT_TOKEN {
                        mut s.at = SMTPD_AT_COMMAND
                        if hi == 1 && p[0] == '*' {
                            mut e = smtpd_say(s, 501, "5.0.0 AUTH cancelled")
                        } else {
                            mut e = smtpd_token(s, p[0..hi])
                        }
                    } else if s.at == SMTPD_AT_TOKEN_END {
                        // ^A or an empty line: the end of the exchange
                        mut s.at = SMTPD_AT_COMMAND
                        mut e = smtpd_say(s, 535, "5.7.8 the token is not taken")
                    } else if s.at == SMTPD_AT_LOGIN_USER {
                        mut e = buf_clear(&s.user)
                        if smtp_unb64(&s.user, p[0..hi]) < 0 {
                            mut e = smtpd_say(s, 501, "5.5.2 this is not base64")
                            mut s.at = SMTPD_AT_COMMAND
                        } else {
                            mut e = buf_byte(&s.user, 0)
                            // "Password:" in base64
                            mut e = smtpd_say(s, 334, "UGFzc3dvcmQ6")
                            mut s.at = SMTPD_AT_LOGIN_PASS
                        }
                    } else {
                        let at: i64 = buf_len(&s.user)
                        mut s.at = SMTPD_AT_COMMAND
                        if smtp_unb64(&s.user, p[0..hi]) < 0 {
                            mut e = smtpd_say(s, 501, "5.5.2 this is not base64")
                        } else {
                            mut e = buf_byte(&s.user, 0)
                            mut e = smtpd_login(s, buf_ptr(&s.user), buf_ptr(&s.user) + at)
                        }
                        mut e = buf_clear(&s.user)
                    }
                    mut e = buf_drop(&s.io.inb, nl + 1)
                    // after STARTTLS nothing more is read in plain text
                    if s.at != SMTPD_AT_TLS { mut go = true }
                } else if buf_len(&s.io.inb) > smtpd_line_max(s) {
                    mut e = smtpd_say(s, 500, "5.5.2 the line is too long")
                    mut s.at = SMTPD_AT_BYE
                }
            }
        }
        mut e = smtp_io_flush(&s.io)
        if s.at == SMTPD_AT_BYE && !smtp_io_unsent(&s.io) { mut s.at = SMTPD_AT_CLOSED }
        if (k < 0 || e < 0) && r != SMTPD_MESSAGE { mut s.at = SMTPD_AT_CLOSED }
        if s.at == SMTPD_AT_CLOSED { mut r = SMTPD_CLOSED }
    } else if s.at == SMTPD_AT_ANSWER {
        // the answer of the program is still to come: nothing is read
        mut e = smtp_io_flush(&s.io)
    }
}
