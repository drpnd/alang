// lib/dkim.al: DKIM signatures of mail checked (RFC 6376, with the
// algorithms of RFC 8301 and RFC 8463), and made (at the end of this
// file: dkim_signer, dkim_sign).
//
//   import "lib/dkim.al"
//
//   let c: *DnsConf = dns_conf()
//   let res: [DkimResult] = make([DkimResult], 8)   // at most 8 signatures
//   let n: i64 = dkim_verify(c, msg, res)
//   for i in 0..n {
//       res[i].result      // AUTH_PASS, AUTH_FAIL, AUTH_POLICY,
//                          // AUTH_TEMPERROR or AUTH_PERMERROR (lib/mail.al)
//       res[i].why         // why, in words ("" for a pass)
//       res[i].domain      // d=, res[i].selector s=, res[i].auid i=
//   }
//   dkim_results_free(res, n)
//
// msg is the whole message, its header and its body; lines that end in
// LF alone are taken as if they ended in CR LF.  Every DKIM-Signature
// field from the top is checked, as many as res holds (the bound on the
// work one message can ask for); n is 0 for a message without one
// (dkim=none).  dkim_verify_at(c, msg, res, now) takes the time (seconds
// since 1970) for t= and x=.
//
// A signature is checked as RFC 6376, section 6 says: its tags (v=1, a=,
// b=, bh=, c=, d=, h=, i=, l=, q=, s=, t=, x=; a tag twice or a tag that
// is not right is a permerror), the key of s=._domainkey.d= from DNS (its
// v=, h=, k=, p=, s= and t=; an empty p= is a revoked key), the hash of
// the body in its canonical form (simple or relaxed; only the first l=
// bytes with l=), the fields that h= names, each the last not yet taken
// from the bottom (a name with no field left adds nothing), and the
// signature over them: rsa-sha256 (RSASSA-PKCS1-v1_5) or ed25519-sha256
// (Ed25519 over the SHA-256 of the fields).  The results:
//
//   pass       the signature holds
//   fail       it does not, the hash of the body differs, x= is past,
//              or l= is longer than the body
//   policy     it holds, but with an RSA key below 1024 bits (RFC 8301)
//   temperror  no answer from DNS for the key now
//   permerror  a tag or the key is not right, no key, a revoked key,
//              rsa-sha1 (RFC 8301), From not in h=, i= outside d=
//
// A time in t= later than now is taken as it is (RFC 6376 lets a verifier
// choose).  With t=y in the key the result is as it is and res[i].testing
// is true: a program decides what testing means to it.  A signature that
// holds says only that the domain d= signed these bytes: what it means for
// the From of the message is what DMARC decides (lib/dmarc.al).
//
// Import it as import "lib/dkim.al" (it imports lib/mail.al, lib/dns.al,
// lib/base64.al, lib/x509.al, which brings lib/rsa.al and lib/ed25519.al,
// and lib/sha256.al).

import "lib/mail.al"
import "lib/dns.al"
import "lib/base64.al"
import "lib/x509.al"
import "lib/sha256.al"

const DKIM_RSA_SHA256 = 1
const DKIM_ED25519_SHA256 = 2

const DKIM_SIMPLE = 0
const DKIM_RELAXED = 1

struct DkimResult {
    result: i64,        // AUTH_PASS and the rest (lib/mail.al)
    why: string,        // why, in words; "" for a pass
    domain: [u8],       // d=, a slice of its own (empty when not read)
    selector: [u8],     // s=
    auid: [u8],         // i=, or @ and d= without it
    b: [u8],            // the first 12 characters of b=, for header.b
    algorithm: i64,     // DKIM_RSA_SHA256, DKIM_ED25519_SHA256, 0 another
    bits: i64,          // the size of the key in bits
    testing: bool,      // the key says t=y
    field: i64          // the place of its field in the fields of mail_head
}

// === Tags ===

// The tags of the tag-list v (RFC 6376, 3.2) into names and vals (views):
// how many, or -1 when v is not a tag-list, has a tag twice, or more tags
// than names holds.  A value keeps the white space inside it.
fn dkim_tags(v: [u8], names: [[u8]], vals: [[u8]]) (r: i64) {
    mut r = 0
    let i: i64 = 0
    let go: bool = true
    while go {
        // [FWS] tag-name [FWS] "=" [FWS] tag-value [FWS] then ";" or the end
        while i < v.len && dkim_fws(v[i]) {
            mut i = i + 1
        }
        if i >= v.len {
            mut go = false
        } else {
            let ns: i64 = i
            if !dkim_alpha(v[i]) {
                mut r = 0 - 1
                return
            }
            while i < v.len && (dkim_alpha(v[i]) || (v[i] >= '0' && v[i] <= '9') || v[i] == '_') {
                mut i = i + 1
            }
            let ne: i64 = i
            while i < v.len && dkim_fws(v[i]) {
                mut i = i + 1
            }
            if i >= v.len || v[i] != '=' {
                mut r = 0 - 1
                return
            }
            mut i = i + 1
            while i < v.len && dkim_fws(v[i]) {
                mut i = i + 1
            }
            let vs: i64 = i
            while i < v.len && v[i] != ';' {
                let c: i64 = v[i]
                if !dkim_fws(c) && (c < 0x21 || c > 0x7e) {
                    mut r = 0 - 1
                    return
                }
                mut i = i + 1
            }
            let ve: i64 = i
            while ve > vs && dkim_fws(v[ve - 1]) {
                mut ve = ve - 1
            }
            // a name twice is not right
            for j in 0..r {
                if dkim_eq(names[j], v[ns..ne]) {
                    mut r = 0 - 1
                    return
                }
            }
            if r >= names.len {
                mut r = 0 - 1
                return
            }
            mut names[r] = v[ns..ne]
            mut vals[r] = v[vs..ve]
            mut r = r + 1
            if i < v.len { mut i = i + 1 }
        }
    }
}

fn dkim_fws(c: i64) (r: bool) {
    mut r = c == ' ' || c == '\t' || c == '\r' || c == '\n'
}

fn dkim_alpha(c: i64) (r: bool) {
    mut r = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
}

// true when the bytes a and b are the same (case counts).
fn dkim_eq(a: [u8], b: [u8]) (r: bool) {
    mut r = a.len == b.len
    let i: i64 = 0
    while r && i < a.len {
        if a[i] != b[i] { mut r = false }
        mut i = i + 1
    }
}

// The value of the tag of the name s among n tags, or an empty slice
// (g_dkim_has says whether it was there).
fn dkim_tag(names: [[u8]], vals: [[u8]], n: i64, s: string) (r: [u8]) {
    mut g_dkim_has = false
    mut r = vals[0][0..0]
    for i in 0..n {
        if dkim_eq(names[i], mail_text(s)) {
            mut r = vals[i]
            mut g_dkim_has = true
        }
    }
}

let g_dkim_has: bool = false

// The bytes of v without its white space (FWS), a new slice.
fn dkim_squeeze(v: [u8]) (r: [u8]) {
    let n: i64 = 0
    for i in 0..v.len {
        if !dkim_fws(v[i]) { mut n = n + 1 }
    }
    mut r = dns_new(n)
    let at: i64 = 0
    for i in 0..v.len {
        if !dkim_fws(v[i]) {
            mut r[at] = v[i]
            mut at = at + 1
        }
    }
}

// The decimal number v (1 to 18 digits), or -1.
fn dkim_num(v: [u8]) (r: i64) {
    mut r = 0 - 1
    if v.len == 0 || v.len > 18 { return }
    mut r = 0
    for i in 0..v.len {
        if v[i] < '0' || v[i] > '9' {
            mut r = 0 - 1
            return
        }
        mut r = r * 10 + v[i] - '0'
    }
}

// true when the list v (items with colons between, white space around
// them) has the item s, in any case.
fn dkim_list_has(v: [u8], s: string) (r: bool) {
    mut r = false
    let i: i64 = 0
    while i <= v.len {
        let e: i64 = i
        while e < v.len && v[e] != ':' {
            mut e = e + 1
        }
        let a: i64 = i
        let b: i64 = e
        while a < b && dkim_fws(v[a]) {
            mut a = a + 1
        }
        while b > a && dkim_fws(v[b - 1]) {
            mut b = b - 1
        }
        if mail_is(v[a..b], s) { mut r = true }
        mut i = e + 1
    }
}

// true when d is a domain: labels of letters, digits, - and _ with dots
// between, 253 bytes at most.
fn dkim_domain_ok(d: [u8]) (r: bool) {
    mut r = d.len > 0 && d.len <= 253 && d[0] != '.' && d[d.len - 1] != '.'
    let label: i64 = 0
    for i in 0..d.len {
        let c: i64 = d[i]
        if c == '.' {
            if label == 0 { mut r = false }
            mut label = 0
        } else {
            mut label = label + 1
            if label > 63 { mut r = false }
            if !dkim_alpha(c) && !(c >= '0' && c <= '9') && c != '-' && c != '_' { mut r = false }
        }
    }
}

// true when the domain a is b or under b (any case).
fn dkim_under(a: [u8], b: [u8]) (r: bool) {
    mut r = mail_same(a, b)
    if !r && a.len > b.len + 1 && a[a.len - b.len - 1] == '.' {
        mut r = mail_same(a[a.len - b.len..a.len], b)
    }
}

// === Canonical forms (RFC 6376, 3.4) ===

// The body that starts at at of m (whose lines end in CR LF) in its
// canonical form c at the end of b: 1, or 0 without memory.
fn dkim_body(b: *Buf, m: [u8], at: i64, c: i64) (r: i64) {
    mut r = 1
    let start: i64 = b.len
    let i: i64 = at
    while i < m.len && r == 1 {
        // a line: up to its LF, which a CR comes before (a CR alone is a
        // byte of the line); the last one may have none
        let e: i64 = i
        while e < m.len && m[e] != '\n' {
            mut e = e + 1
        }
        let le: i64 = e
        if e < m.len && e > i && m[e - 1] == '\r' { mut le = e - 1 }
        if c == DKIM_RELAXED {
            // white space in a row as one space, none at the end
            let k: i64 = i
            let space: bool = false
            while k < le {
                if mail_wsp(m[k]) {
                    mut space = true
                } else {
                    if space { mut r = buf_byte(b, ' ') }
                    mut space = false
                    mut r = buf_byte(b, m[k])
                }
                mut k = k + 1
            }
        } else {
            mut r = buf_add(b, m[i..le])
        }
        mut r = buf_str(b, "\r\n")
        mut i = e + 1
    }
    // no empty lines at the end
    let go: bool = true
    while go {
        let n: i64 = b.len - start
        mut go = false
        if n == 2 || (n >= 4 && __byte_load(b.ptr, b.len - 4) == '\r' && __byte_load(b.ptr, b.len - 3) == '\n') {
            if __byte_load(b.ptr, b.len - 2) == '\r' && __byte_load(b.ptr, b.len - 1) == '\n' {
                mut b.len = b.len - 2
                mut go = true
            }
        }
    }
    // the simple form of an empty body is one CR LF
    if c == DKIM_SIMPLE && b.len == start { mut r = buf_str(b, "\r\n") }
}

// The field f (its raw bytes) in its canonical form c at the end of b,
// with CR LF after it when crlf: 1, or 0 without memory.
fn dkim_field(b: *Buf, raw: [u8], c: i64, crlf: bool) (r: i64) {
    mut r = 1
    if c == DKIM_SIMPLE {
        mut r = buf_add(b, raw)
    } else {
        // the name in lower case, no white space around the colon
        let i: i64 = 0
        while i < raw.len && raw[i] != ':' && !mail_wsp(raw[i]) {
            mut r = buf_byte(b, mail_lower(raw[i]))
            mut i = i + 1
        }
        while i < raw.len && raw[i] != ':' {
            mut i = i + 1
        }
        mut r = buf_byte(b, ':')
        mut i = i + 1
        // the value unfolded, white space in a row as one space, none at
        // its start and its end
        let space: bool = false
        let any: bool = false
        while i < raw.len {
            let ch: i64 = raw[i]
            if ch == '\r' || ch == '\n' {
                // a fold: the white space after it counts
            } else if mail_wsp(ch) {
                mut space = true
            } else {
                if space && any { mut r = buf_byte(b, ' ') }
                mut space = false
                mut any = true
                mut r = buf_byte(b, ch)
            }
            mut i = i + 1
        }
    }
    if crlf { mut r = buf_str(b, "\r\n") }
}

// The raw field of a DKIM-Signature with the value of its b= tag left out
// (the white space around it too), at the end of b.
fn dkim_without_b(b: *Buf, raw: [u8]) (r: i64) {
    mut r = 1
    // the value starts after the colon
    let colon: i64 = 0
    while colon < raw.len && raw[colon] != ':' {
        mut colon = colon + 1
    }
    let i: i64 = colon + 1
    let cut: i64 = 0 - 1
    let cut_end: i64 = 0 - 1
    while i < raw.len && cut < 0 {
        // a tag starts here: its name after white space
        let k: i64 = i
        while k < raw.len && dkim_fws(raw[k]) {
            mut k = k + 1
        }
        let ns: i64 = k
        while k < raw.len && raw[k] != '=' && raw[k] != ';' && !dkim_fws(raw[k]) {
            mut k = k + 1
        }
        let ne: i64 = k
        while k < raw.len && dkim_fws(raw[k]) {
            mut k = k + 1
        }
        let e: i64 = k
        while e < raw.len && raw[e] != ';' {
            mut e = e + 1
        }
        if ne == ns + 1 && raw[ns] == 'b' && k < raw.len && raw[k] == '=' {
            mut cut = k + 1
            mut cut_end = e
        }
        mut i = e + 1
    }
    if cut < 0 {
        mut r = buf_add(b, raw)
    } else {
        mut r = buf_add(b, raw[0..cut])
        mut r = buf_add(b, raw[cut_end..raw.len])
    }
}

// The fields that the list hl (names with colons between) names, from h of
// the message, each the last one not yet taken, in their canonical form c
// with CR LF, at the end of b.  used marks the fields taken (h.count);
// the field own (the signature itself, -1 for none) is never taken.
fn dkim_fields(b: *Buf, h: *MailHead, hl: [u8], c: i64, used: [u8], own: i64) (r: i64) {
    mut r = 1
    for j in 0..used.len {
        mut used[j] = 0
    }
    if own >= 0 && own < used.len { mut used[own] = 1 }
    let i: i64 = 0
    while i <= hl.len {
        let e: i64 = i
        while e < hl.len && hl[e] != ':' {
            mut e = e + 1
        }
        let a: i64 = i
        let z: i64 = e
        while a < z && dkim_fws(hl[a]) {
            mut a = a + 1
        }
        while z > a && dkim_fws(hl[z - 1]) {
            mut z = z - 1
        }
        if z > a {
            let k: i64 = h.count - 1
            let found: bool = false
            while k >= 0 && !found {
                if used[k] == 0 && mail_same(h.fields[k].name, hl[a..z]) {
                    mut used[k] = 1
                    mut found = true
                    mut r = dkim_field(b, h.fields[k].raw, c, true)
                }
                mut k = k - 1
            }
        }
        mut i = e + 1
    }
}

// === Keys ===

struct DkimKey {
    kind: i64,          // DKIM_RSA_SHA256 or DKIM_ED25519_SHA256, 0 none
    n: [u8],            // RSA: the modulus, the exponent (views into der)
    e: [u8],
    pk: [u8],           // Ed25519: the 32 bytes (a view into der)
    der: [u8],          // the bytes of p=, a slice of its own
    bits: i64,
    testing: bool,      // t=y
    strict: bool,       // t=s: i= in d= itself
    why: string         // why it is no key
}

// The key of the text t of a TXT record into k: true, or false (k.why
// says why).
fn dkim_key(t: [u8], k: *DkimKey) (r: bool) {
    mut r = false
    mut k.kind = 0
    mut k.bits = 0
    mut k.testing = false
    mut k.strict = false
    let names: [[u8]] = make([[u8]], 32)
    let vals: [[u8]] = make([[u8]], 32)
    let n: i64 = dkim_tags(t, names, vals)
    mut k.why = "the key record is not a tag-list"
    if n <= 0 {
        free(names)
        free(vals)
        return
    }
    let v: [u8] = dkim_tag(names, vals, n, "v")
    mut k.why = "the key record is not of DKIM1"
    if g_dkim_has && (!dkim_eq(v, mail_text("DKIM1")) || !dkim_eq(names[0], mail_text("v"))) {
        free(names)
        free(vals)
        return
    }
    let hv: [u8] = dkim_tag(names, vals, n, "h")
    mut k.why = "the key is not for SHA-256"
    if g_dkim_has && !dkim_list_has(hv, "sha256") {
        free(names)
        free(vals)
        return
    }
    let sv: [u8] = dkim_tag(names, vals, n, "s")
    mut k.why = "the key is not for mail"
    if g_dkim_has && !dkim_list_has(sv, "*") && !dkim_list_has(sv, "email") {
        free(names)
        free(vals)
        return
    }
    let tv: [u8] = dkim_tag(names, vals, n, "t")
    if g_dkim_has {
        mut k.testing = dkim_list_has(tv, "y")
        mut k.strict = dkim_list_has(tv, "s")
    }
    let kv: [u8] = dkim_tag(names, vals, n, "k")
    let kind: i64 = DKIM_RSA_SHA256
    if g_dkim_has {
        mut kind = 0
        if mail_is(kv, "rsa") { mut kind = DKIM_RSA_SHA256 }
        if mail_is(kv, "ed25519") { mut kind = DKIM_ED25519_SHA256 }
    }
    mut k.why = "a key of a kind this checker does not know"
    if kind == 0 {
        free(names)
        free(vals)
        return
    }
    let pv: [u8] = dkim_tag(names, vals, n, "p")
    mut k.why = "the key record has no p="
    if !g_dkim_has {
        free(names)
        free(vals)
        return
    }
    let p: [u8] = dkim_squeeze(pv)
    free(names)
    free(vals)
    mut k.why = "the key is revoked (p= is empty)"
    if p.len == 0 {
        free(p)
        return
    }
    let der: [u8] = make([u8], b64_size(p))
    let dn: i64 = b64_into(der, p)
    free(p)
    mut k.der = der
    mut k.why = "p= is not base64"
    if dn < 0 { return }
    let d: [u8] = der[0..dn]
    if kind == DKIM_ED25519_SHA256 {
        mut k.why = "the Ed25519 key is not 32 bytes"
        if dn != 32 { return }
        mut k.pk = d
        mut k.bits = 256
    } else {
        // SubjectPublicKeyInfo, or (as RFC 6376 has it) RSAPublicKey
        let x = make(X509)
        let s: i64 = der_want(d, 0, dn, 0x30)
        let whole: bool = s >= 0 && g_der_end == dn
        let ok: bool = whole && x509_spki(d, s, dn, x) && x.key_kind == x509_rsa()
        if ok {
            mut k.n = x.rsa_n
            mut k.e = x.rsa_e
        } else if whole {
            let a: i64 = der_want(d, s, dn, 2)
            let ae: i64 = g_der_end
            let b: i64 = der_want(d, ae, dn, 2)
            if a >= 0 && b >= 0 && g_der_end == dn && ae - a >= 2 && d[a] < 128 && g_der_end > b && d[b] < 128 {
                mut k.n = d[a..ae]
                mut k.e = d[b..g_der_end]
                mut ok = true
            }
        }
        free(x)
        mut k.why = "p= is no RSA key"
        if !ok { return }
        let nb: [u8] = rsa_strip(k.n)
        mut k.why = "the RSA key is not of 512 to 8192 bits"
        if nb.len < 64 || nb.len > 1024 || k.e.len > 8 { return }
        mut k.bits = nb.len * 8
        let top: i64 = nb[0]
        while top < 128 {
            mut k.bits = k.bits - 1
            mut top = top * 2
        }
    }
    mut k.kind = kind
    mut k.why = ""
    mut r = true
}

// === Checking ===

// The words of a result: a string that lives as long as the program.
fn dkim_set(res: *DkimResult, result: i64, why: string) (r: i64) {
    mut res.result = result
    mut res.why = why
    mut r = 0
}

// A new copy of the bytes v.
fn dkim_copy(v: [u8]) (r: [u8]) {
    mut r = dns_new(v.len)
    for i in 0..v.len {
        mut r[i] = v[i]
    }
}

// A new copy of the bytes v in place of the slice old, which goes back.
fn dkim_put(old: [u8], v: [u8]) (r: [u8]) {
    free(old)
    mut r = dkim_copy(v)
}

// The signature of the field fi of the message m (lines in CR LF, header
// h) checked into res, with the keys from DNS through c, at the time now;
// bodies keeps the canonical bodies (simple, relaxed) once made.
fn dkim_check(c: *DnsConf, m: [u8], h: *MailHead, fi: i64, now: i64, res: *DkimResult, bodies: [Buf]) (r: i64) {
    mut r = 0
    let raw: [u8] = h.fields[fi].raw
    let names: [[u8]] = make([[u8]], 32)
    let vals: [[u8]] = make([[u8]], 32)
    let n: i64 = dkim_tags(h.fields[fi].value, names, vals)
    if n <= 0 {
        mut r = dkim_set(res, AUTH_PERMERROR, "the signature is not a tag-list")
        free(names)
        free(vals)
        return
    }
    // the tags it must have
    let v: [u8] = dkim_tag(names, vals, n, "v")
    let has_v: bool = g_dkim_has
    let a: [u8] = dkim_tag(names, vals, n, "a")
    let has_a: bool = g_dkim_has
    let bv: [u8] = dkim_tag(names, vals, n, "b")
    let has_b: bool = g_dkim_has
    let bh: [u8] = dkim_tag(names, vals, n, "bh")
    let has_bh: bool = g_dkim_has
    let d: [u8] = dkim_tag(names, vals, n, "d")
    let has_d: bool = g_dkim_has
    let hl: [u8] = dkim_tag(names, vals, n, "h")
    let has_h: bool = g_dkim_has
    let s: [u8] = dkim_tag(names, vals, n, "s")
    let has_s: bool = g_dkim_has
    if has_d && dkim_domain_ok(d) { mut res.domain = dkim_put(res.domain, d) }
    if has_s { mut res.selector = dkim_put(res.selector, s) }
    if has_b {
        let sq: [u8] = dkim_squeeze(bv)
        let k: i64 = sq.len
        if k > 12 { mut k = 12 }
        mut res.b = dkim_put(res.b, sq[0..k])
        free(sq)
    }
    let why: string = ""
    if !has_v || !has_a || !has_b || !has_bh || !has_d || !has_h || !has_s {
        mut why = "a tag that a signature must have is missing"
    } else if !dkim_eq(v, mail_text("1")) {
        mut why = "a version of DKIM other than 1"
    } else if !dkim_domain_ok(d) {
        mut why = "d= is not a domain"
    } else if s.len == 0 || s.len > 253 {
        mut why = "s= is not a selector"
    } else if !dkim_list_has(hl, "from") {
        mut why = "the From field is not signed (h=)"
    }
    if mail_is(a, "rsa-sha256") { mut res.algorithm = DKIM_RSA_SHA256 }
    if mail_is(a, "ed25519-sha256") { mut res.algorithm = DKIM_ED25519_SHA256 }
    if str_len(why) == 0 && res.algorithm == 0 {
        mut why = "an algorithm this checker does not know"
        if mail_is(a, "rsa-sha1") { mut why = "rsa-sha1 is not taken any more (RFC 8301)" }
    }
    // c=: header/body
    let ch: i64 = DKIM_SIMPLE
    let cb: i64 = DKIM_SIMPLE
    let cv: [u8] = dkim_tag(names, vals, n, "c")
    if g_dkim_has && str_len(why) == 0 {
        let slash: i64 = 0
        while slash < cv.len && cv[slash] != '/' {
            mut slash = slash + 1
        }
        let c1: [u8] = cv[0..slash]
        if mail_is(c1, "relaxed") {
            mut ch = DKIM_RELAXED
        } else if !mail_is(c1, "simple") {
            mut why = "c= is not simple or relaxed"
        }
        if slash < cv.len {
            let c2: [u8] = cv[slash + 1..cv.len]
            if mail_is(c2, "relaxed") {
                mut cb = DKIM_RELAXED
            } else if !mail_is(c2, "simple") {
                mut why = "c= is not simple or relaxed"
            }
        }
    }
    // i=: in d=
    let iv: [u8] = dkim_tag(names, vals, n, "i")
    let has_i: bool = g_dkim_has
    let idom: [u8] = d
    if has_i && str_len(why) == 0 {
        let at: i64 = 0 - 1
        for j in 0..iv.len {
            if iv[j] == '@' { mut at = j }
        }
        if at < 0 {
            mut why = "i= is not an identity"
        } else {
            mut idom = iv[at + 1..iv.len]
            if !dkim_under(idom, d) { mut why = "i= is not in the domain d=" }
        }
    }
    if has_i {
        mut res.auid = dkim_put(res.auid, iv)
    } else if has_d {
        free(res.auid)
        mut res.auid = dns_new(d.len + 1)
        mut res.auid[0] = '@'
        for j in 0..d.len {
            mut res.auid[j + 1] = d[j]
        }
    }
    // l=, q=, t=, x=
    let lv: [u8] = dkim_tag(names, vals, n, "l")
    let limit: i64 = 0 - 1
    if g_dkim_has && str_len(why) == 0 {
        mut limit = dkim_num(lv)
        if limit < 0 { mut why = "l= is not a number" }
    }
    let qv: [u8] = dkim_tag(names, vals, n, "q")
    if g_dkim_has && str_len(why) == 0 && !dkim_list_has(qv, "dns/txt") { mut why = "q= has no dns/txt" }
    let tv: [u8] = dkim_tag(names, vals, n, "t")
    let has_t: bool = g_dkim_has
    let t: i64 = dkim_num(tv)
    if has_t && t < 0 && str_len(why) == 0 { mut why = "t= is not a number" }
    let xv: [u8] = dkim_tag(names, vals, n, "x")
    let has_x: bool = g_dkim_has
    let x: i64 = dkim_num(xv)
    if has_x && x < 0 && str_len(why) == 0 { mut why = "x= is not a number" }
    if has_t && has_x && x >= 0 && t >= 0 && x < t && str_len(why) == 0 { mut why = "x= is before t=" }
    // the hash of the body and the signature
    let bhb: [u8] = make([u8], 48)
    let bhn: i64 = 0 - 1
    if str_len(why) == 0 {
        let sq: [u8] = dkim_squeeze(bh)
        if sq.len <= 64 { mut bhn = b64_into(bhb, sq) }
        free(sq)
        if bhn != 32 { mut why = "bh= is not the base64 of 32 bytes" }
    }
    let sig: [u8] = make([u8], b64_size(bv))
    let sn: i64 = 0 - 1
    if str_len(why) == 0 {
        mut sn = b64_into(sig, bv)
        if sn <= 0 { mut why = "b= is not base64" }
    }
    if str_len(why) > 0 {
        mut r = dkim_set(res, AUTH_PERMERROR, why)
        free(names)
        free(vals)
        free(bhb)
        free(sig)
        return
    }
    if has_x && now > x {
        mut r = dkim_set(res, AUTH_FAIL, "the signature has expired (x=)")
        free(names)
        free(vals)
        free(bhb)
        free(sig)
        return
    }
    // the body
    let body: *Buf = &bodies[cb]
    if body.cap == 0 { let e: i64 = dkim_body(body, m, h.body, cb) }
    let bb: [u8] = buf_view(body)
    let bad_l: bool = false
    if limit >= 0 {
        if limit > bb.len {
            mut bad_l = true
        } else {
            mut bb = bb[0..limit]
        }
    }
    let digest: [u8] = make([u8], 32)
    let e: i64 = sha256(bb, digest)
    let same: bool = !bad_l
    for j in 0..32 {
        if digest[j] != bhb[j] { mut same = false }
    }
    // the key
    let key = make(DkimKey)
    let got: i64 = 0
    if same {
        let qn = make(Buf)
        mut e = buf_init(qn, 300)
        mut e = buf_add(qn, s)
        mut e = buf_str(qn, "._domainkey.")
        mut e = buf_add(qn, d)
        let texts: [[u8]] = make([[u8]], 4)
        mut got = dns_txt_with(c, buf_view(qn), texts)
        if got == 0 - 2 {
            mut why = "no answer from DNS for the key"
        } else if got <= 0 {
            mut why = "no key for the signature"
        } else {
            // the first record that is a key
            let ok: bool = false
            let first: string = ""
            for j in 0..got {
                if !ok {
                    if key.der.len > 0 { free(key.der) }
                    mut key.der = key.der[0..0]
                    mut ok = dkim_key(texts[j], key)
                    if j == 0 { mut first = key.why }
                }
            }
            if !ok { mut why = first }
            if ok && key.kind != res.algorithm { mut why = "the key is not of the algorithm a=" }
            if ok && key.strict && !mail_same(idom, d) { mut why = "the key wants i= in d= itself (t=s)" }
            dns_free_all(texts, got)
        }
        free(texts)
        mut e = buf_free(qn)
        free(qn)
    }
    if bad_l {
        mut r = dkim_set(res, AUTH_FAIL, "l= is longer than the body")
    } else if !same {
        mut r = dkim_set(res, AUTH_FAIL, "the hash of the body differs (bh=)")
    } else if got == 0 - 2 {
        mut r = dkim_set(res, AUTH_TEMPERROR, why)
    } else if str_len(why) > 0 {
        mut r = dkim_set(res, AUTH_PERMERROR, why)
    } else {
        mut res.bits = key.bits
        mut res.testing = key.testing
        // the fields, then this one without b=, as a whole
        let hb = make(Buf)
        mut e = buf_init(hb, 4096)
        let used: [u8] = make([u8], h.count + 1)
        mut e = dkim_fields(hb, h, hl, ch, used, fi)
        let own = make(Buf)
        mut e = buf_init(own, raw.len + 16)
        mut e = dkim_without_b(own, raw)
        mut e = dkim_field(hb, buf_view(own), ch, false)
        mut e = sha256(buf_view(hb), digest)
        let ok: bool = false
        if res.algorithm == DKIM_RSA_SHA256 {
            mut ok = rsa_verify_pkcs1(key.n, key.e, 256, digest, sig[0..sn])
        } else {
            mut ok = ed25519_verify(key.pk, digest, sig[0..sn]) == 1
        }
        if !ok {
            mut r = dkim_set(res, AUTH_FAIL, "the signature does not hold")
        } else if key.kind == DKIM_RSA_SHA256 && key.bits < 1024 {
            mut r = dkim_set(res, AUTH_POLICY, "an RSA key below 1024 bits (RFC 8301)")
        } else {
            mut r = dkim_set(res, AUTH_PASS, "")
        }
        mut e = buf_free(hb)
        mut e = buf_free(own)
        free(hb)
        free(own)
        free(used)
    }
    if key.der.len > 0 { free(key.der) }
    free(key)
    free(digest)
    free(names)
    free(vals)
    free(bhb)
    free(sig)
}

// The DKIM signatures of the message msg checked with the keys from DNS
// through c, now: how many results there are in res.
fn dkim_verify(c: *DnsConf, msg: [u8], res: [DkimResult]) (r: i64) {
    mut r = dkim_verify_at(c, msg, res, __time_ns() / 1000000000)
}

// The same at the time now (seconds since 1970).
fn dkim_verify_at(c: *DnsConf, msg: [u8], res: [DkimResult], now: i64) (r: i64) {
    mut r = 0
    let m: [u8] = mail_crlf(msg)
    let copied: bool = g_mail_copy
    let h: *MailHead = mail_head(m, 1000)
    let bodies: [Buf] = make([Buf], 2)
    for i in 0..h.count {
        if r < res.len && mail_is(h.fields[i].name, "dkim-signature") {
            mut res[r] = DkimResult { result: AUTH_PERMERROR, why: "", algorithm: 0, bits: 0, testing: false, field: i }
            mut res[r].domain = dns_new(0)
            mut res[r].selector = dns_new(0)
            mut res[r].auid = dns_new(0)
            mut res[r].b = dns_new(0)
            let e: i64 = dkim_check(c, m, h, i, now, &res[r], bodies)
            mut r = r + 1
        }
    }
    let e: i64 = buf_free(&bodies[0])
    mut e = buf_free(&bodies[1])
    free(bodies)
    mail_head_free(h)
    if copied { free(m) }
}

// Gives back the slices of the n results that dkim_verify put into res.
fn dkim_results_free(res: [DkimResult], n: i64) {
    for i in 0..n {
        free(res[i].domain)
        free(res[i].selector)
        free(res[i].auid)
        free(res[i].b)
    }
}

// === Signing (RFC 6376, 5; RFC 8463) ===
//
//   let k: *DkimSigner = dkim_signer(pem, "example.com", "sel")   // 0: g_dkim_err says why
//   let b = make(Buf)
//   let e: i64 = dkim_sign(k, msg, DKIM_FIELDS, now, b)   // the field, with CR LF
//   // the message that goes out is the field, then msg
//   dkim_signer_free(k)
//
// The key is a private key in PEM: RSA ("PRIVATE KEY" of PKCS #8 or "RSA
// PRIVATE KEY" of PKCS #1; 1024 bits or more, rsa-sha256) or Ed25519
// ("PRIVATE KEY" of PKCS #8, ed25519-sha256), marked secret: the time of a
// signature does not depend on it (lib/rsa.al, lib/ed25519.al).  The
// signature is relaxed/relaxed, with t= (now) and h= the names of fields
// that the message has (each as often as it has it; From once more, so
// that a From added later breaks the signature), bh= the hash of the whole
// body.

const DKIM_FIELDS = "from:to:cc:subject:date:message-id:reply-to:in-reply-to:references:mime-version:content-type:content-transfer-encoding:list-id:list-unsubscribe"

struct DkimSigner {
    algorithm: i64,     // DKIM_RSA_SHA256 or DKIM_ED25519_SHA256
    rsa: *RsaKey,       // the key of RSA
    ed: [u8],           // the secret of Ed25519 (32 bytes)
    domain: [u8],       // d=
    selector: [u8]      // s=
}

let g_dkim_err: string = ""

// The Ed25519 key of the PKCS #8 der (RFC 8410) into out (32 bytes): 0,
// or -1 when it is not one.
fn dkim_ed25519_der(der: [u8], out: [u8]) (r: i64) secret der {
    mut r = 0 - 1
    let o: i64 = rsa_pkcs8(der)
    if o < 0 || !rsa_is(der, g_rsa_oid, g_rsa_oid_len, "2b6570") { return }
    // CurvePrivateKey: an OCTET STRING of 32 bytes
    let oe: i64 = g_rsa_end
    let v: i64 = rsa_der_want(der, o, oe, 4)
    if v < 0 || g_rsa_end - v != 32 { return }
    for i in 0..32 {
        mut out[i] = der[v + i]
    }
    mut r = 0
}

// A signer for the domain with the selector and the private key of the
// PEM text pem: 0 when the key cannot be read (g_dkim_err says why).
fn dkim_signer(pem: [u8], domain: string, selector: string) (r: *DkimSigner) secret pem {
    mut r = 0
    mut g_dkim_err = "the domain or the selector is not a name"
    let d: [u8] = mail_text(domain)
    let s: [u8] = mail_text(selector)
    if !dkim_domain_ok(d) || !dkim_domain_ok(s) { return }
    let der: [u8] = make([u8], pem.len)
    let n: i64 = rsa_pem(pem, der)
    let k = make(DkimSigner)
    let e: i64 = 0 - 1
    mut g_dkim_err = "no private key in the PEM (PKCS #8 or PKCS #1)"
    if g_rsa_pem == 3 { mut g_dkim_err = "the key is encrypted" }
    if n > 0 && g_rsa_pem == 1 {
        mut k.ed = make([u8], 32)
        mut e = dkim_ed25519_der(der[0..n], k.ed)
        if e == 0 {
            mut k.algorithm = DKIM_ED25519_SHA256
        } else {
            free(k.ed)
            mut k.ed = k.ed[0..0]
        }
    }
    if e < 0 && n > 0 && (g_rsa_pem == 1 || g_rsa_pem == 2) {
        mut k.rsa = make(RsaKey)
        mut e = rsa_key_der(der[0..n], k.rsa)
        if e == 0 {
            mut k.algorithm = DKIM_RSA_SHA256
            if k.rsa.k < 128 {
                mut e = 0 - 1
                mut g_dkim_err = "an RSA key below 1024 bits (RFC 8301)"
            }
        }
    }
    for i in 0..der.len {
        mut der[i] = 0
    }
    free(der)
    if e < 0 {
        dkim_signer_free(k)
        return
    }
    mut k.domain = dkim_copy(d)
    mut k.selector = dkim_copy(s)
    mut g_dkim_err = ""
    mut r = k
}

fn dkim_signer_free(k: *DkimSigner) {
    if k.rsa != 0 { rsa_key_free(k.rsa) }
    for i in 0..k.ed.len {
        mut k.ed[i] = 0
    }
    if k.ed.len > 0 { free(k.ed) }
    if k.domain.len > 0 { free(k.domain) }
    if k.selector.len > 0 { free(k.selector) }
    free(k)
}

// A tag of the signature at the end of b, on a new line when the line
// would be longer than 78: the column after it.
fn dkim_put_tag(b: *Buf, tag: [u8], col: i64) (r: i64) {
    mut r = col
    let e: i64 = 0
    if col + tag.len + 2 > 78 {
        mut e = buf_str(b, "\r\n\t")
        mut r = 8
    } else if col > 8 {
        mut e = buf_byte(b, ' ')
        mut r = r + 1
    }
    mut e = buf_add(b, tag)
    mut e = buf_byte(b, ';')
    mut r = r + tag.len + 1
}

// The DKIM-Signature field of the message msg signed with k, the fields
// of the names of the list fields (with colons between, as DKIM_FIELDS)
// that it has, at the time now (seconds since 1970), at the end of out
// with CR LF after it: 0, or -1 when the message has no From, -2 when the
// signature could not be made.
fn dkim_sign(k: *DkimSigner, msg: [u8], fields: string, now: i64, out: *Buf) (r: i64) {
    mut r = 0 - 1
    let m: [u8] = mail_crlf(msg)
    let copied: bool = g_mail_copy
    let h: *MailHead = mail_head(m, 1000)
    let e: i64 = 0
    if mail_count(h, "from") < 1 {
        mut g_dkim_err = "the message has no From"
    } else {
        // h=: the names that the message has, each as often as it has it
        let hl = make(Buf)
        let f: [u8] = mail_text(fields)
        let i: i64 = 0
        while i <= f.len {
            let j: i64 = i
            while j < f.len && f[j] != ':' {
                mut j = j + 1
            }
            let name: [u8] = f[i..j]
            if name.len > 0 {
                let n: i64 = 0
                for q in 0..h.count {
                    if mail_same(h.fields[q].name, name) { mut n = n + 1 }
                }
                if mail_is(name, "from") { mut n = n + 1 }
                for q in 0..n {
                    if hl.len > 0 { mut e = buf_byte(hl, ':') }
                    for c in 0..name.len {
                        mut e = buf_byte(hl, mail_lower(name[c]))
                    }
                }
            }
            mut i = j + 1
        }
        // the hash of the body
        let body = make(Buf)
        mut e = dkim_body(body, m, h.body, DKIM_RELAXED)
        let digest: [u8] = make([u8], 32)
        mut e = sha256(buf_view(body), digest)
        // the field with b= empty
        let sf = make(Buf)
        mut e = buf_init(sf, 512)
        mut e = buf_str(sf, "DKIM-Signature: v=1;")
        let col: i64 = 20
        let t = make(Buf)
        if k.algorithm == DKIM_RSA_SHA256 { mut e = buf_str(t, "a=rsa-sha256") } else { mut e = buf_str(t, "a=ed25519-sha256") }
        mut col = dkim_put_tag(sf, buf_view(t), col)
        mut col = dkim_put_tag(sf, mail_text("c=relaxed/relaxed"), col)
        mut e = buf_clear(t)
        mut e = buf_str(t, "d=")
        mut e = buf_add(t, k.domain)
        mut col = dkim_put_tag(sf, buf_view(t), col)
        mut e = buf_clear(t)
        mut e = buf_str(t, "s=")
        mut e = buf_add(t, k.selector)
        mut col = dkim_put_tag(sf, buf_view(t), col)
        mut e = buf_clear(t)
        mut e = buf_str(t, "t=")
        mut e = buf_num(t, now)
        mut col = dkim_put_tag(sf, buf_view(t), col)
        // h= in lines of 70 at most, folded at its colons
        let hv: [u8] = buf_view(hl)
        mut e = buf_str(sf, "\r\n\th=")
        mut col = 10
        let a: i64 = 0
        while a < hv.len {
            let z: i64 = a
            while z < hv.len && hv[z] != ':' {
                mut z = z + 1
            }
            if col + z - a + 1 > 76 {
                mut e = buf_str(sf, "\r\n\t ")
                mut col = 9
            }
            mut e = buf_add(sf, hv[a..z])
            mut col = col + z - a
            if z < hv.len {
                mut e = buf_byte(sf, ':')
                mut col = col + 1
            }
            mut a = z + 1
        }
        mut e = buf_str(sf, ";\r\n\tbh=")
        mut e = b64_put(sf, digest)
        mut e = buf_str(sf, ";\r\n\tb=")
        // what is signed: the fields, then this one
        let hb = make(Buf)
        mut e = buf_init(hb, 4096)
        let used: [u8] = make([u8], h.count + 1)
        mut e = dkim_fields(hb, h, hv, DKIM_RELAXED, used, 0 - 1)
        mut e = dkim_field(hb, buf_view(sf), DKIM_RELAXED, false)
        mut e = sha256(buf_view(hb), digest)
        let sig: [u8] = make([u8], 1024)
        let sn: i64 = 0 - 1
        if k.algorithm == DKIM_RSA_SHA256 {
            if rsa_sign_pkcs1(k.rsa.n, k.rsa.e, k.rsa.d, 256, digest, sig[0..k.rsa.k]) == 0 { mut sn = k.rsa.k }
        } else {
            if ed25519_sign(sig[0..64], k.ed, digest) == 0 { mut sn = 64 }
        }
        if sn < 0 {
            mut g_dkim_err = "the signature could not be made"
            mut r = 0 - 2
        } else {
            // b= in lines of 64 characters
            let bb = make(Buf)
            mut e = b64_put(bb, sig[0..sn])
            let bv: [u8] = buf_view(bb)
            let q: i64 = 0
            while q < bv.len {
                let z: i64 = q + 64
                if z > bv.len { mut z = bv.len }
                if q > 0 { mut e = buf_str(sf, "\r\n\t  ") }
                mut e = buf_add(sf, bv[q..z])
                mut q = z
            }
            mut e = buf_str(sf, "\r\n")
            mut e = buf_add(out, buf_view(sf))
            mut e = buf_free(bb)
            free(bb)
            mut r = 0
        }
        free(sig)
        free(used)
        free(digest)
        mut e = buf_free(hl)
        mut e = buf_free(body)
        mut e = buf_free(sf)
        mut e = buf_free(t)
        mut e = buf_free(hb)
        free(hl)
        free(body)
        free(sf)
        free(t)
        free(hb)
    }
    mail_head_free(h)
    if copied { free(m) }
}
