// lib/tls.al: TLS 1.3 (RFC 8446, as updated by RFC 9846) with
// post-quantum key exchange: the server side, for HTTPS and WebSocket
// (lib/http.al, lib/ws.al) and any other protocol on TCP, and the client
// side, which checks the server's certificates against the roots of the
// Web PKI (lib/x509.al), as a mail program does for IMAP and SMTP.
//
// Key exchange (the groups of a ClientHello, in this order of preference):
// X25519MLKEM768 and SecP256r1MLKEM768 (RFC 10024, ML-KEM-768 of FIPS 203
// with X25519 or P-256), MLKEM768 alone (draft-ietf-tls-mlkem), then the
// classical x25519 and secp256r1 for clients that have none of these
// (tls_classical turns them off).  A client that can do a post-quantum
// group but sent no key for it is asked for one (HelloRetryRequest).
// Encryption: TLS_CHACHA20_POLY1305_SHA256 when the client has it (the
// fastest here), else TLS_AES_128_GCM_SHA256, which every client has, else
// TLS_AES_256_GCM_SHA384 (lib/aes.al, in constant time without the
// instructions of AES; SHA-384 of lib/sha512.al).  Certificates: ECDSA with
// P-256 and SHA-256 (ecdsa_secp256r1_sha256) or with P-384 and SHA-384
// (ecdsa_secp384r1_sha384; lib/p384.al), which every client takes, and
// ML-DSA-65 (mldsa65, draft-ietf-tls-mldsa; lib/mldsa.al), which a quantum
// computer does not break either (tls_key_kinds() names them for an
// operator).  A server may have a key of ECDSA and one of ML-DSA-65: a
// client that offers mldsa65 gets that one, the others ECDSA; a client
// that offers neither the scheme of the server's ECDSA key nor mldsa65
// gets the alert handshake_failure.  The key must be that of the first
// certificate of its chain, or tls_config_add says no.
//
//   let cfg: *TlsConfig = tls_config()
//   let ok: i64 = tls_config_add(cfg, chain_pem, key_pem)    // PEM files,
//                                       // once for each kind of key
//   ... for a connection on the socket fd (lib/net.al, without blocking):
//   let t: *Tls = tls_new(cfg)
//   let k: i64 = tls_recv(t, fd, b)     // bytes of the client into the
//                                       // buffer b: how many, 0 at the end,
//                                       // -1 not yet, -2 broken
//   mut k = tls_send(t, fd, p, n)       // n bytes to the client
//   while tls_left(t) > 0 { ... io_wait_write(fd) ... tls_push(t, fd) }
//   mut k = tls_close(t, fd)            // close_notify
//   tls_free(t)
//
// With lib/http.al: tls_http(c, t) after http_open, and http_recv,
// http_send and http_close go through TLS; nothing else changes, also
// for lib/ws.al.  The handshake runs inside tls_recv: its answers go out
// at once (a few kilobytes, about 20 with certificates of ML-DSA-65: less
// than a socket takes).
//
// The client:
//
//   let cfg: *TlsConfig = tls_config()
//   let n: i64 = tls_config_system_roots(cfg)  // or tls_config_roots_file
//   ... a socket fd connected to the server (lib/net.al; lib/dns.al for its
//   ... name), freshly or after STARTTLS of the protocol in plain text:
//   let t: *Tls = tls_client(cfg, "imap.example.com")   // the ClientHello
//   ... tls_push(t, fd), then tls_recv(t, fd, b) after each wait for fd,
//   ... until tls_ready(t) is 1 (or -2: g_tls_err and tls_alert(t) say
//   ... why); then tls_send, tls_recv and tls_close as on the server.
//   ... tls_recv_wait(t, fd, b, ms) waits itself (poll) for a program
//   ... without coroutines.
//
// It offers X25519MLKEM768 and x25519 (keys of both in its ClientHello),
// then secp256r1, SecP256r1MLKEM768 and MLKEM768 when the server asks for
// one (HelloRetryRequest); the three suites, ChaCha20-Poly1305 first; it
// takes certificates and CertificateVerify of ECDSA (P-256, P-384), RSA
// (PSS; PKCS #1 v1.5 in certificates), Ed25519 and ML-DSA-65.  The name
// goes as server_name (SNI) unless it is an IP address.  A server that
// asks for a certificate gets none.  The check of the chain is
// x509_check: the roots, the times, the uses and the server's name; the
// alert sent for a chain that is not right is 42 (bad_certificate), 45
// (certificate_expired) or 48 (unknown_ca).
//
// Not here: resumption, 0-RTT data, certificates of a client, TLS 1.2.
//
// Import it as import "lib/tls.al" (it imports lib/http.al, lib/secure.al,
// lib/p256.al, lib/p384.al, lib/mldsa.al, lib/aes.al, lib/sha512.al,
// lib/x509.al and the libraries they import).

import "lib/buf.al"
import "lib/net.al"
import "lib/http.al"
import "lib/sha256.al"
import "lib/sha512.al"
import "lib/secure.al"
import "lib/mlkem.al"
import "lib/p256.al"
import "lib/p384.al"
import "lib/mldsa.al"
import "lib/aes.al"
import "lib/x509.al"

// === Configuration ===

struct TlsConfig {
    ec_chain: Buf,      // the certificates of the ECDSA key, as entries of
                        // the message Certificate (a length of 3 bytes, the
                        // DER, 2 bytes of no extensions)
    ec_key: i64,        // its secret key, 32 bytes (P-256) or 48 (P-384),
                        // or 0
    ec_scheme: i64,     // the scheme of its signatures: 0x0403
                        // ecdsa_secp256r1_sha256, 0x0503
                        // ecdsa_secp384r1_sha384
    ml_chain: Buf,      // the same for a key of ML-DSA-65
    ml_key: i64,        // its secret key, 4032 bytes, or 0
    classical: i64,     // 1: x25519 and secp256r1 for clients without a
                        // post-quantum group (the default)
    alpn: i64,          // 1: answer the protocol http/1.1 when the client
                        // offers it (the default)
    roots: *X509Store,  // a client: the roots it trusts
    now: i64,           // a client: the time of the checks of certificates
                        // (seconds since 1970), 0 the clock
    protos: Buf         // a client: the protocols it offers (ALPN), each
                        // a byte of length and the name
}

let g_tls_err: string = 0       // why the last call failed

fn tls_config() (r: *TlsConfig) {
    let c = make(TlsConfig)
    let e: i64 = buf_init(&c.ec_chain, 4096)
    mut e = buf_init(&c.ml_chain, 4096)
    mut e = buf_init(&c.protos, 64)
    mut c.classical = 1
    mut c.alpn = 1
    mut r = c
}

// 0: only post-quantum groups, so a client without one fails.
fn tls_classical(c: *TlsConfig, on: i64) (r: i64) {
    mut c.classical = on
    mut r = 0
}

// --- PEM and DER ---

fn tls_b64(c: i64) (r: i64) {
    mut r = -1
    if c >= 'A' && c <= 'Z' { mut r = c - 'A' }
    if c >= 'a' && c <= 'z' { mut r = c - 'a' + 26 }
    if c >= '0' && c <= '9' { mut r = c - '0' + 52 }
    if c == '+' { mut r = 62 }
    if c == '/' { mut r = 63 }
}

// 1 when the bytes of s at i are those of the text t.
fn tls_is(s: [u8], i: i64, t: string) (r: i64) {
    let n: i64 = __str_len(t)
    mut r = 0
    if i >= 0 && i + n <= s.len {
        mut r = 1
        for k in 0..n {
            if s[i + k] != __str_at(t, k) { mut r = 0 }
        }
    }
}

// The next block "-----BEGIN NAME-----" ... "-----END NAME-----" of pem
// from at on: its bytes into out (cleared first), and g_tls_label where
// NAME starts in pem.  The place behind the block, or -1 when there is
// none.
let g_tls_label: i64 = 0

fn tls_pem(pem: [u8], at: i64, out: *Buf) (r: i64) {
    mut r = -1
    let e: i64 = buf_clear(out)
    let i: i64 = at
    while i < pem.len && tls_is(pem, i, "-----BEGIN ") == 0 {
        mut i = i + 1
    }
    if i >= pem.len { return }
    mut g_tls_label = i + 11
    // the end of the line
    while i < pem.len && pem[i] != '\n' {
        mut i = i + 1
    }
    let acc: i64 = 0
    let bits: i64 = 0
    let ok: i64 = 0
    while i < pem.len && ok == 0 {
        if pem[i] == '-' {
            if tls_is(pem, i, "-----END ") == 1 { mut ok = 1 } else { mut i = pem.len }
        } else {
            let v: i64 = tls_b64(pem[i])
            if v >= 0 {
                mut acc = (acc << 6) | v
                mut bits = bits + 6
                if bits >= 8 {
                    mut bits = bits - 8
                    mut e = buf_byte(out, (acc >> bits) & 255)
                }
            }
            mut i = i + 1
        }
    }
    if ok == 1 {
        while i < pem.len && pem[i] != '\n' {
            mut i = i + 1
        }
        mut r = i
    }
}

// A reader of bytes: where, how many, how far, and 1 once it went too far.
struct TlsRd { p: i64, n: i64, at: i64, bad: i64 }

fn tls_rd(d: *TlsRd, p: i64, n: i64) (r: i64) {
    mut d.p = p
    mut d.n = n
    mut d.at = 0
    mut d.bad = 0
    mut r = 0
}

fn tls_u8(d: *TlsRd) (r: i64) {
    mut r = 0
    if d.at + 1 <= d.n {
        mut r = __byte_load(d.p, d.at)
        mut d.at = d.at + 1
    } else {
        mut d.bad = 1
    }
}

fn tls_u16(d: *TlsRd) (r: i64) {
    mut r = tls_u8(d) << 8
    mut r = r | tls_u8(d)
}

fn tls_u24(d: *TlsRd) (r: i64) {
    mut r = tls_u8(d) << 16
    mut r = r | tls_u16(d)
}

// n bytes: the address where they start (they are passed over).
fn tls_take(d: *TlsRd, n: i64) (r: i64) {
    mut r = d.p + d.at
    if n < 0 || d.at + n > d.n {
        mut d.bad = 1
        mut d.at = d.n
    } else {
        mut d.at = d.at + n
    }
}

// One element of DER: its tag (g_tls_tag), where its contents start and
// how long they are (the reader is behind them then).  0, or -1.
let g_tls_tag: i64 = 0
let g_tls_len: i64 = 0

fn tls_der(d: *TlsRd) (r: i64) {
    mut g_tls_tag = tls_u8(d)
    let n: i64 = tls_u8(d)
    if n > 128 {
        let k: i64 = n - 128
        mut n = 0
        if k > 3 { mut d.bad = 1 }
        for i in 0..k {
            mut n = (n << 8) | tls_u8(d)
        }
    } else if n == 128 { mut d.bad = 1 }
    mut g_tls_len = n
    mut r = tls_take(d, n)
    if d.bad == 1 { mut r = -1 }
}

// The secret key in key (the DER of a PKCS #8 "PRIVATE KEY" or a SEC 1
// "EC PRIVATE KEY"): 1 for ECDSA with P-256 (its 32 bytes to out), 3 for
// ECDSA with P-384 (its 48 bytes to out), 2 for ML-DSA-65 (the 4032 bytes
// of its expanded form to ml), or 0.
fn tls_key(key: [u8], out: i64, ml: i64) (r: i64) {
    mut r = tls_ecdsa_key(key, out, 48)
    if r == 0 && tls_ml_key(key, ml) == 1 { mut r = 2 }
}

// The kinds of keys that the server signs with, for a program to tell its
// operator.
fn tls_key_kinds() (r: string) {
    mut r = "ECDSA with P-256 (secp256r1) or P-384 (secp384r1), ML-DSA-65"
}

// The key of ML-DSA-65 in a PKCS #8 "PRIVATE KEY" (the seed [0], the
// expanded key, or both in a sequence) to ml (4032 bytes): 1, or 0.
fn tls_ml_key(key: [u8], ml: i64) (r: i64) {
    let d: *TlsRd = __alloca(32)
    let e: i64 = tls_rd(d, key.ptr, key.len)
    mut r = 0
    let body: i64 = tls_der(d)
    if body < 0 || g_tls_tag != 0x30 { return }
    let inner: *TlsRd = __alloca(32)
    mut e = tls_rd(inner, body, g_tls_len)
    let v: i64 = tls_der(inner)
    if v < 0 || g_tls_tag != 2 { return }
    let at: i64 = tls_der(inner)
    if at < 0 || g_tls_tag != 0x30 { return }
    let alg: *TlsRd = __alloca(32)
    mut e = tls_rd(alg, at, g_tls_len)
    let oid: i64 = tls_der(alg)
    if g_tls_len != 9 || tls_is(view([u8], oid, 9), 0, "\x60\x86\x48\x01\x65\x03\x04\x03\x12") == 0 { return }
    let k: i64 = tls_der(inner)
    if k < 0 || g_tls_tag != 4 { return }
    let p: *TlsRd = __alloca(32)
    mut e = tls_rd(p, k, g_tls_len)
    let x: i64 = tls_der(p)
    if x < 0 { return }
    let seed: i64 = 0
    let full: i64 = 0
    if g_tls_tag == 0x80 && g_tls_len == 32 { mut seed = x }
    if g_tls_tag == 4 && g_tls_len == 4032 { mut full = x }
    if g_tls_tag == 0x30 {
        let both: *TlsRd = __alloca(32)
        mut e = tls_rd(both, x, g_tls_len)
        let a: i64 = tls_der(both)
        if a > 0 && g_tls_tag == 4 && g_tls_len == 32 { mut seed = a }
        let b: i64 = tls_der(both)
        if b > 0 && g_tls_tag == 4 && g_tls_len == 4032 { mut full = b }
    }
    if full != 0 {
        mut e = buf_copy(ml, full, 4032)
        mut r = 1
    } else if seed != 0 {
        // the seed apart from the DER around it, whose shape is public
        // (mldsa_keys says that its seed is secret)
        let xi: i64 = __alloca(32)
        mut e = buf_copy(xi, seed, 32)
        let pk: i64 = __malloc(1952)
        mut e = mldsa_keys(view([u8], xi, 32), public(view([u8], pk, 1952)), view([u8], ml, 4032))
        mut e = __release(pk, 1952)
        mut e = buf8wipe(xi, 32)
        mut r = 1
    }
}

// The 32-byte secret of the ECDSA key of P-256 in key (the DER of a
// PKCS #8 "PRIVATE KEY" or a SEC 1 "EC PRIVATE KEY") to out: 1, or 0 (also
// for a key of P-384).
fn tls_ec_key(key: [u8], out: i64) (r: i64) {
    mut r = tls_ecdsa_key(key, out, 32)
}

// The secret of an ECDSA key in key (the DER of a PKCS #8 "PRIVATE KEY" or
// a SEC 1 "EC PRIVATE KEY") to out: 1 for P-256 (32 bytes), 3 for P-384
// (48 bytes), or 0; nothing is written when the secret is longer than
// room.
fn tls_ecdsa_key(key: [u8], out: i64, room: i64) (r: i64) {
    mut r = tls_ecdsa_der(key, out, room, 0)
}

// The curve of the OID of n bytes at p: 1 P-256, 3 P-384, 0 another.
fn tls_curve(p: i64, n: i64) (r: i64) {
    mut r = 0
    if n == 8 && tls_is(view([u8], p, 8), 0, "\x2a\x86\x48\xce\x3d\x03\x01\x07") == 1 { mut r = 1 }
    // 1.3.132.0.34, which has a zero byte
    if n == 5 && tls_is(view([u8], p, 3), 0, "\x2b\x81\x04") == 1 && __byte_load(p, 3) == 0 && __byte_load(p, 4) == 0x22 { mut r = 3 }
}

// tls_ecdsa_key, where curve is the curve that the PKCS #8 around a key of
// SEC 1 named (1 or 3), or 0 at the top.
fn tls_ecdsa_der(key: [u8], out: i64, room: i64, curve: i64) (r: i64) {
    let d: *TlsRd = __alloca(32)
    let e: i64 = tls_rd(d, key.ptr, key.len)
    mut r = 0
    let body: i64 = tls_der(d)
    if body < 0 || g_tls_tag != 0x30 { return }
    let inner: *TlsRd = __alloca(32)
    mut e = tls_rd(inner, body, g_tls_len)
    let v: i64 = tls_der(inner)
    if v < 0 || g_tls_tag != 2 || g_tls_len != 1 { return }
    let version: i64 = __byte_load(v, 0)
    let at: i64 = tls_der(inner)
    if at < 0 { return }
    if g_tls_tag == 0x30 && version <= 1 && curve == 0 {
        // PKCS #8 (version 0, or 1 with the public key after it): the
        // algorithm (id-ecPublicKey and the curve), then the key of SEC 1
        // in an octet string
        let alg: *TlsRd = __alloca(32)
        mut e = tls_rd(alg, at, g_tls_len)
        let oid: i64 = tls_der(alg)
        let ok: i64 = 0
        if oid > 0 && g_tls_len == 7 && tls_is(view([u8], oid, 7), 0, "\x2a\x86\x48\xce\x3d\x02\x01") == 1 { mut ok = 1 }
        let cv: i64 = tls_der(alg)
        let c: i64 = 0
        if cv > 0 && g_tls_tag == 6 { mut c = tls_curve(cv, g_tls_len) }
        let k: i64 = tls_der(inner)
        if ok == 1 && c != 0 && k > 0 && g_tls_tag == 4 {
            mut r = tls_ecdsa_der(view([u8], k, g_tls_len), out, room, c)
        }
    } else if version == 1 && g_tls_tag == 4 && (g_tls_len == 32 || g_tls_len == 48) {
        // SEC 1: version 1, the secret (32 bytes for P-256, 48 for P-384),
        // then the curve [0] where it is there
        let n: i64 = g_tls_len
        let kind: i64 = 1
        if n == 48 { mut kind = 3 }
        let pa: i64 = tls_der(inner)
        if pa > 0 && g_tls_tag == 0xa0 {
            let ps: *TlsRd = __alloca(32)
            mut e = tls_rd(ps, pa, g_tls_len)
            let cv: i64 = tls_der(ps)
            if cv < 0 || g_tls_tag != 6 || tls_curve(cv, g_tls_len) != kind { mut kind = 0 }
        }
        if curve != 0 && curve != kind { mut kind = 0 }
        if kind != 0 && n <= room {
            mut e = buf_copy(out, at, n)
            mut r = kind
        }
    }
}

// 1 when the secret key at k (of the kind of tls_key) is that of the
// certificate der: its public key is the certificate's.  Whether it is
// may be known.
fn tls_key_of(der: [u8], kind: i64, k: i64) (r: i64) {
    mut r = 0
    let mine: i64 = __alloca(97)
    let tr: i64 = __alloca(64)
    let c = make(X509)
    if x509_parse(der, c) {
        let pk: [u8] = c.key
        let d: i64 = 1
        if kind == 1 && c.key_kind == x509_ec256() {
            // the public key is public
            let e: i64 = p256_public(public(view([u8], mine, 65)), view([u8], k, 32))
            mut d = 0
            for i in 0..65 {
                mut d = d | (__byte_load(mine, i) ^ pk[i])
            }
        }
        if kind == 3 && c.key_kind == x509_ec384() {
            if p384_public(view([u8], mine, 97), view([u8], k, 48)) == 0 {
                mut d = 0
                for i in 0..97 {
                    mut d = d | (__byte_load(mine, i) ^ pk[i])
                }
            }
        }
        if kind == 2 && c.key_kind == x509_mldsa65() {
            // the expanded secret key starts with rho of the public key,
            // and has its hash tr (64 bytes) from byte 64 on
            let e: i64 = shake256(pk, view([u8], tr, 64))
            mut d = 0
            for i in 0..32 {
                mut d = d | (__byte_load(k, i) ^ pk[i])
            }
            for i in 0..64 {
                mut d = d | (__byte_load(k, 64 + i) ^ __byte_load(tr, i))
            }
        }
        if public(d) == 0 { mut r = 1 }
    }
    free(c)
}

// Take the certificate chain (PEM blocks CERTIFICATE, the server's first)
// and its key (PEM): ECDSA with P-256 or P-384, or ML-DSA-65
// (tls_key_kinds); the key must be that of the first certificate.  A
// server has one key of ECDSA and one of ML-DSA-65: another key of a kind
// takes the place of the one before.  1, or 0 and g_tls_err (and nothing
// changes).
fn tls_config_add(c: *TlsConfig, chain: [u8], key: [u8]) (r: i64) {
    mut r = 0
    let b: *Buf = __alloca(64)
    // room for the key at once, so that no copy of it is left behind
    let e: i64 = buf_init(b, 16384)
    let list: *Buf = __alloca(64)
    mut e = buf_init(list, 4096)
    let at: i64 = tls_pem(key, 0, b)
    let k: i64 = __malloc(4032)
    let kind: i64 = 0
    if at >= 0 { mut kind = tls_key(buf_view(b), k, k) }
    if kind == 0 {
        mut g_tls_err = "no key of ECDSA with P-256 or P-384, or of ML-DSA-65, in the key"
    } else {
        mut at = 0
        let n: i64 = 0
        let first: i64 = 0
        while at >= 0 {
            mut at = tls_pem(chain, at, b)
            if at >= 0 && tls_is(chain, g_tls_label, "CERTIFICATE-") == 1 {
                let len: i64 = buf_len(b)
                if n == 0 { mut first = len }
                mut e = buf_byte(list, len >> 16)
                mut e = buf_byte(list, (len >> 8) & 255)
                mut e = buf_byte(list, len & 255)
                mut e = buf_bytes(list, buf_ptr(b), len)
                mut e = buf_byte(list, 0)
                mut e = buf_byte(list, 0)
                mut n = n + 1
            }
        }
        if n == 0 {
            mut g_tls_err = "no certificate in the chain"
        } else if tls_key_of(view([u8], buf_ptr(list) + 3, first), kind, k) == 0 {
            mut g_tls_err = "the key is not that of the first certificate of the chain"
        } else {
            let to: *Buf = &c.ec_chain
            if kind == 2 { mut to = &c.ml_chain }
            mut e = buf_clear(to)
            mut e = buf_bytes(to, buf_ptr(list), buf_len(list))
            if kind == 2 {
                if c.ml_key != 0 {
                    mut e = sha256_wipe(c.ml_key, 4032)
                    mut e = __release(c.ml_key, 4032)
                }
                mut c.ml_key = k
            } else {
                if c.ec_key != 0 {
                    mut e = sha256_wipe(c.ec_key, 4032)
                    mut e = __release(c.ec_key, 4032)
                }
                mut c.ec_key = k
                mut c.ec_scheme = 0x0403
                if kind == 3 { mut c.ec_scheme = 0x0503 }
            }
            mut r = 1
        }
    }
    if r == 0 {
        mut e = sha256_wipe(k, 4032)
        mut e = __release(k, 4032)
    }
    mut e = sha256_wipe(buf_ptr(b), b.cap)
    buf_free(b)
    buf_free(list)
}

// The same with the paths of two files.
fn tls_config_files(c: *TlsConfig, chain_path: string, key_path: string) (r: i64) {
    let a: *Buf = __alloca(64)
    let b: *Buf = __alloca(64)
    let e: i64 = buf_init(a, 16384)
    mut e = buf_init(b, 16384)
    mut r = 0
    if tls_file(chain_path, a) == 1 && tls_file(key_path, b) == 1 {
        mut r = tls_config_add(c, buf_view(a), buf_view(b))
    } else {
        mut g_tls_err = "cannot read the files of the certificate and the key"
    }
    mut e = sha256_wipe(buf_ptr(b), b.cap)
    buf_free(a)
    buf_free(b)
}

fn tls_file(path: string, b: *Buf) (r: i64) {
    mut r = 0
    let fd: i64 = __os_open(path, 0)
    if fd >= 0 {
        let k: i64 = 1
        while k > 0 {
            let e: i64 = buf_need(b, 4096)
            mut k = __os_read(fd, buf_ptr(b) + buf_len(b), b.cap - buf_len(b))
            if k > 0 { mut b.len = b.len + k }
        }
        mut k = __os_close(fd)
        mut r = 1
    }
}

// === A connection ===

struct Tls {
    cfg: *TlsConfig,
    state: i64,         // 0 waits for a ClientHello, 1 for the second after
                        // HelloRetryRequest, 2 for the Finished of the
                        // client, 3 application data, 4 closed, 5 failed
    inb: Buf,           // records that came, not yet taken
    hs: Buf,            // handshake messages, not yet whole
    out: Buf,           // records to send
    sent: i64,          // how many of them went out
    mem: i64,           // 1024 bytes of secrets (tls_new)
    group: i64,         // the group of the key exchange
    sig: i64,           // the signature scheme of the server
    suite: i64,         // the cipher suite: 0x1303 ChaCha20-Poly1305,
                        // 0x1301 AES-128-GCM, 0x1302 AES-256-GCM
    hl: i64,            // the length of its hash: 32 (SHA-256), 48 (SHA-384)
    aes: i64,           // for AES: the contexts of lib/aes.al, the keys
                        // that come and then the keys to send
    alpn: i64,          // 1 when http/1.1 was chosen
    rkeys: i64,         // 0 plain records come, 1 keys of the handshake,
    wkeys: i64,         // 2 keys of the application; the same to send
    rseq: i64,
    wseq: i64,
    sid: i64,           // the length of the session id of the ClientHello
    ccs: i64,           // 1 after the ChangeCipherSpec of compatibility
    alert: i64,         // the alert that ended the connection, or -1
    taken: i64,         // for tls_http: the bytes of c.out sealed already
    closed: i64,        // 1 after the close_notify of the other side
    client: i64,        // 1 for the client side
    host: [u8],         // the client: the name of the server
    kx: i64,            // the client: the secret keys of its shares
    certs: Buf,         // the client: the server's certificates, DER
    leaf: *X509,        // the client: the server's certificate
    creq: i64,          // the client: 1 when the server asked for a
                        // certificate (the client sends none)
    proto: string,      // the protocol agreed (ALPN), "" for none
    quic: i64,          // 1: the handshake of QUIC (=== For QUIC ===)
    qo0: *Buf,          // QUIC: the handshake messages to send in Initial,
    qo1: *Buf,          //   Handshake
    qo2: *Buf,          //   and 1-RTT packets
    qsec: i64,          // QUIC: the traffic secrets, 4 of 48 bytes (the
                        //   handshake's to read and to send, then the
                        //   application's), and which are there (bits)
    qhave: i64,
    qparams: Buf,       // QUIC: the transport parameters of this side
    qpeer: Buf,         // ... and of the other side
    norandom: i64       // 1 when the kernel gave no random bytes for this
                        // connection (tls_random): its handshake fails
}

// The secrets at t.mem (2304 bytes):
//   0     the state of SHA-256 of the transcript (368 bytes)
//   368   the key and the iv of records that come (32 + 12)
//   416   the key and the iv of records to send
//   464   the secret of the client's traffic, 512 the server's (handshake,
//         then application; 48 bytes each)
//   560   the handshake secret
//   608   the session id of the ClientHello (32)
//   640   the client's secret of the application, until its Finished
//   688   the state of SHA-384 of the transcript (1488 bytes): both hashes
//         run until the cipher suite says which one counts
//   2176  the client: the random of its ClientHello (32)

// n random bytes of the kernel at p, for the connection t.  When the
// kernel gives none, the connection is marked, and its handshake fails
// where it is checked: a key or a nonce of bytes that are not random is
// one that others can know.
fn tls_random(t: *Tls, p: i64, n: i64) (r: i64) {
    mut r = __random(p, n)
    if r != 0 {
        mut t.norandom = 1
        mut g_tls_err = "the kernel gives no random bytes"
    }
}

fn tls_new(cfg: *TlsConfig) (r: *Tls) {
    let t = make(Tls)
    mut t.cfg = cfg
    let e: i64 = buf_init(&t.inb, 18432)
    mut e = buf_init(&t.hs, 4096)
    mut e = buf_init(&t.out, 8192)
    mut t.mem = __malloc(2304)
    mut e = sha256_init(t.mem)
    mut e = sha384_init(t.mem + 688)
    mut t.hl = 32
    mut t.alert = -1
    mut r = t
}

fn tls_free(t: *Tls) {
    let e: i64 = sha256_wipe(t.mem, 2304)
    mut e = __release(t.mem, 2304)
    if t.aes != 0 {
        mut e = aes_wipe(t.aes)
        mut e = aes_wipe(t.aes + aes_size())
        mut e = __release(t.aes, 2 * aes_size())
    }
    if t.client == 1 {
        if t.kx != 0 {
            mut e = sha256_wipe(t.kx, 2560)
            mut e = __release(t.kx, 2560)
        }
        buf_free(&t.certs)
        if t.leaf != 0 { free(t.leaf) }
        free(t.host)
    }
    if t.quic == 1 {
        buf_free(t.qo0)
        buf_free(t.qo1)
        buf_free(t.qo2)
        free(t.qo0)
        free(t.qo1)
        free(t.qo2)
        mut e = sha256_wipe(t.qsec, 192)
        mut e = __release(t.qsec, 192)
        buf_free(&t.qparams)
        buf_free(&t.qpeer)
    }
    buf_free(&t.inb)
    buf_free(&t.hs)
    buf_free(&t.out)
    free(t)
}

// The group of the key exchange (0x11ec X25519MLKEM768, ...), 0 before
// the ServerHello.
fn tls_group(t: *Tls) (r: i64) {
    mut r = t.group
}

// The signature scheme of the server's CertificateVerify (0x0905 mldsa65,
// 0x0403 ecdsa_secp256r1_sha256, 0x0503 ecdsa_secp384r1_sha384), 0 before
// it.
fn tls_sig(t: *Tls) (r: i64) {
    mut r = t.sig
}

// The cipher suite (0x1303 TLS_CHACHA20_POLY1305_SHA256, 0x1301
// TLS_AES_128_GCM_SHA256, 0x1302 TLS_AES_256_GCM_SHA384), 0 before the
// ServerHello.
fn tls_suite(t: *Tls) (r: i64) {
    mut r = t.suite
}

// The protocol agreed (ALPN): 1 http/1.1, 2 h2 (a client), 3 another one
// the client offered, 0 none.
fn tls_alpn(t: *Tls) (r: i64) {
    mut r = t.alpn
}

// 1 once the handshake is done.
fn tls_ready(t: *Tls) (r: i64) {
    mut r = 0
    if t.state == 3 { mut r = 1 }
}

// --- the key schedule (SHA-256 or SHA-384: hl 32 or 48) ---

// HMAC with the hash of hl bytes, in a state of 2976 bytes at st.
fn tls_hmac_init(hl: i64, st: i64, key: i64, kn: i64) (r: i64) {
    if hl == 48 { mut r = hmac_sha384_init(st, key, kn) } else { mut r = hmac_sha256_init(st, key, kn) }
}

fn tls_hmac_add(hl: i64, st: i64, p: i64, n: i64) (r: i64) {
    if hl == 48 { mut r = hmac_sha384_add(st, p, n) } else { mut r = hmac_sha256_add(st, p, n) }
}

fn tls_hmac_end(hl: i64, st: i64, out: i64) (r: i64) {
    if hl == 48 { mut r = hmac_sha384_end(st, out) } else { mut r = hmac_sha256_end(st, out) }
}

// HKDF-Expand-Label(secret, "tls13 " label, context, n) to out, n at most
// 255; the secret has hl bytes.
fn tls_label(hl: i64, secret: i64, label: string, ctx: i64, ctxn: i64, out: i64, n: i64) (r: i64) {
    let info: i64 = __alloca(128)
    let st: i64 = __alloca(2976)
    let t: i64 = __alloca(48)
    let one: i64 = __alloca(8)
    let ln: i64 = __str_len(label)
    __byte_store(info, 0, n >> 8)
    __byte_store(info, 1, n & 255)
    __byte_store(info, 2, 6 + ln)
    let e: i64 = buf_copy(info + 3, "tls13 ", 6)
    mut e = buf_copy(info + 9, label, ln)
    __byte_store(info, 9 + ln, ctxn)
    mut e = buf_copy(info + 10 + ln, ctx, ctxn)
    let len: i64 = 10 + ln + ctxn
    let done: i64 = 0
    let i: i64 = 1
    while done < n {
        mut e = tls_hmac_init(hl, st, secret, hl)
        if i > 1 { mut e = tls_hmac_add(hl, st, t, hl) }
        mut e = tls_hmac_add(hl, st, info, len)
        __byte_store(one, 0, i)
        mut e = tls_hmac_add(hl, st, one, 1)
        mut e = tls_hmac_end(hl, st, t)
        let k: i64 = n - done
        if k > hl { mut k = hl }
        mut e = buf_copy(out + done, t, k)
        mut done = done + k
        mut i = i + 1
    }
    mut r = sha256_wipe(t, 48)
}

// HKDF-Extract(salt, ikm) to out (hl bytes; the salt has hl bytes).
fn tls_extract(hl: i64, salt: i64, ikm: i64, ikmn: i64, out: i64) (r: i64) {
    let st: i64 = __alloca(2976)
    mut r = tls_hmac_init(hl, st, salt, hl)
    mut r = tls_hmac_add(hl, st, ikm, ikmn)
    mut r = tls_hmac_end(hl, st, out)
}

// The hash of the transcript so far to out (t.hl bytes).
fn tls_transcript(t: *Tls, out: i64) (r: i64) {
    if t.hl == 48 {
        // the hash of the transcript is no secret
        let st: i64 = __alloca(1488)
        mut r = buf_copy(st, public(t.mem + 688), 1488)
        mut r = sha384_end(st, out)
    } else {
        let st: i64 = __alloca(368)
        mut r = buf_copy(st, public(t.mem), 368)
        mut r = sha256_end(st, out)
    }
}

// The hash of nothing to out (t.hl bytes).
fn tls_empty_hash(t: *Tls, out: i64) (r: i64) {
    let st: i64 = __alloca(1488)
    if t.hl == 48 {
        mut r = sha384_init(st)
        mut r = sha384_end(st, out)
    } else {
        mut r = sha256_init(st)
        mut r = sha256_end(st, out)
    }
}

fn tls_hash_add(t: *Tls, p: i64, n: i64) (r: i64) {
    // the transcript is no secret, nor the hash of it
    mut r = sha256_add(public(t.mem), p, n)
    mut r = sha512_add(public(t.mem + 688), p, n)
}

// The key and the iv of the traffic secret at s to at (t.mem + 368 for
// the keys that come, t.mem + 416 for those to send): 32 + 12 bytes, or
// 16 + 12 for AES-128-GCM; the round keys of AES go to t.aes.
fn tls_keys(t: *Tls, s: i64, at: i64) (r: i64) {
    if t.quic == 1 {
        // QUIC protects its packets itself: it gets the secret of the
        // level that begins here (1 the handshake, 2 the application)
        let dir: i64 = 0
        let lvl: i64 = t.rkeys + 1
        if at == t.mem + 416 {
            mut dir = 1
            mut lvl = t.wkeys + 1
        }
        let k: i64 = (lvl - 1) * 2 + dir
        mut r = buf_copy(t.qsec + k * 48, s, t.hl)
        mut t.qhave = t.qhave | (1 << k)
        return
    }
    let kn: i64 = 32
    if t.suite == 0x1301 { mut kn = 16 }
    mut r = tls_label(t.hl, s, "key", 0, 0, at, kn)
    mut r = tls_label(t.hl, s, "iv", 0, 0, at + 32, 12)
    if t.suite != 0x1303 {
        if t.aes == 0 { mut t.aes = __malloc(2 * aes_size()) }
        let ctx: i64 = t.aes
        if at == t.mem + 416 { mut ctx = t.aes + aes_size() }
        mut r = aes_key(ctx, view([u8], at, kn))
    }
}

// The nonce of a record: the iv at k + 32 with the sequence number seq
// added (xor) to its last 8 bytes, to out (12 bytes).
fn tls_nonce(out: i64, k: i64, seq: i64) (r: i64) {
    mut r = buf_copy(out, k + 32, 12)
    for i in 0..8 {
        __byte_store(out, 4 + i, __byte_load(out, 4 + i) ^ ((seq >> (56 - 8 * i)) & 255))
    }
}

// The n bytes at h + 5 encrypted in place, the tag after them; the 5 bytes
// at h, the header of the record, are the data that the tag covers.
fn tls_seal(t: *Tls, h: i64, n: i64) (r: i64) {
    if t.suite != 0x1303 {
        let iv: i64 = __alloca(16)
        mut r = tls_nonce(iv, t.mem + 416, t.wseq)
        mut r = aes_gcm_seal(t.aes + aes_size(), view([u8], iv, 12), view([u8], h, 5), h + 5, n, h + 5, h + 5 + n)
    } else {
        let st: [u32] = tls_chacha(__alloca(64), t.mem + 416, t.wseq)
        mut r = secure_stream(st, h + 5, h + 5, n)
        // the tag is sent
        mut r = secure_tag(st, view([u8], h, 5), h + 5, n, public(h + 5 + n))
    }
    mut t.wseq = t.wseq + 1
}

// The record at q (its header, then n bytes and the tag of 16): 1 when its
// tag is right, and it is decrypted in place; else 0.
fn tls_open(t: *Tls, q: i64, n: i64) (r: i64) {
    mut r = 0
    if t.suite != 0x1303 {
        let iv: i64 = __alloca(16)
        let e: i64 = tls_nonce(iv, t.mem + 368, t.rseq)
        mut r = aes_gcm_open(t.aes, view([u8], iv, 12), view([u8], q, 5), q + 5, n, q + 5, q + 5 + n)
    } else {
        let st: [u32] = tls_chacha(__alloca(64), t.mem + 368, t.rseq)
        let tag: i64 = __alloca(16)
        let e: i64 = secure_tag(st, view([u8], q, 5), q + 5, n, tag)
        let a: i64 = __mem_load(tag) ^ __mem_load(q + 5 + n)
        let c: i64 = __mem_load(tag + 8) ^ __mem_load(q + 5 + n + 8)
        // whether the tag is right may be known: the client learns it
        if public((a | c) == 0) {
            mut e = secure_stream(st, q + 5, q + 5, n)
            mut r = 1
        }
    }
    if r == 1 { mut t.rseq = t.rseq + 1 }
}

// --- records ---

// The state of ChaCha20 for the key at k and the nonce: the iv at k + 32
// with the sequence number seq added (xor) to its last 8 bytes.
fn tls_chacha(p: i64, k: i64, seq: i64) (r: [u32]) {
    mut r = view([u32], p, 16)
    mut r[0] = 0x61707865
    mut r[1] = 0x3320646e
    mut r[2] = 0x79622d32
    mut r[3] = 0x6b206574
    let e: i64 = buf_copy(p + 16, k, 32)
    mut r[12] = 0
    let n: i64 = __alloca(16)
    mut e = buf_copy(n, k + 32, 12)
    for i in 0..8 {
        __byte_store(n, 4 + i, __byte_load(n, 4 + i) ^ ((seq >> (56 - 8 * i)) & 255))
    }
    mut r[13] = __byte_load(n, 0) | (__byte_load(n, 1) << 8) | (__byte_load(n, 2) << 16) | (__byte_load(n, 3) << 24)
    mut r[14] = __byte_load(n, 4) | (__byte_load(n, 5) << 8) | (__byte_load(n, 6) << 16) | (__byte_load(n, 7) << 24)
    mut r[15] = __byte_load(n, 8) | (__byte_load(n, 9) << 8) | (__byte_load(n, 10) << 16) | (__byte_load(n, 11) << 24)
}

// A record of the type kind with the n bytes at p, to send: plain while
// there are no keys, else encrypted (TLSInnerPlaintext, the type 23 outside).
fn tls_record(t: *Tls, kind: i64, p: i64, n: i64) (r: i64) {
    mut r = 0
    // QUIC has no records: no ChangeCipherSpec, and its own alerts
    if t.quic == 1 { return }
    let b: *Buf = &t.out
    mut r = buf_need(b, n + 32)
    let h: i64 = buf_ptr(b) + buf_len(b)
    if t.wkeys == 0 {
        __byte_store(h, 0, kind)
        __byte_store(h, 1, 3)
        __byte_store(h, 2, 3)
        __byte_store(h, 3, n >> 8)
        __byte_store(h, 4, n & 255)
        mut r = buf_copy(h + 5, p, n)
        mut b.len = b.len + 5 + n
    } else {
        let len: i64 = n + 1 + 16
        __byte_store(h, 0, 23)
        __byte_store(h, 1, 3)
        __byte_store(h, 2, 3)
        __byte_store(h, 3, len >> 8)
        __byte_store(h, 4, len & 255)
        mut r = buf_copy(h + 5, p, n)
        __byte_store(h, 5 + n, kind)
        mut r = tls_seal(t, h, n + 1)
        mut b.len = b.len + 5 + len
    }
    mut r = 0
}

// Handshake messages (with their headers) in records of at most 16384
// bytes.
fn tls_hs_out(t: *Tls, p: i64, n: i64) (r: i64) {
    if t.quic == 1 {
        // QUIC carries them in CRYPTO frames of the level they belong to
        let o: *Buf = t.qo0
        if t.wkeys == 1 { mut o = t.qo1 }
        if t.wkeys == 2 { mut o = t.qo2 }
        mut r = buf_bytes(o, p, n)
        mut r = 0
        return
    }
    let at: i64 = 0
    while at < n {
        let k: i64 = n - at
        if k > 16384 { mut k = 16384 }
        mut r = tls_record(t, 22, p + at, k)
        mut at = at + k
    }
    mut r = 0
}

// The alert desc, and the end of the connection.
fn tls_fail(t: *Tls, desc: i64) (r: i64) {
    if t.state != 5 && t.state != 4 {
        let a: i64 = __alloca(8)
        __byte_store(a, 0, 2)
        __byte_store(a, 1, desc)
        mut r = tls_record(t, 21, a, 2)
        // (an alert that came keeps its number)
        if t.alert < 0 || t.quic == 0 { mut t.alert = desc }
    }
    mut t.state = 5
    mut r = 0
}

// Send what is queued: 1 when all went out, 0 when some waits (wait until
// fd can be written), -1 when the socket is broken.
fn tls_push(t: *Tls, fd: i64) (r: i64) {
    let b: *Buf = &t.out
    let go: i64 = 1
    mut r = 1
    while go == 1 && t.sent < buf_len(b) {
        let k: i64 = net_send(fd, buf_ptr(b) + t.sent, buf_len(b) - t.sent)
        if k > 0 {
            mut t.sent = t.sent + k
        } else {
            mut go = 0
            mut r = 0
            if net_again(k) == 0 { mut r = -1 }
        }
    }
    if t.sent >= buf_len(b) {
        let e: i64 = buf_clear(b)
        mut t.sent = 0
    }
}

fn tls_left(t: *Tls) (r: i64) {
    mut r = buf_len(&t.out) - t.sent
}

// === The handshake ===

// What a ClientHello offers.
struct TlsHello {
    sid: i64,           // the session id: where, how long
    sid_len: i64,
    chacha: i64,        // 1 when it offers TLS_CHACHA20_POLY1305_SHA256
    aes128: i64,        // 1 when it offers TLS_AES_128_GCM_SHA256
    aes256: i64,        // 1 when it offers TLS_AES_256_GCM_SHA384
    tls13: i64,         // 1 when supported_versions has 0x0304
    groups: i64,        // where its supported_groups are, and how many bytes
    groups_len: i64,
    shares: i64,        // where its key shares are, how many bytes
    shares_len: i64,
    ecdsa: i64,         // 1 when signature_algorithms has ecdsa_secp256r1_sha256
    ecdsa384: i64,      // 1 when it has ecdsa_secp384r1_sha384
    mldsa: i64,         // 1 when it has mldsa65
    sigs: i64,          // 1 when it has signature_algorithms
    alpn: i64,          // 1 when ALPN offers http/1.1
    alpn_any: i64,      // 1 when it has ALPN
    protos: i64,        // where its protocols (ALPN) are, how many bytes
    protos_len: i64,
    quic: i64,          // where its transport parameters of QUIC are, 0
    quic_len: i64       // without them; how many bytes
}

// The groups, in order of preference; 0 ends the list, classical from 3.
fn tls_pref(i: i64) (r: i64) {
    mut r = 0
    if i == 0 { mut r = 0x11ec }
    if i == 1 { mut r = 0x11eb }
    if i == 2 { mut r = 0x0201 }
    if i == 3 { mut r = 0x001d }
    if i == 4 { mut r = 0x0017 }
}

// The length of the key share of the client for group g.
fn tls_share_len(g: i64) (r: i64) {
    mut r = 0
    if g == 0x11ec { mut r = 1184 + 32 }
    if g == 0x11eb { mut r = 65 + 1184 }
    if g == 0x0201 { mut r = 1184 }
    if g == 0x001d { mut r = 32 }
    if g == 0x0017 { mut r = 65 }
}

// 1 when the list of groups (2 bytes each) at p, n bytes, has g.
fn tls_has_group(p: i64, n: i64, g: i64) (r: i64) {
    mut r = 0
    let i: i64 = 0
    while i + 1 < n {
        if ((__byte_load(p, i) << 8) | __byte_load(p, i + 1)) == g { mut r = 1 }
        mut i = i + 2
    }
}

// The key share of group g in the ClientHello: where it is, or 0.
fn tls_share(h: *TlsHello, g: i64) (r: i64) {
    mut r = 0
    let d: *TlsRd = __alloca(32)
    let e: i64 = tls_rd(d, h.shares, h.shares_len)
    while d.at < d.n && d.bad == 0 {
        let group: i64 = tls_u16(d)
        let n: i64 = tls_u16(d)
        let at: i64 = tls_take(d, n)
        if d.bad == 0 && group == g && n == tls_share_len(g) && r == 0 { mut r = at }
    }
}

// Read the ClientHello of n bytes at p (its body): 1, or the alert.
fn tls_hello(h: *TlsHello, p: i64, n: i64) (r: i64) {
    let d: *TlsRd = __alloca(32)
    let e: i64 = tls_rd(d, p, n)
    let version: i64 = tls_u16(d)
    let random: i64 = tls_take(d, 32)
    mut h.sid_len = tls_u8(d)
    mut h.sid = tls_take(d, h.sid_len)
    let ns: i64 = tls_u16(d)
    let suites: i64 = tls_take(d, ns)
    let i: i64 = 0
    while i + 1 < ns && d.bad == 0 {
        if __byte_load(suites, i) == 0x13 && __byte_load(suites, i + 1) == 0x03 { mut h.chacha = 1 }
        if __byte_load(suites, i) == 0x13 && __byte_load(suites, i + 1) == 0x01 { mut h.aes128 = 1 }
        if __byte_load(suites, i) == 0x13 && __byte_load(suites, i + 1) == 0x02 { mut h.aes256 = 1 }
        mut i = i + 2
    }
    let nc: i64 = tls_u8(d)
    let comp: i64 = tls_take(d, nc)
    let ne: i64 = tls_u16(d)
    let ext: *TlsRd = __alloca(32)
    mut e = tls_rd(ext, tls_take(d, ne), ne)
    mut r = 50
    if d.bad == 1 || d.at != d.n || h.sid_len > 32 || ns % 2 == 1 { return }
    // the compression of TLS 1.3: none (one byte 0)
    mut r = 47
    if nc != 1 || __byte_load(comp, 0) != 0 { return }
    // the reader of one extension (made once: __alloca in the loop would
    // take 32 bytes of the stack for every extension)
    let x: *TlsRd = __alloca(32)
    while ext.at < ext.n && ext.bad == 0 {
        let kind: i64 = tls_u16(ext)
        let len: i64 = tls_u16(ext)
        let body: i64 = tls_take(ext, len)
        mut e = tls_rd(x, body, len)
        if ext.bad == 0 {
            if kind == 43 {
                let m: i64 = tls_u8(x)
                let at: i64 = tls_take(x, m)
                mut i = 0
                while i + 1 < m && x.bad == 0 {
                    if __byte_load(at, i) == 3 && __byte_load(at, i + 1) == 4 { mut h.tls13 = 1 }
                    mut i = i + 2
                }
            }
            if kind == 10 {
                mut h.groups_len = tls_u16(x)
                mut h.groups = tls_take(x, h.groups_len)
            }
            if kind == 51 {
                mut h.shares_len = tls_u16(x)
                mut h.shares = tls_take(x, h.shares_len)
            }
            if kind == 13 {
                let m: i64 = tls_u16(x)
                let at: i64 = tls_take(x, m)
                mut h.sigs = 1
                mut i = 0
                while i + 1 < m && x.bad == 0 {
                    if __byte_load(at, i) == 4 && __byte_load(at, i + 1) == 3 { mut h.ecdsa = 1 }
                    if __byte_load(at, i) == 5 && __byte_load(at, i + 1) == 3 { mut h.ecdsa384 = 1 }
                    if __byte_load(at, i) == 9 && __byte_load(at, i + 1) == 5 { mut h.mldsa = 1 }
                    mut i = i + 2
                }
            }
            if kind == 16 {
                mut h.alpn_any = 1
                let m: i64 = tls_u16(x)
                let end: i64 = x.at + m
                mut h.protos = x.p + x.at
                mut h.protos_len = m
                while x.at < end && x.bad == 0 {
                    let k: i64 = tls_u8(x)
                    let at: i64 = tls_take(x, k)
                    if x.bad == 0 && k == 8 && tls_is(view([u8], at, 8), 0, "http/1.1") == 1 { mut h.alpn = 1 }
                }
            }
            if kind == 57 {
                mut h.quic = body
                mut h.quic_len = len
            }
            if x.bad == 1 { mut ext.bad = 1 }
        }
    }
    mut r = 50
    if ext.bad == 1 { return }
    mut r = 70
    if h.tls13 == 0 { return }
    mut r = 109
    if h.sigs == 0 || h.groups == 0 || h.shares == 0 { return }
    mut r = 1
}

// Choose the group: a post-quantum one whose share came, else one the
// client can do (a HelloRetryRequest asks for its share: -group), else a
// classical one in the same way.  0 when there is none.
fn tls_choose(t: *Tls, h: *TlsHello) (r: i64) {
    mut r = 0
    let last: i64 = 5
    if t.cfg.classical == 0 { mut last = 3 }
    let i: i64 = 0
    // the post-quantum groups, then the classical ones
    let from: i64 = 0
    while from < last && r == 0 {
        let to: i64 = 3
        if from == 3 { mut to = last }
        mut i = from
        while i < to && r == 0 {
            if tls_share(h, tls_pref(i)) != 0 { mut r = tls_pref(i) }
            mut i = i + 1
        }
        mut i = from
        while i < to && r == 0 {
            if tls_has_group(h.groups, h.groups_len, tls_pref(i)) == 1 { mut r = 0 - tls_pref(i) }
            mut i = i + 1
        }
        mut from = to
    }
}

// --- writing messages ---

fn tls_w8(b: *Buf, v: i64) (r: i64) {
    mut r = buf_byte(b, v & 255)
}

fn tls_w16(b: *Buf, v: i64) (r: i64) {
    mut r = buf_byte(b, (v >> 8) & 255)
    mut r = buf_byte(b, v & 255)
}

fn tls_w24(b: *Buf, v: i64) (r: i64) {
    mut r = buf_byte(b, (v >> 16) & 255)
    mut r = tls_w16(b, v)
}

// The length (n bytes, big-endian) of what was written from at on, into
// the n bytes in front of at.
fn tls_fill(b: *Buf, at: i64, n: i64) (r: i64) {
    let len: i64 = buf_len(b) - at
    for i in 0..n {
        __byte_store(buf_ptr(b), at - 1 - i, (len >> (8 * i)) & 255)
    }
    mut r = 0
}

// The ServerHello (or with hrr 1 the HelloRetryRequest) with the key share
// ks of n bytes (for HelloRetryRequest: the group only).
fn tls_server_hello(t: *Tls, b: *Buf, h: *TlsHello, hrr: i64, ks: i64, n: i64) (r: i64) {
    mut r = buf_clear(b)
    mut r = tls_w8(b, 2)
    mut r = tls_w24(b, 0)
    let at: i64 = buf_len(b)
    mut r = tls_w16(b, 0x0303)
    mut r = buf_need(b, 32)
    if hrr == 1 {
        let m: i64 = buf_ptr(b) + buf_len(b)
        mut r = buf_bytes(b, "\xcf\x21\xad\x74\xe5\x9a\x61\x11\xbe\x1d\x8c\x02\x1e\x65\xb8\x91\xc2\xa2\x11\x16\x7a\xbb\x8c\x5e\x07\x9e\x09\xe2\xc8\xa8\x33\x9c", 32)
    } else {
        let e: i64 = tls_random(t, buf_ptr(b) + buf_len(b), 32)
        mut b.len = b.len + 32
    }
    mut r = tls_w8(b, t.sid)
    // the session id of the client, kept among the secrets
    mut r = buf_bytes(b, public(t.mem + 608), t.sid)
    mut r = tls_w16(b, t.suite)
    mut r = tls_w8(b, 0)
    mut r = tls_w16(b, 0)
    let ext: i64 = buf_len(b)
    mut r = tls_w16(b, 43)
    mut r = tls_w16(b, 2)
    mut r = tls_w16(b, 0x0304)
    mut r = tls_w16(b, 51)
    if hrr == 1 {
        mut r = tls_w16(b, 2)
        mut r = tls_w16(b, t.group)
    } else {
        mut r = tls_w16(b, 4 + n)
        mut r = tls_w16(b, t.group)
        mut r = tls_w16(b, n)
        mut r = buf_bytes(b, ks, n)
    }
    mut r = tls_fill(b, ext, 2)
    mut r = tls_fill(b, at, 3)
}

// The key exchange for the group of t with the client's share at cs: the
// server's share into ks (its length is the result) and the shared secret
// into ss (g_tls_ss bytes); 0 when the share of the client is not right.
let g_tls_ss: i64 = 0

fn tls_exchange(t: *Tls, cs: i64, ks: i64, ss: i64) (r: i64) {
    let g: i64 = t.group
    let sk: i64 = __alloca(64)
    let ok: i64 = 1
    let e: i64 = 0
    let nine: i64 = __alloca(32)
    for i in 0..32 {
        __byte_store(nine, i, 0)
    }
    __byte_store(nine, 0, 9)
    mut r = 0
    let x: i64 = 0
    let kem: i64 = 0
    if g == 0x11ec {
        mut kem = cs
        mut x = cs + 1184
    }
    if g == 0x11eb { mut kem = cs + 65 }
    if g == 0x0201 { mut kem = cs }
    if g == 0x001d { mut x = cs }
    // ML-KEM-768: the server wraps a secret of 32 random bytes for the key
    // of the client
    let kt: i64 = 0
    let kk: i64 = 0
    if kem != 0 {
        mut kt = __malloc(1088)
        mut kk = __alloca(32)
        let m: i64 = __alloca(32)
        if __random(m, 32) != 0 { mut ok = 0 }
        if mlkem_wrap(view([u8], kem, 1184), view([u8], m, 32), view([u8], kt, 1088), view([u8], kk, 32)) == 0 { mut ok = 0 }
        mut e = sha256_wipe(m, 32)
    }
    let xs: i64 = __alloca(32)
    let xp: i64 = __alloca(32)
    if x != 0 {
        if __random(sk, 32) != 0 { mut ok = 0 }
        // the public key goes to the client
        mut e = x25519(public(view([u8], xp, 32)), view([u8], sk, 32), view([u8], nine, 32))
        if x25519(view([u8], xs, 32), view([u8], sk, 32), view([u8], x, 32)) == 0 { mut ok = 0 }
    }
    let ps: i64 = __alloca(32)
    let pp: i64 = __alloca(72)
    if g == 0x11eb || g == 0x0017 {
        if p256_keys_at(sk, public(pp)) == 0 { mut ok = 0 }
        if p256_ecdh_at(ps, sk, cs) == 0 { mut ok = 0 }
    }
    if ok == 1 {
        if g == 0x11ec {
            mut e = buf_copy(ks, kt, 1088)
            mut e = buf_copy(ks + 1088, xp, 32)
            mut e = buf_copy(ss, kk, 32)
            mut e = buf_copy(ss + 32, xs, 32)
            mut g_tls_ss = 64
            mut r = 1120
        }
        if g == 0x11eb {
            mut e = buf_copy(ks, pp, 65)
            mut e = buf_copy(ks + 65, kt, 1088)
            mut e = buf_copy(ss, ps, 32)
            mut e = buf_copy(ss + 32, kk, 32)
            mut g_tls_ss = 64
            mut r = 65 + 1088
        }
        if g == 0x0201 {
            mut e = buf_copy(ks, kt, 1088)
            mut e = buf_copy(ss, kk, 32)
            mut g_tls_ss = 32
            mut r = 1088
        }
        if g == 0x001d {
            mut e = buf_copy(ks, xp, 32)
            mut e = buf_copy(ss, xs, 32)
            mut g_tls_ss = 32
            mut r = 32
        }
        if g == 0x0017 {
            mut e = buf_copy(ks, pp, 65)
            mut e = buf_copy(ss, ps, 32)
            mut g_tls_ss = 32
            mut r = 65
        }
    }
    if kt != 0 {
        mut e = sha256_wipe(kk, 32)
        mut e = __release(kt, 1088)
    }
    mut e = sha256_wipe(sk, 64)
    mut e = sha256_wipe(xs, 32)
    mut e = sha256_wipe(ps, 32)
}

// The DER of an ECDSA signature r || s (2 k bytes at sig, k 32 or 48)
// into b: at most 104 bytes, so its length is one byte.
fn tls_der_sig(b: *Buf, sig: i64, k: i64) (r: i64) {
    let at: i64 = 0
    mut r = tls_w8(b, 0x30)
    mut r = tls_w8(b, 0)
    let start: i64 = buf_len(b)
    for half in 0..2 {
        let p: i64 = sig + k * half
        let i: i64 = 0
        while i < k - 1 && __byte_load(p, i) == 0 {
            mut i = i + 1
        }
        let pad: i64 = 0
        if __byte_load(p, i) >= 128 { mut pad = 1 }
        mut r = tls_w8(b, 2)
        mut r = tls_w8(b, k - i + pad)
        if pad == 1 { mut r = tls_w8(b, 0) }
        mut r = buf_bytes(b, p + i, k - i)
    }
    __byte_store(buf_ptr(b), start - 1, buf_len(b) - start)
    mut r = 0
}

// Hash the message of n bytes at p into the transcript.
fn tls_msg(t: *Tls, p: i64, n: i64) (r: i64) {
    mut r = tls_hash_add(t, p, n)
}

// The answer to a ClientHello: the server's flight, and the keys.  1, or
// the alert.
fn tls_answer(t: *Tls, h: *TlsHello, ch: i64, chn: i64) (r: i64) {
    let cfg = t.cfg
    mut r = 40
    // the certificate: ML-DSA-65 for a client that takes it, else ECDSA
    // for a client that takes the scheme of its curve
    let ml: i64 = 0
    if h.mldsa == 1 && cfg.ml_key != 0 { mut ml = 1 }
    let ec: i64 = 0
    if cfg.ec_key != 0 && cfg.ec_scheme == 0x0403 && h.ecdsa == 1 { mut ec = 1 }
    if cfg.ec_key != 0 && cfg.ec_scheme == 0x0503 && h.ecdsa384 == 1 { mut ec = 1 }
    // the cipher suite: ChaCha20-Poly1305, the fastest here, else
    // AES-128-GCM, which every client of TLS 1.3 has, else AES-256-GCM
    // with SHA-384; the same after a HelloRetryRequest
    let suite: i64 = 0
    if h.aes256 == 1 { mut suite = 0x1302 }
    if h.aes128 == 1 { mut suite = 0x1301 }
    if h.chacha == 1 { mut suite = 0x1303 }
    let proto: i64 = 0
    let proto_n: i64 = 0
    if t.quic == 1 {
        // QUIC here protects its packets with AES-128-GCM
        mut suite = 0
        if h.aes128 == 1 { mut suite = 0x1301 }
        // its transport parameters must be there (missing_extension)
        mut r = 109
        if h.quic == 0 { return }
        // and one protocol of the client's that this server speaks
        // (no_application_protocol)
        mut r = 120
        let mine: [u8] = buf_view(&cfg.protos)
        let i: i64 = 0
        while i < h.protos_len && proto == 0 {
            let k: i64 = __byte_load(h.protos, i)
            let j: i64 = 0
            while j < mine.len && proto == 0 {
                let m: i64 = mine[j]
                if m == k && i + 1 + k <= h.protos_len {
                    let same: bool = true
                    for x in 0..k {
                        if mine[j + 1 + x] != __byte_load(h.protos, i + 1 + x) { mut same = false }
                    }
                    if same {
                        mut proto = h.protos + i + 1
                        mut proto_n = k
                    }
                }
                mut j = j + 1 + m
            }
            mut i = i + 1 + k
        }
        if proto == 0 { return }
        mut r = 40
    }
    if suite == 0 { return }
    if t.suite != 0 && t.suite != suite { return }
    mut t.suite = suite
    if suite == 0x1302 { mut t.hl = 48 }
    if ml == 0 && ec == 0 { return }
    let g: i64 = tls_choose(t, h)
    if g == 0 { return }
    let b: *Buf = __alloca(64)
    let e: i64 = buf_init(b, 4096)
    if t.state == 0 {
        mut t.sid = h.sid_len
        mut e = buf_copy(t.mem + 608, h.sid, h.sid_len)
    }
    if g < 0 {
        // HelloRetryRequest: the transcript starts again with the hash of
        // the first ClientHello (message_hash)
        mut r = 47
        if t.state == 1 {
            buf_free(b)
            return
        }
        mut t.group = 0 - g
        let hh: i64 = __alloca(56)
        mut e = tls_msg(t, ch, chn)
        __byte_store(hh, 0, 254)
        __byte_store(hh, 1, 0)
        __byte_store(hh, 2, 0)
        __byte_store(hh, 3, t.hl)
        mut e = tls_transcript(t, hh + 4)
        mut e = sha256_init(t.mem)
        mut e = sha384_init(t.mem + 688)
        mut e = tls_msg(t, hh, 4 + t.hl)
        mut e = tls_server_hello(t, b, h, 1, 0, 0)
        mut e = tls_msg(t, buf_ptr(b), buf_len(b))
        mut e = tls_hs_out(t, buf_ptr(b), buf_len(b))
        if t.sid > 0 {
            mut e = tls_record(t, 20, i64("\x01"), 1)
            mut t.ccs = 1
        }
        mut t.state = 1
        buf_free(b)
        mut r = 1
        return
    }
    if t.state == 1 && g != t.group {
        mut r = 47
        buf_free(b)
        return
    }
    mut t.group = g
    mut e = tls_msg(t, ch, chn)
    // the key exchange
    let ks: i64 = __malloc(1280)
    let ss: i64 = __alloca(64)
    let ksn: i64 = tls_exchange(t, tls_share(h, g), ks, ss)
    if ksn == 0 {
        mut r = 47
        mut e = __release(ks, 1280)
        buf_free(b)
        return
    }
    mut e = tls_server_hello(t, b, h, 0, ks, ksn)
    mut e = __release(ks, 1280)
    mut e = tls_msg(t, buf_ptr(b), buf_len(b))
    mut e = tls_hs_out(t, buf_ptr(b), buf_len(b))
    if t.sid > 0 && t.ccs == 0 {
        mut e = tls_record(t, 20, i64("\x01"), 1)
        mut t.ccs = 1
    }
    // the handshake secrets
    let hl: i64 = t.hl
    let zero: i64 = __alloca(48)
    let early: i64 = __alloca(48)
    let derived: i64 = __alloca(48)
    let hash: i64 = __alloca(48)
    for i in 0..48 {
        __byte_store(zero, i, 0)
    }
    mut e = tls_extract(hl, zero, zero, hl, early)
    mut e = tls_empty_hash(t, hash)
    mut e = tls_label(hl, early, "derived", hash, hl, derived, hl)
    mut e = tls_extract(hl, derived, ss, g_tls_ss, t.mem + 560)
    mut e = sha256_wipe(ss, 64)
    mut e = tls_transcript(t, hash)
    mut e = tls_label(hl, t.mem + 560, "c hs traffic", hash, hl, t.mem + 464, hl)
    mut e = tls_label(hl, t.mem + 560, "s hs traffic", hash, hl, t.mem + 512, hl)
    mut e = tls_keys(t, t.mem + 464, t.mem + 368)
    mut e = tls_keys(t, t.mem + 512, t.mem + 416)
    mut t.rkeys = 1
    mut t.wkeys = 1
    mut t.rseq = 0
    mut t.wseq = 0
    // EncryptedExtensions
    mut e = buf_clear(b)
    mut e = tls_w8(b, 8)
    mut e = tls_w24(b, 0)
    let at: i64 = buf_len(b)
    mut e = tls_w16(b, 0)
    let ext: i64 = buf_len(b)
    if t.quic == 1 {
        // the protocol chosen, and the transport parameters of QUIC
        mut t.alpn = 3
        mut t.proto = tls_str_of(proto, proto_n)
        mut e = tls_w16(b, 16)
        mut e = tls_w16(b, proto_n + 3)
        mut e = tls_w16(b, proto_n + 1)
        mut e = tls_w8(b, proto_n)
        mut e = buf_bytes(b, proto, proto_n)
        mut e = tls_w16(b, 57)
        mut e = tls_w16(b, buf_len(&t.qparams))
        mut e = buf_bytes(b, buf_ptr(&t.qparams), buf_len(&t.qparams))
        mut e = buf_clear(&t.qpeer)
        mut e = buf_bytes(&t.qpeer, h.quic, h.quic_len)
    } else if h.alpn == 1 && cfg.alpn == 1 {
        mut t.alpn = 1
        mut e = tls_w16(b, 16)
        mut e = tls_w16(b, 11)
        mut e = tls_w16(b, 9)
        mut e = tls_w8(b, 8)
        mut e = buf_bytes(b, "http/1.1", 8)
    }
    mut e = tls_fill(b, ext, 2)
    mut e = tls_fill(b, at, 3)
    mut e = tls_msg(t, buf_ptr(b), buf_len(b))
    mut e = tls_hs_out(t, buf_ptr(b), buf_len(b))
    // Certificate
    mut e = buf_clear(b)
    mut e = tls_w8(b, 11)
    mut e = tls_w24(b, 0)
    mut at = buf_len(b)
    mut e = tls_w8(b, 0)
    let chain: *Buf = &cfg.ec_chain
    if ml == 1 { mut chain = &cfg.ml_chain }
    mut e = tls_w24(b, buf_len(chain))
    mut e = buf_bytes(b, buf_ptr(chain), buf_len(chain))
    mut e = tls_fill(b, at, 3)
    mut e = tls_msg(t, buf_ptr(b), buf_len(b))
    mut e = tls_hs_out(t, buf_ptr(b), buf_len(b))
    // CertificateVerify: ECDSA of SHA-256 (P-256) or SHA-384 (P-384) of 64
    // spaces, the context, 0 and the hash of the transcript (98 + hl
    // bytes), or ML-DSA-65 of them
    let content: i64 = __alloca(152)
    let cn: i64 = 98 + hl
    for i in 0..64 {
        __byte_store(content, i, ' ')
    }
    mut e = buf_copy(content + 64, "TLS 1.3, server CertificateVerify", 33)
    __byte_store(content, 97, 0)
    mut e = tls_transcript(t, content + 98)
    mut e = buf_clear(b)
    mut e = tls_w8(b, 15)
    mut e = tls_w24(b, 0)
    mut at = buf_len(b)
    if ml == 1 {
        // ML-DSA-65 of the content itself, with no context and random rnd
        let msig: i64 = __malloc(3309)
        let rnd: i64 = __alloca(32)
        mut e = tls_random(t, rnd, 32)
        // the signature is sent: public (the key and rnd stay secret)
        mut e = mldsa_sign(public(view([u8], msig, 3309)), view([u8], cfg.ml_key, 4032), view([u8], content, cn), view([u8], rnd, 0), view([u8], rnd, 32))
        mut e = tls_w16(b, 0x0905)
        mut t.sig = 0x0905
        mut e = tls_w16(b, 3309)
        mut e = buf_bytes(b, msig, 3309)
        mut e = __release(msig, 3309)
    } else if cfg.ec_scheme == 0x0503 {
        let digest384: i64 = __alloca(48)
        let sig384: i64 = __alloca(96)
        mut e = sha384(view([u8], content, cn), view([u8], digest384, 48))
        // the key is secret (p384_sign_at says so), the signature public
        mut e = p384_sign_at(sig384, cfg.ec_key, digest384)
        mut e = tls_w16(b, 0x0503)
        mut t.sig = 0x0503
        mut e = tls_w16(b, 0)
        let sat384: i64 = buf_len(b)
        mut e = tls_der_sig(b, sig384, 48)
        mut e = tls_fill(b, sat384, 2)
    } else {
        let digest: i64 = __alloca(32)
        let sig: i64 = __alloca(64)
        mut e = sha256(view([u8], content, cn), view([u8], digest, 32))
        // the signature is sent: public
        mut e = p256_sign_at(public(sig), cfg.ec_key, digest)
        mut e = tls_w16(b, 0x0403)
        mut t.sig = 0x0403
        mut e = tls_w16(b, 0)
        let sat: i64 = buf_len(b)
        mut e = tls_der_sig(b, sig, 32)
        mut e = tls_fill(b, sat, 2)
    }
    mut e = tls_fill(b, at, 3)
    mut e = tls_msg(t, buf_ptr(b), buf_len(b))
    mut e = tls_hs_out(t, buf_ptr(b), buf_len(b))
    // Finished
    mut e = tls_finished(t, t.mem + 512, hash)
    mut e = buf_clear(b)
    mut e = tls_w8(b, 20)
    mut e = tls_w24(b, hl)
    mut e = buf_bytes(b, hash, hl)
    mut e = tls_msg(t, buf_ptr(b), buf_len(b))
    mut e = tls_hs_out(t, buf_ptr(b), buf_len(b))
    // the application secrets of the transcript up to here; the server
    // sends with its own from now on
    mut e = tls_empty_hash(t, derived)
    mut e = tls_label(hl, t.mem + 560, "derived", derived, hl, derived, hl)
    let master: i64 = __alloca(48)
    mut e = tls_extract(hl, derived, zero, hl, master)
    mut e = tls_transcript(t, hash)
    // the client's handshake secret stays at 464 until its Finished
    mut e = tls_label(hl, master, "c ap traffic", hash, hl, t.mem + 640, hl)
    mut e = tls_label(hl, master, "s ap traffic", hash, hl, t.mem + 512, hl)
    mut e = tls_keys(t, t.mem + 512, t.mem + 416)
    mut t.wkeys = 2
    mut t.wseq = 0
    mut e = sha256_wipe(master, 48)
    mut e = sha256_wipe(t.mem + 560, 48)
    mut e = sha256_wipe(early, 48)
    mut e = sha256_wipe(derived, 48)
    buf_free(b)
    if t.norandom == 1 {
        // the random of the hello or of the signature was none: an
        // internal error
        mut r = 80
        return
    }
    mut t.state = 2
    mut r = 1
}

// The verify_data of Finished for the traffic secret s and the hash of the
// transcript (t.hl bytes), into out.
fn tls_finished(t: *Tls, s: i64, out: i64) (r: i64) {
    let hl: i64 = t.hl
    let key: i64 = __alloca(48)
    let hash: i64 = __alloca(48)
    let st: i64 = __alloca(2976)
    mut r = tls_label(hl, s, "finished", 0, 0, key, hl)
    mut r = tls_transcript(t, hash)
    mut r = tls_hmac_init(hl, st, key, hl)
    mut r = tls_hmac_add(hl, st, hash, hl)
    mut r = tls_hmac_end(hl, st, out)
    mut r = sha256_wipe(key, 48)
}

// One whole handshake message (type, length, body at p, n bytes in all):
// 1, or the alert.
fn tls_handshake(t: *Tls, p: i64, n: i64) (r: i64) {
    let kind: i64 = __byte_load(p, 0)
    mut r = 10
    if t.client == 1 {
        mut r = tls_client_hs(t, p, n)
        return
    }
    if t.state <= 1 {
        if kind == 1 {
            let h: *TlsHello = __alloca(160)
            for i in 0..19 {
                __mem_store(i64(h) + i * 8, 0)
            }
            mut r = tls_hello(h, p + 4, n - 4)
            if r == 1 { mut r = tls_answer(t, h, p, n) }
        }
        return
    }
    if t.state == 2 {
        if kind == 20 && n == 4 + t.hl {
            let want: i64 = __alloca(48)
            let e: i64 = tls_finished(t, t.mem + 464, want)
            let d: i64 = 0
            for i in 0..t.hl {
                mut d = d | (__byte_load(want, i) ^ __byte_load(p, 4 + i))
            }
            mut r = 51
            // whether Finished was right may be known
            if public(d == 0) {
                mut e = tls_msg(t, p, n)
                mut e = buf_copy(t.mem + 464, t.mem + 640, t.hl)
                mut e = tls_keys(t, t.mem + 464, t.mem + 368)
                mut t.rkeys = 2
                mut t.rseq = 0
                mut t.state = 3
                mut r = 1
            }
        }
        return
    }
    // KeyUpdate: new keys of the client, and of the server when asked
    // (QUIC has its own way to new keys: the message is not allowed there)
    if kind == 24 && n == 5 && t.quic == 0 {
        let req: i64 = __byte_load(p, 4)
        mut r = 47
        if req <= 1 {
            let e: i64 = tls_label(t.hl, t.mem + 464, "traffic upd", 0, 0, t.mem + 464, t.hl)
            mut e = tls_keys(t, t.mem + 464, t.mem + 368)
            mut t.rseq = 0
            if req == 1 {
                let ku: i64 = __alloca(8)
                __mem_store(ku, 0)
                __byte_store(ku, 0, 24)
                __byte_store(ku, 3, 1)
                mut e = tls_record(t, 22, ku, 5)
                mut e = tls_label(t.hl, t.mem + 512, "traffic upd", 0, 0, t.mem + 512, t.hl)
                mut e = tls_keys(t, t.mem + 512, t.mem + 416)
                mut t.wseq = 0
            }
            mut r = 1
        }
    }
}

// The plaintext of a record (type kind, n bytes at p): handshake messages
// are joined and handled, application data goes to b, alerts end the
// connection.  1, 0 at a close_notify, or the alert to send.
fn tls_content(t: *Tls, kind: i64, p: i64, n: i64, b: *Buf) (r: i64) {
    mut r = 1
    if kind == 22 {
        let hs: *Buf = &t.hs
        let e: i64 = buf_bytes(hs, p, n)
        mut r = 1
        while r == 1 && buf_len(hs) >= 4 {
            let q: i64 = buf_ptr(hs)
            let len: i64 = (__byte_load(q, 1) << 16) | (__byte_load(q, 2) << 8) | __byte_load(q, 3)
            if len > 65536 {
                mut r = 22
            } else if buf_len(hs) >= 4 + len {
                let keys: i64 = t.rkeys
                mut r = tls_handshake(t, q, 4 + len)
                mut e = buf_drop(hs, 4 + len)
                // no message may go on across new keys
                if r == 1 && keys != t.rkeys && buf_len(hs) > 0 { mut r = 10 }
            } else {
                mut r = 2
            }
        }
        if r == 2 { mut r = 1 }
    }
    if kind == 23 {
        mut r = 10
        if t.state == 3 {
            let e: i64 = buf_bytes(b, p, n)
            mut r = 1
        }
    }
    if kind == 21 {
        mut r = 50
        if n == 2 {
            mut t.alert = __byte_load(p, 1)
            mut r = 0
            if __byte_load(p, 1) == 0 {
                mut t.closed = 1
            } else {
                mut t.state = 5
                mut g_tls_err = "the other side ended the connection with an alert (tls_alert)"
            }
        }
    }
    if kind != 21 && kind != 22 && kind != 23 { mut r = 10 }
}

// The records in t.inb: 1, 0 at the end, or the alert to send.
fn tls_records(t: *Tls, b: *Buf) (r: i64) {
    let inb: *Buf = &t.inb
    mut r = 1
    let go: i64 = 1
    while go == 1 && r == 1 && buf_len(inb) >= 5 {
        let q: i64 = buf_ptr(inb)
        let kind: i64 = __byte_load(q, 0)
        let len: i64 = (__byte_load(q, 3) << 8) | __byte_load(q, 4)
        if len > 16384 + 256 {
            mut r = 22
        } else if buf_len(inb) < 5 + len {
            mut go = 0
        } else {
            if kind == 20 {
                // ChangeCipherSpec of compatibility: one byte 1, before the
                // client's Finished
                let early: bool = t.state < 1 || t.state > 2
                if t.client == 1 { mut early = t.state < 11 || t.state > 15 }
                if early || len != 1 || __byte_load(q, 5) != 1 { mut r = 10 }
            } else if t.rkeys == 0 {
                if kind == 23 || len > 16384 {
                    mut r = 10
                } else {
                    mut r = tls_content(t, kind, q + 5, len, b)
                }
            } else if kind != 23 || len < 17 {
                mut r = 10
                if kind == 21 { mut r = 0 }
            } else {
                // open it with the keys of the client
                let n: i64 = len - 16
                if tls_open(t, q, n) == 0 {
                    mut r = 20
                } else {
                    // the type is the last byte that is not 0
                    let end: i64 = n - 1
                    while end >= 0 && __byte_load(q + 5, end) == 0 {
                        mut end = end - 1
                    }
                    if end < 0 || end > 16384 {
                        mut r = 10
                    } else {
                        mut r = tls_content(t, __byte_load(q + 5, end), q + 5, end, b)
                    }
                }
            }
            if r == 1 || r == 0 { let e: i64 = buf_drop(inb, 5 + len) }
            if t.closed == 1 || t.state == 5 { mut go = 0 }
        }
    }
}

// Read from fd and handle what came: the bytes of application data added
// to b, 0 when the client has closed the connection, -1 when nothing more
// came yet (wait until fd can be read), -2 when the connection failed
// (g_tls_err, t.alert).
fn tls_recv(t: *Tls, fd: i64, b: *Buf) (r: i64) {
    let inb: *Buf = &t.inb
    let before: i64 = buf_len(b)
    let eof: i64 = 0
    let again: i64 = 0
    let e: i64 = 0
    while eof == 0 && again == 0 && t.state != 5 && t.closed == 0 {
        if buf_room(inb, 16384 + 512) == 0 {
            mut eof = 2
        } else {
            let k: i64 = net_recv(fd, buf_ptr(inb) + buf_len(inb), inb.cap - buf_len(inb))
            if k > 0 {
                mut inb.len = inb.len + k
                // the client's handshake says more when it fails
                if t.client == 1 { mut g_tls_err = "the server sent what TLS 1.3 does not allow here" }
                let res: i64 = tls_records(t, b)
                if res > 1 {
                    mut e = tls_fail(t, res)
                    if t.client == 0 { mut g_tls_err = "the client sent what TLS 1.3 does not allow here" }
                }
            } else if k == 0 {
                mut eof = 1
            } else if net_again(k) == 1 { mut again = 1 } else { mut eof = 2 }
        }
    }
    mut e = tls_push(t, fd)
    mut r = buf_len(b) - before
    if r == 0 {
        mut r = -1
        if t.closed == 1 || eof == 1 { mut r = 0 }
        if t.state == 5 || eof == 2 || e < 0 { mut r = -2 }
    }
}

// n bytes at p to the client, in records of at most 16384 bytes, and as
// much of them as the socket takes now: n, or -1 before the handshake is
// done or after the connection failed.
fn tls_send(t: *Tls, fd: i64, p: i64, n: i64) (r: i64) {
    mut r = -1
    if t.state == 3 {
        let at: i64 = 0
        while at < n {
            let k: i64 = n - at
            if k > 16384 { mut k = 16384 }
            let e: i64 = tls_record(t, 23, p + at, k)
            mut at = at + k
        }
        let e: i64 = tls_push(t, fd)
        mut r = n
        if e < 0 { mut r = -1 }
    }
}

// The close_notify alert, sent as far as the socket takes it.
fn tls_close(t: *Tls, fd: i64) (r: i64) {
    if t.state == 2 || t.state == 3 {
        let a: i64 = __alloca(8)
        __byte_store(a, 0, 1)
        __byte_store(a, 1, 0)
        let e: i64 = tls_record(t, 21, a, 2)
        mut t.state = 4
    }
    mut r = tls_push(t, fd)
}

// === The client ===

// The roots that a client trusts: the system's (x509_system_roots), the
// certificates of a PEM file, or a store the program made.  The number of
// roots, or -1 when there are none.
fn tls_config_system_roots(c: *TlsConfig) (r: i64) {
    if c.roots == 0 { mut c.roots = x509_store() }
    mut r = x509_system_roots(c.roots)
}

fn tls_config_roots_file(c: *TlsConfig, path: string) (r: i64) {
    if c.roots == 0 { mut c.roots = x509_store() }
    mut r = x509_store_file(c.roots, path)
}

fn tls_config_roots(c: *TlsConfig, s: *X509Store) (r: i64) {
    mut c.roots = s
    mut r = s.count
}

// The protocols that a client offers (ALPN), the first first: "h2,http/1.1".
// 1, or 0 for a name of more than 255 bytes.
fn tls_config_protocols(c: *TlsConfig, list: string) (r: i64) {
    let e: i64 = buf_clear(&c.protos)
    let n: i64 = str_len(list)
    let s: i64 = 0
    mut r = 1
    for i in 0..n + 1 {
        if i == n || str_at(list, i) == ',' {
            let k: i64 = i - s
            if k > 255 { mut r = 0 }
            if k > 0 && k <= 255 {
                mut e = buf_byte(&c.protos, k)
                mut e = buf_bytes(&c.protos, i64(list) + s, k)
            }
            mut s = i + 1
        }
    }
}

// The protocol agreed (ALPN): "h2", "http/1.1", ..., or "" when none was.
fn tls_protocol(t: *Tls) (r: string) {
    mut r = ""
    if t.client == 0 && t.alpn == 1 { mut r = "http/1.1" }
    if t.client == 1 && t.proto != 0 { mut r = t.proto }
}

// The time of the checks of certificates (seconds since 1970; 0 the
// clock), for tests.
fn tls_config_time(c: *TlsConfig, now: i64) (r: i64) {
    mut c.now = now
    mut r = 0
}

// The alert that ended the connection (40 handshake_failure, 42
// bad_certificate, 45 certificate_expired, 48 unknown_ca, 51
// decrypt_error, ...), sent or received; -1 when none did.
fn tls_alert(t: *Tls) (r: i64) {
    mut r = t.alert
}

// The client side of a connection to the server host (its DNS name, or
// the text of its IP address), on a socket that is connected now, freshly
// or after STARTTLS: the ClientHello is in its records to send (tls_push).
// Then tls_recv until tls_ready, as on the server's side.  0 when the
// configuration has no roots.
fn tls_client(cfg: *TlsConfig, host: string) (r: *Tls) {
    mut r = 0
    if cfg.roots == 0 || cfg.roots.count == 0 {
        mut g_tls_err = "a client needs roots to trust (tls_config_system_roots)"
        return
    }
    let t: *Tls = tls_new(cfg)
    mut t.client = 1
    let n: i64 = str_len(host)
    mut t.host = make([u8], n)
    for i in 0..n {
        mut t.host[i] = u8(str_at(host, i))
    }
    let e: i64 = buf_init(&t.certs, 8192)
    mut t.kx = __malloc(2560)
    mut t.sid = 32
    mut e = tls_random(t, t.mem + 608, 32)
    let b: *Buf = __alloca(64)
    mut e = buf_init(b, 4096)
    mut e = tls_client_hello(t, b, 0, 0, 0)
    if t.norandom == 1 {
        // no keys without random bytes
        buf_free(b)
        tls_free(t)
        return
    }
    mut e = tls_msg(t, buf_ptr(b), buf_len(b))
    mut e = tls_hs_out(t, buf_ptr(b), buf_len(b))
    buf_free(b)
    mut t.state = 10
    mut r = t
}

// 1 when host is the text of an IP address (no server_name for it).
fn tls_host_ip(host: [u8]) (r: i64) {
    let a: *NetIp = make(NetIp)
    mut r = 0
    if net_ip_parse(host, a) >= 0 { mut r = 1 }
    free(a)
}

// A key share of the client for the group g at the end of b; its secret
// keys go to t.kx: x25519 at 0 (32), P-256 at 32 (32), ML-KEM at 64
// (2400).  keep 1: the key of x25519 that is there already (the shares of
// X25519MLKEM768 and x25519 have one).
fn tls_client_share(t: *Tls, b: *Buf, g: i64, keep: i64) (r: i64) {
    mut r = 0
    let e: i64 = 0
    let kx: i64 = t.kx
    let nine: [u8] = make([u8], 32)
    for i in 0..32 {
        mut nine[i] = 0
    }
    mut nine[0] = 9
    let ek: i64 = __malloc(1184)
    let pk: i64 = __alloca(72)
    let xp: i64 = __alloca(32)
    if g == 0x11ec || g == 0x11eb || g == 0x0201 {
        let seed: i64 = __alloca(64)
        mut e = tls_random(t, seed, 64)
        mut e = mlkem_keys(view([u8], seed, 64), public(view([u8], ek, 1184)), view([u8], kx + 64, 2400))
        mut e = sha256_wipe(seed, 64)
    }
    if g == 0x11ec || g == 0x001d {
        if keep == 0 { mut e = tls_random(t, kx, 32) }
        mut e = x25519(public(view([u8], xp, 32)), view([u8], kx, 32), nine)
    }
    if g == 0x11eb || g == 0x0017 {
        mut e = p256_keys_at(kx + 32, public(pk))
    }
    mut e = tls_w16(b, g)
    if g == 0x11ec {
        mut e = tls_w16(b, 1216)
        mut e = buf_bytes(b, ek, 1184)
        mut e = buf_bytes(b, xp, 32)
    }
    if g == 0x11eb {
        mut e = tls_w16(b, 65 + 1184)
        mut e = buf_bytes(b, pk, 65)
        mut e = buf_bytes(b, ek, 1184)
    }
    if g == 0x0201 {
        mut e = tls_w16(b, 1184)
        mut e = buf_bytes(b, ek, 1184)
    }
    if g == 0x001d {
        mut e = tls_w16(b, 32)
        mut e = buf_bytes(b, xp, 32)
    }
    if g == 0x0017 {
        mut e = tls_w16(b, 65)
        mut e = buf_bytes(b, pk, 65)
    }
    mut e = __release(ek, 1184)
    free(nine)
}

// The ClientHello into b: with the shares of X25519MLKEM768 and x25519,
// or after a HelloRetryRequest (group g) only the share of g and the
// cookie (n bytes at cookie).
fn tls_client_hello(t: *Tls, b: *Buf, g: i64, cookie: i64, n: i64) (r: i64) {
    mut r = buf_clear(b)
    mut r = tls_w8(b, 1)
    mut r = tls_w24(b, 0)
    let at: i64 = buf_len(b)
    mut r = tls_w16(b, 0x0303)
    // the random: the same in the ClientHello after a HelloRetryRequest
    if g == 0 { mut r = tls_random(t, t.mem + 2176, 32) }
    mut r = buf_bytes(b, public(t.mem + 2176), 32)
    // a session id, for boxes in the middle that expect TLS 1.2 (none in
    // QUIC)
    mut r = tls_w8(b, t.sid)
    mut r = buf_bytes(b, public(t.mem + 608), t.sid)
    if t.quic == 1 {
        // QUIC here protects its packets with AES-128-GCM
        mut r = tls_w16(b, 2)
        mut r = tls_w16(b, 0x1301)
    } else {
        // ChaCha20-Poly1305, the fastest here, AES-128-GCM, AES-256-GCM
        mut r = tls_w16(b, 6)
        mut r = tls_w16(b, 0x1303)
        mut r = tls_w16(b, 0x1301)
        mut r = tls_w16(b, 0x1302)
    }
    mut r = tls_w8(b, 1)
    mut r = tls_w8(b, 0)
    mut r = tls_w16(b, 0)
    let ext: i64 = buf_len(b)
    if tls_host_ip(t.host) == 0 {
        // server_name
        let hn: i64 = t.host.len
        mut r = tls_w16(b, 0)
        mut r = tls_w16(b, hn + 5)
        mut r = tls_w16(b, hn + 3)
        mut r = tls_w8(b, 0)
        mut r = tls_w16(b, hn)
        mut r = buf_bytes(b, t.host.ptr, hn)
    }
    // supported_versions: TLS 1.3
    mut r = tls_w16(b, 43)
    mut r = tls_w16(b, 3)
    mut r = tls_w8(b, 2)
    mut r = tls_w16(b, 0x0304)
    // application_layer_protocol_negotiation
    let pn: i64 = buf_len(&t.cfg.protos)
    if pn > 0 {
        mut r = tls_w16(b, 16)
        mut r = tls_w16(b, pn + 2)
        mut r = tls_w16(b, pn)
        mut r = buf_bytes(b, buf_ptr(&t.cfg.protos), pn)
    }
    // supported_groups
    mut r = tls_w16(b, 10)
    mut r = tls_w16(b, 12)
    mut r = tls_w16(b, 10)
    mut r = tls_w16(b, 0x11ec)
    mut r = tls_w16(b, 0x001d)
    mut r = tls_w16(b, 0x0017)
    mut r = tls_w16(b, 0x11eb)
    mut r = tls_w16(b, 0x0201)
    // signature_algorithms: those of CertificateVerify; and for the
    // certificates also those of PKCS #1 v1.5
    for k in 0..2 {
        if k == 0 {
            mut r = tls_w16(b, 13)
            mut r = tls_w16(b, 16)
            mut r = tls_w16(b, 14)
        } else {
            mut r = tls_w16(b, 50)
            mut r = tls_w16(b, 22)
            mut r = tls_w16(b, 20)
        }
        mut r = tls_w16(b, 0x0403)
        mut r = tls_w16(b, 0x0503)
        mut r = tls_w16(b, 0x0804)
        mut r = tls_w16(b, 0x0805)
        mut r = tls_w16(b, 0x0806)
        mut r = tls_w16(b, 0x0807)
        mut r = tls_w16(b, 0x0905)
        if k == 1 {
            mut r = tls_w16(b, 0x0401)
            mut r = tls_w16(b, 0x0501)
            mut r = tls_w16(b, 0x0601)
        }
    }
    // key_share
    mut r = tls_w16(b, 51)
    mut r = tls_w16(b, 0)
    let ks: i64 = buf_len(b)
    mut r = tls_w16(b, 0)
    let list: i64 = buf_len(b)
    if g == 0 {
        mut r = tls_client_share(t, b, 0x11ec, 0)
        mut r = tls_client_share(t, b, 0x001d, 1)
    } else {
        mut r = tls_client_share(t, b, g, 0)
    }
    mut r = tls_fill(b, list, 2)
    mut r = tls_fill(b, ks, 2)
    if n > 0 {
        mut r = tls_w16(b, 44)
        mut r = tls_w16(b, n + 2)
        mut r = tls_w16(b, n)
        mut r = buf_bytes(b, cookie, n)
    }
    if t.quic == 1 {
        // quic_transport_parameters
        mut r = tls_w16(b, 57)
        mut r = tls_w16(b, buf_len(&t.qparams))
        mut r = buf_bytes(b, buf_ptr(&t.qparams), buf_len(&t.qparams))
    }
    mut r = tls_fill(b, ext, 2)
    mut r = tls_fill(b, at, 3)
}

// 1 when g is a group of the ClientHello.
fn tls_client_group(g: i64) (r: i64) {
    mut r = 0
    if g == 0x11ec || g == 0x001d || g == 0x0017 || g == 0x11eb || g == 0x0201 { mut r = 1 }
}

// The shared secret of the group g from the server's share (n bytes at
// ks) to ss: its length, or 0 when the share is not right.
fn tls_client_secret(t: *Tls, g: i64, ks: i64, n: i64, ss: i64) (r: i64) {
    mut r = 0
    let kx: i64 = t.kx
    let e: i64 = 0
    let ok: bool = true
    // ML-KEM never fails: a text that is not right gives a key nobody has
    let xs: i64 = __alloca(32)
    let ps: i64 = __alloca(32)
    let kk: i64 = __alloca(32)
    if g == 0x11ec && n == 1120 {
        mut e = mlkem_unwrap(view([u8], kx + 64, 2400), view([u8], ks, 1088), view([u8], kk, 32))
        if x25519(view([u8], xs, 32), view([u8], kx, 32), view([u8], ks + 1088, 32)) == 0 { mut ok = false }
        mut e = buf_copy(ss, kk, 32)
        mut e = buf_copy(ss + 32, xs, 32)
        mut r = 64
    }
    if g == 0x11eb && n == 65 + 1088 {
        if p256_ecdh_at(ps, kx + 32, ks) == 0 { mut ok = false }
        mut e = mlkem_unwrap(view([u8], kx + 64, 2400), view([u8], ks + 65, 1088), view([u8], kk, 32))
        mut e = buf_copy(ss, ps, 32)
        mut e = buf_copy(ss + 32, kk, 32)
        mut r = 64
    }
    if g == 0x0201 && n == 1088 {
        mut e = mlkem_unwrap(view([u8], kx + 64, 2400), view([u8], ks, 1088), view([u8], kk, 32))
        mut e = buf_copy(ss, kk, 32)
        mut r = 32
    }
    if g == 0x001d && n == 32 {
        if x25519(view([u8], xs, 32), view([u8], kx, 32), view([u8], ks, 32)) == 0 { mut ok = false }
        mut e = buf_copy(ss, xs, 32)
        mut r = 32
    }
    if g == 0x0017 && n == 65 {
        if p256_ecdh_at(ps, kx + 32, ks) == 0 { mut ok = false }
        mut e = buf_copy(ss, ps, 32)
        mut r = 32
    }
    // whether the share was right may be known: the connection ends
    if public(!ok) { mut r = 0 }
    mut e = sha256_wipe(xs, 32)
    mut e = sha256_wipe(ps, 32)
    mut e = sha256_wipe(kk, 32)
}

// The ServerHello or HelloRetryRequest (its body, n bytes at p, the whole
// message at msg, mn bytes): 1, or the alert.
fn tls_client_server_hello(t: *Tls, p: i64, n: i64, msg: i64, mn: i64) (r: i64) {
    mut r = 50
    let d: *TlsRd = __alloca(32)
    let e: i64 = tls_rd(d, p, n)
    let version: i64 = tls_u16(d)
    let random: i64 = tls_take(d, 32)
    let sl: i64 = tls_u8(d)
    let sid: i64 = tls_take(d, sl)
    let suite: i64 = tls_u16(d)
    let comp: i64 = tls_u8(d)
    let ne: i64 = tls_u16(d)
    let ext: *TlsRd = __alloca(32)
    mut e = tls_rd(ext, tls_take(d, ne), ne)
    if d.bad == 1 || d.at != d.n { return }
    mut r = 47
    mut g_tls_err = "the server's hello is not right"
    if version != 0x0303 || sl != t.sid || comp != 0 { return }
    // the session id of the client, kept among the secrets, is no secret
    for i in 0..t.sid {
        if __byte_load(sid, i) != __byte_load(public(t.mem + 608), i) { return }
    }
    if suite != 0x1303 && suite != 0x1301 && suite != 0x1302 { return }
    if t.quic == 1 && suite != 0x1301 { return }
    if t.suite != 0 && suite != t.suite { return }
    // HelloRetryRequest: the random of SHA-256 of "HelloRetryRequest"
    let hrr: bool = tls_is(view([u8], random, 32), 0, "\xcf\x21\xad\x74\xe5\x9a\x61\x11\xbe\x1d\x8c\x02\x1e\x65\xb8\x91\xc2\xa2\x11\x16\x7a\xbb\x8c\x5e\x07\x9e\x09\xe2\xc8\xa8\x33\x9c") == 1
    // the extensions
    let tls13: bool = false
    let g: i64 = 0
    let ks: i64 = 0
    let ksn: i64 = 0
    let cookie: i64 = 0
    let cn: i64 = 0
    // the reader of one extension (made once: __alloca in the loop would
    // take 32 bytes of the stack for every extension)
    let x: *TlsRd = __alloca(32)
    while ext.at < ext.n && ext.bad == 0 {
        let kind: i64 = tls_u16(ext)
        let len: i64 = tls_u16(ext)
        let body: i64 = tls_take(ext, len)
        mut e = tls_rd(x, body, len)
        if kind == 43 {
            if tls_u16(x) == 0x0304 && len == 2 { mut tls13 = true }
        }
        if kind == 51 {
            mut g = tls_u16(x)
            if !hrr {
                mut ksn = tls_u16(x)
                mut ks = tls_take(x, ksn)
            }
            if x.bad == 1 || x.at != len { mut g = -1 }
        }
        if kind == 44 && hrr {
            mut cn = tls_u16(x)
            mut cookie = tls_take(x, cn)
            if x.bad == 1 || x.at != len || cn == 0 { mut cookie = 0 }
        }
    }
    if ext.bad == 1 || !tls13 || g <= 0 || tls_client_group(g) == 0 { return }
    mut t.suite = suite
    if suite == 0x1302 { mut t.hl = 48 }
    if hrr {
        // once only, and for a group without a share yet
        if t.state != 10 || g == 0x11ec || g == 0x001d { return }
        mut t.group = g
        // the transcript: message_hash of the first ClientHello, then this
        let hh: i64 = __alloca(56)
        __byte_store(hh, 0, 254)
        __byte_store(hh, 1, 0)
        __byte_store(hh, 2, 0)
        __byte_store(hh, 3, t.hl)
        mut e = tls_transcript(t, hh + 4)
        mut e = sha256_init(t.mem)
        mut e = sha384_init(t.mem + 688)
        mut e = tls_msg(t, hh, 4 + t.hl)
        mut e = tls_msg(t, msg, mn)
        // ChangeCipherSpec of compatibility, then the second ClientHello
        mut e = tls_record(t, 20, i64("\x01"), 1)
        mut t.ccs = 1
        let b: *Buf = __alloca(64)
        mut e = buf_init(b, 2048)
        mut e = tls_client_hello(t, b, g, cookie, cn)
        if t.norandom == 1 {
            // no keys without random bytes: an internal error
            buf_free(b)
            mut r = 80
            mut g_tls_err = "the kernel gives no random bytes"
            return
        }
        mut e = tls_msg(t, buf_ptr(b), buf_len(b))
        mut e = tls_hs_out(t, buf_ptr(b), buf_len(b))
        buf_free(b)
        mut t.state = 11
        mut r = 1
        return
    }
    if t.state == 11 && g != t.group { return }
    if t.state == 10 && g != 0x11ec && g != 0x001d { return }
    mut t.group = g
    mut e = tls_msg(t, msg, mn)
    let ss: i64 = __alloca(64)
    let sn: i64 = tls_client_secret(t, g, ks, ksn, ss)
    if sn == 0 { return }
    mut e = sha256_wipe(t.kx, 2560)
    // the handshake secrets, as the server makes them
    let hl: i64 = t.hl
    let zero: i64 = __alloca(48)
    let early: i64 = __alloca(48)
    let derived: i64 = __alloca(48)
    let hash: i64 = __alloca(48)
    for i in 0..48 {
        __byte_store(zero, i, 0)
    }
    mut e = tls_extract(hl, zero, zero, hl, early)
    mut e = tls_empty_hash(t, hash)
    mut e = tls_label(hl, early, "derived", hash, hl, derived, hl)
    mut e = tls_extract(hl, derived, ss, sn, t.mem + 560)
    mut e = sha256_wipe(ss, 64)
    mut e = sha256_wipe(early, 48)
    mut e = sha256_wipe(derived, 48)
    mut e = tls_transcript(t, hash)
    mut e = tls_label(hl, t.mem + 560, "c hs traffic", hash, hl, t.mem + 464, hl)
    mut e = tls_label(hl, t.mem + 560, "s hs traffic", hash, hl, t.mem + 512, hl)
    // records that come with the server's keys; the client sends with its
    // own after the ChangeCipherSpec of compatibility
    mut e = tls_keys(t, t.mem + 512, t.mem + 368)
    mut t.rkeys = 1
    mut t.rseq = 0
    if t.ccs == 0 {
        mut e = tls_record(t, 20, i64("\x01"), 1)
        mut t.ccs = 1
    }
    mut e = tls_keys(t, t.mem + 464, t.mem + 416)
    mut t.wkeys = 1
    mut t.wseq = 0
    mut t.state = 12
    mut g_tls_err = "the server sent what TLS 1.3 does not allow here"
    mut r = 1
}

// The server's Certificate (its body at p, n bytes): the chain checked
// against the roots for the name of the server.  1, or the alert.
fn tls_client_certificate(t: *Tls, p: i64, n: i64) (r: i64) {
    mut r = 50
    let d: *TlsRd = __alloca(32)
    let e: i64 = tls_rd(d, p, n)
    let cl: i64 = tls_u8(d)
    let ctx: i64 = tls_take(d, cl)
    let ln: i64 = tls_u24(d)
    let lp: i64 = tls_take(d, ln)
    if d.bad == 1 || d.at != d.n || cl != 0 { return }
    // the certificates, copied: the message goes away
    mut e = buf_clear(&t.certs)
    mut e = buf_bytes(&t.certs, lp, ln)
    let l: *TlsRd = __alloca(32)
    mut e = tls_rd(l, buf_ptr(&t.certs), ln)
    let chain: [[u8]] = make([[u8]], 16)
    let k: i64 = 0
    while l.at < l.n && l.bad == 0 && k < 16 {
        let cn: i64 = tls_u24(l)
        let c: i64 = tls_take(l, cn)
        let en: i64 = tls_u16(l)
        let x: i64 = tls_take(l, en)
        if l.bad == 0 && cn > 0 {
            mut chain[k] = view([u8], c, cn)
            mut k = k + 1
        }
    }
    if l.bad == 1 || l.at != l.n || k == 0 {
        free(chain)
        return
    }
    let res: i64 = x509_check(t.cfg.roots, chain[0..k], t.host, t.cfg.now)
    if res != 0 {
        mut g_tls_err = g_x509_err
        mut r = 42
        if res == 2 { mut r = 48 }
        if res == 3 { mut r = 45 }
    } else {
        // the server's certificate, for its CertificateVerify
        if t.leaf == 0 { mut t.leaf = make(X509) }
        if x509_parse(chain[0], t.leaf) { mut r = 1 } else { mut r = 42 }
    }
    free(chain)
}

// The server's CertificateVerify (body at p, n bytes) with the hash of the
// transcript up to the Certificate: 1, or the alert.
fn tls_client_verify(t: *Tls, p: i64, n: i64) (r: i64) {
    mut r = 50
    let d: *TlsRd = __alloca(32)
    let e: i64 = tls_rd(d, p, n)
    let scheme: i64 = tls_u16(d)
    let sn: i64 = tls_u16(d)
    let sp: i64 = tls_take(d, sn)
    if d.bad == 1 || d.at != d.n { return }
    let content: [u8] = make([u8], 98 + t.hl)
    for i in 0..64 {
        mut content[i] = 32
    }
    mut e = buf_copy(content.ptr + 64, "TLS 1.3, server CertificateVerify", 33)
    mut content[97] = 0
    mut e = tls_transcript(t, content.ptr + 98)
    let sig: [u8] = view([u8], sp, sn)
    let c: *X509 = t.leaf
    let ok: bool = false
    let dg: [u8] = make([u8], 64)
    if scheme == 0x0403 || scheme == 0x0503 {
        let h: i64 = 256
        if scheme == 0x0503 { mut h = 384 }
        // the hash goes with the curve in TLS 1.3
        if (h == 256 && c.key_kind == x509_ec256()) || (h == 384 && c.key_kind == x509_ec384()) { mut ok = x509_ecdsa(c, h, content, sig) }
    }
    if scheme >= 0x0804 && scheme <= 0x0806 && c.key_kind == x509_rsa() {
        let h: i64 = 256
        if scheme == 0x0805 { mut h = 384 }
        if scheme == 0x0806 { mut h = 512 }
        let hl: i64 = rsa_hash_len(h)
        mut e = rsa_hash(h, content, dg[0..hl])
        mut ok = rsa_verify_pss(c.rsa_n, c.rsa_e, h, dg[0..hl], sig, hl)
    }
    if scheme == 0x0807 && c.key_kind == x509_ed25519() { mut ok = ed25519_verify(c.key, content, sig) == 1 }
    if scheme == 0x0905 && c.key_kind == x509_mldsa65() { mut ok = mldsa_verify(c.key, content, content[0..0], sig) == 1 }
    free(dg)
    free(content)
    mut t.sig = scheme
    mut r = 1
    if !ok {
        mut r = 51
        mut g_tls_err = "the server's signature (CertificateVerify) is not right, or of a scheme the client did not offer"
    }
}

// The server's Finished (whole message at p, n bytes): checked; then the
// client's Finished and the keys of the application.  1, or the alert.
fn tls_client_finished(t: *Tls, p: i64, n: i64) (r: i64) {
    mut r = 50
    let hl: i64 = t.hl
    if n != 4 + hl { return }
    let want: i64 = __alloca(48)
    let e: i64 = tls_finished(t, t.mem + 512, want)
    let d: i64 = 0
    for i in 0..hl {
        mut d = d | (__byte_load(want, i) ^ __byte_load(p, 4 + i))
    }
    mut r = 51
    // whether Finished was right may be known
    if public(d != 0) {
        mut g_tls_err = "the server's Finished is not right"
        return
    }
    mut e = tls_msg(t, p, n)
    // the secrets of the application, of the transcript up to here
    let derived: i64 = __alloca(48)
    let zero: i64 = __alloca(48)
    let hash: i64 = __alloca(48)
    let master: i64 = __alloca(48)
    for i in 0..48 {
        __byte_store(zero, i, 0)
    }
    mut e = tls_empty_hash(t, derived)
    mut e = tls_label(hl, t.mem + 560, "derived", derived, hl, derived, hl)
    mut e = tls_extract(hl, derived, zero, hl, master)
    mut e = tls_transcript(t, hash)
    mut e = tls_label(hl, master, "c ap traffic", hash, hl, t.mem + 640, hl)
    mut e = tls_label(hl, master, "s ap traffic", hash, hl, t.mem + 512, hl)
    mut e = sha256_wipe(master, 48)
    mut e = sha256_wipe(derived, 48)
    mut e = sha256_wipe(t.mem + 560, 48)
    // no certificate of the client when the server asked for one
    let b: *Buf = __alloca(64)
    mut e = buf_init(b, 256)
    if t.creq == 1 {
        mut e = tls_w8(b, 11)
        mut e = tls_w24(b, 4)
        mut e = tls_w8(b, 0)
        mut e = tls_w24(b, 0)
        mut e = tls_msg(t, buf_ptr(b), buf_len(b))
        mut e = tls_hs_out(t, buf_ptr(b), buf_len(b))
        mut e = buf_clear(b)
    }
    // the client's Finished
    mut e = tls_finished(t, t.mem + 464, want)
    mut e = tls_w8(b, 20)
    mut e = tls_w24(b, hl)
    mut e = buf_bytes(b, want, hl)
    mut e = tls_msg(t, buf_ptr(b), buf_len(b))
    mut e = tls_hs_out(t, buf_ptr(b), buf_len(b))
    buf_free(b)
    // the keys of the application, both ways
    mut e = buf_copy(t.mem + 464, t.mem + 640, hl)
    mut e = tls_keys(t, t.mem + 464, t.mem + 416)
    mut t.wkeys = 2
    mut t.wseq = 0
    mut e = tls_keys(t, t.mem + 512, t.mem + 368)
    mut t.rkeys = 2
    mut t.rseq = 0
    mut t.state = 3
    mut r = 1
}

// The extensions of EncryptedExtensions (n bytes at p): the protocol of
// ALPN, which must be one the client offered.  1, or the alert.
fn tls_client_ee(t: *Tls, p: i64, n: i64) (r: i64) {
    mut r = 1
    let d: *TlsRd = __alloca(32)
    let e: i64 = tls_rd(d, p, n)
    // the reader of one extension (made once, not in the loop)
    let x: *TlsRd = __alloca(32)
    while d.at < d.n && d.bad == 0 && r == 1 {
        let kind: i64 = tls_u16(d)
        let len: i64 = tls_u16(d)
        let body: i64 = tls_take(d, len)
        if kind == 16 && d.bad == 0 {
            // a list of one name
            mut e = tls_rd(x, body, len)
            let ln: i64 = tls_u16(x)
            let nn: i64 = tls_u8(x)
            let name: i64 = tls_take(x, nn)
            mut r = 47
            mut g_tls_err = "the server chose a protocol (ALPN) that the client did not offer"
            if x.bad == 0 && x.at == len && ln == nn + 1 && nn > 0 {
                // one of the offer?
                let q: [u8] = buf_view(&t.cfg.protos)
                let i: i64 = 0
                while i < q.len {
                    let k: i64 = q[i]
                    if k == nn && i + 1 + k <= q.len {
                        let same: bool = true
                        for j in 0..k {
                            if q[i + 1 + j] != __byte_load(name, j) { mut same = false }
                        }
                        if same {
                            mut t.proto = tls_str_of(name, nn)
                            mut t.alpn = 3
                            if tls_is(view([u8], name, nn), 0, "http/1.1") == 1 && nn == 8 { mut t.alpn = 1 }
                            if tls_is(view([u8], name, nn), 0, "h2") == 1 && nn == 2 { mut t.alpn = 2 }
                            mut r = 1
                        }
                    }
                    mut i = i + 1 + k
                }
            }
        }
        if kind == 57 && d.bad == 0 && t.quic == 1 {
            let e2: i64 = buf_clear(&t.qpeer)
            mut e2 = buf_bytes(&t.qpeer, body, len)
        }
    }
    if d.bad == 1 { mut r = 50 }
    if r == 1 && t.quic == 1 {
        // QUIC needs the server's transport parameters and a protocol
        if buf_len(&t.qpeer) == 0 {
            mut r = 109
            mut g_tls_err = "the server sent no transport parameters of QUIC"
        } else if t.alpn == 0 {
            mut r = 120
            mut g_tls_err = "the server chose no protocol (ALPN)"
        }
    }
}

// A new string of the n bytes at p.
fn tls_str_of(p: i64, n: i64) (r: string) {
    let s: i64 = __malloc(n + 1)
    for i in 0..n {
        __byte_store(s, i, __byte_load(p, i))
    }
    __byte_store(s, n, 0)
    mut r = s
}

// One whole handshake message of the server (p, n bytes, with its
// header): 1, or the alert.
fn tls_client_hs(t: *Tls, p: i64, n: i64) (r: i64) {
    let kind: i64 = __byte_load(p, 0)
    mut r = 10
    let e: i64 = 0
    if (t.state == 10 || t.state == 11) && kind == 2 {
        mut r = tls_client_server_hello(t, p + 4, n - 4, p, n)
        return
    }
    if t.state == 12 && kind == 8 {
        // EncryptedExtensions: the protocol chosen (ALPN) is the only one
        // the client looks at
        let d: *TlsRd = __alloca(32)
        mut e = tls_rd(d, p + 4, n - 4)
        let len: i64 = tls_u16(d)
        let x: i64 = tls_take(d, len)
        mut r = 50
        if d.bad == 0 && d.at == d.n {
            mut r = tls_client_ee(t, x, len)
            if r == 1 {
                mut e = tls_msg(t, p, n)
                mut t.state = 13
            }
        }
        return
    }
    if t.state == 13 && kind == 13 && t.creq == 0 {
        // CertificateRequest: the client sends an empty Certificate
        mut e = tls_msg(t, p, n)
        mut t.creq = 1
        mut r = 1
        return
    }
    if t.state == 13 && kind == 11 {
        mut r = tls_client_certificate(t, p + 4, n - 4)
        if r == 1 {
            mut e = tls_msg(t, p, n)
            mut t.state = 14
        }
        return
    }
    if t.state == 14 && kind == 15 {
        mut r = tls_client_verify(t, p + 4, n - 4)
        if r == 1 {
            mut e = tls_msg(t, p, n)
            mut t.state = 15
        }
        return
    }
    if t.state == 15 && kind == 20 {
        mut r = tls_client_finished(t, p, n)
        return
    }
    if t.state == 3 && kind == 4 {
        // NewSessionTicket: no resumption here
        mut r = 1
        return
    }
    if t.state == 3 && kind == 24 && n == 5 && t.quic == 0 {
        // KeyUpdate: new keys of the server, and of the client when asked
        let req: i64 = __byte_load(p, 4)
        mut r = 47
        if req <= 1 {
            mut e = tls_label(t.hl, t.mem + 512, "traffic upd", 0, 0, t.mem + 512, t.hl)
            mut e = tls_keys(t, t.mem + 512, t.mem + 368)
            mut t.rseq = 0
            if req == 1 {
                let ku: i64 = __alloca(8)
                __mem_store(ku, 0)
                __byte_store(ku, 0, 24)
                __byte_store(ku, 3, 1)
                mut e = tls_record(t, 22, ku, 5)
                mut e = tls_label(t.hl, t.mem + 464, "traffic upd", 0, 0, t.mem + 464, t.hl)
                mut e = tls_keys(t, t.mem + 464, t.mem + 416)
                mut t.wseq = 0
            }
            mut r = 1
        }
        return
    }
    mut g_tls_err = "the server sent a handshake message out of order"
}

// === For QUIC ===
//
// QUIC (RFC 9001; lib/quic.al) runs the handshake of TLS 1.3 without the
// records: it carries the handshake messages in its own CRYPTO frames,
// protects its packets itself with keys made of the traffic secrets, and
// adds its transport parameters to the hellos.  A Tls for QUIC reads no
// socket and writes none:
//
//   tls_quic_client(cfg, host, params)   the client side; the ClientHello
//   tls_quic_server(cfg, params)         is ready; the server side
//   tls_quic_in(t, level, p, n)          handshake bytes that came, in
//                                        order, in packets of the level (0
//                                        Initial, 1 Handshake, 2 1-RTT)
//   tls_quic_out(t, level)               the bytes to send at that level,
//   tls_quic_took(t, level)              which are taken
//   tls_quic_secret(t, level, send)      the traffic secret (32 bytes) of
//                                        level 1 or 2 to read (send 0) or to
//                                        send (1), 0 while it is not there
//   tls_quic_peer(t)                     the other side's parameters
//
// The cipher suite is TLS_AES_128_GCM_SHA256.  A protocol (ALPN) must be
// agreed: the client offers those of tls_config_protocols, and a server
// takes the first of the client's that its own tls_config_protocols has.
// tls_ready, tls_alert and tls_protocol are as for TCP.

fn tls_quic_init(t: *Tls, params: [u8]) (r: i64) {
    mut t.quic = 1
    mut t.qo0 = make(Buf)
    mut t.qo1 = make(Buf)
    mut t.qo2 = make(Buf)
    mut r = buf_init(t.qo0, 2048)
    mut r = buf_init(t.qo1, 4096)
    mut r = buf_init(t.qo2, 256)
    mut t.qsec = __malloc(192)
    mut r = buf_init(&t.qparams, params.len + 16)
    mut r = buf_add(&t.qparams, params)
    mut r = buf_init(&t.qpeer, 256)
}

fn tls_quic_server(cfg: *TlsConfig, params: [u8]) (r: *Tls) {
    let t: *Tls = tls_new(cfg)
    let e: i64 = tls_quic_init(t, params)
    mut r = t
}

// As tls_client, with the transport parameters in the ClientHello and no
// session id.
fn tls_quic_client(cfg: *TlsConfig, host: string, params: [u8]) (r: *Tls) {
    mut r = 0
    if cfg.roots == 0 || cfg.roots.count == 0 {
        mut g_tls_err = "a client needs roots to trust (tls_config_system_roots)"
        return
    }
    if buf_len(&cfg.protos) == 0 {
        mut g_tls_err = "QUIC needs a protocol (tls_config_protocols)"
        return
    }
    let t: *Tls = tls_new(cfg)
    mut t.client = 1
    let n: i64 = str_len(host)
    mut t.host = make([u8], n)
    for i in 0..n {
        mut t.host[i] = u8(str_at(host, i))
    }
    let e: i64 = buf_init(&t.certs, 8192)
    mut t.kx = __malloc(2560)
    mut e = tls_quic_init(t, params)
    let b: *Buf = __alloca(64)
    mut e = buf_init(b, 4096)
    mut e = tls_client_hello(t, b, 0, 0, 0)
    if t.norandom == 1 {
        // no keys without random bytes
        buf_free(b)
        tls_free(t)
        return
    }
    mut e = tls_msg(t, buf_ptr(b), buf_len(b))
    mut e = tls_hs_out(t, buf_ptr(b), buf_len(b))
    buf_free(b)
    mut t.state = 10
    mut r = t
}

// n bytes of handshake messages that came in packets of the level, in
// order.  0, or -1 when the handshake failed (tls_alert, g_tls_err).
fn tls_quic_in(t: *Tls, level: i64, p: i64, n: i64) (r: i64) {
    mut r = -1
    if t.state == 5 { return }
    let res: i64 = 10
    if level == t.rkeys {
        if t.client == 1 { mut g_tls_err = "the server sent what TLS 1.3 does not allow here" }
        mut res = tls_content(t, 22, p, n, &t.inb)
    }
    if res > 1 {
        let e: i64 = tls_fail(t, res)
        if t.client == 0 { mut g_tls_err = "the client sent what TLS 1.3 does not allow here" }
    } else {
        mut r = 0
    }
}

fn tls_quic_out(t: *Tls, level: i64) (r: [u8]) {
    mut r = buf_view(t.qo0)
    if level == 1 { mut r = buf_view(t.qo1) }
    if level == 2 { mut r = buf_view(t.qo2) }
}

fn tls_quic_took(t: *Tls, level: i64) (r: i64) {
    if level == 0 { mut r = buf_clear(t.qo0) }
    if level == 1 { mut r = buf_clear(t.qo1) }
    if level == 2 { mut r = buf_clear(t.qo2) }
    mut r = 0
}

fn tls_quic_secret(t: *Tls, level: i64, send: i64) (r: i64) {
    let k: i64 = (level - 1) * 2 + send
    mut r = 0
    if level >= 1 && level <= 2 && t.qhave & (1 << k) != 0 { mut r = t.qsec + k * 48 }
}

fn tls_quic_peer(t: *Tls) (r: [u8]) {
    mut r = buf_view(&t.qpeer)
}

// tls_recv that waits up to ms milliseconds for the socket (with poll,
// which holds the thread: for programs without coroutines), until bytes
// of the application came, the handshake is done, or the connection
// ended: as tls_recv; -1 when the time ran out.
fn tls_recv_wait(t: *Tls, fd: i64, b: *Buf, ms: i64) (r: i64) {
    let start: i64 = __time_ns() / 1000000
    let ready: i64 = tls_ready(t)
    mut r = -1
    let go: bool = true
    while go {
        // what is still to send goes first
        let e: i64 = tls_push(t, fd)
        let ev: i64 = 1
        if tls_left(t) > 0 { mut ev = 5 }
        let left: i64 = start + ms - __time_ns() / 1000000
        if left < 0 { mut left = 0 }
        let k: bool = net_wait(fd, ev, left)
        mut r = tls_recv(t, fd, b)
        if r != -1 || tls_ready(t) != ready || left == 0 { mut go = false }
    }
}

// === With lib/http.al ===

// The connection c goes through t from now on.
fn tls_http(c: *Http, t: *Tls) (r: i64) {
    mut c.via = i64(t)
    mut c.io_recv = tls_http_recv
    mut c.io_send = tls_http_send
    mut c.io_close = tls_http_close
    mut r = 0
}

fn tls_http_recv(cp: i64) (r: i64) {
    let c: *Http = cp
    let t: *Tls = c.via
    mut r = -3
    if buf_len(&c.got) < c.max + 65536 {
        mut r = tls_recv(t, c.fd, &c.got)
        if r == 0 { mut c.broken = 1 }
        if r == -2 { mut c.broken = 1 }
    }
}

fn tls_http_send(cp: i64) (r: i64) {
    let c: *Http = cp
    let t: *Tls = c.via
    let b: *Buf = &c.out
    mut r = -1
    if t.state == 3 && c.broken != 2 {
        let e: i64 = 0
        if t.taken < buf_len(b) {
            mut e = tls_send(t, c.fd, buf_ptr(b) + t.taken, buf_len(b) - t.taken)
            mut t.taken = buf_len(b)
        } else {
            mut e = tls_push(t, c.fd)
        }
        mut r = 0
        if tls_left(t) == 0 {
            mut e = buf_clear(b)
            mut c.sent = 0
            mut t.taken = 0
            mut r = 1
        }
        if e < 0 {
            mut c.broken = 2
            mut r = -1
        }
    } else {
        mut c.broken = 2
    }
}

fn tls_http_close(cp: i64) (r: i64) {
    let c: *Http = cp
    let t: *Tls = c.via
    mut r = tls_close(t, c.fd)
    tls_free(t)
    mut c.via = 0
}
