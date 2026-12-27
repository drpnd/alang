// lib/x509.al: certificates of X.509 (RFC 5280) and their check against
// the roots of the Web PKI, for the client side of TLS (lib/tls.al).
//
//   let s: *X509Store = x509_store()
//   let n: i64 = x509_system_roots(s)       // the system's store of roots,
//                                           // or x509_store_file(s, path),
//                                           // x509_store_pem(s, pem)
//   let e: i64 = x509_check(s, chain, "imap.example.com", now)
//   // 0: the chain (DER, the server's certificate first) goes up to a
//   // root of s, every certificate on the way is valid at the time now
//   // (seconds since 1970, 0 for the clock) and may sign the next, and the
//   // first is for the name; else an error number, and g_x509_err says
//   // what is wrong
//
// What is checked: the DER of each certificate, with every length within
// its element; the signatures, by RSA (PKCS #1 v1.5 and PSS, SHA-256,
// SHA-384, SHA-512), ECDSA (P-256, P-384), Ed25519 and ML-DSA-65; the
// times of validity; basicConstraints (a CA, and the length of the path
// below it), keyUsage, extendedKeyUsage (serverAuth); nameConstraints
// for DNS names and IP addresses; and the name of the server against the
// DNS names and IP addresses of subjectAltName (RFC 9525: a wildcard
// stands for the whole first label only; the common name does not
// count).  A certificate with a critical extension that this file does
// not know is refused.  Issuers are found by their names (the bytes of
// the DER), the roots first, then the other certificates of the chain,
// trying every way up to 8 certificates long.  Revocation (OCSP, CRLs)
// and the logs of Certificate Transparency are not checked.
//
// Import it as import "lib/x509.al" (it imports lib/rsa.al, lib/p384.al,
// lib/p256.al, lib/ed25519.al, lib/mldsa.al, lib/net.al and lib/os.al).

import "lib/rsa.al"
import "lib/p384.al"
import "lib/p256.al"
import "lib/ed25519.al"
import "lib/mldsa.al"
import "lib/net.al"
import "lib/os.al"

let g_x509_err: string = ""
let g_der_tag: i64 = 0
let g_der_end: i64 = 0

// The kinds of keys.
fn x509_rsa() (r: i64) { 1 }
fn x509_ec256() (r: i64) { 2 }
fn x509_ec384() (r: i64) { 3 }
fn x509_ed25519() (r: i64) { 4 }
fn x509_mldsa65() (r: i64) { 5 }

// A certificate: views into its DER, which the caller keeps.
struct X509 {
    der: [u8],          // the whole certificate
    tbs: [u8],          // the part that is signed, with its tag
    alg: [u8],          // the AlgorithmIdentifier of the signature, whole
    sig: [u8],          // the bits of the signature
    issuer: [u8],       // the Name of the issuer, whole
    subject: [u8],
    not_before: i64,    // seconds since 1970
    not_after: i64,
    key_kind: i64,      // x509_rsa() ..., 0 for another key
    key: [u8],          // the point of EC, Ed25519 or ML-DSA; the
                        // RSAPublicKey of RSA
    rsa_n: [u8],        // RSA: the modulus and the exponent
    rsa_e: [u8],
    ca: i64,            // basicConstraints: 1 a CA, 0 not, -1 none
    path_len: i64,      // the most CAs below it, -1 any
    usage: i64,         // keyUsage: its first two bytes, -1 none
    eku: i64,           // extendedKeyUsage: 0 none, 1 serverAuth (or any),
                        // 2 without serverAuth
    san: [u8],          // the GeneralNames of subjectAltName (inside)
    permitted: [u8],    // nameConstraints: the subtrees (inside)
    excluded: [u8]
}

// --- DER ---

// The element at at of p, which must end by end: where its value starts
// (g_der_tag its tag, g_der_end where it ends), or -1 when it does not fit
// or is not DER.
fn der_at(p: [u8], at: i64, end: i64) (r: i64) {
    mut r = -1
    if at < 0 || end > p.len || at + 2 > end { return }
    let tag: i64 = p[at]
    // tags of one byte only
    if (tag & 31) == 31 { return }
    let n: i64 = p[at + 1]
    let i: i64 = at + 2
    if n >= 128 {
        let k: i64 = n - 128
        if k == 0 || k > 4 || i + k > end { return }
        // the shortest form: no zero in front, and 128 or more
        if p[i] == 0 { return }
        mut n = 0
        for j in 0..k {
            mut n = n * 256 + p[i + j]
        }
        if n < 128 { return }
        mut i = i + k
    }
    if n > end - i { return }
    mut g_der_tag = tag
    mut g_der_end = i + n
    mut r = i
}

// The element at at, which must have the tag: where its value starts, or
// -1.
fn der_want(p: [u8], at: i64, end: i64, tag: i64) (r: i64) {
    mut r = der_at(p, at, end)
    if r >= 0 && g_der_tag != tag { mut r = -1 }
}

// 1 when the n bytes of p at at are the hex digits h.
fn der_is(p: [u8], at: i64, n: i64, h: string) (r: bool) {
    mut r = n * 2 == str_len(h) && at >= 0 && at + n <= p.len
    let i: i64 = 0
    while r && i < n {
        let a: i64 = str_at(h, 2 * i)
        let b: i64 = str_at(h, 2 * i + 1)
        let v: i64 = 0
        if a >= 97 { mut v = (a - 87) * 16 } else { mut v = (a - 48) * 16 }
        if b >= 'a' { mut v = v + b - 87 } else { mut v = v + b - '0' }
        if p[at + i] != v { mut r = false }
        mut i = i + 1
    }
}

// The days from 1970-01-01 to the date (Howard Hinnant's days_from_civil).
fn x509_days(y: i64, m: i64, d: i64) (r: i64) {
    let yy: i64 = y
    if m <= 2 { mut yy = y - 1 }
    let era: i64 = yy / 400
    let yoe: i64 = yy - era * 400
    let mp: i64 = (m + 9) % 12
    let doy: i64 = (153 * mp + 2) / 5 + d - 1
    let doe: i64 = yoe * 365 + yoe / 4 - yoe / 100 + doy
    mut r = era * 146097 + doe - 719468
}

// The time of a UTCTime (tag 23) or GeneralizedTime (24) of n bytes at at:
// seconds since 1970, or -1 when it is not one in the form of RFC 5280
// (with seconds and Z).
fn x509_time(p: [u8], tag: i64, at: i64, n: i64) (r: i64) {
    mut r = -1
    let k: i64 = 0
    if tag == 23 && n == 13 { mut k = 2 }
    if tag == 24 && n == 15 { mut k = 4 }
    if k == 0 || p[at + n - 1] != 'Z' { return }
    for i in 0..n - 1 {
        if p[at + i] < '0' || p[at + i] > '9' { return }
    }
    let y: i64 = 0
    for i in 0..k {
        mut y = y * 10 + p[at + i] - '0'
    }
    if k == 2 {
        if y < 50 { mut y = y + 2000 } else { mut y = y + 1900 }
    }
    let q: i64 = at + k
    let mo: i64 = (p[q] - '0') * 10 + p[q + 1] - '0'
    let d: i64 = (p[q + 2] - '0') * 10 + p[q + 3] - '0'
    let hh: i64 = (p[q + 4] - '0') * 10 + p[q + 5] - '0'
    let mi: i64 = (p[q + 6] - '0') * 10 + p[q + 7] - '0'
    let ss: i64 = (p[q + 8] - '0') * 10 + p[q + 9] - '0'
    if mo < 1 || mo > 12 || d < 1 || d > 31 || hh > 23 || mi > 59 || ss > 59 { return }
    mut r = x509_days(y, mo, d) * 86400 + hh * 3600 + mi * 60 + ss
}

// The INTEGER of DER at at as up to n big-endian bytes into out (from the
// right, zeros in front): true, or false when it is no INTEGER that fits
// or is negative.
fn der_uint(p: [u8], at: i64, end: i64, out: [u8]) (r: bool) {
    mut r = false
    let v: i64 = der_want(p, at, end, 2)
    if v < 0 { return }
    let e: i64 = g_der_end
    if e == v || p[v] >= 128 { return }
    // one zero in front only for a top bit
    if e - v > 1 && p[v] == 0 && p[v + 1] < 128 { return }
    let s: i64 = v
    if p[v] == 0 { mut s = v + 1 }
    if e - s > out.len { return }
    for i in 0..out.len {
        mut out[i] = 0
    }
    for i in s..e {
        mut out[out.len - (e - i)] = p[i]
    }
    mut r = true
}

// --- the parts of a certificate ---

// The SubjectPublicKeyInfo at at (its value from v to e) into c.
fn x509_spki(p: [u8], v: i64, e: i64, c: *X509) (r: bool) {
    mut r = false
    let a: i64 = der_want(p, v, e, 0x30)
    if a < 0 { return }
    let ae: i64 = g_der_end
    let bs: i64 = der_want(p, ae, e, 3)
    if bs < 0 || g_der_end != e || bs == g_der_end || p[bs] != 0 { return }
    let key: [u8] = p[bs + 1..g_der_end]
    let oid: i64 = der_want(p, a, ae, 6)
    if oid < 0 { return }
    let on: i64 = g_der_end - oid
    let after: i64 = g_der_end
    mut c.key = key
    mut c.key_kind = 0
    mut r = true
    if der_is(p, oid, on, "2a864886f70d010101") {
        // RSAPublicKey: SEQUENCE { n INTEGER, e INTEGER }
        let s: i64 = der_want(key, 0, key.len, 0x30)
        if s < 0 || g_der_end != key.len { return }
        let se: i64 = g_der_end
        let n: i64 = der_want(key, s, se, 2)
        if n < 0 { return }
        let ne: i64 = g_der_end
        let x: i64 = der_want(key, ne, se, 2)
        if x < 0 || g_der_end != se { return }
        if ne - n < 2 || key[n] >= 128 || g_der_end == x || key[x] >= 128 { return }
        mut c.rsa_n = key[n..ne]
        mut c.rsa_e = key[x..g_der_end]
        mut c.key_kind = x509_rsa()
    }
    if der_is(p, oid, on, "2a8648ce3d0201") {
        let cv: i64 = der_want(p, after, ae, 6)
        if cv >= 0 && der_is(p, cv, g_der_end - cv, "2a8648ce3d030107") && key.len == 65 { mut c.key_kind = x509_ec256() }
        if cv >= 0 && der_is(p, cv, g_der_end - cv, "2b81040022") && key.len == 97 { mut c.key_kind = x509_ec384() }
    }
    if der_is(p, oid, on, "2b6570") && key.len == 32 { mut c.key_kind = x509_ed25519() }
    if der_is(p, oid, on, "608648016503040312") && key.len == 1952 { mut c.key_kind = x509_mldsa65() }
}

// One extension (its value from v to e) into c: true, or false when it is
// not right or is critical and unknown.
fn x509_ext(p: [u8], v: i64, e: i64, c: *X509) (r: bool) {
    mut r = false
    let oid: i64 = der_want(p, v, e, 6)
    if oid < 0 { return }
    let on: i64 = g_der_end - oid
    let at: i64 = g_der_end
    let critical: bool = false
    let x: i64 = der_at(p, at, e)
    if x < 0 { return }
    if g_der_tag == 1 {
        if g_der_end - x != 1 { return }
        mut critical = p[x] == 255
        mut at = g_der_end
        mut x = der_at(p, at, e)
    }
    if x < 0 || g_der_tag != 4 || g_der_end != e { return }
    let xe: i64 = e
    // id-ce: 55 1d NN
    let ce: i64 = -1
    if on == 3 && p[oid] == 0x55 && p[oid + 1] == 0x1d { mut ce = p[oid + 2] }
    mut r = true
    if ce == 19 {
        // basicConstraints: SEQUENCE { cA BOOLEAN DEFAULT FALSE, pathLen }
        let s: i64 = der_want(p, x, xe, 0x30)
        if s < 0 || g_der_end != xe {
            mut r = false
            return
        }
        let se: i64 = g_der_end
        mut c.ca = 0
        mut c.path_len = -1
        let q: i64 = s
        if q < se {
            let b: i64 = der_at(p, q, se)
            if b >= 0 && g_der_tag == 1 && g_der_end - b == 1 {
                if p[b] == 255 { mut c.ca = 1 }
                mut q = g_der_end
            }
        }
        if q < se {
            let n: [u8] = make([u8], 1)
            if der_uint(p, q, se, n) && g_der_end == se {
                mut c.path_len = n[0]
            } else {
                mut r = false
            }
            free(n)
        }
    }
    if ce == 15 {
        // keyUsage: BIT STRING
        let b: i64 = der_want(p, x, xe, 3)
        if b < 0 || g_der_end != xe || g_der_end - b < 2 {
            mut r = false
            return
        }
        mut c.usage = p[b + 1] << 8
        if g_der_end - b > 2 { mut c.usage = c.usage | p[b + 2] }
    }
    if ce == 37 {
        // extendedKeyUsage: SEQUENCE OF OID
        let s: i64 = der_want(p, x, xe, 0x30)
        if s < 0 || g_der_end != xe {
            mut r = false
            return
        }
        let se: i64 = g_der_end
        mut c.eku = 2
        let q: i64 = s
        while q < se && r {
            let o: i64 = der_want(p, q, se, 6)
            if o < 0 {
                mut r = false
            } else {
                if der_is(p, o, g_der_end - o, "2b06010505070301") || der_is(p, o, g_der_end - o, "551d2500") { mut c.eku = 1 }
                mut q = g_der_end
            }
        }
    }
    if ce == 17 {
        let s: i64 = der_want(p, x, xe, 0x30)
        if s < 0 || g_der_end != xe {
            mut r = false
            return
        }
        mut c.san = p[s..g_der_end]
    }
    if ce == 30 {
        // nameConstraints: SEQUENCE { [0] permitted, [1] excluded }
        let s: i64 = der_want(p, x, xe, 0x30)
        if s < 0 || g_der_end != xe {
            mut r = false
            return
        }
        let se: i64 = g_der_end
        let q: i64 = s
        while q < se && r {
            let t: i64 = der_at(p, q, se)
            if t < 0 {
                mut r = false
            } else {
                if g_der_tag == 0xa0 { mut c.permitted = p[t..g_der_end] }
                if g_der_tag == 0xa1 { mut c.excluded = p[t..g_der_end] }
                mut q = g_der_end
            }
        }
    }
    // known, or not critical: certificatePolicies (32), policyConstraints
    // (36) and inhibitAnyPolicy (54) are known and not checked
    let known: bool = ce == 19 || ce == 15 || ce == 37 || ce == 17 || ce == 30 || ce == 32 || ce == 36 || ce == 54
    if critical && !known { mut r = false }
}

// The DER of a certificate into c (views into der): true, or false when it
// is not one (g_x509_err).
fn x509_parse(der: [u8], c: *X509) (r: bool) {
    mut r = false
    mut g_x509_err = "a certificate is not DER of X.509"
    mut c.der = der
    mut c.key_kind = 0
    mut c.ca = -1
    mut c.path_len = -1
    mut c.usage = -1
    mut c.eku = 0
    mut c.san = der[0..0]
    mut c.permitted = der[0..0]
    mut c.excluded = der[0..0]
    mut c.rsa_n = der[0..0]
    mut c.rsa_e = der[0..0]
    let top: i64 = der_want(der, 0, der.len, 0x30)
    if top < 0 || g_der_end != der.len { return }
    let te: i64 = g_der_end
    // tbsCertificate
    let t: i64 = der_want(der, top, te, 0x30)
    if t < 0 { return }
    mut c.tbs = der[top..g_der_end]
    let tbe: i64 = g_der_end
    // signatureAlgorithm, signatureValue
    let a: i64 = der_want(der, tbe, te, 0x30)
    if a < 0 { return }
    mut c.alg = der[tbe..g_der_end]
    let s: i64 = der_want(der, g_der_end, te, 3)
    if s < 0 || g_der_end != te || s == te || der[s] != 0 { return }
    mut c.sig = der[s + 1..te]
    // version [0] EXPLICIT, serialNumber, signature, issuer, validity,
    // subject, subjectPublicKeyInfo
    let q: i64 = t
    let v: i64 = der_at(der, q, tbe)
    if v < 0 { return }
    let version: i64 = 1
    if g_der_tag == 0xa0 {
        let iv: i64 = der_want(der, v, g_der_end, 2)
        if iv < 0 || g_der_end - iv != 1 { return }
        mut version = der[iv] + 1
        mut q = g_der_end
        mut v = der_at(der, q, tbe)
    }
    if v < 0 || g_der_tag != 2 { return }
    mut q = g_der_end
    let ia: i64 = der_want(der, q, tbe, 0x30)
    if ia < 0 { return }
    // the algorithm inside is the one outside
    let inner: [u8] = der[q..g_der_end]
    if inner.len != c.alg.len { return }
    for i in 0..inner.len {
        if inner[i] != c.alg[i] { return }
    }
    mut q = g_der_end
    if der_want(der, q, tbe, 0x30) < 0 { return }
    mut c.issuer = der[q..g_der_end]
    mut q = g_der_end
    let vd: i64 = der_want(der, q, tbe, 0x30)
    if vd < 0 { return }
    let vde: i64 = g_der_end
    let nb: i64 = der_at(der, vd, vde)
    if nb < 0 { return }
    mut c.not_before = x509_time(der, g_der_tag, nb, g_der_end - nb)
    let na: i64 = der_at(der, g_der_end, vde)
    if na < 0 || g_der_end != vde { return }
    mut c.not_after = x509_time(der, g_der_tag, na, g_der_end - na)
    if c.not_before < 0 || c.not_after < 0 { return }
    mut q = vde
    if der_want(der, q, tbe, 0x30) < 0 { return }
    mut c.subject = der[q..g_der_end]
    mut q = g_der_end
    let pk: i64 = der_want(der, q, tbe, 0x30)
    let pke: i64 = g_der_end
    if pk < 0 || !x509_spki(der, pk, pke, c) { return }
    mut q = pke
    // issuerUniqueID [1], subjectUniqueID [2], extensions [3]
    while q < tbe {
        let x: i64 = der_at(der, q, tbe)
        if x < 0 { return }
        let xe: i64 = g_der_end
        if g_der_tag == 0xa3 {
            if version != 3 { return }
            let l: i64 = der_want(der, x, xe, 0x30)
            if l < 0 || g_der_end != xe { return }
            let k: i64 = l
            while k < xe {
                let one: i64 = der_want(der, k, xe, 0x30)
                if one < 0 { return }
                let oe: i64 = g_der_end
                if !x509_ext(der, one, oe, c) {
                    mut g_x509_err = "a certificate has an extension that is not right, or a critical one that is not known"
                    return
                }
                mut k = oe
            }
        } else if g_der_tag != 0x81 && g_der_tag != 0x82 { return }
        mut q = xe
    }
    mut r = true
}

// --- signatures ---

// The hash of an AlgorithmIdentifier of SHA-2 (inside, from v to e): 256,
// 384, 512 or 0.
fn x509_sha(p: [u8], v: i64, e: i64) (r: i64) {
    mut r = 0
    let o: i64 = der_want(p, v, e, 6)
    if o < 0 { return }
    if der_is(p, o, g_der_end - o, "608648016503040201") { mut r = 256 }
    if der_is(p, o, g_der_end - o, "608648016503040202") { mut r = 384 }
    if der_is(p, o, g_der_end - o, "608648016503040203") { mut r = 512 }
}

// The ECDSA-Sig-Value of DER in sig as r || s of n bytes each into out.
fn x509_ecdsa_sig(sig: [u8], n: i64, out: [u8]) (r: bool) {
    mut r = false
    let s: i64 = der_want(sig, 0, sig.len, 0x30)
    if s < 0 || g_der_end != sig.len { return }
    let se: i64 = g_der_end
    if !der_uint(sig, s, se, out[0..n]) { return }
    let k: i64 = g_der_end
    if !der_uint(sig, k, se, out[n..2 * n]) || g_der_end != se { return }
    mut r = true
}

// ECDSA by the key of c (P-256 or P-384) of the message with the hash h.
fn x509_ecdsa(c: *X509, h: i64, msg: [u8], sig: [u8]) (r: bool) {
    mut r = false
    let dg: [u8] = make([u8], 64)
    let hl: i64 = rsa_hash_len(h)
    let e: i64 = rsa_hash(h, msg, dg[0..hl])
    if c.key_kind == x509_ec256() {
        let rs: [u8] = make([u8], 64)
        // the first 32 bytes of a longer digest
        if x509_ecdsa_sig(sig, 32, rs) { mut r = p256_verify(c.key, dg[0..32], rs) == 1 }
        free(rs)
    }
    if c.key_kind == x509_ec384() {
        let rs: [u8] = make([u8], 96)
        if x509_ecdsa_sig(sig, 48, rs) { mut r = p384_verify(c.key, dg[0..hl], rs) }
        free(rs)
    }
    free(dg)
}

// The RSA-PSS parameters (RFC 4055) at v to e: the hash (with MGF1 of the
// same) and the length of the salt, into g_der_tag and g_der_end... as
// the hash, 0 when they are not right; the salt in g_x509_salt.
let g_x509_salt: i64 = 0

fn x509_pss(p: [u8], v: i64, e: i64) (r: i64) {
    mut r = 0
    // SEQUENCE { [0] hash DEFAULT sha1, [1] mgf DEFAULT mgf1SHA1,
    //            [2] saltLength DEFAULT 20, [3] trailerField DEFAULT 1 }
    let s: i64 = der_want(p, v, e, 0x30)
    if s < 0 || g_der_end != e { return }
    let h: i64 = 0
    let mh: i64 = 0
    mut g_x509_salt = 20
    let q: i64 = s
    while q < e {
        let x: i64 = der_at(p, q, e)
        if x < 0 { return }
        let tag: i64 = g_der_tag
        let xe: i64 = g_der_end
        if tag == 0xa0 {
            let a: i64 = der_want(p, x, xe, 0x30)
            if a < 0 { return }
            mut h = x509_sha(p, a, g_der_end)
        }
        if tag == 0xa1 {
            // MGF1 (1.2.840.113549.1.1.8) with an AlgorithmIdentifier of SHA-2
            let a: i64 = der_want(p, x, xe, 0x30)
            if a < 0 { return }
            let ae: i64 = g_der_end
            let o: i64 = der_want(p, a, ae, 6)
            if o < 0 || !der_is(p, o, g_der_end - o, "2a864886f70d010108") { return }
            let ha: i64 = der_want(p, g_der_end, ae, 0x30)
            if ha < 0 { return }
            mut mh = x509_sha(p, ha, g_der_end)
        }
        if tag == 0xa2 {
            let n: [u8] = make([u8], 2)
            if !der_uint(p, x, xe, n) { return }
            mut g_x509_salt = n[0] * 256 + n[1]
            free(n)
        }
        if tag == 0xa3 {
            let n: [u8] = make([u8], 1)
            if !der_uint(p, x, xe, n) || n[0] != 1 { return }
            free(n)
        }
        mut q = xe
    }
    if h != 0 && h == mh { mut r = h }
}

// true when sig is the signature of msg with the algorithm alg (an
// AlgorithmIdentifier of DER, whole) by the key of the certificate k.
fn x509_verify(k: *X509, alg: [u8], msg: [u8], sig: [u8]) (r: bool) {
    mut r = false
    let a: i64 = der_want(alg, 0, alg.len, 0x30)
    if a < 0 || g_der_end != alg.len { return }
    let o: i64 = der_want(alg, a, alg.len, 6)
    if o < 0 { return }
    let on: i64 = g_der_end - o
    let after: i64 = g_der_end
    let dg: [u8] = make([u8], 64)
    if k.key_kind == x509_rsa() {
        // sha256, sha384, sha512WithRSAEncryption: parameters NULL
        let h: i64 = 0
        if der_is(alg, o, on, "2a864886f70d01010b") { mut h = 256 }
        if der_is(alg, o, on, "2a864886f70d01010c") { mut h = 384 }
        if der_is(alg, o, on, "2a864886f70d01010d") { mut h = 512 }
        if h != 0 {
            let hl: i64 = rsa_hash_len(h)
            let e: i64 = rsa_hash(h, msg, dg[0..hl])
            mut r = rsa_verify_pkcs1(k.rsa_n, k.rsa_e, h, dg[0..hl], sig)
        }
        if der_is(alg, o, on, "2a864886f70d01010a") {
            let ph: i64 = x509_pss(alg, after, alg.len)
            if ph != 0 {
                let hl: i64 = rsa_hash_len(ph)
                let e: i64 = rsa_hash(ph, msg, dg[0..hl])
                mut r = rsa_verify_pss(k.rsa_n, k.rsa_e, ph, dg[0..hl], sig, g_x509_salt)
            }
        }
    }
    if k.key_kind == x509_ec256() || k.key_kind == x509_ec384() {
        // ecdsa-with-SHA256, SHA384, SHA512: no parameters
        if after == alg.len {
            if der_is(alg, o, on, "2a8648ce3d040302") { mut r = x509_ecdsa(k, 256, msg, sig) }
            if der_is(alg, o, on, "2a8648ce3d040303") { mut r = x509_ecdsa(k, 384, msg, sig) }
            if der_is(alg, o, on, "2a8648ce3d040304") { mut r = x509_ecdsa(k, 512, msg, sig) }
        }
    }
    if k.key_kind == x509_ed25519() && der_is(alg, o, on, "2b6570") && after == alg.len {
        mut r = ed25519_verify(k.key, msg, sig) == 1
    }
    if k.key_kind == x509_mldsa65() && der_is(alg, o, on, "608648016503040312") && after == alg.len {
        mut r = mldsa_verify(k.key, msg, msg[0..0], sig) == 1
    }
    free(dg)
}

// true when the certificate c is signed by the key of the certificate k.
fn x509_signed_by(c: *X509, k: *X509) (r: bool) {
    mut r = x509_verify(k, c.alg, c.tbs, c.sig)
}

// --- names ---

// The byte c in lower case.
fn x509_lower(c: i64) (r: i64) {
    mut r = c
    if c >= 'A' && c <= 'Z' { mut r = c + 32 }
}

// true when the DNS name of a certificate, pattern (with at most a "*"
// as its whole first label), stands for host (lower case, no dot at the
// end).
fn x509_dns_match(pattern: [u8], host: [u8]) (r: bool) {
    mut r = false
    if pattern.len == 0 { return }
    if pattern.len >= 2 && pattern[0] == '*' && pattern[1] == '.' {
        // "*.rest": host is one label more than rest, the label not empty,
        // and rest has two labels or more
        let rest: [u8] = pattern[2..pattern.len]
        let dots: i64 = 0
        for i in 0..rest.len {
            if rest[i] == '.' { mut dots = dots + 1 }
        }
        if dots == 0 { return }
        let i: i64 = 0
        while i < host.len && host[i] != '.' {
            mut i = i + 1
        }
        if i == 0 || i >= host.len { return }
        mut r = x509_same(rest, host[i + 1..host.len])
    } else {
        for i in 0..pattern.len {
            if pattern[i] == '*' { return }
        }
        mut r = x509_same(pattern, host)
    }
}

// true when a and b are the same in any case.
fn x509_same(a: [u8], b: [u8]) (r: bool) {
    mut r = a.len == b.len
    let i: i64 = 0
    while r && i < a.len {
        if x509_lower(a[i]) != x509_lower(b[i]) { mut r = false }
        mut i = i + 1
    }
}

// true when the certificate c is for host: a DNS name (any case, a dot at
// the end left out) or the text of an IPv4 or IPv6 address, against the
// entries of subjectAltName.
fn x509_host_ok(c: *X509, host: [u8]) (r: bool) {
    mut r = false
    let h: [u8] = host
    if h.len > 0 && h[h.len - 1] == '.' { mut h = h[0..h.len - 1] }
    if h.len == 0 { return }
    let ip: *NetIp = make(NetIp)
    let is_ip: bool = net_ip_parse(h, ip) >= 0
    let ipb: [u8] = view([u8], ip, 16)
    let p: [u8] = c.san
    let q: i64 = 0
    while q < p.len {
        let v: i64 = der_at(p, q, p.len)
        if v < 0 {
            // a name that is not DER ends the list
            mut q = p.len
        } else {
            let e: i64 = g_der_end
            if g_der_tag == 0x82 && !is_ip {
                if x509_dns_match(p[v..e], h) { mut r = true }
            }
            if g_der_tag == 0x87 && is_ip {
                if e - v == 16 && x509_bytes_eq(p[v..e], ipb) { mut r = true }
                if e - v == 4 && net_ip_is4(ip) == 1 && x509_bytes_eq(p[v..e], ipb[12..16]) { mut r = true }
            }
            mut q = e
        }
    }
    free(ip)
}

fn x509_bytes_eq(a: [u8], b: [u8]) (r: bool) {
    mut r = a.len == b.len
    for i in 0..a.len {
        if r && a[i] != b[i] { mut r = false }
    }
}

// true when the DNS name sits inside the DNS name of a subtree of
// nameConstraints: base itself or a name below it ("example.com" holds
// a.example.com; ".example.com" only the names below).
fn x509_dns_within(name: [u8], base: [u8]) (r: bool) {
    mut r = false
    if base.len == 0 {
        mut r = true
        return
    }
    if base[0] == '.' {
        mut r = name.len > base.len && x509_same(name[name.len - base.len..name.len], base)
        return
    }
    if x509_same(name, base) {
        mut r = true
        return
    }
    mut r = name.len > base.len + 1 && name[name.len - base.len - 1] == '.' && x509_same(name[name.len - base.len..name.len], base)
}

// true when the address (4 or 16 bytes) is in the network of an
// iPAddress of nameConstraints (address and mask).
fn x509_ip_within(addr: [u8], net: [u8]) (r: bool) {
    mut r = net.len == 2 * addr.len
    for i in 0..addr.len {
        if r && (addr[i] & net[addr.len + i]) != (net[i] & net[addr.len + i]) { mut r = false }
    }
}

// What the GeneralSubtrees (inside, of nameConstraints) say of a name of
// kind 0x82 (DNS) or 0x87 (IP): 0 they have no subtree of this kind, 1 one
// holds it, 2 they have some and none holds it.
fn x509_subtrees(trees: [u8], kind: i64, name: [u8]) (r: i64) {
    mut r = 0
    let q: i64 = 0
    while q < trees.len {
        let s: i64 = der_want(trees, q, trees.len, 0x30)
        if s < 0 {
            mut r = 2
            return
        }
        let se: i64 = g_der_end
        let b: i64 = der_at(trees, s, se)
        if b >= 0 && g_der_tag == kind {
            if r == 0 { mut r = 2 }
            let base: [u8] = trees[b..g_der_end]
            if kind == 0x82 && x509_dns_within(name, base) { mut r = 1 }
            if kind == 0x87 && x509_ip_within(name, base) { mut r = 1 }
        }
        mut q = se
    }
}

// true when the names of subjectAltName of the certificate c keep to the
// nameConstraints of the CA k.
fn x509_within(c: *X509, k: *X509) (r: bool) {
    mut r = true
    if k.permitted.len == 0 && k.excluded.len == 0 { return }
    let p: [u8] = c.san
    let q: i64 = 0
    while q < p.len && r {
        let v: i64 = der_at(p, q, p.len)
        if v < 0 {
            mut r = false
            return
        }
        let tag: i64 = g_der_tag
        let e: i64 = g_der_end
        if tag == 0x82 || tag == 0x87 {
            let name: [u8] = p[v..e]
            if x509_subtrees(k.permitted, tag, name) == 2 { mut r = false }
            if x509_subtrees(k.excluded, tag, name) == 1 { mut r = false }
        }
        mut q = e
    }
}

// --- roots and chains ---

struct X509Store {
    der: [[u8]],        // the certificates, each its own copy
    certs: [X509],
    count: i64
}

fn x509_store() (r: *X509Store) {
    let s = make(X509Store)
    mut s.der = make([[u8]], 16)
    mut s.certs = make([X509], 16)
    mut s.count = 0
    mut r = s
}

// Add the certificate der (copied): true, or false when it does not parse.
fn x509_store_add(s: *X509Store, der: [u8]) (r: bool) {
    if s.count == s.der.len {
        let d: [[u8]] = make([[u8]], 2 * s.count)
        let c: [X509] = make([X509], 2 * s.count)
        for i in 0..s.count {
            mut d[i] = s.der[i]
            mut c[i] = s.certs[i]
        }
        free(s.der)
        free(s.certs)
        mut s.der = d
        mut s.certs = c
    }
    let copy: [u8] = make([u8], der.len)
    for i in 0..der.len {
        mut copy[i] = der[i]
    }
    mut r = x509_parse(copy, &s.certs[s.count])
    if r {
        mut s.der[s.count] = copy
        mut s.count = s.count + 1
    } else {
        free(copy)
    }
}

fn x509_b64(c: i64) (r: i64) {
    mut r = -1
    if c >= 'A' && c <= 'Z' { mut r = c - 'A' }
    if c >= 'a' && c <= 'z' { mut r = c - 71 }
    if c >= '0' && c <= '9' { mut r = c + 4 }
    if c == '+' { mut r = 62 }
    if c == '/' { mut r = 63 }
}

fn x509_at(p: [u8], at: i64, w: string) (r: bool) {
    let n: i64 = str_len(w)
    mut r = at + n <= p.len
    let i: i64 = 0
    while r && i < n {
        if p[at + i] != str_at(w, i) { mut r = false }
        mut i = i + 1
    }
}

// The certificates of the blocks "BEGIN CERTIFICATE" of PEM text into s:
// how many (those that do not parse are left out).
fn x509_store_pem(s: *X509Store, pem: [u8]) (r: i64) {
    mut r = 0
    let out: [u8] = make([u8], pem.len)
    let i: i64 = 0
    while i < pem.len {
        if x509_at(pem, i, "-----BEGIN CERTIFICATE-----") {
            mut i = i + 27
            let n: i64 = 0
            let acc: i64 = 0
            let bits: i64 = 0
            let done: bool = false
            while i < pem.len && !done {
                if pem[i] == '-' {
                    mut done = true
                } else {
                    let v: i64 = x509_b64(pem[i])
                    if v >= 0 {
                        mut acc = ((acc << 6) | v) & 16777215
                        mut bits = bits + 6
                        if bits >= 8 {
                            mut bits = bits - 8
                            mut out[n] = u8((acc >> bits) & 255)
                            mut n = n + 1
                        }
                    }
                    mut i = i + 1
                }
            }
            if done && x509_at(pem, i, "-----END CERTIFICATE-----") {
                if x509_store_add(s, out[0..n]) { mut r = r + 1 }
                mut i = i + 25
            }
        } else {
            mut i = i + 1
        }
    }
    free(out)
}

// The certificates of the PEM file at path: how many, or -1 when it
// cannot be read.
fn x509_store_file(s: *X509Store, path: string) (r: i64) {
    mut r = -1
    let b: [u8] = os_read_file(path)
    if b.len > 0 {
        mut r = x509_store_pem(s, b)
        free(b)
    }
}

// The roots of the system: the file of SSL_CERT_FILE when it is set, else
// the first of the usual files that has some: Debian and Ubuntu, Fedora
// and RHEL, Homebrew and MacPorts on macOS (whose /etc/ssl/cert.pem is
// older than the roots of its Keychain), /etc/ssl/cert.pem (macOS,
// Alpine, FreeBSD), FreeBSD's package.  How many, or -1 for none.
fn x509_system_roots(s: *X509Store) (r: i64) {
    mut r = -1
    let env: string = os_env("SSL_CERT_FILE")
    if str_len(env) > 0 { mut r = x509_store_file(s, env) }
    if r <= 0 { mut r = x509_store_file(s, "/etc/ssl/certs/ca-certificates.crt") }
    if r <= 0 { mut r = x509_store_file(s, "/etc/pki/tls/certs/ca-bundle.crt") }
    if r <= 0 { mut r = x509_store_file(s, "/opt/homebrew/etc/ca-certificates/cert.pem") }
    if r <= 0 { mut r = x509_store_file(s, "/usr/local/etc/ca-certificates/cert.pem") }
    if r <= 0 { mut r = x509_store_file(s, "/opt/local/share/curl/curl-ca-bundle.crt") }
    if r <= 0 { mut r = x509_store_file(s, "/etc/ssl/cert.pem") }
    if r <= 0 { mut r = x509_store_file(s, "/usr/local/share/certs/ca-root-nss.crt") }
    if r <= 0 { mut r = -1 }
}

// The state of a search for a path.
struct X509Path {
    s: *X509Store,
    certs: [X509],      // the chain that came
    n: i64,
    used: [bool],
    now: i64,
    depth: i64,         // the certificates of the path found
    any_use: bool,      // CAs need not allow serverAuth (x509_check_chain)
    checks: i64         // the signatures checked so far, at most
                        // X509_MAX_CHECKS
}

// The most signatures that the search for a path checks.  A chain that is
// right needs one for each certificate.  The search tries every
// certificate that may have issued the one before, so certificates that
// all issue each other (one name, one key) could be put in every order:
// fifteen of them, which any server can send, took days.
const X509_MAX_CHECKS = 100

// true when the certificate k may issue c, at the depth d of c (0 the
// server's certificate): a CA that may sign certificates, whose path
// length allows d CAs below it, valid now, with serverAuth if it says
// which uses, whose name constraints hold the names of the server, and
// whose key signed c.
fn x509_issues(st: *X509Path, k: *X509, c: *X509, d: i64, root: bool, leaf: *X509) (r: bool) {
    mut r = false
    if !x509_bytes_eq(k.subject, c.issuer) { return }
    if st.now < k.not_before || st.now > k.not_after { return }
    if !root {
        if k.ca != 1 { return }
        if k.usage >= 0 && (k.usage & 0x0400) == 0 { return }
        if k.eku == 2 && !st.any_use { return }
    }
    if k.path_len >= 0 && k.path_len < d { return }
    if !x509_within(leaf, k) { return }
    mut st.checks = st.checks + 1
    if st.checks > X509_MAX_CHECKS { return }
    mut r = x509_signed_by(c, k)
}

// true when a path from c (at depth d) up to a root is found.
fn x509_path(st: *X509Path, c: *X509, d: i64) (r: bool) {
    mut r = false
    if d > 8 { return }
    let leaf: *X509 = &st.certs[0]
    for i in 0..st.s.count {
        if !r && x509_issues(st, &st.s.certs[i], c, d, true, leaf) {
            mut r = true
            mut st.depth = d + 1
        }
    }
    let i: i64 = 1
    while !r && i < st.n {
        if !st.used[i] && x509_issues(st, &st.certs[i], c, d, false, leaf) {
            mut st.used[i] = true
            mut r = x509_path(st, &st.certs[i], d + 1)
            mut st.used[i] = false
        }
        mut i = i + 1
    }
}

// The check of a chain (DER, the server's certificate first) against the
// roots of s for host at the time now (seconds since 1970; 0: the clock):
// 0, or 1 a certificate is not right, 2 no path to a root, 3 the server's
// certificate is not valid now, 4 not for host, 5 not for servers (its
// key usage); g_x509_err says it in words.
fn x509_check(s: *X509Store, chain: [[u8]], host: [u8], now: i64) (r: i64) {
    mut r = 1
    if chain.len == 0 || chain.len > 16 {
        mut g_x509_err = "no certificate, or too many"
        return
    }
    let st = make(X509Path)
    mut st.s = s
    mut st.n = chain.len
    mut st.certs = make([X509], chain.len)
    mut st.used = make([bool], chain.len)
    mut st.now = now
    if now == 0 { mut st.now = __time_ns() / 1000000000 }
    let ok: bool = true
    for i in 0..chain.len {
        mut st.used[i] = false
        if ok && !x509_parse(chain[i], &st.certs[i]) { mut ok = false }
    }
    if ok {
        let leaf: *X509 = &st.certs[0]
        if st.now < leaf.not_before || st.now > leaf.not_after {
            mut r = 3
            mut g_x509_err = "the server's certificate is not valid now"
        } else if !x509_host_ok(leaf, host) {
            mut r = 4
            mut g_x509_err = "the server's certificate is not for this name"
        } else if (leaf.usage >= 0 && (leaf.usage & 0x8000) == 0) || leaf.eku == 2 {
            mut r = 5
            mut g_x509_err = "the server's certificate is not for a server"
        } else if x509_path(st, leaf, 0) {
            mut r = 0
        } else {
            mut r = 2
            mut g_x509_err = "the certificates do not go up to a known root"
            if st.checks > X509_MAX_CHECKS { mut g_x509_err = "the certificates can be put in too many orders: no path to a root was found in the first 100 signatures" }
        }
    }
    free(st.certs)
    free(st.used)
    free(st)
}

// The check of a chain (DER, the first certificate the one to check)
// against the roots of s at the time now (seconds since 1970; 0: the
// clock), for certificates that are not those of servers (the
// attestations of WebAuthn, lib/passkey.al): as x509_check without the
// name and without serverAuth: 0, or 1 a certificate is not right, 2 no
// path to a root, 3 the first certificate is not valid now; g_x509_err
// says it in words.
fn x509_check_chain(s: *X509Store, chain: [[u8]], now: i64) (r: i64) {
    mut r = 1
    if chain.len == 0 || chain.len > 16 {
        mut g_x509_err = "no certificate, or too many"
        return
    }
    let st = make(X509Path)
    mut st.s = s
    mut st.n = chain.len
    mut st.certs = make([X509], chain.len)
    mut st.used = make([bool], chain.len)
    mut st.now = now
    mut st.any_use = true
    if now == 0 { mut st.now = __time_ns() / 1000000000 }
    let ok: bool = true
    for i in 0..chain.len {
        mut st.used[i] = false
        if ok && !x509_parse(chain[i], &st.certs[i]) { mut ok = false }
    }
    if ok {
        let leaf: *X509 = &st.certs[0]
        if st.now < leaf.not_before || st.now > leaf.not_after {
            mut r = 3
            mut g_x509_err = "the certificate is not valid now"
        } else if x509_path(st, leaf, 0) {
            mut r = 0
        } else {
            mut r = 2
            mut g_x509_err = "the certificates do not go up to a known root"
            if st.checks > X509_MAX_CHECKS { mut g_x509_err = "the certificates can be put in too many orders: no path to a root was found in the first 100 signatures" }
        }
    }
    free(st.certs)
    free(st.used)
    free(st)
}
