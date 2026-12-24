// lib/mail.al: the header of a mail (RFC 5322): its fields as they are
// written, their values unfolded, and the addresses in them; and the
// words of the results of the checks of mail (RFC 8601), for lib/spf.al,
// lib/dkim.al and lib/dmarc.al.
//
//   import "lib/mail.al"
//
//   let h: *MailHead = mail_head(msg, 1000)    // at most 1000 fields
//   let i: i64 = mail_find(h, "from", 0)       // the first From field, or -1
//   if i >= 0 {
//       let f: MailField = h.fields[i]         // f.name, f.value, f.raw
//       let addrs: [MailAddr] = make([MailAddr], 8)
//       let n: i64 = mail_addrs(f.value, addrs)   // -1: not addresses
//       // addrs[0].name, addrs[0].local, addrs[0].domain
//       mail_addrs_free(addrs, n)
//   }
//   let body: [u8] = msg[h.body..msg.len]
//   mail_head_free(h)
//
// A field is a view into the message: its name as written, its value (what
// follows the colon, with the ends of lines of its folds) and its raw bytes
// (the name, the colon and the value, without the end of its last line).
// The lines may end in CR LF or in LF alone.  The header ends at the first
// empty line, where the body starts; a message without one is all header.
// A line of the header that is neither a field nor the fold of one
// ("From " of a mailbox file, or a line without a colon) is passed over
// and counted in h.bad.  The fields beyond the limit are passed over too
// and counted in h.more.
//
// mail_addrs reads an address-list (the value of From, To, Cc, Reply-To,
// Sender) with the obsolete forms that RFC 5322 asks a reader to take:
// display names, angle addresses with routes, groups, comments (which are
// left out), quoted strings and quoted local parts, domain literals, and
// bytes of UTF-8 (RFC 6532).  An address gets a name (the display name,
// quoted strings without their quotes, words with one space between; the
// encoded words of RFC 2047 are left as they are: lib/mime.al reads
// them), a local part (unquoted) and a domain (as written, a domain
// literal with its brackets), each a slice of its own, and the number of
// the group it is in (0 for none).  The list is -1 when a part of it is no
// address; an empty group gives no address.  mail_addr_put writes an
// address back, quoting what needs it.
//
// Import it as import "lib/mail.al" (it imports lib/buf.al).

import "lib/buf.al"

// === Results of checks (RFC 8601) ===

const AUTH_NONE = 0         // nothing to check (no record, no signature)
const AUTH_PASS = 1
const AUTH_FAIL = 2
const AUTH_SOFTFAIL = 3     // SPF: "~"
const AUTH_NEUTRAL = 4      // SPF: "?"
const AUTH_TEMPERROR = 5    // no answer now: try again later
const AUTH_PERMERROR = 6    // a record or a signature that is wrong
const AUTH_POLICY = 7       // DKIM: right, but refused by a rule of the checker

// The word of the result r in an Authentication-Results field.
fn auth_word(r: i64) (w: string) {
    mut w = "none"
    if r == AUTH_PASS {
        mut w = "pass"
    } else if r == AUTH_FAIL {
        mut w = "fail"
    } else if r == AUTH_SOFTFAIL {
        mut w = "softfail"
    } else if r == AUTH_NEUTRAL {
        mut w = "neutral"
    } else if r == AUTH_TEMPERROR {
        mut w = "temperror"
    } else if r == AUTH_PERMERROR {
        mut w = "permerror"
    } else if r == AUTH_POLICY {
        mut w = "policy"
    }
}

// === Fields ===

struct MailField {
    name: [u8],     // the name, as written
    value: [u8],    // after the colon, folds and all
    raw: [u8]       // the whole field without the end of its last line
}

struct MailHead {
    fields: [MailField],
    count: i64,     // how many fields there are in fields
    body: i64,      // where the body starts in the message (msg.len for none)
    bad: i64,       // lines that were no field, passed over
    more: i64       // fields beyond the limit, passed over
}

// The byte c in lower case.
fn mail_lower(c: i64) (r: i64) {
    mut r = c
    if c >= 'A' && c <= 'Z' { mut r = c + 32 }
}

// true for space and tab (WSP).
fn mail_wsp(c: i64) (r: bool) {
    mut r = c == ' ' || c == '\t'
}

// true when the bytes a are the text s in any case.
fn mail_is(a: [u8], s: string) (r: bool) {
    mut r = a.len == str_len(s)
    let i: i64 = 0
    while r && i < a.len {
        if mail_lower(a[i]) != mail_lower(str_at(s, i)) { mut r = false }
        mut i = i + 1
    }
}

// true when the bytes a and b are the same in any case (ASCII).
fn mail_same(a: [u8], b: [u8]) (r: bool) {
    mut r = a.len == b.len
    let i: i64 = 0
    while r && i < a.len {
        if mail_lower(a[i]) != mail_lower(b[i]) { mut r = false }
        mut i = i + 1
    }
}

// The bytes of the text s, a view.
fn mail_text(s: string) (r: [u8]) {
    mut r = view([u8], s, str_len(s))
}

// Where the line that starts at i ends in m (at its CR LF or LF, or m.len),
// and g_mail_next where the next one starts.
fn mail_line_end(m: [u8], i: i64) (r: i64) {
    let e: i64 = i
    while e < m.len && m[e] != '\n' {
        mut e = e + 1
    }
    mut g_mail_next = e
    if e < m.len { mut g_mail_next = e + 1 }
    if e > i && e < m.len && m[e - 1] == '\r' { mut e = e - 1 }
    if e == m.len && e > i && m[e - 1] == '\r' { mut e = e - 1 }
    mut r = e
}

let g_mail_next: i64 = 0

// The header of the message msg, at most max fields: a new MailHead that
// mail_head_free gives back.
fn mail_head(msg: [u8], max: i64) (r: *MailHead) {
    let h = make(MailHead)
    // room for the lines that start a field, at most max
    let lines: i64 = 0
    let j: i64 = 0
    let counting: bool = true
    while counting && j < msg.len {
        let e: i64 = mail_line_end(msg, j)
        if e == j {
            mut counting = false
        } else {
            if !mail_wsp(msg[j]) { mut lines = lines + 1 }
            mut j = g_mail_next
        }
    }
    let cap: i64 = max
    if lines < cap { mut cap = lines }
    if cap < 1 { mut cap = 1 }
    mut h.fields = make([MailField], cap)
    mut h.count = 0
    mut h.bad = 0
    mut h.more = 0
    mut h.body = msg.len
    let i: i64 = 0
    let go: bool = true
    while go && i < msg.len {
        let e: i64 = mail_line_end(msg, i)
        let next: i64 = g_mail_next
        if e == i {
            // the empty line: the body follows
            mut h.body = next
            mut go = false
        } else if mail_wsp(msg[i]) {
            // a fold whose field was passed over
            mut h.bad = h.bad + 1
            mut i = next
        } else {
            // the name: printable characters up to the colon
            let c: i64 = i
            while c < e && msg[c] != ':' && msg[c] > ' ' && msg[c] < 127 {
                mut c = c + 1
            }
            // obsolete: spaces before the colon
            let k: i64 = c
            while k < e && mail_wsp(msg[k]) {
                mut k = k + 1
            }
            // the lines of its folds
            let fe: i64 = e
            let fnext: i64 = next
            let more: bool = true
            while more && fnext < msg.len && mail_wsp(msg[fnext]) {
                let e2: i64 = mail_line_end(msg, fnext)
                if e2 == fnext {
                    mut more = false
                } else {
                    // a line of white space alone still folds
                    mut fe = e2
                    mut fnext = g_mail_next
                }
            }
            if k < e && msg[k] == ':' && c > i {
                if h.count < cap {
                    mut h.fields[h.count] = MailField { name: msg[i..c], value: msg[k + 1..fe], raw: msg[i..fe] }
                    mut h.count = h.count + 1
                } else {
                    mut h.more = h.more + 1
                }
            } else {
                mut h.bad = h.bad + 1
            }
            mut i = fnext
        }
    }
    mut r = h
}

fn mail_head_free(h: *MailHead) {
    free(h.fields)
    free(h)
}

// How many fields of the name (any case) the header has.
fn mail_count(h: *MailHead, name: string) (r: i64) {
    mut r = 0
    for i in 0..h.count {
        if mail_is(h.fields[i].name, name) { mut r = r + 1 }
    }
}

// The place in h.fields of the field of the name (any case) that is the
// k-th of that name from the top (0 the first), or -1.
fn mail_find(h: *MailHead, name: string, k: i64) (r: i64) {
    mut r = 0 - 1
    let seen: i64 = 0
    let i: i64 = 0
    while r < 0 && i < h.count {
        if mail_is(h.fields[i].name, name) {
            if seen == k { mut r = i }
            mut seen = seen + 1
        }
        mut i = i + 1
    }
}

// The value v unfolded at the end of b: the ends of lines left out, the
// white space at its start and its end too.  1, or 0 without memory.
fn mail_unfold(b: *Buf, v: [u8]) (r: i64) {
    let s: i64 = 0
    while s < v.len && (mail_wsp(v[s]) || v[s] == '\r' || v[s] == '\n') {
        mut s = s + 1
    }
    let e: i64 = v.len
    while e > s && (mail_wsp(v[e - 1]) || v[e - 1] == '\r' || v[e - 1] == '\n') {
        mut e = e - 1
    }
    mut r = buf_room(b, e - s)
    if r == 0 { return }
    for i in s..e {
        if v[i] != '\r' && v[i] != '\n' { mut r = buf_byte(b, v[i]) }
    }
    mut r = 1
}

// The message m with every line ending in CR LF: m itself when it does
// already (g_mail_copy false), else a new copy (g_mail_copy true) that the
// caller gives back with free.
fn mail_crlf(m: [u8]) (r: [u8]) {
    let bare: i64 = 0
    for i in 0..m.len {
        if m[i] == '\n' && (i == 0 || m[i - 1] != '\r') { mut bare = bare + 1 }
    }
    mut g_mail_copy = false
    mut r = m
    if bare == 0 { return }
    mut g_mail_copy = true
    mut r = make([u8], m.len + bare)
    let at: i64 = 0
    for i in 0..m.len {
        if m[i] == '\n' && (i == 0 || m[i - 1] != '\r') {
            mut r[at] = '\r'
            mut at = at + 1
        }
        mut r[at] = m[i]
        mut at = at + 1
    }
}

let g_mail_copy: bool = false

// === Addresses ===

struct MailAddr {
    name: [u8],     // the display name (empty: none)
    local: [u8],    // the local part, unquoted
    domain: [u8],   // the domain as written; [a.b.c.d] for a literal
    group: i64      // the number of its group from 1, 0 for none
}

// The kinds of the tokens of an address-list.
const MAIL_TK_END = 0
const MAIL_TK_ATOM = 1      // atext (and bytes of UTF-8)
const MAIL_TK_QUOTED = 2    // "...", g_mail_tk its inside
const MAIL_TK_LITERAL = 3   // [...], with its brackets
const MAIL_TK_SPECIAL = 4   // one of < > @ , ; : . and the rest
const MAIL_TK_BAD = 5       // a quote, a bracket or a comment that does not end

let g_mail_tk_at: i64 = 0   // where the token starts
let g_mail_tk_end: i64 = 0  // where it ends (the next one starts after it)
let g_mail_tk_c: i64 = 0    // the character of a special
let g_mail_tk_sp: bool = false  // white space or a comment came before it

// true for a character of an atom (atext of RFC 5322, and bytes of UTF-8).
fn mail_atext(c: i64) (r: bool) {
    mut r = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c >= 128
    if !r {
        let s: string = "!#$%&'*+-/=?^_`{|}~"
        for i in 0..str_len(s) {
            if c == str_at(s, i) { mut r = true }
        }
    }
}

// The kind of the token at i of v, with white space and comments passed
// over before it; the globals g_mail_tk_ say where it is.
fn mail_token(v: [u8], at: i64) (r: i64) {
    let i: i64 = at
    mut g_mail_tk_sp = false
    let go: bool = true
    while go && i < v.len {
        let c: i64 = v[i]
        if mail_wsp(c) || c == '\r' || c == '\n' {
            mut g_mail_tk_sp = true
            mut i = i + 1
        } else if c == '(' {
            // a comment, nested, with quoted pairs
            let depth: i64 = 0
            let more: bool = true
            while more && i < v.len {
                if v[i] == '\\' && i + 1 < v.len {
                    mut i = i + 2
                } else {
                    if v[i] == '(' { mut depth = depth + 1 }
                    if v[i] == ')' { mut depth = depth - 1 }
                    mut i = i + 1
                    if depth == 0 { mut more = false }
                }
            }
            if depth != 0 {
                mut g_mail_tk_at = i
                mut g_mail_tk_end = i
                mut r = MAIL_TK_BAD
                return
            }
            mut g_mail_tk_sp = true
        } else {
            mut go = false
        }
    }
    mut g_mail_tk_at = i
    mut g_mail_tk_end = i
    mut r = MAIL_TK_END
    if i >= v.len { return }
    let c: i64 = v[i]
    if c == '"' {
        let k: i64 = i + 1
        let more: bool = true
        while more && k < v.len {
            if v[k] == '\\' && k + 1 < v.len {
                mut k = k + 2
            } else if v[k] == '"' {
                mut more = false
            } else {
                mut k = k + 1
            }
        }
        mut r = MAIL_TK_BAD
        if !more {
            mut r = MAIL_TK_QUOTED
            mut g_mail_tk_end = k + 1
        }
    } else if c == '[' {
        let k: i64 = i + 1
        while k < v.len && v[k] != ']' && v[k] != '[' {
            if v[k] == '\\' && k + 1 < v.len { mut k = k + 1 }
            mut k = k + 1
        }
        mut r = MAIL_TK_BAD
        if k < v.len && v[k] == ']' {
            mut r = MAIL_TK_LITERAL
            mut g_mail_tk_end = k + 1
        }
    } else if mail_atext(c) {
        let k: i64 = i
        while k < v.len && mail_atext(v[k]) {
            mut k = k + 1
        }
        mut r = MAIL_TK_ATOM
        mut g_mail_tk_end = k
    } else {
        mut r = MAIL_TK_SPECIAL
        mut g_mail_tk_c = c
        mut g_mail_tk_end = i + 1
    }
}

// The text of the token from a to e of v at the end of b: a quoted string
// without its quotes and backslashes, white space in it as it is (folds
// left out), anything else as it is.
fn mail_tk_put(b: *Buf, v: [u8], kind: i64, a: i64, e: i64) (r: i64) {
    mut r = 1
    if kind == MAIL_TK_QUOTED {
        let i: i64 = a + 1
        while i < e - 1 {
            if v[i] == '\\' && i + 1 < e - 1 {
                mut r = buf_byte(b, v[i + 1])
                mut i = i + 2
            } else {
                if v[i] != '\r' && v[i] != '\n' { mut r = buf_byte(b, v[i]) }
                mut i = i + 1
            }
        }
    } else {
        mut r = buf_add(b, v[a..e])
    }
}

// A new slice with the bytes of b.
fn mail_take(b: *Buf) (r: [u8]) {
    let n: i64 = b.len
    let k: i64 = n
    if k < 1 { mut k = 1 }
    let t: [u8] = make([u8], k)
    for i in 0..n {
        mut t[i] = __byte_load(b.ptr, i)
    }
    mut r = t[0..n]
}

// The addr-spec at i of v (where its local part starts): the local part
// into lb, the domain into db; where it ends, or -1.
fn mail_spec(v: [u8], at: i64, lb: *Buf, db: *Buf) (r: i64) {
    mut r = 0 - 1
    let i: i64 = at
    // the local part: words with dots between
    let words: i64 = 0
    let go: bool = true
    while go {
        let k: i64 = mail_token(v, i)
        if k == MAIL_TK_ATOM || k == MAIL_TK_QUOTED {
            let e: i64 = mail_tk_put(lb, v, k, g_mail_tk_at, g_mail_tk_end)
            mut words = words + 1
            mut i = g_mail_tk_end
            let k2: i64 = mail_token(v, i)
            if k2 == MAIL_TK_SPECIAL && g_mail_tk_c == '.' {
                mut e = buf_byte(lb, '.')
                mut i = g_mail_tk_end
            } else {
                mut go = false
            }
        } else {
            mut go = false
        }
    }
    if words == 0 { return }
    let k: i64 = mail_token(v, i)
    if k != MAIL_TK_SPECIAL || g_mail_tk_c != '@' { return }
    mut i = g_mail_tk_end
    // the domain: a literal, or atoms with dots between
    mut k = mail_token(v, i)
    if k == MAIL_TK_LITERAL {
        // the literal without folds and spaces
        for j in g_mail_tk_at..g_mail_tk_end {
            if !mail_wsp(v[j]) && v[j] != '\r' && v[j] != '\n' { let e: i64 = buf_byte(db, v[j]) }
        }
        mut r = g_mail_tk_end
        return
    }
    let labels: i64 = 0
    mut go = true
    while go {
        mut k = mail_token(v, i)
        if k == MAIL_TK_ATOM {
            let e: i64 = buf_add(db, v[g_mail_tk_at..g_mail_tk_end])
            mut labels = labels + 1
            mut i = g_mail_tk_end
            let k2: i64 = mail_token(v, i)
            if k2 == MAIL_TK_SPECIAL && g_mail_tk_c == '.' {
                mut e = buf_byte(db, '.')
                mut i = g_mail_tk_end
            } else {
                mut go = false
            }
        } else {
            mut go = false
        }
    }
    // a dot at the end of the domain is no label
    if labels == 0 || (db.len > 0 && __byte_load(db.ptr, db.len - 1) == '.') { return }
    mut r = i
}

// The address-list v into out: how many addresses (at most out.len; more
// are passed over), or -1 when a part is no address.  Each address has
// slices of its own: mail_addrs_free gives them back.
fn mail_addrs(v: [u8], out: [MailAddr]) (r: i64) {
    mut r = 0
    let nb = make(Buf)
    let lb = make(Buf)
    let db = make(Buf)
    let i: i64 = 0
    let group: i64 = 0
    let groups: i64 = 0
    let go: bool = true
    let bad: bool = false
    while go && !bad {
        // a phrase: words and (obsolete) dots, up to < : @ , ; or the end
        let e: i64 = buf_clear(nb)
        mut e = buf_clear(lb)
        mut e = buf_clear(db)
        let start: i64 = i
        let words: i64 = 0
        let k: i64 = mail_token(v, i)
        let phrase: bool = true
        while phrase {
            mut k = mail_token(v, i)
            if k == MAIL_TK_ATOM || k == MAIL_TK_QUOTED || (k == MAIL_TK_SPECIAL && g_mail_tk_c == '.' && words > 0) {
                if words > 0 && g_mail_tk_sp { mut e = buf_byte(nb, ' ') }
                mut e = mail_tk_put(nb, v, k, g_mail_tk_at, g_mail_tk_end)
                mut words = words + 1
                mut i = g_mail_tk_end
            } else {
                mut phrase = false
            }
        }
        let got: bool = false
        if k == MAIL_TK_SPECIAL && g_mail_tk_c == '@' && words > 0 {
            // an addr-spec: read it again from its start
            mut e = buf_clear(nb)
            let end: i64 = mail_spec(v, start, lb, db)
            if end < 0 {
                mut bad = true
            } else {
                mut i = end
                mut got = true
            }
        } else if k == MAIL_TK_SPECIAL && g_mail_tk_c == '<' {
            mut i = g_mail_tk_end
            // obsolete: a route, @a,@b: before the address
            let k2: i64 = mail_token(v, i)
            if k2 == MAIL_TK_SPECIAL && g_mail_tk_c == '@' {
                let more: bool = true
                while more {
                    let k3: i64 = mail_token(v, i)
                    if k3 == MAIL_TK_SPECIAL && g_mail_tk_c == ':' {
                        mut more = false
                        mut i = g_mail_tk_end
                    } else if k3 == MAIL_TK_END || k3 == MAIL_TK_BAD || (k3 == MAIL_TK_SPECIAL && g_mail_tk_c == '>') {
                        mut more = false
                        mut bad = true
                    } else {
                        mut i = g_mail_tk_end
                    }
                }
            }
            if !bad {
                let end: i64 = mail_spec(v, i, lb, db)
                if end < 0 {
                    mut bad = true
                } else {
                    let k4: i64 = mail_token(v, end)
                    if k4 != MAIL_TK_SPECIAL || g_mail_tk_c != '>' {
                        mut bad = true
                    } else {
                        mut i = g_mail_tk_end
                        mut got = true
                    }
                }
            }
        } else if k == MAIL_TK_SPECIAL && g_mail_tk_c == ':' && words > 0 && group == 0 {
            // a group: its name is not kept
            mut groups = groups + 1
            mut group = groups
            mut i = g_mail_tk_end
        } else if k == MAIL_TK_SPECIAL && g_mail_tk_c == ';' && group > 0 && words == 0 {
            mut group = 0
            mut i = g_mail_tk_end
        } else if k == MAIL_TK_SPECIAL && g_mail_tk_c == ',' && words == 0 {
            // an empty element (obsolete)
            mut i = g_mail_tk_end
        } else if k == MAIL_TK_END && words == 0 && group == 0 {
            mut go = false
        } else {
            mut bad = true
        }
        if got {
            if r < out.len {
                mut out[r] = MailAddr { name: mail_take(nb), local: mail_take(lb), domain: mail_take(db), group: group }
            }
            mut r = r + 1
            // then a comma, the end of a group, or the end
            let k5: i64 = mail_token(v, i)
            if k5 == MAIL_TK_SPECIAL && g_mail_tk_c == ',' {
                mut i = g_mail_tk_end
            } else if k5 == MAIL_TK_SPECIAL && g_mail_tk_c == ';' && group > 0 {
                mut group = 0
                mut i = g_mail_tk_end
                // a comma may follow the group
                let k6: i64 = mail_token(v, i)
                if k6 == MAIL_TK_SPECIAL && g_mail_tk_c == ',' { mut i = g_mail_tk_end }
            } else if k5 != MAIL_TK_END {
                mut bad = true
            }
        }
    }
    if r > out.len { mut r = out.len }
    if bad {
        mail_addrs_free(out, r)
        mut r = 0 - 1
    }
    let e: i64 = buf_free(nb)
    mut e = buf_free(lb)
    mut e = buf_free(db)
    free(nb)
    free(lb)
    free(db)
}

// Gives back the slices of the n addresses that mail_addrs put into out.
fn mail_addrs_free(out: [MailAddr], n: i64) {
    for i in 0..n {
        free(out[i].name)
        free(out[i].local)
        free(out[i].domain)
    }
}

// true when the local part l can be written as a dot-atom (no quotes).
fn mail_dot_atom(l: [u8]) (r: bool) {
    mut r = l.len > 0 && l[0] != '.' && l[l.len - 1] != '.'
    for i in 0..l.len {
        if !mail_atext(l[i]) && l[i] != '.' { mut r = false }
        if i > 0 && l[i] == '.' && l[i - 1] == '.' { mut r = false }
    }
}

// The quoted string of the bytes s at the end of b: "...", with a
// backslash before a quote or a backslash.
fn mail_quote(b: *Buf, s: [u8]) (r: i64) {
    mut r = buf_byte(b, '"')
    for i in 0..s.len {
        if s[i] == '"' || s[i] == '\\' { mut r = buf_byte(b, '\\') }
        // the end of a line cannot be in a quoted string
        if s[i] == '\r' || s[i] == '\n' {
            mut r = buf_byte(b, ' ')
        } else {
            mut r = buf_byte(b, s[i])
        }
    }
    mut r = buf_byte(b, '"')
}

// The addr-spec of a (local@domain, the local part quoted when it must
// be) at the end of b.
fn mail_spec_put(b: *Buf, a: *MailAddr) (r: i64) {
    if mail_dot_atom(a.local) {
        mut r = buf_add(b, a.local)
    } else {
        mut r = mail_quote(b, a.local)
    }
    mut r = buf_byte(b, '@')
    mut r = buf_add(b, a.domain)
}

// The address a as a mailbox at the end of b: "Name" <local@domain>, or
// local@domain without a name.  The name is quoted when it has more than
// atoms and spaces (an encoded word of lib/mime.al is an atom).
fn mail_addr_put(b: *Buf, a: *MailAddr) (r: i64) {
    mut r = 1
    if a.name.len > 0 {
        let plain: bool = true
        for i in 0..a.name.len {
            if !mail_atext(a.name[i]) && a.name[i] != ' ' { mut plain = false }
        }
        if a.name[0] == ' ' || a.name[a.name.len - 1] == ' ' { mut plain = false }
        if plain {
            mut r = buf_add(b, a.name)
        } else {
            mut r = mail_quote(b, a.name)
        }
        mut r = buf_str(b, " <")
        mut r = mail_spec_put(b, a)
        mut r = buf_byte(b, '>')
    } else {
        mut r = mail_spec_put(b, a)
    }
}
