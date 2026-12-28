// net.al: the daemon as a node of an overlay network (a part of dfvmd.al)
//
//   dfvmd join CODE [--dir DIR]          with an invite of dfvm-control
//   dfvmd join --control HOST:PORT --root FINGERPRINT --network NAME
//         --name NAME [--dir DIR]        with the approval of an admin
//   dfvmd --net ...                      the daemon on the network
//
// join makes the key of the node in DIR/net/node.key (it never leaves the
// machine) and gets its certificate from the control plane.  With --net
// the daemon keeps a connection to the control plane (ovd_link): it gets
// the policy, the map and the deny list, and a new certificate before its
// own expires, and it says where it listens, what it has, and every
// program and graph that a node of the network starts here.  Other
// daemons of the network connect with dfvm-n2 (lib/overlay.al) in place
// of the token: link.al checks their hellos, request in dfvmd.al the
// policy, graph.al dials the hosts "net:NAME".
//
// DIR/net has node.key (only its user may read it), node.crt, issuer.crt,
// root.crt, root.id (the fingerprint of the root, in hex), network,
// control (the address of the control plane), and the documents it got
// last: policy.doc, map.doc, deny.doc.

let g_ov: *OvSelf = 0           // this node, 0 without --net
let g_ovd_on: i64 = 0           // --net
let g_ovd_dir: i64 = 0          // DIR/net, a string
let g_ovd_root: [u8]            // the id of the root it trusts
let g_ovd_control: [u8]         // the address of the control plane
let g_ovd_events: *Buf = 0      // lines for the audit log, to send
let g_ovd_up: i64 = 0           // 1 while the link to the control plane is up
let g_ovd_renew_at: i64 = 0     // when a new certificate was asked for last
let g_ovd_sleeper: i64 = -1     // a socket that nothing comes to, to wait on
let g_ovd_s: *Secure = 0        // the link to the control plane, while it is up,
let g_ovd_fd: i64 = -1          //   its socket,
let g_ovd_out: *Buf = 0         //   and what waits to go there
let g_ovd_asks: i64 = 0         // requests for names of the network that wait
                                // for their answers: NAMES_MOST places of
                                // 8 bytes, a *NameAsk or 0
let g_ovd_nask: i64 = 0         // the number of the last one

// === Files ===

// DIR/net/name as a string of its own (cat_free).
fn ovd_path(name: string) (r: i64) {
    mut r = cat(g_ovd_dir, "/", name)
}

fn ovd_read(name: string) (r: [u8]) {
    let path: i64 = ovd_path(name)
    let t: [u8] = read_file(path)
    let e: i64 = cat_free(path)
    // a copy: read_file maps the file, which may change
    mut r = ov_copy(t)
    if t.len > 0 {
        mut e = __os_release(t.ptr, t.len)
    }
}

fn ovd_write(name: string, s: [u8], mode: i64) (r: i64) {
    let path: i64 = ovd_path(name)
    let tmp: i64 = cat(path, ".new", 0)
    let fd: i64 = __os_create(tmp, mode)
    let at: i64 = 0
    let k: i64 = 1
    mut r = 0
    if fd >= 0 {
        while at < s.len && k > 0 {
            mut k = __os_write(fd, s.ptr + at, s.len - at)
            if k > 0 {
                mut at = at + k
            }
        }
        mut k = __os_sync(fd)
        mut k = __os_close(fd)
        if at == s.len && proc_rename(tmp, path) == 0 {
            mut r = 1
        }
    }
    mut k = cat_free(tmp)
    mut k = cat_free(path)
}

fn ovd_trim(s: [u8]) (r: [u8]) {
    mut r = s
    while r.len > 0 && at(r, r.len - 1) <= 32 {
        mut r = r[..r.len - 1]
    }
}

// The node of DIR/net, for --net.
fn ovd_load() (r: i64) {
    mut g_ovd_dir = cat(g_dir, "/net", 0)
    let k: *CertKey = cert_key_load(ovd_read("node.key"))
    if k == 0 {
        mut r = die("--net: no key in ", g_ovd_dir, i64("/node.key: join the network first (dfvmd join CODE)"))
    }
    let network: [u8] = ovd_trim(ovd_read("network"))
    mut g_ov = ov_self_new(network, k)
    mut g_ovd_root = view([u8], __malloc(32), 32)
    if cert_unhex(ovd_trim(ovd_read("root.id")), g_ovd_root) == false {
        mut r = die("--net: no fingerprint of the root in ", g_ovd_dir, i64("/root.id"))
    }
    mut g_ovd_control = ovd_trim(ovd_read("control"))
    if ov_self_set(g_ov, ovd_read("node.crt"), ovd_read("issuer.crt"), ovd_read("root.crt"), g_ovd_root, now_s()) == false {
        mut r = say("dfvmd: --net: ")
        mut r = say(g_ov_why)
        mut r = die(": join the network again (dfvmd join)", 0, 0)
    }
    // the documents it had, also when they have expired: they are what it
    // knows until the control plane sends newer ones
    let docs: [string] = ["policy.doc", "map.doc", "deny.doc"]
    for i in 0..3 {
        let d: [u8] = ovd_read(docs[i])
        if d.len > 0 {
            let ok: bool = ov_take(g_ov, d, 0)
        }
    }
    // a local policy, which only narrows that of the network
    let e: i64 = buf_add(g_ov.local, ovd_read("policy"))
    mut g_ovd_events = cert_buf(1024)
    if g_ovd_relay == 1 && (g_ov.node.roles & ROLE_RELAY) == 0 {
        mut r = die("--relay: the certificate of this node has no role relay", 0, 0)
    }
    mut r = say("dfvmd: the node ")
    mut r = __os_write(2, g_ov.node.name.ptr, g_ov.node.name.len)
    mut r = say(" of the network ")
    mut r = __os_write(2, network.ptr, network.len)
    mut r = say("; its control plane is at ")
    mut r = __os_write(2, g_ovd_control.ptr, g_ovd_control.len)
    mut r = say("\n")
}

fn now_s() (r: i64) {
    mut r = __time_ns() / 1000000000
}

// === Join ===

fn ovd_say_bytes(s: [u8]) (r: i64) {
    mut r = __os_write(2, s.ptr, s.len)
}

// dfvmd join: 0, or the status of the end (1 refused, 3 waits for an
// approval).
fn ovd_join(args: [string]) (r: i64) {
    let inv: *OvInvite = make(OvInvite)
    let code: [u8] = cs("")
    let i: i64 = 2
    let e: i64 = 0
    mut inv.secret = cs("")
    mut inv.network = cs("")
    mut inv.name = cs("")
    mut inv.address = cs("")
    let root_hex: [u8] = cs("")
    while i < args.len {
        let o: [u8] = cs(args[i])
        let v: [u8] = cs("")
        if i + 1 < args.len {
            mut v = cs(args[i + 1])
        }
        if same(o, "--dir") == 1 {
            mut g_dir = i64(args[i + 1])
            mut i = i + 1
        } else if same(o, "--control") == 1 {
            mut inv.address = v
            mut i = i + 1
        } else if same(o, "--root") == 1 {
            mut root_hex = v
            mut i = i + 1
        } else if same(o, "--network") == 1 {
            mut inv.network = v
            mut i = i + 1
        } else if same(o, "--name") == 1 {
            mut inv.name = v
            mut i = i + 1
        } else {
            mut code = o
        }
        mut i = i + 1
    }
    if code.len > 0 {
        if ov_invite_read(code, inv) == false {
            mut e = die("join: not an invite of dfvm-control: ", code.ptr, 0)
        }
    } else {
        mut inv.root_id = view([u8], __malloc(32), 32)
        if cert_unhex(root_hex, inv.root_id) == false || cert_name_ok(inv.network) == false || cert_name_ok(inv.name) == false || inv.address.len == 0 {
            mut e = die("usage: dfvmd join CODE, or dfvmd join --control HOST:PORT --root FINGERPRINT --network NAME --name NAME", 0, 0)
        }
    }
    if g_dir == 0 {
        mut g_dir = default_dir(args)
    }
    mut g_dir = whole_path(g_dir)
    mut e = proc_mkdir(g_dir)
    mut g_ovd_dir = cat(g_dir, "/net", 0)
    mut e = proc_mkdir(g_ovd_dir)
    let k: *CertKey = cert_key_load(ovd_read("node.key"))
    if k == 0 {
        mut k = cert_key_new()
        if k == 0 {
            mut e = die("the kernel gives no random bytes", 0, 0)
        }
        let saved: [u8] = cert_key_save(k)
        if ovd_write("node.key", saved, 384) == 0 {
            mut e = die("cannot write ", g_ovd_dir, i64("/node.key"))
        }
        cert_key_saved_free(saved)
    }
    let fp: *Buf = cert_buf(80)
    mut e = cert_hex(fp, cert_id_view(&k.id))
    mut e = say("dfvmd: the key of this node: ")
    mut e = ovd_say_bytes(buf_view(fp))
    mut e = say("\n")
    let me: *OvSelf = ov_self_new(inv.network, k)
    let ip: *NetIp = make(NetIp)
    let port: i64 = ov_addr_parse(inv.address, ip)
    if port < 0 {
        mut e = die("join: not an address of the control plane: ", inv.address.ptr, 0)
    }
    let fd: i64 = net_connect(ip, port)
    if fd >= 0 {
        mut e = io_wait_write_until(fd, __clock_ns() + 10000000000)
        if e == 0 || net_connected(fd) != 0 {
            mut e = net_close(fd)
            mut fd = -1
        }
    }
    if fd < 0 {
        mut e = die("join: the control plane does not answer at ", inv.address.ptr, 0)
    }
    let s: *Secure = secure_new2(1, me.psk)
    let got: *Buf = cert_buf(16384)
    let out: *Buf = cert_buf(16384)
    let step: i64 = 0       // 0 the handshake, 1 its hello, 2 the answer
    let p: *OvPeer = make(OvPeer)
    let go: bool = true
    let deadline: i64 = __clock_ns() + 30000000000
    mut r = 1
    mut e = secure_push(s, fd)
    while go {
        let n: i64 = secure_recv(s, fd, got)
        if n == 0 || n == -2 {
            mut e = say("dfvmd: join: the control plane ended the connection (another network?)\n")
            mut go = false
        }
        if go && step == 0 && secure_ready(s) == 1 {
            mut step = 1
        }
        if go && step == 1 {
            let h: i64 = ov_hello_len(buf_view(got))
            if h < 0 {
                mut go = false
                mut e = say("dfvmd: join: no control plane answers there\n")
            } else if h > 0 {
                if ov_control_check(inv.network, inv.root_id, s, buf_view(got)[..h], now_s(), p) {
                    mut e = buf_drop(got, h)
                    mut e = ov_join(k, s, inv.name, inv.secret, out)
                    let at2: i64 = 0
                    while at2 < out.len {
                        let w: i64 = secure_send(s, fd, out.ptr + at2, out.len - at2)
                        if w > 0 {
                            mut at2 = at2 + w
                        }
                        if w == -1 {
                            mut w = io_wait_write(fd)
                        }
                        if w == -2 {
                            mut at2 = out.len
                        }
                    }
                    mut step = 2
                } else {
                    mut e = say("dfvmd: join: the other side is not the control plane of the invite: ")
                    mut e = say(g_ov_why)
                    mut e = say("\n")
                    mut go = false
                }
            }
        }
        if go && step == 2 {
            let m: i64 = ov_msg_len(buf_view(got))
            if m != 0 {
                mut go = false
                let v: [u8] = buf_view(got)
                if m > 0 && ov_msg_kind(v[..m]) == OM_CERT {
                    let c: [u8] = ov_msg_at(v[..m], 1)
                    let is: [u8] = ov_msg_at(v[..m], 2)
                    let rt: [u8] = ov_msg_at(v[..m], 3)
                    if ov_self_set(me, c, is, rt, inv.root_id, now_s()) {
                        let idb: *Buf = cert_buf(80)
                        mut e = cert_hex(idb, inv.root_id)
                        mut e = ovd_write("node.crt", c, 420)
                        mut e = e & ovd_write("issuer.crt", is, 420)
                        mut e = e & ovd_write("root.crt", rt, 420)
                        mut e = e & ovd_write("root.id", buf_view(idb), 420)
                        mut e = e & ovd_write("network", inv.network, 420)
                        mut e = e & ovd_write("control", inv.address, 420)
                        cert_buf_free(idb)
                        if e == 0 {
                            mut e = die("cannot write the files of ", g_ovd_dir, 0)
                        }
                        mut e = say("dfvmd: joined the network ")
                        mut e = ovd_say_bytes(inv.network)
                        mut e = say(" as ")
                        mut e = ovd_say_bytes(inv.name)
                        mut e = say(": start the daemon with --net\n")
                        mut r = 0
                    } else {
                        mut e = say("dfvmd: join: the certificate does not hold: ")
                        mut e = say(g_ov_why)
                        mut e = say("\n")
                    }
                } else if m > 0 && ov_msg_kind(v[..m]) == OM_PENDING {
                    mut e = say("dfvmd: join: the node waits: ")
                    mut e = ovd_say_bytes(ov_msg_at(v[..m], 1))
                    mut e = say("; then run dfvmd join again\n")
                    mut r = 3
                } else if m > 0 {
                    mut e = say("dfvmd: join: refused: ")
                    mut e = ovd_say_bytes(ov_msg_at(v[..m], 1))
                    mut e = say("\n")
                }
            }
        }
        if go && n == -1 && (step == 2 || secure_ready(s) == 0) {
            if io_wait_read_until(fd, deadline) == 0 {
                mut e = say("dfvmd: join: no answer in time\n")
                mut go = false
            }
        }
    }
    mut e = net_close(fd)
}

// === The link to the control plane ===

// The lines for the audit log, one at a time: "run ID for NAME".
fn ovd_event(a: string, b: [u8], c: string) (r: i64) {
    mut r = 0
    if g_ov != 0 && g_ovd_events.len < 65536 {
        mut r = buf_str(g_ovd_events, a)
        mut r = buf_add(g_ovd_events, b)
        if c != 0 {
            mut r = buf_str(g_ovd_events, c)
        }
        mut r = buf_byte(g_ovd_events, '\n')
    }
}

// The report: where this daemon listens, and what it has and does.
fn ovd_report(out: *Buf) (r: i64) {
    let start: i64 = ov_msg_begin(out, OM_REPORT)
    let a: *Buf = cert_buf(256)
    let t: *Buf = cert_buf(256)
    for i in 0..g_nhosts {
        let h: *Host = &g_hosts[i]
        if g_ovd_hidden == 0 {
            if i > 0 {
                mut r = buf_byte(a, ',')
            }
            mut r = ov_addr_text(a, &h.ip, h.port)
        }
    }
    mut r = ov_msg_field(out, 1, buf_view(a))
    mut r = buf_num(t, g_port)
    mut r = ov_msg_field(out, 2, buf_view(t))
    mut r = buf_clear(t)
    mut r = buf_num(t, __cpu_count())
    mut r = ov_msg_field(out, 3, buf_view(t))
    mut r = buf_clear(t)
    mut r = buf_str(t, "runs ")
    mut r = buf_num(t, g_nruns)
    mut r = buf_str(t, " of ")
    mut r = buf_num(t, g_max_runs)
    mut r = buf_str(t, ", cpus ")
    mut r = buf_num(t, __cpu_count())
    mut r = ov_msg_field(out, 4, buf_view(t))
    mut r = ov_msg_end(out, start)
    cert_buf_free(a)
    cert_buf_free(t)
}

// A message of the control plane.
fn ovd_take(m: [u8]) (r: i64) {
    let kind: i64 = ov_msg_kind(m)
    mut r = 0
    if kind == OM_DOC {
        let d: [u8] = ov_msg_at(m, 1)
        let before: i64 = g_ov.deny_seq
        if ov_take(g_ov, d, now_s()) {
            let k: i64 = at(d, 11)
            // the kind of the document: its first field
            if k == DOC_POLICY {
                mut r = ovd_write("policy.doc", d, 420)
            } else if k == DOC_MAP {
                mut r = ovd_write("map.doc", d, 420)
            } else if k == DOC_DENY {
                mut r = ovd_write("deny.doc", d, 420)
            }
            if g_ov.deny_seq != before {
                mut r = link_cut_denied()
            }
            if k == DOC_MAP {
                mut r = ovd_relays_sync()
            }
        }
    } else if kind == OM_CERT {
        let c: [u8] = ov_msg_at(m, 1)
        let is: [u8] = ov_msg_at(m, 2)
        let rt: [u8] = ov_msg_at(m, 3)
        if ov_self_set(g_ov, c, is, rt, g_ovd_root, now_s()) {
            mut r = ovd_write("node.crt", c, 420)
            mut r = ovd_write("issuer.crt", is, 420)
            mut r = ovd_write("root.crt", rt, 420)
            mut r = say("dfvmd: a new certificate, until ")
            mut r = say_num(g_ov.node.not_after)
            mut r = say("\n")
        } else {
            mut r = say("dfvmd: the new certificate does not hold: ")
            mut r = say(g_ov_why)
            mut r = say("\n")
        }
    } else if kind == OM_NAMED {
        mut r = ovd_named(m)
    } else if kind == OM_ERROR {
        let t: [u8] = ov_msg_at(m, 1)
        mut r = say("dfvmd: the control plane says: ")
        mut r = ovd_say_bytes(t)
        mut r = say("\n")
    }
}

// === Names of the network ===
//
// A name of the network ("net:NAME" for the programs, lib/store.al) is
// kept by the control plane, which decides its swaps one after the other
// (dfvm/control/control.al).  This node asks it over its link (OM_NAME)
// and gets the answer there (OM_NAMED), for a client with the token of
// this daemon and for the parts of graphs that run here (store.al, "Names
// of the network").  What a name held when it was read last is kept in
// DIR/net/names: while the control plane is away a read gives that, and a
// swap is not made (the program that asked waits and asks again).

const NAMES_MOST = 64       // requests that wait at once
const NAME_WAIT = 10        // seconds that one waits for its answer

const NA_OK = 0             // the name holds what the text says; a swap: it moved
const NA_MOVED = 1          // a swap: the name held something else
const NA_NONE = 2           // the name was never set
const NA_REFUSED = 3        // the policy of the network is against it
const NA_ERROR = 4          // the control plane could not do it
const NA_AWAY = 5           // no answer: the control plane is away

// A request for a name of the network.
struct NameAsk {
    n: i64,             // its number
    wake: i64,          // a channel: the answer is there
    done: i64,
    status: i64,        // NA_...
    text: [u8],         // what the control plane said (a copy)
    at: i64,            // when it was asked (__clock_ns)
    swap: i64,          // 1: a swap
    name: i64           // the name without "net:", a text (cat)
}

// The answer of the request a is there: whoever waits goes on.
fn ovd_name_done(a: *NameAsk, status: i64, text: [u8]) (r: i64) {
    mut a.status = status
    if text.len > 0 {
        mut a.text = ov_copy(text)
    }
    mut a.done = 1
    for k in 0..NAMES_MOST {
        if g_ovd_asks != 0 {
            if __mem_load(g_ovd_asks + k * 8) == i64(a) {
                __mem_store(g_ovd_asks + k * 8, 0)
            }
        }
    }
    mut r = __chan_send(a.wake, 1)
}

// Ask the control plane for the name (without "net:"): to read it, or
// with swap 1 to swap it, old being what it must still hold and lines
// what it gets (OM_NAME of lib/overlay.al).  The request; it is done at
// once, with NA_AWAY, when the link to the control plane is not up.
fn ovd_name_ask(name: [u8], swap: i64, old: [u8], lines: [u8]) (a: *NameAsk) {
    let slot: i64 = -1
    let e: i64 = 0
    mut a = __malloc(__size_of(NameAsk))
    mut a.wake = __chan_create(1)
    mut a.at = __clock_ns()
    mut a.swap = swap
    mut a.status = NA_AWAY
    mut a.text = view([u8], 0, 0)
    let nm: i64 = __malloc(name.len + 1)
    mut e = buf_copy(nm, name.ptr, name.len)
    mut a.name = nm
    if g_ovd_asks == 0 {
        mut g_ovd_asks = __malloc(NAMES_MOST * 8)
    }
    for k in 0..NAMES_MOST {
        if slot < 0 && __mem_load(g_ovd_asks + k * 8) == 0 {
            mut slot = k
        }
    }
    if g_ovd_up == 0 || g_ovd_s == 0 || slot < 0 {
        mut a.done = 1
    } else {
        mut g_ovd_nask = g_ovd_nask + 1
        mut a.n = g_ovd_nask
        __mem_store(g_ovd_asks + slot * 8, a)
        let t: *Buf = cert_buf(32)
        mut e = buf_num(t, a.n)
        let st: i64 = ov_msg_begin(g_ovd_out, OM_NAME)
        mut e = ov_msg_field(g_ovd_out, 1, buf_view(t))
        mut e = ov_msg_field(g_ovd_out, 2, name)
        if swap == 1 {
            mut e = ov_msg_text(g_ovd_out, 3, "swap")
            mut e = ov_msg_field(g_ovd_out, 4, old)
            mut e = ov_msg_field(g_ovd_out, 5, lines)
        } else {
            mut e = ov_msg_text(g_ovd_out, 3, "get")
        }
        mut e = ov_msg_end(g_ovd_out, st)
        cert_buf_free(t)
        // (a link that broke: its coroutine sees it, and says away)
        mut e = ovd_send(g_ovd_s, g_ovd_fd, g_ovd_out)
    }
}

// Give back what ovd_name_ask made.
fn ovd_name_free(a: *NameAsk) (r: i64) {
    mut r = __chan_free(a.wake)
    if a.text.len > 0 {
        mut r = __release(a.text.ptr, a.text.len + 1)
    }
    mut r = cat_free(a.name)
    mut r = __release(i64(a), __size_of(NameAsk))
}

// OM_NAMED of the control plane: the answer to a request.
fn ovd_named(m: [u8]) (r: i64) {
    let n: i64 = number(ov_msg_at(m, 1))
    let st: [u8] = ov_msg_at(m, 2)
    let status: i64 = NA_ERROR
    mut r = 0
    if cert_is(st, "ok") {
        mut status = NA_OK
    } else if cert_is(st, "moved") {
        mut status = NA_MOVED
    } else if cert_is(st, "none") {
        mut status = NA_NONE
    } else if cert_is(st, "refused") {
        mut status = NA_REFUSED
    }
    for k in 0..NAMES_MOST {
        if g_ovd_asks != 0 {
            let a: *NameAsk = __mem_load(g_ovd_asks + k * 8)
            if a != 0 {
                if a.n == n {
                    mut r = ovd_name_done(a, status, ov_msg_at(m, 3))
                }
            }
        }
    }
}

// The requests that have waited NAME_WAIT seconds get no answer any more
// (all of them with all 1, when the link is gone): the control plane is
// away.
fn ovd_names_away(all: i64) (r: i64) {
    let now: i64 = __clock_ns()
    mut r = 0
    for k in 0..NAMES_MOST {
        if g_ovd_asks != 0 {
            let a: *NameAsk = __mem_load(g_ovd_asks + k * 8)
            if a != 0 {
                if all == 1 || now - a.at > NAME_WAIT * 1000000000 {
                    mut r = ovd_name_done(a, NA_AWAY, view([u8], 0, 0))
                }
            }
        }
    }
}

// The file of DIR/net for what the name held last: "names/NAME", with
// NAME as the folder of a name in a store (cat_free).
fn ovd_name_file(name: i64) (r: i64) {
    let p: string = store_name_dir("", name)
    mut r = cat(p + 1, 0, 0)
    str_free(p)
}

// What the name held when the control plane was asked last (a copy, no
// bytes when this node never read it), and the same kept for the next
// time: text as the control plane gave it, no bytes for a name that is
// not set.
fn ovd_name_last(name: i64) (r: [u8]) {
    let f: i64 = ovd_name_file(name)
    mut r = ovd_read(f)
    let e: i64 = cat_free(f)
}

fn ovd_name_keep(name: i64, text: [u8]) (r: i64) {
    let f: i64 = ovd_name_file(name)
    let dir: i64 = ovd_path("names")
    mut r = os_mkdirs(dir)
    mut r = cat_free(dir)
    if text.len == 0 {
        let path: i64 = ovd_path(f)
        mut r = __os_unlink(path)
        mut r = cat_free(path)
    } else {
        mut r = ovd_write(f, text, 420)
    }
    mut r = cat_free(f)
}

// Send what out has over s, as far as the socket takes it; the rest waits
// in s.  0 when the connection is broken.
fn ovd_send(s: *Secure, fd: i64, out: *Buf) (r: i64) {
    let at2: i64 = 0
    let k: i64 = 1
    mut r = 1
    while at2 < out.len && k > 0 {
        mut k = secure_send(s, fd, out.ptr + at2, out.len - at2)
        if k > 0 {
            mut at2 = at2 + k
        }
    }
    if k == -2 {
        mut r = 0
    }
    if k == -1 && at2 < out.len {
        // keep the rest for the next time
        mut k = buf_drop(out, at2)
    } else {
        mut k = buf_clear(out)
    }
}

// The connection to the control plane, again and again.
coro ovd_link(sleeper: i64) (r: stream<i32>) {
    let pause: i64 = 1
    let e: i64 = 0
    let got: *Buf = cert_buf(16384)
    let out: *Buf = cert_buf(16384)
    mut g_ovd_out = out
    while 1 == 1 {
        let ip: *NetIp = make(NetIp)
        let port: i64 = ov_addr_parse(g_ovd_control, ip)
        let fd: i64 = -1
        if port > 0 {
            mut fd = net_connect(ip, port)
        }
        free(ip)
        let s: *Secure = 0
        let go: bool = fd >= 0
        if go {
            mut e = io_wait_write_until(fd, __clock_ns() + 10000000000)
            if e == 0 || net_connected(fd) != 0 {
                mut go = false
            }
        }
        if go {
            mut s = secure_new2(1, g_ov.psk)
            mut e = secure_push(s, fd)
        }
        let step: i64 = 0       // 0 the handshake, 1 its hello, 2 messages
        let p: *OvPeer = make(OvPeer)
        let next: i64 = __clock_ns()
        mut e = buf_clear(got)
        mut e = buf_clear(out)
        while go {
            let n: i64 = secure_recv(s, fd, got)
            if n == 0 || n == -2 {
                mut go = false
            }
            if go && step == 0 && secure_ready(s) == 1 {
                mut e = ov_hello(g_ov, s, 1, out)
                mut step = 1
            }
            if go && step == 1 {
                let h: i64 = ov_hello_len(buf_view(got))
                if h < 0 {
                    mut go = false
                } else if h > 0 {
                    if ov_control_check(g_ov.network, g_ovd_root, s, buf_view(got)[..h], now_s(), p) {
                        mut e = buf_drop(got, h)
                        let st: i64 = ov_msg_begin(out, OM_WATCH)
                        mut e = ov_msg_end(out, st)
                        mut e = ovd_report(out)
                        mut step = 2
                        mut g_ovd_up = 1
                        mut g_ovd_s = s
                        mut g_ovd_fd = fd
                        mut pause = 1
                        mut e = say("dfvmd: connected to the control plane\n")
                    } else {
                        mut e = say("dfvmd: the control plane does not hold: ")
                        mut e = say(g_ov_why)
                        mut e = say("\n")
                        mut go = false
                    }
                }
            }
            while go && step == 2 && ov_msg_len(buf_view(got)) != 0 {
                let m: i64 = ov_msg_len(buf_view(got))
                if m < 0 {
                    mut go = false
                } else {
                    mut e = ovd_take(buf_view(got)[..m])
                    mut e = buf_drop(got, m)
                }
            }
            if go && step == 2 {
                let now: i64 = now_s()
                // a request for a name that got no answer
                mut e = ovd_names_away(0)
                if __clock_ns() >= next {
                    mut e = ovd_report(out)
                    mut next = __clock_ns() + 30000000000
                }
                // the lines for the audit log
                if g_ovd_events.len > 0 {
                    let v: [u8] = buf_view(g_ovd_events)
                    let from: i64 = 0
                    for i in 0..v.len {
                        if v[i] == '\n' {
                            let st: i64 = ov_msg_begin(out, OM_EVENT)
                            mut e = ov_msg_field(out, 1, v[from..i])
                            mut e = ov_msg_end(out, st)
                            mut from = i + 1
                        }
                    }
                    mut e = buf_clear(g_ovd_events)
                }
                // a new certificate when a third of its life is left (and
                // not more often than every sixth of it)
                let c: *Cert = g_ov.node
                let span: i64 = c.not_after - c.not_before
                let every: i64 = span / 6
                if every > 60 {
                    mut every = 60
                }
                if now > c.not_after - span / 3 && now - g_ovd_renew_at > every {
                    mut g_ovd_renew_at = now
                    let st: i64 = ov_msg_begin(out, OM_RENEW)
                    mut e = ov_msg_end(out, st)
                }
            }
            if go && out.len > 0 {
                if ovd_send(s, fd, out) == 0 {
                    mut go = false
                }
            }
            if go {
                let ev: i64 = 1
                if secure_left(s) > 0 {
                    mut ev = 5
                }
                // wake up every 5 seconds for the reports and the lines
                mut e = __io_wait_until(fd, ev, __clock_ns() + 5000000000)
                if secure_left(s) > 0 {
                    mut e = secure_push(s, fd)
                }
            }
        }
        if g_ovd_up == 1 {
            mut e = say("dfvmd: the connection to the control plane is gone\n")
        }
        mut g_ovd_up = 0
        mut g_ovd_s = 0
        mut g_ovd_fd = -1
        mut e = ovd_names_away(1)
        ov_peer_free(p)
        if s != 0 {
            mut e = secure_free(s)
        }
        if fd >= 0 {
            mut e = net_close(fd)
        }
        // try again after 1, 2, 4 and up to 30 seconds
        mut e = io_wait_read_until(sleeper, __clock_ns() + pause * 1000000000)
        mut pause = pause * 2
        if pause > 30 {
            mut pause = 30
        }
    }
    yield 0
}

// Start the link to the control plane, and those to the relays of the
// map it had.
fn ovd_start(q: i64) (r: i64) {
    let pair: i64 = __malloc(16)
    mut r = proc_pair(pair)
    if r >= 0 {
        mut g_ovd_sleeper = proc_pair_fd(pair, 0)
        mut r = spawn(q, __coro_create(ovd_link, proc_pair_fd(pair, 0)))
    }
    mut r = ovd_relays_sync()
}

// The node at the other end of the connection c, when it is one of the
// network that has shown who it is, else 0.
fn ovd_peer(c: *Http) (r: *OvPeer) {
    let l: *Link = conn_link(c)
    mut r = 0
    if l != 0 && l.ov == 2 {
        mut r = l.peer
    }
}

// === Connections of other nodes ===

// What the request of the node of the connection c needs: its action for
// the policy ("run" and the rest), from the kind what of request.  The
// addresses of the store have actions of their own: fetch to read an
// object, store to put one, name for a name, memo for a record of the
// memo table.
fn ovd_action(c: *Http, what: i64) (r: string) {
    let p: [u8] = http_path(c)
    mut r = "run"
    if what == AT_ABOUT || what == AT_RUNS {
        mut r = "status"
    } else if what == AT_STANDBY {
        mut r = "standby"
    } else if what == AT_NONE {
        if p.len > 12 {
            if same(p[..12], "/v1/objects/") == 1 {
                mut r = "fetch"
                if http_method_is(c, "PUT") == 1 {
                    mut r = "store"
                }
            }
        }
        if p.len > 10 {
            if same(p[..10], "/v1/names/") == 1 {
                mut r = "name"
            }
        }
        if p.len > 9 {
            if same(p[..9], "/v1/memo/") == 1 {
                mut r = "memo"
            }
        }
    }
}

// 1 when the request (what, of request in dfvmd.al) of the connection c
// comes from a node of the network that the policy does not let do it;
// the answer is then sent.
fn ovd_refuses(c: *Http, what: i64) (r: i64) {
    let l: *Link = conn_link(c)
    mut r = 0
    if l != 0 && l.ov != 0 && what != AT_RELAY {
        let p: *OvPeer = l.peer
        if l.ov != 2 || p == 0 {
            mut r = 1
        } else if ov_permits(g_ov, ovd_action(c, what), p.node) == false {
            mut r = 1
        }
        if r == 1 {
            let e: i64 = refuse(c, 403, "the policy of the network does not let this node do that here")
        } else if what == AT_PROGRAMS {
            let e2: i64 = ovd_event("a program from ", p.node.name, 0)
        } else if what == AT_PART {
            let e2: i64 = ovd_event("a part of a graph for ", p.node.name, 0)
        } else if what == AT_STANDBY {
            let e2: i64 = ovd_event("the standby of a graph for ", p.node.name, 0)
        }
    }
}

// The hello of this daemon on the connection c of another node, once the
// handshake is done, and then the check of the other's: 0 while it waits,
// 1 when the other has shown who it is, -403 when it has not.
fn ovd_hellos(c: *Http, l: *Link, s: *Secure) (r: i64) {
    let b: *Buf = &c.got
    let e: i64 = 0
    mut r = 0
    if secure_ready(s) == 1 && l.hello_sent == 0 {
        let out: *Buf = cert_buf(16384)
        mut e = ov_hello(g_ov, s, 0, out)
        let at2: i64 = 0
        let k: i64 = 1
        while at2 < out.len && k > 0 {
            mut k = secure_send(s, http_fd(c), out.ptr + at2, out.len - at2)
            if k > 0 {
                mut at2 = at2 + k
            }
        }
        cert_buf_free(out)
        mut l.hello_sent = 1
    }
    let h: i64 = ov_hello_len(buf_view(b))
    if h < 0 {
        mut r = -403
    } else if h > 0 {
        let p: *OvPeer = make(OvPeer)
        if ov_hello_check(g_ov, s, 0, buf_view(b)[..h], now_s(), p) {
            mut l.peer = p
            mut l.ov = 2
            mut r = 1
        } else {
            mut e = say("dfvmd: a node of the network is refused: ")
            mut e = say(g_ov_why)
            mut e = say("\n")
            ov_peer_free(p)
            mut l.ov = 3
            mut r = -403
        }
        mut e = buf_drop(b, h)
        mut c.looked = 0
    }
}

// The hello of the daemon of the part p (an overlay host) over its
// connection s: 1 when it is the node p.ov_name and a worker (and, in a
// group, has the group), 0 while it waits, -1 when not (hub_fail said
// why).
fn ovd_far_hello(p: *Part, s: *Secure) (r: i64) {
    let b: *Buf = &p.got
    let h: i64 = ov_hello_len(buf_view(b))
    let e: i64 = 0
    mut r = 0
    if h < 0 {
        mut r = -1
        mut e = hub_fail(p, 1, p.url, ": no node of the network answers there", 0)
    } else if h > 0 {
        let peer: *OvPeer = make(OvPeer)
        mut r = -1
        if ov_hello_check(g_ov, s, 1, buf_view(b)[..h], now_s(), peer) == false {
            mut e = hub_fail(p, 1, p.url, ": ", g_ov_why)
        } else if cert_same(peer.node.name, cs(p.ov_name)) == false {
            mut e = hub_fail(p, 1, p.url, ": another node answers there", 0)
        } else if (peer.node.roles & ROLE_WORKER) == 0 {
            mut e = hub_fail(p, 1, p.url, ": the node has no role worker", 0)
        } else {
            mut r = 1
        }
        ov_peer_free(peer)
        mut e = buf_drop(b, h)
    }
}

// The URL of the node named name for the hub: "http://" and the first
// address that the map has for it, as a string (cat_free); 0 when it has
// none.  A node without an address but in the map is reached through a
// relay that this node is attached to: its address, and relayed 1.
fn ovd_url(name: [u8]) (r: i64, relayed: i64) {
    mut r = 0
    mut relayed = 0
    if g_ov != 0 {
        let a: [u8] = ov_map_addrs(g_ov, name)
        let w: [[u8]] = view([[u8]], __malloc(8 * 16), 8)
        if a.len == 0 && ov_map_line(g_ov, name, w) == 8 {
            let ra: *NAttach = ovd_relay_any()
            if ra != 0 {
                mut a = ra.addr
                mut relayed = 1
            }
        }
        __release(w.ptr, 8 * 16)
        if a.len > 0 {
            let to: i64 = 0
            while to < a.len && a[to] != ',' {
                mut to = to + 1
            }
            let b: *Buf = cert_buf(64)
            let e: i64 = buf_str(b, "http://")
            mut e = buf_add(b, a[..to])
            mut e = buf_byte(b, 0)
            mut r = cat(buf_ptr(b), 0, 0)
            cert_buf_free(b)
        }
    }
    return
}
