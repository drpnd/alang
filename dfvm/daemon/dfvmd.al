// dfvmd: runs DFVM programs that come over HTTP, as machine code
//
//   dfvmd [--host ADDRESS]... [--port N] [--allow NETS] [--deny NETS]
//         [--dir DIR] [--dfvm-as PATH] [--runs N] [--seconds N]
//         [--silence N] [--wait N] [--record MIB] [--read N]
//         [--connections N] [--per-address N]
//
// A client sends a program as DFVM assembly, the text that the compiler
// writes.  The DFVM assembler makes an executable of it for this machine,
// and the daemon runs that as often as it is asked to, each time in a
// process of its own.  DAEMON.md describes the requests and the rules.
//
//   GET    /v1                      what this machine is, and the limits
//   POST   /v1/programs             a program: its id, or its errors
//   GET    /v1/programs/ID          200 when the daemon has the program
//   DELETE /v1/programs/ID          forget it
//   POST   /v1/programs/ID/run      run it; the body is its input
//   POST   /v1/programs/ID/graph    run it on several hosts (graph.al)
//   GET    /v1/graphs/KEY/lines     go on with the answer of a graph that
//                                   has a standby (standby.al)
//   GET    /v1/runs                 what runs now
//   DELETE /v1/runs/N               stop a run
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

import "lib/buf.al"
import "lib/json.al"
import "lib/net.al"
import "lib/http.al"
import "lib/proc.al"
import "lib/secure.al"
import "lib/sha256.al"
import "lib/spawn.al"
import "lib/ws.al"
import "dfvm/daemon/link.al"
import "dfvm/daemon/graph.al"
import "dfvm/daemon/again.al"
import "dfvm/daemon/standby.al"

let g_hosts: i64 = 0        // the listening addresses: 32 bytes each, the
let g_nhosts: i64 = 0       //   address, +16 the port (-1: g_port), +24 the socket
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
let g_runs: i64 = 0         // the table of runs: g_max_runs records, 0 is free
let g_nruns: i64 = 0        // how many run
let g_run_no: i64 = 0       // the number of the last run
let g_kept: i64 = 0         // a new graph with a standby, for serve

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
    mut r = 0 - 1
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
        mut r = 0 - 1
    }
    while i < s.len && r >= 0 {
        if s[i] >= '0' && s[i] <= '9' {
            mut r = r * 10 + s[i] - '0'
        } else {
            mut r = 0 - 1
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
            mut r = 0 - 1
        }
        let k: i64 = 1
        while k < n && i + k < s.len && r >= 0 {
            if s[i + k] < lo || s[i + k] > hi {
                mut r = 0 - 1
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
        mut r = buf_byte(b, 34)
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

fn answer(c: i64, status: i64, b: *Buf) (r: i64) {
    mut r = buf_byte(b, 10)
    mut r = http_respond(c, status, "application/json", buf_view(b), 0)
}

// {"error":MESSAGE}
fn refuse(c: i64, status: i64, msg: string) (r: i64) {
    let b = http_scratch(c)
    mut r = buf_clear(b)
    mut r = buf_str(b, "{\"error\":")
    mut r = json_put_cstr(b, msg)
    mut r = buf_byte(b, '}')
    if status == 401 {
        mut r = buf_byte(b, 10)
        mut r = http_respond(c, 401, "application/json", buf_view(b), "WWW-Authenticate: Bearer\r\n")
    } else {
        mut r = answer(c, status, b)
    }
}

// 1 when the request has the token.  Every byte is compared, so the time
// it takes says nothing about the token.
fn allowed(c: i64) (r: i64) {
    let v: i64 = http_header(c, "authorization")
    mut r = 0
    if __mem_load(c + 200) != 0 {
        // the handshake has shown that the client has it
        mut r = 1
    }
    if v >= 0 && g_http_vlen == g_token.len + 7 {
        let p: [u8] = view([u8], buf_ptr(c + 8) + v, g_http_vlen)
        if http_same(p.ptr, 7, "bearer ") == 1 {
            let diff: i64 = 0
            let i: i64 = 0
            while i < g_token.len {
                mut diff = diff | (p[i + 7] ^ g_token[i])
                mut i = i + 1
            }
            if diff == 0 {
                mut r = 1
            }
        }
    }
}

// GET /v1
fn about(c: i64) (r: i64) {
    let b = http_scratch(c)
    mut r = buf_clear(b)
    mut r = buf_str(b, "{\"name\":\"dfvmd\",\"system\":")
    let os: string = "macos"
    if __target_os() == 1 { mut os = "linux" }
    if __target_os() == 2 { mut os = "freebsd" }
    mut r = json_put_cstr(b, os)
    mut r = buf_str(b, ",\"processor\":")
    let cpu: string = "aarch64"
    if __target_cpu() == 1 { mut cpu = "x86-64" }
    mut r = json_put_cstr(b, cpu)
    mut r = put_num(b, 0, "cpus", __cpu_count())
    mut r = put_num(b, 0, "runs", g_nruns)
    mut r = put_num(b, 0, "max_runs", g_max_runs)
    mut r = put_num(b, 0, "max_seconds", g_max_seconds)
    mut r = put_num(b, 0, "max_bytes", g_max_bytes)
    mut r = buf_byte(b, '}')
    mut r = answer(c, 200, b)
}

// === Runs ===
//
// The record of a run (160 bytes of the table g_runs):
//   +0   its number, 0 when the record is free
//   +8   the process (the guard of proc_start), 0 when it has ended
//   +16  the connection
//   +24  a channel: 1 when a stream of the program ended, 2 when the
//        client is not looked after any more
//   +32  why it was stopped: 0 it was not, 1 by a request, 2 the client
//        went away
//   +40  when it started (clock_ns)
//   +48  the id of the program (64 bytes)
//   +112 how it ended, see proc_start
//   +128 the graph when it runs on several hosts (graph.al), else 0

fn run_find(no: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < g_max_runs {
        if __mem_load(g_runs + i * 160) == no && r == 0 {
            mut r = g_runs + i * 160
        }
        mut i = i + 1
    }
}

fn run_stop(j: i64, why: i64) (r: i64) {
    mut r = 0
    if __mem_load(j + 32) == 0 {
        __mem_store(j + 32, why)
        if __mem_load(j + 8) > 0 {
            mut r = proc_stop(__mem_load(j + 8))
        }
        if __mem_load(j + 128) != 0 {
            if __mem_load(__mem_load(j + 128) + 432) == 1 {
                // this daemon only follows the graph: not any more
                mut r = stand_drop(__mem_load(__mem_load(j + 128) + 632), 2)
            } else {
                mut r = hub_over(__mem_load(j + 128), "stopped by a request", 0)
            }
        }
    }
}

// A new run of the program id for the request of c; the caller has seen
// that there is room.
fn run_new(c: i64, id: i64) (r: i64) {
    mut r = run_find(0)
    mut g_run_no = g_run_no + 1
    mut g_nruns = g_nruns + 1
    __mem_store(r, g_run_no)
    __mem_store(r + 8, 0)
    __mem_store(r + 16, c)
    __mem_store(r + 24, 0)
    __mem_store(r + 32, 0)
    __mem_store(r + 40, __clock_ns())
    __mem_store(r + 112, 256 + 9)
    __mem_store(r + 128, 0)
    let e: i64 = buf_copy(r + 48, id, 64)
}

fn run_free(j: i64) (r: i64) {
    __mem_store(j, 0)
    mut g_nruns = g_nruns - 1
    mut r = 0
}

// GET /v1/runs
fn list_runs(c: i64) (r: i64) {
    let b = http_scratch(c)
    let i: i64 = 0
    let n: i64 = 0
    mut r = buf_clear(b)
    mut r = buf_str(b, "{\"runs\":[")
    while i < g_max_runs {
        let j: i64 = g_runs + i * 160
        if __mem_load(j) != 0 {
            if n > 0 {
                mut r = buf_byte(b, ',')
            }
            mut r = buf_byte(b, '{')
            mut r = put_num(b, 1, "run", __mem_load(j))
            mut r = buf_str(b, ",\"program\":")
            mut r = json_put_str(b, view([u8], j + 48, 64))
            mut r = put_num(b, 0, "ms", (__clock_ns() - __mem_load(j + 40)) / 1000000)
            mut r = buf_byte(b, '}')
            mut n = n + 1
        }
        mut i = i + 1
    }
    mut r = buf_str(b, "]}")
    mut r = answer(c, 200, b)
}

// Wait for the end of the program of the run j, which comes at fd.
coro wait_end(j: i64, fd: i64) (r: stream<i32>) {
    let e: i64 = __io_wait(fd, 1)
    mut e = net_recv(fd, j + 112, 8)
    while net_again(e) == 1 {
        mut e = __io_wait(fd, 1)
        mut e = net_recv(fd, j + 112, 8)
    }
    // also the processes that it has started: they would hold its output
    mut e = proc_end(__mem_load(j + 8))
    __mem_store(j + 8, 0)
    mut e = net_close(fd)
    mut e = __chan_send(__mem_load(j + 24), 1)
    yield 0
}

// Pass what comes from the program at fd (its descriptor which: 1 or 2)
// on to the client of the run j.
coro pump(j: i64, fd: i64, which: i64) (r: stream<i32>) {
    let c: i64 = __mem_load(j + 16)
    let cfd: i64 = http_fd(c)
    let buf: i64 = __malloc(16384)
    let line: i64 = __malloc(32)
    let have: i64 = 0       // the begin of a character that is not whole
    let go: i64 = 1
    let e: i64 = buf_init(line, 32768)
    while go == 1 {
        mut e = __io_wait(fd, 1)
        let n: i64 = net_recv(fd, buf + have, 16384 - have)
        if n > 0 {
            mut have = have + n
        } else {
            if n == 0 || net_again(n) == 0 {
                mut go = 0
            }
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
                mut e = __io_wait(cfd, 4)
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
    mut e = __chan_send(__mem_load(j + 24), 1)
    yield 0
}

// Stop the run j when its client goes away.
coro watch(j: i64, cfd: i64) (r: stream<i32>) {
    let e: i64 = __io_wait(cfd, 1)
    if net_gone(cfd) == 1 {
        mut e = run_stop(j, 2)
    }
    mut e = __chan_send(__mem_load(j + 24), 2)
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
                    mut r = 0 - 1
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
fn run_start(c: i64, id: i64) (r: i64) {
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
    } else {
    if seconds < 0 {
        mut e = refuse(c, 400, "seconds: not a number of seconds that this daemon allows")
    } else {
    if args == 0 {
        mut e = refuse(c, 400, "more than 1000 arguments")
    } else {
    if g_nruns >= g_max_runs {
        mut e = refuse(c, 503, "as many programs run as this daemon allows")
    } else {
        let input: i64 = temp_name()
        let in_fd: i64 = 0 - 1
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
                mut in_fd = 0 - 1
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
            let pid: i64 = proc_start(path, args + 8, g_files, fds, seconds)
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
                let j: i64 = run_new(c, id)
                __mem_store(j + 8, pid)
                __mem_store(j + 24, __chan_create(8))
                // the answer ends with the connection
                mut e = http_last(c)
                mut e = http_head(c, 200, "application/x-ndjson", 0 - 1, "Cache-Control: no-store\r\n")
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
fn run_end(j: i64, peer: *Peer) (r: i64) {
    let c: i64 = __mem_load(j + 16)
    let b = http_scratch(c)
    let k: i64 = __mem_load(j + 112)
    let why: i64 = __mem_load(j + 32)
    let ms: i64 = (__clock_ns() - __mem_load(j + 40)) / 1000000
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
    mut r = say_num(__mem_load(j))
    mut r = say(" of ")
    mut r = __os_write(2, j + 48, 12)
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
// A translation is a record of 64 bytes:
//   +0 the process, +8 the socket of its output, +16 the source, a file,
//   +24 the executable it makes, +32 a buffer for the output, whose last
//   8 bytes are how it ended

// POST /v1/programs: the record of the translation, or 0 when the answer
// is ready.  The id goes into the 64 bytes at id.
fn load_start(c: i64, id: i64) (r: i64) {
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
        let pid: i64 = 0 - 1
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
                mut pid = proc_start(g_as, args, g_tmp, fds, 60)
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
            mut r = __malloc(64)
            __mem_store(r, pid)
            __mem_store(r + 8, proc_pair_fd(pair, 0))
            __mem_store(r + 16, source)
            __mem_store(r + 24, out)
            mut e = buf_init(r + 32, 4096)
        }
    }
}

// {"id":ID}: 200 when the daemon had the program, 201 when it is new.
fn load_answer(c: i64, id: i64, status: i64) (r: i64) {
    let b = http_scratch(c)
    mut r = buf_clear(b)
    mut r = buf_str(b, "{\"id\":")
    mut r = json_put_str(b, view([u8], id, 64))
    mut r = buf_byte(b, '}')
    mut r = answer(c, status, b)
}

// Read what the assembler says: 1 when it has ended.
fn load_read(t: i64) (r: i64) {
    let b: i64 = t + 32
    let n: i64 = 1
    mut r = 0
    while n > 0 {
        // the first 64 KiB of messages are enough; the end is needed
        if buf_len(b) > 65536 + 4096 {
            mut n = buf_copy(buf_ptr(b) + 65536, buf_ptr(b) + buf_len(b) - 8, 8)
            mut n = buf_cut(b, 65536 + 8)
        }
        mut n = buf_room(b, 4096)
        mut n = net_recv(__mem_load(t + 8), buf_ptr(b) + buf_len(b), 4096)
        if n > 0 {
            __mem_store(b + 8, buf_len(b) + n)
        } else {
            if n == 0 || net_again(n) == 0 {
                mut r = 1
            }
        }
    }
}

// The translation t is done: keep the program, or say what is wrong with
// it.
fn load_end(c: i64, t: i64, id: i64, peer: *Peer) (r: i64) {
    let source: i64 = __mem_load(t + 16)
    let out: i64 = __mem_load(t + 24)
    let path: i64 = program_path(id)
    let b = http_scratch(c)
    let k: i64 = 0 - 1
    mut r = proc_end(__mem_load(t))
    mut r = net_close(__mem_load(t + 8))
    if buf_len(t + 32) >= 8 {
        mut r = buf_cut(t + 32, buf_len(t + 32) - 8)
        mut k = __mem_load(buf_ptr(t + 32) + buf_len(t + 32))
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
            let m: [u8] = buf_view(t + 32)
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
    mut r = buf_free(t + 32)
    mut r = __release(t, 64)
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

// Answer the request of c.  0 when the answer is ready; 1 when a program
// is to be translated, 2 when one is to be run, 3 when its graph is to be
// run and 4 when one part of that, with the id of the program in the 64
// bytes at id (for 1 it is not known yet); 5 when a page takes part in a
// graph, 6 when this daemon is to follow a graph of another one, and 7 when
// the client of a graph comes back.
fn request(c: i64, id: i64) (r: i64) {
    let p: [u8] = http_path(c)
    let get: i64 = http_method_is(c, "GET")
    let post: i64 = http_method_is(c, "POST")
    let del: i64 = http_method_is(c, "DELETE")
    let what: i64 = 0       // 1 /v1, 2 /v1/programs, 3 .../ID, 4 .../ID/run,
                            // 5 /v1/runs, 6 /v1/runs/N, 7 .../ID/graph,
                            // 8 .../ID/part, 9 /v1/graphs/KEY,
                            // 10 .../ID/standby, 11 /v1/graphs/KEY/lines
    let e: i64 = 0
    mut r = 0
    if same(p, "/v1") == 1 { mut what = 1 }
    if same(p, "/v1/programs") == 1 { mut what = 2 }
    if same(p, "/v1/runs") == 1 { mut what = 5 }
    if p.len >= 77 {
        if same(p[..13], "/v1/programs/") == 1 && id_at(p, 13) == 1 {
            mut e = buf_copy(id, p.ptr + 13, 64)
            if p.len == 77 { mut what = 3 }
            if same(p[77..], "/run") == 1 { mut what = 4 }
            if same(p[77..], "/graph") == 1 { mut what = 7 }
            if same(p[77..], "/part") == 1 { mut what = 8 }
            if same(p[77..], "/standby") == 1 { mut what = 10 }
        }
    }
    if p.len > 11 {
        if same(p[..11], "/v1/graphs/") == 1 { mut what = 9 }
        if p.len == 49 && what == 9 {
            if same(p[43..], "/lines") == 1 { mut what = 11 }
        }
    }
    if p.len > 9 {
        if same(p[..9], "/v1/runs/") == 1 && number(p[9..]) > 0 { mut what = 6 }
    }
    if http_method_is(c, "OPTIONS") == 1 {
        // a page asks before it sends a request with a token
        mut e = http_respond(c, 204, 0, view([u8], "", 0), "Access-Control-Allow-Methods: GET, POST, DELETE, OPTIONS\r\nAccess-Control-Allow-Headers: Authorization, Content-Type\r\nAccess-Control-Allow-Private-Network: true\r\nAccess-Control-Max-Age: 86400\r\n")
    } else {
    if what == 11 && get == 1 {
        mut r = 7
    } else {
    if what == 9 && del == 1 && p.len == 43 {
        let g: i64 = graph_find(p)
        if g == 0 {
            mut e = refuse(c, 404, "no such graph: it has ended, or this daemon does not follow it")
        } else {
            mut e = run_stop(__mem_load(g), 1)
            let b = http_scratch(c)
            mut e = buf_clear(b)
            mut e = buf_str(b, "{\"stopped\":true}")
            mut e = answer(c, 200, b)
        }
    } else {
    if what == 9 || what == 11 {
        // the key in the address is enough
        let part: i64 = page_part(p)
        if part == 0 || get == 0 {
            mut e = refuse(c, 404, "no graph waits for a page with this key")
        } else {
        if part == 1 {
            mut e = refuse(c, 409, "a page has taken this part of the graph already, or this daemon only follows the graph")
        } else {
            if ws_asked(c) == 1 && p.len == 43 {
                mut r = 5
            } else {
                mut e = page_about(c, part)
            }
        }
        }
    } else {
    if allowed(c) == 0 {
        mut e = refuse(c, 401, "the request needs the header Authorization: Bearer TOKEN, with the token of this daemon")
    } else {
    if what == 0 {
        mut e = refuse(c, 404, "no such address")
    } else {
    if what == 1 && get == 1 {
        mut e = about(c)
    } else {
    if what == 2 && post == 1 {
        mut r = 1
    } else {
    if what == 3 && get + del == 1 {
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
    } else {
    if what == 4 && post == 1 {
        mut r = 2
    } else {
    if what == 7 && post == 1 {
        mut r = 3
    } else {
    if what == 8 && post == 1 {
        mut r = 4
    } else {
    if what == 10 && post == 1 {
        mut r = 6
    } else {
    if what == 5 && get == 1 {
        mut e = list_runs(c)
    } else {
    if what == 6 && del == 1 {
        let j: i64 = run_find(number(p[9..]))
        if j == 0 {
            mut e = refuse(c, 404, "no such run")
        } else {
            mut e = run_stop(j, 1)
            let b = http_scratch(c)
            mut e = buf_clear(b)
            mut e = buf_byte(b, '{')
            mut e = put_num(b, 1, "run", __mem_load(j))
            mut e = buf_byte(b, '}')
            mut e = answer(c, 200, b)
        }
    } else {
        mut e = refuse(c, 405, "this address does not take this method")
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
}

fn log_peer(peer: *Peer) (r: i64) {
    let t: i64 = __alloca(64)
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
    let at: i64 = 0 - 1
    let free: i64 = 0 - 1
    if net_ip_is4(&p.ip) == 0 {
        mut b = 0
    }
    while i < g_clients.len {
        if g_clients[i].n > 0 {
            if g_clients[i].ip.a == a && g_clients[i].ip.b == b {
                mut at = i
            }
        } else {
            if free < 0 {
                mut free = i
            }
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
fn last_words(c: i64, rl: *Link) (r: i64) {
    mut r = 0
    if __mem_load(c + 200) == 0 && http_broken(c) == 0 {
        mut r = proc_shutdown_send(http_fd(c))
        mut rl.due = __clock_ns() + 2000000000
        mut rl.reads = 1
        mut r = 1
    }
}

// A connection of the client p.
coro serve(c: i64, p: *Peer) (r: stream<i32>) {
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
                    mut e = client_count(p, 0 - 1)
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
                    mut e = __io_wait(fd, 4)
                }
                mut e = link_reads(__mem_load(c + 208), 1)
                mut e = __io_wait(fd, 1)
                mut e = conn_recv(c)
                mut k = link_reads(__mem_load(c + 208), 0)
                if e == 0 || e == 0 - 2 {
                    mut k = 0 - 1
                } else {
                    if e == 0 - 3 {
                        mut k = 0 - 413
                    } else {
                        if e > 0 && body == 1 {
                            // the body goes on
                            mut e = link_wait(rl, 1)
                        }
                        mut k = conn_ready(c, p.may)
                    }
                }
            }
        }
        mut e = link_wait(rl, 0)
        if k == 0 - 1 {
            mut go = 0
        } else {
            let todo: i64 = 0
            if p.may == 0 {
                mut e = http_last(c)
                mut e = refuse(c, 403, "this client address may not come in")
            } else {
                if early == 1 {
                    mut e = http_last(c)
                    mut e = refuse(c, 401, "the request needs the header Authorization: Bearer TOKEN, with the token of this daemon")
                } else {
                if k < 0 {
                    let why: string = http_reason(0 - k)
                    if k == 0 - 401 {
                        mut why = "this encrypted connection was made with another token"
                    }
                    mut e = http_last(c)
                    mut e = refuse(c, 0 - k, why)
                } else {
                    mut todo = request(c, id)
                    if __mem_load(c + 200) != 0 && (todo == 2 || todo == 3 || todo == 5 || todo == 7) {
                        // they look at the connection itself, not at what
                        // comes over it
                        mut todo = 0
                        mut e = refuse(c, 400, "an encrypted connection takes programs and parts of graphs only")
                    }
                }
                }
            }
            if todo == 1 {
                let t: i64 = load_start(c, id)
                if t != 0 {
                    let done: i64 = 0
                    while done == 0 {
                        mut e = __io_wait(__mem_load(t + 8), 1)
                        mut done = load_read(t)
                    }
                    mut e = load_end(c, t, id, p)
                }
            }
            if todo == 2 {
                let j: i64 = run_start(c, id)
                if j != 0 {
                    let streams: i64 = 3
                    let watched: i64 = 1
                    while conn_send(c) == 0 {
                        mut e = __io_wait(fd, 4)
                    }
                    while streams > 0 {
                        mut e = __chan_recv_b(__mem_load(j + 24))
                        if e == 1 {
                            mut streams = streams - 1
                        } else {
                            mut watched = 0
                        }
                    }
                    mut e = run_end(j, p)
                    while conn_send(c) == 0 {
                        mut e = __io_wait(fd, 4)
                    }
                    // this also ends the wait of watch
                    mut e = proc_shutdown(fd)
                    if watched == 1 {
                        mut e = __chan_recv_b(__mem_load(j + 24))
                    }
                    mut e = __release(__mem_load(j + 24), 144)
                    mut e = run_free(j)
                }
            }
            if todo == 3 {
                // a graph: first the program describes it
                let t: i64 = hub_ask(c, id)
                if t != 0 {
                    let done: i64 = 0
                    while done == 0 {
                        mut e = __io_wait(__mem_load(t + 8), 1)
                        mut done = load_read(t)
                    }
                    let g: i64 = hub_start(c, t, id)
                    if g != 0 {
                        if __mem_load(g + 320) == 1 {
                            // it may go on without this connection
                            mut g_from = 0
                            mut g_kept = g
                            mut todo = 7
                            mut g = 0
                        }
                    }
                    if g != 0 {
                        // the last line comes when nothing works for the
                        // graph but the writer to this client
                        while __mem_load(g + 72) < 2 || __mem_load(g + 24) > 1 {
                            mut e = __chan_recv_b(__mem_load(g + 248))
                        }
                        mut e = hub_last(g, p)
                        while __mem_load(g + 24) > 0 {
                            mut e = __chan_recv_b(__mem_load(g + 248))
                        }
                        mut e = proc_shutdown(fd)
                        while __mem_load(g + 264) == 1 {
                            mut e = __chan_recv_b(__mem_load(g + 248))
                        }
                        mut e = run_free(__mem_load(g))
                        mut e = hub_free(g)
                    }
                }
            }
            if todo == 7 {
                // the answer about a graph with a standby: all of it, or
                // what a client that comes back does not have
                let g: i64 = g_kept
                mut g_kept = 0
                if g == 0 {
                    mut g = client_request(c)
                }
                if g != 0 {
                    let a: i64 = client_new(g, c, g_from)
                    while __mem_load(a + 64) == 0 {
                        mut e = __chan_recv_b(__mem_load(a + 272))
                    }
                    while __mem_load(__mem_load(a + 40) + 40) < 3 {
                        mut e = __chan_recv_b(__mem_load(a + 272))
                    }
                    // this also ends the wait of client_watch
                    mut e = proc_shutdown(fd)
                    while __mem_load(a + 264) > 0 {
                        mut e = __chan_recv_b(__mem_load(a + 272))
                    }
                    mut e = client_free(a)
                }
            }
            if todo == 6 {
                // follow a graph of another daemon
                let f: i64 = stand_request(c, id)
                if f != 0 {
                    let l: i64 = __mem_load(c + 208)
                    let more: i64 = 1
                    mut e = http_next(c)
                    while more == 1 {
                        if buf_len(c + 8) > 0 {
                            mut more = stand_frames(f, c)
                        }
                        while conn_send(c) == 0 {
                            mut e = __io_wait(fd, 4)
                        }
                        if more == 1 && __mem_load(f + 72) == 0 {
                            mut e = link_reads(l, 1)
                            mut e = __io_wait(fd, 1)
                            mut e = conn_recv(c)
                            mut more = link_reads(l, 0)
                            mut more = 1
                            if e == 0 || e < 0 - 1 {
                                mut more = 0
                            }
                        } else {
                            mut more = 0
                        }
                    }
                    mut e = proc_shutdown(fd)
                    __mem_store(f + 16, 0)
                    if __mem_load(f) != 0 && __mem_load(f + 72) == 0 {
                        // the client may come now
                        let t = link_new(4, 0, __mem_load(f + 80))
                        let end: i64 = __clock_ns() + g_group_wait * 1000000000
                        while __mem_load(f + 72) == 0 && __clock_ns() < end {
                            mut e = __chan_recv_b(__mem_load(f + 80))
                        }
                        mut e = link_drop(t)
                    }
                    mut e = stand_end(f)
                }
            }
            if todo == 4 {
                // a part of a graph for another daemon
                let g: i64 = part_request(c, id)
                if g != 0 {
                    __mem_store(g + 264, 1)
                    mut e = http_next(c)
                    mut e = spawn(g_q, __coro_create(part_up, g))
                    while __mem_load(g + 72) < 2 || __mem_load(g + 24) > 1 {
                        mut e = __chan_recv_b(__mem_load(g + 248))
                    }
                    mut e = part_last(g, p)
                    mut e = writer_end(__mem_load(g + 144), 1)
                    while __mem_load(g + 24) > 0 {
                        mut e = __chan_recv_b(__mem_load(g + 248))
                    }
                    mut e = proc_shutdown(fd)
                    while __mem_load(g + 264) == 1 {
                        mut e = __chan_recv_b(__mem_load(g + 248))
                    }
                    mut e = run_free(__mem_load(g))
                    mut e = hub_free(g)
                }
            }
            if todo == 5 {
                // a page takes part in a graph
                let pg: i64 = page_join(c)
                let g: i64 = __mem_load(pg)
                let w: i64 = __mem_load(pg + 40)
                let more: i64 = 1
                while more == 1 {
                    mut more = page_take(c, pg)
                    if more == 1 {
                        mut e = link_reads(__mem_load(pg + 240), 1)
                        mut e = __io_wait(fd, 1)
                        mut e = conn_recv(c)
                        if e == 0 || e < 0 - 1 {
                            mut more = 0
                        }
                        if e > 0 {
                            mut e = link_heard(__mem_load(pg + 240))
                        }
                        mut e = link_reads(__mem_load(pg + 240), 0)
                        while hub_behind(g) == 1 {
                            mut e = __chan_recv_b(__mem_load(g + 608))
                        }
                        mut e = hub_next(g)
                    }
                }
                mut e = page_left(pg, g_page_said)
                mut e = link_drop(__mem_load(pg + 240))
                __mem_store(pg + 240, 0)
                while __mem_load(w + 40) < 3 {
                    mut e = __chan_recv_b(__mem_load(w + 72))
                }
                // the graph may go on without this connection
                __mem_store(w + 48, 0)
                mut e = part_end(g, pg)
            }
            while conn_send(c) == 0 {
                mut e = __io_wait(fd, 4)
            }
            if http_keep(c) == 0 || http_broken(c) == 1 {
                mut go = 0
            }
            mut e = http_next(c)
        }
    }
    if last_words(c, rl) == 1 {
        mut k = 1
        while k != 0 && k != 0 - 2 {
            mut e = __io_wait(fd, 1)
            mut e = buf_clear(c + 8)
            mut k = http_recv(c)
        }
    }
    mut e = link_drop(rl)
    mut e = conn_close(c)
    mut e = __release(id, 64)
    if p.counted == 1 {
        mut e = client_count(p, 0 - 1)
    }
    free(p)
    mut g_conns = g_conns - 1
    yield 0
}

// The connections that come to the listening socket sfd.
coro listen(sfd: i64) (r: stream<i32>) {
    let e: i64 = 0
    let fd: i64 = 0
    while 1 == 1 {
        mut e = __io_wait(sfd, 1)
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
    let port: i64 = 0 - 1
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
    } else {
        if colons == 1 {
            mut a = t[..last]
            mut port = number(t[last + 1..])
            if port < 1 || port > 65535 {
                mut r = 0
            }
        }
    }
    if g_hosts == 0 {
        mut g_hosts = __malloc(32 * 64)
    }
    if g_nhosts >= 64 {
        mut r = 0
    }
    if r == 1 {
        let h: i64 = g_hosts + g_nhosts * 32
        if net_ip_parse(a, h) < 0 {
            mut r = 0
        } else {
            __mem_store(h + 16, port)
            mut g_nhosts = g_nhosts + 1
        }
    }
}

// The options, two words each.
fn options(argc: i64, argv: i64) (r: i64) {
    let i: i64 = 1
    let e: i64 = 0
    mut r = 0
    while i < argc {
        let o: [u8] = cs(__mem_load(argv + i * 8))
        let v: i64 = 0
        let known: i64 = 0
        if i + 1 < argc {
            mut v = __mem_load(argv + i * 8 + 8)
        }
        if same(o, "--host") + same(o, "--port") + same(o, "--allow") + same(o, "--deny") + same(o, "--dir") + same(o, "--dfvm-as") + same(o, "--runs") + same(o, "--seconds") + same(o, "--silence") + same(o, "--wait") + same(o, "--record") + same(o, "--read") + same(o, "--connections") + same(o, "--per-address") == 0 {
            mut e = say("usage: dfvmd [--host ADDRESS]... [--port N] [--allow NETS] [--deny NETS]\n")
            mut e = say("             [--dir DIR] [--dfvm-as PATH] [--runs N] [--seconds N]\n")
            mut e = say("             [--silence N] [--wait N] [--record MIB] [--read N]\n")
            mut e = say("             [--connections N] [--per-address N]\n")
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
            mut e = say("              outside groups got, to start them again (256)\n")
            mut e = say("  --read      in how many seconds a request must come, and its body go on (10)\n")
            mut e = say("  --connections  how many connections may be open at once (128)\n")
            mut e = say("  --per-address  how many of them one address may have that have not shown\n")
            mut e = say("              the token, once half are taken (16)\n")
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
// arguments; 0 without HOME.
fn default_dir(argc: i64, argv: i64) (r: i64) {
    let p: i64 = argv + (argc + 1) * 8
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

// dfvm-as in the folder of this program.
fn default_as(argv: i64) (r: i64) {
    let me: [u8] = cs(__mem_load(argv))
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
        let fd: i64 = __os_open("/dev/urandom", 0)
        let raw: [u8] = make([u8], 32)
        if fd >= 0 {
            mut n = __os_read(fd, raw.ptr, 32)
            mut r = __os_close(fd)
        }
        if n != 32 {
            mut r = die("cannot read /dev/urandom", 0, 0)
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
        if at(t, n - 1) <= 32 {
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

fn say_url(h: i64) (r: i64) {
    let t: [u8] = make([u8], 64)
    let n: i64 = net_ip_text(h, t)
    mut r = say("http://")
    if net_ip_is4(h) == 0 {
        mut r = say("[")
    }
    mut r = __os_write(2, t.ptr, n)
    if net_ip_is4(h) == 0 {
        mut r = say("]")
    }
    mut r = say(":")
    mut r = say_num(__mem_load(h + 16))
}

fn main(argc: i32, argv: i64) (r: i64) {
    let i: i64 = 0
    mut r = options(argc, argv)
    if g_dir == 0 {
        mut g_dir = default_dir(argc, argv)
        if g_dir == 0 {
            mut r = die("there is no HOME; say --dir", 0, 0)
        }
    }
    if g_as == 0 {
        mut g_as = default_as(argv)
    }
    mut r = setup()
    if g_nhosts == 0 {
        mut r = host_add(cs("127.0.0.1"))
    }
    mut g_runs = __malloc(g_max_runs * 160)
    mut g_clients = make([Client], g_max_conns)
    while i < g_nhosts {
        let h: i64 = g_hosts + i * 32
        if __mem_load(h + 16) < 0 {
            __mem_store(h + 16, g_port)
        }
        let sfd: i64 = net_listen_at(h, __mem_load(h + 16), 128)
        if sfd < 0 {
            mut r = say("dfvmd: cannot listen on ")
            mut r = say_url(h)
            mut r = say("\n")
            __os_exit(1)
        }
        __mem_store(h + 24, sfd)
        mut i = i + 1
    }
    mut g_q = __sched_create()
    mut i = 0
    while i < g_nhosts {
        mut r = say("dfvmd: ")
        mut r = say_url(g_hosts + i * 32)
        mut r = say("/v1\n")
        mut r = spawn(g_q, __coro_create(listen, __mem_load(g_hosts + i * 32 + 24)))
        mut i = i + 1
    }
    mut r = say("dfvmd: the token is in ")
    mut r = say(g_dir)
    mut r = say("/token\n")
    __sched_run(g_q)
    mut r = 0
}
