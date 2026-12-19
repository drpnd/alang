# Libraries

The libraries are alang files in `lib/` of the repository. A program
imports them by path from the folder the compiler runs in:
`import "lib/json.al"`. In a project of your own, `lib` is a link to
`$ALANG_HOME/lib` ([build and run](build-and-run.md#a-project-of-your-own)).
Each file says at its top what it does and shows how to call it; read
that before you use one.

| File | What | Imports |
|---|---|---|
| `lib/buf.al` | byte buffers that grow | |
| `lib/json.al` | JSON read into a tape of nodes, and written into buffers | buf |
| `lib/net.al` | TCP sockets for coroutines, IPv4 and IPv6, access lists | |
| `lib/http.al` | the server side of HTTP/1.1 | buf, net |
| `lib/ws.al` | the server side of WebSocket on a connection of `http.al` | buf, http |
| `lib/proc.al` | start programs, wait for them, stop them; folders, timers | net |
| `lib/spawn.al` | coroutines whose memory is given back at their end | |
| `lib/msg.al` | messages: blocks of bytes for channels (`chan<msg>`) | |
| `lib/graph.al` | runs a `graph` block, here or over several hosts; the parts of a graph (`source`, `map`, `merge`, ...) | buf, msg |
| `lib/sha256.al`, `lib/sha512.al`, `lib/sha3.al` | SHA-256 (also in pieces), HMAC-SHA256 and HKDF-SHA256; SHA-512; SHA-3 and SHAKE | |
| `lib/mlkem.al` | ML-KEM-768 key exchange | sha3 |
| `lib/secure.al` | encrypted connections (Noise, X25519, ML-KEM, ChaCha20-Poly1305) | buf, net, mlkem, sha256 |
| `lib/ed25519.al` | Ed25519 signatures | secure, sha512 |
| `lib/web.al` | the page of a web app (`--target=web`) | |
| `lib/ios.al` | the screen of an iOS app (`--target=ios`): native controls, lists, screens, alerts, a canvas | |

A file may be imported several times (by you and by another library); it
is read once. The functions of a library carry its name as a prefix
(`buf_`, `json_`, `net_`), and its globals start with `g_` and the prefix
(`g_json_err`): do not use these names in your program. The tests of the
libraries are `bash lib/tests/run.sh`.

Contents: [Buffers and text](#buffers-and-text) · [JSON](#json) ·
[Networks](#networks) · [Processes](#processes) ·
[Messages and graphs](#messages-and-graphs) ·
[Hashes and encryption](#hashes-and-encryption) ·
[Pages and apps](#pages-and-apps) · [Code in examples/](#code-in-examples) ·
[What there is not](#what-there-is-not)

## Buffers and text

A buffer is a struct `Buf` that you own: one of its own (`make(Buf)`), or
a field of a struct of yours (`&c.out`). Its fields are `ptr`, the address
of its bytes, `len`, how many are used, and `cap`, how many fit. It
doubles when it is full, and one whose fields are 0 is an empty buffer.
The functions take its address, a `*Buf`. Every function that adds gives
1, or 0 when there was no memory.

| Call | |
|---|---|
| `buf_init(b, cap)`, `buf_free(b)` | start with room for `cap` bytes; give the bytes back (and `free(b)` the `Buf` of `make`) |
| `buf_str(b, s)`, `buf_add(b, t)`, `buf_bytes(b, p, n)`, `buf_byte(b, c)` | add a C string, a `[u8]`, `n` bytes at `p`, one byte |
| `buf_num(b, v)`, `buf_hex(b, v, digits)` | add a number in decimal or hexadecimal |
| `buf_ptr(b)`, `buf_len(b)`, `buf_view(b)` | the bytes, their number, a `[u8]` of them (valid until the buffer grows) |
| `buf_drop(b, n)`, `buf_cut(b, n)`, `buf_clear(b)` | drop the first `n` bytes, keep the first `n`, empty it |
| `buf_copy(d, s, n)`, `buf_cstr_len(s)` | copy bytes; the length of a C string |

Build output in a buffer and write it with one `__os_write(1,
buf_ptr(b), buf_len(b))`: that is faster than many `print` calls, and
the strings of `__str_cat` need not be given back one by one.

## JSON

`json_parse(s, tape)` reads the text `s` (a `[u8]`) into `tape` (an
`[i64]` of `json_tape_words(s.len)` words): four words per value, in the
order of the text, nothing copied. Node 0 is the outermost value. The
result is the number of nodes, -1 when `s` is not JSON (`g_json_err` is
where reading stopped), -2 when it nests deeper than 64.

| Call | |
|---|---|
| `json_kind(tape, n)` | 1 null, 2 false, 3 true, 4 number, 5 string, 6 array, 7 object |
| `json_member(s, tape, n, "name")` | the node of a member of object `n`, or -1 |
| `json_count(tape, n)`, `json_item(tape, n, i)` | the number of values of an array (members of an object), value `i` |
| `json_int(s, tape, n)`, `json_f64(s, tape, n)`, `json_bool(tape, n)` | a number as an `i64` (fraction cut off) or an `f64`; 1, 0 or -1 |
| `json_str(s, tape, n, dst)`, `json_str_max(tape, n)`, `json_str_is(s, tape, n, "w")` | decode a string into `dst` (its bytes, -1 when too short); the room it needs; compare without decoding |
| `json_put_str(b, t)`, `json_put_cstr(b, s)`, `json_put_key(b, "name")` | write a string, a C string, `"name":` into buffer `b` |
| `json_put_node(b, s, tape, n)` | write node `n` again, without spaces |

<!-- check: run -->
```alang
import "lib/json.al"

fn main() (r: i64) {
    let text: string = "{\"name\": \"alang\", \"sizes\": [3, 5, 8], \"fast\": true}"
    let s: [u8] = view([u8], text, __str_len(text))
    let tape: [i64] = make([i64], json_tape_words(s.len))
    if json_parse(s, tape) < 0 {
        println("not JSON")
    }
    let name: i64 = json_member(s, tape, 0, "name")
    let out: [u8] = make([u8], json_str_max(tape, name))
    let n: i64 = json_str(s, tape, name, out)
    let e: i64 = __os_write(1, out.ptr, n)
    println("")
    let sizes: i64 = json_member(s, tape, 0, "sizes")
    let total: i64 = 0
    for i in 0..json_count(tape, sizes) {
        mut total = total + json_int(s, tape, json_item(tape, sizes, i))
    }
    println(total)
    println(json_bool(tape, json_member(s, tape, 0, "fast")))
    println(json_member(s, tape, 0, "missing"))

    let b = make(Buf)
    mut e = buf_init(b, 256)
    mut e = buf_str(b, "{")
    mut e = json_put_key(b, "total")
    mut e = buf_num(b, total)
    mut e = buf_str(b, ",")
    mut e = json_put_key(b, "name")
    mut e = json_put_cstr(b, "al\"ang")
    mut e = buf_str(b, "}\n")
    mut e = __os_write(1, buf_ptr(b), buf_len(b))
    mut e = buf_free(b)
    free(b)
    mut r = 0
}
```

```output
alang
16
1
-1
{"total":16,"name":"al\"ang"}
```

## Networks

`lib/net.al` has non-blocking TCP sockets for coroutines on macOS, Linux
and FreeBSD. A call that would wait gives a negative number for which
`net_again(k)` is 1; the coroutine then waits with `__io_wait(fd, 1)`
(something to read or accept) or `__io_wait(fd, 4)` (room to write) and
tries again.

| Call | |
|---|---|
| `net_listen(ip, port, backlog)` | a listening socket on an IPv4 address (`net_ipv4("127.0.0.1")`) |
| `net_ip_parse(t, a)`, `net_listen_at(a, port, backlog)` | IPv4 or IPv6 text to the 16 bytes of the address `a`, a `*NetIp` (`make(NetIp)`); listen there |
| `net_accept(sfd)` | a new connection, or a negative number |
| `net_connect(a, port)`, `net_connected(fd)` | start a connection to the address `a`; whether it is up |
| `net_recv(fd, p, n)`, `net_send(fd, p, n)` | bytes; 0 from `net_recv` at the end |
| `net_close(fd)`, `net_gone(fd)` | close; whether the other end has gone |
| `net_peer(fd, a)`, `net_ip_text(a, out)` | the address of the other end; as text |
| `net_acl_new()`, `net_acl_add(acl, allow, "10.0.0.0/8,fd00::/8")`, `net_acl_allows(acl, a)` | access lists (`*NetAcl`) |

`lib/http.al` is the server side of HTTP/1.1 on top of it: a connection
(`http_open(fd, max)`, a `*Http`) collects a request with `http_recv` until
`http_ready`, gives its method, path, headers and body
(`http_method_is`, `http_path`, `http_header`, `http_body`), and sends
an answer with `http_respond(c, status, type, body, extra)` and
`http_send` (or in chunks, `http_head` and `http_chunk`). Requests may
follow each other on a connection (`http_next`). A server that must not
read the body of a client it refuses calls `http_hold(c)` once: then
`http_ready` gives 2 when the head is in (`http_body_len` says how long the
body will be), and `http_go_on(c)` reads on, or an answer with
`http_last(c)` ends the request there; `dfvm/daemon/dfvmd.al` checks its
token this way. An answer allows a page of any origin to read it
(`Access-Control-Allow-Origin: *`); `http_cors(c, 1)` leaves that out, and
`http_cors(c, 2)` names the origin of the request (its `Origin`, with
`Vary: Origin`) for a server that has checked it, as `examples/llm/serve.al`
does with its `--origin`. A server should also close connections whose request does
not come in time, as dfvmd does with `--read` and `examples/llm/serve.al`
with its `--read` (a thread that ticks every second, and a coroutine that
shuts down the sockets whose client is late). `http_ready` refuses with
400 a request whose head has a control character in a value (a lone CR,
a zero byte) or two `Content-Length` that differ, so a proxy in front and
the server cannot see different requests; `http_header_at(c, name, from)`
finds the next header of a name. `lib/ws.al` turns such a connection into
a WebSocket (`ws_asked`, `ws_accept`, `ws_take`, `ws_put`); `ws_take`
refuses frames of kinds that RFC 6455 does not have, continuations, and
pings and ends of more than 125 bytes.

[Concurrency](concurrency.md#waiting-for-sockets-and-pipes) has a whole
HTTP server, checked like every sample here. Larger ones:
`examples/llm/serve.al` (OpenAI's chat completions) and
`dfvm/daemon/dfvmd.al`. For a server with many connections, start each
connection's coroutine with `spawn(q, c)` of `lib/spawn.al` instead of
`__sched_spawn`, or the memory of finished coroutines stays.

## Processes

`lib/proc.al` starts programs (macOS, Linux, FreeBSD). `proc_start(path,
argv, dir, fds, seconds)` runs `path` in a process of its own with the
descriptors 0 to 2 that `fds` gives and no other (also none above 1023:
`close_range` on Linux and FreeBSD, else every number up to the limit of
the system, at most 65536), an empty environment, in folder `dir`; a second process, the guard, writes how it ended into the fourth
descriptor: 8 bytes, the exit status, or 256 plus the signal. Waiting for
a program is then waiting for a socket. `proc_end(pid)` must follow.

<!-- check: run -->
```alang
import "lib/net.al"
import "lib/proc.al"

// Run a program; print its output and give its status.
fn run(path: string, argv: i64) (r: i64) {
    let p: i64 = __malloc(16)
    let e: i64 = proc_pair(p)                 // for the output
    mut e = proc_pair(p + 8)                  // for the status
    let fds: i64 = __malloc(32)
    __mem_store(fds, proc_pair_fd(p, 1))      // standard input (nothing comes)
    __mem_store(fds + 8, proc_pair_fd(p, 1))  // standard output
    __mem_store(fds + 16, proc_pair_fd(p, 1)) // standard error
    __mem_store(fds + 24, proc_pair_fd(p + 8, 1))
    let pid: i64 = proc_start(path, argv, "/", fds, 10)
    mut e = __os_close(proc_pair_fd(p, 1))
    mut e = __os_close(proc_pair_fd(p + 8, 1))
    let buf: i64 = __malloc(4096)
    let n: i64 = 1
    while n != 0 {
        mut e = __io_wait(proc_pair_fd(p, 0), 1)
        mut n = net_recv(proc_pair_fd(p, 0), buf, 4096)
        if n > 0 {
            mut e = __os_write(1, buf, n)
        }
        if n < 0 && net_again(n) == 0 {
            mut n = 0
        }
    }
    mut e = __io_wait(proc_pair_fd(p + 8, 0), 1)
    mut n = net_recv(proc_pair_fd(p + 8, 0), buf, 8)
    mut r = __mem_load(buf)
    mut e = proc_end(pid)
}

fn main() (r: i64) {
    let argv: i64 = __malloc(32)
    __mem_store(argv, "/bin/echo")
    __mem_store(argv + 8, "hello from echo")
    __mem_store(argv + 16, 0)
    println(run("/bin/echo", argv))
    __mem_store(argv, "/bin/sh")
    __mem_store(argv + 8, "-c")
    __mem_store(argv + 16, "exit 3")
    __mem_store(argv + 24, 0)
    println(run("/bin/sh", argv))
    mut r = 0
}
```

```output
hello from echo
0
3
```

In a function (as `run` here), `__io_wait` makes the whole thread wait;
in a coroutine only the coroutine waits. Also in `lib/proc.al`:
`proc_mkdir`, `proc_rename`, `proc_cwd`, `proc_sleep(ms)`,
`proc_timer(ms, fd)` and `proc_ticker(ms, fd)` (a socket that gets 8
bytes after each period, for coroutines that wait for time).

## Messages and graphs

`lib/msg.al` gives messages, blocks of bytes whose address travels
through a `chan<msg>`: `msg_new(n)`, `msg_bytes(m)` (or `msg_f32s`,
`msg_i64s`, ...), `msg_len`, `msg_cut`, `msg_free`. Whoever holds a
message owns it; a send hands it over, and the last holder frees it. Between
hosts of a graph the bytes travel and the other side gets its own copy.

`lib/graph.al` runs `graph` blocks; a program with a graph has it without
importing it (the compiler adds it, from the folder it runs in).
It has the parts that a graph uses as nodes, `source`, `sink`, `map`,
`filter`, `reduce`, `broadcast`, `merge`, `concat`, `split` and `route`
([concurrency](concurrency.md#parts-of-the-library)). For the program it
has `graph_arg(i)` and `graph_num(i, default)` (the
arguments), `graph_copy()` and `graph_place()` (which copy, which host of
a group), `graph_threads(n)`, `graph_fail(text)`, and `graph_keep()` for a
graph that gets values from outside its nodes.
[Concurrency](concurrency.md#graphs) shows graphs on one
machine and [distributed](distributed.md) over several.

## Hashes and encryption

| Call | |
|---|---|
| `sha256(data, d)`, `sha256_hex(data, h)` | the 32 bytes of the digest; 64 hex digits (`h` has room for 65) |
| `sha256_init(st)`, `sha256_add(st, p, n)`, `sha256_end(st, out)` | SHA-256 of a message in pieces, in a state of `sha256_size()` bytes that you keep (`__alloca`) |
| `hmac_sha256(key, message, mac)`; `hmac_sha256_init(st, key, kn)`, `_add`, `_end` | HMAC-SHA256 (RFC 2104) with a key of any length, at once or in pieces (`hmac_sha256_size()`) |
| `hkdf_sha256(salt, ikm, info, out)` | HKDF-SHA256 (RFC 5869): `out.len` bytes, at most 8160 |
| `sha512(data, d)`; `sha512_init`, `sha512_add`, `sha512_end` (`sha512_size()`) | SHA-512 |
| `sha3_256(data, d)`, `sha3_512(data, d)`, `shake256(data, out)` | SHA-3, SHAKE |
| `mlkem_keys`, `mlkem_wrap`, `mlkem_unwrap` | ML-KEM-768 (FIPS 203) |
| `x25519(out, k, u)` | X25519 (RFC 7748) |
| `ed25519_public(pk, secret)`, `ed25519_sign(sig, secret, m)`, `ed25519_verify(pk, m, sig)`; `ed25519_sign2`, `ed25519_verify2` with a label in front of `m` | Ed25519 (RFC 8032): a key of 32 random bytes, signatures of 64 bytes; the time does not depend on the secret |
| `secure_new(connects, secret)`, `secure_recv`, `secure_send`, ... | an encrypted connection (a `*Secure`) over a socket for two sides that share a secret of 32 random bytes |

<!-- check: run -->
```alang
import "lib/sha256.al"

fn main() (r: i64) {
    let text: string = "abc"
    let h: [u8] = make([u8], 65)
    let e: i64 = sha256_hex(view([u8], text, 3), h)
    mut e = __os_write(1, h.ptr, 64)
    println("")
    mut r = 0
}
```

```output
ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
```

A signature, and a key derived from a shared secret:

<!-- check: run -->
```alang
import "lib/ed25519.al"

fn main() (r: i64) {
    let secret: [u8] = make([u8], 32)
    let e: i64 = __random(secret.ptr, 32)
    let pk: [u8] = make([u8], 32)
    let sig: [u8] = make([u8], 64)
    let text: string = "pay 10 to bob"
    let m: [u8] = view([u8], text, 13)
    mut e = ed25519_public(pk, secret)
    mut e = ed25519_sign(sig, secret, m)
    println(ed25519_verify(pk, m, sig))                    // 1
    mut sig[3] = sig[3] ^ 1
    println(ed25519_verify(pk, m, sig))                    // 0
    let key: [u8] = make([u8], 32)
    let info: string = "app/key/1"
    mut e = hkdf_sha256(m[0..0], secret, view([u8], info, 9), key)
    println(key.len)
    mut r = 0
}
```

```output
1
0
32
```

The pieces, HMAC, HKDF, SHA-512 and Ed25519 came from the project
Links, with their tests: `lib/tests/sha256_check.py` against `hashlib`,
`hmac` and RFC 5869, `ed25519_check.py` against RFC 8032 and a second
implementation in Python (`ed25519_ref.py`), also as WebAssembly.

`lib/secure.al` is what connects daemons ([install](install.md#dfvmd-other-daemons-and-groups));
its tests compare it with a second implementation in Python. Nobody
outside this project has reviewed it. Its pieces (`x25519`,
`secure_seal`, `secure_open`, `secure_stream`, `secure_tag`,
`secure_state`, and `mlkem_keys`, `mlkem_wrap`, `mlkem_unwrap` of
`lib/mlkem.al`) work on the web too, with the same results and the same
time for any secret; a connection needs sockets, which a page does not
have. There is no TLS: put a web server or a tunnel in front for that.

## Pages and apps

`lib/web.al` (with `web/page.js`) gives a program for `--target=web` the
elements of its page; `lib/ios.al` (with `ios/AlangKit`) gives a program
for iOS the views of its screen. Both work the same way: an element is a
number, a handler is a function or closure of one parameter, `main` sets
up the screen and returns, and handlers run one at a time afterwards.
[Web, iOS and C](hosts.md) has both, with checked samples.

## Code in examples/

Not libraries, but code to copy from or import by path:

| Path | |
|---|---|
| `examples/kernels.al` | f32, bf16 and q8 vector kernels written as kernel functions (`kdot`, `kmatvec_q8`, `kmatmul_q8`, ...) ([kernels](kernels.md)) |
| `examples/llm/` | a library for LLM inference: safetensors, a tokenizer of `tokenizer.json`, chat, an OpenAI-compatible server; `text.al` has helpers for text in slices and numbers in text (it needs the backend's `be_name`) |
| `examples/zkp/` | zero-knowledge proofs on the Ed25519 group |
| `examples/graph/`, `examples/playground/` | a graph over daemons and a page; an editor that runs alang in the page |
| `examples/web/`, `examples/ios/` | apps for the web and iOS (`examples/ios/gallery.al` shows every view of `lib/ios.al`) |
| `examples/stdlib.al` | an old collection (`str_len`, `memcpy`, `itoa`, `bubble_sort`, ...) written for the C bootstrap: its names clash with others (`str_len` is also in `examples/llm/text.al`), and most are a few lines to write yourself; prefer `lib/` |

## What there is not

Write these yourself, or ask for them in the repository:

- an HTTP client (connect with `net_connect` and write the request into a
  buffer; `dfvm/daemon/graph.al` does so), TLS, DNS (addresses are IP
  addresses);
- hash tables, sorted maps, sorting (a slice and a loop, or an array of
  keys and `__mem_load`);
- formatting floats as text (`print_fixed` in
  [language](language.md#floats)), parsing numbers from text (a loop over
  the digits, see `atoi` in `lib/tests/http_test.al`);
- dates and wall-clock time, environment variables by name
  ([build and run](build-and-run.md#arguments-input-output-and-status)),
  folders' contents.
