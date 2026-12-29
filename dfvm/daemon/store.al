// dfvmd: the store of objects (DAEMON.md, "The store").  One of the files
// that dfvmd.al takes in with import.
//
// The daemon has the store of its user (lib/store.al): the folder
// ~/.alang/store, the one of ALANG_STORE, or --store DIR.  The programs
// that it runs get that folder in their environment (ALANG_STORE), so the
// daemon and its programs share objects without a request.
//
// Requests, with the token of the daemon:
//
//   HEAD /v1/objects/ID            whether the object is here: 200 with
//                                  X-Object-Kind and X-Object-Length, or 404
//   GET /v1/objects/ID?from=A&to=B a piece (lib/store.al, "Objects between
//                                  machines"): the groups of 64 KiB that
//                                  hold the bytes A to B - 1 (64 groups at
//                                  most, from the first), with the nodes
//                                  that prove them against ID
//   PUT /v1/objects/ID             a piece as the body: checked against ID
//                                  while it comes in, 201 when the object is
//                                  whole here, 202 when groups are missing,
//                                  400 when the bytes do not have that id
//   GET /v1/names/NAME             what a name of the store holds
//   PUT /v1/names/NAME?old=ID&id=ID&kind=K&len=N
//                                  swaps the name, or answers 412 when it
//                                  held another object than old
//   GET, PUT /v1/names/net:NAME    a name of the overlay network, which
//                                  its control plane keeps ("Names of the
//                                  network" below)
//   GET, PUT /v1/memo/CALL         a record of the memo table (memo.al,
//                                  "Records between daemons")
//
// kind=tree (or t) in the query says that ID is the id of a tree.
//
// Between daemons.  A reference crosses hosts as its five numbers, and
// nothing moves when it arrives.  When a node reads an object that is
// not in the store of its machine (view, range, tree_read), lib/store.al
// asks the daemon that runs the part: POST /v1/store/fetch with the key
// of the part, which the daemon gave it in the environment
// (ALANG_STORE_DAEMON, ALANG_STORE_KEY).  The daemon asks the other
// daemons of the graph for the object, one after the other and the one
// that had the last object first, takes the pieces of the groups that are
// asked for, checks each against the id, and writes them into its store;
// then the program maps the file.
//
// The daemons of a graph reach each other's objects by a link that the
// hub makes for the run: an id and a secret of 32 random bytes, which
// every daemon of the graph gets with the request of its part
// (store=ID.SECRET.PORT.URL_URL...: the port of the hub, and the
// addresses of the other daemons in hex).  A daemon that fetches dials
// the other one, sends "dfvm-o1\n" and the id, makes the encrypted
// connection of lib/secure.al with the secret in the place of the token,
// and asks GET /v1/objects/ID.  A connection that came so may ask for
// objects only: an id alone opens nothing.
//
// In an overlay network (net.al) the secret of the link is not enough.
// A daemon whose part came from a node of the network takes such a
// connection only with "dfvm-o2\n" in the place of "dfvm-o1\n": after
// the handshake both sides show their certificates (the hellos of
// lib/overlay.al), and the policy of the network says whether the hub of
// the graph may read objects here (the action fetch): the daemons of a
// graph read with the right of its hub, whose code they run.
//
// A daemon that cannot reach the one that has the object (only the hub
// must reach every daemon of a graph) asks through the hub: a frame J on
// its connection to the hub, with the number of the request, the id, the
// kind, the length and the groups; the hub takes the pieces from its own
// store or fetches them from the other daemons, and passes each on in a
// frame j (the number of the request; then 8 bytes: 0 and a piece, 1 for
// the end, 2 and a text when it failed).  The daemon that asked checks
// the pieces as it checks every piece: the hub is trusted no more than
// any other daemon.
//
// A node may read an object long after the part that made it has ended,
// so on a daemon that runs a part for another one the link outlives the
// part: it ends when the hub says that the graph is over (DELETE
// /v1/store/link on a connection of the link, which the hub makes to
// every daemon of the graph at its end), or when the time that the graph
// may take is over.

// What a graph has of the store.
struct OStore {
    gr: *Graph,
    id: Key40,          // the id of the run's link for objects: 32 hex
                        // digits and a zero byte
    key: i64,           // the address of 32 bytes, its secret
    part: Key40,        // the key that the parts of this daemon show it
    hosts: i64,         // the addresses of the other daemons of the graph,
                        // texts ("http://192.0.2.7:3386"), 8 bytes each
    nhosts: i64,        // how many (32 at most)
    holder: i64,        // the one that had the last object, or -1
    fetched: i64,       // the bytes of pieces that came for this graph
    asked: i64,         // how many times its parts asked
    expires: i64,       // once the graph has gone from this daemon (gr
                        // is 0): when the link ends (__clock_ns)
    dead: i64,          // 1: the link has ended (the record of a
                        // connection that came for it)
    ended: i64,         // 1: the hub has said that the graph is over,
                        // while a part of it was still here
    there: i64,         // on the hub: bit k is 1 when the daemon of
                        // hosts[k] has taken its part, and so the link
    rest: Buf,          // frames from the hub that are not whole yet
    relays: i64,        // the fetches that wait for frames j of the hub:
                        // 16 places of 8 bytes, 0: free
    nreq: i64,          // the number of the last request through the hub
    holds: *OHold,      // on the hub: which daemon has which object
                        // (replicas.al), a table of nholds places of
    nholds: i64,        //   which used are taken
    used: i64,
    hints: i64,         // on the daemon of a part: who has which object,
                        // as the hub said: HINTS places of 48 bytes, the
                        // id, the kind and 1 + the number in hosts
    hub: i64,           // on the daemon of a part: 1 when hosts[0] is
                        // the hub
    ov: i64,            // 1: the graph is of nodes of an overlay network:
                        // who comes for its objects shows a certificate
                        // ("dfvm-o2"), and the policy is asked
    hubn: *Cert         // on the daemon of a part, with ov: the hub of
                        // the graph as the policy sees it (its name, its
                        // roles and its groups, copies); 0 on the hub
}

// What the hub tells the other daemons at the end of a graph: the link
// (its id and its secret, copies) and their addresses.
struct OEnd {
    id: Key40,
    key: i64,
    hosts: i64,
    nhosts: i64,
    ov: i64             // 1: with the certificate of this node ("dfvm-o2")
}

// A part asks for an object.
struct OFetch {
    gr: *Graph,
    o: StoreObj,
    ga: i64,            // the groups that are asked for
    gb: i64,
    whole: i64,         // 1: the whole object (a tree, or a view of all)
    wake: i64,          // a channel: 1 when it is done
    done: i64,
    err: string,        // why it failed, or 0
    relay: *Part,       // on the hub: the part of the daemon that asked
                        // through it, which gets the pieces; else 0
    req: i64,           // the number of the request through the hub
    rgot: Buf,          // what the hub sent for it: 8 bytes of length and
                        // the payload of each frame j
    rwake: i64,         // a channel that wakes the fetch for them
    first: i64,         // 1 + the number in hosts of the daemon to ask
                        // first, 0: the one that the table of the hub or
                        // its word names, else the one that had the last
                        // object
    copy: i64,          // 1: for a copy that the graph wants
                        // (obj_copier, replicas.al), not for a part
    why: i64,           // when it has ended: 1 the object is here; 0 no
                        // daemon of the graph has it; 2 a daemon that may
                        // have it could not be reached; 3 this daemon
                        // could not keep what came
    from: i64           // 1 + the number in hosts of the daemon that
                        // gave it, 0: none did
}

let g_obj_dir: i64 = 0      // the folder of the store, a text
let g_obj_self: i64 = 0     // the address of this daemon for its own
                            // programs, a text ("127.0.0.1:3386")
let g_oconns: i64 = 0       // connections that came with "dfvm-o1": 16
let g_noconns: i64 = 0      //   bytes each, the descriptor and the OStore
let g_onone: i64 = 0        // the OStore of such a connection whose link
                            //   has ended
let g_ostores: i64 = 0      // every OStore of this daemon, 8 bytes each
let g_nostores: i64 = 0     //   (0: a free place), 1024 at most

const OBJ_LINK_DAYS = 7     // how long the link of a graph without a
                            // limit of time stays on a daemon of its parts

// === The folder ===

// The store of the daemon is the folder dir (0: that of the
// environment); the address of this daemon for the programs it runs.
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
    // where a program of this machine finds the daemon: its first
    // address; one that means "every address" is this machine
    let b = make(Buf)
    let e: i64 = buf_init(b, 96)
    let text: [u8] = make([u8], 64)
    let h: *Host = &g_hosts[0]
    let port: i64 = h.port
    if port < 0 {
        mut port = g_port
    }
    let n: i64 = net_ip_text(&h.ip, text)
    let any: i64 = 0
    if same(text[..n], "0.0.0.0") == 1 {
        mut any = 4
    }
    if same(text[..n], "::") == 1 {
        mut any = 6
    }
    if any == 4 {
        mut e = buf_str(b, "127.0.0.1")
    } else if any == 6 {
        mut e = buf_str(b, "[::1]")
    } else if net_ip_is4(&h.ip) == 1 {
        mut e = buf_add(b, text[..n])
    } else {
        mut e = buf_byte(b, '[')
        mut e = buf_add(b, text[..n])
        mut e = buf_byte(b, ']')
    }
    mut e = buf_byte(b, ':')
    mut e = buf_num(b, port)
    mut e = buf_byte(b, 0)
    mut g_obj_self = buf_ptr(b)
}

// The environment of a program that the daemon runs: the folder of the
// store, for a part of the graph g the address of the daemon and the key
// of the part, and what the machine has (needs.al: ALANG_HAS, and
// ALANG_FUSE_RELAY on macOS).  The address of the variables (0 at the
// end), in memory that stays.
fn obj_env(g: *Graph) (r: i64) {
    let n: i64 = 1
    mut r = __malloc(48)
    __mem_store(r, cat("ALANG_STORE=", g_obj_dir, 0))
    if g != 0 {
        let st: *OStore = g.ostore
        if st != 0 {
            __mem_store(r + 8, cat("ALANG_STORE_DAEMON=", g_obj_self, 0))
            __mem_store(r + 16, cat("ALANG_STORE_KEY=", i64(&st.part), 0))
            mut n = 3
        }
    }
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
    while i < 5 && __mem_load(env + i * 8) != 0 {
        mut r = cat_free(__mem_load(env + i * 8))
        mut i = i + 1
    }
    mut r = __release(env, 48)
}

// === Requests ===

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

// PUT /v1/objects/ID: a piece, checked against the id.
fn obj_put(c: *Http, id: [u8]) (r: i64) {
    let q: [u8] = obj_query(c)
    let kind: i64 = obj_kind(q)
    let len: i64 = -1
    if kind == STORE_TREE {
        // the entries of the list; the store does not need them to keep
        // the tree
        mut len = obj_number(q, "len", 0)
    }
    let o: StoreObj = store_obj(id, kind, len)
    let b = http_scratch(c)
    mut r = buf_clear(b)
    match store_take_piece(o, http_body(c)) {
        Err(e) => mut r = refuse(c, 400, e),
        Ok(whole) => {
            if whole {
                mut r = buf_str(b, "{\"whole\":true}")
                mut r = answer(c, 201, b)
            } else {
                mut r = buf_str(b, "{\"whole\":false}")
                mut r = answer(c, 202, b)
            }
        }
    }
}

// The name in the path p behind "/v1/names/", with %XX read, as a new
// string; 0 when it is empty or has a zero byte.
fn obj_name(p: [u8]) (r: string) {
    let out: [u8] = make([u8], p.len + 1)
    let n: i64 = http_unescape(p[10..], out)
    mut r = 0
    if n > 0 {
        let fine: bool = true
        for i in 0..n {
            if out[i] == 0 {
                mut fine = false
            }
        }
        if fine {
            mut r = str_from(out[..n])
        }
    }
    free(out)
}

// {"name":...,"version":N,"kind":...,"id":...,"len":N,"type":...,"time":N}
fn obj_name_json(b: *Buf, name: string, v: StoreName) (r: i64) {
    mut r = buf_str(b, "{\"name\":")
    mut r = json_put_cstr(b, name)
    mut r = buf_str(b, ",\"version\":")
    mut r = buf_num(b, v.version)
    if v.obj.kind == STORE_NONE {
        mut r = buf_str(b, ",\"kind\":\"none\"")
    } else {
        let hex: string = store_hex(v.obj)
        if v.obj.kind == STORE_TREE {
            mut r = buf_str(b, ",\"kind\":\"tree\",\"id\":\"")
        } else {
            mut r = buf_str(b, ",\"kind\":\"blob\",\"id\":\"")
        }
        mut r = buf_str(b, hex)
        mut r = buf_str(b, "\",\"len\":")
        mut r = buf_num(b, v.obj.len)
        str_free(hex)
        if store_typed(v.obj) {
            let th: string = store_hex4(v.obj.t0, v.obj.t1, v.obj.t2, v.obj.t3)
            mut r = buf_str(b, ",\"type\":\"")
            mut r = buf_str(b, th)
            mut r = buf_byte(b, '"')
            str_free(th)
        }
    }
    mut r = buf_str(b, ",\"time\":")
    mut r = buf_num(b, v.time)
    mut r = buf_byte(b, '}')
}

// GET /v1/names/NAME
fn obj_name_get(c: *Http, name: string) (r: i64) {
    let b = http_scratch(c)
    mut r = buf_clear(b)
    match name_get(name) {
        Err(e) => mut r = refuse(c, 500, e),
        Ok(v) => {
            if v.version == 0 || v.obj.kind == STORE_NONE {
                mut r = refuse(c, 404, "the store has no such name")
            } else {
                mut r = obj_name_json(b, name, v)
                mut r = answer(c, 200, b)
            }
        }
    }
}

// The swap of PUT /v1/names/NAME: true when the name moved.
fn obj_name_swap(name: string, q: [u8], now: StoreName) (r: Result<bool, string>) {
    let old: i64 = query_find(q, "old")
    let idw: i64 = query_find(q, "id")
    let id: [u8] = make([u8], 32)
    if old == 0 || idw == 0 {
        return Err("a swap of a name says old=ID (or old=none) and id=ID (or id=none)")
    }
    // what the name must still hold
    let holds: bool = now.version > 0 && now.obj.kind != STORE_NONE
    let fits: bool = false
    if same(cs(old), "none") == 1 {
        mut fits = !holds
    } else if store_unhex(id, cs(old)) && holds {
        let was: StoreObj = store_obj(id, now.obj.kind, 0)
        mut fits = store_same(was, now.obj)
    }
    if !fits {
        return Ok(false)
    }
    let new: StoreObj = store_nothing()
    if same(cs(idw), "none") == 0 {
        if !store_unhex(id, cs(idw)) {
            return Err("id is 64 hex digits, or none")
        }
        mut new = store_obj(id, obj_kind(q), obj_number(q, "len", 0))
        let tw: i64 = query_find(q, "type")
        if tw != 0 {
            if store_unhex(id, cs(tw)) {
                mut new.t0 = store_word(id[0..8])
                mut new.t1 = store_word(id[8..16])
                mut new.t2 = store_word(id[16..24])
                mut new.t3 = store_word(id[24..32])
            }
        }
    }
    free(id)
    mut r = name_swap(name, now, new)
}

// PUT /v1/names/NAME?old=ID&id=ID&kind=K&len=N
fn obj_name_put(c: *Http, name: string) (r: i64) {
    let b = http_scratch(c)
    mut r = buf_clear(b)
    match name_get(name) {
        Err(e) => mut r = refuse(c, 500, e),
        Ok(now) => {
            match obj_name_swap(name, obj_query(c), now) {
                Err(e) => mut r = refuse(c, 400, e),
                Ok(moved) => {
                    if moved {
                        mut r = buf_str(b, "{\"version\":")
                        mut r = buf_num(b, now.version + 1)
                        mut r = buf_byte(b, '}')
                        mut r = answer(c, 200, b)
                    } else {
                        mut r = refuse(c, 412, "the name holds another object than old says")
                    }
                }
            }
        }
    }
}

// A request under /v1/objects/ or /v1/names/ of a client that has the
// token (link 0), or of a connection that came with the link of a graph
// for objects (link 1: it may read objects, say that the graph is over,
// and nothing else).  1 when it was one of them and is answered.
fn obj_request(c: *Http, link: i64) (r: i64) {
    let p: [u8] = http_path(c)
    let get: i64 = http_method_is(c, "GET")
    let head: i64 = http_method_is(c, "HEAD")
    let put: i64 = http_method_is(c, "PUT")
    let id: [u8] = make([u8], 32)
    // what a connection of the link of a graph may read: in an overlay
    // network the policy says it for the hub of the graph
    let may_fetch: i64 = 1
    if link == 1 {
        mut may_fetch = obj_may(c, obj_conn(http_fd(c)))
    }
    mut r = 0
    if link == 1 && same(p, "/v1/store/link") == 1 && http_method_is(c, "DELETE") == 1 {
        // the hub: the graph of this link is over
        let st: *OStore = obj_conn(http_fd(c))
        let b = http_scratch(c)
        let e: i64 = buf_clear(b)
        mut e = buf_str(b, "{\"ended\":true}")
        mut e = answer(c, 200, b)
        // a link whose graph still has a part here ends with the part
        if st.gr == 0 {
            mut e = obj_drop(st)
        } else if st.gr.only_part == 1 {
            mut st.ended = 1
        }
        mut r = 1
    }
    if p.len > 12 {
        if same(p[..12], "/v1/objects/") == 1 {
            mut r = 1
            if obj_id_at(p, 12, id) == 0 {
                let e: i64 = refuse(c, 404, "an object is named by the 64 hex digits of its id")
            } else if may_fetch == 0 {
                let e: i64 = refuse(c, 403, "the policy of the network does not let the hub of this graph read objects here (fetch)")
            } else if get + head == 1 {
                let e: i64 = obj_get(c, id, head)
            } else if put == 1 && link == 0 {
                let e: i64 = obj_put(c, id)
            } else {
                let e: i64 = refuse(c, 405, "this address does not take this method")
            }
        }
    }
    // a record of the memo table (memo.al), for a client with the token
    // or a node that the policy lets (memo)
    if r == 0 && p.len > 9 && link == 0 {
        if same(p[..9], "/v1/memo/") == 1 {
            mut r = 1
            if obj_id_at(p, 9, id) == 0 {
                let e: i64 = refuse(c, 404, "a call is named by the 64 hex digits of its id")
            } else if get == 1 {
                let e: i64 = memo_serve(c, id)
            } else if put == 1 {
                let e: i64 = memo_accept(c, id)
            } else {
                let e: i64 = refuse(c, 405, "this address does not take this method")
            }
        }
    }
    if r == 0 && p.len > 10 && link == 0 {
        if same(p[..10], "/v1/names/") == 1 {
            mut r = 1
            let name: string = obj_name(p)
            if name == 0 {
                let e: i64 = refuse(c, 404, "no such name")
            } else if get == 1 {
                let e: i64 = obj_name_get(c, name)
            } else if put == 1 {
                let e: i64 = obj_name_put(c, name)
            } else {
                let e: i64 = refuse(c, 405, "this address does not take this method")
            }
            if name != 0 {
                str_free(name)
            }
        }
    }
    free(id)
}

// === Names of the network ===
//
//   GET /v1/names/net:NAME    what the name of the network holds: as for
//                             a name of this store, with "by" (the node
//                             that set it); 404 for a name that was never
//                             set, and "kind":"none" for one that was
//                             taken away.  While the control plane is
//                             away: what the name held when this node
//                             read it last, with "stale":true
//   PUT /v1/names/net:NAME?version=N&id=ID&kind=K&len=N
//                             the swap: the name holds the object from
//                             now on when it is still at version N (or
//                             old=ID, old=none, as for a name of this
//                             store).  200 with the new version, 412
//                             when the name has moved since, 403 when
//                             the policy of the network does not let
//                             this node move names (name), 503 while the
//                             control plane is away: ask again
//
// A name of the overlay network of this node (net.al) is kept by the
// control plane; this daemon asks it.  The request is that of a client
// with the token of this daemon, or of a program that the daemon runs as
// a part of a graph, with the key of its part (ALANG_STORE_KEY; name_get
// and name_swap of lib/store.al send it): it asks as this node, and the
// policy is asked for this node.  Another node asks the control plane
// itself.

// 1 when the address p is that of a name of the network.
fn net_name_at(p: [u8]) (r: i64) {
    mut r = 0
    if p.len > 14 {
        if same(p[..14], "/v1/names/net:") == 1 {
            mut r = 1
        }
    }
    if p.len > 16 {
        if same(p[..16], "/v1/names/net%3A") == 1 || same(p[..16], "/v1/names/net%3a") == 1 {
            mut r = 1
        }
    }
}

// The request c for a name of the network: what the control plane is
// asked, or 0 when the answer is ready.
fn net_name_start(c: *Http) (a: *NameAsk) {
    let p: [u8] = http_path(c)
    let q: [u8] = obj_query(c)
    let v: i64 = http_header(c, "authorization")
    let l: *Link = conn_link(c)
    let may: i64 = allowed(c)
    let e: i64 = 0
    mut a = 0
    if may == 0 && v >= 0 && g_http_vlen == 39 {
        // a part of a graph that runs here
        if http_same(buf_ptr(&c.got) + v, 7, "bearer ") == 1 {
            if obj_graph_of(buf_ptr(&c.got) + v + 7, 32) != 0 {
                mut may = 1
            }
        }
    }
    if l != 0 {
        if l.ov != 0 {
            // another node of the network
            mut may = 2
        }
    }
    let name: string = obj_name(p)
    if may == 0 {
        mut e = refuse(c, 401, "the request needs the header Authorization: Bearer TOKEN, with the token of this daemon")
    } else if may == 2 {
        mut e = refuse(c, 403, "a node asks the control plane of the network for a name itself")
    } else if g_ov == 0 {
        mut e = refuse(c, 400, "this daemon is no node of an overlay network (dfvmd join): it has no names of a network")
    } else if name == 0 {
        mut e = refuse(c, 404, "no such name")
    } else if http_method_is(c, "GET") == 1 {
        mut a = ovd_name_ask(str_bytes(name)[4..], 0, view([u8], "", 0), view([u8], "", 0))
    } else {
        // the swap: what the name must still hold, and what it gets
        let ver: i64 = query_find(q, "version")
        let old: i64 = query_find(q, "old")
        let idw: i64 = query_find(q, "id")
        let id: [u8] = make([u8], 32)
        let was = make(Buf)
        let lines = make(Buf)
        mut e = buf_init(was, 80)
        mut e = buf_init(lines, 256)
        let fine: i64 = 1
        if ver != 0 && store_num(cs(ver)) >= 0 {
            mut e = buf_byte(was, 'v')
            mut e = buf_add(was, cs(ver))
        } else if old != 0 {
            if same(cs(old), "none") == 1 || store_unhex(id, cs(old)) {
                mut e = buf_add(was, cs(old))
            } else {
                mut fine = 0
            }
        } else {
            mut fine = 0
        }
        if idw == 0 {
            mut fine = 0
        } else if same(cs(idw), "none") == 1 {
            mut e = buf_str(lines, "none")
        } else if store_unhex(id, cs(idw)) {
            let new: StoreObj = store_obj(id, obj_kind(q), obj_number(q, "len", 0))
            let tw: i64 = query_find(q, "type")
            if tw != 0 {
                if store_unhex(id, cs(tw)) {
                    mut new.t0 = store_word(id[0..8])
                    mut new.t1 = store_word(id[8..16])
                    mut new.t2 = store_word(id[16..24])
                    mut new.t3 = store_word(id[24..32])
                }
                mut e = cat_free(tw)
            }
            store_name_lines(lines, new)
        } else {
            mut fine = 0
        }
        if fine == 0 {
            mut e = refuse(c, 400, "a swap of a name says version=N (or old=ID, old=none) and id=ID (or id=none)")
        } else {
            mut a = ovd_name_ask(str_bytes(name)[4..], 1, buf_view(was), buf_view(lines))
        }
        if ver != 0 { mut e = cat_free(ver) }
        if old != 0 { mut e = cat_free(old) }
        if idw != 0 { mut e = cat_free(idw) }
        mut e = buf_free(was)
        mut e = buf_free(lines)
        free(was)
        free(lines)
        free(id)
    }
    if name != 0 {
        str_free(name)
    }
}

// The answer to the request c, now that the control plane has answered a
// (or has not).
fn net_name_answer(c: *Http, a: *NameAsk) (r: i64) {
    let b = http_scratch(c)
    let name: i64 = cat("net:", a.name, 0)
    let why: string = 0
    mut r = buf_clear(b)
    if a.status == NA_ERROR || a.status == NA_REFUSED {
        mut why = str_from(a.text)
    }
    if a.status == NA_ERROR {
        mut r = refuse(c, 400, why)
    } else if a.status == NA_REFUSED {
        mut r = refuse(c, 403, why)
    } else if a.swap == 0 {
        // a read: what the control plane says, or what it said last
        let text: [u8] = a.text
        let last: [u8] = view([u8], 0, 0)
        let stale: i64 = 0
        if a.status == NA_AWAY {
            mut last = ovd_name_last(a.name)
            mut text = last
            mut stale = 1
        } else {
            mut r = ovd_name_keep(a.name, a.text)
        }
        let v: StoreName = store_name_parse(text)
        if v.version == 0 && stale == 1 {
            mut r = refuse(c, 503, "the control plane of the network is away, and this node has not read the name before")
        } else if v.version == 0 {
            mut r = refuse(c, 404, "the network has no such name")
        } else {
            mut r = obj_name_json(b, name, v)
            // "by" and "stale" before the last brace
            mut b.len = b.len - 1
            if v.by != 0 {
                mut r = buf_str(b, ",\"by\":")
                mut r = json_put_cstr(b, v.by)
            }
            if stale == 1 {
                mut r = buf_str(b, ",\"stale\":true")
            }
            mut r = buf_byte(b, '}')
            mut r = answer(c, 200, b)
        }
        if v.by != 0 {
            str_free(v.by)
        }
        if last.len > 0 {
            mut r = __release(last.ptr, last.len + 1)
        }
    } else if a.status == NA_OK {
        let v: StoreName = store_name_parse(a.text)
        mut r = ovd_name_keep(a.name, a.text)
        mut r = buf_str(b, "{\"version\":")
        mut r = buf_num(b, v.version)
        mut r = buf_byte(b, '}')
        mut r = answer(c, 200, b)
        if v.by != 0 {
            str_free(v.by)
        }
    } else if a.status == NA_AWAY {
        mut r = refuse(c, 503, "the control plane of the network is away: the name has not moved, ask again")
    } else {
        // it has moved since, or was never set: what it holds now
        mut r = ovd_name_keep(a.name, a.text)
        mut r = refuse(c, 412, "the name of the network is not at the version (or does not hold the object) that the swap says")
    }
    if why != 0 {
        str_free(why)
    }
    mut r = cat_free(name)
    mut r = ovd_name_free(a)
}

// === The link of a graph for objects ===

// The graph g gets its part of the store: the key of its parts, and on
// the hub (hub 1) the link of the run.
fn obj_new(g: *Graph, hub: i64) (r: *OStore) {
    mut r = __malloc(__size_of(OStore))
    mut r.gr = g
    mut r.key = __malloc(32)
    mut r.hosts = __malloc(32 * 8)
    mut r.relays = __malloc(16 * 8)
    for k in 0..16 { __mem_store(r.relays + k * 8, 0) }
    mut r.holder = -1
    let e: i64 = buf_init(&r.rest, 4096)
    // the keys of the link of the run: without random bytes they would
    // be keys that anybody knows
    let got: i64 = hub_key(i64(&r.part))
    if hub == 1 {
        if hub_key(i64(&r.id)) == 0 || secure_random(r.key, 32) == 0 { mut got = 0 }
    }
    if got == 0 {
        mut e = die("the kernel gives no random bytes for the keys of the store", 0, 0)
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
    mut r = __release(st.relays, 16 * 8)
    if st.nholds > 0 {
        mut r = __release(st.holds, st.nholds * __size_of(OHold))
    }
    if st.hints != 0 {
        mut r = __release(st.hints, HINTS * 48)
    }
    mut r = buf_free(&st.rest)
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

// The hub: every other daemon of the graph g is a host of its store.
fn obj_plan(g: *Graph) (r: i64) {
    let st: *OStore = obj_new(g, 1)
    mut r = 0
    for i in 0..g.nparts {
        let p: *Part = hub_part(g, i)
        if p.kind == 2 && p.url != 0 {
            mut r = obj_host(st, p.url)
            if p.ov_name != 0 && g_ov != 0 {
                mut st.ov = 1
            }
        }
    }
}

// The hub: the daemon of the part p has taken the part, and with it the
// link of the run.  It is told when the graph is over (obj_free).
fn obj_there(g: *Graph, p: *Part) (r: i64) {
    let st: *OStore = g.ostore
    mut r = 0
    if st != 0 && p.url != 0 {
        for k in 0..st.nhosts {
            if same(cs(__mem_load(st.hosts + k * 8)), p.url) == 1 {
                mut st.there = st.there | (1 << k)
            }
        }
    }
}

// On the hub: 1 when the daemon of the host h of st has the link of the
// run, 0 when a part of the graph is on its way to that daemon (its
// request has no answer yet), -1 when none is.
fn obj_host_there(g: *Graph, st: *OStore, h: i64) (r: i64) {
    mut r = -1
    if (st.there & (1 << h)) != 0 {
        mut r = 1
    } else {
        let url: i64 = __mem_load(st.hosts + h * 8)
        for i in 0..g.nparts {
            let p: *Part = hub_part(g, i)
            if r < 0 && p.kind == 2 && p.url != 0 && (p.bits & (8 | 32)) == 0 {
                if same(cs(p.url), url) == 1 {
                    mut r = 0
                }
            }
        }
    }
}

// &store=ID.SECRET.PORT.URL_URL... of the request of the part p of the
// hub's graph g, into b: the link, the port of the hub, and the other
// daemons.
fn obj_query_for(g: *Graph, p: *Part, b: *Buf) (r: i64) {
    let st: *OStore = g.ostore
    mut r = 0
    if st != 0 {
        let h: *Host = &g_hosts[0]
        let port: i64 = h.port
        if port < 0 {
            mut port = g_port
        }
        mut r = buf_str(b, "&store=")
        mut r = buf_str(b, i64(&st.id))
        mut r = buf_byte(b, '.')
        mut r = direct_hex(b, st.key, 32)
        mut r = buf_byte(b, '.')
        mut r = buf_num(b, port)
        mut r = buf_byte(b, '.')
        let first: i64 = 1
        for k in 0..st.nhosts {
            let url: i64 = __mem_load(st.hosts + k * 8)
            if p.url == 0 || same(cs(url), p.url) == 0 {
                if first == 0 {
                    mut r = buf_byte(b, '_')
                }
                mut first = 0
                mut r = direct_hex(b, url, buf_cstr_len(url))
            }
        }
    }
}

// store=... of the request of a part, for the graph g that runs it on
// this daemon: the link, and the other daemons of the graph, the hub
// first (at the address that its connection c came from).  1, or 0 when
// it makes no sense.
fn obj_take(g: *Graph, c: *Http, q: i64) (r: i64) {
    let s: [u8] = cs(q)
    let st: *OStore = obj_new(g, 0)
    let dots: i64 = __alloca(32)
    let n: i64 = 0
    mut r = 0
    for i in 0..s.len {
        if s[i] == '.' && n < 3 {
            __mem_store(dots + n * 8, i)
            mut n = n + 1
        }
    }
    if n == 3 {
        let d0: i64 = __mem_load(dots)
        let d1: i64 = __mem_load(dots + 8)
        let d2: i64 = __mem_load(dots + 16)
        let port: i64 = number(s[d1 + 1..d2])
        if d0 == 32 && direct_unhex(s[d0 + 1..d1], st.key) == 32 && port > 0 && port < 65536 {
            mut r = 1
            let e: i64 = buf_copy(i64(&st.id), s.ptr, 32)
            __byte_store(i64(&st.id), 32, 0)
            // the hub: where its connection came from, and its port
            mut e = obj_host_hub(st, c, port)
            // a hub that is a node of the overlay network: the daemons
            // of the graph show their certificates for its objects
            mut e = obj_of_node(st, c)
            // the other daemons
            let from: i64 = d2 + 1
            let i: i64 = from
            while i <= s.len {
                if i == s.len || s[i] == '_' {
                    if i > from {
                        let t: i64 = __malloc((i - from) / 2 + 1)
                        let m: i64 = direct_unhex(s[from..i], t)
                        if m > 0 {
                            __byte_store(t, m, 0)
                            mut e = obj_host(st, t)
                        }
                        mut e = __release(t, (i - from) / 2 + 1)
                    }
                    mut from = i + 1
                }
                mut i = i + 1
            }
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
        mut st.hub = 1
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

// Every coroutine of g has ended.  On the hub the graph is over: the
// other daemons are told that the link is, and what the graph had of the
// store goes back.  On a daemon that ran a part for another one, the link
// stays for the daemons that still read what the part made: until the
// hub says so, or the time of the graph is over.
fn obj_free(g: *Graph) (r: i64) {
    let st: *OStore = g.ostore
    mut r = 0
    if st != 0 {
        mut g.ostore = 0
        if g.only_part == 1 && __byte_load(i64(&st.id), 0) != 0 && st.ended == 0 {
            mut st.gr = 0
            let seconds: i64 = g.seconds
            if seconds <= 0 {
                mut seconds = OBJ_LINK_DAYS * 86400
            }
            mut st.expires = __clock_ns() + seconds * 1000000000
        } else {
            if st.there != 0 && g.only_part == 0 {
                // the hub: the daemons that took a part have the link
                let x: *OEnd = __malloc(__size_of(OEnd))
                mut r = buf_copy(i64(&x.id), i64(&st.id), 33)
                mut x.key = __malloc(32)
                mut r = buf_copy(x.key, st.key, 32)
                mut x.hosts = __malloc(32 * 8)
                mut x.nhosts = 0
                mut x.ov = st.ov
                for k in 0..st.nhosts {
                    if (st.there & (1 << k)) != 0 {
                        __mem_store(x.hosts + x.nhosts * 8, cat(__mem_load(st.hosts + k * 8), 0, 0))
                        mut x.nhosts = x.nhosts + 1
                    }
                }
                mut r = spawn(g_q, __coro_create(obj_ender, x))
            }
            mut r = obj_drop(st)
        }
    }
}

// One request on a connection of the link of a graph for objects, and
// its answer (obj_asker).  It holds copies of what it needs: the graph
// may be gone while it waits.
struct OAsk {
    id: Key40,          // the id of the link, and
    key: i64,           //   its secret, 32 bytes of its own
    url: i64,           // the daemon that is asked, a text of its own
    certs: i64,         // 1: with the certificate of this node (a daemon
                        // that does not take that is asked without)
    text: i64,          // the request, a text of its own
    status: i64,        // the status of the answer; 0: there was none
    body: Buf,          // the body of the answer
    wake: i64           // a channel: 1 when it is done
}

// A request for the daemon at url on the link with the id and the secret
// key: text is the request ("GET /v1/memo/... HTTP/1.1\r\n...").  Start
// obj_asker with it, wait for its wake, and give it back with ask_free.
fn ask_new(id: i64, key: i64, url: i64, certs: i64, text: string) (r: *OAsk) {
    mut r = __malloc(__size_of(OAsk))
    let e: i64 = buf_copy(i64(&r.id), id, 33)
    mut r.key = __malloc(32)
    mut e = buf_copy(r.key, key, 32)
    mut r.url = cat(url, 0, 0)
    mut r.certs = certs
    mut r.text = cat(text, 0, 0)
    mut r.wake = __chan_create(1)
    mut e = buf_init(&r.body, 4096)
}

fn ask_free(q: *OAsk) (r: i64) {
    mut r = __release(q.key, 32)
    mut r = cat_free(q.url)
    mut r = cat_free(q.text)
    mut r = __chan_free(q.wake)
    mut r = buf_free(&q.body)
    mut r = __release(i64(q), __size_of(OAsk))
}

// Makes the request q: a connection of the link, the handshake with its
// secret, in an overlay network the certificates of both sides, the
// request and its answer.  Every wait is here, in the coroutine.
coro obj_asker(q: *OAsk) {
    let e: i64 = 0
    let b = make(Buf)
    mut e = buf_init(b, 4096)
    let certs: i64 = q.certs
    let tries: i64 = 0
    while tries < 2 {
        let ok: i64 = 0
        let fd: i64 = -1
        let s: i64 = 0
        let due: i64 = __clock_ns() + g_read * 1000000000
        let p: *Part = __malloc(__size_of(Part))
        if far_url(p, q.url) == 1 {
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
            let head: i64 = __malloc(48)
            mut e = obj_greet(head, i64(&q.id), certs)
            let sent: i64 = net_send(fd, head, 40)
            mut e = __release(head, 48)
            mut s = i64(secure_new(1, view([u8], q.key, 32)))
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
        let greeted: i64 = 1 - certs
        if ok == 1 && certs == 1 {
            // the hellos: this node's, then the other one's
            mut ok = obj_hello_send(s, fd)
            let got: i64 = obj_hello_take(s, b)
            while ok == 1 && got == 0 {
                mut e = io_wait_read_until(fd, due)
                if e <= 0 {
                    mut ok = 0
                } else {
                    mut e = secure_recv(s, fd, b)
                    if e == 0 || e < -1 { mut ok = 0 }
                    mut got = obj_hello_take(s, b)
                }
            }
            if got < 0 { mut ok = 0 }
            mut greeted = ok
        }
        if ok == 1 {
            mut e = secure_send(s, fd, q.text, buf_cstr_len(q.text))
            mut e = secure_push(s, fd)
            let k: i64 = far_answer(b)
            while k == 0 && ok == 1 {
                mut e = io_wait_read_until(fd, due)
                if e <= 0 {
                    mut ok = 0
                } else {
                    mut e = secure_recv(s, fd, b)
                    if e == 0 || e < -1 { mut ok = 0 }
                    mut k = far_answer(b)
                }
            }
            if ok == 1 && k > 0 {
                mut q.status = k
                mut e = buf_bytes(&q.body, buf_ptr(b) + g_ans_at, g_ans_len)
            }
        }
        if fd >= 0 { mut e = net_close(fd) }
        if s != 0 { mut e = secure_free(s) }
        mut tries = tries + 1
        if greeted == 1 || reached == 0 {
            mut tries = 2
        }
        mut certs = 0
    }
    mut e = buf_free(b)
    free(b)
    mut e = __chan_send(q.wake, 1)
}

// The graph of the link x is over: every other daemon of it is told, on
// a connection of the link, so that the link opens nothing any more.  A
// daemon that cannot be reached drops the link when the time of the
// graph is over.
coro obj_ender(x: *OEnd) {
    let e: i64 = 0
    for h in 0..x.nhosts {
        let q: *OAsk = ask_new(i64(&x.id), x.key, __mem_load(x.hosts + h * 8), x.ov, "DELETE /v1/store/link HTTP/1.1\r\nHost: dfvmd\r\nContent-Length: 0\r\n\r\n")
        mut e = spawn(g_q, __coro_create(obj_asker, q))
        mut e = __chan_recv_b(q.wake)
        mut e = ask_free(q)
        mut e = cat_free(__mem_load(x.hosts + h * 8))
    }
    mut e = __release(x.hosts, 32 * 8)
    mut e = __release(x.key, 32)
    mut e = __release(i64(x), __size_of(OEnd))
}

// === A part asks for an object ===

// The graph on this daemon whose parts show the key at the address key
// (n bytes), or 0.
fn obj_graph_of(key: i64, n: i64) (r: *Graph) {
    let g: *Graph = g_graphs
    mut r = 0
    while g != 0 {
        let st: *OStore = g.ostore
        if st != 0 && n == 32 {
            // every byte is compared
            let diff: i64 = 0
            for i in 0..32 {
                mut diff = diff | (__byte_load(key, i) ^ __byte_load(i64(&st.part), i))
            }
            if diff == 0 && __byte_load(i64(&st.part), 0) != 0 {
                mut r = g
            }
        }
        mut g = g.next
    }
}

// POST /v1/store/fetch?id=ID&kind=K&len=N&from=A&to=B of a part, with
// the key of its graph: what is asked for, or 0 when the answer is ready
// (an error, or the bytes are here already).
fn obj_fetch_start(c: *Http) (r: *OFetch) {
    let q: [u8] = obj_query(c)
    let v: i64 = http_header(c, "authorization")
    let g: *Graph = 0
    let e: i64 = 0
    mut r = 0
    if v >= 0 && g_http_vlen == 39 {
        if http_same(buf_ptr(&c.got) + v, 7, "bearer ") == 1 {
            mut g = obj_graph_of(buf_ptr(&c.got) + v + 7, 32)
        }
    }
    let idw: i64 = query_find(q, "id")
    let id: [u8] = make([u8], 32)
    if g == 0 {
        mut e = refuse(c, 401, "no graph of this daemon has a part with this key")
    } else if idw == 0 {
        mut e = refuse(c, 400, "id=ID is missing")
    } else if !store_unhex(id, cs(idw)) {
        mut e = refuse(c, 400, "id is 64 hex digits")
    } else {
        let st: *OStore = g.ostore
        let kind: i64 = obj_kind(q)
        let len: i64 = obj_number(q, "len", -1)
        let from: i64 = obj_number(q, "from", 0)
        let to: i64 = obj_number(q, "to", 0)
        let o: StoreObj = store_obj(id, kind, len)
        mut st.asked = st.asked + 1
        let f: *OFetch = __malloc(__size_of(OFetch))
        mut f.gr = g
        mut f.o = o
        mut f.whole = 0
        if kind == STORE_TREE || to == 0 || len < 0 {
            mut f.whole = 1
            mut f.ga = 0
            mut f.gb = 1 << 40
        } else {
            mut f.ga = from / B3_GROUP
            mut f.gb = (to + B3_GROUP - 1) / B3_GROUP
        }
        let here: bool = store_has(o)
        if !here && f.whole == 0 {
            mut here = store_has_groups(o, f.ga, f.gb)
        }
        if here {
            let b = http_scratch(c)
            mut e = buf_clear(b)
            mut e = buf_str(b, "{\"here\":true}")
            mut e = answer(c, 200, b)
            mut e = __release(i64(f), __size_of(OFetch))
        } else if st.nhosts == 0 {
            mut e = refuse(c, 404, "the object is not in the store of this daemon, and the graph has no other daemon")
            mut e = __release(i64(f), __size_of(OFetch))
        } else {
            mut f.wake = __chan_create(1)
            mut r = f
            mut e = hub_spawn(g, __coro_create(obj_fetcher, f))
        }
    }
    if idw != 0 {
        mut e = cat_free(idw)
    }
    free(id)
}

// The answer to the part, once the fetch is done.
fn obj_fetch_answer(c: *Http, f: *OFetch) (r: i64) {
    let b = http_scratch(c)
    mut r = buf_clear(b)
    if f.err != 0 {
        mut r = refuse(c, 502, f.err)
    } else {
        mut r = buf_str(b, "{\"here\":true}")
        mut r = answer(c, 200, b)
    }
    mut r = __chan_free(f.wake)
    mut r = __release(i64(f), __size_of(OFetch))
}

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

// === Through the hub ===

// The frame J for the fetch f goes to the hub, and f waits for its
// frames j.
fn obj_relay_ask(f: *OFetch) (r: i64) {
    let g: *Graph = f.gr
    let st: *OStore = g.ostore
    let w: *Buf = &g.writer.buf
    let body: i64 = __alloca(64)
    let id: [u8] = view([u8], body, 32)
    mut st.nreq = st.nreq + 1
    mut f.req = st.nreq
    mut r = 0
    for k in 0..16 {
        if r == 0 && __mem_load(st.relays + k * 8) == 0 {
            __mem_store(st.relays + k * 8, i64(f))
            mut r = 1
        }
    }
    store_id_bytes(id, f.o)
    __mem_store(body + 32, f.o.kind)
    __mem_store(body + 40, f.o.len)
    __mem_store(body + 48, f.ga)
    __mem_store(body + 56, f.gb)
    if r == 1 {
        let e: i64 = hub_head(w, 'J', 0, f.req, 64)
        mut e = buf_bytes(w, body, 64)
        mut e = writer_wake(g.writer)
    }
}

// The fetch f waits for the hub no more.
fn obj_relay_done(f: *OFetch) (r: i64) {
    let st: *OStore = f.gr.ostore
    mut r = 0
    for k in 0..16 {
        if __mem_load(st.relays + k * 8) == i64(f) { __mem_store(st.relays + k * 8, 0) }
    }
}

// A frame j of the hub (n bytes at fr) on the daemon of a part: to the
// fetch that waits for it.
fn obj_relay_in(g: *Graph, fr: i64, n: i64) (r: i64) {
    let st: *OStore = g.ostore
    let req: i64 = __mem_load(fr + 8) & 4294967295
    mut r = 0
    if st != 0 && n >= 24 {
        for k in 0..16 {
            let f: *OFetch = __mem_load(st.relays + k * 8)
            if f != 0 {
                if f.req == req {
                    let len: i64 = __alloca(8)
                    __mem_store(len, n - 16)
                    mut r = buf_bytes(&f.rgot, len, 8)
                    mut r = buf_bytes(&f.rgot, fr + 16, n - 16)
                    mut r = __chan_send(f.rwake, 1)
                }
            }
        }
    }
}

// The graph g is over: the fetches that wait for the hub wake up.
fn obj_over(g: *Graph) (r: i64) {
    let st: *OStore = g.ostore
    mut r = 0
    if st != 0 {
        for k in 0..16 {
            let f: *OFetch = __mem_load(st.relays + k * 8)
            if f != 0 {
                mut r = __chan_send(f.rwake, 1)
            }
        }
    }
}

// The hub: the frame J of the part p (n bytes at fr): a fetch of its own,
// whose pieces go to p.
fn obj_relay_start(g: *Graph, p: *Part, fr: i64, n: i64) (r: i64) {
    mut r = 1
    if g.ostore != 0 && n == 16 + 64 && g.state < 2 {
        let f: *OFetch = __malloc(__size_of(OFetch))
        mut f.gr = g
        mut f.o = store_obj(view([u8], fr + 16, 32), __mem_load(fr + 48), __mem_load(fr + 56))
        mut f.ga = __mem_load(fr + 64)
        mut f.gb = __mem_load(fr + 72)
        mut f.whole = 0
        if f.o.kind != STORE_BLOB || f.o.len < 0 || f.gb >= (1 << 39) {
            mut f.whole = 1
        }
        mut f.relay = p
        mut f.req = __mem_load(fr + 8) & 4294967295
        mut r = hub_spawn(g, __coro_create(obj_fetcher, f))
    }
}

// The hub: a frame j for the daemon that asked: the status (0: a piece,
// 1: the end, 2: it failed) and the bytes behind it.
fn obj_relay_out(f: *OFetch, status: i64, bytes: [u8]) (r: i64) {
    let p: *Part = f.relay
    let b: *Buf = part_out(p)
    let st: i64 = __alloca(8)
    __mem_store(st, status)
    mut r = hub_head(b, 'j', 0, f.req, 8 + bytes.len)
    mut r = buf_bytes(b, st, 8)
    mut r = buf_add(b, bytes)
    mut r = part_wake(p)
}

// The hub: a piece for the daemon that asked through it goes on as it
// is (that daemon checks it), and have gets its groups.  1 when that was
// all, 0 when more is needed.
fn obj_relay_piece(f: *OFetch, piece: [u8], have: [u8], groups: i64) (r: i64) {
    let st: *OStore = f.gr.ostore
    mut r = obj_relay_out(f, 0, piece)
    mut r = 0
    if st != 0 {
        mut st.fetched = st.fetched + piece.len
    }
    if piece.len >= STORE_PIECE_HEAD {
        let ga: i64 = i64(store_word(piece[16..24]))
        let gb: i64 = i64(store_word(piece[24..32]))
        for i in ga..gb {
            if i >= 0 && i < have.len {
                mut have[i] = 1
            }
        }
    }
    if f.whole == 1 && groups <= STORE_PIECE_GROUPS {
        mut r = 1
    }
}

// What the hub sent for the fetch f, on the daemon that asked through
// it: 0 while more may come, 1 when the fetch has all it needs, -1 when it
// failed (f.err says why when a piece was refused).
fn obj_relay_take(f: *OFetch, have: [u8], groups: i64) (r: i64) {
    let b: *Buf = &f.rgot
    mut r = 0
    while r == 0 && buf_len(b) >= 16 {
        let n: i64 = __mem_load(buf_ptr(b))
        let status: i64 = __mem_load(buf_ptr(b) + 8)
        if status == 0 {
            let got: i64 = obj_piece_in(f, view([u8], buf_ptr(b) + 16, n - 8), have)
            if got != 0 {
                mut r = got
            }
        } else if status == 1 {
            // the hub has sent all: is it all that was asked for?
            mut r = -1
            if f.whole == 0 || groups > STORE_PIECE_GROUPS {
                let (first, last) = obj_missing(have, groups, f.ga, f.gb)
                if first < 0 {
                    mut r = 1
                }
            }
        } else {
            mut r = -1
        }
        let e: i64 = buf_drop(b, 8 + n)
    }
}

// The fetch of an object for a part: the daemons of the graph one after
// the other, until one has it.  Every wait is here, in the coroutine.
coro obj_fetcher(f: *OFetch) {
    let g: *Graph = f.gr
    let st: *OStore = g.ostore
    let e: i64 = 0
    let hex: string = store_hex(f.o)
    let have: [u8] = make([u8], 0)
    let groups: i64 = 0
    if f.o.kind == STORE_BLOB && f.o.len >= 0 {
        // what is here of an object that is being fetched (for another
        // daemon: nothing of it is kept here)
        mut groups = blake3_groups(f.o.len)
        mut have = make([u8], groups)
        if f.relay == 0 {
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
    }
    let b = make(Buf)
    mut e = buf_init(b, 65536)
    let q = make(Buf)
    mut e = buf_init(q, 256)
    let done: i64 = 0
    let turn: i64 = 0
    let refused: i64 = 0
    let unreached: i64 = 0  // daemons that gave no answer
    let barred: i64 = 0     // daemons whose policy is against it
    let plain_for: i64 = -1 // the daemon that is asked again without the
                            // certificates
    // the daemon to ask first: the one that the caller names, or the
    // table of the hub, or what the hub said (replicas.al); else the one
    // that had the last object
    let lead: i64 = f.first - 1
    if lead < 0 {
        if g.only_part == 1 {
            mut lead = hint_of(st, f.o)
        } else {
            let asker: i64 = 0
            if f.relay != 0 {
                mut asker = hold_store(g, f.relay)
            }
            mut lead = hold_first(g, f.o, asker)
        }
    }
    if lead < 0 || lead >= st.nhosts {
        mut lead = st.holder
    }
    // for a daemon that asked through the hub: from the store of the hub
    // when the object is here, a piece at a time, as fast as it takes them
    if f.relay != 0 && store_has(f.o) {
        let more_here: i64 = 1
        while more_here == 1 {
            let a: i64 = 0
            let z: i64 = 1 << 40
            if f.whole == 0 || groups > STORE_PIECE_GROUPS {
                let (first, last) = obj_missing(have, groups, f.ga, f.gb)
                mut a = first
                mut z = last
            }
            if a < 0 {
                mut done = 1
                mut more_here = 0
            } else {
                match store_piece(f.o, a, z) {
                    Err(why) => mut more_here = 0,
                    Ok(piece) => {
                        if obj_relay_piece(f, piece, have, groups) == 1 {
                            mut done = 1
                            mut more_here = 0
                        }
                        free(piece)
                    }
                }
                while f.relay.writer != 0 && g.state < 2 && writer_left(f.relay.writer) > 8388608 {
                    mut e = io_wait_write_until(f.relay.sock, __clock_ns() + 5000000)
                }
                if g.state == 2 {
                    mut more_here = 0
                }
            }
        }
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
        // On the hub: a daemon has the link of the run only when it has
        // taken its part.  A part that is on its way there (the graph
        // was taken over a moment ago, and a host that starts again
        // reads an object of before at once) is waited for: asked
        // earlier, that daemon would know no such link, and the object
        // that only it has would be said to be nowhere
        if g.only_part == 0 && direct_sleeper() >= 0 {
            let there_by: i64 = __clock_ns() + g_read * 1000000000
            while obj_host_there(g, st, h) == 0 && g.state < 2 && __clock_ns() < there_by {
                mut e = io_wait_read_until(direct_sleeper(), __clock_ns() + 20000000)
            }
        }
        // with the certificate of this node in an overlay network; a
        // daemon that does not take that is asked once more without
        let certs: i64 = st.ov
        if plain_for == h {
            mut certs = 0
            mut plain_for = -1
        }
        let greeted: i64 = 1 - certs
        let said_no: i64 = 0
        let ok: i64 = 0
        let fd: i64 = -1
        let s: i64 = 0
        let due: i64 = __clock_ns() + g_read * 1000000000
        let p: *Part = __malloc(__size_of(Part))
        let ask_it: i64 = 1
        if f.relay != 0 {
            // not the daemon that asks
            if f.relay.url != 0 {
                if same(cs(__mem_load(st.hosts + h * 8)), f.relay.url) == 1 { mut ask_it = 0 }
            }
        }
        if ask_it == 1 && far_url(p, __mem_load(st.hosts + h * 8)) == 1 {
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
        if greeted == 0 && ask_it == 1 && reached == 1 {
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
                    let got: i64 = 0
                    if f.relay != 0 {
                        mut got = obj_relay_piece(f, view([u8], buf_ptr(b) + g_ans_at, g_ans_len), have, groups)
                    } else {
                        mut got = obj_piece_in(f, view([u8], buf_ptr(b) + g_ans_at, g_ans_len), have)
                    }
                    mut e = buf_drop(b, g_ans_at + g_ans_len)
                    while f.relay != 0 && got == 0 && g.state < 2 && f.relay.writer != 0 && writer_left(f.relay.writer) > 8388608 {
                        // no faster than the daemon that asked takes them
                        mut e = io_wait_write_until(f.relay.sock, __clock_ns() + 5000000)
                    }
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
                    // it does not have the object, or the link broke
                    if k > 0 && more == 1 {
                        mut said_no = 1
                    }
                    if k == 403 && more == 1 {
                        // or the policy of the network is against it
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
        } else if ask_it == 1 && said_no == 0 && plain_for != h {
            mut unreached = unreached + 1
        }
        if fd >= 0 { mut e = net_close(fd) }
        if s != 0 { mut e = secure_free(s) }
    }
    // through the hub, when no daemon could be reached from here: only
    // the hub must reach them all
    if done == 0 && refused == 0 && f.relay == 0 && g.only_part == 1 && g.writer != 0 && g.state < 2 {
        mut e = buf_init(&f.rgot, 65536)
        mut f.rwake = __chan_create(4)
        let end: i64 = 0
        if obj_relay_ask(f) == 0 {
            mut end = -1
        }
        while end == 0 {
            mut end = obj_relay_take(f, have, groups)
            if end == 0 {
                if g.state == 2 {
                    mut end = -1
                } else {
                    mut e = __chan_recv_b(f.rwake)
                }
            }
        }
        if end == 1 {
            mut done = 1
            mut f.err = 0
        } else if f.err != 0 {
            mut refused = 1
        }
        mut e = obj_relay_done(f)
        mut e = __chan_free(f.rwake)
        mut e = buf_free(&f.rgot)
    }
    if done == 0 && (f.err == 0 || refused == 0) {
        if barred > 0 {
            mut f.err = cat("no daemon of the graph gives the object ", hex, ": the policy of the network does not let the hub of this graph read objects there (fetch)")
        } else {
            mut f.err = cat("no daemon of the graph has the object ", hex, " (or none can be reached)")
        }
    }
    // how it ended, for a copy (replicas.al)
    mut f.why = 0
    if done == 1 {
        mut f.why = 1
        if f.relay == 0 && f.copy == 0 {
            // a blob that is whole here now: the hub hears it
            mut e = copy_whole(g, f.o)
        }
    } else if refused == 1 {
        mut f.why = 3
    } else if unreached > 0 {
        mut f.why = 2
    }
    str_free(hex)
    if have.len > 0 {
        free(have)
    }
    mut e = buf_free(b)
    mut e = buf_free(q)
    free(b)
    free(q)
    if f.relay != 0 {
        // the daemon that asked hears the end, and nobody waits here
        if done == 1 {
            mut e = obj_relay_out(f, 1, view([u8], "", 0))
        } else {
            mut e = obj_relay_out(f, 2, cs(f.err))
        }
        mut e = __release(i64(f), __size_of(OFetch))
    } else {
        mut f.done = 1
        mut e = __chan_send(f.wake, 1)
    }
    mut e = hub_less(g)
}
