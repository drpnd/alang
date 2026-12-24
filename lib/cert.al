// lib/cert.al: the certificates of an overlay network (dfvm-c1), the keys
// that sign them, and the documents that such a key signs (dfvm-d1): the
// policy, the map and the deny list of the control plane (dfvm/control).
//
//   let k: *CertKey = cert_key_new()            // or cert_key_load(bytes)
//   let t: CertTpl = CertTpl { kind: CERT_NODE, network: ..., name: ...,
//                              roles: ROLE_WORKER, groups: "gpu,lab", ... }
//   let out: Buf
//   buf_init(&out, 8192)
//   cert_issue(&out, &t, k.ed_pk, k.ml_pk, issuer)   // signed by issuer
//
//   let c: Cert
//   if cert_parse(buf_view(&out), &c) { ... }   // views into the bytes
//   cert_check(&c, &issuer_cert, &root_cert, network, now)
//   // true: the chain holds; else g_cert_why says why
//
// A certificate names a node of a network and what it is: its name, its
// roles (ROLE_HUB and the rest, bits), its groups, its two public keys and
// the times between which it holds.  Its issuer signs it twice, with
// Ed25519 (RFC 8032) and with ML-DSA-65 (FIPS 204), and both signatures
// must hold, so that it stays sound when one of the two is broken.  A root
// signs itself; an issuer (kind CERT_ISSUER) has limits: the longest life
// of what it signs, and the roles and groups that it may give.
//
// On the wire, "dfvm-c1\n" and fields, each a tag of one byte, a length of
// two (the higher first) and the bytes, the tags in this order and each
// once:
//
//    1 serial      16 random bytes          8 not_after   8 bytes, seconds
//    2 network     a name                   9 roles       8 bytes, bits
//    3 kind        1 byte                  10 groups      names, with ","
//    4 name        a name                  11 issuer      32 bytes: the id
//    5 ed25519     32 bytes                12 life        issuers: 8 bytes
//    6 ml-dsa-65   1952 bytes              13 may_roles   issuers: 8 bytes
//    7 not_before  8 bytes, seconds        14 may_groups  issuers: names or *
//  241 the Ed25519 signature (64 bytes)
//  242 the ML-DSA-65 signature (3309 bytes)
//
// The signatures cover every byte before the tag 241.  A name has 1 to 63
// of a-z, 0-9 and "-", not first; the id of a key is the SHA-256 of its two
// public keys.  A field that is not known, out of its order, twice or of
// another length is refused, and so is a certificate of more than 8192
// bytes: the bytes come from whoever connects.
//
// A document (dfvm-d1) has the same shape: "dfvm-d1\n", 1 kind (1 byte),
// 2 network, 3 seq, 4 issued, 5 expires (8 bytes each), 6 signer (32: the
// id of the key), 7 text (up to 1 MiB), 241 and 242.
//
// Import it as import "lib/cert.al" (it imports lib/buf.al,
// lib/sha256.al, lib/ed25519.al and lib/mldsa.al).

import "lib/buf.al"
import "lib/sha256.al"
import "lib/ed25519.al"
import "lib/mldsa.al"

// The kinds of certificates.
const CERT_ROOT = 1
const CERT_ISSUER = 2
const CERT_NODE = 3

// Roles, bits of Cert.roles.
const ROLE_HUB = 1          // starts programs and graphs on other nodes
const ROLE_WORKER = 2       // runs them
const ROLE_RELAY = 4        // passes connections on
const ROLE_ADMIN = 8        // manages the network
const ROLE_CA = 16          // signs certificates
const ROLE_CONTROL = 32     // signs the policy, the map and the deny list
const ROLES_ALL = 63

// The kinds of documents.
const DOC_POLICY = 1
const DOC_MAP = 2
const DOC_DENY = 3

// The tags of the fields.
const CT_SERIAL = 1
const CT_NETWORK = 2
const CT_KIND = 3
const CT_NAME = 4
const CT_ED = 5
const CT_ML = 6
const CT_FROM = 7
const CT_UNTIL = 8
const CT_ROLES = 9
const CT_GROUPS = 10
const CT_ISSUER = 11
const CT_LIFE = 12
const CT_MAY_ROLES = 13
const CT_MAY_GROUPS = 14
const CT_SIG_ED = 241
const CT_SIG_ML = 242

const DT_KIND = 1
const DT_NETWORK = 2
const DT_SEQ = 3
const DT_ISSUED = 4
const DT_EXPIRES = 5
const DT_SIGNER = 6
const DT_TEXT = 7

const CERT_MAX = 8192           // the longest certificate
const DOC_MAX_TEXT = 1048576    // the longest text of a document
const CERT_ED_LEN = 32
const CERT_ML_LEN = 1952
const CERT_ML_SK_LEN = 4032
const CERT_SIG_ED_LEN = 64
const CERT_SIG_ML_LEN = 3309

// Why the last check failed.
let g_cert_why: string = ""

// 32 bytes: a key id, a digest.
struct CertId { a: i64, b: i64, c: i64, d: i64 }

// A key that signs: the Ed25519 secret, and the seed of ML-DSA-65 with
// the keys it makes.  Each part has memory of its own (cert_key_free).
struct CertKey {
    ed_secret: [u8],    // 32 bytes, a secret
    ed_pk: [u8],        // 32
    ml_seed: [u8],      // 32
    ml_pk: [u8],        // 1952
    ml_sk: [u8],        // 4032, the expanded secret key
    id: CertId          // SHA-256 of ed_pk and ml_pk
}

// What a new certificate says.
struct CertTpl {
    kind: i64,          // CERT_ROOT, CERT_ISSUER or CERT_NODE
    network: [u8],
    name: [u8],
    roles: i64,
    groups: [u8],       // names with "," between, or empty
    not_before: i64,    // seconds since 1970
    not_after: i64,
    life: i64,          // not CERT_NODE: the longest life it may sign
    may_roles: i64,     // the roles it may give
    may_groups: [u8]    // the groups it may give, "*" for any
}

// A certificate: views into its bytes, which the caller keeps.
struct Cert {
    raw: [u8],          // the whole certificate
    body: i64,          // how many of its bytes the signatures cover
    serial: [u8],
    network: [u8],
    kind: i64,
    name: [u8],
    ed: [u8],
    ml: [u8],
    not_before: i64,
    not_after: i64,
    roles: i64,
    groups: [u8],
    issuer: [u8],
    life: i64,
    may_roles: i64,
    may_groups: [u8],
    sig_ed: [u8],
    sig_ml: [u8],
    id: CertId          // SHA-256 of ed and ml
}

// A signed document: views into its bytes.
struct Doc {
    raw: [u8],
    body: i64,
    kind: i64,
    network: [u8],
    seq: i64,
    issued: i64,
    expires: i64,
    signer: [u8],
    text: [u8],
    sig_ed: [u8],
    sig_ml: [u8]
}

// === Small things ===

fn cert_lit(s: string) (r: [u8]) {
    mut r = view([u8], s, __str_len(s))
}

fn cert_same(a: [u8], b: [u8]) (r: bool) {
    mut r = a.len == b.len
    if r {
        for i in 0..a.len {
            if a[i] != b[i] { mut r = false }
        }
    }
}

fn cert_is(a: [u8], s: string) (r: bool) {
    mut r = cert_same(a, cert_lit(s))
}

// The 8 bytes at p, the higher first.
fn cert_u64(p: [u8]) (r: i64) {
    mut r = 0
    for i in 0..8 {
        mut r = (r << 8) | p[i]
    }
}

fn cert_put_u64(b: *Buf, v: i64) (r: i64) {
    mut r = 1
    for i in 0..8 {
        if buf_byte(b, (v >> (56 - 8 * i)) & 255) == 0 { mut r = 0 }
    }
}

// A field: its tag, its length and its bytes.
fn cert_field(b: *Buf, tag: i64, v: [u8]) (r: i64) {
    mut r = buf_byte(b, tag)
    if buf_byte(b, v.len >> 8) == 0 { mut r = 0 }
    if buf_byte(b, v.len & 255) == 0 { mut r = 0 }
    if buf_add(b, v) == 0 { mut r = 0 }
}

fn cert_field_u64(b: *Buf, tag: i64, v: i64) (r: i64) {
    mut r = buf_byte(b, tag)
    if buf_byte(b, 0) == 0 { mut r = 0 }
    if buf_byte(b, 8) == 0 { mut r = 0 }
    if cert_put_u64(b, v) == 0 { mut r = 0 }
}

// 1 to 63 of a-z, 0-9 and "-", not first.
fn cert_name_ok(n: [u8]) (r: bool) {
    mut r = n.len >= 1 && n.len <= 63
    if r {
        for i in 0..n.len {
            let c: i64 = n[i]
            let ok: bool = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || (c == '-' && i > 0)
            if !ok { mut r = false }
        }
    }
}

// Names with "," between them, or nothing; "*" too when star.
fn cert_names_ok(n: [u8], star: bool) (r: bool) {
    mut r = true
    if star && cert_is(n, "*") {
        return
    }
    let from: i64 = 0
    for i in 0..n.len + 1 {
        if i == n.len || n[i] == ',' {
            if n.len > 0 && !cert_name_ok(n[from..i]) { mut r = false }
            mut from = i + 1
        }
    }
}

// 1 when the name w is one of the names of list (names with ","), or list
// is "*".
fn cert_names_have(list: [u8], w: [u8]) (r: bool) {
    mut r = cert_is(list, "*")
    let from: i64 = 0
    for i in 0..list.len + 1 {
        if i == list.len || list[i] == ',' {
            if cert_same(list[from..i], w) { mut r = true }
            mut from = i + 1
        }
    }
}

// 1 when every name of a is in b (or b is "*").
fn cert_names_within(a: [u8], b: [u8]) (r: bool) {
    mut r = true
    let from: i64 = 0
    for i in 0..a.len + 1 {
        if i == a.len || a[i] == ',' {
            if i > from && !cert_names_have(b, a[from..i]) { mut r = false }
            mut from = i + 1
        }
    }
}

// A new buffer of its own (cert_buf_free).
fn cert_buf(cap: i64) (r: *Buf) {
    mut r = make(Buf)
    let e: i64 = buf_init(r, cap)
}

fn cert_buf_free(b: *Buf) {
    buf_free(b)
    free(b)
}

fn cert_why(s: string) (r: bool) {
    mut g_cert_why = s
    mut r = false
}

// The id of the keys ed and ml into id.
fn cert_key_id(ed: [u8], ml: [u8], id: *CertId) (r: i64) {
    let b: *Buf = cert_buf(ed.len + ml.len)
    mut r = buf_add(b, ed)
    mut r = buf_add(b, ml)
    mut r = sha256(buf_view(b), view([u8], id, 32))
    cert_buf_free(b)
}

// The bytes of an id.
fn cert_id_view(id: *CertId) (r: [u8]) {
    mut r = view([u8], id, 32)
}

// Lower hex digits of v into b.
fn cert_hex(b: *Buf, v: [u8]) (r: i64) {
    mut r = 1
    for i in 0..v.len {
        let hi: i64 = v[i] >> 4
        let lo: i64 = v[i] & 15
        if buf_byte(b, hi + 48 + (hi / 10) * 39) == 0 { mut r = 0 }
        if buf_byte(b, lo + 48 + (lo / 10) * 39) == 0 { mut r = 0 }
    }
}

// Hex digits into the bytes out (out.len * 2 digits): true when they are
// hex digits.
fn cert_unhex(h: [u8], out: [u8]) (r: bool) {
    mut r = h.len == out.len * 2
    if r {
        for i in 0..out.len {
            let v: i64 = 0
            for j in 0..2 {
                let c: i64 = h[2 * i + j]
                let d: i64 = 0 - 1
                if c >= '0' && c <= '9' {
                    mut d = c - '0'
                } else if c >= 'a' && c <= 'f' {
                    mut d = c - 'a' + 10
                } else if c >= 'A' && c <= 'F' {
                    mut d = c - 'A' + 10
                }
                if d < 0 { mut r = false }
                mut v = v * 16 + (d & 15)
            }
            mut out[i] = v
        }
    }
}

// === Keys ===

fn cert_key_alloc() (r: *CertKey) {
    mut r = make(CertKey)
    mut r.ed_secret = view([u8], __malloc(32), 32)
    mut r.ed_pk = view([u8], __malloc(32), 32)
    mut r.ml_seed = view([u8], __malloc(32), 32)
    mut r.ml_pk = view([u8], __malloc(CERT_ML_LEN), CERT_ML_LEN)
    mut r.ml_sk = view([u8], __malloc(CERT_ML_SK_LEN), CERT_ML_SK_LEN)
}

// The public keys and the id of k, from its secret and its seed.
fn cert_key_derive(k: *CertKey) (r: bool) {
    mut r = ed25519_public(k.ed_pk, k.ed_secret) == 0
    if mldsa_keys(k.ml_seed, k.ml_pk, k.ml_sk) != 0 { mut r = false }
    let e: i64 = cert_key_id(k.ed_pk, k.ml_pk, &k.id)
}

// A new key from the random bytes of the system, 0 without them.
fn cert_key_new() (r: *CertKey) {
    mut r = cert_key_alloc()
    let ok: bool = __random(r.ed_secret.ptr, 32) == 0
    if __random(r.ml_seed.ptr, 32) != 0 { mut ok = false }
    if ok {
        mut ok = cert_key_derive(r)
    }
    if !ok {
        cert_key_free(r)
        mut r = 0
    }
}

// A key from what cert_key_save wrote: "dfvm-k1\n", the Ed25519 secret
// and the seed of ML-DSA (72 bytes); 0 when it is not one.
fn cert_key_load(p: [u8]) (r: *CertKey) {
    mut r = 0
    if p.len == 72 && cert_same(p[0..8], cert_lit("dfvm-k1\n")) {
        mut r = cert_key_alloc()
        let e: i64 = buf_copy(r.ed_secret.ptr, p.ptr + 8, 32)
        mut e = buf_copy(r.ml_seed.ptr, p.ptr + 40, 32)
        if !cert_key_derive(r) {
            cert_key_free(r)
            mut r = 0
        }
    }
}

// The 72 bytes of the key k for a file that only its user may read, in
// memory of their own (cert_key_saved_free).  Not in a Buf: what holds a
// secret is followed by its type (SYNTAX.md, "Secrets and time").
fn cert_key_save(k: *CertKey) (r: [u8]) {
    mut r = view([u8], __malloc(72), 72)
    let e: i64 = buf_copy(r.ptr, "dfvm-k1\n", 8)
    mut e = buf_copy(r.ptr + 8, k.ed_secret.ptr, 32)
    mut e = buf_copy(r.ptr + 40, k.ml_seed.ptr, 32)
}

fn cert_key_saved_free(p: [u8]) {
    cert_wipe(p)
    __release(p.ptr, 72)
}

fn cert_wipe(p: [u8]) (r: i64) {
    for i in 0..p.len {
        mut p[i] = 0
    }
    mut r = 0
}

fn cert_key_free(k: *CertKey) {
    if k != 0 {
        cert_wipe(k.ed_secret)
        cert_wipe(k.ml_seed)
        cert_wipe(k.ml_sk)
        __release(k.ed_secret.ptr, 32)
        __release(k.ed_pk.ptr, 32)
        __release(k.ml_seed.ptr, 32)
        __release(k.ml_pk.ptr, CERT_ML_LEN)
        __release(k.ml_sk.ptr, CERT_ML_SK_LEN)
        free(k)
    }
}

// The two signatures of k over the bytes body, with the label (the
// Ed25519 signature is of label || body; label is the context of
// ML-DSA), as the fields 241 and 242.
fn cert_sign_fields(b: *Buf, body: [u8], label: string, k: *CertKey) (r: i64) {
    let sig: [u8] = view([u8], __malloc(CERT_SIG_ML_LEN), CERT_SIG_ML_LEN)
    let rnd: [u8] = view([u8], __malloc(32), 32)
    mut r = 1
    if ed25519_sign2(sig, k.ed_secret, cert_lit(label), body) != 0 { mut r = 0 }
    if cert_field(b, CT_SIG_ED, sig[0..CERT_SIG_ED_LEN]) == 0 { mut r = 0 }
    if __random(rnd.ptr, 32) != 0 { mut r = 0 }
    if mldsa_sign(sig, k.ml_sk, body, cert_lit(label), rnd) != 0 { mut r = 0 }
    if cert_field(b, CT_SIG_ML, sig) == 0 { mut r = 0 }
    __release(sig.ptr, CERT_SIG_ML_LEN)
    __release(rnd.ptr, 32)
}

// 1 when both signatures hold for the keys ed and ml.
fn cert_sigs_hold(body: [u8], label: string, sig_ed: [u8], sig_ml: [u8], ed: [u8], ml: [u8]) (r: bool) {
    mut r = ed25519_verify2(ed, cert_lit(label), body, sig_ed) == 1
    if r {
        mut r = mldsa_verify(ml, body, cert_lit(label), sig_ml) == 1
    }
}

// === Certificates ===

// A new certificate for the keys ed and ml as t says, signed by the key
// k (for a root, k is its own key), at the end of out: 1, or 0 when t is
// not right (g_cert_why) or there are no random bytes.
fn cert_issue(out: *Buf, t: *CertTpl, ed: [u8], ml: [u8], k: *CertKey) (r: i64) {
    mut r = 0
    let ok: bool = t.kind >= CERT_ROOT && t.kind <= CERT_NODE
    if !ok { mut ok = cert_why("no such kind of certificate") }
    if ok && !cert_name_ok(t.network) { mut ok = cert_why("the network is no name") }
    if ok && !cert_name_ok(t.name) { mut ok = cert_why("the name is no name") }
    if ok && (!cert_names_ok(t.groups, false) || t.groups.len > 1024) { mut ok = cert_why("the groups are no names") }
    if ok && t.kind != CERT_NODE && (!cert_names_ok(t.may_groups, true) || t.may_groups.len > 1024) { mut ok = cert_why("the groups it may give are no names") }
    if ok && (ed.len != CERT_ED_LEN || ml.len != CERT_ML_LEN) { mut ok = cert_why("the keys are not right") }
    if ok && (t.roles < 0 || t.roles > ROLES_ALL || t.may_roles < 0 || t.may_roles > ROLES_ALL) { mut ok = cert_why("no such role") }
    if ok && t.not_after <= t.not_before { mut ok = cert_why("it ends before it begins") }
    let serial: [u8] = view([u8], __alloca(16), 16)
    if ok && __random(serial.ptr, 16) != 0 { mut ok = cert_why("no random bytes") }
    if ok {
        let start: i64 = out.len
        mut r = buf_str(out, "dfvm-c1\n")
        let kind: [u8] = view([u8], __alloca(8), 1)
        mut kind[0] = t.kind
        mut r = r & cert_field(out, CT_SERIAL, serial)
        mut r = r & cert_field(out, CT_NETWORK, t.network)
        mut r = r & cert_field(out, CT_KIND, kind)
        mut r = r & cert_field(out, CT_NAME, t.name)
        mut r = r & cert_field(out, CT_ED, ed)
        mut r = r & cert_field(out, CT_ML, ml)
        mut r = r & cert_field_u64(out, CT_FROM, t.not_before)
        mut r = r & cert_field_u64(out, CT_UNTIL, t.not_after)
        mut r = r & cert_field_u64(out, CT_ROLES, t.roles)
        mut r = r & cert_field(out, CT_GROUPS, t.groups)
        mut r = r & cert_field(out, CT_ISSUER, cert_id_view(&k.id))
        if t.kind != CERT_NODE {
            mut r = r & cert_field_u64(out, CT_LIFE, t.life)
            mut r = r & cert_field_u64(out, CT_MAY_ROLES, t.may_roles)
            mut r = r & cert_field(out, CT_MAY_GROUPS, t.may_groups)
        }
        if r == 1 {
            let body: [u8] = view([u8], out.ptr + start, out.len - start)
            // the body may move when the buffer grows: sign a copy
            let copy: *Buf = cert_buf(body.len)
            mut r = buf_add(copy, body)
            if r == 1 {
                mut r = cert_sign_fields(out, buf_view(copy), "dfvm-c1/cert", k)
            }
            cert_buf_free(copy)
        }
        if r == 0 {
            mut out.len = start
            mut ok = cert_why("no memory or no random bytes")
        }
    }
}

// The fields of p from at: calls of a reader through the tags, in their
// order.  Each field of tag t: where its bytes start, its length; -1 when
// the bytes are not right.
fn cert_next(p: [u8], at: i64, last: i64) (tag: i64, len: i64, start: i64) {
    mut tag = 0 - 1
    mut len = 0
    mut start = 0
    if at + 3 <= p.len {
        let t: i64 = p[at]
        let n: i64 = p[at + 1] * 256 + p[at + 2]
        if t > last && at + 3 + n <= p.len {
            mut tag = t
            mut len = n
            mut start = at + 3
        }
    }
    return
}

// The certificate in the bytes p into c (views into p): true, or false
// when it is not one (g_cert_why).  The signatures are not checked here.
fn cert_parse(p: [u8], c: *Cert) (r: bool) {
    mut *c = Cert { kind: 0 }
    mut r = p.len >= 8 && p.len <= CERT_MAX
    if !r {
        mut r = cert_why("a certificate of another size")
        return
    }
    if !cert_same(p[0..8], cert_lit("dfvm-c1\n")) {
        mut r = cert_why("no certificate of dfvm-c1")
        return
    }
    mut c.raw = p
    let at: i64 = 8
    let last: i64 = 0
    let seen: i64 = 0
    let bad: bool = false
    while at < p.len && !bad {
        let (tag, len, start) = cert_next(p, at, last)
        if tag < 0 {
            mut bad = true
        } else {
            let v: [u8] = p[start..start + len]
            if tag == CT_SERIAL && len == 16 {
                mut c.serial = v
            } else if tag == CT_NETWORK && cert_name_ok(v) {
                mut c.network = v
            } else if tag == CT_KIND && len == 1 {
                mut c.kind = v[0]
            } else if tag == CT_NAME && cert_name_ok(v) {
                mut c.name = v
            } else if tag == CT_ED && len == CERT_ED_LEN {
                mut c.ed = v
            } else if tag == CT_ML && len == CERT_ML_LEN {
                mut c.ml = v
            } else if tag == CT_FROM && len == 8 {
                mut c.not_before = cert_u64(v)
            } else if tag == CT_UNTIL && len == 8 {
                mut c.not_after = cert_u64(v)
            } else if tag == CT_ROLES && len == 8 {
                mut c.roles = cert_u64(v)
            } else if tag == CT_GROUPS && len <= 1024 && cert_names_ok(v, false) {
                mut c.groups = v
            } else if tag == CT_ISSUER && len == 32 {
                mut c.issuer = v
            } else if tag == CT_LIFE && len == 8 {
                mut c.life = cert_u64(v)
            } else if tag == CT_MAY_ROLES && len == 8 {
                mut c.may_roles = cert_u64(v)
            } else if tag == CT_MAY_GROUPS && len <= 1024 && cert_names_ok(v, true) {
                mut c.may_groups = v
            } else if tag == CT_SIG_ED && len == CERT_SIG_ED_LEN {
                mut c.body = at
                mut c.sig_ed = v
            } else if tag == CT_SIG_ML && len == CERT_SIG_ML_LEN {
                mut c.sig_ml = v
            } else {
                mut bad = true
            }
            if tag < 64 {
                mut seen = seen | (1 << tag)
            } else {
                mut seen = seen | (1 << (tag - 192))
            }
            mut last = tag
            mut at = start + len
        }
    }
    // the fields 1 to 11 and both signatures, 12 to 14 for an issuer or a
    // root, and not for a node
    let need: i64 = 4094 | (1 << 49) | (1 << 50)
    let issuer_fields: i64 = 28672
    if c.kind != CERT_NODE {
        mut need = need | issuer_fields
    }
    if bad || at != p.len {
        mut r = cert_why("a certificate with a field that is not right")
    } else if (seen & need) != need || (c.kind == CERT_NODE && (seen & issuer_fields) != 0) {
        mut r = cert_why("a certificate without a field it needs")
    } else if c.kind < CERT_ROOT || c.kind > CERT_NODE {
        mut r = cert_why("no such kind of certificate")
    } else if c.roles < 0 || c.roles > ROLES_ALL || c.may_roles < 0 || c.may_roles > ROLES_ALL {
        mut r = cert_why("no such role")
    } else {
        let e: i64 = cert_key_id(c.ed, c.ml, &c.id)
    }
}

// true when the signatures of c are those of the key of the certificate
// k (for a root: of itself).
fn cert_signed_by(c: *Cert, k: *Cert) (r: bool) {
    mut r = cert_same(c.issuer, cert_id_view(&k.id))
    if !r {
        mut r = cert_why("another key signed it")
    } else {
        mut r = cert_sigs_hold(c.raw[0..c.body], "dfvm-c1/cert", c.sig_ed, c.sig_ml, k.ed, k.ml)
        if !r { mut r = cert_why("its signature does not hold") }
    }
}

// true when c holds at the time now (seconds since 1970).
fn cert_in_time(c: *Cert, now: i64) (r: bool) {
    mut r = now >= c.not_before && now < c.not_after
    if !r {
        if now < c.not_before {
            mut r = cert_why("a certificate that is not valid yet")
        } else {
            mut r = cert_why("a certificate that has expired")
        }
    }
}

// true when the issuer i (or root) may have signed c: c's roles and groups
// within what i may give, its life no longer, and over by the end of i.
fn cert_within(c: *Cert, i: *Cert) (r: bool) {
    mut r = true
    if (c.roles & i.may_roles) != c.roles {
        mut r = cert_why("a role that its issuer may not give")
    } else if !cert_names_within(c.groups, i.may_groups) {
        mut r = cert_why("a group that its issuer may not give")
    } else if c.not_after - c.not_before > i.life {
        mut r = cert_why("a life longer than its issuer may give")
    } else if c.not_after > i.not_after || c.not_before < i.not_before {
        mut r = cert_why("a certificate that outlives its issuer")
    } else if !cert_same(c.network, i.network) {
        mut r = cert_why("a certificate of another network")
    }
}

// true when root is a root of the network that signed itself and holds
// at the time now.  Whether it is trusted is for the caller to say (its
// id against a fingerprint).
fn cert_root_ok(root: *Cert, network: [u8], now: i64) (r: bool) {
    mut r = root.kind == CERT_ROOT
    if !r {
        mut r = cert_why("the root is no root")
    } else if !cert_same(root.network, network) {
        mut r = cert_why("a root of another network")
    } else if cert_in_time(root, now) {
        mut r = cert_signed_by(root, root)
    } else {
        mut r = false
    }
}

// true when the issuer is one that root signed, of the network, now.
fn cert_issuer_ok(issuer: *Cert, root: *Cert, network: [u8], now: i64) (r: bool) {
    mut r = issuer.kind == CERT_ISSUER
    if !r {
        mut r = cert_why("the issuer is no issuer")
    } else if (issuer.roles & ROLE_CA) == 0 {
        mut r = cert_why("the issuer has no role ca")
    } else if cert_root_ok(root, network, now) && cert_in_time(issuer, now) && cert_within(issuer, root) {
        mut r = cert_signed_by(issuer, root)
    } else {
        mut r = false
    }
}

// true when c is a certificate of a node of the network that the issuer
// signed, which the root signed, all holding at the time now; else
// g_cert_why says why.  The root must be one that the caller trusts.
fn cert_check(c: *Cert, issuer: *Cert, root: *Cert, network: [u8], now: i64) (r: bool) {
    mut r = c.kind == CERT_NODE
    if !r {
        mut r = cert_why("no certificate of a node")
    } else if cert_issuer_ok(issuer, root, network, now) && cert_in_time(c, now) && cert_within(c, issuer) {
        mut r = cert_signed_by(c, issuer)
    } else {
        mut r = false
    }
}

// true when the certificate c has the group g.
fn cert_has_group(c: *Cert, g: [u8]) (r: bool) {
    mut r = !cert_is(c.groups, "*") && cert_names_have(c.groups, g)
}

// The name of the role bit, or "".
fn cert_role_name(bit: i64) (r: string) {
    mut r = ""
    if bit == ROLE_HUB {
        mut r = "hub"
    } else if bit == ROLE_WORKER {
        mut r = "worker"
    } else if bit == ROLE_RELAY {
        mut r = "relay"
    } else if bit == ROLE_ADMIN {
        mut r = "admin"
    } else if bit == ROLE_CA {
        mut r = "ca"
    } else if bit == ROLE_CONTROL {
        mut r = "control"
    }
}

// The bit of a role's name, 0 when there is none of that name.
fn cert_role_bit(w: [u8]) (r: i64) {
    mut r = 0
    let bit: i64 = 1
    while bit <= ROLES_ALL {
        if cert_is(w, cert_role_name(bit)) { mut r = bit }
        mut bit = bit << 1
    }
}

// The roles of names with "," between them, -1 when one is not known.
fn cert_roles_of(list: [u8]) (r: i64) {
    mut r = 0
    let from: i64 = 0
    for i in 0..list.len + 1 {
        if i == list.len || list[i] == ',' {
            if i > from {
                let bit: i64 = cert_role_bit(list[from..i])
                if bit == 0 || r < 0 {
                    mut r = 0 - 1
                } else {
                    mut r = r | bit
                }
            }
            mut from = i + 1
        }
    }
}

// The names of the roles, with "," between.
fn cert_roles_text(b: *Buf, roles: i64) (r: i64) {
    mut r = 1
    let first: bool = true
    let bit: i64 = 1
    while bit <= ROLES_ALL {
        if (roles & bit) != 0 {
            if !first { mut r = buf_byte(b, ',') }
            mut r = buf_str(b, cert_role_name(bit))
            mut first = false
        }
        mut bit = bit << 1
    }
}

// === Documents ===

// A document of the kind with the text, signed by k, at the end of out:
// 1, or 0 when there is no memory or no random bytes.
fn doc_sign(out: *Buf, kind: i64, network: [u8], seq: i64, issued: i64, expires: i64, text: [u8], k: *CertKey) (r: i64) {
    mut r = 0
    if text.len <= DOC_MAX_TEXT && cert_name_ok(network) {
        let start: i64 = out.len
        let kb: [u8] = view([u8], __alloca(8), 1)
        mut kb[0] = kind
        mut r = buf_str(out, "dfvm-d1\n")
        mut r = r & cert_field(out, DT_KIND, kb)
        mut r = r & cert_field(out, DT_NETWORK, network)
        mut r = r & cert_field_u64(out, DT_SEQ, seq)
        mut r = r & cert_field_u64(out, DT_ISSUED, issued)
        mut r = r & cert_field_u64(out, DT_EXPIRES, expires)
        mut r = r & cert_field(out, DT_SIGNER, cert_id_view(&k.id))
        // a text longer than 65535 bytes is in fields of 65535 one after
        // the other, all with the tag 7
        let at: i64 = 0
        while r == 1 && at < text.len {
            let n: i64 = text.len - at
            if n > 65535 { mut n = 65535 }
            mut r = cert_field(out, DT_TEXT, text[at..at + n])
            mut at = at + n
        }
        if text.len == 0 {
            mut r = r & cert_field(out, DT_TEXT, text)
        }
        if r == 1 {
            let copy: *Buf = cert_buf(out.len - start)
            mut r = buf_add(copy, view([u8], out.ptr + start, out.len - start))
            if r == 1 {
                mut r = cert_sign_fields(out, buf_view(copy), "dfvm-d1/doc", k)
            }
            cert_buf_free(copy)
        }
        if r == 0 { mut out.len = start }
    }
}

// The document in the bytes p into d: true, or false when it is not one.
// Its text is in the buffer text (cleared first), since it may come in
// several fields.  The signatures are not checked here.
fn doc_parse(p: [u8], d: *Doc, text: *Buf) (r: bool) {
    mut *d = Doc { kind: 0 }
    let e: i64 = buf_clear(text)
    mut r = p.len >= 8 && p.len <= DOC_MAX_TEXT + 16384 && cert_same(p[0..8], cert_lit("dfvm-d1\n"))
    if !r {
        mut r = cert_why("no document of dfvm-d1")
        return
    }
    mut d.raw = p
    let at: i64 = 8
    let last: i64 = 0
    let seen: i64 = 0
    let bad: bool = false
    while at < p.len && !bad {
        // the fields of the text have the same tag
        let prev: i64 = last
        if last == DT_TEXT { mut prev = DT_TEXT - 1 }
        let (tag, len, start) = cert_next(p, at, prev)
        if tag < 0 {
            mut bad = true
        } else {
            let v: [u8] = p[start..start + len]
            if tag == DT_KIND && len == 1 {
                mut d.kind = v[0]
            } else if tag == DT_NETWORK && cert_name_ok(v) {
                mut d.network = v
            } else if tag == DT_SEQ && len == 8 {
                mut d.seq = cert_u64(v)
            } else if tag == DT_ISSUED && len == 8 {
                mut d.issued = cert_u64(v)
            } else if tag == DT_EXPIRES && len == 8 {
                mut d.expires = cert_u64(v)
            } else if tag == DT_SIGNER && len == 32 {
                mut d.signer = v
            } else if tag == DT_TEXT && text.len + len <= DOC_MAX_TEXT {
                mut e = buf_add(text, v)
            } else if tag == CT_SIG_ED && len == CERT_SIG_ED_LEN {
                mut d.body = at
                mut d.sig_ed = v
            } else if tag == CT_SIG_ML && len == CERT_SIG_ML_LEN {
                mut d.sig_ml = v
            } else {
                mut bad = true
            }
            if tag < 64 {
                mut seen = seen | (1 << tag)
            } else {
                mut seen = seen | (1 << (tag - 192))
            }
            mut last = tag
            mut at = start + len
        }
    }
    let need: i64 = 254 | (1 << 49) | (1 << 50)
    if bad || at != p.len {
        mut r = cert_why("a document with a field that is not right")
    } else if (seen & need) != need {
        mut r = cert_why("a document without a field it needs")
    } else {
        mut d.text = buf_view(text)
    }
}

// true when the document d was signed by the key of the certificate k,
// is of the network and holds at the time now.
fn doc_signed_by(d: *Doc, k: *Cert, network: [u8], now: i64) (r: bool) {
    mut r = cert_same(d.signer, cert_id_view(&k.id))
    if !r {
        mut r = cert_why("another key signed the document")
    } else if !cert_same(d.network, network) {
        mut r = cert_why("a document of another network")
    } else if now >= d.expires {
        mut r = cert_why("a document that has expired")
    } else {
        mut r = cert_sigs_hold(d.raw[0..d.body], "dfvm-d1/doc", d.sig_ed, d.sig_ml, k.ed, k.ml)
        if !r { mut r = cert_why("the signature of the document does not hold") }
    }
}

// === The deny list ===
//
// Its text has a line for each key or certificate that is denied:
//
//   key ID UNTIL          ID: 64 hex digits; UNTIL: seconds since 1970,
//   serial SERIAL UNTIL   SERIAL: 32 hex digits
//
// An entry ends at UNTIL, when the certificate it denies would have
// expired anyway.

// true when the deny list text has the key id or the serial of c at the
// time now.
fn deny_has(text: [u8], c: *Cert, now: i64) (r: bool) {
    mut r = false
    let from: i64 = 0
    let id: *Buf = cert_buf(64)
    let e: i64 = cert_hex(id, cert_id_view(&c.id))
    let serial: *Buf = cert_buf(32)
    mut e = cert_hex(serial, c.serial)
    for i in 0..text.len + 1 {
        if i == text.len || text[i] == '\n' {
            let line: [u8] = text[from..i]
            // the word, the hex and the time
            let a: i64 = 0
            while a < line.len && line[a] != ' ' { mut a = a + 1 }
            let b: i64 = a + 1
            while b < line.len && line[b] != ' ' { mut b = b + 1 }
            if b < line.len {
                let word: [u8] = line[0..a]
                let hex: [u8] = line[a + 1..b]
                let until: i64 = 0
                for j in b + 1..line.len {
                    let c2: i64 = line[j]
                    if c2 >= '0' && c2 <= '9' { mut until = until * 10 + c2 - '0' }
                }
                if now < until {
                    if cert_is(word, "key") && cert_same(hex, buf_view(id)) { mut r = true }
                    if cert_is(word, "serial") && cert_same(hex, buf_view(serial)) { mut r = true }
                }
            }
            mut from = i + 1
        }
    }
    cert_buf_free(id)
    cert_buf_free(serial)
    mut e = 0
}
