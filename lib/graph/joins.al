// lib/graph/joins.al: a file of lib/graph.al, which imports it: the
// parts that take two edges or the time: zip, combine_latest, join,
// ticks, window, window_ms, timeout, debounce.

// --- joins, windows and time ----------------------------------------------
//
// zip(F) takes one value of each of its two edges and sends F(a, b), and
// ends with the shorter edge.  combine_latest(F) sends F(a, b) of the
// newest value of each edge whenever one of them gives one, once both have.
// join(KA, KB, N, F) keeps the last N values of each edge and sends F(a, b)
// for every a and b whose keys KA(a) and KB(b) are the same, when the later
// of the two comes.  window(N) gives the values in slices of N, the last
// one shorter.  ticks(MS) gives 0, 1, 2, ... every MS ms, window_ms(MS) a
// slice of the values of every MS ms, timeout(MS, V) the values and V when
// MS ms pass without one, debounce(MS) a value when MS ms pass without a
// newer one: the last of every burst.
//
// combine_latest, join and the parts of time with an edge to read have a
// helper for each edge they read, graph_batcher, which hands what comes
// there on through a channel of their own, p.mid, in batches: 528 bytes
// of the heap with the number of the edge, how many values (-1: the edge
// has ended) and up to 64 values.  A part of time waits for a batch or for
// its time on one end of a socket pair, p.bell, and the helper writes a
// byte to the other end, p.ring, behind every batch.  A slice that window
// or window_ms sends is the reader's: free(xs) gives it back.

const GRAPH_BATCH = 528

// The value v of the edge with the number k that the part p reads is
// dropped.
fn graph_drop_in(p: *GraphPart, k: i64, v: i64) (r: i64) {
    mut r = 0
    if k == 0 {
        mut r = graph_drop(p, v)
    } else {
        mut r = graph_drop_word(p.in2, v)
    }
}

// window: the value v goes behind those of the window so far.  A struct is
// copied into the slice, a number takes the bytes of an element.
fn graph_win_put(p: *GraphPart, v: i64) (r: i64) {
    let size: i64 = p.y
    if p.wn >= p.wcap {
        let room: i64 = p.wcap * 2
        if room < 64 { mut room = 64 }
        if p.kind == GRAPH_PART_WINDOW && room > p.x { mut room = p.x }
        let w: i64 = __malloc(room * size)
        if w == 0 { mut r = graph_fail("not enough memory") }
        if p.wn > 0 { mut r = msg_move(w, p.win, p.wn * size) }
        if p.wcap > 0 { mut r = __release(p.win, p.wcap * size) }
        mut p.win = w
        mut p.wcap = room
    }
    let at: i64 = p.win + p.wn * size
    if p.in_box > 0 {
        mut r = msg_move(at, v, size)
        mut r = __heap_free(v, p.in_box)
    } else if p.z == 1 {
        let fs: [f32] = view([f32], at, 1)
        mut fs[0] = f32(__f64_from_bits(v))
    } else {
        for k in 0..size { __byte_store(at, k, (v >> (k * 8)) & 255) }
    }
    mut p.wn = p.wn + 1
    mut r = 0
}

// window: the slice of the values so far, as make([T], n) would give it,
// in a box for the edge; the window starts again empty.
fn graph_win_take(p: *GraphPart) (r: i64) {
    let n: i64 = p.wn * p.y
    let s: i64 = 0
    if n == 0 { mut n = 1 }
    let data: i64 = __malloc(n)
    if data == 0 { mut s = graph_fail("not enough memory") }
    if p.wn > 0 { mut s = msg_move(data, p.win, p.wn * p.y) }
    mut r = __heap_alloc(16)
    if r == 0 { mut s = graph_fail("not enough memory") }
    __mem_store(r, data)
    __mem_store(r + 8, p.wn)
    mut p.wn = 0
}

// The slice in the box v, which window sent, goes back with the box.
fn graph_win_release(p: *GraphPart, v: i64) (r: i64) {
    let n: i64 = __mem_load(v + 8) * p.y
    if n == 0 { mut n = 1 }
    mut r = __release(__mem_load(v), n)
}

// The values of the window that were not sent go back, and its memory.
fn graph_win_free(p: *GraphPart) (r: i64) {
    mut r = 0
    if p.in_box == 0 && p.in_msg == 1 {
        for i in 0..p.wn { mut r = msg_free(__mem_load(p.win + i * 8)) }
    }
    if p.wcap > 0 { mut r = __release(p.win, p.wcap * p.y) }
    mut p.wcap = 0
    mut p.wn = 0
    mut r = 0
}

// The channel of batches of the part p and a helper for every edge it
// reads; with bell 1 also the socket pair it waits on.
fn graph_paired(p: *GraphPart, bell: i64) (r: i64) {
    mut p.mid = __chan_create(4)
    if p.mid == 0 { mut r = graph_fail("not enough memory") }
    if bell == 1 {
        if __target_os() == TARGET_WEB { mut r = graph_part_fail(p, "a page has no clock for parts of time such as", p.name) }
        let fds: i64 = __alloca(8)
        if __socket_pair(1, 1, 0, fds) != 0 { mut r = graph_fail("graph: no socket pair for a part of time") }
        mut p.bell = __mem_load(fds) & 4294967295
        mut p.ring = __mem_load(fds) >> 32
        mut r = __fcntl_set_nonblock(p.bell)
        mut r = __fcntl_set_nonblock(p.ring)
        // SO_NOSIGPIPE on macOS; MSG_NOSIGNAL does it elsewhere
        if __target_os() == TARGET_MACOS {
            let o: i64 = __alloca(8)
            __mem_store(o, 1)
            mut r = __socket_setsockopt(p.ring, 65535, 4130, o, 4)
        }
    }
    if p.nin > 0 {
        mut p.helpers = graph_mem(p.nin * 8)
        for k in 0..p.nin {
            let c: i64 = __coro_create(graph_batcher, p, k)
            __mem_store(p.helpers + k * 8, c)
            if g_gr_mk != 0 {
                mut r = graph_link_add(c, g_gr_mk, -1)
            } else {
                mut g_gr_left = g_gr_left + 1
            }
            mut r = graph_help(c)
        }
    }
    mut r = 0
}

// The helper for the edge number k that the part p reads: batches of what
// comes there to p.mid, and a last one with -1 at its end.
coro graph_batcher(p: *GraphPart, k: i64) {
    let from: i64 = __mem_load(p.ins + k * 8)
    let go: i64 = 1
    let s: i64 = 0
    let flags: i64 = 0
    if __target_os() == TARGET_LINUX { mut flags = 16384 }
    if __target_os() == TARGET_FREEBSD { mut flags = 131072 }
    let one: i64 = __malloc(8)
    __mem_store(one, 1)
    while go == 1 {
        let b: i64 = __heap_alloc(GRAPH_BATCH)
        if b == 0 { mut s = graph_fail("not enough memory") }
        __mem_store(b, k)
        let m: i64 = -1
        if __chan_wait_recv(from) == 1 { mut m = __chan_recv_n(from, b + 16, 64) }
        __mem_store(b + 8, m)
        if m < 0 { mut go = 0 }
        if m == 0 {
            mut s = __heap_free(b, GRAPH_BATCH)
        } else if __chan_send_b(p.mid, b) != 1 {
            // the part has ended
            for i in 0..m { mut s = graph_drop_in(p, k, __mem_load(b + 16 + i * 8)) }
            mut s = __heap_free(b, GRAPH_BATCH)
            mut go = 0
        } else if p.ring > 0 { mut s = __socket_send(p.ring, one, 1, flags) }
    }
    if p.ring > 0 { mut s = __os_close(p.ring) }
    mut s = __release(one, 8)
}

// What is left in p.mid when the part has ended early: its batches go back,
// and their values.
fn graph_mid_drop(p: *GraphPart) (r: i64) {
    mut r = __chan_close(p.mid)
    while __chan_len(p.mid) > 0 {
        let b: i64 = __chan_recv(p.mid)
        if b != 0 {
            let m: i64 = __mem_load(b + 8)
            for i in 0..m { mut r = graph_drop_in(p, __mem_load(b), __mem_load(b + 16 + i * 8)) }
            mut r = __heap_free(b, GRAPH_BATCH)
        }
    }
    mut r = 0
}

// zip(F): one value of each edge, F(a, b) of them.
coro graph_zip(p: *GraphPart) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let a: i64 = __mem_load(p.ins)
    let b: i64 = __mem_load(p.ins + 8)
    let to: i64 = __mem_load(p.outs)
    let f: i64 = p.f
    let va: i64 = p.buf
    let vb: i64 = p.buf + 512
    let open: i64 = 1
    let s: i64 = 0
    let go: i64 = 1
    // p.pend says where it is, p.pm how many values of a it has, p.pgot
    // how many of b, and p.psent how many results are sent: a checkpoint
    // keeps them, and a zip that goes on from one begins there
    while go == 1 {
        if p.pend == 0 {
            if open == 1 && __chan_wait_recv(a) == 1 {
                mut p.pm = __chan_recv_n(a, va, 64)
                mut p.pgot = 0
                mut p.pend = 1
            } else {
                mut go = 0
            }
        } else if p.pend == 1 {
            if p.pgot < p.pm && open == 1 {
                if __chan_wait_recv(b) == 1 {
                    mut p.pgot = p.pgot + __chan_recv_n(b, vb + p.pgot * 8, p.pm - p.pgot)
                } else {
                    mut open = 0
                }
            } else {
                let got: i64 = p.pgot
                for i in got..p.pm { mut s = graph_drop_in(p, 0, __mem_load(va + i * 8)) }
                for i in 0..got { __mem_store(va + i * 8, __call_fn(f, __mem_load(va + i * 8), __mem_load(vb + i * 8))) }
                mut p.psent = 0
                mut p.pend = 2
            }
        } else {
            let got: i64 = p.pgot
            while p.psent < got {
                let w: i64 = __chan_send_n(to, va + p.psent * 8, got - p.psent)
                if w > 0 {
                    mut p.psent = p.psent + w
                } else if w < 0 {
                    for i in p.psent..got { mut s = graph_drop_out(p, __mem_load(va + i * 8)) }
                    mut p.psent = got
                    mut open = 0
                } else {
                    __mem_store(me + 40, to)
                    __mem_store(me + 32, 1)
                    yield 0
                    __mem_store(me + 32, 0)
                }
            }
            mut p.pend = 0
        }
    }
}

// combine_latest(F) and join(KA, KB, N, F): the batches of both edges, as
// they come.
coro graph_pairs(p: *GraphPart) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let to: i64 = __mem_load(p.outs)
    let f: i64 = p.f
    let left: i64 = p.nin
    let dead: i64 = 0
    let s: i64 = 0
    // combine_latest: the newest value of each edge (p.have has a bit for
    // each that has one); join: the last N values of each edge, and their
    // keys: two rings of N pairs, how many each has and where the next
    // goes.  They are in p.keep and p.keepr, where a checkpoint finds them,
    // or puts them before the part starts.
    let have: i64 = p.have
    let late: i64 = p.keep
    let n: i64 = p.z
    if p.kind == GRAPH_PART_JOIN && n < 1 { mut s = graph_part_fail(p, "join keeps N values of each edge, and N is 1 or more, not", __str_fmt_int(n)) }
    if p.kind == GRAPH_PART_COMBINE { mut n = 0 }
    if late == 0 {
        mut late = __malloc(48)
        if late == 0 { mut s = graph_fail("not enough memory") }
        for k in 0..6 { __mem_store(late + k * 8, 0) }
        mut p.keep = late
    }
    let ring: i64 = p.keepr
    if n > 0 && ring == 0 {
        mut ring = __malloc(n * 32)
        if ring == 0 { mut s = graph_fail("not enough memory") }
        mut p.keepr = ring
    }
    let count: i64 = late + 16
    let next: i64 = late + 32
    // what it sends, up to 64 at once, and the matches of one value
    let out: i64 = __malloc((64 + n) * 8)
    if out == 0 { mut s = graph_fail("not enough memory") }
    let cnt: i64 = 0
    while left > 0 && dead == 0 {
        let b: i64 = __chan_recv_b(p.mid)
        let k: i64 = __mem_load(b)
        let m: i64 = __mem_load(b + 8)
        if m < 0 { mut left = left - 1 }
        for i in 0..m {
            let v: i64 = __mem_load(b + 16 + i * 8)
            if dead == 1 {
                mut s = graph_drop_in(p, k, v)
            } else {
                if p.kind == GRAPH_PART_COMBINE {
                    if (have >> k) & 1 == 1 { mut s = graph_drop_in(p, k, __mem_load(late + k * 8)) }
                    __mem_store(late + k * 8, v)
                    mut have = have | (1 << k)
                    mut p.have = have
                    if have == 3 {
                        __mem_store(out + cnt * 8, __call_fn(f, __mem_load(late), __mem_load(late + 8)))
                        mut cnt = cnt + 1
                    }
                } else {
                    let key: i64 = 0
                    if k == 0 { mut key = __call_fn(p.x, v) } else { mut key = __call_fn(p.y, v) }
                    // the other ring
                    let o: i64 = ring + (1 - k) * n * 16
                    for j in 0..__mem_load(count + (1 - k) * 8) {
                        if __mem_load(o + j * 16 + 8) == key {
                            let w: i64 = __mem_load(o + j * 16)
                            if k == 0 {
                                __mem_store(out + cnt * 8, __call_fn(f, v, w))
                            } else {
                                __mem_store(out + cnt * 8, __call_fn(f, w, v))
                            }
                            mut cnt = cnt + 1
                        }
                    }
                    // into its own ring, in the place of the oldest one
                    let mine: i64 = ring + k * n * 16
                    let at: i64 = __mem_load(next + k * 8)
                    if __mem_load(count + k * 8) == n {
                        mut s = graph_drop_in(p, k, __mem_load(mine + at * 16))
                    } else {
                        __mem_store(count + k * 8, __mem_load(count + k * 8) + 1)
                    }
                    __mem_store(mine + at * 16, v)
                    __mem_store(mine + at * 16 + 8, key)
                    mut at = at + 1
                    if at == n { mut at = 0 }
                    __mem_store(next + k * 8, at)
                }
                if cnt >= 64 || (i == m - 1 && cnt > 0) {
                    let sent: i64 = 0
                    while sent < cnt {
                        let w: i64 = __chan_send_n(to, out + sent * 8, cnt - sent)
                        if w > 0 {
                            mut sent = sent + w
                        } else if w < 0 {
                            for j in sent..cnt { mut s = graph_drop_out(p, __mem_load(out + j * 8)) }
                            mut sent = cnt
                            mut dead = 1
                        } else {
                            __mem_store(me + 40, to)
                            __mem_store(me + 32, 1)
                            yield 0
                            __mem_store(me + 32, 0)
                        }
                    }
                    mut cnt = 0
                }
            }
        }
        mut s = __heap_free(b, GRAPH_BATCH)
    }
    if dead == 1 { mut s = graph_mid_drop(p) }
    // what it kept
    for k in 0..2 {
        if (have >> k) & 1 == 1 { mut s = graph_drop_in(p, k, __mem_load(late + k * 8)) }
        for j in 0..__mem_load(count + k * 8) { mut s = graph_drop_in(p, k, __mem_load(ring + (k * n + j) * 16)) }
    }
    if ring != 0 { mut s = __release(ring, n * 32) }
    mut s = __release(out, (64 + n) * 8)
    mut s = __release(late, 48)
}

// ticks(MS), window_ms(MS), timeout(MS, V) and debounce(MS): what comes and
// the time.
coro graph_timed(p: *GraphPart) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let to: i64 = __mem_load(p.outs)
    let kind: i64 = p.kind
    let s: i64 = 0
    if p.x < 1 { mut s = graph_part_fail(p, "the time is 1 ms or more, not", __str_fmt_int(p.x)) }
    let step: i64 = p.x * 1000000
    let now: i64 = __clock_ns()
    // when it acts next; 0: when a value comes
    let due: i64 = now + step
    if kind == GRAPH_PART_DEBOUNCE { mut due = 0 }
    let open: i64 = 1
    if kind == GRAPH_PART_TICKS { mut open = 0 }
    let dead: i64 = 0
    // ticks: the next number; from a checkpoint the one it keeps
    let tick: i64 = p.ckpos
    let held: i64 = 0
    let has: i64 = 0
    let out: i64 = p.buf + 512
    let cnt: i64 = 0
    let junk: i64 = __malloc(64)
    if junk == 0 { mut s = graph_fail("not enough memory") }
    while dead == 0 && (open == 1 || kind == GRAPH_PART_TICKS) {
        // a checkpoint holds ticks here
        if g_gr_ckw != 0 && kind == GRAPH_PART_TICKS {
            while __atomic_load(g_gr_ckw) != 0 { mut s = __chan_wait_recv(__mem_load(g_gr_ckw + 8)) }
        }
        // what came
        while open == 1 && __chan_len(p.mid) > 0 {
            let b: i64 = __chan_recv(p.mid)
            if b != 0 {
                let m: i64 = __mem_load(b + 8)
                if m < 0 { mut open = 0 }
                for i in 0..m {
                    let v: i64 = __mem_load(b + 16 + i * 8)
                    if kind == GRAPH_PART_WINDOW_MS { mut s = graph_win_put(p, v) }
                    if kind == GRAPH_PART_TIMEOUT {
                        __mem_store(out + cnt * 8, v)
                        mut cnt = cnt + 1
                    }
                    if kind == GRAPH_PART_DEBOUNCE {
                        if has == 1 { mut s = graph_drop(p, held) }
                        mut held = v
                        mut has = 1
                    }
                }
                mut s = __heap_free(b, GRAPH_BATCH)
                if m > 0 {
                    if kind == GRAPH_PART_TIMEOUT { mut due = __clock_ns() + step }
                    if kind == GRAPH_PART_DEBOUNCE { mut due = __clock_ns() + step }
                }
            }
        }
        mut now = __clock_ns()
        if due != 0 && now >= due {
            if kind == GRAPH_PART_TICKS {
                __mem_store(out + cnt * 8, tick)
                mut cnt = cnt + 1
                mut tick = tick + 1
            }
            if kind == GRAPH_PART_WINDOW_MS {
                __mem_store(out + cnt * 8, graph_win_take(p))
                mut cnt = cnt + 1
            }
            if kind == GRAPH_PART_TIMEOUT {
                let v: i64 = p.y
                if p.in_box > 0 && v != 0 { mut v = graph_box(v, p.in_box) }
                if p.in_msg == 1 && v != 0 { mut v = i64(msg_of(msg_bytes(v))) }
                __mem_store(out + cnt * 8, v)
                mut cnt = cnt + 1
            }
            if kind == GRAPH_PART_DEBOUNCE {
                if has == 1 {
                    __mem_store(out + cnt * 8, held)
                    mut cnt = cnt + 1
                    mut has = 0
                }
                mut due = 0
            } else {
                mut due = due + step
                if due <= now { mut due = now + step }
            }
        }
        // at the end: the last window and the value held back
        if open == 0 && kind != GRAPH_PART_TICKS {
            if kind == GRAPH_PART_WINDOW_MS && p.wn > 0 {
                __mem_store(out + cnt * 8, graph_win_take(p))
                mut cnt = cnt + 1
            }
            if kind == GRAPH_PART_DEBOUNCE && has == 1 {
                __mem_store(out + cnt * 8, held)
                mut cnt = cnt + 1
                mut has = 0
            }
        }
        let sent: i64 = 0
        while sent < cnt {
            let w: i64 = __chan_send_n(to, out + sent * 8, cnt - sent)
            if w > 0 {
                mut sent = sent + w
            } else if w < 0 {
                for j in sent..cnt { mut s = graph_drop_out(p, __mem_load(out + j * 8)) }
                mut sent = cnt
                mut dead = 1
            } else {
                __mem_store(me + 40, to)
                __mem_store(me + 32, 1)
                yield 0
                __mem_store(me + 32, 0)
            }
        }
        mut cnt = 0
        // the next tick, which a checkpoint keeps
        if kind == GRAPH_PART_TICKS { mut p.ckpos = tick }
        // wait for a batch or for the time
        if dead == 0 && (open == 1 || kind == GRAPH_PART_TICKS) && (kind == GRAPH_PART_TICKS || __chan_len(p.mid) == 0) {
            if due == 0 {
                mut s = io_wait_read(p.bell)
            } else {
                mut s = io_wait_read_until(p.bell, due)
            }
            mut s = __os_read(p.bell, junk, 64)
        }
    }
    if dead == 1 && kind != GRAPH_PART_TICKS { mut s = graph_mid_drop(p) }
    if has == 1 { mut s = graph_drop(p, held) }
    if kind == GRAPH_PART_WINDOW_MS { mut s = graph_win_free(p) }
    mut s = __os_close(p.bell)
    if kind == GRAPH_PART_TICKS { mut s = __os_close(p.ring) }
    mut s = __release(junk, 64)
}
