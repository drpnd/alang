// lib/graph/link.al: a file of lib/graph.al, which imports it: the link
// of a part to its daemon: the frames that go out and come in; and what
// web/graph.js calls.

// --- the link to the daemon ------------------------------------------------

fn graph_again(n: i64) (r: i64) {
    mut r = 0
    if n == -4 { mut r = 1 }
    if __target_os() == TARGET_LINUX {
        if n == -11 { mut r = 1 }
    } else if n == -35 { mut r = 1 }
}

fn graph_lost() (r: i64) {
    mut r = graph_fail("the connection to the daemon is gone")
}

// The 16 bytes of a frame in front of its payload of len bytes.
fn graph_head(p: i64, kind: i64, e: i64, count: i64, len: i64) (r: i64) {
    __mem_store(p, len | (kind << 32) | (e << 48))
    __mem_store(p + 8, count)
    mut r = 0
}

// A frame with room for a payload of len bytes, as a message.
fn graph_frame(kind: i64, e: i64, count: i64, len: i64) (r: msg) {
    mut r = msg_new(16 + len)
    if r == 0 { let s: i64 = graph_fail("not enough memory") }
    let h: i64 = graph_head(r + 16, kind, e, count, len)
}

// How many bytes the message m takes in a frame, and put it there.
fn graph_item_size(n: i64) (r: i64) {
    mut r = 8 + (n + 7) / 8 * 8
}
fn graph_item_put(p: i64, m: msg) (r: i64) {
    let n: i64 = msg_len(m)
    __mem_store(p, n)
    if n % 8 != 0 { __mem_store(p + 8 + n / 8 * 8, 0) }
    let e: i64 = msg_move(p + 8, m + 16, n)
    mut e = msg_free(m)
    mut r = graph_item_size(n)
}

// A frame of the kind with values that wait in the channel c, at most max
// of them.
fn graph_batch(kind: i64, i: i64, c: i64, max: i64) (r: msg) {
    let e = &g_gr_edge[i]
    let n: i64 = __chan_len(c)
    let k: i64 = 0
    let p: i64 = 0
    if n > max { mut n = max }
    if graph_wide(e) == 0 {
        if n > 8192 { mut n = 8192 }
        mut r = graph_frame(kind, i, n, n * 8)
        while k < n {
            __mem_store(r + 32 + k * 8, __chan_recv(c))
            mut k = k + 1
        }
    } else {
        // whole messages, up to about 256 KiB
        if n > 64 { mut n = 64 }
        let list: i64 = __alloca(512)
        let size: i64 = 0
        while k < n {
            mut p = graph_far(e, __chan_recv(c))
            __mem_store(list + k * 8, p)
            mut size = size + graph_item_size(msg_len(p))
            mut k = k + 1
            if size >= 262144 { mut n = k }
        }
        mut r = graph_frame(kind, i, n, size)
        mut p = r + 32
        mut k = 0
        while k < n {
            mut p = p + graph_item_put(p, __mem_load(list + k * 8))
            mut k = k + 1
        }
    }
}

// One value as a frame.
fn graph_one(kind: i64, i: i64, v: i64) (r: msg) {
    let e = &g_gr_edge[i]
    if graph_wide(e) == 0 {
        mut r = graph_frame(kind, i, 1, 8)
        __mem_store(r + 32, v)
    } else {
        let m: i64 = graph_far(e, v)
        mut r = graph_frame(kind, i, 1, graph_item_size(msg_len(m)))
        let n: i64 = graph_item_put(r + 32, m)
    }
}

// Sends the values that nodes here write to edge i, as many as may go.
coro graph_sender(i: i64) {
    let e = &g_gr_edge[i]
    let c: i64 = e.wr
    let more: i64 = e.may
    let may: i64 = 0
    let open: i64 = 1
    let s: i64 = 0
    let f: msg = 0
    while __chan_wait_recv(c) == 1 {
        while may == 0 && open == 1 {
            if __chan_wait_recv(more) == 1 {
                mut may = may + __chan_recv(more)
            } else {
                // nobody reads the edge any more
                mut open = 0
                mut s = __chan_close(c)
            }
        }
        if open == 1 {
            mut f = graph_batch('D', i, c, may)
            mut may = may - (__mem_load(f + 24) & 4294967295)
            mut s = __chan_send_b(g_gr_out, f)
        } else {
            mut s = graph_free(e, __chan_recv(c))
        }
    }
    mut s = __chan_send_b(g_gr_out, graph_frame('E', i, 0, 0))
}

// Passes the values that came for the nodes here on to them, and says how
// many more may come: as many as the nodes have taken.  So the daemon
// knows when all values of an edge are taken, and not before that does it
// end the edge on several hosts: a node may finish early and leave its
// values to the others.
coro graph_receiver(i: i64) (r: stream<i32>) {
    let e = &g_gr_edge[i]
    let came: i64 = e.came
    let c: i64 = e.rd
    let size: i64 = e.room
    let me: i64 = __coro_self()
    let passed: i64 = 0
    let told: i64 = 0
    let left: i64 = 0
    let s: i64 = 0
    let v: i64 = 0
    let open: i64 = 1
    while open == 1 {
        // one look at what is left decides all: a node may take a value
        // at any time
        mut left = __chan_len(c)
        mut v = passed - left - told
        if __atomic_load(&e.gone) == 1 { mut v = 0 }
        if v > 0 && (left == 0 || v * 2 >= size) {
            mut s = __chan_send_b(g_gr_out, graph_frame('C', i, v, 0))
            mut told = told + v
        } else if __chan_len(came) == 0 && left > 0 && __atomic_load(&e.gone) == 0 {
            // wait until a node takes one
            __mem_store(me + 40, c)
            __mem_store(me + 32, 4)
            yield 0
            __mem_store(me + 32, 0)
        } else if __chan_wait_recv(came) == 1 {
            mut v = __chan_recv(came)
            if __chan_send_b(c, v) == 1 {
                mut passed = passed + 1
            } else {
                mut s = __chan_send_b(g_gr_out, graph_one('B', i, v))
            }
        } else {
            mut open = 0
        }
    }
    if __atomic_load(&e.gone) == 1 {
        while __chan_len(c) > 0 {
            mut s = __chan_send_b(g_gr_out, graph_batch('B', i, c, 8192))
        }
        mut s = __chan_send_b(g_gr_out, graph_frame('F', i, 0, 0))
    } else {
        mut s = __chan_close(c)
    }
}

// Writes the frames, several small ones at once.
coro graph_writer() {
    let b: *Buf = __malloc(24)
    let s: i64 = buf_init(b, 131072)
    let at: i64 = 0
    let k: i64 = 0
    while __chan_wait_recv(g_gr_out) == 1 {
        mut s = graph_gather(b)
        mut at = 0
        while at < buf_len(b) {
            mut k = __os_write(0, buf_ptr(b) + at, buf_len(b) - at)
            if k > 0 {
                mut at = at + k
            } else if graph_again(k) == 1 { mut s = io_wait_write(0) } else { mut s = graph_lost() }
        }
        mut s = buf_clear(b)
    }
    if __target_os() != TARGET_WEB { mut s = __os_exit(0) }
}
fn graph_gather(b: *Buf) (r: i64) {
    while __chan_len(g_gr_out) > 0 && buf_len(b) < 65536 {
        let f: msg = __chan_recv(g_gr_out)
        mut r = buf_bytes(b, f + 16, msg_len(f))
        if r == 0 { mut r = graph_fail("not enough memory") }
        mut r = msg_free(f)
    }
    mut r = 0
}

// Read what is there from the daemon: -1 when nothing is.
fn graph_read() (r: i64) {
    mut r = buf_room(g_gr_in, 65536)
    if r == 0 { mut r = graph_fail("not enough memory") }
    let n: i64 = __os_read(0, buf_ptr(g_gr_in) + buf_len(g_gr_in), 65536)
    mut r = 0
    if n > 0 {
        mut g_gr_in.len = buf_len(g_gr_in) + n
        mut r = graph_frames()
    } else if graph_again(n) == 1 { mut r = -1 } else { mut r = graph_lost() }
}
coro graph_reader() {
    let s: i64 = 0
    while 1 == 1 {
        mut s = io_wait_read(0)
        mut s = graph_read()
    }
}

// Every whole frame in the buffer g_gr_in.
fn graph_frames() (r: i64) {
    let p: i64 = buf_ptr(g_gr_in)
    let n: i64 = buf_len(g_gr_in)
    let at: i64 = 0
    let len: i64 = 0
    let more: i64 = 1
    while more == 1 {
        mut more = 0
        if at + 16 <= n {
            mut len = __mem_load(p + at) & 4294967295
            if at + 16 + len <= n {
                mut r = graph_got(p + at, len)
                mut at = at + 16 + len
                mut more = 1
            }
        }
    }
    if at > 0 { mut r = buf_drop(g_gr_in, at) }
    mut r = 0
}

// The frame at address p with len bytes of payload.  The channels have
// room for all the daemon may send, so nothing here waits.
fn graph_got(p: i64, len: i64) (r: i64) {
    let h: i64 = __mem_load(p)
    let kind: i64 = (h >> 32) & 255
    let i: i64 = (h >> 48) & 65535
    let count: i64 = __mem_load(p + 8) & 4294967295
    let e: *GraphEdge = 0
    let bad: i64 = 0
    // checkpoints (checkpoint.al) count the frames that came
    mut g_gr_fin = g_gr_fin + 1
    if kind == 'S' {
        mut g_gr_run = 1
        if len != g_gr_edges * 8 { mut bad = 1 }
        while i < g_gr_edges && bad == 0 {
            let edge = &g_gr_edge[i]
            mut edge.room = __mem_load(p + 16 + i * 8)
            mut i = i + 1
        }
    } else if kind == 'W' {
        // every other part has ended well (graph_ends)
        if g_gr_word == 0 || __chan_send(g_gr_word, 1) != 1 { mut bad = 1 }
    } else if kind == 'I' || kind == 'H' || kind == 'T' || kind == 'L' {
        // checkpoints (checkpoint.al)
        mut bad = graph_ck_frame(kind, count, p + 16, len)
    } else if i >= g_gr_edges { mut bad = 1 } else { mut e = &g_gr_edge[i] }
    if e != 0 {
        let came: i64 = e.came
        let more: i64 = e.may
        if g_gr_group == 1 {
            // the values go to graph_worker at once
            mut came = e.rd
            mut more = 0
            if kind == 'K' && e.writers > 0 {
                __atomic_store(&e.may, 1)
                mut more = 1
            }
        }
        if kind == 'D' || kind == 'E' { if came == 0 { mut bad = 1 } }
        if kind == 'C' || kind == 'K' { if more == 0 { mut bad = 1 } }
        if kind < 'C' || kind > 'K' { mut bad = 1 }
        if bad == 0 {
            if kind == 'D' { mut bad = graph_values(e, p + 16, len, count) }
            if kind == 'E' { mut r = __chan_close(came) }
            if kind == 'C' { if __chan_send(more, count) != 1 { mut bad = 1 } }
            if kind == 'K' && g_gr_group == 0 { mut r = __chan_close(more) }
        }
    }
    if bad == 1 { mut r = graph_fail("the daemon sent something that does not fit this graph") }
    mut r = 0
}

// The count values at address p, len bytes, came for edge e: 0, or 1 when
// they are not right.
fn graph_values(e: *GraphEdge, p: i64, len: i64, count: i64) (r: i64) {
    let k: i64 = 0
    let at: i64 = 0
    let v: i64 = 0
    let n: i64 = 0
    let s: i64 = 0
    mut r = 0
    while k < count && r == 0 {
        if at + 8 > len {
            mut r = 1
        } else {
            mut v = __mem_load(p + at)
            mut at = at + 8
            if graph_wide(e) == 1 {
                mut n = v & 4294967295
                if at + n > len || (e.box > 0 && n != e.box) {
                    mut r = 1
                } else {
                    if e.box > 0 {
                        // a struct came as its bytes
                        mut v = graph_box(p + at, n)
                    } else {
                        mut v = i64(msg_new(n))
                        if v == 0 { mut s = graph_fail("not enough memory") }
                        mut s = msg_move(v + 16, p + at, n)
                    }
                    mut at = at + (n + 7) / 8 * 8
                }
            }
            if r == 0 && g_gr_group == 0 {
                if __chan_send(e.came, v) != 1 { mut r = 1 }
            }
            if r == 0 && g_gr_group == 1 {
                let t: msg = msg_new(16)
                if t == 0 { mut s = graph_fail("not enough memory") }
                __mem_store(t + 16, e.count)
                __mem_store(t + 24, v)
                mut e.count = e.count + 1
                // the copies may have finished: the daemon knows it soon
                mut s = __chan_send(e.rd, t)
            }
        }
        mut k = k + 1
    }
}

// --- for web/graph.js ------------------------------------------------------

// Bytes from the daemon came.  Gives how many coroutines have not
// finished.
export fn graph_page_in(data: [u8]) (r: i64) {
    if g_gr_in == 0 {
        mut r = -1
    } else {
        mut r = buf_bytes(g_gr_in, data.ptr, data.len)
        if r == 0 { mut r = graph_fail("not enough memory") }
        mut r = graph_frames()
        mut r = graph_go()
    }
}
