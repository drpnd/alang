// lib/imap.al: a client of IMAP (RFC 3501, IMAP4rev1): the mail of a
// mailbox at a server, read and moved, over TLS from the first byte (port
// 993, RFC 8314), with STARTTLS (143), or plain, with coroutines or
// without, and never blocking.
//
//   let cfg: *TlsConfig = tls_config()
//   let n: i64 = tls_config_system_roots(cfg)
//   let c: *Imap = imap_new(cfg, "imap.example.com", 993, IMAP_TLS)
//   imap_login(c, "me@example.com", "password")     // or imap_oauth(c, user, token)
//   let sel: *ImapCmd = imap_select(c, "INBOX")
//   let s: *ImapCmd = imap_search(c, "UNSEEN")
//   ... without coroutines:
//   while !imap_done(s) && imap_wait(c, 10000) { }
//   ... or in a coroutine:
//   while !imap_done(s) && !imap_closed(c) {
//       if imap_events(c) == 4 { io_wait_write(imap_fd(c)) } else { io_wait_read_for(imap_fd(c), imap_due(c)) }
//       let e: i64 = imap_step(c)
//   }
//   for uid in imap_uids(s) {
//       let f: *ImapCmd = imap_fetch(c, uid, 50000000)   // the whole message, at most 50 MB
//       ... wait for imap_done(f), then imap_data(f) is the message
//       imap_flags(c, uid, IMAP_ADD, "\\Seen")
//       imap_move(c, uid, "Archive")
//   }
//   imap_idle(c)                  // news come: imap_news(c), imap_exists(c)
//   imap_logout(c)                // LOGOUT once nothing waits
//   imap_free(c)
//
// Each call that asks the server something gives an *ImapCmd: the
// commands go out one after another, each when the one before it is done.
// imap_done(cmd) says whether it is; imap_status(cmd) is IMAP_OK, IMAP_NO
// or IMAP_BAD (the server's answer), or -1 the connection ended, -2 an
// argument that cannot be sent, -3 the server cannot be reached, -4 no
// login this client can do (or no TLS for a password), -5 a message larger
// than the limit, -6 no such message; imap_text(cmd) is the text of the
// answer, g_imap_err why a failure happened.  imap_forget(c, cmd) gives a
// command that is done back; else it stays until imap_free.  What a command gave:
// imap_uids (SEARCH), imap_data, imap_size and imap_flags_of (FETCH),
// imap_list_count, imap_list_name and imap_list_flags (LIST), the lines
// of imap_command (any other command).
//
// The login: AUTHENTICATE PLAIN when the server offers it, else LOGIN;
// imap_oauth sends a bearer token with OAUTHBEARER (RFC 7628) or XOAUTH2,
// whichever the server offers.  A password or a token goes out only over
// TLS, unless the mode is IMAP_PLAIN.  With a TlsConfig the server's
// certificate is checked against its roots and the name host.
//
// imap_select and imap_examine (read-only) open a mailbox: imap_exists,
// imap_uidvalidity and imap_uidnext tell about it.  imap_search sends UID
// SEARCH with the criteria as they are given ("UNSEEN", "SINCE
// 1-Jan-2027", "ALL"; ASCII, a string in them quoted by the caller).
// imap_fetch takes a whole message with UID FETCH and BODY.PEEK[], which
// does not mark it read, in pieces (imap_piece, 1 MiB by default), with its
// size and its flags; imap_fetch_first takes its first bytes only, for a
// program that reads the text and leaves the attachments at the server.
// imap_flags changes flags (UID STORE), imap_move
// moves a message: UID MOVE (RFC 6851) when the server has it, else UID
// COPY, \Deleted and UID EXPUNGE (UIDPLUS), or EXPUNGE, which takes out
// every message marked \Deleted.  Names of mailboxes are UTF-8 here and
// modified UTF-7 on the wire (imap_utf7, imap_from_utf7).
//
// imap_idle(c) waits with IDLE (RFC 2177) for news of the mailbox: the
// counts of imap_news(c), imap_exists(c).  It ends when another command
// is given, or with imap_idle_done(c), and it is sent again after 28
// minutes, before a server may close a quiet connection (imap_due(c) says
// how long a wait may last).
//
// Every length is checked: a response of the server is at most
// imap_max(c) bytes (64 MiB and a little by default), a line without a
// literal 64 KiB; strings go out as atoms, quoted strings or literals
// (LITERAL+ when the server has it); what the server sends of mailbox
// names, flags and texts comes back as it is.
//
// The server side of IMAP is lib/imapd.al.
//
// Import it as import "lib/imap.al" (it imports lib/tls.al, lib/dns.al,
// lib/base64.al and the libraries they import).

import "lib/buf.al"
import "lib/net.al"
import "lib/dns.al"
import "lib/tls.al"
import "lib/str.al"
import "lib/base64.al"

// How the connection is protected.
const IMAP_PLAIN = 0        // not at all
const IMAP_STARTTLS = 1     // STARTTLS after the greeting (port 143)
const IMAP_TLS = 2          // TLS from the first byte (port 993)

// The answers to a command.
const IMAP_OK = 1
const IMAP_NO = 2
const IMAP_BAD = 3

// imap_flags: what happens to the flags.
const IMAP_ADD = 1          // +FLAGS
const IMAP_REMOVE = 2       // -FLAGS
const IMAP_SET = 3          // FLAGS: these and no others

// The steps of the connection.
const IMAP_AT_NONE = 0      // no connection yet
const IMAP_AT_CONNECT = 1   // the socket connects
const IMAP_AT_TLS = 2       // the handshake of TLS
const IMAP_AT_GREETING = 3  // waits for the greeting
const IMAP_AT_READY = 4     // commands go and come
const IMAP_AT_CLOSED = 5    // the connection has ended

// The kinds of commands.
const IMAP_K_CAPABILITY = 1
const IMAP_K_STARTTLS = 2
const IMAP_K_LOGIN = 3
const IMAP_K_AUTH = 4
const IMAP_K_SELECT = 5
const IMAP_K_SEARCH = 6
const IMAP_K_FETCH = 7
const IMAP_K_STORE = 8
const IMAP_K_MOVE = 9
const IMAP_K_IDLE = 10
const IMAP_K_LIST = 11
const IMAP_K_LOGOUT = 12
const IMAP_K_OTHER = 13
const IMAP_K_NOOP = 14

// The ways to log in.
const IMAP_AUTH_PASSWORD = 1
const IMAP_AUTH_TOKEN = 2

const IMAP_LINE_MAX = 65536             // a line without literals
const IMAP_IDLE_MS = 1680000            // 28 minutes

let g_imap_err: string = ""     // why the last failure happened

// === The connection: plain or through TLS ===

struct ImapIo {
    fd: i64,
    t: *Tls,            // 0: plain
    inb: Buf,           // the bytes that came
    out: Buf,           // the bytes to send
    ended: i64
}

// Read what came into io.inb: 1 when bytes came, 0 when none did, -1 when
// the connection has ended.
fn imap_io_read(io: *ImapIo) (r: i64) {
    mut r = 0
    if io.t != 0 {
        let k: i64 = tls_recv(io.t, io.fd, &io.inb)
        if k > 0 { mut r = 1 }
        if k == 0 || k == 0 - 2 { mut r = 0 - 1 }
    } else {
        let go: bool = true
        while go {
            let e: i64 = buf_room(&io.inb, 65536)
            let k: i64 = net_recv(io.fd, buf_ptr(&io.inb) + buf_len(&io.inb), 65536)
            if k > 0 {
                mut io.inb.len = io.inb.len + k
                mut r = 1
            } else {
                mut go = false
                if k == 0 || net_again(k) == 0 { mut r = 0 - 1 }
            }
        }
    }
    if r < 0 { mut io.ended = 1 }
}

// Send what waits in io.out, as far as the socket takes it: 0, or -1.
fn imap_io_flush(io: *ImapIo) (r: i64) {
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
        if k < 0 && net_again(k) == 0 { mut r = 0 - 1 }
    }
    if r < 0 { mut io.ended = 1 }
}

fn imap_io_unsent(io: *ImapIo) (r: bool) {
    mut r = buf_len(&io.out) > 0
    if io.t != 0 && tls_left(io.t) > 0 { mut r = true }
}

// === Commands ===

struct ImapCmd {
    kind: i64,
    tag: i64,           // the number of its tag (A1, A2, ...)
    text: Buf,          // the command as it goes out, without its tag
    cuts: [i64],        // where a literal's bytes start, which wait for "+"
    ncuts: i64,
    sent: i64,          // how far text has gone out
    started: bool,
    status: i64,        // 0 while it waits; IMAP_OK, IMAP_NO, IMAP_BAD or below 0
    reply: Buf,         // the text of the server's answer
    uids: Buf,          // SEARCH: the numbers, 8 bytes each
    data: Buf,          // FETCH: the message; OTHER: the lines; LIST: the names
    meta: Buf,          // LIST: the flags of each name; FETCH: the flags
    ends: Buf,          // LIST: where each name and its flags end (8 bytes each)
    count: i64,
    uid: i64,           // FETCH, STORE, MOVE: the message
    size: i64,          // FETCH: RFC822.SIZE, -1 unknown
    max: i64,           // FETCH: the most bytes taken
    got: bool,          // FETCH: the server sent the message
    cut: bool,          // FETCH: a message larger than max is cut there (imap_fetch_first)
    step: i64,          // MOVE without MOVE: 0 COPY, 1 STORE, 2 EXPUNGE
    arg: Buf,           // MOVE: the mailbox, as it goes out; STORE: the flags
    mech: i64,          // AUTH: 1 PLAIN, 2 OAUTHBEARER, 3 XOAUTH2
    examine: bool,
    internal: bool,
    next: *ImapCmd
}

struct Imap {
    cfg: *TlsConfig,
    host: string,
    port: i64,
    mode: i64,
    io: ImapIo,
    at: i64,
    secure: bool,
    authed: bool,
    caps: Buf,          // the capabilities, in upper case, a space after each
    has_caps: bool,
    first: *ImapCmd,
    last: *ImapCmd,
    cur: *ImapCmd,
    tags: i64,
    plus: bool,         // the command waits for "+"
    logout: bool,
    // the mailbox that is selected
    exists: i64,
    recent: i64,
    uidvalidity: i64,
    uidnext: i64,
    news: i64,
    readonly: bool,
    // IDLE
    idling: bool,       // the server said "+": the command is IDLE
    idle_since: i64,    // when, in ms of __time_ns
    idle_ms: i64,       // how long until it is sent again
    done_sent: bool,
    again: bool,        // send IDLE again after its OK
    end_idle: bool,     // imap_idle_done came before the server's "+"
    // reading
    scan: i64,          // how far the response under way was read
    max: i64,           // the most bytes of a response
    piece: i64          // FETCH in pieces of this many bytes
}

fn imap_copy(s: string) (r: string) {
    let n: i64 = str_len(s)
    let p: i64 = __malloc(n + 1)
    buf_copy(p, s, n)
    __byte_store(p, n, 0)
    mut r = p
}

// A client of the server host at port.  cfg is a TlsConfig with roots for
// IMAP_STARTTLS and IMAP_TLS, and may be 0 for IMAP_PLAIN.
fn imap_new(cfg: *TlsConfig, host: string, port: i64, mode: i64) (r: *Imap) {
    let c = make(Imap)
    mut c.cfg = cfg
    mut c.host = imap_copy(host)
    mut c.port = port
    mut c.mode = mode
    mut c.io.fd = 0 - 1
    let e: i64 = buf_init(&c.io.inb, 65536)
    mut e = buf_init(&c.io.out, 4096)
    mut e = buf_init(&c.caps, 256)
    mut c.idle_ms = IMAP_IDLE_MS
    mut c.max = 67108864 + 65536
    mut c.piece = 1048576
    mut r = c
}

// The most bytes a response of the server may have (64 MiB and 64 KiB by
// default): a larger one ends the connection.
fn imap_max(c: *Imap, n: i64) {
    mut c.max = n
}

// The size of the pieces in which imap_fetch takes a message.
fn imap_piece(c: *Imap, n: i64) {
    if n >= 1024 { mut c.piece = n }
}

// How long IDLE lasts before it is sent again (ms; 28 minutes by default).
fn imap_idle_time(c: *Imap, ms: i64) {
    if ms > 0 { mut c.idle_ms = ms }
}

fn imap_fd(c: *Imap) (r: i64) {
    mut r = c.io.fd
}

// What to wait for on imap_fd: 4 room to write, else 1 something to read.
fn imap_events(c: *Imap) (r: i64) {
    mut r = 1
    if c.at == IMAP_AT_CONNECT || imap_io_unsent(&c.io) { mut r = 4 }
}

// The most milliseconds a wait may last before imap_step has work (IDLE
// to send again), or -1 for any.
fn imap_due(c: *Imap) (r: i64) {
    mut r = 0 - 1
    if c.idling && !c.done_sent {
        mut r = c.idle_since + c.idle_ms - __time_ns() / 1000000
        if r < 0 { mut r = 0 }
    }
}

fn imap_closed(c: *Imap) (r: bool) {
    mut r = c.at == IMAP_AT_CLOSED
}

// How many messages the mailbox has, as the server last said.
fn imap_exists(c: *Imap) (r: i64) {
    mut r = c.exists
}

fn imap_uidvalidity(c: *Imap) (r: i64) {
    mut r = c.uidvalidity
}

fn imap_uidnext(c: *Imap) (r: i64) {
    mut r = c.uidnext
}

// How many changes the server told of (EXISTS, EXPUNGE, FETCH that no
// command asked for) since the last call.
fn imap_news(c: *Imap) (r: i64) {
    mut r = c.news
    mut c.news = 0
}

// true when the server said it can do w (in upper case: "IDLE", "MOVE",
// "AUTH=PLAIN").
fn imap_can(c: *Imap, w: string) (r: bool) {
    let p: [u8] = buf_view(&c.caps)
    let n: i64 = str_len(w)
    mut r = false
    let i: i64 = 0
    while !r && i + n <= p.len {
        if (i == 0 || p[i - 1] == ' ') && (i + n == p.len || p[i + n] == ' ') {
            let same: bool = true
            for k in 0..n {
                if p[i + k] != str_at(w, k) { mut same = false }
            }
            if same { mut r = true }
        }
        mut i = i + 1
    }
}

fn imap_done(m: *ImapCmd) (r: bool) {
    mut r = m.status != 0
}

fn imap_ok(m: *ImapCmd) (r: bool) {
    mut r = m.status == IMAP_OK
}

fn imap_status(m: *ImapCmd) (r: i64) {
    mut r = m.status
}

// The text of the server's answer to the command.
fn imap_text(m: *ImapCmd) (r: [u8]) {
    mut r = buf_view(&m.reply)
}

// SEARCH: the numbers (UIDs) the server gave.
fn imap_uids(m: *ImapCmd) (r: [i64]) {
    mut r = view([i64], m.uids.ptr, m.uids.len / 8)
}

// FETCH: the message.  imap_command: the lines of the server that came
// with the answer, each with LF.
fn imap_data(m: *ImapCmd) (r: [u8]) {
    mut r = buf_view(&m.data)
}

// FETCH: the size of the message, -1 unknown.
fn imap_size(m: *ImapCmd) (r: i64) {
    mut r = m.size
}

// FETCH: its flags, as the server wrote them ("\Seen \Answered").
fn imap_flags_of(m: *ImapCmd) (r: [u8]) {
    mut r = buf_view(&m.meta)
}

// LIST: how many names came.
fn imap_list_count(m: *ImapCmd) (r: i64) {
    mut r = m.count
}

// LIST: the name i, in UTF-8 (from modified UTF-7).
fn imap_list_name(m: *ImapCmd, i: i64) (r: [u8]) {
    let ends: [i64] = view([i64], m.ends.ptr, m.ends.len / 8)
    let a: i64 = 0
    if i > 0 { mut a = ends[2 * i - 2] }
    mut r = buf_view(&m.data)[a..ends[2 * i]]
}

// LIST: the flags of the name i ("\HasNoChildren \Archive").
fn imap_list_flags(m: *ImapCmd, i: i64) (r: [u8]) {
    let ends: [i64] = view([i64], m.ends.ptr, m.ends.len / 8)
    let a: i64 = 0
    if i > 0 { mut a = ends[2 * i - 1] }
    mut r = buf_view(&m.meta)[a..ends[2 * i + 1]]
}

// A new command of the kind, at the end of the queue (at its head when
// first: the steps of the connection itself).
fn imap_cmd(c: *Imap, kind: i64, first: bool) (r: *ImapCmd) {
    let m = make(ImapCmd)
    mut m.kind = kind
    mut m.cuts = make([i64], 8)
    mut m.size = 0 - 1
    let e: i64 = buf_init(&m.text, 64)
    mut e = buf_init(&m.reply, 64)
    if first {
        mut m.internal = true
        // after the command that goes out now, before the others
        if c.cur != 0 {
            mut m.next = c.cur.next
            mut c.cur.next = m
            if c.last == c.cur { mut c.last = m }
        } else {
            mut m.next = c.first
            mut c.first = m
            if c.last == 0 { mut c.last = m }
        }
    } else {
        if c.last == 0 { mut c.first = m } else { mut c.last.next = m }
        mut c.last = m
        // a connection that has ended opens again for it
        if c.at == IMAP_AT_CLOSED && !c.logout { mut c.at = IMAP_AT_NONE }
    }
    mut r = m
}

// The command fails at once with the status.
fn imap_refuse(m: *ImapCmd, status: i64, why: string) (r: *ImapCmd) {
    mut m.status = status
    let e: i64 = buf_str(&m.reply, why)
    mut g_imap_err = why
    mut r = m
}

// true for a character of an atom (RFC 3501, ATOM-CHAR).
fn imap_atom_char(c: i64) (r: bool) {
    mut r = c > ' ' && c < 127 && c != '(' && c != ')' && c != '{' && c != '%' && c != '*' && c != '"' && c != '\\' && c != ']'
}

// The string s at the end of the command m: an atom when it can be, a
// quoted string when it has no CR, LF or byte above 126, else a literal.
fn imap_put_string(c: *Imap, m: *ImapCmd, s: [u8]) (r: i64) {
    let atom: bool = s.len > 0 && !imap_nil(s)
    let quoted: bool = true
    for i in 0..s.len {
        if !imap_atom_char(s[i]) { mut atom = false }
        if s[i] == '\r' || s[i] == '\n' || s[i] >= 127 || s[i] == 0 { mut quoted = false }
    }
    if atom {
        mut r = buf_add(&m.text, s)
    } else if quoted && s.len < 1024 {
        mut r = buf_byte(&m.text, '"')
        for i in 0..s.len {
            if s[i] == '"' || s[i] == '\\' { mut r = buf_byte(&m.text, '\\') }
            mut r = buf_byte(&m.text, s[i])
        }
        mut r = buf_byte(&m.text, '"')
    } else {
        mut r = buf_byte(&m.text, '{')
        mut r = buf_num(&m.text, s.len)
        if imap_can(c, "LITERAL+") || (imap_can(c, "LITERAL-") && s.len <= 4096) {
            mut r = buf_str(&m.text, "+}\r\n")
        } else {
            mut r = buf_str(&m.text, "}\r\n")
            if m.ncuts < m.cuts.len {
                mut m.cuts[m.ncuts] = m.text.len
                mut m.ncuts = m.ncuts + 1
            }
        }
        mut r = buf_add(&m.text, s)
    }
}

// true when s is NIL in any case (which an atom cannot be).
fn imap_nil(s: [u8]) (r: bool) {
    mut r = s.len == 3 && (s[0] == 'N' || s[0] == 'n') && (s[1] == 'I' || s[1] == 'i') && (s[2] == 'L' || s[2] == 'l')
}

// The name of a mailbox (UTF-8) at the end of the command, in modified
// UTF-7 as a string: false when it cannot be one.
fn imap_put_mailbox(c: *Imap, m: *ImapCmd, name: [u8]) (r: bool) {
    let b = make(Buf)
    let e: i64 = buf_init(b, name.len * 2 + 8)
    mut r = imap_utf7(b, name) >= 0 && name.len > 0
    if r { mut e = imap_put_string(c, m, buf_view(b)) }
    mut e = buf_free(b)
    free(b)
}

// true when the text has no CR, LF or NUL and only ASCII.
fn imap_text_ok(s: [u8]) (r: bool) {
    mut r = true
    for i in 0..s.len {
        if s[i] < ' ' || s[i] >= 127 { mut r = false }
    }
}

// === Modified UTF-7 (RFC 3501, 5.1.3) ===

// The digit of the base64 of modified UTF-7 for v (, in place of /).
fn imap_b64_digit(v: i64) (r: i64) {
    mut r = __byte_load("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+,", v & 63)
}

// The name s (UTF-8) in modified UTF-7 at the end of b: 1, or -1 when s
// is not UTF-8.
fn imap_utf7(b: *Buf, s: [u8]) (r: i64) {
    mut r = 1
    let i: i64 = 0
    let acc: i64 = 0
    let bits: i64 = 0
    let open: bool = false
    while i < s.len && r > 0 {
        let c: i64 = s[i]
        let cp: i64 = c
        let n: i64 = 1
        if c >= 128 {
            // a character of UTF-8, checked
            mut n = 0
            if c >= 0xc2 && c <= 0xdf { mut n = 2 }
            if c >= 0xe0 && c <= 0xef { mut n = 3 }
            if c >= 0xf0 && c <= 0xf4 { mut n = 4 }
            if n == 0 || i + n > s.len {
                mut r = 0 - 1
            } else {
                mut cp = c & (255 >> (n + 1))
                for k in 1..n {
                    let d: i64 = s[i + k]
                    if d < 0x80 || d > 0xbf { mut r = 0 - 1 }
                    mut cp = (cp << 6) | (d & 63)
                }
                if (n == 3 && cp < 0x800) || (n == 4 && (cp < 0x10000 || cp > 0x10ffff)) || (cp >= 0xd800 && cp <= 0xdfff) { mut r = 0 - 1 }
            }
        }
        if r > 0 {
            if cp >= 0x20 && cp <= 0x7e {
                if open {
                    if bits > 0 { let e: i64 = buf_byte(b, imap_b64_digit(acc << (6 - bits))) }
                    let e: i64 = buf_byte(b, '-')
                    mut open = false
                    mut bits = 0
                    mut acc = 0
                }
                let e: i64 = buf_byte(b, cp)
                if cp == '&' { mut e = buf_byte(b, '-') }
            } else {
                if !open {
                    let e: i64 = buf_byte(b, '&')
                    mut open = true
                }
                // UTF-16: one unit, or two for a character above FFFF
                let units: [i64] = [cp, 0 - 1]
                if cp >= 0x10000 {
                    mut units[0] = 0xd800 + ((cp - 0x10000) >> 10)
                    mut units[1] = 0xdc00 + ((cp - 0x10000) & 1023)
                }
                for u in 0..2 {
                    if units[u] >= 0 {
                        mut acc = (acc << 16) | units[u]
                        mut bits = bits + 16
                        while bits >= 6 {
                            mut bits = bits - 6
                            let e: i64 = buf_byte(b, imap_b64_digit(acc >> bits))
                        }
                        mut acc = acc & ((1 << bits) - 1)
                    }
                }
                free(units)
            }
        }
        mut i = i + n
    }
    if open {
        if bits > 0 { let e: i64 = buf_byte(b, imap_b64_digit(acc << (6 - bits))) }
        let e: i64 = buf_byte(b, '-')
    }
}

// The value of a digit of modified UTF-7, -1 for another character.
fn imap_b64_value(c: i64) (r: i64) {
    mut r = b64_value(c)
    if c == '/' { mut r = 0 - 1 }
    if c == ',' { mut r = 63 }
}

// The name s in modified UTF-7 as UTF-8 at the end of b: 1, or -1 when it
// is not modified UTF-7 (then what was right of it is there).
fn imap_from_utf7(b: *Buf, s: [u8]) (r: i64) {
    mut r = 1
    let i: i64 = 0
    while i < s.len && r > 0 {
        let c: i64 = s[i]
        if c != '&' {
            if c < 0x20 || c > 0x7e { mut r = 0 - 1 }
            let e: i64 = buf_byte(b, c)
            mut i = i + 1
        } else if i + 1 < s.len && s[i + 1] == '-' {
            let e: i64 = buf_byte(b, '&')
            mut i = i + 2
        } else {
            mut i = i + 1
            let acc: i64 = 0
            let bits: i64 = 0
            let high: i64 = 0
            let units: i64 = 0
            while i < s.len && s[i] != '-' && r > 0 {
                let v: i64 = imap_b64_value(s[i])
                if v < 0 {
                    mut r = 0 - 1
                } else {
                    mut acc = ((acc << 6) | v) & 0xffffff
                    mut bits = bits + 6
                    if bits >= 16 {
                        mut bits = bits - 16
                        let u: i64 = (acc >> bits) & 0xffff
                        mut units = units + 1
                        if u >= 0xd800 && u <= 0xdbff {
                            if high != 0 { mut r = 0 - 1 }
                            mut high = u
                        } else if u >= 0xdc00 && u <= 0xdfff {
                            if high == 0 {
                                mut r = 0 - 1
                            } else {
                                let e: i64 = imap_put_utf8(b, 0x10000 + ((high - 0xd800) << 10) + (u - 0xdc00))
                                mut high = 0
                            }
                        } else {
                            // ASCII that could be itself is not right here
                            if high != 0 || (u >= 0x20 && u <= 0x7e) { mut r = 0 - 1 }
                            let e: i64 = imap_put_utf8(b, u)
                        }
                    }
                }
                mut i = i + 1
            }
            // the bits left over are zeros, fewer than 6; a - ends it
            if i >= s.len || high != 0 || units == 0 || bits >= 6 || (acc & ((1 << bits) - 1)) != 0 { mut r = 0 - 1 }
            mut i = i + 1
        }
    }
}

// The character cp as UTF-8 at the end of b.
fn imap_put_utf8(b: *Buf, cp: i64) (r: i64) {
    if cp < 0x80 {
        mut r = buf_byte(b, cp)
    } else if cp < 0x800 {
        mut r = buf_byte(b, 0xc0 | (cp >> 6))
        mut r = buf_byte(b, 0x80 | (cp & 63))
    } else if cp < 0x10000 {
        mut r = buf_byte(b, 0xe0 | (cp >> 12))
        mut r = buf_byte(b, 0x80 | ((cp >> 6) & 63))
        mut r = buf_byte(b, 0x80 | (cp & 63))
    } else {
        mut r = buf_byte(b, 0xf0 | (cp >> 18))
        mut r = buf_byte(b, 0x80 | ((cp >> 12) & 63))
        mut r = buf_byte(b, 0x80 | ((cp >> 6) & 63))
        mut r = buf_byte(b, 0x80 | (cp & 63))
    }
}

// === The calls ===

struct ImapLogin {
    kind: i64,          // IMAP_AUTH_PASSWORD or IMAP_AUTH_TOKEN
    user: Buf,
    secret: Buf
}

// Log in with the name and the password: the command.
fn imap_login(c: *Imap, user: string, pass: string) (r: *ImapCmd) {
    mut r = imap_cmd(c, IMAP_K_LOGIN, false)
    let e: i64 = buf_str(&r.arg, user)
    mut e = buf_byte(&r.arg, 0)
    mut e = buf_str(&r.arg, pass)
    mut r.mech = IMAP_AUTH_PASSWORD
}

// Log in with the name and a bearer token of OAuth 2.0: the command.
fn imap_oauth(c: *Imap, user: string, token: string) (r: *ImapCmd) {
    mut r = imap_cmd(c, IMAP_K_LOGIN, false)
    let e: i64 = buf_str(&r.arg, user)
    mut e = buf_byte(&r.arg, 0)
    mut e = buf_str(&r.arg, token)
    mut r.mech = IMAP_AUTH_TOKEN
}

// SELECT the mailbox (UTF-8): the command.
fn imap_select(c: *Imap, name: string) (r: *ImapCmd) {
    mut r = imap_cmd(c, IMAP_K_SELECT, false)
    let e: i64 = buf_str(&r.arg, name)
}

// EXAMINE the mailbox: as SELECT, read-only.
fn imap_examine(c: *Imap, name: string) (r: *ImapCmd) {
    mut r = imap_select(c, name)
    mut r.examine = true
}

// UID SEARCH with the criteria: the command; imap_uids gives the UIDs.
fn imap_search(c: *Imap, criteria: string) (r: *ImapCmd) {
    mut r = imap_cmd(c, IMAP_K_SEARCH, false)
    let e: i64 = buf_str(&r.arg, criteria)
    if !imap_text_ok(buf_view(&r.arg)) || r.arg.len == 0 { mut r = imap_refuse(r, 0 - 2, "search criteria of ASCII without the end of a line") }
}

// The whole message uid (BODY.PEEK[], not marked read), at most max
// bytes: the command; imap_data, imap_size and imap_flags_of give it.
fn imap_fetch(c: *Imap, uid: i64, max: i64) (r: *ImapCmd) {
    mut r = imap_cmd(c, IMAP_K_FETCH, false)
    mut r.uid = uid
    mut r.max = max
    if uid < 1 || uid > 4294967295 { mut r = imap_refuse(r, 0 - 2, "a UID is 1 to 4294967295") }
}

// The first max bytes of the message uid (BODY.PEEK[]<0.max>, not marked
// read): the command.  A message that is larger is cut there, which is no
// failure: imap_data gives what came, imap_size the size of the whole
// message.  For a program that reads the text of a mail and does not
// want its attachments.
fn imap_fetch_first(c: *Imap, uid: i64, max: i64) (r: *ImapCmd) {
    mut r = imap_cmd(c, IMAP_K_FETCH, false)
    mut r.uid = uid
    mut r.max = max
    mut r.cut = true
    if uid < 1 || uid > 4294967295 || max < 1 { mut r = imap_refuse(r, 0 - 2, "a UID is 1 to 4294967295, and the bytes are 1 or more") }
}

// The flags of the message uid: added (IMAP_ADD), taken away (IMAP_REMOVE)
// or these alone (IMAP_SET); flags is "\Seen \Flagged" and the like.
fn imap_flags(c: *Imap, uid: i64, how: i64, flags: string) (r: *ImapCmd) {
    mut r = imap_cmd(c, IMAP_K_STORE, false)
    mut r.uid = uid
    mut r.mech = how
    let e: i64 = buf_str(&r.arg, flags)
    let ok: bool = uid >= 1 && uid <= 4294967295 && how >= IMAP_ADD && how <= IMAP_SET
    let p: [u8] = buf_view(&r.arg)
    for i in 0..p.len {
        if !imap_atom_char(p[i]) && p[i] != ' ' && p[i] != '\\' { mut ok = false }
    }
    if !ok { mut r = imap_refuse(r, 0 - 2, "flags are atoms with spaces between, a UID 1 to 4294967295") }
}

// Move the message uid to the mailbox (UTF-8).
fn imap_move(c: *Imap, uid: i64, name: string) (r: *ImapCmd) {
    mut r = imap_cmd(c, IMAP_K_MOVE, false)
    mut r.uid = uid
    let e: i64 = buf_str(&r.meta, name)
    if uid < 1 || uid > 4294967295 || str_len(name) == 0 { mut r = imap_refuse(r, 0 - 2, "a UID 1 to 4294967295 and a mailbox") }
}

// LIST of the names that match the pattern under the reference ("" and
// "*" for all).
fn imap_list(c: *Imap, reference: string, pattern: string) (r: *ImapCmd) {
    mut r = imap_cmd(c, IMAP_K_LIST, false)
    let e: i64 = buf_str(&r.arg, reference)
    mut e = buf_byte(&r.arg, 0)
    mut e = buf_str(&r.arg, pattern)
}

// IDLE until another command is given or imap_idle_done.
fn imap_idle(c: *Imap) (r: *ImapCmd) {
    mut r = imap_cmd(c, IMAP_K_IDLE, false)
}

// The end of IDLE (DONE).
fn imap_idle_done(c: *Imap) {
    let m: *ImapCmd = c.cur
    if m != 0 && m.kind == IMAP_K_IDLE && c.idling && !c.done_sent {
        let e: i64 = buf_str(&c.io.out, "DONE\r\n")
        mut c.done_sent = true
        mut c.again = false
    } else if m != 0 && m.kind == IMAP_K_IDLE && !c.idling {
        // it went out, and the server has not said "+" yet
        mut c.end_idle = true
    }
    // an IDLE that has not gone out yet does not
    let w: *ImapCmd = c.first
    while w != 0 {
        if w.kind == IMAP_K_IDLE && w.status == 0 && w != c.cur {
            mut w.status = IMAP_OK
            let e: i64 = buf_str(&w.reply, "not sent")
        }
        mut w = w.next
    }
}

// NOOP: the server tells its news.
fn imap_noop(c: *Imap) (r: *ImapCmd) {
    mut r = imap_cmd(c, IMAP_K_NOOP, false)
}

// Any other command (ASCII, without its tag and the end of its line): its
// answer, and the lines of the server that came with it in imap_data.
fn imap_command(c: *Imap, text: string) (r: *ImapCmd) {
    mut r = imap_cmd(c, IMAP_K_OTHER, false)
    let e: i64 = buf_str(&r.arg, text)
    if !imap_text_ok(buf_view(&r.arg)) || r.arg.len == 0 { mut r = imap_refuse(r, 0 - 2, "a command of ASCII without the end of a line") }
}

// LOGOUT once no command waits; the connection ends then.
fn imap_logout(c: *Imap) {
    mut c.logout = true
}

fn imap_cmd_free(m: *ImapCmd) {
    let e: i64 = buf_free(&m.text)
    mut e = buf_free(&m.reply)
    mut e = buf_free(&m.uids)
    mut e = buf_free(&m.data)
    mut e = buf_free(&m.meta)
    mut e = buf_free(&m.ends)
    // a password is not left in memory
    for i in 0..m.arg.len {
        __byte_store(m.arg.ptr, i, 0)
    }
    mut e = buf_free(&m.arg)
    free(m.cuts)
    free(m)
}

// Give the command m back, which is done: its answer is gone.  The
// commands of a client stay until imap_free; a program that reads mail
// for days gives each one back when it has read its answer.  A command
// that is not done yet stays.
fn imap_forget(c: *Imap, m: *ImapCmd) {
    if m == 0 || m.status == 0 || m == c.cur { return }
    let before: *ImapCmd = 0
    let w: *ImapCmd = c.first
    while w != 0 && w != m {
        mut before = w
        mut w = w.next
    }
    if w == 0 { return }
    if before == 0 { mut c.first = m.next } else { mut before.next = m.next }
    if c.last == m { mut c.last = before }
    imap_cmd_free(m)
}

// Give the client, its commands and its socket back.
fn imap_free(c: *Imap) {
    let m: *ImapCmd = c.first
    while m != 0 {
        let nx: *ImapCmd = m.next
        imap_cmd_free(m)
        mut m = nx
    }
    if c.io.fd >= 0 { let e: i64 = net_close(c.io.fd) }
    if c.io.t != 0 { tls_free(c.io.t) }
    let e: i64 = buf_free(&c.io.inb)
    mut e = buf_free(&c.io.out)
    mut e = buf_free(&c.caps)
    __release(c.host, str_len(c.host) + 1)
    free(c)
}

// === Going on ===

// The connection has ended: every command that waits fails with the
// status, and the client stops.
fn imap_fail(c: *Imap, status: i64, why: string) (r: i64) {
    mut g_imap_err = why
    let m: *ImapCmd = c.first
    while m != 0 {
        if m.status == 0 {
            mut m.status = status
            let e: i64 = buf_clear(&m.reply)
            mut e = buf_str(&m.reply, why)
        }
        mut m = m.next
    }
    mut c.cur = 0
    mut c.idling = false
    if c.io.fd >= 0 {
        mut r = net_close(c.io.fd)
        mut c.io.fd = 0 - 1
    }
    mut c.at = IMAP_AT_CLOSED
    mut r = 0 - 1
}

// The first command that waits, or 0.
fn imap_waiting(c: *Imap) (r: *ImapCmd) {
    let m: *ImapCmd = c.first
    mut r = 0
    while m != 0 && r == 0 {
        if m.status == 0 { mut r = m }
        mut m = m.next
    }
}

// The text of the command m as it goes out now (its tag, then the words).
fn imap_compose(c: *Imap, m: *ImapCmd) (r: bool) {
    mut r = true
    let e: i64 = buf_clear(&m.text)
    mut m.ncuts = 0
    mut m.sent = 0
    mut c.tags = c.tags + 1
    mut m.tag = c.tags
    mut e = buf_byte(&m.text, 'A')
    mut e = buf_num(&m.text, m.tag)
    mut e = buf_byte(&m.text, ' ')
    let k: i64 = m.kind
    let arg: [u8] = buf_view(&m.arg)
    if k == IMAP_K_CAPABILITY {
        mut e = buf_str(&m.text, "CAPABILITY")
    } else if k == IMAP_K_STARTTLS {
        mut e = buf_str(&m.text, "STARTTLS")
    } else if k == IMAP_K_LOGIN {
        // the name and the secret, a zero byte between
        let z: i64 = 0
        while z < arg.len && arg[z] != 0 {
            mut z = z + 1
        }
        let user: [u8] = arg[0..z]
        let secret: [u8] = arg[z + 1..arg.len]
        let b = make(Buf)
        mut e = buf_init(b, arg.len * 2 + 64)
        if m.mech == IMAP_AUTH_PASSWORD && imap_can(c, "AUTH=PLAIN") {
            // a zero byte, the name, a zero byte, the password
            mut e = buf_byte(b, 0)
            mut e = buf_add(b, user)
            mut e = buf_byte(b, 0)
            mut e = buf_add(b, secret)
            mut e = imap_auth(c, m, "PLAIN", buf_view(b))
        } else if m.mech == IMAP_AUTH_PASSWORD && !imap_can(c, "LOGINDISABLED") {
            mut e = buf_str(&m.text, "LOGIN ")
            mut e = imap_put_string(c, m, user)
            mut e = buf_byte(&m.text, ' ')
            mut e = imap_put_string(c, m, secret)
        } else if m.mech == IMAP_AUTH_TOKEN && imap_can(c, "AUTH=OAUTHBEARER") {
            // RFC 7628: n,a=USER,^Ahost=HOST^Aport=PORT^Aauth=Bearer TOKEN^A^A
            mut e = buf_str(b, "n,a=")
            for i in 0..user.len {
                // , and = in the name as =2C and =3D
                if user[i] == ',' {
                    mut e = buf_str(b, "=2C")
                } else if user[i] == '=' {
                    mut e = buf_str(b, "=3D")
                } else {
                    mut e = buf_byte(b, user[i])
                }
            }
            mut e = buf_byte(b, ',')
            mut e = buf_byte(b, 1)
            mut e = buf_str(b, "host=")
            mut e = buf_str(b, c.host)
            mut e = buf_byte(b, 1)
            mut e = buf_str(b, "port=")
            mut e = buf_num(b, c.port)
            mut e = buf_byte(b, 1)
            mut e = buf_str(b, "auth=Bearer ")
            mut e = buf_add(b, secret)
            mut e = buf_byte(b, 1)
            mut e = buf_byte(b, 1)
            mut m.mech = 2
            mut e = imap_auth(c, m, "OAUTHBEARER", buf_view(b))
        } else if m.mech == IMAP_AUTH_TOKEN && imap_can(c, "AUTH=XOAUTH2") {
            mut e = buf_str(b, "user=")
            mut e = buf_add(b, user)
            mut e = buf_byte(b, 1)
            mut e = buf_str(b, "auth=Bearer ")
            mut e = buf_add(b, secret)
            mut e = buf_byte(b, 1)
            mut e = buf_byte(b, 1)
            mut m.mech = 3
            mut e = imap_auth(c, m, "XOAUTH2", buf_view(b))
        } else {
            mut r = false
        }
        // the secret is not left in memory
        for i in 0..b.len {
            __byte_store(b.ptr, i, 0)
        }
        mut e = buf_free(b)
        free(b)
        if !r {
            let x: *ImapCmd = imap_refuse(m, 0 - 4, "the server has no login that this client can do")
        }
    } else if k == IMAP_K_SELECT {
        if m.examine { mut e = buf_str(&m.text, "EXAMINE ") } else { mut e = buf_str(&m.text, "SELECT ") }
        mut r = imap_put_mailbox(c, m, arg)
        mut c.exists = 0
        mut c.recent = 0
        mut c.uidvalidity = 0
        mut c.uidnext = 0
        mut c.readonly = m.examine
    } else if k == IMAP_K_SEARCH {
        mut e = buf_str(&m.text, "UID SEARCH ")
        mut e = buf_add(&m.text, arg)
    } else if k == IMAP_K_FETCH {
        mut e = buf_str(&m.text, "UID FETCH ")
        mut e = buf_num(&m.text, m.uid)
        if m.data.len == 0 {
            mut e = buf_str(&m.text, " (UID RFC822.SIZE FLAGS BODY.PEEK[]<0.")
        } else {
            mut e = buf_str(&m.text, " (UID BODY.PEEK[]<")
            mut e = buf_num(&m.text, m.data.len)
            mut e = buf_byte(&m.text, '.')
        }
        // a cut message: no more than what is left up to its limit
        let piece: i64 = c.piece
        if m.cut && m.max - m.data.len < piece { mut piece = m.max - m.data.len }
        mut e = buf_num(&m.text, piece)
        mut e = buf_str(&m.text, ">)")
        mut m.got = false
        mut m.count = 0
    } else if k == IMAP_K_STORE {
        mut e = buf_str(&m.text, "UID STORE ")
        mut e = buf_num(&m.text, m.uid)
        if m.mech == IMAP_ADD { mut e = buf_str(&m.text, " +FLAGS.SILENT (") }
        if m.mech == IMAP_REMOVE { mut e = buf_str(&m.text, " -FLAGS.SILENT (") }
        if m.mech == IMAP_SET { mut e = buf_str(&m.text, " FLAGS.SILENT (") }
        mut e = buf_add(&m.text, arg)
        mut e = buf_byte(&m.text, ')')
    } else if k == IMAP_K_MOVE {
        // the mailbox is in meta as UTF-8
        if m.step == 0 && imap_can(c, "MOVE") {
            mut e = buf_str(&m.text, "UID MOVE ")
            mut e = buf_num(&m.text, m.uid)
            mut e = buf_byte(&m.text, ' ')
            mut r = imap_put_mailbox(c, m, buf_view(&m.meta))
            mut m.step = 3
        } else if m.step == 0 {
            mut e = buf_str(&m.text, "UID COPY ")
            mut e = buf_num(&m.text, m.uid)
            mut e = buf_byte(&m.text, ' ')
            mut r = imap_put_mailbox(c, m, buf_view(&m.meta))
        } else if m.step == 1 {
            mut e = buf_str(&m.text, "UID STORE ")
            mut e = buf_num(&m.text, m.uid)
            mut e = buf_str(&m.text, " +FLAGS.SILENT (\\Deleted)")
        } else if imap_can(c, "UIDPLUS") {
            mut e = buf_str(&m.text, "UID EXPUNGE ")
            mut e = buf_num(&m.text, m.uid)
        } else {
            mut e = buf_str(&m.text, "EXPUNGE")
        }
    } else if k == IMAP_K_LIST {
        let z: i64 = 0
        while z < arg.len && arg[z] != 0 {
            mut z = z + 1
        }
        mut e = buf_str(&m.text, "LIST ")
        let b = make(Buf)
        mut e = buf_init(b, arg.len * 2 + 8)
        if imap_utf7(b, arg[0..z]) < 0 { mut r = false }
        let rl: i64 = b.len
        if imap_utf7(b, arg[z + 1..arg.len]) < 0 { mut r = false }
        let v: [u8] = buf_view(b)
        if v[0..rl].len == 0 { mut e = buf_str(&m.text, "\"\"") } else { mut e = imap_put_string(c, m, v[0..rl]) }
        mut e = buf_byte(&m.text, ' ')
        if v.len == rl { mut e = buf_str(&m.text, "\"\"") } else { mut e = imap_put_string(c, m, v[rl..v.len]) }
        mut e = buf_free(b)
        free(b)
    } else if k == IMAP_K_IDLE {
        mut e = buf_str(&m.text, "IDLE")
        if !imap_can(c, "IDLE") {
            let x: *ImapCmd = imap_refuse(m, IMAP_NO, "the server has no IDLE")
            mut r = false
            return
        }
    } else if k == IMAP_K_NOOP {
        mut e = buf_str(&m.text, "NOOP")
    } else if k == IMAP_K_LOGOUT {
        mut e = buf_str(&m.text, "LOGOUT")
    } else {
        mut e = buf_add(&m.text, arg)
    }
    mut e = buf_str(&m.text, "\r\n")
    if !r && m.status == 0 {
        let x: *ImapCmd = imap_refuse(m, 0 - 2, "a name of a mailbox that cannot be sent")
    }
}

// AUTHENTICATE with the mechanism and its first answer: with it at once
// when the server has SASL-IR, else after the server's "+".
fn imap_auth(c: *Imap, m: *ImapCmd, mech: string, first: [u8]) (r: i64) {
    mut r = buf_str(&m.text, "AUTHENTICATE ")
    mut r = buf_str(&m.text, mech)
    if imap_can(c, "SASL-IR") {
        mut r = buf_byte(&m.text, ' ')
        mut r = b64_put(&m.text, first)
    } else {
        mut r = buf_str(&m.text, "\r\n")
        if m.ncuts < m.cuts.len {
            mut m.cuts[m.ncuts] = m.text.len
            mut m.ncuts = m.ncuts + 1
        }
        mut r = b64_put(&m.text, first)
    }
}

// Send the command m up to its next wait for "+".
fn imap_send_part(c: *Imap, m: *ImapCmd) (r: i64) {
    let end: i64 = m.text.len
    let waits: bool = false
    for i in 0..m.ncuts {
        if !waits && m.cuts[i] > m.sent {
            mut end = m.cuts[i]
            mut waits = true
        }
    }
    let t: [u8] = buf_view(&m.text)
    mut r = buf_add(&c.io.out, t[m.sent..end])
    mut m.sent = end
    mut c.plus = waits
}

// The next command, when none goes out: it is composed and goes out (or
// fails at once and the next one comes).
fn imap_next(c: *Imap) (r: i64) {
    mut r = 0
    let go: bool = c.cur == 0
    while go {
        let m: *ImapCmd = imap_waiting(c)
        if m == 0 {
            mut go = false
            if c.logout && c.at == IMAP_AT_READY {
                let lo: *ImapCmd = imap_cmd(c, IMAP_K_LOGOUT, false)
                mut lo.internal = true
                mut c.logout = false
                mut c.at = IMAP_AT_READY
                mut go = true
            }
        } else if m.kind == IMAP_K_LOGIN && !c.secure && c.mode != IMAP_PLAIN {
            let x: *ImapCmd = imap_refuse(m, 0 - 4, "no TLS: the password is not sent")
        } else if imap_compose(c, m) {
            mut c.cur = m
            mut m.started = true
            mut r = imap_send_part(c, m)
            mut go = false
        }
    }
}

// === Responses ===

// Where the response that starts at 0 of p ends (after the CR LF of its
// last line), with the literals in it; -1 when it is not all there yet.
// c.scan keeps how far it was read.
fn imap_response_end(c: *Imap, p: [u8]) (r: i64) {
    mut r = 0 - 1
    let i: i64 = c.scan
    let go: bool = true
    while go {
        // the end of this line
        let e: i64 = i
        while e < p.len && p[e] != '\n' {
            mut e = e + 1
        }
        if e >= p.len {
            mut go = false
            mut c.scan = i
            if p.len - i > IMAP_LINE_MAX { mut r = 0 - 2 }
        } else if e - i > IMAP_LINE_MAX {
            mut go = false
            mut r = 0 - 2
        } else {
            // a literal at its end: {n} or {n+} before the CR LF
            let k: i64 = e
            if k > i && p[k - 1] == '\r' { mut k = k - 1 }
            let n: i64 = 0 - 1
            if k > i && p[k - 1] == '}' {
                let d: i64 = k - 2
                let v: i64 = 0
                let mul: i64 = 1
                while d >= i && p[d] >= '0' && p[d] <= '9' && mul <= 1000000000000 {
                    mut v = v + (p[d] - '0') * mul
                    mut mul = mul * 10
                    mut d = d - 1
                }
                if d >= i && p[d] == '+' { mut d = d - 1 }
                if d >= i && p[d] == '{' && d < k - 2 { mut n = v }
            }
            if n < 0 {
                mut r = e + 1
                mut c.scan = 0
                mut go = false
            } else if n > c.max {
                mut r = 0 - 2
                mut go = false
            } else if e + 1 + n > p.len {
                mut c.scan = i
                mut go = false
            } else {
                mut i = e + 1 + n
            }
        }
    }
    if r == 0 - 1 && p.len > c.max { mut r = 0 - 2 }
}

// The tokens of a response, with its literals.
const IMAP_T_END = 0
const IMAP_T_ATOM = 1       // an atom or a number (g_imap_num when it is one)
const IMAP_T_STRING = 2     // a quoted string or a literal: g_imap_s, g_imap_e
const IMAP_T_OPEN = 3       // (
const IMAP_T_CLOSE = 4      // )
const IMAP_T_NIL = 5
const IMAP_T_BAD = 6

let g_imap_at: i64 = 0      // where the token starts
let g_imap_next: i64 = 0    // where the next one starts
let g_imap_s: i64 = 0       // the inside of a string
let g_imap_e: i64 = 0
let g_imap_num: i64 = 0     // the value of an atom of digits, else -1

// The token at at of p (the response, which ends at end).
fn imap_token(p: [u8], at: i64, end: i64) (r: i64) {
    let i: i64 = at
    while i < end && (p[i] == ' ' || p[i] == '\r' || p[i] == '\n') {
        mut i = i + 1
    }
    mut g_imap_at = i
    mut g_imap_next = i
    mut g_imap_num = 0 - 1
    mut r = IMAP_T_END
    if i >= end { return }
    let c: i64 = p[i]
    if c == '(' {
        mut r = IMAP_T_OPEN
        mut g_imap_next = i + 1
    } else if c == ')' {
        mut r = IMAP_T_CLOSE
        mut g_imap_next = i + 1
    } else if c == '"' {
        let k: i64 = i + 1
        while k < end && p[k] != '"' && p[k] != '\r' && p[k] != '\n' {
            if p[k] == '\\' { mut k = k + 1 }
            mut k = k + 1
        }
        mut r = IMAP_T_BAD
        if k < end && p[k] == '"' {
            mut r = IMAP_T_STRING
            mut g_imap_s = i + 1
            mut g_imap_e = k
            mut g_imap_next = k + 1
        }
    } else if c == '{' {
        let k: i64 = i + 1
        let n: i64 = 0
        while k < end && p[k] >= '0' && p[k] <= '9' && n < 1000000000000 {
            mut n = n * 10 + p[k] - '0'
            mut k = k + 1
        }
        if k < end && p[k] == '+' { mut k = k + 1 }
        mut r = IMAP_T_BAD
        if k > i + 1 && k + 1 < end && p[k] == '}' {
            mut k = k + 1
            if p[k] == '\r' { mut k = k + 1 }
            if k < end && p[k] == '\n' && k + 1 + n <= end {
                mut r = IMAP_T_STRING
                mut g_imap_s = k + 1
                mut g_imap_e = k + 1 + n
                mut g_imap_next = k + 1 + n
            }
        }
    } else {
        // an atom: up to a space, a paren, the end of the line; [...] in it
        // (BODY[]<0>) is part of it
        let k: i64 = i
        let depth: i64 = 0
        while k < end && p[k] != '\r' && p[k] != '\n' && ((p[k] != ' ' && p[k] != '(' && p[k] != ')') || depth > 0) {
            if p[k] == '[' { mut depth = depth + 1 }
            if p[k] == ']' && depth > 0 { mut depth = depth - 1 }
            mut k = k + 1
        }
        mut r = IMAP_T_ATOM
        mut g_imap_next = k
        if imap_nil(p[i..k]) { mut r = IMAP_T_NIL }
        let v: i64 = 0
        let digits: bool = k > i && k - i <= 18
        for j in i..k {
            if p[j] < '0' || p[j] > '9' { mut digits = false }
        }
        if digits {
            for j in i..k {
                mut v = v * 10 + p[j] - '0'
            }
            mut g_imap_num = v
        }
    }
}

// true when the bytes a are the word w in any case.
fn imap_is(a: [u8], w: string) (r: bool) {
    mut r = a.len == str_len(w)
    let i: i64 = 0
    while r && i < a.len {
        let x: i64 = a[i]
        let y: i64 = str_at(w, i)
        if x >= 'a' && x <= 'z' { mut x = x - 32 }
        if y >= 'a' && y <= 'z' { mut y = y - 32 }
        if x != y { mut r = false }
        mut i = i + 1
    }
}

// The capabilities in the words of p from at to end (up to a ] or the
// end) into c.caps, in upper case.
fn imap_caps(c: *Imap, p: [u8], at: i64, end: i64) (r: i64) {
    mut r = buf_clear(&c.caps)
    mut c.has_caps = true
    for i in at..end {
        let x: i64 = p[i]
        if x == ']' || x == '\r' || x == '\n' { return }
        if x >= 'a' && x <= 'z' { mut x = x - 32 }
        mut r = buf_byte(&c.caps, x)
    }
}

// A code of a response ([UIDVALIDITY 3] and the like) at at of p.
fn imap_code(c: *Imap, p: [u8], at: i64, end: i64) (r: i64) {
    mut r = 0
    if at >= end || p[at] != '[' { return }
    let k: i64 = imap_token(p, at + 1, end)
    let w: [u8] = p[g_imap_at..g_imap_next]
    // the word stops at ] or a space
    let we: i64 = g_imap_at
    while we < end && p[we] != ']' && p[we] != ' ' {
        mut we = we + 1
    }
    mut w = p[g_imap_at..we]
    let after: i64 = we
    if imap_is(w, "CAPABILITY") {
        mut r = imap_caps(c, p, after + 1, end)
    } else if imap_is(w, "UIDVALIDITY") || imap_is(w, "UIDNEXT") {
        let k2: i64 = imap_token(p, after, end)
        let n: i64 = 0
        let j: i64 = g_imap_at
        while j < end && p[j] >= '0' && p[j] <= '9' && n < 1000000000000 {
            mut n = n * 10 + p[j] - '0'
            mut j = j + 1
        }
        if imap_is(w, "UIDVALIDITY") { mut c.uidvalidity = n } else { mut c.uidnext = n }
    } else if imap_is(w, "READ-ONLY") {
        mut c.readonly = true
    } else if imap_is(w, "READ-WRITE") {
        mut c.readonly = false
    }
}

// The items of a FETCH response (from its "(") for the command m.
fn imap_fetch_items(c: *Imap, m: *ImapCmd, p: [u8], at: i64, end: i64) (r: i64) {
    mut r = 0
    let k: i64 = imap_token(p, at, end)
    if k != IMAP_T_OPEN { return }
    let i: i64 = g_imap_next
    let uid: i64 = 0 - 1
    let body_s: i64 = 0 - 1
    let body_e: i64 = 0 - 1
    let origin: i64 = 0
    let flags_s: i64 = 0 - 1
    let flags_e: i64 = 0 - 1
    let size: i64 = 0 - 1
    let go: bool = true
    while go {
        mut k = imap_token(p, i, end)
        if k != IMAP_T_ATOM {
            mut go = false
        } else {
            let name: [u8] = p[g_imap_at..g_imap_next]
            mut i = g_imap_next
            mut k = imap_token(p, i, end)
            if imap_is(name, "UID") && g_imap_num >= 0 {
                mut uid = g_imap_num
                mut i = g_imap_next
            } else if imap_is(name, "RFC822.SIZE") && g_imap_num >= 0 {
                mut size = g_imap_num
                mut i = g_imap_next
            } else if imap_is(name, "FLAGS") && k == IMAP_T_OPEN {
                mut flags_s = g_imap_next
                let j: i64 = g_imap_next
                while j < end && p[j] != ')' {
                    mut j = j + 1
                }
                mut flags_e = j
                mut i = j + 1
            } else if name.len >= 6 && imap_is(name[0..6], "BODY[]") {
                // BODY[]<origin> then a string or NIL
                if name.len > 7 && name[6] == '<' {
                    let o: i64 = 0
                    for j in 7..name.len - 1 {
                        if name[j] >= '0' && name[j] <= '9' { mut o = o * 10 + name[j] - '0' }
                    }
                    mut origin = o
                }
                if k == IMAP_T_STRING {
                    mut body_s = g_imap_s
                    mut body_e = g_imap_e
                }
                mut i = g_imap_next
            } else if k == IMAP_T_OPEN {
                // an item this client does not read: its list, with lists in it
                let depth: i64 = 0
                let more: bool = true
                while more {
                    let t: i64 = imap_token(p, i, end)
                    if t == IMAP_T_OPEN { mut depth = depth + 1 }
                    if t == IMAP_T_CLOSE { mut depth = depth - 1 }
                    if t == IMAP_T_END || t == IMAP_T_BAD || depth == 0 { mut more = false }
                    mut i = g_imap_next
                }
            } else {
                mut i = g_imap_next
            }
        }
    }
    if m != 0 && m.kind == IMAP_K_FETCH && uid == m.uid {
        if size >= 0 { mut m.size = size }
        if flags_s >= 0 {
            mut r = buf_clear(&m.meta)
            mut r = buf_add(&m.meta, p[flags_s..flags_e])
        }
        if body_s >= 0 && origin == m.data.len {
            if m.cut {
                // what a server sends beyond the limit is left out
                let take: i64 = body_e - body_s
                if take > m.max - m.data.len { mut take = m.max - m.data.len }
                mut r = buf_add(&m.data, p[body_s..body_s + take])
                mut m.got = true
                mut m.count = body_e - body_s
            } else if m.data.len + body_e - body_s > m.max {
                mut m.got = false
                mut m.status = 0 - 5
            } else {
                mut r = buf_add(&m.data, p[body_s..body_e])
                mut m.got = true
                mut m.count = body_e - body_s
            }
        }
    } else {
        // flags that changed: news
        mut c.news = c.news + 1
    }
}

// One response of the server, from 0 to end of p.
fn imap_response(c: *Imap, p: [u8], end: i64) (r: i64) {
    mut r = 0
    let m: *ImapCmd = c.cur
    let k: i64 = imap_token(p, 0, end)
    let first: [u8] = p[g_imap_at..g_imap_next]
    if k == IMAP_T_ATOM && first.len == 1 && first[0] == '+' {
        // more of the command
        if m != 0 && m.kind == IMAP_K_IDLE {
            mut c.idling = true
            mut c.idle_since = __time_ns() / 1000000
            mut c.done_sent = false
            // a command that came meanwhile ends it
            if c.end_idle || imap_waiting_after(c) {
                mut c.end_idle = false
                imap_idle_done(c)
            }
        } else if m != 0 && c.plus {
            mut r = imap_send_part(c, m)
        } else if m != 0 && m.kind == IMAP_K_LOGIN && m.mech >= 2 {
            // an error of OAUTHBEARER or XOAUTH2: the client ends the exchange
            if m.mech == 2 { mut r = buf_str(&c.io.out, "AQ==\r\n") } else { mut r = buf_str(&c.io.out, "\r\n") }
        } else {
            mut r = imap_fail(c, 0 - 1, "the server asked for more where nothing was sent")
        }
        return
    }
    if k == IMAP_T_ATOM && first.len == 1 && first[0] == '*' {
        mut r = imap_untagged(c, m, p, g_imap_next, end)
        return
    }
    // a tagged answer: A, the number of the command
    let tag: i64 = 0 - 1
    if k == IMAP_T_ATOM && first.len >= 2 && first[0] == 'A' {
        mut tag = 0
        for i in 1..first.len {
            if first[i] < '0' || first[i] > '9' {
                mut tag = 0 - 1
            } else if tag >= 0 && tag < 1000000000000 {
                mut tag = tag * 10 + first[i] - '0'
            }
        }
    }
    if m == 0 || tag != m.tag {
        mut r = imap_fail(c, 0 - 1, "an answer to no command")
        return
    }
    let k2: i64 = imap_token(p, g_imap_next, end)
    let word: [u8] = p[g_imap_at..g_imap_next]
    let status: i64 = IMAP_BAD
    if imap_is(word, "OK") { mut status = IMAP_OK }
    if imap_is(word, "NO") { mut status = IMAP_NO }
    // the text, without the end of the line
    let ts: i64 = g_imap_next
    while ts < end && p[ts] == ' ' {
        mut ts = ts + 1
    }
    let te: i64 = end
    while te > ts && (p[te - 1] == '\r' || p[te - 1] == '\n') {
        mut te = te - 1
    }
    mut r = imap_code(c, p, ts, te)
    mut r = buf_clear(&m.reply)
    mut r = buf_add(&m.reply, p[ts..te])
    mut c.cur = 0
    mut c.plus = false
    mut r = imap_answer(c, m, status)
}

// true when a command waits behind the one that goes out.
fn imap_waiting_after(c: *Imap) (r: bool) {
    mut r = false
    let m: *ImapCmd = c.first
    while m != 0 {
        if m.status == 0 && m != c.cur { mut r = true }
        mut m = m.next
    }
}

// An untagged response ("* ..."), its words from at on.
fn imap_untagged(c: *Imap, m: *ImapCmd, p: [u8], at: i64, end: i64) (r: i64) {
    mut r = 0
    let k: i64 = imap_token(p, at, end)
    let w: [u8] = p[g_imap_at..g_imap_next]
    let after: i64 = g_imap_next
    let num: i64 = g_imap_num
    let te: i64 = end
    while te > after && (p[te - 1] == '\r' || p[te - 1] == '\n') {
        mut te = te - 1
    }
    if m != 0 && m.kind == IMAP_K_OTHER {
        // the lines of a command of the caller come back as they are
        mut r = buf_add(&m.data, p[0..end])
    }
    if num >= 0 {
        let k2: i64 = imap_token(p, after, end)
        let w2: [u8] = p[g_imap_at..g_imap_next]
        if imap_is(w2, "EXISTS") {
            mut c.exists = num
            mut c.news = c.news + 1
        } else if imap_is(w2, "RECENT") {
            mut c.recent = num
        } else if imap_is(w2, "EXPUNGE") {
            if c.exists > 0 { mut c.exists = c.exists - 1 }
            mut c.news = c.news + 1
        } else if imap_is(w2, "FETCH") {
            mut r = imap_fetch_items(c, m, p, g_imap_next, te)
        }
    } else if imap_is(w, "OK") || imap_is(w, "NO") || imap_is(w, "BAD") || imap_is(w, "PREAUTH") {
        let s: i64 = after
        while s < te && p[s] == ' ' {
            mut s = s + 1
        }
        mut r = imap_code(c, p, s, te)
        if c.at == IMAP_AT_GREETING {
            if imap_is(w, "OK") || imap_is(w, "PREAUTH") {
                mut c.at = IMAP_AT_READY
                if imap_is(w, "PREAUTH") { mut c.authed = true }
                mut r = imap_ready(c)
            } else {
                mut r = imap_fail(c, 0 - 3, "the server refused the connection")
            }
        }
    } else if imap_is(w, "BYE") {
        if c.at == IMAP_AT_GREETING {
            mut r = imap_fail(c, 0 - 3, "the server refused the connection (BYE)")
        } else if m == 0 || m.kind != IMAP_K_LOGOUT {
            mut r = imap_fail(c, 0 - 1, "the server ended the connection (BYE)")
        }
    } else if imap_is(w, "CAPABILITY") {
        mut r = imap_caps(c, p, after + 1, te)
    } else if imap_is(w, "SEARCH") {
        if m != 0 && m.kind == IMAP_K_SEARCH {
            let i: i64 = after
            let go: bool = true
            while go {
                let t: i64 = imap_token(p, i, te)
                if t == IMAP_T_ATOM && g_imap_num >= 0 {
                    let e: i64 = buf_room(&m.uids, 8)
                    __mem_store(m.uids.ptr + m.uids.len, g_imap_num)
                    mut m.uids.len = m.uids.len + 8
                    mut i = g_imap_next
                } else {
                    // (MODSEQ n) at the end, or nothing more
                    mut go = false
                }
            }
        }
    } else if imap_is(w, "LIST") {
        if m != 0 && m.kind == IMAP_K_LIST {
            mut r = imap_list_item(m, p, after, te)
        }
    }
}

// * LIST (flags) "/" name: the name in UTF-8 and the flags into m.
fn imap_list_item(m: *ImapCmd, p: [u8], at: i64, end: i64) (r: i64) {
    mut r = 0
    let k: i64 = imap_token(p, at, end)
    if k != IMAP_T_OPEN { return }
    let fs: i64 = g_imap_next
    let fe: i64 = fs
    while fe < end && p[fe] != ')' {
        mut fe = fe + 1
    }
    if fe >= end { return }
    // the delimiter: a string or NIL
    mut k = imap_token(p, fe + 1, end)
    if k != IMAP_T_STRING && k != IMAP_T_NIL { return }
    mut k = imap_token(p, g_imap_next, end)
    let ns: i64 = g_imap_at
    let ne: i64 = g_imap_next
    let raw = make(Buf)
    let e: i64 = 0
    if k == IMAP_T_STRING {
        // unquoted
        let j: i64 = g_imap_s
        while j < g_imap_e {
            if p[g_imap_s - 1] == '"' && p[j] == '\\' && j + 1 < g_imap_e { mut j = j + 1 }
            mut e = buf_byte(raw, p[j])
            mut j = j + 1
        }
    } else if k == IMAP_T_ATOM {
        mut e = buf_add(raw, p[ns..ne])
    } else {
        free(raw)
        return
    }
    if imap_from_utf7(&m.data, buf_view(raw)) < 0 {
        // not modified UTF-7: the name as it came
        let start: i64 = 0
        let ends: [i64] = view([i64], m.ends.ptr, m.ends.len / 8)
        if m.count > 0 { mut start = ends[2 * m.count - 2] }
        mut m.data.len = start
        mut e = buf_add(&m.data, buf_view(raw))
    }
    mut e = buf_add(&m.meta, p[fs..fe])
    mut e = buf_room(&m.ends, 16)
    __mem_store(m.ends.ptr + m.ends.len, m.data.len)
    __mem_store(m.ends.ptr + m.ends.len + 8, m.meta.len)
    mut m.ends.len = m.ends.len + 16
    mut m.count = m.count + 1
    mut e = buf_free(raw)
    free(raw)
}

// After the greeting, or after TLS: what the client needs to know first.
fn imap_ready(c: *Imap) (r: i64) {
    mut r = 0
    if c.mode == IMAP_STARTTLS && !c.secure {
        if !c.has_caps {
            let x: *ImapCmd = imap_cmd(c, IMAP_K_CAPABILITY, true)
        } else if !imap_can(c, "STARTTLS") || c.cfg == 0 {
            mut r = imap_fail(c, 0 - 4, "the server has no STARTTLS")
        } else {
            let x: *ImapCmd = imap_cmd(c, IMAP_K_STARTTLS, true)
        }
    } else if !c.has_caps {
        let x: *ImapCmd = imap_cmd(c, IMAP_K_CAPABILITY, true)
    }
}

// The tagged answer to the command m.
fn imap_answer(c: *Imap, m: *ImapCmd, status: i64) (r: i64) {
    mut r = 0
    let k: i64 = m.kind
    if k == IMAP_K_CAPABILITY {
        mut m.status = status
        if status == IMAP_OK && c.mode == IMAP_STARTTLS && !c.secure { mut r = imap_ready(c) }
    } else if k == IMAP_K_STARTTLS {
        mut m.status = status
        if status != IMAP_OK {
            mut r = imap_fail(c, 0 - 4, "the server refused STARTTLS")
        } else {
            // what came in plain text behind the answer is not trusted
            mut c.has_caps = false
            mut c.io.t = tls_client(c.cfg, c.host)
            if c.io.t == 0 {
                mut r = imap_fail(c, 0 - 3, g_tls_err)
            } else {
                mut c.at = IMAP_AT_TLS
                mut r = tls_push(c.io.t, c.io.fd)
                mut r = 0
            }
        }
    } else if k == IMAP_K_LOGIN {
        mut m.status = status
        if status == IMAP_OK {
            mut c.authed = true
            // the capabilities may change with the login
            let x: *ImapCmd = imap_cmd(c, IMAP_K_CAPABILITY, true)
        } else {
            mut g_imap_err = "the server refused the login"
        }
    } else if k == IMAP_K_FETCH {
        if m.status == 0 - 5 {
            let e: i64 = buf_clear(&m.reply)
            mut e = buf_str(&m.reply, "the message is larger than the limit")
        } else if status != IMAP_OK {
            mut m.status = status
        } else if !m.got && m.data.len == 0 {
            mut m.status = 0 - 6
            let e: i64 = buf_clear(&m.reply)
            mut e = buf_str(&m.reply, "no such message")
        } else if m.cut && m.got && m.data.len >= m.max {
            // the start of the message is there, as far as it was asked for
            mut m.status = IMAP_OK
        } else if m.got && !m.cut && m.size > m.max {
            mut m.status = 0 - 5
        } else if m.got && (m.size < 0 || m.data.len < m.size) && m.count == c.piece {
            // the next piece
            mut m.status = 0
        } else {
            mut m.status = IMAP_OK
        }
    } else if k == IMAP_K_MOVE {
        if status != IMAP_OK || m.step >= 2 {
            mut m.status = status
        } else {
            // COPY went: \Deleted, then EXPUNGE
            mut m.step = m.step + 1
        }
    } else if k == IMAP_K_IDLE {
        // sent again, as RFC 2177 asks every 29 minutes, unless another
        // command waits
        let others: bool = false
        let w: *ImapCmd = c.first
        while w != 0 {
            if w.status == 0 && w != m { mut others = true }
            mut w = w.next
        }
        if !(c.again && status == IMAP_OK && !others) { mut m.status = status }
        mut c.again = false
        mut c.idling = false
        mut c.done_sent = false
        mut c.end_idle = false
    } else if k == IMAP_K_SELECT {
        mut m.status = status
        // what the server told while it opened the mailbox is no news
        mut c.news = 0
    } else if k == IMAP_K_LOGOUT {
        mut m.status = status
        mut r = net_close(c.io.fd)
        mut c.io.fd = 0 - 1
        mut c.at = IMAP_AT_CLOSED
        mut r = imap_fail(c, 0 - 1, "logged out")
    } else {
        mut m.status = status
    }
}

// === The steps ===

// The socket of a new connection to the server: 0, or -1.
fn imap_connect(c: *Imap) (r: i64) {
    mut r = 0 - 1
    let addrs: [NetIp] = make([NetIp], 8)
    let n: i64 = dns_lookup(c.host, 0, addrs)
    if n <= 0 {
        mut g_imap_err = g_dns_err
    } else {
        mut c.io.fd = net_connect(&addrs[0], c.port)
        if c.io.fd < 0 {
            mut g_imap_err = "no connection"
        } else {
            mut c.at = IMAP_AT_CONNECT
            mut r = 0
        }
    }
    free(addrs)
}

// Go on as far as it can without waiting: connect, the handshake of TLS,
// the responses of the server and the next commands.  0, or -1 once the
// connection has ended (imap_closed).
fn imap_step(c: *Imap) (r: i64) {
    mut r = 0
    let e: i64 = 0
    if c.at == IMAP_AT_CLOSED {
        mut r = 0 - 1
        return
    }
    if c.at == IMAP_AT_NONE {
        if imap_waiting(c) == 0 {
            if c.logout {
                mut c.at = IMAP_AT_CLOSED
                mut r = 0 - 1
            }
            return
        }
        if imap_connect(c) < 0 {
            mut r = imap_fail(c, 0 - 3, g_imap_err)
            return
        }
    }
    if c.at == IMAP_AT_CONNECT {
        if net_wait(c.io.fd, 4, 0) {
            if net_connected(c.io.fd) != 0 {
                mut r = imap_fail(c, 0 - 3, "no connection")
                return
            }
            mut c.secure = false
            mut c.authed = false
            mut c.has_caps = false
            mut c.scan = 0
            mut c.tags = 0
            mut c.cur = 0
            mut c.plus = false
            mut e = buf_clear(&c.io.inb)
            mut e = buf_clear(&c.io.out)
            mut c.at = IMAP_AT_GREETING
            if c.mode == IMAP_TLS {
                if c.io.t != 0 { tls_free(c.io.t) }
                mut c.io.t = 0
                if c.cfg != 0 { mut c.io.t = tls_client(c.cfg, c.host) }
                if c.io.t == 0 {
                    mut r = imap_fail(c, 0 - 3, "IMAP_TLS needs a TlsConfig")
                    return
                }
                mut e = tls_push(c.io.t, c.io.fd)
                mut c.at = IMAP_AT_TLS
            }
        }
    }
    if c.at == IMAP_AT_TLS {
        let k: i64 = tls_recv(c.io.t, c.io.fd, &c.io.inb)
        if tls_ready(c.io.t) == 1 {
            mut c.secure = true
            if c.mode == IMAP_TLS {
                mut c.at = IMAP_AT_GREETING
            } else {
                // after STARTTLS: the capabilities again
                mut c.at = IMAP_AT_READY
                mut e = buf_clear(&c.io.inb)
                mut c.scan = 0
                let x: *ImapCmd = imap_cmd(c, IMAP_K_CAPABILITY, true)
            }
        } else if k == 0 || k == 0 - 2 {
            mut r = imap_fail(c, 0 - 3, g_tls_err)
            return
        }
    }
    if c.at == IMAP_AT_GREETING || c.at == IMAP_AT_READY {
        let k: i64 = imap_io_read(&c.io)
        // the responses that are whole
        let go: bool = true
        while go && (c.at == IMAP_AT_GREETING || c.at == IMAP_AT_READY) {
            let p: [u8] = buf_view(&c.io.inb)
            let end: i64 = imap_response_end(c, p)
            if end == 0 - 2 {
                mut e = imap_fail(c, 0 - 1, "a response of the server is too long")
                mut go = false
            } else if end < 0 {
                mut go = false
            } else {
                let was: i64 = c.at
                mut e = imap_response(c, p, end)
                // STARTTLS: what came after its answer is not read in plain
                if c.at == IMAP_AT_TLS {
                    mut e = buf_clear(&c.io.inb)
                    mut go = false
                } else if c.io.inb.len >= end {
                    mut e = buf_drop(&c.io.inb, end)
                }
                if was == IMAP_AT_GREETING && c.at == IMAP_AT_CLOSED { mut go = false }
            }
        }
        if c.at == IMAP_AT_READY {
            // IDLE that lasted long enough goes again; a command ends it
            let m: *ImapCmd = c.cur
            if m != 0 && m.kind == IMAP_K_IDLE && c.idling && !c.done_sent {
                if imap_waiting_after(c) {
                    imap_idle_done(c)
                } else if __time_ns() / 1000000 - c.idle_since >= c.idle_ms {
                    mut e = buf_str(&c.io.out, "DONE\r\n")
                    mut c.done_sent = true
                    mut c.again = true
                }
            }
            mut e = imap_next(c)
        }
        if c.at != IMAP_AT_CLOSED && c.at != IMAP_AT_NONE {
            mut e = imap_io_flush(&c.io)
            if k < 0 || e < 0 {
                mut e = imap_fail(c, 0 - 1, "the connection ended")
            }
        }
    }
    if c.at == IMAP_AT_CLOSED { mut r = 0 - 1 }
}

// Wait up to ms milliseconds for the connection (poll; it holds the
// thread) and go on: false when the client has stopped.
fn imap_wait(c: *Imap, ms: i64) (r: bool) {
    let e: i64 = imap_step(c)
    mut r = c.io.fd >= 0 && c.at != IMAP_AT_CLOSED
    if r {
        let t: i64 = ms
        let due: i64 = imap_due(c)
        if due >= 0 && due < t { mut t = due }
        let k: bool = net_wait(c.io.fd, imap_events(c), t)
        mut e = imap_step(c)
        mut r = c.at != IMAP_AT_CLOSED
    }
}
