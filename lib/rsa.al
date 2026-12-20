// lib/rsa.al: the check of RSA signatures (RFC 8017), for certificates
// and TLS (lib/x509.al, lib/tls.al): PKCS #1 v1.5 and PSS, with SHA-256,
// SHA-384 or SHA-512.
//
//   let ok: bool = rsa_verify_pkcs1(n, e, 256, digest, sig)
//   let ok: bool = rsa_verify_pss(n, e, 384, digest, sig, 48)
//
// n and e are the modulus and the public exponent as big-endian bytes (as
// in the DER of a key), the hash 256, 384 or 512, digest the hash of the
// message, sig the signature, and for PSS the length of the salt (-1:
// any).  Only public numbers: no secret key is used here.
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
