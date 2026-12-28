// dfvm-control: the control plane of an overlay network of dfvmd
//
//   dfvm-control root init --dir RDIR --network NAME
//   dfvm-control init --dir CDIR --network NAME
//   dfvm-control root sign --dir RDIR --to CDIR
//   dfvm-control serve --dir CDIR [--host ADDRESS]... [--port N]
//                      [--public HOST:PORT] [--life SECONDS]
//   dfvm-control COMMAND [WORDS...] [--dir CDIR | --as DIR]
//
// The root (root init) is a key that stays offline and signs, once a
// year, the certificate of the control plane (root sign), which is the
// issuing CA of the network: it signs the certificates of the nodes for a
// day (--life) at a time.  The control plane keeps the list of nodes, the
// policy of the network, the map that tells each node about the others,
// and the deny list; it pushes each to every node that watches, and keeps
// an audit log.  DAEMON.md, "The overlay network", describes it.
//
// The commands (of an admin, on the machine of the control plane):
//
//   invite NAME ROLES GROUPS [MINUTES]   a code for dfvmd join, for MINUTES
//                                        (15); ROLES and GROUPS names with
//                                        "," ("-" for none)
//   pending                              nodes that wait for an approval
//   approve NAME                         let one of them in
//   nodes                                every node
//   set NAME ROLES GROUPS                other roles or groups, from the
//                                        next renewal
//   remove NAME                          no more renewals
//   deny NAME                            on the deny list at once
//   policy [FILE]                        the policy, or a new one
//   audit [N]                            the last N lines (20) of the log
//   names [NAME]                         the names of the network and what
//                                        they hold, or the versions of one
//
// They reach the control plane over an encrypted connection (dfvm-n1)
// with the token in CDIR/token, which only the user of the control plane
// can read; with --as DIR, from any machine, as the node of the dfvmd
// folder DIR, whose certificate must have the role admin.  Nodes come with dfvm-n2 (lib/overlay.al): their hello, then
// messages (OM_WATCH, OM_RENEW, OM_REPORT, OM_EVENT, OM_NAME); a node that
// joins sends OM_JOIN in place of its hello.
//
// CDIR has control.key, control.pub (its keys, for root sign), issuer.crt
// and root.crt, network, token, port, state (the nodes and the numbers of
// the documents), policy and policy.N (every version), audit.log, and
// store/names, the names of the network ("net:NAME" in lib/store.al) as
// the store of a machine keeps its names.

import "lib/buf.al"
import "lib/net.al"
import "lib/proc.al"
import "lib/spawn.al"
import "lib/sha256.al"
import "lib/overlay.al"
import "lib/os.al"
import "lib/store.al"

const NODE_INVITED = 1
const NODE_PENDING = 2
const NODE_APPROVED = 3
const NODE_ACTIVE = 4
const NODE_REMOVED = 5

const MAX_NODES = 4096
const DENY_EVERY = 600          // seconds between two signatures of the deny list
const DENY_LIFE = 3600          // how long one holds
const POLICY_LIFE = 604800      // a week; signed again every day
const MAP_LIFE = 86400

// A node of the network.
struct Node {
    name: [u8],         // each field in memory of its own (node_set_text)
    state: i64,         // NODE_INVITED and the rest
    roles: i64,
    groups: [u8],
    key_id: [u8],       // the hex of the id of its key, or empty
    keys: [u8],         // pending or approved: the hex of its two keys
    invite: [u8],       // invited: the hex of the SHA-256 of the secret
    invite_until: i64,
    serial: [u8],       // the hex of the serial of its last certificate
    not_after: i64,     // and its end
    seen: i64,          // its last sign of life
    denied: i64,        // on the deny list until then, 0 not
    addrs: [u8],        // the addresses of the map ("-" for none)
    report: [u8],       // its last report, in words
    map: [u8]           // the text of its map that it has, to see changes
}

// A connection of a node that watches.
struct Watch {
    next: *Watch,
    fd: i64,
    s: *Secure,
    node: *Node,
    gone: bool
}

let g_dir: string = ""
let g_network: [u8]
let g_key: *CertKey = 0
let g_me: *OvSelf = 0           // the control plane as a node: its
                                // certificate, and the root's above it
let g_token: [u8]
let g_nodes: [i64]              // the nodes (*Node), g_nnodes of them
let g_nnodes: i64 = 0
let g_watch: *Watch = 0
let g_q: i64 = 0
let g_life: i64 = 86400
let g_public: [u8]              // the address that the invites give
let g_policy: *Buf = 0          // the text of the policy, and its version
let g_policy_seq: i64 = 0
let g_policy_doc: *Buf = 0      // the policy, signed
let g_deny_seq: i64 = 0
let g_deny_doc: *Buf = 0        // the deny list, signed
let g_deny_at: i64 = 0          // when it was signed
let g_map_seq: i64 = 0
let g_map_dirty: bool = true
let g_hosts: [i64]              // the addresses to listen on: "HOST" or
let g_nhosts: i64 = 0           // "HOST:PORT", strings
let g_port: i64 = 3387
let g_as: string = ""          // --as DIR: a command as the node of DIR

// === Small things ===

fn lit(s: string) (r: [u8]) {
    mut r = view([u8], s, __str_len(s))
}

fn say(s: string) (r: i64) {
    mut r = __os_write(2, s, __str_len(s))
}

fn say_bytes(s: [u8]) (r: i64) {
    mut r = __os_write(2, s.ptr, s.len)
}

fn die(a: string, b: string) {
    let e: i64 = say("dfvm-control: ")
    mut e = say(a)
    mut e = say(b)
    mut e = say("\n")
    __os_exit(1)
}

fn now_s() (r: i64) {
    mut r = __time_ns() / 1000000000
}

// path of the file name in the folder dir, as a string of its own.
fn path_in(dir: string, name: string) (r: string) {
    let b: *Buf = cert_buf(256)
    let e: i64 = buf_str(b, dir)
    mut e = buf_byte(b, '/')
    mut e = buf_str(b, name)
    mut e = buf_byte(b, 0)
    mut r = ov_copy(buf_view(b)).ptr
    cert_buf_free(b)
}

// The whole file, in memory of its own; empty when it cannot be read.
fn read_all(path: string) (r: [u8]) {
    let fd: i64 = __os_open(path, 0)
    mut r = view([u8], __malloc(1), 0)
    if fd >= 0 {
        let n: i64 = __os_seek(fd, 0, 2)
        let e: i64 = __os_seek(fd, 0, 0)
        if n > 0 {
            mut r = view([u8], __malloc(n + 1), n)
            let at: i64 = 0
            let k: i64 = 1
            while at < n && k > 0 {
                mut k = __os_read(fd, r.ptr + at, n - at)
                if k > 0 { mut at = at + k }
            }
            mut r = r[0..at]
        }
        mut e = __os_close(fd)
    }
}

// Write the file at path with the mode (384: only its owner may read
// it), through a new file that takes its place: 1, or 0.
fn write_all(path: string, s: [u8], mode: i64) (r: i64) {
    let tmp: string = path_in(path, "..new")
    // path_in put a "/" between: make it "path.new"
    __byte_store(tmp, __str_len(path), '.')
    let fd: i64 = __os_create(tmp, mode)
    mut r = 0
    if fd >= 0 {
        let at: i64 = 0
        let k: i64 = 1
        while at < s.len && k > 0 {
            mut k = __os_write(fd, s.ptr + at, s.len - at)
            if k > 0 { mut at = at + k }
        }
        let e: i64 = __os_sync(fd)
        mut e = __os_close(fd)
        if at == s.len && proc_rename(tmp, path) == 0 { mut r = 1 }
    }
}

fn trim(s: [u8]) (r: [u8]) {
    mut r = s
    while r.len > 0 && (r[r.len - 1] == '\n' || r[r.len - 1] == '\r' || r[r.len - 1] == ' ') {
        mut r = r[0..r.len - 1]
    }
}

fn number(s: [u8]) (r: i64) {
    mut r = 0
    for i in 0..s.len {
        if s[i] >= '0' && s[i] <= '9' { mut r = r * 10 + s[i] - '0' }
    }
}

fn arg(args: [string], i: i64) (r: [u8]) {
    mut r = lit(args[i])
}

// A text of its own for a field of a node.
fn own(v: [u8]) (r: [u8]) {
    mut r = ov_copy(v)
}

fn hex_of(v: [u8]) (r: [u8]) {
    let b: *Buf = cert_buf(v.len * 2 + 1)
    let e: i64 = cert_hex(b, v)
    mut r = own(buf_view(b))
    cert_buf_free(b)
}

// A line for the audit log, with the time in front.
fn audit(a: string, b: [u8], c: string) (r: i64) {
    let line: *Buf = cert_buf(256)
    let e: i64 = buf_num(line, now_s())
    mut e = buf_byte(line, ' ')
    mut e = buf_str(line, a)
    mut e = buf_add(line, b)
    mut e = buf_str(line, c)
    mut e = buf_byte(line, '\n')
    let fd: i64 = __os_open(path_in(g_dir, "audit.log"), 1)
    if fd < 0 {
        mut fd = __os_create(path_in(g_dir, "audit.log"), 384)
    }
    if fd >= 0 {
        mut e = __os_seek(fd, 0, 2)
        mut e = __os_write(fd, line.ptr, line.len)
        mut e = __os_close(fd)
    }
    mut r = say_bytes(buf_view(line))
    cert_buf_free(line)
}

// === The root and the control plane's key ===

// A key in the file path, made when there is none.
fn key_at(path: string, make_new: bool) (r: *CertKey) {
    mut r = cert_key_load(read_all(path))
    if r == 0 && make_new {
        mut r = cert_key_new()
        if r == 0 { die("the kernel gives no random bytes", "") }
        let saved: [u8] = cert_key_save(r)
        if write_all(path, saved, 384) == 0 { die("cannot write ", path) }
        cert_key_saved_free(saved)
    }
    if r == 0 { die("no key in ", path) }
}

fn root_init(dir: string, network: [u8]) {
    let e: i64 = proc_mkdir(dir)
    let k: *CertKey = key_at(path_in(dir, "root.key"), true)
    let t: *CertTpl = make(CertTpl)
    let now: i64 = now_s()
    mut t.kind = CERT_ROOT
    mut t.network = network
    mut t.name = lit("root")
    mut t.roles = ROLE_CA | ROLE_CONTROL
    mut t.groups = lit("")
    mut t.not_before = now - 3600
    mut t.not_after = now + 3650 * 86400
    mut t.life = 400 * 86400
    mut t.may_roles = ROLES_ALL
    mut t.may_groups = lit("*")
    let out: *Buf = cert_buf(8192)
    if cert_issue(out, t, k.ed_pk, k.ml_pk, k) == 0 { die("cannot make the root: ", g_cert_why) }
    if write_all(path_in(dir, "root.crt"), buf_view(out), 420) == 0 { die("cannot write root.crt", "") }
    mut e = write_all(path_in(dir, "network"), network, 420)
    let b: *Buf = cert_buf(128)
    mut e = buf_str(b, "the root of the network ")
    mut e = buf_add(b, network)
    mut e = buf_str(b, " is in ")
    mut e = buf_str(b, dir)
    mut e = buf_str(b, "; its fingerprint:\n")
    mut e = cert_hex(b, cert_id_view(&k.id))
    mut e = buf_byte(b, '\n')
    mut e = __os_write(1, b.ptr, b.len)
}

fn control_init(dir: string, network: [u8]) {
    let e: i64 = proc_mkdir(dir)
    let k: *CertKey = key_at(path_in(dir, "control.key"), true)
    let pubkeys: *Buf = cert_buf(4096)
    mut e = buf_str(pubkeys, "dfvm-p1\n")
    mut e = buf_add(pubkeys, k.ed_pk)
    mut e = buf_add(pubkeys, k.ml_pk)
    if write_all(path_in(dir, "control.pub"), buf_view(pubkeys), 420) == 0 { die("cannot write control.pub", "") }
    mut e = write_all(path_in(dir, "network"), network, 420)
    let b: *Buf = cert_buf(128)
    mut e = buf_str(b, "the key of the control plane is in ")
    mut e = buf_str(b, dir)
    mut e = buf_str(b, "; sign it with: dfvm-control root sign --dir RDIR --to ")
    mut e = buf_str(b, dir)
    mut e = buf_byte(b, '\n')
    mut e = __os_write(1, b.ptr, b.len)
}

// The root of rdir signs the key of the control plane in cdir for a year.
fn root_sign(rdir: string, cdir: string) {
    let k: *CertKey = key_at(path_in(rdir, "root.key"), false)
    let network: [u8] = trim(read_all(path_in(rdir, "network")))
    let pubkeys: [u8] = read_all(path_in(cdir, "control.pub"))
    if pubkeys.len != 8 + CERT_ED_LEN + CERT_ML_LEN { die("no key of a control plane in ", path_in(cdir, "control.pub")) }
    let root_raw: [u8] = read_all(path_in(rdir, "root.crt"))
    let root: *Cert = make(Cert)
    if !cert_parse(root_raw, root) { die("no root certificate: ", g_cert_why) }
    let t: *CertTpl = make(CertTpl)
    let now: i64 = now_s()
    mut t.kind = CERT_ISSUER
    mut t.network = network
    mut t.name = lit("control")
    mut t.roles = ROLE_CA | ROLE_CONTROL
    mut t.groups = lit("")
    mut t.not_before = now - 3600
    mut t.not_after = now + 365 * 86400
    if t.not_after > root.not_after { mut t.not_after = root.not_after }
    mut t.life = 7 * 86400
    mut t.may_roles = ROLE_HUB | ROLE_WORKER | ROLE_RELAY | ROLE_ADMIN
    mut t.may_groups = lit("*")
    let out: *Buf = cert_buf(8192)
    if cert_issue(out, t, pubkeys[8..8 + CERT_ED_LEN], pubkeys[8 + CERT_ED_LEN..], k) == 0 { die("cannot sign: ", g_cert_why) }
    if write_all(path_in(cdir, "issuer.crt"), buf_view(out), 420) == 0 { die("cannot write issuer.crt", "") }
    if write_all(path_in(cdir, "root.crt"), root_raw, 420) == 0 { die("cannot write root.crt", "") }
    let e: i64 = __os_write(1, "signed for a year\n", 18)
}

// === Nodes ===

fn node_at(i: i64) (r: *Node) {
    mut r = g_nodes[i]
}

fn node_find(name: [u8]) (r: *Node) {
    mut r = 0
    for i in 0..g_nnodes {
        if cert_same(node_at(i).name, name) { mut r = node_at(i) }
    }
}

fn node_new(name: [u8]) (r: *Node) {
    mut r = make(Node)
    mut r.name = own(name)
    mut r.groups = own(lit(""))
    mut r.key_id = own(lit(""))
    mut r.keys = own(lit(""))
    mut r.invite = own(lit(""))
    mut r.serial = own(lit(""))
    mut r.addrs = own(lit("-"))
    mut r.report = own(lit(""))
    mut r.map = own(lit(""))
    if g_nnodes < MAX_NODES {
        mut g_nodes[g_nnodes] = i64(r)
        mut g_nnodes = g_nnodes + 1
    }
}

// Replace the text field old with v.
fn reown(old: [u8], v: [u8]) (r: [u8]) {
    __release(old.ptr, old.len + 1)
    mut r = own(v)
}

fn state_name(s: i64) (r: string) {
    mut r = "?"
    if s == NODE_INVITED {
        mut r = "invited"
    } else if s == NODE_PENDING {
        mut r = "pending"
    } else if s == NODE_APPROVED {
        mut r = "approved"
    } else if s == NODE_ACTIVE {
        mut r = "active"
    } else if s == NODE_REMOVED {
        mut r = "removed"
    }
}

fn state_of(w: [u8]) (r: i64) {
    mut r = 0
    for s in 1..6 {
        if cert_is(w, state_name(s)) { mut r = s }
    }
}

fn put_word(b: *Buf, v: [u8]) (r: i64) {
    mut r = buf_byte(b, ' ')
    if v.len == 0 {
        mut r = buf_byte(b, '-')
    } else {
        mut r = buf_add(b, v)
    }
}

fn put_num_word(b: *Buf, v: i64) (r: i64) {
    mut r = buf_byte(b, ' ')
    mut r = buf_num(b, v)
}

fn word_or_empty(w: [u8]) (r: [u8]) {
    mut r = w
    if cert_is(w, "-") { mut r = w[0..0] }
}

// The file CDIR/state: a line "seq POLICY DENY MAP", and a line for each
// node: "node NAME STATE ROLES GROUPS KEY_ID SERIAL NOT_AFTER SEEN DENIED
// INVITE INVITE_UNTIL KEYS ADDRS".
fn state_save() (r: i64) {
    let b: *Buf = cert_buf(65536)
    mut r = buf_str(b, "seq")
    mut r = put_num_word(b, g_policy_seq)
    mut r = put_num_word(b, g_deny_seq)
    mut r = put_num_word(b, g_map_seq)
    mut r = buf_byte(b, '\n')
    for i in 0..g_nnodes {
        let n: *Node = node_at(i)
        mut r = buf_str(b, "node")
        mut r = put_word(b, n.name)
        mut r = buf_byte(b, ' ')
        mut r = buf_str(b, state_name(n.state))
        mut r = buf_byte(b, ' ')
        if n.roles == 0 { mut r = buf_byte(b, '-') }
        mut r = cert_roles_text(b, n.roles)
        mut r = put_word(b, n.groups)
        mut r = put_word(b, n.key_id)
        mut r = put_word(b, n.serial)
        mut r = put_num_word(b, n.not_after)
        mut r = put_num_word(b, n.seen)
        mut r = put_num_word(b, n.denied)
        mut r = put_word(b, n.invite)
        mut r = put_num_word(b, n.invite_until)
        mut r = put_word(b, n.keys)
        mut r = put_word(b, n.addrs)
        mut r = buf_byte(b, '\n')
    }
    mut r = write_all(path_in(g_dir, "state"), buf_view(b), 384)
    cert_buf_free(b)
}

fn state_load() (r: i64) {
    let t: [u8] = read_all(path_in(g_dir, "state"))
    let w: [[u8]] = view([[u8]], __malloc(16 * 16), 16)
    let from: i64 = 0
    mut r = 0
    for i in 0..t.len + 1 {
        if i == t.len || t[i] == '\n' {
            let k: i64 = ov_words(t[from..i], w)
            if k == 4 && cert_is(w[0], "seq") {
                mut g_policy_seq = number(w[1])
                mut g_deny_seq = number(w[2])
                mut g_map_seq = number(w[3])
            }
            // (the word node and the 13 of the line above)
            if k == 14 && cert_is(w[0], "node") {
                let n: *Node = node_new(w[1])
                mut n.state = state_of(w[2])
                mut n.roles = cert_roles_of(word_or_empty(w[3]))
                if n.roles < 0 { mut n.roles = 0 }
                mut n.groups = reown(n.groups, word_or_empty(w[4]))
                mut n.key_id = reown(n.key_id, word_or_empty(w[5]))
                mut n.serial = reown(n.serial, word_or_empty(w[6]))
                mut n.not_after = number(w[7])
                mut n.seen = number(w[8])
                mut n.denied = number(w[9])
                mut n.invite = reown(n.invite, word_or_empty(w[10]))
                mut n.invite_until = number(w[11])
                mut n.keys = reown(n.keys, word_or_empty(w[12]))
                mut n.addrs = reown(n.addrs, w[13])
                mut r = r + 1
            }
            mut from = i + 1
        }
    }
    __release(w.ptr, 16 * 16)
}

// A certificate of the node n for the keys ed and ml, for g_life seconds
// (not past the end of the control plane's own), at the end of out.
fn issue(n: *Node, ed: [u8], ml: [u8], out: *Buf) (r: bool) {
    let t: *CertTpl = make(CertTpl)
    let now: i64 = now_s()
    mut t.kind = CERT_NODE
    mut t.network = g_network
    mut t.name = n.name
    mut t.roles = n.roles
    mut t.groups = n.groups
    // a little earlier, for clocks that are behind
    let skew: i64 = 60
    if g_life < 600 { mut skew = g_life / 10 }
    mut t.not_before = now - skew
    mut t.not_after = now + g_life
    if t.not_after > g_me.node.not_after { mut t.not_after = g_me.node.not_after }
    if t.not_after - t.not_before > g_me.node.life { mut t.not_before = t.not_after - g_me.node.life }
    let start: i64 = out.len
    mut r = cert_issue(out, t, ed, ml, g_key) == 1
    if r {
        let c: *Cert = make(Cert)
        let e: bool = cert_parse(view([u8], out.ptr + start, out.len - start), c)
        mut n.serial = reown(n.serial, hex_of(c.serial))
        mut n.key_id = reown(n.key_id, hex_of(cert_id_view(&c.id)))
        mut n.not_after = c.not_after
        free(c)
        mut g_map_dirty = true
    }
    free(t)
}

// The answer OM_CERT with the certificate at the end of c and the issuer's
// and the root's.
fn cert_msg(out: *Buf, c: [u8]) (r: i64) {
    let start: i64 = ov_msg_begin(out, OM_CERT)
    mut r = ov_msg_field(out, 1, c)
    mut r = ov_msg_field(out, 2, buf_view(g_me.node_raw))
    mut r = ov_msg_field(out, 3, buf_view(g_me.issuer_raw))
    mut r = ov_msg_end(out, start)
}

fn text_msg(out: *Buf, kind: i64, t: [u8]) (r: i64) {
    let start: i64 = ov_msg_begin(out, kind)
    mut r = ov_msg_field(out, 1, t)
    mut r = ov_msg_end(out, start)
}

// === Documents ===

// A node as a certificate, for the policy: its name, roles and groups.
fn node_cert(n: *Node) (r: *Cert) {
    mut r = make(Cert)
    mut r.name = n.name
    mut r.roles = n.roles
    mut r.groups = n.groups
}

// true when the policy lets a do something on b.
fn may_act(a: *Node, b: *Node) (r: bool) {
    let ca: *Cert = node_cert(a)
    let cb: *Cert = node_cert(b)
    let text: [u8] = buf_view(g_policy)
    mut r = false
    let acts: [string] = ["run", "standby", "status", "fetch", "store", "name", "memo"]
    for i in 0..7 {
        let a2: [u8] = lit(acts[i])
        let k: i64 = ov_rules(text, a2, ca, cb)
        if k == 0 { mut k = ov_rules(lit(OV_DEFAULT_POLICY), a2, ca, cb) }
        if k == 2 { mut r = true }
    }
    free(ca)
    free(cb)
}

fn share_group(a: *Node, b: *Node) (r: bool) {
    mut r = false
    let from: i64 = 0
    for i in 0..a.groups.len + 1 {
        if i == a.groups.len || a.groups[i] == ',' {
            if i > from && cert_names_have(b.groups, a.groups[from..i]) { mut r = true }
            mut from = i + 1
        }
    }
}

// The text of the map of the node n: a line for each active node that it
// may deal with (either may act on the other, or they share a group), and
// for every relay.
fn map_text(n: *Node, b: *Buf) (r: i64) {
    mut r = 0
    let now: i64 = now_s()
    for i in 0..g_nnodes {
        let m: *Node = node_at(i)
        if m != n && m.state == NODE_ACTIVE && m.not_after > now && ((m.roles & ROLE_RELAY) != 0 || may_act(n, m) || may_act(m, n) || share_group(n, m)) {
            mut r = buf_str(b, "node")
            mut r = put_word(b, m.name)
            mut r = put_word(b, m.key_id)
            mut r = put_word(b, m.serial)
            mut r = put_num_word(b, m.not_after)
            mut r = buf_byte(b, ' ')
            if m.roles == 0 { mut r = buf_byte(b, '-') }
            mut r = cert_roles_text(b, m.roles)
            mut r = put_word(b, m.groups)
            mut r = put_word(b, m.addrs)
            mut r = buf_byte(b, '\n')
        }
    }
}

fn sign_doc(out: *Buf, kind: i64, seq: i64, life: i64, text: [u8]) (r: i64) {
    let now: i64 = now_s()
    mut r = doc_sign(out, kind, g_network, seq, now, now + life, text, g_key)
}

fn policy_sign() (r: i64) {
    mut r = buf_clear(g_policy_doc)
    mut r = sign_doc(g_policy_doc, DOC_POLICY, g_policy_seq, POLICY_LIFE, buf_view(g_policy))
}

// The deny list: a line for every node that is denied, until then.
fn deny_sign() (r: i64) {
    let t: *Buf = cert_buf(1024)
    let now: i64 = now_s()
    for i in 0..g_nnodes {
        let n: *Node = node_at(i)
        if n.denied > now && n.key_id.len > 0 {
            mut r = buf_str(t, "key ")
            mut r = buf_add(t, n.key_id)
            mut r = put_num_word(t, n.denied)
            mut r = buf_byte(t, '\n')
        }
    }
    mut g_deny_seq = g_deny_seq + 1
    mut g_deny_at = now
    mut r = buf_clear(g_deny_doc)
    mut r = sign_doc(g_deny_doc, DOC_DENY, g_deny_seq, DENY_LIFE, buf_view(t))
    cert_buf_free(t)
    mut r = state_save()
}

// The documents of the watch w that are new to it at the end of out: the
// policy and the deny list when all = true, its map when it changed.
fn docs_for(w: *Watch, out: *Buf, all: bool) (r: i64) {
    mut r = 0
    if all {
        mut r = text_msg(out, OM_DOC, buf_view(g_policy_doc))
        mut r = text_msg(out, OM_DOC, buf_view(g_deny_doc))
    }
    let t: *Buf = cert_buf(4096)
    mut r = map_text(w.node, t)
    if all || !cert_same(buf_view(t), w.node.map) {
        mut w.node.map = reown(w.node.map, buf_view(t))
        mut g_map_seq = g_map_seq + 1
        let d: *Buf = cert_buf(8192)
        mut r = sign_doc(d, DOC_MAP, g_map_seq, MAP_LIFE, buf_view(t))
        mut r = text_msg(out, OM_DOC, buf_view(d))
        cert_buf_free(d)
    }
    cert_buf_free(t)
}

// Send the bytes of out over the watch w, as far as the socket takes them.
fn watch_send(w: *Watch, out: *Buf) (r: i64) {
    mut r = 0
    if !w.gone && out.len > 0 {
        let at: i64 = 0
        let k: i64 = 1
        while at < out.len && k > 0 {
            mut k = secure_send(w.s, w.fd, out.ptr + at, out.len - at)
            if k > 0 { mut at = at + k }
            if k == -1 {
                // the rest waits in the connection (secure_record takes
                // what fits; the push of the ticker sends it on)
                mut k = 0
            }
        }
        if k == -2 {
            mut w.gone = true
            mut r = proc_shutdown(w.fd)
        }
    }
    mut r = buf_clear(out)
}

// Tell every node that watches what is new: everything when all = true.
fn push_all(all: bool) (r: i64) {
    let out: *Buf = cert_buf(16384)
    let w: *Watch = g_watch
    mut r = 0
    while w != 0 {
        mut r = docs_for(w, out, all)
        mut r = watch_send(w, out)
        mut w = w.next
    }
    cert_buf_free(out)
    mut g_map_dirty = false
    mut r = state_save()
}

// The watches of the node n end (it is denied).
fn drop_watches(n: *Node) (r: i64) {
    let w: *Watch = g_watch
    mut r = 0
    while w != 0 {
        if w.node == n && !w.gone {
            mut w.gone = true
            mut r = proc_shutdown(w.fd)
        }
        mut w = w.next
    }
}

fn watch_add(fd: i64, s: *Secure, n: *Node) (r: *Watch) {
    mut r = make(Watch)
    mut r.fd = fd
    mut r.s = s
    mut r.node = n
    mut r.next = g_watch
    mut g_watch = r
}

fn watch_drop(w: *Watch) (r: i64) {
    if g_watch == w {
        mut g_watch = w.next
    } else {
        let h: *Watch = g_watch
        while h != 0 {
            if h.next == w { mut h.next = w.next }
            mut h = h.next
        }
    }
    free(w)
    mut r = 0
}

// === Commands of an admin ===

fn answer_line(b: *Buf, s: string) (r: i64) {
    mut r = buf_str(b, s)
    mut r = buf_byte(b, '\n')
}

// The command in the words of m (fields 1 to 7) into the text of b; who
// is the admin, for the audit log.
fn admin(m: [u8], who: [u8], b: *Buf) (r: i64) {
    let cmd: [u8] = ov_msg_at(m, 1)
    let w1: [u8] = ov_msg_at(m, 2)
    let w2: [u8] = ov_msg_at(m, 3)
    let w3: [u8] = ov_msg_at(m, 4)
    let w4: [u8] = ov_msg_at(m, 5)
    let now: i64 = now_s()
    mut r = 0
    if cert_is(cmd, "invite") || cert_is(cmd, "set") {
        let roles: i64 = cert_roles_of(word_or_empty(w2))
        let groups: [u8] = word_or_empty(w3)
        let n: *Node = node_find(w1)
        if !cert_name_ok(w1) {
            mut r = answer_line(b, "error: the name is no name (a-z, 0-9 and -, up to 63)")
        } else if roles < 0 || (roles & (ROLE_CA | ROLE_CONTROL)) != 0 {
            mut r = answer_line(b, "error: the roles are hub, worker, relay and admin, with ,")
        } else if !cert_names_ok(groups, false) {
            mut r = answer_line(b, "error: the groups are no names")
        } else if cert_is(cmd, "set") && n == 0 {
            mut r = answer_line(b, "error: no such node")
        } else if cert_is(cmd, "invite") && n != 0 && n.state != NODE_REMOVED && n.state != NODE_INVITED {
            mut r = answer_line(b, "error: a node of this name is there; remove it first")
        } else {
            if n == 0 { mut n = node_new(w1) }
            mut n.roles = roles
            mut n.groups = reown(n.groups, groups)
            if cert_is(cmd, "invite") {
                let secret: [u8] = view([u8], __alloca(32), 32)
                if __random(secret.ptr, 32) != 0 { die("the kernel gives no random bytes", "") }
                let h: [u8] = view([u8], __alloca(32), 32)
                mut r = sha256(public(secret), h)
                mut n.state = NODE_INVITED
                mut n.invite = reown(n.invite, hex_of(h))
                let minutes: i64 = number(w4)
                if minutes <= 0 { mut minutes = 15 }
                mut n.invite_until = now + minutes * 60
                mut n.keys = reown(n.keys, lit(""))
                mut r = ov_invite_text(b, g_network, w1, g_public, cert_id_view(&g_me.issuer.id), secret)
                mut r = buf_byte(b, '\n')
                mut r = audit("invite ", w1, "")
            } else {
                mut g_map_dirty = true
                mut r = answer_line(b, "set: the node gets its roles and groups with its next certificate")
                mut r = audit("set ", w1, "")
            }
            mut r = state_save()
        }
    } else if cert_is(cmd, "pending") {
        for i in 0..g_nnodes {
            let n: *Node = node_at(i)
            if n.state == NODE_PENDING {
                mut r = buf_add(b, n.name)
                mut r = buf_str(b, " key ")
                // the fingerprint of its keys, as the node prints it
                let keys: [u8] = view([u8], __malloc(n.keys.len / 2 + 1), n.keys.len / 2)
                let ok: bool = cert_unhex(n.keys, keys)
                let id: *CertId = make(CertId)
                if ok && keys.len == CERT_ED_LEN + CERT_ML_LEN {
                    mut r = cert_key_id(keys[0..CERT_ED_LEN], keys[CERT_ED_LEN..], id)
                }
                mut r = cert_hex(b, cert_id_view(id))
                mut r = buf_byte(b, '\n')
                free(id)
            }
        }
    } else if cert_is(cmd, "approve") {
        let n: *Node = node_find(w1)
        if n == 0 || n.state != NODE_PENDING {
            mut r = answer_line(b, "error: no such node waits")
        } else {
            mut n.state = NODE_APPROVED
            if cert_names_ok(word_or_empty(w3), false) && w2.len > 0 {
                let roles: i64 = cert_roles_of(word_or_empty(w2))
                if roles >= 0 && (roles & (ROLE_CA | ROLE_CONTROL)) == 0 {
                    mut n.roles = roles
                    mut n.groups = reown(n.groups, word_or_empty(w3))
                }
            }
            mut r = answer_line(b, "approved: the node gets its certificate when it asks again")
            mut r = audit("approve ", w1, "")
            mut r = state_save()
        }
    } else if cert_is(cmd, "nodes") {
        for i in 0..g_nnodes {
            let n: *Node = node_at(i)
            mut r = buf_add(b, n.name)
            mut r = buf_byte(b, ' ')
            mut r = buf_str(b, state_name(n.state))
            mut r = buf_byte(b, ' ')
            if n.roles == 0 { mut r = buf_byte(b, '-') }
            mut r = cert_roles_text(b, n.roles)
            mut r = put_word(b, n.groups)
            mut r = buf_str(b, " until ")
            mut r = buf_num(b, n.not_after)
            mut r = buf_str(b, " seen ")
            mut r = buf_num(b, n.seen)
            if n.denied > now { mut r = buf_str(b, " denied") }
            mut r = put_word(b, n.addrs)
            mut r = buf_byte(b, '\n')
        }
    } else if cert_is(cmd, "status") {
        for i in 0..g_nnodes {
            let n: *Node = node_at(i)
            if n.state == NODE_ACTIVE {
                mut r = buf_add(b, n.name)
                mut r = buf_str(b, " seen ")
                mut r = buf_num(b, now - n.seen)
                mut r = buf_str(b, " s ago: ")
                mut r = buf_add(b, n.report)
                mut r = buf_byte(b, '\n')
            }
        }
    } else if cert_is(cmd, "remove") || cert_is(cmd, "deny") {
        let n: *Node = node_find(w1)
        if n == 0 {
            mut r = answer_line(b, "error: no such node")
        } else {
            if cert_is(cmd, "remove") {
                mut n.state = NODE_REMOVED
                mut r = answer_line(b, "removed: its certificate is not renewed")
                mut r = audit("remove ", w1, "")
            } else {
                mut n.denied = n.not_after
                if n.denied <= now { mut n.denied = now + 1 }
                mut r = answer_line(b, "denied: on the deny list until its certificate ends")
                mut r = audit("deny ", w1, "")
                mut r = deny_sign()
                mut r = drop_watches(n)
                mut r = push_all(true)
            }
            mut g_map_dirty = true
            mut r = state_save()
        }
    } else if cert_is(cmd, "policy") {
        if w1.len == 0 {
            mut r = buf_add(b, buf_view(g_policy))
        } else {
            let bad: bool = false
            let w: [[u8]] = view([[u8]], __malloc(32 * 16), 32)
            let from: i64 = 0
            for i in 0..w1.len + 1 {
                if i == w1.len || w1[i] == '\n' {
                    let k: i64 = ov_words(w1[from..i], w)
                    if k > 0 {
                        let ok: bool = k >= 3 && cert_is(w[1], "from")
                        if ok {
                            mut ok = cert_is(w[0], "run") || cert_is(w[0], "standby") || cert_is(w[0], "status") || cert_is(w[0], "link")
                            // the actions of the store of objects
                            if cert_is(w[0], "fetch") || cert_is(w[0], "store") || cert_is(w[0], "name") || cert_is(w[0], "memo") { mut ok = true }
                        }
                        let ons: i64 = 0
                        for j in 2..k {
                            if cert_is(w[j], "on") {
                                mut ons = ons + 1
                            } else if !cert_is(w[j], "any") && !(w[j].len > 5 && cert_is(w[j][0..5], "role:") && cert_role_bit(w[j][5..]) != 0) && !(w[j].len > 6 && cert_is(w[j][0..6], "group:") && cert_name_ok(w[j][6..])) && !(w[j].len > 5 && cert_is(w[j][0..5], "name:") && cert_name_ok(w[j][5..])) {
                                mut ok = false
                            }
                        }
                        if ons > 1 { mut ok = false }
                        if !ok {
                            if !bad {
                                mut r = buf_str(b, "error: not a rule: ")
                                mut r = buf_add(b, w1[from..i])
                                mut r = buf_byte(b, '\n')
                            }
                            mut bad = true
                        }
                    }
                    mut from = i + 1
                }
            }
            __release(w.ptr, 32 * 16)
            if !bad {
                mut g_policy_seq = g_policy_seq + 1
                mut r = buf_clear(g_policy)
                mut r = buf_add(g_policy, w1)
                let vb: *Buf = cert_buf(64)
                mut r = buf_str(vb, "policy.")
                mut r = buf_num(vb, g_policy_seq)
                mut r = buf_byte(vb, 0)
                mut r = write_all(path_in(g_dir, vb.ptr), w1, 384)
                mut r = write_all(path_in(g_dir, "policy"), w1, 384)
                cert_buf_free(vb)
                mut r = policy_sign()
                mut r = buf_str(b, "policy ")
                mut r = buf_num(b, g_policy_seq)
                mut r = buf_str(b, " is in force\n")
                mut r = audit("policy ", hex_of(lit("")), "")
                mut r = push_all(true)
            }
        }
    } else if cert_is(cmd, "names") {
        mut r = names_text(w1, b)
    } else if cert_is(cmd, "audit") {
        let t: [u8] = read_all(path_in(g_dir, "audit.log"))
        let want: i64 = number(w1)
        if want <= 0 { mut want = 20 }
        let i: i64 = t.len
        let lines: i64 = 0
        while i > 0 && lines <= want {
            mut i = i - 1
            if t[i] == '\n' { mut lines = lines + 1 }
        }
        if lines > want { mut i = i + 1 }
        mut r = buf_add(b, t[i..])
    } else {
        mut r = answer_line(b, "error: no such command")
    }
    if g_map_dirty { mut r = push_all(false) }
}

// === Joins ===

// The node that sent the join m on the connection s: its certificate
// (OM_CERT) in out, or why it waits (OM_PENDING) or is refused (OM_ERROR).
fn join(s: *Secure, m: [u8], out: *Buf) (r: i64) {
    mut r = 0
    let now: i64 = now_s()
    let name: [u8] = ov_msg_at(m, 2)
    let (secret, has_secret) = ov_msg_get(m, 1)
    let ed: [u8] = ov_msg_at(m, 3)
    let ml: [u8] = ov_msg_at(m, 4)
    let n: *Node = node_find(name)
    let keys: *Buf = cert_buf(8192)
    mut r = cert_hex(keys, ed)
    mut r = cert_hex(keys, ml)
    if !ov_join_check(s, m) {
        mut r = text_msg(out, OM_ERROR, lit(g_ov_why))
    } else if has_secret {
        let h: [u8] = view([u8], __alloca(32), 32)
        mut r = sha256(secret, h)
        let hh: [u8] = hex_of(h)
        if n == 0 || n.state != NODE_INVITED || !cert_same(hh, n.invite) || now >= n.invite_until {
            mut r = text_msg(out, OM_ERROR, lit("no such invite, or it has expired"))
            mut r = audit("a join with an invite that does not hold: ", name, "")
        } else {
            let c: *Buf = cert_buf(8192)
            if issue(n, ed, ml, c) {
                mut n.state = NODE_ACTIVE
                mut n.invite = reown(n.invite, lit(""))
                mut n.seen = now
                mut r = cert_msg(out, buf_view(c))
                mut r = audit("join ", name, " with an invite")
            } else {
                mut r = text_msg(out, OM_ERROR, lit(g_cert_why))
            }
            cert_buf_free(c)
        }
    } else if n == 0 || n.state == NODE_REMOVED {
        if n == 0 { mut n = node_new(name) }
        mut n.state = NODE_PENDING
        mut n.roles = 0
        mut n.groups = reown(n.groups, lit(""))
        mut n.keys = reown(n.keys, buf_view(keys))
        mut r = text_msg(out, OM_PENDING, lit("an admin must approve it: dfvm-control approve NAME"))
        mut r = audit("a node asks to join: ", name, "")
    } else if (n.state == NODE_PENDING || n.state == NODE_APPROVED) && cert_same(n.keys, buf_view(keys)) {
        if n.state == NODE_PENDING {
            mut r = text_msg(out, OM_PENDING, lit("an admin must approve it: dfvm-control approve NAME"))
        } else {
            let c: *Buf = cert_buf(8192)
            if issue(n, ed, ml, c) {
                mut n.state = NODE_ACTIVE
                mut n.seen = now
                mut r = cert_msg(out, buf_view(c))
                mut r = audit("join ", name, " with an approval")
            } else {
                mut r = text_msg(out, OM_ERROR, lit(g_cert_why))
            }
            cert_buf_free(c)
        }
    } else {
        mut r = text_msg(out, OM_ERROR, lit("a node of this name is there"))
        mut r = audit("a join for a name that is taken: ", name, "")
    }
    cert_buf_free(keys)
    mut r = state_save()
}

// What the node n (whose hello was p, from the address ip) sent: the
// message m; the answer, if any, at the end of out.
fn from_node(n: *Node, p: *OvPeer, ip: *NetIp, m: [u8], out: *Buf) (r: i64) {
    let kind: i64 = ov_msg_kind(m)
    let now: i64 = now_s()
    mut r = 0
    mut n.seen = now
    if kind == OM_RENEW {
        if n.state != NODE_ACTIVE {
            mut r = text_msg(out, OM_ERROR, lit("the node was removed"))
        } else {
            let c: *Buf = cert_buf(8192)
            if issue(n, p.node.ed, p.node.ml, c) {
                mut r = cert_msg(out, buf_view(c))
                // a control plane that starts again knows the
                // certificate that the node has now
                mut r = state_save()
            } else {
                mut r = text_msg(out, OM_ERROR, lit(g_cert_why))
            }
            cert_buf_free(c)
        }
    } else if kind == OM_REPORT {
        // its addresses; one that listens on every address is reached at
        // the address it comes from
        let addrs: [u8] = ov_msg_at(m, 1)
        let port: i64 = number(ov_msg_at(m, 2))
        let b: *Buf = cert_buf(256)
        let from: i64 = 0
        // the text of one address (made once: __alloca in the loop would
        // take 64 bytes of the stack for every address of the report)
        let t: [u8] = view([u8], __alloca(64), 64)
        for i in 0..addrs.len + 1 {
            if i == addrs.len || addrs[i] == ',' {
                let a: [u8] = addrs[from..i]
                let x: *NetIp = make(NetIp)
                let pt: i64 = ov_addr_parse(a, x)
                if pt > 0 {
                    let k: i64 = net_ip_text(x, t)
                    if cert_is(t[0..k], "0.0.0.0") || cert_is(t[0..k], "::") {
                        if b.len > 0 { mut r = buf_byte(b, ',') }
                        mut r = ov_addr_text(b, ip, pt)
                    } else {
                        if b.len > 0 { mut r = buf_byte(b, ',') }
                        mut r = buf_add(b, a)
                    }
                }
                free(x)
                mut from = i + 1
            }
        }
        if b.len == 0 { mut r = buf_byte(b, '-') }
        if !cert_same(n.addrs, buf_view(b)) {
            mut n.addrs = reown(n.addrs, buf_view(b))
            mut g_map_dirty = true
        }
        cert_buf_free(b)
        mut n.report = reown(n.report, ov_msg_at(m, 4))
        if port < 0 { mut r = 0 }
    } else if kind == OM_EVENT {
        let line: *Buf = cert_buf(256)
        mut r = buf_add(line, n.name)
        mut r = buf_str(line, ": ")
        let t: [u8] = ov_msg_at(m, 1)
        if t.len > 1024 { mut t = t[0..1024] }
        for i in 0..t.len {
            if t[i] == '\n' { mut t[i] = ' ' }
        }
        mut r = buf_add(line, t)
        mut r = audit("", buf_view(line), "")
        cert_buf_free(line)
    } else if kind == OM_NAME {
        mut r = name_msg(n, m, out)
    } else if kind == OM_ADMIN {
        if (p.node.roles & ROLE_ADMIN) == 0 {
            mut r = text_msg(out, OM_ERROR, lit("the node has no role admin"))
        } else {
            let b: *Buf = cert_buf(4096)
            mut r = admin(m, n.name, b)
            mut r = text_msg(out, OM_ANSWER, buf_view(b))
            cert_buf_free(b)
        }
    }
}

// === Names of the network ===
//
// A name of the network ("net:NAME" for the programs, lib/store.al) is
// kept here, in the folder CDIR/store, as lib/store.al keeps the names of
// a store: a file for each version, with the node that set it.  The
// control plane reads and swaps them for the nodes (OM_NAME), one message
// after the other: of two swaps of one name that both saw the same
// version, the first one moves the name and the second one does not.
// Every node may read a name; a swap needs the action name of the policy
// (the hubs, when the policy has no line for it).  Each swap is a line of
// the audit log, also one that did not move the name.

// true when the policy lets the node n move names of the network.
fn may_name(n: *Node) (r: bool) {
    let c: *Cert = node_cert(n)
    let k: i64 = ov_rules(buf_view(g_policy), lit("name"), c, g_me.node)
    if k == 0 { mut k = ov_rules(lit(OV_DEFAULT_POLICY), lit("name"), c, g_me.node) }
    mut r = k == 2
    free(c)
}

// The answer to the request num of a node: the status, and a text.
fn named_msg(out: *Buf, num: [u8], status: string, text: [u8]) (r: i64) {
    let st: i64 = ov_msg_begin(out, OM_NAMED)
    mut r = ov_msg_field(out, 1, num)
    mut r = ov_msg_field(out, 2, lit(status))
    mut r = ov_msg_field(out, 3, text)
    mut r = ov_msg_end(out, st)
}

// What the name holds, as the answer to the request num: "none" for a
// name that was never set.
fn named_now(out: *Buf, num: [u8], status: string, now: StoreName) (r: i64) {
    if now.version == 0 {
        mut r = named_msg(out, num, "none", lit(""))
    } else {
        let t: *Buf = store_name_text(now)
        mut r = named_msg(out, num, status, buf_view(t))
        mut r = buf_free(t)
        free(t)
    }
}

// A line of the audit log about the name: "NODE: TEXT net:NAME MORE".
fn name_audit(n: *Node, text: string, name: string, more: *Buf) (r: i64) {
    let line: *Buf = cert_buf(512)
    mut r = buf_add(line, n.name)
    mut r = buf_str(line, ": ")
    mut r = buf_str(line, text)
    mut r = buf_str(line, " net:")
    mut r = buf_str(line, name)
    if more != 0 {
        mut r = buf_add(line, buf_view(more))
    }
    mut r = audit("", buf_view(line), "")
    cert_buf_free(line)
}

// " to version V (KIND ID)", or " to version V (nothing)", to the end of b.
fn name_put_version(b: *Buf, text: string, v: i64, o: StoreObj) (r: i64) {
    mut r = buf_str(b, text)
    mut r = buf_num(b, v)
    if o.kind == STORE_NONE {
        mut r = buf_str(b, " (nothing)")
    } else {
        let hex: string = store_hex(o)
        if o.kind == STORE_TREE {
            mut r = buf_str(b, " (tree ")
        } else {
            mut r = buf_str(b, " (blob ")
        }
        mut r = buf_str(b, hex)
        mut r = buf_byte(b, ')')
        str_free(hex)
    }
}

// The swap of the node n for the name, which holds now: old says what it
// must still hold ("vN": the version N; an id in hex; "none": nothing),
// lines what it gets (the lines "id", "kind", "len" and "type" of a
// version, or "none").
fn name_swap_msg(n: *Node, name: string, now: StoreName, num: [u8], old: [u8], lines: [u8], out: *Buf) (r: i64) {
    let holds: bool = now.version > 0 && now.obj.kind != STORE_NONE
    let id: [u8] = make([u8], 32)
    let new: StoreObj = store_nothing()
    let bad: bool = false
    let fits: bool = false
    let more: *Buf = cert_buf(256)
    mut r = 0
    if !cert_is(lines, "none") {
        let kind: [u8] = store_field(lines, "kind")
        if store_unhex(id, store_field(lines, "id")) && kind.len > 0 {
            mut new = store_obj(id, STORE_BLOB, store_num(store_field(lines, "len")))
            if kind[0] == 't' { mut new.kind = STORE_TREE }
            if new.len < 0 { mut bad = true }
            if store_unhex(id, store_field(lines, "type")) {
                mut new.t0 = store_word(id[0..8])
                mut new.t1 = store_word(id[8..16])
                mut new.t2 = store_word(id[16..24])
                mut new.t3 = store_word(id[24..32])
            }
        } else {
            mut bad = true
        }
    }
    if old.len > 1 && old[0] == 'v' {
        mut fits = store_num(old[1..]) == now.version
    } else if cert_is(old, "none") {
        mut fits = !holds
    } else if holds && store_unhex(id, old) {
        mut fits = store_same(store_obj(id, now.obj.kind, 0), now.obj)
    }
    // the same swap of the same node once more (its answer was lost on
    // the way): the name has moved
    let again: bool = false
    if !fits && now.version > 0 && now.by != 0 {
        if cert_same(lit(now.by), n.name) && now.obj.kind == new.kind {
            mut again = new.kind == STORE_NONE || store_same(now.obj, new)
        }
    }
    if bad {
        mut r = named_msg(out, num, "error", lit("a swap says what the name gets: the lines id, kind and len, or none"))
    } else if !may_name(n) {
        mut r = name_audit(n, "may not move", name, 0)
        mut r = named_msg(out, num, "refused", lit("the policy of the network does not let this node move names of the network (name)"))
    } else if again {
        mut r = named_now(out, num, "ok", now)
    } else if !fits {
        mut r = name_put_version(more, ": it is at version ", now.version, now.obj)
        if now.by != 0 && now.version > 0 {
            mut r = buf_str(more, " of ")
            mut r = buf_str(more, now.by)
        }
        mut r = name_audit(n, "did not move", name, more)
        mut r = named_now(out, num, "moved", now)
    } else {
        let who: string = str_from(n.name)
        match name_swap_by(name, now, new, who) {
            Ok(done) => {
                if done {
                    mut r = name_put_version(more, " to version ", now.version + 1, new)
                    mut r = name_audit(n, "moved", name, more)
                    match name_get(name) {
                        Ok(set) => { mut r = named_now(out, num, "ok", set) },
                        Err(e) => { mut r = named_msg(out, num, "error", lit(e)) },
                    }
                } else {
                    mut r = named_now(out, num, "moved", now)
                }
            },
            Err(e) => { mut r = named_msg(out, num, "error", lit(e)) },
        }
        str_free(who)
    }
    cert_buf_free(more)
    free(id)
}

// OM_NAME of the node n: a name of the network is read or swapped.
fn name_msg(n: *Node, m: [u8], out: *Buf) (r: i64) {
    let num: [u8] = ov_msg_at(m, 1)
    let nm: [u8] = ov_msg_at(m, 2)
    let what: [u8] = ov_msg_at(m, 3)
    let fine: bool = nm.len > 0 && nm.len <= 512 && n.state == NODE_ACTIVE
    mut r = 0
    for i in 0..nm.len {
        if nm[i] == 0 || nm[i] == '\n' { mut fine = false }
    }
    if !fine {
        mut r = named_msg(out, num, "error", lit("no name of the network"))
    } else {
        let name: string = str_from(nm)
        match name_get(name) {
            Err(e) => { mut r = named_msg(out, num, "error", lit(e)) },
            Ok(now) => {
                if cert_is(what, "get") {
                    mut r = named_now(out, num, "ok", now)
                } else if cert_is(what, "swap") {
                    mut r = name_swap_msg(n, name, now, num, ov_msg_at(m, 4), ov_msg_at(m, 5), out)
                } else {
                    mut r = named_msg(out, num, "error", lit("a name is read (get) or swapped (swap)"))
                }
            },
        }
        str_free(name)
    }
}

// The command names of an admin: every name and what it holds, or with a
// name its versions, into b.
fn names_text(name: [u8], b: *Buf) (r: i64) {
    mut r = 0
    if name.len > 0 {
        let nm: string = str_from(name)
        match name_log(nm) {
            Err(e) => { mut r = answer_line(b, e) },
            Ok(log) => {
                for k in 0..log.len {
                    let v: StoreName = log[k]
                    mut r = name_put_version(b, "version ", v.version, v.obj)
                    if v.by != 0 {
                        mut r = buf_str(b, " by ")
                        mut r = buf_str(b, v.by)
                    }
                    mut r = buf_str(b, " at ")
                    mut r = buf_num(b, v.time / 1000000000)
                    mut r = buf_byte(b, '\n')
                }
                if log.len == 0 { mut r = answer_line(b, "error: no such name of the network") }
            },
        }
        str_free(nm)
    } else {
        match name_list() {
            Err(e) => { mut r = answer_line(b, e) },
            Ok(names) => {
                for k in 0..names.len {
                    let nm: string = names[k]
                    mut r = buf_str(b, "net:")
                    mut r = buf_str(b, nm)
                    if let Ok(v) = name_get(nm) {
                        mut r = name_put_version(b, " version ", v.version, v.obj)
                        if v.by != 0 {
                            mut r = buf_str(b, " by ")
                            mut r = buf_str(b, v.by)
                        }
                    }
                    mut r = buf_byte(b, '\n')
                }
            },
        }
    }
}

// === Connections ===

// Send what out has, waiting until the socket takes it: false when the
// connection broke.
fn flush_out(s: *Secure, fd: i64, out: *Buf) (r: bool) {
    let at: i64 = 0
    let k: i64 = 1
    mut r = true
    while at < out.len && r {
        mut k = secure_send(s, fd, out.ptr + at, out.len - at)
        if k > 0 { mut at = at + k }
        if k == -2 { mut r = false }
        if k == -1 { mut at = out.len }
    }
    let e: i64 = buf_clear(out)
}

coro serve(fd: i64) (r: stream<i32>) {
    let got: *Buf = cert_buf(8192)
    let out: *Buf = cert_buf(16384)
    let ip: *NetIp = make(NetIp)
    let e: i64 = net_peer(fd, ip)
    let s: *Secure = 0
    let kind: i64 = 0               // 1 an admin with the token, 2 a node
    let step: i64 = 0               // 0 the handshake, 1 the hello or the
                                    // join, 2 messages
    let node: *Node = 0
    let p: *OvPeer = 0
    let w: *Watch = 0
    let go: bool = true
    let deadline: i64 = __clock_ns() + 20000000000
    let first: [u8] = view([u8], __malloc(16), 8)
    // the greeting says the kind
    let n: i64 = 0
    while go && n < 8 {
        if io_wait_read_until(fd, deadline) == 0 {
            mut go = false
        } else {
            let k: i64 = net_recv(fd, first.ptr + n, 8 - n)
            if k > 0 {
                mut n = n + k
            } else if net_again(k) == 0 {
                mut go = false
            }
        }
    }
    if go {
        if secure_greeting(first.ptr, 8) == 1 {
            mut kind = 1
            mut s = secure_new(0, g_token)
        } else if secure_greeting2(first.ptr, 8) == 1 {
            mut kind = 2
            mut s = secure_new2(0, g_me.psk)
        } else {
            mut go = false
        }
    }
    if go && s != 0 {
        mut e = buf_add(&s.got, first)
    }
    while go {
        let k: i64 = secure_read(s, fd, got)
        if step == 0 && secure_ready(s) == 1 {
            mut step = 1
            if kind == 2 {
                mut e = ov_hello(g_me, s, 0, out)
                mut go = flush_out(s, fd, out)
            } else {
                mut step = 2
            }
        }
        if k < 0 && k != -1 {
            mut go = false
        }
        // what came
        let more: bool = true
        while go && more {
            mut more = false
            let v: [u8] = buf_view(got)
            if step == 1 && v.len >= 8 {
                if ov_hello_len(v) > 0 {
                    let h: i64 = ov_hello_len(v)
                    mut p = make(OvPeer)
                    if ov_hello_check(g_me, s, 0, v[0..h], now_s(), p) {
                        mut node = node_find(p.node.name)
                        if node == 0 || node.state != NODE_ACTIVE || !cert_same(node.key_id, hex_of(cert_id_view(&p.node.id))) {
                            mut e = text_msg(out, OM_ERROR, lit("the node is not in the list of the control plane"))
                            mut go = false
                        } else if node.denied > now_s() {
                            mut e = text_msg(out, OM_ERROR, lit("the node is on the deny list"))
                            mut go = false
                        } else {
                            mut step = 2
                            mut node.seen = now_s()
                        }
                    } else {
                        mut e = audit("a hello that does not hold: ", lit(g_ov_why), "")
                        mut go = false
                    }
                    mut e = buf_drop(got, h)
                    mut more = true
                } else if ov_hello_len(v) < 0 {
                    // a join
                    let m: i64 = ov_msg_len(v)
                    if m < 0 {
                        mut go = false
                    } else if m > 0 {
                        if ov_msg_kind(v[0..m]) == OM_JOIN {
                            mut e = join(s, v[0..m], out)
                        }
                        mut go = false
                    }
                }
            } else if step == 2 {
                let m: i64 = ov_msg_len(v)
                if m < 0 {
                    mut go = false
                } else if m > 0 {
                    let msg: [u8] = v[0..m]
                    if kind == 1 {
                        if ov_msg_kind(msg) == OM_ADMIN {
                            let b: *Buf = cert_buf(4096)
                            mut e = admin(msg, lit("the local admin"), b)
                            mut e = text_msg(out, OM_ANSWER, buf_view(b))
                            cert_buf_free(b)
                        }
                    } else if ov_msg_kind(msg) == OM_WATCH && w == 0 {
                        mut w = watch_add(fd, s, node)
                        mut e = docs_for(w, out, true)
                    } else {
                        mut e = from_node(node, p, ip, msg, out)
                    }
                    mut e = buf_drop(got, m)
                    mut more = true
                }
            }
        }
        if out.len > 0 {
            if !flush_out(s, fd, out) { mut go = false }
        }
        if g_map_dirty { mut e = push_all(false) }
        if w != 0 && w.gone { mut go = false }
        if go {
            // a connection without a hello or a command in time ends
            let until: i64 = deadline
            if step == 2 && kind == 2 { mut until = __clock_ns() + 3600000000000 }
            let ev: i64 = 1
            if secure_left(s) > 0 { mut ev = 5 }
            if __io_wait_until(fd, ev, until) == 0 {
                mut go = false
            } else if secure_left(s) > 0 {
                mut e = secure_push(s, fd)
            }
            if go {
                let room: i64 = buf_need(&s.got, 65536)
                let k2: i64 = net_recv(fd, s.got.ptr + s.got.len, 65536)
                if k2 > 0 {
                    mut s.got.len = s.got.len + k2
                } else if k2 == 0 || net_again(k2) == 0 {
                    mut go = false
                }
            }
        }
    }
    if out.len > 0 && s != 0 {
        mut go = flush_out(s, fd, out)
        let t: i64 = __clock_ns() + 2000000000
        while secure_left(s) > 0 && io_wait_write_until(fd, t) != 0 {
            mut e = secure_push(s, fd)
        }
    }
    if w != 0 { mut e = watch_drop(w) }
    if p != 0 { ov_peer_free(p) }
    if s != 0 { mut e = secure_free(s) }
    mut e = net_close(fd)
    cert_buf_free(got)
    cert_buf_free(out)
    free(ip)
    __release(first.ptr, 16)
    yield 0
}

coro listen(sfd: i64) (r: stream<i32>) {
    let e: i64 = 0
    while true {
        mut e = io_wait_read(sfd)
        let fd: i64 = net_accept(sfd)
        while fd >= 0 {
            mut e = spawn(g_q, __coro_create(serve, fd))
            mut fd = net_accept(sfd)
        }
    }
    yield 0
}

// Every 10 seconds: the deny list signed again when it is due, the policy
// every day, what waits sent on.
coro ticker(fd: i64) (r: stream<i32>) {
    let e: i64 = 0
    let policy_at: i64 = now_s()
    while true {
        mut e = io_wait_read_until(fd, __clock_ns() + 10000000000)
        let now: i64 = now_s()
        if now - g_deny_at >= DENY_EVERY {
            mut e = deny_sign()
            mut e = push_all(true)
        } else if now - policy_at >= 86400 {
            mut policy_at = now
            mut e = policy_sign()
            mut e = push_all(true)
        } else if g_map_dirty {
            mut e = push_all(false)
        }
        let w: *Watch = g_watch
        while w != 0 {
            if !w.gone && secure_left(w.s) > 0 { mut e = secure_push(w.s, w.fd) }
            mut w = w.next
        }
    }
    yield 0
}

// === The start ===

fn load_control() {
    mut g_network = trim(read_all(path_in(g_dir, "network")))
    if !cert_name_ok(g_network) { die("no network in ", path_in(g_dir, "network")) }
    mut g_key = key_at(path_in(g_dir, "control.key"), false)
    mut g_me = ov_self_new(g_network, g_key)
    // the control plane shows its own certificate and the root's
    let issuer: [u8] = read_all(path_in(g_dir, "issuer.crt"))
    let root: [u8] = read_all(path_in(g_dir, "root.crt"))
    let c: *Cert = make(Cert)
    let o: *Cert = make(Cert)
    if !cert_parse(issuer, c) || !cert_parse(root, o) { die("no certificates of the root: ", g_cert_why) }
    if !cert_issuer_ok(c, o, g_network, now_s()) { die("the certificate of the control plane does not hold: ", g_cert_why) }
    if !cert_same(cert_id_view(&c.id), cert_id_view(&g_key.id)) { die("issuer.crt is of another key", "") }
    let e: i64 = buf_add(g_me.node_raw, issuer)
    mut e = buf_add(g_me.issuer_raw, root)
    mut e = buf_add(g_me.root_raw, root)
    free(g_me.node)
    free(g_me.issuer)
    mut g_me.node = c
    mut g_me.issuer = o
    let o2: *Cert = make(Cert)
    let ok: bool = cert_parse(buf_view(g_me.root_raw), o2)
    free(g_me.root)
    mut g_me.root = o2
}

// The token of the admins in CDIR/token, made at the first start of the
// control plane (make = true); a command only reads it.
fn load_token(make_new: bool) {
    let path: string = path_in(g_dir, "token")
    let t: [u8] = trim(read_all(path))
    if t.len < 32 && !make_new {
        die("no token in ", path)
    }
    if t.len < 32 {
        let raw: [u8] = view([u8], __alloca(32), 32)
        if __random(raw.ptr, 32) != 0 { die("the kernel gives no random bytes", "") }
        let h: *Buf = cert_buf(80)
        let e: i64 = cert_hex(h, public(raw))
        mut e = buf_byte(h, '\n')
        if write_all(path, buf_view(h), 384) == 0 { die("cannot write ", path) }
        cert_buf_free(h)
        mut t = trim(read_all(path))
    }
    mut g_token = t
}

fn serve_main() {
    load_control()
    load_token(true)
    // the names of the network
    if let Err(why) = store_open(path_in(g_dir, "store")) { die("no folder for the names of the network: ", why) }
    mut g_nodes = view([i64], __malloc(MAX_NODES * 8), MAX_NODES)
    let e: i64 = state_load()
    mut g_policy = cert_buf(1024)
    mut e = buf_add(g_policy, read_all(path_in(g_dir, "policy")))
    mut g_policy_doc = cert_buf(8192)
    mut g_deny_doc = cert_buf(8192)
    if g_policy_seq == 0 { mut g_policy_seq = 1 }
    mut e = policy_sign()
    mut e = deny_sign()
    if g_nhosts == 0 {
        mut g_hosts[0] = i64("127.0.0.1")
        mut g_nhosts = 1
    }
    mut g_q = __sched_create()
    let b: *Buf = cert_buf(256)
    for i in 0..g_nhosts {
        let t: [u8] = lit(g_hosts[i])
        let a: *NetIp = make(NetIp)
        let port: i64 = g_port
        let pt: i64 = ov_addr_parse(t, a)
        if pt > 0 {
            mut port = pt
        } else if net_ip_parse(t, a) < 0 {
            die("no address: ", g_hosts[i])
        }
        let sfd: i64 = net_listen_at(a, port, 128)
        if sfd < 0 { die("cannot listen on ", g_hosts[i]) }
        mut e = spawn(g_q, __coro_create(listen, sfd))
        mut e = buf_clear(b)
        mut e = buf_str(b, "dfvm-control: the control plane of ")
        mut e = buf_add(b, g_network)
        mut e = buf_str(b, " listens on ")
        mut e = ov_addr_text(b, a, port)
        mut e = buf_byte(b, '\n')
        mut e = say_bytes(buf_view(b))
        if i == 0 {
            // the port of the admins, on this machine
            let pb: *Buf = cert_buf(16)
            mut e = buf_num(pb, port)
            mut e = write_all(path_in(g_dir, "port"), buf_view(pb), 384)
            if g_public.len == 0 {
                let ab: *Buf = cert_buf(64)
                mut e = ov_addr_text(ab, a, port)
                mut g_public = own(buf_view(ab))
                cert_buf_free(ab)
            }
        }
    }
    let pair: i64 = __alloca(16)
    if proc_pair(pair) < 0 { die("no sockets", "") }
    mut e = spawn(g_q, __coro_create(ticker, proc_pair_fd(pair, 0)))
    __sched_run(g_q)
}

// === Commands of an admin, from the command line ===

// Send all of b over s, waiting for room.
fn send_all(s: *Secure, fd: i64, b: *Buf) (r: i64) {
    let at: i64 = 0
    mut r = 0
    while at < b.len {
        let k: i64 = secure_send(s, fd, b.ptr + at, b.len - at)
        if k > 0 { mut at = at + k }
        if k == -1 { mut r = io_wait_write(fd) }
        if k == -2 { mut at = b.len }
    }
}

// A command of an admin: with the token of the control plane on its
// machine, or (--as DIR) as the node of DIR/net, which needs the role
// admin.
fn admin_cmd(args: [string], first: i64, last: i64) (r: i32) {
    let me: *OvSelf = 0
    let root_id: [u8] = lit("")
    let ip: *NetIp = make(NetIp)
    let port: i64 = 0
    let e: i64 = 0
    if __str_len(g_as) > 0 {
        let nd: string = path_in(g_as, "net")
        let k: *CertKey = cert_key_load(read_all(path_in(nd, "node.key")))
        if k == 0 { die("no node in ", nd) }
        mut me = ov_self_new(trim(read_all(path_in(nd, "network"))), k)
        mut root_id = view([u8], __malloc(32), 32)
        let ok: bool = cert_unhex(trim(read_all(path_in(nd, "root.id"))), root_id)
        if !ov_self_set(me, read_all(path_in(nd, "node.crt")), read_all(path_in(nd, "issuer.crt")), read_all(path_in(nd, "root.crt")), root_id, now_s()) {
            die("the certificate of the node does not hold: ", g_ov_why)
        }
        mut port = ov_addr_parse(trim(read_all(path_in(nd, "control"))), ip)
        if port <= 0 { die("no address of the control plane in ", path_in(nd, "control")) }
    } else {
        load_token(false)
        mut port = number(read_all(path_in(g_dir, "port")))
        if port <= 0 { die("no port in ", path_in(g_dir, "port")) }
        mut e = net_ip_parse(lit("127.0.0.1"), ip)
    }
    let out: *Buf = cert_buf(4096)
    let start: i64 = ov_msg_begin(out, OM_ADMIN)
    for i in first..last {
        let w: [u8] = arg(args, i)
        if i == first + 1 && cert_is(arg(args, first), "policy") {
            // a file of rules
            mut w = read_all(args[i])
        }
        mut e = ov_msg_field(out, 1 + i - first, w)
    }
    mut e = ov_msg_end(out, start)
    let fd: i64 = net_connect(ip, port)
    if fd < 0 { die("cannot connect to the control plane", "") }
    mut e = io_wait_write(fd)
    if net_connected(fd) != 0 { die("the control plane does not answer (dfvm-control serve)", "") }
    let s: *Secure = 0
    if me != 0 {
        mut s = secure_new2(1, me.psk)
    } else {
        mut s = secure_new(1, g_token)
    }
    let got: *Buf = cert_buf(4096)
    mut e = secure_push(s, fd)
    // 0 the handshake, 1 the hello of the control plane, 2 the answer
    let step: i64 = 0
    let done: bool = false
    mut r = 1
    while !done {
        if step == 0 && secure_ready(s) == 1 {
            if me != 0 {
                let h: *Buf = cert_buf(16384)
                mut e = ov_hello(me, s, 1, h)
                mut e = send_all(s, fd, h)
                cert_buf_free(h)
                mut step = 1
            } else {
                mut e = send_all(s, fd, out)
                mut step = 2
            }
        }
        if step == 1 && ov_hello_len(buf_view(got)) != 0 {
            let hl: i64 = ov_hello_len(buf_view(got))
            let p: *OvPeer = make(OvPeer)
            if hl < 0 || !ov_control_check(me.network, root_id, s, buf_view(got)[0..hl], now_s(), p) {
                die("the other side is no control plane of this network: ", g_ov_why)
            }
            mut e = buf_drop(got, hl)
            mut e = send_all(s, fd, out)
            mut step = 2
        }
        let m: i64 = 0
        if step == 2 { mut m = ov_msg_len(buf_view(got)) }
        if m > 0 {
            let v: [u8] = buf_view(got)[0..m]
            let t: [u8] = ov_msg_at(v, 1)
            mut e = __os_write(1, t.ptr, t.len)
            mut r = 0
            if ov_msg_kind(v) == OM_ERROR || (t.len >= 6 && cert_is(t[0..6], "error:")) {
                mut r = 1
                if ov_msg_kind(v) == OM_ERROR { mut e = __os_write(1, "\n", 1) }
            }
            mut done = true
        } else {
            let n: i64 = secure_recv(s, fd, got)
            if n == 0 || n == -2 {
                mut done = true
                mut e = say("dfvm-control: the control plane closed the connection (another token, or no admin?)\n")
            } else if n == -1 && (step > 0 || secure_ready(s) == 0) {
                mut e = io_wait_read(fd)
            }
        }
    }
    mut e = net_close(fd)
}

fn usage() {
    let e: i64 = say("usage: dfvm-control root init --dir RDIR --network NAME\n")
    mut e = say("       dfvm-control init --dir CDIR --network NAME\n")
    mut e = say("       dfvm-control root sign --dir RDIR --to CDIR\n")
    mut e = say("       dfvm-control serve --dir CDIR [--host ADDRESS]... [--port N] [--public HOST:PORT] [--life SECONDS]\n")
    mut e = say("       dfvm-control invite NAME ROLES GROUPS [MINUTES] | pending | approve NAME | nodes | status\n")
    mut e = say("                    | set NAME ROLES GROUPS | remove NAME | deny NAME | policy [FILE] | audit [N]\n")
    mut e = say("                    | names [NAME]\n")
    mut e = say("                    [--dir CDIR]: on the machine of the control plane; [--as DIR]: as the node\n")
    mut e = say("                    of DIR (a dfvmd folder) with the role admin, from anywhere\n")
    __os_exit(2)
}

fn main(args: [string]) (r: i32) {
    mut r = 0
    mut g_hosts = view([i64], __malloc(64 * 8), 64)
    mut g_public = lit("")
    let words: [i64] = view([i64], __malloc(64 * 8), 64)
    let nw: i64 = 0
    let network: [u8] = lit("")
    let to: string = ""
    let i: i64 = 1
    while i < args.len {
        let a: [u8] = arg(args, i)
        let has: bool = i + 1 < args.len
        if cert_is(a, "--dir") && has {
            mut g_dir = args[i + 1]
            mut i = i + 1
        } else if cert_is(a, "--network") && has {
            mut network = arg(args, i + 1)
            mut i = i + 1
        } else if cert_is(a, "--to") && has {
            mut to = args[i + 1]
            mut i = i + 1
        } else if cert_is(a, "--host") && has && g_nhosts < 64 {
            mut g_hosts[g_nhosts] = i64(args[i + 1])
            mut g_nhosts = g_nhosts + 1
            mut i = i + 1
        } else if cert_is(a, "--port") && has {
            mut g_port = number(arg(args, i + 1))
            mut i = i + 1
        } else if cert_is(a, "--public") && has {
            mut g_public = arg(args, i + 1)
            mut i = i + 1
        } else if cert_is(a, "--as") && has {
            mut g_as = args[i + 1]
            mut i = i + 1
        } else if cert_is(a, "--life") && has {
            mut g_life = number(arg(args, i + 1))
            mut i = i + 1
        } else if nw < 64 {
            mut words[nw] = i
            mut nw = nw + 1
        }
        mut i = i + 1
    }
    if nw == 0 { usage() }
    if __str_len(g_dir) == 0 {
        let home: string = os_env("HOME")
        if __str_len(home) == 0 { die("there is no HOME; say --dir", "") }
        mut g_dir = path_in(home, ".dfvm-control")
    }
    let w0: [u8] = arg(args, words[0])
    let w1: [u8] = lit("")
    if nw > 1 { mut w1 = arg(args, words[1]) }
    if cert_is(w0, "root") && cert_is(w1, "init") {
        if !cert_name_ok(network) { die("say --network NAME (a-z, 0-9 and -)", "") }
        root_init(g_dir, network)
    } else if cert_is(w0, "root") && cert_is(w1, "sign") {
        if __str_len(to) == 0 { die("say --to CDIR, the folder of the control plane", "") }
        root_sign(g_dir, to)
    } else if cert_is(w0, "init") {
        if !cert_name_ok(network) { die("say --network NAME (a-z, 0-9 and -)", "") }
        control_init(g_dir, network)
    } else if cert_is(w0, "serve") {
        serve_main()
    } else {
        // the words of the command one after the other
        let first: i64 = words[0]
        let ok: bool = true
        for j in 1..nw {
            if words[j] != first + j { mut ok = false }
        }
        if !ok { usage() }
        mut r = admin_cmd(args, first, first + nw)
    }
}
