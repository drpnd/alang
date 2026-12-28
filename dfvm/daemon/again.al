// again.al: hosts outside groups that start again (a part of dfvmd.al)
//
// A node outside a group keeps what it knows from one value to the next,
// and nobody has a copy of that.  In a graph with a standby (standby.al)
// such a part can start again all the same, on this daemon or on the one
// that takes the graph over: from its beginning, with the same values as
// before.  For this the hub keeps a record of the part:
//
//   - every value that it gave to the part, edge by edge
//   - how many values the part may send for each edge
//   - what came from the part: how many values of each edge and a digest
//     of them, and the same for the lines of its output
//
// The second time the part gets all values again, as fast as it takes
// them.  What it sends is compared with what is known: as long as it is the
// same it is left out, and then the part has caught up, and what it sends
// is new.  So every value and every line counts once.
//
// This is right when the nodes do the same again with the same values.  A
// node that does not (it reads the clock, or a file that has changed) is
// found by the comparison, and the graph ends with an error.
//
// In a part in which each edge has one writer and one reader, all comes
// again in the same order.  With several copies of a node, or with spawn,
// the order may be another one.  Then the hub looks up each value among those that are known,
// and holds new ones back until all known ones have come.
//
// All of this belongs to the state of the graph: the standby does the same
// with its copy of the record.

// === What is known ===
//
// What came from a part over one edge, or its output.
struct Echo {
    order: i64,         // 1 when it comes again in the same order
    known: i64,         // how many units (values or lines) are known
    digest: i64,        // their digest
    came: i64,          // how many came since the part started the
                        // last time
    came_digest: i64,   // their digest
    missing: i64,       // how many of the known ones have not come
                        // again yet
    table: *Seen,       // with any order: the table of the known ones
    table_size: i64,    // how many fit
    table_used: i64,    // how many are there
    waiting: Buf,       // new units that wait until all known ones
                        // have come
    nwaiting: i64,      // how many
    line: Buf,          // output: the line that has only begun
    spare: i64
}

// A unit in the table of an echo.
struct Seen {
    hash: i64,          // 0: the place is free
    counts: i64         // how often it is known | how often it has not
                        // come again yet << 32
}

fn echo_new(order: i64) (r: *Echo) {
    mut r = __malloc(__size_of(Echo))
    mut r.order = order
}

fn echo_free(k: *Echo) (r: i64) {
    mut r = 0
    if k != 0 {
        if k.table_size > 0 {
            mut r = __release(k.table, k.table_size * __size_of(Seen))
        }
        mut r = buf_free(&k.waiting)
        mut r = buf_free(&k.line)
        mut r = __release(k, __size_of(Echo))
    }
}

// The hash of n bytes at address p, never 0.
fn echo_hash(p: i64, n: i64) (r: i64) {
    let i: i64 = 0
    let w: i64 = 0
    let h: i64 = n + 0x1B873593CC9E2D51
    while i + 8 <= n {
        mut h = (h ^ __mem_load(p + i)) * 0x2545F4914F6CDD1D
        mut h = h ^ ((h >> 29) & 0x7FFFFFFFF)
        mut i = i + 8
    }
    while i < n {
        mut w = (w << 8) | __byte_load(p, i)
        mut i = i + 1
    }
    mut h = (h ^ w) * 0x2545F4914F6CDD1D
    mut r = h ^ ((h >> 32) & 0xFFFFFFFF)
    if r == 0 {
        mut r = 1
    }
}

// The digest d with one more hash h behind it.
fn echo_mix(d: i64, h: i64) (r: i64) {
    mut r = (d ^ h) * 0x2545F4914F6CDD1D
    mut r = (r ^ ((r >> 31) & 0x1FFFFFFFF)) + 0x1B873593CC9E2D51
}

// The place of the hash h in the table: its entry, or a free one.
fn echo_find(k: *Echo, h: i64) (r: *Seen) {
    let mask: i64 = k.table_size - 1
    let t: *Seen = k.table
    let i: i64 = (h >> 7) & mask
    while t[i].hash != 0 && t[i].hash != h {
        mut i = (i + 1) & mask
    }
    mut r = &t[i]
}

// Room for one more entry in the table.
fn echo_room(k: *Echo) (r: i64) {
    let cap: i64 = k.table_size
    let old: *Seen = k.table
    let i: i64 = 0
    mut r = 0
    if k.table_used * 2 >= cap {
        let more: i64 = cap * 2
        if more == 0 {
            mut more = 1024
        }
        mut k.table = __malloc(more * __size_of(Seen))
        mut k.table_size = more
        while i < cap {
            let h: i64 = old[i].hash
            if h != 0 {
                let a: *Seen = echo_find(k, h)
                mut a.hash = h
                mut a.counts = old[i].counts
            }
            mut i = i + 1
        }
        if cap > 0 {
            mut r = __release(old, cap * __size_of(Seen))
        }
    }
}

// A unit with the hash h is new, and known from now on.
fn echo_add(k: *Echo, h: i64) (r: i64) {
    mut r = 0
    mut k.known = k.known + 1
    mut k.came = k.came + 1
    if k.order == 1 {
        mut k.digest = echo_mix(k.digest, h)
        mut k.came_digest = k.digest
    } else {
        mut r = echo_room(k)
        let a: *Seen = echo_find(k, h)
        if a.hash == 0 {
            mut a.hash = h
            mut k.table_used = k.table_used + 1
        }
        mut a.counts = a.counts + 1
    }
}

// The part starts again: everything that is known has to come again.
fn echo_again(k: *Echo) (r: i64) {
    let i: i64 = 0
    mut r = 0
    if k != 0 {
        mut k.came = 0
        mut k.came_digest = 0
        mut k.missing = k.known
        while i < k.table_size {
            let a: *Seen = &k.table[i]
            let n: i64 = a.counts & 4294967295
            mut a.counts = n | (n << 32)
            mut i = i + 1
        }
        mut r = buf_free(&k.waiting)
        mut k.nwaiting = 0
        mut r = buf_free(&k.line)
    }
}

// While known units are missing, one with the hash h comes: 1 it is one of
// them, 0 it is new, -1 this is not what came the first time.
fn echo_test(k: *Echo, h: i64) (r: i64) {
    mut r = 0
    if k.order == 1 {
        mut r = 1
        mut k.came_digest = echo_mix(k.came_digest, h)
        if k.missing == 1 && k.came_digest != k.digest {
            mut r = -1
        }
    } else {
        let a: *Seen = echo_find(k, h)
        if a.hash == h && (a.counts >> 32) > 0 {
            mut a.counts = a.counts - 4294967296
            mut r = 1
        }
    }
    if r == 1 {
        mut k.came = k.came + 1
        mut k.missing = k.missing - 1
    }
}

// How many known units are missing.
fn echo_left(k: *Echo) (r: i64) {
    mut r = k.missing
}

// === The record of a part ===
//
// The fields of a part for this are those of the struct Part (graph.al)
// from again on (not those of a page), those of a cell from send_all on,
// and record_bytes and record_most of the graph.

let g_record: i64 = 268435456   // --record: the longest record of a graph

fn again_why() (r: string) {
    mut r = "this host started again and did not do the same as before: in a graph with a standby, a node outside a group must do the same each time it gets the same values"
}

// The parts of the new graph g that start again get their records.  d is
// the description of the graph.
fn again_setup(g: *Graph, d: [u8], tape: [i64]) (r: i64) {
    let i: i64 = 0
    let e: i64 = 0
    mut r = 0
    while i < g.nparts {
        let p: *Part = hub_part(g, i)
        if p.group == 0 && p.kind < 3 {
            let nodes: i64 = again_order(g, p, d, tape)
            mut p.again = 1
            mut p.same_order = (nodes >> 32) & 1
            // the lines of one node come in the same order
            let one: i64 = 0
            if nodes == 4294967297 {
                mut one = 1
            }
            mut p.echo_out = echo_new(one)
            mut p.echo_err = echo_new(one)
            mut e = 0
            while e < g.nedges {
                let cell: *Cell = hub_cell(g, e, i)
                if edge_of(g, e).hub == 1 {
                    if cell.writes > 0 {
                        mut cell.echo_sent = echo_new(p.same_order)
                    }
                    if cell.reads > 0 {
                        mut cell.echo_back = echo_new(0)
                    }
                }
                mut e = e + 1
            }
        }
        mut i = i + 1
    }
}

// How many nodes the part p has, | 1 << 32 when each of them is one
// coroutine and each edge has at most one of them at each end.
fn again_order(g: *Graph, p: *Part, d: [u8], tape: [i64]) (r: i64) {
    let nodes: i64 = json_member(d, tape, 0, "nodes")
    let edges: i64 = g.nedges
    let used: i64 = __malloc(edges * 2 + 8)
    let i: i64 = 0
    let n: i64 = 0
    let order: i64 = 1
    let e: i64 = 0
    while i < json_count(tape, nodes) {
        let o: i64 = json_item(tape, nodes, i)
        let host: i64 = hub_string(d, tape, json_member(d, tape, o, "host"))
        if hub_part_has(p, cs(host)) == 1 {
            mut n = n + 1
            if json_int(d, tape, json_member(d, tape, o, "copies")) != 1 {
                mut order = 0
            }
            // the copies that spawn starts run side by side
            if json_bool(tape, json_member(d, tape, o, "spawn")) == 1 {
                mut order = 0
            }
            let way: i64 = 0
            while way < 2 {
                let list: i64 = json_member(d, tape, o, "writes")
                if way == 1 {
                    mut list = json_member(d, tape, o, "reads")
                }
                let k: i64 = 0
                while k < json_count(tape, list) {
                    let a: i64 = json_int(d, tape, json_item(tape, list, k)) * 2 + way
                    if __byte_load(used, a) == 1 {
                        mut order = 0
                    }
                    __byte_store(used, a, 1)
                    mut k = k + 1
                }
                mut way = way + 1
            }
        }
        mut e = cat_free(host)
        mut i = i + 1
    }
    mut e = __release(used, edges * 2 + 8)
    mut r = n | (order << 32)
}

// The record of the part p is n bytes longer.
fn again_more(g: *Graph, p: *Part, n: i64) (r: i64) {
    mut p.record_bytes = p.record_bytes + n
    mut g.record_bytes = g.record_bytes + n
    mut r = 0
}

// Give the record of the part p back.
fn again_free(g: *Graph, p: *Part) (r: i64) {
    let e: i64 = 0
    mut r = 0
    while e < g.nedges {
        let cell: *Cell = hub_cell(g, e, p.no)
        mut r = echo_free(cell.echo_sent)
        mut r = echo_free(cell.echo_back)
        mut r = buf_free(&cell.got)
        mut cell.echo_sent = 0
        mut cell.echo_back = 0
        mut e = e + 1
    }
    mut r = echo_free(p.echo_out)
    mut r = echo_free(p.echo_err)
    mut p.echo_out = 0
    mut p.echo_err = 0
}

// 1 when the part p runs and has caught up.
fn again_there(g: *Graph, p: *Part) (r: i64) {
    let e: i64 = 0
    mut r = p.running
    if r == 1 {
        if echo_left(p.echo_out) + echo_left(p.echo_err) > 0 {
            mut r = 0
        }
    }
    while e < g.nedges && r == 1 {
        let cell: *Cell = hub_cell(g, e, p.no)
        if cell.ngot != cell.got_values {
            mut r = 0
        }
        if cell.echo_sent != 0 {
            if echo_left(cell.echo_sent) > 0 {
                mut r = 0
            }
        }
        if cell.echo_back != 0 {
            if echo_left(cell.echo_back) > 0 {
                mut r = 0
            }
        }
        mut e = e + 1
    }
}

// The records are too long: the part with the longest one goes on without
// it, as soon as it has caught up.
fn again_trim(g: *Graph) (r: i64) {
    let i: i64 = 0
    let most: *Part = 0
    mut r = 0
    if g.record_bytes > g.record_most && g.state == 1 {
        while i < g.nparts {
            let q: *Part = hub_part(g, i)
            if q.again == 1 {
                if most == 0 {
                    mut most = q
                } else if q.record_bytes > most.record_bytes {
                    mut most = q
                }
            }
            mut i = i + 1
        }
        if most != 0 {
            if again_there(g, most) == 1 && (most.bits & 8) == 0 {
                mut r = again_more(g, most, 0 - most.record_bytes)
                mut r = again_tail(g, most, 'O', 1)
                mut r = again_tail(g, most, 'X', 1)
                mut r = again_free(g, most)
                mut most.again = 2
                let b = hub_host(g, most)
                mut r = buf_str(b, ",\"unprotected\":")
                mut r = json_put_cstr(b, again_long())
                mut r = buf_byte(b, '}')
                mut r = hub_line(g, b)
            }
        }
    }
}

fn again_long() (r: string) {
    mut r = "the record of what this host got is too long (--record): the graph ends when this host is lost"
}

// === Values from a part that may have started again ===

// How many bytes the value at address a of a frame takes; the edge has
// messages when msg is 1.
fn again_size(msg: i64, a: i64) (r: i64) {
    mut r = 8
    if msg == 1 {
        mut r = 8 + ((__mem_load(a) & 4294967295) + 7) / 8 * 8
    }
}

// The count values s of the edge e come from the part p, one that writes
// it.  1, or 0 when they are not right.
fn again_values(g: *Graph, p: *Part, e: i64, s: [u8], count: i64) (r: i64) {
    let i: i64 = p.no
    let x: *Edge = edge_of(g, e)
    let cell: *Cell = hub_cell(g, e, i)
    let k: *Echo = cell.echo_sent
    let msg: i64 = x.msgs
    let at: i64 = 0
    let n: i64 = 0
    let v: i64 = 0
    mut r = 1
    if x.unread == 1 {
        // nobody reads it: they only count
        mut k.came = k.came + count
    } else {
        while n < count && r == 1 {
            let size: i64 = 8
            if at + 8 <= s.len {
                mut size = again_size(msg, s.ptr + at)
            }
            if at + size > s.len {
                mut r = 0
            } else {
                let h: i64 = echo_hash(s.ptr + at, size)
                let known: i64 = 0
                if echo_left(k) > 0 {
                    mut known = echo_test(k, h)
                    if known == 0 {
                        // it waits, and so that nothing stops in the
                        // meantime the part may send one more
                        mut v = again_buf(&k.waiting)
                        mut v = buf_add(&k.waiting, s[at..at + size])
                        mut k.nwaiting = k.nwaiting + 1
                        mut known = 2
                    }
                    if known == -1 {
                        mut v = hub_over(g, again_why(), p)
                        mut n = count
                    }
                    if known == 1 && echo_left(k) == 0 {
                        mut v = again_release(g, p, e)
                    }
                }
                if known == 0 {
                    mut cell.may_send = cell.may_send - 1
                    if cell.may_send < 0 || cell.writes != 1 {
                        mut r = 0
                    } else {
                        mut v = again_known(g, p, k, h)
                        mut r = hub_values(g, e, i, s[at..at + size], 1)
                        if x.nrefs > 0 {
                            // its daemon is said to have the objects
                            // that the value names (replicas.al)
                            mut v = hold_note(g, e, hold_store(g, p), s[at..at + size], 1, 0)
                        }
                    }
                }
                mut at = at + size
            }
            mut n = n + 1
        }
    }
    mut v = again_closed(g, p, e)
    mut v = again_credit(g, p, e)
}

// A buffer that may not be there yet.
fn again_buf(b: *Buf) (r: i64) {
    mut r = 1
    if b.cap == 0 {
        mut r = buf_init(b, 4096)
    }
}

// One more known unit of the part p.
fn again_known(g: *Graph, p: *Part, k: *Echo, h: i64) (r: i64) {
    let had: i64 = k.table_size
    mut r = echo_add(k, h)
    if k.table_size != had {
        mut r = again_more(g, p, (k.table_size - had) * 16)
    }
}

// All known values of the edge e have come again: what had to wait goes
// on.
fn again_release(g: *Graph, p: *Part, e: i64) (r: i64) {
    let x: *Edge = edge_of(g, e)
    let cell: *Cell = hub_cell(g, e, p.no)
    let k: *Echo = cell.echo_sent
    let n: i64 = k.nwaiting
    let s: [u8] = buf_view(&k.waiting)
    let at: i64 = 0
    mut r = 0
    if n > 0 {
        while at < s.len {
            let size: i64 = again_size(x.msgs, s.ptr + at)
            mut r = again_known(g, p, k, echo_hash(s.ptr + at, size))
            mut at = at + size
        }
        // the part may send as many more: it was told that already
        mut cell.send_all = cell.send_all + n
        mut r = hub_values(g, e, 255, s, n)
        mut r = buf_free(&k.waiting)
        mut k.nwaiting = 0
    }
}

// The count values s of the edge e come back from the part p, which has
// finished early: those that it gave back before are in the queue, or were.
fn again_back(g: *Graph, p: *Part, e: i64, s: [u8], count: i64) (r: i64) {
    let x: *Edge = edge_of(g, e)
    let k: *Echo = hub_cell(g, e, p.no).echo_back
    let at: i64 = 0
    let n: i64 = 0
    let v: i64 = 0
    mut r = 1
    while n < count && r == 1 {
        let size: i64 = 8
        if at + 8 <= s.len {
            mut size = again_size(x.msgs, s.ptr + at)
        }
        if at + size > s.len {
            mut r = 0
        } else {
            let h: i64 = echo_hash(s.ptr + at, size)
            let known: i64 = 0
            if echo_left(k) > 0 {
                mut known = echo_test(k, h)
            }
            if known == 0 {
                mut v = again_known(g, p, k, h)
                mut r = hub_values(g, e, 255, s[at..at + size], 1)
            }
            mut at = at + size
        }
        mut n = n + 1
    }
}

// Tell the part p how many values of the edge e it may send.  It has room
// for as many frames as the edge has for values: the next one goes when it
// has used enough of what it was told.
fn again_credit(g: *Graph, p: *Part, e: i64) (r: i64) {
    let cell: *Cell = hub_cell(g, e, p.no)
    let k: *Echo = cell.echo_sent
    let told: i64 = cell.told_may
    // a value that waits has its own one more
    let more: i64 = cell.send_all + k.nwaiting - told
    let came: i64 = k.came + k.nwaiting
    mut r = 0
    if p.running == 1 && (cell.bits & 1) == 0 && more > 0 {
        if told - came < edge_of(g, e).size {
            mut cell.told_may = told + more
            mut r = hub_head(part_out(p), 'C', e, more, 0)
            mut r = part_wake(p)
        }
    }
}

// Tell the part p that nobody reads the edge e, but not before it has sent
// as many values as it had sent when that was known the first time: it
// may depend on it how many values it sends.
fn again_closed(g: *Graph, p: *Part, e: i64) (r: i64) {
    let cell: *Cell = hub_cell(g, e, p.no)
    let bits: i64 = cell.bits
    mut r = 0
    if cell.k > 0 && (bits & 1) == 0 && p.running == 1 {
        if cell.echo_sent.came >= cell.k - 1 {
            mut cell.bits = bits | 1
            mut r = hub_head(part_out(p), 'K', e, 0, 0)
            mut r = part_wake(p)
        }
    }
}

// Send the part p what it has not got of the edge e since it started, as
// much as it can take, and say when no more comes.
fn again_feed(g: *Graph, p: *Part, e: i64) (r: i64) {
    let x: *Edge = edge_of(g, e)
    let cell: *Cell = hub_cell(g, e, p.no)
    let msg: i64 = x.msgs
    let n: i64 = cell.ngot
    let reads: i64 = cell.reads
    mut r = 0
    if p.running == 1 && reads > 0 {
        if (cell.bits & 4) == 0 {
            let can: i64 = cell.can_take + n - cell.got_values
            while cell.got_values < n && can > 0 {
                // a frame of about 256 KiB at most
                let b = part_out(p)
                let from: i64 = cell.got_since
                let at: i64 = from
                let k: i64 = 0
                while cell.got_values + k < n && k < can && at - from < 262144 {
                    mut at = at + again_size(msg, buf_ptr(&cell.got) + at)
                    mut k = k + 1
                }
                mut r = hub_head(b, 'D', e, k, at - from)
                mut r = buf_bytes(b, buf_ptr(&cell.got) + from, at - from)
                mut r = part_wake(p)
                mut can = can - k
                mut cell.got_since = at
                mut cell.got_values = cell.got_values + k
            }
        } else {
            // it has finished early; the first time it had more values by
            // then than now: they are for others, too
            if cell.got_values < n {
                if reads == 2 {
                    let s: [u8] = buf_view(&cell.got)
                    mut r = again_back(g, p, e, s[cell.got_since..], n - cell.got_values)
                }
                mut cell.got_since = buf_len(&cell.got)
                mut cell.got_values = n
            }
        }
        // the end of the edge; a part that finished early the first time
        // says that again before
        let early: i64 = cell.bits & 4
        if cell.got_values == n && (reads == 4 || (reads != 1 && early != 0)) && (cell.bits & 2) == 0 {
            mut cell.bits = cell.bits | 2
            mut r = hub_head(part_out(p), 'E', e, 0, 0)
            mut r = part_wake(p)
        }
    }
}

// The same for a frame without values that the hub has for the part p.
fn again_send(g: *Graph, p: *Part, kind: i64, e: i64, count: i64) (r: i64) {
    let cell: *Cell = hub_cell(g, e, p.no)
    mut r = 0
    if kind == 'C' {
        mut cell.send_all = cell.send_all + count
        mut r = again_credit(g, p, e)
    }
    if kind == 'K' {
        mut cell.k = cell.echo_sent.known + 1
        mut r = again_closed(g, p, e)
    }
    if kind == 'E' {
        mut r = again_feed(g, p, e)
    }
}

// A frame about the edge e from the part p, which has a record: 1, or 0
// when it is not right.  See hub_about_edge.
fn again_about(g: *Graph, p: *Part, kind: i64, e: i64, count: i64, s: [u8]) (r: i64) {
    let x: *Edge = edge_of(g, e)
    let cell: *Cell = hub_cell(g, e, p.no)
    let writes: i64 = cell.writes
    let reads: i64 = cell.reads
    let v: i64 = 0
    mut r = 0
    if kind == 'D' && writes > 0 {
        mut r = again_values(g, p, e, s, count)
    }
    if kind == 'E' && writes > 0 {
        mut r = 1
        if echo_left(cell.echo_sent) > 0 && x.unread == 0 {
            mut v = hub_over(g, again_why(), p)
        }
        mut cell.writes = 2
    }
    if kind == 'C' && reads > 0 {
        mut cell.can_take = cell.can_take + count
        if cell.can_take <= cell.untaken {
            mut r = 1
        }
        mut v = again_feed(g, p, e)
    }
    if kind == 'K' && reads > 0 {
        mut r = 1
        mut cell.bits = cell.bits | 4
        if reads == 1 {
            mut cell.reads = 2
        }
        mut v = again_feed(g, p, e)
    }
    if kind == 'B' && reads > 0 {
        mut r = 1
        if reads <= 2 {
            mut r = again_back(g, p, e, s, count)
        }
    }
    if kind == 'F' && reads > 0 {
        mut r = 1
        if reads == 2 {
            mut cell.reads = 3
            if echo_left(cell.echo_back) > 0 {
                mut v = hub_over(g, again_why(), p)
            }
        }
    }
}

// === Output ===
//
// The output of such a part goes to the client in whole lines (or pieces
// of 64 KiB of longer ones): a line is what is compared.

// The end of the unit of the text s that begins at i, or -1 when it has
// only begun.
fn again_unit(s: [u8], i: i64) (r: i64) {
    let k: i64 = i
    mut r = -1
    while k < s.len && r < 0 {
        mut k = k + 1
        if s[k - 1] == '\n' || k - i == 65536 {
            mut r = k
        }
    }
}

// The output s of the part p: which is 79 or 88.
fn again_text(g: *Graph, p: *Part, which: i64, s: [u8]) (r: i64) {
    let k: *Echo = p.echo_out
    if which == 'X' {
        mut k = p.echo_err
    }
    mut r = again_buf(&k.line)
    mut r = buf_add(&k.line, s)
    let t: [u8] = buf_view(&k.line)
    let from: i64 = 0       // what is new and not shown yet begins there
    let at: i64 = 0
    let end: i64 = again_unit(t, 0)
    while end > 0 && g.state < 2 {
        mut r = again_line(g, p, which, k, t[at..end])
        if r != 0 {
            mut from = end
        }
        mut at = end
        mut end = again_unit(t, at)
    }
    if at > from {
        mut r = hub_text(g, p, which, t[from..at])
    }
    mut r = buf_drop(&k.line, at)
}

// One unit t of it: 0 when it is new and may be shown, 1 when it is not to
// be shown.
fn again_line(g: *Graph, p: *Part, which: i64, k: *Echo, t: [u8]) (r: i64) {
    let h: i64 = echo_hash(t.ptr, t.len)
    let v: i64 = 0
    mut r = 0
    if echo_left(k) > 0 {
        mut v = echo_test(k, h)
        mut r = 1
        if v == 0 {
            mut v = again_buf(&k.waiting)
            mut v = buf_add(&k.waiting, t)
            if buf_len(&k.waiting) > 16777216 {
                mut v = hub_over(g, again_why(), p)
            }
            mut v = 0
        }
        if v == -1 {
            mut v = hub_over(g, again_why(), p)
        }
        if v == 1 && echo_left(k) == 0 && buf_len(&k.waiting) > 0 {
            // all known lines have come: those that had to wait
            let s: [u8] = buf_view(&k.waiting)
            let at: i64 = 0
            while at < s.len {
                let end: i64 = again_unit(s, at)
                if end < 0 {
                    mut end = s.len
                }
                mut v = again_known(g, p, k, echo_hash(s.ptr + at, end - at))
                mut at = end
            }
            mut v = hub_text(g, p, which, s)
            mut v = buf_free(&k.waiting)
        }
    } else {
        mut v = again_known(g, p, k, h)
    }
}

// No more output comes: the line without an end.  When all is well (good is
// 1) all known lines must have come.
fn again_tail(g: *Graph, p: *Part, which: i64, good: i64) (r: i64) {
    let k: *Echo = p.echo_out
    if which == 'X' {
        mut k = p.echo_err
    }
    let t: [u8] = buf_view(&k.line)
    mut r = 0
    if good == 1 {
        if t.len > 0 {
            if again_line(g, p, which, k, t) == 0 {
                mut r = hub_text(g, p, which, t)
            }
        }
        if echo_left(k) > 0 {
            mut r = hub_over(g, again_why(), p)
        }
    } else {
        // it failed: what it said may tell why
        if buf_len(&k.waiting) > 0 {
            mut r = hub_text(g, p, which, buf_view(&k.waiting))
        }
        if t.len > 0 {
            mut r = hub_text(g, p, which, t)
        }
    }
    mut r = buf_free(&k.waiting)
    mut r = buf_free(&k.line)
}

// === Lost, and there again ===

// 1 when more is known of the part p than when it was lost the last time.
fn again_new(g: *Graph, p: *Part) (r: i64) {
    let n: i64 = p.echo_out.known + p.echo_err.known
    let e: i64 = 0
    while e < g.nedges {
        let cell: *Cell = hub_cell(g, e, p.no)
        mut n = n + cell.ngot
        if cell.echo_sent != 0 {
            mut n = n + cell.echo_sent.known
        }
        mut e = e + 1
    }
    mut r = n > p.known_when_lost
    mut p.known_when_lost = n
}

// The part p is lost: from its next start on it does everything again.
fn again_lost(g: *Graph, p: *Part) (r: i64) {
    let e: i64 = 0
    mut r = 0
    while e < g.nedges {
        let cell: *Cell = hub_cell(g, e, p.no)
        mut r = echo_again(cell.echo_sent)
        mut r = echo_again(cell.echo_back)
        mut cell.got_since = 0
        mut cell.got_values = 0
        mut cell.bits = 0
        mut cell.told_may = 0
        mut e = e + 1
    }
    mut r = echo_again(p.echo_out)
    mut r = echo_again(p.echo_err)
    mut p.running = 0
}

// The nodes of the part p run, the first time or again: what is to be
// sent behind the frame S.
fn again_go(g: *Graph, p: *Part) (r: i64) {
    let i: i64 = p.no
    let first: i64 = 1 - p.started_once
    let e: i64 = 0
    mut r = 0
    mut p.started_once = 1
    mut p.running = 1
    while e < g.nedges {
        let x: *Edge = edge_of(g, e)
        let cell: *Cell = hub_cell(g, e, i)
        if x.hub == 1 {
            if cell.writes > 0 {
                if first == 1 {
                    mut cell.may_send = x.size
                    mut cell.send_all = x.size
                }
                mut r = again_credit(g, p, e)
                mut r = again_closed(g, p, e)
            }
            if cell.reads > 0 {
                if first == 0 {
                    // nothing of what it had is taken yet
                    mut cell.can_take = cell.untaken - cell.ngot
                }
                mut r = again_feed(g, p, e)
            }
        }
        mut e = e + 1
    }
    mut r = part_wake(p)
}
