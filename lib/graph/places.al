// lib/graph/places.al: a file of lib/graph.al, which imports it: the
// places of source and sink: files, the standard streams, TCP and UDP.

// --- the places of source and sink ---------------------------------------

// "NODE: TEXT NAME" stops the graph.
fn graph_part_fail(p: *GraphPart, text: string, name: string) (r: i64) {
    let b: *Buf = __malloc(24)
    mut r = buf_init(b, 128)
    mut r = buf_str(b, p.name)
    mut r = buf_str(b, ": ")
    mut r = buf_str(b, text)
    // an argument of the program that is not there is the address 0
    if i64(name) == 0 {
        mut r = buf_str(b, " nothing")
    } else if __byte_load(name, 0) != 0 {
        mut r = buf_byte(b, ' ')
        mut r = buf_str(b, name)
    }
    mut r = buf_byte(b, 0)
    mut r = graph_fail(buf_ptr(b))
}

// The number at the address s, or -1 when there is none or more follows.
fn graph_port_of(s: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while __byte_load(s, i) >= '0' && __byte_load(s, i) <= '9' && r < 65536 {
        mut r = r * 10 + __byte_load(s, i) - '0'
        mut i = i + 1
    }
    if i == 0 || __byte_load(s, i) != 0 || r > 65535 { mut r = -1 }
}

// A socket of this machine for the port, 127.0.0.1: connected to it, or
// with listen 1 one that waits there for connections.  A negative number
// when that fails.
fn graph_socket(port: i64, listen: i64) (r: i64) {
    let a: i64 = __alloca(16)
    let o: i64 = __alloca(16)
    let k: i64 = 0
    __mem_store(a + 8, 0)
    __mem_store(a, __socket_inet() | (((port >> 8) & 255) << 16) | ((port & 255) << 24) | (16777343 << 32))
    mut r = __socket_create(2, 1, 0)
    if r >= 0 {
        __mem_store(o, 1)
        if listen == 1 {
            // SO_REUSEADDR: 2 on Linux, 4 on macOS and FreeBSD
            if __target_os() == TARGET_LINUX {
                mut k = __socket_setsockopt(r, 1, 2, o, 4)
            } else {
                mut k = __socket_setsockopt(r, 65535, 4, o, 4)
            }
            mut k = __socket_bind(r, a, 16)
            if k >= 0 { mut k = __socket_listen(r, 16) }
        } else {
            // SO_NOSIGPIPE on macOS; MSG_NOSIGNAL does it elsewhere
            if __target_os() == TARGET_MACOS { mut k = __socket_setsockopt(r, 65535, 4130, o, 4) }
            mut k = __socket_connect(r, a, 16)
        }
        if k < 0 {
            let s: i64 = __os_close(r)
            mut r = k
        }
    }
}

// What a URI names: 1 "tcp-listen:PORT", 2 "tcp:PORT", 3 "file:PATH",
// 4 "stdin", 5 "stdout", 6 "udp:PORT", 7 "listen:PORT", 0 anything else.
fn graph_uri_kind(uri: i64) (r: i64) {
    mut r = 0
    if uri != 0 {
        if graph_starts(uri, "tcp-listen:") == 1 { mut r = GRAPH_URI_TCP_LISTEN }
        if graph_starts(uri, "tcp:") == 1 { mut r = GRAPH_URI_TCP }
        if graph_starts(uri, "file:") == 1 { mut r = GRAPH_URI_FILE }
        if graph_same(uri, "stdin") == 1 { mut r = GRAPH_URI_STDIN }
        if graph_same(uri, "stdout") == 1 { mut r = GRAPH_URI_STDOUT }
        if graph_starts(uri, "udp:") == 1 { mut r = GRAPH_URI_UDP }
        if graph_starts(uri, "listen:") == 1 { mut r = GRAPH_URI_LISTEN }
    }
}

// A socket for datagrams at the port of this machine (127.0.0.1): bound to
// it, or with listen 0 connected to it.  A negative number when that fails.
fn graph_udp(port: i64, listen: i64) (r: i64) {
    let a: i64 = __alloca(16)
    let k: i64 = 0
    __mem_store(a + 8, 0)
    __mem_store(a, __socket_inet() | (((port >> 8) & 255) << 16) | ((port & 255) << 24) | (16777343 << 32))
    mut r = __socket_create(2, 2, 0)
    if r >= 0 {
        if listen == 1 {
            mut k = __socket_bind(r, a, 16)
        } else {
            mut k = __socket_connect(r, a, 16)
        }
        if k < 0 {
            let s: i64 = __os_close(r)
            mut r = k
        }
    }
}

// source("listen:PORT"): every connection to the port of this machine
// (127.0.0.1), as its descriptor, which does not block: for spawn, whose
// copy serves it and closes it.
coro graph_accepts(p: *GraphPart) {
    let uri: i64 = p.x
    let to: i64 = __mem_load(p.outs)
    let s: i64 = 0
    if __target_os() == TARGET_WEB { mut s = graph_part_fail(p, "a page has no", "sockets") }
    if graph_port_of(uri + 7) < 0 { mut s = graph_part_fail(p, "no port:", uri) }
    let l: i64 = graph_socket(graph_port_of(uri + 7), 1)
    if l < 0 { mut s = graph_part_fail(p, "cannot listen on", uri + 7) }
    let open: i64 = 1
    while open == 1 {
        mut s = io_wait_read(l)
        let fd: i64 = __socket_accept(l)
        if fd >= 0 {
            mut s = __fcntl_set_nonblock(fd)
            if __chan_send_b(to, fd) != 1 {
                mut s = __os_close(fd)
                mut open = 0
            }
        }
    }
    mut s = __os_close(l)
}

// source(URI): the bytes of a file ("file:PATH"), of one connection to a
// port of this machine ("tcp-listen:PORT") or of a connection to one
// ("tcp:PORT"), or of the standard input ("stdin").  For an edge of
// numbers 8 bytes are a value, lowest byte first, for an edge of structs
// the bytes of one, and what is left at the end is dropped; for an edge of
// messages every piece that is read, of up to 64 KiB, is a message.
coro graph_source(p: *GraphPart) (r: stream<i32>) {
    let me: i64 = __coro_self()
    let uri: i64 = p.x
    let kind: i64 = graph_uri_kind(uri)
    let to: i64 = __mem_load(p.outs)
    let fd: i64 = -1
    let s: i64 = 0
    let waits: i64 = 1
    let web: i64 = 0
    if __target_os() == TARGET_WEB { mut web = 1 }
    if web == 1 && (kind == GRAPH_URI_TCP_LISTEN || kind == GRAPH_URI_TCP) { mut s = graph_part_fail(p, "a page has no", "sockets") }
    if kind == GRAPH_URI_FILE {
        mut fd = __os_open(uri + 5, 0)
        mut waits = 0
        if fd < 0 { mut s = graph_part_fail(p, "cannot open the file", uri + 5) }
        // from a checkpoint: on from the first value that was not sent
        if p.ckon == 1 && p.ckpos > 0 { mut s = __os_seek(fd, p.ckpos, 0) }
    }
    if kind == GRAPH_URI_STDIN {
        mut fd = 0
        // a page has its input whole
        if web == 1 { mut waits = 0 }
        if g_gr_part != 0 { mut s = graph_part_fail(p, "the standard input of a part of a graph is the link to its daemon", "") }
    }
    if kind == GRAPH_URI_TCP_LISTEN {
        if graph_port_of(uri + 11) < 0 { mut s = graph_part_fail(p, "no port:", uri) }
        let l: i64 = graph_socket(graph_port_of(uri + 11), 1)
        if l < 0 { mut s = graph_part_fail(p, "cannot listen on", uri + 11) }
        mut s = io_wait_read(l)
        mut fd = __socket_accept(l)
        mut s = __os_close(l)
        if fd < 0 { mut s = graph_part_fail(p, "no connection came on", uri + 11) }
    }
    if kind == GRAPH_URI_TCP {
        if graph_port_of(uri + 4) < 0 { mut s = graph_part_fail(p, "no port:", uri) }
        mut fd = graph_socket(graph_port_of(uri + 4), 0)
        if fd < 0 { mut s = graph_part_fail(p, "cannot connect to", uri + 4) }
    }
    if kind == GRAPH_URI_UDP {
        if web == 1 { mut s = graph_part_fail(p, "a page has no", "sockets") }
        if graph_port_of(uri + 4) < 0 { mut s = graph_part_fail(p, "no port:", uri) }
        mut fd = graph_udp(graph_port_of(uri + 4), 1)
        if fd < 0 { mut s = graph_part_fail(p, "cannot take datagrams on", uri + 4) }
    }
    if fd < 0 && uri != 0 {
        if graph_starts(uri, "store:") == 1 { mut s = graph_part_fail(p, "a name of the store is written as a string in the graph, source(\"store:NAME\"), so that the compiler takes the store in; this place is a value:", uri) }
    }
    if fd < 0 { mut s = graph_part_fail(p, "a source is file:PATH, tcp-listen:PORT, tcp:PORT, udp:PORT, listen:PORT, store:NAME or stdin, not", uri) }
    let open: i64 = 1
    let have: i64 = 0
    let m: msg = 0
    // the bytes come to raw, and the words that go on are at p.buf: the
    // numbers themselves, a message, or the addresses of structs
    let at: i64 = p.buf
    let raw: i64 = p.buf
    let size: i64 = 512
    let vs: i64 = 8
    if p.out_box > 0 {
        mut vs = p.out_box
        mut size = vs * 64
        mut raw = __malloc(size)
        if raw == 0 { mut s = graph_fail("not enough memory") }
    }
    // an edge of strings: a string for every line, from the bytes in line
    let lines: i64 = graph_same(p.type, "string")
    let line: *Buf = 0
    // p.ckpos is the byte at which the next value that was not sent
    // begins (a checkpoint keeps it); for lines the end of each line of a
    // batch is in ends
    let got: i64 = p.ckpos
    let ends: i64 = 0
    if lines == 1 {
        mut line = __malloc(24)
        mut s = buf_init(line, 256)
        mut size = 4096
        mut raw = __malloc(size)
        mut ends = __malloc(512)
        if raw == 0 || ends == 0 { mut s = graph_fail("not enough memory") }
    }
    while open == 1 && lines == 1 {
        // a checkpoint holds the sources here
        if g_gr_ckw != 0 {
            while __atomic_load(g_gr_ckw) != 0 { mut s = __chan_wait_recv(__mem_load(g_gr_ckw + 8)) }
        }
        if waits == 1 { mut s = io_wait_read(fd) }
        let n: i64 = 0
        if kind == GRAPH_URI_FILE || kind == GRAPH_URI_STDIN {
            mut n = __os_read(fd, raw, size)
        } else {
            mut n = __socket_recv(fd, raw, size, 0)
        }
        if n == -4 { mut n = 0 } else if n <= 0 { mut open = 0 }
        let base: i64 = got
        if n > 0 { mut got = got + n }
        // the lines, 64 at a time, and at the end what follows the last one
        let i: i64 = 0
        let more: i64 = 1
        while more == 1 {
            let k: i64 = 0
            while k < 64 && i < n {
                let c: i64 = __byte_load(raw, i)
                if c == '\n' {
                    __mem_store(at + k * 8, graph_line(line))
                    __mem_store(ends + k * 8, base + i + 1)
                    mut k = k + 1
                } else {
                    mut s = buf_byte(line, c)
                }
                mut i = i + 1
            }
            if i >= n {
                mut more = 0
                if open == 0 && buf_len(line) > 0 {
                    __mem_store(at + k * 8, graph_line(line))
                    __mem_store(ends + k * 8, got)
                    mut k = k + 1
                }
            }
            for j in 0..k {
                if __chan_send_b(to, __mem_load(at + j * 8)) != 1 {
                    mut s = __release(__mem_load(at + j * 8), __str_len(__mem_load(at + j * 8)) + 1)
                    mut open = 0
                    mut more = 0
                } else {
                    mut p.ckpos = __mem_load(ends + j * 8)
                }
            }
        }
    }
    if lines == 1 {
        mut s = buf_free(line)
        mut s = __release(raw, size)
        mut s = __release(ends, 512)
        mut open = 0
    }
    while open == 1 {
        // a checkpoint holds the sources here
        if g_gr_ckw != 0 {
            while __atomic_load(g_gr_ckw) != 0 { mut s = __chan_wait_recv(__mem_load(g_gr_ckw + 8)) }
        }
        if p.out_msg == 1 {
            mut m = msg_new(65536)
            if m == 0 { mut s = graph_fail("not enough memory") }
            mut raw = i64(m) + 16
            mut size = 65536
            mut have = 0
        }
        if waits == 1 { mut s = io_wait_read(fd) }
        let n: i64 = 0
        if kind == GRAPH_URI_FILE || kind == GRAPH_URI_STDIN {
            mut n = __os_read(fd, raw + have, size - have)
        } else {
            mut n = __socket_recv(fd, raw + have, size - have, 0)
        }
        if n == -4 { mut n = -1 } else if n <= 0 { mut open = 0 }
        let k: i64 = 0
        if p.out_msg == 1 {
            if n > 0 {
                mut s = msg_cut(m, n)
                __mem_store(at, i64(m))
                mut k = 1
            } else {
                mut s = msg_free(m)
            }
        } else {
            if n > 0 { mut have = have + n }
            mut k = have / vs
            if p.out_box > 0 {
                for i in 0..k { __mem_store(at + i * 8, graph_box(raw + i * vs, vs)) }
            }
        }
        let sent: i64 = 0
        while sent < k {
            let w: i64 = __chan_send_n(to, at + sent * 8, k - sent)
            if w > 0 {
                mut sent = sent + w
                // the byte of the next value (a message is the n bytes read)
                if p.out_msg == 1 {
                    mut p.ckpos = p.ckpos + n
                } else {
                    mut p.ckpos = p.ckpos + w * vs
                }
            } else if w < 0 {
                for i in sent..k { mut s = graph_drop_out(p, __mem_load(at + i * 8)) }
                mut open = 0
                mut sent = k
            } else {
                __mem_store(me + 40, to)
                __mem_store(me + 32, 1)
                yield 0
                __mem_store(me + 32, 0)
            }
        }
        if p.out_msg == 0 && k > 0 {
            // the bytes of a value that is not whole yet
            mut have = have - k * vs
            if have > 0 { mut s = msg_move(raw, raw + k * vs, have) }
        }
    }
    if kind != GRAPH_URI_STDIN { mut s = __os_close(fd) }
}

// The bytes in b as a new string, which str_free gives back; b is empty
// afterwards.  A carriage return at the end is left out.
fn graph_line(b: *Buf) (r: i64) {
    let n: i64 = buf_len(b)
    if n > 0 && __byte_load(buf_ptr(b), n - 1) == '\r' { mut n = n - 1 }
    mut r = __malloc(n + 1)
    if r == 0 { let f: i64 = graph_fail("not enough memory") }
    let s: i64 = msg_move(r, buf_ptr(b), n)
    __byte_store(r, n, 0)
    mut s = buf_clear(b)
}

// Write n bytes at address at to the descriptor fd, a socket when sock is
// 1: 0, or -1 when that fails.
fn graph_bytes_out(fd: i64, sock: i64, at: i64, n: i64) (r: i64) {
    let done: i64 = 0
    let flags: i64 = 0
    // MSG_NOSIGNAL
    if __target_os() == TARGET_LINUX { mut flags = 16384 }
    if __target_os() == TARGET_FREEBSD { mut flags = 131072 }
    mut r = 0
    while done < n && r == 0 {
        let k: i64 = 0
        if sock == 1 {
            mut k = __socket_send(fd, at + done, n - done, flags)
        } else {
            mut k = __os_write(fd, at + done, n - done)
        }
        if k > 0 {
            mut done = done + k
        } else if k != -4 { mut r = -1 }
    }
}

// The value v of the type named type as println writes it, into b.
fn graph_text(b: *Buf, type: string, v: i64) (r: i64) {
    let c: i64 = __byte_load(type, 0)
    if c == 'f' {
        if __byte_load(type, 1) == '3' {
            mut r = buf_str(b, __str_fmt_f32(f32(__f64_from_bits(v))))
        } else {
            mut r = buf_str(b, __str_fmt_f64(__f64_from_bits(v)))
        }
    } else if c == 'u' && __byte_load(type, 1) == '6' {
        mut r = buf_str(b, __str_fmt_u64(v))
    } else {
        mut r = buf_num(b, v)
    }
    mut r = buf_byte(b, '\n')
}

// sink(URI): "stdout" prints every value on a line of its own, as println
// does, and writes the bytes of a message as they are.  "file:PATH", a
// new file, and "tcp:PORT", a connection to a port of this machine, get
// the 8 bytes of every number, lowest byte first, the bytes of every
// struct and of every message.  A string goes as its text and a newline,
// wherever it goes.
coro graph_sink(p: *GraphPart) {
    let uri: i64 = p.x
    let kind: i64 = graph_uri_kind(uri)
    let from: i64 = __mem_load(p.ins)
    let fd: i64 = -1
    let sock: i64 = 0
    let s: i64 = 0
    let b: *Buf = __malloc(24)
    if b == 0 { mut s = graph_fail("not enough memory") }
    mut s = buf_init(b, 2048)
    if kind == GRAPH_URI_STDOUT { mut fd = 1 }
    if kind == GRAPH_URI_FILE {
        if p.ckon == 1 {
            // from a checkpoint: the file as it was then, and on behind it
            mut fd = __os_open(uri + 5, 1)
            if fd >= 0 && __os_truncate(fd, p.ckpos) != 0 { mut s = graph_part_fail(p, "cannot cut back the file", uri + 5) }
            if fd >= 0 { mut s = __os_seek(fd, p.ckpos, 0) }
        } else {
            mut fd = __os_create(uri + 5, 420)
        }
        if fd < 0 { mut s = graph_part_fail(p, "cannot write the file", uri + 5) }
    }
    if kind == GRAPH_URI_TCP {
        if __target_os() == TARGET_WEB { mut s = graph_part_fail(p, "a page has no", "sockets") }
        if graph_port_of(uri + 4) < 0 { mut s = graph_part_fail(p, "no port:", uri) }
        mut fd = graph_socket(graph_port_of(uri + 4), 0)
        mut sock = 1
        if fd < 0 { mut s = graph_part_fail(p, "cannot connect to", uri + 4) }
    }
    if kind == GRAPH_URI_UDP {
        if __target_os() == TARGET_WEB { mut s = graph_part_fail(p, "a page has no", "sockets") }
        if graph_port_of(uri + 4) < 0 { mut s = graph_part_fail(p, "no port:", uri) }
        mut fd = graph_udp(graph_port_of(uri + 4), 0)
        mut sock = 1
        if fd < 0 { mut s = graph_part_fail(p, "cannot send datagrams to", uri + 4) }
    }
    if fd < 0 && uri != 0 {
        if graph_starts(uri, "store:") == 1 { mut s = graph_part_fail(p, "a name of the store is written as a string in the graph, sink(\"store:NAME\"), so that the compiler takes the store in; this place is a value:", uri) }
    }
    if fd < 0 { mut s = graph_part_fail(p, "a sink is stdout, file:PATH, tcp:PORT, udp:PORT or store:NAME, not", uri) }
    // 1: the values go as println writes them, 2: they are strings
    let text: i64 = 0
    if kind == GRAPH_URI_STDOUT { mut text = 1 }
    if graph_same(p.type, "string") == 1 { mut text = 2 }
    if kind == GRAPH_URI_STDOUT && p.in_box > 0 {
        mut s = graph_part_fail(p, "a struct does not print; a function at the end of the chain can print its fields. The edge carries", p.type)
    }
    let open: i64 = 1
    while open == 1 && __chan_wait_recv(from) == 1 {
        let m: i64 = __chan_recv_n(from, p.buf, 64)
        let at: i64 = p.buf
        let n: i64 = m * 8
        if kind == GRAPH_URI_UDP {
            // a datagram for every value: its bytes, or the text of a string
            for i in 0..m {
                let v: i64 = __mem_load(p.buf + i * 8)
                mut s = buf_clear(b)
                if p.in_msg == 1 {
                    if v != 0 {
                        mut s = buf_add(b, msg_bytes(v))
                        mut s = msg_free(v)
                    }
                } else if p.in_box > 0 {
                    if buf_room(b, p.in_box) == 0 { mut s = graph_fail("not enough memory") }
                    mut s = msg_move(buf_ptr(b), v, p.in_box)
                    mut b.len = p.in_box
                    mut s = __heap_free(v, p.in_box)
                } else if text == 2 {
                    if v != 0 { mut s = buf_str(b, v) }
                } else {
                    __mem_store(at + i * 8, v)
                    mut s = buf_add(b, view([u8], at + i * 8, 8))
                }
                // a datagram that nobody takes is lost, as datagrams are
                mut s = graph_bytes_out(fd, 1, buf_ptr(b), buf_len(b))
            }
            mut n = 0
        } else if p.in_msg == 1 || p.in_box > 0 || text > 0 {
            mut s = buf_clear(b)
            for i in 0..m {
                let v: i64 = __mem_load(p.buf + i * 8)
                if p.in_msg == 1 {
                    if v != 0 {
                        mut s = buf_add(b, msg_bytes(v))
                        mut s = msg_free(v)
                    }
                } else if p.in_box > 0 {
                    if buf_room(b, p.in_box) == 0 { mut s = graph_fail("not enough memory") }
                    mut s = msg_move(buf_ptr(b) + buf_len(b), v, p.in_box)
                    mut b.len = buf_len(b) + p.in_box
                    mut s = __heap_free(v, p.in_box)
                } else if text == 2 {
                    if v != 0 { mut s = buf_str(b, v) }
                    mut s = buf_byte(b, '\n')
                } else {
                    mut s = graph_text(b, p.type, v)
                }
            }
            mut at = buf_ptr(b)
            mut n = buf_len(b)
        }
        if n > 0 && graph_bytes_out(fd, sock, at, n) != 0 {
            // a file that cannot be written is an error; a reader that is
            // gone ends the sink, and so the nodes that write to it
            if kind == GRAPH_URI_FILE { mut s = graph_part_fail(p, "cannot write to the file", uri + 5) }
            mut open = 0
        }
        // the bytes written so far, which a checkpoint keeps
        mut p.ckpos = p.ckpos + n
    }
    if kind != GRAPH_URI_STDOUT { mut s = __os_close(fd) }
    mut s = buf_free(b)
}
