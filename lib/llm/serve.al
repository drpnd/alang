// The LLM library (lib/llm): an HTTP server with OpenAI's chat
// completions.
//
// === Serving: an HTTP server with OpenAI's chat completions ===
//
// PROGRAM MODEL --serve [--host H]... [--port P] [--api-key KEY]
//             [--allow NETS]... [--deny NETS]... [--origin ORIGINS]...
//             [--model-name NAME] [--read S] [--max-pos P] [--reply N]
//             [--system T] [--graph-live=FD]
//
// serves the model over HTTP/1.1 with the API of OpenAI's chat
// completions, so that its clients and the tools built on them work:
//
//   POST /v1/chat/completions   messages in, the answer out: whole, or as
//                               server-sent events with "stream": true
//   GET  /v1/models             the model (and /v1/models/NAME)
//   GET  /health                {"status":"ok"}
//
// The server is a graph (srv_graph, SYNTAX.md "Graphs"), whose nodes run
// as coroutines on one thread (a backend may have threads of its own for
// the forward pass):
//
//   came = chan<*SrvPeer>(16)
//   jobs = chan<*SrvJob>(256)
//   srv_listen[nhosts](graph_copy()) |> came
//   came |> spawn srv_conn[conns] |> jobs
//   jobs |> srv_model
//   srv_clock(clock)
//
//   srv_listen    one for each listening socket: accepts connections, and
//                 yields a peer for each one
//   srv_conn      a new one for every connection (spawn): reads requests
//                 (lib/http.al), turns the messages into the tokens of the
//                 template (tpl_*), sends a job to the model and sends the
//                 answer as it grows, which the model tells it of on the
//                 job's own channel (news)
//   srv_model     runs one job after the other (be_forward): the prompt
//                 in blocks of up to g_bmax tokens (--batch), then one
//                 token at a time; it yields after every block and every
//                 token, so that the connections are served in between
//   srv_clock     every second: shuts the connections whose client is
//                 late
//
// The coroutines wait with __io_wait for their sockets and with
// __chan_recv_b for the model; the scheduler polls the sockets when no
// coroutine can run (see "Waiting for descriptors" in SYNTAX.md).
// tools/graphview draws the graph, and with --graph-live=FD the program
// says what it does while it serves (the live view).
//
// The cache of keys and values keeps the tokens of the last job: a job
// that starts with the same tokens (the next message of a conversation)
// runs only the rest of its prompt.  The usage of an answer counts those
// tokens as cached_tokens.
//
// Sampling: temperature, top_p and top_k (an extension), with the
// defaults of generation_config.json next to the model (else 1.0, 0.95
// and 64).  temperature 0 is the greedy choice, the tokens of --chat.  At
// most 1024 candidates are kept (top_k 0 means 1024).  seed makes an
// answer repeatable.  stop: up to 4 strings; text that may be the start
// of one is held back until it is clear.
//
// Where it listens: every --host (each may be a list separated by
// commas): an IPv4 or IPv6 address, with a port of its own when one is
// written after it ("127.0.0.1:8081", "[::1]:8081"), else --port (8080).
// "0.0.0.0" is every IPv4 address of the machine and "::" every IPv6
// one (an IPv6 socket takes no IPv4 connections; give both for both).
// Without --host: 127.0.0.1.
//
// Who may come in: --allow and --deny take networks ("10.0.0.0/8",
// "fd00::/8", "192.0.2.7", "::1", "all"), separated by commas, and keep
// the order of the command line.  The first rule whose network holds the
// client's address decides; an address that no rule holds is allowed
// when there is no --allow, and denied when there is one.  So "--allow
// 10.0.0.0/8" lets in only 10.x.x.x, and "--deny 192.0.2.0/24" keeps out
// only those.  A client that is denied gets 403 for every request, and
// the connection is closed.  Each request is logged with the client's
// address.
//
// Which pages may use it: a page in a browser sends the header Origin
// (its scheme, host and port), other clients do not.  --origin takes the
// origins that may ("http://localhost:3000", "https://app.example.org"),
// separated by commas, or "*" for any.  A request with another Origin
// gets 403 before its body is read, also the question of a browser
// before a request (OPTIONS), and an answer to an origin that may tells
// the browser so (Access-Control-Allow-Origin).  Without --origin no page
// may, so that a page that the browser of this machine opens cannot use
// the model; clients that send no Origin (OpenAI's libraries, curl) are
// not concerned.
//
// The body of a request is read only when the client may come in, its
// origin may (--origin) and, with --api-key, the head has the key: else
// the answer (403, 401) comes at once, and the connection ends.  A request must come within --read
// seconds (60) of when the server waits for it, also on a connection that
// stays open, and its body without a pause that long; an answer that the
// client does not take for that long ends its connection, too.
//
// Not supported, a 400 error: n other than 1, logprobs, tools and
// functions, response_format other than text, messages with images or
// audio, the tool role.  frequency_penalty and presence_penalty are read
// and have no effect.

import "lib/http.al"
import "lib/json.al"
import "lib/proc.al"

struct SrvHost {
    ip: NetIp,
    port: i64,                 // -1 for --port
    sock: i64
}

// A connection, and its client.
struct SrvPeer {
    ip: NetIp,
    allowed: i64,              // 0 when the access list keeps it out
    slot: i64,                 // its place in g_srv_slots
    c: *Http                   // the connection
}

// A connection that the clock looks after (srv_clock): when it waits for
// its client past due, its socket is shut down.
struct SrvSlot {
    used: i64,                 // 1 while a connection has it
    fd: i64,                   // its socket
    due: i64                   // when (__clock_ns), 0: it does not wait now
}

let g_srv_on: i64 = 0          // 1 with --serve
let g_srv_name: string = 0        // the model's id in the API
let g_srv_key: i64 = 0         // the API key, 0: none
let g_srv_hosts: [SrvHost]     // where to listen, g_srv_nhosts of them
let g_srv_nhosts: i64 = 0
let g_srv_port: i64 = 8080
let g_srv_acl: *NetAcl = 0     // --allow and --deny (net_acl_*)
let g_srv_system: i64 = 0      // --system: when a request has no system message
let g_srv_reply: i64 = 2048    // max_tokens when a request gives none
let g_srv_temp: i64 = 1000000  // the defaults, times 10^6
let g_srv_top_p: i64 = 950000
let g_srv_top_k: i64 = 64
let g_srv_waiting: i64 = 0     // jobs queued and not started
let g_srv_max_wait: i64 = 32
let g_srv_conns: i64 = 0
let g_srv_max_conns: i64 = 512
let g_srv_slots: [SrvSlot]     // g_srv_max_conns places
let g_srv_read: i64 = 60       // --read: seconds a client may take
let g_srv_origins: [string]    // --origin: the origins of pages that may
let g_srv_norigins: i64 = 0    // come, g_srv_norigins of them (64 places)
let g_srv_any_origin: i64 = 0  // 1 with --origin "*"
let g_srv_created: i64 = 0
let g_srv_seq: i64 = 0
let g_srv_rng: i64 = 0
let g_srv_cache: [i64]         // the tokens in the cache, g_pos of them
let g_srv_hid: [i64]           // the candidates of sampling
let g_srv_hv: [f32]
let g_srv_hp: [f64]

// === Options ===

// The byte at i of s, or -1 outside of s, so that a test of a byte needs
// no test of i beside it.
fn srv_at(s: [u8], i: i64) (r: i64) {
    mut r = 0 - 1
    if i >= 0 && i < s.len {
        mut r = s[i]
    }
}

// The program's name, ": " and the texts a, b, c and d (0: none) on the
// standard error, then the end of the program.
fn srv_fail(a: string, b: string, c: string, d: string) (r: i64) {
    mut r = put_str(2, be_name())
    mut r = put_str(2, ": ")
    mut r = put_str(2, a)
    if b != 0 {
        mut r = put_str(2, b)
    }
    if c != 0 {
        mut r = put_str(2, c)
    }
    if d != 0 {
        mut r = put_str(2, d)
    }
    mut r = put_char(2, 10)
    __os_exit(1)
}

// A port in the text s: 1 to 65535, or -1.
fn srv_port_num(s: [u8]) (r: i64) {
    let i: i64 = 0
    mut r = 0
    if s.len == 0 || s.len > 5 {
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
    if r < 1 || r > 65535 {
        mut r = 0 - 1
    }
}

// One address of --host: "127.0.0.1", "::1", "127.0.0.1:8081",
// "[::1]", "[::1]:8081".  1 when it is one (it is added), else 0.
fn srv_host_add(t: [u8]) (r: i64) {
    let a: [u8] = t
    let port: i64 = 0 - 1
    let colons: i64 = 0
    let last: i64 = 0 - 1
    let i: i64 = 0
    mut r = 1
    while i < t.len {
        if t[i] == ':' {
            mut colons = colons + 1
            mut last = i
        }
        mut i = i + 1
    }
    if srv_at(t, 0) == '[' {
        // [IPv6], and :port after it
        let e: i64 = 1
        while e < t.len && srv_at(t, e) != ']' {
            mut e = e + 1
        }
        if e >= t.len {
            mut r = 0
        } else {
            mut a = t[1..e]
            if e + 1 < t.len {
                if t[e + 1] != ':' {
                    mut r = 0
                } else {
                    mut port = srv_port_num(t[e + 2..])
                    if port < 0 {
                        mut r = 0
                    }
                }
            }
        }
    } else {
        if colons == 1 {
            // IPv4:port
            mut a = t[..last]
            mut port = srv_port_num(t[last + 1..])
            if port < 0 {
                mut r = 0
            }
        }
    }
    if g_srv_hosts.len == 0 {
        mut g_srv_hosts = make([SrvHost], 64)
    }
    if g_srv_nhosts >= 64 {
        mut r = 0
    }
    if r == 1 {
        let h = &g_srv_hosts[g_srv_nhosts]
        if net_ip_parse(a, &h.ip) < 0 {
            mut r = 0
        } else {
            mut h.port = port
            mut g_srv_nhosts = g_srv_nhosts + 1
        }
    }
}

// One option of --serve: 0 when a is none, else how many arguments it
// takes (1 alone, 2 with the value v).
fn srv_option(a: i64, v: i64) (r: i64) {
    mut r = 0
    if arg_is(a, "--serve") == 1 {
        mut g_srv_on = 1
        mut r = 1
    }
    // the live view of the graph of the server (tools/graphview)
    if graph_starts(a, "--graph-live=") == 1 {
        mut r = graph_live_to(a + 13)
        mut r = 1
    }
    if arg_is(a, "--host") + arg_is(a, "--port") + arg_is(a, "--api-key") + arg_is(a, "--model-name") + arg_is(a, "--allow") + arg_is(a, "--deny") + arg_is(a, "--read") + arg_is(a, "--origin") > 0 {
        mut r = 2
        if v == 0 {
            mut r = srv_fail(a, ": needs a value", 0, 0)
        }
    }
    if arg_is(a, "--host") == 1 {
        // a list: one address after the other
        let t: [u8] = cs(v)
        let s: i64 = 0
        let i: i64 = 0
        while i <= t.len {
            let c: i64 = srv_at(t, i)
            if c == ',' || c < 0 {
                if srv_host_add(t[s..i]) == 0 {
                    mut r = srv_fail("--host: not an IP address (and a port): ", v, "\n  write 127.0.0.1, ::1, 0.0.0.0, ::, 127.0.0.1:8081 or [::1]:8081", 0)
                }
                mut s = i + 1
            }
            mut i = i + 1
        }
        mut r = 2
    }
    if arg_is(a, "--port") == 1 {
        mut g_srv_port = srv_port_num(cs(v))
        if g_srv_port < 0 {
            mut r = srv_fail("--port: not a port (1 to 65535): ", v, 0, 0)
        }
        mut r = 2
    }
    if arg_is(a, "--api-key") == 1 {
        mut g_srv_key = v
    }
    if arg_is(a, "--origin") == 1 {
        // a list: one origin after the other
        let t: [u8] = cs(v)
        let s: i64 = 0
        let i: i64 = 0
        while i <= t.len {
            let c: i64 = srv_at(t, i)
            if c == ',' || c < 0 {
                if srv_origin_add(t[s..i]) == 0 {
                    mut r = srv_fail("--origin: not an origin: ", v, "\n  write http://localhost:3000, https://app.example.org (scheme, host and port, no path) or *", 0)
                }
                mut s = i + 1
            }
            mut i = i + 1
        }
        mut r = 2
    }
    if arg_is(a, "--read") == 1 {
        mut g_srv_read = srv_port_num(cs(v))
        if g_srv_read < 1 || g_srv_read > 3600 {
            mut r = srv_fail("--read: not a number of seconds from 1 to 3600: ", v, 0, 0)
        }
        mut r = 2
    }
    if arg_is(a, "--model-name") == 1 {
        mut g_srv_name = v
    }
    if arg_is(a, "--allow") + arg_is(a, "--deny") > 0 {
        if g_srv_acl == 0 {
            mut g_srv_acl = net_acl_new()
        }
        if net_acl_add(g_srv_acl, arg_is(a, "--allow"), cs(v)) < 1 {
            mut r = srv_fail(a, ": not a network: ", v, "\n  write addresses (10.1.2.3, ::1), networks (10.0.0.0/8, fd00::/8) or all, separated by commas")
        }
        mut r = 2
    }
}

// One origin of --origin: "*", or http:// or https:// with a host and
// perhaps a port, no path ("http://localhost:3000").  1 when it is one
// (it is added), else 0.
fn srv_origin_add(t: [u8]) (r: i64) {
    let i: i64 = 0
    let from: i64 = 0
    mut r = 0
    if t.len == 1 && t[0] == '*' {
        mut g_srv_any_origin = 1
        mut r = 1
    } else {
        if t.len > 7 && http_same(t.ptr, 7, "http://") == 1 {
            mut from = 7
        }
        if t.len > 8 && http_same(t.ptr, 8, "https://") == 1 {
            mut from = 8
        }
        if from > 0 {
            mut r = 1
            mut i = from
            while i < t.len {
                let c: i64 = t[i]
                if c <= ' ' || c >= 127 || c == '/' || c == '?' || c == '#' || c == '@' || c == ',' {
                    mut r = 0
                }
                mut i = i + 1
            }
        }
        if g_srv_origins.len == 0 {
            mut g_srv_origins = make([string], 64)
        }
        if g_srv_norigins >= 64 {
            mut r = 0
        }
        if r == 1 {
            // a string of its own (t lies in an argument)
            let o: i64 = __malloc(t.len + 1)
            let k: i64 = 0
            while k < t.len {
                __byte_store(o, k, t[k])
                mut k = k + 1
            }
            mut g_srv_origins[g_srv_norigins] = o
            mut g_srv_norigins = g_srv_norigins + 1
        }
    }
}

// 1 when the request of c may come from where it comes: it has no header
// Origin (it is not from a page), or that is one of --origin, or --origin
// is "*".  It also says what the answer tells the browser (http_cors):
// any origin with "*", the origin of the request when it may, else
// nothing.
fn srv_origin_ok(c: *Http) (r: i64) {
    let v: i64 = http_header(c, "origin")
    let n: i64 = g_http_vlen
    let i: i64 = 0
    mut r = http_cors(c, 1)
    mut r = 1
    if g_srv_any_origin == 1 {
        mut r = http_cors(c, 0)
        mut r = 1
    } else {
        if v >= 0 {
            mut r = 0
            while i < g_srv_norigins {
                if http_same(c.got.ptr + v, n, g_srv_origins[i]) == 1 {
                    mut r = 1
                }
                mut i = i + 1
            }
            if r == 1 {
                mut r = http_cors(c, 2)
                mut r = 1
            }
        }
    }
}

// The model's name from its path: "google/gemma-4-E4B-it" for a file in
// the cache of Hugging Face (.../models--google--gemma-4-E4B-it/...),
// else the name of the file's folder, else "model".
fn srv_default_name(model: i64) (r: string) {
    let m: [u8] = cs(model)
    let b = make(Buf)
    let ok: i64 = buf_init(b, 256)
    let k: i64 = find_text(m, 0, "models--")
    mut r = "model"
    if k >= 0 {
        let i: i64 = k + 8
        while i < m.len && srv_at(m, i) != '/' {
            if m[i] == '-' && srv_at(m, i + 1) == '-' {
                mut ok = buf_byte(b, '/')
                mut i = i + 2
            } else {
                mut ok = buf_byte(b, m[i])
                mut i = i + 1
            }
        }
    } else {
        // the folder of the file
        let e: i64 = m.len
        while e > 0 && srv_at(m, e - 1) != '/' {
            mut e = e - 1
        }
        if e > 1 {
            let s: i64 = e - 1
            while s > 0 && srv_at(m, s - 1) != '/' {
                mut s = s - 1
            }
            mut ok = buf_add(b, m[s..e - 1])
        }
    }
    if buf_len(b) > 0 {
        mut ok = buf_byte(b, 0)
        mut r = buf_ptr(b)
    }
}

// The defaults of sampling from generation_config.json in the folder of
// the model, when there is one.
fn srv_read_config(model: i64) (r: i64) {
    let m: [u8] = cs(model)
    let e: i64 = m.len
    while e > 0 && srv_at(m, e - 1) != '/' {
        mut e = e - 1
    }
    let path: [u8] = make([u8], e + 32)
    mut r = mem_copy(path, m[..e])
    mut r = mem_copy(path[e..], view([u8], "generation_config.json", 23))
    let fd: i64 = __os_open(st_file(i64(path.ptr)), 0)
    if fd >= 0 {
        let size: i64 = __os_seek(fd, 0, 2)
        if size > 0 && size < 1048576 {
            let s: [u8] = view([u8], __os_map_file(fd, size), size)
            let tape: [i64] = make([i64], json_tape_words(size))
            if json_parse(s, tape) > 0 {
                let v: i64 = json_member(s, tape, 0, "temperature")
                if json_kind(tape, v) == 4 {
                    mut g_srv_temp = __f2i(json_f64(s, tape, v) * 1000000.0 + 0.5)
                }
                mut v = json_member(s, tape, 0, "top_p")
                if json_kind(tape, v) == 4 {
                    mut g_srv_top_p = __f2i(json_f64(s, tape, v) * 1000000.0 + 0.5)
                }
                mut v = json_member(s, tape, 0, "top_k")
                if json_kind(tape, v) == 4 {
                    mut g_srv_top_k = json_int(s, tape, v)
                }
                mut v = json_member(s, tape, 0, "do_sample")
                if json_bool(tape, v) == 0 {
                    mut g_srv_temp = 0
                }
            }
        }
        mut r = __os_close(fd)
    }
    mut r = 0
}

// === Jobs ===
//
// A job is what a connection asks of the model.

struct SrvJob {
    refs: i64,          // the connection and the model; the last one frees it
    state: i64,         // 0 waiting, 1 running, 2 finished
    gone: i64,          // 1 when the connection is gone
    news: chan<i64>,    // of one value: the model sends 1 when there is news
    prompt: [i64],      // its tokens (memory of their own)
    max_tokens: i64,
    temp: i64,          // temperature and top_p, times 10^6
    top_p: i64,
    top_k: i64,
    rng: i64,           // the state of the random numbers
    stops: [[u8]],      // the stop strings, at most four
    stop_mem: [u8],     // the memory they and the slice lie in
    text: Buf,          // the text of the answer so far
    safe: i64,          // how much of it may go out (no start of a stop
                        // string at its end)
    tokens: i64,        // the tokens of the answer
    cached: i64,        // the tokens of the prompt found in the cache
    why: i64,           // why it ended: 1 stop, 2 length
    stream: i64,        // 1 for a stream
    usage: i64,         // 1 to send the usage at its end
    queued: i64,        // when it was queued, when the prompt was read and
    started: i64,       // when it ended (clock_ns)
    ended: i64,
    id: i64,            // the number in its id
    created: i64        // when it was made (seconds since 1970)
}

fn srv_job_new() (r: *SrvJob) {
    let j = make(SrvJob)
    if j != 0 {
        mut j.refs = 2
        mut j.news = __chan_create(1)
        buf_init(&j.text, 4096)
        mut r = j
    }
}

// Give the job back when the other side is done with it too.
fn srv_job_release(j: *SrvJob) (r: i64) {
    if __atomic_add(&j.refs, 0 - 1) == 1 {
        if j.prompt.len > 0 {
            __release(j.prompt.ptr, j.prompt.len * 8)
        }
        if j.stop_mem.len > 0 {
            __release(j.stop_mem.ptr, j.stop_mem.len)
        }
        buf_free(&j.text)
        __chan_free(i64(j.news))
        free(j)
    }
    mut r = 0
}

// === Sampling ===

// The next random number (xorshift64*): 64 bits.
fn srv_rand(j: *SrvJob) (r: i64) {
    let x: i64 = j.rng
    mut x = x ^ ((x >> 12) & 4503599627370495)
    mut x = x ^ (x << 25)
    mut x = x ^ ((x >> 27) & 137438953471)
    mut j.rng = x
    mut r = x * 2685821657736338717
}

// A random float in [0, 1).
fn srv_rand01(j: *SrvJob) (r: f64) {
    let k: i64 = (srv_rand(j) >> 11) & 9007199254740991
    let f: f64 = k
    mut r = f / 9007199254740992.0
}

// Push logit v of token id into the heap of the n smallest-first
// candidates (at most cap): the new count.
fn srv_heap_put(n: i64, cap: i64, id: i64, v: f64) (r: i64) {
    let i: i64 = n
    mut r = n
    if n < cap {
        // sift up
        let go: i64 = 1
        while go == 1 && i > 0 {
            let p: i64 = (i - 1) / 2
            if g_srv_hv[p] > v {
                mut g_srv_hv[i] = g_srv_hv[p]
                mut g_srv_hid[i] = g_srv_hid[p]
                mut i = p
            } else {
                mut go = 0
            }
        }
        mut g_srv_hv[i] = v
        mut g_srv_hid[i] = id
        mut r = n + 1
    } else {
        if v > g_srv_hv[0] {
            // the smallest goes: sift the new one down from the top
            mut i = 0
            let go: i64 = 1
            while go == 1 {
                let c: i64 = i * 2 + 1
                if c >= n {
                    mut go = 0
                } else {
                    if c + 1 < n && g_srv_hv[c + 1] < g_srv_hv[c] {
                        mut c = c + 1
                    }
                    if g_srv_hv[c] < v {
                        mut g_srv_hv[i] = g_srv_hv[c]
                        mut g_srv_hid[i] = g_srv_hid[c]
                        mut i = c
                    } else {
                        mut go = 0
                    }
                }
            }
            mut g_srv_hv[i] = v
            mut g_srv_hid[i] = id
        }
    }
}

// The next token of the job j from the logits of the last pass:
// temperature, then the top_k largest, then the smallest set of them
// whose probability reaches top_p.  Greedy (g_next) for temperature 0.
fn srv_sample(j: *SrvJob) (r: i64) {
    let tm: i64 = j.temp
    let k: i64 = j.top_k
    mut r = g_next
    if tm > 0 && k != 1 {
        if g_srv_hid.len == 0 {
            // one more than the most candidates: a look at the second
            // child of the last one stays inside
            mut g_srv_hid = make([i64], 1026)
            mut g_srv_hv = make([f32], 1026)
            mut g_srv_hp = make([f64], 1026)
        }
        if k <= 0 || k > 1024 {
            mut k = 1024
        }
        if k > g_vocab {
            mut k = g_vocab
        }
        let lg: [f32] = tv(g_logits, 0, g_vocab, g_vocab)
        let n: i64 = 0
        let id: i64 = 0
        for x in lg {
            if n < k {
                mut n = srv_heap_put(n, k, id, x)
            } else {
                if x > g_srv_hv[0] {
                    mut n = srv_heap_put(n, k, id, x)
                }
            }
            mut id = id + 1
        }
        // largest first: take the smallest off the heap n times
        let m: i64 = n
        while m > 0 {
            let v: f64 = g_srv_hv[0]
            let vid: i64 = g_srv_hid[0]
            let lv: f64 = g_srv_hv[m - 1]
            let lid: i64 = g_srv_hid[m - 1]
            mut m = m - 1
            // the last one goes to the top and sinks
            let i: i64 = 0
            let go: i64 = 1
            while go == 1 {
                let c: i64 = i * 2 + 1
                if c >= m {
                    mut go = 0
                } else {
                    if c + 1 < m && g_srv_hv[c + 1] < g_srv_hv[c] {
                        mut c = c + 1
                    }
                    if g_srv_hv[c] < lv {
                        mut g_srv_hv[i] = g_srv_hv[c]
                        mut g_srv_hid[i] = g_srv_hid[c]
                        mut i = c
                    } else {
                        mut go = 0
                    }
                }
            }
            if m > 0 {
                mut g_srv_hv[i] = lv
                mut g_srv_hid[i] = lid
            }
            // the place m is free now: the taken one lies there
            mut g_srv_hv[m] = v
            mut g_srv_hid[m] = vid
        }
        // g_srv_hv[0 .. n] is largest first now
        let t: f64 = tm
        mut t = t / 1000000.0
        let top: f64 = g_srv_hv[0]
        let sum: f64 = 0.0
        let i: i64 = 0
        while i < n {
            let lv: f64 = g_srv_hv[i]
            let p: f64 = exp64((lv - top) / t)
            mut g_srv_hp[i] = p
            mut sum = sum + p
            mut i = i + 1
        }
        let tp: f64 = j.top_p
        mut tp = tp / 1000000.0
        let keep: i64 = n
        let acc: f64 = 0.0
        mut i = 0
        while i < n {
            mut acc = acc + g_srv_hp[i]
            if acc >= tp * sum && keep == n {
                mut keep = i + 1
            }
            mut i = i + 1
        }
        let ksum: f64 = 0.0
        mut i = 0
        while i < keep {
            mut ksum = ksum + g_srv_hp[i]
            mut i = i + 1
        }
        let u: f64 = srv_rand01(j) * ksum
        mut r = g_srv_hid[keep - 1]
        mut acc = 0.0
        mut i = 0
        while i < keep {
            mut acc = acc + g_srv_hp[i]
            if acc > u {
                mut r = g_srv_hid[i]
                mut i = keep
            }
            mut i = i + 1
        }
    }
}

// === The text of an answer ===

// The bytes of byte tokens that wait (see out_token): into the text.
fn srv_text_flush(j: *SrvJob) (r: i64) {
    mut r = 0
    if g_pend_n > 0 {
        if g_tk_kind == TK_BYTES {
            let n: i64 = pend_take(g_pend_out, 1)
            mut r = buf_add(&j.text, g_pend_out[..n])
        } else if utf8_ok(g_pend[..g_pend_n]) == 1 {
            mut r = buf_add(&j.text, g_pend[..g_pend_n])
        } else {
            let i: i64 = 0
            while i < g_pend_n {
                mut r = buf_str(&j.text, "\xef\xbf\xbd")
                mut i = i + 1
            }
        }
        mut g_pend_n = 0
    }
}

// The text of token id at the end of the answer (see out_token).
fn srv_text_token(j: *SrvJob, id: i64) (r: i64) {
    mut r = pend_room()
    if id >= 0 && id < g_tk_n {
        if g_tk_kind == TK_BYTES {
            let n: i64 = pend_token(id)
            if n > 0 {
                mut r = buf_add(&j.text, g_pend_out[..n])
            }
        } else if (g_tk_flags[id] & 2) != 0 {
            if g_pend_n == g_pend.len {
                mut r = srv_text_flush(j)
            }
            mut g_pend[g_pend_n] = g_tk_bval[id]
            mut g_pend_n = g_pend_n + 1
        } else {
            let k: i64 = tk_piece(id, g_piece)
            if k > 0 {
                mut r = srv_text_flush(j)
                mut r = buf_add(&j.text, g_piece[..k])
            }
        }
    }
}

// After text came at the end (the text was from bytes long): 1 when a
// stop string is in it now, and then the text ends before it.  Else
// how much of the text may go out is set: all but an end that is the
// start of a stop string.
fn srv_stop_check(j: *SrvJob, from: i64) (r: i64) {
    let t: [u8] = buf_view(&j.text)
    let hold: i64 = 0
    let cut: i64 = 0 - 1
    let k: i64 = 0
    mut r = 0
    while k < j.stops.len {
        let stop = j.stops[k]
        let sl = stop.len
        // a whole stop string that ends in the new text
        let i: i64 = from - sl + 1
        if i < 0 {
            mut i = 0
        }
        while i + sl <= t.len {
            let m: i64 = 1
            let q: i64 = 0
            while q < sl {
                if t[i + q] != stop[q] {
                    mut m = 0
                    mut q = sl
                }
                mut q = q + 1
            }
            if m == 1 && (cut < 0 || i < cut) {
                mut cut = i
            }
            mut i = i + 1
        }
        // the longest end of the text that starts the stop string
        let h: i64 = sl - 1
        if h > t.len {
            mut h = t.len
        }
        while h > hold {
            let m: i64 = 1
            let q: i64 = 0
            while q < h {
                if t[t.len - h + q] != stop[q] {
                    mut m = 0
                    mut q = h
                }
                mut q = q + 1
            }
            if m == 1 {
                mut hold = h
            }
            mut h = h - 1
        }
        mut k = k + 1
    }
    if cut >= 0 {
        mut r = buf_cut(&j.text, cut)
        mut j.safe = cut
        mut r = 1
    } else {
        mut j.safe = t.len - hold
    }
}

// === The model ===

// The tokens the cache and the prompt of j share from the start, at most
// all but the last of the prompt (a pass is needed for the logits).
fn srv_prefix(j: *SrvJob) (r: i64) {
    let p: [i64] = j.prompt
    let n: i64 = g_pos
    if n > p.len - 1 {
        mut n = p.len - 1
    }
    mut r = 0
    while r < n && g_srv_cache[r] == p[r] {
        mut r = r + 1
    }
}

// Tell the connection of j that there is news (a full channel already
// has news).
fn srv_notify(j: *SrvJob) (r: i64) {
    mut r = __chan_send(j.news, 1)
    mut r = 0
}

coro srv_model(jobs: chan<*SrvJob>) {
    let e: i64 = 0
    for j in jobs {
        mut g_srv_waiting = g_srv_waiting - 1
        mut j.state = 1
        let n: i64 = j.prompt.len
        let p: [i64] = j.prompt
        // the prompt: what the cache does not have yet, in blocks
        let i: i64 = srv_prefix(j)
        mut j.cached = i
        mut g_pos = i
        while i < n && j.gone == 0 {
            let m: i64 = n - i
            if m > g_bmax {
                mut m = g_bmax
            }
            mut g_next = be_forward(p[i..i + m], i, m - 1)
            let k: i64 = 0
            while k < m {
                mut g_srv_cache[i + k] = p[i + k]
                mut k = k + 1
            }
            mut g_pos = i + m
            mut i = i + m
            yield;
        }
        mut j.started = __clock_ns()
        // the answer, one token at a time
        let count: i64 = 0
        let go: i64 = 1
        mut g_pend_n = 0
        if j.gone != 0 {
            mut go = 0
        }
        while go == 1 {
            let tok: i64 = srv_sample(j)
            if tpl_stop(tok) == 1 {
                mut j.why = 1
                mut go = 0
            } else {
                if count >= j.max_tokens || g_pos + 2 >= g_max_pos {
                    mut j.why = 2
                    mut go = 0
                }
            }
            if go == 1 {
                let from: i64 = j.text.len
                mut e = srv_text_token(j, tok)
                mut count = count + 1
                mut j.tokens = count
                if srv_stop_check(j, from) == 1 {
                    mut j.why = 1
                    mut go = 0
                } else {
                    // every token written is also run, so the cache holds it
                    mut g_srv_cache[g_pos] = tok
                    mut e = step(tok)
                    mut e = srv_notify(j)
                    yield;
                    if j.gone != 0 {
                        mut go = 0
                    }
                }
            }
        }
        if j.why != 0 {
            // the bytes that wait, and a last look for stop strings
            let from: i64 = j.text.len
            mut e = srv_text_flush(j)
            if srv_stop_check(j, from) == 1 {
                mut j.why = 1
            }
            mut j.safe = j.text.len
        }
        mut j.ended = __clock_ns()
        mut j.state = 2
        mut e = srv_notify(j)
        mut e = srv_job_release(j)
    }
}

// === Requests ===

// An error of the API: {"error": {...}} with the status.
fn srv_error(c: *Http, status: i64, msg: string, kind: string, param: string, code: string) (r: i64) {
    let b = http_scratch(c)
    mut r = buf_clear(b)
    mut r = buf_str(b, "{\"error\":{\"message\":")
    mut r = json_put_cstr(b, msg)
    mut r = buf_str(b, ",\"type\":")
    mut r = json_put_cstr(b, kind)
    mut r = buf_str(b, ",\"param\":")
    if param == 0 {
        mut r = buf_str(b, "null")
    } else {
        mut r = json_put_cstr(b, param)
    }
    mut r = buf_str(b, ",\"code\":")
    if code == 0 {
        mut r = buf_str(b, "null")
    } else {
        mut r = json_put_cstr(b, code)
    }
    mut r = buf_str(b, "}}\n")
    mut r = http_respond(c, status, "application/json", buf_view(b), 0)
}

fn srv_bad(c: *Http, msg: string, param: string) (r: i64) {
    mut r = srv_error(c, 400, msg, "invalid_request_error", param, 0)
}

// The model as an object of the list of models.
fn srv_put_model(b: *Buf) (r: i64) {
    mut r = buf_str(b, "{\"id\":")
    mut r = json_put_cstr(b, g_srv_name)
    mut r = buf_str(b, ",\"object\":\"model\",\"created\":")
    mut r = buf_num(b, g_srv_created)
    mut r = buf_str(b, ",\"owned_by\":\"alang\"}")
}

// The start of every object of an answer: id, object, created, model.
fn srv_put_start(b: *Buf, j: *SrvJob, object: string) (r: i64) {
    mut r = buf_str(b, "{\"id\":\"chatcmpl-")
    mut r = buf_hex(b, j.id, 16)
    mut r = buf_str(b, "\",\"object\":\"")
    mut r = buf_str(b, object)
    mut r = buf_str(b, "\",\"created\":")
    mut r = buf_num(b, j.created)
    mut r = buf_str(b, ",\"model\":")
    mut r = json_put_cstr(b, g_srv_name)
    mut r = buf_str(b, ",\"system_fingerprint\":null")
}

fn srv_put_usage(b: *Buf, j: *SrvJob) (r: i64) {
    mut r = buf_str(b, "\"usage\":{\"prompt_tokens\":")
    mut r = buf_num(b, j.prompt.len)
    mut r = buf_str(b, ",\"completion_tokens\":")
    mut r = buf_num(b, j.tokens)
    mut r = buf_str(b, ",\"total_tokens\":")
    mut r = buf_num(b, j.prompt.len + j.tokens)
    mut r = buf_str(b, ",\"prompt_tokens_details\":{\"cached_tokens\":")
    mut r = buf_num(b, j.cached)
    mut r = buf_str(b, "}}")
}

fn srv_finish_name(j: *SrvJob) (r: string) {
    mut r = "stop"
    if j.why == 2 {
        mut r = "length"
    }
}

// One event of a stream into the scratch buffer of c, then as a chunk:
// a delta with the text t (role: with the role), or the end (finish 1).
fn srv_event(c: *Http, j: *SrvJob, t: [u8], role: i64, finish: i64) (r: i64) {
    let b = http_scratch(c)
    mut r = buf_clear(b)
    mut r = buf_str(b, "data: ")
    mut r = srv_put_start(b, j, "chat.completion.chunk")
    mut r = buf_str(b, ",\"choices\":[{\"index\":0,\"delta\":{")
    if role == 1 {
        mut r = buf_str(b, "\"role\":\"assistant\",\"content\":\"\"")
    }
    if t.len > 0 {
        mut r = buf_str(b, "\"content\":")
        mut r = json_put_str(b, t)
    }
    mut r = buf_str(b, "},\"logprobs\":null,\"finish_reason\":")
    if finish == 1 {
        mut r = buf_byte(b, '"')
        mut r = buf_str(b, srv_finish_name(j))
        mut r = buf_byte(b, '"')
    } else {
        mut r = buf_str(b, "null")
    }
    mut r = buf_str(b, "}]")
    if j.usage == 1 {
        mut r = buf_str(b, ",\"usage\":null")
    }
    mut r = buf_str(b, "}\n\n")
    mut r = http_chunk(c, buf_view(b))
}

// The last events of a stream: the usage (when asked for) and [DONE].
fn srv_event_end(c: *Http, j: *SrvJob) (r: i64) {
    let b = http_scratch(c)
    mut r = buf_clear(b)
    if j.usage == 1 {
        mut r = buf_str(b, "data: ")
        mut r = srv_put_start(b, j, "chat.completion.chunk")
        mut r = buf_str(b, ",\"choices\":[],")
        mut r = srv_put_usage(b, j)
        mut r = buf_str(b, "}\n\n")
    }
    mut r = buf_str(b, "data: [DONE]\n\n")
    mut r = http_chunk(c, buf_view(b))
    mut r = http_chunk_end(c)
}

// The whole answer of a job that is not a stream.
fn srv_answer(c: *Http, j: *SrvJob) (r: i64) {
    let b = http_scratch(c)
    mut r = buf_clear(b)
    mut r = srv_put_start(b, j, "chat.completion")
    mut r = buf_str(b, ",\"choices\":[{\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":")
    mut r = json_put_str(b, buf_view(&j.text))
    mut r = buf_str(b, ",\"refusal\":null},\"logprobs\":null,\"finish_reason\":\"")
    mut r = buf_str(b, srv_finish_name(j))
    mut r = buf_str(b, "\"}],")
    mut r = srv_put_usage(b, j)
    mut r = buf_str(b, "}\n")
    mut r = http_respond(c, 200, "application/json", buf_view(b), 0)
}

// "[serve] ADDRESS " at the start of a line of the log: the client's
// address (peer, as srv_listener writes it).
fn srv_log_peer(peer: *SrvPeer) (r: i64) {
    mut r = put_str(2, "[serve] ")
    let t = view([u8], __alloca(64), 64)
    mut r = __os_write(2, t.ptr, net_ip_text(&peer.ip, t))
    mut r = put_char(2, ' ')
}

// A line on the standard error for a finished job of the client at peer.
fn srv_log(j: *SrvJob, status: i64, peer: *SrvPeer) (r: i64) {
    mut r = srv_log_peer(peer)
    mut r = put_str(2, "chat ")
    mut r = put_num(2, status)
    mut r = put_str(2, ": ")
    mut r = put_num(2, j.prompt.len)
    mut r = put_str(2, " tokens in (")
    mut r = put_num(2, j.cached)
    mut r = put_str(2, " cached), ")
    mut r = put_num(2, j.tokens)
    mut r = put_str(2, " out")
    if j.ended > 0 {
        let wait: f64 = (j.started - j.queued) / 1000000.0
        let gen: f64 = (j.ended - j.started) / 1000000.0
        mut r = put_str(2, "; first token after ")
        mut r = put_fixed1(2, wait / 1000.0)
        mut r = put_str(2, " s")
        if j.tokens > 1 && gen > 0.0 {
            let cf: f64 = j.tokens - 1
            mut r = put_str(2, ", ")
            mut r = put_fixed1(2, cf * 1000.0 / gen)
            mut r = put_str(2, " tokens/s")
        }
    }
    if j.gone != 0 {
        mut r = put_str(2, " (the client went away)")
    }
    mut r = put_char(2, 10)
}

// The text of the content of a message (a string, or parts of type
// "text") decoded into the buffer b, trimmed as the chat template does;
// 1, or 0 when the content is something else (the error is sent).
fn srv_content(c: *Http, s: [u8], tape: [i64], v: i64, b: *Buf) (r: i64) {
    let kind: i64 = json_kind(tape, v)
    mut r = buf_clear(b)
    mut r = 1
    if kind == 5 {
        mut r = buf_room(b, json_str_max(tape, v))
        let k: i64 = json_str(s, tape, v, view([u8], buf_ptr(b), json_str_max(tape, v)))
        mut b.len = k
        mut r = 1
    } else {
        if kind == 6 {
            let i: i64 = 0
            let n: i64 = json_count(tape, v)
            while i < n && r == 1 {
                let part: i64 = json_item(tape, v, i)
                let ty: i64 = json_member(s, tape, part, "type")
                let tx: i64 = json_member(s, tape, part, "text")
                if json_str_is(s, tape, ty, "text") == 1 && json_kind(tape, tx) == 5 {
                    let len: i64 = buf_len(b)
                    mut r = buf_room(b, json_str_max(tape, tx))
                    let k: i64 = json_str(s, tape, tx, view([u8], buf_ptr(b) + len, json_str_max(tape, tx)))
                    mut b.len = len + k
                    mut r = 1
                } else {
                    mut r = srv_bad(c, "only parts of type text are supported", "messages")
                    mut r = 0
                }
                mut i = i + 1
            }
        } else {
            if kind != 1 {
                mut r = srv_bad(c, "the content of a message must be a string or an array of text parts", "messages")
                mut r = 0
            }
        }
    }
}

// A number member of the request within lo .. hi (times 10^6 for a
// float); the default dflt when it is missing or null; -1 after an error
// (sent).
fn srv_param(c: *Http, s: [u8], tape: [i64], name: string, scale: i64, lo: i64, hi: i64, dflt: i64) (r: i64) {
    let v: i64 = json_member(s, tape, 0, name)
    let kind: i64 = json_kind(tape, v)
    mut r = dflt
    if kind == 4 {
        if scale == 1 {
            mut r = json_int(s, tape, v)
        } else {
            mut r = __f2i(json_f64(s, tape, v) * 1000000.0 + 0.5)
        }
        if r < lo || r > hi {
            mut r = srv_bad(c, "a number is out of range", name)
            mut r = 0 - 1
        }
    } else {
        if kind != 0 && kind != 1 {
            mut r = srv_bad(c, "a number is expected", name)
            mut r = 0 - 1
        }
    }
}

// The request of c to the chat completions: a new job, queued for the
// model; or 0 when an error was sent.
fn srv_chat(c: *Http, jobs: chan<*SrvJob>) (r: *SrvJob) {
    let s: [u8] = http_body(c)
    let words: i64 = json_tape_words(s.len)
    let mem: i64 = __malloc(words * 8)
    let tape: [i64] = view([i64], mem, words)
    let text = make(Buf)
    let ok: i64 = buf_init(text, 4096)
    let j: *SrvJob = 0
    let n: i64 = 0 - 1
    mut r = 0
    if mem < 4096 || ok == 0 {
        // a body of 16 MiB needs a tape of 256 MiB
        mut tape = view([i64], 0, 0)
        mut ok = srv_error(c, 500, "out of memory", "server_error", 0, 0)
        mut ok = 0
    } else {
        mut n = json_parse(s, tape)
        if n < 0 || json_kind(tape, 0) != 7 {
            mut ok = srv_bad(c, "the body is not a JSON object", 0)
            mut ok = 0
        }
    }
    let msgs: i64 = 0 - 1
    if ok == 1 {
        mut msgs = json_member(s, tape, 0, "messages")
        if json_kind(tape, msgs) != 6 || json_count(tape, msgs) == 0 {
            mut ok = srv_bad(c, "messages must be a non-empty array", "messages")
            mut ok = 0
        }
    }
    let v: i64 = 0
    if ok == 1 {
        mut v = json_member(s, tape, 0, "n")
        if json_kind(tape, v) == 4 && json_int(s, tape, v) != 1 {
            mut ok = srv_bad(c, "only n = 1 is supported", "n")
            mut ok = 0
        }
    }
    if ok == 1 {
        mut v = json_member(s, tape, 0, "logprobs")
        if json_bool(tape, v) == 1 {
            mut ok = srv_bad(c, "logprobs are not supported", "logprobs")
            mut ok = 0
        }
    }
    if ok == 1 {
        mut v = json_member(s, tape, 0, "tools")
        if json_kind(tape, v) == 6 && json_count(tape, v) > 0 {
            mut ok = srv_bad(c, "tools are not supported", "tools")
            mut ok = 0
        }
        mut v = json_member(s, tape, 0, "functions")
        if json_kind(tape, v) == 6 && json_count(tape, v) > 0 {
            mut ok = srv_bad(c, "functions are not supported", "functions")
            mut ok = 0
        }
    }
    if ok == 1 {
        mut v = json_member(s, tape, 0, "response_format")
        if json_kind(tape, v) == 7 {
            if json_str_is(s, tape, json_member(s, tape, v, "type"), "text") == 0 {
                mut ok = srv_bad(c, "only the response_format text is supported", "response_format")
                mut ok = 0
            }
        }
    }
    if ok == 1 {
        mut j = srv_job_new()
        if j == 0 {
            mut ok = srv_error(c, 500, "out of memory", "server_error", 0, 0)
            mut ok = 0
        }
    }
    if ok == 1 {
        // the numbers
        // (each only while there was no error: one error is sent)
        let mt: i64 = srv_param(c, s, tape, "max_completion_tokens", 1, 1, 1000000000, 0 - 2)
        if mt == 0 - 2 {
            mut mt = srv_param(c, s, tape, "max_tokens", 1, 1, 1000000000, g_srv_reply)
        }
        mut j.max_tokens = mt
        let t: i64 = 0 - 1
        if mt >= 0 {
            mut t = srv_param(c, s, tape, "temperature", 0, 0, 2000000, g_srv_temp)
        }
        mut j.temp = t
        let tp: i64 = 0 - 1
        if t >= 0 {
            mut tp = srv_param(c, s, tape, "top_p", 0, 1, 1000000, g_srv_top_p)
        }
        mut j.top_p = tp
        let tk: i64 = 0 - 1
        if tp >= 0 {
            mut tk = srv_param(c, s, tape, "top_k", 1, 0, 1000000000, g_srv_top_k)
        }
        mut j.top_k = tk
        if tk < 0 {
            mut ok = 0
        }
        let seed: i64 = json_member(s, tape, 0, "seed")
        mut g_srv_seq = g_srv_seq + 1
        let x: i64 = (__clock_ns() ^ (g_srv_seq * 7046029254386353131)) * 2685821657736338717
        mut j.id = x & 9223372036854775807
        if json_kind(tape, seed) == 4 {
            mut x = json_int(s, tape, seed) * 7046029254386353131 + 1442695040888963407
        }
        if x == 0 {
            mut x = 1
        }
        mut j.rng = x
        mut j.created = net_time()
        // stream and its options
        mut v = json_member(s, tape, 0, "stream")
        if json_bool(tape, v) == 1 {
            mut j.stream = 1
            let so: i64 = json_member(s, tape, 0, "stream_options")
            if json_bool(tape, json_member(s, tape, so, "include_usage")) == 1 {
                mut j.usage = 1
            }
        }
    }
    if ok == 1 {
        // stop: a string or up to four
        mut v = json_member(s, tape, 0, "stop")
        let ns: i64 = 0
        let first: i64 = v
        if json_kind(tape, v) == 6 {
            mut ns = json_count(tape, v)
            mut first = v + 1
        } else {
            if json_kind(tape, v) == 5 {
                mut ns = 1
            }
        }
        if ns > 4 {
            mut ok = srv_bad(c, "stop takes at most 4 strings", "stop")
            mut ok = 0
        }
        if ok == 1 && ns > 0 {
            let size: i64 = 0
            let k: i64 = 0
            let e: i64 = first
            while k < ns {
                if json_kind(tape, e) != 5 {
                    mut ok = 0
                } else {
                    mut size = size + json_str_max(tape, e)
                }
                mut e = json_next(tape, e)
                mut k = k + 1
            }
            if ok == 0 {
                mut ok = srv_bad(c, "stop must be a string or an array of strings", "stop")
                mut ok = 0
            } else {
                // four slices, then the bytes of the strings
                mut j.stop_mem = make([u8], size + 4 * __size_of([u8]))
                mut j.stops = view([[u8]], j.stop_mem.ptr, 4)
                let at: i64 = 4 * __size_of([u8])
                let kept: i64 = 0
                mut k = 0
                mut e = first
                while k < ns {
                    let len: i64 = json_str(s, tape, e, j.stop_mem[at..at + json_str_max(tape, e)])
                    if len > 0 {
                        mut j.stops[kept] = j.stop_mem[at..at + len]
                        mut kept = kept + 1
                    }
                    mut at = at + len
                    mut e = json_next(tape, e)
                    mut k = k + 1
                }
                mut j.stops = j.stops[..kept]
            }
        }
    }
    if ok == 1 {
        // the messages into the tokens of the template: its start, a
        // turn for each, then the start of the answer
        let need: i64 = s.len * 3 + 256
        if g_srv_system != 0 {
            mut need = need + str_len(g_srv_system) * 3
        }
        if need > g_tt.len {
            mut g_tt = make([i64], need * 2)
        }
        mut g_tt_n = 0
        mut ok = tpl_begin()
        mut ok = 1
        let nm: i64 = json_count(tape, msgs)
        let has_system: i64 = 0
        let i: i64 = 0
        while i < nm {
            let role: i64 = json_member(s, tape, json_item(tape, msgs, i), "role")
            if json_str_is(s, tape, role, "system") == 1 || json_str_is(s, tape, role, "developer") == 1 {
                mut has_system = 1
            }
            mut i = i + 1
        }
        if has_system == 0 && g_srv_system != 0 {
            if str_len(g_srv_system) + 64 > g_seg.len {
                mut g_seg = make([u8], str_len(g_srv_system) * 2 + 64)
            }
            mut ok = tpl_turn("system", cs(g_srv_system))
            mut ok = 1
        }
        mut i = 0
        while i < nm && ok == 1 {
            let m: i64 = json_item(tape, msgs, i)
            let role: i64 = json_member(s, tape, m, "role")
            let name: string = 0
            if json_str_is(s, tape, role, "system") == 1 || json_str_is(s, tape, role, "developer") == 1 {
                mut name = "system"
            }
            if json_str_is(s, tape, role, "user") == 1 {
                mut name = "user"
            }
            if json_str_is(s, tape, role, "assistant") == 1 {
                mut name = "assistant"
            }
            if json_kind(tape, m) != 7 || name == 0 {
                mut ok = srv_bad(c, "a message must have the role system, developer, user or assistant", "messages")
                mut ok = 0
            } else {
                mut ok = srv_content(c, s, tape, json_member(s, tape, m, "content"), text)
                if ok == 1 {
                    let t: [u8] = trim(buf_view(text))
                    if t.len + 64 > g_seg.len {
                        mut g_seg = make([u8], t.len * 2 + 64)
                    }
                    mut ok = tpl_turn(name, t)
                    mut ok = 1
                }
            }
            mut i = i + 1
        }
        if ok == 1 {
            mut ok = tpl_reply()
            mut ok = 1
            if g_tt_n + 1 > g_max_pos {
                let b = http_scratch(c)
                mut ok = buf_clear(b)
                mut ok = buf_str(b, "This model's maximum context length is ")
                mut ok = buf_num(b, g_max_pos)
                mut ok = buf_str(b, " tokens. However, your messages resulted in ")
                mut ok = buf_num(b, g_tt_n)
                mut ok = buf_str(b, " tokens.")
                mut ok = buf_byte(b, 0)
                // the message is copied before the scratch buffer is used
                let bytes: i64 = buf_len(b)
                let msg: i64 = __malloc(bytes)
                mut ok = buf_copy(msg, buf_ptr(b), bytes)
                mut ok = srv_error(c, 400, msg, "invalid_request_error", "messages", "context_length_exceeded")
                mut ok = __release(msg, bytes)
                mut ok = 0
            }
        }
        if ok == 1 {
            mut j.prompt = make([i64], g_tt_n)
            for k in 0..g_tt_n { mut j.prompt[k] = g_tt[k] }
        }
    }
    if ok == 1 && g_srv_waiting >= g_srv_max_wait {
        mut ok = srv_error(c, 429, "too many requests wait for the model", "rate_limit_error", 0, 0)
        mut ok = 0
    }
    if ok == 1 {
        mut j.queued = __clock_ns()
        mut g_srv_waiting = g_srv_waiting + 1
        mut ok = __chan_send(jobs, j)
        mut r = j
    } else {
        if j != 0 {
            // no model has it: both references go
            mut ok = srv_job_release(j)
            mut ok = srv_job_release(j)
        }
    }
    if mem >= 4096 {
        mut ok = __release(mem, words * 8)
    }
    mut ok = buf_free(text)
    free(text)
}

// 1 when the path p is the zero-ended string w.
fn srv_path_is(p: [u8], w: string) (r: i64) {
    mut r = http_same(p.ptr, p.len, w)
}

// 1 when the last part of the path p, from k on, names the model: as it
// is, or with its "/" as %2F (as clients escape it).
fn srv_model_is(p: [u8], k: i64) (r: i64) {
    let n: i64 = p.len - k
    let out: [u8] = view([u8], __malloc(n + 8), n + 8)
    let m: i64 = http_unescape(p[k..], out)
    let w: [u8] = cs(g_srv_name)
    mut r = 0
    if m == w.len {
        mut r = 1
        let i: i64 = 0
        while i < m {
            if out[i] != w[i] {
                mut r = 0
            }
            mut i = i + 1
        }
    }
    let e: i64 = __release(out.ptr, n + 8)
}

// 1 when the n bytes at p are the key.  Every byte is compared, so the
// time it takes says nothing about the key (the compiler checks that: the
// key is secret).
fn srv_same_key(p: i64, key: string, n: i64) (r: i64) secret key {
    let diff: i64 = 0
    let i: i64 = 0
    mut r = 0
    while i < n {
        mut diff = diff | (__byte_load(p, i) ^ __byte_load(key, i))
        mut i = i + 1
    }
    // whether it was the key is the answer that the client gets
    if public(diff == 0) {
        mut r = 1
    }
}

// 1 when no API key is set, or it is the bearer token of the request.
fn srv_key_ok(c: *Http) (r: i64) {
    mut r = 1
    if g_srv_key != 0 {
        mut r = 0
        let v: i64 = http_header(c, "authorization")
        // how long the key is may be known
        let kl: i64 = str_len(public(g_srv_key))
        if v >= 0 && g_http_vlen == kl + 7 {
            let p: i64 = c.got.ptr + v
            if http_same(p, 7, "bearer ") == 1 {
                mut r = srv_same_key(p + 7, g_srv_key, kl)
            }
        }
    }
}

// 1 when the request may go on (srv_key_ok), else the error is sent.
fn srv_auth(c: *Http) (r: i64) {
    mut r = srv_key_ok(c)
    if r == 0 {
        let e: i64 = srv_error(c, 401, "Incorrect API key provided.", "invalid_request_error", 0, "invalid_api_key")
    }
}

// Answer the request of c, or start a job for it, which goes to jobs (the
// result; 0 when the response is ready to send).
fn srv_route(c: *Http, jobs: chan<*SrvJob>) (r: *SrvJob) {
    let p: [u8] = http_path(c)
    let get: i64 = http_method_is(c, "GET")
    let post: i64 = http_method_is(c, "POST")
    let e: i64 = 0
    mut r = 0
    if http_method_is(c, "OPTIONS") == 1 {
        mut e = http_respond(c, 204, 0, view([u8], "", 0), "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\nAccess-Control-Allow-Headers: Authorization, Content-Type\r\nAccess-Control-Max-Age: 86400\r\n")
    } else {
        if srv_path_is(p, "/health") == 1 {
            mut e = http_respond(c, 200, "application/json", view([u8], "{\"status\":\"ok\"}\n", 16), 0)
        } else {
            if srv_path_is(p, "/v1/chat/completions") == 1 {
                if post == 0 {
                    mut e = srv_error(c, 405, "use POST", "invalid_request_error", 0, 0)
                } else {
                    if srv_auth(c) == 1 {
                        mut r = srv_chat(c, jobs)
                    }
                }
            } else {
                let models: i64 = 0
                if srv_path_is(p, "/v1/models") == 1 {
                    mut models = 1
                }
                let one: i64 = 0
                if p.len > 11 && http_same(p.ptr, 11, "/v1/models/") == 1 {
                    mut one = 1
                }
                if models + one > 0 && get == 0 {
                    mut e = srv_error(c, 405, "use GET", "invalid_request_error", 0, 0)
                } else {
                    if models + one > 0 {
                        if srv_auth(c) == 1 {
                            let b = http_scratch(c)
                            mut e = buf_clear(b)
                            if models == 1 {
                                mut e = buf_str(b, "{\"object\":\"list\",\"data\":[")
                                mut e = srv_put_model(b)
                                mut e = buf_str(b, "]}\n")
                                mut e = http_respond(c, 200, "application/json", buf_view(b), 0)
                            } else {
                                if srv_model_is(p, 11) == 1 {
                                    mut e = srv_put_model(b)
                                    mut e = buf_byte(b, 10)
                                    mut e = http_respond(c, 200, "application/json", buf_view(b), 0)
                                } else {
                                    mut e = srv_error(c, 404, "The model does not exist.", "invalid_request_error", "model", "model_not_found")
                                }
                            }
                        }
                    } else {
                        mut e = srv_error(c, 404, "Not found.", "invalid_request_error", 0, 0)
                    }
                }
            }
        }
    }
}

// === Coroutines ===

// The connection of peer waits for its client: for --read seconds from
// now on (on 1), or not now (on 0).
fn srv_due(peer: *SrvPeer, on: i64) (r: i64) {
    let sl = &g_srv_slots[peer.slot]
    mut sl.due = 0
    if on == 1 {
        mut sl.due = __clock_ns() + g_srv_read * 1000000000
    }
    mut r = 0
}

// A connection, peer, which sends its jobs to the model through jobs.
coro srv_conn(jobs: chan<*SrvJob>, peer: *SrvPeer) {
    let c: *Http = peer.c
    let fd: i64 = http_fd(c)
    let go: i64 = 1
    let k: i64 = 0
    let e: i64 = 0
    let j: *SrvJob = 0
    let early: i64 = 0
    // the head of a request first: its body is read only when it may come
    mut e = http_hold(c)
    while go == 1 {
        // a request, within --read seconds; until its head is in, the
        // answers say nothing to pages (an error of its head)
        mut early = 0
        mut e = http_cors(c, 1 - g_srv_any_origin)
        mut e = srv_due(peer, 1)
        mut k = http_ready(c)
        while k == 0 || k == 2 {
            if k == 2 {
                if srv_origin_ok(c) == 0 {
                    // a page of an origin that may not: 403 at once
                    mut early = 2
                }
                if early == 0 && (peer.allowed == 0 || (http_body_len(c) > 0 && srv_key_ok(c) == 0)) {
                    // the answer comes at once, without the body
                    mut early = 1
                }
                if early == 0 {
                    mut e = http_go_on(c)
                    mut e = srv_due(peer, 1)
                    mut k = http_ready(c)
                } else {
                    mut k = 1
                }
            } else {
                while http_send(c) == 0 {
                    mut e = __io_wait(fd, 4)
                }
                mut e = __io_wait(fd, 1)
                mut e = http_recv(c)
                if e == 0 || e == 0 - 2 {
                    mut k = 0 - 1
                } else {
                    if e == 0 - 3 {
                        mut k = 0 - 413
                    } else {
                        if e > 0 && c.hold == 2 {
                            // the body goes on
                            mut e = srv_due(peer, 1)
                        }
                        mut k = http_ready(c)
                    }
                }
            }
        }
        mut e = srv_due(peer, 0)
        mut j = 0
        if k == 0 - 1 {
            mut go = 0
        } else {
            if peer.allowed == 0 {
                // a client that the access list keeps out: 403, then the
                // connection ends
                mut e = http_last(c)
                mut e = srv_error(c, 403, "Access denied for this client address.", "request_forbidden", 0, "access_denied")
                mut e = srv_log_peer(peer)
                mut e = put_str(2, "denied\n")
            } else {
                if early == 2 {
                    mut e = http_last(c)
                    mut e = srv_error(c, 403, "Requests from pages of this origin are not allowed (see --origin).", "request_forbidden", 0, "origin_not_allowed")
                    mut e = srv_log_peer(peer)
                    mut e = put_str(2, "origin not allowed\n")
                } else {
                if early == 1 {
                    mut e = http_last(c)
                    mut e = srv_auth(c)
                } else {
                    if k < 0 {
                        mut e = srv_error(c, 0 - k, http_reason(0 - k), "invalid_request_error", 0, 0)
                    } else {
                        mut j = srv_route(c, jobs)
                    }
                }
                }
            }
        }
        if j != 0 {
            // the answer, as the model writes it
            let sent: i64 = 0
            let strm: i64 = j.stream
            if strm == 1 {
                mut e = http_head(c, 200, "text/event-stream", 0 - 1, "Cache-Control: no-cache\r\n")
                mut e = srv_event(c, j, view([u8], "", 0), 1, 0)
            }
            while j.state != 2 && j.gone == 0 {
                if strm == 1 {
                    mut e = srv_due(peer, 1)
                    while http_send(c) == 0 {
                        mut e = __io_wait(fd, 4)
                    }
                    mut e = srv_due(peer, 0)
                    if http_broken(c) == 1 {
                        mut j.gone = 1
                    }
                }
                if j.gone == 0 {
                    mut e = __chan_recv_b(j.news)
                    if strm == 1 {
                        let safe: i64 = j.safe
                        if j.state == 2 {
                            mut safe = j.text.len
                        }
                        if safe > sent {
                            let txt: [u8] = buf_view(&j.text)
                            mut e = srv_event(c, j, txt[sent..safe], 0, 0)
                            mut sent = safe
                        }
                    } else {
                        if net_gone(fd) == 1 {
                            mut j.gone = 1
                        }
                    }
                }
            }
            if j.gone == 0 {
                if strm == 1 {
                    // what came after the last event, then the end
                    let txt: [u8] = buf_view(&j.text)
                    if txt.len > sent {
                        mut e = srv_event(c, j, txt[sent..], 0, 0)
                    }
                    mut e = srv_event(c, j, view([u8], "", 0), 0, 1)
                    mut e = srv_event_end(c, j)
                } else {
                    mut e = srv_answer(c, j)
                }
                mut e = srv_log(j, 200, peer)
            } else {
                mut e = srv_log(j, 499, peer)
                mut go = 0
            }
            mut e = srv_job_release(j)
        }
        if go == 1 {
            mut e = srv_due(peer, 1)
            while http_send(c) == 0 {
                mut e = __io_wait(fd, 4)
            }
            if http_keep(c) == 0 || http_broken(c) == 1 {
                mut go = 0
            }
            mut e = http_next(c)
        }
    }
    // the client may still be sending (a body that was not read): a
    // connection closed now could take the answer with it.  So sending
    // ends, and what comes is dropped, for two seconds at most.
    if http_broken(c) == 0 {
        mut e = proc_shutdown_send(fd)
        mut g_srv_slots[peer.slot].due = __clock_ns() + 2000000000
        mut k = 1
        while k != 0 && k != 0 - 2 {
            mut e = __io_wait(fd, 1)
            mut e = buf_clear(&c.got)
            mut k = http_recv(c)
        }
    }
    mut g_srv_slots[peer.slot] = SrvSlot { used: 0 }
    mut e = http_close(c)
    free(peer)
    mut g_srv_conns = g_srv_conns - 1
}

// The connections that come to the listening socket number i of
// g_srv_hosts: one peer for each.
coro srv_listen(i: i64) (r: stream<*SrvPeer>) {
    let sfd: i64 = g_srv_hosts[i].sock
    let e: i64 = 0
    let fd: i64 = 0
    let c: *Http = 0
    while 1 == 1 {
        mut e = __io_wait(sfd, 1)
        mut fd = net_accept(sfd)
        while fd >= 0 {
            mut c = 0
            let peer: *SrvPeer = 0
            if g_srv_conns < g_srv_max_conns {
                mut peer = make(SrvPeer)
                if net_peer(fd, &peer.ip) < 0 {
                    // gone already
                    free(peer)
                    mut peer = 0
                } else {
                    mut peer.allowed = 1
                    if g_srv_acl != 0 {
                        mut peer.allowed = net_acl_allows(g_srv_acl, &peer.ip)
                    }
                    // requests of up to 16 MiB
                    mut c = http_open(fd, 16777216)
                    if c == 0 {
                        free(peer)
                    }
                }
            }
            if c == 0 {
                mut e = net_close(fd)
            } else {
                // a place for the clock: there is one, as there are fewer
                // connections than places
                let k: i64 = 0
                while g_srv_slots[k].used == 1 {
                    mut k = k + 1
                }
                mut g_srv_slots[k] = SrvSlot { used: 1, fd: fd, due: 0 }
                mut peer.slot = k
                mut peer.c = c
                mut g_srv_conns = g_srv_conns + 1
                yield peer
            }
            mut fd = net_accept(sfd)
        }
    }
}

// Every second: a connection that waits for its client past its time is
// shut down, and its coroutine sees the end of the connection.  fd is the
// socket that srv_ticks writes into.
coro srv_clock(fd: i64) {
    let a: i64 = __malloc(4096)
    let e: i64 = 0
    while 1 == 1 {
        mut e = __io_wait(fd, 1)
        mut e = net_recv(fd, a, 4096)
        let now: i64 = __clock_ns()
        let i: i64 = 0
        while i < g_srv_slots.len {
            let sl = &g_srv_slots[i]
            if sl.used == 1 && sl.due != 0 && now > sl.due {
                mut sl.due = 0
                mut e = proc_shutdown(sl.fd)
            }
            mut i = i + 1
        }
    }
}

// The thread of the clock: 8 bytes into the socket fd every second.
fn srv_ticks(fd: i64) (r: i64) {
    let a: i64 = __alloca(16)
    let e: i64 = 0
    __mem_store(a, 0)
    while 1 == 1 {
        mut e = __poll(0, 0, 1000)
        mut e = __os_write(fd, a, 8)
    }
    mut r = 0
}

// "http://ADDRESS:PORT/v1" of the listening address h (g_srv_hosts),
// IPv6 addresses in brackets.
fn srv_put_url(h: *SrvHost) (r: i64) {
    let t: [u8] = make([u8], 64)
    let n: i64 = net_ip_text(&h.ip, t)
    mut r = put_str(2, "http://")
    if net_ip_is4(&h.ip) == 0 {
        mut r = put_char(2, '[')
    }
    mut r = __os_write(2, t.ptr, n)
    if net_ip_is4(&h.ip) == 0 {
        mut r = put_char(2, ']')
    }
    mut r = put_char(2, ':')
    mut r = put_num(2, h.port)
    mut r = put_str(2, "/v1")
}

// The server: nhosts listening sockets (g_srv_hosts), at most conns
// connections at once, the socket of the clock.  One thread runs it, as
// the coroutines share the globals of the server and of the model.
graph srv_graph(nhosts: i64, conns: i64, clock: i64) {
    let w: i64 = graph_threads(1)
    came = chan<*SrvPeer>(16)
    jobs = chan<*SrvJob>(256)
    srv_listen[nhosts](graph_copy()) |> came
    came |> spawn srv_conn[conns] |> jobs
    jobs |> srv_model
    srv_clock(clock)
}

// Serve until the program is stopped.
fn srv_serve(model: i64, reply_max: i64, system: i64) (r: i64) {
    mut g_srv_reply = reply_max
    mut g_srv_system = system
    if g_srv_name == 0 {
        mut g_srv_name = srv_default_name(model)
    }
    if g_srv_nhosts == 0 {
        mut r = srv_host_add(view([u8], "127.0.0.1", 9))
    }
    mut r = srv_read_config(model)
    mut g_tt = make([i64], 65536)
    mut g_seg = make([u8], 65536)
    mut g_piece = make([u8], 1024)
    mut g_srv_cache = make([i64], g_max_pos + 64)
    mut g_srv_created = net_time()
    if tpl_ready() == 0 {
        mut r = fail("the tokenizer has no turn tokens")
    }
    // the listening sockets
    let i: i64 = 0
    while i < g_srv_nhosts {
        let h = &g_srv_hosts[i]
        if h.port < 0 {
            mut h.port = g_srv_port
        }
        let sfd: i64 = net_listen_at(&h.ip, h.port, 128)
        if sfd < 0 {
            mut r = put_str(2, be_name())
            mut r = put_str(2, ": cannot listen on ")
            mut r = srv_put_url(h)
            if g_net_step == 1 {
                mut r = put_str(2, " (no socket of this kind)")
            }
            if g_net_step == 2 {
                mut r = put_str(2, " (is the port in use, or is the address not of this machine?)")
            }
            mut r = put_char(2, 10)
            __os_exit(1)
        }
        mut h.sock = sfd
        mut i = i + 1
    }
    mut r = put_str(2, "serving ")
    mut r = put_str(2, g_srv_name)
    mut r = put_str(2, " on ")
    mut i = 0
    while i < g_srv_nhosts {
        if i > 0 {
            mut r = put_str(2, ", ")
        }
        mut r = srv_put_url(&g_srv_hosts[i])
        mut i = i + 1
    }
    mut r = put_str(2, " (temperature ")
    mut r = put_num(2, g_srv_temp / 1000000)
    mut r = put_str(2, ".")
    mut r = put_num(2, (g_srv_temp / 100000) % 10)
    mut r = put_str(2, ", top_p ")
    mut r = put_num(2, g_srv_top_p / 1000000)
    mut r = put_str(2, ".")
    mut r = put_num(2, (g_srv_top_p / 10000) % 100)
    mut r = put_str(2, ", top_k ")
    mut r = put_num(2, g_srv_top_k)
    mut r = put_str(2, ")\n")
    if g_srv_acl != 0 {
        // the access list
        let t: [u8] = make([u8], 80)
        let k: i64 = 0
        let n: i64 = net_acl_count(g_srv_acl)
        let allows: i64 = 0
        mut r = put_str(2, "clients: ")
        while k < n {
            if k > 0 {
                mut r = put_str(2, ", ")
            }
            mut r = __os_write(2, t.ptr, net_acl_text(g_srv_acl, k, t))
            mut allows = allows + net_acl_allow(g_srv_acl, k)
            mut k = k + 1
        }
        if allows > 0 {
            mut r = put_str(2, "; any other is denied\n")
        } else {
            mut r = put_str(2, "; any other is allowed\n")
        }
    }
    // the clock of the connections
    mut g_srv_slots = make([SrvSlot], g_srv_max_conns)
    let pair: i64 = __malloc(16)
    if proc_pair(pair) < 0 || __thread_spawn(srv_ticks, proc_pair_fd(pair, 1)) != 1 {
        mut r = fail("no clock for the connections")
    }
    mut r = srv_graph(g_srv_nhosts, g_srv_max_conns, proc_pair_fd(pair, 0))
}
