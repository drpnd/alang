// lib/overlay.al: a node of an overlay network (dfvm-n2): how it shows
// who it is on an encrypted connection, how it checks the other side, and
// what the policy, the map and the deny list of the control plane say.
//
//   let me: *OvSelf = ov_self_new(network, key)
//   ov_self_set(me, node_crt, issuer_crt, root_crt, root_id, now)
//
//   // a connection: s = secure_new2(connects, me.psk); once secure_ready(s)
//   ov_hello(me, s, connects, out)       // what this side sends first
//   let n: i64 = ov_hello_len(got)       // > 0: the other side's is whole
//   let p: *OvPeer = make(OvPeer)
//   if ov_hello_check(me, s, connects, got[0..n], now, p) { ... }
//   // p.node: its certificate; else g_ov_why says why
//
//   ov_permits(me, "run", p.node)        // what the policy lets it do
//
// The handshake of lib/secure.al with the greeting "dfvm-n2\n" and the
// name of the network as its secret makes the keys; the name keeps out
// connections of other networks and of other kinds, but proves nothing.
// Then each side sends, encrypted, a hello:
//
//   "dfvm-h1\n", the length of the rest (4 bytes, the higher first), and
//   fields as in lib/cert.al: 1 its certificate, 2 its issuer's, 3 its
//   side (1 the side that connected, 2 the other), 4 the number of its deny
//   list (8 bytes), and 241 and 242, the signatures of its key over the
//   digest of the handshake (secure_hash) and the bytes of the hello
//   before them.
//
// The digest is the same on both sides of this connection and on no
// other one, so a hello cannot be taken to another connection, and the
// side in it keeps one from being sent back.  This is how TLS 1.3 signs
// its transcript.  The certificates travel encrypted: a listener does not
// learn who talks to whom.
//
// The policy (lines of a document DOC_POLICY of the control plane):
//
//   ACTION from COND... [on COND...]
//
// lets a node that meets every COND after from do ACTION on a node that
// meets every COND after on (any node without on).  COND is any,
// role:NAME, group:NAME or name:NAME; # begins a comment.  A daemon may
// have a local policy too, which only narrows: when it has lines for an
// action, one of them must hold as well.  Without lines for an action in
// the policy of the network, the defaults hold (OV_DEFAULT_POLICY).
//
// The map (DOC_MAP) has a line for each node that this node may deal with:
//
//   node NAME KEY_ID SERIAL NOT_AFTER ROLES GROUPS ADDRESSES
//
// (ROLES and GROUPS names with ",", "-" for none; ADDRESSES HOST:PORT with
// ",", "-" for none).  It is what the control plane, which is the issuer,
// says now of each node's certificate, so a connection whose certificate
// has expired goes on when the map has a newer one for the same key
// (ov_still).
//
// Import it as import "lib/overlay.al" (it imports lib/cert.al and
// lib/secure.al).

import "lib/cert.al"
import "lib/secure.al"

const OV_HELLO_MAX = 32768
const OV_SIDE_CONNECTS = 1
const OV_SIDE_ANSWERS = 2

const OV_DEFAULT_POLICY = "run from role:hub\nstandby from role:hub\nstatus from role:hub\nstatus from role:admin\n"

// Why the last check failed.
let g_ov_why: string = ""

// This node.
struct OvSelf {
    network: [u8],      // its name, in memory of its own
    psk: [u8],          // "dfvm-n2/" and the name: the secret of secure_new2
    key: *CertKey,
    node_raw: *Buf,     // its certificate, its issuer's and the root's
    issuer_raw: *Buf,
    root_raw: *Buf,
    node: *Cert,        // the same, read
    issuer: *Cert,
    root: *Cert,
    deny: *Buf,         // the text of the deny list, and its number
    deny_seq: i64,
    deny_until: i64,    // when it expires
    policy: *Buf,       // the text of the policy of the network
    policy_seq: i64,
    local: *Buf,        // the text of the local policy, or empty
    map: *Buf,          // the text of the map
    map_seq: i64,
    text: *Buf          // for documents as they are read
}

// The other side of a connection, once its hello has held.
struct OvPeer {
    raw: *Buf,          // its hello; the certificates are views into it
    node: *Cert,
    issuer: *Cert,
    deny_seq: i64,      // the number of its deny list
    until: i64          // until when it holds: its certificate's end, or a
                        // later one of the map (ov_still)
}

fn ov_why(s: string) (r: bool) {
    mut g_ov_why = s
    mut r = false
}

fn ov_copy(v: [u8]) (r: [u8]) {
    mut r = view([u8], __malloc(v.len + 1), v.len)
    let e: i64 = buf_copy(r.ptr, v.ptr, v.len)
}

// A node of the network with the key k; its certificates come with
// ov_self_set.
fn ov_self_new(network: [u8], k: *CertKey) (r: *OvSelf) {
    mut r = make(OvSelf)
    mut r.network = ov_copy(network)
    let b: *Buf = cert_buf(64)
    let e: i64 = buf_str(b, "dfvm-n2/")
    mut e = buf_add(b, network)
    mut r.psk = ov_copy(buf_view(b))
    cert_buf_free(b)
    mut r.key = k
    mut r.node_raw = cert_buf(CERT_MAX)
    mut r.issuer_raw = cert_buf(CERT_MAX)
    mut r.root_raw = cert_buf(CERT_MAX)
    mut r.node = make(Cert)
    mut r.issuer = make(Cert)
    mut r.root = make(Cert)
    mut r.deny = cert_buf(256)
    mut r.policy = cert_buf(256)
    mut r.local = cert_buf(64)
    mut r.map = cert_buf(1024)
    mut r.text = cert_buf(1024)
}

// The certificates of this node (bytes): true when the root has the id
// root_id (the fingerprint this node trusts), signed the issuer, which
// signed the node's, which is of this node's key, all holding at the time
// now; else g_ov_why.  They replace the ones before only then.
fn ov_self_set(me: *OvSelf, node: [u8], issuer: [u8], root: [u8], root_id: [u8], now: i64) (r: bool) {
    let nb: *Buf = cert_buf(node.len)
    let ib: *Buf = cert_buf(issuer.len)
    let rb: *Buf = cert_buf(root.len)
    let e: i64 = buf_add(nb, node)
    mut e = buf_add(ib, issuer)
    mut e = buf_add(rb, root)
    let n: *Cert = make(Cert)
    let i: *Cert = make(Cert)
    let o: *Cert = make(Cert)
    mut r = cert_parse(buf_view(nb), n) && cert_parse(buf_view(ib), i) && cert_parse(buf_view(rb), o)
    if !r {
        mut r = ov_why(g_cert_why)
    } else if !cert_same(cert_id_view(&o.id), root_id) {
        mut r = ov_why("the root is not the one this node trusts")
    } else if !cert_check(n, i, o, me.network, now) {
        mut r = ov_why(g_cert_why)
    } else if !cert_same(cert_id_view(&n.id), cert_id_view(&me.key.id)) {
        mut r = ov_why("the certificate is of another key")
    }
    if r {
        cert_buf_free(me.node_raw)
        cert_buf_free(me.issuer_raw)
        cert_buf_free(me.root_raw)
        free(me.node)
        free(me.issuer)
        free(me.root)
        mut me.node_raw = nb
        mut me.issuer_raw = ib
        mut me.root_raw = rb
        mut me.node = n
        mut me.issuer = i
        mut me.root = o
    } else {
        cert_buf_free(nb)
        cert_buf_free(ib)
        cert_buf_free(rb)
        free(n)
        free(i)
        free(o)
    }
}

// === Hellos ===

fn ov_put_u32(b: *Buf, at: i64, v: i64) (r: i64) {
    for i in 0..4 {
        __byte_store(b.ptr, at + i, (v >> (24 - 8 * i)) & 255)
    }
    mut r = 0
}

// The hash of the handshake of s followed by the bytes body, the message
// that a hello signs.
fn ov_signed(s: *Secure, body: [u8]) (r: *Buf) {
    mut r = cert_buf(32 + body.len)
    let e: i64 = buf_add(r, secure_hash(s))
    mut e = buf_add(r, body)
}

// The hello of this side of the connection s (connects: 1 when this side
// connected) at the end of out: 1, or 0 when there is no memory or no
// random bytes.
fn ov_hello(me: *OvSelf, s: *Secure, connects: i64, out: *Buf) (r: i64) {
    let start: i64 = out.len
    mut r = buf_str(out, "dfvm-h1\n")
    mut r = r & buf_str(out, "....")
    let side: [u8] = view([u8], __alloca(8), 1)
    mut side[0] = OV_SIDE_ANSWERS
    if connects == 1 { mut side[0] = OV_SIDE_CONNECTS }
    mut r = r & cert_field(out, 1, buf_view(me.node_raw))
    mut r = r & cert_field(out, 2, buf_view(me.issuer_raw))
    mut r = r & cert_field(out, 3, side)
    mut r = r & cert_field_u64(out, 4, me.deny_seq)
    if r == 1 {
        // the length, with the two signatures to come, is signed as well
        let e: i64 = ov_put_u32(out, start + 8, out.len - start - 12 + 3 + CERT_SIG_ED_LEN + 3 + CERT_SIG_ML_LEN)
        let m: *Buf = ov_signed(s, view([u8], out.ptr + start, out.len - start))
        mut r = cert_sign_fields(out, buf_view(m), "dfvm-n2/hello", me.key)
        cert_buf_free(m)
    }
    if r == 0 {
        mut out.len = start
    }
}

// How long the hello at the start of b is: 0 when it is not whole yet, -1
// when it is no hello.
fn ov_hello_len(b: [u8]) (r: i64) {
    mut r = 0
    let k: i64 = b.len
    if k > 8 { mut k = 8 }
    if !cert_same(b[0..k], cert_lit("dfvm-h1\n")[0..k]) {
        mut r = 0 - 1
    } else if b.len >= 12 {
        let n: i64 = (b[8] << 24) | (b[9] << 16) | (b[10] << 8) | b[11]
        if n > OV_HELLO_MAX {
            mut r = 0 - 1
        } else if b.len >= 12 + n {
            mut r = 12 + n
        }
    }
}

// The hello h of the other side of the connection s, of which this side
// connected when connects is 1: true when it shows a node of the network
// that is not denied and holds the key of its certificate, with the
// certificates in p; else g_ov_why.
fn ov_hello_check(me: *OvSelf, s: *Secure, connects: i64, h: [u8], now: i64, p: *OvPeer) (r: bool) {
    mut *p = OvPeer { deny_seq: 0 }
    mut p.raw = cert_buf(h.len)
    let e: i64 = buf_add(p.raw, h)
    mut p.node = make(Cert)
    mut p.issuer = make(Cert)
    let raw: [u8] = buf_view(p.raw)
    let at: i64 = 12
    let last: i64 = 0
    let body: i64 = 0
    let side: i64 = 0
    let node: [u8] = raw[0..0]
    let issuer: [u8] = raw[0..0]
    let sig_ed: [u8] = raw[0..0]
    let sig_ml: [u8] = raw[0..0]
    let bad: bool = ov_hello_len(raw) != raw.len
    while at < raw.len && !bad {
        let (tag, len, start) = cert_next(raw, at, last)
        if tag < 0 {
            mut bad = true
        } else {
            let v: [u8] = raw[start..start + len]
            if tag == 1 {
                mut node = v
            } else if tag == 2 {
                mut issuer = v
            } else if tag == 3 && len == 1 {
                mut side = v[0]
            } else if tag == 4 && len == 8 {
                mut p.deny_seq = cert_u64(v)
            } else if tag == CT_SIG_ED && len == CERT_SIG_ED_LEN {
                mut body = at
                mut sig_ed = v
            } else if tag == CT_SIG_ML && len == CERT_SIG_ML_LEN {
                mut sig_ml = v
            } else {
                mut bad = true
            }
            mut last = tag
            mut at = start + len
        }
    }
    let want: i64 = OV_SIDE_CONNECTS
    if connects == 1 { mut want = OV_SIDE_ANSWERS }
    if bad || at != raw.len || sig_ml.len == 0 || body == 0 {
        mut r = ov_why("a hello that is not right")
    } else if side != want {
        mut r = ov_why("a hello of the wrong side")
    } else if !cert_parse(node, p.node) || !cert_parse(issuer, p.issuer) {
        mut r = ov_why(g_cert_why)
    } else if !cert_check(p.node, p.issuer, me.root, me.network, now) {
        mut r = ov_why(g_cert_why)
    } else if ov_denied(me, p.node, now) || ov_denied(me, p.issuer, now) {
        mut r = ov_why("a node on the deny list")
    } else {
        let m: *Buf = ov_signed(s, raw[0..body])
        mut r = cert_sigs_hold(buf_view(m), "dfvm-n2/hello", sig_ed, sig_ml, p.node.ed, p.node.ml)
        cert_buf_free(m)
        if !r { mut r = ov_why("the hello is not signed by the key of its certificate") }
    }
    mut p.until = p.node.not_after
}

fn ov_peer_free(p: *OvPeer) {
    if p != 0 {
        if p.raw != 0 { cert_buf_free(p.raw) }
        if p.node != 0 { free(p.node) }
        if p.issuer != 0 { free(p.issuer) }
        free(p)
    }
}

// true when the deny list of this node has the certificate c.
fn ov_denied(me: *OvSelf, c: *Cert, now: i64) (r: bool) {
    mut r = deny_has(buf_view(me.deny), c, now)
}

// === Documents of the control plane ===

// A document (bytes) of the control plane, whose certificate is this
// node's issuer: true when it holds and is newer than the one of its kind
// that this node has, which it then replaces; else g_ov_why.
fn ov_take(me: *OvSelf, raw: [u8], now: i64) (r: bool) {
    let d: *Doc = make(Doc)
    mut r = doc_parse(raw, d, me.text)
    if !r {
        mut r = ov_why(g_cert_why)
    } else if !doc_signed_by(d, me.issuer, me.network, now) {
        mut r = ov_why(g_cert_why)
    } else if (me.issuer.roles & ROLE_CONTROL) == 0 {
        mut r = ov_why("the issuer is no control plane")
    } else {
        let to: *Buf = 0
        let seq: i64 = 0
        if d.kind == DOC_POLICY {
            mut to = me.policy
            mut seq = me.policy_seq
        } else if d.kind == DOC_MAP {
            mut to = me.map
            mut seq = me.map_seq
        } else if d.kind == DOC_DENY {
            mut to = me.deny
            mut seq = me.deny_seq
        }
        if to == 0 {
            mut r = ov_why("no such kind of document")
        } else if d.seq <= seq {
            mut r = ov_why("an older document")
        } else {
            let e: i64 = buf_clear(to)
            mut e = buf_add(to, d.text)
            if d.kind == DOC_POLICY { mut me.policy_seq = d.seq }
            if d.kind == DOC_MAP { mut me.map_seq = d.seq }
            if d.kind == DOC_DENY {
                mut me.deny_seq = d.seq
                mut me.deny_until = d.expires
            }
        }
    }
    free(d)
}

// === The policy ===

// The words of the line l into w (views), at most w.len: how many.
fn ov_words(l: [u8], w: [[u8]]) (n: i64) {
    mut n = 0
    let i: i64 = 0
    while i < l.len && n < w.len {
        while i < l.len && (l[i] == ' ' || l[i] == 9 || l[i] == 13) { mut i = i + 1 }
        let from: i64 = i
        while i < l.len && l[i] != ' ' && l[i] != 9 && l[i] != 13 { mut i = i + 1 }
        if i > from {
            if l[from] == '#' {
                mut i = l.len
            } else {
                mut w[n] = l[from..i]
                mut n = n + 1
            }
        }
    }
}

// true when the certificate c meets the condition w.
fn ov_meets(c: *Cert, w: [u8]) (r: bool) {
    mut r = false
    if cert_is(w, "any") {
        mut r = true
    } else if w.len > 5 && cert_is(w[0..5], "role:") {
        let bit: i64 = cert_role_bit(w[5..])
        mut r = bit != 0 && (c.roles & bit) != 0
    } else if w.len > 6 && cert_is(w[0..6], "group:") {
        mut r = cert_has_group(c, w[6..])
    } else if w.len > 5 && cert_is(w[0..5], "name:") {
        mut r = cert_same(c.name, w[5..])
    }
}

// 1 when the policy text has a line for the action, 2 when one of them
// lets peer do it on me, else 0.
fn ov_rules(text: [u8], action: [u8], peer: *Cert, me: *Cert) (r: i64) {
    mut r = 0
    let w: [[u8]] = view([[u8]], __malloc(32 * 16), 32)
    let from: i64 = 0
    for i in 0..text.len + 1 {
        if i == text.len || text[i] == '\n' {
            let n: i64 = ov_words(text[from..i], w)
            if n >= 3 && cert_same(w[0], action) && cert_is(w[1], "from") {
                if r == 0 { mut r = 1 }
                let ok: bool = true
                let on: bool = false
                for j in 2..n {
                    if cert_is(w[j], "on") {
                        mut on = true
                    } else if on {
                        if !ov_meets(me, w[j]) { mut ok = false }
                    } else {
                        if !ov_meets(peer, w[j]) { mut ok = false }
                    }
                }
                if ok { mut r = 2 }
            }
            mut from = i + 1
        }
    }
    __release(w.ptr, 32 * 16)
}

// true when the policy of the network (or its defaults) and the local
// policy let the node of the certificate peer do the action here.
fn ov_permits(me: *OvSelf, action: string, peer: *Cert) (r: bool) {
    let a: [u8] = cert_lit(action)
    let net: i64 = ov_rules(buf_view(me.policy), a, peer, me.node)
    if net == 0 {
        mut net = ov_rules(cert_lit(OV_DEFAULT_POLICY), a, peer, me.node)
    }
    let here: i64 = ov_rules(buf_view(me.local), a, peer, me.node)
    mut r = net == 2 && here != 1
}

// === The map ===

// The line of the map of the node named name: its words in w (at most
// 8), how many; 0 when there is none.
fn ov_map_line(me: *OvSelf, name: [u8], w: [[u8]]) (n: i64) {
    mut n = 0
    let text: [u8] = buf_view(me.map)
    let from: i64 = 0
    for i in 0..text.len + 1 {
        if n == 0 && (i == text.len || text[i] == '\n') {
            let k: i64 = ov_words(text[from..i], w)
            if k == 8 && cert_is(w[0], "node") && cert_same(w[1], name) {
                mut n = k
            }
            mut from = i + 1
        }
    }
}

// The addresses (HOST:PORT with ",") of the node named name in the map,
// empty when it has none or is not there.
fn ov_map_addrs(me: *OvSelf, name: [u8]) (r: [u8]) {
    let w: [[u8]] = view([[u8]], __malloc(8 * 16), 8)
    mut r = name[0..0]
    if ov_map_line(me, name, w) == 8 && !cert_is(w[7], "-") {
        mut r = w[7]
    }
    __release(w.ptr, 8 * 16)
}

// The names of the nodes of the group g in the map (with ","), at the end
// of out; how many.
fn ov_map_group(me: *OvSelf, g: [u8], out: *Buf) (n: i64) {
    mut n = 0
    let w: [[u8]] = view([[u8]], __malloc(8 * 16), 8)
    let text: [u8] = buf_view(me.map)
    let from: i64 = 0
    for i in 0..text.len + 1 {
        if i == text.len || text[i] == '\n' {
            let k: i64 = ov_words(text[from..i], w)
            if k == 8 && cert_is(w[0], "node") && cert_names_have(w[6], g) && !cert_is(w[6], "*") {
                if n > 0 { let e: i64 = buf_byte(out, ',') }
                let e2: i64 = buf_add(out, w[1])
                mut n = n + 1
            }
            mut from = i + 1
        }
    }
    __release(w.ptr, 8 * 16)
}

// true while the peer p still holds at the time now: its certificate, or
// the map's newer one for the same key, with the same roles and groups,
// until its end; p.until says until when.
fn ov_still(me: *OvSelf, p: *OvPeer, now: i64) (r: bool) {
    mut r = now < p.until
    if !r {
        let w: [[u8]] = view([[u8]], __malloc(8 * 16), 8)
        if ov_map_line(me, p.node.name, w) == 8 {
            let b: *Buf = cert_buf(64)
            let e: i64 = cert_hex(b, cert_id_view(&p.node.id))
            let until: i64 = 0
            for j in 0..w[4].len {
                let c: i64 = w[4][j]
                if c >= '0' && c <= '9' { mut until = until * 10 + c - '0' }
            }
            let roles: [u8] = w[5]
            if cert_is(roles, "-") { mut roles = roles[0..0] }
            let groups: [u8] = w[6]
            if cert_is(groups, "-") { mut groups = groups[0..0] }
            if cert_same(w[2], buf_view(b)) && now < until && cert_roles_of(roles) == p.node.roles && cert_same(groups, p.node.groups) {
                mut p.until = until
                mut r = true
            }
            cert_buf_free(b)
        }
        __release(w.ptr, 8 * 16)
    }
    if r && ov_denied(me, p.node, now) {
        mut r = false
    }
}
