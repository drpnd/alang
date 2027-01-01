// lib/imapd.al: the server side of IMAP (RFC 3501, IMAP4rev1) over the
// Maildirs of lib/mailbox.al: one connection, over TLS from the first byte
// (port 993), with STARTTLS (143) or plain, with coroutines or without,
// never blocking, as smtpd of lib/smtp.al.
//
//   let s: *Imapd = imapd_open(fd, cfg, "mail.example.org")
//   ... after each wait for imapd_fd(s) (imapd_events(s) says for what,
//   imapd_due(s) how many milliseconds the wait may last at most):
//   let k: i64 = imapd_step(s)
//   if k == IMAPD_LOGIN {
//       // imapd_user(s), imapd_password(s): the program checks them
//       imapd_allow(s, "/var/mail/ann")         // the Maildir of the user
//       // or imapd_deny(s)
//   }
//   if k == IMAPD_CLOSED { imapd_close(s) }
//
// cfg is a TlsConfig with a certificate (tls_config_add) for STARTTLS, or
// 0 for none; imapd_tls_now(s) starts TLS before the greeting (993).  With
// a certificate a password is taken only over TLS (LOGINDISABLED before
// it), unless imapd_need_tls(s, false) says otherwise.  imapd_tokens(s,
// true) takes logins by a bearer token of OAuth 2.0 too (AUTHENTICATE
// OAUTHBEARER and XOAUTH2, lib/sasl.al): they come as IMAPD_LOGIN with
// imapd_by_token(s) true and the token in imapd_password(s), and
// imapd_deny sends the JSON of a refusal before its NO.
//
// The mailboxes of a user are a Maildir with the folders of Maildir++
// (lib/mailbox.al): INBOX is the Maildir itself, the folder "Sent" its
// directory .Sent, "Lists.alang" its directory .Lists.alang; the
// delimiter of names is ".".  Names are UTF-8 on the disk and modified
// UTF-7 on the wire.  The flags are those of Maildir: \Seen S, \Answered
// R, \Flagged F, \Deleted T, \Draft D; keywords are not kept
// (PERMANENTFLAGS says so).  A message that is in new/ when a connection
// first sees it is \Recent for that connection, and a connection that
// selects the mailbox to write moves it to cur/.  The UIDs are those of
// maildir_sync: several connections and other programs (an SMTP server
// that delivers, a mail program on the files) may use a Maildir at once;
// what they change is told at the next command (EXISTS, EXPUNGE, FETCH of
// the flags) and while a client waits in IDLE (every two seconds).
//
// The commands: CAPABILITY, NOOP, LOGOUT, ID, ENABLE, STARTTLS, LOGIN,
// AUTHENTICATE PLAIN, OAUTHBEARER and XOAUTH2 (with SASL-IR), SELECT,
// EXAMINE, CREATE, DELETE, RENAME, SUBSCRIBE, UNSUBSCRIBE, LIST (with
// \HasChildren and the special uses of RFC 6154 for Sent, Drafts, Trash,
// Junk and Archive), LSUB,
// NAMESPACE, STATUS, APPEND, IDLE, CHECK, CLOSE, UNSELECT, EXPUNGE,
// SEARCH, FETCH, STORE, COPY, MOVE and their UID forms, UID EXPUNGE;
// literals of both kinds (LITERAL+).  FETCH has every item of RFC 3501:
// FLAGS, UID, INTERNALDATE, RFC822.SIZE, ENVELOPE, BODYSTRUCTURE, BODY,
// BODY[section]<partial> with part numbers, HEADER, HEADER.FIELDS (.NOT),
// TEXT and MIME, BODY.PEEK, RFC822, RFC822.HEADER, RFC822.TEXT, and the
// macros ALL, FAST and FULL; a message is sent with CR LF at the end of
// every line, whatever the file has.  SEARCH has every key of RFC 3501;
// texts are found in any case of ASCII, in header fields as they are and
// with their encoded words decoded, in bodies as they are and in the
// text of their parts in UTF-8.
//
// Every length is checked: a command is at most imapd_max(s) bytes (64 MiB
// by default) with its literals, a line of it without them 64 KiB; a
// client that sends wrong commands again and again, or nothing for 30
// minutes, is sent away.
//
// Import it as import "lib/imapd.al" (it imports lib/imap.al for the
// connection and modified UTF-7, lib/mailbox.al and lib/mime.al).

import "lib/imap.al"
import "lib/mailbox.al"
import "lib/mime.al"

// What imapd_step says.
const IMAPD_MORE = 0        // nothing to do: wait for the socket
const IMAPD_LOGIN = 1       // a login waits for imapd_allow or imapd_deny
const IMAPD_CLOSED = -1     // the connection has ended

// The steps of a connection.
const IMAPD_AT_GREETING = 0
const IMAPD_AT_COMMAND = 1
const IMAPD_AT_TLS = 2
const IMAPD_AT_LOGIN = 3    // the program decides about a login
const IMAPD_AT_AUTH = 4     // AUTHENTICATE: the client's answer is next
const IMAPD_AT_IDLE = 5
const IMAPD_AT_FETCH = 6    // a FETCH goes out in pieces
const IMAPD_AT_BYE = 7      // sends what is left, then closes
const IMAPD_AT_CLOSED = 8
const IMAPD_AT_TOKEN_END = 9    // a token was refused: the client's end is next

// The items of FETCH.
const FK_UID = 1
const FK_FLAGS = 2
const FK_INTERNALDATE = 3
const FK_SIZE = 4
const FK_ENVELOPE = 5
const FK_BODYSTRUCTURE = 6
const FK_BODY = 7               // BODY without a section: the structure without extensions
const FK_SECTION = 8            // BODY[...] and BODY.PEEK[...]
const FK_RFC822 = 9
const FK_RFC822_HEADER = 10
const FK_RFC822_TEXT = 11

// What a section names in a part.
const SEC_ALL = 0
const SEC_HEADER = 1
const SEC_FIELDS = 2
const SEC_NOT = 3
const SEC_TEXT = 4
const SEC_MIME = 5

// The keys of SEARCH.
const SK_ALL = 1
const SK_AND = 2
const SK_OR = 3
const SK_NOT = 4
const SK_FLAG = 5           // text: the letter of Maildir that must be there
const SK_NOFLAG = 6         // ... that must not
const SK_NEW = 7
const SK_OLD = 8
const SK_RECENT = 9
const SK_HEADER = 10        // text: the field name, text2: what is looked for
const SK_BODY = 11
const SK_TEXT = 12
const SK_BEFORE = 13        // num: a day (days since 1970)
const SK_ON = 14
const SK_SINCE = 15
const SK_SENTBEFORE = 16
const SK_SENTON = 17
const SK_SENTSINCE = 18
const SK_LARGER = 19
const SK_SMALLER = 20
const SK_SEQ = 21           // set: the numbers
const SK_UID = 22
const SK_NONE = 23          // nothing matches (KEYWORD)

const IMAPD_LINE_MAX = 65536
// The keys of a SEARCH: how deep they may stand in each other (in ( ),
// behind NOT and OR), and how many nodes they may make (a key is one,
// and so is the AND of two keys that stand side by side: about a
// thousand keys).  The reader and the search call themselves for a key
// in a key, and the stack has an end: a command of 60,000 "(" ended the
// server before these bounds.
const IMAPD_SEARCH_DEPTH = 32
const IMAPD_SEARCH_NODES = 2000
const IMAPD_IDLE_CHECK = 2000           // ms between looks at a mailbox in IDLE
const IMAPD_AUTOLOGOUT = 1800000        // 30 minutes

struct FItem {
    kind: i64,
    label: [u8],        // BODY[...]: the section as given
    path: [i64],        // its part numbers
    text: i64,          // SEC_...
    fields: [u8],       // HEADER.FIELDS: the names, upper case, each ended by a zero byte
    start: i64,         // <start.count>, -1 for none
    count: i64,
    peek: bool
}

struct SNode {
    kind: i64,
    a: i64,             // the children of AND, OR, NOT (their places)
    b: i64,
    num: i64,
    text: [u8],
    text2: [u8],
    set: [i64]          // pairs of from and to, -1 for "*"
}

struct Imapd {
    io: ImapIo,
    cfg: *TlsConfig,
    name: string,       // the name of this server
    at: i64,            // IMAPD_AT_...
    secure: bool,
    implicit: bool,     // TLS before the greeting
    need_tls: bool,     // a password only over TLS
    tokens: bool,       // logins by a token are taken (imapd_tokens)
    mech: i64,          // the login by a token: SASL_OAUTHBEARER, SASL_XOAUTH2; 0: a password
    authed: bool,
    user: Buf,
    pass: Buf,
    root: string,       // the Maildir of the user (0 before a login)
    cmd: Buf,           // the bytes of the command that is done
    tag: Buf,
    lit_at: i64,        // up to where in io.inb literals have had their "+"
    max: i64,           // the most bytes of a command, its literals with it
    sel: bool,          // a mailbox is selected
    readonly: bool,
    box: string,        // its Maildir
    boxname: Buf,       // its name (UTF-8)
    md: *Maildir,       // what the client knows of it
    recent: *Vec<i64>,  // the UIDs that are \Recent for this connection
    fitems: *Vec<FItem>,
    fset: *Vec<i64>,    // the places of the messages of a FETCH in pieces
    fat: i64,
    fuid: bool,
    fgone: bool,
    last: i64,          // when the last command came, ms
    check_at: i64,      // when IDLE looks at the mailbox again, ms
    bad: i64            // wrong commands in a row
}

// The message that a FETCH or a SEARCH looks at, read when it is needed.
struct Imsg {
    i: i64,             // its place in md
    read: bool,         // the file was read (ok says whether it could be)
    ok: bool,
    raw: [u8],          // the bytes of the file
    data: [u8],         // the same with CR LF (raw itself, or a copy)
    copy: bool,
    tree: *MimeTree     // 0 until it is needed
}

fn imapd_ms() (r: i64) {
    mut r = time_now_ns() / 1000000
}

// === The connection ===

// The server side of the connection on the socket fd.  cfg: a TlsConfig
// with a certificate for STARTTLS, or 0.  name: the name of this server.
fn imapd_open(fd: i64, cfg: *TlsConfig, name: string) (r: *Imapd) {
    let s = make(Imapd)
    mut s.io.fd = fd
    buf_init(&s.io.inb, 4096)
    buf_init(&s.io.out, 4096)
    buf_init(&s.user, 64)
    buf_init(&s.pass, 64)
    buf_init(&s.cmd, 256)
    buf_init(&s.tag, 32)
    buf_init(&s.boxname, 64)
    mut s.cfg = cfg
    mut s.name = str_from(str_bytes(name))
    mut s.need_tls = cfg != 0
    mut s.max = 67108864
    mut s.at = IMAPD_AT_GREETING
    mut s.lit_at = -1
    let rv: *Vec<i64> = Vec::new()
    mut s.recent = rv
    let fs: *Vec<i64> = Vec::new()
    mut s.fset = fs
    let fi: *Vec<FItem> = Vec::new()
    mut s.fitems = fi
    mut s.last = imapd_ms()
    mut r = s
}

// TLS from the first byte (port 993): call it right after imapd_open.
fn imapd_tls_now(s: *Imapd) (r: i64) {
    mut r = -1
    if s.cfg != 0 && s.io.t == 0 {
        mut s.io.t = tls_new(s.cfg)
        if s.io.t != 0 {
            mut s.at = IMAPD_AT_TLS
            mut s.implicit = true
            mut r = 0
        }
    }
}

// Whether a password is taken only over TLS (the default with a
// certificate).
fn imapd_need_tls(s: *Imapd, yes: bool) {
    mut s.need_tls = yes
}

// The most bytes of a command with its literals (APPEND of a message).
fn imapd_max(s: *Imapd, n: i64) {
    mut s.max = n
}

fn imapd_fd(s: *Imapd) (r: i64) {
    mut r = s.io.fd
}

// What to wait for on imapd_fd: 4 room to write, else 1 something to read.
fn imapd_events(s: *Imapd) (r: i64) {
    mut r = 1
    if imap_io_unsent(&s.io) || s.at == IMAPD_AT_FETCH { mut r = 4 }
}

// How many milliseconds a wait may last before imapd_step must be called
// again: a client in IDLE is told of news; one that says nothing for 30
// minutes is sent away.
fn imapd_due(s: *Imapd) (r: i64) {
    let now = imapd_ms()
    mut r = s.last + IMAPD_AUTOLOGOUT - now
    if s.at == IMAPD_AT_IDLE && s.check_at - now < r { mut r = s.check_at - now }
    if r < 0 { mut r = 0 }
}

// The name and the password of the login that waits (IMAPD_LOGIN), or
// the token when imapd_by_token says so.
fn imapd_user(s: *Imapd) (r: [u8]) {
    mut r = buf_view(&s.user)
}

// Take logins by a bearer token of OAuth 2.0 too: AUTHENTICATE
// OAUTHBEARER and XOAUTH2 (lib/sasl.al).  A login by a token comes as
// IMAPD_LOGIN with imapd_by_token true and the token in imapd_password;
// imapd_deny sends the client the JSON of a refusal first.
fn imapd_tokens(s: *Imapd, yes: bool) {
    mut s.tokens = yes
}

// true when the login that waits is by a token.
fn imapd_by_token(s: *Imapd) (r: bool) {
    mut r = s.mech != 0
}

fn imapd_password(s: *Imapd) (r: [u8]) {
    mut r = buf_view(&s.pass)
}

fn imapd_secure(s: *Imapd) (r: bool) {
    mut r = s.secure
}

fn imapd_authed(s: *Imapd) (r: bool) {
    mut r = s.authed
}

// The login is right: root is the Maildir of the user (made when it is
// not there).
fn imapd_allow(s: *Imapd, root: string) {
    if s.at != IMAPD_AT_LOGIN { return }
    mut s.at = IMAPD_AT_COMMAND
    let e = maildir_make(root)
    if e < 0 {
        imapd_tagged(s, "NO [UNAVAILABLE] the mailbox of the user cannot be made")
    } else {
        mut s.root = str_from(str_bytes(root))
        mut s.authed = true
        imapd_tagged(s, "OK [CAPABILITY IMAP4rev1 LITERAL+ SASL-IR IDLE NAMESPACE UNSELECT UIDPLUS MOVE ID ENABLE CHILDREN SPECIAL-USE] logged in")
    }
    sasl_wipe(&s.pass, 0)
}

// The login is wrong.  A token is refused as RFC 7628 says: the JSON of
// the refusal, and NO after the client's end.
fn imapd_deny(s: *Imapd) {
    if s.at != IMAPD_AT_LOGIN { return }
    mut s.at = IMAPD_AT_COMMAND
    if s.mech != 0 {
        let j = make(Buf)
        buf_init(j, 64)
        sasl_bearer_error(j, s.mech)
        o_str(s, "+ ")
        b64_put(&s.io.out, buf_view(j))
        o_str(s, "\r\n")
        buf_free(j)
        free(j)
        mut s.at = IMAPD_AT_TOKEN_END
    } else {
        imapd_tagged(s, "NO [AUTHENTICATIONFAILED] the name or the password is wrong")
    }
    sasl_wipe(&s.pass, 0)
    mut s.bad = s.bad + 5
}

fn imapd_unselect(s: *Imapd) {
    if s.sel {
        maildir_free(s.md)
        str_free(s.box)
        mut s.md = 0
        mut s.box = 0
        mut s.sel = false
        s.recent.clear()
    }
}

// Close the socket and give the memory back.
fn imapd_close(s: *Imapd) (r: i64) {
    mut r = net_close(s.io.fd)
    imapd_unselect(s)
    if s.io.t != 0 { tls_free(s.io.t) }
    buf_free(&s.io.inb)
    buf_free(&s.io.out)
    buf_free(&s.user)
    buf_free(&s.pass)
    buf_free(&s.cmd)
    buf_free(&s.tag)
    buf_free(&s.boxname)
    imapd_fetch_free(s)
    s.recent.free()
    s.fset.free()
    s.fitems.free()
    str_free(s.name)
    if s.root != 0 { str_free(s.root) }
    free(s)
}

// === Writing ===

fn o_str(s: *Imapd, t: string) {
    buf_str(&s.io.out, t)
}

fn o_add(s: *Imapd, v: [u8]) {
    buf_add(&s.io.out, v)
}

fn o_num(s: *Imapd, n: i64) {
    buf_num(&s.io.out, n)
}

fn o_byte(s: *Imapd, c: i64) {
    buf_byte(&s.io.out, c)
}

// The answer to the command: its tag, the text, CR LF.
fn imapd_tagged(s: *Imapd, text: string) {
    o_add(s, buf_view(&s.tag))
    o_byte(s, ' ')
    o_str(s, text)
    o_str(s, "\r\n")
}

// The same with the bytes of a text.
fn imapd_tagged_v(s: *Imapd, kind: string, text: [u8]) {
    o_add(s, buf_view(&s.tag))
    o_byte(s, ' ')
    o_str(s, kind)
    o_byte(s, ' ')
    o_add(s, text)
    o_str(s, "\r\n")
}

fn imapd_bad(s: *Imapd, text: string) {
    o_add(s, buf_view(&s.tag))
    o_str(s, " BAD ")
    o_str(s, text)
    o_str(s, "\r\n")
    mut s.bad = s.bad + 1
}

// true when v can go out as a quoted string.
fn imapd_quotable(v: [u8]) (r: bool) {
    mut r = v.len < 1000
    for c in v {
        if c == '\r' || c == '\n' || c == 0 || c >= 128 { mut r = false }
    }
}

// The bytes v as a string: quoted, or a literal.
fn o_string(s: *Imapd, v: [u8]) {
    if imapd_quotable(v) {
        o_byte(s, '"')
        for c in v {
            if c == '"' || c == '\\' { o_byte(s, '\\') }
            o_byte(s, c)
        }
        o_byte(s, '"')
    } else {
        o_byte(s, '{')
        o_num(s, v.len)
        o_str(s, "}\r\n")
        o_add(s, v)
    }
}

// The name of a mailbox (UTF-8) in modified UTF-7, as a string.
fn o_mailbox(s: *Imapd, name: [u8]) {
    let b = make(Buf)
    buf_init(b, name.len + 16)
    if imap_utf7(b, name) < 0 {
        buf_clear(b)
        buf_add(b, name)
    }
    o_string(s, buf_view(b))
    buf_free(b)
    free(b)
}

// The flags of message i of the selected mailbox, in parentheses.
fn o_flags(s: *Imapd, i: i64) {
    let f = maildir_flags(s.md, i)
    o_byte(s, '(')
    let first = true
    let letters = str_bytes("RFTSD")
    let names = ["\\Answered", "\\Flagged", "\\Deleted", "\\Seen", "\\Draft"]
    for k in 0..5 {
        let has = false
        for c in f {
            if c == letters[k] { mut has = true }
        }
        if has {
            if !first { o_byte(s, ' ') }
            o_str(s, names[k])
            mut first = false
        }
    }
    if imapd_is_recent(s, maildir_uid(s.md, i)) {
        if !first { o_byte(s, ' ') }
        o_str(s, "\\Recent")
    }
    o_byte(s, ')')
}

fn imapd_is_recent(s: *Imapd, uid: i64) (r: bool) {
    mut r = false
    for u in s.recent.items() {
        if u == uid { mut r = true }
    }
}

// === Reading commands ===

struct Ia {
    p: [u8],
    at: i64,
    bad: bool,
    depth: i64      // SEARCH: how many keys in keys the reader is in
}

fn ia_upper(c: i64) (r: i64) {
    mut r = c
    if c >= 'a' && c <= 'z' { mut r = c - 32 }
}

// true when the bytes a are the word w in any case.
fn imapd_is(a: [u8], w: string) (r: bool) {
    mut r = a.len == str_len(w)
    let i = 0
    while r && i < a.len {
        if ia_upper(a[i]) != ia_upper(str_at(w, i)) { mut r = false }
        mut i = i + 1
    }
}

fn ia_more(c: *Ia) (r: bool) {
    mut r = c.at < c.p.len
}

fn ia_peek(c: *Ia) (r: i64) {
    mut r = -1
    if c.at < c.p.len { mut r = c.p[c.at] }
}

// One space, which must be there.
fn ia_sp(c: *Ia) {
    if c.at < c.p.len && c.p[c.at] == ' ' {
        mut c.at = c.at + 1
    } else {
        mut c.bad = true
    }
}

// The byte ch, which must be next.
fn ia_want(c: *Ia, ch: i64) {
    if c.at < c.p.len && c.p[c.at] == ch {
        mut c.at = c.at + 1
    } else {
        mut c.bad = true
    }
}

// A character of an atom; with brackets, "]" too (ASTRING-CHAR).
fn ia_atom_char(ch: i64, bracket: bool) (r: bool) {
    mut r = ch > ' ' && ch < 127 && ch != '(' && ch != ')' && ch != '{' && ch != '%' && ch != '*' && ch != '"' && ch != '\\'
    if ch == ']' && !bracket { mut r = false }
}

// An atom (a view); empty, and c.bad, when there is none.
fn ia_atom(c: *Ia) (r: [u8]) {
    let a = c.at
    while c.at < c.p.len && ia_atom_char(c.p[c.at], false) { mut c.at = c.at + 1 }
    mut r = c.p[a..c.at]
    if r.len == 0 { mut c.bad = true }
}

// A literal {N}, {N+} and its bytes, from "{" on, at the end of b.
fn ia_literal(c: *Ia, b: *Buf) {
    mut c.at = c.at + 1
    let n = mb_number(c.p, c.at)
    mut c.at = g_mb_next
    if c.at < c.p.len && c.p[c.at] == '+' { mut c.at = c.at + 1 }
    ia_want(c, '}')
    if c.at < c.p.len && c.p[c.at] == '\r' { mut c.at = c.at + 1 }
    ia_want(c, '\n')
    if n < 0 || c.at + n > c.p.len {
        mut c.bad = true
        return
    }
    if !c.bad {
        buf_add(b, c.p[c.at..c.at + n])
        mut c.at = c.at + n
    }
}

// A quoted string from its quote on, at the end of b.
fn ia_quoted(c: *Ia, b: *Buf) {
    mut c.at = c.at + 1
    let go = true
    while go {
        if c.at >= c.p.len || c.p[c.at] == '\r' || c.p[c.at] == '\n' {
            mut c.bad = true
            mut go = false
        } else if c.p[c.at] == '"' {
            mut c.at = c.at + 1
            mut go = false
        } else {
            if c.p[c.at] == '\\' && c.at + 1 < c.p.len { mut c.at = c.at + 1 }
            buf_byte(b, c.p[c.at])
            mut c.at = c.at + 1
        }
    }
}

// An astring (an atom with "]" in it, a quoted string or a literal) at the
// end of b.
fn ia_astring(c: *Ia, b: *Buf) {
    let ch = ia_peek(c)
    if ch == '"' {
        ia_quoted(c, b)
    } else if ch == '{' {
        ia_literal(c, b)
    } else {
        let a = c.at
        while c.at < c.p.len && ia_atom_char(c.p[c.at], true) { mut c.at = c.at + 1 }
        if c.at == a { mut c.bad = true }
        buf_add(b, c.p[a..c.at])
    }
}

// A number; -1, and c.bad, when there is none.
fn ia_number(c: *Ia) (r: i64) {
    mut r = mb_number(c.p, c.at)
    if r < 0 {
        mut c.bad = true
    } else {
        mut c.at = g_mb_next
    }
}

// A sequence set ("1:3,5,7:*") as pairs of from and to, -1 for "*": a new
// slice.
fn ia_set(c: *Ia) (r: [i64]) {
    let v: *Vec<i64> = Vec::new()
    let go = true
    while go {
        let a = -1
        if ia_peek(c) == '*' {
            mut c.at = c.at + 1
        } else {
            mut a = ia_number(c)
            if a == 0 { mut c.bad = true }
        }
        let z = a
        if ia_peek(c) == ':' {
            mut c.at = c.at + 1
            if ia_peek(c) == '*' {
                mut c.at = c.at + 1
                mut z = -1
            } else {
                mut z = ia_number(c)
                if z == 0 { mut c.bad = true }
            }
        }
        v.push(a)
        v.push(z)
        if ia_peek(c) == ',' { mut c.at = c.at + 1 } else { mut go = false }
        if c.bad { mut go = false }
    }
    mut r = make([i64], v.len())
    for i in 0..v.len() {
        mut r[i] = v.get(i)
    }
    v.free()
}

// true when n is in the set, with "*" the number star.
fn imapd_in_set(set: [i64], n: i64, star: i64) (r: bool) {
    mut r = false
    let i = 0
    while i + 1 < set.len && !r {
        let a = set[i]
        let z = set[i + 1]
        if a < 0 { mut a = star }
        if z < 0 { mut z = star }
        if a > z {
            let t = a
            mut a = z
            mut z = t
        }
        if n >= a && n <= z { mut r = true }
        mut i = i + 2
    }
}

// Where the command that starts io.inb ends (the LF of its last line,
// behind its literals), or -1 when it is not all there yet.  A literal
// that waits for a "+" gets one; one too large gets a NO (its client does
// not send it) or, after LITERAL+, the end of the connection: -2.
fn imapd_command_end(s: *Imapd) (r: i64) {
    let p = buf_view(&s.io.inb)
    let i = 0
    mut r = -1
    while true {
        let nl = mb_line_end(p, i)
        if nl - i > IMAPD_LINE_MAX {
            mut r = -3
            return
        }
        if nl >= p.len { return }
        let e = nl
        if e > i && p[e - 1] == '\r' { mut e = e - 1 }
        let n = -1
        let plus = false
        if e > i && p[e - 1] == '}' {
            let k = e - 2
            if k >= i && p[k] == '+' {
                mut plus = true
                mut k = k - 1
            }
            let d = k
            while d >= i && p[d] >= '0' && p[d] <= '9' { mut d = d - 1 }
            if d >= i && d < k && p[d] == '{' { mut n = mb_number(p, d + 1) }
        }
        if n < 0 {
            mut r = nl
            mut s.lit_at = -1
            return
        }
        if nl + 1 + n > s.max {
            mut r = -2
            if !plus {
                // the client waits for the "+": it is told no, and the
                // line is dropped
                mut r = -4
                mut g_imapd_drop = nl + 1
            }
            return
        }
        if !plus && s.lit_at < nl {
            o_str(s, "+ Ready for literal data\r\n")
            mut s.lit_at = nl
        }
        if p.len < nl + 1 + n { return }
        mut i = nl + 1 + n
    }
}

let g_imapd_drop: i64 = 0

// === Mailboxes ===

// The name of a mailbox in the command (modified UTF-7) as UTF-8 at the
// end of b: true, or false when it is no name of a mailbox here.
fn ia_mailbox(c: *Ia, b: *Buf) (r: bool) {
    let raw = make(Buf)
    buf_init(raw, 64)
    ia_astring(c, raw)
    mut r = !c.bad
    if r && imap_from_utf7(b, buf_view(raw)) < 0 { mut r = false }
    buf_free(raw)
    free(raw)
    if r { mut r = imapd_name_ok(buf_view(b)) }
}

// true for a name that can be a folder: no "/", no empty part between
// dots, no control character.
fn imapd_name_ok(n: [u8]) (r: bool) {
    mut r = n.len > 0 && n.len < 512 && n[0] != '.' && n[n.len - 1] != '.'
    for i in 0..n.len {
        let c = n[i]
        if c < ' ' || c == 127 || c == '/' { mut r = false }
        if c == '.' && i > 0 && n[i - 1] == '.' { mut r = false }
    }
}

// true for INBOX in any case.
fn imapd_inbox(n: [u8]) (r: bool) {
    mut r = imapd_is(n, "INBOX")
}

// The Maildir of the mailbox name: a new string.
fn imapd_path(s: *Imapd, name: [u8]) (r: string) {
    let n = str_from(name)
    mut r = maildir_folder(s.root, n)
    str_free(n)
}

// The names of every mailbox of the user, INBOX first, UTF-8: new strings.
fn imapd_all(s: *Imapd) (r: *Vec<string>) {
    let v: *Vec<string> = Vec::new()
    mut r = v
    v.push(str_from(str_bytes("INBOX")))
    let f = maildir_folders(s.root)
    for n in f.items() {
        if imapd_name_ok(str_bytes(n)) {
            v.push(n)
        } else {
            str_free(n)
        }
    }
    f.free()
}

fn imapd_strs_free(v: *Vec<string>) {
    for n in v.items() {
        str_free(n)
    }
    v.free()
}

// true when the name matches the pattern of LIST: "*" anything, "%"
// anything without the delimiter "."; INBOX in any case.
//
// can[k] says whether the pattern so far matches the first k bytes of the
// name; every byte of the pattern makes the next can from it, so the time
// is the length of the pattern times that of the name.  (Trying every
// place for every "*" in turn took a time that doubled with each one:
// LIST "" "*a*a*a*a*a*a*a*a*b" held the server for minutes.)
fn imapd_match(name: [u8], pat: [u8]) (r: bool) {
    let n = name.len
    let can = make([bool], n + 1)
    let next = make([bool], n + 1)
    mut can[0] = true
    for k in 1..n + 1 { mut can[k] = false }
    for c in pat {
        if c == '*' || c == '%' {
            mut next[0] = can[0]
            for k in 1..n + 1 {
                mut next[k] = can[k] || (next[k - 1] && (c == '*' || name[k - 1] != '.'))
            }
        } else {
            mut next[0] = false
            for k in 1..n + 1 {
                mut next[k] = can[k - 1] && name[k - 1] == c
            }
        }
        let t = can
        mut can = next
        mut next = t
    }
    mut r = can[n]
    free(can)
    free(next)
}

fn imapd_matches(name: [u8], pat: [u8]) (r: bool) {
    if imapd_inbox(name) && pat.len >= 5 && imapd_is(pat[0..5], "INBOX") {
        // INBOX in any case in the pattern
        let b = make(Buf)
        buf_init(b, pat.len)
        buf_str(b, "INBOX")
        buf_add(b, pat[5..pat.len])
        mut r = imapd_match(name, buf_view(b))
        buf_free(b)
        free(b)
    } else {
        mut r = imapd_match(name, pat)
    }
}

// The special use of a folder by its name (RFC 6154), or "".
fn imapd_special(name: [u8]) (r: string) {
    mut r = ""
    if imapd_is(name, "Sent") { mut r = "\\Sent" }
    if imapd_is(name, "Drafts") { mut r = "\\Drafts" }
    if imapd_is(name, "Trash") { mut r = "\\Trash" }
    if imapd_is(name, "Junk") || imapd_is(name, "Spam") { mut r = "\\Junk" }
    if imapd_is(name, "Archive") { mut r = "\\Archive" }
}

// The names of the subscriptions (the file "subscriptions" of the
// Maildir, a name on each line): new strings.
fn imapd_subs(s: *Imapd) (r: *Vec<string>) {
    let v: *Vec<string> = Vec::new()
    mut r = v
    let f = mb_join_str(s.root, "subscriptions")
    let t = os_read_file(f)
    str_free(f)
    let i = 0
    while i < t.len {
        let e = mb_line_end(t, i)
        if e > i { v.push(str_from(t[i..e])) }
        mut i = e + 1
    }
    free(t)
}

// The name joins the subscriptions (add) or leaves them: 0, or the error.
fn imapd_sub_change(s: *Imapd, name: [u8], add: bool) (r: i64) {
    let v = imapd_subs(s)
    let b = make(Buf)
    buf_init(b, 256)
    let there = false
    for n in v.items() {
        if mb_same(str_bytes(n), name) {
            mut there = true
            if add {
                buf_str(b, n)
                buf_byte(b, '\n')
            }
        } else {
            buf_str(b, n)
            buf_byte(b, '\n')
        }
    }
    if add && !there {
        buf_add(b, name)
        buf_byte(b, '\n')
    }
    let f = mb_join_str(s.root, "subscriptions")
    let tmp = mb_join_str(s.root, "subscriptions.new")
    mut r = os_write_file(tmp, buf_view(b))
    if r >= 0 { mut r = os_rename(tmp, f) }
    str_free(f)
    str_free(tmp)
    imapd_strs_free(v)
    buf_free(b)
    free(b)
}

// LIST and LSUB: the names that match reference and pattern.
fn imapd_list(s: *Imapd, c: *Ia, lsub: bool) {
    let refb = make(Buf)
    let patb = make(Buf)
    buf_init(refb, 64)
    buf_init(patb, 64)
    ia_sp(c)
    let r1 = make(Buf)
    buf_init(r1, 64)
    ia_astring(c, r1)
    ia_sp(c)
    // a pattern: an astring with % and * in it, or a string
    let ch = ia_peek(c)
    let p1 = make(Buf)
    buf_init(p1, 64)
    if ch == '"' || ch == '{' {
        ia_astring(c, p1)
    } else {
        let a = c.at
        while c.at < c.p.len && (ia_atom_char(c.p[c.at], true) || c.p[c.at] == '%' || c.p[c.at] == '*') { mut c.at = c.at + 1 }
        buf_add(p1, c.p[a..c.at])
    }
    if c.bad || ia_more(c) {
        imapd_bad(s, "LIST reference pattern")
    } else if imap_from_utf7(refb, buf_view(r1)) < 0 || imap_from_utf7(patb, buf_view(p1)) < 0 {
        imapd_tagged(s, "NO the name is not modified UTF-7")
    } else if buf_len(patb) == 0 && !lsub {
        // the delimiter and the root of the reference
        o_str(s, "* LIST (\\Noselect) \".\" \"\"\r\n")
        imapd_tagged(s, "OK LIST completed")
    } else {
        let pat = make(Buf)
        buf_init(pat, 128)
        buf_add(pat, buf_view(refb))
        buf_add(pat, buf_view(patb))
        let all = imapd_all(s)
        let subs: *Vec<string> = 0
        if lsub { mut subs = imapd_subs(s) }
        // the parents that are no folders ("Lists" of "Lists.alang")
        let names: *Vec<string> = Vec::new()
        for n in all.items() {
            names.push(str_from(str_bytes(n)))
        }
        for n in all.items() {
            let nb = str_bytes(n)
            for k in 0..nb.len {
                if nb[k] == '.' {
                    let there = false
                    for m in names.items() {
                        if mb_same(str_bytes(m), nb[0..k]) { mut there = true }
                    }
                    if !there { names.push(str_from(nb[0..k])) }
                }
            }
        }
        names.sort(|a: string, b: string| str_cmp(a, b) < 0)
        for n in names.items() {
            let nb = str_bytes(n)
            let real = false
            for m in all.items() {
                if mb_same(str_bytes(m), nb) { mut real = true }
            }
            let subscribed = false
            if lsub {
                for m in subs.items() {
                    if mb_same(str_bytes(m), nb) || (imapd_inbox(nb) && imapd_inbox(str_bytes(m))) { mut subscribed = true }
                }
            }
            if imapd_matches(nb, buf_view(pat)) && (!lsub || subscribed) {
                let kids = false
                for m in all.items() {
                    let mb = str_bytes(m)
                    if mb.len > nb.len + 1 && mb_has(mb, 0, n) && mb[nb.len] == '.' { mut kids = true }
                }
                if lsub { o_str(s, "* LSUB (") } else { o_str(s, "* LIST (") }
                if !real { o_str(s, "\\Noselect ") }
                if kids { o_str(s, "\\HasChildren") } else { o_str(s, "\\HasNoChildren") }
                let sp = imapd_special(nb)
                if str_len(sp) > 0 {
                    o_byte(s, ' ')
                    o_str(s, sp)
                }
                o_str(s, ") \".\" ")
                o_mailbox(s, nb)
                o_str(s, "\r\n")
            }
        }
        if lsub {
            imapd_tagged(s, "OK LSUB completed")
            imapd_strs_free(subs)
        } else {
            imapd_tagged(s, "OK LIST completed")
        }
        imapd_strs_free(names)
        imapd_strs_free(all)
        buf_free(pat)
        free(pat)
    }
    buf_free(refb)
    buf_free(patb)
    buf_free(r1)
    buf_free(p1)
    free(refb)
    free(patb)
    free(r1)
    free(p1)
}

// === The selected mailbox ===

// What changed in the selected mailbox since the client last knew it:
// EXPUNGE for the messages that are gone, FETCH of the flags that others
// changed, EXISTS and RECENT for new ones (which move to cur/ when the
// mailbox is selected to write).
fn imapd_refresh(s: *Imapd) {
    if !s.sel { return }
    let md2 = maildir_sync(s.box)
    if md2 == 0 {
        o_str(s, "* BYE the mailbox is gone\r\n")
        mut s.at = IMAPD_AT_BYE
        return
    }
    if md2.uidvalidity != s.md.uidvalidity {
        o_str(s, "* BYE the UIDs of the mailbox have changed\r\n")
        mut s.at = IMAPD_AT_BYE
        maildir_free(md2)
        return
    }
    let old = s.md.msgs.items()
    // gone: from the highest number down, so that the numbers below stay
    let i = old.len - 1
    while i >= 0 {
        if maildir_find_uid(md2, old[i].uid) < 0 {
            o_str(s, "* ")
            o_num(s, i + 1)
            o_str(s, " EXPUNGE\r\n")
        }
        mut i = i - 1
    }
    // flags that others changed: the messages that stay come first in md2,
    // in the same order
    let k = 0
    for m in old {
        let j = maildir_find_uid(md2, m.uid)
        if j >= 0 {
            if !mb_same(maildir_flags(md2, j), mb_flags_of(m)) {
                let save = s.md
                mut s.md = md2
                o_str(s, "* ")
                o_num(s, j + 1)
                o_str(s, " FETCH (FLAGS ")
                o_flags(s, j)
                o_str(s, ")\r\n")
                mut s.md = save
            }
            mut k = k + 1
        }
    }
    let n = maildir_count(md2)
    if n > k {
        // new ones: recent for this connection when they are in new/
        for j in k..n {
            if maildir_is_new(md2, j) {
                s.recent.push(maildir_uid(md2, j))
                if !s.readonly { maildir_keep(md2, j) }
            }
        }
        o_str(s, "* ")
        o_num(s, n)
        o_str(s, " EXISTS\r\n* ")
        o_num(s, s.recent.len())
        o_str(s, " RECENT\r\n")
    }
    maildir_free(s.md)
    mut s.md = md2
}

// The flags of an MdMsg (a view).
fn mb_flags_of(m: MdMsg) (r: [u8]) {
    mut r = m.info[0..0]
    if m.info.len >= 2 && m.info[0] == '2' && m.info[1] == ',' { mut r = m.info[2..m.info.len] }
}

// Messages taken away by this connection leave md.
fn imapd_compact(s: *Imapd) {
    let v: *Vec<MdMsg> = Vec::new()
    for m in s.md.msgs.items() {
        if m.gone {
            free(m.name)
            free(m.info)
        } else {
            v.push(m)
        }
    }
    s.md.msgs.free()
    mut s.md.msgs = v
}

// SELECT and EXAMINE.
fn imapd_select(s: *Imapd, c: *Ia, readonly: bool) {
    let name = make(Buf)
    buf_init(name, 64)
    ia_sp(c)
    let ok = ia_mailbox(c, name)
    if c.bad || ia_more(c) {
        imapd_bad(s, "SELECT mailbox")
    } else {
        imapd_unselect(s)
        let path = imapd_path(s, buf_view(name))
        let md: *Maildir = 0
        if ok && maildir_is(path) { mut md = maildir_sync(path) }
        if md == 0 {
            imapd_tagged(s, "NO [NONEXISTENT] no such mailbox")
            str_free(path)
        } else {
            mut s.sel = true
            mut s.readonly = readonly
            mut s.box = path
            mut s.md = md
            buf_clear(&s.boxname)
            buf_add(&s.boxname, buf_view(name))
            let unseen = -1
            for i in 0..maildir_count(md) {
                if maildir_is_new(md, i) {
                    s.recent.push(maildir_uid(md, i))
                    if !readonly { maildir_keep(md, i) }
                }
                if unseen < 0 && !maildir_has_flag(md, i, 'S') { mut unseen = i + 1 }
            }
            o_str(s, "* FLAGS (\\Answered \\Flagged \\Deleted \\Seen \\Draft)\r\n")
            if readonly {
                o_str(s, "* OK [PERMANENTFLAGS ()] read-only\r\n")
            } else {
                o_str(s, "* OK [PERMANENTFLAGS (\\Answered \\Flagged \\Deleted \\Seen \\Draft)] no keywords\r\n")
            }
            o_str(s, "* ")
            o_num(s, maildir_count(md))
            o_str(s, " EXISTS\r\n* ")
            o_num(s, s.recent.len())
            o_str(s, " RECENT\r\n")
            if unseen > 0 {
                o_str(s, "* OK [UNSEEN ")
                o_num(s, unseen)
                o_str(s, "] the first unseen\r\n")
            }
            o_str(s, "* OK [UIDVALIDITY ")
            o_num(s, md.uidvalidity)
            o_str(s, "] UIDs valid\r\n* OK [UIDNEXT ")
            o_num(s, md.uidnext)
            o_str(s, "] the next UID\r\n")
            if readonly {
                imapd_tagged(s, "OK [READ-ONLY] EXAMINE completed")
            } else {
                imapd_tagged(s, "OK [READ-WRITE] SELECT completed")
            }
        }
    }
    buf_free(name)
    free(name)
}

// The places of the messages of the set: by number, or by UID.
fn imapd_places(s: *Imapd, set: [i64], uid: bool) (r: *Vec<i64>) {
    let v: *Vec<i64> = Vec::new()
    mut r = v
    let n = maildir_count(s.md)
    if n == 0 { return }
    let star = n
    if uid { mut star = maildir_uid(s.md, n - 1) }
    for i in 0..n {
        let key = i + 1
        if uid { mut key = maildir_uid(s.md, i) }
        if imapd_in_set(set, key, star) { v.push(i) }
    }
}

// true when every number of the set is a message here (a set of UIDs
// may name UIDs that are not there).
fn imapd_set_ok(s: *Imapd, set: [i64]) (r: bool) {
    let n = maildir_count(s.md)
    mut r = true
    for x in set {
        if x > n || (x < 0 && n == 0) { mut r = false }
    }
}

// === Messages ===

fn imsg_load(s: *Imapd, m: *Imsg) {
    if m.read { return }
    mut m.read = true
    mut m.raw = maildir_read(s.md, m.i)
    mut m.ok = g_os_err >= 0
    mut m.data = mail_crlf(m.raw)
    mut m.copy = g_mail_copy
}

fn imsg_tree(s: *Imapd, m: *Imsg) (r: *MimeTree) {
    imsg_load(s, m)
    if m.tree == 0 { mut m.tree = mime_parse(m.data) }
    mut r = m.tree
}

fn imsg_free(m: *Imsg) {
    if m.read {
        if m.copy { free(m.data) }
        free(m.raw)
    }
    if m.tree != 0 { mime_free(m.tree) }
}

// The date of INTERNALDATE: "17-Jul-1996 02:44:25 +0000".
fn o_date(s: *Imapd, t: i64) {
    let days = t / 86400
    let secs = t - days * 86400
    let (y, m, d) = mb_civil(days)
    o_byte(s, '"')
    if d < 10 { o_byte(s, '0') }
    o_num(s, d)
    o_byte(s, '-')
    o_add(s, str_bytes("JanFebMarAprMayJunJulAugSepOctNovDec")[(m - 1) * 3..m * 3])
    o_byte(s, '-')
    o_num(s, y)
    o_byte(s, ' ')
    let b = make(Buf)
    buf_init(b, 16)
    mb_two(b, secs / 3600, '0')
    buf_byte(b, ':')
    mb_two(b, (secs / 60) % 60, '0')
    buf_byte(b, ':')
    mb_two(b, secs % 60, '0')
    o_add(s, buf_view(b))
    buf_free(b)
    free(b)
    o_str(s, " +0000\"")
}

// A field of the header h unfolded, as a string or NIL.
fn o_field(s: *Imapd, h: *MailHead, name: string) {
    let k = mail_find(h, name, 0)
    if k < 0 {
        o_str(s, "NIL")
        return
    }
    let b = make(Buf)
    buf_init(b, 128)
    mail_unfold(b, h.fields[k].value)
    o_string(s, buf_view(b))
    buf_free(b)
    free(b)
}

// The addresses of a field of h as a list of ENVELOPE, or NIL; the field
// other when h has no field name (Sender and Reply-To are From then).
fn o_addrs(s: *Imapd, h: *MailHead, name: string, other: string) {
    let k = mail_find(h, name, 0)
    if k < 0 && str_len(other) > 0 { mut k = mail_find(h, other, 0) }
    if k < 0 {
        o_str(s, "NIL")
        return
    }
    let out = make([MailAddr], 100)
    let n = mail_addrs(h.fields[k].value, out)
    if n <= 0 {
        o_str(s, "NIL")
    } else {
        o_byte(s, '(')
        for i in 0..n {
            o_byte(s, '(')
            if out[i].name.len > 0 { o_string(s, out[i].name) } else { o_str(s, "NIL") }
            o_str(s, " NIL ")
            o_string(s, out[i].local)
            o_byte(s, ' ')
            if out[i].domain.len > 0 { o_string(s, out[i].domain) } else { o_str(s, "NIL") }
            o_byte(s, ')')
        }
        o_byte(s, ')')
        mail_addrs_free(out, n)
    }
    free(out)
}

// The ENVELOPE of the message msg (from its header on).
fn o_envelope(s: *Imapd, msg: [u8]) {
    let h = mail_head(msg, 1000)
    o_byte(s, '(')
    o_field(s, h, "date")
    o_byte(s, ' ')
    o_field(s, h, "subject")
    o_byte(s, ' ')
    o_addrs(s, h, "from", "")
    o_byte(s, ' ')
    o_addrs(s, h, "sender", "from")
    o_byte(s, ' ')
    o_addrs(s, h, "reply-to", "from")
    o_byte(s, ' ')
    o_addrs(s, h, "to", "")
    o_byte(s, ' ')
    o_addrs(s, h, "cc", "")
    o_byte(s, ' ')
    o_addrs(s, h, "bcc", "")
    o_byte(s, ' ')
    o_field(s, h, "in-reply-to")
    o_byte(s, ' ')
    o_field(s, h, "message-id")
    o_byte(s, ')')
    mail_head_free(h)
}

// The parameters of a field such as Content-Type, from the first ";" of
// v on: ("NAME" "value" ...), or NIL; with dflt the pair charset us-ascii
// when there is none.
fn o_params(s: *Imapd, v: [u8], dflt: bool) {
    let i = 0
    while i < v.len && v[i] != ';' {
        if v[i] == '"' {
            mut i = i + 1
            while i < v.len && v[i] != '"' {
                if v[i] == '\\' { mut i = i + 1 }
                mut i = i + 1
            }
        }
        mut i = i + 1
    }
    let n = 0
    let val = make(Buf)
    buf_init(val, 64)
    while i < v.len {
        // ";" name "=" value
        mut i = i + 1
        while i < v.len && (v[i] == ' ' || v[i] == '\t' || v[i] == '\r' || v[i] == '\n') { mut i = i + 1 }
        let a = i
        while i < v.len && v[i] != '=' && v[i] != ';' && v[i] > ' ' { mut i = i + 1 }
        let name = v[a..i]
        while i < v.len && (v[i] == ' ' || v[i] == '\t') { mut i = i + 1 }
        if i < v.len && v[i] == '=' && name.len > 0 {
            mut i = i + 1
            while i < v.len && (v[i] == ' ' || v[i] == '\t' || v[i] == '\r' || v[i] == '\n') { mut i = i + 1 }
            buf_clear(val)
            if i < v.len && v[i] == '"' {
                mut i = i + 1
                while i < v.len && v[i] != '"' {
                    if v[i] == '\\' && i + 1 < v.len { mut i = i + 1 }
                    if v[i] != '\r' && v[i] != '\n' { buf_byte(val, v[i]) }
                    mut i = i + 1
                }
                mut i = i + 1
            } else {
                while i < v.len && v[i] != ';' && v[i] > ' ' {
                    buf_byte(val, v[i])
                    mut i = i + 1
                }
            }
            if n == 0 { o_byte(s, '(') } else { o_byte(s, ' ') }
            o_string(s, name)
            o_byte(s, ' ')
            o_string(s, buf_view(val))
            mut n = n + 1
        }
        while i < v.len && v[i] != ';' { mut i = i + 1 }
    }
    if n > 0 {
        o_byte(s, ')')
    } else if dflt {
        o_str(s, "(\"charset\" \"us-ascii\")")
    } else {
        o_str(s, "NIL")
    }
    buf_free(val)
    free(val)
}

// The value of a field of the part (a view), and whether it is there.
fn imapd_part_field(t: *MimeTree, x: i64, name: string) (r: [u8], has: bool) {
    let h = t.parts[x].head
    let k = mail_find(h, name, 0)
    mut has = k >= 0
    mut r = str_bytes("")
    if has { mut r = h.fields[k].value }
    return
}

// A field of the part unfolded, as a string or NIL.
fn o_part_field(s: *Imapd, t: *MimeTree, x: i64, name: string) {
    o_field(s, t.parts[x].head, name)
}

// The places of the parts right in part x, in order: a new slice.
fn imapd_children(t: *MimeTree, x: i64) (r: [i64]) {
    let n = 0
    for i in 0..t.count {
        if t.parts[i].parent == x { mut n = n + 1 }
    }
    mut r = make([i64], n)
    let k = 0
    for i in 0..t.count {
        if t.parts[i].parent == x {
            mut r[k] = i
            mut k = k + 1
        }
    }
}

fn imapd_lines(v: [u8]) (r: i64) {
    mut r = 0
    for c in v {
        if c == '\n' { mut r = r + 1 }
    }
    if v.len > 0 && v[v.len - 1] != '\n' { mut r = r + 1 }
}

// The type and subtype of part x as two strings.
fn o_type(s: *Imapd, t: *MimeTree, x: i64) {
    let ty = t.parts[x].type
    let k = 0
    while k < ty.len && ty[k] != '/' { mut k = k + 1 }
    o_string(s, ty[0..k])
    o_byte(s, ' ')
    if k < ty.len { o_string(s, ty[k + 1..ty.len]) } else { o_str(s, "\"plain\"") }
}

fn imapd_type_is(t: *MimeTree, x: i64, prefix: string) (r: bool) {
    let ty = t.parts[x].type
    mut r = mb_has_nocase(ty, 0, prefix)
}

// Content-Disposition of part x: ("attachment" (params)) or NIL.
fn o_disposition(s: *Imapd, t: *MimeTree, x: i64) {
    let (v, has) = imapd_part_field(t, x, "content-disposition")
    if !has {
        o_str(s, "NIL")
        return
    }
    let i = 0
    while i < v.len && (v[i] == ' ' || v[i] == '\t') { mut i = i + 1 }
    let a = i
    while i < v.len && v[i] != ';' && v[i] > ' ' { mut i = i + 1 }
    o_byte(s, '(')
    o_string(s, v[a..i])
    o_byte(s, ' ')
    o_params(s, v, false)
    o_byte(s, ')')
}

// The BODYSTRUCTURE (ext) or BODY of part x of the tree t of msg.
fn o_structure(s: *Imapd, t: *MimeTree, x: i64, ext: bool, depth: i64) {
    if depth > 50 {
        o_str(s, "(\"text\" \"plain\" NIL NIL NIL \"7bit\" 0 0)")
        return
    }
    let p = t.parts[x]
    if imapd_type_is(t, x, "multipart/") {
        let kids = imapd_children(t, x)
        o_byte(s, '(')
        if kids.len == 0 { o_str(s, "(\"text\" \"plain\" (\"charset\" \"us-ascii\") NIL NIL \"7bit\" 0 0)") }
        for k in kids {
            o_structure(s, t, k, ext, depth + 1)
        }
        o_byte(s, ' ')
        o_string(s, p.type[10..p.type.len])
        if ext {
            o_byte(s, ' ')
            let (v, has) = imapd_part_field(t, x, "content-type")
            o_params(s, v, false)
            o_byte(s, ' ')
            o_disposition(s, t, x)
            o_str(s, " NIL NIL")
        }
        o_byte(s, ')')
        free(kids)
        return
    }
    o_byte(s, '(')
    o_type(s, t, x)
    o_byte(s, ' ')
    let (v, has) = imapd_part_field(t, x, "content-type")
    o_params(s, v, !has || imapd_type_is(t, x, "text/"))
    o_byte(s, ' ')
    o_part_field(s, t, x, "content-id")
    o_byte(s, ' ')
    o_part_field(s, t, x, "content-description")
    o_byte(s, ' ')
    let (enc, has_enc) = imapd_part_field(t, x, "content-transfer-encoding")
    if has_enc {
        let b = make(Buf)
        buf_init(b, 16)
        mail_unfold(b, enc)
        o_string(s, buf_view(b))
        buf_free(b)
        free(b)
    } else {
        o_str(s, "\"7bit\"")
    }
    o_byte(s, ' ')
    o_num(s, p.body.len)
    if imapd_type_is(t, x, "message/rfc822") || imapd_type_is(t, x, "message/global") {
        let kids = imapd_children(t, x)
        o_byte(s, ' ')
        o_envelope(s, p.body)
        o_byte(s, ' ')
        if kids.len > 0 {
            o_structure(s, t, kids[0], ext, depth + 1)
        } else {
            o_str(s, "(\"text\" \"plain\" (\"charset\" \"us-ascii\") NIL NIL \"7bit\" 0 0)")
        }
        o_byte(s, ' ')
        o_num(s, imapd_lines(p.body))
        free(kids)
    } else if imapd_type_is(t, x, "text/") {
        o_byte(s, ' ')
        o_num(s, imapd_lines(p.body))
    }
    if ext {
        o_str(s, " NIL ")
        o_disposition(s, t, x)
        o_str(s, " NIL NIL")
    }
    o_byte(s, ')')
}

// The part that the numbers of a section name (RFC 3501, 6.4.5): its
// place in t, or -1.
fn imapd_find_part(t: *MimeTree, path: [i64]) (r: i64) {
    mut r = 0
    let c = 0
    for idx in 0..path.len {
        let k = path[idx]
        let y = -1
        if imapd_type_is(t, c, "multipart/") {
            let kids = imapd_children(t, c)
            if k >= 1 && k <= kids.len { mut y = kids[k - 1] }
            free(kids)
        } else if k == 1 && (c == 0 || t.parts[c].parent >= 0) {
            // the body of a message that is not a multipart
            mut y = c
        }
        if y < 0 {
            mut r = -1
            return
        }
        if idx + 1 < path.len {
            if imapd_type_is(t, y, "message/rfc822") || imapd_type_is(t, y, "message/global") {
                let kids = imapd_children(t, y)
                if kids.len == 0 {
                    free(kids)
                    mut r = -1
                    return
                }
                mut c = kids[0]
                free(kids)
            } else if imapd_type_is(t, y, "multipart/") {
                mut c = y
            } else {
                mut r = -1
                return
            }
        }
        mut r = y
    }
}

// The place of the start of the slice part in the slice whole.
fn imapd_off(whole: [u8], part: [u8]) (r: i64) {
    mut r = part.ptr - whole.ptr
    if part.len == 0 && (r < 0 || r > whole.len) { mut r = whole.len }
}

// The header lines of h whose names are (not) in names, and the empty
// line, at the end of b.
fn imapd_fields(b: *Buf, h: *MailHead, names: [u8], not: bool) {
    for i in 0..h.count {
        let f = h.fields[i]
        let found = false
        let a = 0
        while a < names.len {
            let e = a
            while e < names.len && names[e] != 0 { mut e = e + 1 }
            if f.name.len == e - a {
                let same = true
                for k in 0..f.name.len {
                    if ia_upper(f.name[k]) != names[a + k] { mut same = false }
                }
                if same { mut found = true }
            }
            mut a = e + 1
        }
        if found != not {
            buf_add(b, f.raw)
            buf_str(b, "\r\n")
        }
    }
    buf_str(b, "\r\n")
}

// The bytes of the section of item it of the message m, at the end of b:
// false when the message has no such part.
fn imapd_section(s: *Imapd, m: *Imsg, it: FItem, b: *Buf) (r: bool) {
    imsg_load(s, m)
    let msg = m.data
    mut r = true
    let node: [u8] = msg          // the message whose header and text are meant
    let body: [u8] = msg          // what the numbers name
    let mime: [u8] = msg[0..0]
    if it.path.len > 0 {
        let t = imsg_tree(s, m)
        let x = imapd_find_part(t, it.path)
        if x < 0 {
            mut r = false
            return
        }
        let p = t.parts[x]
        mut body = p.body
        let bo = imapd_off(msg, p.body)
        if p.start <= bo { mut mime = msg[p.start..bo] }
        if imapd_type_is(t, x, "message/rfc822") || imapd_type_is(t, x, "message/global") {
            mut node = p.body
        } else {
            mut node = msg[0..0]
        }
    }
    if it.text == SEC_ALL {
        buf_add(b, body)
    } else if it.text == SEC_MIME {
        buf_add(b, mime)
    } else {
        if node.len == 0 && it.path.len > 0 {
            // HEADER and TEXT need a message
            mut r = false
            return
        }
        let h = mail_head(node, 10000)
        if it.text == SEC_HEADER {
            buf_add(b, node[0..h.body])
            if h.body == node.len && (node.len == 0 || node[node.len - 1] != '\n') {
                buf_str(b, "\r\n\r\n")
            } else if h.body == node.len {
                buf_str(b, "\r\n")
            }
        } else if it.text == SEC_TEXT {
            buf_add(b, node[h.body..node.len])
        } else {
            imapd_fields(b, h, it.fields, it.text == SEC_NOT)
        }
        mail_head_free(h)
    }
}

// The bytes as a string of FETCH, from start on (<partial>), or NIL.
fn o_body(s: *Imapd, v: [u8], start: i64, count: i64) {
    let a = 0
    let z = v.len
    if start >= 0 {
        mut a = start
        if a > v.len { mut a = v.len }
        if count < z - a { mut z = a + count }
    }
    let part = v[a..z]
    o_byte(s, '{')
    o_num(s, part.len)
    o_str(s, "}\r\n")
    o_add(s, part)
}

// === FETCH ===

fn imapd_fetch_free(s: *Imapd) {
    for it in s.fitems.items() {
        free(it.label)
        free(it.path)
        free(it.fields)
    }
    s.fitems.clear()
}

// One item of FETCH into s.fitems.
fn ia_fetch_item(s: *Imapd, c: *Ia) {
    let a = c.at
    while c.at < c.p.len && c.p[c.at] != ' ' && c.p[c.at] != '[' && c.p[c.at] != '(' && c.p[c.at] != ')' { mut c.at = c.at + 1 }
    let w = c.p[a..c.at]
    let it: FItem
    mut it.start = -1
    mut it.label = make([u8], 0)
    mut it.path = make([i64], 0)
    mut it.fields = make([u8], 0)
    if imapd_is(w, "UID") {
        mut it.kind = FK_UID
    } else if imapd_is(w, "FLAGS") {
        mut it.kind = FK_FLAGS
    } else if imapd_is(w, "INTERNALDATE") {
        mut it.kind = FK_INTERNALDATE
    } else if imapd_is(w, "RFC822.SIZE") {
        mut it.kind = FK_SIZE
    } else if imapd_is(w, "ENVELOPE") {
        mut it.kind = FK_ENVELOPE
    } else if imapd_is(w, "BODYSTRUCTURE") {
        mut it.kind = FK_BODYSTRUCTURE
    } else if imapd_is(w, "RFC822") {
        mut it.kind = FK_RFC822
    } else if imapd_is(w, "RFC822.HEADER") {
        mut it.kind = FK_RFC822_HEADER
        mut it.text = SEC_HEADER
        mut it.peek = true
    } else if imapd_is(w, "RFC822.TEXT") {
        mut it.kind = FK_RFC822_TEXT
        mut it.text = SEC_TEXT
    } else if (imapd_is(w, "BODY") || imapd_is(w, "BODY.PEEK")) && ia_peek(c) == '[' {
        mut it.kind = FK_SECTION
        mut it.peek = imapd_is(w, "BODY.PEEK")
        mut c.at = c.at + 1
        let la = c.at
        // part numbers
        let nums: *Vec<i64> = Vec::new()
        let go = true
        while go && ia_peek(c) >= '1' && ia_peek(c) <= '9' {
            nums.push(ia_number(c))
            if ia_peek(c) == '.' { mut c.at = c.at + 1 } else { mut go = false }
        }
        mut it.path = make([i64], nums.len())
        for k in 0..nums.len() {
            mut it.path[k] = nums.get(k)
        }
        nums.free()
        let ta = c.at
        while c.at < c.p.len && c.p[c.at] != ']' && c.p[c.at] != ' ' { mut c.at = c.at + 1 }
        let tw = c.p[ta..c.at]
        if tw.len == 0 {
            mut it.text = SEC_ALL
            if it.path.len > 0 && c.p[ta - 1] == '.' { mut c.bad = true }
        } else if imapd_is(tw, "HEADER") {
            mut it.text = SEC_HEADER
        } else if imapd_is(tw, "TEXT") {
            mut it.text = SEC_TEXT
        } else if imapd_is(tw, "MIME") && it.path.len > 0 {
            mut it.text = SEC_MIME
        } else if imapd_is(tw, "HEADER.FIELDS") || imapd_is(tw, "HEADER.FIELDS.NOT") {
            mut it.text = SEC_FIELDS
            if imapd_is(tw, "HEADER.FIELDS.NOT") { mut it.text = SEC_NOT }
            ia_sp(c)
            ia_want(c, '(')
            let fb = make(Buf)
            buf_init(fb, 64)
            let more = !c.bad
            while more {
                let one = make(Buf)
                buf_init(one, 32)
                ia_astring(c, one)
                for x in buf_view(one) {
                    buf_byte(fb, ia_upper(x))
                }
                buf_byte(fb, 0)
                buf_free(one)
                free(one)
                if ia_peek(c) == ' ' { mut c.at = c.at + 1 } else { mut more = false }
                if c.bad { mut more = false }
            }
            ia_want(c, ')')
            mut it.fields = mb_copy(buf_view(fb))
            buf_free(fb)
            free(fb)
        } else {
            mut c.bad = true
        }
        if !c.bad {
            mut it.label = mb_copy(c.p[la..c.at])
            ia_want(c, ']')
        }
        if ia_peek(c) == '<' {
            mut c.at = c.at + 1
            mut it.start = ia_number(c)
            ia_want(c, '.')
            mut it.count = ia_number(c)
            ia_want(c, '>')
            if it.count == 0 { mut c.bad = true }
        }
    } else if imapd_is(w, "BODY") {
        mut it.kind = FK_BODY
    } else {
        mut c.bad = true
    }
    s.fitems.push(it)
}

// The items of FETCH: one, a macro, or a list in parentheses.
fn ia_fetch_items(s: *Imapd, c: *Ia) {
    imapd_fetch_free(s)
    if ia_peek(c) == '(' {
        mut c.at = c.at + 1
        let more = true
        while more {
            ia_fetch_item(s, c)
            if ia_peek(c) == ' ' { mut c.at = c.at + 1 } else { mut more = false }
            if c.bad { mut more = false }
        }
        ia_want(c, ')')
        return
    }
    let a = c.at
    while c.at < c.p.len && ia_atom_char(c.p[c.at], false) { mut c.at = c.at + 1 }
    let w = c.p[a..c.at]
    let kinds: [i64] = make([i64], 0)
    if imapd_is(w, "ALL") {
        mut kinds = [FK_FLAGS, FK_INTERNALDATE, FK_SIZE, FK_ENVELOPE]
    } else if imapd_is(w, "FAST") {
        mut kinds = [FK_FLAGS, FK_INTERNALDATE, FK_SIZE]
    } else if imapd_is(w, "FULL") {
        mut kinds = [FK_FLAGS, FK_INTERNALDATE, FK_SIZE, FK_ENVELOPE, FK_BODY]
    }
    if kinds.len > 0 {
        for k in kinds {
            s.fitems.push(FItem { kind: k, start: -1, label: make([u8], 0), path: make([i64], 0), fields: make([u8], 0) })
        }
    } else {
        mut c.at = a
        ia_fetch_item(s, c)
    }
}

// The answer of FETCH for message i (by its place): false when the
// message could not be read.
fn imapd_fetch_one(s: *Imapd, i: i64) (r: bool) {
    let m = make(Imsg)
    mut m.i = i
    mut r = true
    // a section that is not BODY.PEEK sets \Seen
    let seen = false
    let has_flags = false
    let has_uid = false
    for it in s.fitems.items() {
        if (it.kind == FK_SECTION || it.kind == FK_RFC822 || it.kind == FK_RFC822_TEXT) && !it.peek { mut seen = true }
        if it.kind == FK_FLAGS { mut has_flags = true }
        if it.kind == FK_UID { mut has_uid = true }
    }
    // the message is read first: one that another program took away
    // gives nothing
    let needs = false
    for it in s.fitems.items() {
        if it.kind >= FK_ENVELOPE || (it.kind == FK_SIZE && maildir_vsize(s.md, i) < 0) { mut needs = true }
    }
    if needs {
        imsg_load(s, m)
        if !m.ok {
            imsg_free(m)
            free(m)
            mut r = false
            return
        }
    }
    let changed = false
    if seen && !s.readonly && !maildir_has_flag(s.md, i, 'S') {
        maildir_add_flag(s.md, i, 'S')
        mut changed = true
    }
    o_str(s, "* ")
    o_num(s, i + 1)
    o_str(s, " FETCH (")
    let first = true
    if s.fuid && !has_uid {
        o_str(s, "UID ")
        o_num(s, maildir_uid(s.md, i))
        mut first = false
    }
    for it in s.fitems.items() {
        if !first { o_byte(s, ' ') }
        mut first = false
        let k = it.kind
        if k == FK_UID {
            o_str(s, "UID ")
            o_num(s, maildir_uid(s.md, i))
        } else if k == FK_FLAGS {
            o_str(s, "FLAGS ")
            o_flags(s, i)
        } else if k == FK_INTERNALDATE {
            o_str(s, "INTERNALDATE ")
            o_date(s, maildir_time(s.md, i))
        } else if k == FK_SIZE {
            o_str(s, "RFC822.SIZE ")
            o_num(s, maildir_vsize(s.md, i))
        } else if k == FK_ENVELOPE {
            o_str(s, "ENVELOPE ")
            o_envelope(s, m.data)
        } else if k == FK_BODYSTRUCTURE || k == FK_BODY {
            if k == FK_BODY { o_str(s, "BODY ") } else { o_str(s, "BODYSTRUCTURE ") }
            o_structure(s, imsg_tree(s, m), 0, k == FK_BODYSTRUCTURE, 0)
        } else if k == FK_RFC822 {
            o_str(s, "RFC822 ")
            o_body(s, m.data, -1, 0)
        } else {
            let b = make(Buf)
            buf_init(b, 4096)
            let ok = imapd_section(s, m, it, b)
            if k == FK_RFC822_HEADER {
                o_str(s, "RFC822.HEADER ")
            } else if k == FK_RFC822_TEXT {
                o_str(s, "RFC822.TEXT ")
            } else {
                o_str(s, "BODY[")
                o_add(s, it.label)
                o_byte(s, ']')
                if it.start >= 0 {
                    o_byte(s, '<')
                    o_num(s, it.start)
                    o_byte(s, '>')
                }
                o_byte(s, ' ')
            }
            if ok {
                o_body(s, buf_view(b), it.start, it.count)
            } else {
                o_str(s, "NIL")
            }
            buf_free(b)
            free(b)
        }
    }
    if changed && !has_flags {
        o_str(s, " FLAGS ")
        o_flags(s, i)
    }
    o_str(s, ")\r\n")
    imsg_free(m)
    free(m)
}

// FETCH set items: the items are read; the messages go out in pieces
// (imapd_fetch_more).
fn imapd_fetch(s: *Imapd, c: *Ia, uid: bool) {
    ia_sp(c)
    let set = ia_set(c)
    ia_sp(c)
    if !c.bad { ia_fetch_items(s, c) }
    if c.bad || ia_more(c) {
        imapd_bad(s, "FETCH set items")
    } else if !uid && !imapd_set_ok(s, set) {
        imapd_bad(s, "no such message")
    } else {
        let v = imapd_places(s, set, uid)
        s.fset.free()
        mut s.fset = v
        mut s.fat = 0
        mut s.fuid = uid
        mut s.fgone = false
        mut s.at = IMAPD_AT_FETCH
    }
    free(set)
}

// More of the FETCH that goes out, while io.out is short.
fn imapd_fetch_more(s: *Imapd) {
    while s.at == IMAPD_AT_FETCH && buf_len(&s.io.out) < 262144 {
        if s.fat >= s.fset.len() {
            if s.fgone {
                imapd_tagged(s, "NO some of the messages are gone")
            } else {
                imapd_tagged(s, "OK FETCH completed")
            }
            imapd_fetch_free(s)
            mut s.at = IMAPD_AT_COMMAND
        } else {
            if !imapd_fetch_one(s, s.fset.get(s.fat)) { mut s.fgone = true }
            mut s.fat = s.fat + 1
        }
    }
}

// === STORE, COPY, MOVE, EXPUNGE ===

// The letter of Maildir of a flag of IMAP, 0 for one that is not kept
// (a keyword, \Recent), -1 for no flag.
fn imapd_flag_letter(f: [u8]) (r: i64) {
    mut r = 0
    if imapd_is(f, "\\Seen") { mut r = 'S' }
    if imapd_is(f, "\\Answered") { mut r = 'R' }
    if imapd_is(f, "\\Flagged") { mut r = 'F' }
    if imapd_is(f, "\\Deleted") { mut r = 'T' }
    if imapd_is(f, "\\Draft") { mut r = 'D' }
    if f.len == 0 { mut r = -1 }
}

// A list of flags, in parentheses or not, as letters of Maildir at the end
// of b.
fn ia_flags(c: *Ia, b: *Buf) {
    let paren = ia_peek(c) == '('
    if paren { mut c.at = c.at + 1 }
    let more = ia_peek(c) != ')'
    while more {
        let a = c.at
        if ia_peek(c) == '\\' { mut c.at = c.at + 1 }
        while c.at < c.p.len && ia_atom_char(c.p[c.at], false) { mut c.at = c.at + 1 }
        let l = imapd_flag_letter(c.p[a..c.at])
        if l < 0 { mut c.bad = true }
        if l > 0 { buf_byte(b, l) }
        if ia_peek(c) == ' ' && (paren || c.at < c.p.len) { mut c.at = c.at + 1 } else { mut more = false }
        if c.bad { mut more = false }
    }
    if paren { ia_want(c, ')') }
}

fn imapd_store(s: *Imapd, c: *Ia, uid: bool) {
    ia_sp(c)
    let set = ia_set(c)
    ia_sp(c)
    let a = c.at
    while c.at < c.p.len && c.p[c.at] != ' ' { mut c.at = c.at + 1 }
    let w = c.p[a..c.at]
    let how = 0
    let silent = false
    if w.len > 0 && (w[0] == '+' || w[0] == '-') {
        if w[0] == '+' { mut how = 1 } else { mut how = 2 }
        mut w = w[1..w.len]
    }
    if imapd_is(w, "FLAGS.SILENT") {
        mut silent = true
    } else if !imapd_is(w, "FLAGS") {
        mut c.bad = true
    }
    ia_sp(c)
    let fl = make(Buf)
    buf_init(fl, 8)
    if !c.bad { ia_flags(c, fl) }
    if c.bad || ia_more(c) {
        imapd_bad(s, "STORE set +FLAGS (flags)")
    } else if s.readonly {
        imapd_tagged(s, "NO [READ-ONLY] the mailbox is read-only")
    } else if !uid && !imapd_set_ok(s, set) {
        imapd_bad(s, "no such message")
    } else {
        let v = imapd_places(s, set, uid)
        let failed = false
        for i in v.items() {
            let nf = make(Buf)
            buf_init(nf, 16)
            let old = maildir_flags(s.md, i)
            // the letters that IMAP does not name stay
            for x in old {
                let mine = x == 'S' || x == 'R' || x == 'F' || x == 'T' || x == 'D'
                if !mine { buf_byte(nf, x) }
                if mine && how != 0 {
                    let given = false
                    for y in buf_view(fl) {
                        if y == x { mut given = true }
                    }
                    if how == 1 || !given { buf_byte(nf, x) }
                }
            }
            if how != 2 { buf_add(nf, buf_view(fl)) }
            if maildir_set_flags(s.md, i, buf_view(nf)) < 0 { mut failed = true }
            buf_free(nf)
            free(nf)
            if !silent {
                o_str(s, "* ")
                o_num(s, i + 1)
                o_str(s, " FETCH (FLAGS ")
                o_flags(s, i)
                if uid {
                    o_str(s, " UID ")
                    o_num(s, maildir_uid(s.md, i))
                }
                o_str(s, ")\r\n")
            }
        }
        if failed {
            imapd_tagged(s, "NO some of the messages are gone")
        } else {
            imapd_tagged(s, "OK STORE completed")
        }
        v.free()
    }
    buf_free(fl)
    free(fl)
    free(set)
}

// A list of numbers as a set of UIDs ("1:3,7") at the end of b.
fn imapd_put_set(b: *Buf, v: [i64]) {
    let i = 0
    while i < v.len {
        let j = i
        while j + 1 < v.len && v[j + 1] == v[j] + 1 { mut j = j + 1 }
        if i > 0 { buf_byte(b, ',') }
        buf_num(b, v[i])
        if j > i {
            buf_byte(b, ':')
            buf_num(b, v[j])
        }
        mut i = j + 1
    }
}

// The messages of the places v are taken away, with EXPUNGE from the
// highest number down.
fn imapd_remove(s: *Imapd, v: [i64]) {
    let k = v.len - 1
    while k >= 0 {
        let i = v[k]
        maildir_remove(s.md, i)
        o_str(s, "* ")
        o_num(s, i + 1)
        o_str(s, " EXPUNGE\r\n")
        mut k = k - 1
    }
    imapd_compact(s)
}

// COPY and MOVE.
fn imapd_copy(s: *Imapd, c: *Ia, uid: bool, mv: bool) {
    ia_sp(c)
    let set = ia_set(c)
    ia_sp(c)
    let name = make(Buf)
    buf_init(name, 64)
    let ok = !c.bad && ia_mailbox(c, name)
    if c.bad || ia_more(c) {
        imapd_bad(s, "COPY set mailbox")
    } else if !uid && !imapd_set_ok(s, set) {
        imapd_bad(s, "no such message")
    } else if mv && s.readonly {
        imapd_tagged(s, "NO [READ-ONLY] the mailbox is read-only")
    } else {
        let dest = imapd_path(s, buf_view(name))
        if !ok || !maildir_is(dest) {
            imapd_tagged(s, "NO [TRYCREATE] no such mailbox")
        } else {
            let v = imapd_places(s, set, uid)
            let names: *Vec<string> = Vec::new()
            let failed = false
            for i in v.items() {
                let n = maildir_copy(s.md, i, dest)
                if n == 0 { mut failed = true } else { names.push(n) }
            }
            // the UIDs that the copies got
            let src = make(Buf)
            let dst = make(Buf)
            buf_init(src, 64)
            buf_init(dst, 64)
            let validity = 0
            let dmd = maildir_sync(dest)
            if dmd != 0 && !failed {
                mut validity = dmd.uidvalidity
                let su = make([i64], v.len())
                let du = make([i64], v.len())
                for k in 0..v.len() {
                    mut su[k] = maildir_uid(s.md, v.get(k))
                    let nb = str_bytes(names.get(k))
                    for j in 0..maildir_count(dmd) {
                        if mb_same(maildir_name(dmd, j), nb) { mut du[k] = maildir_uid(dmd, j) }
                    }
                }
                imapd_put_set(src, su)
                // the UIDs of the copies in the order of the sources
                for k in 0..du.len {
                    if k > 0 { buf_byte(dst, ',') }
                    buf_num(dst, du[k])
                }
                free(su)
                free(du)
            }
            if dmd != 0 { maildir_free(dmd) }
            if failed {
                imapd_tagged(s, "NO some of the messages could not be copied")
            } else if mv {
                if v.len() > 0 {
                    o_str(s, "* OK [COPYUID ")
                    o_num(s, validity)
                    o_byte(s, ' ')
                    o_add(s, buf_view(src))
                    o_byte(s, ' ')
                    o_add(s, buf_view(dst))
                    o_str(s, "] moved\r\n")
                }
                imapd_remove(s, v.items())
                imapd_tagged(s, "OK MOVE completed")
            } else if v.len() > 0 {
                o_add(s, buf_view(&s.tag))
                o_str(s, " OK [COPYUID ")
                o_num(s, validity)
                o_byte(s, ' ')
                o_add(s, buf_view(src))
                o_byte(s, ' ')
                o_add(s, buf_view(dst))
                o_str(s, "] COPY completed\r\n")
            } else {
                imapd_tagged(s, "OK COPY completed")
            }
            for n in names.items() {
                str_free(n)
            }
            names.free()
            buf_free(src)
            buf_free(dst)
            free(src)
            free(dst)
            v.free()
        }
        str_free(dest)
    }
    buf_free(name)
    free(name)
    free(set)
}

// EXPUNGE (set: all marked \Deleted; with a set of UIDs, only those).
fn imapd_expunge(s: *Imapd, c: *Ia, uid: bool) {
    let set: [i64] = make([i64], 0)
    if uid {
        ia_sp(c)
        mut set = ia_set(c)
    }
    if c.bad || ia_more(c) {
        imapd_bad(s, "EXPUNGE")
    } else if s.readonly {
        imapd_tagged(s, "NO [READ-ONLY] the mailbox is read-only")
    } else {
        let v: *Vec<i64> = Vec::new()
        let star = 0
        let n = maildir_count(s.md)
        if n > 0 { mut star = maildir_uid(s.md, n - 1) }
        for i in 0..n {
            if maildir_has_flag(s.md, i, 'T') && (!uid || imapd_in_set(set, maildir_uid(s.md, i), star)) { v.push(i) }
        }
        imapd_remove(s, v.items())
        v.free()
        imapd_tagged(s, "OK EXPUNGE completed")
    }
    if uid { free(set) }
}

// === SEARCH ===

// A date of SEARCH ("1-Feb-1994", quoted or not) as days since 1970, or
// -1.
fn ia_date(c: *Ia) (r: i64) {
    let b = make(Buf)
    buf_init(b, 16)
    ia_astring(c, b)
    let v = buf_view(b)
    mut r = -1
    let d = mb_number(v, 0)
    let i = g_mb_next
    if d >= 1 && d <= 31 && i + 5 < v.len && v[i] == '-' && v[i + 4] == '-' {
        let month = imapd_month(v, i + 1)
        let y = mb_number(v, i + 5)
        if month > 0 && y >= 1900 && g_mb_next == v.len { mut r = mb_days(y, month, d) }
    }
    buf_free(b)
    free(b)
}

// The number of the month whose three letters are at p[i] (any case), or
// 0.
fn imapd_month(p: [u8], i: i64) (r: i64) {
    mut r = 0
    if i + 3 > p.len { return }
    let names = str_bytes("JANFEBMARAPRMAYJUNJULAUGSEPOCTNOVDEC")
    for k in 0..12 {
        if ia_upper(p[i]) == names[k * 3] && ia_upper(p[i + 1]) == names[k * 3 + 1] && ia_upper(p[i + 2]) == names[k * 3 + 2] { mut r = k + 1 }
    }
}

// The day of a field Date ("Tue, 1 Jul 2003 10:52:37 +0200"), days since
// 1970 in the date as written, or -1.
fn imapd_sent_day(v: [u8]) (r: i64) {
    mut r = -1
    let i = 0
    // the name of the day and its comma
    while i < v.len && (v[i] < '0' || v[i] > '9') { mut i = i + 1 }
    let d = mb_number(v, i)
    mut i = g_mb_next
    while i < v.len && (v[i] == ' ' || v[i] == '\t' || v[i] == '\r' || v[i] == '\n') { mut i = i + 1 }
    let month = imapd_month(v, i)
    mut i = i + 3
    while i < v.len && (v[i] == ' ' || v[i] == '\t' || v[i] == '\r' || v[i] == '\n') { mut i = i + 1 }
    let y = mb_number(v, i)
    if y >= 0 && y < 50 { mut y = y + 2000 }
    if y >= 50 && y < 1000 { mut y = y + 1900 }
    if d >= 1 && d <= 31 && month > 0 && y >= 1900 { mut r = mb_days(y, month, d) }
}

// One key of SEARCH into the nodes: its place, or -1.
fn ia_search_key(c: *Ia, nodes: *Vec<SNode>) (r: i64) {
    mut r = -1
    if c.bad { return }
    if c.depth > IMAPD_SEARCH_DEPTH || nodes.len() >= IMAPD_SEARCH_NODES {
        mut c.bad = true
        return
    }
    let ch = ia_peek(c)
    let n: SNode
    mut n.text = make([u8], 0)
    mut n.text2 = make([u8], 0)
    mut n.set = make([i64], 0)
    if ch == '(' {
        mut c.at = c.at + 1
        mut c.depth = c.depth + 1
        mut r = ia_search_keys(c, nodes, ')')
        mut c.depth = c.depth - 1
        ia_want(c, ')')
        return
    }
    if (ch >= '0' && ch <= '9') || ch == '*' {
        mut n.kind = SK_SEQ
        free(n.set)
        mut n.set = ia_set(c)
        nodes.push(n)
        mut r = nodes.len() - 1
        return
    }
    let a = c.at
    while c.at < c.p.len && ia_atom_char(c.p[c.at], false) { mut c.at = c.at + 1 }
    let w = c.p[a..c.at]
    let flag = 0
    if imapd_is(w, "ALL") {
        mut n.kind = SK_ALL
    } else if imapd_is(w, "ANSWERED") || imapd_is(w, "DELETED") || imapd_is(w, "DRAFT") || imapd_is(w, "FLAGGED") || imapd_is(w, "SEEN") {
        mut n.kind = SK_FLAG
        mut flag = 1
    } else if imapd_is(w, "UNANSWERED") || imapd_is(w, "UNDELETED") || imapd_is(w, "UNDRAFT") || imapd_is(w, "UNFLAGGED") || imapd_is(w, "UNSEEN") {
        mut n.kind = SK_NOFLAG
        mut flag = 1
        mut w = w[2..w.len]
    } else if imapd_is(w, "NEW") {
        mut n.kind = SK_NEW
    } else if imapd_is(w, "OLD") {
        mut n.kind = SK_OLD
    } else if imapd_is(w, "RECENT") {
        mut n.kind = SK_RECENT
    } else if imapd_is(w, "KEYWORD") || imapd_is(w, "UNKEYWORD") {
        ia_sp(c)
        let k = make(Buf)
        buf_init(k, 16)
        ia_astring(c, k)
        buf_free(k)
        free(k)
        // no keywords are kept: KEYWORD finds nothing, UNKEYWORD all
        if imapd_is(w, "KEYWORD") { mut n.kind = SK_NONE } else { mut n.kind = SK_ALL }
    } else if imapd_is(w, "BCC") || imapd_is(w, "CC") || imapd_is(w, "FROM") || imapd_is(w, "SUBJECT") || imapd_is(w, "TO") {
        mut n.kind = SK_HEADER
        free(n.text)
        mut n.text = mb_copy(w)
        ia_sp(c)
        let t = make(Buf)
        buf_init(t, 32)
        ia_astring(c, t)
        free(n.text2)
        mut n.text2 = mb_copy(buf_view(t))
        buf_free(t)
        free(t)
    } else if imapd_is(w, "HEADER") {
        mut n.kind = SK_HEADER
        ia_sp(c)
        let f = make(Buf)
        buf_init(f, 32)
        ia_astring(c, f)
        free(n.text)
        mut n.text = mb_copy(buf_view(f))
        ia_sp(c)
        buf_clear(f)
        ia_astring(c, f)
        free(n.text2)
        mut n.text2 = mb_copy(buf_view(f))
        buf_free(f)
        free(f)
    } else if imapd_is(w, "BODY") || imapd_is(w, "TEXT") {
        mut n.kind = SK_BODY
        if imapd_is(w, "TEXT") { mut n.kind = SK_TEXT }
        ia_sp(c)
        let t = make(Buf)
        buf_init(t, 32)
        ia_astring(c, t)
        free(n.text2)
        mut n.text2 = mb_copy(buf_view(t))
        buf_free(t)
        free(t)
    } else if imapd_is(w, "BEFORE") || imapd_is(w, "ON") || imapd_is(w, "SINCE") || imapd_is(w, "SENTBEFORE") || imapd_is(w, "SENTON") || imapd_is(w, "SENTSINCE") {
        if imapd_is(w, "BEFORE") { mut n.kind = SK_BEFORE }
        if imapd_is(w, "ON") { mut n.kind = SK_ON }
        if imapd_is(w, "SINCE") { mut n.kind = SK_SINCE }
        if imapd_is(w, "SENTBEFORE") { mut n.kind = SK_SENTBEFORE }
        if imapd_is(w, "SENTON") { mut n.kind = SK_SENTON }
        if imapd_is(w, "SENTSINCE") { mut n.kind = SK_SENTSINCE }
        ia_sp(c)
        mut n.num = ia_date(c)
        if n.num < 0 { mut c.bad = true }
    } else if imapd_is(w, "LARGER") || imapd_is(w, "SMALLER") {
        mut n.kind = SK_LARGER
        if imapd_is(w, "SMALLER") { mut n.kind = SK_SMALLER }
        ia_sp(c)
        mut n.num = ia_number(c)
    } else if imapd_is(w, "UID") {
        mut n.kind = SK_UID
        ia_sp(c)
        free(n.set)
        mut n.set = ia_set(c)
    } else if imapd_is(w, "NOT") {
        mut n.kind = SK_NOT
        ia_sp(c)
        mut c.depth = c.depth + 1
        mut n.a = ia_search_key(c, nodes)
        mut c.depth = c.depth - 1
    } else if imapd_is(w, "OR") {
        mut n.kind = SK_OR
        ia_sp(c)
        mut c.depth = c.depth + 1
        mut n.a = ia_search_key(c, nodes)
        ia_sp(c)
        mut n.b = ia_search_key(c, nodes)
        mut c.depth = c.depth - 1
    } else {
        mut c.bad = true
    }
    if flag == 1 {
        let l = 'S'
        if imapd_is(w, "ANSWERED") { mut l = 'R' }
        if imapd_is(w, "DELETED") { mut l = 'T' }
        if imapd_is(w, "DRAFT") { mut l = 'D' }
        if imapd_is(w, "FLAGGED") { mut l = 'F' }
        mut n.num = l
    }
    nodes.push(n)
    mut r = nodes.len() - 1
}

// Keys up to the end (or the byte stop): their AND.
fn ia_search_keys(c: *Ia, nodes: *Vec<SNode>, stop: i64) (r: i64) {
    mut r = ia_search_key(c, nodes)
    while !c.bad && ia_peek(c) == ' ' {
        mut c.at = c.at + 1
        let k = ia_search_key(c, nodes)
        nodes.push(SNode { kind: SK_AND, a: r, b: k, text: make([u8], 0), text2: make([u8], 0), set: make([i64], 0) })
        mut r = nodes.len() - 1
    }
    if ia_more(c) && ia_peek(c) != stop { mut c.bad = true }
}

// true when the text has the bytes of what in it, in any case of ASCII.
fn imapd_contains(text: [u8], what: [u8]) (r: bool) {
    mut r = what.len == 0
    let i = 0
    while !r && i + what.len <= text.len {
        let k = 0
        while k < what.len && ia_upper(text[i + k]) == ia_upper(what[k]) { mut k = k + 1 }
        if k == what.len { mut r = true }
        mut i = i + 1
    }
}

// true when a field name of the header h has what in its value, as it is
// or with its encoded words decoded.
fn imapd_header_has(h: *MailHead, name: [u8], what: [u8]) (r: bool) {
    mut r = false
    let b = make(Buf)
    buf_init(b, 256)
    for i in 0..h.count {
        if !r && mail_same(h.fields[i].name, name) {
            buf_clear(b)
            mail_unfold(b, h.fields[i].value)
            if imapd_contains(buf_view(b), what) {
                mut r = true
            } else {
                let d = make(Buf)
                buf_init(d, 256)
                mime_words(d, buf_view(b))
                if imapd_contains(buf_view(d), what) { mut r = true }
                buf_free(d)
                free(d)
            }
        }
    }
    buf_free(b)
    free(b)
}

// true when the body of the message has what: as it is, or in the text
// of a part in UTF-8.
fn imapd_body_has(s: *Imapd, m: *Imsg, body: [u8], what: [u8]) (r: bool) {
    mut r = imapd_contains(body, what)
    if r { return }
    let t = imsg_tree(s, m)
    let b = make(Buf)
    buf_init(b, 4096)
    for i in 0..t.count {
        if !r && imapd_type_is(t, i, "text/") {
            buf_clear(b)
            if mime_text(t, i, b) >= 0 && imapd_contains(buf_view(b), what) { mut r = true }
        }
    }
    buf_free(b)
    free(b)
}

// Does message i (m) match the key k of nodes?
fn imapd_eval(s: *Imapd, nodes: *Vec<SNode>, k: i64, m: *Imsg, star: i64, ustar: i64) (r: bool) {
    let n = nodes.get(k)
    let i = m.i
    mut r = false
    if n.kind == SK_ALL {
        mut r = true
    } else if n.kind == SK_AND {
        mut r = imapd_eval(s, nodes, n.a, m, star, ustar) && imapd_eval(s, nodes, n.b, m, star, ustar)
    } else if n.kind == SK_OR {
        mut r = imapd_eval(s, nodes, n.a, m, star, ustar) || imapd_eval(s, nodes, n.b, m, star, ustar)
    } else if n.kind == SK_NOT {
        mut r = !imapd_eval(s, nodes, n.a, m, star, ustar)
    } else if n.kind == SK_FLAG {
        mut r = maildir_has_flag(s.md, i, n.num)
    } else if n.kind == SK_NOFLAG {
        mut r = !maildir_has_flag(s.md, i, n.num)
    } else if n.kind == SK_RECENT {
        mut r = imapd_is_recent(s, maildir_uid(s.md, i))
    } else if n.kind == SK_NEW {
        mut r = imapd_is_recent(s, maildir_uid(s.md, i)) && !maildir_has_flag(s.md, i, 'S')
    } else if n.kind == SK_OLD {
        mut r = !imapd_is_recent(s, maildir_uid(s.md, i))
    } else if n.kind == SK_SEQ {
        mut r = imapd_in_set(n.set, i + 1, star)
    } else if n.kind == SK_UID {
        mut r = imapd_in_set(n.set, maildir_uid(s.md, i), ustar)
    } else if n.kind == SK_LARGER {
        mut r = maildir_vsize(s.md, i) > n.num
    } else if n.kind == SK_SMALLER {
        mut r = maildir_vsize(s.md, i) < n.num
    } else if n.kind == SK_BEFORE || n.kind == SK_ON || n.kind == SK_SINCE {
        let day = maildir_time(s.md, i) / 86400
        if n.kind == SK_BEFORE { mut r = day < n.num }
        if n.kind == SK_ON { mut r = day == n.num }
        if n.kind == SK_SINCE { mut r = day >= n.num }
    } else if n.kind == SK_NONE {
        mut r = false
    } else {
        // the keys that read the message
        imsg_load(s, m)
        if !m.ok { return }
        let h = mail_head(m.data, 10000)
        if n.kind == SK_HEADER {
            mut r = imapd_header_has(h, n.text, n.text2)
        } else if n.kind == SK_BODY {
            mut r = imapd_body_has(s, m, m.data[h.body..m.data.len], n.text2)
        } else if n.kind == SK_TEXT {
            mut r = imapd_contains(m.data[0..h.body], n.text2)
            if !r {
                let d = make(Buf)
                buf_init(d, h.body + 16)
                for f in 0..h.count {
                    buf_clear(d)
                    mail_unfold(d, h.fields[f].value)
                    let e = make(Buf)
                    buf_init(e, 256)
                    mime_words(e, buf_view(d))
                    if imapd_contains(buf_view(e), n.text2) { mut r = true }
                    buf_free(e)
                    free(e)
                }
                buf_free(d)
                free(d)
            }
            if !r { mut r = imapd_body_has(s, m, m.data[h.body..m.data.len], n.text2) }
        } else {
            let day = -1
            let f = mail_find(h, "date", 0)
            if f >= 0 { mut day = imapd_sent_day(h.fields[f].value) }
            if day >= 0 {
                if n.kind == SK_SENTBEFORE { mut r = day < n.num }
                if n.kind == SK_SENTON { mut r = day == n.num }
                if n.kind == SK_SENTSINCE { mut r = day >= n.num }
            }
        }
        mail_head_free(h)
    }
}

fn imapd_nodes_free(nodes: *Vec<SNode>) {
    for n in nodes.items() {
        free(n.text)
        free(n.text2)
        free(n.set)
    }
    nodes.free()
}

fn imapd_search(s: *Imapd, c: *Ia, uid: bool) {
    ia_sp(c)
    let charset_ok = true
    if c.at + 7 <= c.p.len && imapd_is(c.p[c.at..c.at + 7], "CHARSET") {
        mut c.at = c.at + 7
        ia_sp(c)
        let cs = make(Buf)
        buf_init(cs, 16)
        ia_astring(c, cs)
        mut charset_ok = imapd_is(buf_view(cs), "UTF-8") || imapd_is(buf_view(cs), "US-ASCII")
        buf_free(cs)
        free(cs)
        ia_sp(c)
    }
    let nodes: *Vec<SNode> = Vec::new()
    let top = ia_search_keys(c, nodes, -1)
    if c.bad || ia_more(c) || top < 0 {
        imapd_bad(s, "SEARCH keys")
    } else if !charset_ok {
        imapd_tagged(s, "NO [BADCHARSET (UTF-8 US-ASCII)] that charset is not known here")
    } else {
        o_str(s, "* SEARCH")
        let n = maildir_count(s.md)
        let ustar = 0
        if n > 0 { mut ustar = maildir_uid(s.md, n - 1) }
        for i in 0..n {
            let m = make(Imsg)
            mut m.i = i
            if imapd_eval(s, nodes, top, m, n, ustar) {
                o_byte(s, ' ')
                if uid { o_num(s, maildir_uid(s.md, i)) } else { o_num(s, i + 1) }
            }
            imsg_free(m)
            free(m)
        }
        o_str(s, "\r\n")
        imapd_tagged(s, "OK SEARCH completed")
    }
    imapd_nodes_free(nodes)
}

// === The other commands ===

// STATUS mailbox (items).
fn imapd_status(s: *Imapd, c: *Ia) {
    ia_sp(c)
    let name = make(Buf)
    buf_init(name, 64)
    let ok = ia_mailbox(c, name)
    ia_sp(c)
    ia_want(c, '(')
    let items: *Vec<i64> = Vec::new()
    let more = !c.bad
    while more {
        let w = ia_atom(c)
        let k = 0
        if imapd_is(w, "MESSAGES") { mut k = 1 }
        if imapd_is(w, "RECENT") { mut k = 2 }
        if imapd_is(w, "UIDNEXT") { mut k = 3 }
        if imapd_is(w, "UIDVALIDITY") { mut k = 4 }
        if imapd_is(w, "UNSEEN") { mut k = 5 }
        if k == 0 { mut c.bad = true }
        items.push(k)
        if ia_peek(c) == ' ' { mut c.at = c.at + 1 } else { mut more = false }
        if c.bad { mut more = false }
    }
    ia_want(c, ')')
    if c.bad || ia_more(c) {
        imapd_bad(s, "STATUS mailbox (items)")
    } else {
        let path = imapd_path(s, buf_view(name))
        let md: *Maildir = 0
        if ok && maildir_is(path) { mut md = maildir_sync(path) }
        if md == 0 {
            imapd_tagged(s, "NO [NONEXISTENT] no such mailbox")
        } else {
            o_str(s, "* STATUS ")
            o_mailbox(s, buf_view(name))
            o_str(s, " (")
            let first = true
            for k in items.items() {
                if !first { o_byte(s, ' ') }
                mut first = false
                let v = 0
                if k == 1 {
                    o_str(s, "MESSAGES ")
                    mut v = maildir_count(md)
                } else if k == 2 {
                    o_str(s, "RECENT ")
                    for i in 0..maildir_count(md) {
                        if maildir_is_new(md, i) { mut v = v + 1 }
                    }
                } else if k == 3 {
                    o_str(s, "UIDNEXT ")
                    mut v = md.uidnext
                } else if k == 4 {
                    o_str(s, "UIDVALIDITY ")
                    mut v = md.uidvalidity
                } else {
                    o_str(s, "UNSEEN ")
                    for i in 0..maildir_count(md) {
                        if !maildir_has_flag(md, i, 'S') { mut v = v + 1 }
                    }
                }
                o_num(s, v)
            }
            o_str(s, ")\r\n")
            imapd_tagged(s, "OK STATUS completed")
            maildir_free(md)
        }
        str_free(path)
    }
    items.free()
    buf_free(name)
    free(name)
}

// The time of a date-time of APPEND ("17-Jul-1996 02:44:25 -0700"), in
// seconds since 1970, or -1.
fn imapd_date_time(v: [u8]) (r: i64) {
    mut r = -1
    let i = 0
    while i < v.len && v[i] == ' ' { mut i = i + 1 }
    let d = mb_number(v, i)
    mut i = g_mb_next
    if i >= v.len || v[i] != '-' { return }
    let month = imapd_month(v, i + 1)
    let y = mb_number(v, i + 5)
    mut i = g_mb_next + 1
    let hh = mb_number(v, i)
    let mi = mb_number(v, i + 3)
    let ss = mb_number(v, i + 6)
    mut i = i + 9
    if d < 1 || d > 31 || month == 0 || y < 1900 || hh < 0 || hh > 23 || mi < 0 || mi > 59 || ss < 0 || ss > 60 || i + 5 > v.len { return }
    let zone = mb_number(v, i + 1)
    if zone < 0 { return }
    let off = (zone / 100) * 3600 + (zone % 100) * 60
    if v[i] == '-' { mut off = 0 - off }
    mut r = mb_days(y, month, d) * 86400 + hh * 3600 + mi * 60 + ss - off
}

// APPEND mailbox [(flags)] [date-time] literal.
fn imapd_append(s: *Imapd, c: *Ia) {
    ia_sp(c)
    let name = make(Buf)
    buf_init(name, 64)
    let ok = ia_mailbox(c, name)
    ia_sp(c)
    let fl = make(Buf)
    buf_init(fl, 8)
    if ia_peek(c) == '(' {
        ia_flags(c, fl)
        ia_sp(c)
    }
    let t = 0
    if ia_peek(c) == '"' {
        let d = make(Buf)
        buf_init(d, 32)
        ia_quoted(c, d)
        mut t = imapd_date_time(buf_view(d))
        if t < 0 { mut c.bad = true }
        buf_free(d)
        free(d)
        ia_sp(c)
    }
    let msg = make(Buf)
    buf_init(msg, 4096)
    if ia_peek(c) == '{' { ia_literal(c, msg) } else { mut c.bad = true }
    if c.bad || ia_more(c) {
        imapd_bad(s, "APPEND mailbox (flags) date literal")
    } else {
        let path = imapd_path(s, buf_view(name))
        if !ok || !maildir_is(path) {
            imapd_tagged(s, "NO [TRYCREATE] no such mailbox")
        } else {
            let f = str_from(buf_view(fl))
            let unique = maildir_deliver_at(path, buf_view(msg), f, t)
            str_free(f)
            if unique == 0 {
                imapd_tagged(s, "NO [SERVERBUG] the message cannot be written")
            } else {
                let md = maildir_sync(path)
                let uid = 0
                if md != 0 {
                    for i in 0..maildir_count(md) {
                        if mb_same(maildir_name(md, i), str_bytes(unique)) { mut uid = maildir_uid(md, i) }
                    }
                }
                // the selected mailbox: EXISTS at once
                if s.sel && str_eq(path, s.box) { imapd_refresh(s) }
                if md != 0 && uid > 0 {
                    o_add(s, buf_view(&s.tag))
                    o_str(s, " OK [APPENDUID ")
                    o_num(s, md.uidvalidity)
                    o_byte(s, ' ')
                    o_num(s, uid)
                    o_str(s, "] APPEND completed\r\n")
                } else {
                    imapd_tagged(s, "OK APPEND completed")
                }
                if md != 0 { maildir_free(md) }
                str_free(unique)
            }
        }
        str_free(path)
    }
    buf_free(msg)
    free(msg)
    buf_free(fl)
    free(fl)
    buf_free(name)
    free(name)
}

// CREATE, DELETE, RENAME, SUBSCRIBE, UNSUBSCRIBE.
fn imapd_mailbox_cmd(s: *Imapd, c: *Ia, w: [u8]) {
    ia_sp(c)
    let name = make(Buf)
    buf_init(name, 64)
    let raw_at = c.at
    let ok = ia_mailbox(c, name)
    let to = make(Buf)
    buf_init(to, 64)
    let ok2 = true
    if imapd_is(w, "RENAME") {
        ia_sp(c)
        mut ok2 = ia_mailbox(c, to)
    }
    // CREATE of "a.b." makes a.b
    if !ok && imapd_is(w, "CREATE") && !c.bad {
        let v = buf_view(name)
        if v.len > 1 && v[v.len - 1] == '.' {
            buf_cut(name, v.len - 1)
            mut ok = imapd_name_ok(buf_view(name))
        }
    }
    let n = buf_view(name)
    if c.bad || ia_more(c) {
        imapd_bad(s, "mailbox")
    } else if (!ok && !imapd_is(w, "UNSUBSCRIBE")) || !ok2 {
        imapd_tagged(s, "NO [CANNOT] that cannot be the name of a mailbox here")
    } else if imapd_is(w, "CREATE") {
        let p = imapd_path(s, n)
        if imapd_inbox(n) || maildir_is(p) {
            imapd_tagged(s, "NO [ALREADYEXISTS] the mailbox is there")
        } else if maildir_make_folder(s.root, str_from(n)) < 0 {
            imapd_tagged(s, "NO [SERVERBUG] the mailbox cannot be made")
        } else {
            imapd_tagged(s, "OK CREATE completed")
        }
        str_free(p)
    } else if imapd_is(w, "DELETE") {
        let p = imapd_path(s, n)
        if imapd_inbox(n) {
            imapd_tagged(s, "NO [CANNOT] INBOX cannot be deleted")
        } else if !maildir_is(p) {
            imapd_tagged(s, "NO [NONEXISTENT] no such mailbox")
        } else {
            if s.sel && str_eq(p, s.box) { imapd_unselect(s) }
            let nm = str_from(n)
            if maildir_remove_folder(s.root, nm) < 0 {
                imapd_tagged(s, "NO [SERVERBUG] the mailbox cannot be deleted")
            } else {
                imapd_sub_change(s, n, false)
                imapd_tagged(s, "OK DELETE completed")
            }
            str_free(nm)
        }
        str_free(p)
    } else if imapd_is(w, "RENAME") {
        let a = imapd_path(s, n)
        let b = imapd_path(s, buf_view(to))
        if !maildir_is(a) {
            imapd_tagged(s, "NO [NONEXISTENT] no such mailbox")
        } else if imapd_inbox(buf_view(to)) || maildir_is(b) {
            imapd_tagged(s, "NO [ALREADYEXISTS] the new name is taken")
        } else if imapd_inbox(n) {
            // RENAME INBOX: its messages move to a new folder
            let tn = str_from(buf_view(to))
            let e = maildir_make_folder(s.root, tn)
            let md = maildir_scan(a)
            if md != 0 && e >= 0 {
                for i in 0..maildir_count(md) {
                    let f = maildir_file(md, i)
                    let fb = str_bytes(f)
                    let rest = fb[str_len(a)..fb.len]
                    let dest = str_cat(b, str_from(rest))
                    os_rename(f, dest)
                    str_free(dest)
                    str_free(f)
                }
                maildir_free(md)
            }
            str_free(tn)
            if s.sel && str_eq(a, s.box) { imapd_refresh(s) }
            imapd_tagged(s, "OK RENAME completed")
        } else {
            if s.sel && str_eq(a, s.box) { imapd_unselect(s) }
            let an = str_from(n)
            let bn = str_from(buf_view(to))
            if maildir_rename_folder(s.root, an, bn) < 0 {
                imapd_tagged(s, "NO [SERVERBUG] the mailbox cannot be renamed")
            } else {
                imapd_tagged(s, "OK RENAME completed")
            }
            str_free(an)
            str_free(bn)
        }
        str_free(a)
        str_free(b)
    } else {
        let add = imapd_is(w, "SUBSCRIBE")
        if imapd_sub_change(s, n, add) < 0 {
            imapd_tagged(s, "NO [SERVERBUG] the subscriptions cannot be written")
        } else if add {
            imapd_tagged(s, "OK SUBSCRIBE completed")
        } else {
            imapd_tagged(s, "OK UNSUBSCRIBE completed")
        }
    }
    buf_free(name)
    free(name)
    buf_free(to)
    free(to)
}

// The words of CAPABILITY now.
fn o_caps(s: *Imapd) {
    o_str(s, "IMAP4rev1 LITERAL+ SASL-IR ID ENABLE IDLE NAMESPACE UNSELECT UIDPLUS MOVE CHILDREN SPECIAL-USE")
    if !s.authed {
        if s.cfg != 0 && !s.secure { o_str(s, " STARTTLS") }
        if s.need_tls && !s.secure {
            o_str(s, " LOGINDISABLED")
        } else {
            o_str(s, " AUTH=PLAIN")
            if s.tokens { o_str(s, " AUTH=OAUTHBEARER AUTH=XOAUTH2") }
        }
    }
}

// A login with the name and the password in s.user and s.pass: the
// program decides (IMAPD_LOGIN).
fn imapd_login(s: *Imapd) {
    mut s.at = IMAPD_AT_LOGIN
    mut g_imapd_event = IMAPD_LOGIN
}

let g_imapd_event: i64 = 0

// AUTHENTICATE PLAIN with the base64 text b.
// The answer of AUTHENTICATE OAUTHBEARER or XOAUTH2 (s.mech), base64:
// the name and the token for the program (IMAPD_LOGIN).
fn imapd_auth_token(s: *Imapd, b: [u8]) {
    let d = make(Buf)
    buf_init(d, b.len + 16)
    let n = b64_get(d, b)
    buf_clear(&s.user)
    sasl_wipe(&s.pass, 0)
    if n < 0 || !sasl_bearer_read(buf_view(d), s.mech, &s.user, &s.pass) {
        imapd_tagged(s, "BAD this is no login by a token")
        mut s.bad = s.bad + 1
        mut s.mech = 0
        sasl_wipe(&s.pass, 0)
    } else {
        imapd_login(s)
    }
    sasl_wipe(d, 0)
    buf_free(d)
    free(d)
}

fn imapd_auth_plain(s: *Imapd, b: [u8]) {
    let d = make(Buf)
    buf_init(d, 256)
    let n = b64_get(d, b)
    let p = buf_view(d)
    let z1 = 0
    while z1 < p.len && p[z1] != 0 { mut z1 = z1 + 1 }
    let z2 = z1 + 1
    while z2 < p.len && p[z2] != 0 { mut z2 = z2 + 1 }
    if n < 0 || z1 >= p.len || z2 > p.len {
        imapd_tagged(s, "BAD this is not a login of AUTHENTICATE PLAIN")
        mut s.bad = s.bad + 1
    } else {
        buf_clear(&s.user)
        buf_add(&s.user, p[z1 + 1..z2])
        buf_clear(&s.pass)
        if z2 < p.len { buf_add(&s.pass, p[z2 + 1..p.len]) }
        imapd_login(s)
    }
    buf_free(d)
    free(d)
}

// One command (s.cmd).
fn imapd_command(s: *Imapd) {
    let cv = buf_view(&s.cmd)
    let c = make(Ia)
    // the end of its last line is no part of it (and only that: a literal
    // may end in CR LF)
    let e = cv.len
    if e > 0 && cv[e - 1] == '\n' { mut e = e - 1 }
    if e > 0 && cv[e - 1] == '\r' { mut e = e - 1 }
    mut c.p = cv[0..e]
    // the tag
    let a = 0
    while c.at < c.p.len && ia_atom_char(c.p[c.at], true) && c.p[c.at] != '+' { mut c.at = c.at + 1 }
    buf_clear(&s.tag)
    if c.at == 0 || c.at >= c.p.len || c.p[c.at] != ' ' {
        buf_str(&s.tag, "*")
        imapd_bad(s, "a command is a tag, a space and a word")
        free(c)
        return
    }
    buf_add(&s.tag, c.p[0..c.at])
    mut c.at = c.at + 1
    let w = ia_atom(c)
    let uid = false
    if imapd_is(w, "UID") {
        mut uid = true
        ia_sp(c)
        mut w = ia_atom(c)
    }
    let ok_before = s.bad
    mut s.bad = 0
    if c.bad {
        imapd_bad(s, "no such command")
    } else if uid && !(imapd_is(w, "FETCH") || imapd_is(w, "STORE") || imapd_is(w, "SEARCH") || imapd_is(w, "COPY") || imapd_is(w, "MOVE") || imapd_is(w, "EXPUNGE")) {
        imapd_bad(s, "no such UID command")
    } else if imapd_is(w, "CAPABILITY") {
        o_str(s, "* CAPABILITY ")
        o_caps(s)
        o_str(s, "\r\n")
        imapd_tagged(s, "OK CAPABILITY completed")
    } else if imapd_is(w, "NOOP") || imapd_is(w, "CHECK") {
        if imapd_is(w, "CHECK") && !s.sel {
            imapd_bad(s, "no mailbox is selected")
        } else {
            imapd_refresh(s)
            imapd_tagged(s, "OK done")
        }
    } else if imapd_is(w, "LOGOUT") {
        o_str(s, "* BYE logging out\r\n")
        imapd_tagged(s, "OK LOGOUT completed")
        mut s.at = IMAPD_AT_BYE
    } else if imapd_is(w, "ID") {
        o_str(s, "* ID (\"name\" \"alang imapd\")\r\n")
        imapd_tagged(s, "OK ID completed")
    } else if imapd_is(w, "ENABLE") {
        o_str(s, "* ENABLED\r\n")
        imapd_tagged(s, "OK nothing to enable")
    } else if imapd_is(w, "STARTTLS") {
        if s.cfg == 0 || s.secure || s.authed {
            imapd_bad(s, "no STARTTLS now")
        } else {
            imapd_tagged(s, "OK begin TLS now")
            mut s.at = IMAPD_AT_TLS
        }
    } else if imapd_is(w, "LOGIN") || imapd_is(w, "AUTHENTICATE") {
        if s.authed {
            imapd_bad(s, "logged in already")
        } else if s.need_tls && !s.secure {
            imapd_tagged(s, "NO [PRIVACYREQUIRED] a password only over TLS")
        } else if imapd_is(w, "LOGIN") {
            ia_sp(c)
            mut s.mech = 0
            buf_clear(&s.user)
            buf_clear(&s.pass)
            ia_astring(c, &s.user)
            ia_sp(c)
            ia_astring(c, &s.pass)
            if c.bad || ia_more(c) {
                imapd_bad(s, "LOGIN name password")
            } else {
                imapd_login(s)
            }
        } else {
            ia_sp(c)
            let mech = ia_atom(c)
            mut s.mech = 0
            if s.tokens { mut s.mech = sasl_mech(mech) }
            if !imapd_is(mech, "PLAIN") && s.mech == 0 {
                if s.tokens {
                    imapd_tagged(s, "NO [CANNOT] AUTHENTICATE PLAIN, OAUTHBEARER and XOAUTH2 are the ones here")
                } else {
                    imapd_tagged(s, "NO [CANNOT] AUTHENTICATE PLAIN is the one here")
                }
            } else if ia_peek(c) == ' ' {
                mut c.at = c.at + 1
                let ir = c.p[c.at..c.p.len]
                if ir.len == 1 && ir[0] == '=' { mut ir = ir[0..0] }
                if s.mech != 0 { imapd_auth_token(s, ir) } else { imapd_auth_plain(s, ir) }
            } else {
                o_str(s, "+ \r\n")
                mut s.at = IMAPD_AT_AUTH
            }
        }
    } else if !s.authed {
        imapd_bad(s, "log in first")
    } else if imapd_is(w, "SELECT") || imapd_is(w, "EXAMINE") {
        imapd_select(s, c, imapd_is(w, "EXAMINE"))
    } else if imapd_is(w, "CREATE") || imapd_is(w, "DELETE") || imapd_is(w, "RENAME") || imapd_is(w, "SUBSCRIBE") || imapd_is(w, "UNSUBSCRIBE") {
        imapd_mailbox_cmd(s, c, w)
    } else if imapd_is(w, "LIST") || imapd_is(w, "LSUB") {
        imapd_list(s, c, imapd_is(w, "LSUB"))
    } else if imapd_is(w, "NAMESPACE") {
        o_str(s, "* NAMESPACE ((\"\" \".\")) NIL NIL\r\n")
        imapd_tagged(s, "OK NAMESPACE completed")
    } else if imapd_is(w, "STATUS") {
        imapd_status(s, c)
    } else if imapd_is(w, "APPEND") {
        imapd_append(s, c)
    } else if imapd_is(w, "IDLE") {
        if ia_more(c) {
            imapd_bad(s, "IDLE")
        } else {
            imapd_refresh(s)
            o_str(s, "+ idling\r\n")
            mut s.at = IMAPD_AT_IDLE
            mut s.check_at = imapd_ms() + IMAPD_IDLE_CHECK
        }
    } else if !s.sel {
        imapd_bad(s, "no mailbox is selected")
    } else {
        // the commands of a selected mailbox; news of others first, but
        // not before FETCH, STORE, SEARCH and COPY by numbers
        let numbers = !uid && (imapd_is(w, "FETCH") || imapd_is(w, "STORE") || imapd_is(w, "SEARCH") || imapd_is(w, "COPY") || imapd_is(w, "MOVE"))
        if !numbers && !imapd_is(w, "CLOSE") && !imapd_is(w, "UNSELECT") { imapd_refresh(s) }
        if s.at == IMAPD_AT_BYE {
            imapd_tagged(s, "NO the mailbox is gone")
        } else if imapd_is(w, "CLOSE") || imapd_is(w, "UNSELECT") {
            if ia_more(c) {
                imapd_bad(s, "CLOSE")
            } else {
                if imapd_is(w, "CLOSE") && !s.readonly {
                    // what is marked \Deleted goes, without EXPUNGE
                    for i in 0..maildir_count(s.md) {
                        if maildir_has_flag(s.md, i, 'T') { maildir_remove(s.md, i) }
                    }
                }
                imapd_unselect(s)
                imapd_tagged(s, "OK done")
            }
        } else if imapd_is(w, "EXPUNGE") {
            imapd_expunge(s, c, uid)
        } else if imapd_is(w, "FETCH") {
            imapd_fetch(s, c, uid)
        } else if imapd_is(w, "STORE") {
            imapd_store(s, c, uid)
        } else if imapd_is(w, "SEARCH") {
            imapd_search(s, c, uid)
        } else if imapd_is(w, "COPY") || imapd_is(w, "MOVE") {
            imapd_copy(s, c, uid, imapd_is(w, "MOVE"))
        } else {
            imapd_bad(s, "no such command")
        }
    }
    if s.bad == 0 { mut s.bad = 0 } else { mut s.bad = s.bad + ok_before }
    free(c)
}

// === The steps ===

// Go on as far as it can without waiting.  IMAPD_LOGIN: a login waits for
// imapd_allow or imapd_deny (once, when it comes); IMAPD_CLOSED: the
// connection has ended (imapd_close); IMAPD_MORE: wait for the socket, at
// most imapd_due(s) milliseconds.
fn imapd_step(s: *Imapd) (r: i64) {
    mut r = IMAPD_MORE
    mut g_imapd_event = IMAPD_MORE
    if s.at == IMAPD_AT_CLOSED {
        mut r = IMAPD_CLOSED
        return
    }
    if s.at == IMAPD_AT_TLS {
        // "OK begin TLS" goes out in plain text first
        if s.io.t == 0 {
            imap_io_flush(&s.io)
            if buf_len(&s.io.out) == 0 {
                mut s.io.t = tls_new(s.cfg)
                // what came in plain text behind STARTTLS is not trusted
                buf_clear(&s.io.inb)
            }
        }
        if s.io.t != 0 {
            let k = tls_recv(s.io.t, s.io.fd, &s.io.inb)
            if tls_ready(s.io.t) == 1 {
                mut s.secure = true
                mut s.at = IMAPD_AT_COMMAND
                if s.implicit { mut s.at = IMAPD_AT_GREETING }
            } else if k == 0 || k == -2 {
                mut s.at = IMAPD_AT_CLOSED
                mut r = IMAPD_CLOSED
                return
            }
        }
    }
    if s.at == IMAPD_AT_GREETING {
        o_str(s, "* OK [CAPABILITY ")
        o_caps(s)
        o_str(s, "] ")
        o_str(s, s.name)
        o_str(s, " IMAP4rev1 ready\r\n")
        mut s.at = IMAPD_AT_COMMAND
    }
    if s.at == IMAPD_AT_TLS || s.at == IMAPD_AT_LOGIN {
        imap_io_flush(&s.io)
        return
    }
    let k = 0
    if s.at != IMAPD_AT_BYE { mut k = imap_io_read(&s.io) }
    let go = true
    while go {
        mut go = false
        if s.at == IMAPD_AT_COMMAND {
            let e = imapd_command_end(s)
            if e >= 0 {
                buf_clear(&s.cmd)
                buf_add(&s.cmd, buf_view(&s.io.inb)[0..e + 1])
                buf_drop(&s.io.inb, e + 1)
                mut s.last = imapd_ms()
                imapd_command(s)
                if g_imapd_event == IMAPD_LOGIN { mut r = IMAPD_LOGIN }
                mut go = s.at == IMAPD_AT_COMMAND || s.at == IMAPD_AT_FETCH || s.at == IMAPD_AT_AUTH || s.at == IMAPD_AT_IDLE
            } else if e == -4 {
                // a literal too large, that the client waits to send
                let p = buf_view(&s.io.inb)
                let t = 0
                while t < p.len && p[t] != ' ' { mut t = t + 1 }
                buf_clear(&s.tag)
                buf_add(&s.tag, p[0..t])
                imapd_tagged(s, "NO [TOOBIG] the literal is larger than this server takes")
                buf_drop(&s.io.inb, g_imapd_drop)
                mut go = true
            } else if e == -2 || e == -3 {
                o_str(s, "* BYE the command is too long\r\n")
                mut s.at = IMAPD_AT_BYE
            }
        } else if s.at == IMAPD_AT_AUTH || s.at == IMAPD_AT_IDLE || s.at == IMAPD_AT_TOKEN_END {
            let p = buf_view(&s.io.inb)
            let nl = mb_line_end(p, 0)
            if nl < p.len {
                let e = nl
                if e > 0 && p[e - 1] == '\r' { mut e = e - 1 }
                let line = p[0..e]
                if s.at == IMAPD_AT_AUTH {
                    mut s.at = IMAPD_AT_COMMAND
                    if line.len == 1 && line[0] == '*' {
                        imapd_bad(s, "AUTHENTICATE cancelled")
                    } else if s.mech != 0 {
                        imapd_auth_token(s, line)
                        if g_imapd_event == IMAPD_LOGIN { mut r = IMAPD_LOGIN }
                    } else {
                        imapd_auth_plain(s, line)
                        if g_imapd_event == IMAPD_LOGIN { mut r = IMAPD_LOGIN }
                    }
                } else if s.at == IMAPD_AT_TOKEN_END {
                    // ^A, an empty line, or *: the end of the exchange
                    mut s.at = IMAPD_AT_COMMAND
                    mut s.mech = 0
                    imapd_tagged(s, "NO [AUTHENTICATIONFAILED] the token is not taken")
                } else {
                    mut s.at = IMAPD_AT_COMMAND
                    if imapd_is(line, "DONE") {
                        imapd_tagged(s, "OK IDLE terminated")
                    } else {
                        imapd_bad(s, "IDLE ends with DONE")
                    }
                }
                buf_drop(&s.io.inb, nl + 1)
                mut s.last = imapd_ms()
                mut go = s.at == IMAPD_AT_COMMAND
            } else if p.len > IMAPD_LINE_MAX {
                o_str(s, "* BYE the line is too long\r\n")
                mut s.at = IMAPD_AT_BYE
            }
        } else if s.at == IMAPD_AT_FETCH {
            imapd_fetch_more(s)
            mut go = s.at == IMAPD_AT_COMMAND
        }
        if s.at == IMAPD_AT_LOGIN || s.at == IMAPD_AT_TLS { mut go = false }
    }
    let now = imapd_ms()
    if s.at == IMAPD_AT_IDLE && now >= s.check_at {
        imapd_refresh(s)
        mut s.check_at = now + IMAPD_IDLE_CHECK
    }
    if s.bad > 20 && s.at != IMAPD_AT_BYE {
        o_str(s, "* BYE too many commands that this server does not take\r\n")
        mut s.at = IMAPD_AT_BYE
    }
    if now - s.last > IMAPD_AUTOLOGOUT && s.at != IMAPD_AT_BYE {
        o_str(s, "* BYE nothing came for 30 minutes\r\n")
        mut s.at = IMAPD_AT_BYE
    }
    let e = imap_io_flush(&s.io)
    if s.at == IMAPD_AT_BYE && !imap_io_unsent(&s.io) { mut s.at = IMAPD_AT_CLOSED }
    if (k < 0 || e < 0) && s.at != IMAPD_AT_LOGIN { mut s.at = IMAPD_AT_CLOSED }
    if s.at == IMAPD_AT_CLOSED { mut r = IMAPD_CLOSED }
}
