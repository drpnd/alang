// checkpoint.al: checkpoints of a graph that runs on several hosts (a part
// of dfvmd.al)
//
// With "checkpoint": NAME in the request (and "every": SECONDS, 60), the
// hub keeps the state of the graph in the file DIR/checkpoints/NAME of
// its own machine every so many seconds, and a request with the same
// program, graph and arguments that finds the file goes on from it.  When
// the graph has ended well, the file goes.  DAEMON.md, "Checkpoints",
// says what a client sees.
//
// A checkpoint is taken at a quiet moment, as in a program alone
// (lib/graph/checkpoint.al): the hub says H to every part, whose sources
// hold; each part says P whenever nothing runs there and every node is
// between two values.  When the last frame of every part is P, the hub
// takes what its queues hold and says T; a part that has got nothing but
// T since its P answers Y with what it keeps, else Y without it, and a
// new P comes when it is quiet again.  When all have answered with what
// they keep, the checkpoint is whole: nothing was on the way between the
// hub and a part, since each link keeps the order of its frames.  The hub
// writes it, and says L: the sources go on.
//
// The file, numbers with the lowest byte first:
//
//   "AGD1", 4 bytes the version (1), 8 bytes the number of the checkpoint
//   the description of the graph and the arguments (4 bytes length, text)
//   4 bytes how many edges, and for each what its queue held: 8 bytes how
//   many values, 8 bytes how many bytes, and the bytes as in the queue
//   4 bytes how many parts, and for each its name and what it keeps (4
//   bytes length, and the payload of its frame Y: "AGP1" ...)
//
// What a part keeps of an edge to or from another host ('R', what came
// and its nodes have not taken; 'W', what they sent that has not gone) is
// the hub's when the graph goes on: the first goes in front of what the
// queue held, the second behind it, and the parts start with nothing on
// those edges.  Only what runs on the machine of the hub (its part here)
// may read or write files and connections in such a graph, and a page, a
// standby and edges directly between daemons do not go with checkpoints.

// The name of a checkpoint: letters, digits, '.', '_' and '-', 1 to 64 of
// them, not beginning with '.'.
fn ck_name_ok(name: i64) (r: i64) {
    let n: i64 = buf_cstr_len(name)
    let i: i64 = 0
    mut r = 1
    if n < 1 || n > 64 || __byte_load(name, 0) == '.' {
        mut r = 0
    }
    while i < n {
        let c: i64 = __byte_load(name, i)
        if (c < 'a' || c > 'z') && (c < 'A' || c > 'Z') && (c < '0' || c > '9') && c != '.' && c != '_' && c != '-' {
            mut r = 0
        }
        mut i = i + 1
    }
}

// The arguments of the graph as one text, a line each, into b.
fn ck_args_text(b: *Buf, args: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < 1000 && __mem_load(args + 16 + i * 8) != 0 {
        mut r = buf_str(b, __mem_load(args + 16 + i * 8))
        mut r = buf_byte(b, '\n')
        mut i = i + 1
    }
}

// 4 bytes of v, the lowest first; and back.
fn ck_u32(b: *Buf, v: i64) (r: i64) {
    let k: i64 = 0
    mut r = 0
    while k < 4 {
        mut r = buf_byte(b, (v >> (k * 8)) & 255)
        mut k = k + 1
    }
}
fn ck_get32(p: i64) (r: i64) {
    let k: i64 = 0
    mut r = 0
    while k < 4 {
        mut r = r | (__byte_load(p, k) << (k * 8))
        mut k = k + 1
    }
}

// A text of n bytes at p into b, behind its length.
fn ck_text(b: *Buf, p: i64, n: i64) (r: i64) {
    mut r = ck_u32(b, n)
    mut r = buf_bytes(b, p, n)
}

// Behind the text at at (4 bytes its length, and its bytes), or 0 when it
// does not end before end.
fn ck_past(at: i64, end: i64) (r: i64) {
    mut r = 0
    if end - at >= 4 {
        if ck_get32(at) <= end - at - 4 {
            mut r = at + 4 + ck_get32(at)
        }
    }
}

// 1 when the n bytes at p are values as the queue of an edge has them,
// count of them: a word (with the length of a message in its lower half,
// when msgs is 1) and the bytes, in whole words.
fn ck_queue_whole(p: i64, n: i64, count: i64, msgs: i64) (r: i64) {
    let at: i64 = 0
    let k: i64 = 0
    mut r = 1
    while at < n && r == 1 {
        let len: i64 = 8
        if n - at < 8 {
            mut r = 0
        } else {
            if msgs == 1 {
                mut len = ((__mem_load(p + at) & 4294967295) + 7) / 8 * 8
            }
            if len > n - at - 8 {
                mut r = 0
            }
        }
        mut at = at + 8 + len
        mut k = k + 1
    }
    if k != count {
        mut r = 0
    }
}

// 1 when what a part kept (the payload of its frame Y, n bytes at p) is
// whole as far as the hub reads it: its entries end where it ends, and
// the values of an entry 'R' or 'W' (what came over an edge between hosts,
// and what was to go) lie in their entry, a word each on an edge of words.
fn ck_kept_whole(g: *Graph, p: i64, n: i64) (r: i64) {
    let end: i64 = p + n
    let at: i64 = p + 8
    let k: i64 = 0
    mut r = 1
    if n < 8 {
        mut r = 0
    }
    while r == 1 && k < ck_get32(p + 4) {
        if end - at < 16 {
            mut r = 0
        } else if ck_get32(at + 12) > end - at - 16 {
            mut r = 0
        } else {
            let kind: i64 = __byte_load(at, 0)
            let e: i64 = ck_get32(at + 4)
            let last: i64 = at + 16 + ck_get32(at + 12)
            if (kind == 'R' || kind == 'W') && e < g.nedges {
                let v: i64 = at + 16
                let j: i64 = 0
                while r == 1 && j < ck_get32(at + 8) {
                    let next: i64 = ck_past(v, last)
                    if next == 0 {
                        mut r = 0
                    } else if edge_of(g, e).msgs != 1 && next - v != 12 {
                        // (a word: its length, 8, and its 8 bytes)
                        mut r = 0
                    }
                    mut v = next
                    mut j = j + 1
                }
            }
            mut at = last
        }
        mut k = k + 1
    }
}

// 1 when the checkpoint of n bytes at p is whole: every length and every
// count in it is one of this file, of the edges of the graph g and of
// what their queues hold.  A file is the daemon's own, but what the parts
// kept came from other daemons, and all of it is read with these lengths
// when the graph goes on (hub_ck_queues, ck_into_queue, hub_pop).
fn ck_whole(g: *Graph, p: i64, n: i64) (r: i64) {
    let end: i64 = p + n
    let at: i64 = ck_past(p + 16, end)
    let i: i64 = 0
    mut r = 1
    if at != 0 {
        mut at = ck_past(at, end)
    }
    // the edges: as many as the graph has, and their queues
    if at == 0 || end - at < 4 {
        mut r = 0
    } else if ck_get32(at) != g.nedges {
        mut r = 0
    }
    mut at = at + 4
    while r == 1 && i < g.nedges {
        if end - at < 16 {
            mut r = 0
        } else {
            let bytes: i64 = __mem_load(at + 8)
            if bytes < 0 || bytes > end - at - 16 {
                mut r = 0
            } else {
                mut r = ck_queue_whole(at + 16, bytes, __mem_load(at), edge_of(g, i).msgs)
                mut at = at + 16 + bytes
            }
        }
        mut i = i + 1
    }
    // the parts: the name of each and what it kept
    if r == 1 && end - at < 4 {
        mut r = 0
    }
    if r == 1 {
        let parts: i64 = ck_get32(at)
        mut at = at + 4
        mut i = 0
        while r == 1 && i < parts {
            let kept: i64 = ck_past(at, end)
            if kept == 0 {
                mut r = 0
            } else {
                mut at = ck_past(kept, end)
                if at == 0 {
                    mut r = 0
                } else if at - kept > 4 {
                    mut r = ck_kept_whole(g, kept + 4, at - kept - 4)
                }
            }
            mut i = i + 1
        }
    }
    if r == 1 && at != end {
        mut r = 0
    }
}

// The request asks for checkpoints: "checkpoint": NAME, "every": SECONDS.
// 1 when that is right (and the checkpoint that is there, if any, is of
// this graph and these arguments), else 0 with the answer sent.
fn hub_ck_ask(g: *Graph, c: *Http, s: [u8], tape: [i64]) (r: i64) {
    let n: i64 = json_member(s, tape, 0, "checkpoint")
    let every: i64 = json_member(s, tape, 0, "every")
    let e: i64 = 0
    let i: i64 = 0
    mut r = 1
    if n >= 0 {
        let name: i64 = 0
        if json_kind(tape, n) == JSON_STRING {
            mut name = hub_string(s, tape, n)
        }
        mut g.ck_ms = 60000
        if every >= 0 {
            mut g.ck_ms = json_int(s, tape, every) * 1000
            if json_kind(tape, every) != JSON_NUMBER || g.ck_ms < 1000 {
                mut r = 0
                mut e = refuse(c, 400, "every: the seconds between two checkpoints, 1 or more")
            }
        }
        if r == 1 && (name == 0 || ck_name_ok(name) == 0) {
            mut r = 0
            mut e = refuse(c, 400, "checkpoint: a name of letters, digits, '.', '_' and '-' (64 at most), the file DIR/checkpoints/NAME of the hub")
        }
        if r == 1 && json_member(s, tape, 0, "standby") >= 0 {
            mut r = 0
            mut e = refuse(c, 400, "checkpoint: a graph with a standby has no checkpoints (yet)")
        }
        if r == 1 && g.direct == 1 {
            mut r = 0
            mut e = refuse(c, 400, "checkpoint: a graph with edges directly between daemons has no checkpoints (yet)")
        }
        while r == 1 && i < g.nparts {
            if hub_part(g, i).kind == 3 {
                mut r = 0
                mut e = refuse(c, 400, "checkpoint: a graph with a page has no checkpoints")
            }
            mut i = i + 1
        }
        if r == 1 {
            let dir: i64 = cat(g_dir, "/checkpoints", 0)
            mut e = proc_mkdir(dir)
            mut g.ck_path = cat(dir, "/", name)
            mut e = cat_free(dir)
            mut r = hub_ck_read(g, c)
        }
        if name != 0 {
            mut e = cat_free(name)
        }
    }
}

// The checkpoint at g.ck_path, when there is one: it is of this graph and
// these arguments.  1, or 0 with the answer sent.
fn hub_ck_read(g: *Graph, c: *Http) (r: i64) {
    let fd: i64 = __os_open(g.ck_path, 0)
    let e: i64 = 0
    mut r = 1
    if fd >= 0 {
        let b: *Buf = make(Buf)
        mut e = buf_init(b, 65536)
        let k: i64 = 1
        while k > 0 {
            if buf_room(b, 65536) == 0 {
                mut k = 0
            } else {
                mut k = __os_read(fd, buf_ptr(b) + buf_len(b), 65536)
                if k > 0 {
                    mut b.len = buf_len(b) + k
                }
            }
        }
        mut e = __os_close(fd)
        let p: i64 = buf_ptr(b)
        let ok: i64 = 0
        if buf_len(b) > 24 {
            if __byte_load(p, 0) == 'A' && __byte_load(p, 1) == 'G' && __byte_load(p, 2) == 'D' && __byte_load(p, 3) == '1' && ck_get32(p + 4) == 1 {
                mut ok = 1
            }
        }
        if ok == 1 {
            // the description, then the arguments
            let at: i64 = p + 16
            let args_at: i64 = ck_past(at, p + buf_len(b))
            let n: i64 = ck_get32(at)
            if args_at == 0 {
                mut ok = 0
            } else if hub_same(view([u8], at + 4, n), buf_view(&g.desc)) == 0 {
                mut ok = 2
            } else if ck_past(args_at, p + buf_len(b)) == 0 {
                mut ok = 0
            } else {
                mut at = args_at
                let a: *Buf = make(Buf)
                mut e = buf_init(a, 256)
                mut e = ck_args_text(a, g.args)
                if hub_same(view([u8], at + 4, ck_get32(at)), buf_view(a)) == 0 {
                    mut ok = 3
                }
                mut e = buf_free(a)
                free(a)
            }
        }
        // of this graph and these arguments: every length in it is right
        if ok == 1 && ck_whole(g, p, buf_len(b)) == 0 {
            mut ok = 4
        }
        if ok == 1 {
            mut g.ck_in = b
            mut g.ck_seq = __mem_load(p + 8)
            mut g.ck_from = g.ck_seq
        } else {
            mut r = 0
            if ok == 0 {
                mut e = hub_refuse(c, 409, "checkpoint: there is something at DIR/checkpoints that is no checkpoint of a graph: ", g.ck_path)
            } else if ok == 2 {
                mut e = hub_refuse(c, 409, "checkpoint: the checkpoint is of another graph (remove it, or give another name): ", g.ck_path)
            } else if ok == 4 {
                mut e = hub_refuse(c, 409, "checkpoint: the checkpoint is damaged, a part of it is missing or not what it was (remove it, or give another name): ", g.ck_path)
            } else {
                mut e = hub_refuse(c, 409, "checkpoint: the checkpoint is of a run with other arguments (remove it, or give another name): ", g.ck_path)
            }
            mut e = buf_free(b)
            free(b)
        }
    }
}

// Where the parts begin in the checkpoint that the graph goes on from.
fn ck_parts_at(g: *Graph) (r: i64) {
    let p: i64 = buf_ptr(g.ck_in)
    let at: i64 = p + 16
    let i: i64 = 0
    mut at = at + 4 + ck_get32(at)
    mut at = at + 4 + ck_get32(at)
    let edges: i64 = ck_get32(at)
    mut at = at + 4
    while i < edges {
        mut at = at + 16 + __mem_load(at + 8)
        mut i = i + 1
    }
    mut r = at
}

// What the part p kept at the checkpoint: the address and the length of
// its payload "AGP1" ..., or 0 and 0.
fn ck_part_kept(g: *Graph, p: *Part) (at: i64, n: i64) {
    mut at = 0
    mut n = 0
    if g.ck_in != 0 {
        let q: i64 = ck_parts_at(g)
        let parts: i64 = ck_get32(q)
        let i: i64 = 0
        mut q = q + 4
        while i < parts {
            let len: i64 = ck_get32(q)
            let blen: i64 = ck_get32(q + 4 + len)
            if hub_same(view([u8], q + 4, len), cs(p.name)) == 1 {
                mut at = q + 8 + len
                mut n = blen
            }
            mut q = q + 8 + len + blen
            mut i = i + 1
        }
    }
}

// The frame I in front of S for the part p (part_go), into b: the part
// keeps checkpoints, runs on the machine of the hub or not, and goes on
// from what it kept.
fn hub_ck_hello(g: *Graph, p: *Part, b: *Buf) (r: i64) {
    let here: i64 = 0
    mut r = 0
    if g.ck_path != 0 && p.kind < 3 {
        mut p.ck_go = 1
        if p.kind == 1 {
            mut here = 1
        }
        let (at, n) = ck_part_kept(g, p)
        mut r = hub_head(b, 'I', 0, here, n)
        if n > 0 {
            mut r = buf_bytes(b, at, n)
        }
    }
}

// The values of the entries of the kind ('R' or 'W') for the edge e in
// the payload of a part at p, n bytes, into the queue of the edge: as
// lib/graph/checkpoint.al wrote them (4 bytes length and the bytes), as
// the queue has them (a word with the length of a message and the bytes,
// from no part: 255).
fn ck_into_queue(g: *Graph, e: i64, kind: i64, p: i64, n: i64) (r: i64) {
    let x: *Edge = edge_of(g, e)
    let entries: i64 = ck_get32(p + 4)
    let at: i64 = p + 8
    let k: i64 = 0
    let h: i64 = __alloca(16)
    mut r = 0
    while k < entries && at + 16 <= p + n {
        let len: i64 = ck_get32(at + 12)
        if __byte_load(at, 0) == kind && ck_get32(at + 4) == e {
            let m: i64 = ck_get32(at + 8)
            let v: i64 = at + 16
            let j: i64 = 0
            while j < m {
                let vn: i64 = ck_get32(v)
                if x.msgs == 1 {
                    __mem_store(h, (255 << 32) | vn)
                    mut r = buf_bytes(&x.queue, h, 8)
                    mut r = buf_bytes(&x.queue, v + 4, vn)
                    if vn % 8 != 0 {
                        __mem_store(h, 0)
                        mut r = buf_bytes(&x.queue, h, 8 - vn % 8)
                    }
                } else {
                    __mem_store(h, 255 << 32)
                    mut r = buf_bytes(&x.queue, h, 8)
                    mut r = buf_bytes(&x.queue, v + 4, 8)
                }
                mut x.count = x.count + 1
                mut v = v + 4 + vn
                mut j = j + 1
            }
        }
        mut at = at + 16 + len
        mut k = k + 1
    }
}

// The graph goes on from its checkpoint (hub_go, before S): the queue of
// each edge gets what came to its readers, what it held, and what its
// writers had not sent.
fn hub_ck_queues(g: *Graph) (r: i64) {
    let e: i64 = 0
    let p: i64 = buf_ptr(g.ck_in)
    let at: i64 = p + 16
    mut r = 0
    mut at = at + 4 + ck_get32(at)
    mut at = at + 4 + ck_get32(at)
    let edges: i64 = ck_get32(at)
    mut at = at + 4
    let parts_at: i64 = ck_parts_at(g)
    while e < edges && e < g.nedges {
        let x: *Edge = edge_of(g, e)
        let count: i64 = __mem_load(at)
        let bytes: i64 = __mem_load(at + 8)
        let w: i64 = 0
        while w < 3 {
            if w == 1 {
                mut r = buf_bytes(&x.queue, at + 16, bytes)
                mut x.count = x.count + count
            } else {
                let kind: i64 = 'R'
                if w == 2 {
                    mut kind = 'W'
                }
                let q: i64 = parts_at + 4
                let i: i64 = 0
                while i < ck_get32(parts_at) {
                    let len: i64 = ck_get32(q)
                    let blen: i64 = ck_get32(q + 4 + len)
                    if blen > 0 {
                        mut r = ck_into_queue(g, e, kind, q + 8 + len, blen)
                    }
                    mut q = q + 8 + len + blen
                    mut i = i + 1
                }
            }
            mut w = w + 1
        }
        mut at = at + 16 + bytes
        mut e = e + 1
    }
}

// The parts that take part in a checkpoint: those whose nodes run now.
fn ck_running(p: *Part) (r: i64) {
    mut r = 0
    if p.kind < 3 && part_there(p) == 1 && p.ck_go == 1 {
        mut r = 1
    }
}

// A frame without a payload to every part that takes part.
fn hub_ck_say(g: *Graph, kind: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < g.nparts {
        let p: *Part = hub_part(g, i)
        if ck_running(p) == 1 {
            mut r = hub_head(part_out(p), kind, 0, 0, 0)
            mut r = part_wake(p)
        }
        mut i = i + 1
    }
}

// A frame of checkpoints from the part p (hub_step): P or Y.  Any other
// frame of a part but its output says that it is not quiet.
fn hub_ck_frame(g: *Graph, p: *Part, kind: i64, count: i64, s: [u8]) (r: i64) {
    mut r = 0
    if g.ck_state > 0 {
        if kind == 'P' {
            mut p.ck_quiet = 1
            mut r = 1
        } else if kind == 'Y' {
            mut r = 1
            if g.ck_state == 2 && p.ck_said == 0 {
                if count == 1 && s.len >= 8 {
                    mut p.ck_said = 1
                    mut p.ck_blob = make(Buf)
                    let e: i64 = buf_init(p.ck_blob, s.len)
                    mut e = buf_add(p.ck_blob, s)
                } else {
                    mut p.ck_said = 2
                }
                mut p.ck_quiet = 0
            }
            mut r = ck_wake(g)
        } else if kind != 'O' && kind != 'X' {
            // (what the part printed comes from its daemon, on another
            // way than its frames, and may come after its P)
            mut p.ck_quiet = 0
        }
    } else if kind == 'P' || kind == 'Y' {
        // late: a checkpoint that was given up
        mut r = 1
    }
}

fn ck_wake(g: *Graph) (r: i64) {
    let one: i64 = __alloca(8)
    __mem_store(one, 1)
    mut r = 0
    if g.ck_ring >= 0 {
        mut r = __os_write(g.ck_ring, one, 1)
    }
}

// The checkpoint goes to its file, in place of the one before: the
// description, the arguments, what the queues held (g.ck_q) and what the
// parts keep.  0 when it went well.
fn hub_ck_write(g: *Graph) (r: i64) {
    let b: *Buf = make(Buf)
    let e: i64 = buf_init(b, 65536)
    let i: i64 = 0
    let n: i64 = 0
    mut e = buf_str(b, "AGD1")
    mut e = ck_u32(b, 1)
    let h: i64 = __alloca(8)
    __mem_store(h, g.ck_seq + 1)
    mut e = buf_bytes(b, h, 8)
    mut e = ck_text(b, buf_ptr(&g.desc), buf_len(&g.desc))
    let a: *Buf = make(Buf)
    mut e = buf_init(a, 256)
    mut e = ck_args_text(a, g.args)
    mut e = ck_text(b, buf_ptr(a), buf_len(a))
    mut e = buf_free(a)
    free(a)
    mut e = buf_add(b, buf_view(g.ck_q))
    while i < g.nparts {
        if hub_part(g, i).ck_said == 1 {
            mut n = n + 1
        }
        mut i = i + 1
    }
    mut e = ck_u32(b, n)
    mut i = 0
    while i < g.nparts {
        let p: *Part = hub_part(g, i)
        if p.ck_said == 1 {
            mut e = ck_text(b, p.name, buf_cstr_len(p.name))
            mut e = ck_text(b, buf_ptr(p.ck_blob), buf_len(p.ck_blob))
        }
        mut i = i + 1
    }
    let tmp: i64 = cat(g.ck_path, ".tmp", 0)
    let fd: i64 = __os_create(tmp, 384)
    mut r = -1
    if fd >= 0 {
        let at: i64 = 0
        let k: i64 = 1
        while at < buf_len(b) && k > 0 {
            mut k = __os_write(fd, buf_ptr(b) + at, buf_len(b) - at)
            if k > 0 {
                mut at = at + k
            }
        }
        if at == buf_len(b) {
            mut r = __os_sync(fd)
        }
        mut e = __os_close(fd)
        if r == 0 {
            mut r = __os_rename(tmp, g.ck_path)
        }
        if r != 0 {
            mut e = __os_unlink(tmp)
        }
    }
    mut e = cat_free(tmp)
    mut e = buf_free(b)
    free(b)
    if r == 0 {
        mut g.ck_seq = g.ck_seq + 1
        mut g.ck_made = g.ck_made + 1
    }
}

// What the queues of the edges hold now, into g.ck_q.
fn hub_ck_queues_now(g: *Graph) (r: i64) {
    let e: i64 = 0
    let h: i64 = __alloca(16)
    if g.ck_q == 0 {
        mut g.ck_q = make(Buf)
        mut r = buf_init(g.ck_q, 4096)
    }
    mut r = buf_clear(g.ck_q)
    mut r = ck_u32(g.ck_q, g.nedges)
    while e < g.nedges {
        let x: *Edge = edge_of(g, e)
        let q: *Buf = &x.queue
        __mem_store(h, x.count)
        __mem_store(h + 8, buf_len(q) - x.gone)
        mut r = buf_bytes(g.ck_q, h, 16)
        mut r = buf_bytes(g.ck_q, buf_ptr(q) + x.gone, buf_len(q) - x.gone)
        mut e = e + 1
    }
}

// The checkpoints of the graph g, every g.ck_ms: hold the sources, wait
// until every part is quiet, take what the queues hold and what the parts
// keep, write it, and let the sources go on.
coro hub_ckpoint(g: *Graph) {
    let bell: i64 = g.ck_bell
    let junk: i64 = __malloc(64)
    let e: i64 = 0
    let due: i64 = __clock_ns() + g.ck_ms * 1000000
    let t0: i64 = 0
    let limit: i64 = g.ck_ms * 1000000
    if limit < 10000000000 {
        mut limit = 10000000000
    }
    while g.state < 2 {
        let ms: i64 = 100
        if g.ck_state > 0 {
            mut ms = 2
        }
        mut e = io_wait_read_for(bell, ms)
        if e > 0 {
            mut e = net_recv(bell, junk, 64)
        }
        let now: i64 = __clock_ns()
        let i: i64 = 0
        if g.state == 1 && g.ck_state == 0 && now >= due {
            // the sources hold
            while i < g.nparts {
                let p: *Part = hub_part(g, i)
                mut p.ck_quiet = 0
                mut p.ck_said = 0
                mut i = i + 1
            }
            mut e = hub_ck_say(g, 'H')
            mut g.ck_state = 1
            mut t0 = now
        } else if g.state == 1 && g.ck_state == 1 {
            // every part quiet: take
            let all: i64 = 1
            let any: i64 = 0
            while i < g.nparts {
                let p: *Part = hub_part(g, i)
                if ck_running(p) == 1 {
                    mut any = 1
                    if p.ck_quiet == 0 {
                        mut all = 0
                    }
                }
                mut i = i + 1
            }
            if all == 1 && any == 1 {
                mut e = hub_ck_queues_now(g)
                mut i = 0
                while i < g.nparts {
                    let p: *Part = hub_part(g, i)
                    mut p.ck_said = 0
                    if ck_running(p) == 0 {
                        mut p.ck_said = 3
                    }
                    mut i = i + 1
                }
                mut e = hub_ck_say(g, 'T')
                mut g.ck_state = 2
            }
        } else if g.state == 1 && g.ck_state == 2 {
            // the answers
            let waiting: i64 = 0
            let no: i64 = 0
            while i < g.nparts {
                let p: *Part = hub_part(g, i)
                if p.ck_said == 0 && ck_running(p) == 1 {
                    mut waiting = 1
                }
                if p.ck_said == 2 {
                    mut no = 1
                }
                mut i = i + 1
            }
            if waiting == 0 {
                if no == 0 {
                    mut e = hub_ck_write(g)
                    mut e = hub_ck_say(g, 'L')
                    mut g.ck_state = 0
                    mut due = __clock_ns() + g.ck_ms * 1000000
                } else {
                    // not quiet after all: the parts say P again
                    mut g.ck_state = 1
                }
                mut i = 0
                while i < g.nparts {
                    let p: *Part = hub_part(g, i)
                    if p.ck_blob != 0 {
                        mut e = buf_free(p.ck_blob)
                        free(p.ck_blob)
                        mut p.ck_blob = 0
                    }
                    if p.ck_said != 3 {
                        mut p.ck_said = 0
                    }
                    mut i = i + 1
                }
            }
        }
        if g.state == 1 && g.ck_state > 0 && __clock_ns() - t0 > limit {
            // no quiet moment came: the sources go on
            mut e = hub_ck_say(g, 'L')
            mut g.ck_state = 0
            mut due = __clock_ns() + g.ck_ms * 1000000
            if g.ck_told == 0 {
                mut g.ck_told = 1
                let b = hub_scratch(g)
                mut e = buf_clear(b)
                mut e = buf_str(b, "{\"checkpoint\":null,\"why\":\"the graph did not come to a quiet moment while its sources held\"}")
                mut e = hub_line(g, b)
            }
        }
    }
    mut e = __release(junk, 64)
    mut e = hub_less(g)
}

// The graph runs: its checkpoints begin.
fn hub_ck_start(g: *Graph) (r: i64) {
    mut r = 0
    if g.ck_path != 0 && g.ck_bell < 0 {
        let pair: i64 = __alloca(16)
        if proc_pair(pair) >= 0 {
            mut g.ck_bell = proc_pair_fd(pair, 0)
            mut g.ck_ring = proc_pair_fd(pair, 1)
            mut r = hub_spawn(g, __coro_create(hub_ckpoint, g))
        }
    }
}

// The graph has ended: well (good 1), and its checkpoint goes; or not, and
// it stays for the next run.
fn hub_ck_end(g: *Graph, good: i64) (r: i64) {
    mut r = 0
    if g.ck_path != 0 && good == 1 {
        mut r = __os_unlink(g.ck_path)
    }
    if g.ck_ring >= 0 {
        mut r = ck_wake(g)
    }
}

// The line for the client that the graph goes on from a checkpoint.
fn hub_ck_line(g: *Graph) (r: i64) {
    mut r = 0
    if g.ck_in != 0 {
        let b = hub_scratch(g)
        mut r = buf_clear(b)
        mut r = buf_str(b, "{\"checkpoint\":")
        mut r = buf_num(b, g.ck_from)
        mut r = buf_str(b, ",\"from\":true}")
        mut r = hub_line(g, b)
    }
}

// The graph is gone (hub_free): what its checkpoints had.
fn hub_ck_free(g: *Graph) (r: i64) {
    let i: i64 = 0
    mut r = 0
    if g.ck_bell >= 0 {
        mut r = net_close(g.ck_bell)
        mut r = net_close(g.ck_ring)
        mut g.ck_bell = -1
        mut g.ck_ring = -1
    }
    if g.ck_path != 0 {
        mut r = cat_free(g.ck_path)
        mut g.ck_path = 0
    }
    if g.ck_in != 0 {
        mut r = buf_free(g.ck_in)
        free(g.ck_in)
        mut g.ck_in = 0
    }
    if g.ck_q != 0 {
        mut r = buf_free(g.ck_q)
        free(g.ck_q)
        mut g.ck_q = 0
    }
    while i < g.nparts {
        let p: *Part = hub_part(g, i)
        if p.ck_blob != 0 {
            mut r = buf_free(p.ck_blob)
            free(p.ck_blob)
            mut p.ck_blob = 0
        }
        mut i = i + 1
    }
}
