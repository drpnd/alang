// dfvmd: the store of objects (DAEMON.md, "The store").  One of the files
// that dfvmd.al takes in with import.
//
// The store is a library of the programs on their machine (lib/store.al),
// as their files are: the daemon gives the programs that it runs the
// folder of its user, ~/.alang/store, the one of ALANG_STORE, or --store
// DIR, in ALANG_STORE.  A graph over daemons uses the store on the machine
// that starts it only (SYNTAX.md, "The hosts that a node needs"), so the
// daemon passes no objects between the parts of a graph, and serves none
// to its clients.
//
// The daemon itself keeps the parts of the records of its graphs in the
// store (again.al, "The record in the store"), and a standby fetches them
// from the hub, over the link of the run for objects: an id and a secret
// of 32 random bytes that the hub makes for the run and gives the standby
// with the state.  The standby dials the hub, sends "dfvm-o1\n" and the
// id, makes the encrypted connection of lib/secure.al with the secret in
// the place of the token, and asks
//
//   GET /v1/objects/ID?from=A&to=B  a piece (lib/store.al, "Objects between
//                                   machines"): the groups of 64 KiB that
//                                   hold the bytes A to B - 1 (64 groups at
//                                   most, from the first), with the nodes
//                                   that prove them against ID
//   HEAD /v1/objects/ID             whether the object is here: 200 with
//                                   X-Object-Kind and X-Object-Length, or
//                                   404
//
// kind=tree (or t) in the query says that ID is the id of a tree.  A
// connection that came so may ask for objects only: an id alone opens
// nothing.  The standby checks each piece against the id: the hub is
// trusted no more than any other daemon.
//
// In an overlay network (net.al) the secret of the link is not enough.
// A daemon whose graph came from a node of the network takes such a
// connection only with "dfvm-o2\n" in the place of "dfvm-o1\n": after
// the handshake both sides show their certificates (the hellos of
// lib/overlay.al), and the policy of the network says whether the hub of
// the graph may read objects here (the action fetch).

// What a graph has of the store.
struct OStore {
    gr: *Graph,
    id: Key40,          // the id of the run's link for objects: 32 hex
                        // digits and a zero byte
    key: i64,           // the address of 32 bytes, its secret
    hosts: i64,         // the addresses of the daemons to fetch from (the
                        // hub, on a standby), texts
                        // ("http://192.0.2.7:3386"), 8 bytes each
    nhosts: i64,        // how many (32 at most)
    holder: i64,        // the one that had the last object, or -1
    fetched: i64,       // the bytes of pieces that came for this graph
    expires: i64,       // once the graph has gone from this daemon (gr
                        // is 0): when the link ends (__clock_ns)
    dead: i64,          // 1: the link has ended (the record of a
                        // connection that came for it)
    ov: i64,            // 1: the graph is of nodes of an overlay network:
                        // who comes for its objects shows a certificate
                        // ("dfvm-o2"), and the policy is asked
    hubn: *Cert         // on a standby, with ov: the hub of the graph as
                        // the policy sees it (its name, its roles and its
                        // groups, copies); 0 on the hub
}

// The standby fetches an object, a part of a record of the hub.
struct OFetch {
    gr: *Graph,
    o: StoreObj,
    ga: i64,            // the groups that are asked for
    gb: i64,
    whole: i64,         // 1: the whole object (a tree, or a view of all)
    wake: i64,          // a channel: 1 when it is done
    done: i64,
    err: string,        // why it failed, or 0
    first: i64,         // 1 + the number in hosts of the daemon to ask
                        // first, 0: the one that had the last object
    copy: i64,          // 1: for a part of a record (rec_copier)
    from: i64           // 1 + the number in hosts of the daemon that
                        // gave it, 0: none did
}

let g_obj_dir: i64 = 0      // the folder of the store, a text
let g_oconns: i64 = 0       // connections that came with "dfvm-o1": 16
let g_noconns: i64 = 0      //   bytes each, the descriptor and the OStore
let g_onone: i64 = 0        // the OStore of such a connection whose link
                            //   has ended
let g_ostores: i64 = 0      // every OStore of this daemon, 8 bytes each
let g_nostores: i64 = 0     //   (0: a free place), 1024 at most

// === The folder ===

// The store of the daemon is the folder dir (0: that of the environment).
fn obj_setup(dir: i64) (r: i64) {
    let d: string = ""
    if dir != 0 {
        mut d = dir
    }
    mut r = 1
    match store_open(d) {
        Ok(path) => mut g_obj_dir = i64(path),
        Err(e) => {
            mut r = say("dfvmd: ")
            mut r = say(e)
            mut r = say("\n")
            mut r = 0
        }
    }
}

// The environment of a program that the daemon runs: the folder of the
// store, and what the machine has (needs.al: ALANG_HAS, ALANG_FUSE_RELAY
// on macOS, ALANG_CUDA_RELAY with an NVIDIA GPU).  The address of the
// variables (0 at the end), in memory that stays.
fn obj_env(g: *Graph) (r: i64) {
    let n: i64 = 1
    mut r = __malloc(40)
    __mem_store(r, cat("ALANG_STORE=", g_obj_dir, 0))
    // here, for a run or a part of a graph of this hub (needs.al)
    let here: i64 = 1
    if g != 0 {
        if g.only_part == 1 { mut here = 0 }
    }
    mut n = n + has_env(r + n * 8, here)
    __mem_store(r + n * 8, 0)
}

// Gives back what obj_env gave.
fn obj_env_free(env: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < 4 && __mem_load(env + i * 8) != 0 {
        mut r = cat_free(__mem_load(env + i * 8))
        mut i = i + 1
    }
    mut r = __release(env, 40)
}

// === Requests of the link ===

// The id of an object in the path p from byte i on: 1 when 64 hex digits
// stand there and nothing behind them.
fn obj_id_at(p: [u8], i: i64, id: [u8]) (r: i64) {
    mut r = 0
    if p.len == i + 64 {
        if store_unhex(id, p[i..]) {
            mut r = 1
        }
    }
}

// The query of the request of c (behind the "?"), or an empty slice.
fn obj_query(c: *Http) (q: [u8]) {
    let t: [u8] = http_target(c)
    let p: [u8] = http_path(c)
    mut q = t[p.len..]
    if q.len > 0 {
        mut q = q[1..]
    }
}

// The number of the word name of the query q, or d when it is not there
// or no number.
fn obj_number(q: [u8], name: string, d: i64) (r: i64) {
    let w: i64 = query_find(q, name)
    mut r = d
    if w != 0 {
        let v: i64 = store_num(cs(w))
        if v >= 0 {
            mut r = v
        }
        let e: i64 = cat_free(w)
    }
}

// The kind of the object that the query q names: a tree with kind=tree
// or kind=t.
fn obj_kind(q: [u8]) (r: i64) {
    let w: i64 = query_find(q, "kind")
    mut r = STORE_BLOB
    if w != 0 {
        if __byte_load(w, 0) == 't' {
            mut r = STORE_TREE
        }
        let e: i64 = cat_free(w)
    }
}

// X-Object-Kind and X-Object-Length of an answer, in memory that the
// caller gives back with cat_free.
fn obj_headers(o: StoreObj, size: i64) (r: i64) {
    let b = make(Buf)
    let e: i64 = buf_init(b, 128)
    mut e = buf_str(b, "X-Object-Kind: ")
    if o.kind == STORE_TREE {
        mut e = buf_str(b, "tree")
    } else {
        mut e = buf_str(b, "blob")
    }
    mut e = buf_str(b, "\r\nX-Object-Length: ")
    mut e = buf_num(b, size)
    mut e = buf_str(b, "\r\n")
    mut e = buf_byte(b, 0)
    mut r = cat(buf_ptr(b), 0, 0)
    mut e = buf_free(b)
    free(b)
}

// The object of the id (32 bytes) and kind that is whole in the store of
// this daemon, with the length that the store has for it, or an Err.
fn obj_here(id: [u8], kind: i64) (r: Result<StoreObj, string>) {
    let o: StoreObj = store_by_id(id)?
    if o.kind != kind {
        return Err("the object of this id is of the other kind here (kind=tree for a tree)")
    }
    mut r = Ok(o)
}

// HEAD and GET /v1/objects/ID: whether it is here, and a piece of it.
fn obj_get(c: *Http, id: [u8], head: i64) (r: i64) {
    let q: [u8] = obj_query(c)
    let kind: i64 = obj_kind(q)
    let from: i64 = obj_number(q, "from", 0)
    let to: i64 = obj_number(q, "to", -1)
    mut r = 0
    match obj_here(id, kind) {
        Err(e) => mut r = refuse(c, 404, e),
        Ok(o) => {
            if head == 1 {
                let hs: i64 = obj_headers(o, o.len)
                mut r = http_respond(c, 200, "application/octet-stream", view([u8], "", 0), hs)
                mut r = cat_free(hs)
            } else {
                let ga: i64 = from / B3_GROUP
                let gb: i64 = ga + STORE_PIECE_GROUPS
                if to >= 0 && (to + B3_GROUP - 1) / B3_GROUP < gb {
                    mut gb = (to + B3_GROUP - 1) / B3_GROUP
                }
                if gb <= ga {
                    mut gb = ga + 1
                }
                if kind == STORE_TREE {
                    // a tree comes whole
                    mut ga = 0
                    mut gb = 1 << 40
                }
                match store_piece(o, ga, gb) {
                    Err(e) => mut r = refuse(c, 416, e),
                    Ok(piece) => {
                        let hs: i64 = obj_headers(o, i64(store_word(piece[8..16])))
                        mut r = http_respond(c, 200, "application/octet-stream", piece, hs)
                        mut r = cat_free(hs)
                        free(piece)
                    }
                }
            }
        }
    }
}

// A request of a connection that came with the link of a graph for
// objects: it may read objects while the graph is there, and nothing
// else.  1 when it was such a request and is answered.
fn obj_request(c: *Http, link: i64) (r: i64) {
    let p: [u8] = http_path(c)
    let get: i64 = http_method_is(c, "GET")
    let head: i64 = http_method_is(c, "HEAD")
    let id: [u8] = make([u8], 32)
    // in an overlay network the policy says it for the hub of the graph
    let may_fetch: i64 = obj_may(c, obj_conn(http_fd(c)))
    mut r = 0
    if link == 1 && p.len > 12 {
        if same(p[..12], "/v1/objects/") == 1 {
            mut r = 1
            if obj_id_at(p, 12, id) == 0 {
                let e: i64 = refuse(c, 404, "an object is named by the 64 hex digits of its id")
            } else if may_fetch == 0 {
                let e: i64 = refuse(c, 403, "the policy of the network does not let the hub of this graph read objects here (fetch)")
            } else if get + head == 1 {
                let e: i64 = obj_get(c, id, head)
            } else {
                let e: i64 = refuse(c, 405, "this address does not take this method")
            }
        }
    }
    free(id)
}

// === The link of a graph for objects ===

// The graph g gets its link of the run for objects: on the hub (hub 1) a
// new one, on a standby the one that the hub gives it (obj_follow).
fn obj_new(g: *Graph, hub: i64) (r: *OStore) {
    mut r = __malloc(__size_of(OStore))
    mut r.gr = g
    mut r.key = __malloc(32)
    mut r.hosts = __malloc(32 * 8)
    mut r.holder = -1
    let e: i64 = 0
    // the keys of the link of the run: without random bytes they would
    // be keys that anybody knows
    if hub == 1 {
        if hub_key(i64(&r.id)) == 0 || secure_random(r.key, 32) == 0 {
            mut e = die("the kernel gives no random bytes for the keys of the store", 0, 0)
        }
    }
    mut g.ostore = r
    // into the list of them all, where a link that is over leaves room
    if g_ostores == 0 { mut g_ostores = __malloc(1024 * 8) }
    let now: i64 = __clock_ns()
    let at: i64 = -1
    for k in 0..g_nostores {
        let old: *OStore = __mem_load(g_ostores + k * 8)
        if old != 0 {
            if old.gr == 0 && now > old.expires {
                mut e = obj_drop(old)
            }
        }
        if __mem_load(g_ostores + k * 8) == 0 && at < 0 { mut at = k }
    }
    if at < 0 && g_nostores < 1024 {
        mut at = g_nostores
        mut g_nostores = g_nostores + 1
    }
    if at >= 0 { __mem_store(g_ostores + at * 8, i64(r)) }
}

// The link of st is over: out of the list, its connections may ask for
// nothing any more, and its memory goes back.
fn obj_drop(st: *OStore) (r: i64) {
    mut r = 0
    for k in 0..g_nostores {
        if __mem_load(g_ostores + k * 8) == i64(st) { __mem_store(g_ostores + k * 8, 0) }
    }
    for k in 0..g_noconns {
        if __mem_load(g_oconns + k * 16 + 8) == i64(st) {
            if g_onone == 0 {
                mut g_onone = __malloc(__size_of(OStore))
                let none: *OStore = g_onone
                mut none.dead = 1
            }
            __mem_store(g_oconns + k * 16 + 8, g_onone)
        }
    }
    for k in 0..st.nhosts {
        mut r = cat_free(__mem_load(st.hosts + k * 8))
    }
    mut r = __release(st.hosts, 32 * 8)
    mut r = __release(st.key, 32)
    if st.hubn != 0 {
        free(st.hubn.name)
        free(st.hubn.groups)
        free(st.hubn)
    }
    mut r = __release(i64(st), __size_of(OStore))
}

// The graph of st is that of a hub of the overlay network, the node at
// the other end of the connection c: the daemons of the graph show their
// certificates for its objects, and the policy is asked for that hub.
fn obj_of_node(st: *OStore, c: *Http) (r: i64) {
    let peer: *OvPeer = ovd_peer(c)
    mut r = 0
    if peer != 0 && st.hubn == 0 {
        let n: *Cert = make(Cert)
        mut n.name = make([u8], peer.node.name.len + 1)[..peer.node.name.len]
        mut r = buf_copy(n.name.ptr, peer.node.name.ptr, peer.node.name.len)
        mut n.groups = make([u8], peer.node.groups.len + 1)[..peer.node.groups.len]
        mut r = buf_copy(n.groups.ptr, peer.node.groups.ptr, peer.node.groups.len)
        mut n.roles = peer.node.roles
        mut st.hubn = n
        mut st.ov = 1
        mut r = 1
    }
}

// One more daemon of the graph: its address, a text that is copied.
fn obj_host(st: *OStore, url: i64) (r: i64) {
    mut r = 0
    // each address once
    for k in 0..st.nhosts {
        if same(cs(__mem_load(st.hosts + k * 8)), url) == 1 {
            mut r = 1
        }
    }
    if r == 0 && st.nhosts < 32 {
        __mem_store(st.hosts + st.nhosts * 8, cat(url, 0, 0))
        mut st.nhosts = st.nhosts + 1
    }
}

// The hub: the link of the run for the parts of its records, which a
// standby fetches.
fn obj_plan(g: *Graph) (r: i64) {
    let st: *OStore = obj_new(g, 1)
    mut r = 0
    for i in 0..g.nparts {
        let p: *Part = hub_part(g, i)
        if p.kind == 2 && p.ov_name != 0 && g_ov != 0 {
            mut st.ov = 1
        }
    }
}

// The hub of the graph of st is its first host: at the address that the
// connection c came from, with the port.
fn obj_host_hub(st: *OStore, c: *Http, port: i64) (r: i64) {
    let ip = make(NetIp)
    let text: [u8] = make([u8], 64)
    let b = make(Buf)
    mut r = buf_init(b, 96)
    if net_peer(http_fd(c), ip) >= 0 {
        let k: i64 = net_ip_text(ip, text)
        mut r = buf_str(b, "http://")
        if net_ip_is4(ip) == 1 {
            mut r = buf_add(b, text[..k])
        } else {
            mut r = buf_byte(b, '[')
            mut r = buf_add(b, text[..k])
            mut r = buf_byte(b, ']')
        }
        mut r = buf_byte(b, ':')
        mut r = buf_num(b, port)
        mut r = buf_byte(b, 0)
        mut r = obj_host(st, buf_ptr(b))
    }
    mut r = buf_free(b)
    free(b)
    free(ip)
    free(text)
}

// The link of the run of g for objects, at the end of the state b for a
// standby (standby.al): its id, its secret and the port of this daemon;
// two empty texts and 0 when the graph has none.
fn obj_put_link(g: *Graph, b: *Buf) (r: i64) {
    let st: *OStore = g.ostore
    if st != 0 && g.only_part == 0 {
        let h: *Host = &g_hosts[0]
        let port: i64 = h.port
        if port < 0 {
            mut port = g_port
        }
        mut r = put_bytes(b, view([u8], i64(&st.id), 32))
        // (the state goes to the standby over its encrypted link: the
        // secret of the link in it is no secret of time any more)
        mut r = put_bytes(b, public(view([u8], st.key, 32)))
        mut r = put_word(b, port)
    } else {
        mut r = put_word(b, 0)
        mut r = put_word(b, 0)
        mut r = put_word(b, 0)
    }
}

// On a daemon that follows the graph g: the link of its run for
// objects, with the hub at the other end of the connection c.  The
// parts of the records in the store of the hub come over it (again.al).
fn obj_follow(g: *Graph, c: *Http, id: [u8], key: [u8], port: i64) (r: i64) {
    let st: *OStore = obj_new(g, 0)
    mut r = buf_copy(i64(&st.id), id.ptr, 32)
    __byte_store(i64(&st.id), 32, 0)
    mut r = buf_copy(st.key, key.ptr, 32)
    mut r = obj_host_hub(st, c, port)
    mut r = obj_of_node(st, c)
    // a standby is named with its token.  When it is a node of an
    // overlay network, the hub may be one whose graph wants certificates:
    // it shows its own first, and asks without when the hub takes none
    if g_ov != 0 {
        mut st.ov = 1
    }
}

// The first 40 bytes of a connection for the objects of a graph, at the
// address head: "dfvm-o2\n" when both sides are to show their
// certificates (certs 1), else "dfvm-o1\n", and the id of the link.
fn obj_greet(head: i64, id: i64, certs: i64) (r: i64) {
    if certs == 1 {
        mut r = buf_copy(head, "dfvm-o2\n", 8)
    } else {
        mut r = buf_copy(head, "dfvm-o1\n", 8)
    }
    mut r = buf_copy(head + 8, id, 32)
}

// The hello of this node on the connection s over fd, which it opened:
// 1, or 0 when it did not go out.
fn obj_hello_send(s: i64, fd: i64) (r: i64) {
    let hello: *Buf = cert_buf(16384)
    let at: i64 = 0
    let k: i64 = ov_hello(g_ov, s, 1, hello)
    while at < hello.len && k > 0 {
        mut k = secure_send(s, fd, hello.ptr + at, hello.len - at)
        if k > 0 {
            mut at = at + k
        }
    }
    mut r = 0
    if at == hello.len && at > 0 {
        mut r = 1
    }
    cert_buf_free(hello)
    mut k = secure_push(s, fd)
}

// The hello of the other daemon at the start of b: 1 when it holds (it is
// taken out of b), 0 while it is not whole, -1 when it is none or does
// not hold.
fn obj_hello_take(s: i64, b: *Buf) (r: i64) {
    let h: i64 = ov_hello_len(buf_view(b))
    mut r = 0
    if h < 0 {
        mut r = -1
    } else if h > 0 {
        let peer: *OvPeer = make(OvPeer)
        mut r = -1
        if ov_hello_check(g_ov, s, 1, buf_view(b)[..h], now_s(), peer) {
            mut r = 1
        }
        ov_peer_free(peer)
        let e: i64 = buf_drop(b, h)
    }
}

// 1 when the connection c, which came for the objects of the graph of st,
// may read them.  With certificates the daemon at the other end is a node
// of the network that has shown who it is, and the right is that of the
// hub of the graph: the policy of the network lets that hub read objects
// here (fetch).  The daemons of a graph read with the right of its hub,
// since they run its code; on the hub itself the graph is its own.
fn obj_may(c: *Http, st: *OStore) (r: i64) {
    mut r = 1
    if st.ov == 1 {
        mut r = 0
        if ovd_peer(c) != 0 {
            if st.hubn == 0 {
                mut r = 1
            } else if ov_permits(g_ov, "fetch", st.hubn) {
                mut r = 1
            } else {
                let e: i64 = say("dfvmd: the policy of the network does not let the hub ")
                mut e = __os_write(2, st.hubn.name.ptr, st.hubn.name.len)
                mut e = say(" of a graph read objects here (fetch)\n")
            }
        }
    }
}

// A connection began with "dfvm-o1\n": the store whose link has the id
// behind it (32 bytes), or 0.
fn obj_waiting(p: i64) (r: *OStore) {
    let now: i64 = __clock_ns()
    mut r = 0
    for k in 0..g_nostores {
        let st: *OStore = __mem_load(g_ostores + k * 8)
        if st != 0 {
            if st.gr == 0 && now > st.expires {
                let e: i64 = obj_drop(st)
            } else if __byte_load(i64(&st.id), 0) != 0 && same(view([u8], p + 8, 32), i64(&st.id)) == 1 {
                mut r = st
            }
        }
    }
}

// The connection on fd came for the objects of the graph of st: it may
// ask for them only.
fn obj_conn_add(fd: i64, st: *OStore) (r: i64) {
    if g_oconns == 0 { mut g_oconns = __malloc(4096 * 16) }
    mut r = 0
    let k: i64 = 0
    let free_at: i64 = -1
    while k < g_noconns {
        if __mem_load(g_oconns + k * 16) == fd || __mem_load(g_oconns + k * 16) < 0 { mut free_at = k }
        mut k = k + 1
    }
    if free_at < 0 && g_noconns < 4096 {
        mut free_at = g_noconns
        mut g_noconns = g_noconns + 1
    }
    if free_at >= 0 {
        __mem_store(g_oconns + free_at * 16, fd)
        __mem_store(g_oconns + free_at * 16 + 8, i64(st))
    }
}

// The store of the graph that the connection on fd came for, or 0 for a
// connection of another kind.
fn obj_conn(fd: i64) (r: *OStore) {
    mut r = 0
    for k in 0..g_noconns {
        if __mem_load(g_oconns + k * 16) == fd { mut r = __mem_load(g_oconns + k * 16 + 8) }
    }
}

fn obj_conn_drop(fd: i64) (r: i64) {
    for k in 0..g_noconns {
        if __mem_load(g_oconns + k * 16) == fd { __mem_store(g_oconns + k * 16, -1) }
    }
    mut r = 0
}

// Every coroutine of g has ended: what the graph had of the store goes
// back, and connections of its link may ask for nothing any more.
fn obj_free(g: *Graph) (r: i64) {
    let st: *OStore = g.ostore
    mut r = 0
    if st != 0 {
        mut g.ostore = 0
        mut r = obj_drop(st)
    }
}

// === The standby fetches a part of a record ===

// The groups from a on that the fetch f still needs: the first run of
// them, at most STORE_PIECE_GROUPS long, as (first, behind the last);
// first is -1 when none is missing.  have is the list of the groups that
// are here (one byte each), g the groups of the object.
fn obj_missing(have: [u8], g: i64, ga: i64, gb: i64) (first: i64, last: i64) {
    mut first = -1
    mut last = -1
    let i: i64 = ga
    let end: i64 = gb
    if end > g {
        mut end = g
    }
    while i < end && first < 0 {
        if have[i] != 1 {
            mut first = i
        }
        mut i = i + 1
    }
    if first >= 0 {
        mut last = first + 1
        while last < end && last - first < STORE_PIECE_GROUPS && have[last] != 1 {
            mut last = last + 1
        }
    }
    return
}

// The request for a piece of f's object, into q: the groups a..b, or the
// whole object when b is 0.
fn obj_ask(q: *Buf, f: *OFetch, a: i64, b: i64) (r: i64) {
    let hex: string = store_hex(f.o)
    mut r = buf_clear(q)
    mut r = buf_str(q, "GET /v1/objects/")
    mut r = buf_str(q, hex)
    if f.o.kind == STORE_TREE {
        mut r = buf_str(q, "?kind=tree")
    } else {
        mut r = buf_str(q, "?kind=blob")
    }
    if b > 0 {
        mut r = buf_str(q, "&from=")
        mut r = buf_num(q, a * B3_GROUP)
        mut r = buf_str(q, "&to=")
        mut r = buf_num(q, b * B3_GROUP)
    }
    mut r = buf_str(q, " HTTP/1.1\r\nHost: dfvmd\r\nContent-Length: 0\r\n\r\n")
    str_free(hex)
}

// A piece came for f (the body of an answer): into the store when it
// holds, and have gets its groups.  1 when the fetch has all it needs
// now, 0 when more is needed, -1 when the piece was refused (f.err says
// why).
fn obj_piece_in(f: *OFetch, piece: [u8], have: [u8]) (r: i64) {
    let st: *OStore = f.gr.ostore
    mut r = 0
    match store_take_piece(f.o, piece) {
        Err(e) => {
            mut f.err = e
            mut r = -1
        },
        Ok(whole) => {
            if st != 0 {
                mut st.fetched = st.fetched + piece.len
            }
            if whole {
                mut r = 1
            } else if piece.len >= STORE_PIECE_HEAD {
                let ga: i64 = i64(store_word(piece[16..24]))
                let gb: i64 = i64(store_word(piece[24..32]))
                for i in ga..gb {
                    if i < have.len {
                        mut have[i] = 1
                    }
                }
            }
        }
    }
}

// A standby fetches the object f.o, a part of a record of the hub, into
// the store of its daemon: the groups f.ga to f.gb, or all of it (f.whole),
// from the daemons of st.hosts (the hub), the one that had the last
// object first.  The pieces are checked against the id as they come.
// f.done is 1 and f.wake gets a word at the end; f.err says why it
// failed.
coro obj_fetcher(f: *OFetch) {
    let g: *Graph = f.gr
    let st: *OStore = g.ostore
    let e: i64 = 0
    let hex: string = store_hex(f.o)
    let have: [u8] = make([u8], 0)
    let groups: i64 = 0
    if f.o.kind == STORE_BLOB && f.o.len >= 0 {
        // what is here of an object that is being fetched
        mut groups = blake3_groups(f.o.len)
        mut have = make([u8], groups)
        let here: [u8] = store_have(f.o)
        if here.len == groups {
            for i in 0..groups {
                mut have[i] = here[i]
            }
        }
        if here.len > 0 {
            free(here)
        }
    }
    let b = make(Buf)
    mut e = buf_init(b, 65536)
    let q = make(Buf)
    mut e = buf_init(q, 256)
    let done: i64 = 0
    let turn: i64 = 0
    let refused: i64 = 0
    let barred: i64 = 0     // daemons whose policy is against it
    let plain_for: i64 = -1 // the daemon that is asked again without the
                            // certificates
    // the daemon to ask first: the one that the caller names, else the one
    // that had the last object
    let lead: i64 = f.first - 1
    if lead < 0 || lead >= st.nhosts {
        mut lead = st.holder
    }
    while done == 0 && turn < st.nhosts && g.state < 2 {
        // the daemon that is to be asked first, then the others in turn
        let h: i64 = turn
        if lead >= 0 {
            if turn == 0 {
                mut h = lead
            } else if turn <= lead {
                mut h = turn - 1
            }
        }
        mut turn = turn + 1
        // with the certificate of this node in an overlay network; a
        // daemon that does not take that is asked once more without
        let certs: i64 = st.ov
        if plain_for == h {
            mut certs = 0
            mut plain_for = -1
        }
        let greeted: i64 = 1 - certs
        let ok: i64 = 0
        let fd: i64 = -1
        let s: i64 = 0
        let due: i64 = __clock_ns() + g_read * 1000000000
        let p: *Part = __malloc(__size_of(Part))
        if far_url(p, __mem_load(st.hosts + h * 8)) == 1 {
            mut fd = net_connect(&p.ip, p.port)
        }
        mut e = __release(i64(p), __size_of(Part))
        if fd >= 0 {
            mut e = io_wait_write_until(fd, due)
            if e > 0 && net_connected(fd) >= 0 { mut ok = 1 }
        }
        // (a daemon that cannot be reached is not asked a second time)
        let reached: i64 = ok
        if ok == 1 {
            // the id of the link, then the handshake with its secret
            let head: i64 = __malloc(48)
            mut e = obj_greet(head, i64(&st.id), certs)
            let sent: i64 = net_send(fd, head, 40)
            mut e = __release(head, 48)
            mut s = i64(secure_new(1, view([u8], st.key, 32)))
            if sent != 40 || s == 0 { mut ok = 0 }
        }
        if ok == 1 {
            mut e = buf_clear(b)
            mut e = secure_push(s, fd)
            while ok == 1 && secure_ready(s) == 0 {
                mut e = io_wait_read_until(fd, due)
                if e <= 0 { mut ok = 0 }
                if ok == 1 {
                    mut e = secure_recv(s, fd, b)
                    if e == 0 || e < -1 { mut ok = 0 }
                }
                if secure_refused(s) == 1 { mut ok = 0 }
            }
        }
        if ok == 1 && certs == 1 {
            // the hellos: this node's, then the other one's
            mut ok = obj_hello_send(s, fd)
            let hello: i64 = obj_hello_take(s, b)
            while ok == 1 && hello == 0 {
                mut e = io_wait_read_until(fd, due)
                if e <= 0 {
                    mut ok = 0
                } else {
                    mut e = secure_recv(s, fd, b)
                    if e == 0 || e < -1 { mut ok = 0 }
                    mut hello = obj_hello_take(s, b)
                }
            }
            if hello < 0 { mut ok = 0 }
            if ok == 1 { mut greeted = 1 }
        }
        if greeted == 0 && reached == 1 {
            // no daemon that takes certificates there: once more without
            mut plain_for = h
            mut turn = turn - 1
        }
        // the pieces: the whole object, or the runs of groups that are
        // missing
        let more: i64 = ok
        while more == 1 {
            let a: i64 = 0
            let z: i64 = 0
            if f.whole == 0 || groups > STORE_PIECE_GROUPS {
                let (first, last) = obj_missing(have, groups, f.ga, f.gb)
                mut a = first
                mut z = last
            }
            if a < 0 {
                mut done = 1
                mut more = 0
            } else {
                mut e = obj_ask(q, f, a, z)
                mut e = secure_send(s, fd, buf_ptr(q), buf_len(q))
                mut e = secure_push(s, fd)
                // the answer: a piece of 4 MiB at most; each read may
                // take g_read seconds
                let k: i64 = far_answer(b)
                while k == 0 && more == 1 {
                    mut e = io_wait_read_until(fd, __clock_ns() + g_read * 1000000000)
                    if e <= 0 {
                        mut more = 0
                    } else {
                        mut e = secure_recv(s, fd, b)
                        if e == 0 || e < -1 { mut more = 0 }
                        mut k = far_answer(b)
                    }
                }
                if k == 200 && more == 1 {
                    let got: i64 = obj_piece_in(f, view([u8], buf_ptr(b) + g_ans_at, g_ans_len), have)
                    mut e = buf_drop(b, g_ans_at + g_ans_len)
                    if got == 1 {
                        mut done = 1
                        mut more = 0
                    }
                    if got < 0 {
                        // bytes that do not have the id: not from this one
                        mut refused = 1
                        mut more = 0
                    }
                    if got == 0 && f.whole == 1 && groups <= STORE_PIECE_GROUPS {
                        // a whole object that did not come whole
                        mut more = 0
                    }
                } else {
                    if k == 403 && more == 1 {
                        // the policy of the network is against it
                        mut barred = barred + 1
                    }
                    mut more = 0
                }
            }
        }
        if done == 1 {
            mut st.holder = h
            mut f.from = h + 1
            mut f.err = 0
        }
        if fd >= 0 { mut e = net_close(fd) }
        if s != 0 { mut e = secure_free(s) }
    }
    if done == 0 && (f.err == 0 || refused == 0) {
        if barred > 0 {
            mut f.err = cat("no daemon of the graph gives the object ", hex, ": the policy of the network does not let the hub of this graph read objects there (fetch)")
        } else {
            mut f.err = cat("no daemon of the graph has the object ", hex, " (or none can be reached)")
        }
    }
    str_free(hex)
    if have.len > 0 {
        free(have)
    }
    mut e = buf_free(b)
    mut e = buf_free(q)
    free(b)
    free(q)
    mut f.done = 1
    mut e = __chan_send(f.wake, 1)
    mut e = hub_less(g)
}
