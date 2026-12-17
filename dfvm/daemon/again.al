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
// again in the same order.  With several copies of a node the order may be
// another one.  Then the hub looks up each value among those that are known,
// and holds new ones back until all known ones have come.
//
// All of this belongs to the state of the graph: the standby does the same
// with its copy of the record.

// === What is known ===
//
// What came from a part over one edge, or its output (136 bytes):
//   +0   1 when it comes again in the same order
//   +8   how many units (values or lines) are known, +16 their digest
//   +24  how many came since the part started the last time, +32 the digest
//   +40  how many of the known ones have not come again yet
//   +48  with any order: the table of the known ones, 16 bytes each: the
//        hash (0: free), how often it is known | how often it has not come
//        again yet << 32; +56 how many fit, +64 how many are there
//   +72  a buffer: new units that wait until all known ones have come,
//        +96 how many
//   +104 output: a buffer with the line that has only begun

fn echo_new(order: i64) (r: i64) {
    mut r = __malloc(136)
    __mem_store(r, order)
}

fn echo_free(k: i64) (r: i64) {
    mut r = 0
    if k != 0 {
        if __mem_load(k + 56) > 0 {
            mut r = __release(__mem_load(k + 48), __mem_load(k + 56) * 16)
        }
        mut r = buf_free(k + 72)
        mut r = buf_free(k + 104)
        mut r = __release(k, 136)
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
fn echo_find(k: i64, h: i64) (r: i64) {
    let mask: i64 = __mem_load(k + 56) - 1
    let t: i64 = __mem_load(k + 48)
    let i: i64 = (h >> 7) & mask
    while __mem_load(t + i * 16) != 0 && __mem_load(t + i * 16) != h {
        mut i = (i + 1) & mask
    }
    mut r = t + i * 16
}

// Room for one more entry in the table.
fn echo_room(k: i64) (r: i64) {
    let cap: i64 = __mem_load(k + 56)
    let old: i64 = __mem_load(k + 48)
    let i: i64 = 0
    mut r = 0
    if __mem_load(k + 64) * 2 >= cap {
        let more: i64 = cap * 2
        if more == 0 {
            mut more = 1024
        }
        __mem_store(k + 48, __malloc(more * 16))
        __mem_store(k + 56, more)
        while i < cap {
            let h: i64 = __mem_load(old + i * 16)
            if h != 0 {
                let a: i64 = echo_find(k, h)
                __mem_store(a, h)
                __mem_store(a + 8, __mem_load(old + i * 16 + 8))
            }
            mut i = i + 1
        }
        if cap > 0 {
            mut r = __release(old, cap * 16)
        }
    }
}

// A unit with the hash h is new, and known from now on.
fn echo_add(k: i64, h: i64) (r: i64) {
    mut r = 0
    __mem_store(k + 8, __mem_load(k + 8) + 1)
    __mem_store(k + 24, __mem_load(k + 24) + 1)
    if __mem_load(k) == 1 {
        __mem_store(k + 16, echo_mix(__mem_load(k + 16), h))
        __mem_store(k + 32, __mem_load(k + 16))
    } else {
        mut r = echo_room(k)
        let a: i64 = echo_find(k, h)
        if __mem_load(a) == 0 {
            __mem_store(a, h)
            __mem_store(k + 64, __mem_load(k + 64) + 1)
        }
        __mem_store(a + 8, __mem_load(a + 8) + 1)
    }
}

// The part starts again: everything that is known has to come again.
fn echo_again(k: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    if k != 0 {
        __mem_store(k + 24, 0)
        __mem_store(k + 32, 0)
        __mem_store(k + 40, __mem_load(k + 8))
        while i < __mem_load(k + 56) {
            let a: i64 = __mem_load(k + 48) + i * 16 + 8
            let n: i64 = __mem_load(a) & 4294967295
            __mem_store(a, n | (n << 32))
            mut i = i + 1
        }
        mut r = buf_free(k + 72)
        __mem_store(k + 96, 0)
        mut r = buf_free(k + 104)
    }
}

// While known units are missing, one with the hash h comes: 1 it is one of
// them, 0 it is new, -1 this is not what came the first time.
fn echo_test(k: i64, h: i64) (r: i64) {
    mut r = 0
    if __mem_load(k) == 1 {
        mut r = 1
        __mem_store(k + 32, echo_mix(__mem_load(k + 32), h))
        if __mem_load(k + 40) == 1 && __mem_load(k + 32) != __mem_load(k + 16) {
            mut r = 0 - 1
        }
    } else {
        let a: i64 = echo_find(k, h)
        if __mem_load(a) == h && (__mem_load(a + 8) >> 32) > 0 {
            __mem_store(a + 8, __mem_load(a + 8) - 4294967296)
            mut r = 1
        }
    }
    if r == 1 {
        __mem_store(k + 24, __mem_load(k + 24) + 1)
        __mem_store(k + 40, __mem_load(k + 40) - 1)
    }
}

// How many known units are missing.
fn echo_left(k: i64) (r: i64) {
    mut r = __mem_load(k + 40)
}

// === The record of a part ===
//
// The fields of a part for this (graph.al has the first 320 bytes):
//   +320 1: there is a record; 2: it was too long; 3: a page that can go on
//        where it was (standby.al); 0: none of this
//   +416 what is known of its output, +424 of its error output
//   +432 1 when it has started once
//   +440 1 while its nodes run (the frame S was sent)
//   +448 1 when everything comes again in the same order
//   +456 how many bytes the record takes, about
//   +480 how many values and lines were known when it was lost, +488 how
//        often it was lost since then and no more was known
//
// of a cell (the first 80 bytes are there):
//   +80  how many values the part may send in all
//   +88  0, or 1 + how many had come from it when nobody read the edge any
//        more (K)
//   +96  what is known of the values that it sent, +104 of those that it
//        gave back
//   +112 a buffer: the values that it got, as in the frame D; +136 how many
//   +144 how much of that it has got since it started the last time, +152
//        how many values
//   +160 bits, since it started the last time: 1 it knows K, 2 it knows E,
//        4 it has said K
//   +168 how many values it was told that it may send, since it started the
//        last time
//
// and of the graph:
//   +544 how many bytes all records take, +552 how many they may take

let g_record: i64 = 268435456   // --record: the longest record of a graph

fn again_why() (r: string) {
    mut r = "this host started again and did not do the same as before: in a graph with a standby, a node outside a group must do the same each time it gets the same values"
}

// The parts of the new graph g that start again get their records.  d is
// the description of the graph.
fn again_setup(g: i64, d: [u8], tape: [i64]) (r: i64) {
    let i: i64 = 0
    let e: i64 = 0
    mut r = 0
    while i < __mem_load(g + 32) {
        let p: i64 = hub_part(g, i)
        if __mem_load(p + 248) == 0 && __mem_load(p + 24) < 3 {
            let nodes: i64 = again_order(g, p, d, tape)
            __mem_store(p + 320, 1)
            __mem_store(p + 448, (nodes >> 32) & 1)
            // the lines of one node come in the same order
            let one: i64 = 0
            if nodes == 4294967297 {
                mut one = 1
            }
            __mem_store(p + 416, echo_new(one))
            __mem_store(p + 424, echo_new(one))
            mut e = 0
            while e < __mem_load(g + 48) {
                let cell: i64 = hub_cell(g, e, i)
                if __mem_load(__mem_load(g + 56) + e * 128 + 64) == 1 {
                    if __mem_load(cell) > 0 {
                        __mem_store(cell + 96, echo_new(__mem_load(p + 448)))
                    }
                    if __mem_load(cell + 8) > 0 {
                        __mem_store(cell + 104, echo_new(0))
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
fn again_order(g: i64, p: i64, d: [u8], tape: [i64]) (r: i64) {
    let nodes: i64 = json_member(d, tape, 0, "nodes")
    let edges: i64 = __mem_load(g + 48)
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
fn again_more(g: i64, p: i64, n: i64) (r: i64) {
    __mem_store(p + 456, __mem_load(p + 456) + n)
    __mem_store(g + 544, __mem_load(g + 544) + n)
    mut r = 0
}

// Give the record of the part p back.
fn again_free(g: i64, p: i64) (r: i64) {
    let e: i64 = 0
    mut r = 0
    while e < __mem_load(g + 48) {
        let cell: i64 = hub_cell(g, e, __mem_load(p + 8))
        mut r = echo_free(__mem_load(cell + 96))
        mut r = echo_free(__mem_load(cell + 104))
        mut r = buf_free(cell + 112)
        __mem_store(cell + 96, 0)
        __mem_store(cell + 104, 0)
        mut e = e + 1
    }
    mut r = echo_free(__mem_load(p + 416))
    mut r = echo_free(__mem_load(p + 424))
    __mem_store(p + 416, 0)
    __mem_store(p + 424, 0)
}

// 1 when the part p runs and has caught up.
fn again_there(g: i64, p: i64) (r: i64) {
    let e: i64 = 0
    mut r = __mem_load(p + 440)
    if r == 1 {
        if echo_left(__mem_load(p + 416)) + echo_left(__mem_load(p + 424)) > 0 {
            mut r = 0
        }
    }
    while e < __mem_load(g + 48) && r == 1 {
        let cell: i64 = hub_cell(g, e, __mem_load(p + 8))
        if __mem_load(cell + 136) != __mem_load(cell + 152) {
            mut r = 0
        }
        if __mem_load(cell + 96) != 0 {
            if echo_left(__mem_load(cell + 96)) > 0 {
                mut r = 0
            }
        }
        if __mem_load(cell + 104) != 0 {
            if echo_left(__mem_load(cell + 104)) > 0 {
                mut r = 0
            }
        }
        mut e = e + 1
    }
}

// The records are too long: the part with the longest one goes on without
// it, as soon as it has caught up.
fn again_trim(g: i64) (r: i64) {
    let i: i64 = 0
    let most: i64 = 0
    mut r = 0
    if __mem_load(g + 544) > __mem_load(g + 552) && __mem_load(g + 72) == 1 {
        while i < __mem_load(g + 32) {
            let q: i64 = hub_part(g, i)
            if __mem_load(q + 320) == 1 {
                if most == 0 {
                    mut most = q
                } else {
                    if __mem_load(q + 456) > __mem_load(most + 456) {
                        mut most = q
                    }
                }
            }
            mut i = i + 1
        }
        if most != 0 {
            if again_there(g, most) == 1 && (__mem_load(most + 64) & 8) == 0 {
                mut r = again_more(g, most, 0 - __mem_load(most + 456))
                mut r = again_tail(g, most, 79, 1)
                mut r = again_tail(g, most, 88, 1)
                mut r = again_free(g, most)
                __mem_store(most + 320, 2)
                let b: i64 = hub_host(g, most)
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
fn again_values(g: i64, p: i64, e: i64, s: [u8], count: i64) (r: i64) {
    let i: i64 = __mem_load(p + 8)
    let x: i64 = __mem_load(g + 56) + e * 128
    let cell: i64 = hub_cell(g, e, i)
    let k: i64 = __mem_load(cell + 96)
    let msg: i64 = __mem_load(x + 8)
    let at: i64 = 0
    let n: i64 = 0
    let v: i64 = 0
    mut r = 1
    if __mem_load(x + 96) == 1 {
        // nobody reads it: they only count
        __mem_store(k + 24, __mem_load(k + 24) + count)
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
                        mut v = again_buf(k + 72)
                        mut v = buf_add(k + 72, s[at..at + size])
                        __mem_store(k + 96, __mem_load(k + 96) + 1)
                        mut known = 2
                    }
                    if known == 0 - 1 {
                        mut v = hub_over(g, again_why(), p)
                        mut n = count
                    }
                    if known == 1 && echo_left(k) == 0 {
                        mut v = again_release(g, p, e)
                    }
                }
                if known == 0 {
                    __mem_store(cell + 24, __mem_load(cell + 24) - 1)
                    if __mem_load(cell + 24) < 0 || __mem_load(cell) != 1 {
                        mut r = 0
                    } else {
                        mut v = again_known(g, p, k, h)
                        mut r = hub_values(g, e, i, s[at..at + size], 1)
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
fn again_buf(b: i64) (r: i64) {
    mut r = 1
    if __mem_load(b + 16) == 0 {
        mut r = buf_init(b, 4096)
    }
}

// One more known unit of the part p.
fn again_known(g: i64, p: i64, k: i64, h: i64) (r: i64) {
    let had: i64 = __mem_load(k + 56)
    mut r = echo_add(k, h)
    if __mem_load(k + 56) != had {
        mut r = again_more(g, p, (__mem_load(k + 56) - had) * 16)
    }
}

// All known values of the edge e have come again: what had to wait goes
// on.
fn again_release(g: i64, p: i64, e: i64) (r: i64) {
    let x: i64 = __mem_load(g + 56) + e * 128
    let cell: i64 = hub_cell(g, e, __mem_load(p + 8))
    let k: i64 = __mem_load(cell + 96)
    let n: i64 = __mem_load(k + 96)
    let s: [u8] = buf_view(k + 72)
    let at: i64 = 0
    mut r = 0
    if n > 0 {
        while at < s.len {
            let size: i64 = again_size(__mem_load(x + 8), s.ptr + at)
            mut r = again_known(g, p, k, echo_hash(s.ptr + at, size))
            mut at = at + size
        }
        // the part may send as many more: it was told that already
        __mem_store(cell + 80, __mem_load(cell + 80) + n)
        mut r = hub_values(g, e, 255, s, n)
        mut r = buf_free(k + 72)
        __mem_store(k + 96, 0)
    }
}

// The count values s of the edge e come back from the part p, which has
// finished early: those that it gave back before are in the queue, or were.
fn again_back(g: i64, p: i64, e: i64, s: [u8], count: i64) (r: i64) {
    let x: i64 = __mem_load(g + 56) + e * 128
    let k: i64 = __mem_load(hub_cell(g, e, __mem_load(p + 8)) + 104)
    let at: i64 = 0
    let n: i64 = 0
    let v: i64 = 0
    mut r = 1
    while n < count && r == 1 {
        let size: i64 = 8
        if at + 8 <= s.len {
            mut size = again_size(__mem_load(x + 8), s.ptr + at)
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
fn again_credit(g: i64, p: i64, e: i64) (r: i64) {
    let cell: i64 = hub_cell(g, e, __mem_load(p + 8))
    let k: i64 = __mem_load(cell + 96)
    let told: i64 = __mem_load(cell + 168)
    // a value that waits has its own one more
    let more: i64 = __mem_load(cell + 80) + __mem_load(k + 96) - told
    let came: i64 = __mem_load(k + 24) + __mem_load(k + 96)
    mut r = 0
    if __mem_load(p + 440) == 1 && (__mem_load(cell + 160) & 1) == 0 && more > 0 {
        if told - came < __mem_load(__mem_load(g + 56) + e * 128 + 16) {
            __mem_store(cell + 168, told + more)
            mut r = hub_head(part_out(p), 67, e, more, 0)
            mut r = part_wake(p)
        }
    }
}

// Tell the part p that nobody reads the edge e, but not before it has sent
// as many values as it had sent when that was known the first time: it
// may depend on it how many values it sends.
fn again_closed(g: i64, p: i64, e: i64) (r: i64) {
    let cell: i64 = hub_cell(g, e, __mem_load(p + 8))
    let bits: i64 = __mem_load(cell + 160)
    mut r = 0
    if __mem_load(cell + 88) > 0 && (bits & 1) == 0 && __mem_load(p + 440) == 1 {
        if __mem_load(__mem_load(cell + 96) + 24) >= __mem_load(cell + 88) - 1 {
            __mem_store(cell + 160, bits | 1)
            mut r = hub_head(part_out(p), 75, e, 0, 0)
            mut r = part_wake(p)
        }
    }
}

// Send the part p what it has not got of the edge e since it started, as
// much as it can take, and say when no more comes.
fn again_feed(g: i64, p: i64, e: i64) (r: i64) {
    let x: i64 = __mem_load(g + 56) + e * 128
    let cell: i64 = hub_cell(g, e, __mem_load(p + 8))
    let msg: i64 = __mem_load(x + 8)
    let n: i64 = __mem_load(cell + 136)
    let reads: i64 = __mem_load(cell + 8)
    mut r = 0
    if __mem_load(p + 440) == 1 && reads > 0 {
        if (__mem_load(cell + 160) & 4) == 0 {
            let can: i64 = __mem_load(cell + 16) + n - __mem_load(cell + 152)
            while __mem_load(cell + 152) < n && can > 0 {
                // a frame of about 256 KiB at most
                let b: i64 = part_out(p)
                let from: i64 = __mem_load(cell + 144)
                let at: i64 = from
                let k: i64 = 0
                while __mem_load(cell + 152) + k < n && k < can && at - from < 262144 {
                    mut at = at + again_size(msg, buf_ptr(cell + 112) + at)
                    mut k = k + 1
                }
                mut r = hub_head(b, 68, e, k, at - from)
                mut r = buf_bytes(b, buf_ptr(cell + 112) + from, at - from)
                mut r = part_wake(p)
                mut can = can - k
                __mem_store(cell + 144, at)
                __mem_store(cell + 152, __mem_load(cell + 152) + k)
            }
        } else {
            // it has finished early; the first time it had more values by
            // then than now: they are for others, too
            if __mem_load(cell + 152) < n {
                if reads == 2 {
                    let s: [u8] = buf_view(cell + 112)
                    mut r = again_back(g, p, e, s[__mem_load(cell + 144)..], n - __mem_load(cell + 152))
                }
                __mem_store(cell + 144, buf_len(cell + 112))
                __mem_store(cell + 152, n)
            }
        }
        // the end of the edge; a part that finished early the first time
        // says that again before
        let early: i64 = __mem_load(cell + 160) & 4
        if __mem_load(cell + 152) == n && (reads == 4 || (reads != 1 && early != 0)) && (__mem_load(cell + 160) & 2) == 0 {
            __mem_store(cell + 160, __mem_load(cell + 160) | 2)
            mut r = hub_head(part_out(p), 69, e, 0, 0)
            mut r = part_wake(p)
        }
    }
}

// The same for a frame without values that the hub has for the part p.
fn again_send(g: i64, p: i64, kind: i64, e: i64, count: i64) (r: i64) {
    let cell: i64 = hub_cell(g, e, __mem_load(p + 8))
    mut r = 0
    if kind == 67 {
        __mem_store(cell + 80, __mem_load(cell + 80) + count)
        mut r = again_credit(g, p, e)
    }
    if kind == 75 {
        __mem_store(cell + 88, __mem_load(__mem_load(cell + 96) + 8) + 1)
        mut r = again_closed(g, p, e)
    }
    if kind == 69 {
        mut r = again_feed(g, p, e)
    }
}

// A frame about the edge e from the part p, which has a record: 1, or 0
// when it is not right.  See hub_about_edge.
fn again_about(g: i64, p: i64, kind: i64, e: i64, count: i64, s: [u8]) (r: i64) {
    let x: i64 = __mem_load(g + 56) + e * 128
    let cell: i64 = hub_cell(g, e, __mem_load(p + 8))
    let writes: i64 = __mem_load(cell)
    let reads: i64 = __mem_load(cell + 8)
    let v: i64 = 0
    mut r = 0
    if kind == 68 && writes > 0 {
        mut r = again_values(g, p, e, s, count)
    }
    if kind == 69 && writes > 0 {
        mut r = 1
        if echo_left(__mem_load(cell + 96)) > 0 && __mem_load(x + 96) == 0 {
            mut v = hub_over(g, again_why(), p)
        }
        __mem_store(cell, 2)
    }
    if kind == 67 && reads > 0 {
        __mem_store(cell + 16, __mem_load(cell + 16) + count)
        if __mem_load(cell + 16) <= __mem_load(cell + 40) {
            mut r = 1
        }
        mut v = again_feed(g, p, e)
    }
    if kind == 75 && reads > 0 {
        mut r = 1
        __mem_store(cell + 160, __mem_load(cell + 160) | 4)
        if reads == 1 {
            __mem_store(cell + 8, 2)
        }
        mut v = again_feed(g, p, e)
    }
    if kind == 66 && reads > 0 {
        mut r = 1
        if reads <= 2 {
            mut r = again_back(g, p, e, s, count)
        }
    }
    if kind == 70 && reads > 0 {
        mut r = 1
        if reads == 2 {
            __mem_store(cell + 8, 3)
            if echo_left(__mem_load(cell + 104)) > 0 {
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
    mut r = 0 - 1
    while k < s.len && r < 0 {
        mut k = k + 1
        if s[k - 1] == 10 || k - i == 65536 {
            mut r = k
        }
    }
}

// The output s of the part p: which is 79 or 88.
fn again_text(g: i64, p: i64, which: i64, s: [u8]) (r: i64) {
    let k: i64 = __mem_load(p + 416)
    if which == 88 {
        mut k = __mem_load(p + 424)
    }
    mut r = again_buf(k + 104)
    mut r = buf_add(k + 104, s)
    let t: [u8] = buf_view(k + 104)
    let from: i64 = 0       // what is new and not shown yet begins there
    let at: i64 = 0
    let end: i64 = again_unit(t, 0)
    while end > 0 && __mem_load(g + 72) < 2 {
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
    mut r = buf_drop(k + 104, at)
}

// One unit t of it: 0 when it is new and may be shown, 1 when it is not to
// be shown.
fn again_line(g: i64, p: i64, which: i64, k: i64, t: [u8]) (r: i64) {
    let h: i64 = echo_hash(t.ptr, t.len)
    let v: i64 = 0
    mut r = 0
    if echo_left(k) > 0 {
        mut v = echo_test(k, h)
        mut r = 1
        if v == 0 {
            mut v = again_buf(k + 72)
            mut v = buf_add(k + 72, t)
            if buf_len(k + 72) > 16777216 {
                mut v = hub_over(g, again_why(), p)
            }
            mut v = 0
        }
        if v == 0 - 1 {
            mut v = hub_over(g, again_why(), p)
        }
        if v == 1 && echo_left(k) == 0 && buf_len(k + 72) > 0 {
            // all known lines have come: those that had to wait
            let s: [u8] = buf_view(k + 72)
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
            mut v = buf_free(k + 72)
        }
    } else {
        mut v = again_known(g, p, k, h)
    }
}

// No more output comes: the line without an end.  When all is well (good is
// 1) all known lines must have come.
fn again_tail(g: i64, p: i64, which: i64, good: i64) (r: i64) {
    let k: i64 = __mem_load(p + 416)
    if which == 88 {
        mut k = __mem_load(p + 424)
    }
    let t: [u8] = buf_view(k + 104)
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
        if buf_len(k + 72) > 0 {
            mut r = hub_text(g, p, which, buf_view(k + 72))
        }
        if t.len > 0 {
            mut r = hub_text(g, p, which, t)
        }
    }
    mut r = buf_free(k + 72)
    mut r = buf_free(k + 104)
}

// === Lost, and there again ===

// 1 when more is known of the part p than when it was lost the last time.
fn again_new(g: i64, p: i64) (r: i64) {
    let n: i64 = __mem_load(__mem_load(p + 416) + 8) + __mem_load(__mem_load(p + 424) + 8)
    let e: i64 = 0
    while e < __mem_load(g + 48) {
        let cell: i64 = hub_cell(g, e, __mem_load(p + 8))
        mut n = n + __mem_load(cell + 136)
        if __mem_load(cell + 96) != 0 {
            mut n = n + __mem_load(__mem_load(cell + 96) + 8)
        }
        mut e = e + 1
    }
    mut r = n > __mem_load(p + 480)
    __mem_store(p + 480, n)
}

// The part p is lost: from its next start on it does everything again.
fn again_lost(g: i64, p: i64) (r: i64) {
    let e: i64 = 0
    mut r = 0
    while e < __mem_load(g + 48) {
        let cell: i64 = hub_cell(g, e, __mem_load(p + 8))
        mut r = echo_again(__mem_load(cell + 96))
        mut r = echo_again(__mem_load(cell + 104))
        __mem_store(cell + 144, 0)
        __mem_store(cell + 152, 0)
        __mem_store(cell + 160, 0)
        __mem_store(cell + 168, 0)
        mut e = e + 1
    }
    mut r = echo_again(__mem_load(p + 416))
    mut r = echo_again(__mem_load(p + 424))
    __mem_store(p + 440, 0)
}

// The nodes of the part p run, the first time or again: what is to be
// sent behind the frame S.
fn again_go(g: i64, p: i64) (r: i64) {
    let i: i64 = __mem_load(p + 8)
    let first: i64 = 1 - __mem_load(p + 432)
    let e: i64 = 0
    mut r = 0
    __mem_store(p + 432, 1)
    __mem_store(p + 440, 1)
    while e < __mem_load(g + 48) {
        let x: i64 = __mem_load(g + 56) + e * 128
        let cell: i64 = hub_cell(g, e, i)
        if __mem_load(x + 64) == 1 {
            if __mem_load(cell) > 0 {
                if first == 1 {
                    __mem_store(cell + 24, __mem_load(x + 16))
                    __mem_store(cell + 80, __mem_load(x + 16))
                }
                mut r = again_credit(g, p, e)
                mut r = again_closed(g, p, e)
            }
            if __mem_load(cell + 8) > 0 {
                if first == 0 {
                    // nothing of what it had is taken yet
                    __mem_store(cell + 16, __mem_load(cell + 40) - __mem_load(cell + 136))
                }
                mut r = again_feed(g, p, e)
            }
        }
        mut e = e + 1
    }
    mut r = part_wake(p)
}
