# Libraries

The libraries are alang files in `lib/` of the repository. A program
imports them by path, `import "lib/json.al"`, which the compiler finds in
`$ALANG_HOME` when it is not next to the program or in the folder the
compiler runs in ([build and run](build-and-run.md#a-project-of-your-own)).
Each file says at its top what it does and shows how to call it; read
that before you use one.

| File | What | Imports |
|---|---|---|
| `lib/os.al` | files, the standard streams, the end of the program | |
| `lib/str.al` | strings: equal as a `bool`, bytes as a slice, search, giving back | |
| `lib/time.al` | clocks | |
| `lib/sys.al` | the system and the processor, random bytes, memory held | |
| `lib/buf.al` | byte buffers that grow | |
| `lib/json.al` | JSON read into a tape of nodes, and written into buffers | buf |
| `lib/net.al` | TCP sockets for coroutines, IPv4 and IPv6, access lists | |
| `lib/http.al` | the server side of HTTP/1.1 | buf, net |
| `lib/ws.al` | the server side of WebSocket on a connection of `http.al` | buf, http |
| `lib/proc.al` | start programs, wait for them, stop them; folders, timers | net |
| `lib/spawn.al` | coroutines whose memory is given back at their end | |
| `lib/msg.al` | messages: blocks of bytes for channels (`chan<msg>`) | |
| `lib/graph.al` | runs a `graph` block, here or over several hosts; the parts of a graph (`source`, `map`, `merge`, ...) | buf, msg |
| `lib/sha256.al`, `lib/sha512.al`, `lib/sha3.al` | SHA-256 (also in pieces), HMAC-SHA256 and HKDF-SHA256; SHA-512, SHA-384 and HMAC-SHA384; SHA-3 and SHAKE | |
| `lib/aes.al` | AES (128, 192 and 256 bits) and AES-GCM, in constant time | |
| `lib/mlkem.al` | ML-KEM-768 key exchange | sha3 |
| `lib/secure.al` | encrypted connections (Noise, X25519, ML-KEM, ChaCha20-Poly1305) | buf, net, mlkem, sha256 |
| `lib/ed25519.al` | Ed25519 signatures | secure, sha512 |
| `lib/p256.al` | the curve P-256: ECDSA with SHA-256, ECDH | buf, sha256 |
| `lib/mldsa.al` | ML-DSA-65 signatures (post-quantum) | sha3 |
| `lib/tls.al` | the server side of TLS 1.3 with post-quantum key exchange and certificates, for `http.al`, `ws.al` and any socket | http, secure, mlkem, p256, mldsa, aes, sha512 |
| `lib/web.al` | the page of a web app (`--target=web`) | |
| `lib/ios.al` | the screen of an iOS app (`--target=ios`): native controls, lists, screens, alerts, a canvas | |

A file may be imported several times (by you and by another library); it
is read once. The functions of a library carry its name as a prefix
(`buf_`, `json_`, `net_`), and its globals start with `g_` and the prefix
(`g_json_err`): do not use these names in your program. The tests of the
libraries are `bash lib/tests/run.sh`.

Contents: [Files, strings, clocks and the system](#files-strings-clocks-and-the-system) · [Buffers and text](#buffers-and-text) · [JSON](#json) ·
[Networks](#networks) · [Processes](#processes) ·
[Messages and graphs](#messages-and-graphs) ·
[Hashes and encryption](#hashes-and-encryption) ·
[Pages and apps](#pages-and-apps) · [Code in examples/](#code-in-examples) ·
[What there is not](#what-there-is-not)

## Files, strings, clocks and the system

These four wrap the builtins (`__os_open`, `__str_eq`, `__clock_ns`,
...), which a program does not call itself ([builtins](builtins.md#for-programs)):
bytes are slices and strings, a yes or no is a `bool`, and names stand
for the numbers of the system. A function that fails gives a negative
number, the error number of the system with a minus sign; `os_ok(n)` says
whether a result is no error.

| Call | |
|---|---|
| `os_open(path)`, `os_open_write(path)`, `os_open_rw(path)` | a file open to read, to write over, to both |
| `os_create(path)`, `os_create_mode(path, mode)` | a new empty file to write (0644, or `mode`) |
| `os_read(fd, buf)`, `os_write(fd, bytes)`, `os_write_str(fd, s)`, `os_write_all(fd, bytes)` | up to `buf.len` bytes in, bytes out |
| `os_read_file(path)`, `os_write_file(path, bytes)` | a whole file as a new `[u8]` (`g_os_err` when it failed), and back |
| `os_size(fd)`, `os_seek_to(fd, n)`, `os_seek_by(fd, n)`, `os_seek_end(fd, n)` | the size; the place to read or write next |
| `os_close(fd)`, `os_sync(fd)`, `os_truncate(fd, n)`, `os_remove(path)` | |
| `os_stdin()`, `os_stdout()`, `os_stderr()`, `os_eprintln(s)`, `os_exit(status)` | the standard streams; a line on the standard error; the end |
| `os_ok(n)`, `os_again(n)` | no error; a descriptor that does not wait has nothing for now |
| `str_eq(a, b)` | equal (a `bool`); `str_len`, `str_cmp`, `str_at`, `str_cat` and `str_of_int` need no import ([builtins](builtins.md#for-programs)) |
| `str_from(bytes)`, `str_part(s, a, b)` | new strings, which `str_free(s)` gives back, as those of `str_cat` and `str_of_int` |
| `str_bytes(s)`, `str_starts(s, t)`, `str_ends(s, t)`, `str_find(s, t, from)` | the bytes as a `[u8]` without a copy; tests and search |
| `time_clock_ns()`, `time_now_ns()`, `time_now_s()` | a clock that never goes back; the time of day (UTC) |
| `sys_os()`, `sys_cpu()`, `sys_cpus()` | `SysMacos`, `SysLinux`, `SysFreebsd`, `SysWeb`; `SysAarch64`, `SysX86_64`, `SysWasm`; processors |
| `sys_random(buf)`, `sys_random_u64()`, `sys_mem_peak()` | random bytes of the kernel (true when it gave them), the most memory held |

<!-- check: run -->
```alang
import "lib/os.al"
import "lib/str.al"

fn main() (r: i64) {
    let fd = os_create("tmp-lib.txt")
    let n = os_write_str(fd, "one\ntwo\n")
    mut n = os_close(fd)
    let text = os_read_file("tmp-lib.txt")
    println(text.len)
    let s = str_cat("lines: ", str_of_int(2))
    println(s)
    println(str_starts(s, "lines"))
    mut n = os_write(os_stdout(), text)
    mut n = os_remove("tmp-lib.txt")
    println(os_ok(os_open("tmp-lib.txt")))
    mut r = 0
}
```

```output
8
lines: 2
true
one
two
false
```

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

Build output in a buffer and write it with one `os_write(os_stdout(),
buf_view(b))` (`lib/os.al`): that is faster than many `print` calls, and
the strings of `str_cat` need not be given back one by one.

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
import "lib/os.al"
import "lib/str.al"

fn main() (r: i64) {
    let text: string = "{\"name\": \"alang\", \"sizes\": [3, 5, 8], \"fast\": true}"
    let s: [u8] = str_bytes(text)
    let tape: [i64] = make([i64], json_tape_words(s.len))
    if json_parse(s, tape) < 0 {
        println("not JSON")
    }
    let name: i64 = json_member(s, tape, 0, "name")
    let out: [u8] = make([u8], json_str_max(tape, name))
    let n: i64 = json_str(s, tape, name, out)
    let e: i64 = os_write(os_stdout(), out[0..n])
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
    mut e = os_write(os_stdout(), buf_view(b))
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
`net_again(k)` is 1; the coroutine then waits with `io_wait_read(fd)`
(something to read or accept) or `io_wait_write(fd)` (room to write) and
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
`sched_spawn`, or the memory of finished coroutines stays.

## Processes

`lib/proc.al` starts programs (macOS, Linux, FreeBSD). `proc_run(path,
args, dir, fds, seconds)` runs `path` with the arguments `args` (a
`[string]`, the program's name first) in a process of its own with the
descriptors 0 to 2 that `fds` (a `[i64]`) gives and no other (also none above 1023:
`close_range` on Linux and FreeBSD, else every number up to the limit of
the system, at most 65536), an empty environment, in folder `dir`; a second process, the guard, writes how it ended into the fourth
descriptor: 8 bytes, the exit status, or 256 plus the signal. Waiting for
a program is then waiting for a socket. `proc_end(pid)` must follow.
`proc_sockets()` gives two connected sockets, one for the program and one
that does not block for the caller; `proc_start(path, argv, dir, fds,
seconds)` is `proc_run` with the arguments and descriptors in raw memory.

<!-- check: run -->
```alang
import "lib/net.al"
import "lib/os.al"
import "lib/proc.al"

// Run a program; print its output and give its status.
fn run(path: string, args: [string]) (r: i64) {
    let (out, out_its) = proc_sockets()       // for the output
    let (st, st_its) = proc_sockets()         // for the status
    let pid = proc_run(path, args, "/", [out_its, out_its, out_its, st_its], 10)
    os_close(out_its)
    os_close(st_its)
    let buf = make([u8], 4096)
    let n: i64 = 1
    while n != 0 {
        io_wait_read(out)
        mut n = net_recv(out, buf.ptr, buf.len)
        if n > 0 {
            os_write(os_stdout(), buf[0..n])
        }
        if n < 0 && net_again(n) == 0 {
            mut n = 0
        }
    }
    io_wait_read(st)
    mut n = net_recv(st, buf.ptr, 8)
    mut r = buf[0] | buf[1] << 8
    proc_end(pid)
}

fn main() (r: i64) {
    println(run("/bin/echo", ["/bin/echo", "hello from echo"]))
    println(run("/bin/sh", ["/bin/sh", "-c", "exit 3"]))
    mut r = 0
}
```

```output
hello from echo
0
3
```

In a function (as `run` here), `io_wait_read` / `io_wait_write` makes the whole thread wait;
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
| `sha384(data, d)`, `sha384_init`, `sha384_end`; `hmac_sha384(key, message, mac)`, `hmac_sha384_init`, `_add`, `_end` | SHA-384 (48 bytes) and HMAC-SHA384 |
| `aes_key(ctx, key)`, `aes_gcm_seal(ctx, iv, aad, src, n, dst, tag)`, `aes_gcm_open(...)`, `aes_wipe(ctx)` | AES-GCM with a key of 16, 24 or 32 bytes and a nonce of 12 (`ctx` of `aes_size()` bytes); `open` gives 1 and decrypts only when the tag is right. Bitsliced, so no table is read at an index that depends on a secret; about 70 MB/s on an M-series Mac |
| `sha3_256(data, d)`, `sha3_512(data, d)`, `shake256(data, out)` | SHA-3, SHAKE |
| `mlkem_keys`, `mlkem_wrap`, `mlkem_unwrap` | ML-KEM-768 (FIPS 203) |
| `x25519(out, k, u)` | X25519 (RFC 7748) |
| `ed25519_public(pk, secret)`, `ed25519_sign(sig, secret, m)`, `ed25519_verify(pk, m, sig)`; `ed25519_sign2`, `ed25519_verify2` with a label in front of `m` | Ed25519 (RFC 8032): a key of 32 random bytes, signatures of 64 bytes; the time does not depend on the secret |
| `p256_public(pk, d)`, `p256_sign(sig, d, digest)`, `p256_verify(pk, digest, sig)`; `p256_keys_at`, `p256_ecdh_at` | ECDSA with P-256 and SHA-256 (the nonce of RFC 6979), ECDH; keys of 65 bytes (04, x, y), signatures r \|\| s of 64 |
| `mldsa_keys(seed, pk, sk)`, `mldsa_sign(sig, sk, msg, ctx, rnd)`, `mldsa_verify(pk, msg, ctx, sig)` | ML-DSA-65 (FIPS 204): keys of 1952 and 4032 bytes from a seed of 32 random bytes, signatures of 3309; `rnd` 32 random bytes, or zeros for the deterministic variant |
| `secure_new(connects, secret)`, `secure_recv`, `secure_send`, ... | an encrypted connection (a `*Secure`) over a socket for two sides that share a secret of 32 random bytes |

<!-- check: run -->
```alang
import "lib/sha256.al"
import "lib/os.al"

fn main() (r: i64) {
    let text: string = "abc"
    let h: [u8] = make([u8], 65)
    let e: i64 = sha256_hex(view([u8], text, 3), h)
    mut e = os_write(os_stdout(), h[0..64])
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
import "lib/sys.al"

fn main() (r: i64) {
    let secret: [u8] = make([u8], 32)
    let ok = sys_random(secret)
    let e: i64 = 0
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
have.

## TLS

`lib/tls.al` is the server side of TLS 1.3 (RFC 8446 and 9846). It agrees
on keys that a quantum computer cannot read later: X25519MLKEM768 and
SecP256r1MLKEM768 (RFC 10024) and MLKEM768 first, then x25519 and
secp256r1 for older clients (`tls_classical(cfg, 0)` refuses those). A
client that can do a post-quantum group but sent no key for it is asked
for one (HelloRetryRequest). Records are encrypted with ChaCha20-Poly1305
when the client has it, else with AES-128-GCM, which every client of TLS
1.3 has, else AES-256-GCM with SHA-384 (`lib/aes.al`). The certificate is one of ECDSA with P-256 (a PEM chain and its key,
PKCS #8 or SEC 1), which every browser takes, or of ML-DSA-65 (`mldsa65`
of draft-ietf-tls-mldsa; the key in PKCS #8 as OpenSSL 3.5 and later
writes it: the seed, the expanded key or both), whose signatures a
quantum computer does not break either. Call `tls_config_add` (or
`tls_config_files`) once for each: a client that offers `mldsa65` gets the
certificate of ML-DSA-65, the others the one of ECDSA. KeyUpdate and ALPN
(`http/1.1`) work; resumption, 0-RTT and client certificates do not.

With `lib/http.al`, `tls_http(c, tls_new(cfg))` after `http_open`, and the
rest of the server stays as it is (also `lib/ws.al`):

<!-- check: compile -->
```alang
import "lib/tls.al"

let g_cfg: *TlsConfig = 0

coro serve(c: *Http) (r: stream<i32>) {
    let fd: i64 = http_fd(c)
    let k: i64 = http_ready(c)
    let e: i64 = 0
    while k == 0 {
        mut e = io_wait_read(fd)            // the handshake goes on in here
        let n: i64 = http_recv(c)
        if n == 0 || n == 0 - 2 { mut k = 0 - 1 } else { mut k = http_ready(c) }
    }
    if k > 0 {
        mut e = http_respond(c, 200, "text/plain", view([u8], "hello\n", 6), 0)
        while http_send(c) == 0 { mut e = io_wait_write(fd) }
    }
    mut e = http_close(c)                   // close_notify, then the socket
    yield 0
}

coro listen(q: i64, sfd: i64) (r: stream<i32>) {
    while true {
        let e: i64 = io_wait_read(sfd)
        let fd: i64 = net_accept(sfd)
        if fd >= 0 {
            let c: *Http = http_open(fd, 65536)
            mut e = tls_http(c, tls_new(g_cfg))
            sched_spawn(q, coro_new(serve, c))
        }
    }
    yield 0
}

fn main() (r: i64) {
    mut g_cfg = tls_config()
    if tls_config_files(g_cfg, "chain.pem", "key.pem") == 0 {
        __print_str_ln(g_tls_err)
        mut r = 1
        return
    }
    let q: i64 = sched_new()
    sched_spawn(q, coro_new(listen, q, net_listen(net_ipv4("0.0.0.0"), 8443, 128)))
    sched_run(q)
    mut r = 0
}
```

Without `lib/http.al`, `tls_recv(t, fd, b)`, `tls_send(t, fd, p, n)`,
`tls_push(t, fd)` and `tls_close(t, fd)` work on a socket of `lib/net.al`
as the functions of `lib/secure.al` do. `tls_group(t)` is the group that
was agreed (`0x11ec` for X25519MLKEM768), `tls_sig(t)` the signature
(`0x0905` ML-DSA-65, `0x0403` ECDSA), `tls_suite(t)` the cipher suite
(`0x1303`, `0x1301`, `0x1302`). `lib/tests/tls_check.py` checks it with
the clients of OpenSSL 3.6, Python and deno (rustls), every group, every
cipher suite, both kinds of certificates, KeyUpdate and input that is not
right.

A certificate of ML-DSA-65 for a test, with OpenSSL 3.5 or later:

```bash
openssl req -x509 -newkey mldsa65 -nodes -keyout key.pem -out chain.pem \
    -days 365 -subj /CN=localhost -addext subjectAltName=DNS:localhost
```

Browsers do not take such certificates yet (December 2026: the code
points of ML-DSA in TLS wait for their RFC, and Chrome goes another way,
Merkle Tree Certificates), so a public server keeps one of ECDSA as
well.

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
  buffer; `dfvm/daemon/graph.al` does so), the client side of TLS (the
  server side is `lib/tls.al`), DNS (addresses are IP addresses);
- hash tables, sorted maps, sorting (a slice and a loop, or an array of
  keys and `__mem_load`);
- formatting floats as text (`print_fixed` in
  [language](language.md#floats)), parsing numbers from text (a loop over
  the digits, see `atoi` in `lib/tests/http_test.al`);
- dates and wall-clock time, environment variables by name
  ([build and run](build-and-run.md#arguments-input-output-and-status)),
  folders' contents.
