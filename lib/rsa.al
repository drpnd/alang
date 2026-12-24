// lib/rsa.al: the check of RSA signatures (RFC 8017), for certificates
// and TLS (lib/x509.al, lib/tls.al): PKCS #1 v1.5 and PSS, with SHA-256,
// SHA-384 or SHA-512; and signatures of PKCS #1 v1.5 made with a private
// key read from PKCS #8 or PKCS #1, in a time that does not depend on it
// (at the end of this file).
//
//   let ok: bool = rsa_verify_pkcs1(n, e, 256, digest, sig)
//   let ok: bool = rsa_verify_pss(n, e, 384, digest, sig, 48)
//
// n and e are the modulus and the public exponent as big-endian bytes (as
// in the DER of a key), the hash 256, 384 or 512, digest the hash of the
// message, sig the signature, and for PSS the length of the salt (-1:
// any).  Only public numbers are used for checking.
//
// Import it as import "lib/rsa.al" (it imports lib/bigint.al,
// lib/sha256.al and lib/sha512.al).

import "lib/bigint.al"
import "lib/sha256.al"
import "lib/sha512.al"

// The length of the hash h (256, 384, 512) in bytes, 0 for another.
fn rsa_hash_len(h: i64) (r: i64) {
    mut r = 0
    if h == 256 { mut r = 32 }
    if h == 384 { mut r = 48 }
    if h == 512 { mut r = 64 }
}

// The hash h of data to out (rsa_hash_len(h) bytes).
fn rsa_hash(h: i64, data: [u8], out: [u8]) (r: i64) {
    mut r = 0
    if h == 256 { mut r = sha256(data, out) }
    if h == 384 { mut r = sha384(data, out) }
    if h == 512 { mut r = sha512(data, out) }
}

// The bytes of a without the zeros in front.
fn rsa_strip(a: [u8]) (r: [u8]) {
    let i: i64 = 0
    while i < a.len && a[i] == 0 {
        mut i = i + 1
    }
    mut r = a[i..a.len]
}

// s^e modulo n as k bytes into em, for the signature s: true, or false
// when n is even, s is not k bytes or not below n.
fn rsa_open(n: [u8], e: [u8], sig: [u8], em: [u8]) (r: bool) {
    mut r = false
    let nb: [u8] = rsa_strip(n)
    let k: i64 = nb.len
    if k < 64 || k > 1024 || sig.len != k || em.len != k || e.len == 0 || e.len > 8 { return }
    let digits: i64 = (k + 3) / 4
    let m: [i64] = bn_new(digits)
    let x: [i64] = bn_new(digits)
    let y: [i64] = bn_new(digits)
    let c: i64 = bn_from_bytes(nb, m)
    mut c = bn_from_bytes(sig, x)
    let mm: *BnMod = bn_mod_new(m)
    if mm != 0 {
        if bn_cmp(x, m) < 0 {
            mut c = bn_mod_exp(mm, x, e, y)
            mut c = bn_to_bytes(y, em)
            mut r = true
        }
        bn_mod_free(mm)
    }
    free(m)
    free(x)
    free(y)
}

// The DigestInfo of DER in front of a digest of the hash h (RFC 8017,
// 9.2), 19 bytes; empty for another hash.
fn rsa_digest_info(h: i64) (r: [u8]) {
    mut r = make([u8], 19)
    let head: [u8] = [0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20]
    for i in 0..19 {
        mut r[i] = head[i]
    }
    if h == 384 {
        mut r[1] = 0x41
        mut r[14] = 0x02
        mut r[18] = 0x30
    }
    if h == 512 {
        mut r[1] = 0x51
        mut r[14] = 0x03
        mut r[18] = 0x40
    }
    free(head)
}

// RSASSA-PKCS1-v1_5: true when sig is the signature of the digest of the
// hash h (256, 384 or 512) by the key n, e.
fn rsa_verify_pkcs1(n: [u8], e: [u8], h: i64, digest: [u8], sig: [u8]) (r: bool) {
    mut r = false
    let hl: i64 = rsa_hash_len(h)
    if hl == 0 || digest.len != hl { return }
    let em: [u8] = make([u8], sig.len)
    if rsa_open(n, e, sig, em) {
        // 00 01 FF ... FF 00 DigestInfo digest, at least 8 bytes FF
        let k: i64 = em.len
        let at: i64 = k - hl - 19
        let ok: bool = at >= 11 && em[0] == 0 && em[1] == 1 && em[at - 1] == 0
        for i in 2..at - 1 {
            if i < k && em[i] != 255 { mut ok = false }
        }
        if ok {
            let info: [u8] = rsa_digest_info(h)
            for i in 0..19 {
                if em[at + i] != info[i] { mut ok = false }
            }
            for i in 0..hl {
                if em[at + 19 + i] != digest[i] { mut ok = false }
            }
            free(info)
        }
        mut r = ok
    }
    free(em)
}

// RSASSA-PSS with MGF1 of the same hash: true when sig is the signature
// of the digest by the key n, e, with a salt of salt bytes (-1: any).
fn rsa_verify_pss(n: [u8], e: [u8], h: i64, digest: [u8], sig: [u8], salt: i64) (r: bool) {
    mut r = false
    let hl: i64 = rsa_hash_len(h)
    if hl == 0 || digest.len != hl { return }
    let em: [u8] = make([u8], sig.len)
    if rsa_open(n, e, sig, em) {
        // emBits = modBits - 1; EM is the last emLen bytes
        let nb: [u8] = rsa_strip(n)
        let top: i64 = nb[0]
        let bits: i64 = 8 * (nb.len - 1)
        while top != 0 {
            mut bits = bits + 1
            mut top = top >> 1
        }
        let em_bits: i64 = bits - 1
        let em_len: i64 = (em_bits + 7) / 8
        let off: i64 = em.len - em_len
        let ok: bool = true
        if off == 1 && em[0] != 0 { mut ok = false }
        if em_len < hl + 2 || em[em.len - 1] != 0xbc { mut ok = false }
        if ok {
            let db_len: i64 = em_len - hl - 1
            let hp: [u8] = em[off + db_len..off + db_len + hl]
            let db: [u8] = make([u8], db_len)
            // DB = maskedDB xor MGF1(H, db_len)
            let seed: [u8] = make([u8], hl + 4)
            let block: [u8] = make([u8], hl)
            for i in 0..hl {
                mut seed[i] = hp[i]
            }
            let done: i64 = 0
            let ctr: i64 = 0
            while done < db_len {
                mut seed[hl] = u8((ctr >> 24) & 255)
                mut seed[hl + 1] = u8((ctr >> 16) & 255)
                mut seed[hl + 2] = u8((ctr >> 8) & 255)
                mut seed[hl + 3] = u8(ctr & 255)
                let c: i64 = rsa_hash(h, seed, block)
                let i: i64 = 0
                while i < hl && done + i < db_len {
                    mut db[done + i] = em[off + done + i] ^ block[i]
                    mut i = i + 1
                }
                mut done = done + hl
                mut ctr = ctr + 1
            }
            // the bits above emBits are 0
            let zbits: i64 = 8 * em_len - em_bits
            if (em[off] >> (8 - zbits)) != 0 { mut ok = false }
            mut db[0] = db[0] & u8(255 >> zbits)
            // DB = 00 ... 00 01 salt
            let one: i64 = 0
            while one < db_len && db[one] == 0 {
                mut one = one + 1
            }
            if one >= db_len || db[one] != 1 { mut ok = false }
            let sl: i64 = db_len - one - 1
            if salt >= 0 && sl != salt { mut ok = false }
            if ok {
                // H' = Hash(00 x 8 || digest || salt)
                let mp: [u8] = make([u8], 8 + hl + sl)
                for i in 0..8 {
                    mut mp[i] = 0
                }
                for i in 0..hl {
                    mut mp[8 + i] = digest[i]
                }
                for i in 0..sl {
                    mut mp[8 + hl + i] = db[one + 1 + i]
                }
                let c: i64 = rsa_hash(h, mp, block)
                for i in 0..hl {
                    if block[i] != hp[i] { mut ok = false }
                }
                free(mp)
            }
            free(db)
            free(seed)
            free(block)
        }
        mut r = ok
    }
    free(em)
}

// === Signatures made: RSASSA-PKCS1-v1_5 with a private key ===
//
//   let key = make(RsaKey)
//   let e: i64 = rsa_key_pem(pem, key)          // PKCS #8 or PKCS #1, in PEM
//   let sig: [u8] = make([u8], key.k)
//   mut e = rsa_sign_pkcs1(key.n, key.e, key.d, 256, digest, sig)
//   rsa_key_free(key)                            // d wiped
//
// The private exponent d is marked secret, and the compiler checks that
// the time of a signature does not depend on it (SYNTAX.md, "Secrets and
// time"): the power is taken modulo n (no CRT) in windows of 4 bits, each
// multiple of the base chosen from all 16 with masks, every product of
// Montgomery's ending in a masked subtraction; the bytes of d are read at
// places that do not depend on them.  The signature is checked with the
// public key before it is given, so that a fault in the work gives no
// signature that would tell of the key.  The key is read from PEM and DER
// with the structure of its bytes made public (the tags and lengths of
// DER, the lines of PEM), as every program that reads a key does: the
// length of an INTEGER tells at most whether the top byte of d is 0.

struct RsaKey {
    n: [u8],    // the modulus, k bytes, big-endian
    e: [u8],    // the public exponent, big-endian
    d: [u8],    // the private exponent, k bytes, big-endian: secret
    k: i64      // the bytes of the modulus
}

// 1 when a == b, else 0, without a branch.
fn rsa_eq(a: i64, b: i64) (r: i64) {
    let x: i64 = a ^ b
    mut r = 1 - (((x | (0 - x)) >> 63) & 1)
}

// t = a b / R modulo m (Montgomery's product, digits of 32 bits) into
// out, for a and b below m; t has n + 2 digits.  The subtraction at the
// end goes by a mask: the same work for every number.
kernel fn rsa_mont_k(t: [i64], a: [i64], b: [i64], m: [i64], minv: i64, n: i64, out: [i64]) (r: i64) {
    let i: i64 = 0
    while i < n + 2 {
        mut t[i] = 0
        mut i = i + 1
    }
    mut i = 0
    while i < n {
        let bi: i64 = b[i]
        let c: i64 = 0
        let j: i64 = 0
        while j < n {
            let s: i64 = t[j] + a[j] * bi + c
            mut t[j] = s & 4294967295
            mut c = (s >> 32) & 4294967295
            mut j = j + 1
        }
        let s2: i64 = t[n] + c
        mut t[n] = s2 & 4294967295
        mut t[n + 1] = (s2 >> 32) & 4294967295
        let u: i64 = (t[0] * minv) & 4294967295
        let s3: i64 = t[0] + u * m[0]
        mut c = (s3 >> 32) & 4294967295
        mut j = 1
        while j < n {
            let s4: i64 = t[j] + u * m[j] + c
            mut t[j - 1] = s4 & 4294967295
            mut c = (s4 >> 32) & 4294967295
            mut j = j + 1
        }
        let s5: i64 = t[n] + c
        mut t[n - 1] = s5 & 4294967295
        mut t[n] = t[n + 1] + ((s5 >> 32) & 4294967295)
        mut i = i + 1
    }
    // t - m into out, and the borrow
    let bw: i64 = 0
    mut i = 0
    while i < n {
        let s: i64 = t[i] - m[i] - bw
        mut out[i] = s & 4294967295
        mut bw = (s >> 32) & 1
        mut i = i + 1
    }
    // t - m when t has a top digit or no borrow came, else t
    let take: i64 = t[n] | (1 - bw)
    let mask: i64 = 0 - (((take | (0 - take)) >> 63) & 1)
    mut i = 0
    while i < n {
        mut out[i] = (out[i] & mask) | (t[i] & (mask ^ (0 - 1)))
        mut i = i + 1
    }
    mut r = 0
}

// sel = the entry w (0 to 15) of the 16 entries of n digits of tab, each
// looked at, chosen with masks.
kernel fn rsa_pick_k(sel: [i64], tab: [i64], w: i64, n: i64) (r: i64) {
    let i: i64 = 0
    while i < n {
        mut sel[i] = 0
        mut i = i + 1
    }
    let j: i64 = 0
    while j < 16 {
        let x: i64 = j ^ w
        let mask: i64 = 0 - (1 - (((x | (0 - x)) >> 63) & 1))
        mut i = 0
        while i < n {
            mut sel[i] = sel[i] | (tab[j * n + i] & mask)
            mut i = i + 1
        }
        mut j = j + 1
    }
    mut r = 0
}

// out = x^d modulo the modulus of mm (k bytes each, big-endian), with d
// secret; x below the modulus.
fn rsa_power(mm: *BnMod, x: [u8], d: [u8], out: [u8]) (r: i64) secret d {
    let n: i64 = mm.n
    let t: [i64] = bn_new(n + 2)
    let base: [i64] = bn_new(n)
    let acc: [i64] = bn_new(n)
    let sel: [i64] = bn_new(n)
    let tab: [i64] = bn_new(16 * n)
    let one: [i64] = bn_new(n)
    mut r = bn_from_bytes(x, base)
    // the multiples base^j in the form of Montgomery
    mut r = rsa_mont_k(t, base, mm.rr, mm.m, mm.minv, n, base)
    for i in 0..n {
        mut tab[i] = mm.one[i]
        mut tab[n + i] = base[i]
    }
    for j in 2..16 {
        let prev: [i64] = tab[(j - 1) * n..j * n]
        let next: [i64] = tab[j * n..(j + 1) * n]
        mut r = rsa_mont_k(t, prev, base, mm.m, mm.minv, n, next)
    }
    // the windows of d, from the top
    for i in 0..n {
        mut acc[i] = mm.one[i]
    }
    for k in 0..2 * d.len {
        for s in 0..4 {
            mut r = rsa_mont_k(t, acc, acc, mm.m, mm.minv, n, acc)
        }
        let w: i64 = (d[k / 2] >> (4 * (1 - k % 2))) & 15
        mut r = rsa_pick_k(sel, tab, w, n)
        mut r = rsa_mont_k(t, acc, sel, mm.m, mm.minv, n, acc)
    }
    // out of the form of Montgomery
    mut one[0] = 1
    mut r = rsa_mont_k(t, acc, one, mm.m, mm.minv, n, acc)
    // the digits as bytes, big-endian, at places that do not depend on them
    for q in 0..out.len {
        let dg: i64 = q / 4
        let v: i64 = 0
        if dg < n { mut v = (acc[dg] >> (8 * (q % 4))) & 255 }
        mut out[out.len - 1 - q] = u8(v)
    }
    // nothing of the work is left behind
    for i in 0..n + 2 {
        mut t[i] = 0
    }
    for i in 0..n {
        mut acc[i] = 0
        mut sel[i] = 0
    }
    free(t)
    free(base)
    free(acc)
    free(sel)
    free(tab)
    free(one)
    mut r = 0
}

// RSASSA-PKCS1-v1_5 (RFC 8017, 8.2.1): the signature of the digest of the
// hash h (256, 384 or 512) with the private key n, e, d into sig (k
// bytes, k the bytes of n).  0, or -1 when the key or a length is not
// right, -2 when the signature did not hold (a fault: sig is zeros).
fn rsa_sign_pkcs1(n: [u8], e: [u8], d: [u8], h: i64, digest: [u8], sig: [u8]) (r: i64) secret d {
    mut r = 0 - 1
    let nb: [u8] = rsa_strip(n)
    let k: i64 = nb.len
    let hl: i64 = rsa_hash_len(h)
    if hl == 0 || digest.len != hl || k < 64 || k > 1024 || sig.len != k || d.len != k || k < hl + 19 + 11 { return }
    // EM = 00 01 FF ... FF 00 DigestInfo digest
    let em: [u8] = make([u8], k)
    mut em[0] = 0
    mut em[1] = 1
    let at: i64 = k - hl - 19
    for i in 2..at - 1 {
        mut em[i] = 255
    }
    mut em[at - 1] = 0
    let info: [u8] = rsa_digest_info(h)
    for i in 0..19 {
        mut em[at + i] = info[i]
    }
    for i in 0..hl {
        mut em[at + 19 + i] = digest[i]
    }
    free(info)
    let digits: i64 = (k + 3) / 4
    let m: [i64] = bn_new(digits)
    let c: i64 = bn_from_bytes(nb, m)
    let mm: *BnMod = bn_mod_new(m)
    if mm != 0 {
        let s: [u8] = make([u8], k)
        mut c = rsa_power(mm, em, d, s)
        // the signature is what is sent
        for i in 0..k {
            mut sig[i] = public(s[i])
            mut s[i] = 0
        }
        free(s)
        bn_mod_free(mm)
        // it must hold before it goes out
        mut r = 0
        if !public(rsa_verify_pkcs1(n, e, h, digest, sig)) {
            for i in 0..k {
                mut sig[i] = 0
            }
            mut r = 0 - 2
        }
    }
    free(m)
    free(em)
}

// === Private keys: PKCS #8 and PKCS #1, in DER and PEM ===

let g_rsa_tag: i64 = 0     // the tag of the element rsa_der_at read
let g_rsa_end: i64 = 0     // where it ends

// The element of DER at at of the secret bytes p (ending by end), its tag
// and its length made public: where its value starts (g_rsa_tag its tag,
// g_rsa_end where it ends), or -1.
fn rsa_der_at(p: [u8], at: i64, end: i64) (r: i64) secret p {
    mut r = 0 - 1
    if at < 0 || end > p.len || at + 2 > end { return }
    let tag: i64 = public(p[at])
    let n: i64 = public(p[at + 1])
    let i: i64 = at + 2
    if (tag & 31) == 31 { return }
    if n >= 128 {
        let kk: i64 = n - 128
        if kk == 0 || kk > 4 || i + kk > end { return }
        mut n = 0
        for j in 0..kk {
            mut n = n * 256 + public(p[i + j])
        }
        mut i = i + kk
    }
    if n > end - i { return }
    mut g_rsa_tag = tag
    mut g_rsa_end = i + n
    mut r = i
}

fn rsa_der_want(p: [u8], at: i64, end: i64, tag: i64) (r: i64) secret p {
    mut r = rsa_der_at(p, at, end)
    if r >= 0 && g_rsa_tag != tag { mut r = 0 - 1 }
}

// Where the INTEGER at at of p starts without a zero in front of a top bit
// (when its length is one more than out holds), to g_rsa_end: -1 when it
// does not fit into out or is no INTEGER.
fn rsa_der_int_at(p: [u8], at: i64, end: i64, out: [u8]) (r: i64) secret p {
    mut r = 0 - 1
    let v: i64 = rsa_der_want(p, at, end, 2)
    if v < 0 { return }
    let e: i64 = g_rsa_end
    let s: i64 = v
    // the length of the field tells of the zero in front
    if e - s == out.len + 1 { mut s = s + 1 }
    if e - s > out.len || e == v { return }
    mut r = s
}

// The INTEGER at at of p into out from the right with zeros in front,
// its bytes public (the modulus, the exponent): where it ends, or -1.
fn rsa_der_public(p: [u8], at: i64, end: i64, out: [u8]) (r: i64) secret p {
    mut r = 0 - 1
    let s: i64 = rsa_der_int_at(p, at, end, out)
    if s < 0 { return }
    let e: i64 = g_rsa_end
    for i in 0..out.len {
        mut out[i] = 0
    }
    for i in s..e {
        mut out[out.len - (e - i)] = public(p[i])
    }
    mut r = e
}

// The same with its bytes secret (the private exponent).
fn rsa_der_secret(p: [u8], at: i64, end: i64, out: [u8]) (r: i64) secret p {
    mut r = 0 - 1
    let s: i64 = rsa_der_int_at(p, at, end, out)
    if s < 0 { return }
    let e: i64 = g_rsa_end
    for i in 0..out.len {
        mut out[i] = 0
    }
    for i in s..e {
        mut out[out.len - (e - i)] = p[i]
    }
    mut r = e
}

// The length of the INTEGER at at of p without a zero in front, -1.
fn rsa_der_int_len(p: [u8], at: i64, end: i64) (r: i64) secret p {
    mut r = 0 - 1
    let v: i64 = rsa_der_want(p, at, end, 2)
    if v < 0 { return }
    mut r = g_rsa_end - v
    if r > 1 && public(p[v]) == 0 { mut r = r - 1 }
}

// The RSAPrivateKey of PKCS #1 (RFC 8017, A.1.2) at at of p into key: 0,
// or -1 when it is not one.
fn rsa_key_pkcs1(p: [u8], at: i64, end: i64, key: *RsaKey) (r: i64) secret p {
    mut r = 0 - 1
    let s: i64 = rsa_der_want(p, at, end, 0x30)
    if s < 0 { return }
    let se: i64 = g_rsa_end
    // version 0 (1 has more primes, which this does not take)
    let v: i64 = rsa_der_want(p, s, se, 2)
    if v < 0 || g_rsa_end != v + 1 || public(p[v]) != 0 { return }
    let ns: i64 = g_rsa_end
    let k: i64 = rsa_der_int_len(p, ns, se)
    if k < 64 || k > 1024 { return }
    mut key.k = k
    mut key.n = make([u8], k)
    mut key.d = make([u8], k)
    let es: i64 = rsa_der_public(p, ns, se, key.n)
    if es < 0 { return }
    let el: i64 = rsa_der_int_len(p, es, se)
    if el < 1 || el > 8 { return }
    mut key.e = make([u8], el)
    let ds: i64 = rsa_der_public(p, es, se, key.e)
    if ds < 0 { return }
    let de: i64 = rsa_der_secret(p, ds, se, key.d)
    if de < 0 { return }
    mut r = 0
}

// The PrivateKeyInfo of PKCS #8 (RFC 5208, 5958) at 0 of p: where its
// private key starts (the value of its OCTET STRING, to g_rsa_end), with
// g_rsa_oid the place and g_rsa_oid_len the length of the OID of its
// algorithm; -1 when it is not one.
fn rsa_pkcs8(p: [u8]) (r: i64) secret p {
    mut r = 0 - 1
    let s: i64 = rsa_der_want(p, 0, p.len, 0x30)
    if s < 0 { return }
    let se: i64 = g_rsa_end
    let v: i64 = rsa_der_want(p, s, se, 2)
    if v < 0 || g_rsa_end != v + 1 || public(p[v]) > 1 { return }
    let a: i64 = rsa_der_want(p, g_rsa_end, se, 0x30)
    if a < 0 { return }
    let ae: i64 = g_rsa_end
    let oid: i64 = rsa_der_want(p, a, ae, 6)
    if oid < 0 { return }
    mut g_rsa_oid = oid
    mut g_rsa_oid_len = g_rsa_end - oid
    let o: i64 = rsa_der_want(p, ae, se, 4)
    if o < 0 { return }
    mut r = o
}

let g_rsa_oid: i64 = 0
let g_rsa_oid_len: i64 = 0

// true when the n bytes of p at at are the bytes of the hex text h (they
// are public: the OID of an algorithm).
fn rsa_is(p: [u8], at: i64, n: i64, h: string) (r: bool) secret p {
    mut r = n * 2 == str_len(h) && at >= 0 && at + n <= p.len
    let i: i64 = 0
    while r && i < n {
        let a: i64 = str_at(h, 2 * i)
        let b: i64 = str_at(h, 2 * i + 1)
        let v: i64 = 0
        if a >= 'a' { mut v = (a - 87) * 16 } else { mut v = (a - 48) * 16 }
        if b >= 'a' { mut v = v + b - 87 } else { mut v = v + b - 48 }
        if public(p[at + i]) != v { mut r = false }
        mut i = i + 1
    }
}

// The RSA key of the DER der (PKCS #8, else PKCS #1) into key: 0, or -1
// when it is neither.
fn rsa_key_der(der: [u8], key: *RsaKey) (r: i64) secret der {
    mut r = 0 - 1
    let o: i64 = rsa_pkcs8(der)
    if o >= 0 {
        let oe: i64 = g_rsa_end
        if rsa_is(der, g_rsa_oid, g_rsa_oid_len, "2a864886f70d010101") {
            mut r = rsa_key_pkcs1(der, o, oe, key)
        }
    } else {
        mut r = rsa_key_pkcs1(der, 0, der.len, key)
    }
}

// The value of the digit c of base64 (secret) without a branch, and 64
// for a character that is no digit.
fn rsa_b64v(c: i64) (r: i64) {
    let up: i64 = (1 - (((c - 'A') >> 63) & 1)) & (((c - 'Z' - 1) >> 63) & 1)
    let lo: i64 = (1 - (((c - 'a') >> 63) & 1)) & (((c - 'z' - 1) >> 63) & 1)
    let dg: i64 = (1 - (((c - '0') >> 63) & 1)) & (((c - '9' - 1) >> 63) & 1)
    let pl: i64 = rsa_eq(c, '+')
    let sl: i64 = rsa_eq(c, '/')
    let none: i64 = 1 - (up | lo | dg | pl | sl)
    mut r = (up * (c - 'A')) + (lo * (c - 'a' + 26)) + (dg * (c - '0' + 52)) + (pl * 62) + (sl * 63) + (none * 64)
}

// The bytes of the PEM pem between its line "-----BEGIN ...-----" and its
// "-----END" into out (as many as fit): how many, or -1 when there is no
// PEM or it is not base64.  g_rsa_pem says which: 1 PRIVATE KEY (PKCS #8),
// 2 RSA PRIVATE KEY (PKCS #1), 3 ENCRYPTED PRIVATE KEY, 4 another.  The
// lines of PEM, its dashes and its = are public; the digits are decoded
// with masks.
fn rsa_pem(pem: [u8], out: [u8]) (r: i64) secret pem {
    mut r = 0 - 1
    mut g_rsa_pem = 0
    // -----BEGIN
    let begin: i64 = 0 - 1
    let i: i64 = 0
    while begin < 0 && i + 11 <= pem.len {
        if rsa_text_at(pem, i, "-----BEGIN ") { mut begin = i + 11 }
        mut i = i + 1
    }
    if begin < 0 { return }
    // the label, to -----
    let le: i64 = begin
    while le < pem.len && public(pem[le]) != '-' && public(pem[le]) != '\n' {
        mut le = le + 1
    }
    let label: [u8] = pem[begin..le]
    mut g_rsa_pem = 4
    if rsa_text_at(pem, begin, "PRIVATE KEY-----") { mut g_rsa_pem = 1 }
    if rsa_text_at(pem, begin, "RSA PRIVATE KEY-----") { mut g_rsa_pem = 2 }
    if rsa_text_at(pem, begin, "ENCRYPTED PRIVATE KEY-----") { mut g_rsa_pem = 3 }
    // the end of that line
    let at: i64 = le
    while at < pem.len && public(pem[at]) != '\n' {
        mut at = at + 1
    }
    mut r = 0
    let acc: i64 = 0
    let bits: i64 = 0
    let done: bool = false
    while at < pem.len && !done {
        let c: i64 = pem[at]
        // the structure of PEM is public: the ends of lines, the dashes of
        // its last line, the = at its end
        let shape: i64 = public(rsa_eq(c, '\n') | rsa_eq(c, '\r') | rsa_eq(c, ' ') | rsa_eq(c, '\t') | (rsa_eq(c, '-') * 2) | (rsa_eq(c, '=') * 4))
        if shape == 2 || shape == 4 {
            mut done = true
        } else if shape == 0 {
            let v: i64 = rsa_b64v(c)
            if public(v) == 64 {
                mut r = 0 - 1
                mut done = true
            } else {
                mut acc = ((acc << 6) | v) & 16777215
                mut bits = bits + 6
                if bits >= 8 {
                    mut bits = bits - 8
                    if r < out.len { mut out[r] = u8((acc >> bits) & 255) }
                    mut r = r + 1
                }
            }
        }
        mut at = at + 1
    }
    if r > out.len { mut r = out.len }
    mut acc = 0
}

let g_rsa_pem: i64 = 0

// true when the bytes of p at at are the text s (the shape of PEM, which
// is public).
fn rsa_text_at(p: [u8], at: i64, s: string) (r: bool) secret p {
    mut r = at + str_len(s) <= p.len
    let i: i64 = 0
    while r && i < str_len(s) {
        if public(p[at + i]) != str_at(s, i) { mut r = false }
        mut i = i + 1
    }
}

// The RSA key of the text pem (a file of PEM: PKCS #8 "PRIVATE KEY" or
// PKCS #1 "RSA PRIVATE KEY") into key: 0, or -1 when it is none of them,
// -2 when it is encrypted (which this does not read).
fn rsa_key_pem(pem: [u8], key: *RsaKey) (r: i64) secret pem {
    mut r = 0 - 1
    let der: [u8] = make([u8], pem.len)
    let n: i64 = rsa_pem(pem, der)
    if g_rsa_pem == 3 {
        mut r = 0 - 2
    } else if n > 0 && (g_rsa_pem == 1 || g_rsa_pem == 2) {
        mut r = rsa_key_der(der[0..n], key)
    }
    for i in 0..der.len {
        mut der[i] = 0
    }
    free(der)
}

// Gives the key back, d wiped.
fn rsa_key_free(key: *RsaKey) {
    for i in 0..key.d.len {
        mut key.d[i] = 0
    }
    if key.d.len > 0 { free(key.d) }
    if key.n.len > 0 { free(key.n) }
    if key.e.len > 0 { free(key.e) }
    free(key)
}
