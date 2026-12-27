// lib/ldap.al: LDAP, version 3 (RFC 4511): a client that asks a directory,
// the server side that answers one, search filters as text (RFC 4515)
// and in BER, entries and LDIF (RFC 2849), and a directory in memory that
// answers by itself.
//
// The client, over TLS from the first byte (ldaps, port 636), with
// StartTLS (389) or plain, with coroutines or without, never blocking:
//
//   let cfg: *TlsConfig = tls_config()
//   let n: i64 = tls_config_system_roots(cfg)
//   let c: *Ldap = ldap_new(cfg, "ldap.example.org", 389, LDAP_STARTTLS)
//   let b: *LdapOp = ldap_bind(c, "uid=ann,ou=people,dc=example,dc=org", "secret")
//   let s: *LdapOp = ldap_search(c, "dc=example,dc=org", LDAP_SUB, "(mail=ann@example.org)", "cn mail")
//   ... without coroutines:
//   while !ldap_done(s) && ldap_wait(c, 10000) { }
//   ... or in a coroutine:
//   while !ldap_done(s) && !ldap_closed(c) {
//       if ldap_events(c) == 4 { io_wait_write(ldap_fd(c)) } else { io_wait_read(ldap_fd(c)) }
//       let e: i64 = ldap_step(c)
//   }
//   ldap_status(b)                         // LDAP_SUCCESS, LDAP_INVALID_CREDENTIALS, ...
//   for i in 0..ldap_count(s) {
//       let e: *LdapEntry = ldap_entry(s, i)    // e.dn, ldap_entry_first(e, "mail")
//   }
//   ldap_unbind(c)
//   ldap_free(c)
//
// Every call that asks the server gives an *LdapOp; they go out one after
// the other.  ldap_status(op) is the result code of the server (0 is
// LDAP_SUCCESS; LDAP_COMPARE_TRUE and LDAP_COMPARE_FALSE for a compare),
// or below 0: -1 the connection ended, -2 an argument that cannot be sent
// (a filter that is not right), -3 the server cannot be reached, -4 no
// TLS (StartTLS refused, or a password without TLS); ldap_text(op) is the
// server's message, g_ldap_err why a failure happened.  The calls:
// ldap_bind (simple; an empty name and password bind anonymously),
// ldap_search (the attributes named with blanks or commas between them,
// "" for all; LDAP_BASE, LDAP_ONE or LDAP_SUB), ldap_compare, ldap_add
// (an LdapEntry), ldap_modify (an LdapMods: LDAP_MOD_ADD, LDAP_MOD_DELETE,
// LDAP_MOD_REPLACE), ldap_delete, ldap_rename (a new RDN, and a new
// parent or 0), ldap_whoami and ldap_extended.  With a TlsConfig the
// server's certificate is checked against its roots and the name host; a
// password goes out only over TLS, unless the mode is LDAP_PLAIN.
//
// The server side takes one connection, as smtpd of lib/smtp.al:
//
//   let s: *Ldapd = ldapd_open(fd, cfg)   // cfg: a certificate for StartTLS, or 0
//   ... after each wait for ldapd_fd(s) (ldapd_events(s) says for what):
//   let k: i64 = ldapd_step(s)
//   if k == LDAPD_REQUEST {
//       ldap_dir_answer(dir, s)          // a directory in memory, or by hand:
//       // ldapd_op(s), ldapd_dn(s), ldapd_password(s), ldapd_filter(s) ...
//       // ldapd_send(s, entry) for each entry found, then ldapd_done(s, code, text)
//   }
//   if k == LDAPD_CLOSED { ldapd_close(s) }
//
// The library itself answers anonymous binds, StartTLS, "Who am I?"
// (RFC 4532), Unbind and Abandon; a simple bind with a password before
// TLS gets confidentialityRequired when ldapd_need_tls says so (the
// default with a certificate).  ldapd_send leaves out what the search did
// not ask for (attribute names, "*", "1.1", typesOnly) and userPassword.
//
// A directory in memory (LdapDir): entries from LDIF (ldap_dir_ldif,
// ldap_dir_load), changed by add, modify, delete and rename when the
// connection is bound as its administrator (ldap_dir_admin), written back
// with ldap_dir_save.  It checks passwords in userPassword: as they are,
// or {SHA256}, {SSHA256}, {SHA512}, {SSHA512} and {ARGON2} (Argon2id in
// the text of the reference implementation); ldap_password_hash makes
// {SSHA256} ones.  Its matching is that of the usual attributes of mail
// and people: values compared in any case of ASCII with their blanks at
// the ends left out and runs of blanks as one, numbers by their value
// for >= and <=, userPassword byte for byte.  The root DSE (base "",
// scope base) names the suffixes.  ldap_dir_search finds entries without
// a connection, for a program that keeps its users in LDIF.
//
// Filters: ldap_filter(b, text) writes the BER of a filter of RFC 4515
// ("(&(objectClass=person)(|(uid=ann)(mail=a*@example.org)))", the outer
// parentheses may be left out; \XX in values); ldap_filter_text writes the
// text of one; ldap_match tests an entry.  LDIF: ldap_ldif_parse reads the
// entries of a text (folded lines, values in base64 after "::",
// comments), ldap_ldif_put writes one.
//
// Lengths are checked: a message is at most ldap_max (16 MiB by default)
// bytes, BER is read only inside the bytes of its message.  Not here:
// SASL binds, referrals that are followed, paged results, controls
// (a critical one is refused by the server side).
//
// Import it as import "lib/ldap.al" (it imports lib/tls.al, lib/dns.al,
// lib/base64.al, lib/sha256.al, lib/sha512.al, lib/argon2.al, lib/vec.al
// and lib/os.al).

import "lib/buf.al"
import "lib/net.al"
import "lib/dns.al"
import "lib/tls.al"
import "lib/str.al"
import "lib/os.al"
import "lib/time.al"
import "lib/vec.al"
import "lib/base64.al"
import "lib/sha256.al"
import "lib/sha512.al"
import "lib/argon2.al"

// How the connection of the client is protected.
const LDAP_PLAIN = 0
const LDAP_STARTTLS = 1
const LDAP_TLS = 2

// The scopes of a search.
const LDAP_BASE = 0
const LDAP_ONE = 1
const LDAP_SUB = 2

// The changes of a modify.
const LDAP_MOD_ADD = 0
const LDAP_MOD_DELETE = 1
const LDAP_MOD_REPLACE = 2

// The operations: the tags of their requests (APPLICATION n).
const LDAP_OP_BIND = 0
const LDAP_OP_UNBIND = 2
const LDAP_OP_SEARCH = 3
const LDAP_OP_MODIFY = 6
const LDAP_OP_ADD = 8
const LDAP_OP_DELETE = 10
const LDAP_OP_MODDN = 12
const LDAP_OP_COMPARE = 14
const LDAP_OP_ABANDON = 16
const LDAP_OP_EXTENDED = 23

// Result codes (RFC 4511, 4.1.9).
const LDAP_SUCCESS = 0
const LDAP_OPERATIONS_ERROR = 1
const LDAP_PROTOCOL_ERROR = 2
const LDAP_TIME_LIMIT_EXCEEDED = 3
const LDAP_SIZE_LIMIT_EXCEEDED = 4
const LDAP_COMPARE_FALSE = 5
const LDAP_COMPARE_TRUE = 6
const LDAP_AUTH_METHOD_NOT_SUPPORTED = 7
const LDAP_STRONGER_AUTH_REQUIRED = 8
const LDAP_UNAVAILABLE_CRITICAL_EXTENSION = 12
const LDAP_CONFIDENTIALITY_REQUIRED = 13
const LDAP_NO_SUCH_ATTRIBUTE = 16
const LDAP_UNDEFINED_TYPE = 17
const LDAP_CONSTRAINT_VIOLATION = 19
const LDAP_TYPE_OR_VALUE_EXISTS = 20
const LDAP_INVALID_SYNTAX = 21
const LDAP_NO_SUCH_OBJECT = 32
const LDAP_INVALID_DN_SYNTAX = 34
const LDAP_INAPPROPRIATE_AUTH = 48
const LDAP_INVALID_CREDENTIALS = 49
const LDAP_INSUFFICIENT_ACCESS = 50
const LDAP_BUSY = 51
const LDAP_UNAVAILABLE = 52
const LDAP_UNWILLING = 53
const LDAP_NOT_ALLOWED_ON_NONLEAF = 66
const LDAP_ALREADY_EXISTS = 68
const LDAP_OTHER = 80

// What ldapd_step says.
const LDAPD_MORE = 0
const LDAPD_REQUEST = 1
const LDAPD_CLOSED = -1

let g_ldap_err: string = ""     // why the last failure happened
let g_ldap_max: i64 = 16777216  // the most bytes of a message

// === Small things ===

fn ldap_lower(c: i64) (r: i64) {
    mut r = c
    if c >= 'A' && c <= 'Z' { mut r = c + 32 }
}

// true when a and b are the same in any case of ASCII.
fn ldap_same(a: [u8], b: [u8]) (r: bool) {
    mut r = a.len == b.len
    let i = 0
    while r && i < a.len {
        if ldap_lower(a[i]) != ldap_lower(b[i]) { mut r = false }
        mut i = i + 1
    }
}

fn ldap_is(a: [u8], s: string) (r: bool) {
    mut r = ldap_same(a, str_bytes(s))
}

// A new slice with the bytes of v.
fn ldap_copy(v: [u8]) (r: [u8]) {
    mut r = make([u8], v.len)
    for i in 0..v.len {
        mut r[i] = v[i]
    }
}

fn ldap_hexv(c: i64) (r: i64) {
    mut r = -1
    if c >= '0' && c <= '9' { mut r = c - '0' }
    if c >= 'a' && c <= 'f' { mut r = c - 'a' + 10 }
    if c >= 'A' && c <= 'F' { mut r = c - 'A' + 10 }
}

// === BER (the subset of RFC 4511, 5.1) ===

// The tag and the length of a TLV, at the end of b.
fn ber_head(b: *Buf, tag: i64, n: i64) {
    buf_byte(b, tag)
    if n < 128 {
        buf_byte(b, n)
    } else {
        let k = 0
        let x = n
        while x > 0 {
            mut k = k + 1
            mut x = x >> 8
        }
        buf_byte(b, 128 | k)
        let i = k - 1
        while i >= 0 {
            buf_byte(b, (n >> (i * 8)) & 255)
            mut i = i - 1
        }
    }
}

// A TLV of the bytes v.
fn ber_bytes(b: *Buf, tag: i64, v: [u8]) {
    ber_head(b, tag, v.len)
    buf_add(b, v)
}

fn ber_str(b: *Buf, tag: i64, s: string) {
    ber_bytes(b, tag, str_bytes(s))
}

// An INTEGER or ENUMERATED v (two's complement, as short as it can be).
fn ber_int(b: *Buf, tag: i64, v: i64) {
    let k = 1
    while k < 8 && (v >> (k * 8 - 1)) != 0 && (v >> (k * 8 - 1)) != -1 { mut k = k + 1 }
    ber_head(b, tag, k)
    let i = k - 1
    while i >= 0 {
        buf_byte(b, (v >> (i * 8)) & 255)
        mut i = i - 1
    }
}

fn ber_bool(b: *Buf, tag: i64, v: bool) {
    ber_head(b, tag, 1)
    if v { buf_byte(b, 255) } else { buf_byte(b, 0) }
}

// A constructed TLV starts: its tag and a byte for its length; the place
// of its contents, for ber_close.
fn ber_open(b: *Buf, tag: i64) (r: i64) {
    buf_byte(b, tag)
    buf_byte(b, 0)
    mut r = buf_len(b)
}

// The length of the TLV that ber_open started at the contents a, with
// more bytes for it when it is 128 or more (the contents move).
fn ber_close(b: *Buf, a: i64) {
    let n = buf_len(b) - a
    if n < 128 {
        __byte_store(buf_ptr(b), a - 1, n)
        return
    }
    let k = 0
    let x = n
    while x > 0 {
        mut k = k + 1
        mut x = x >> 8
    }
    buf_need(b, k)
    let p = buf_ptr(b)
    let i = buf_len(b) - 1
    while i >= a {
        __byte_store(p, i + k, __byte_load(p, i))
        mut i = i - 1
    }
    mut b.len = b.len + k
    __byte_store(p, a - 1, 128 | k)
    for j in 0..k {
        __byte_store(p, a + j, (n >> ((k - 1 - j) * 8)) & 255)
    }
}

// A TLV as it was read: its tag, where its contents start and end; tag -1
// when the bytes are no TLV.
struct BerTlv {
    tag: i64,
    a: i64,
    z: i64
}

// The TLV at p[at], which must end at end at the latest.
fn ber_at(p: [u8], at: i64, end: i64) (t: BerTlv) {
    mut t.tag = -1
    if at + 2 > end || end > p.len { return }
    let n = p[at + 1]
    let a = at + 2
    if n >= 128 {
        let k = n & 127
        if k == 0 || k > 4 || a + k > end { return }
        mut n = 0
        for i in 0..k {
            mut n = (n << 8) | p[a + i]
        }
        mut a = a + k
    }
    if a + n > end { return }
    mut t.tag = p[at]
    mut t.a = a
    mut t.z = a + n
}

// The contents of t (a view).
fn ber_val(p: [u8], t: BerTlv) (r: [u8]) {
    mut r = p[t.a..t.z]
}

// The INTEGER of t (sign-extended).
fn ber_num(p: [u8], t: BerTlv) (r: i64) {
    mut r = 0
    if t.z > t.a && p[t.a] >= 128 { mut r = -1 }
    let k = t.z - t.a
    if k > 8 { mut k = 8 }
    for i in t.z - k..t.z {
        mut r = (r << 8) | p[i]
    }
}

// === Entries ===

struct LdapAttr {
    name: [u8],         // the type, as written, a slice of its own
    vals: *Vec<[u8]>    // its values, each a slice of its own
}

struct LdapEntry {
    dn: [u8],           // a slice of its own
    attrs: *Vec<LdapAttr>
}

// A new entry with the DN dn and no attributes.
fn ldap_entry_new(dn: [u8]) (r: *LdapEntry) {
    mut r = make(LdapEntry)
    mut r.dn = ldap_copy(dn)
    let v: *Vec<LdapAttr> = Vec::new()
    mut r.attrs = v
}

fn ldap_entry_free(e: *LdapEntry) {
    if e == 0 { return }
    for a in e.attrs.items() {
        for v in a.vals.items() {
            free(v)
        }
        a.vals.free()
        free(a.name)
    }
    e.attrs.free()
    free(e.dn)
    free(e)
}

// The place of the attribute name in e (any case), or -1.
fn ldap_attr_at(e: *LdapEntry, name: [u8]) (r: i64) {
    mut r = -1
    let i = 0
    let as = e.attrs.items()
    while r < 0 && i < as.len {
        if ldap_same(as[i].name, name) { mut r = i }
        mut i = i + 1
    }
}

// The attribute name gets the value (the attribute is made when it is
// not there).
fn ldap_entry_add(e: *LdapEntry, name: [u8], value: [u8]) {
    let i = ldap_attr_at(e, name)
    if i < 0 {
        let vs: *Vec<[u8]> = Vec::new()
        e.attrs.push(LdapAttr { name: ldap_copy(name), vals: vs })
        mut i = e.attrs.len() - 1
    }
    e.attrs.items()[i].vals.push(ldap_copy(value))
}

// The same with strings.
fn ldap_entry_str(e: *LdapEntry, name: string, value: string) {
    ldap_entry_add(e, str_bytes(name), str_bytes(value))
}

// How many values the attribute name has.
fn ldap_entry_count(e: *LdapEntry, name: string) (r: i64) {
    let i = ldap_attr_at(e, str_bytes(name))
    mut r = 0
    if i >= 0 { mut r = e.attrs.items()[i].vals.len() }
}

// Value k of the attribute name (a view; empty when there is none).
fn ldap_entry_value(e: *LdapEntry, name: string, k: i64) (r: [u8]) {
    let i = ldap_attr_at(e, str_bytes(name))
    mut r = str_bytes("")
    if i >= 0 {
        let vs = e.attrs.items()[i].vals
        if k >= 0 && k < vs.len() { mut r = vs.get(k) }
    }
}

// The first value of the attribute name (a view; empty for none).
fn ldap_entry_first(e: *LdapEntry, name: string) (r: [u8]) {
    mut r = ldap_entry_value(e, name, 0)
}

// The attribute name and its values leave e: true when it was there.
fn ldap_entry_drop(e: *LdapEntry, name: [u8]) (r: bool) {
    let i = ldap_attr_at(e, name)
    mut r = i >= 0
    if r {
        let a = e.attrs.remove(i)
        for v in a.vals.items() {
            free(v)
        }
        a.vals.free()
        free(a.name)
    }
}

// A copy of e with memory of its own.
fn ldap_entry_copy(e: *LdapEntry) (r: *LdapEntry) {
    mut r = ldap_entry_new(e.dn)
    for a in e.attrs.items() {
        for v in a.vals.items() {
            ldap_entry_add(r, a.name, v)
        }
    }
}

// === DNs ===

// The DN as this library compares DNs, at the end of b: the blanks around
// "," "=" and "+" left out, in lower case, the escapes of RFC 4514 read
// (\, \+ \" \\ \< \> \; \= and \XX) and written again as \XX where they
// are needed.
fn ldap_dn_norm(b: *Buf, dn: [u8]) {
    let i = 0
    // the blanks at the start
    while i < dn.len && dn[i] == ' ' { mut i = i + 1 }
    let pend = 0        // blanks seen that may belong inside a value
    while i < dn.len {
        let c = dn[i]
        if c == '\\' && i + 1 < dn.len {
            let v = -1
            if i + 2 < dn.len && ldap_hexv(dn[i + 1]) >= 0 && ldap_hexv(dn[i + 2]) >= 0 {
                mut v = ldap_hexv(dn[i + 1]) * 16 + ldap_hexv(dn[i + 2])
                mut i = i + 3
            } else {
                mut v = dn[i + 1]
                mut i = i + 2
            }
            for k in 0..pend {
                buf_byte(b, ' ')
            }
            mut pend = 0
            if v == ',' || v == '+' || v == '"' || v == '\\' || v == '<' || v == '>' || v == ';' || v == '=' || v < 32 {
                buf_byte(b, '\\')
                buf_hex(b, v, 2)
            } else {
                buf_byte(b, ldap_lower(v))
            }
        } else if c == ',' || c == '=' || c == '+' || c == ';' {
            mut pend = 0
            if c == ';' { mut c = ',' }
            buf_byte(b, c)
            mut i = i + 1
            while i < dn.len && dn[i] == ' ' { mut i = i + 1 }
        } else if c == ' ' {
            mut pend = pend + 1
            mut i = i + 1
        } else {
            for k in 0..pend {
                buf_byte(b, ' ')
            }
            mut pend = 0
            buf_byte(b, ldap_lower(c))
            mut i = i + 1
        }
    }
}

// The normalized DN: a new slice.
fn ldap_dn_key(dn: [u8]) (r: [u8]) {
    let b = make(Buf)
    buf_init(b, dn.len + 8)
    ldap_dn_norm(b, dn)
    mut r = ldap_copy(buf_view(b))
    buf_free(b)
    free(b)
}

// Where the parent of the normalized DN n starts (behind its first
// comma that is not escaped), or n.len for a DN of one RDN.
fn ldap_dn_parent_at(n: [u8]) (r: i64) {
    mut r = 0
    while r < n.len && n[r] != ',' {
        if n[r] == '\\' { mut r = r + 1 }
        mut r = r + 1
    }
    if r < n.len { mut r = r + 1 }
}

// true when the normalized DN n is base or under it (sub), or right
// under it (one).
fn ldap_dn_in(n: [u8], base: [u8], scope: i64) (r: bool) {
    if scope == LDAP_BASE {
        mut r = ldap_same(n, base)
        return
    }
    if scope == LDAP_ONE {
        let p = ldap_dn_parent_at(n)
        mut r = p < n.len && ldap_same(n[p..n.len], base)
        if base.len == 0 { mut r = p == n.len && n.len > 0 }
        return
    }
    mut r = ldap_same(n, base) || base.len == 0
    if !r && n.len > base.len + 1 && n[n.len - base.len - 1] == ',' {
        // not "x\,base": the comma must not be escaped
        let bs = 0
        let k = n.len - base.len - 2
        while k >= 0 && n[k] == '\\' {
            mut bs = bs + 1
            mut k = k - 1
        }
        mut r = bs % 2 == 0 && ldap_same(n[n.len - base.len..n.len], base)
    }
}

// === Filters (RFC 4515 and RFC 4511, 4.5.1.7) ===

// How deep filters may stand in filters (&, | and !): a filter deeper
// than this is not right, for every function that reads one.  They call
// themselves for a filter in a filter, and the stack has an end.
const LDAP_FILTER_DEPTH = 100

// A value of a filter with \XX in it, from at on up to stop (one of the
// bytes ")*"), at the end of b: where it ends, or -1.
fn ldap_fvalue(t: [u8], at: i64, b: *Buf, star_ends: bool) (r: i64) {
    let i = at
    mut r = -1
    while i < t.len {
        let c = t[i]
        if c == ')' || (star_ends && c == '*') {
            mut r = i
            return
        }
        if c == '(' { return }
        if c == '\\' {
            if i + 2 >= t.len || ldap_hexv(t[i + 1]) < 0 || ldap_hexv(t[i + 2]) < 0 { return }
            buf_byte(b, ldap_hexv(t[i + 1]) * 16 + ldap_hexv(t[i + 2]))
            mut i = i + 3
        } else {
            buf_byte(b, c)
            mut i = i + 1
        }
    }
}

// One filter "(...)" of the text t from at on, its BER at the end of b:
// where it ends, or -1 when it is not right.
fn ldap_filter_at(b: *Buf, t: [u8], at: i64, depth: i64) (r: i64) {
    mut r = -1
    if depth > LDAP_FILTER_DEPTH || at >= t.len || t[at] != '(' { return }
    let i = at + 1
    if i >= t.len { return }
    let c = t[i]
    if c == '&' || c == '|' {
        let tag = 0xA0
        if c == '|' { mut tag = 0xA1 }
        let a = ber_open(b, tag)
        mut i = i + 1
        while i < t.len && t[i] == '(' {
            mut i = ldap_filter_at(b, t, i, depth + 1)
            if i < 0 { return }
        }
        if i >= t.len || t[i] != ')' { return }
        ber_close(b, a)
        mut r = i + 1
        return
    }
    if c == '!' {
        let a = ber_open(b, 0xA2)
        mut i = ldap_filter_at(b, t, i + 1, depth + 1)
        if i < 0 || i >= t.len || t[i] != ')' { return }
        ber_close(b, a)
        mut r = i + 1
        return
    }
    // an item: the attribute (or :dn:rule for an extensible match)
    let na = i
    while i < t.len && t[i] != '=' && t[i] != '~' && t[i] != '>' && t[i] != '<' && t[i] != ':' && t[i] != '(' && t[i] != ')' && t[i] != '*' { mut i = i + 1 }
    let attr = t[na..i]
    if i >= t.len { return }
    if t[i] == ':' {
        // extensible: [attr][:dn][:rule]:=value
        let dn = false
        let rule = t[0..0]
        while i < t.len && t[i] == ':' && !(i + 1 < t.len && t[i + 1] == '=') {
            let wa = i + 1
            mut i = wa
            while i < t.len && t[i] != ':' && t[i] != ')' { mut i = i + 1 }
            if ldap_is(t[wa..i], "dn") { mut dn = true } else { mut rule = t[wa..i] }
        }
        if i + 1 >= t.len || t[i] != ':' || t[i + 1] != '=' || (attr.len == 0 && rule.len == 0) { return }
        let v = make(Buf)
        buf_init(v, 32)
        let e = ldap_fvalue(t, i + 2, v, false)
        if e >= 0 {
            let a = ber_open(b, 0xA9)
            if rule.len > 0 { ber_bytes(b, 0x81, rule) }
            if attr.len > 0 { ber_bytes(b, 0x82, attr) }
            ber_bytes(b, 0x83, buf_view(v))
            if dn { ber_bool(b, 0x84, true) }
            ber_close(b, a)
            mut r = e + 1
        }
        buf_free(v)
        free(v)
        return
    }
    if attr.len == 0 { return }
    let tag = 0xA3
    if t[i] == '~' || t[i] == '>' || t[i] == '<' {
        if t[i] == '~' { mut tag = 0xA8 }
        if t[i] == '>' { mut tag = 0xA5 }
        if t[i] == '<' { mut tag = 0xA6 }
        mut i = i + 1
        if i >= t.len || t[i] != '=' { return }
    } else if t[i] != '=' {
        return
    }
    mut i = i + 1
    // =* alone: present
    if tag == 0xA3 && i + 1 < t.len && t[i] == '*' && t[i + 1] == ')' {
        ber_bytes(b, 0x87, attr)
        mut r = i + 2
        return
    }
    let v = make(Buf)
    buf_init(v, 32)
    let e = ldap_fvalue(t, i, v, tag == 0xA3)
    if e >= 0 && e < t.len && t[e] == '*' && tag == 0xA3 {
        // substrings: initial, any..., final
        let a = ber_open(b, 0xA4)
        ber_bytes(b, 0x04, attr)
        let sq = ber_open(b, 0x30)
        if buf_len(v) > 0 { ber_bytes(b, 0x80, buf_view(v)) }
        let go = true
        while go && e >= 0 {
            // t[e] is "*"
            buf_clear(v)
            let e2 = ldap_fvalue(t, e + 1, v, true)
            if e2 < 0 {
                mut e = -1
            } else if t[e2] == '*' {
                if buf_len(v) > 0 { ber_bytes(b, 0x81, buf_view(v)) }
                mut e = e2
            } else {
                if buf_len(v) > 0 { ber_bytes(b, 0x82, buf_view(v)) }
                mut e = e2
                mut go = false
            }
        }
        ber_close(b, sq)
        ber_close(b, a)
        if e >= 0 { mut r = e + 1 }
    } else if e >= 0 && e < t.len && t[e] == ')' {
        let a = ber_open(b, tag)
        ber_bytes(b, 0x04, attr)
        ber_bytes(b, 0x04, buf_view(v))
        ber_close(b, a)
        mut r = e + 1
    }
    buf_free(v)
    free(v)
}

// The BER of the filter text at the end of b: 1, or -1 when the text is
// not a filter (then b is as it was).  "uid=ann" stands for "(uid=ann)".
fn ldap_filter(b: *Buf, text: [u8]) (r: i64) {
    let before = buf_len(b)
    let t = text
    let s = 0
    while s < t.len && t[s] == ' ' { mut s = s + 1 }
    let z = t.len
    while z > s && t[z - 1] == ' ' { mut z = z - 1 }
    mut t = t[s..z]
    let wrapped = make(Buf)
    buf_init(wrapped, t.len + 2)
    if t.len > 0 && t[0] != '(' {
        buf_byte(wrapped, '(')
        buf_add(wrapped, t)
        buf_byte(wrapped, ')')
    } else {
        buf_add(wrapped, t)
    }
    let w = buf_view(wrapped)
    mut r = ldap_filter_at(b, w, 0, 0)
    if r != w.len {
        buf_cut(b, before)
        mut r = -1
    } else {
        mut r = 1
    }
    buf_free(wrapped)
    free(wrapped)
}

// A value of a filter as text, with \XX for what must be escaped.
fn ldap_fvalue_put(b: *Buf, v: [u8]) {
    for c in v {
        if c == '*' || c == '(' || c == ')' || c == '\\' || c == 0 || c >= 128 {
            buf_byte(b, '\\')
            buf_hex(b, c, 2)
        } else {
            buf_byte(b, c)
        }
    }
}

// The text of the filter whose BER starts at f[at], at the end of b: where
// it ends, or -1 (also for filters in filters deeper than LDAP_FILTER_DEPTH,
// as ldap_filter and ldap_match have it).
fn ldap_filter_text(b: *Buf, f: [u8], at: i64) (r: i64) {
    mut r = ldap_filter_text_at(b, f, at, 0)
}

// The same, depth filters deep.  The server reads the filter of every
// search this way before anything else: without the bound a request of a
// few kilobytes, (!(!(!(... ten thousand times, used up the stack and
// ended the server.
fn ldap_filter_text_at(b: *Buf, f: [u8], at: i64, depth: i64) (r: i64) {
    let t = ber_at(f, at, f.len)
    mut r = -1
    if t.tag < 0 || depth > LDAP_FILTER_DEPTH { return }
    mut r = t.z
    buf_byte(b, '(')
    if t.tag == 0xA0 || t.tag == 0xA1 || t.tag == 0xA2 {
        if t.tag == 0xA0 { buf_byte(b, '&') }
        if t.tag == 0xA1 { buf_byte(b, '|') }
        if t.tag == 0xA2 { buf_byte(b, '!') }
        let i = t.a
        while i < t.z && r >= 0 {
            mut i = ldap_filter_text_at(b, f[0..t.z], i, depth + 1)
            if i < 0 { mut r = -1 }
        }
    } else if t.tag == 0x87 {
        buf_add(b, ber_val(f, t))
        buf_str(b, "=*")
    } else if t.tag == 0xA3 || t.tag == 0xA5 || t.tag == 0xA6 || t.tag == 0xA8 {
        let x = ber_at(f, t.a, t.z)
        let y = ber_at(f, x.z, t.z)
        if x.tag < 0 || y.tag < 0 {
            mut r = -1
            return
        }
        buf_add(b, ber_val(f, x))
        if t.tag == 0xA5 { buf_byte(b, '>') }
        if t.tag == 0xA6 { buf_byte(b, '<') }
        if t.tag == 0xA8 { buf_byte(b, '~') }
        buf_byte(b, '=')
        ldap_fvalue_put(b, ber_val(f, y))
    } else if t.tag == 0xA4 {
        let x = ber_at(f, t.a, t.z)
        let sq = ber_at(f, x.z, t.z)
        if x.tag < 0 || sq.tag != 0x30 {
            mut r = -1
            return
        }
        buf_add(b, ber_val(f, x))
        buf_byte(b, '=')
        let i = sq.a
        let last = -1
        while i < sq.z {
            let p = ber_at(f, i, sq.z)
            if p.tag < 0 {
                mut r = -1
                return
            }
            if p.tag != 0x80 { buf_byte(b, '*') }
            ldap_fvalue_put(b, ber_val(f, p))
            mut last = p.tag
            mut i = p.z
        }
        if last != 0x82 { buf_byte(b, '*') }
    } else if t.tag == 0xA9 {
        let i = t.a
        let attr = f[0..0]
        let rule = f[0..0]
        let val = f[0..0]
        let dn = false
        while i < t.z {
            let p = ber_at(f, i, t.z)
            if p.tag < 0 {
                mut r = -1
                return
            }
            if p.tag == 0x81 { mut rule = ber_val(f, p) }
            if p.tag == 0x82 { mut attr = ber_val(f, p) }
            if p.tag == 0x83 { mut val = ber_val(f, p) }
            if p.tag == 0x84 { mut dn = p.z > p.a && f[p.a] != 0 }
            mut i = p.z
        }
        buf_add(b, attr)
        if dn { buf_str(b, ":dn") }
        if rule.len > 0 {
            buf_byte(b, ':')
            buf_add(b, rule)
        }
        buf_str(b, ":=")
        ldap_fvalue_put(b, val)
    } else {
        mut r = -1
    }
    buf_byte(b, ')')
}

// --- Matching ---

// The value v as the matching here compares it: the blanks at its ends
// left out, a run of blanks as one, in lower case (caseIgnoreMatch), at
// the end of b; byte for byte for userPassword.
fn ldap_prep(b: *Buf, attr: [u8], v: [u8]) {
    if ldap_is(attr, "userPassword") {
        buf_add(b, v)
        return
    }
    let i = 0
    while i < v.len && v[i] == ' ' { mut i = i + 1 }
    let z = v.len
    while z > i && v[z - 1] == ' ' { mut z = z - 1 }
    let space = false
    while i < z {
        if v[i] == ' ' {
            mut space = true
        } else {
            if space { buf_byte(b, ' ') }
            mut space = false
            buf_byte(b, ldap_lower(v[i]))
        }
        mut i = i + 1
    }
}

// true when v is a whole number in decimal.
fn ldap_digits(v: [u8]) (r: bool) {
    mut r = v.len > 0 && v.len < 19
    for c in v {
        if c < '0' || c > '9' { mut r = false }
    }
}

fn ldap_numv(v: [u8]) (r: i64) {
    mut r = 0
    for c in v {
        mut r = r * 10 + c - '0'
    }
}

// The order of the prepared values a and b: -1, 0 or 1 (numbers by their
// value).
fn ldap_order(a: [u8], b: [u8]) (r: i64) {
    if ldap_digits(a) && ldap_digits(b) {
        let x = ldap_numv(a)
        let y = ldap_numv(b)
        mut r = 0
        if x < y { mut r = -1 }
        if x > y { mut r = 1 }
        return
    }
    let n = a.len
    if b.len < n { mut n = b.len }
    for i in 0..n {
        if a[i] != b[i] {
            mut r = 1
            if a[i] < b[i] { mut r = -1 }
            return
        }
    }
    mut r = 0
    if a.len < b.len { mut r = -1 }
    if a.len > b.len { mut r = 1 }
}

// Where the bytes w are found in v from at on, or -1.
fn ldap_find(v: [u8], w: [u8], at: i64) (r: i64) {
    mut r = -1
    let i = at
    while r < 0 && i + w.len <= v.len {
        let k = 0
        while k < w.len && v[i + k] == w[k] { mut k = k + 1 }
        if k == w.len { mut r = i }
        mut i = i + 1
    }
}

// The values of the attribute name of e, with "dn" and the RDN of the DN
// where dnattrs asks (extensible matches); objectClass is always there.
// Does one of them stand in the relation kind to the value a (BER tags:
// 0xA3 equal, 0xA5 >=, 0xA6 <=, 0xA8 approximately)?  1 or 0; an entry
// without the attribute gives 0 (RFC 4511, 4.5.1.7: Undefined is for a
// type that the server does not know, and this one knows every type).
fn ldap_match_values(e: *LdapEntry, name: [u8], kind: i64, a: [u8]) (r: i64) {
    let i = ldap_attr_at(e, name)
    mut r = 0
    if i < 0 { return }
    let pa = make(Buf)
    let pv = make(Buf)
    buf_init(pa, a.len + 8)
    buf_init(pv, 64)
    ldap_prep(pa, name, a)
    for v in e.attrs.items()[i].vals.items() {
        buf_clear(pv)
        ldap_prep(pv, name, v)
        let o = ldap_order(buf_view(pv), buf_view(pa))
        if (kind == 0xA3 || kind == 0xA8) && o == 0 { mut r = 1 }
        if kind == 0xA5 && o >= 0 { mut r = 1 }
        if kind == 0xA6 && o <= 0 { mut r = 1 }
    }
    buf_free(pa)
    buf_free(pv)
    free(pa)
    free(pv)
}

// The substrings of the SEQUENCE sq of f against the values of name.
fn ldap_match_sub(e: *LdapEntry, name: [u8], f: [u8], sq: BerTlv) (r: i64) {
    let i = ldap_attr_at(e, name)
    mut r = 0
    if i < 0 { return }
    let pv = make(Buf)
    let pp = make(Buf)
    buf_init(pv, 64)
    buf_init(pp, 32)
    for v in e.attrs.items()[i].vals.items() {
        buf_clear(pv)
        ldap_prep(pv, name, v)
        let val = buf_view(pv)
        let ok = true
        let at = 0
        let k = sq.a
        while ok && k < sq.z {
            let p = ber_at(f, k, sq.z)
            if p.tag < 0 {
                mut ok = false
            } else {
                buf_clear(pp)
                // the pieces keep their blanks inside
                let raw = ber_val(f, p)
                for c in raw {
                    buf_byte(pp, ldap_lower(c))
                }
                let w = buf_view(pp)
                if p.tag == 0x80 {
                    mut ok = w.len <= val.len && ldap_find(val[0..w.len], w, 0) == 0
                    mut at = w.len
                } else if p.tag == 0x81 {
                    let f2 = ldap_find(val, w, at)
                    mut ok = f2 >= 0
                    mut at = f2 + w.len
                } else {
                    mut ok = w.len <= val.len - at && ldap_find(val, w, val.len - w.len) == val.len - w.len
                }
                mut k = p.z
            }
        }
        if ok { mut r = 1 }
    }
    buf_free(pv)
    buf_free(pp)
    free(pv)
    free(pp)
}

// Does the entry e match the filter whose BER starts at f[at]?  1, 0, or
// -1 for undefined (a filter that is not right; RFC 4511, 4.5.1.7: three
// values, as AND, OR and NOT take them).
fn ldap_match_at(e: *LdapEntry, f: [u8], at: i64, end: i64, depth: i64) (r: i64) {
    let t = ber_at(f, at, end)
    mut r = -1
    if t.tag < 0 || depth > LDAP_FILTER_DEPTH { return }
    if t.tag == 0xA0 || t.tag == 0xA1 {
        let and = t.tag == 0xA0
        mut r = 0
        if and { mut r = 1 }
        let undef = false
        let i = t.a
        while i < t.z {
            let x = ber_at(f, i, t.z)
            if x.tag < 0 {
                mut r = -1
                return
            }
            let v = ldap_match_at(e, f, i, t.z, depth + 1)
            if v < 0 { mut undef = true }
            if and && v == 0 { mut r = 0 }
            if !and && v == 1 { mut r = 1 }
            mut i = x.z
        }
        if undef && ((and && r == 1) || (!and && r == 0)) { mut r = -1 }
    } else if t.tag == 0xA2 {
        let v = ldap_match_at(e, f, t.a, t.z, depth + 1)
        mut r = -1
        if v == 1 { mut r = 0 }
        if v == 0 { mut r = 1 }
    } else if t.tag == 0x87 {
        let n = ber_val(f, t)
        mut r = 0
        if ldap_attr_at(e, n) >= 0 { mut r = 1 }
    } else if t.tag == 0xA3 || t.tag == 0xA5 || t.tag == 0xA6 || t.tag == 0xA8 {
        let x = ber_at(f, t.a, t.z)
        let y = ber_at(f, x.z, t.z)
        if x.tag >= 0 && y.tag >= 0 { mut r = ldap_match_values(e, ber_val(f, x), t.tag, ber_val(f, y)) }
    } else if t.tag == 0xA4 {
        let x = ber_at(f, t.a, t.z)
        let sq = ber_at(f, x.z, t.z)
        if x.tag >= 0 && sq.tag == 0x30 { mut r = ldap_match_sub(e, ber_val(f, x), f, sq) }
    } else if t.tag == 0xA9 {
        // the matching rule is not known here: equality of the type (of
        // every type when the filter names none), and of the values of
        // the DN with :dn
        let i = t.a
        let attr = f[0..0]
        let val = f[0..0]
        let dn = false
        while i < t.z {
            let p = ber_at(f, i, t.z)
            if p.tag < 0 { return }
            if p.tag == 0x82 { mut attr = ber_val(f, p) }
            if p.tag == 0x83 { mut val = ber_val(f, p) }
            if p.tag == 0x84 { mut dn = p.z > p.a && f[p.a] != 0 }
            mut i = p.z
        }
        mut r = 0
        if attr.len > 0 {
            mut r = ldap_match_values(e, attr, 0xA3, val)
        } else {
            for a in e.attrs.items() {
                if r != 1 { mut r = ldap_match_values(e, a.name, 0xA3, val) }
            }
        }
        if r != 1 && dn && attr.len > 0 {
            // "attr=val" as an RDN in the DN
            let want = make(Buf)
            buf_init(want, 64)
            ldap_dn_norm(want, attr)
            buf_byte(want, '=')
            let vv = make(Buf)
            buf_init(vv, 64)
            ldap_prep(vv, attr, val)
            buf_add(want, buf_view(vv))
            let k = ldap_dn_key(e.dn)
            let w = buf_view(want)
            let at2 = 0
            while at2 < k.len && r != 1 {
                let z = at2 + ldap_dn_parent_at(k[at2..k.len])
                let part = k[at2..z]
                if part.len > 0 && part[part.len - 1] == ',' { mut part = part[0..part.len - 1] }
                if ldap_same(part, w) { mut r = 1 }
                if z == at2 { mut z = k.len }
                mut at2 = z
            }
            free(k)
            buf_free(want)
            buf_free(vv)
            free(want)
            free(vv)
        }
    }
}

// true when the entry e matches the filter f (BER).
fn ldap_match(e: *LdapEntry, f: [u8]) (r: bool) {
    mut r = ldap_match_at(e, f, 0, f.len, 0) == 1
}

// === LDIF (RFC 2849) ===

// true when v can be written after "attr: " as it is.
fn ldap_ldif_safe(v: [u8]) (r: bool) {
    mut r = true
    if v.len > 0 && (v[0] == ' ' || v[0] == ':' || v[0] == '<' || v[v.len - 1] == ' ') { mut r = false }
    for c in v {
        if c == 0 || c == '\r' || c == '\n' || c >= 128 { mut r = false }
    }
}

// One line of LDIF, "name: value" or "name:: base64", folded at 76.
fn ldap_ldif_line(b: *Buf, name: [u8], v: [u8]) {
    let line = make(Buf)
    buf_init(line, name.len + v.len * 2 + 8)
    buf_add(line, name)
    if ldap_ldif_safe(v) {
        buf_str(line, ": ")
        buf_add(line, v)
    } else {
        buf_str(line, ":: ")
        b64_put(line, v)
    }
    let l = buf_view(line)
    let i = 0
    while i < l.len {
        let n = 76
        if i > 0 { mut n = 75 }
        let z = i + n
        if z > l.len { mut z = l.len }
        if i > 0 { buf_byte(b, ' ') }
        buf_add(b, l[i..z])
        buf_byte(b, '\n')
        mut i = z
    }
    buf_free(line)
    free(line)
}

// The entry e as LDIF at the end of b, with the empty line that ends it.
fn ldap_ldif_put(b: *Buf, e: *LdapEntry) {
    ldap_ldif_line(b, str_bytes("dn"), e.dn)
    for a in e.attrs.items() {
        for v in a.vals.items() {
            ldap_ldif_line(b, a.name, v)
        }
    }
    buf_byte(b, '\n')
}

// The entries of the LDIF text t: a new list of new entries, or 0 when a
// line is not right (g_ldap_err says which; g_ldap_line is its number).
let g_ldap_line: i64 = 0
fn ldap_ldif_parse(t: [u8]) (r: *Vec<*LdapEntry>) {
    let v: *Vec<*LdapEntry> = Vec::new()
    mut r = v
    let line = make(Buf)
    buf_init(line, 256)
    let val = make(Buf)
    buf_init(val, 256)
    let cur: *LdapEntry = 0
    let i = 0
    let no = 0
    let bad = false
    while i <= t.len && !bad {
        // one logical line: the line and those that fold into it
        buf_clear(line)
        let empty = true
        let start = i
        if i < t.len {
            let e = i
            while e < t.len && t[e] != '\n' { mut e = e + 1 }
            mut no = no + 1
            let z = e
            if z > i && t[z - 1] == '\r' { mut z = z - 1 }
            buf_add(line, t[i..z])
            mut i = e + 1
            while i < t.len && t[i] == ' ' {
                let e2 = i
                while e2 < t.len && t[e2] != '\n' { mut e2 = e2 + 1 }
                mut no = no + 1
                let z2 = e2
                if z2 > i && t[z2 - 1] == '\r' { mut z2 = z2 - 1 }
                buf_add(line, t[i + 1..z2])
                mut i = e2 + 1
            }
            mut empty = buf_len(line) == 0
        } else {
            mut i = i + 1
        }
        let l = buf_view(line)
        if empty {
            if cur != 0 {
                v.push(cur)
                mut cur = 0
            }
        } else if l[0] == '#' {
            // a comment
        } else {
            let c = 0
            while c < l.len && l[c] != ':' { mut c = c + 1 }
            if c == 0 || c >= l.len {
                mut bad = true
            } else {
                let name = l[0..c]
                buf_clear(val)
                let k = c + 1
                if k < l.len && l[k] == ':' {
                    mut k = k + 1
                    while k < l.len && l[k] == ' ' { mut k = k + 1 }
                    if b64_get(val, l[k..l.len]) < 0 { mut bad = true }
                } else if k < l.len && l[k] == '<' {
                    // a value from a URL is not read
                    mut bad = true
                } else {
                    while k < l.len && l[k] == ' ' { mut k = k + 1 }
                    buf_add(val, l[k..l.len])
                }
                if bad {
                    // the message says what
                } else if ldap_is(name, "version") && cur == 0 {
                    // version: 1
                } else if ldap_is(name, "dn") {
                    if cur != 0 { mut bad = true } else { mut cur = ldap_entry_new(buf_view(val)) }
                } else if ldap_is(name, "changetype") {
                    // only a record that adds is read as an entry
                    if !ldap_is(buf_view(val), "add") { mut bad = true }
                } else if cur == 0 {
                    mut bad = true
                } else {
                    ldap_entry_add(cur, name, buf_view(val))
                }
            }
        }
        if bad { mut g_ldap_line = no }
        if start >= t.len && cur != 0 {
            v.push(cur)
            mut cur = 0
        }
    }
    if cur != 0 { v.push(cur) }
    buf_free(line)
    buf_free(val)
    free(line)
    free(val)
    if bad {
        mut g_ldap_err = "a line of the LDIF is not right"
        for e in v.items() {
            ldap_entry_free(e)
        }
        v.free()
        mut r = 0
    }
}

// === Passwords ===

// true when the bytes a and b are the same, in a time that does not tell
// where they differ.
fn ldap_same_ct(a: [u8], b: [u8]) (r: bool) {
    let d = a.len ^ b.len
    let n = a.len
    if b.len < n { mut n = b.len }
    for i in 0..n {
        mut d = d | (a[i] ^ b[i])
    }
    mut r = d == 0
}

// The digest of the password and the salt: SHA-256 (32) or SHA-512 (64).
fn ldap_digest(bits: i64, pass: [u8], salt: [u8]) (r: [u8]) {
    let m = make([u8], pass.len + salt.len)
    for i in 0..pass.len {
        mut m[i] = pass[i]
    }
    for i in 0..salt.len {
        mut m[pass.len + i] = salt[i]
    }
    if bits == 256 {
        mut r = make([u8], 32)
        sha256(m, r)
    } else {
        mut r = make([u8], 64)
        sha512(m, r)
    }
    free(m)
}

// The number behind name= in the parameters of an Argon2 text, or -1.
fn ldap_arg_param(v: [u8], name: string) (r: i64) {
    mut r = -1
    let n = str_bytes(name)
    let i = 0
    while i + n.len < v.len && r < 0 {
        if (i == 0 || v[i - 1] == ',') && ldap_find(v[i..i + n.len], n, 0) == 0 && v[i + n.len] == '=' {
            mut r = 0
            let k = i + n.len + 1
            while k < v.len && v[k] >= '0' && v[k] <= '9' && r < 100000000000 {
                mut r = r * 10 + v[k] - '0'
                mut k = k + 1
            }
        }
        mut i = i + 1
    }
}

// Does the password given fit the userPassword stored?  Plain text, or
// {SHA256}, {SSHA256}, {SHA512}, {SSHA512} (base64 of the digest and the
// salt behind it), or {ARGON2}$argon2id$v=19$m=M,t=T,p=P$SALT$HASH.
fn ldap_password_check(stored: [u8], given: [u8]) (r: bool) {
    mut r = false
    if stored.len == 0 || stored[0] != '{' {
        mut r = public(ldap_same_ct(stored, given))
        return
    }
    let c = 1
    while c < stored.len && stored[c] != '}' { mut c = c + 1 }
    if c >= stored.len { return }
    let scheme = stored[1..c]
    let rest = stored[c + 1..stored.len]
    let bits = 0
    let salted = false
    if ldap_is(scheme, "SHA256") { mut bits = 256 }
    if ldap_is(scheme, "SSHA256") {
        mut bits = 256
        mut salted = true
    }
    if ldap_is(scheme, "SHA512") { mut bits = 512 }
    if ldap_is(scheme, "SSHA512") {
        mut bits = 512
        mut salted = true
    }
    if bits > 0 {
        let raw = make(Buf)
        buf_init(raw, 128)
        if b64_get(raw, rest) > 0 {
            let all = buf_view(raw)
            let dl = bits / 8
            if all.len >= dl && (salted || all.len == dl) {
                let d = ldap_digest(bits, given, all[dl..all.len])
                // whether the password was right is the answer
                mut r = public(ldap_same_ct(d, all[0..dl]))
                free(d)
            }
        }
        buf_free(raw)
        free(raw)
    } else if ldap_is(scheme, "ARGON2") {
        // $argon2id$v=19$m=65536,t=2,p=1$SALT$HASH
        let parts = make([i64], 8)
        let n = 0
        for i in 0..rest.len {
            if rest[i] == '$' && n < 8 {
                mut parts[n] = i
                mut n = n + 1
            }
        }
        if n == 5 && ldap_is(rest[parts[0] + 1..parts[1]], "argon2id") {
            let ps = rest[parts[2] + 1..parts[3]]
            let m = ldap_arg_param(ps, "m")
            let t = ldap_arg_param(ps, "t")
            let p = ldap_arg_param(ps, "p")
            let salt = make(Buf)
            let hash = make(Buf)
            buf_init(salt, 64)
            buf_init(hash, 64)
            let ok = b64_get(salt, rest[parts[3] + 1..parts[4]]) > 0 && b64_get(hash, rest[parts[4] + 1..rest.len]) > 0
            let wn = argon2_work(m, p)
            if ok && t > 0 && t < 100 && wn > 0 && wn <= 1073741824 {
                let work = make([u8], wn)
                let tag = make([u8], buf_len(hash))
                let none = make([u8], 0)
                if public(argon2id(tag, given, buf_view(salt), none, none, m, t, p, work)) == 0 {
                    mut r = public(ldap_same_ct(tag, buf_view(hash)))
                }
                free(work)
                free(tag)
                free(none)
            }
            buf_free(salt)
            buf_free(hash)
            free(salt)
            free(hash)
        }
        free(parts)
    }
}

// The password as a userPassword of {SSHA256} with 8 random bytes of
// salt, at the end of b.
fn ldap_password_hash(b: *Buf, pass: [u8]) {
    let salt = make([u8], 8)
    __random(salt.ptr, 8)
    let d = ldap_digest(256, pass, salt)
    let all = make([u8], 40)
    for i in 0..32 {
        mut all[i] = d[i]
    }
    for i in 0..8 {
        mut all[32 + i] = salt[i]
    }
    buf_str(b, "{SSHA256}")
    b64_put(b, all)
    free(salt)
    free(d)
    free(all)
}

// === The connection: plain or through TLS ===

struct LdapIo {
    fd: i64,
    t: *Tls,
    inb: Buf,
    out: Buf,
    ended: i64
}

fn ldap_io_read(io: *LdapIo) (r: i64) {
    mut r = 0
    if io.t != 0 {
        let k = tls_recv(io.t, io.fd, &io.inb)
        if k > 0 { mut r = 1 }
        if k == 0 || k == -2 { mut r = -1 }
    } else {
        let go = true
        while go {
            buf_need(&io.inb, 65536)
            let k = net_recv(io.fd, buf_ptr(&io.inb) + buf_len(&io.inb), 65536)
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

fn ldap_io_flush(io: *LdapIo) (r: i64) {
    mut r = 0
    let n = buf_len(&io.out)
    if io.t != 0 {
        if n > 0 && tls_ready(io.t) == 1 {
            mut r = tls_send(io.t, io.fd, buf_ptr(&io.out), n)
            buf_clear(&io.out)
            if r > 0 { mut r = 0 }
        } else {
            mut r = tls_push(io.t, io.fd)
            if r > 0 { mut r = 0 }
        }
    } else if n > 0 {
        let k = net_send(io.fd, buf_ptr(&io.out), n)
        if k > 0 { buf_drop(&io.out, k) }
        if k < 0 && net_again(k) == 0 { mut r = -1 }
    }
    if r < 0 { mut io.ended = 1 }
}

fn ldap_io_unsent(io: *LdapIo) (r: bool) {
    mut r = buf_len(&io.out) > 0
    if io.t != 0 && tls_left(io.t) > 0 { mut r = true }
}

// The length of the whole LDAPMessage at the start of p, 0 when it is
// not all there yet, -1 when it is no message or longer than max.
fn ldap_message_len(p: [u8], max: i64) (r: i64) {
    mut r = 0
    if p.len < 2 { return }
    if p[0] != 0x30 {
        mut r = -1
        return
    }
    let n = p[1]
    let h = 2
    if n >= 128 {
        let k = n & 127
        if k == 0 || k > 4 {
            mut r = -1
            return
        }
        if p.len < 2 + k { return }
        mut n = 0
        for i in 0..k {
            mut n = (n << 8) | p[2 + i]
        }
        mut h = 2 + k
    }
    if h + n > max {
        mut r = -1
        return
    }
    if p.len >= h + n { mut r = h + n }
}

// === The client ===

const LDAP_AT_NONE = 0
const LDAP_AT_CONNECT = 1
const LDAP_AT_TLS = 2
const LDAP_AT_READY = 3
const LDAP_AT_CLOSED = 4

const LDAP_OID_STARTTLS = "1.3.6.1.4.1.1466.20037"
const LDAP_OID_WHOAMI = "1.3.6.1.4.1.4203.1.11.3"

struct LdapOp {
    kind: i64,          // LDAP_OP_...
    msgid: i64,
    req: Buf,           // the LDAPMessage as it goes out
    sent: bool,
    done: bool,
    status: i64,        // the result code, or below 0
    matched: Buf,
    text: Buf,          // the diagnostic message
    entries: *Vec<*LdapEntry>,
    refs: *Vec<[u8]>,   // the URIs of SearchResultReference
    name: Buf,          // an extended response: its name and value
    value: Buf,
    starttls: bool,     // the StartTLS of the library itself
    next: *LdapOp
}

struct LdapMod {
    op: i64,
    attr: LdapAttr
}

struct LdapMods {
    list: *Vec<LdapMod>
}

struct Ldap {
    cfg: *TlsConfig,
    host: string,
    port: i64,
    mode: i64,
    io: LdapIo,
    at: i64,
    secure: bool,
    msgid: i64,
    first: *LdapOp,
    last: *LdapOp,
    quit: bool,
    size_limit: i64,
    time_limit: i64
}

// A client of the server host at port.  cfg: a TlsConfig with roots for
// LDAP_STARTTLS and LDAP_TLS; 0 for LDAP_PLAIN.
fn ldap_new(cfg: *TlsConfig, host: string, port: i64, mode: i64) (r: *Ldap) {
    let c = make(Ldap)
    mut c.cfg = cfg
    mut c.host = str_from(str_bytes(host))
    mut c.port = port
    mut c.mode = mode
    mut c.io.fd = -1
    buf_init(&c.io.inb, 4096)
    buf_init(&c.io.out, 4096)
    mut r = c
}

// The limits that every search asks the server for: entries (0: none)
// and seconds.
fn ldap_limits(c: *Ldap, size: i64, secs: i64) {
    mut c.size_limit = size
    mut c.time_limit = secs
}

fn ldap_fd(c: *Ldap) (r: i64) {
    mut r = c.io.fd
}

// What to wait for on ldap_fd: 4 room to write, else 1 something to read.
fn ldap_events(c: *Ldap) (r: i64) {
    mut r = 1
    if c.at == LDAP_AT_CONNECT || ldap_io_unsent(&c.io) { mut r = 4 }
}

fn ldap_closed(c: *Ldap) (r: bool) {
    mut r = c.at == LDAP_AT_CLOSED
}

fn ldap_done(op: *LdapOp) (r: bool) {
    mut r = op.done
}

fn ldap_ok(op: *LdapOp) (r: bool) {
    mut r = op.done && op.status == LDAP_SUCCESS
}

fn ldap_status(op: *LdapOp) (r: i64) {
    mut r = op.status
}

fn ldap_text(op: *LdapOp) (r: [u8]) {
    mut r = buf_view(&op.text)
}

fn ldap_matched(op: *LdapOp) (r: [u8]) {
    mut r = buf_view(&op.matched)
}

// The entries that a search found.
fn ldap_count(op: *LdapOp) (r: i64) {
    mut r = op.entries.len()
}

fn ldap_entry(op: *LdapOp, i: i64) (r: *LdapEntry) {
    mut r = op.entries.get(i)
}

// The references a search got (URIs of other servers).
fn ldap_ref_count(op: *LdapOp) (r: i64) {
    mut r = op.refs.len()
}

fn ldap_ref(op: *LdapOp, i: i64) (r: [u8]) {
    mut r = op.refs.get(i)
}

// The value of an extended response (of "Who am I?": "dn:..." or "").
fn ldap_value(op: *LdapOp) (r: [u8]) {
    mut r = buf_view(&op.value)
}

// A new operation of the kind, at the end of the queue (first: in front).
fn ldap_op(c: *Ldap, kind: i64, first: bool) (r: *LdapOp) {
    let op = make(LdapOp)
    mut op.kind = kind
    mut c.msgid = c.msgid + 1
    mut op.msgid = c.msgid
    buf_init(&op.req, 128)
    buf_init(&op.text, 64)
    buf_init(&op.matched, 16)
    buf_init(&op.name, 16)
    buf_init(&op.value, 16)
    let ev: *Vec<*LdapEntry> = Vec::new()
    mut op.entries = ev
    let rv: *Vec<[u8]> = Vec::new()
    mut op.refs = rv
    if first {
        mut op.next = c.first
        mut c.first = op
        if c.last == 0 { mut c.last = op }
    } else {
        if c.last == 0 { mut c.first = op } else { mut c.last.next = op }
        mut c.last = op
    }
    // a connection that has ended opens again for it
    if c.at == LDAP_AT_CLOSED && !c.quit { mut c.at = LDAP_AT_NONE }
    mut r = op
}

// The operation fails at once (it never goes out).
fn ldap_refuse(op: *LdapOp, status: i64, why: string) (r: *LdapOp) {
    mut op.done = true
    mut op.sent = true
    mut op.status = status
    buf_str(&op.text, why)
    mut g_ldap_err = why
    mut r = op
}

// The start of an LDAPMessage of the operation: the place of its
// SEQUENCE, then the messageID.
fn ldap_msg_open(op: *LdapOp) (r: i64) {
    mut r = ber_open(&op.req, 0x30)
    ber_int(&op.req, 0x02, op.msgid)
}

// A simple bind with the name dn and the password (both "" for an
// anonymous one).
fn ldap_bind(c: *Ldap, dn: string, password: string) (r: *LdapOp) {
    let op = ldap_op(c, LDAP_OP_BIND, false)
    let b = &op.req
    let m = ldap_msg_open(op)
    let a = ber_open(b, 0x60)
    ber_int(b, 0x02, 3)
    ber_str(b, 0x04, dn)
    ber_str(b, 0x80, password)
    ber_close(b, a)
    ber_close(b, m)
    mut r = op
}

// The names of attributes with blanks or commas between them as a
// SEQUENCE of strings.
fn ldap_put_attrs(b: *Buf, attrs: [u8]) {
    let s = ber_open(b, 0x30)
    let i = 0
    while i < attrs.len {
        while i < attrs.len && (attrs[i] == ' ' || attrs[i] == ',') { mut i = i + 1 }
        let a = i
        while i < attrs.len && attrs[i] != ' ' && attrs[i] != ',' { mut i = i + 1 }
        if i > a { ber_bytes(b, 0x04, attrs[a..i]) }
    }
    ber_close(b, s)
}

// A search under base (LDAP_BASE, LDAP_ONE, LDAP_SUB) for the entries of
// the filter, with the attributes named ("" for all of them).
fn ldap_search(c: *Ldap, base: string, scope: i64, filter: string, attrs: string) (r: *LdapOp) {
    let op = ldap_op(c, LDAP_OP_SEARCH, false)
    let b = &op.req
    let m = ldap_msg_open(op)
    let a = ber_open(b, 0x63)
    ber_str(b, 0x04, base)
    ber_int(b, 0x0A, scope)
    ber_int(b, 0x0A, 0)
    ber_int(b, 0x02, c.size_limit)
    ber_int(b, 0x02, c.time_limit)
    ber_bool(b, 0x01, false)
    if ldap_filter(b, str_bytes(filter)) < 0 {
        mut r = ldap_refuse(op, -2, "the filter is not right")
        return
    }
    ldap_put_attrs(b, str_bytes(attrs))
    ber_close(b, a)
    ber_close(b, m)
    mut r = op
}

// Does the entry dn have the value of the attribute?  LDAP_COMPARE_TRUE or
// LDAP_COMPARE_FALSE.
fn ldap_compare(c: *Ldap, dn: string, attr: string, value: string) (r: *LdapOp) {
    let op = ldap_op(c, LDAP_OP_COMPARE, false)
    let b = &op.req
    let m = ldap_msg_open(op)
    let a = ber_open(b, 0x6E)
    ber_str(b, 0x04, dn)
    let v = ber_open(b, 0x30)
    ber_str(b, 0x04, attr)
    ber_str(b, 0x04, value)
    ber_close(b, v)
    ber_close(b, a)
    ber_close(b, m)
    mut r = op
}

// The attributes of e (each with its values) as a SEQUENCE.
fn ldap_put_entry_attrs(b: *Buf, e: *LdapEntry) {
    let s = ber_open(b, 0x30)
    for at in e.attrs.items() {
        let x = ber_open(b, 0x30)
        ber_bytes(b, 0x04, at.name)
        let vs = ber_open(b, 0x31)
        for v in at.vals.items() {
            ber_bytes(b, 0x04, v)
        }
        ber_close(b, vs)
        ber_close(b, x)
    }
    ber_close(b, s)
}

// A new entry (its DN and attributes).
fn ldap_add(c: *Ldap, e: *LdapEntry) (r: *LdapOp) {
    let op = ldap_op(c, LDAP_OP_ADD, false)
    let b = &op.req
    let m = ldap_msg_open(op)
    let a = ber_open(b, 0x68)
    ber_bytes(b, 0x04, e.dn)
    ldap_put_entry_attrs(b, e)
    ber_close(b, a)
    ber_close(b, m)
    mut r = op
}

// An empty list of changes.
fn ldap_mods_new() (r: *LdapMods) {
    mut r = make(LdapMods)
    let v: *Vec<LdapMod> = Vec::new()
    mut r.list = v
}

// One change more: op (LDAP_MOD_ADD, LDAP_MOD_DELETE, LDAP_MOD_REPLACE)
// of the attribute with the value ("" adds no value: a delete or a
// replace of all values).  The same op and attribute right after one
// another are one change with several values.
fn ldap_mod(m: *LdapMods, op: i64, attr: string, value: string) {
    let n = m.list.len()
    let v = str_bytes(value)
    if n > 0 {
        let last = m.list.items()[n - 1]
        if last.op == op && ldap_is(last.attr.name, attr) {
            if v.len > 0 { last.attr.vals.push(ldap_copy(v)) }
            return
        }
    }
    let vs: *Vec<[u8]> = Vec::new()
    if v.len > 0 { vs.push(ldap_copy(v)) }
    m.list.push(LdapMod { op: op, attr: LdapAttr { name: ldap_copy(str_bytes(attr)), vals: vs } })
}

fn ldap_mods_free(m: *LdapMods) {
    for x in m.list.items() {
        for v in x.attr.vals.items() {
            free(v)
        }
        x.attr.vals.free()
        free(x.attr.name)
    }
    m.list.free()
    free(m)
}

// The changes m to the entry dn.
fn ldap_modify(c: *Ldap, dn: string, m: *LdapMods) (r: *LdapOp) {
    let op = ldap_op(c, LDAP_OP_MODIFY, false)
    let b = &op.req
    let mm = ldap_msg_open(op)
    let a = ber_open(b, 0x66)
    ber_str(b, 0x04, dn)
    let s = ber_open(b, 0x30)
    for x in m.list.items() {
        let one = ber_open(b, 0x30)
        ber_int(b, 0x0A, x.op)
        let pa = ber_open(b, 0x30)
        ber_bytes(b, 0x04, x.attr.name)
        let vs = ber_open(b, 0x31)
        for v in x.attr.vals.items() {
            ber_bytes(b, 0x04, v)
        }
        ber_close(b, vs)
        ber_close(b, pa)
        ber_close(b, one)
    }
    ber_close(b, s)
    ber_close(b, a)
    ber_close(b, mm)
    mut r = op
}

// The entry dn is taken away.
fn ldap_delete(c: *Ldap, dn: string) (r: *LdapOp) {
    let op = ldap_op(c, LDAP_OP_DELETE, false)
    let m = ldap_msg_open(op)
    ber_str(&op.req, 0x4A, dn)
    ber_close(&op.req, m)
    mut r = op
}

// The entry dn gets the RDN newrdn (the old value of its RDN stays an
// attribute unless deleteold), and the parent newsuperior (0: the same).
fn ldap_rename(c: *Ldap, dn: string, newrdn: string, deleteold: bool, newsuperior: string) (r: *LdapOp) {
    let op = ldap_op(c, LDAP_OP_MODDN, false)
    let b = &op.req
    let m = ldap_msg_open(op)
    let a = ber_open(b, 0x6C)
    ber_str(b, 0x04, dn)
    ber_str(b, 0x04, newrdn)
    ber_bool(b, 0x01, deleteold)
    if newsuperior != 0 { ber_str(b, 0x80, newsuperior) }
    ber_close(b, a)
    ber_close(b, m)
    mut r = op
}

// An extended operation: the OID and a value (empty for none).
fn ldap_extended(c: *Ldap, oid: string, value: [u8]) (r: *LdapOp) {
    let op = ldap_op(c, LDAP_OP_EXTENDED, false)
    let b = &op.req
    let m = ldap_msg_open(op)
    let a = ber_open(b, 0x77)
    ber_str(b, 0x80, oid)
    if value.len > 0 { ber_bytes(b, 0x81, value) }
    ber_close(b, a)
    ber_close(b, m)
    mut r = op
}

// "Who am I?" (RFC 4532): ldap_value(op) is "dn:..." for a bound name.
fn ldap_whoami(c: *Ldap) (r: *LdapOp) {
    mut r = ldap_extended(c, LDAP_OID_WHOAMI, str_bytes(""))
}

// Unbind once nothing waits; the connection ends then.
fn ldap_unbind(c: *Ldap) {
    mut c.quit = true
}

fn ldap_op_free(op: *LdapOp) {
    buf_free(&op.req)
    buf_free(&op.text)
    buf_free(&op.matched)
    buf_free(&op.name)
    buf_free(&op.value)
    for e in op.entries.items() {
        ldap_entry_free(e)
    }
    op.entries.free()
    for x in op.refs.items() {
        free(x)
    }
    op.refs.free()
    free(op)
}

// Give the client, its operations and its socket back.
fn ldap_free(c: *Ldap) {
    let op = c.first
    while op != 0 {
        let nx = op.next
        ldap_op_free(op)
        mut op = nx
    }
    if c.io.fd >= 0 { net_close(c.io.fd) }
    if c.io.t != 0 { tls_free(c.io.t) }
    buf_free(&c.io.inb)
    buf_free(&c.io.out)
    str_free(c.host)
    free(c)
}

// Every operation that is not done fails with the code; the client stops.
fn ldap_fail(c: *Ldap, code: i64, why: string) (r: i64) {
    mut g_ldap_err = why
    let op = c.first
    while op != 0 {
        if !op.done {
            mut op.done = true
            mut op.status = code
            buf_clear(&op.text)
            buf_str(&op.text, why)
        }
        mut op = op.next
    }
    if c.io.fd >= 0 {
        net_close(c.io.fd)
        mut c.io.fd = -1
    }
    if c.io.t != 0 {
        tls_free(c.io.t)
        mut c.io.t = 0
    }
    mut c.at = LDAP_AT_CLOSED
    mut r = -1
}

// The operation that waits for its answer (sent and not done), or 0.
fn ldap_pending(c: *Ldap) (r: *LdapOp) {
    let op = c.first
    mut r = 0
    while op != 0 && r == 0 {
        if op.sent && !op.done { mut r = op }
        mut op = op.next
    }
}

// The next operation that waits to go out, or 0.
fn ldap_waiting(c: *Ldap) (r: *LdapOp) {
    let op = c.first
    mut r = 0
    while op != 0 && r == 0 {
        if !op.sent { mut r = op }
        mut op = op.next
    }
}

// The LDAPResult of a response (from x on, up to z) into op.
fn ldap_result_into(op: *LdapOp, p: [u8], x: i64, z: i64) {
    let rc = ber_at(p, x, z)
    let md = ber_at(p, rc.z, z)
    let tx = ber_at(p, md.z, z)
    if rc.tag != 0x0A || md.tag != 0x04 || tx.tag != 0x04 {
        mut op.status = LDAP_PROTOCOL_ERROR
        buf_str(&op.text, "the answer of the server is not right")
    } else {
        mut op.status = ber_num(p, rc)
        buf_add(&op.matched, ber_val(p, md))
        buf_add(&op.text, ber_val(p, tx))
        // an extended response: its name and value
        let i = tx.z
        while i < z {
            let t = ber_at(p, i, z)
            if t.tag < 0 { mut i = z } else {
                if t.tag == 0x8A { buf_add(&op.name, ber_val(p, t)) }
                if t.tag == 0x8B { buf_add(&op.value, ber_val(p, t)) }
                mut i = t.z
            }
        }
    }
    mut op.done = true
}

// The attributes of a SearchResultEntry into e.
fn ldap_read_attrs(e: *LdapEntry, p: [u8], s: BerTlv) (r: bool) {
    mut r = s.tag == 0x30
    let i = s.a
    while r && i < s.z {
        let one = ber_at(p, i, s.z)
        let nm = ber_at(p, one.a, one.z)
        let vs = ber_at(p, nm.z, one.z)
        if one.tag != 0x30 || nm.tag != 0x04 || vs.tag != 0x31 {
            mut r = false
        } else {
            let k = vs.a
            let any = false
            while r && k < vs.z {
                let v = ber_at(p, k, vs.z)
                if v.tag != 0x04 {
                    mut r = false
                } else {
                    ldap_entry_add(e, ber_val(p, nm), ber_val(p, v))
                    mut any = true
                    mut k = v.z
                }
            }
            if !any {
                // typesOnly: the name without values
                let vv: *Vec<[u8]> = Vec::new()
                e.attrs.push(LdapAttr { name: ldap_copy(ber_val(p, nm)), vals: vv })
            }
            mut i = one.z
        }
    }
}

// One whole message of the server (p).
fn ldap_message(c: *Ldap, p: [u8]) (r: i64) {
    mut r = 0
    let m = ber_at(p, 0, p.len)
    let id = ber_at(p, m.a, m.z)
    let x = ber_at(p, id.z, m.z)
    if m.tag != 0x30 || id.tag != 0x02 || x.tag < 0 {
        mut r = ldap_fail(c, -1, "the server does not speak LDAP")
        return
    }
    let msgid = ber_num(p, id)
    if msgid == 0 {
        // the notice of disconnection, or another that ends it all
        mut r = ldap_fail(c, -1, "the server ended the connection")
        return
    }
    let op = ldap_pending(c)
    if op == 0 || op.msgid != msgid { return }
    if x.tag == 0x64 {
        let dn = ber_at(p, x.a, x.z)
        let s = ber_at(p, dn.z, x.z)
        if dn.tag != 0x04 {
            mut r = ldap_fail(c, -1, "an entry of the server is not right")
            return
        }
        let e = ldap_entry_new(ber_val(p, dn))
        if !ldap_read_attrs(e, p, s) {
            ldap_entry_free(e)
            mut r = ldap_fail(c, -1, "an entry of the server is not right")
            return
        }
        op.entries.push(e)
    } else if x.tag == 0x73 {
        let i = x.a
        while i < x.z {
            let u = ber_at(p, i, x.z)
            if u.tag < 0 { mut i = x.z } else {
                op.refs.push(ldap_copy(ber_val(p, u)))
                mut i = u.z
            }
        }
    } else if x.tag == 0x61 || x.tag == 0x65 || x.tag == 0x67 || x.tag == 0x69 || x.tag == 0x6B || x.tag == 0x6D || x.tag == 0x6F || x.tag == 0x78 {
        ldap_result_into(op, p, x.a, x.z)
        if op.starttls {
            if op.status != LDAP_SUCCESS {
                mut r = ldap_fail(c, -4, "the server refused StartTLS")
            } else {
                // what came behind it in plain text is not trusted
                buf_clear(&c.io.inb)
                mut c.io.t = tls_client(c.cfg, c.host)
                if c.io.t == 0 {
                    mut r = ldap_fail(c, -3, g_tls_err)
                } else {
                    tls_push(c.io.t, c.io.fd)
                    mut c.at = LDAP_AT_TLS
                }
            }
        } else if op.kind == LDAP_OP_BIND && op.status == LDAP_SUCCESS {
            // nothing more to do
        }
    }
}

// The next operation goes out when none waits for its answer.
fn ldap_send_next(c: *Ldap) {
    if ldap_pending(c) != 0 { return }
    let op = ldap_waiting(c)
    if op == 0 {
        if c.quit && c.at == LDAP_AT_READY {
            // UnbindRequest, then the end
            let b = &c.io.out
            let m = ber_open(b, 0x30)
            mut c.msgid = c.msgid + 1
            ber_int(b, 0x02, c.msgid)
            ber_head(b, 0x42, 0)
            ber_close(b, m)
            ldap_io_flush(&c.io)
            net_close(c.io.fd)
            mut c.io.fd = -1
            mut c.at = LDAP_AT_CLOSED
        }
        return
    }
    if op.kind == LDAP_OP_BIND && !c.secure && c.mode != LDAP_PLAIN {
        // a password only over TLS
        ldap_refuse(op, -4, "no TLS: the password is not sent")
        ldap_send_next(c)
        return
    }
    buf_add(&c.io.out, buf_view(&op.req))
    mut op.sent = true
}

// The socket of a new connection to the server: 0, or -1.
fn ldap_connect(c: *Ldap) (r: i64) {
    mut r = -1
    let addrs: [NetIp] = make([NetIp], 8)
    let n = dns_lookup(c.host, 0, addrs)
    if n <= 0 {
        mut g_ldap_err = g_dns_err
    } else {
        mut c.io.fd = net_connect(&addrs[0], c.port)
        if c.io.fd < 0 {
            mut g_ldap_err = "no connection"
        } else {
            mut c.at = LDAP_AT_CONNECT
            mut r = 0
        }
    }
    free(addrs)
}

// Go on as far as it can without waiting: 0, or -1 once the connection
// has ended (ldap_closed).
fn ldap_step(c: *Ldap) (r: i64) {
    mut r = 0
    if c.at == LDAP_AT_CLOSED {
        mut r = -1
        return
    }
    if c.at == LDAP_AT_NONE {
        if ldap_waiting(c) == 0 {
            if c.quit {
                mut c.at = LDAP_AT_CLOSED
                mut r = -1
            }
            return
        }
        if ldap_connect(c) < 0 {
            mut r = ldap_fail(c, -3, g_ldap_err)
            return
        }
    }
    if c.at == LDAP_AT_CONNECT {
        if !net_wait(c.io.fd, 4, 0) { return }
        if net_connected(c.io.fd) != 0 {
            mut r = ldap_fail(c, -3, "no connection")
            return
        }
        buf_clear(&c.io.inb)
        buf_clear(&c.io.out)
        mut c.secure = false
        mut c.at = LDAP_AT_READY
        if c.mode == LDAP_TLS {
            if c.cfg != 0 { mut c.io.t = tls_client(c.cfg, c.host) }
            if c.io.t == 0 {
                mut r = ldap_fail(c, -3, "LDAP_TLS needs a TlsConfig")
                return
            }
            tls_push(c.io.t, c.io.fd)
            mut c.at = LDAP_AT_TLS
        } else if c.mode == LDAP_STARTTLS {
            if c.cfg == 0 {
                mut r = ldap_fail(c, -4, "LDAP_STARTTLS needs a TlsConfig")
                return
            }
            let op = ldap_op(c, LDAP_OP_EXTENDED, true)
            mut op.starttls = true
            let b = &op.req
            let m = ldap_msg_open(op)
            let a = ber_open(b, 0x77)
            ber_str(b, 0x80, LDAP_OID_STARTTLS)
            ber_close(b, a)
            ber_close(b, m)
        }
    }
    if c.at == LDAP_AT_TLS {
        let k = tls_recv(c.io.t, c.io.fd, &c.io.inb)
        if tls_ready(c.io.t) == 1 {
            mut c.secure = true
            mut c.at = LDAP_AT_READY
        } else if k == 0 || k == -2 {
            mut r = ldap_fail(c, -3, g_tls_err)
            return
        }
    }
    if c.at == LDAP_AT_READY {
        ldap_send_next(c)
        let k = 0
        if c.at == LDAP_AT_READY { mut k = ldap_io_read(&c.io) }
        let go = c.at == LDAP_AT_READY
        while go {
            let p = buf_view(&c.io.inb)
            let n = ldap_message_len(p, g_ldap_max)
            if n < 0 {
                mut r = ldap_fail(c, -1, "a message of the server is too long or not LDAP")
                return
            }
            if n == 0 {
                mut go = false
            } else {
                let e = ldap_message(c, p[0..n])
                if c.at != LDAP_AT_CLOSED { buf_drop(&c.io.inb, n) }
                mut go = c.at == LDAP_AT_READY
                if go { ldap_send_next(c) }
            }
        }
        if c.at == LDAP_AT_READY || c.at == LDAP_AT_TLS {
            let e = ldap_io_flush(&c.io)
            if k < 0 || e < 0 { mut r = ldap_fail(c, -1, "the connection ended") }
        }
    }
    if c.at == LDAP_AT_CLOSED { mut r = -1 }
}

// Wait up to ms milliseconds for the connection (poll; it holds the
// thread) and go on: false when the client has stopped or the time ran
// out without anything to do.
fn ldap_wait(c: *Ldap, ms: i64) (r: bool) {
    ldap_step(c)
    mut r = c.io.fd >= 0 && c.at != LDAP_AT_CLOSED
    if r {
        mut r = net_wait(c.io.fd, ldap_events(c), ms)
        ldap_step(c)
    }
}

// === The server side ===

const LDAPD_AT_READ = 0
const LDAPD_AT_TLS = 1
const LDAPD_AT_ANSWER = 2       // a request waits for the program
const LDAPD_AT_BYE = 3
const LDAPD_AT_CLOSED = 4

struct Ldapd {
    io: LdapIo,
    cfg: *TlsConfig,
    at: i64,
    secure: bool,
    implicit: bool,
    need_tls: bool,
    bound: Buf,         // the DN the connection is bound as ("" anonymous)
    // the request that waits
    op: i64,
    msgid: i64,
    msg: Buf,           // its bytes
    dn: [u8],           // views into msg
    password: [u8],
    scope: i64,
    size: i64,
    types_only: bool,
    filter: [u8],
    attrs: *Vec<[u8]>,
    cattr: [u8],
    cvalue: [u8],
    entry: *LdapEntry,  // ADD
    mods: *Vec<LdapMod>, // MODIFY
    newrdn: [u8],
    deleteold: bool,
    newsup: [u8],
    has_newsup: bool,
    oid: [u8],
    xvalue: [u8],
    sent: i64,          // entries sent for the search
    bad: i64
}

// The server side of the connection on the socket fd.  cfg: a TlsConfig
// with a certificate for StartTLS, or 0.
fn ldapd_open(fd: i64, cfg: *TlsConfig) (r: *Ldapd) {
    let s = make(Ldapd)
    mut s.io.fd = fd
    buf_init(&s.io.inb, 4096)
    buf_init(&s.io.out, 4096)
    buf_init(&s.bound, 64)
    buf_init(&s.msg, 256)
    mut s.cfg = cfg
    mut s.need_tls = cfg != 0
    let av: *Vec<[u8]> = Vec::new()
    mut s.attrs = av
    let mv: *Vec<LdapMod> = Vec::new()
    mut s.mods = mv
    mut r = s
}

// TLS from the first byte (ldaps, 636): right after ldapd_open.
fn ldapd_tls_now(s: *Ldapd) (r: i64) {
    mut r = -1
    if s.cfg != 0 && s.io.t == 0 {
        mut s.io.t = tls_new(s.cfg)
        if s.io.t != 0 {
            mut s.at = LDAPD_AT_TLS
            mut s.implicit = true
            mut r = 0
        }
    }
}

// Whether a simple bind with a password needs TLS (the default with a
// certificate).
fn ldapd_need_tls(s: *Ldapd, yes: bool) {
    mut s.need_tls = yes
}

fn ldapd_fd(s: *Ldapd) (r: i64) {
    mut r = s.io.fd
}

fn ldapd_events(s: *Ldapd) (r: i64) {
    mut r = 1
    if ldap_io_unsent(&s.io) { mut r = 4 }
}

fn ldapd_secure(s: *Ldapd) (r: bool) {
    mut r = s.secure
}

// The request that waits: its operation (LDAP_OP_...) and its parts.
fn ldapd_op(s: *Ldapd) (r: i64) {
    mut r = s.op
}

// The DN of the request: the name of a bind, the base of a search, the
// entry of a compare, add, modify, delete or rename (a view).
fn ldapd_dn(s: *Ldapd) (r: [u8]) {
    mut r = s.dn
}

fn ldapd_password(s: *Ldapd) (r: [u8]) {
    mut r = s.password
}

// The DN the connection is bound as ("" for none).
fn ldapd_bound(s: *Ldapd) (r: [u8]) {
    mut r = buf_view(&s.bound)
}

fn ldapd_scope(s: *Ldapd) (r: i64) {
    mut r = s.scope
}

// The filter of the search, in BER (ldap_match, ldap_filter_text).
fn ldapd_filter(s: *Ldapd) (r: [u8]) {
    mut r = s.filter
}

fn ldapd_size_limit(s: *Ldapd) (r: i64) {
    mut r = s.size
}

// The attribute and the value of a compare.
fn ldapd_compare_attr(s: *Ldapd) (r: [u8]) {
    mut r = s.cattr
}

fn ldapd_compare_value(s: *Ldapd) (r: [u8]) {
    mut r = s.cvalue
}

// The entry of an add (the program may keep a copy: ldap_entry_copy).
fn ldapd_entry(s: *Ldapd) (r: *LdapEntry) {
    mut r = s.entry
}

// The changes of a modify: how many, and each (op and attribute).
fn ldapd_mod_count(s: *Ldapd) (r: i64) {
    mut r = s.mods.len()
}

fn ldapd_mod(s: *Ldapd, i: i64) (r: LdapMod) {
    mut r = s.mods.get(i)
}

// A rename: the new RDN, whether the old value goes, the new parent.
fn ldapd_newrdn(s: *Ldapd) (r: [u8]) {
    mut r = s.newrdn
}

fn ldapd_deleteold(s: *Ldapd) (r: bool) {
    mut r = s.deleteold
}

fn ldapd_newsuperior(s: *Ldapd) (r: [u8], has: bool) {
    mut r = s.newsup
    mut has = s.has_newsup
    return
}

// An extended request: its OID and value.
fn ldapd_oid(s: *Ldapd) (r: [u8]) {
    mut r = s.oid
}

fn ldapd_xvalue(s: *Ldapd) (r: [u8]) {
    mut r = s.xvalue
}

// The tag of the response to the operation op.
fn ldapd_response_tag(op: i64) (r: i64) {
    mut r = 0x40 | 0x20 | (op + 1)
    if op == LDAP_OP_SEARCH { mut r = 0x65 }
    if op == LDAP_OP_EXTENDED { mut r = 0x78 }
}

// The response with the result code and the text for the request msgid
// of op.
fn ldapd_say(s: *Ldapd, op: i64, msgid: i64, code: i64, matched: [u8], text: string, xname: string, xvalue: [u8]) {
    let b = &s.io.out
    let m = ber_open(b, 0x30)
    ber_int(b, 0x02, msgid)
    let a = ber_open(b, ldapd_response_tag(op))
    ber_int(b, 0x0A, code)
    ber_bytes(b, 0x04, matched)
    ber_str(b, 0x04, text)
    if str_len(xname) > 0 { ber_str(b, 0x8A, xname) }
    if xvalue.len > 0 { ber_bytes(b, 0x8B, xvalue) }
    ber_close(b, a)
    ber_close(b, m)
}

// true when the search asked for the attribute name.
fn ldapd_wants(s: *Ldapd, name: [u8]) (r: bool) {
    let all = s.attrs.len() == 0
    mut r = false
    for a in s.attrs.items() {
        if (a.len == 1 && a[0] == '*') { mut all = true }
        if ldap_same(a, name) { mut r = true }
    }
    if all { mut r = true }
    if ldap_is(name, "userPassword") { mut r = false }
}

// An entry that the search found goes out, with the attributes it asked
// for.  false when the size limit of the request was reached (then the
// program ends with LDAP_SIZE_LIMIT_EXCEEDED).
fn ldapd_send(s: *Ldapd, e: *LdapEntry) (r: bool) {
    mut r = s.size <= 0 || s.sent < s.size
    if !r || s.at != LDAPD_AT_ANSWER || s.op != LDAP_OP_SEARCH { return }
    mut s.sent = s.sent + 1
    let b = &s.io.out
    let m = ber_open(b, 0x30)
    ber_int(b, 0x02, s.msgid)
    let a = ber_open(b, 0x64)
    ber_bytes(b, 0x04, e.dn)
    let l = ber_open(b, 0x30)
    let none = s.attrs.len() == 1 && ldap_is(s.attrs.get(0), "1.1")
    if !none {
        for at in e.attrs.items() {
            if ldapd_wants(s, at.name) {
                let x = ber_open(b, 0x30)
                ber_bytes(b, 0x04, at.name)
                let vs = ber_open(b, 0x31)
                if !s.types_only {
                    for v in at.vals.items() {
                        ber_bytes(b, 0x04, v)
                    }
                }
                ber_close(b, vs)
                ber_close(b, x)
            }
        }
    }
    ber_close(b, l)
    ber_close(b, a)
    ber_close(b, m)
}

// The answer to the request is the result code with the text: the
// request ends.  A bind that gets LDAP_SUCCESS binds the connection as
// its name.
fn ldapd_done(s: *Ldapd, code: i64, text: string) {
    if s.at != LDAPD_AT_ANSWER { return }
    if s.op == LDAP_OP_BIND {
        buf_clear(&s.bound)
        if code == LDAP_SUCCESS { buf_add(&s.bound, s.dn) }
    }
    ldapd_say(s, s.op, s.msgid, code, str_bytes(""), text, "", str_bytes(""))
    mut s.at = LDAPD_AT_READ
}

// The same with the matched DN (for LDAP_NO_SUCH_OBJECT: the part of the
// DN that is there).
fn ldapd_done_matched(s: *Ldapd, code: i64, matched: [u8], text: string) {
    if s.at != LDAPD_AT_ANSWER { return }
    ldapd_say(s, s.op, s.msgid, code, matched, text, "", str_bytes(""))
    mut s.at = LDAPD_AT_READ
}

fn ldapd_clear(s: *Ldapd) {
    for a in s.attrs.items() {
        free(a)
    }
    s.attrs.clear()
    for x in s.mods.items() {
        for v in x.attr.vals.items() {
            free(v)
        }
        x.attr.vals.free()
        free(x.attr.name)
    }
    s.mods.clear()
    if s.entry != 0 {
        ldap_entry_free(s.entry)
        mut s.entry = 0
    }
    mut s.dn = str_bytes("")
    mut s.password = str_bytes("")
    mut s.filter = str_bytes("")
    mut s.cattr = str_bytes("")
    mut s.cvalue = str_bytes("")
    mut s.newrdn = str_bytes("")
    mut s.newsup = str_bytes("")
    mut s.has_newsup = false
    mut s.oid = str_bytes("")
    mut s.xvalue = str_bytes("")
    mut s.sent = 0
    mut s.size = 0
    mut s.types_only = false
}

fn ldapd_close(s: *Ldapd) (r: i64) {
    mut r = net_close(s.io.fd)
    ldapd_clear(s)
    if s.io.t != 0 { tls_free(s.io.t) }
    buf_free(&s.io.inb)
    buf_free(&s.io.out)
    buf_free(&s.bound)
    buf_free(&s.msg)
    s.attrs.free()
    s.mods.free()
    free(s)
}

// The parts of the request x (the protocolOp) of the message p into s:
// LDAP_SUCCESS, or the code of an answer that the library gives itself.
fn ldapd_read(s: *Ldapd, p: [u8], x: BerTlv) (r: i64) {
    mut r = LDAP_SUCCESS
    let op = x.tag & 31
    mut s.op = op
    if x.tag == 0x60 {
        let v = ber_at(p, x.a, x.z)
        let n = ber_at(p, v.z, x.z)
        let au = ber_at(p, n.z, x.z)
        if v.tag != 0x02 || n.tag != 0x04 || au.tag < 0 {
            mut r = LDAP_PROTOCOL_ERROR
        } else if ber_num(p, v) != 3 {
            mut r = LDAP_PROTOCOL_ERROR
        } else if au.tag != 0x80 {
            mut r = LDAP_AUTH_METHOD_NOT_SUPPORTED
        } else {
            mut s.dn = ber_val(p, n)
            mut s.password = ber_val(p, au)
        }
    } else if x.tag == 0x63 {
        let base = ber_at(p, x.a, x.z)
        let sc = ber_at(p, base.z, x.z)
        let dr = ber_at(p, sc.z, x.z)
        let sz = ber_at(p, dr.z, x.z)
        let tl = ber_at(p, sz.z, x.z)
        let to = ber_at(p, tl.z, x.z)
        let fl = ber_at(p, to.z, x.z)
        let at = ber_at(p, fl.z, x.z)
        if base.tag != 0x04 || sc.tag != 0x0A || dr.tag != 0x0A || sz.tag != 0x02 || tl.tag != 0x02 || to.tag != 0x01 || fl.tag < 0 || at.tag != 0x30 {
            mut r = LDAP_PROTOCOL_ERROR
        } else {
            mut s.dn = ber_val(p, base)
            mut s.scope = ber_num(p, sc)
            mut s.size = ber_num(p, sz)
            mut s.types_only = to.z > to.a && p[to.a] != 0
            // the filter with its tag and length; one that cannot be read
            // as text is not right
            mut s.filter = p[to.z..fl.z]
            let ft = make(Buf)
            if ldap_filter_text(ft, s.filter, 0) < 0 { mut r = LDAP_PROTOCOL_ERROR }
            buf_free(ft)
            free(ft)
            let i = at.a
            while i < at.z {
                let one = ber_at(p, i, at.z)
                if one.tag != 0x04 {
                    mut r = LDAP_PROTOCOL_ERROR
                    mut i = at.z
                } else {
                    s.attrs.push(ldap_copy(ber_val(p, one)))
                    mut i = one.z
                }
            }
            if s.scope < 0 || s.scope > 2 { mut r = LDAP_PROTOCOL_ERROR }
        }
    } else if x.tag == 0x6E {
        let dn = ber_at(p, x.a, x.z)
        let ava = ber_at(p, dn.z, x.z)
        let a1 = ber_at(p, ava.a, ava.z)
        let a2 = ber_at(p, a1.z, ava.z)
        if dn.tag != 0x04 || ava.tag != 0x30 || a1.tag != 0x04 || a2.tag != 0x04 {
            mut r = LDAP_PROTOCOL_ERROR
        } else {
            mut s.dn = ber_val(p, dn)
            mut s.cattr = ber_val(p, a1)
            mut s.cvalue = ber_val(p, a2)
        }
    } else if x.tag == 0x68 {
        let dn = ber_at(p, x.a, x.z)
        let al = ber_at(p, dn.z, x.z)
        if dn.tag != 0x04 {
            mut r = LDAP_PROTOCOL_ERROR
        } else {
            mut s.dn = ber_val(p, dn)
            mut s.entry = ldap_entry_new(s.dn)
            if !ldap_read_attrs(s.entry, p, al) { mut r = LDAP_PROTOCOL_ERROR }
        }
    } else if x.tag == 0x66 {
        let dn = ber_at(p, x.a, x.z)
        let ch = ber_at(p, dn.z, x.z)
        if dn.tag != 0x04 || ch.tag != 0x30 {
            mut r = LDAP_PROTOCOL_ERROR
        } else {
            mut s.dn = ber_val(p, dn)
            let i = ch.a
            while i < ch.z && r == LDAP_SUCCESS {
                let one = ber_at(p, i, ch.z)
                let o = ber_at(p, one.a, one.z)
                let pa = ber_at(p, o.z, one.z)
                if one.tag != 0x30 || o.tag != 0x0A || pa.tag != 0x30 {
                    mut r = LDAP_PROTOCOL_ERROR
                } else {
                    let tmp = ldap_entry_new(str_bytes(""))
                    // one attribute in a SEQUENCE of its own
                    let b = make(Buf)
                    buf_init(b, pa.z - pa.a + 8)
                    let w = ber_open(b, 0x30)
                    buf_add(b, p[one.a..one.z][o.z - one.a..one.z - one.a])
                    ber_close(b, w)
                    let bv = buf_view(b)
                    let t = ber_at(bv, 0, bv.len)
                    if !ldap_read_attrs(tmp, bv, t) || tmp.attrs.len() != 1 {
                        mut r = LDAP_PROTOCOL_ERROR
                    } else {
                        let at = tmp.attrs.get(0)
                        let vs: *Vec<[u8]> = Vec::new()
                        for v in at.vals.items() {
                            vs.push(ldap_copy(v))
                        }
                        s.mods.push(LdapMod { op: ber_num(p, o), attr: LdapAttr { name: ldap_copy(at.name), vals: vs } })
                    }
                    ldap_entry_free(tmp)
                    buf_free(b)
                    free(b)
                    mut i = one.z
                }
            }
        }
    } else if x.tag == 0x4A {
        mut s.dn = ber_val(p, x)
    } else if x.tag == 0x6C {
        let dn = ber_at(p, x.a, x.z)
        let nr = ber_at(p, dn.z, x.z)
        let dl = ber_at(p, nr.z, x.z)
        if dn.tag != 0x04 || nr.tag != 0x04 || dl.tag != 0x01 {
            mut r = LDAP_PROTOCOL_ERROR
        } else {
            mut s.dn = ber_val(p, dn)
            mut s.newrdn = ber_val(p, nr)
            mut s.deleteold = dl.z > dl.a && p[dl.a] != 0
            let ns = ber_at(p, dl.z, x.z)
            if ns.tag == 0x80 {
                mut s.newsup = ber_val(p, ns)
                mut s.has_newsup = true
            }
        }
    } else if x.tag == 0x77 {
        let o = ber_at(p, x.a, x.z)
        if o.tag != 0x80 {
            mut r = LDAP_PROTOCOL_ERROR
        } else {
            mut s.oid = ber_val(p, o)
            let v = ber_at(p, o.z, x.z)
            if v.tag == 0x81 { mut s.xvalue = ber_val(p, v) }
        }
    } else {
        mut r = LDAP_PROTOCOL_ERROR
    }
}

// One whole message of the client (s.msg): LDAPD_REQUEST when the program
// answers it, LDAPD_MORE when the library did.
fn ldapd_message(s: *Ldapd) (r: i64) {
    mut r = LDAPD_MORE
    ldapd_clear(s)
    let p = buf_view(&s.msg)
    let m = ber_at(p, 0, p.len)
    let id = ber_at(p, m.a, m.z)
    let x = ber_at(p, id.z, m.z)
    if m.tag != 0x30 || id.tag != 0x02 || x.tag < 0 {
        // the notice of disconnection, and the end
        ldapd_say(s, 23, 0, LDAP_PROTOCOL_ERROR, str_bytes(""), "this is not LDAP", "1.3.6.1.4.1.1466.20036", str_bytes(""))
        mut s.at = LDAPD_AT_BYE
        return
    }
    mut s.msgid = ber_num(p, id)
    let op = x.tag & 31
    // controls: a critical one cannot be done here
    let critical = false
    let ctl = ber_at(p, x.z, m.z)
    if ctl.tag == 0xA0 {
        let i = ctl.a
        while i < ctl.z {
            let one = ber_at(p, i, ctl.z)
            if one.tag != 0x30 { mut i = ctl.z } else {
                let t = ber_at(p, one.a, one.z)
                let c = ber_at(p, t.z, one.z)
                if c.tag == 0x01 && c.z > c.a && p[c.a] != 0 { mut critical = true }
                mut i = one.z
            }
        }
    }
    if x.tag == 0x42 {
        // UnbindRequest: the end, with no answer
        mut s.at = LDAPD_AT_CLOSED
        return
    }
    if x.tag == 0x50 {
        // AbandonRequest: no answer (every request is answered at once)
        return
    }
    let e = ldapd_read(s, p, x)
    mut s.at = LDAPD_AT_ANSWER
    if critical {
        ldapd_done(s, LDAP_UNAVAILABLE_CRITICAL_EXTENSION, "a critical control that this server does not know")
    } else if e != LDAP_SUCCESS {
        ldapd_done(s, e, "the request is not right")
        if e == LDAP_PROTOCOL_ERROR { mut s.bad = s.bad + 1 }
    } else if op == LDAP_OP_BIND && s.dn.len == 0 && s.password.len == 0 {
        // anonymous
        ldapd_done(s, LDAP_SUCCESS, "")
    } else if op == LDAP_OP_BIND && s.password.len == 0 {
        // an unauthenticated bind (RFC 4513, 5.1.2)
        ldapd_done(s, LDAP_UNWILLING, "a bind with a name needs a password")
    } else if op == LDAP_OP_BIND && s.need_tls && !s.secure {
        ldapd_done(s, LDAP_CONFIDENTIALITY_REQUIRED, "a password only over TLS")
    } else if op == LDAP_OP_EXTENDED && ldap_is(s.oid, LDAP_OID_STARTTLS) {
        if s.cfg == 0 || s.secure || s.io.t != 0 {
            ldapd_done(s, LDAP_PROTOCOL_ERROR, "no StartTLS now")
        } else {
            ldapd_say(s, op, s.msgid, LDAP_SUCCESS, str_bytes(""), "", LDAP_OID_STARTTLS, str_bytes(""))
            mut s.at = LDAPD_AT_TLS
        }
    } else if op == LDAP_OP_EXTENDED && ldap_is(s.oid, LDAP_OID_WHOAMI) {
        let b = make(Buf)
        buf_init(b, 64)
        if buf_len(&s.bound) > 0 {
            buf_str(b, "dn:")
            buf_add(b, buf_view(&s.bound))
        }
        ldapd_say(s, op, s.msgid, LDAP_SUCCESS, str_bytes(""), "", "", buf_view(b))
        mut s.at = LDAPD_AT_READ
        buf_free(b)
        free(b)
    } else {
        mut r = LDAPD_REQUEST
    }
}

// Go on as far as it can without waiting.  LDAPD_REQUEST: a request waits
// for the program (ldapd_op ...; ldapd_send, ldapd_done); LDAPD_CLOSED:
// the connection has ended (ldapd_close); LDAPD_MORE: wait for the socket.
fn ldapd_step(s: *Ldapd) (r: i64) {
    mut r = LDAPD_MORE
    if s.at == LDAPD_AT_CLOSED {
        mut r = LDAPD_CLOSED
        return
    }
    if s.at == LDAPD_AT_TLS {
        // the answer to StartTLS goes out in plain text first
        if s.io.t == 0 {
            ldap_io_flush(&s.io)
            if buf_len(&s.io.out) == 0 {
                mut s.io.t = tls_new(s.cfg)
                buf_clear(&s.io.inb)
            }
        }
        if s.io.t != 0 {
            let k = tls_recv(s.io.t, s.io.fd, &s.io.inb)
            if tls_ready(s.io.t) == 1 {
                mut s.secure = true
                mut s.at = LDAPD_AT_READ
            } else if k == 0 || k == -2 {
                mut s.at = LDAPD_AT_CLOSED
                mut r = LDAPD_CLOSED
                return
            }
        }
    }
    if s.at == LDAPD_AT_READ || s.at == LDAPD_AT_BYE {
        let k = 0
        if s.at == LDAPD_AT_READ { mut k = ldap_io_read(&s.io) }
        let go = s.at == LDAPD_AT_READ
        while go {
            let p = buf_view(&s.io.inb)
            let n = ldap_message_len(p, g_ldap_max)
            if n < 0 {
                ldapd_say(s, 23, 0, LDAP_PROTOCOL_ERROR, str_bytes(""), "this is not LDAP, or too long", "1.3.6.1.4.1.1466.20036", str_bytes(""))
                mut s.at = LDAPD_AT_BYE
                mut go = false
            } else if n == 0 {
                mut go = false
            } else {
                buf_clear(&s.msg)
                buf_add(&s.msg, p[0..n])
                buf_drop(&s.io.inb, n)
                mut r = ldapd_message(s)
                mut go = s.at == LDAPD_AT_READ
            }
        }
        if s.bad > 20 && s.at != LDAPD_AT_CLOSED {
            mut s.at = LDAPD_AT_BYE
        }
        let e = ldap_io_flush(&s.io)
        if s.at == LDAPD_AT_BYE && !ldap_io_unsent(&s.io) { mut s.at = LDAPD_AT_CLOSED }
        if (k < 0 || e < 0) && r != LDAPD_REQUEST { mut s.at = LDAPD_AT_CLOSED }
    } else if s.at == LDAPD_AT_ANSWER {
        ldap_io_flush(&s.io)
    }
    if s.at == LDAPD_AT_CLOSED {
        mut r = LDAPD_CLOSED
        ldap_io_flush(&s.io)
    }
}

// === A directory in memory ===

struct LdapDir {
    entries: *Vec<*LdapEntry>,
    keys: *Vec<[u8]>,       // the normalized DN of each entry
    admin: [u8],            // the normalized DN that may change it, empty for none
    admin_pass: [u8],
    max: i64                // the most entries of a search (0: no limit)
}

// An empty directory.
fn ldap_dir_new() (r: *LdapDir) {
    mut r = make(LdapDir)
    let e: *Vec<*LdapEntry> = Vec::new()
    mut r.entries = e
    let k: *Vec<[u8]> = Vec::new()
    mut r.keys = k
    mut r.admin = make([u8], 0)
    mut r.admin_pass = make([u8], 0)
    mut r.max = 500
}

// The place of the entry dn, or -1.
fn ldap_dir_find(d: *LdapDir, dn: [u8]) (r: i64) {
    let k = ldap_dn_key(dn)
    mut r = -1
    let ks = d.keys.items()
    let i = 0
    while r < 0 && i < ks.len {
        if ldap_same(ks[i], k) { mut r = i }
        mut i = i + 1
    }
    free(k)
}

// The entry e (the directory keeps it) is added: LDAP_SUCCESS,
// LDAP_ALREADY_EXISTS, or LDAP_NO_SUCH_OBJECT when its parent is not there
// (an entry whose parent is not there may be added while the directory has
// no entry under that suffix: the first one of a tree).
fn ldap_dir_add(d: *LdapDir, e: *LdapEntry) (r: i64) {
    mut r = LDAP_SUCCESS
    let k = ldap_dn_key(e.dn)
    if k.len == 0 || ldap_dir_find(d, e.dn) >= 0 {
        mut r = LDAP_ALREADY_EXISTS
        if k.len == 0 { mut r = LDAP_INVALID_DN_SYNTAX }
        free(k)
        return
    }
    let p = ldap_dn_parent_at(k)
    if p < k.len {
        let parent = k[p..k.len]
        let found = false
        let under = false
        for x in d.keys.items() {
            if ldap_same(x, parent) { mut found = true }
            if ldap_dn_in(parent, x, LDAP_SUB) { mut under = true }
        }
        if !found && under {
            mut r = LDAP_NO_SUCH_OBJECT
            free(k)
            return
        }
    }
    d.entries.push(e)
    d.keys.push(k)
}

// The entries of the LDIF text, as a new directory, or 0 (g_ldap_err).
fn ldap_dir_ldif(t: [u8]) (r: *LdapDir) {
    mut r = 0
    let v = ldap_ldif_parse(t)
    if v == 0 { return }
    mut r = ldap_dir_new()
    for e in v.items() {
        if ldap_dir_add(r, e) != LDAP_SUCCESS {
            mut g_ldap_err = "an entry of the LDIF is there twice, or its parent is not"
            ldap_entry_free(e)
        }
    }
    v.free()
}

// The directory of the LDIF file at path, or 0.
fn ldap_dir_load(path: string) (r: *LdapDir) {
    let t = os_read_file(path)
    mut r = 0
    if g_os_err < 0 {
        mut g_ldap_err = "the LDIF file cannot be read"
    } else {
        mut r = ldap_dir_ldif(t)
    }
    free(t)
}

// The directory as LDIF into the file at path (beside it, then a rename):
// 0, or the error.
fn ldap_dir_save(d: *LdapDir, path: string) (r: i64) {
    let b = make(Buf)
    buf_init(b, 4096)
    buf_str(b, "version: 1\n\n")
    for e in d.entries.items() {
        ldap_ldif_put(b, e)
    }
    let tmp = str_cat(path, ".new")
    mut r = os_write_file(tmp, buf_view(b))
    if r >= 0 { mut r = os_rename(tmp, path) }
    if r < 0 { os_remove(tmp) }
    str_free(tmp)
    buf_free(b)
    free(b)
}

// The name and password of the one who may change the directory.
fn ldap_dir_admin(d: *LdapDir, dn: string, password: string) {
    free(d.admin)
    free(d.admin_pass)
    mut d.admin = ldap_dn_key(str_bytes(dn))
    mut d.admin_pass = ldap_copy(str_bytes(password))
}

fn ldap_dir_free(d: *LdapDir) {
    for e in d.entries.items() {
        ldap_entry_free(e)
    }
    for k in d.keys.items() {
        free(k)
    }
    d.entries.free()
    d.keys.free()
    free(d.admin)
    free(d.admin_pass)
    free(d)
}

// The places of the entries under base (scope) that match the filter (BER),
// in the order of the directory: a new list.
fn ldap_dir_search(d: *LdapDir, base: [u8], scope: i64, filter: [u8]) (r: *Vec<i64>) {
    let v: *Vec<i64> = Vec::new()
    mut r = v
    let bk = ldap_dn_key(base)
    let ks = d.keys.items()
    let es = d.entries.items()
    for i in 0..ks.len {
        if ldap_dn_in(ks[i], bk, scope) && ldap_match(es[i], filter) { v.push(i) }
    }
    free(bk)
}

// The longest part of dn that is an entry (the matched DN of a
// NO_SUCH_OBJECT): a view of dn, empty for none.
fn ldap_dir_matched(d: *LdapDir, dn: [u8]) (r: [u8]) {
    mut r = dn[0..0]
    let at = 0
    while at < dn.len && r.len == 0 {
        let p = at + ldap_dn_parent_at(dn[at..dn.len])
        if p >= dn.len { mut at = dn.len } else {
            if ldap_dir_find(d, dn[p..dn.len]) >= 0 { mut r = dn[p..dn.len] }
            mut at = p
        }
    }
}

// true when the connection of s is bound as the administrator.
fn ldap_dir_is_admin(d: *LdapDir, s: *Ldapd) (r: bool) {
    let k = ldap_dn_key(ldapd_bound(s))
    mut r = d.admin.len > 0 && ldap_same(k, d.admin)
    free(k)
}

// The root DSE: what the server is.
fn ldap_dir_root(d: *LdapDir) (r: *LdapEntry) {
    mut r = ldap_entry_new(str_bytes(""))
    ldap_entry_str(r, "objectClass", "top")
    for i in 0..d.keys.len() {
        let k = d.keys.get(i)
        let p = ldap_dn_parent_at(k)
        let top = p >= k.len || ldap_dir_find(d, k[p..k.len]) < 0
        if top { ldap_entry_add(r, str_bytes("namingContexts"), d.entries.get(i).dn) }
    }
    ldap_entry_str(r, "supportedLDAPVersion", "3")
    ldap_entry_str(r, "supportedExtension", LDAP_OID_STARTTLS)
    ldap_entry_str(r, "supportedExtension", LDAP_OID_WHOAMI)
    ldap_entry_str(r, "vendorName", "alang")
}

// A modify of the entry i by the changes of s: LDAP_SUCCESS or the code.
fn ldap_dir_modify(d: *LdapDir, i: i64, s: *Ldapd) (r: i64) {
    mut r = LDAP_SUCCESS
    // the changes go to a copy, which takes the place of the entry when
    // all of them could be made
    let e = ldap_entry_copy(d.entries.get(i))
    for m in s.mods.items() {
        if r == LDAP_SUCCESS {
            let name = m.attr.name
            if m.op == LDAP_MOD_ADD {
                for v in m.attr.vals.items() {
                    if ldap_match_values(e, name, 0xA3, v) == 1 {
                        mut r = LDAP_TYPE_OR_VALUE_EXISTS
                    } else {
                        ldap_entry_add(e, name, v)
                    }
                }
            } else if m.op == LDAP_MOD_DELETE {
                let at = ldap_attr_at(e, name)
                if at < 0 {
                    mut r = LDAP_NO_SUCH_ATTRIBUTE
                } else if m.attr.vals.len() == 0 {
                    ldap_entry_drop(e, name)
                } else {
                    for v in m.attr.vals.items() {
                        let vs = e.attrs.items()[ldap_attr_at(e, name)].vals
                        let found = -1
                        let pv = make(Buf)
                        let pw = make(Buf)
                        buf_init(pv, 64)
                        buf_init(pw, 64)
                        ldap_prep(pw, name, v)
                        for k in 0..vs.len() {
                            buf_clear(pv)
                            ldap_prep(pv, name, vs.get(k))
                            if found < 0 && ldap_order(buf_view(pv), buf_view(pw)) == 0 && ldap_same(buf_view(pv), buf_view(pw)) { mut found = k }
                        }
                        buf_free(pv)
                        buf_free(pw)
                        free(pv)
                        free(pw)
                        if found < 0 {
                            mut r = LDAP_NO_SUCH_ATTRIBUTE
                        } else {
                            free(vs.remove(found))
                            if vs.len() == 0 { ldap_entry_drop(e, name) }
                        }
                    }
                }
            } else if m.op == LDAP_MOD_REPLACE {
                ldap_entry_drop(e, name)
                for v in m.attr.vals.items() {
                    ldap_entry_add(e, name, v)
                }
            } else {
                mut r = LDAP_PROTOCOL_ERROR
            }
        }
    }
    if r == LDAP_SUCCESS {
        ldap_entry_free(d.entries.get(i))
        d.entries.set(i, e)
    } else {
        ldap_entry_free(e)
    }
}

// A rename of the entry i (newrdn, deleteold, newsuperior of s).
fn ldap_dir_rename(d: *LdapDir, i: i64, s: *Ldapd) (r: i64) {
    mut r = LDAP_SUCCESS
    let k = d.keys.get(i)
    // an entry with entries under it does not move here
    for x in d.keys.items() {
        if x.len > k.len && ldap_dn_in(x, k, LDAP_SUB) { mut r = LDAP_NOT_ALLOWED_ON_NONLEAF }
    }
    if r != LDAP_SUCCESS { return }
    let e = d.entries.get(i)
    let rdn = s.newrdn
    let eq = 0
    while eq < rdn.len && rdn[eq] != '=' { mut eq = eq + 1 }
    if eq == 0 || eq >= rdn.len - 1 {
        mut r = LDAP_INVALID_DN_SYNTAX
        return
    }
    let b = make(Buf)
    buf_init(b, 128)
    buf_add(b, rdn)
    let (sup, has) = ldapd_newsuperior(s)
    let pk = ldap_dn_parent_at(e.dn)
    if has {
        if sup.len > 0 {
            buf_byte(b, ',')
            buf_add(b, sup)
        }
    } else if pk < e.dn.len {
        buf_byte(b, ',')
        buf_add(b, e.dn[pk..e.dn.len])
    }
    let nd = buf_view(b)
    let j = ldap_dir_find(d, nd)
    if j >= 0 && j != i {
        mut r = LDAP_ALREADY_EXISTS
    } else if has && sup.len > 0 && ldap_dir_find(d, sup) < 0 {
        mut r = LDAP_NO_SUCH_OBJECT
    } else {
        // the value of the new RDN becomes a value of its attribute, the
        // old one goes with deleteold
        let oldrdn = e.dn[0..pk]
        if oldrdn.len > 0 && oldrdn[oldrdn.len - 1] == ',' { mut oldrdn = oldrdn[0..oldrdn.len - 1] }
        let oe = 0
        while oe < oldrdn.len && oldrdn[oe] != '=' { mut oe = oe + 1 }
        if s.deleteold && oe < oldrdn.len {
            let name = oldrdn[0..oe]
            let at = ldap_attr_at(e, name)
            if at >= 0 {
                let vs = e.attrs.items()[at].vals
                let k2 = 0
                while k2 < vs.len() {
                    if ldap_same(vs.get(k2), oldrdn[oe + 1..oldrdn.len]) { free(vs.remove(k2)) } else { mut k2 = k2 + 1 }
                }
                if vs.len() == 0 { ldap_entry_drop(e, name) }
            }
        }
        if ldap_match_values(e, rdn[0..eq], 0xA3, rdn[eq + 1..rdn.len]) != 1 { ldap_entry_add(e, rdn[0..eq], rdn[eq + 1..rdn.len]) }
        free(e.dn)
        mut e.dn = ldap_copy(nd)
        free(k)
        d.keys.set(i, ldap_dn_key(nd))
    }
    buf_free(b)
    free(b)
}

// The request that waits at s is answered from the directory: binds
// (userPassword, ldap_password_check, and the administrator), searches,
// compares, and adds, modifies, deletes and renames by the administrator.
fn ldap_dir_answer(d: *LdapDir, s: *Ldapd) {
    let op = ldapd_op(s)
    let dn = ldapd_dn(s)
    if op == LDAP_OP_BIND {
        let k = ldap_dn_key(dn)
        let ok = false
        if d.admin.len > 0 && ldap_same(k, d.admin) {
            mut ok = public(ldap_same_ct(ldapd_password(s), d.admin_pass))
        } else {
            let i = ldap_dir_find(d, dn)
            if i >= 0 {
                let e = d.entries.get(i)
                for n in 0..ldap_entry_count(e, "userPassword") {
                    if ldap_password_check(ldap_entry_value(e, "userPassword", n), ldapd_password(s)) { mut ok = true }
                }
            }
        }
        free(k)
        if ok { ldapd_done(s, LDAP_SUCCESS, "") } else { ldapd_done(s, LDAP_INVALID_CREDENTIALS, "") }
    } else if op == LDAP_OP_SEARCH {
        if dn.len == 0 && ldapd_scope(s) == LDAP_BASE {
            let root = ldap_dir_root(d)
            if ldap_match(root, ldapd_filter(s)) { ldapd_send(s, root) }
            ldap_entry_free(root)
            ldapd_done(s, LDAP_SUCCESS, "")
        } else if dn.len > 0 && ldap_dir_find(d, dn) < 0 {
            ldapd_done_matched(s, LDAP_NO_SUCH_OBJECT, ldap_dir_matched(d, dn), "no such entry")
        } else {
            let found = ldap_dir_search(d, dn, ldapd_scope(s), ldapd_filter(s))
            let code = LDAP_SUCCESS
            let k = 0
            for i in found.items() {
                if code == LDAP_SUCCESS {
                    if (d.max > 0 && k >= d.max) || !ldapd_send(s, d.entries.get(i)) {
                        mut code = LDAP_SIZE_LIMIT_EXCEEDED
                    }
                    mut k = k + 1
                }
            }
            found.free()
            ldapd_done(s, code, "")
        }
    } else if op == LDAP_OP_COMPARE {
        let i = ldap_dir_find(d, dn)
        if i < 0 {
            ldapd_done_matched(s, LDAP_NO_SUCH_OBJECT, ldap_dir_matched(d, dn), "no such entry")
        } else if ldap_is(ldapd_compare_attr(s), "userPassword") {
            ldapd_done(s, LDAP_INSUFFICIENT_ACCESS, "passwords are not compared")
        } else {
            let m = ldap_match_values(d.entries.get(i), ldapd_compare_attr(s), 0xA3, ldapd_compare_value(s))
            if m == 1 {
                ldapd_done(s, LDAP_COMPARE_TRUE, "")
            } else if ldap_attr_at(d.entries.get(i), ldapd_compare_attr(s)) >= 0 {
                ldapd_done(s, LDAP_COMPARE_FALSE, "")
            } else {
                ldapd_done(s, LDAP_NO_SUCH_ATTRIBUTE, "")
            }
        }
    } else if op == LDAP_OP_ADD || op == LDAP_OP_MODIFY || op == LDAP_OP_DELETE || op == LDAP_OP_MODDN {
        if !ldap_dir_is_admin(d, s) {
            ldapd_done(s, LDAP_INSUFFICIENT_ACCESS, "only the administrator changes this directory")
        } else if op == LDAP_OP_ADD {
            let e = ldap_entry_copy(ldapd_entry(s))
            let code = ldap_dir_add(d, e)
            if code != LDAP_SUCCESS { ldap_entry_free(e) }
            ldapd_done(s, code, "")
        } else {
            let i = ldap_dir_find(d, dn)
            if i < 0 {
                ldapd_done_matched(s, LDAP_NO_SUCH_OBJECT, ldap_dir_matched(d, dn), "no such entry")
            } else if op == LDAP_OP_MODIFY {
                ldapd_done(s, ldap_dir_modify(d, i, s), "")
            } else if op == LDAP_OP_MODDN {
                ldapd_done(s, ldap_dir_rename(d, i, s), "")
            } else {
                let k = d.keys.get(i)
                let leaf = true
                for x in d.keys.items() {
                    if x.len > k.len && ldap_dn_in(x, k, LDAP_SUB) { mut leaf = false }
                }
                if !leaf {
                    ldapd_done(s, LDAP_NOT_ALLOWED_ON_NONLEAF, "the entry has entries under it")
                } else {
                    ldap_entry_free(d.entries.remove(i))
                    free(d.keys.remove(i))
                    ldapd_done(s, LDAP_SUCCESS, "")
                }
            }
        }
    } else {
        ldapd_done(s, LDAP_PROTOCOL_ERROR, "this server does not know that operation")
    }
}
