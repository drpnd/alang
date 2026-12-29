// dfvmd: runs DFVM programs that come over HTTP, as machine code
//
//   dfvmd [--host ADDRESS]... [--port N] [--allow NETS] [--deny NETS]
//         [--dir DIR] [--dfvm-as PATH] [--runs N] [--seconds N]
//         [--silence N] [--wait N] [--record MIB] [--read N]
//         [--connections N] [--per-address N] [--store DIR]
//         [--has LABELS] [--mlx DIR] [--net | --relay] [--hidden]
//   dfvmd join CODE [--dir DIR]
//
// With --net the daemon is a node of an overlay network that join has
// joined (net.al): other nodes come with their certificates, and the
// policy of the network says what they may do.  --relay also makes it a
// relay of the network, --hidden a node that is reached through one
// (relay.al).
//
// A client sends a program as DFVM assembly, the text that the compiler
// writes.  The DFVM assembler makes an executable of it for this machine,
// and the daemon runs that as often as it is asked to, each time in a
// process of its own.  DAEMON.md describes the requests and the rules.
//
//   GET    /v1                      what this machine is and has
//                                   (needs.al), and the limits
//   POST   /v1/programs             a program: its id, or its errors
//   GET    /v1/programs/ID          200 when the daemon has the program
//   DELETE /v1/programs/ID          forget it
//   POST   /v1/programs/ID/run      run it; the body is its input
//   POST   /v1/programs/ID/graph    run it on several hosts (graph.al)
//   GET    /v1/graphs/KEY/lines     go on with the answer of a graph that
//                                   has a standby (standby.al)
//   GET    /v1/runs                 what runs now
//   DELETE /v1/runs/N               stop a run
//   HEAD, GET, PUT /v1/objects/ID   an object of the store, in pieces that
//                                   are checked against its id (store.al)
//   GET, PUT /v1/names/NAME         a name of the store, and its swap
//
// The daemon has the store of objects of its user (--store, lib/store.al)
// and gives its folder to the programs it runs; a part of a graph asks
// it for the objects of the other daemons of the graph (store.al).
//
// Every request needs the token in the file DIR/token; a connection from
// another daemon is encrypted with it (link.al).  A program can do
// whatever the user of the daemon can do: there is no sandbox.  The body
// of a request is read only when its head has the token, a request must
// come in time (--read), and when half of the connections are taken, one
// address gets no more while it has --per-address that have not shown
// the token.
//
// One thread serves all connections, a coroutine each.  A run has four
// coroutines more: two that pass its output on, one that waits for its
// end, and one that looks whether the client is still there.

import "lib/target.al"
import "lib/buf.al"
import "lib/json.al"
import "lib/net.al"
import "lib/http.al"
import "lib/proc.al"
import "lib/secure.al"
import "lib/sha256.al"
import "lib/spawn.al"
import "lib/ws.al"
import "lib/overlay.al"
import "lib/store.al"
import "lib/host.al"
import "dfvm/daemon/link.al"
import "dfvm/daemon/graph.al"
import "dfvm/daemon/again.al"
import "dfvm/daemon/standby.al"
import "dfvm/daemon/direct.al"
import "dfvm/daemon/net.al"
import "dfvm/daemon/relay.al"
import "dfvm/daemon/store.al"
import "dfvm/daemon/replicas.al"
import "dfvm/daemon/memo.al"
import "dfvm/daemon/needs.al"
import "dfvm/daemon/checkpoint.al"

let g_hosts: [Host]         // the listening addresses (64 places)
let g_nhosts: i64 = 0       // how many there are
let g_port: i64 = 3386      // "DFVM" on the keys of a phone
let g_acl: *NetAcl = 0       // the access list, 0 without one
let g_dir: i64 = 0          // the folder of the daemon
let g_as: i64 = 0           // the path of dfvm-as
let g_max_runs: i64 = 8
let g_max_seconds: i64 = 600
let g_max_bytes: i64 = 16777216     // the longest program or input
let g_max_conns: i64 = 128  // connections at once (--connections)
let g_per_address: i64 = 16 // of them from one address without the token,
                            // when half are taken (--per-address)
let g_said_full: i64 = 0    // when the log last said that an address had
                            // too many

let g_token: [u8]           // what a client must know
let g_progs: i64 = 0        // the folder of the translated programs
let g_tmp: i64 = 0          // the folder of inputs and of unfinished programs
let g_files: i64 = 0        // the folder that programs run in
let g_serial: i64 = 0       // the last number of a temporary file
let g_q: i64 = 0            // the scheduler
let g_conns: i64 = 0        // how many connections are open
let g_runs: [Run]           // the table of runs: g_max_runs records, no 0 is free
let g_nruns: i64 = 0        // how many run
let g_run_no: i64 = 0       // the number of the last run
let g_kept: *Graph = 0      // a new graph with a standby, for serve
let g_store_opt: i64 = 0    // --store: the folder of the store, or 0

// Connections from one address that have not shown the token; an IPv6
// address counts as its network /64.
struct Client {
    ip: NetIp,
    n: i64              // how many, 0: a free place
}
let g_clients: [Client]     // g_max_conns places

// === Small things ===

fn cs(s: string) (r: [u8]) {
    mut r = view([u8], s, buf_cstr_len(s))
}

fn at(s: [u8], i: i64) (r: i64) {
    mut r = -1
    if i >= 0 && i < s.len {
        mut r = s[i]
    }
}

fn same(a: [u8], w: string) (r: i64) {
    let i: i64 = 0
    mut r = 0
    if a.len == buf_cstr_len(w) {
        mut r = 1
        while i < a.len {
            if a[i] != __byte_load(w, i) {
                mut r = 0
            }
            mut i = i + 1
        }
    }
}

// The texts a, b and c (0: none) one after the other, as a string in
// memory of its own (cat_free gives it back).
fn cat(a: string, b: string, c: string) (r: i64) {
    let n: i64 = buf_cstr_len(a)
    let m: i64 = 0
    let k: i64 = 0
    if b != 0 {
        mut m = buf_cstr_len(b)
    }
    if c != 0 {
        mut k = buf_cstr_len(c)
    }
    mut r = __malloc(n + m + k + 1)
    let e: i64 = buf_copy(r, a, n)
    mut e = buf_copy(r + n, b, m)
    mut e = buf_copy(r + n + m, c, k)
}

fn cat_free(s: i64) (r: i64) {
    mut r = __release(s, buf_cstr_len(s) + 1)
}

fn say(s: string) (r: i64) {
    mut r = __os_write(2, s, buf_cstr_len(s))
}

fn say_num(v: i64) (r: i64) {
    let b: i64 = __alloca(32)
    mut r = buf_init(b, 32)
    mut r = buf_num(b, v)
    mut r = __os_write(2, buf_ptr(b), buf_len(b))
    mut r = buf_free(b)
}

fn die(a: string, b: string, c: i64) (r: i64) {
    mut r = say("dfvmd: ")
    mut r = say(a)
    if b != 0 {
        mut r = say(b)
    }
    if c != 0 {
        mut r = say(c)
    }
    mut r = say("\n")
    __os_exit(1)
}

// A whole number of up to 9 digits, -1 for another text.
fn number(s: [u8]) (r: i64) {
    let i: i64 = 0
    mut r = 0
    if s.len == 0 || s.len > 9 {
        mut r = -1
    }
    while i < s.len && r >= 0 {
        if s[i] >= '0' && s[i] <= '9' {
            mut r = r * 10 + s[i] - '0'
        } else {
            mut r = -1
        }
        mut i = i + 1
    }
}

// The name of a new temporary file.
fn temp_name() (r: i64) {
    let b: i64 = __alloca(32)
    let e: i64 = buf_init(b, 64)
    mut g_serial = g_serial + 1
    mut e = buf_num(b, proc_self())
    mut e = buf_byte(b, '-')
    mut e = buf_num(b, g_serial)
    mut e = buf_byte(b, 0)
    mut r = cat(g_tmp, "/", buf_ptr(b))
    mut e = buf_free(b)
}

// Write s into the new file path, which only its owner may read: 1, or 0
// when that fails.
fn write_file(path: i64, s: [u8]) (r: i64) {
    let fd: i64 = __os_create(path, 384)
    let i: i64 = 0
    let k: i64 = 1
    mut r = 0
    if fd >= 0 {
        while i < s.len && k > 0 {
            mut k = __os_write(fd, s.ptr + i, s.len - i)
            if k > 0 {
                mut i = i + k
            }
        }
        if i == s.len {
            mut r = 1
        }
        mut k = __os_close(fd)
    }
}

fn file_there(path: i64) (r: i64) {
    let fd: i64 = __os_open(path, 0)
    mut r = 0
    if fd >= 0 {
        mut fd = __os_close(fd)
        mut r = 1
    }
}

// The executable of the program whose id stands at id (64 digits).
fn program_path(id: i64) (r: i64) {
    let b: i64 = __alloca(32)
    let e: i64 = buf_init(b, 128)
    mut e = buf_bytes(b, id, 64)
    mut e = buf_byte(b, 0)
    mut r = cat(g_progs, "/", buf_ptr(b))
    mut e = buf_free(b)
}

// Its text, which other hosts of a graph may need.
fn program_text(id: i64) (r: i64) {
    let path: i64 = program_path(id)
    mut r = cat(path, ".dfasm", 0)
    let e: i64 = cat_free(path)
}

// === Output as JSON ===

// How many bytes of s are whole characters of UTF-8: s.len, fewer when
// the last character has only begun, or -1 when s is no UTF-8.
fn utf8_whole(s: [u8]) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < s.len && r >= 0 {
        let c: i64 = s[i]
        let n: i64 = 0
        let lo: i64 = 128
        let hi: i64 = 191
        if c < 128 { mut n = 1 }
        if c >= 194 && c < 224 { mut n = 2 }
        if c >= 224 && c < 240 { mut n = 3 }
        if c >= 240 && c < 245 { mut n = 4 }
        // no longer form than needed, no surrogates, nothing above 10FFFF
        if c == 224 { mut lo = 160 }
        if c == 237 { mut hi = 159 }
        if c == 240 { mut lo = 144 }
        if c == 244 { mut hi = 143 }
        if n == 0 {
            mut r = -1
        }
        let k: i64 = 1
        while k < n && i + k < s.len && r >= 0 {
            if s[i + k] < lo || s[i + k] > hi {
                mut r = -1
            }
            mut lo = 128
            mut hi = 191
            mut k = k + 1
        }
        if r >= 0 {
            if i + n <= s.len {
                mut r = i + n
            }
            mut i = i + n
        }
    }
}

// One line of the answer to a run with the output s of descriptor fd:
// {"out":TEXT}, {"err":TEXT}, or {"out64":...}, {"err64":...} with the
// bytes in base64 when they are no text.
fn put_output(b: i64, fd: i64, s: [u8], text: i64) (r: i64) {
    mut r = buf_str(b, "{\"")
    if fd == 1 {
        mut r = buf_str(b, "out")
    } else {
        mut r = buf_str(b, "err")
    }
    if text == 1 {
        mut r = buf_str(b, "\":")
        mut r = json_put_str(b, s)
    } else {
        mut r = buf_str(b, "64\":\"")
        mut r = ws_base64(b, s)
        mut r = buf_byte(b, '"')
    }
    mut r = buf_str(b, "}\n")
}

// "name":value, with a comma in front unless it is the first.
fn put_num(b: *Buf, first: i64, name: string, v: i64) (r: i64) {
    if first == 0 {
        mut r = buf_byte(b, ',')
    }
    mut r = json_put_key(b, name)
    mut r = buf_num(b, v)
}

// === Answers ===

fn answer(c: *Http, status: i64, b: *Buf) (r: i64) {
    mut r = buf_byte(b, '\n')
    mut r = http_respond(c, status, "application/json", buf_view(b), 0)
}

// {"error":MESSAGE}
fn refuse(c: *Http, status: i64, msg: string) (r: i64) {
    let b = http_scratch(c)
    mut r = buf_clear(b)
    mut r = buf_str(b, "{\"error\":")
    mut r = json_put_cstr(b, msg)
    mut r = buf_byte(b, '}')
    if status == 401 {
        mut r = buf_byte(b, '\n')
        mut r = http_respond(c, 401, "application/json", buf_view(b), "WWW-Authenticate: Bearer\r\n")
    } else {
        mut r = answer(c, status, b)
    }
}

// 1 when the request has the token.  Every byte is compared, so the time
// it takes says nothing about the token.
fn allowed(c: *Http) (r: i64) {
    let v: i64 = http_header(c, "authorization")
    mut r = 0
    if conn_secure(c) != 0 && direct_conn(http_fd(c)) == 0 && obj_conn(http_fd(c)) == 0 {
        // the handshake has shown that the client has it; one with the
        // secret of a link has not (direct.al, store.al)
        mut r = 1
    }
    if v >= 0 && g_http_vlen == g_token.len + 7 {
        let p: [u8] = view([u8], buf_ptr(&c.got) + v, g_http_vlen)
        if http_same(p.ptr, 7, "bearer ") == 1 {
            let diff: i64 = 0
            let i: i64 = 0
            while i < g_token.len {
                mut diff = diff | (p[i + 7] ^ g_token[i])
                mut i = i + 1
            }
            // whether it was the token is the answer that the client gets
            if public(diff == 0) {
                mut r = 1
            }
        }
    }
}

// GET /v1
fn about(c: *Http) (r: i64) {
    let b = http_scratch(c)
    mut r = buf_clear(b)
    mut r = buf_str(b, "{\"name\":\"dfvmd\",\"system\":")
    let os: string = "macos"
    if __target_os() == TARGET_LINUX { mut os = "linux" }
    if __target_os() == TARGET_FREEBSD { mut os = "freebsd" }
    mut r = json_put_cstr(b, os)
    mut r = buf_str(b, ",\"processor\":")
    let cpu: string = "aarch64"
    if __target_cpu() == TARGET_X86_64 { mut cpu = "x86-64" }
    mut r = json_put_cstr(b, cpu)
    mut r = put_num(b, 0, "cpus", __cpu_count())
    mut r = put_num(b, 0, "runs", g_nruns)
    mut r = put_num(b, 0, "max_runs", g_max_runs)
    mut r = put_num(b, 0, "max_seconds", g_max_seconds)
    mut r = put_num(b, 0, "max_bytes", g_max_bytes)
    // what it has for the needs of nodes (needs.al)
    mut r = has_json(b)
    mut r = buf_byte(b, '}')
    mut r = answer(c, 200, b)
}

// === Runs ===
//
// A listening address.
struct Host {
    ip: NetIp,
    port: i64,              // -1: g_port
    sock: i64               // the socket
}

// A run, in the table g_runs.
struct Run {
    no: i64,            // its number, 0 when the record is free
    proc: i64,          // the process (the guard of proc_start), 0
                        // when it has ended
    conn: *Http,        // the connection
    chan: i64,          // a channel: 1 when a stream of the program
                        // ended, 2 when the client is not looked after
                        // any more
    why: i64,           // why it was stopped: 0 it was not, 1 by a
                        // request, 2 the client went away
    started: i64,       // when it started (__clock_ns)
    id: Id64,           // the id of the program
    how: i64,           // how it ended, see proc_start
    spare1: i64,
    gr: *Graph,         // the graph when it runs on several hosts
                        // (graph.al), else 0
    spare2: i64,
    spare3: i64,
    spare4: i64
}

fn run_find(no: i64) (r: *Run) {
    let i: i64 = 0
    mut r = 0
    while i < g_max_runs {
        if g_runs[i].no == no && r == 0 {
            mut r = &g_runs[i]
        }
        mut i = i + 1
    }
}

fn run_stop(j: *Run, why: i64) (r: i64) {
    mut r = 0
    if j.why == 0 {
        mut j.why = why
        if j.proc > 0 {
            mut r = proc_stop(j.proc)
        }
        if j.gr != 0 {
            if j.gr.follows == 1 {
                // this daemon only follows the graph: not any more
                mut r = stand_drop(j.gr.follow, 2)
            } else {
                mut r = hub_over(j.gr, "stopped by a request", 0)
            }
        }
    }
}

// A new run of the program id for the request of c; the caller has seen
// that there is room.
fn run_new(c: *Http, id: i64) (r: *Run) {
    mut r = run_find(0)
    mut g_run_no = g_run_no + 1
    mut g_nruns = g_nruns + 1
    mut r.no = g_run_no
    mut r.proc = 0
    mut r.conn = c
    mut r.chan = 0
    mut r.why = 0
    mut r.started = __clock_ns()
    mut r.how = 256 + 9
    mut r.gr = 0
    let e: i64 = buf_copy(i64(&r.id), id, 64)
}

fn run_free(j: *Run) (r: i64) {
    mut j.no = 0
    mut g_nruns = g_nruns - 1
    mut r = 0
}

// GET /v1/runs
fn list_runs(c: *Http) (r: i64) {
    let b = http_scratch(c)
    let i: i64 = 0
    let n: i64 = 0
    mut r = buf_clear(b)
    mut r = buf_str(b, "{\"runs\":[")
    while i < g_max_runs {
        let j: *Run = &g_runs[i]
        if j.no != 0 {
            if n > 0 {
                mut r = buf_byte(b, ',')
            }
            mut r = buf_byte(b, '{')
            mut r = put_num(b, 1, "run", j.no)
            mut r = buf_str(b, ",\"program\":")
            mut r = json_put_str(b, view([u8], i64(&j.id), 64))
            mut r = put_num(b, 0, "ms", (__clock_ns() - j.started) / 1000000)
            mut r = buf_byte(b, '}')
            mut n = n + 1
        }
        mut i = i + 1
    }
    mut r = buf_str(b, "]}")
    mut r = answer(c, 200, b)
}

// Wait for the end of the program of the run j, which comes at fd.
coro wait_end(j: *Run, fd: i64) (r: stream<i32>) {
    let e: i64 = io_wait_read(fd)
    mut e = net_recv(fd, i64(&j.how), 8)
    while net_again(e) == 1 {
        mut e = io_wait_read(fd)
        mut e = net_recv(fd, i64(&j.how), 8)
    }
    // also the processes that it has started: they would hold its output
    mut e = proc_end(j.proc)
    mut j.proc = 0
    mut e = net_close(fd)
    mut e = __chan_send(j.chan, 1)
    yield 0
}

// Pass what comes from the program at fd (its descriptor which: 1 or 2)
// on to the client of the run j.
coro pump(j: *Run, fd: i64, which: i64) (r: stream<i32>) {
    let c: *Http = j.conn
    let cfd: i64 = http_fd(c)
    let buf: i64 = __malloc(16384)
    let line: i64 = __malloc(32)
    let have: i64 = 0       // the begin of a character that is not whole
    let go: i64 = 1
    let e: i64 = buf_init(line, 32768)
    while go == 1 {
        mut e = io_wait_read(fd)
        let n: i64 = net_recv(fd, buf + have, 16384 - have)
        if n > 0 {
            mut have = have + n
        } else if n == 0 || net_again(n) == 0 {
            mut go = 0
        }
        let s: [u8] = view([u8], buf, have)
        let whole: i64 = utf8_whole(s)
        mut e = buf_clear(line)
        if whole > 0 {
            mut e = put_output(line, which, s[..whole], 1)
        }
        if whole < 0 {
            mut e = put_output(line, which, s, 0)
            mut whole = have
        }
        mut e = buf_copy(buf, buf + whole, have - whole)
        mut have = have - whole
        if go == 0 && have > 0 {
            mut e = put_output(line, which, view([u8], buf, have), 0)
        }
        if buf_len(line) > 0 && http_broken(c) == 0 {
            mut e = http_chunk(c, buf_view(line))
            // the program waits when the client does not read
            while conn_send(c) == 0 {
                mut e = io_wait_write(cfd)
            }
        }
        if http_broken(c) == 1 {
            mut e = run_stop(j, 2)
        }
    }
    mut e = net_close(fd)
    mut e = buf_free(line)
    mut e = __release(line, 32)
    mut e = __release(buf, 16384)
    mut e = __chan_send(j.chan, 1)
    yield 0
}

// Stop the run j when its client goes away.
coro watch(j: *Run, cfd: i64) (r: stream<i32>) {
    let e: i64 = io_wait_read(cfd)
    if net_gone(cfd) == 1 {
        mut e = run_stop(j, 2)
    }
    mut e = __chan_send(j.chan, 2)
    yield 0
}

// The word s of a query as a string at the address to: "+" is a space,
// and %XX a byte.  Its length.
fn query_word(s: [u8], to: i64) (r: i64) {
    let t: [u8] = view([u8], to, s.len)
    let i: i64 = 0
    while i < s.len {
        mut t[i] = s[i]
        if s[i] == '+' {
            mut t[i] = ' '
        }
        mut i = i + 1
    }
    mut r = http_unescape(t, t)
    __byte_store(to, r, 0)
}

// The arguments of a run: the words "arg=..." of the query, behind the
// name "program".  The result is a block of memory: its size, then the
// vector, then the texts.  0 when there are too many (over 1000).
fn run_args(q: [u8]) (r: i64) {
    let size: i64 = 8 + 1002 * 8 + q.len + 64
    let n: i64 = 1
    let i: i64 = 0
    let from: i64 = 0
    let e: i64 = 0
    mut r = __malloc(size)
    let text: i64 = r + 8 + 1002 * 8
    __mem_store(r, size)
    __mem_store(r + 8, "program")
    while i <= q.len {
        let c: i64 = at(q, i)
        if c == '&' || c < 0 {
            let w: [u8] = q[from..i]
            if w.len >= 4 && http_same(w.ptr, 4, "arg=") == 1 {
                if n <= 1000 {
                    __mem_store(r + 8 + n * 8, text)
                    mut text = text + query_word(w[4..], text) + 1
                }
                mut n = n + 1
            }
            mut from = i + 1
        }
        mut i = i + 1
    }
    if n > 1001 {
        mut e = __release(r, size)
        mut r = 0
    }
}

// The seconds of a run from the query: "seconds=N", at most --seconds;
// -1 when they are wrong.
fn run_seconds(q: [u8]) (r: i64) {
    let i: i64 = 0
    let from: i64 = 0
    mut r = g_max_seconds
    while i <= q.len {
        let c: i64 = at(q, i)
        if c == '&' || c < 0 {
            let w: [u8] = q[from..i]
            if w.len >= 8 && http_same(w.ptr, 8, "seconds=") == 1 {
                let n: i64 = number(w[8..])
                if n < 1 || (g_max_seconds > 0 && n > g_max_seconds) {
                    mut r = -1
                } else {
                    mut r = n
                }
            }
            mut from = i + 1
        }
        mut i = i + 1
    }
}

// POST /v1/programs/ID/run: start the program id (64 digits) for the
// request of c.  The record of the run, or 0 when the answer is an error.
fn run_start(c: *Http, id: i64) (r: *Run) {
    let t: [u8] = http_target(c)
    let p: [u8] = http_path(c)
    let q: [u8] = t[p.len..]
    let path: i64 = program_path(id)
    let pairs: i64 = __alloca(32)
    let fds: i64 = __alloca(32)
    let e: i64 = 0
    let k: i64 = 0
    mut r = 0
    if q.len > 0 {
        mut q = q[1..]
    }
    let seconds: i64 = run_seconds(q)
    let args: i64 = run_args(q)
    if file_there(path) == 0 {
        mut e = refuse(c, 404, "no such program (send it with POST /v1/programs)")
    } else if seconds < 0 {
        mut e = refuse(c, 400, "seconds: not a number of seconds that this daemon allows")
    } else if args == 0 {
        mut e = refuse(c, 400, "more than 1000 arguments")
    } else if g_nruns >= g_max_runs {
        mut e = refuse(c, 503, "as many programs run as this daemon allows")
    } else if has_program(c, id) == 0 {
        // this machine lacks what the program needs (needs.al): answered
        mut e = 0
    } else {
        let input: i64 = temp_name()
        let in_fd: i64 = -1
        if write_file(input, http_body(c)) == 1 {
            mut in_fd = __os_open(input, 0)
        }
        // the file goes when the program closes it
        mut e = __os_unlink(input)
        mut e = cat_free(input)
        mut k = 0
        while k < 3 && in_fd >= 0 {
            if proc_pair(pairs + k * 8) < 0 {
                mut e = __os_close(in_fd)
                while k > 0 {
                    mut k = k - 1
                    mut e = net_close(proc_pair_fd(pairs + k * 8, 0))
                    mut e = net_close(proc_pair_fd(pairs + k * 8, 1))
                }
                mut in_fd = -1
            }
            mut k = k + 1
        }
        if in_fd < 0 {
            mut e = refuse(c, 500, "no room for the run (files or descriptors)")
        } else {
            __mem_store(fds, in_fd)
            mut k = 0
            while k < 3 {
                __mem_store(fds + 8 + k * 8, proc_pair_fd(pairs + k * 8, 1))
                mut k = k + 1
            }
            // the program has the store of the daemon
            let env: i64 = obj_env(0)
            let pid: i64 = proc_start_env(path, args + 8, env, g_files, fds, seconds)
            mut e = obj_env_free(env)
            mut e = __os_close(in_fd)
            mut k = 0
            while k < 3 {
                mut e = net_close(proc_pair_fd(pairs + k * 8, 1))
                mut k = k + 1
            }
            if pid < 0 {
                mut k = 0
                while k < 3 {
                    mut e = net_close(proc_pair_fd(pairs + k * 8, 0))
                    mut k = k + 1
                }
                mut e = refuse(c, 500, "no process for the run")
            } else {
                let j: *Run = run_new(c, id)
                mut j.proc = pid
                mut j.chan = __chan_create(8)
                // the answer ends with the connection
                mut e = http_last(c)
                mut e = http_head(c, 200, "application/x-ndjson", -1, "Cache-Control: no-store\r\n")
                let b = http_scratch(c)
                mut e = buf_clear(b)
                mut e = buf_str(b, "{\"run\":")
                mut e = buf_num(b, g_run_no)
                mut e = buf_str(b, "}\n")
                mut e = http_chunk(c, buf_view(b))
                mut k = 0
                while k < 2 {
                    mut e = spawn(g_q, __coro_create(pump, j, proc_pair_fd(pairs + k * 8, 0), k + 1))
                    mut k = k + 1
                }
                mut e = spawn(g_q, __coro_create(wait_end, j, proc_pair_fd(pairs + 16, 0)))
                mut e = spawn(g_q, __coro_create(watch, j, http_fd(c)))
                mut r = j
            }
        }
    }
    if args != 0 {
        mut e = __release(args, __mem_load(args))
    }
    mut e = cat_free(path)
}

// The run j has ended, and all of its output is sent: the last line of
// the answer says how.
fn run_end(j: *Run, peer: *Peer) (r: i64) {
    let c: *Http = j.conn
    let b = http_scratch(c)
    let k: i64 = j.how
    let why: i64 = j.why
    let ms: i64 = (__clock_ns() - j.started) / 1000000
    mut r = buf_clear(b)
    if k < 256 {
        mut r = buf_str(b, "{\"status\":")
        mut r = buf_num(b, k)
    } else {
        mut r = buf_str(b, "{\"signal\":")
        mut r = buf_num(b, k - 256)
        if why == 1 {
            mut r = buf_str(b, ",\"reason\":\"stopped\"")
        }
        if why == 0 && k == 256 + 14 {
            mut r = buf_str(b, ",\"reason\":\"time\"")
        }
    }
    mut r = put_num(b, 0, "ms", ms)
    mut r = buf_str(b, "}\n")
    mut r = http_chunk(c, buf_view(b))
    mut r = http_chunk_end(c)
    mut r = log_peer(peer)
    mut r = say("run ")
    mut r = say_num(j.no)
    mut r = say(" of ")
    mut r = __os_write(2, i64(&j.id), 12)
    if k < 256 {
        mut r = say(": status ")
        mut r = say_num(k)
    } else {
        mut r = say(": signal ")
        mut r = say_num(k - 256)
    }
    if why == 1 {
        mut r = say(" (stopped)")
    }
    if why == 2 {
        mut r = say(" (the client went away)")
    }
    mut r = say(", ")
    mut r = say_num(ms)
    mut r = say(" ms\n")
}

// === Programs ===
//
// A translation, also of a program that describes its graph (hub_ask).
struct Load {
    proc: i64,          // the process
    fd: i64,            // the socket of its output
    source: i64,        // the source, a file; for a graph (hub_ask):
                        // its arguments
    out: i64,           // the executable it makes; for a graph: its
                        // seconds
    got: Buf,           // the output, whose last 8 bytes are the
                        // status
    spare: i64
}

// POST /v1/programs: the record of the translation, or 0 when the answer
// is ready.  The id goes into the 64 bytes at id.
fn load_start(c: *Http, id: i64) (r: *Load) {
    let s: [u8] = http_body(c)
    let pair: i64 = __alloca(16)
    let fds: i64 = __alloca(32)
    let args: i64 = __alloca(48)
    let e: i64 = sha256_hex(s, view([u8], id, 64))
    let path: i64 = program_path(id)
    let there: i64 = file_there(path)
    mut r = 0
    mut e = cat_free(path)
    if there == 1 {
        let text: i64 = program_text(id)
        if file_there(text) == 0 {
            mut e = write_file(text, s)
        }
        mut e = cat_free(text)
        mut e = load_answer(c, id, 200)
    } else {
        let source: i64 = temp_name()
        let out: i64 = cat(source, ".out", 0)
        let pid: i64 = -1
        if write_file(source, s) == 1 {
            if proc_pair(pair) >= 0 {
                let fd: i64 = proc_pair_fd(pair, 1)
                let null: i64 = __os_open("/dev/null", 2)
                __mem_store(fds, null)
                __mem_store(fds + 8, fd)
                __mem_store(fds + 16, fd)
                __mem_store(fds + 24, fd)
                __mem_store(args, g_as)
                __mem_store(args + 8, source)
                __mem_store(args + 16, out)
                __mem_store(args + 24, "--exec")
                // functions of a page end the program when it calls them
                __mem_store(args + 32, "--host-stubs")
                __mem_store(args + 40, 0)
                if has_mlx_text(s) == 1 {
                    // with the functions of MLX (needs.al)
                    __mem_store(args, "/bin/bash")
                    __mem_store(args + 8, g_mlx_link)
                    __mem_store(args + 16, source)
                    __mem_store(args + 24, out)
                    __mem_store(args + 32, g_as)
                    mut pid = proc_start("/bin/bash", args, g_tmp, fds, 600)
                } else {
                    mut pid = proc_start(g_as, args, g_tmp, fds, 60)
                }
                mut e = __os_close(null)
                mut e = net_close(fd)
                if pid < 0 {
                    mut e = net_close(proc_pair_fd(pair, 0))
                }
            }
        }
        if pid < 0 {
            mut e = refuse(c, 500, "no room for the translation (files or processes)")
            mut e = __os_unlink(source)
            mut e = cat_free(source)
            mut e = cat_free(out)
        } else {
            mut r = __malloc(__size_of(Load))
            mut r.proc = pid
            mut r.fd = proc_pair_fd(pair, 0)
            mut r.source = source
            mut r.out = out
            mut e = buf_init(&r.got, 4096)
        }
    }
}

// {"id":ID}: 200 when the daemon had the program, 201 when it is new.
fn load_answer(c: *Http, id: i64, status: i64) (r: i64) {
    let b = http_scratch(c)
    mut r = buf_clear(b)
    mut r = buf_str(b, "{\"id\":")
    mut r = json_put_str(b, view([u8], id, 64))
    mut r = buf_byte(b, '}')
    mut r = answer(c, status, b)
}

// Read what the assembler says: 1 when it has ended.
fn load_read(t: *Load) (r: i64) {
    let b: *Buf = &t.got
    let n: i64 = 1
    mut r = 0
    while n > 0 {
        // the first 64 KiB of messages are enough; the end is needed
        if buf_len(b) > 65536 + 4096 {
            mut n = buf_copy(buf_ptr(b) + 65536, buf_ptr(b) + buf_len(b) - 8, 8)
            mut n = buf_cut(b, 65536 + 8)
        }
        mut n = buf_need(b, 4096)
        mut n = net_recv(t.fd, buf_ptr(b) + buf_len(b), 4096)
        if n > 0 {
            __mem_store(b + 8, buf_len(b) + n)
        } else if n == 0 || net_again(n) == 0 {
            mut r = 1
        }
    }
}

// The translation t is done: keep the program, or say what is wrong with
// it.
fn load_end(c: *Http, t: *Load, id: i64, peer: *Peer) (r: i64) {
    let source: i64 = t.source
    let out: i64 = t.out
    let path: i64 = program_path(id)
    let b = http_scratch(c)
    let k: i64 = -1
    mut r = proc_end(t.proc)
    mut r = net_close(t.fd)
    if buf_len(&t.got) >= 8 {
        mut r = buf_cut(&t.got, buf_len(&t.got) - 8)
        mut k = __mem_load(buf_ptr(&t.got) + buf_len(&t.got))
    }
    mut r = log_peer(peer)
    mut r = say("program ")
    mut r = __os_write(2, id, 12)
    if k == 0 && proc_rename(out, path) >= 0 {
        let text: i64 = program_text(id)
        mut r = proc_rename(source, text)
        mut r = cat_free(text)
        mut r = say("\n")
        mut r = load_answer(c, id, 201)
    } else {
        mut r = say(": refused\n")
        mut r = __os_unlink(out)
        if k == 1 {
            // the messages of the assembler, with "program" for the name
            // of the file
            let m: [u8] = buf_view(&t.got)
            let n: i64 = buf_cstr_len(source)
            let msg: i64 = __alloca(32)
            let i: i64 = 0
            mut r = buf_init(msg, m.len + 64)
            while i < m.len {
                let hit: i64 = 0
                if i + n <= m.len {
                    mut hit = same(m[i..i + n], source)
                }
                if hit == 1 {
                    mut r = buf_str(msg, "program")
                    mut i = i + n
                } else {
                    mut r = buf_byte(msg, m[i])
                    mut i = i + 1
                }
            }
            mut r = buf_clear(b)
            mut r = buf_str(b, "{\"error\":\"the assembler refused the program\",\"messages\":")
            mut r = json_put_str(b, buf_view(msg))
            mut r = buf_byte(b, '}')
            mut r = answer(c, 400, b)
            mut r = buf_free(msg)
        } else {
            mut r = refuse(c, 500, "the assembler did not finish")
        }
    }
    mut r = __os_unlink(source)
    mut r = cat_free(source)
    mut r = cat_free(out)
    mut r = cat_free(path)
    mut r = buf_free(&t.got)
    mut r = __release(t, __size_of(Load))
}

// === Requests ===

// 1 when the 64 bytes at i of p are an id; p has as many.
fn id_at(p: [u8], i: i64) (r: i64) {
    let k: i64 = 0
    mut r = 0
    if i + 64 <= p.len {
        mut r = 1
        while k < 64 {
            let c: i64 = p[i + k]
            if (c < '0' || c > '9') && (c < 'a' || c > 'f') {
                mut r = 0
            }
            mut k = k + 1
        }
    }
}

// The addresses of the requests (request).
const AT_NONE = 0           // any other address
const AT_ABOUT = 1          // /v1
const AT_PROGRAMS = 2       // /v1/programs
const AT_PROGRAM = 3        // /v1/programs/ID
const AT_RUN = 4            // /v1/programs/ID/run
const AT_RUNS = 5           // /v1/runs
const AT_RUN_N = 6          // /v1/runs/N
const AT_GRAPH = 7          // /v1/programs/ID/graph
const AT_PART = 8           // /v1/programs/ID/part
const AT_GRAPH_KEY = 9      // /v1/graphs/KEY
const AT_STANDBY = 10       // /v1/programs/ID/standby
const AT_LINES = 11         // /v1/graphs/KEY/lines
const AT_LINK = 12          // /v1/links/ID, on the connection of that link
const AT_RELAY = 13         // /v1/relay/attach, a node of the network on a
                            // relay (relay.al)

// What is left to do for a request when request has looked at it: the
// work that takes time is done by serve, the coroutine of the connection.
const DO_NOTHING = 0        // the answer is ready
const DO_TRANSLATE = 1      // a program is to be translated
const DO_RUN = 2            // a program is to be run
const DO_GRAPH = 3          // the graph of a program is to be run
const DO_PART = 4           // one part of a graph, for another daemon
const DO_PAGE = 5           // a page takes part in a graph
const DO_FOLLOW = 6         // this daemon is to follow a graph of another
const DO_COME_BACK = 7      // the client of a graph comes back
const DO_LINK = 8           // the link of an edge between two daemons
const DO_ATTACH = 9         // a node keeps a connection to this relay
const DO_FETCH = 10         // a part asks for an object of another daemon
const DO_NAME = 11          // a name of the overlay network is asked for

// Answer the request of c: DO_NOTHING when the answer is ready, else what
// serve is to do (DO_...), with the id of the program in the 64 bytes at
// id (for DO_TRANSLATE it is not known yet).
fn request(c: *Http, id: i64) (r: i64) {
    let p: [u8] = http_path(c)
    let get: i64 = http_method_is(c, "GET")
    let post: i64 = http_method_is(c, "POST")
    let del: i64 = http_method_is(c, "DELETE")
    let what: i64 = AT_NONE     // the address, AT_...
    let e: i64 = 0
    mut r = DO_NOTHING
    if same(p, "/v1") == 1 { mut what = AT_ABOUT }
    if same(p, "/v1/programs") == 1 { mut what = AT_PROGRAMS }
    if same(p, "/v1/runs") == 1 { mut what = AT_RUNS }
    if p.len >= 77 {
        if same(p[..13], "/v1/programs/") == 1 && id_at(p, 13) == 1 {
            mut e = buf_copy(id, p.ptr + 13, 64)
            if p.len == 77 { mut what = AT_PROGRAM }
            if same(p[77..], "/run") == 1 { mut what = AT_RUN }
            if same(p[77..], "/graph") == 1 { mut what = AT_GRAPH }
            if same(p[77..], "/part") == 1 { mut what = AT_PART }
            if same(p[77..], "/standby") == 1 { mut what = AT_STANDBY }
        }
    }
    if p.len > 11 {
        if same(p[..11], "/v1/graphs/") == 1 { mut what = AT_GRAPH_KEY }
        if p.len == 49 && what == AT_GRAPH_KEY {
            if same(p[43..], "/lines") == 1 { mut what = AT_LINES }
        }
    }
    if p.len > 9 {
        if same(p[..9], "/v1/runs/") == 1 && number(p[9..]) > 0 { mut what = AT_RUN_N }
    }
    if same(p, "/v1/relay/attach") == 1 && g_ovd_relay == 1 && get == 1 && http_header_has(c, "upgrade", "dfvm-relay") == 1 {
        mut what = AT_RELAY
    }
    // the link of a graph for objects (store.al)
    let ol: *OStore = obj_conn(http_fd(c))
    // the link of an edge between two daemons (direct.al)
    let dl: *DLink = direct_conn(http_fd(c))
    if dl != 0 && p.len == 42 && post == 1 && http_header_has(c, "upgrade", "dfvm-edge") == 1 {
        if same(p[..10], "/v1/links/") == 1 && same(p[10..], i64(&dl.id)) == 1 { mut what = AT_LINK }
    }
    if http_method_is(c, "OPTIONS") == 1 {
        // a page asks before it sends a request with a token
        mut e = http_respond(c, 204, 0, view([u8], "", 0), "Access-Control-Allow-Methods: GET, HEAD, POST, PUT, DELETE, OPTIONS\r\nAccess-Control-Allow-Headers: Authorization, Content-Type\r\nAccess-Control-Allow-Private-Network: true\r\nAccess-Control-Max-Age: 86400\r\n")
    } else if what == AT_LINK {
        mut r = DO_LINK
    } else if what == AT_RELAY && ovd_peer(c) != 0 {
        mut r = DO_ATTACH
    } else if dl != 0 {
        mut e = refuse(c, 403, "a connection for a link of two daemons takes that link only")
    } else if ol != 0 {
        // it may read objects while its graph is there
        if ol.dead == 1 || obj_request(c, 1) == 0 {
            mut e = refuse(c, 403, "a connection for the objects of a graph reads objects only, while the graph runs")
        }
    } else if same(p, "/v1/store/fetch") == 1 && post == 1 {
        // a part of a graph, with the key of its graph
        mut r = DO_FETCH
    } else if net_name_at(p) == 1 && (get == 1 || http_method_is(c, "PUT") == 1) {
        // a name of the overlay network, which its control plane keeps
        mut r = DO_NAME
    } else if what == AT_LINES && get == 1 {
        mut r = DO_COME_BACK
    } else if what == AT_GRAPH_KEY && del == 1 && p.len == 43 {
        let g: *Graph = graph_find(p)
        if g == 0 {
            mut e = refuse(c, 404, "no such graph: it has ended, or this daemon does not follow it")
        } else {
            mut e = run_stop(g.run, 1)
            let b = http_scratch(c)
            mut e = buf_clear(b)
            mut e = buf_str(b, "{\"stopped\":true}")
            mut e = answer(c, 200, b)
        }
    } else if what == AT_GRAPH_KEY || what == AT_LINES {
        // the key in the address is enough
        let part: i64 = page_part(p)
        if part == 0 || get == 0 {
            mut e = refuse(c, 404, "no graph waits for a page with this key")
        } else if part == 1 {
            mut e = refuse(c, 409, "a page has taken this part of the graph already, or this daemon only follows the graph")
        } else if ws_asked(c) == 1 && p.len == 43 {
            mut r = DO_PAGE
        } else {
            mut e = page_about(c, part)
        }
    } else if allowed(c) == 0 {
        mut e = refuse(c, 401, "the request needs the header Authorization: Bearer TOKEN, with the token of this daemon")
    } else if ovd_refuses(c, what) == 1 {
        // a node of the network that the policy does not let do it
        mut r = DO_NOTHING
    } else if what == AT_NONE && obj_request(c, 0) == 1 {
        // an object or a name of the store (store.al)
        mut r = DO_NOTHING
    } else if what == AT_NONE {
        mut e = refuse(c, 404, "no such address")
    } else if what == AT_ABOUT && get == 1 {
        mut e = about(c)
    } else if what == AT_PROGRAMS && post == 1 {
        mut r = DO_TRANSLATE
    } else if what == AT_PROGRAM && get + del == 1 {
        let path: i64 = program_path(id)
        if file_there(path) == 0 {
            mut e = refuse(c, 404, "no such program")
        } else {
            if del == 1 {
                let text: i64 = program_text(id)
                mut e = __os_unlink(path)
                mut e = __os_unlink(text)
                mut e = cat_free(text)
            }
            mut e = load_answer(c, id, 200)
        }
        mut e = cat_free(path)
    } else if what == AT_RUN && post == 1 {
        mut r = DO_RUN
    } else if what == AT_GRAPH && post == 1 {
        mut r = DO_GRAPH
    } else if what == AT_PART && post == 1 {
        mut r = DO_PART
    } else if what == AT_STANDBY && post == 1 {
        mut r = DO_FOLLOW
    } else if what == AT_RUNS && get == 1 {
        mut e = list_runs(c)
    } else if what == AT_RUN_N && del == 1 {
        let j: *Run = run_find(number(p[9..]))
        if j == 0 {
            mut e = refuse(c, 404, "no such run")
        } else {
            mut e = run_stop(j, 1)
            let b = http_scratch(c)
            mut e = buf_clear(b)
            mut e = buf_byte(b, '{')
            mut e = put_num(b, 1, "run", j.no)
            mut e = buf_byte(b, '}')
            mut e = answer(c, 200, b)
        }
    } else {
        mut e = refuse(c, 405, "this address does not take this method")
    }
}

fn log_peer(peer: *Peer) (r: i64) {
    let t: *Load = __alloca(__size_of(Load))
    let n: i64 = net_ip_text(&peer.ip, view([u8], t, 64))
    mut r = __os_write(2, t, n)
    mut r = say(" ")
}

// How many connections of the address of p count for the limit of one
// address, after adding add (1, -1 or 0) to them.
fn client_count(p: *Peer, add: i64) (r: i64) {
    let a: i64 = p.ip.a
    let b: i64 = p.ip.b
    let i: i64 = 0
    let at: i64 = -1
    let free: i64 = -1
    if net_ip_is4(&p.ip) == 0 {
        mut b = 0
    }
    while i < g_clients.len {
        if g_clients[i].n > 0 {
            if g_clients[i].ip.a == a && g_clients[i].ip.b == b {
                mut at = i
            }
        } else if free < 0 {
            mut free = i
        }
        mut i = i + 1
    }
    if at < 0 && add > 0 && free >= 0 {
        mut at = free
        mut g_clients[at].ip.a = a
        mut g_clients[at].ip.b = b
    }
    mut r = 0
    if at >= 0 {
        mut g_clients[at].n = g_clients[at].n + add
        mut r = g_clients[at].n
    }
}

// The connection c, which ends, has given its answer.  A client that has
// not read the request to its end yet would lose it if the connection
// were closed now; so the daemon ends sending and drops what still comes,
// for two seconds at most (the link rl).
fn last_words(c: *Http, rl: *Link) (r: i64) {
    mut r = 0
    if conn_secure(c) == 0 && http_broken(c) == 0 {
        mut r = proc_shutdown_send(http_fd(c))
        mut rl.due = __clock_ns() + 2000000000
        mut rl.reads = 1
        mut r = 1
    }
}

// A connection of the client p.
coro serve(c: *Http, p: *Peer) (r: stream<i32>) {
    let fd: i64 = http_fd(c)
    let id: i64 = __malloc(64)
    let rl = link_new(5, fd, 0)
    let go: i64 = 1
    let k: i64 = 0
    let e: i64 = 0
    let early: i64 = 0
    let body: i64 = 0
    mut e = http_hold(c)
    while go == 1 {
        mut e = link_wait(rl, 1)
        mut early = 0
        mut body = 0
        mut k = conn_ready(c, p.may)
        while k == 0 || k == 2 {
            if k == 2 {
                // the head is in: the body only when it may come
                if p.counted == 1 && p.may == 1 && allowed(c) == 1 {
                    mut e = client_count(p, -1)
                    mut p.counted = 0
                }
                if p.may == 0 || (http_body_len(c) > 0 && allowed(c) == 0) {
                    mut early = 1
                    mut k = 1
                } else {
                    mut e = http_go_on(c)
                    mut e = link_wait(rl, 1)
                    mut body = 1
                    mut k = conn_ready(c, p.may)
                }
            } else {
                while conn_send(c) == 0 {
                    mut e = io_wait_write(fd)
                }
                mut e = link_reads(conn_link(c), 1)
                mut e = io_wait_read(fd)
                mut e = conn_recv(c)
                mut k = link_reads(conn_link(c), 0)
                if e == 0 || e == -2 {
                    mut k = -1
                } else if e == -3 {
                    mut k = -413
                } else {
                    if e > 0 && body == 1 {
                        // the body goes on
                        mut e = link_wait(rl, 1)
                    }
                    mut k = conn_ready(c, p.may)
                }
            }
        }
        mut e = link_wait(rl, 0)
        if k == -1001 {
            // the first side of a session of this relay: it waits for the
            // other, and then a process of its own has the socket
            let t: *RTicket = g_relay_wait
            while t.paired == 0 && __clock_ns() - t.made <= RELAY_TICKET_LIFE {
                mut e = io_wait_read_until(g_ovd_sleeper, __clock_ns() + 20000000)
            }
            mut t.fd = -1
            mut k = -1
        }
        if k == -1 {
            mut go = 0
        } else {
            let todo: i64 = DO_NOTHING
            if p.may == 0 {
                mut e = http_last(c)
                mut e = refuse(c, 403, "this client address may not come in")
            } else if early == 1 {
                mut e = http_last(c)
                mut e = refuse(c, 401, "the request needs the header Authorization: Bearer TOKEN, with the token of this daemon")
            } else if k < 0 {
                let why: string = http_reason(0 - k)
                if k == -401 {
                    mut why = "this encrypted connection was made with another token"
                }
                mut e = http_last(c)
                mut e = refuse(c, 0 - k, why)
            } else {
                mut todo = request(c, id)
                if conn_secure(c) != 0 && (todo == DO_RUN || todo == DO_GRAPH || todo == DO_PAGE || todo == DO_COME_BACK) {
                    // they look at the connection itself, not at what
                    // comes over it
                    mut todo = DO_NOTHING
                    mut e = refuse(c, 400, "an encrypted connection takes programs and parts of graphs only")
                }
            }
            if todo == DO_TRANSLATE {
                let t: *Load = load_start(c, id)
                if t != 0 {
                    let done: i64 = 0
                    while done == 0 {
                        mut e = io_wait_read(t.fd)
                        mut done = load_read(t)
                    }
                    mut e = load_end(c, t, id, p)
                }
            }
            if todo == DO_RUN {
                let j: *Run = run_start(c, id)
                if j != 0 {
                    let streams: i64 = 3
                    let watched: i64 = 1
                    while conn_send(c) == 0 {
                        mut e = io_wait_write(fd)
                    }
                    while streams > 0 {
                        mut e = __chan_recv_b(j.chan)
                        if e == 1 {
                            mut streams = streams - 1
                        } else {
                            mut watched = 0
                        }
                    }
                    mut e = run_end(j, p)
                    while conn_send(c) == 0 {
                        mut e = io_wait_write(fd)
                    }
                    // this also ends the wait of watch
                    mut e = proc_shutdown(fd)
                    if watched == 1 {
                        mut e = __chan_recv_b(j.chan)
                    }
                    mut e = __release(j.chan, 144)
                    mut e = run_free(j)
                }
            }
            if todo == DO_GRAPH {
                // a graph: first the program describes it
                let t: *Load = hub_ask(c, id)
                if t != 0 {
                    let done: i64 = 0
                    while done == 0 {
                        mut e = io_wait_read(t.fd)
                        mut done = load_read(t)
                    }
                    let g: *Graph = hub_start(c, t, id)
                    if g != 0 {
                        if g.standby == 1 {
                            // it may go on without this connection
                            mut g_from = 0
                            mut g_kept = g
                            mut todo = DO_COME_BACK
                            mut g = 0
                        }
                    }
                    if g != 0 {
                        // the last line comes when nothing works for the
                        // graph but the writer to this client
                        while g.state < 2 || g.coros > 1 {
                            mut e = __chan_recv_b(g.wake)
                        }
                        mut e = hub_last(g, p)
                        while g.coros > 0 {
                            mut e = __chan_recv_b(g.wake)
                        }
                        mut e = proc_shutdown(fd)
                        while g.looked == 1 {
                            mut e = __chan_recv_b(g.wake)
                        }
                        mut e = run_free(g.run)
                        mut e = hub_free(g)
                    }
                }
            }
            if todo == DO_COME_BACK {
                // the answer about a graph with a standby: all of it, or
                // what a client that comes back does not have
                let g: *Graph = g_kept
                mut g_kept = 0
                if g == 0 {
                    mut g = client_request(c)
                }
                if g != 0 {
                    let a: *Part = client_new(g, c, g_from)
                    while a.bits == 0 {
                        mut e = __chan_recv_b(a.retry_at)
                    }
                    while a.writer.state < 3 {
                        mut e = __chan_recv_b(a.retry_at)
                    }
                    // this also ends the wait of client_watch
                    mut e = proc_shutdown(fd)
                    while a.coros > 0 {
                        mut e = __chan_recv_b(a.retry_at)
                    }
                    mut e = client_free(a)
                }
            }
            if todo == DO_FOLLOW {
                // follow a graph of another daemon
                let f: *Follow = stand_request(c, id)
                if f != 0 {
                    let l: *Link = conn_link(c)
                    let more: i64 = 1
                    mut e = http_next(c)
                    while more == 1 {
                        if buf_len(&c.got) > 0 {
                            mut more = stand_frames(f, c)
                        }
                        while conn_send(c) == 0 {
                            mut e = io_wait_write(fd)
                        }
                        if more == 1 && f.mode == 0 {
                            mut e = link_reads(l, 1)
                            mut e = io_wait_read(fd)
                            mut e = conn_recv(c)
                            mut more = link_reads(l, 0)
                            mut more = 1
                            if e == 0 || e < -1 {
                                mut more = 0
                            }
                        } else {
                            mut more = 0
                        }
                    }
                    mut e = proc_shutdown(fd)
                    mut f.conn = 0
                    if f.gr != 0 && f.mode == 0 {
                        // the client may come now
                        let t = link_new(4, 0, f.wake)
                        let end: i64 = __clock_ns() + g_group_wait * 1000000000
                        while f.mode == 0 && __clock_ns() < end {
                            mut e = __chan_recv_b(f.wake)
                        }
                        mut e = link_drop(t)
                    }
                    if f.gr != 0 && f.mode != 1 {
                        // what still fetches the record of the hub ends
                        // first (rec_copier, again.al)
                        mut f.gr.state = 2
                        while f.gr.coros > 0 {
                            mut e = __chan_recv_b(f.gr.wake)
                        }
                    }
                    mut e = stand_end(f)
                }
            }
            if todo == DO_ATTACH {
                // a node of the network keeps this connection to the relay
                let l: *Link = conn_link(c)
                let a: *RAttach = relay_attach_add(c, ovd_peer(c).node.name)
                let head: string = "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: dfvm-relay\r\n\r\n"
                mut e = http_next(c)
                mut e = secure_send(conn_secure(c), fd, head + 0, __str_len(head))
                mut e = link_reads(l, 1)
                while a.gone == 0 {
                    if buf_len(&c.got) > 0 {
                        mut e = relay_lines(a)
                    }
                    if a.gone == 0 {
                        mut e = io_wait_read_until(fd, __clock_ns() + 5000000000)
                        if e > 0 {
                            mut e = conn_recv(c)
                            if e == 0 || e < -1 {
                                mut a.gone = 1
                            }
                        }
                        mut e = relay_expire()
                    }
                }
                mut e = link_reads(l, 0)
                mut e = relay_attach_drop(a)
                mut go = 0
            }
            if todo == DO_FETCH {
                // a part asks for an object that another daemon of its
                // graph has (store.al): the answer when it is here
                let f: *OFetch = obj_fetch_start(c)
                if f != 0 {
                    while f.done == 0 {
                        mut e = __chan_recv_b(f.wake)
                    }
                    mut e = obj_fetch_answer(c, f)
                }
            }
            if todo == DO_NAME {
                // a name of the overlay network (store.al): the answer
                // when the control plane has given its own
                let na: *NameAsk = net_name_start(c)
                if na != 0 {
                    while na.done == 0 {
                        mut e = __chan_recv_b(na.wake)
                    }
                    mut e = net_name_answer(c, na)
                }
            }
            if todo == DO_LINK {
                // the link of an edge between two daemons (direct.al): it
                // takes the connection until the link ends
                let dl: *DLink = direct_conn(fd)
                let done: i64 = __chan_create(1)
                mut e = hub_spawn(dl.gr, __coro_create(direct_accept, c, dl, done))
                mut e = __chan_recv_b(done)
                mut e = __chan_free(done)
                mut e = direct_conn_drop(fd)
                mut go = 0
            }
            if todo == DO_PART {
                // a part of a graph for another daemon
                let g: *Graph = part_request(c, id)
                if g != 0 {
                    mut g.looked = 1
                    mut e = http_next(c)
                    mut e = spawn(g_q, __coro_create(part_up, g))
                    while g.state < 2 || g.coros > 1 {
                        // the links of direct edges end with the graph
                        if g.state == 2 && g.ndlinks > 0 { mut e = direct_end(g) }
                        mut e = __chan_recv_b(g.wake)
                    }
                    mut e = part_last(g, p)
                    mut e = writer_end(g.writer, 1)
                    while g.coros > 0 {
                        mut e = __chan_recv_b(g.wake)
                    }
                    mut e = proc_shutdown(fd)
                    while g.looked == 1 {
                        mut e = __chan_recv_b(g.wake)
                    }
                    mut e = run_free(g.run)
                    mut e = hub_free(g)
                }
            }
            if todo == DO_PAGE {
                // a page takes part in a graph
                let pg: *Part = page_join(c)
                let g: *Graph = pg.gr
                let w: *Writer = pg.writer
                let more: i64 = 1
                while more == 1 {
                    mut more = page_take(c, pg)
                    if more == 1 {
                        mut e = link_reads(pg.page_link, 1)
                        mut e = io_wait_read(fd)
                        mut e = conn_recv(c)
                        if e == 0 || e < -1 {
                            mut more = 0
                        }
                        if e > 0 {
                            mut e = link_heard(pg.page_link)
                        }
                        mut e = link_reads(pg.page_link, 0)
                        while hub_behind(g) == 1 {
                            mut e = __chan_recv_b(g.behind_wake)
                        }
                        mut e = hub_next(g)
                    }
                }
                mut e = page_left(pg, g_page_said)
                mut e = link_drop(pg.page_link)
                mut pg.page_link = 0
                while w.state < 3 {
                    mut e = __chan_recv_b(w.ended)
                }
                // the graph may go on without this connection
                mut w.conn = 0
                mut e = part_end(g, pg)
            }
            while conn_send(c) == 0 {
                mut e = io_wait_write(fd)
            }
            if http_keep(c) == 0 || http_broken(c) == 1 {
                mut go = 0
            }
            mut e = http_next(c)
        }
    }
    if last_words(c, rl) == 1 {
        mut k = 1
        while k != 0 && k != -2 {
            mut e = io_wait_read(fd)
            mut e = buf_clear(&c.got)
            mut k = http_recv(c)
        }
    }
    mut e = link_drop(rl)
    mut e = conn_close(c)
    mut e = __release(id, 64)
    if p.counted == 1 {
        mut e = client_count(p, -1)
    }
    free(p)
    mut g_conns = g_conns - 1
    yield 0
}

// A connection to a relay that has become one that came to this daemon
// (relay.al): served as such, from the address ip.
fn ovd_inbound(fd: i64, ip: *NetIp) (r: i64) {
    mut r = 0
    if g_conns < g_max_conns {
        let c: *Http = http_open(fd, g_max_bytes)
        if c != 0 {
            let p = make(Peer)
            mut p.ip = *ip
            mut p.may = 1
            mut p.counted = 0
            mut g_conns = g_conns + 1
            mut r = spawn(g_q, __coro_create(serve, c, p))
        } else {
            mut r = net_close(fd)
        }
    } else {
        mut r = net_close(fd)
    }
}

// The connections that come to the listening socket sfd.
coro listen(sfd: i64) (r: stream<i32>) {
    let e: i64 = 0
    let fd: i64 = 0
    while 1 == 1 {
        mut e = io_wait_read(sfd)
        mut fd = net_accept(sfd)
        while fd >= 0 {
            let c: i64 = 0
            if g_conns < g_max_conns {
                let p = make(Peer)
                let most: i64 = g_max_bytes
                if net_peer(fd, &p.ip) >= 0 {
                    mut p.may = 1
                    mut p.counted = 0
                    if g_acl != 0 {
                        mut p.may = net_acl_allows(g_acl, &p.ip)
                    }
                    if p.may == 0 {
                        // it only gets its 403
                        mut most = 16384
                    }
                    if g_conns * 2 >= g_max_conns && client_count(p, 0) >= g_per_address {
                        // too many of its connections wait
                        mut most = 0
                        if __clock_ns() - g_said_full > 10000000000 {
                            mut g_said_full = __clock_ns()
                            mut e = say("dfvmd: too many connections from ")
                            mut e = log_peer(p)
                            mut e = say("\n")
                        }
                    } else {
                        mut c = i64(http_open(fd, most))
                    }
                }
                if c == 0 {
                    free(p)
                } else {
                    mut p.counted = 1
                    mut e = client_count(p, 1)
                    mut g_conns = g_conns + 1
                    mut e = spawn(g_q, __coro_create(serve, c, p))
                }
            }
            if c == 0 {
                mut e = net_close(fd)
            }
            mut fd = net_accept(sfd)
        }
    }
    yield 0
}

// === The start ===

// One address of --host: "127.0.0.1", "::1", "127.0.0.1:8081",
// "[::1]:8081".  1 when it is one.
fn host_add(t: [u8]) (r: i64) {
    let a: [u8] = t
    let port: i64 = -1
    let colons: i64 = 0
    let last: i64 = 0
    let i: i64 = 0
    mut r = 1
    while i < t.len {
        if t[i] == ':' {
            mut colons = colons + 1
            mut last = i
        }
        mut i = i + 1
    }
    if at(t, 0) == '[' {
        mut i = 1
        while i < t.len && at(t, i) != ']' {
            mut i = i + 1
        }
        if i >= t.len {
            mut r = 0
        } else {
            mut a = t[1..i]
            if i + 1 < t.len {
                mut port = number(t[i + 2..])
                if t[i + 1] != ':' || port < 1 || port > 65535 {
                    mut r = 0
                }
            }
        }
    } else if colons == 1 {
        mut a = t[..last]
        mut port = number(t[last + 1..])
        if port < 1 || port > 65535 {
            mut r = 0
        }
    }
    if g_hosts.len == 0 {
        mut g_hosts = make([Host], 64)
    }
    if g_nhosts >= 64 {
        mut r = 0
    }
    if r == 1 {
        let h: *Host = &g_hosts[g_nhosts]
        if net_ip_parse(a, i64(&h.ip)) < 0 {
            mut r = 0
        } else {
            mut h.port = port
            mut g_nhosts = g_nhosts + 1
        }
    }
}

// The options, two words each.
// The options; --net takes no value (net.al).
fn options(args: [string]) (r: i64) {
    let list: [string] = make([string], args.len)
    let n: i64 = 0
    for a in args {
        if same(cs(a), "--net") == 1 {
            mut g_ovd_on = 1
        } else if same(cs(a), "--relay") == 1 {
            mut g_ovd_on = 1
            mut g_ovd_relay = 1
        } else if same(cs(a), "--hidden") == 1 {
            mut g_ovd_hidden = 1
        } else {
            mut list[n] = a
            mut n = n + 1
        }
    }
    mut r = options_of(list[..n])
}

fn options_of(args: [string]) (r: i64) {
    let i: i64 = 1
    let e: i64 = 0
    mut r = 0
    while i < args.len {
        let o: [u8] = cs(args[i])
        let v: i64 = 0
        let known: i64 = 0
        if i + 1 < args.len {
            mut v = i64(args[i + 1])
        }
        if same(o, "--host") + same(o, "--port") + same(o, "--allow") + same(o, "--deny") + same(o, "--dir") + same(o, "--dfvm-as") + same(o, "--runs") + same(o, "--seconds") + same(o, "--silence") + same(o, "--wait") + same(o, "--record") + same(o, "--read") + same(o, "--connections") + same(o, "--per-address") + same(o, "--store") + same(o, "--has") + same(o, "--mlx") == 0 {
            mut e = say("usage: dfvmd [--host ADDRESS]... [--port N] [--allow NETS] [--deny NETS]\n")
            mut e = say("             [--dir DIR] [--dfvm-as PATH] [--runs N] [--seconds N]\n")
            mut e = say("             [--silence N] [--wait N] [--record MIB] [--read N]\n")
            mut e = say("             [--connections N] [--per-address N] [--store DIR]\n")
            mut e = say("             [--has LABELS] [--mlx DIR] [--net | --relay] [--hidden]\n")
            mut e = say("  --host      an address to listen on (127.0.0.1), also ADDRESS:PORT\n")
            mut e = say("  --port      the port (3386)\n")
            mut e = say("  --allow, --deny   networks of clients, such as 10.0.0.0/8 or all; the first\n")
            mut e = say("              one that holds the address decides\n")
            mut e = say("  --dir       the folder of the daemon (~/.dfvmd): the token, the programs, and\n")
            mut e = say("              files, the folder that programs run in\n")
            mut e = say("  --dfvm-as   the DFVM assembler (dfvm-as next to this program)\n")
            mut e = say("  --runs      how many programs may run at once (8)\n")
            mut e = say("  --seconds   how long a program may run (600; 0: as long as it wants)\n")
            mut e = say("  --silence   after how many seconds without a sign of life another host of a\n")
            mut e = say("              graph is lost (20)\n")
            mut e = say("  --wait      for how many seconds a graph waits for a host of a group when it\n")
            mut e = say("              has none left (60)\n")
            mut e = say("  --record    how many MiB a graph with a standby may keep of what hosts\n")
            mut e = say("              outside groups got, to start them again, in the store (4096)\n")
            mut e = say("  --read      in how many seconds a request must come, and its body go on (10)\n")
            mut e = say("  --connections  how many connections may be open at once (128)\n")
            mut e = say("  --per-address  how many of them one address may have that have not shown\n")
            mut e = say("              the token, once half are taken (16)\n")
            mut e = say("  --store     the folder of the store of objects (ALANG_STORE, else ~/.alang/store)\n")
            mut e = say("  --has       labels of this machine for the needs of nodes, such as ssd,a100\n")
            mut e = say("              (the system, the processor, fuse and mlx it finds itself)\n")
            mut e = say("  --mlx       the folder of tools/mlx/build.sh --daemon DIR (mlx next to dfvm-as):\n")
            mut e = say("              programs whose extern fns need MLX are linked with it\n")
            mut e = say("  --net       be a node of the overlay network that dfvmd join has joined:\n")
            mut e = say("              nodes of the network come with their certificates, not the token\n")
            mut e = say("  --relay     with --net: also a relay of the network (its role must be relay)\n")
            mut e = say("  --hidden    with --net: give the map no address; other nodes come through a relay\n")
            mut e = say("dfvmd join CODE [--dir DIR] joins an overlay network with an invite of\n")
            mut e = say("dfvm-control (or --control HOST:PORT --root FINGERPRINT --network NAME --name NAME).\n")
            mut e = say("Whoever has the token can do on this machine what its user can do.\n")
            __os_exit(2)
        }
        if v == 0 {
            mut e = die(o.ptr, ": needs a value", 0)
        }
        if same(o, "--host") == 1 {
            if host_add(cs(v)) == 0 {
                mut e = die("--host: not an IP address (and a port): ", v, 0)
            }
        }
        if same(o, "--port") == 1 {
            mut g_port = number(cs(v))
            if g_port < 1 || g_port > 65535 {
                mut e = die("--port: not a port: ", v, 0)
            }
        }
        if same(o, "--allow") + same(o, "--deny") == 1 {
            if g_acl == 0 {
                mut g_acl = net_acl_new()
            }
            if net_acl_add(g_acl, same(o, "--allow"), cs(v)) < 1 {
                mut e = die(o.ptr, ": not a network: ", v)
            }
        }
        if same(o, "--dir") == 1 {
            mut g_dir = v
        }
        if same(o, "--dfvm-as") == 1 {
            mut g_as = v
        }
        if same(o, "--runs") == 1 {
            mut g_max_runs = number(cs(v))
            if g_max_runs < 1 || g_max_runs > 100 {
                mut e = die("--runs: not a number from 1 to 100: ", v, 0)
            }
        }
        if same(o, "--seconds") == 1 {
            mut g_max_seconds = number(cs(v))
            if g_max_seconds < 0 {
                mut e = die("--seconds: not a number: ", v, 0)
            }
        }
        if same(o, "--silence") == 1 {
            mut g_silence = number(cs(v))
            if g_silence < 3 || g_silence > 3600 {
                mut e = die("--silence: not a number from 3 to 3600: ", v, 0)
            }
        }
        if same(o, "--wait") == 1 {
            mut g_group_wait = number(cs(v))
            if g_group_wait < 1 || g_group_wait > 86400 {
                mut e = die("--wait: not a number from 1 to 86400: ", v, 0)
            }
        }
        if same(o, "--read") == 1 {
            mut g_read = number(cs(v))
            if g_read < 1 || g_read > 3600 {
                mut e = die("--read: not a number from 1 to 3600: ", v, 0)
            }
        }
        if same(o, "--connections") == 1 {
            mut g_max_conns = number(cs(v))
            if g_max_conns < 2 || g_max_conns > 4096 {
                mut e = die("--connections: not a number from 2 to 4096: ", v, 0)
            }
        }
        if same(o, "--per-address") == 1 {
            mut g_per_address = number(cs(v))
            if g_per_address < 1 || g_per_address > 4096 {
                mut e = die("--per-address: not a number from 1 to 4096: ", v, 0)
            }
        }
        if same(o, "--store") == 1 {
            mut g_store_opt = v
        }
        if same(o, "--has") == 1 {
            mut e = has_option(v)
        }
        if same(o, "--mlx") == 1 {
            mut g_mlx_dir = v
        }
        if same(o, "--record") == 1 {
            mut g_record = number(cs(v)) * 1048576
            if g_record < 0 {
                mut e = die("--record: not a number: ", v, 0)
            }
        }
        mut i = i + 2
    }
}

// The folder ~/.dfvmd, from the environment, which lies behind the
// vector of the arguments and its 0; 0 without HOME.
fn default_dir(args: [string]) (r: i64) {
    let p: i64 = args.ptr + (args.len + 1) * 8
    mut r = 0
    while __mem_load(p) != 0 {
        let s: [u8] = cs(__mem_load(p))
        if s.len > 5 && r == 0 {
            if same(s[..5], "HOME=") == 1 {
                mut r = cat(s.ptr + 5, "/.dfvmd", 0)
            }
        }
        mut p = p + 8
    }
}

// dfvm-as in the folder of this program, whose path is me_path.
fn default_as(me_path: string) (r: i64) {
    let me: [u8] = cs(me_path)
    let i: i64 = me.len
    while i > 0 && at(me, i - 1) != '/' {
        mut i = i - 1
    }
    mut r = __malloc(i + 8)
    let e: i64 = buf_copy(r, me.ptr, i)
    mut e = buf_copy(r + i, "dfvm-as", 7)
}

// The whole file path; no bytes when it cannot be read.
fn read_file(path: i64) (r: [u8]) {
    let fd: i64 = __os_open(path, 0)
    let n: i64 = 0
    let p: string = ""
    if fd >= 0 {
        mut n = __os_seek(fd, 0, 2)
        if n > 0 {
            mut p = __os_map_file(fd, n)
        }
        let e: i64 = __os_close(fd)
    }
    if n < 0 || p < 0 {
        mut n = 0
        mut p = ""
    }
    mut r = view([u8], p, n)
}

// path, with the working folder in front when it does not start with "/".
fn whole_path(path: i64) (r: i64) {
    mut r = path
    if __byte_load(path, 0) != '/' {
        let cwd: i64 = __malloc(1024)
        if proc_cwd(cwd) == 0 {
            mut r = die("the working folder has no name; use whole paths", 0, 0)
        }
        mut r = cat(cwd, "/", path)
        let e: i64 = __release(cwd, 1024)
    }
}

// The folders and the token.  The programs lie in a folder that has the
// digest of the assembler in its name, so that another assembler
// translates them again.
fn setup() (r: i64) {
    let h: [u8] = make([u8], 65)
    let n: i64 = 0
    mut g_dir = whole_path(g_dir)
    mut g_as = whole_path(g_as)
    let as: [u8] = read_file(g_as)
    if as.len == 0 {
        mut r = die("cannot read the assembler (--dfvm-as): ", g_as, 0)
    }
    mut r = sha256_hex(as, h)
    mut h[16] = 0
    mut r = proc_mkdir(g_dir)
    mut g_tmp = cat(g_dir, "/tmp", 0)
    mut g_files = cat(g_dir, "/files", 0)
    mut g_progs = cat(g_dir, "/programs-", h.ptr)
    mut r = proc_mkdir(g_tmp)
    mut r = proc_mkdir(g_files)
    mut r = proc_mkdir(g_progs)
    let path: i64 = cat(g_dir, "/token", 0)
    if file_there(path) == 0 {
        // 32 random bytes
        let raw: [u8] = make([u8], 32)
        if __random(raw.ptr, 32) != 0 {
            mut r = die("the kernel gives no random bytes", 0, 0)
        }
        mut r = sha256_hex(raw, h)
        mut h[64] = 10
        if write_file(path, h) == 0 {
            mut r = die("cannot write ", path, 0)
        }
    }
    let t: [u8] = read_file(path)
    mut n = t.len
    let go: i64 = 1
    while go == 1 && n > 0 {
        // the end of the line of the file (the length of the token) may
        // be known
        if public(at(t, n - 1) <= 32) {
            mut n = n - 1
        } else {
            mut go = 0
        }
    }
    if n < 16 {
        mut r = die("the token is shorter than 16 characters: ", path, 0)
    }
    mut g_token = t[..n]
}

fn say_url(h: *Host) (r: i64) {
    let t: [u8] = view([u8], __alloca(64), 64)
    let n: i64 = net_ip_text(&h.ip, t)
    mut r = say("http://")
    if net_ip_is4(&h.ip) == 0 {
        mut r = say("[")
    }
    mut r = __os_write(2, t.ptr, n)
    if net_ip_is4(&h.ip) == 0 {
        mut r = say("]")
    }
    mut r = say(":")
    mut r = say_num(h.port)
}

fn main(args: [string]) (r: i64) {
    let i: i64 = 0
    if args.len > 1 {
        if same(cs(args[1]), "join") == 1 {
            // join an overlay network (net.al)
            __os_exit(ovd_join(args))
        }
    }
    mut r = options(args)
    if g_dir == 0 {
        mut g_dir = default_dir(args)
        if g_dir == 0 {
            mut r = die("there is no HOME; say --dir", 0, 0)
        }
    }
    if g_as == 0 {
        mut g_as = default_as(args[0])
    }
    mut r = setup()
    // what this machine has, for the needs of nodes (needs.al)
    mut r = has_setup()
    if g_nhosts == 0 {
        mut r = host_add(cs("127.0.0.1"))
    }
    mut g_runs = make([Run], g_max_runs)
    mut g_clients = make([Client], g_max_conns)
    // the store of objects, and where the programs of this machine find
    // the daemon (store.al)
    if obj_setup(g_store_opt) == 0 {
        __os_exit(1)
    }
    // what an earlier daemon of this folder left of the records of its
    // graphs goes from the store (again.al)
    mut r = rec_sweep()
    while i < g_nhosts {
        let h: *Host = &g_hosts[i]
        if h.port < 0 {
            mut h.port = g_port
        }
        let sfd: i64 = net_listen_at(&h.ip, h.port, 128)
        if sfd < 0 {
            mut r = say("dfvmd: cannot listen on ")
            mut r = say_url(h)
            mut r = say("\n")
            __os_exit(1)
        }
        mut h.sock = sfd
        mut i = i + 1
    }
    mut g_q = __sched_create()
    if g_ovd_on == 1 {
        mut r = ovd_load()
        mut r = ovd_start(g_q)
    }
    mut i = 0
    while i < g_nhosts {
        mut r = say("dfvmd: ")
        mut r = say_url(&g_hosts[i])
        mut r = say("/v1\n")
        mut r = spawn(g_q, __coro_create(listen, g_hosts[i].sock))
        mut i = i + 1
    }
    mut r = say("dfvmd: the token is in ")
    mut r = say(g_dir)
    mut r = say("/token\n")
    __sched_run(g_q)
    mut r = 0
}
