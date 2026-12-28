// replicas.al: who has which object, and copies of the objects that a
// group of hosts makes (a part of dfvmd.al; DAEMON.md, "The store")
//
// The description of a graph says for each edge where a value names
// objects of the store ("refs", lib/graph/describe.al).  So the hub sees
// every reference that crosses it, and keeps a table for the run: which
// daemon has which object.
//
// - A part that sends a reference is said to have the object; a daemon
//   that has fetched a blob whole, or taken a copy of an object, has it
//   for sure.
// - When a value with references goes to a part on another daemon, that
//   daemon hears first who has the objects (the frame h) and asks that
//   one before any other.  The fetches of the hub itself go by the table.
//   The other daemons in turn stay the way when the table does not know,
//   or is wrong.
// - Work near the data: of the parts that can take the next value of an
//   edge, the one whose daemon has the most of its objects gets it
//   (hold_near).
// - Replicas: a result of a node on a group counts when its objects are
//   on as many daemons as the request says ("replicas", 2 without).  The
//   hub keeps the result until then, and with it the value: a host that
//   is lost before another daemon has the objects did not do the value,
//   and another host does it again.  The hub takes the copy itself; when
//   it has the object, another daemon of the graph does (the frame p,
//   which that daemon answers with r).  A tree is copied with all that it
//   reaches.
//
// The frames, between the hub and the daemon of a part (not the part):
//
//   h   hub to daemon: who has objects.  count entries, each the id (32
//       bytes), the kind (8), and the address of the daemon that has it:
//       its length (8; 0: the hub) and its bytes with zeros up to a
//       multiple of 8
//   p   hub to daemon: take a copy of an object.  The id (32 bytes), the
//       kind (8), the length (8), and the address of a daemon that has
//       it, as in h
//   r   daemon to hub: count 1: the object is here whole; and of a copy
//       that was asked for, 0: no daemon of the graph has it, 2: a daemon
//       that may have it could not be reached, 3: this daemon could not
//       keep it.  The id (32 bytes), the kind (8), the length (8)
//
// The table is what the hub knows, not a part of the state that a standby
// follows: the results that wait are (the work of a cell, graph.al), and
// that one of them counts is an event (pend_look).

const HOLD_MOST = 1048576   // the most objects that the table of a graph
                            // knows; past that it begins anew
const COPY_MOST = 65536     // the most objects of one copy: a tree and
                            // what it reaches
const HINTS = 1024          // the places of the table of a daemon for what
                            // the hub said (a power of 2)

// An object that the hub of a graph knows of.  The stores have numbers:
// 0 is that of the hub, 1 + k that of the daemon hosts[k] (OStore).
struct OHold {
    h0: i64, h1: i64, h2: i64, h3: i64,     // the id; all 0: a free place
    kind: i64,          // STORE_BLOB, STORE_TREE
    len: i64,           // the bytes of a blob, the entries of a tree
    sure: i64,          // bit k: the store k has it whole (a tree: with
                        // all that it reaches)
    said: i64,          // bit k: a part on the store k sent a reference
                        // to it
    told: i64,          // bit k: the daemon of the store k was told who
                        // has it
    asked: i64,         // bit k: the store k takes a copy now
    bad: i64,           // bit k: the store k could not keep a copy
    state: i64,         // of the last copy: 0 nothing, 1 no daemon of the
                        // graph has the object, 2 a daemon that may have
                        // it could not be reached
    gen: i64,           // counts the changes of who is said to have it
    agen: i64           // gen when the copy that is on its way began: one
                        // that fails says nothing of who came later
}

// A copy of an object that is being taken (obj_copier).
struct OCopy {
    gr: *Graph,
    o: StoreObj,        // the object; a tree: with all that it reaches
    first: i64,         // 1 + the number in hosts of the daemon to ask
                        // first, 0: none is known
    far: i64,           // 1: the hub asked for it (the frame p), and
                        // hears how it ended (the frame r)
    store: i64          // on the hub: the store that takes it (0)
}

// === The references of a value ===

// The places of the references in a value of the edge x, from the text t
// of its description ("0b,48o,": the byte, and b for a Ref<T> of a blob,
// t for a Ref<Tree>, o for a StoreObj).
fn edge_refs(x: *Edge, t: [u8]) (r: i64) {
    let n: i64 = 0
    let k: i64 = 0
    let v: i64 = 0
    for c in t {
        if c == ',' {
            mut n = n + 1
        }
    }
    mut r = 0
    if n > 0 && n <= 4096 {
        mut x.refs = __malloc(n * 16)
        for c in t {
            if c >= '0' && c <= '9' {
                mut v = v * 10 + (i64(c) - '0')
            } else if c == ',' {
                mut k = k + 1
                mut v = 0
            } else if k < n {
                __mem_store(x.refs + k * 16, v)
                __mem_store(x.refs + k * 16 + 8, i64(c))
            }
        }
        mut x.nrefs = n
        mut r = 1
    }
}

// The object that reference k of the edge x names in the value of n
// bytes at the address v, into o (its id, kind and length): 1, or 0 when
// the value names none there.
fn ref_at(x: *Edge, k: i64, v: i64, n: i64, o: *OHold) (r: i64) {
    let off: i64 = __mem_load(x.refs + k * 16)
    let what: i64 = __mem_load(x.refs + k * 16 + 8)
    let size: i64 = 40
    if what == 'o' {
        mut size = 80
    }
    mut r = 0
    if off >= 0 && off + size <= n {
        mut o.h0 = __mem_load(v + off)
        mut o.h1 = __mem_load(v + off + 8)
        mut o.h2 = __mem_load(v + off + 16)
        mut o.h3 = __mem_load(v + off + 24)
        mut o.len = __mem_load(v + off + 32)
        mut o.kind = STORE_BLOB
        if what == 't' {
            mut o.kind = STORE_TREE
        }
        if what == 'o' {
            mut o.kind = __mem_load(v + off + 40)
        }
        if (o.h0 | o.h1 | o.h2 | o.h3) != 0 && (o.kind == STORE_BLOB || o.kind == STORE_TREE) {
            mut r = 1
        }
    }
}

// The object of an entry, as the store knows objects.
fn hold_obj(a: *OHold) (o: StoreObj) {
    mut o.h0 = u64(a.h0)
    mut o.h1 = u64(a.h1)
    mut o.h2 = u64(a.h2)
    mut o.h3 = u64(a.h3)
    mut o.kind = a.kind
    mut o.len = a.len
}

// The id, the kind and the length of the object o into the entry a.
fn hold_of(a: *OHold, o: StoreObj) (r: i64) {
    mut a.h0 = i64(o.h0)
    mut a.h1 = i64(o.h1)
    mut a.h2 = i64(o.h2)
    mut a.h3 = i64(o.h3)
    mut a.kind = o.kind
    mut a.len = o.len
    mut r = 0
}

// === The table of the hub ===

// The store of the daemon that runs the part p: its number, or -1 for a
// page and when the graph has no store.
fn hold_store(g: *Graph, p: *Part) (r: i64) {
    let st: *OStore = g.ostore
    mut r = -1
    if st != 0 {
        if p.kind == 1 {
            mut r = 0
        }
        if p.kind == 2 && p.url != 0 {
            for k in 0..st.nhosts {
                if same(cs(__mem_load(st.hosts + k * 8)), p.url) == 1 {
                    mut r = k + 1
                }
            }
        }
    }
}

// A part of the graph that is there on the daemon with the store number
// store (from 1), or 0: over its link the hub can ask that daemon.
fn hold_part(g: *Graph, store: i64) (r: *Part) {
    let i: i64 = 0
    mut r = 0
    while i < g.nparts && r == 0 {
        let p: *Part = hub_part(g, i)
        if p.kind == 2 && part_there(p) == 1 && p.writer != 0 {
            if hold_store(g, p) == store {
                mut r = p
            }
        }
        mut i = i + 1
    }
}

// The place of the object o in the table of st: its entry, or the free
// place where it would be.
fn hold_place(st: *OStore, o: *OHold) (r: *OHold) {
    let t: *OHold = st.holds
    let mask: i64 = st.nholds - 1
    let i: i64 = (o.h0 ^ o.kind) & mask
    let go: i64 = 1
    while go == 1 {
        let a: *OHold = &t[i]
        if (a.h0 | a.h1 | a.h2 | a.h3) == 0 {
            mut go = 0
        } else if a.h0 == o.h0 && a.h1 == o.h1 && a.h2 == o.h2 && a.h3 == o.h3 && a.kind == o.kind {
            mut go = 0
        } else {
            mut i = (i + 1) & mask
        }
    }
    mut r = &t[i]
}

// Room for one more entry.  A table that knows HOLD_MOST objects begins
// anew: what it forgets is asked for in turn, and a copy that was taken
// is found again.
fn hold_grow(st: *OStore) (r: i64) {
    let old: *OHold = st.holds
    let had: i64 = st.nholds
    let keep: i64 = had     // the places of the old table that stay
    let more: i64 = had * 2
    mut r = 0
    if more == 0 {
        mut more = 1024
    }
    if st.used >= HOLD_MOST {
        mut more = 1024
        mut keep = 0
    }
    let t: *OHold = __malloc(more * __size_of(OHold))
    if i64(t) > 0 {
        mut st.holds = t
        mut st.nholds = more
        if keep == 0 {
            mut st.used = 0
        }
        for i in 0..keep {
            let a: *OHold = &old[i]
            if (a.h0 | a.h1 | a.h2 | a.h3) != 0 {
                mut r = buf_copy(i64(hold_place(st, a)), i64(a), __size_of(OHold))
            }
        }
        if had > 0 {
            mut r = __release(old, had * __size_of(OHold))
        }
    }
    mut r = 0
}

// The entry of the object o in the table of st, or 0 when it has none.
fn hold_get(st: *OStore, o: *OHold) (r: *OHold) {
    mut r = 0
    if st.nholds > 0 {
        mut r = hold_place(st, o)
        if (r.h0 | r.h1 | r.h2 | r.h3) == 0 {
            mut r = 0
        }
    }
}

// The entry of the object o, a new one when the table had none; 0 when
// there is no memory for it.
fn hold_make(st: *OStore, o: *OHold) (r: *OHold) {
    mut r = 0
    if st.used * 2 >= st.nholds {
        let e: i64 = hold_grow(st)
    }
    if st.nholds > 0 && st.used * 2 < st.nholds {
        mut r = hold_place(st, o)
        if (r.h0 | r.h1 | r.h2 | r.h3) == 0 {
            mut r.h0 = o.h0
            mut r.h1 = o.h1
            mut r.h2 = o.h2
            mut r.h3 = o.h3
            mut r.kind = o.kind
            mut r.len = o.len
            mut st.used = st.used + 1
        }
    }
}

// A part on the store number store sent a reference to the object of
// the entry a: its daemon is said to have it.  With somebody new a copy
// may be tried again.
fn hold_says(a: *OHold, store: i64) (r: i64) {
    let bit: i64 = 1 << store
    if (a.said & bit) == 0 {
        mut a.said = a.said | bit
        mut a.gen = a.gen + 1
        mut a.state = 0
    }
    mut r = 0
}

// The count values s of the edge e, as they stand in a frame, come from
// a part on the store number store: its daemon is said to have the
// objects that they name (sure: 1 when it has them for sure).
fn hold_note(g: *Graph, e: i64, store: i64, s: [u8], count: i64, sure: i64) (r: i64) {
    let x: *Edge = edge_of(g, e)
    let st: *OStore = g.ostore
    let o: *OHold = __alloca(__size_of(OHold))
    let at: i64 = 0
    let k: i64 = 0
    mut r = 0
    if x.nrefs > 0 && x.msgs == 1 && st != 0 && store >= 0 && g.follows == 0 {
        while k < count && at + 8 <= s.len {
            let n: i64 = __mem_load(s.ptr + at) & 4294967295
            if at + 8 + n <= s.len {
                for i in 0..x.nrefs {
                    if ref_at(x, i, s.ptr + at + 8, n, o) == 1 {
                        let a: *OHold = hold_make(st, o)
                        if a != 0 {
                            mut r = hold_says(a, store)
                            if sure == 1 {
                                mut a.sure = a.sure | (1 << store)
                            }
                        }
                    }
                }
            }
            mut at = at + 8 + (n + 7) / 8 * 8
            mut k = k + 1
        }
    }
}

// The address of the daemon with the store number holder, as its length
// and its bytes, at the end of b: the length 0 for the hub, -1 when none
// is known.
fn hold_url(b: *Buf, st: *OStore, holder: i64) (r: i64) {
    let w: i64 = __alloca(16)
    let n: i64 = -1
    let url: i64 = 0
    if holder == 0 {
        mut n = 0
    }
    if holder > 0 && holder <= st.nhosts {
        mut url = __mem_load(st.hosts + (holder - 1) * 8)
        mut n = buf_cstr_len(url)
    }
    __mem_store(w, n)
    mut r = buf_bytes(b, w, 8)
    if n > 0 {
        mut r = buf_bytes(b, url, n)
        __mem_store(w, 0)
        mut r = buf_bytes(b, w, (8 - n % 8) % 8)
    }
}

// A store other than the one with the number not that has the object of
// the entry a: one that has it for sure first; -1 when the table knows
// none.
fn hold_who(a: *OHold, not: i64) (r: i64) {
    let k: i64 = 0
    mut r = -1
    while k < 33 {
        if k != not && (a.sure & (1 << k)) != 0 && r < 0 {
            mut r = k
        }
        mut k = k + 1
    }
    mut k = 0
    while k < 33 {
        if k != not && (a.said & (1 << k)) != 0 && r < 0 {
            mut r = k
        }
        mut k = k + 1
    }
}

// The n values at the front of the queue of the edge e go to the part p
// on another daemon: that daemon hears first who has the objects that
// they name, each once (the frame h).
fn hold_hints(g: *Graph, e: i64, p: *Part, n: i64) (r: i64) {
    let x: *Edge = edge_of(g, e)
    let st: *OStore = g.ostore
    let o: *OHold = __alloca(__size_of(OHold))
    mut r = 0
    if x.nrefs > 0 && x.msgs == 1 && st != 0 && p.kind == 2 && g.follows == 0 {
        let store: i64 = hold_store(g, p)
        let q: *Buf = &x.queue
        let b = part_out(p)
        let from: i64 = buf_len(b)
        let at: i64 = x.gone
        let k: i64 = 0
        let told: i64 = 0
        while k < n && at + 8 <= buf_len(q) && store > 0 {
            let len: i64 = __mem_load(buf_ptr(q) + at) & 4294967295
            for i in 0..x.nrefs {
                if ref_at(x, i, buf_ptr(q) + at + 8, len, o) == 1 {
                    let a: *OHold = hold_get(st, o)
                    if a != 0 {
                        let bit: i64 = 1 << store
                        let who: i64 = hold_who(a, store)
                        if ((a.told | a.sure | a.said) & bit) == 0 && who >= 0 {
                            if told == 0 {
                                mut r = hub_head(b, 'h', 0, 0, 0)
                            }
                            // the id and the kind: the first words
                            mut r = buf_bytes(b, i64(a), 40)
                            mut r = hold_url(b, st, who)
                            mut told = told + 1
                            mut a.told = a.told | bit
                        }
                    }
                }
            }
            mut at = at + 8 + (len + 7) / 8 * 8
            mut k = k + 1
        }
        if told > 0 {
            let h: i64 = buf_ptr(b) + from
            __mem_store(h, (buf_len(b) - from - 16) | ('h' << 32))
            __mem_store(h + 8, told)
            mut r = part_wake(p)
        }
    }
    mut r = 0
}

// Work near the data: of the parts that can take the first value in the
// queue of the edge e, the one whose daemon has the most of the objects
// that the value names, the first of them behind the part that got the
// last value; -1 when none has any.
fn hold_near(g: *Graph, e: i64) (r: i64) {
    let x: *Edge = edge_of(g, e)
    let st: *OStore = g.ostore
    let o: *OHold = __alloca(__size_of(OHold))
    let parts: i64 = g.nparts
    let most: i64 = 0
    let i: i64 = 1
    mut r = -1
    if x.nrefs > 0 && x.msgs == 1 && st != 0 && x.count > 0 {
        let v: i64 = buf_ptr(&x.queue) + x.gone
        let len: i64 = __mem_load(v) & 4294967295
        // which stores have how many of its objects
        let has: i64 = __alloca(33 * 8)
        for k in 0..33 {
            __mem_store(has + k * 8, 0)
        }
        let some: i64 = 0
        for k in 0..x.nrefs {
            if ref_at(x, k, v + 8, len, o) == 1 {
                let a: *OHold = hold_get(st, o)
                if a != 0 {
                    for s in 0..33 {
                        if ((a.sure | a.said) & (1 << s)) != 0 {
                            __mem_store(has + s * 8, __mem_load(has + s * 8) + 1)
                            mut some = 1
                        }
                    }
                }
            }
        }
        while i <= parts && some == 1 {
            let k: i64 = (x.last + i) % parts
            let cell: *Cell = hub_cell(g, e, k)
            if cell.reads == 1 && cell.can_take > 0 {
                let p: *Part = hub_part(g, k)
                let fine: i64 = 1
                if p.group != 0 {
                    mut fine = hub_room(g, p.group, e)
                }
                let store: i64 = hold_store(g, p)
                if fine == 1 && store >= 0 {
                    if __mem_load(has + store * 8) > most {
                        mut most = __mem_load(has + store * 8)
                        mut r = k
                    }
                }
            }
            mut i = i + 1
        }
    }
}

// The number in hosts of a daemon that has the object o, by the table of
// the hub, other than the one with the store number not; -1 when the
// table knows none.
fn hold_first(g: *Graph, o: StoreObj, not: i64) (r: i64) {
    let st: *OStore = g.ostore
    let w: *OHold = __alloca(__size_of(OHold))
    mut r = hold_of(w, o)
    mut r = -1
    if st != 0 {
        let a: *OHold = hold_get(st, w)
        if a != 0 {
            let k: i64 = 1
            while k < 33 {
                if k != not && (a.sure & (1 << k)) != 0 && r < 0 {
                    mut r = k - 1
                }
                mut k = k + 1
            }
            mut k = 1
            while k < 33 {
                if k != not && (a.said & (1 << k)) != 0 && r < 0 {
                    mut r = k - 1
                }
                mut k = k + 1
            }
        }
    }
}

// The part p is there no more: its daemon takes no copy for the hub any
// more, and the results that wait for one look for another daemon.  With
// gone 1 the daemon is lost: nobody knows what it still has.
fn hold_lost(g: *Graph, p: *Part, gone: i64) (r: i64) {
    let st: *OStore = g.ostore
    mut r = 0
    if st != 0 && p.kind == 2 && g.follows == 0 {
        let store: i64 = hold_store(g, p)
        if store > 0 && st.nholds > 0 && hold_part(g, store) == 0 {
            let t: *OHold = st.holds
            let bit: i64 = 1 << store
            let off: i64 = -1 - bit
            for i in 0..st.nholds {
                let a: *OHold = &t[i]
                mut a.asked = a.asked & off
                if gone == 1 && ((a.said | a.sure | a.told) & bit) != 0 {
                    mut a.said = a.said & off
                    mut a.sure = a.sure & off
                    mut a.told = a.told & off
                    mut a.gen = a.gen + 1
                }
            }
            mut g.pend_due = 1
        }
    }
}

// === Copies ===

// How many of the 33 stores have the bit in the word w.
fn hold_count(w: i64) (r: i64) {
    let k: i64 = 0
    mut r = 0
    while k < 33 {
        if (w & (1 << k)) != 0 {
            mut r = r + 1
        }
        mut k = k + 1
    }
}

// Is the object of the entry a on as many daemons as the graph asks for?
// 1: it is, or no more can have it; 0: a copy is on its way, wait for it;
// 2: a daemon that may have it could not be reached, so the host that made
// it is lost with it; 3: no other daemon can take a copy now: it counts
// with the copies that it has.
fn copy_look(g: *Graph, a: *OHold) (r: i64) {
    let st: *OStore = g.ostore
    let need: i64 = g.replicas
    let to: i64 = -1
    let k: i64 = 1
    if need > 1 + st.nhosts {
        mut need = 1 + st.nhosts
    }
    // the store of this daemon: the hub can look (a tree only by a copy,
    // which goes through all that it reaches)
    if (a.sure & 1) == 0 && (a.said & 1) != 0 && a.kind == STORE_BLOB {
        if store_has(hold_obj(a)) {
            mut a.sure = a.sure | 1
        }
    }
    mut r = 0
    if hold_count(a.sure) >= need || a.state == 1 {
        mut r = 1
    } else if a.state == 2 {
        mut r = 2
    } else if a.asked == 0 {
        // the hub itself first; then a daemon that is said to have it,
        // which then has it for sure; then any other
        if ((a.sure | a.bad) & 1) == 0 {
            mut to = 0
        }
        while k <= st.nhosts && to < 0 {
            if ((a.sure | a.bad) & (1 << k)) == 0 && (a.said & (1 << k)) != 0 && hold_part(g, k) != 0 {
                mut to = k
            }
            mut k = k + 1
        }
        mut k = 1
        while k <= st.nhosts && to < 0 {
            if ((a.sure | a.bad) & (1 << k)) == 0 && hold_part(g, k) != 0 {
                mut to = k
            }
            mut k = k + 1
        }
        if to < 0 {
            mut r = 3
        } else {
            mut a.asked = a.asked | (1 << to)
            mut a.agen = a.gen
            if to == 0 {
                mut k = copy_here(g, a)
            } else {
                mut k = copy_ask(g, a, to)
            }
        }
    }
}

// The hub takes a copy of the object of the entry a.
fn copy_here(g: *Graph, a: *OHold) (r: i64) {
    let c: *OCopy = __malloc(__size_of(OCopy))
    mut c.gr = g
    mut c.o = hold_obj(a)
    mut c.first = hold_first(g, c.o, 0) + 1
    mut c.far = 0
    mut c.store = 0
    mut r = hub_spawn(g, __coro_create(obj_copier, c))
}

// The daemon with the store number to takes a copy of the object of the
// entry a: the frame p on the link of one of its parts.
fn copy_ask(g: *Graph, a: *OHold, to: i64) (r: i64) {
    let st: *OStore = g.ostore
    let p: *Part = hold_part(g, to)
    let b = part_out(p)
    let from: i64 = buf_len(b)
    mut r = hub_head(b, 'p', 0, 0, 0)
    // the id, the kind and the length: the first words
    mut r = buf_bytes(b, i64(a), 48)
    mut r = hold_url(b, st, hold_who(a, to))
    __mem_store(buf_ptr(b) + from, (buf_len(b) - from - 16) | ('p' << 32))
    mut r = part_wake(p)
}

// A copy of the object o on the store number store has ended with the
// status (the count of the frame r): the table hears it, and the results
// that wait are looked at.
fn copy_done(g: *Graph, o: *OHold, store: i64, status: i64, served: i64) (r: i64) {
    let st: *OStore = g.ostore
    mut r = 0
    if st != 0 && store >= 0 && g.state < 2 {
        let a: *OHold = hold_make(st, o)
        if a != 0 {
            let bit: i64 = 1 << store
            if status == 1 {
                mut a.sure = a.sure | bit
                if served >= 0 {
                    mut a.sure = a.sure | (1 << served)
                }
            } else if (a.asked & bit) != 0 && a.gen == a.agen {
                if status == 0 {
                    mut a.state = 1
                }
                if status == 2 {
                    mut a.state = 2
                }
                if status == 3 {
                    mut a.bad = a.bad | bit
                }
            }
            mut a.asked = a.asked & (-1 - bit)
        }
        mut g.pend_due = 1
    }
}

// The frame r of the daemon of the part p (n bytes at fr): an object is
// there whole, or a copy that the hub asked for has ended.
fn copy_said(g: *Graph, p: *Part, fr: i64, n: i64) (r: i64) {
    let o: *OHold = __alloca(__size_of(OHold))
    mut r = 0
    if n == 16 + 48 && g.ostore != 0 {
        mut r = buf_copy(i64(o), fr + 16, 48)
        if (o.h0 | o.h1 | o.h2 | o.h3) != 0 {
            mut r = copy_done(g, o, hold_store(g, p), __mem_load(fr + 8) & 4294967295, -1)
        }
    }
    mut r = hub_after(g)
}

// The frame r for the hub, on the daemon of a part: the object o is here
// whole (status 1), or how the copy that the hub asked for ended.
fn copy_tell(g: *Graph, o: StoreObj, status: i64) (r: i64) {
    let w: *OHold = __alloca(__size_of(OHold))
    mut r = hold_of(w, o)
    if g.only_part == 1 && g.writer != 0 && g.state < 2 {
        let b: *Buf = &g.writer.buf
        mut r = hub_head(b, 'r', 0, status, 48)
        mut r = buf_bytes(b, i64(w), 48)
        mut r = writer_wake(g.writer)
    }
    mut r = 0
}

// A fetch for a part has brought the blob o whole into this store: the
// hub hears it (the hub itself notes it in its table).
fn copy_whole(g: *Graph, o: StoreObj) (r: i64) {
    let w: *OHold = __alloca(__size_of(OHold))
    mut r = 0
    if o.kind == STORE_BLOB && g.state < 2 && store_has(o) {
        if g.only_part == 1 {
            mut r = copy_tell(g, o, 1)
        } else if g.ostore != 0 && g.follows == 0 {
            mut r = hold_of(w, o)
            let a: *OHold = hold_get(g.ostore, w)
            if a != 0 {
                mut a.sure = a.sure | 1
            }
        }
    }
    mut r = 0
}

// The frame p of the hub (n bytes at fr), on the daemon of a part: take a
// copy of an object.
fn copy_asked(g: *Graph, fr: i64, n: i64) (r: i64) {
    let st: *OStore = g.ostore
    mut r = 0
    if st != 0 && n >= 16 + 56 && g.state < 2 {
        let len: i64 = __mem_load(fr + 16 + 48)
        let c: *OCopy = __malloc(__size_of(OCopy))
        mut c.gr = g
        mut c.o = store_obj(view([u8], fr + 16, 32), __mem_load(fr + 16 + 32), __mem_load(fr + 16 + 40))
        mut c.first = 0
        if len >= 0 && len <= 4096 && 16 + 56 + len <= n {
            mut c.first = hint_host(st, fr + 16 + 56, len) + 1
        }
        mut c.far = 1
        mut r = hub_spawn(g, __coro_create(obj_copier, c))
    }
}

// The copy c that the hub took itself has ended with the status; served
// is the store that gave the object and all that it reaches, which has
// them for sure then, or -1.
fn copy_here_done(g: *Graph, c: *OCopy, status: i64, served: i64) (r: i64) {
    let w: *OHold = __alloca(__size_of(OHold))
    mut r = hold_of(w, c.o)
    mut r = copy_done(g, w, c.store, status, served)
    mut r = hub_after(g)
}

// Takes a copy of an object into the store of this daemon: the object,
// and for a tree all that it reaches, each by a fetch of its own
// (obj_fetcher).  Every wait is here, in the coroutine.
coro obj_copier(c: *OCopy) {
    let g: *Graph = c.gr
    let e: i64 = 0
    let status: i64 = 1
    let todo: [StoreObj] = make([StoreObj], 64)
    let n: i64 = 1
    let seen: i64 = 0
    let served: i64 = 0     // the store that gave every object of it: 0
                            // none yet, -1 nobody can say
    mut todo[0] = c.o
    while n > 0 && status == 1 {
        mut n = n - 1
        let o: StoreObj = todo[n]
        mut seen = seen + 1
        if g.state == 2 {
            mut status = 2
        } else if store_has(o) {
            mut served = -1
        } else {
            let f: *OFetch = __malloc(__size_of(OFetch))
            mut f.gr = g
            mut f.o = o
            mut f.whole = 1
            mut f.ga = 0
            mut f.gb = 1 << 40
            mut f.wake = __chan_create(1)
            mut f.first = c.first
            mut f.copy = 1
            mut e = hub_spawn(g, __coro_create(obj_fetcher, f))
            mut e = __chan_recv_b(f.wake)
            if f.err != 0 || !store_has(o) {
                mut status = f.why
                if status == 1 {
                    mut status = 3
                }
            } else if f.from > 0 && (served == 0 || served == f.from) {
                mut served = f.from
            } else {
                mut served = -1
            }
            mut e = __chan_free(f.wake)
            mut e = __release(i64(f), __size_of(OFetch))
        }
        if status == 1 && o.kind == STORE_TREE {
            match store_tree_read(o) {
                Err(why) => { mut status = 3 },
                Ok(t) => {
                    for i in 0..t.n {
                        if seen + n >= COPY_MOST {
                            mut status = 3
                        } else {
                            if n == todo.len {
                                let more: [StoreObj] = make([StoreObj], n * 2)
                                for k in 0..n {
                                    mut more[k] = todo[k]
                                }
                                free(todo)
                                mut todo = more
                            }
                            mut todo[n] = t.entries[i].obj
                            mut n = n + 1
                        }
                    }
                    t.free()
                },
            }
        }
    }
    free(todo)
    if c.far == 1 {
        mut e = copy_tell(g, c.o, status)
    } else {
        if served == 0 {
            mut served = -1
        }
        mut e = copy_here_done(g, c, status, served)
    }
    mut e = __release(i64(c), __size_of(OCopy))
    mut e = hub_less(g)
}

// === What the hub said, on the daemon of a part ===

// The number in hosts of the daemon whose address is the len bytes at a
// (no bytes: the hub), or -1.
fn hint_host(st: *OStore, a: i64, len: i64) (r: i64) {
    mut r = -1
    if len == 0 {
        if st.hub == 1 {
            mut r = 0
        }
    } else {
        for k in 0..st.nhosts {
            if same(view([u8], a, len), __mem_load(st.hosts + k * 8)) == 1 {
                mut r = k
            }
        }
    }
}

// The frame h of the hub (n bytes at fr): who has which object.
fn hint_in(g: *Graph, fr: i64, n: i64) (r: i64) {
    let st: *OStore = g.ostore
    let count: i64 = __mem_load(fr + 8) & 4294967295
    let at: i64 = 16
    let k: i64 = 0
    mut r = 0
    if st != 0 {
        if st.hints == 0 {
            mut st.hints = __malloc(HINTS * 48)
        }
        while k < count && at + 48 <= n && st.hints != 0 {
            let len: i64 = __mem_load(fr + at + 40)
            if len < 0 || len > 4096 || at + 48 + len > n {
                mut k = count
            } else {
                let h: i64 = hint_host(st, fr + at + 48, len)
                if h >= 0 {
                    let slot: i64 = st.hints + (__mem_load(fr + at) & (HINTS - 1)) * 48
                    mut r = buf_copy(slot, fr + at, 40)
                    __mem_store(slot + 40, h + 1)
                }
                mut at = at + 48 + (len + 7) / 8 * 8
            }
            mut k = k + 1
        }
    }
    mut r = 0
}

// The number in hosts of the daemon that has the object o, as the hub
// said, or -1.
fn hint_of(st: *OStore, o: StoreObj) (r: i64) {
    mut r = -1
    if st.hints != 0 {
        let slot: i64 = st.hints + (i64(o.h0) & (HINTS - 1)) * 48
        if __mem_load(slot) == i64(o.h0) && __mem_load(slot + 8) == i64(o.h1) && __mem_load(slot + 16) == i64(o.h2) && __mem_load(slot + 24) == i64(o.h3) && __mem_load(slot + 32) == o.kind {
            mut r = __mem_load(slot + 40) - 1
        }
    }
}

// === Results that wait for their copies ===
//
// The work of a cell (graph.al, WK_...) holds the value of a group's
// host until it is done; a result that waits is at its item (WK_PEND).
// The list g.pend has those of the hub in the order in which they came:
// the edge, the part and the number of the value, 8 bytes each.

// The n bytes of a result on the edge x at the address v of a frame V,
// whose results end at end: the length of the value (8 for a number), or
// -1 when it does not fit.
fn result_len(x: *Edge, v: i64, end: i64) (r: i64) {
    mut r = 8
    if x.msgs == 1 {
        mut r = -1
        if v + 8 <= end {
            mut r = 8 + ((__mem_load(v) & 4294967295) + 7) / 8 * 8
        }
    }
    if r > 0 && v + r > end {
        mut r = -1
    }
}

// The count results in s, the payload of a frame V of the part p: 1 when
// each is a value of an edge that the part writes, and nothing is left.
fn results_fit(g: *Graph, p: *Part, s: [u8], count: i64) (r: i64) {
    let at: i64 = 8
    let k: i64 = 0
    mut r = 1
    if s.len < 8 {
        mut r = 0
    }
    while k < count && r == 1 {
        mut r = 0
        if at + 16 <= s.len {
            let to: i64 = __mem_load(s.ptr + at)
            if to >= 0 && to < g.nedges {
                if hub_cell(g, to, p.no).writes == 1 {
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
    if at != s.len {
        mut r = 0
    }
}

// The objects that the count results in s name (they fit): with how 0,
// 1 when there is one; with how 1 the daemon of the store number store
// is said to have them; with how 2, whether they are on enough daemons,
// as copy_look says it of one (the worst of them; 3 goes before 1).
fn results_refs(g: *Graph, s: [u8], count: i64, how: i64, store: i64) (r: i64) {
    let o: *OHold = __alloca(__size_of(OHold))
    let st: *OStore = g.ostore
    let at: i64 = 8
    let k: i64 = 0
    let worst: i64 = 1
    mut r = 0
    while k < count && at + 16 <= s.len {
        let to: i64 = __mem_load(s.ptr + at)
        let x: *Edge = edge_of(g, to)
        let n: i64 = result_len(x, s.ptr + at + 8, s.ptr + s.len)
        if x.nrefs > 0 && x.msgs == 1 && n > 0 {
            let len: i64 = __mem_load(s.ptr + at + 8) & 4294967295
            for i in 0..x.nrefs {
                if ref_at(x, i, s.ptr + at + 16, len, o) == 1 {
                    mut r = 1
                    if how == 1 && st != 0 && store >= 0 {
                        let a: *OHold = hold_make(st, o)
                        if a != 0 {
                            let e: i64 = hold_says(a, store)
                        }
                    }
                    if how == 2 && st != 0 {
                        let a: *OHold = hold_make(st, o)
                        if a != 0 {
                            let v: i64 = copy_look(g, a)
                            if v == 2 || worst == 2 {
                                mut worst = 2
                            } else if v == 0 || worst == 0 {
                                mut worst = 0
                            } else if v == 3 {
                                mut worst = 3
                            }
                        }
                    }
                }
            }
        }
        mut at = at + 8 + n
        mut k = k + 1
    }
    if how == 2 {
        mut r = worst
    }
}

// One more result that waits: that of the part p for the value with the
// number of the edge e.
fn pend_add(g: *Graph, e: i64, p: *Part, number: i64) (r: i64) {
    let w: i64 = __alloca(24)
    __mem_store(w, e)
    __mem_store(w + 8, p.no)
    __mem_store(w + 16, number)
    if g.pend.cap == 0 {
        mut r = buf_init(&g.pend, 1024)
    }
    mut r = buf_bytes(&g.pend, w, 24)
    mut g.pend_due = 1
}

// The item of the work of the cell that has the number, or 0.
fn work_find(cell: *Cell, number: i64) (r: i64) {
    let m: i64 = cell.work
    mut r = 0
    while m != 0 && r == 0 {
        if __mem_load(m + WK_NO) == number {
            mut r = m
        }
        mut m = __mem_load(m + WK_NEXT)
    }
}

// The results that wait are looked at: one whose objects are on enough
// daemons counts now, in the order in which they came from its part; one
// whose host is gone with its objects goes back to the others.  Each is
// an event of its own (C), which a standby follows.
fn pend_look(g: *Graph) (r: i64) {
    let b: *Buf = &g.pend
    let at: i64 = 0
    let kept: i64 = 0
    let held: i64 = 0       // the parts with a result that still waits
    mut r = 0
    while at + 24 <= buf_len(b) && g.state == 1 {
        let e: i64 = __mem_load(buf_ptr(b) + at)
        let i: i64 = __mem_load(buf_ptr(b) + at + 8)
        let number: i64 = __mem_load(buf_ptr(b) + at + 16)
        let p: *Part = hub_part(g, i)
        let m: i64 = work_find(hub_cell(g, e, i), number)
        let how: i64 = -1       // -1: it is no more, 0 it waits, 1 it counts, 2 it is lost
        if m != 0 {
            let pend: i64 = __mem_load(m + WK_PEND)
            if pend != 0 {
                mut how = 1
                if g.ostore != 0 {
                    mut how = results_refs(g, view([u8], pend + 24, msg_len(pend) - 8), __mem_load(pend + 16), 2, hold_store(g, p))
                }
                if how == 3 {
                    mut how = 1
                    if p.unprot == 0 {
                        mut p.unprot = 1
                        let line = hub_host(g, p)
                        mut r = buf_str(line, ",\"unprotected\":\"the objects of its results are on fewer hosts than the graph asks for (replicas): no other host can take a copy of them now\"}")
                        mut r = hub_say(g, line)
                    }
                }
                if how == 1 && (held & (1 << i)) != 0 {
                    mut how = 0
                }
            }
        }
        if how == 0 {
            mut held = held | (1 << i)
            mut r = buf_copy(buf_ptr(b) + kept, buf_ptr(b) + at, 24)
            mut kept = kept + 24
        }
        mut at = at + 24
        if how > 0 {
            mut r = pend_event(g, p, number, e, how)
        }
    }
    // what was not looked at stays
    while at + 24 <= buf_len(b) {
        mut r = buf_copy(buf_ptr(b) + kept, buf_ptr(b) + at, 24)
        mut kept = kept + 24
        mut at = at + 24
    }
    mut r = buf_cut(b, kept)
}

// The event C, on the hub and on a standby that follows it: 1, or 0 when
// no such result waits.
fn pend_event(g: *Graph, p: *Part, number: i64, e: i64, how: i64) (r: i64) {
    let w: i64 = __alloca(16)
    __mem_store(w, e)
    __mem_store(w + 8, how)
    let top: i64 = event_begin(g, 'C', p, number, view([u8], w, 16))
    let done: i64 = pend_step(g, p, number, e, how)
    mut r = event_end(g, top)
    mut r = done
}

// The steps of the event C: the result of the part p for the value with
// the number of the edge e counts now (how 1), or is lost with its host
// (how 2).
fn pend_step(g: *Graph, p: *Part, number: i64, e: i64, how: i64) (r: i64) {
    mut r = 0
    if e >= 0 && e < g.nedges {
        let cell: *Cell = hub_cell(g, e, p.no)
        let m: i64 = work_find(cell, number)
        if m != 0 {
            let pend: i64 = __mem_load(m + WK_PEND)
            if pend != 0 && how == 1 {
                __mem_store(m + WK_PEND, 0)
                mut p.npend = p.npend - 1
                mut r = hub_commit_now(g, p, e, m, view([u8], pend + 24, msg_len(pend) - 8), __mem_load(pend + 16))
                mut r = msg_free(pend)
                if p.npend == 0 {
                    // an edge that it writes may end now
                    mut r = hub_edges_of(g, p)
                }
                mut r = 1
            }
            if pend != 0 && how == 2 {
                mut r = hub_unwork(g, p, e, m)
                mut r = 1
            }
        }
    }
}

// How many results of the part p wait for their copies.
fn part_pends(p: *Part) (r: i64) {
    mut r = p.npend
}
