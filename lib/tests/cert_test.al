// lib/tests/cert_test.al: lib/cert.al by commands on the standard input,
// one per line, bytes in hex ("-" for none), for lib/tests/cert_check.py.
// Each prints one line.
//
//   key                         a new key: its number, its id, the Ed25519
//                               key and the ML-DSA key
//   save K                      the saved bytes of key K
//   load HEX                    a key from saved bytes: as key, or "no"
//   issue KIND SIGNER SUBJECT NETWORK NAME ROLES GROUPS FROM UNTIL LIFE
//         MAY_ROLES MAY_GROUPS  a certificate: its bytes, or "no WHY"
//                               (KIND root, issuer or node; SIGNER and
//                               SUBJECT numbers of keys; ROLES names with ",";
//                               "-" for no groups)
//   parse HEX                   "ok KIND NAME NETWORK ROLES GROUPS ID SERIAL
//                               BODY", or "no WHY"
//   check NODE ISSUER ROOT NETWORK NOW   "ok", or "no WHY"
//   issuerck ISSUER ROOT NETWORK NOW     "ok", or "no WHY"
//   doc KIND NETWORK SEQ ISSUED EXPIRES TEXT SIGNER   a document, or "no"
//   docck DOC CERT NETWORK NOW  "ok KIND SEQ TEXT", or "no WHY"
//   deny TEXT CERT NOW          1 when the deny list has the certificate

import "lib/cert.al"

let g_in: [u8]
let g_at: i64 = 0
let g_keys: [i64]
let g_nkeys: i64 = 0

fn word() (r: [u8]) {
    while g_at < g_in.len && g_in[g_at] == ' ' {
        mut g_at = g_at + 1
    }
    let start: i64 = g_at
    while g_at < g_in.len && g_in[g_at] != ' ' && g_in[g_at] != '\n' {
        mut g_at = g_at + 1
    }
    mut r = g_in[start..g_at]
}

fn bytes() (r: [u8]) {
    let w: [u8] = word()
    mut r = make([u8], w.len / 2)
    if w.len == 1 { mut r = make([u8], 0) }
    let e: bool = cert_unhex(w[0..r.len * 2], r)
}

fn text() (r: [u8]) {
    let w: [u8] = word()
    mut r = w
    if w.len == 1 && w[0] == '-' { mut r = w[0..0] }
}

fn num() (r: i64) {
    let w: [u8] = word()
    mut r = 0
    let neg: bool = w.len > 0 && w[0] == '-'
    for i in 0..w.len {
        if w[i] >= '0' && w[i] <= '9' { mut r = r * 10 + w[i] - '0' }
    }
    if neg { mut r = 0 - r }
}

fn hex_line(p: [u8]) (r: i64) {
    let b: *Buf = cert_buf(p.len * 2 + 2)
    mut r = cert_hex(b, p)
    mut r = out(b)
    cert_buf_free(b)
}

fn out(b: *Buf) (r: i64) {
    mut r = buf_byte(b, 0)
    __print_str_ln(buf_ptr(b))
    mut r = buf_clear(b)
}

fn key_at(i: i64) (r: *CertKey) {
    mut r = g_keys[i]
}

fn kind_of(w: [u8]) (r: i64) {
    mut r = 0
    if cert_is(w, "root") { mut r = CERT_ROOT }
    if cert_is(w, "issuer") { mut r = CERT_ISSUER }
    if cert_is(w, "node") { mut r = CERT_NODE }
    if cert_is(w, "bad") { mut r = 9 }
}

fn why(b: *Buf) (r: i64) {
    mut r = buf_str(b, "no ")
    mut r = buf_str(b, g_cert_why)
    mut r = out(b)
}

fn main() (r: i64) {
    let cap: i64 = 1 << 24
    mut g_in = make([u8], cap)
    mut g_keys = make([i64], 64)
    let n: i64 = 0
    let k: i64 = 1
    while k > 0 && n < cap {
        mut k = __os_read(0, g_in.ptr + n, cap - n)
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
    let b: *Buf = cert_buf(65536)
    let doc_text: *Buf = cert_buf(4096)
    let e: i64 = 0
    while g_at < g_in.len {
        let c: [u8] = word()
        if cert_is(c, "key") {
            let key: *CertKey = cert_key_new()
            mut g_keys[g_nkeys] = i64(key)
            mut e = buf_num(b, g_nkeys)
            mut e = buf_byte(b, ' ')
            mut e = cert_hex(b, cert_id_view(&key.id))
            mut e = buf_byte(b, ' ')
            mut e = cert_hex(b, key.ed_pk)
            mut e = buf_byte(b, ' ')
            mut e = cert_hex(b, key.ml_pk)
            mut e = out(b)
            mut g_nkeys = g_nkeys + 1
        } else if cert_is(c, "save") {
            let saved: [u8] = cert_key_save(key_at(num()))
            mut e = hex_line(public(saved))
            cert_key_saved_free(saved)
        } else if cert_is(c, "load") {
            let key: *CertKey = cert_key_load(bytes())
            if key == 0 {
                __print_str_ln("no")
            } else {
                mut g_keys[g_nkeys] = i64(key)
                mut e = buf_num(b, g_nkeys)
                mut e = buf_byte(b, ' ')
                mut e = cert_hex(b, cert_id_view(&key.id))
                mut e = buf_byte(b, ' ')
                mut e = cert_hex(b, key.ed_pk)
                mut e = buf_byte(b, ' ')
                mut e = cert_hex(b, key.ml_pk)
                mut e = out(b)
                mut g_nkeys = g_nkeys + 1
            }
        } else if cert_is(c, "issue") {
            let t: *CertTpl = make(CertTpl)
            mut t.kind = kind_of(word())
            let signer: *CertKey = key_at(num())
            let subject: *CertKey = key_at(num())
            mut t.network = text()
            mut t.name = text()
            mut t.roles = cert_roles_of(text())
            mut t.groups = text()
            mut t.not_before = num()
            mut t.not_after = num()
            mut t.life = num()
            mut t.may_roles = cert_roles_of(text())
            mut t.may_groups = text()
            if cert_issue(b, t, subject.ed_pk, subject.ml_pk, signer) == 1 {
                let v: [u8] = buf_view(b)
                let h: *Buf = cert_buf(v.len * 2 + 1)
                mut e = cert_hex(h, v)
                mut e = buf_clear(b)
                mut e = out(h)
                cert_buf_free(h)
            } else {
                mut e = why(b)
            }
        } else if cert_is(c, "parse") {
            let x: *Cert = make(Cert)
            if cert_parse(bytes(), x) {
                mut e = buf_str(b, "ok ")
                mut e = buf_num(b, x.kind)
                mut e = buf_byte(b, ' ')
                mut e = buf_add(b, x.name)
                mut e = buf_byte(b, ' ')
                mut e = buf_add(b, x.network)
                mut e = buf_byte(b, ' ')
                mut e = cert_roles_text(b, x.roles)
                mut e = buf_str(b, " [")
                mut e = buf_add(b, x.groups)
                mut e = buf_str(b, "] ")
                mut e = cert_hex(b, cert_id_view(&x.id))
                mut e = buf_byte(b, ' ')
                mut e = cert_hex(b, x.serial)
                mut e = buf_byte(b, ' ')
                mut e = buf_num(b, x.body)
                mut e = out(b)
            } else {
                mut e = why(b)
            }
        } else if cert_is(c, "check") || cert_is(c, "issuerck") {
            let node: *Cert = make(Cert)
            let issuer: *Cert = make(Cert)
            let root: *Cert = make(Cert)
            let ok: bool = true
            if cert_is(c, "check") {
                if !cert_parse(bytes(), node) { mut ok = false }
            }
            if ok && !cert_parse(bytes(), issuer) { mut ok = false }
            if ok && !cert_parse(bytes(), root) { mut ok = false }
            if ok {
                let network: [u8] = text()
                let now: i64 = num()
                if cert_is(c, "check") {
                    mut ok = cert_check(node, issuer, root, network, now)
                } else {
                    mut ok = cert_issuer_ok(issuer, root, network, now)
                }
            }
            if ok {
                __print_str_ln("ok")
            } else {
                mut e = why(b)
            }
        } else if cert_is(c, "doc") {
            let kind: i64 = num()
            let network: [u8] = text()
            let seq: i64 = num()
            let issued: i64 = num()
            let expires: i64 = num()
            let t: [u8] = bytes()
            let signer: *CertKey = key_at(num())
            if doc_sign(b, kind, network, seq, issued, expires, t, signer) == 1 {
                let v: [u8] = buf_view(b)
                let h: *Buf = cert_buf(v.len * 2 + 1)
                mut e = cert_hex(h, v)
                mut e = buf_clear(b)
                mut e = out(h)
                cert_buf_free(h)
            } else {
                __print_str_ln("no")
            }
        } else if cert_is(c, "docck") {
            let d: *Doc = make(Doc)
            let x: *Cert = make(Cert)
            let ok: bool = doc_parse(bytes(), d, doc_text)
            if ok && !cert_parse(bytes(), x) { mut ok = false }
            if ok {
                let network: [u8] = text()
                mut ok = doc_signed_by(d, x, network, num())
            }
            if ok {
                mut e = buf_str(b, "ok ")
                mut e = buf_num(b, d.kind)
                mut e = buf_byte(b, ' ')
                mut e = buf_num(b, d.seq)
                mut e = buf_byte(b, ' ')
                if d.text.len == 0 {
                    mut e = buf_byte(b, '-')
                } else {
                    mut e = cert_hex(b, d.text)
                }
                mut e = out(b)
            } else {
                mut e = why(b)
            }
        } else if cert_is(c, "deny") {
            let t: [u8] = bytes()
            let x: *Cert = make(Cert)
            if cert_parse(bytes(), x) {
                if deny_has(t, x, num()) {
                    __print_str_ln("1")
                } else {
                    __print_str_ln("0")
                }
            } else {
                mut e = why(b)
            }
        } else if c.len > 0 {
            __print_str_ln("no such command")
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
