// memo.al: the calls of nodes on groups that say memo (a part of
// dfvmd.al; DAEMON.md, "The store in a graph")
//
// A node @HOST[]/NAME[memo] runs on the hosts of a group, and the hub
// gives each value of the edge that it reads to one of them.  So the hub
// keeps its calls, in the memo table of its own store (lib/store.al), and
// the hosts keep none:
//
// - Before a value goes to a host, the hub looks its call up.  The key is
//   memo_key of the code of the node (the id of the program and the
//   function, as the description of the graph has it, and "[]" behind
//   it: the record has another form than that of a node on one host), the
//   processor when the code computes with floats, the type of the value
//   and its bytes.  A record whose result, and every object that the
//   result names, is in the store of the hub is a hit: what the node sent
//   for the value goes on to its edges, and no host gets the value.
// - When a host has done a value (the frame V; with references, when
//   their copies are there, replicas.al), the hub keeps the record: the
//   count of the results, 8 bytes, and the results as in the frame.  A
//   function that gives a Result and sent an Err is not kept.
//
// The processor.  The hub has that of each host of the group: the header
// X-Processor of the answer to the request of a part, and
// store_processor for a part of its own.  A value is looked up with the
// processor of every host of the group that is known, since each of them
// may do it, and a record is kept with that of the host that did it.
//
// For a standby both are events (M): a hit, with what the call gave, and
// that a value was not done before.  The value in the queue bears the
// second (Q_LOOKED), and goes to a host only then: so the standby gives
// out the same values as the hub.

// A node on a group that says memo.
struct HMemo {
    edge: i64,          // the edge that it reads
    group: i64,         // its group
    code: i64,          // the name of its code, a text
    floats: i64,        // 1: the processor is a part of the key
    err: i64,           // 1 + the edge that gets the Err of its function,
                        // or 0
    vtype: i64,         // the type of the values that it reads, a text;
                        // 0: the hub does not keep its calls (another
                        // node reads the edge, too)
    name: i64,          // the name of the node, a text
    hits: i64,          // the values that were done before
    misses: i64         // the values that hosts did
}

const MEMO_NODES = 1024     // the most such nodes of a graph

// The node o of the description d is on the group and says memo: it
// reads the edge reads.
fn memo_node(g: *Graph, d: [u8], tape: [i64], o: i64, group: i64, reads: i64) (r: i64) {
    mut r = 0
    if g.memos == 0 {
        mut g.memos = __malloc(MEMO_NODES * __size_of(HMemo))
    }
    if g.nmemos < MEMO_NODES && i64(g.memos) > 0 {
        let m: *HMemo = &g.memos[g.nmemos]
        let code: i64 = hub_string(d, tape, json_member(d, tape, o, "memo"))
        let writes: i64 = json_member(d, tape, o, "writes")
        mut m.edge = reads
        mut m.group = group
        mut m.code = cat(code, "[]", 0)
        mut r = cat_free(code)
        mut m.floats = json_bool(tape, json_member(d, tape, o, "floats"))
        mut m.err = 0
        if json_bool(tape, json_member(d, tape, o, "err")) == 1 && json_count(tape, writes) == 2 {
            mut m.err = 1 + json_int(d, tape, json_item(tape, writes, 1))
        }
        mut m.name = hub_string(d, tape, json_member(d, tape, o, "name"))
        mut m.vtype = 0
        mut g.nmemos = g.nmemos + 1
        mut r = 1
    }
}

// The edges of the nodes that say memo, once the description d is read:
// the hub keeps the calls of a node that reads its edge alone.
fn memo_edges(g: *Graph, d: [u8], tape: [i64]) (r: i64) {
    let nodes: i64 = json_member(d, tape, 0, "nodes")
    let edges: i64 = json_member(d, tape, 0, "edges")
    mut r = 0
    for k in 0..g.nmemos {
        let m: *HMemo = &g.memos[k]
        let readers: i64 = 0
        for i in 0..json_count(tape, nodes) {
            let list: i64 = json_member(d, tape, json_item(tape, nodes, i), "reads")
            for j in 0..json_count(tape, list) {
                if json_int(d, tape, json_item(tape, list, j)) == m.edge {
                    mut readers = readers + 1
                }
            }
        }
        if readers == 1 && m.edge >= 0 && m.edge < g.nedges {
            let o: i64 = json_item(tape, edges, m.edge)
            let ty: i64 = json_member(d, tape, o, "of")
            if ty < 0 {
                mut ty = json_member(d, tape, o, "type")
            }
            mut m.vtype = hub_string(d, tape, ty)
            let x: *Edge = edge_of(g, m.edge)
            mut x.memo = k + 1
        }
    }
}

// Give back what memo_node made.
fn memo_free_all(g: *Graph) (r: i64) {
    mut r = 0
    for k in 0..g.nmemos {
        let m: *HMemo = &g.memos[k]
        mut r = cat_free(m.code)
        mut r = cat_free(m.name)
        if m.vtype != 0 {
            mut r = cat_free(m.vtype)
        }
    }
    if g.memos != 0 {
        mut r = __release(g.memos, MEMO_NODES * __size_of(HMemo))
    }
    mut g.nmemos = 0
}

// The processor of the machine of the part p, a text, or 0 when the hub
// does not know it.
fn part_cpu(p: *Part) (r: i64) {
    if p.cpu == 0 && p.kind == 1 {
        mut p.cpu = cat(store_processor(), 0, 0)
    }
    mut r = p.cpu
}

// 1 when the node m writes the edge to.
fn memo_writes(g: *Graph, m: *HMemo, to: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < g.ndeps && r == 0 {
        let d: *Dep = &g.deps[i]
        if d.group == m.group && d.reads == m.edge && d.writes == to {
            mut r = 1
        }
        mut i = i + 1
    }
}

// 1 when s is what the hub keeps of a call of the node m: the count of
// the results, and each a value of an edge that the node writes.
fn memo_fits(g: *Graph, m: *HMemo, s: [u8]) (r: i64) {
    let at: i64 = 8
    let k: i64 = 0
    let count: i64 = 0
    mut r = 0
    if s.len >= 8 {
        mut count = __mem_load(s.ptr)
        if count >= 0 && count <= 1048576 {
            mut r = 1
        }
    }
    while k < count && r == 1 {
        mut r = 0
        if at + 16 <= s.len {
            let to: i64 = __mem_load(s.ptr + at)
            if to >= 0 && to < g.nedges {
                if memo_writes(g, m, to) == 1 {
                    let n: i64 = result_len(edge_of(g, to), s.ptr + at + 8, s.ptr + s.len)
                    if n > 0 {
                        mut at = at + 8 + n
                        mut r = 1
                    }
                }
            }
        }
        mut k = k + 1
    }
    if r == 1 && at != s.len {
        mut r = 0
    }
}

// The objects that a record names are in the store of this daemon: the
// table of the hub notes it (replicas.al).
fn memo_holds(g: *Graph, refs: [StoreObj]) (r: i64) {
    let w: *OHold = __alloca(__size_of(OHold))
    mut r = 0
    if g.ostore != 0 {
        for o in refs {
            mut r = hold_of(w, o)
            let a: *OHold = hold_make(g.ostore, w)
            if a != 0 {
                mut a.sure = a.sure | 1
            }
        }
    }
    mut r = 0
}

// The call of the node m with the value of n bytes at v, on the processor
// at ("" when it does not count): what the node sent for it, to the end of
// out, and 1; 0 when the store of this daemon has no record of it that
// holds.
fn memo_try(g: *Graph, m: *HMemo, at: string, v: i64, n: i64, out: *Buf) (r: i64) {
    let key: StoreObj = memo_key(m.code, at, m.vtype, v, n)
    mut r = 0
    if let Ok(rec) = memo_get(key) {
        // the bytes of the result: in the record, or a blob of the store
        if rec.data.len > 0 {
            mut r = memo_fits(g, m, rec.data)
            if r == 1 {
                let e: i64 = buf_add(out, rec.data)
            }
        } else {
            if let Ok(addr) = store_view_bytes(rec.result, 0, rec.result.len) {
                let s: [u8] = view([u8], addr, rec.result.len)
                mut r = memo_fits(g, m, s)
                if r == 1 {
                    let e: i64 = buf_add(out, s)
                }
                store_unmap(rec.result)
            }
        }
        if r == 1 {
            let e: i64 = memo_holds(g, rec.refs)
        }
        memo_free(rec)
    }
}

// The value at the front of the queue of the edge of the node m: what
// the node sent for it when it was done before, into out, and 1; else 0.
fn memo_find(g: *Graph, m: *HMemo, out: *Buf) (r: i64) {
    let x: *Edge = edge_of(g, m.edge)
    let a: i64 = buf_ptr(&x.queue) + x.gone
    let n: i64 = 8
    let i: i64 = 0
    mut r = 0
    if x.msgs == 1 {
        mut n = __mem_load(a) & 4294967295
    }
    if m.floats == 0 {
        mut r = memo_try(g, m, "", a + 8, n, out)
    }
    while i < g.nparts && r == 0 && m.floats == 1 {
        let p: *Part = hub_part(g, i)
        if p.group == m.group {
            let cpu: i64 = part_cpu(p)
            if cpu != 0 {
                // each processor once
                let had: i64 = 0
                for k in 0..i {
                    let q: *Part = hub_part(g, k)
                    if q.group == m.group && q.cpu != 0 {
                        if same(cs(q.cpu), cpu) == 1 {
                            mut had = 1
                        }
                    }
                }
                if had == 0 {
                    mut r = memo_try(g, m, cpu, a + 8, n, out)
                }
            }
        }
        mut i = i + 1
    }
}

// The values that wait for nodes that say memo are looked up, each an
// event (M): one that was done before gives what it gave then, and is
// gone; the first one that was not waits for a host.
fn memo_look(g: *Graph) (r: i64) {
    let out: *Buf = __alloca(32)
    let e: i64 = buf_init(out, 4096)
    mut r = 0
    for k in 0..g.nmemos {
        let m: *HMemo = &g.memos[k]
        let go: i64 = 1
        if m.vtype == 0 {
            mut go = 0
        }
        while go == 1 && g.state == 1 {
            let x: *Edge = edge_of(g, m.edge)
            mut go = 0
            if x.count > 0 && x.unread == 0 {
                if (__mem_load(buf_ptr(&x.queue) + x.gone) & Q_LOOKED) == 0 {
                    mut e = buf_clear(out)
                    let hit: i64 = memo_find(g, m, out)
                    if hit == 1 && hub_room(g, m.group, m.edge) == 0 {
                        // no room for what it gave: the edge is looked at
                        // again when there is (hub_edge_now)
                        mut hit = -1
                    }
                    if hit == 0 {
                        mut e = buf_clear(out)
                    }
                    if hit >= 0 {
                        mut e = memo_event(g, m.edge, buf_view(out))
                    }
                    if hit == 1 {
                        mut m.hits = m.hits + 1
                        mut go = 1
                    }
                }
            }
        }
    }
    mut e = buf_free(out)
}

// The event M, on the hub and on a standby that follows it.
fn memo_event(g: *Graph, e: i64, s: [u8]) (r: i64) {
    let top: i64 = event_begin(g, 'M', 0, e, s)
    mut r = memo_step(g, e, s)
    mut r = event_end(g, top)
}

// The steps of the event M for the first value in the queue of the edge
// e: without s it was not done before, and a host gets it; with s it
// was, and s is what the node sent for it then: that goes on, and the
// value is gone.
fn memo_step(g: *Graph, e: i64, s: [u8]) (r: i64) {
    let at: i64 = 8
    let k: i64 = 0
    let last: i64 = -1
    mut r = 0
    if e >= 0 && e < g.nedges {
        let x: *Edge = edge_of(g, e)
        if x.count > 0 {
            let a: i64 = buf_ptr(&x.queue) + x.gone
            if s.len < 8 {
                __mem_store(a, __mem_load(a) | Q_LOOKED)
            } else {
                let count: i64 = __mem_load(s.ptr)
                let len: i64 = 8
                if x.msgs == 1 {
                    mut len = ((__mem_load(a) & 4294967295) + 7) / 8 * 8
                }
                mut r = hub_pop(g, e, 0)
                mut x.nvalues = x.nvalues + 1
                mut x.nbytes = x.nbytes + len
                while k < count && at + 16 <= s.len {
                    let to: i64 = __mem_load(s.ptr + at)
                    let n: i64 = -1
                    if to >= 0 && to < g.nedges {
                        mut n = result_len(edge_of(g, to), s.ptr + at + 8, s.ptr + s.len)
                    }
                    if n < 0 {
                        mut k = count
                    } else {
                        if to != last && last >= 0 {
                            mut r = hub_edge(g, last)
                        }
                        mut last = to
                        if edge_of(g, to).unread == 0 {
                            mut r = hub_values(g, to, 255, s[at + 8..at + 8 + n], 1)
                        }
                        mut at = at + 8 + n
                    }
                    mut k = k + 1
                }
                if last >= 0 {
                    mut r = hub_edge(g, last)
                }
            }
            mut r = hub_edge(g, e)
        }
    }
}

// The objects that the count results in s name, into out as far as it
// has room: how many there are.
fn memo_objs(g: *Graph, s: [u8], count: i64, out: [StoreObj]) (n: i64) {
    let o: *OHold = __alloca(__size_of(OHold))
    let at: i64 = 8
    let k: i64 = 0
    mut n = 0
    while k < count && at + 16 <= s.len {
        let to: i64 = __mem_load(s.ptr + at)
        let x: *Edge = edge_of(g, to)
        let size: i64 = result_len(x, s.ptr + at + 8, s.ptr + s.len)
        if x.nrefs > 0 && x.msgs == 1 && size > 0 {
            let len: i64 = __mem_load(s.ptr + at + 8) & 4294967295
            for i in 0..x.nrefs {
                if ref_at(x, i, s.ptr + at + 16, len, o) == 1 {
                    if n < out.len {
                        mut out[n] = hold_obj(o)
                    }
                    mut n = n + 1
                }
            }
        }
        mut at = at + 8 + size
        mut k = k + 1
    }
}

// The part p has done the value of the item it of its work on the edge
// e, which a node that says memo reads, with the count results in s (the
// payload of its frame V): the record of the call.
fn memo_keep(g: *Graph, p: *Part, e: i64, it: i64, s: [u8], count: i64) (r: i64) {
    let x: *Edge = edge_of(g, e)
    let m: *HMemo = &g.memos[x.memo - 1]
    let n: i64 = 8
    let at: string = ""
    let keep: i64 = 1
    let w: i64 = __alloca(16)
    let k: i64 = 0
    let pos: i64 = 8
    mut r = 0
    if x.msgs == 1 {
        mut n = __mem_load(it + WK_HEAD) & 4294967295
    }
    mut m.misses = m.misses + 1
    if m.floats == 1 {
        let cpu: i64 = part_cpu(p)
        if cpu == 0 {
            mut keep = 0
        } else {
            mut at = cpu
        }
    }
    // a function that gave an Err is done again the next time
    while k < count && pos + 16 <= s.len && m.err != 0 {
        let to: i64 = __mem_load(s.ptr + pos)
        if to == m.err - 1 {
            mut keep = 0
        }
        mut pos = pos + 8 + result_len(edge_of(g, to), s.ptr + pos + 8, s.ptr + s.len)
        mut k = k + 1
    }
    if keep == 1 && s.len >= 8 {
        let key: StoreObj = memo_key(m.code, at, m.vtype, it + WK_VALUE, n)
        let b = make(Buf)
        mut r = buf_init(b, 16 + s.len)
        __mem_store(w, count)
        mut r = buf_bytes(b, w, 8)
        mut r = buf_add(b, s[8..])
        // the objects that the results name
        let empty: [StoreObj] = view([StoreObj], 0, 0)
        let nr: i64 = memo_objs(g, s, count, empty)
        let refs: [StoreObj] = empty
        if nr > 0 {
            mut refs = make([StoreObj], nr)
            mut nr = memo_objs(g, s, count, refs)
        }
        // a small result is in the record itself, a larger one a blob
        let data: [u8] = buf_view(b)
        let made: Result<StoreObj, string> = Ok(store_blob_id(buf_ptr(b), buf_len(b)))
        if buf_len(b) > MEMO_INLINE {
            mut data = data[0..0]
            mut made = store_put_bytes(buf_ptr(b), buf_len(b))
        }
        if let Ok(result) = made {
            // who did it: the host, where it is, and its processor
            let place: string = "this daemon"
            if p.url != 0 {
                mut place = p.url
            }
            let who: i64 = cat(p.name, " at ", place)
            let whom: i64 = who
            if m.floats == 1 {
                mut whom = cat(who, " on ", at)
            }
            if let Err(why) = memo_put(key, result, data, refs, m.code, whom, __clock_ns() - __mem_load(it + WK_TIME)) {
                str_free(why)
            }
            if whom != who {
                mut r = cat_free(whom)
            }
            mut r = cat_free(who)
        }
        if nr > 0 {
            free(refs)
        }
        mut r = buf_free(b)
        free(b)
    }
    mut r = 0
}

// ,"memo":[{"node":NAME,"hits":N,"misses":N}] for the last line of the
// answer, when nodes on groups say memo.
fn memo_last(g: *Graph, b: *Buf) (r: i64) {
    let n: i64 = 0
    mut r = 0
    for k in 0..g.nmemos {
        let m: *HMemo = &g.memos[k]
        if m.vtype != 0 {
            if n == 0 {
                mut r = buf_str(b, ",\"memo\":[")
            } else {
                mut r = buf_byte(b, ',')
            }
            mut r = buf_str(b, "{\"node\":")
            mut r = json_put_cstr(b, m.name)
            mut r = put_num(b, 0, "hits", m.hits)
            mut r = put_num(b, 0, "misses", m.misses)
            mut r = buf_byte(b, '}')
            mut n = n + 1
        }
    }
    if n > 0 {
        mut r = buf_byte(b, ']')
    }
}

// === Records between daemons ===
//
//   GET /v1/memo/CALL   the record of the call in the memo table of this
//                       daemon, as the text of its file; on a node of an
//                       overlay network the head by which the node
//                       vouches for it stands in front (ov_memo_sign of
//                       lib/overlay.al: the id of the call, a digest of
//                       the text, its certificates and its signatures)
//   PUT /v1/memo/CALL   a record for the memo table of this daemon, in
//                       the same form
//
// CALL is the id of the call, 64 hex digits (memo_key of lib/store.al).
// A record is a claim: this code gave that result for this value.  With
// tokens, whoever has the token of a daemon may add one, as it may do
// everything else.  A node of an overlay network takes a signed record
// only when the signature holds and the policy of the network lets it
// take records of the node that signed (the action memo: "memo from
// group:lab"), and takes none without a signature from another node.

// The digest of the text of a record, 32 bytes, into out.
fn memo_digest(out: [u8], text: [u8]) (r: i64) {
    blake3_derive_key(out, "dfvm memo record 2026-12", text)
    mut r = 0
}

// GET /v1/memo/CALL
fn memo_serve(c: *Http, id: [u8]) (r: i64) {
    let key: StoreObj = store_obj(id, STORE_BLOB, 0)
    mut r = 0
    match memo_text(key) {
        Err(e) => { mut r = refuse(c, 404, "the memo table of this daemon has no record of this call") },
        Ok(text) => {
            let b = make(Buf)
            mut r = buf_init(b, text.len + 16384)
            let fine: i64 = 1
            if g_ov != 0 {
                let digest: [u8] = make([u8], 32)
                mut r = memo_digest(digest, text)
                mut fine = ov_memo_sign(g_ov, id, digest, b)
                free(digest)
            }
            if fine == 1 {
                mut r = buf_add(b, text)
                mut r = http_respond(c, 200, "application/octet-stream", buf_view(b), 0)
            } else {
                mut r = refuse(c, 500, "this node cannot sign the record (no random bytes)")
            }
            mut r = buf_free(b)
            free(b)
            free(text)
        },
    }
}

// A record as it came from another daemon (body: a signed head or none,
// and the text): into the memo table of this daemon when this daemon
// may take it.  node is 1 when a node of the overlay network sent it, 2
// when this daemon asked another one for it, and 0 for a client with the
// token.  0, or why not: a text, and g_memo_status the status for an
// answer.
let g_memo_status: i64 = 0
fn memo_from(id: [u8], body: [u8], node: i64) (why: string) {
    let h: i64 = ov_memo_len(body)
    let text: [u8] = body
    mut why = 0
    mut g_memo_status = 400
    if h == 0 {
        mut why = "a signed record that is not whole"
    } else if h > 0 && g_ov == 0 {
        mut why = "this daemon is no node of an overlay network: it cannot say who vouches for the record"
    } else if h > 0 {
        let digest: [u8] = make([u8], 32)
        let peer: *OvPeer = make(OvPeer)
        mut text = body[h..]
        let e: i64 = memo_digest(digest, text)
        if !ov_memo_check(g_ov, body[..h], id, digest, now_s(), peer) {
            mut why = "the record is not signed by a node of this network (a signature that does not hold)"
            mut e = say("dfvmd: a record of the memo table is refused: ")
            mut e = say(g_ov_why)
            mut e = say("\n")
        } else if !ov_permits(g_ov, "memo", peer.node) {
            mut g_memo_status = 403
            mut why = "the policy of the network does not let this node take records of the node that signed this one (memo)"
        }
        ov_peer_free(peer)
        free(digest)
    } else if node == 1 || g_ov != 0 && node == 2 {
        mut why = "a record that comes to a node of an overlay network from another daemon is signed"
    }
    if why == 0 {
        match memo_take(store_obj(id, STORE_BLOB, 0), text) {
            Ok(done) => { mut g_memo_status = 201 },
            Err(e) => { mut why = e },
        }
    }
}

// PUT /v1/memo/CALL
fn memo_accept(c: *Http, id: [u8]) (r: i64) {
    let node: i64 = 0
    if ovd_peer(c) != 0 {
        mut node = 1
    }
    let why: string = memo_from(id, http_body(c), node)
    if why != 0 {
        mut r = refuse(c, g_memo_status, why)
    } else {
        let b = http_scratch(c)
        mut r = buf_clear(b)
        mut r = buf_str(b, "{\"taken\":true}")
        mut r = answer(c, 201, b)
    }
}
