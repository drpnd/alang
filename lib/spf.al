// lib/spf.al: SPF (RFC 7208): may this address send the mail of this
// domain?
//
//   import "lib/spf.al"
//
//   let c: *DnsConf = dns_conf()
//   let res = make(SpfResult)
//   let r: i64 = spf_check(c, client_ip, helo, mail_from, "mx.example.org", res)
//   // r: AUTH_PASS, AUTH_FAIL, AUTH_SOFTFAIL, AUTH_NEUTRAL, AUTH_NONE,
//   // AUTH_TEMPERROR or AUTH_PERMERROR (lib/mail.al); res.domain is the
//   // domain that was checked, res.why says why in words, res.exp is the
//   // explanation of a fail that the domain gives (exp=), maybe empty
//   spf_result_free(res)
//
// spf_check checks the identity MAIL FROM (mail_from, the return address
// of the envelope, as smtpd_from of lib/smtp.al gives it): its domain, or,
// when it is empty (a bounce), postmaster@ and the name of HELO (res.helo
// is then true).  spf_helo(c, ip, helo, receiver, res) checks the name of
// HELO on its own (RFC 7208, 2.3).  client_ip is the address of the client
// (net_peer of lib/net.al; IPv4 as IPv4-mapped IPv6).  The name of the
// receiver is for the macro %{r} of an explanation.
//
// check_host() is that of RFC 7208, section 4: the record of the domain
// (one TXT record that starts with v=spf1; none is "none", two are a
// permerror), all its terms read before any is used (a term that is not
// right is a permerror), then the mechanisms in turn: all, include, a, mx,
// ptr, ip4, ip6 and exists, with their qualifiers (+ - ~ ?) and their
// lengths of networks (a/24//64), then redirect=; exp= gives the
// explanation of a fail, read from DNS as the RFC says.  Every macro of
// section 7 is expanded (s l o d i p h v, and c r t in an explanation),
// with the digits, r and the delimiters that transform them and URL
// escapes for a letter in upper case; a name that comes out longer than
// 253 bytes loses labels from its left.  The limits of section 4.6.4: 10
// terms that ask DNS (include, a, mx, ptr, exists, redirect), more is a
// permerror; 10 MX records for one mx, more is a permerror; 10 names of
// PTR for ptr and %{p}, the rest passed over; 2 lookups that find nothing
// (void lookups), more is a permerror.  An answer that does not come is a
// temperror.
//
// Import it as import "lib/spf.al" (it imports lib/mail.al and
// lib/dns.al).

import "lib/mail.al"
import "lib/dns.al"

struct SpfResult {
    result: i64,        // AUTH_ (lib/mail.al)
    domain: [u8],       // the domain checked, a slice of its own
    helo: bool,         // the identity was the name of HELO
    why: string,        // in words: the term that matched, or the error
    exp: [u8],          // the explanation of a fail (exp=), a slice of its own
    lookups: i64        // the terms that asked DNS
}

// The kinds of terms.
const SPF_ALL = 1
const SPF_INCLUDE = 2
const SPF_A = 3
const SPF_MX = 4
const SPF_PTR = 5
const SPF_IP4 = 6
const SPF_IP6 = 7
const SPF_EXISTS = 8
const SPF_REDIRECT = 9
const SPF_EXP = 10
const SPF_OTHER = 11        // a modifier this checker does not know: passed over

const SPF_MAX_LOOKUPS = 10
const SPF_MAX_VOIDS = 2

struct SpfTerm {
    kind: i64,
    qual: i64,          // the result when it matches: AUTH_PASS, AUTH_FAIL, ...
    arg: [u8],          // the domain-spec or the network (a view), maybe empty
    c4: i64,            // the length of the network of IPv4, of IPv6
    c6: i64
}

struct SpfState {
    c: *DnsConf,
    ip: *NetIp,
    four: bool,         // the client's address is IPv4
    local: [u8],        // the local part of the sender
    sdom: [u8],         // the domain of the sender
    helo: [u8],
    receiver: [u8],
    lookups: i64,
    voids: i64,
    why: string,
    exp: *Buf,          // the explanation, once made
    now: i64
}

// === Words ===

// true for a letter.
fn spf_alpha(c: i64) (r: bool) {
    mut r = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
}

fn spf_digit(c: i64) (r: bool) {
    mut r = c >= '0' && c <= '9'
}

// The length of a network: "/" and a number without zeros in front, up to
// max; -1 when it is not one.
fn spf_cidr(v: [u8], max: i64) (r: i64) {
    mut r = 0 - 1
    if v.len < 2 || v.len > 4 || v[0] != '/' { return }
    if v.len > 2 && v[1] == '0' { return }
    let n: i64 = 0
    for i in 1..v.len {
        if !spf_digit(v[i]) { return }
        mut n = n * 10 + v[i] - '0'
    }
    if n <= max { mut r = n }
}

// true when the macro-string v is right (RFC 7208, 7.1), with the letters
// c, r and t only in an explanation (exp).
fn spf_macro_ok(v: [u8], exp: bool) (r: bool) {
    mut r = true
    let i: i64 = 0
    while r && i < v.len {
        let c: i64 = v[i]
        if c == '%' {
            if i + 1 >= v.len {
                mut r = false
            } else if v[i + 1] == '%' || v[i + 1] == '_' || v[i + 1] == '-' {
                mut i = i + 2
            } else if v[i + 1] == '{' {
                let k: i64 = i + 2
                if k >= v.len {
                    mut r = false
                } else {
                    let l: i64 = mail_lower(v[k])
                    let ok: bool = l == 's' || l == 'l' || l == 'o' || l == 'd' || l == 'i' || l == 'p' || l == 'h' || l == 'v'
                    if exp && (l == 'c' || l == 'r' || l == 't') { mut ok = true }
                    if !ok { mut r = false }
                    mut k = k + 1
                    let digits: i64 = 0
                    let ds: i64 = k
                    while k < v.len && spf_digit(v[k]) {
                        if digits < 1000 { mut digits = digits * 10 + v[k] - '0' }
                        mut k = k + 1
                    }
                    // a number of parts is not 0
                    if k > ds && digits == 0 { mut r = false }
                    if k < v.len && (v[k] == 'r' || v[k] == 'R') { mut k = k + 1 }
                    while k < v.len && spf_delim(v[k]) {
                        mut k = k + 1
                    }
                    if k >= v.len || v[k] != '}' { mut r = false }
                    mut i = k + 1
                }
            } else {
                mut r = false
            }
        } else if c < 0x21 || c > 0x7e {
            // a space is in an explanation only
            if !(exp && c == ' ') { mut r = false }
            mut i = i + 1
        } else {
            mut i = i + 1
        }
    }
}

fn spf_delim(c: i64) (r: bool) {
    mut r = c == '.' || c == '-' || c == '+' || c == ',' || c == '/' || c == '_' || c == '='
}

// true when the domain-spec v is right: a macro-string that ends in a
// macro or in a toplabel (a label with a letter, or with a - inside), and
// a dot after it maybe.
fn spf_domain_spec_ok(v: [u8]) (r: bool) {
    mut r = v.len > 0 && spf_macro_ok(v, false)
    if !r { return }
    let e: i64 = v.len
    if v[e - 1] == '}' {
        // it ends in a macro (a %} would be no macro: %{ came before it)
        let k: i64 = e - 1
        while k > 0 && v[k] != '{' {
            mut k = k - 1
        }
        mut r = k > 0 && v[k - 1] == '%'
        return
    }
    // the toplabel: after the last dot (one dot may end it)
    if v[e - 1] == '.' { mut e = e - 1 }
    let s: i64 = e
    while s > 0 && v[s - 1] != '.' {
        mut s = s - 1
    }
    if s == 0 || s == e {
        mut r = false
        return
    }
    let letter: bool = false
    for i in s..e {
        let c: i64 = v[i]
        if spf_alpha(c) {
            mut letter = true
        } else if !spf_digit(c) && c != '-' {
            mut r = false
        }
    }
    if v[s] == '-' || v[e - 1] == '-' { mut r = false }
    // all digits is no toplabel, a - inside makes one
    let dash: bool = false
    for i in s..e {
        if v[i] == '-' { mut dash = true }
    }
    if !letter && !dash { mut r = false }
}

// Where the digits that end v[0..e] start.
fn spf_tail_digits(v: [u8], e: i64) (r: i64) {
    mut r = e
    while r > 0 && spf_digit(v[r - 1]) {
        mut r = r - 1
    }
}

// The term t into term: true, or false when it is not right.
fn spf_term(t: [u8], term: *SpfTerm) (r: bool) {
    mut r = false
    mut term.qual = AUTH_PASS
    mut term.c4 = 32
    mut term.c6 = 128
    mut term.arg = t[0..0]
    let i: i64 = 0
    let q: i64 = t[0]
    if q == '+' || q == '-' || q == '~' || q == '?' {
        if q == '-' { mut term.qual = AUTH_FAIL }
        if q == '~' { mut term.qual = AUTH_SOFTFAIL }
        if q == '?' { mut term.qual = AUTH_NEUTRAL }
        mut i = 1
    }
    // the name: a letter, then letters, digits, - _ .
    let ns: i64 = i
    if i >= t.len || !spf_alpha(t[i]) { return }
    while i < t.len && (spf_alpha(t[i]) || spf_digit(t[i]) || t[i] == '-' || t[i] == '_' || t[i] == '.') {
        mut i = i + 1
    }
    let name: [u8] = t[ns..i]
    let rest: [u8] = t[i..t.len]
    if rest.len > 0 && rest[0] == '=' {
        // a modifier: no qualifier
        if ns > 0 { return }
        let v: [u8] = rest[1..rest.len]
        mut term.arg = v
        if mail_is(name, "redirect") {
            mut term.kind = SPF_REDIRECT
            mut r = spf_domain_spec_ok(v)
        } else if mail_is(name, "exp") {
            mut term.kind = SPF_EXP
            mut r = spf_domain_spec_ok(v)
        } else {
            mut term.kind = SPF_OTHER
            mut r = spf_macro_ok(v, false)
        }
        return
    }
    let kind: i64 = 0
    if mail_is(name, "all") { mut kind = SPF_ALL }
    if mail_is(name, "include") { mut kind = SPF_INCLUDE }
    if mail_is(name, "a") { mut kind = SPF_A }
    if mail_is(name, "mx") { mut kind = SPF_MX }
    if mail_is(name, "ptr") { mut kind = SPF_PTR }
    if mail_is(name, "ip4") { mut kind = SPF_IP4 }
    if mail_is(name, "ip6") { mut kind = SPF_IP6 }
    if mail_is(name, "exists") { mut kind = SPF_EXISTS }
    if kind == 0 { return }
    mut term.kind = kind
    if kind == SPF_ALL {
        mut r = rest.len == 0
    } else if kind == SPF_INCLUDE || kind == SPF_EXISTS {
        if rest.len < 2 || rest[0] != ':' { return }
        mut term.arg = rest[1..rest.len]
        mut r = spf_domain_spec_ok(term.arg)
    } else if kind == SPF_PTR {
        mut r = true
        if rest.len > 0 {
            if rest[0] != ':' || rest.len < 2 {
                mut r = false
                return
            }
            mut term.arg = rest[1..rest.len]
            mut r = spf_domain_spec_ok(term.arg)
        }
    } else if kind == SPF_A || kind == SPF_MX {
        // [":" domain-spec] [ip4-cidr] ["/" ip6-cidr], from the end
        let e: i64 = rest.len
        let k: i64 = spf_tail_digits(rest, e)
        if k >= 2 && rest[k - 1] == '/' && rest[k - 2] == '/' {
            mut term.c6 = spf_cidr(rest[k - 1..e], 128)
            if term.c6 < 0 { return }
            mut e = k - 2
            mut k = spf_tail_digits(rest, e)
        }
        if k >= 1 && rest[k - 1] == '/' {
            mut term.c4 = spf_cidr(rest[k - 1..e], 32)
            if term.c4 < 0 { return }
            mut e = k - 1
        }
        mut r = true
        if e > 0 {
            if rest[0] != ':' || e < 2 {
                mut r = false
                return
            }
            mut term.arg = rest[1..e]
            mut r = spf_domain_spec_ok(term.arg)
        }
    } else {
        // ip4:network[/n], ip6:network[/n]
        if rest.len < 2 || rest[0] != ':' { return }
        let e: i64 = rest.len
        let s: i64 = 1
        while s < e && rest[s] != '/' {
            mut s = s + 1
        }
        let net: [u8] = rest[1..s]
        mut term.arg = net
        let colon: bool = false
        for j in 0..net.len {
            if net[j] == ':' { mut colon = true }
        }
        let a = make(NetIp)
        let ok: bool = net.len > 0 && net_ip_parse(net, a) >= 0
        free(a)
        if kind == SPF_IP4 {
            if !ok || colon { return }
            if s < e {
                mut term.c4 = spf_cidr(rest[s..e], 32)
                if term.c4 < 0 { return }
            }
        } else {
            if !ok || !colon { return }
            if s < e {
                mut term.c6 = spf_cidr(rest[s..e], 128)
                if term.c6 < 0 { return }
            }
        }
        mut r = true
    }
}

// === Macros (RFC 7208, 7) ===

// The address a as %{i} has it: dotted for IPv4, 32 nibbles with dots
// between for IPv6, at the end of b.
fn spf_ip_dots(b: *Buf, a: *NetIp) (r: i64) {
    let p: [u8] = view([u8], a, 16)
    mut r = 1
    if net_ip_is4(a) == 1 {
        for i in 12..16 {
            if i > 12 { mut r = buf_byte(b, '.') }
            mut r = buf_num(b, p[i])
        }
    } else {
        let hex: string = "0123456789abcdef"
        for i in 0..16 {
            if i > 0 { mut r = buf_byte(b, '.') }
            mut r = buf_byte(b, str_at(hex, p[i] >> 4))
            mut r = buf_byte(b, '.')
            mut r = buf_byte(b, str_at(hex, p[i] & 15))
        }
    }
}

// true when a and b agree in their first n bits (16 bytes each).
fn spf_same_bits(a: *NetIp, b: *NetIp, n: i64) (r: bool) {
    let p: [u8] = view([u8], a, 16)
    let q: [u8] = view([u8], b, 16)
    mut r = true
    let k: i64 = 0
    while r && k < 16 && k * 8 < n {
        let bits: i64 = n - k * 8
        let mask: i64 = 255
        if bits < 8 { mut mask = (255 << (8 - bits)) & 255 }
        if (p[k] & mask) != (q[k] & mask) { mut r = false }
        mut k = k + 1
    }
}

// true when the client is in the network a with the lengths c4 (for an
// IPv4 client) and c6 (for IPv6): a must be of the client's kind.
fn spf_in(st: *SpfState, a: *NetIp, c4: i64, c6: i64) (r: bool) {
    mut r = false
    let four: bool = net_ip_is4(a) == 1
    if four != st.four { return }
    if four {
        mut r = spf_same_bits(st.ip, a, 96 + c4)
    } else {
        mut r = spf_same_bits(st.ip, a, c6)
    }
}

// The validated name of the client for %{p}: a name of its PTR records
// whose addresses have the client's, the domain d itself or a name under
// it first; "unknown" when there is none.  At the end of b.
fn spf_p(st: *SpfState, d: [u8], b: *Buf) (r: i64) {
    let names: [[u8]] = make([[u8]], 10)
    let n: i64 = dns_ptr_with(st.c, st.ip, names)
    let best: i64 = 0 - 1
    let rank: i64 = 0
    let addrs: [NetIp] = make([NetIp], 16)
    for i in 0..n {
        let kind: i64 = DNS_AAAA
        if st.four { mut kind = DNS_A }
        let k: i64 = dns_ask(st.c, names[i], kind, addrs, 0)
        let ok: bool = false
        for j in 0..k {
            if spf_in(st, &addrs[j], 32, 128) { mut ok = true }
        }
        if ok {
            let this: i64 = 1
            if spf_under(names[i], d) { mut this = 2 }
            if mail_same(names[i], d) { mut this = 3 }
            if this > rank {
                mut rank = this
                mut best = i
            }
        }
    }
    if best >= 0 {
        mut r = buf_add(b, names[best])
    } else {
        mut r = buf_str(b, "unknown")
    }
    if n > 0 { dns_free_all(names, n) }
    free(names)
    free(addrs)
}

// true when the domain a is under b (not b itself), in any case.
fn spf_under(a: [u8], b: [u8]) (r: bool) {
    mut r = a.len > b.len + 1 && a[a.len - b.len - 1] == '.' && mail_same(a[a.len - b.len..a.len], b)
}

// The value of the macro letter l (lower case) for the domain d at the end
// of b.
fn spf_letter(st: *SpfState, l: i64, d: [u8], b: *Buf) (r: i64) {
    mut r = 1
    if l == 's' {
        mut r = buf_add(b, st.local)
        mut r = buf_byte(b, '@')
        mut r = buf_add(b, st.sdom)
    } else if l == 'l' {
        mut r = buf_add(b, st.local)
    } else if l == 'o' {
        mut r = buf_add(b, st.sdom)
    } else if l == 'd' {
        mut r = buf_add(b, d)
    } else if l == 'i' {
        mut r = spf_ip_dots(b, st.ip)
    } else if l == 'p' {
        mut r = spf_p(st, d, b)
    } else if l == 'v' {
        if st.four { mut r = buf_str(b, "in-addr") } else { mut r = buf_str(b, "ip6") }
    } else if l == 'h' {
        mut r = buf_add(b, st.helo)
    } else if l == 'c' {
        let t: [u8] = make([u8], 64)
        mut r = buf_add(b, t[0..net_ip_text(st.ip, t)])
        free(t)
    } else if l == 'r' {
        mut r = buf_add(b, st.receiver)
    } else if l == 't' {
        mut r = buf_num(b, st.now)
    }
}

// true for a character that a URL takes as it is.
fn spf_unreserved(c: i64) (r: bool) {
    mut r = spf_alpha(c) || spf_digit(c) || c == '-' || c == '.' || c == '_' || c == '~'
}

// The macro-string v expanded for the domain d at the end of b (v is
// right: spf_macro_ok).  A name for DNS (name) loses labels from its left
// until it is 253 bytes or fewer.
fn spf_expand(st: *SpfState, v: [u8], d: [u8], b: *Buf, name: bool) (r: i64) {
    mut r = 1
    let start: i64 = b.len
    let val = make(Buf)
    let i: i64 = 0
    while i < v.len {
        let c: i64 = v[i]
        if c == '%' && i + 1 < v.len {
            let c2: i64 = v[i + 1]
            if c2 == '%' {
                mut r = buf_byte(b, '%')
                mut i = i + 2
            } else if c2 == '_' {
                mut r = buf_byte(b, ' ')
                mut i = i + 2
            } else if c2 == '-' {
                mut r = buf_str(b, "%20")
                mut i = i + 2
            } else {
                // %{ letter digits r delimiters }
                let k: i64 = i + 2
                let letter: i64 = v[k]
                let upper: bool = letter >= 'A' && letter <= 'Z'
                mut k = k + 1
                let digits: i64 = 0
                let any: bool = false
                while spf_digit(v[k]) {
                    mut digits = digits * 10 + v[k] - '0'
                    if digits > 1000 { mut digits = 1000 }
                    mut any = true
                    mut k = k + 1
                }
                let rev: bool = false
                if v[k] == 'r' || v[k] == 'R' {
                    mut rev = true
                    mut k = k + 1
                }
                let ds: i64 = k
                while v[k] != '}' {
                    mut k = k + 1
                }
                let delims: [u8] = v[ds..k]
                let e: i64 = buf_clear(val)
                mut e = spf_letter(st, mail_lower(letter), d, val)
                let text: [u8] = buf_view(val)
                // the parts between the delimiters (a dot without any)
                let parts: i64 = 1
                for j in 0..text.len {
                    if spf_split(text[j], delims) { mut parts = parts + 1 }
                }
                let ps: [i64] = make([i64], 2 * parts)
                let at: i64 = 0
                let p: i64 = 0
                for j in 0..text.len + 1 {
                    if j == text.len || spf_split(text[j], delims) {
                        mut ps[2 * p] = at
                        mut ps[2 * p + 1] = j
                        mut p = p + 1
                        mut at = j + 1
                    }
                }
                // reversed, then the last digits parts of them
                let first: i64 = 0
                if any && digits < parts { mut first = parts - digits }
                for j in first..parts {
                    let x: i64 = j
                    if rev { mut x = parts - 1 - j }
                    if j > first { mut r = buf_byte(b, '.') }
                    let part: [u8] = text[ps[2 * x]..ps[2 * x + 1]]
                    if upper {
                        for q in 0..part.len {
                            if spf_unreserved(part[q]) {
                                mut r = buf_byte(b, part[q])
                            } else {
                                mut r = buf_byte(b, '%')
                                mut r = buf_hex(b, part[q], 2)
                            }
                        }
                    } else {
                        mut r = buf_add(b, part)
                    }
                }
                free(ps)
                mut i = k + 1
            }
        } else {
            mut r = buf_byte(b, c)
            mut i = i + 1
        }
    }
    let e: i64 = buf_free(val)
    free(val)
    if name {
        // no dot at the end; labels off the left beyond 253 bytes
        if b.len > start && __byte_load(b.ptr, b.len - 1) == '.' { mut b.len = b.len - 1 }
        while b.len - start > 253 {
            let k: i64 = start
            while k < b.len && __byte_load(b.ptr, k) != '.' {
                mut k = k + 1
            }
            if k >= b.len {
                mut b.len = start
            } else {
                let n: i64 = k + 1 - start
                for j in start..b.len - n {
                    __byte_store(b.ptr, j, __byte_load(b.ptr, j + n))
                }
                mut b.len = b.len - n
            }
        }
    }
}

// true when c is one of the delimiters (a dot when there are none).
fn spf_split(c: i64, delims: [u8]) (r: bool) {
    mut r = false
    if delims.len == 0 {
        mut r = c == '.'
    } else {
        for j in 0..delims.len {
            if c == delims[j] { mut r = true }
        }
    }
}

// === check_host() ===

// One more term that asks DNS: false when it is one too many.
fn spf_count(st: *SpfState) (r: bool) {
    mut st.lookups = st.lookups + 1
    mut r = st.lookups <= SPF_MAX_LOOKUPS
    if !r { mut st.why = "more than 10 terms that ask DNS" }
}

// A lookup that found nothing: false when it is one too many.
fn spf_void(st: *SpfState) (r: bool) {
    mut st.voids = st.voids + 1
    mut r = st.voids <= SPF_MAX_VOIDS
    if !r { mut st.why = "more than 2 lookups that found nothing" }
}

// true when the name n is one for DNS (labels of 1 to 63 bytes, 253 at
// most, two labels or more when multi).
fn spf_name_ok(n: [u8], multi: bool) (r: bool) {
    mut r = n.len > 0 && n.len <= 253 && n[0] != '.'
    let label: i64 = 0
    let dots: i64 = 0
    for i in 0..n.len {
        if n[i] == '.' {
            if label == 0 { mut r = false }
            mut label = 0
            mut dots = dots + 1
        } else {
            mut label = label + 1
            if label > 63 { mut r = false }
        }
    }
    if label == 0 { mut r = false }
    if multi && dots == 0 { mut r = false }
}

// Does an address of the kind of the client of the name n lie in the
// networks c4/c6?  1 yes, 0 no, -1 a temperror, -2 a permerror (voids).
fn spf_addrs(st: *SpfState, n: [u8], c4: i64, c6: i64) (r: i64) {
    mut r = 0
    if !spf_name_ok(n, false) { return }
    let addrs: [NetIp] = make([NetIp], 64)
    let kind: i64 = DNS_AAAA
    if st.four { mut kind = DNS_A }
    let k: i64 = dns_ask(st.c, n, kind, addrs, 0)
    if k == 0 - 2 {
        mut r = 0 - 1
        mut st.why = "no answer from DNS for an address"
    } else if k == 0 || k == 0 - 1 {
        if !spf_void(st) { mut r = 0 - 2 }
    }
    for j in 0..k {
        if spf_in(st, &addrs[j], c4, c6) { mut r = 1 }
    }
    free(addrs)
}

// The result of check_host() for the domain d (RFC 7208, 4); depth counts
// the includes and redirects; top is false inside an include, where exp=
// is not used.
fn spf_host(st: *SpfState, d: [u8], depth: i64, top: bool) (r: i64) {
    mut r = AUTH_NONE
    if !spf_name_ok(d, true) {
        mut st.why = "the domain is not a name of DNS"
        return
    }
    if depth > 20 {
        mut r = AUTH_PERMERROR
        mut st.why = "includes nested too deep"
        return
    }
    // the record
    let texts: [[u8]] = make([[u8]], 64)
    let n: i64 = dns_txt_with(st.c, d, texts)
    if n == 0 - 2 {
        mut r = AUTH_TEMPERROR
        mut st.why = "no answer from DNS for the record"
        free(texts)
        return
    }
    let rec: i64 = 0 - 1
    let recs: i64 = 0
    for i in 0..n {
        let t: [u8] = texts[i]
        if t.len >= 6 && mail_is(t[0..6], "v=spf1") && (t.len == 6 || t[6] == ' ') {
            mut rec = i
            mut recs = recs + 1
        }
    }
    if recs == 0 {
        mut st.why = "the domain has no record of SPF"
        if n > 0 { dns_free_all(texts, n) }
        free(texts)
        return
    }
    if recs > 1 {
        mut r = AUTH_PERMERROR
        mut st.why = "the domain has two records of SPF"
        dns_free_all(texts, n)
        free(texts)
        return
    }
    let text: [u8] = texts[rec]
    // every term read first
    let max: i64 = 1
    for i in 0..text.len {
        if text[i] == ' ' { mut max = max + 1 }
    }
    let terms: [SpfTerm] = make([SpfTerm], max)
    let count: i64 = 0
    let redirect: i64 = 0 - 1
    let exp: i64 = 0 - 1
    let bad: bool = false
    let i: i64 = 6
    while i < text.len && !bad {
        while i < text.len && text[i] == ' ' {
            mut i = i + 1
        }
        let s: i64 = i
        while i < text.len && text[i] != ' ' {
            mut i = i + 1
        }
        if i > s {
            if !spf_term(text[s..i], &terms[count]) {
                mut bad = true
            } else {
                let k: i64 = terms[count].kind
                if k == SPF_REDIRECT {
                    if redirect >= 0 { mut bad = true }
                    mut redirect = count
                }
                if k == SPF_EXP {
                    if exp >= 0 { mut bad = true }
                    mut exp = count
                }
                mut count = count + 1
            }
        }
    }
    if bad {
        mut r = AUTH_PERMERROR
        mut st.why = "a term of the record is not right"
    } else {
        mut r = spf_terms(st, d, terms, count, redirect, depth)
        if r == AUTH_FAIL && top && exp >= 0 && st.exp.len == 0 {
            let e: i64 = spf_explain(st, d, terms[exp].arg)
        }
    }
    free(terms)
    dns_free_all(texts, n)
    free(texts)
}

// The mechanisms of a record in turn, then redirect=.
fn spf_terms(st: *SpfState, d: [u8], terms: [SpfTerm], count: i64, redirect: i64, depth: i64) (r: i64) {
    mut r = 0 - 1
    let name = make(Buf)
    let j: i64 = 0
    while r < 0 && j < count {
        let t: SpfTerm = terms[j]
        let k: i64 = t.kind
        let hit: i64 = 0
        let e: i64 = buf_clear(name)
        if k == SPF_INCLUDE || k == SPF_A || k == SPF_MX || k == SPF_PTR || k == SPF_EXISTS {
            if !spf_count(st) { mut hit = 0 - 2 }
            // the target: the domain-spec, or the domain
            if t.arg.len > 0 {
                mut e = spf_expand(st, t.arg, d, name, true)
            } else {
                mut e = buf_add(name, d)
            }
        }
        let target: [u8] = buf_view(name)
        if hit == 0 {
            if k == SPF_ALL {
                mut hit = 1
            } else if k == SPF_INCLUDE {
                let inner: i64 = spf_host(st, target, depth + 1, false)
                if inner == AUTH_PASS {
                    mut hit = 1
                } else if inner == AUTH_TEMPERROR {
                    mut hit = 0 - 1
                } else if inner == AUTH_PERMERROR || inner == AUTH_NONE {
                    if inner == AUTH_NONE { mut st.why = "an include of a domain without a record" }
                    mut hit = 0 - 2
                }
            } else if k == SPF_A {
                mut hit = spf_addrs(st, target, t.c4, t.c6)
            } else if k == SPF_MX {
                mut hit = spf_mx(st, target, t.c4, t.c6)
            } else if k == SPF_PTR {
                mut hit = spf_ptr(st, target)
            } else if k == SPF_IP4 || k == SPF_IP6 {
                let a = make(NetIp)
                let p: i64 = net_ip_parse(t.arg, a)
                if spf_in(st, a, t.c4, t.c6) { mut hit = 1 }
                free(a)
            } else if k == SPF_EXISTS {
                if spf_name_ok(target, false) {
                    let addrs: [NetIp] = make([NetIp], 1)
                    let n: i64 = dns_ask(st.c, target, DNS_A, addrs, 0)
                    if n > 0 {
                        mut hit = 1
                    } else if n == 0 - 2 {
                        mut hit = 0 - 1
                        mut st.why = "no answer from DNS for exists"
                    } else if !spf_void(st) {
                        mut hit = 0 - 2
                    }
                    free(addrs)
                }
            }
        }
        if hit == 1 {
            mut r = t.qual
            mut st.why = "a term matched"
        } else if hit == 0 - 1 {
            mut r = AUTH_TEMPERROR
        } else if hit == 0 - 2 {
            mut r = AUTH_PERMERROR
        }
        mut j = j + 1
    }
    if r < 0 && redirect >= 0 {
        if !spf_count(st) {
            mut r = AUTH_PERMERROR
        } else {
            let e: i64 = buf_clear(name)
            mut e = spf_expand(st, terms[redirect].arg, d, name, true)
            mut r = spf_host(st, buf_view(name), depth + 1, true)
            if r == AUTH_NONE {
                mut r = AUTH_PERMERROR
                mut st.why = "a redirect to a domain without a record"
            }
        }
    }
    if r < 0 {
        mut r = AUTH_NEUTRAL
        mut st.why = "no term matched"
    }
    let e: i64 = buf_free(name)
    free(name)
}

// mx: the addresses of the exchangers of n.
fn spf_mx(st: *SpfState, n: [u8], c4: i64, c6: i64) (r: i64) {
    mut r = 0
    if !spf_name_ok(n, false) { return }
    let mx: [DnsMx] = make([DnsMx], 11)
    let k: i64 = dns_mx_with(st.c, n, mx)
    if k == 0 - 2 {
        mut r = 0 - 1
        mut st.why = "no answer from DNS for MX"
    } else if k == 0 || k == 0 - 1 {
        if !spf_void(st) { mut r = 0 - 2 }
    } else if g_dns_count > 10 {
        mut r = 0 - 2
        mut st.why = "more than 10 MX records"
    } else {
        let j: i64 = 0
        while r == 0 && j < k {
            if mx[j].name.len > 0 {
                let addrs: [NetIp] = make([NetIp], 64)
                let kind: i64 = DNS_AAAA
                if st.four { mut kind = DNS_A }
                let a: i64 = dns_ask(st.c, mx[j].name, kind, addrs, 0)
                for q in 0..a {
                    if spf_in(st, &addrs[q], c4, c6) { mut r = 1 }
                }
                free(addrs)
            }
            mut j = j + 1
        }
    }
    if k > 0 { dns_mx_free(mx, k) }
    free(mx)
}

// ptr: a validated name of the client in the domain n.
fn spf_ptr(st: *SpfState, n: [u8]) (r: i64) {
    mut r = 0
    let names: [[u8]] = make([[u8]], 10)
    let k: i64 = dns_ptr_with(st.c, st.ip, names)
    if k == 0 || k == 0 - 1 {
        if !spf_void(st) { mut r = 0 - 2 }
    }
    let addrs: [NetIp] = make([NetIp], 64)
    let kind: i64 = DNS_AAAA
    if st.four { mut kind = DNS_A }
    let j: i64 = 0
    while r == 0 && j < k {
        if mail_same(names[j], n) || spf_under(names[j], n) {
            let a: i64 = dns_ask(st.c, names[j], kind, addrs, 0)
            for q in 0..a {
                if spf_in(st, &addrs[q], 32, 128) { mut r = 1 }
            }
        }
        mut j = j + 1
    }
    free(addrs)
    if k > 0 { dns_free_all(names, k) }
    free(names)
}

// The explanation of a fail: the TXT record of the domain-spec v,
// expanded, into st.exp; any error leaves it empty.
fn spf_explain(st: *SpfState, d: [u8], v: [u8]) (r: i64) {
    mut r = 0
    let name = make(Buf)
    let e: i64 = spf_expand(st, v, d, name, true)
    if spf_name_ok(buf_view(name), false) {
        let texts: [[u8]] = make([[u8]], 2)
        let n: i64 = dns_txt_with(st.c, buf_view(name), texts)
        if n == 1 && g_dns_count == 1 && spf_macro_ok(texts[0], true) {
            mut e = spf_expand(st, texts[0], d, st.exp, false)
            // only printable characters
            for i in 0..st.exp.len {
                let c: i64 = __byte_load(st.exp.ptr, i)
                if c < 32 || c > 126 { __byte_store(st.exp.ptr, i, '?') }
            }
            mut r = 1
        }
        if n > 0 { dns_free_all(texts, n) }
        free(texts)
    }
    mut e = buf_free(name)
    free(name)
}

// === The checks ===

// The check of the sender local@domain (sdom) from the address ip at the
// domain d into res.
fn spf_run(c: *DnsConf, ip: *NetIp, helo: [u8], local: [u8], sdom: [u8], receiver: [u8], res: *SpfResult) (r: i64) {
    let st = make(SpfState)
    mut st.c = c
    mut st.ip = ip
    mut st.four = net_ip_is4(ip) == 1
    mut st.local = local
    mut st.sdom = sdom
    mut st.helo = helo
    mut st.receiver = receiver
    mut st.now = __time_ns() / 1000000000
    mut st.exp = make(Buf)
    mut st.why = ""
    mut r = spf_host(st, sdom, 0, true)
    mut res.result = r
    mut res.domain = dns_new(sdom.len)
    for i in 0..sdom.len {
        mut res.domain[i] = u8(mail_lower(sdom[i]))
    }
    mut res.why = st.why
    mut res.lookups = st.lookups
    mut res.exp = dns_new(st.exp.len)
    for i in 0..st.exp.len {
        mut res.exp[i] = u8(__byte_load(st.exp.ptr, i))
    }
    let e: i64 = buf_free(st.exp)
    free(st.exp)
    free(st)
}

// The check of the identity MAIL FROM (mail_from, or postmaster@ and the
// name helo when it is empty) for the client at ip: the result, and res.
// receiver is the name of the receiver (for %{r}).
fn spf_check(c: *DnsConf, ip: *NetIp, helo: [u8], mail_from: [u8], receiver: [u8], res: *SpfResult) (r: i64) {
    // the local part and the domain: after the last @
    let at: i64 = 0 - 1
    for i in 0..mail_from.len {
        if mail_from[i] == '@' { mut at = i }
    }
    let local: [u8] = mail_text("postmaster")
    let dom: [u8] = helo
    mut res.helo = true
    if mail_from.len > 0 {
        mut res.helo = false
        mut dom = mail_from[at + 1..mail_from.len]
        if at > 0 { mut local = mail_from[0..at] }
    }
    mut r = spf_run(c, ip, helo, local, dom, receiver, res)
}

// The check of the identity HELO alone (RFC 7208, 2.3).
fn spf_helo(c: *DnsConf, ip: *NetIp, helo: [u8], receiver: [u8], res: *SpfResult) (r: i64) {
    mut res.helo = true
    mut r = spf_run(c, ip, helo, mail_text("postmaster"), helo, receiver, res)
}

// Gives back the slices of res.
fn spf_result_free(res: *SpfResult) {
    free(res.domain)
    free(res.exp)
}
