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
| `lib/perf.al` | what a stretch of code costs: its time and, on macOS, the instructions and cycles of the processor ([debugging](debugging.md#where-the-time-goes)) | time |
| `lib/sys.al` | the system and the processor, random bytes, memory held | |
| `lib/buf.al` | byte buffers that grow | |
| `lib/lineedit.al` | a line read from the terminal with the keys of a shell: the arrows, the keys of Emacs, the lines read before, texts of several lines, Ctrl-C that stops an answer ([below](#the-terminal-a-line-with-keys)) | term, buf, vec, str, os |
| `lib/term.al` | the terminal: keys one by one or whole lines, its size, the columns of a character (macOS, Linux, FreeBSD) | os |
| `lib/vec.al`, `lib/map.al`, `lib/set.al` | `Vec<T>`, a list that grows; `Map<K, V>`, a hash map; `Set<T>` | vec; map |
| `lib/json.al` | JSON read into a tape of nodes, and written into buffers | buf |
| `lib/net.al` | TCP sockets for coroutines, IPv4 and IPv6, access lists | |
| `lib/udp.al` | UDP sockets: datagrams to and from any address | net |
| `lib/dns.al` | names to addresses (A, AAAA), and the TXT, MX and PTR records of a name, with the name servers of `/etc/resolv.conf` | net |
| `lib/httpc.al` | the client side of HTTP: HTTP/2 and HTTP/1.1, over TLS or TCP, with coroutines or without | tls, hpack, dns |
| `lib/hpack.al` | HPACK, the compression of the headers of HTTP/2 | buf |
| `lib/http.al` | the server side of HTTP/1.1 | buf, net |
| `lib/ws.al` | the server side of WebSocket on a connection of `http.al` | buf, http |
| `lib/proc.al` | start programs, wait for them, stop them; folders, timers | net |
| `lib/fuse.al` | file systems in user space (FUSE): a tree of files that the program answers for, mounted on Linux, FreeBSD and macOS ([below](#file-systems-in-user-space-fuse)) | buf, str, os, vec, map, proc |
| `lib/spawn.al` | coroutines whose memory is given back at their end | |
| `lib/msg.al` | messages: blocks of bytes for channels (`chan<msg>`) | |
| `lib/graph.al` | runs a `graph` block, here or over several hosts; the parts of a graph (`source`, `map`, `merge`, ...) | buf, msg |
| `lib/sha256.al`, `lib/sha512.al`, `lib/sha3.al` | SHA-256 (also in pieces), HMAC-SHA256 and HKDF-SHA256; SHA-512, SHA-384, HMAC-SHA384 and HMAC-SHA512; SHA-3 and SHAKE | |
| `lib/sha1.al` | SHA-1 and HMAC-SHA1, for the protocols that still name them (one-time passwords) | |
| `lib/aes.al` | AES (128, 192 and 256 bits) and AES-GCM, in constant time | |
| `lib/blake2b.al` | BLAKE2b, with a key or without, at once or in pieces | |
| `lib/blake3.al` | BLAKE3: plain, with a key, as a key derivation; any length of output; large inputs on every processor; the tree of an input and proofs of its ranges | |
| `lib/store.al` | the store: objects that never change, named by the hash of their bytes (blobs, trees), references of five numbers, names that swap, pins, a collector ([below](#the-store-objects-and-names)) | blake3, os, str, buf, set |
| `lib/argon2.al` | Argon2id: a key from a password, with as much memory as you say | blake2b |
| `lib/totp.al` | one-time passwords: TOTP (RFC 6238) and HOTP (RFC 4226), the codes of authenticator apps, with HMAC-SHA1, -SHA256 or -SHA512; secrets in base32, otpauth:// URIs, a check of the codes that takes each once ([below](#one-time-passwords)) | sha1, sha256, sha512, base32, str, sys |
| `lib/bls12381.al` | the curve BLS12-381: its fields, the groups G1 and G2, the pairing, hashing to G1 (RFC 9380) | sha256 |
| `lib/bbs.al` | BBS signatures and their proofs that show some messages and hide the rest | bls12381 |
| `lib/ristretto255.al` | the group ristretto255 (RFC 9496): a group of prime order on edwards25519 | secure |
| `lib/zkp.al` | zero-knowledge proofs over ristretto255 or G1: Pedersen commitments, Schnorr and linear relations, range proofs (Bulletproofs) | ristretto255, bls12381, sha512 |
| `lib/mlkem.al` | ML-KEM-768 key exchange | sha3 |
| `lib/secure.al` | encrypted connections (Noise, X25519, ML-KEM, ChaCha20-Poly1305) | buf, net, mlkem, sha256 |
| `lib/ed25519.al` | Ed25519 signatures | secure, sha512 |
| `lib/p256.al` | the curve P-256: ECDSA with SHA-256, ECDH | buf, sha256 |
| `lib/mldsa.al` | ML-DSA-65 signatures (post-quantum) | sha3 |
| `lib/cert.al` | the certificates of an overlay network (a root, an issuer, nodes with roles and groups), signed with Ed25519 and ML-DSA-65 both; documents that a key signs; the deny list | sha256, ed25519, mldsa |
| `lib/overlay.al` | a node of an overlay network: the hellos that show who each side of a connection is, the policy, the map, invites and the messages of the control plane | cert, secure |
| `lib/bigint.al`, `lib/rsa.al` | numbers of any size; the checks of RSA signatures (PKCS #1 v1.5, PSS); RSA signatures (PKCS #1 v1.5) made with a private key of PKCS #8 or PKCS #1 in a time that does not depend on it | sha256, sha512 |
| `lib/p384.al` | the curve P-384: ECDSA with SHA-384, keys and signatures in a time that does not depend on the key, and checks | bigint, sha512, buf |
| `lib/x509.al` | certificates of X.509 and their chains up to the roots of the Web PKI | rsa, p384, p256, ed25519, mldsa, net, os |
| `lib/tls.al` | TLS 1.3 with post-quantum key exchange and certificates: the server side, for `http.al`, `ws.al` and any socket, and the client side | http, secure, mlkem, p256, p384, mldsa, aes, sha512, x509 |
| `lib/smtp.al` | mail over SMTP: a client that hands messages to a server (a password or a token of OAuth 2.0), and the server side; plain, STARTTLS or TLS | tls, dns, sasl |
| `lib/imap.al` | a client of IMAP: log in (password or OAuth), search, fetch whole messages in pieces, flags, move, IDLE; TLS, STARTTLS or plain | tls, dns, base64, sasl |
| `lib/sasl.al` | the responses of SASL with a bearer token of OAuth 2.0 (OAUTHBEARER, XOAUTH2), written by a client and read by a server, and the JSON of a refusal | buf |
| `lib/mime.al` | a mail read and written with MIME: the tree of its parts, their texts in UTF-8, encoded words, the parameters of RFC 2231; a message from its fields and parts | mail, charset, base64 |
| `lib/charset.al` | text in the character sets of mail and the web to UTF-8, as the Encoding Standard of WHATWG decodes it (ISO-2022-JP, Shift_JIS, EUC-JP, GB18030, Big5, EUC-KR, KOI8, ISO-8859, windows-125x, UTF-16) | buf |
| `lib/base64.al` | base64, written and read (with the folds of MIME), and base64url | buf |
| `lib/base32.al` | base32 (RFC 4648), written and read, the reading in a time that does not depend on the text | buf |
| `lib/cbor.al` | CBOR (RFC 8949), read where it is and written into buffers | buf |
| `lib/passkey.al` | passkeys: the server side of WebAuthn, the options for a page or an iOS app and the checks of their answers ([below](#passkeys)) | cbor, base64, json, x509, sha256, str |
| `lib/mail.al` | the header of a mail: its fields, unfolded, and the addresses in them (RFC 5322); the words of the results of checks | buf |
| `lib/spf.al`, `lib/dkim.al`, `lib/dmarc.al` | the checks of a mail's sender: SPF, DKIM signatures, DMARC and organizational domains | mail, dns, base64, x509, map |
| `lib/mailauth.al` | the three checks at once, and the field Authentication-Results | dmarc |
| `lib/quic.al` | QUIC version 1: connections over UDP with the handshake of TLS 1.3 and many streams, the client side and the server side | udp, tls, dns |
| `lib/sse.al` | server-sent events, read and written | buf |
| `lib/llmc.al` | a client of language models: OpenAI's chat completions and Anthropic's Messages API, answers as they are written, calls of tools | httpc, json, sse, vec, os, time |
| `lib/agent.al` | agents: a model that calls functions of the program until it has an answer; their memory | llmc |
| `lib/bot.al` | bots: an agent for every person, on a terminal, over HTTP and WebSocket, with a chat page | agent, http, ws, tls, map, spawn, lineedit |
| `lib/mlx.al` | arrays on Apple's GPU with MLX: operations, reductions, norms, and kernels of Metal Shading Language written in the program (macOS on Apple silicon; built by `tools/mlx/build.sh`, [below](#apples-gpu-mlx-and-metal)) | str, buf |
| `lib/cuda.al` | NVIDIA's GPUs with CUDA: memory, copies, modules of PTX and their kernels, launches in batches, events (Linux with NVIDIA's driver; the relay `tools/cuda`, [below](#nvidias-gpus-cuda)) | str, buf, host |
| `lib/kernels.al` | f32, bf16 and 8-bit vector kernels written as kernel functions (`kdot`, `kmatvec_q8`, `kmatmul_q8`, ...) ([kernels](kernels.md)) | |
| `lib/llm/` | language models on the CPU, on Apple's GPU with MLX (`--backend mlx`), and on NVIDIA's GPUs with CUDA (`--backend cuda`): Gemma 4, GLM-5, GLM-4.5, DeepSeek, Llama, Mistral, Qwen, Qwen 3.5, Muse Glimmer from their safetensors files, and Gemma 4 and Muse Glimmer from the GGUF files of llama.cpp (4 to 8 bits a weight); tokenizers, a chat, an OpenAI-compatible server ([below](#language-models)) | kernels, json, http, net, mlx, cuda |
| `lib/web.al` | the page of a web app (`--target=web`) | |
| `lib/ios.al` | the screen of an iOS app (`--target=ios`): native controls, lists, screens, alerts, a canvas; the app's life (a start in the background, remote notifications, background tasks, the network's changes) and its extensions | |

A file may be imported several times (by you and by another library); it
is read once. The functions of a library carry its name as a prefix
(`buf_`, `json_`, `net_`), and its globals start with `g_` and the prefix
(`g_net_step`): do not use these names in your program. The tests of the
libraries are `bash lib/tests/run.sh`, and `bash lib/tests/run.sh json
tls` runs those of the libraries named. [`lib/README.md`](../../lib/README.md)
is the map of every file of `lib/` by topic, also those that only other
libraries import: `lib/target.al` (the systems and processors by name,
`TARGET_LINUX`, for a library that differs between them; a program asks
`sys_os()`), `lib/graph/` (the parts of `lib/graph.al`) and
`lib/term_width.al`.

`lib/json.al`, `lib/sha1.al`, `lib/sha256.al`, `lib/sha512.al`,
`lib/blake2b.al`, `lib/base32.al` and `lib/totp.al` keep nothing between
calls (what a call needs is in the memory you give
it and on its stack), so several threads may parse and hash at once, each
with a tape or a state of its own; `lib/tests/threads_test.al` does that
on every processor. Most other libraries keep a little in globals (an
error text, tables made on first use): use them from one thread, or ask.

Contents: [Files, strings, clocks and the system](#files-strings-clocks-and-the-system) · [Buffers and text](#buffers-and-text) ·
[The terminal: a line with keys](#the-terminal-a-line-with-keys) ·
[Lists, maps and sets](#lists-maps-and-sets) · [JSON](#json) ·
[Networks](#networks) · [The HTTP client](#the-http-client) · [Mail](#mail) ·
[Reading a mailbox: IMAP](#reading-a-mailbox-imap) ·
[Serving mailboxes: IMAP](#serving-mailboxes-imap) ·
[Mailboxes on the disk: mbox, Maildir, MH](#mailboxes-on-the-disk-mbox-maildir-mh) ·
[A mail and its parts: MIME](#a-mail-and-its-parts-mime) ·
[A mail as a person reads it](#a-mail-as-a-person-reads-it) ·
[The checks of a mail's sender](#the-checks-of-a-mails-sender) ·
[Directories: LDAP](#directories-ldap) · [QUIC](#quic) ·
[Agents and bots](#agents-and-bots) ·
[An agent that reads mail](#an-agent-that-reads-mail) · [Processes](#processes) ·
[File systems in user space (FUSE)](#file-systems-in-user-space-fuse) ·
[The store: objects and names](#the-store-objects-and-names) ·
[Messages and graphs](#messages-and-graphs) ·
[Hashes and encryption](#hashes-and-encryption) ·
[One-time passwords](#one-time-passwords) · [TLS](#tls) ·
[Passkeys](#passkeys) ·
[Pages and apps](#pages-and-apps) · [Code in examples/](#code-in-examples) ·
[Pairings and BBS](#pairings-and-bbs) ·
[Zero-knowledge proofs](#zero-knowledge-proofs) ·
[Language models](#language-models) ·
[Apple's GPU: MLX and Metal](#apples-gpu-mlx-and-metal) ·
[NVIDIA's GPUs: CUDA](#nvidias-gpus-cuda) ·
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
| `os_create_new(path)`, `os_create_new_mode(path, mode)` | a new file to write only when there is none (-17 when there is) |
| `os_rename(from, to)`, `os_lock(fd, how)` | a new name in one step; a lock on the whole file (`OS_LOCK_SHARED`, `OS_LOCK_ALONE`, `OS_LOCK_NOWAIT`, `OS_UNLOCK`) |
| `os_mode(path)`, `os_fmode(fd)` | the nine bits of the permissions of a file (384 for 0600; a link is followed), or -2 when there is none: whether somebody widened those of a key or a password |
| `os_mkdir(path)`, `os_mkdir_mode(path, mode)`, `os_mkdirs(path)`, `os_rmdir(path)` | a directory (0755), one and every one on the way to it; an empty one taken away |
| `os_dir_open(path)`, `os_dir_next(d)`, `os_dir_close(d)` | the entries of a directory: `d.name` (a `[u8]`) and `d.kind` (`OS_KIND_DIR`, `OS_KIND_FILE`, `OS_KIND_LINK`, `OS_KIND_UNKNOWN`) after each `true`; `d.err` at the end |
| `os_stdin()`, `os_stdout()`, `os_stderr()`, `os_eprintln(s)`, `os_exit(status)` | the standard streams; a line on the standard error; the end |
| `os_ok(n)`, `os_again(n)` | no error; a descriptor that does not wait has nothing for now |
| `str_eq(a, b)` | equal (a `bool`); `str_len`, `str_cmp`, `str_at`, `str_cat` and `str_of_int` need no import ([builtins](builtins.md#for-programs)) |
| `str_from(bytes)`, `str_part(s, a, b)` | new strings, which `str_free(s)` gives back, as those of `str_cat`, `str_of_int` and `format` |
| `str_bytes(s)`, `str_starts(s, t)`, `str_ends(s, t)`, `str_find(s, t, from)` | the bytes as a `[u8]` without a copy; tests and search |
| `time_clock_ns()`, `time_now_ns()`, `time_now_s()` | a clock that never goes back; the time of day (UTC) |
| `time_zone_minutes(s)`, `time_text(s)`, `time_civil(days)`, `time_days(y, m, d)`, `time_weekday(days)` | the minutes that the device's place is ahead of UTC at the moment `s`, with summer time ([below](#the-time-of-a-place)); `"YYYY-MM-DD hh:mm:ss"`; the date of a day since 1970 and back; its day of the week (0 Sunday) |
| `sys_os()`, `sys_cpu()`, `sys_cpus()` | `SysMacos`, `SysLinux`, `SysFreebsd`, `SysWeb`; `SysAarch64`, `SysX86_64`, `SysWasm`; processors (the libraries compare the builtins with the constants of `lib/target.al` instead: `__target_os() == TARGET_LINUX`) |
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

### The time of a place

`time_zone_minutes(s)` gives the minutes that the place of the device is
ahead of UTC at the moment `s` (seconds since 1970): 540 in Tokyo, 60 or
120 in Berlin, -300 or -240 in New York. The time there is
`s + 60 * time_zone_minutes(s)`:

<!-- check: run env="TZ=Europe/Berlin" -->
```alang
import "lib/time.al"

fn main() {
    // Berlin goes to summer time at 01:00 UTC on 2026-03-29
    let change = time_days(2026, 3, 29) * 86400 + 3600
    for s in [change - 1, change] {
        let m = time_zone_minutes(s)
        let here = time_text(s + 60 * m)
        println(format("{m} {here}"))
    }
}
```

```output
60 2026-03-29 01:59:59
120 2026-03-29 03:00:00
```

The rules are those of the system: on macOS, iOS, Linux and FreeBSD the
file of the time zone database that `/etc/localtime` is (TZif, RFC 8536),
or the variable `TZ` of the environment when it is set, the name of a
zone (`Europe/Berlin`, read from `/usr/share/zoneinfo`) or a rule of POSIX
(`CET-1CEST,M3.5.0,M10.5.0/3`); in a browser those of the browser
(`web/alang.js` gives the program a file `/etc/localtime` made from
`Date`, from 1970 on). Without any of them the place is UTC. Offsets of
local mean time before about 1920, which have seconds, are cut to whole
minutes. `lib/tests/time_check.py` compares it with Python's `zoneinfo` in
twelve zones from 1900 to 2100, at every change from 1970 to 2037 and the
second before, and with rules of POSIX; as WebAssembly, with what `Date`
of deno says.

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
| `buf_format(b, "n = {n:>6}")` | add the text of `format` ([language](language.md#formatting)), with no string between; the compiler knows it, and `b` is a `*Buf` |
| `buf_ptr(b)`, `buf_len(b)`, `buf_view(b)` | the bytes, their number, a `[u8]` of them (valid until the buffer grows) |
| `buf_drop(b, n)`, `buf_cut(b, n)`, `buf_clear(b)` | drop the first `n` bytes, keep the first `n`, empty it |
| `buf_room(b, n)`, `buf_need(b, n)` | room for `n` more bytes, for a caller that writes them itself at `buf_ptr(b) + buf_len(b)` (a read from a socket) and then adds `n` to `b.len`: `buf_room` gives 0 without memory, or for a length that no buffer has (more than `BUF_MOST`, 2^47 bytes, in all), and then nothing may be written; `buf_need` ends the program with status 101 instead, as `make([T], n)` does |
| `buf_copy(d, s, n)`, `buf_cstr_len(s)` | copy bytes; the length of a C string |

Build output in a buffer and write it with one `os_write(os_stdout(),
buf_view(b))` (`lib/os.al`): that is faster than many `print` calls, and
the strings of `str_cat` need not be given back one by one.

<!-- check: run -->
```alang
import "lib/buf.al"
import "lib/os.al"

fn main() (r: i64) {
    let b = make(Buf)
    for i in 1..4 {
        let sq = i * i
        let ok = buf_format(b, "{i:>2} {sq:>3} {sq:#x}\n")
    }
    let n = os_write(os_stdout(), buf_view(b))
    buf_free(b)
    free(b)
    mut r = 0
}
```

```output
 1   1 0x1
 2   4 0x4
 3   9 0x9
```

## The terminal: a line with keys

`lib/lineedit.al` reads a line as a shell does: the person moves in it
with the arrows, takes words away, finds a line typed before, and sends
it with Enter. A program that asks questions on the terminal (a chat, a
prompt of its own) reads with it instead of `os_read`:

<!-- check: run stdin="hello\na line of text\n" -->
```alang
import "lib/lineedit.al"

fn main() (r: i64) {
    let ed = LineEdit::new()
    ed.complete("/quit")                    // Tab ends "/q"
    let go: bool = true
    while go {
        let got: i64 = ed.read("> ")
        if got == LINE_END {                // Ctrl-D, or the end of the input
            mut go = false
            if !ed.on_terminal() { println("") }
        } else if got == LINE_TEXT {        // Enter: the text is ed.text()
            let t: [u8] = ed.text()
            let lines: i64 = 1
            for c in t {
                if c == '\n' { mut lines = lines + 1 }
            }
            println(format("{} bytes in {} lines", t.len, lines))
        }                                   // LINE_STOP: Ctrl-C dropped the line
    }
    ed.free()
    mut r = 0
}
```

```output
> 5 bytes in 1 lines
> 14 bytes in 1 lines
>
```

`ed.read(prompt)` gives `LINE_TEXT` with the text in `ed.text()` (UTF-8,
without its line end, good until the next read), `LINE_STOP` when Ctrl-C
dropped the line (`ed.dropped_nothing()`: it was empty), and `LINE_END`
at Ctrl-D in an empty line or the end of the input. The keys:

| Key | |
|---|---|
| Left, Right, Ctrl-B, Ctrl-F | one character (a wide one, or a letter with its accents, is one) |
| Alt-Left, Alt-Right, Ctrl-Left, Ctrl-Right, Alt-B, Alt-F | one word |
| Home, End, Ctrl-A, Ctrl-E | the start and the end of the line; Alt-<, Alt->, Ctrl-Home, Ctrl-End those of the text |
| Up, Down, Ctrl-P, Ctrl-N | a row up or down in a text of several rows; from its first and last row, the lines read before |
| Ctrl-R | look for a line read before that holds what is typed next; Ctrl-R again an older one, Enter takes it, Ctrl-G or Esc gives it up |
| Backspace, Ctrl-H; Delete, Ctrl-D | the character before the cursor; the one under it |
| Ctrl-K, Ctrl-U | the rest of the line; its start |
| Ctrl-W, Alt-Backspace; Alt-D | the word before the cursor (up to a blank, up to a sign); the word after it |
| Ctrl-Y | what the last of these took away comes back |
| Ctrl-T | the two characters at the cursor change places |
| Ctrl-_, Ctrl-X Ctrl-U | the last change is undone |
| Tab | the rest of a word at the start of the line, of those given with `ed.complete(word)`; a second Tab lists them |
| Ctrl-L | an empty screen |
| Enter | the text is read |
| Alt-Enter, Ctrl-J, Enter behind a `\` at the end | a new line in the text (also Shift-Enter in a terminal that tells it apart) |
| Ctrl-C | the line is dropped: `LINE_STOP` |
| Ctrl-Z | the shell, until `fg` |

- A text of several lines. Besides the keys above, a text that is pasted
  keeps its lines (the terminal marks it: bracketed paste), and a text
  that starts with `"""` goes on over lines until a line ends with
  `"""`; the marks are not part of the text. Lines after the first start
  under the text of the first (`ed.set_more("... ")` puts something
  there). A text with more rows than the terminal has shows the rows
  around the cursor.
- Without a terminal (the input is a file or a pipe, or the output is,
  or `TERM` is `dumb`: `ed.on_terminal()` is false) `read` writes the
  prompt and takes the next line as it is, the last one also without its
  line end; the `"""` marks work there too. So the same program serves a
  person and a script.
- The lines read are kept for Up, Down and Ctrl-R, the last 1000.
  `ed.keep(path)` reads them from a file and adds every new one to it
  (one line each, a line feed in a text as `\n`; only its owner may read
  the file), so that they are there in the next run.
- While the program answers, the person may want to stop it.
  `ed.read_watch(prompt)` reads as `read` does, and when it gives a text,
  Ctrl-C is a key that `ed.stopped()` tells of, instead of the end of
  the program:

  ```
  let got: i64 = ed.read_watch("> ")
  if got == LINE_TEXT {
      while more_to_write() && !ed.stopped() { ... }     // Ctrl-C ends the loop
  }
  ...                         // the next read_watch goes on from there
  ed.unwatch()                // or: the terminal as it was (ed.free() does it too)
  ```

  Between the text and the next read the terminal stays with the editor,
  so no Ctrl-C falls between the two and ends the program; what is typed
  meanwhile is not shown and is in the next line. The program writes as
  ever. `ed.wait(fd, events, ms)` waits for a key, for a descriptor (1 to
  read, 4 to write; -1 for none) or for the time, for a loop that waits
  for a server. `ed.watch()` starts such a watch by itself. Call
  `ed.unwatch()` before the program ends or lets something else read the
  terminal.
- `line_help(fd)` writes the keys in a few lines, for a `/help`.

`lib/term.al` is the terminal below it: `term_on()` (the standard input
and output are a terminal that knows control sequences), `term_keys()`
(every key at once, not shown; Ctrl-C is the byte 3 and no signal) and
`term_lines()` (whole lines again), `term_mode()`, `term_size()` (`let
(cols, rows) = term_size()`), `term_ready(ms)` (a key came),
`term_suspend()` (what Ctrl-Z does), `term_width(code)` (the columns of a
character: 0 for a mark that goes with the one before it, 2 for the wide
characters of East Asia and most emoji, else 1) and `term_rune(text, i)`
(one character of UTF-8). A program that ends while the keys come one by
one leaves the terminal that way (`stty sane` mends it): call
`term_lines()`, or the editor's `unwatch` or `free`, on every way out
(`term_end()` right before an `os_exit` from any thread).
These two libraries make system calls of macOS, Linux and FreeBSD; there
is no terminal on the web.

## Lists, maps and sets

`Vec<T>` is a list of values of any type that grows, `Map<K, V>` a hash
map from keys to values, and `Set<T>` a set; they are generic structs
([language](language.md#generic-structs-and-enums)) with
[methods](language.md#methods), so a `Vec<Point>` holds `Point`s and
`m.get(k)` of a `Map<string, i64>` gives an `Option<i64>`. Each lives
behind an address: `Vec::new()`, `Map::new()` and `Set::new()` make an
empty one, and the type comes from the place it goes to, as for any
generic value.

```alang
import "lib/vec.al"
import "lib/map.al"

fn main() {
    let words: *Vec<string> = Vec::new()
    for w in ["to", "be", "or", "not", "to", "be"] { words.push(w) }
    let count: *Map<string, i64> = Map::new()
    for w in words.items() {
        count.put(w, count.get_or(w, 0) + 1)
    }
    for i in 0..count.len() {
        print(count.keys()[i])
        print(" ")
        println(count.values()[i])             // to 2, be 2, or 1, not 1
    }
    words.sort(|a: string, b: string| str_cmp(a, b) < 0)
    println(words.get(0))                      // be
    println(count.get("is").unwrap_or(0))      // 0
    words.free()
    count.free()
}
```

```output
to 2
be 2
or 1
not 1
be
0
```

| `lib/vec.al`: `v: *Vec<T>` | |
|---|---|
| `Vec::new()`, `Vec::from(xs)`, `v.free()` | an empty `Vec`, one with the values of the slice `xs`; give the memory back |
| `v.push(x)`, `v.append(xs)`, `v.insert(i, x)` | add at the end, add a slice, add at place `i` (0 to the length) |
| `v.pop()`, `v.last()`, `v.remove(i)` | the last value as an `Option<T>`, taken or left; take value `i` out |
| `v.get(i)`, `v.set(i, x)`, `v.len()`, `v.clear()` | value `i`; set it; the number of values; empty the list |
| `v.items()` | the values as a `[T]`, for `for x in` and for a function that takes a slice; it shares the memory of the `Vec` and is good until the next push |
| `v.sort(less)` | sort with `less(a, b)`, true when `a` goes first; equal values keep their order |
| `v.reserve(n)` | room for `n` more values |

| `lib/map.al`: `m: *Map<K, V>`, keys whole numbers, `bool` or strings | |
|---|---|
| `Map::new()`, `m.free()` | an empty `Map`; give the memory back |
| `m.put(k, v)` | `v` as the value of `k`; the value `k` had before, as an `Option<V>` |
| `m.get(k)`, `m.get_or(k, d)`, `m.has(k)` | the value as an `Option<V>`; the value or `d`; whether there is one |
| `m.remove(k)` | the value as an `Option<V>`, which leaves the map with `k` |
| `m.len()`, `m.keys()`, `m.values()`, `m.index(k)` | the number of entries; the keys and the values as slices, in the order they came; the place of `k` in them, or -1 |
| `m.clear()` | no entries, the room kept |

`lib/set.al` has `Set::new()`, `s.add(x)` (true when `x` is new),
`s.has(x)`, `s.remove(x)` (true when it was there), `s.len()`,
`s.items()` (a slice), `s.clear()` and `s.free()`.

- Keys are the same when `==` says so: strings by their bytes. The hash
  is `hash(k)` of the language ([builtins](builtins.md#for-programs)),
  the same in every run, so a run gives the same order and takes the same
  time every time. Keys that people you do not trust choose can make it
  slow.
- The entries of a map keep the order they came in. A remove moves the
  last entry into the place of the one that leaves, so after removes the
  order is no longer that of the puts.
- The slices of `items()`, `keys()` and `values()` are the memory of the
  collection: a change of one of their values is a change in the
  collection, and after the next push or put they may be stale.
- An index outside the list stops the program with the line in
  `lib/vec.al` and the numbers, as an index outside a slice does.
- In a `region { }` block, `Vec::new_in(region_arena())`,
  `Map::new_in(...)` and `Set::new_in(...)` make one whose memory comes
  from the region and goes back with it, as `make`'s does there
  ([language](language.md#regions)); the compiler keeps it inside the
  block.
- A collection is for one thread at a time.

## JSON

`json_parse(s, tape)` reads the text `s` (a `[u8]`) into `tape` (an
`[i64]` of `json_tape_words(s.len)` words): four words per value, in the
order of the text, nothing copied. Node 0 is the outermost value. The
result is the number of nodes, -1 when `s` is not JSON (`json_where(tape)`
is then where reading stopped), -2 when it nests deeper than 64.

| Call | |
|---|---|
| `json_kind(tape, n)` | `JSON_NULL`, `JSON_FALSE`, `JSON_TRUE`, `JSON_NUMBER`, `JSON_STRING`, `JSON_ARRAY` or `JSON_OBJECT` (the numbers 1 to 7), and 0 for a member that is not there |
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
| `net_wait(fd, events, ms)` | without coroutines: wait (poll, which holds the thread) up to `ms` until `fd` can be read (1) or written (4) |
| `net_wait_any(fds, events, ms)` | the same for the sockets of a `[i64]`: the place of the first that can, or -1 when the time ran out; one that ended counts, a -1 in `fds` is passed over |
| `net_peer(fd, a)`, `net_ip_text(a, out)` | the address of the other end; as text |
| `net_acl_new()`, `net_acl_add(acl, allow, "10.0.0.0/8,fd00::/8")`, `net_acl_allows(acl, a)` | access lists (`*NetAcl`) |

`lib/dns.al` turns a name into addresses: `dns_lookup(name, kind, out)`
puts the A records (as IPv4-mapped addresses) and then the AAAA records
of `name` into the `[NetIp]` `out` and gives how many (kind 4 or 6 asks
for one kind only; -1 no such name, -2 no answer, -3 not a name, and
`g_dns_err` in words). It asks the name servers of `/etc/resolv.conf`
over UDP, and over TCP for an answer that does not fit, follows CNAMEs,
and waits with poll (its `options timeout:` and `attempts:`), which holds
the thread: look names up before the coroutines that need them. The text
of an address is that address, `localhost` is 127.0.0.1 and ::1, and the
names of `/etc/hosts` come from there; search domains are not used, and
nothing is authenticated: TLS checks the server. On iOS, where an app has
no `/etc/resolv.conf`, `ios_resolve(name)` of `lib/ios.al` asks the
system.

The same servers give the other records that mail needs.
`dns_txt(name, out)` puts the TXT records of `name` into the `[[u8]]`
`out`, each with its strings joined, as new slices that
`dns_free_all(out, n)` gives back; `dns_mx(name, out)` puts its MX
records into a `[DnsMx]` (`pref` and `name`, the lowest preference first;
an empty name is the null MX, "."), given back with `dns_mx_free(out,
n)`; `dns_ptr(a, out)` gives the names of the address `a` (`*NetIp`),
which only its owner vouches for. Each answers in three ways that a
check of mail must tell apart: records (how many, at most as many as
`out` holds; `g_dns_count` is how many the answer had), none (0 when the
name has no record of that type, -1 when the name does not exist), and
no answer now (-2: no server answered, or each one failed); -3 is a
name that is not one. An answer too long for UDP comes again over TCP,
and nothing a lookup gives is more than `out` holds and its answer,
65,535 bytes. `dns_txt_with`, `dns_mx_with` and `dns_ptr_with` take a
configuration (`dns_conf()`, or `dns_conf_text(text)` of the text of a
`resolv.conf`) and the name as bytes.

<!-- check: compile -->
```alang
import "lib/dns.al"
import "lib/str.al"

fn main() (r: i64) {
    let texts: [[u8]] = make([[u8]], 16)
    let n: i64 = dns_txt("_dmarc.example.com", texts)
    if n < 0 {
        // -1, -2 or -3: g_dns_err says which
        __print_str(g_dns_err)
        println("")
    }
    for i in 0..n {
        __print_str(str_from(texts[i]))
        println("")
    }
    if n > 0 { dns_free_all(texts, n) }
    let mx: [DnsMx] = make([DnsMx], 16)
    let k: i64 = dns_mx("example.com", mx)
    for i in 0..k {
        print(mx[i].pref)
        print(" ")
        __print_str(str_from(mx[i].name))
        println("")
    }
    if k > 0 { dns_mx_free(mx, k) }
    mut r = 0
}
```

`lib/udp.al` has sockets for datagrams (UDP), which do not block either.
`udp_open(a, port)` gives a socket bound to the address `a` (the address
of `"0.0.0.0"` or `"::"` for every address of the machine) and the port,
or to a free port for 0; `udp_send(fd, a, port, data)` sends the bytes
as one datagram, and `let (n, port) = udp_recv(fd, buf, from)` takes one
with the address and the port of its sender (a negative `n` for which
`net_again` is 1 when none has come). A socket is for IPv4 or for IPv6,
as its address. `udp_connect(fd, a, port)` fixes the other end, after
which `net_send` and `net_recv` work on the socket; `udp_close(fd)`
closes it. A datagram that is longer than the buffer loses its end. It
works on macOS, Linux, FreeBSD and iOS, where an app's sockets have
rules of their own ([sockets in an app](hosts.md#sockets-in-an-app)).

<!-- check: run -->
```alang
import "lib/udp.al"
import "lib/str.al"

fn main() (r: i64) {
    let here: *NetIp = make(NetIp)
    let e: i64 = net_ip_parse(str_bytes("127.0.0.1"), here)
    let a: i64 = udp_open(here, 47431)          // one side
    let b: i64 = udp_open(here, 0)              // the other, at any port
    mut e = udp_send(b, here, 47431, str_bytes("hello"))
    let buf: [u8] = make([u8], 2048)
    let from: *NetIp = make(NetIp)
    let w: bool = net_wait(a, 1, 1000)
    let (n, port) = udp_recv(a, buf, from)
    println(str_from(buf[0..n]))
    // the answer goes to where the datagram came from
    mut e = udp_send(a, from, port, str_bytes("hello yourself"))
    mut w = net_wait(b, 1, 1000)
    let (k, p2) = udp_recv(b, buf, from)
    println(str_from(buf[0..k]))
    println(p2)
    mut r = udp_close(a) + udp_close(b)
}
```

```output
hello
hello yourself
47431
```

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
`Vary: Origin`) for a server that has checked it, as `lib/llm/serve.al`
does with its `--origin`. A server should also close connections whose request does
not come in time, as dfvmd does with `--read` and `lib/llm/serve.al`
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
`examples/net/notes_server.al` (a JSON API, files, and a WebSocket for
every page and app that listens), `lib/llm/serve.al` (OpenAI's chat
completions) and `dfvm/daemon/dfvmd.al`. For a server with many connections, start each
connection's coroutine with `spawn(q, c)` of `lib/spawn.al` instead of
`sched_spawn`, or the memory of finished coroutines stays.

## The HTTP client

`lib/httpc.al` is the client side of HTTP: HTTP/2 (RFC 9113) where the
server takes it (ALPN `h2`), else HTTP/1.1 with keep-alive. A client
(`hc_new(cfg, host, port)`, a `*Hc`; `cfg` 0 for plain TCP) is one
connection to one server, opened when a request waits and opened again
when the server ends it; `hc_protocols(c, 1)` or `2` takes one protocol
only. A request (`hc_request(c, method, path)`, a `*HcReq`) gets headers
in lower case (`hc_add`) and goes with its body (`hc_send(c, r, body)`);
its answer is `hc_status(r)`, `hc_get(r, name)`, `hc_headers(r)` and
`hc_body(r)` once `hc_done(r)`, or `hc_error(r)` (an error code of
HTTP/2, -1 the connection ended first, -2 no connection); `hc_free(c, r)`
gives it back, and `hc_end(c)` the client. An answer that comes in
pieces can be read while it comes: `hc_has_head(r)` says that the status
and the headers are there, and `hc_body(r)` grows until `hc_done(r)`
([server-sent events](#server-sent-events)). `hc_cancel(c, r)` gives a
request up (its stream is reset in HTTP/2; in HTTP/1.1 the connection
closes).

Many requests may wait at once: HTTP/2 sends them as streams on the
connection, as many as the server allows, within its windows; HTTP/1.1
one after the other. A program without coroutines waits with
`hc_wait(c, ms)`; a coroutine waits itself and calls `hc_step(c)`, which
goes on without waiting:

<!-- check: compile -->
```alang
import "lib/httpc.al"

coro push(c: *Hc, r: *HcReq) (out: stream<i32>) {
    while !hc_done(r) {
        if hc_fd(c) >= 0 {
            if hc_events(c) == 4 { let e: i64 = io_wait_write(hc_fd(c)) } else { let e: i64 = io_wait_read(hc_fd(c)) }
        }
        let e: i64 = hc_step(c)
    }
    yield i32(hc_status(r))
}

fn main() (r: i64) {
    let cfg: *TlsConfig = tls_config()
    let e: i64 = tls_config_system_roots(cfg)
    let c: *Hc = hc_new(cfg, "api.sandbox.push.apple.com", 443)
    let q: *HcReq = hc_request(c, "POST", "/3/device/0123456789abcdef")
    hc_add(q, "apns-topic", "com.example.app")
    hc_add(q, "apns-push-type", "background")
    mut e = hc_send(c, q, str_bytes("{\"aps\":{\"content-available\":1}}"))
    // without coroutines: while !hc_done(q) && hc_wait(c, 10000) { }
    let s: i64 = sched_new()
    sched_spawn(s, coro_new(push, c, q))
    sched_run(s)
    println(hc_status(q))                   // 403 without a token
    println(str_from(hc_body(q)))           // {"reason":"MissingProviderToken"}
    hc_free(c, q)
    mut r = 0
}
```

HTTP/2 brings its preface and SETTINGS (no push), headers in HPACK
(`lib/hpack.al`) both ways, flow control (windows of 1 MiB for a stream
and 16 MiB for the connection, given back as data comes; bodies sent
within the server's windows), PING (`hc_ping`, and the server's answered),
RST_STREAM (the request fails with its code; REFUSED_STREAM sends it
again) and GOAWAY (the requests the server did not take go on a new
connection). `lib/tests/httpc_check.py` checks it against the server of
deno (hyper) in both protocols; it has been tried with the servers of
Google, Cloudflare and Apple's push service.

## Mail

`lib/smtp.al` is SMTP (RFC 5321): a client that hands messages to a mail
server, and the server side that takes them in. Both work over plain
TCP, with STARTTLS (ports 587 and 25) and over TLS from the first byte
(port 465), with coroutines or without, and neither blocks.

A client (`smtp_new(cfg, host, port, mode)`, a `*Smtp`; mode
`SMTP_PLAIN`, `SMTP_STARTTLS` or `SMTP_TLS`) is one connection to one
server. `cfg` is a `*TlsConfig` whose roots the server's certificate is
checked against, with the name `host`. `smtp_auth(c, user, password)`
logs in (AUTH PLAIN or LOGIN), `smtp_oauth(c, user, token)` logs in
with a bearer token of OAuth 2.0, as Gmail and Microsoft 365 want it
(AUTH OAUTHBEARER of RFC 7628 where the server offers it, else XOAUTH2;
the token on the line of AUTH when that stays within the 512 bytes of
RFC 5321, else after the server's 334). A password or a token goes out
only when the connection has TLS, unless the mode is `SMTP_PLAIN`, and
its bytes are cleared when the client is given back. `smtp_hello(c,
name)` sets the name the client gives itself, and `smtp_mail(c, from, to,
text)` queues a message (a `*SmtpMsg`): `to` names the recipients with
commas between them, and `text` is the whole message, its header lines,
an empty line and the body. The library makes every line end in CR LF
and doubles a dot at the start of a line; the addresses of the envelope
are those given to `smtp_mail`, not those of the header lines.
`smtp_quit(c)` ends the session after the last message. A program without
coroutines then calls `smtp_wait(c, ms)` until `smtp_closed(c)`; a
coroutine waits for `smtp_fd(c)` as `smtp_events(c)` says (4 to write,
else to read) and calls `smtp_step(c)`.

Afterwards `smtp_ok(m)` says whether the server took the message,
`smtp_code(m)` is its last number (250, or 550 and the like;
`SMTP_E_ENDED` (-1) the connection ended, `SMTP_E_ADDRESS` (-2) an
address that cannot be one, `SMTP_E_REACH` (-3) the server cannot be
reached, `SMTP_E_LOGIN` (-4) no STARTTLS, no login this client can do, or
the login was refused, `SMTP_E_TOKEN` (-5) the server refused the token),
`smtp_text(m)` its words, `smtp_taken(m)` how many recipients it took,
and `g_smtp_err` why a failure happened. `smtp_free(c)` gives the client
and its messages back.

`smtp_last(c)` is the number of the last answer that the client read on
its connection, whatever it answered, and `smtp_last_text(c)` its words:
a connection that ended before the server said 354 to DATA sent nothing
of the message's text, and the message may be handed over again; one
that ended after it may have delivered it; 421 says that the server
ended the connection. `smtp_size(c)` is the most bytes of a message that
the server names in its answer to EHLO (SIZE), 0 where it names none.
Both are of the connection, 0 before it.

A token is refused when the server answers it with the JSON of RFC 7628
or of XOAUTH2 (which the client answers as the mechanism wants, and puts
in the text) or with 535: then the token has expired or was taken back,
and a new one may do. The program gets one (from its refresh token),
makes a new client with `smtp_oauth` and sends the messages again; a
second refusal is not the token's fault. Any other refusal (454 for now,
534 when the account wants a login in a browser) is `SMTP_E_LOGIN`, with
the server's answer in `smtp_text(m)`. Getting the token is the
program's: the steps of OAuth 2.0 are not in the library.

The server side takes one connection, a socket of `lib/net.al`:
`smtpd_open(fd, cfg, name, max)` (a `*Smtpd`; `cfg` a `*TlsConfig` with a
certificate for STARTTLS or 0, `max` the most bytes of a message).
`smtpd_step(s)` goes on as far as it can and says `SMTPD_MORE` (wait for
`smtpd_fd(s)` as `smtpd_events(s)` says), `SMTPD_MESSAGE` (a message is
in: `smtpd_from(s)`, `smtpd_rcpt_count(s)`, `smtpd_rcpt(s, i)`,
`smtpd_data(s)`, which the program answers with `smtpd_accept(s)` or
`smtpd_reject(s, code, text)`) or `SMTPD_CLOSED` (then `smtpd_close(s)`).
`smtpd_on_rcpt(s, f)` asks `f(address: string)` for every recipient (1
takes it, 0 refuses with 550); `smtpd_on_auth(s, f, required)` offers
AUTH once the connection has TLS and asks `f(user: string, password:
string)`; `smtpd_on_token(s, f, required)` offers AUTH OAUTHBEARER and
XOAUTH2 and asks `f(user: string, token: string)`, and a token that it
refuses gets the JSON of a refusal and then 535, as Gmail answers (a
server for the tests of a program that signs in by a token);
`smtpd_tls_now(s)` starts TLS before the greeting (port 465).

A server and a client in one program, over the loopback:

<!-- check: run -->
```alang
import "lib/smtp.al"

fn main() (r: i64) {
    let sfd: i64 = net_listen(net_ipv4("127.0.0.1"), 47425, 4)
    let c: *Smtp = smtp_new(0, "127.0.0.1", 47425, SMTP_PLAIN)
    let text: string = "From: Ann <ann@example.org>\nTo: bob@example.net\nSubject: Lunch\n\nAt one?\n"
    let m: *SmtpMsg = smtp_mail(c, "ann@example.org", "bob@example.net", str_bytes(text))
    smtp_quit(c)
    let s: *Smtpd = 0
    while !smtp_closed(c) {
        let w: bool = smtp_wait(c, 10)
        if s == 0 {
            let fd: i64 = net_accept(sfd)
            if fd >= 0 { mut s = smtpd_open(fd, 0, "mail.example.net", 1048576) }
        } else {
            let k: i64 = smtpd_step(s)
            if k == SMTPD_MESSAGE {
                print(str_from(smtpd_from(s)))
                print(" to ")
                print(str_from(smtpd_rcpt(s, 0)))
                print(": bytes ")
                println(smtpd_data(s).len)
                let e: i64 = smtpd_accept(s)
            }
        }
    }
    if smtp_ok(m) { print("taken, ") }
    println(smtp_code(m))
    let e: i64 = smtpd_close(s)
    smtp_free(c)
    mut r = net_close(sfd)
}
```

```output
ann@example.org to bob@example.net: bytes 77
taken, 250
```

Addresses with UTF-8 go both ways with SMTPUTF8 (RFC 6531): the client
asks for it when an address of the envelope has UTF-8, and fails such a
message (-2) at a server that does not offer it; the server offers it
and takes such addresses after `MAIL FROM:<...> SMTPUTF8`
(`smtpd_utf8(s)`). Its answers have the codes of RFC 3463
(ENHANCEDSTATUSCODES). Before a server delivers a message,
`smtpd_received(s, b)` writes the trace fields of RFC 5321 at the end of
the buffer `b`, `Return-Path` and `Received` (with the name the client
gave, its address from `smtpd_peer(s, b)`, ESMTP, ESMTPS with TLS, ESMTPA
after a login, "for" one recipient, and the date of `smtp_date(b, t)`).

Not there: sending to the MX records of a domain (the client goes to
the server it is given; `dns_mx` gives them), queues and retries, and
CHUNKING. `lib/tests/smtp_check.py` checks the server with Python's
`smtplib` and the client with a server in Python, in all three modes;
`examples/net/smtp_mail.al` is a program that sends a mail and one that
takes mail in, and `examples/mail/smtp_server.al` a server that delivers
into the mailboxes of the users of a directory.

### Reading a mailbox: IMAP

`lib/imap.al` is a client of IMAP (RFC 3501): it reads the mail of a
mailbox at a server, such as a person's account at a provider, and moves
it. `imap_new(cfg, host, port, mode)` gives an `*Imap` with the mode
`IMAP_TLS` (port 993, RFC 8314), `IMAP_STARTTLS` (143) or `IMAP_PLAIN`;
the server's certificate is checked against the roots of `cfg` and the
name `host`. Each call that asks the server something gives an
`*ImapCmd`; the commands go out one after another, and a program waits
for the one it needs with `imap_wait(c, ms)` (poll, which holds the
thread), or in a coroutine for `imap_fd(c)` as `imap_events(c)` says,
with `imap_step(c)` after each wait.

| Call | |
|---|---|
| `imap_login(c, user, password)`, `imap_oauth(c, user, token)` | log in: AUTHENTICATE PLAIN or LOGIN; OAUTHBEARER (RFC 7628) or XOAUTH2 for a token of OAuth 2.0; only over TLS unless the mode is `IMAP_PLAIN` |
| `imap_select(c, name)`, `imap_examine(c, name)` | open a mailbox (its name in UTF-8; modified UTF-7 on the wire); `imap_exists(c)`, `imap_uidvalidity(c)`, `imap_uidnext(c)` |
| `imap_search(c, "UNSEEN")` | UID SEARCH: `imap_uids(cmd)` |
| `imap_fetch(c, uid, max)` | the whole message, not marked read (`BODY.PEEK[]`), in pieces of `imap_piece(c, n)` (1 MiB): `imap_data`, `imap_size`, `imap_flags_of` |
| `imap_fetch_first(c, uid, n)` | the first `n` bytes of the message: a larger one is cut there, which is no failure (`imap_size` is the size of the whole); for a program that reads the text of a mail and leaves its files at the server |
| `imap_flags(c, uid, IMAP_ADD, "\Seen")` | UID STORE (`IMAP_REMOVE`, `IMAP_SET`) |
| `imap_move(c, uid, "Archive")` | UID MOVE, or COPY, `\Deleted` and UID EXPUNGE (or EXPUNGE) where the server has no MOVE |
| `imap_list(c, "", "*")` | the names of the mailboxes: `imap_list_count`, `imap_list_name` (UTF-8), `imap_list_flags` |
| `imap_idle(c)`, `imap_idle_done(c)` | IDLE (RFC 2177): news while it waits (`imap_news(c)`, `imap_exists(c)`); a command given ends it; sent again after 28 minutes (`imap_due(c)` is the most a wait may last) |
| `imap_command(c, text)`, `imap_noop(c)`, `imap_logout(c)` | any other command (its untagged lines in `imap_data`); NOOP; LOGOUT when nothing waits |

`imap_done(cmd)` says whether a command is done, `imap_status(cmd)`
how: `IMAP_OK`, `IMAP_NO`, `IMAP_BAD`, or -1 the connection ended, -2 an
argument that cannot be sent, -3 no connection, -4 no login this client
can do (or no TLS for a password), -5 a message larger than `max`, -6 no
such message; `imap_text(cmd)` is the server's text and `g_imap_err` why a
failure happened. A response of the server may have at most `imap_max(c,
n)` bytes (64 MiB and a little), a line without a literal 64 KiB. The
commands of a client and their answers stay until `imap_free(c)`; a
program that reads mail for days gives each one back with
`imap_forget(c, cmd)` when it has read its answer.

<!-- check: compile -->
```alang
import "lib/imap.al"

fn main() (r: i64) {
    let cfg: *TlsConfig = tls_config()
    let n: i64 = tls_config_system_roots(cfg)
    let c: *Imap = imap_new(cfg, "imap.example.com", 993, IMAP_TLS)
    let login: *ImapCmd = imap_login(c, "me@example.com", "app password")
    let sel: *ImapCmd = imap_examine(c, "INBOX")
    let s: *ImapCmd = imap_search(c, "UNSEEN")
    while !imap_done(s) && imap_wait(c, 10000) { }
    if !imap_ok(s) {
        println(format("search: {} {}", imap_status(s), str_from(imap_text(s))))
    }
    for uid in imap_uids(s) {
        let f: *ImapCmd = imap_fetch(c, uid, 50000000)
        while !imap_done(f) && imap_wait(c, 10000) { }
        println(format("{uid}: {} bytes", imap_data(f).len))
    }
    imap_logout(c)
    while !imap_closed(c) && imap_wait(c, 10000) { }
    imap_free(c)
    mut r = 0
}
```

The client has no time limit of its own: `imap_wait(c, ms)` waits that
long for the server and says whether the connection still stands, so the
loops above go on for as long as a server keeps a connection open and
says nothing. A program that must not wait forever counts the time of
its waits and gives the client back with `imap_free(c)` when a command
took too long, as `lib/mailagent.al` does (its `run`).

`lib/tests/imap_check.py` checks the client against a server of IMAP in
Python (which Python's `imaplib` checks first): the three modes, every
login, literals and LITERAL+, SEARCH, FETCH in pieces and whole and of
the first bytes alone, STORE, MOVE and its fallbacks, LIST in modified
UTF-7, IDLE, commands given together and given back, and servers that
are wrong; with `IMAP_WORLD=1` it also greets the servers of Gmail and
Outlook.

### Serving mailboxes: IMAP

`lib/imapd.al` is the server side of IMAP (RFC 3501), over the Maildirs of
`lib/mailbox.al` (below). It takes one connection as `smtpd` does, plain,
with STARTTLS or over TLS from the first byte, and never blocks:
`imapd_open(fd, cfg, name)` gives an `*Imapd` (`cfg` a `*TlsConfig` with a
certificate, or 0; with one a password is taken only over TLS, unless
`imapd_need_tls(s, false)`), `imapd_tls_now(s)` starts TLS before the
greeting (993). `imapd_step(s)` goes on as far as it can and says
`IMAPD_MORE` (wait for `imapd_fd(s)` as `imapd_events(s)` says, at most
`imapd_due(s)` milliseconds), `IMAPD_CLOSED` (then `imapd_close(s)`) or
`IMAPD_LOGIN`: a client gave a name and a password (`imapd_user(s)`,
`imapd_password(s)`), and the program checks them, with a file, a
directory of LDAP or anything else, and answers `imapd_allow(s, root)`
with the Maildir of the user, or `imapd_deny(s)`. With
`imapd_tokens(s, true)` a client may log in by a bearer token of OAuth
2.0 too (AUTHENTICATE OAUTHBEARER and XOAUTH2): the login comes the same
way, `imapd_by_token(s)` says so and `imapd_password(s)` is the token, and
`imapd_deny` sends the JSON of a refusal before its NO.

A user's mailboxes are that Maildir (INBOX) and its folders of Maildir++
("Sent" is the directory `.Sent`, "Lists.alang" `.Lists.alang`; the
delimiter of names is `.`; names are UTF-8 on the disk and modified UTF-7
on the wire). The flags are those of Maildir (`\Seen` S, `\Answered` R,
`\Flagged` F, `\Deleted` T, `\Draft` D); a message that a connection
finds in `new/` is `\Recent` for it. The UIDs are those of `maildir_sync`,
so several connections and other programs (the SMTP server that
delivers, a mail program on the files) may use a Maildir at once: what
they change is told at the next command, and every two seconds to a
client in IDLE.

The commands are those of IMAP4rev1 and of LITERAL+, SASL-IR, IDLE,
NAMESPACE, UNSELECT, UIDPLUS, MOVE, ID, ENABLE, CHILDREN and SPECIAL-USE
(Sent, Drafts, Trash, Junk and Archive by their names): FETCH with every
item (ENVELOPE, BODYSTRUCTURE, sections with part numbers, HEADER.FIELDS,
MIME, partial ones), each message with CR LF at the ends of its lines
whatever the file has; SEARCH with every key (texts in any case of ASCII,
as they are and with their encoded words and charsets decoded); STORE,
COPY, MOVE, EXPUNGE, APPEND, the mailboxes and subscriptions. A command is
at most 64 MiB with its literals (`imapd_max(s, n)`).

<!-- check: compile -->
```alang
import "lib/imapd.al"
import "lib/spawn.al"

coro conn(fd: i64) {
    let s = imapd_open(fd, 0, "mail.example.org")
    let go = true
    while go {
        let k = imapd_step(s)
        if k == IMAPD_LOGIN {
            if str_eq(str_from(imapd_password(s)), "secret") {
                imapd_allow(s, "/tmp/mail/ann")
            } else {
                imapd_deny(s)
            }
        } else if k == IMAPD_CLOSED {
            mut go = false
        } else if imapd_events(s) == 4 {
            io_wait_write(fd)
        } else {
            io_wait_read_for(fd, imapd_due(s))
        }
    }
    imapd_close(s)
}

coro listener(q: i64, sfd: i64) {
    while true {
        io_wait_read(sfd)
        let fd = net_accept(sfd)
        while fd >= 0 {
            spawn(q, coro_new(conn, fd))
            mut fd = net_accept(sfd)
        }
    }
}

fn main() (r: i64) {
    let sfd = net_listen(net_ipv4("127.0.0.1"), 1143, 64)
    let q = sched_new()
    sched_spawn(q, coro_new(listener, q, sfd))
    sched_run(q)
    mut r = 0
}
```

`lib/tests/imapd_check.py` checks it with Python's `imaplib`, with a
client of raw lines, ENVELOPE and BODYSTRUCTURE against Python's `email`,
IDLE while other connections and Python's `mailbox` change the Maildir,
and with the client of `lib/imap.al`; `examples/mail/imap_server.al` is a
server whose users log in with a bind to an LDAP server.

### Mailboxes on the disk: mbox, Maildir, MH

`lib/mailbox.al` keeps mail in files the way other programs on the same
files do it (mutt, Dovecot, procmail, nmh, Python's `mailbox`), so that
they can go on with them.

mbox is one file, a line `From SENDER DATE` in front of each message and
an empty line after it. A line of a message that starts with `From ` gets
a `>` in front, and how a reader takes it away again is the kind of the
file: `MBOX_RD` (mboxrd: every message comes back as it was), `MBOX_O`
(mboxo, Python's), `MBOX_CL` (mboxcl2: a field Content-Length, nothing
quoted) and `MBOX_MMDF` (MMDF: lines of four bytes 1 around each).
`mbox_append(path, kind, sender, t, msg)` adds a message under the lock
file `PATH.lock` and `flock`; `mbox_load(path, kind)` reads one
(`mbox_count`, `mbox_message(m, i, b)` with the quotes taken away,
`mbox_sender`, `mbox_time`); `mbox_save(path, m, keep)` writes it again
with the messages of `keep`.

Maildir is a directory with `tmp/`, `new/` and `cur/` and a file for each
message: `maildir_deliver(path, msg, flags)` writes it into `tmp/` under a
unique name (`SECONDS.MMICROSECONDSPPROCESSQCOUNT.HOST,S=SIZE,W=CRLFSIZE`)
and moves it into `new/`, or into `cur/` with flags, in one step.
`maildir_scan(path)` lists the messages in the order of their delivery,
`maildir_sync(path)` the same with their UIDs (`maildir_uid`), which stay
and grow as a server of IMAP needs them (the file `alang-uidlist`, under
`flock`). For message `i`: `maildir_name`, `maildir_flags`,
`maildir_read`, `maildir_vsize`, `maildir_time`, `maildir_is_new`,
`maildir_set_flags`, `maildir_add_flag`, `maildir_remove_flag`,
`maildir_keep` (to `cur/`), `maildir_remove`, `maildir_copy`. Folders are
those of Maildir++: `maildir_folder(root, "Sent")` is the path
`root/.Sent`, with `maildir_make_folder`, `maildir_folders`,
`maildir_rename_folder` and `maildir_remove_folder`. `maildir_clean(path)`
takes away files of `tmp/` older than 36 hours.

MH is a directory with a file for each message, named by its number:
`mh_add`, `mh_list`, `mh_read`, `mh_remove`, `mh_folders`, and the lists
of numbers of `.mh_sequences` (`mh_seq`, `mh_seq_add`, `mh_seq_remove`).

<!-- check: run -->
```alang
import "lib/mailbox.al"

fn main() (r: i64) {
    let box = "tmp-guide-maildir"
    maildir_make(box)
    let a = maildir_deliver(box, str_bytes("Subject: one\n\nFirst.\n"), "")
    let b = maildir_deliver(box, str_bytes("Subject: two\n\nSecond.\n"), "S")
    let md = maildir_sync(box)
    for i in 0..maildir_count(md) {
        println(format("uid {} flags '{}' new {} size {}", maildir_uid(md, i), str_from(maildir_flags(md, i)), maildir_is_new(md, i), maildir_vsize(md, i)))
    }
    maildir_add_flag(md, 0, 'F')
    println(str_from(maildir_flags(md, 0)))
    // the files go again: the messages, the list of UIDs, the directories
    for i in 0..maildir_count(md) { maildir_remove(md, i) }
    maildir_free(md)
    for f in ["alang-uidlist", "alang-uidlist.lock", "tmp", "new", "cur"] {
        let p = mb_join_str(box, f)
        os_remove(p)
        os_rmdir(p)
    }
    os_rmdir(box)
    mbox_append("tmp-guide.mbox", MBOX_RD, str_bytes("ann@example.org"), 0, str_bytes("Subject: hi\n\nFrom here on.\n"))
    let m = mbox_load("tmp-guide.mbox", MBOX_RD)
    let text = make(Buf)
    buf_init(text, 64)
    mbox_message(m, 0, text)
    print(str_from(mbox_sender(m, 0)))
    print(" ")
    println(mbox_time(m, 0))
    print(str_from(buf_view(text)))
    os_remove("tmp-guide.mbox")
    mut r = 0
}
```

```output
uid 1 flags '' new true size 24
uid 2 flags 'S' new false size 25
F
ann@example.org 0
Subject: hi

From here on.
```

`lib/tests/mailbox_check.py` checks every kind against Python's `mailbox`
module, both ways, with locks, UIDs, folders and sequences.

### A mail and its parts: MIME

`lib/mime.al` reads a mail into the tree of its parts and writes one;
`lib/charset.al` turns text in the character sets of mail into UTF-8.
Both work on every target, the web included.

`mime_parse(msg)` gives a `*MimeTree`: `t.parts[0..t.count]`, the message
first and every part after its parent (`p.parent`, `p.depth`,
`p.children`). A part has its fields (`p.head`, a `*MailHead` of
`lib/mail.al`), its body as it is in the message (`p.body`), its type in
lower case (`p.type`, `"text/plain"` when it has none), its `charset`,
the name of its file in UTF-8 (`filename`, from `filename` or `name`,
with the continuations, charsets and escapes of RFC 2231, and the encoded
words some programs put there), `encoding` (`MIME_7BIT`, `MIME_QP`,
`MIME_BASE64`, ...), `disposition` (`MIME_INLINE`, `MIME_ATTACHMENT`) and
`id`. A multipart is cut at its boundaries, a `message/rfc822` part has
the message in it as its child. `mime_body(t, i, b)` writes the bytes of
part `i` without base64 or quoted-printable into a buffer, and
`mime_text(t, i, b)` its text in UTF-8: both give how many bytes were not
right, and `mime_text` gives -1 (and nothing) for a charset it does not
know: it never guesses. `mime_field(h, "subject", b)` is a field unfolded
with its encoded words of RFC 2047 decoded (words of one charset next to
each other joined first, as a character may be split between them; in
ISO-2022-JP, where each word goes back to ASCII at its end and the next
one leaves ASCII again, that step back is left out where two words meet,
as two such steps in a row would read as an error, and so it is for the
pieces of a parameter of RFC 2231);
`mime_words(b, text)` does that for any text, `mime_names(b, value)` for
the display names of an address list. What a message can make it do is
bounded: `mime_parse_with(msg, parts, depth)` (1000 parts and 20 deep for
`mime_parse`); what lies beyond is counted in `t.bad`.

`charset_find(label)` gives the encoding of a label (any case, white
space around it), or -1; `charset_decode(cs, bytes, b)` writes the text
in UTF-8 and gives how many errors became U+FFFD. The encodings and their
labels are those of the [Encoding Standard](https://encoding.spec.whatwg.org/)
of WHATWG, which browsers and the mail programs built on them follow:
UTF-8 (checked), UTF-16; ISO-8859-2 to -16, windows-874 and windows-1250
to -1258, KOI8-R and KOI8-U, IBM866, macintosh; gb18030 (also for GBK
and GB2312), Big5 with HKSCS, EUC-JP, ISO-2022-JP, Shift_JIS (Windows-31J)
and EUC-KR (UHC). As there, ISO-8859-1 and US-ASCII are windows-1252, and
a part without a charset is read so. The tables are in
`lib/charset_tables.al`, written by `lib/tests/charset_gen.js` from the
decoders of deno.

<!-- check: run -->
```alang
import "lib/mime.al"
import "lib/str.al"

fn main() (r: i64) {
    let msg: string = "From: =?ISO-2022-JP?B?GyRCOzNFRBsoQg==?= <yamada@example.jp>\r\nSubject: =?UTF-8?B?5pel5pys6Kqe?= report\r\nContent-Type: multipart/mixed; boundary=b\r\n\r\n--b\r\nContent-Type: text/plain; charset=iso-8859-1\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\nCaf=E9 at noon\r\n--b\r\nContent-Type: application/pdf\r\nContent-Disposition: attachment; filename*=utf-8''%E5%A0%B1%E5%91%8A.pdf\r\nContent-Transfer-Encoding: base64\r\n\r\nJVBERi0xLjQ=\r\n--b--\r\n"
    let t: *MimeTree = mime_parse(str_bytes(msg))
    let b = make(Buf)
    let e: i64 = mime_field(t.parts[0].head, "subject", b)
    println(str_from(buf_view(b)))
    mut e = buf_clear(b)
    mut e = mime_names(b, t.parts[0].head.fields[0].value)
    print(str_from(buf_view(b)))
    for i in 1..t.count {
        let p: *MimePart = &t.parts[i]
        mut e = buf_clear(b)
        if str_eq(str_from(p.type), "text/plain") {
            mut e = mime_text(t, i, b)
            println(str_from(buf_view(b)))
        } else {
            mut e = mime_body(t, i, b)
            println(format("{}: {} ({} bytes)", str_from(p.type), str_from(p.filename), b.len))
        }
    }
    mime_free(t)
    mut r = 0
}
```

```output
日本語 report
山田
Café at noon
application/pdf: 報告.pdf (8 bytes)
```

To write one, `mime_new()` gives a `*MimeOut`; `mime_set(w, "Subject",
text)` sets a field (its text in encoded words of UTF-8 where it is not
ASCII, lines folded at 78), `mime_set_addrs(w, "To", addrs, n)` one of
addresses (`MailAddr`s, their names encoded where they need it);
`mime_add_text(w, "plain", text)`, `mime_add_alt(w, plain, html)`,
`mime_add_file(w, "application/pdf", name, bytes)` and `mime_add_inline`
add parts (text as 7bit or quoted-printable, files as base64, names of
files as RFC 2231 has them); `mime_write(w, "example.org", b)` writes the
message with `Date`, `Message-ID` (random, at that domain) and
`MIME-Version` unless they were set, a `multipart/mixed` for more than one
part, every line in CR LF. `mime_date(b, seconds)` is the date of RFC
5322 alone.

`lib/tests/charset_check.js` checks every label, byte, pair of bytes and
pointer of the encodings against the decoders of deno (181,566 checks),
and `lib/tests/mime_check.py` the trees, bodies, texts, names, fields
and parameters against Python's `email` package, messages that
`lib/mime.al` writes read back by Python, the bounds, and damaged
messages; both also as WebAssembly.

### A mail as a person reads it

`lib/mailtext.al` makes of a message what a person sees of it, for a
program that shows a mail in a few lines or hands it to a language model
([an agent that reads mail](#an-agent-that-reads-mail)).
`mailtext_read(msg, max)` gives a `*MailText` (`mailtext_free(m)` gives
it back); `msg` is the message or only its start, as `imap_fetch_first`
gives it.

| Field | |
|---|---|
| `m.from`, `m.to`, `m.cc`, `m.reply_to`, `m.subject`, `m.date` | the fields, decoded, each one line of UTF-8 (`""` for one that is not there) |
| `m.addr` | the address of the sender, in lower case |
| `m.id`, `m.parent`, `m.thread` | the Message-ID without its `< >`, that of the mail it answers (In-Reply-To), and that of the mail its conversation began with (the first of References, else `parent`, else `id`) |
| `m.time`, `m.zone` | Date in seconds since 1970 (-1 when it cannot be read), and its zone in seconds east of UTC |
| `m.text`, `m.kind`, `m.cut` | what the sender wrote, at most `max` bytes of it; where it is from: `MAILTEXT_PLAIN` (plain text alone), `MAILTEXT_HTML` (a page among it), `MAILTEXT_NONE`; how many bytes were left out at its end |
| `m.quote`, `m.quoted` | the earlier mails that it quotes, which are not in `text`; how many lines they were |
| `m.files`, `m.nfiles` | the attachments, a line for each: `report.pdf (application/pdf)`; a mail on the mail by its subject: `Invoice 42 (message/rfc822)` |
| `m.forward`, `m.automatic` | the subject says that it passes a mail on (Fwd:); it comes from a mailing list or a machine (List-Id, List-Unsubscribe, Precedence, Auto-Submitted) |

- The text is made part by part, as a mail program shows a mail: the
  parts of a `multipart` one after the other with an empty line between
  them (a text, a picture, more text: both texts; a page with the line
  that a mailing list puts under it: both); of a `multipart/alternative`
  one part, the first of plain text that says something, else the last
  that says something; of a `multipart/related` its root (the part that
  its `start` names, else the first), a part of `text/html` as
  `mailtext_html` reads it. Attachments are no text, and neither is a
  mail that hangs on the mail (`message/rfc822`): it is a file, listed by
  its subject, and what is in it is not listed. Each text is UTF-8 from
  the charset of its part; a part that names none, or one that is not
  known, is taken as UTF-8 when its bytes are that, else as
  windows-1252.
- Lines end with LF; white space at the ends of lines, more than one
  empty line between two, and characters that cannot be seen or that
  steer the program which shows them (control characters, the marks that
  turn the direction of text, spaces without width) are left out, in the
  text and in the fields. What a program prints of a mail cannot change
  the terminal it prints on.
- `mailtext_html(b, html)` is the text of a page: its tags taken away,
  the ends of its blocks as ends of lines, character references read
  (the names of HTML 4, and numbers), white space as one space outside
  of `<pre>`, list items with `- `, the lines of a `<blockquote>` with
  `> `, and the address of a link behind its text when it is a short one
  of http or https and not the text itself. What is in `<script>`,
  `<style>`, `<title>` and comments is left out.
- What a mail quotes: the lines that begin with `>` and the line that
  introduces them ("On ..., Bob wrote:"), everything from a line
  `-----Original Message-----` on, and everything from the fields of the
  mail that is answered (`From:`, `Sent:`, `Subject:`; also in German,
  French, Spanish, Italian, Dutch and Japanese). A signature (from a
  line `-- ` on) goes to neither `text` nor `quote`. A mail that passes
  another on keeps all of it, and so does one that would have nothing
  left. `mailtext_unquote(text, body, quote)` does that for any text.
- `mailtext_date(value)` reads the Date of RFC 5322 (two results: the
  time and the zone), also without the day of the week or the seconds,
  with a year of two digits, with the name of a zone, with comments, and
  as `asctime` writes it. `mailtext_day("2026-12-24")` is a day as days
  since 1970 (-1 for what is none), `mailtext_put_day(b, days)` writes
  one, `mailtext_weekday(days)` is its name, `mailtext_day_of(t, zone)`
  the day that a clock in a zone shows, `mailtext_put_time(b, t, zone)`
  writes `2026-12-24 10:05`.
- `mailtext_subject_key(b, subject)` is a subject without its `Re:` and
  `Fwd:` (also `AW:`, `WG:`, `Re[2]:` and their like), in lower case: the
  same for every mail of a conversation.

<!-- check: run -->
```alang
import "lib/mailtext.al"

fn main() (r: i64) {
    let msg: string = "From: Bob =?UTF-8?Q?M=C3=BCller?= <Bob@Example.org>\r\nSubject: Re: Lunch\r\nDate: Thu, 24 Dec 2026 10:05:00 +0900\r\nMessage-ID: <b2@example.org>\r\nReferences: <a1@example.org>\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<p>Fine, <b>one o'clock</b> at <a href=\"https://cafe.example/\">the caf&eacute;</a>.</p><blockquote>At one?</blockquote><script>track()</script>\r\n"
    let m: *MailText = mailtext_read(str_bytes(msg), 4000)
    println(m.from)
    println(m.addr)
    println(m.thread)
    println(m.text)
    println(m.quote)
    let b = make(Buf)
    mailtext_put_time(b, m.time, m.zone)
    buf_byte(b, ' ')
    buf_str(b, mailtext_weekday(mailtext_day_of(m.time, m.zone)))
    println(str_from(buf_view(b)))
    mailtext_free(m)
    mut r = 0
}
```

```output
Bob Müller <Bob@Example.org>
bob@example.org
a1@example.org
Fine, one o'clock at the café <https://cafe.example/>.
At one?
2026-12-24 10:05 Thursday
```

`lib/tests/mailtext_check.py` checks the dates against Python's
`email.utils` (also the old forms, and dates that are none), the fields
and texts of messages that Python's `email` package writes (encoded
words, the charsets of Japan and others, base64 and quoted-printable,
mails of every build), pages of HTML against what a person reads there,
the ways the mail programs quote, the bounds, and mails cut and damaged
at random.

### The checks of a mail's sender

A server that takes in the mail of its domain is its border: it checks
who sent each message. `lib/mailauth.al` makes the three checks of the
mail of today and writes their results as the field that a mail program
reads:

| Check | File | What it asks |
|---|---|---|
| SPF (RFC 7208) | `lib/spf.al` | may the client's address send for the domain of MAIL FROM (or of HELO, for a bounce)? |
| DKIM (RFC 6376, 8301, 8463) | `lib/dkim.al` | did the domain d= of each signature sign these bytes? `rsa-sha256` and `ed25519-sha256`; and the signature of a mail that goes out |
| DMARC (RFC 7489) | `lib/dmarc.al` | did SPF or DKIM pass for a domain aligned with that of From, and what does that domain ask for a message that fails? |

`mailauth_check(c, psl, msg, ip, helo, mail_from, receiver, max)` takes
the configuration of DNS (`dns_conf()`), the list of public suffixes
(`dmarc_psl_file(path)` of
[public_suffix_list.dat](https://publicsuffix.org/list/), or 0), the
whole message, the client's address (`net_peer`), the name it gave in
HELO, the sender of the envelope (`smtpd_from`), the name of this server
(for `%{r}` of SPF) and the most DKIM signatures to check, and gives a
`*MailAuth`: `a.spf` (a `SpfResult`: `result`, `domain`, `why`, `exp`),
`a.dkim[0..a.dkim_count]` (`DkimResult`s: `result`, `domain`,
`selector`, `auid`, `why`, `bits`, `testing`) and `a.dmarc` (a
`DmarcResult`: `result`, `from`, `org`, `policy`, `pct`, `spf_aligned`,
`dkim_aligned`). The results are the words of RFC 8601 as constants of
`lib/mail.al`: `AUTH_NONE`, `AUTH_PASS`, `AUTH_FAIL`, `AUTH_SOFTFAIL`,
`AUTH_NEUTRAL`, `AUTH_POLICY`, `AUTH_TEMPERROR` (no answer from DNS now:
try again later; an SMTP server answers 451) and `AUTH_PERMERROR` (a
record or a signature that is not right). `auth_word(r)` is the word,
`dmarc_disposition(&a.dmarc)` what to do with the message (`DMARC_NONE`,
`DMARC_QUARANTINE` or `DMARC_REJECT`, after `pct=`), and
`mailauth_field(a, authserv_id, b)` writes the field
`Authentication-Results` into a buffer, with every value from the
message as a token or a quoted string:

```text
Authentication-Results: mx.example.org;
	spf=pass smtp.mailfrom=example.com;
	dkim=pass header.d=example.com header.s=sel header.b=F45dVWDfMbQD;
	dmarc=pass (p=reject) header.from=example.com
```

Put it in front of the message after `mailauth_strip(msg, authserv_id,
b)` took out the fields of that name that claim to come from this server.
Each check also works alone: `spf_check(c, ip, helo, mail_from,
receiver, res)`, `dkim_verify(c, msg, res)` (as many signatures as the
slice `res` holds; 0 is a message without one), `dmarc_check(c, psl,
msg, spf, dkim, n, res)`.

What the checks do, and what they leave to you:

- **SPF**: every mechanism, modifier and macro of RFC 7208 (with the
  explanation of `exp=` for a fail), and its limits: 10 terms that ask
  DNS, 10 MX records, 10 names of PTR, 2 lookups that find nothing; a
  record or a term that is not right is a permerror.
- **DKIM**: every tag (`l=`, `t=`, `x=`, `h=`, `i=`, `z=` passed over),
  both canonical forms, keys as SubjectPublicKeyInfo or RSAPublicKey,
  revoked keys, the flags `t=y` (`res.testing`, which you weigh) and
  `t=s`; an RSA key below 1024 bits is `policy`, `rsa-sha1` a permerror
  (RFC 8301). Lines that end in LF alone are taken as CR LF. A signature
  says that d= signed these bytes, not who wrote them: that is what
  DMARC asks.
- **DMARC**: one From field whose addresses have one domain, else a
  permerror; the record of `_dmarc` and that domain, else of its
  organizational domain (with `sp=`); `adkim=` and `aspf=`. The
  organizational domain (`dmarc_org(psl, name, b)`) comes from the list
  of public suffixes, with its wildcards and exceptions; without a list
  it is the last two labels of a name, which is wrong under suffixes
  such as `co.uk`. Reports (`rua=`, `ruf=`) are not sent.
- Every length is checked: the header, the tags, the records and the
  keys are what anybody sends. The work one message can cause is bounded
  by `max` signatures and the limits of SPF; the lookups hold the thread
  (as `lib/dns.al` does), so a server of many connections checks beside
  its coroutines.

`lib/mail.al` is what they read a message with, and serves other
programs too: `mail_head(msg, max)` gives the fields (`name`, `value` and
`raw`, views into the message) and where the body starts;
`mail_find(h, "from", 0)` the place of a field; `mail_unfold(b, value)`
its value on one line; `mail_addrs(value, out)` the addresses of From,
To or Cc (`name`, `local`, `domain`, `group`; groups, comments, quoted
strings, routes and domain literals as RFC 5322 has them, -1 for text
that is no address list), which `mail_addr_put(b, &a)` writes back.
`lib/base64.al` is base64 (`b64_put`, `b64_get`, `b64_into`), which takes
folds and spaces in what it reads.

<!-- check: run -->
```alang
import "lib/mail.al"
import "lib/base64.al"
import "lib/str.al"

fn main() (r: i64) {
    let msg: string = "From: \"Lee, Ann\" <ann@Example.ORG> (work)\r\nTo: team: bob@example.net, carl@example.net;\r\nSubject: Lunch\r\n\r\nAt one?\r\n"
    let h: *MailHead = mail_head(str_bytes(msg), 100)
    let addrs: [MailAddr] = make([MailAddr], 8)
    for name in ["from", "to"] {
        let i: i64 = mail_find(h, name, 0)
        let n: i64 = mail_addrs(h.fields[i].value, addrs)
        for k in 0..n {
            println(format("{name}: {} at {} in group {}", str_from(addrs[k].local), str_from(addrs[k].domain), addrs[k].group))
        }
        mail_addrs_free(addrs, n)
    }
    let b = make(Buf)
    let e: i64 = b64_put(b, str_bytes("At one?"))
    println(str_from(buf_view(b)))
    mail_head_free(h)
    mut r = 0
}
```

```output
from: ann at Example.ORG in group 0
to: bob at example.net in group 1
to: carl at example.net in group 1
QXQgb25lPw==
```

A server that sends for its own domain signs what goes out: `dkim_signer(pem,
"example.com", "sel")` reads its private key from PEM (RSA of 1024 bits
or more, as PKCS #8 or PKCS #1, or Ed25519 as PKCS #8; 0 and `g_dkim_err`
when it cannot), and `dkim_sign(k, msg, DKIM_FIELDS, now, b)` writes the
field `DKIM-Signature` (relaxed/relaxed, `t=`, `bh=`, `h=` the fields of
the list that the message has, From once more, in lines of 78) into a
buffer: the message that goes out is that field, then the message. Its
key is published as the TXT record of `sel._domainkey.example.com`
(`v=DKIM1; k=rsa; p=` and the SubjectPublicKeyInfo in base64, or
`k=ed25519; p=` and the 32 bytes); `dkim_signer_free(k)` wipes the key.
The key is marked secret, and the compiler checks that the time of a
signature does not depend on it: `rsa_sign_pkcs1(n, e, d, 256, digest,
sig)` of `lib/rsa.al` takes the power modulo n in windows of 4 bits, with
each multiple chosen with masks and products of Montgomery that end with
a masked subtraction, and checks the signature with the public key before
it gives it (16.8 ms for 2048 bits and 133 ms for 4096 on an Apple M5
Max, 42 ms and 317 ms on Linux x86-64, Zen 3). `rsa_key_pem(pem, key)` reads a key into an `RsaKey` (`n`, `e`, `d`,
`k`) for other uses; making keys is left to another tool (`openssl genpkey
-algorithm RSA -pkeyopt rsa_keygen_bits:2048`).

<!-- check: compile -->
```alang
import "lib/dkim.al"
import "lib/os.al"
import "lib/time.al"

fn main(args: [string]) (r: i64) {
    let pem: [u8] = os_read_file("dkim-private.pem")
    let k: *DkimSigner = dkim_signer(pem, "example.com", "sel")
    if k == 0 {
        println(g_dkim_err)
        mut r = 1
        return
    }
    let msg: [u8] = os_read_file("message.eml")
    let b = make(Buf)
    let e: i64 = dkim_sign(k, msg, DKIM_FIELDS, time_now_s(), b)
    if public(e) == 0 {
        let x: i64 = buf_add(b, msg)
        // b is the signed message, ready for smtp_mail
    }
    dkim_signer_free(k)
    mut r = 0
}
```

`lib/tests/mailauth_check.py` checks them with name servers in Python:
DKIM against messages that a second implementation in Python signs (RSA
by the openssl command, Ed25519 by `ed25519_ref.py`), changed in every
way that must fail and in the ways that relaxed forms let pass; SPF
against records of every mechanism and limit, and its macros against the
examples of RFC 7208, section 7.4; DMARC with records of every kind and a
list of public suffixes; the field; RSA signatures against those of the
openssl command (1024 to 4096 bits, SHA-256, -384 and -512, PKCS #8 and
PKCS #1); signatures of DKIM made here, checked by the second
implementation and by `lib/dkim.al`; and messages damaged at random.

## Directories: LDAP

`lib/ldap.al` speaks LDAP, version 3 (RFC 4511), the protocol of the
directories that keep users, their addresses and their passwords: a
client, the server side, search filters (RFC 4515), entries and LDIF (RFC
2849), and a directory in memory that answers by itself.

The client is `ldap_new(cfg, host, port, mode)` (`LDAP_TLS` for ldaps,
636; `LDAP_STARTTLS`, 389; `LDAP_PLAIN`), and works as the clients of
SMTP and IMAP: each call gives an `*LdapOp`, they go out one after the
other, and the program waits with `ldap_wait(c, ms)` or in a coroutine for
`ldap_fd(c)` as `ldap_events(c)` says, with `ldap_step(c)`.

| Call | |
|---|---|
| `ldap_bind(c, dn, password)` | a simple bind (`""` and `""`: anonymous); a password only over TLS unless the mode is `LDAP_PLAIN` |
| `ldap_search(c, base, scope, filter, attrs)` | `LDAP_BASE`, `LDAP_ONE`, `LDAP_SUB`; `attrs` names with blanks or commas between them, `""` all; `ldap_count(op)`, `ldap_entry(op, i)`, `ldap_ref(op, i)` |
| `ldap_compare(c, dn, attr, value)` | `LDAP_COMPARE_TRUE` or `LDAP_COMPARE_FALSE` |
| `ldap_add(c, entry)`, `ldap_modify(c, dn, mods)`, `ldap_delete(c, dn)`, `ldap_rename(c, dn, newrdn, deleteold, newsuperior)` | changes: `ldap_mods_new()` and `ldap_mod(m, LDAP_MOD_ADD, attr, value)` (`LDAP_MOD_DELETE`, `LDAP_MOD_REPLACE`) |
| `ldap_whoami(c)`, `ldap_extended(c, oid, value)` | "Who am I?" (RFC 4532: `ldap_value(op)` is `dn:...`), another extended operation |
| `ldap_limits(c, size, secs)`, `ldap_unbind(c)`, `ldap_free(c)` | the limits that searches ask for; the end |

`ldap_status(op)` is the result code of the server (`LDAP_SUCCESS`,
`LDAP_INVALID_CREDENTIALS`, `LDAP_NO_SUCH_OBJECT`, ...), or below 0: -1 the
connection ended, -2 a filter that is not right, -3 no connection, -4 no
TLS; `ldap_text(op)` the server's message. An entry (`*LdapEntry`) has its
`dn` and attributes: `ldap_entry_first(e, "mail")`,
`ldap_entry_count(e, name)`, `ldap_entry_value(e, name, k)`, and
`ldap_entry_new(dn)`, `ldap_entry_str(e, name, value)` to make one.

The server side takes one connection, as `smtpd` and `imapd` do:
`ldapd_open(fd, cfg)`, `ldapd_tls_now(s)`, `ldapd_step(s)`. The library
answers anonymous binds, StartTLS, "Who am I?", Unbind and Abandon itself,
refuses a password before TLS (with a certificate) and critical controls
it does not know; every other request comes to the program as
`LDAPD_REQUEST` (`ldapd_op`, `ldapd_dn`, `ldapd_password`, `ldapd_scope`,
`ldapd_filter`, ...), which sends entries with `ldapd_send(s, e)` (only the
attributes that the search asked for, and never `userPassword`) and ends
with `ldapd_done(s, code, text)`. `ldap_dir_answer(dir, s)` answers it
from an `*LdapDir`, a directory in memory: `ldap_dir_load(path)` reads an
LDIF file; binds check `userPassword` as it is or as `{SHA256}`,
`{SSHA256}`, `{SHA512}`, `{SSHA512}` or `{ARGON2}` (`ldap_password_hash`
makes `{SSHA256}` ones); `ldap_dir_admin(dir, dn, password)` names who may
change it, and `ldap_dir_save(dir, path)` writes it back.
`ldap_dir_search(dir, base, scope, filter)` finds entries without a
connection.

Filters: `ldap_filter(b, text)` writes the BER of a filter
(`(&(objectClass=person)(mail=a*))`; the outer parentheses may be left
out, `\XX` in values), `ldap_filter_text(b, f, 0)` its text again,
`ldap_match(e, f)` tests an entry. LDIF: `ldap_ldif_parse(text)` and
`ldap_ldif_put(b, e)`.

<!-- check: run -->
```alang
import "lib/ldap.al"

fn main() (r: i64) {
    let ldif = "dn: dc=example,dc=org\nobjectClass: domain\ndc: example\n\ndn: uid=ann,dc=example,dc=org\nobjectClass: person\nuid: ann\ncn: Ann Example\nmail: ann@example.org\n\ndn: uid=bob,dc=example,dc=org\nobjectClass: person\nuid: bob\ncn: Bob Builder\nmail: bob@example.net\n"
    let dir = ldap_dir_ldif(str_bytes(ldif))
    let f = make(Buf)
    buf_init(f, 64)
    ldap_filter(f, str_bytes("(&(objectClass=person)(mail=*@example.org))"))
    let found = ldap_dir_search(dir, str_bytes("dc=example,dc=org"), LDAP_SUB, buf_view(f))
    for i in found.items() {
        let e = dir.entries.get(i)
        println(format("{}: {}", str_from(e.dn), str_from(ldap_entry_first(e, "cn"))))
    }
    let out = make(Buf)
    buf_init(out, 256)
    ldap_ldif_put(out, dir.entries.get(2))
    print(str_from(buf_view(out)))
    mut r = 0
}
```

```output
uid=ann,dc=example,dc=org: Ann Example
dn: uid=bob,dc=example,dc=org
objectClass: person
uid: bob
cn: Bob Builder
mail: bob@example.net

```

<!-- check: compile -->
```alang
import "lib/ldap.al"

fn main() (r: i64) {
    let cfg: *TlsConfig = tls_config()
    let n: i64 = tls_config_system_roots(cfg)
    let c: *Ldap = ldap_new(cfg, "ldap.example.org", 389, LDAP_STARTTLS)
    let b: *LdapOp = ldap_bind(c, "uid=ann,ou=people,dc=example,dc=org", "secret")
    let s: *LdapOp = ldap_search(c, "dc=example,dc=org", LDAP_SUB, "(mail=bob@example.org)", "cn mail")
    ldap_unbind(c)
    while !ldap_closed(c) && ldap_wait(c, 10000) { }
    if !ldap_ok(b) { println(format("bind: {}", ldap_status(b))) }
    for i in 0..ldap_count(s) {
        let e: *LdapEntry = ldap_entry(s, i)
        println(format("{}: {}", str_from(e.dn), str_from(ldap_entry_first(e, "cn"))))
    }
    ldap_free(c)
    mut r = 0
}
```

Not there: SASL binds, referrals that are followed, paged results and
other controls. `lib/tests/ldap_check.py` checks the filters, the matching,
LDIF and the passwords against implementations in Python, the server with
a client of raw BER and with `ldapsearch`, `ldapwhoami`, `ldapcompare` and
`ldapmodify` of OpenLDAP, and the client with the server and with the
`slapd` of macOS. `examples/mail/ldap_server.al` serves an LDIF file, and
`examples/mail/ldap_search.al` searches.

## QUIC

`lib/quic.al` is QUIC version 1 (RFC 9000, 9001 and 9002): connections
over UDP that are encrypted with the handshake of TLS 1.3
(`lib/tls.al`), each with many streams of bytes that do not hold each
other up, the client side and the server side. Nothing in it blocks.

Both sides need a `*TlsConfig` with the protocols they speak
(`tls_config_protocols(cfg, "h3,echo")`, ALPN: QUIC makes no connection
without one in common); a server's has its certificate
(`tls_config_files(cfg, chain, key)` or `tls_config_add`), a client's the
roots it trusts (`tls_config_system_roots(cfg)` or
`tls_config_roots_file`).

| Call | |
|---|---|
| `quic_connect(cfg, host, port)` | the client: a connection (`*Quic`) whose handshake starts; 0 when the name has no address (`g_quic_err`). When the first address of a name does not answer, the next one is tried |
| `quic_connect_to(cfg, host, addrs, port)` | the same to addresses that the program found (on iOS with `ios_resolve`), tried in their order; `host` is the name the certificate is checked against |
| `quic_listen(cfg, a, port)`, `quic_accept(s)` | the server (`*QuicServer`) at the address `a`; a connection whose handshake is done, or 0 |
| `quic_wait(c, ms)`, `quic_server_wait(s, ms)` | without coroutines: wait for datagrams (poll) and go on |
| `quic_step(c)`, `quic_fd(c)`, `quic_timeout(c)`; `quic_server_step(s)`, `quic_server_fd(s)`, `quic_server_timeout(s)` | with coroutines: go on without waiting; the socket to wait for, and for how many milliseconds at most (QUIC has timers: a packet that was lost is sent again) |
| `quic_ready(c)`, `quic_closed(c)`, `quic_error(c)`, `quic_protocol(c)` | the handshake is done; the connection has ended, and with which error (0 none; 256 and more: 256 plus an alert of TLS); the protocol agreed |
| `quic_open(c, both)` | the next stream of this side, for both directions or one; its number, or -1 when the other side allows no more yet |
| `quic_send(c, id, data, fin)` | bytes for a stream, and its end with `fin`: how many it took (the rest later; a stream holds 1 MiB), -1 when the stream cannot be sent on |
| `quic_recv(c, id, buf)` | bytes of a stream: how many, 0 none now, -1 at its end, -2 no such stream |
| `quic_readable(c)` | a stream with bytes to read or an end not yet seen (also one that the other side has opened), or -1 |
| `quic_sent(c, id)`, `quic_unsent(c, id)` | all of a stream was acknowledged; the bytes that still wait |
| `quic_key_update(c)` | new keys for this side's packets now (the library does it by itself in time, and follows the other side's) |
| `quic_close(c, code)`, `quic_free(c)`, `quic_server_close(s)` | end the connection with the program's code (it goes out with the next `quic_step`); give it back; close the server |

Streams have numbers: 0, 4, 8, ... are opened by the client for both
directions, 1, 5, 9, ... by the server, and 2, 6, ... and 3, 7, ... go
one way only. A stream that is done on both sides is forgotten, and the
other side may then open one more (100 at a time).

A server and a client in one program, over the loopback, with the
certificate of the tests:

<!-- check: run -->
```alang
import "lib/quic.al"

fn main() (r: i64) {
    let scfg: *TlsConfig = tls_config()
    let e: i64 = tls_config_files(scfg, "lib/tests/tls/ec-chain.pem", "lib/tests/tls/ec.key")
    tls_config_protocols(scfg, "echo")
    let here: *NetIp = make(NetIp)
    mut e = net_ip_parse(str_bytes("127.0.0.1"), here)
    let srv: *QuicServer = quic_listen(scfg, here, 47433)

    let ccfg: *TlsConfig = tls_config()
    mut e = tls_config_roots_file(ccfg, "lib/tests/tls/ec-ca.pem")
    tls_config_protocols(ccfg, "echo")
    let c: *Quic = quic_connect(ccfg, "localhost", 47433)

    let buf: [u8] = make([u8], 4096)
    let peer: *Quic = 0         // the server's end of the connection
    let stream: i64 = 0 - 1
    let got: i64 = 0
    while got == 0 && !quic_closed(c) {
        let w: bool = quic_wait(c, 5)
        mut e = quic_server_step(srv)
        if peer == 0 { mut peer = quic_accept(srv) }
        if peer != 0 {
            // the server: what came on a stream goes back in capitals
            let id: i64 = quic_readable(peer)
            if id >= 0 {
                let n: i64 = quic_recv(peer, id, buf)
                for i in 0..n {
                    if buf[i] >= 'a' && buf[i] <= 'z' { mut buf[i] = buf[i] - 32 }
                }
                if n > 0 { mut e = quic_send(peer, id, buf[0..n], true) }
            }
        }
        if quic_ready(c) && stream < 0 {
            // the client: a stream with a line, and its end
            mut stream = quic_open(c, true)
            mut e = quic_send(c, stream, str_bytes("hello over quic"), true)
        }
        if stream >= 0 {
            let n: i64 = quic_recv(c, stream, buf)
            if n > 0 {
                print(quic_protocol(c))
                print(": ")
                println(str_from(buf[0..n]))
                mut got = n
            }
        }
    }
    quic_close(c, 0)
    mut e = quic_step(c)
    quic_free(c)
    mut e = quic_server_step(srv)
    mut r = quic_server_close(srv)
}
```

```output
echo: HELLO OVER QUIC
```

What it does: Initial, Handshake and 1-RTT packets with AES-128-GCM
(TLS_AES_128_GCM_SHA256, which every implementation has), acknowledgments,
detection of loss and new sending of what was lost, a congestion window
(NewReno), flow control for streams and for the connection, the limits
on streams, key updates, new connection ids of the other side,
PATH_CHALLENGE answered, an idle timeout of 30 seconds, CONNECTION_CLOSE
both ways, and version negotiation by the server. Datagrams are 1200
bytes at most. Not there: 0-RTT and resumption, Retry, migration to
another address, ECN, and HTTP/3 on top of it. A server keeps at most
256 connections whose handshake is not done.

`lib/tests/quic_check.py` checks it against itself over a line that
loses, repeats and reorders datagrams, against the QUIC of deno (quinn)
in both directions, and against the client of OpenSSL;
`examples/net/quic_echo.al` is a server and a client as two programs.
For QUIC, `lib/tls.al` runs its handshake without records
(`tls_quic_client`, `tls_quic_server`, `tls_quic_in`, `tls_quic_out`,
`tls_quic_secret`; "For QUIC" in the file).

## Agents and bots

Five libraries talk to language models and build on them: `lib/sse.al`
reads and writes server-sent events, `lib/llmc.al` is a client of the
servers of models, `lib/agent.al` lets a model call functions of the
program until it has an answer, `lib/bot.al` puts such agents in
front of people, and `lib/mailagent.al` is an agent that reads mail. Their calls are methods
([language](language.md#methods)). Programs to start from are in
[`examples/agent`](../../examples/agent/README.md).

### A client of models

An `Llm` is a server and a model. `Llm::openai(url, key, model)` is a
server with the chat completions of OpenAI, which most servers of models
speak (llama.cpp, vLLM, Ollama, the `--serve` of `lib/llm`,
[below](#language-models)); the
url ends before `/chat/completions`, and the key is `""` where none is
asked for. `Llm::anthropic(key, model)` is the Messages API of Anthropic,
`Llm::anthropic_at(url, key, model)` another server with that API, and
`Llm::from_env()` the one that the environment names, an
`Option<*Llm>`: `LLM_URL` with `LLM_MODEL`, `LLM_KEY`, `LLM_API`
(`anthropic` for that API) and `LLM_TOOLS` (`text`, below), else
`ANTHROPIC_API_KEY` (with `ANTHROPIC_MODEL`), else `OPENAI_API_KEY` with
`OPENAI_MODEL`.

An `LlmChat` is a conversation: `chat.set_system(text)` is what the model
is told first, `chat.user(text)` what a person says. `llm.ask(chat,
tools)` sends it, waits, and adds the answer of the model to the chat; it
gives a `Result<LlmReply, LlmError>`. `chat.answer()` is the text of that
answer, good until the next `answer()`.

<!-- check: compile -->
```alang
import "lib/llmc.al"

fn show(piece: [u8]) {
    os_write_all(os_stdout(), piece)
}

fn main() (r: i64) {
    let llm = Llm::openai("http://127.0.0.1:8080/v1", "", "gemma-4")
    let chat = LlmChat::new()
    chat.set_system("You answer in one sentence.")
    chat.user("Why is the sky blue?")
    mut r = 1
    match llm.ask(chat, llm_no_tools()) {
        Ok(reply) => {
            println(chat.answer())
            println(reply.out_tokens)               // the tokens of the answer
            mut r = 0
        }
        Err(e) => os_eprintln(e.text),
    }
    // the conversation goes on: the answer above is part of it
    chat.user("And at dusk?")
    match llm.ask_stream(chat, llm_no_tools(), show) {      // show gets the text as it comes
        Ok(reply) => println(""),
        Err(e) => os_eprintln(e.text),
    }
    chat.free()
    llm.free()
}
```

| `lib/llmc.al` | |
|---|---|
| `Llm::openai(url, key, model)`, `Llm::anthropic(key, model)`, `Llm::anthropic_at(url, key, model)`, `Llm::from_env()`, `llm.free()` | a server and a model |
| `llm.max_tokens`, `llm.temperature`, `llm.effort`, `llm.stream`, `llm.retries`, `llm.timeout_ms`, `llm.extra` | the most tokens of an answer (16000); the temperature (below 0: the server's own); how hard the model thinks (`"low"` to `"max"`; `""`: the server's own); answers as they are written (true); how often a request goes again (2); how long the server may say nothing (10 minutes); more members of the request, as JSON without its braces |
| `LlmChat::new()`, `chat.set_system(text)`, `chat.user(text)`, `chat.assistant(text)`, `chat.note(text)`, `chat.answer()`, `chat.free()` | a conversation: the system prompt, a message of the user, of the model (for one that is made up or read back), of the system in the middle; the text of the last answer |
| `llm.ask(chat, tools)`, `llm.ask_stream(chat, tools, f)`, `llm.prompt(system, text)` | ask and wait; the same with `f(piece)` for every piece of text as it comes; one question without a chat (a new string) |
| `reply.stop`, `reply.reason`, `reply.calls`, `reply.in_tokens`, `reply.out_tokens`, `reply.cached_tokens` | why the answer ended (`LlmStopEnd`, `LlmStopTools`, `LlmStopLength`, `LlmStopRefusal`, `LlmStopPause`, `LlmStopOther`), in the server's words, the tools it calls, and the tokens |
| `e.code`, `e.status`, `e.kind`, `e.text` | an error: `LLM_ERR_CONNECT`, `LLM_ERR_TIMEOUT`, `LLM_ERR_HTTP` (with the status and the server's name for it), `LLM_ERR_FORMAT`, `LLM_ERR_STREAM`; `kind` and `text` are good until the next request on the `Llm` ends |
| `chat.result(id, name, text, failed)`, `chat.calls()` | the result of a call of a tool; the calls of the last answer (parts with `id`, `name`, and the arguments as JSON in `text`) |
| `chat.save(b)`, `LlmChat::load(bytes)`, `chat.clear()`, `chat.drop_first(n)`, `chat.drop_thinking()` | the chat as JSON and back (an `Option`); no messages; without its first `n`; without the thinking of the model |
| `llm.start(chat, tools)`, `call.step()`, `call.fd()`, `call.events()`, `call.wait_ms()`, `call.delta()`, `call.close(chat)` | a request that does not wait (below) |

- An answer that comes as it is written is a stream of server-sent
  events; `llm.stream = false` asks for it whole. A model that thinks for
  long says nothing meanwhile in a whole answer, so keep the stream for
  those.
- A request that the server cannot take for now (408, 409, 429, 500 and
  above, a connection that ends before the answer) goes again, after the
  time that the server names (`Retry-After`) or after half a second that
  doubles; a wait of more than a minute, a limit of spending, and any
  other error end it at once. An answer of which a piece has come does
  not go again.
- Connections stay open between requests, up to four, and a request has
  one to itself: several chats at once take several connections. HTTPS
  checks the certificate of the server against the roots of the system
  (`llm.cfg` for others, [TLS](#the-client-side)), and speaks HTTP/2 where
  the server does.
- Anthropic's API: the prompt is kept in the provider's cache
  (`llm.cache`), the blocks of thinking of a model go back as they came
  (a provider checks that), `reply.stop` is `LlmStopRefusal` when a
  classifier declined the request, and with `llm.fallbacks` another model
  answers such a request in the same call (`Llm::anthropic` sets it for
  the models that have it; it sends the header `anthropic-beta:
  server-side-fallback-2026-07-01`). `llm.version` is the version of the
  API, `llm.beta` more values of that header.
- Text only: no images or files in messages, no embeddings.
- An `Llm`, its chats and its calls are for one thread at a time.

A coroutine starts the request and waits itself, as for the HTTP client
(a function that waited would hold up every other coroutine):

<!-- check: lib -->
```alang
import "lib/llmc.al"

coro asker(llm: *Llm, chat: *LlmChat, done: chan<i64>) {
    let call = llm.start(chat, llm_no_tools())
    let e: i64 = 0
    while !call.step() {
        // what to wait for: the descriptor (-1: only time), to write (4) or to read
        if call.events() == 4 {
            mut e = io_wait_write_for(call.fd(), call.wait_ms())
        } else {
            mut e = io_wait_read_for(call.fd(), call.wait_ms())
        }
        os_write_all(os_stdout(), call.delta())     // the text that came since the last delta
    }
    os_write_all(os_stdout(), call.delta())
    match call.close(chat) {                        // as ask; the call is gone
        Ok(reply) => { mut e = chan_send(done, 1) }
        Err(err) => { mut e = chan_send(done, 0) }
    }
}
```

### Tools and agents

A tool is a function of the program that the model may call: the model
answers with the name of a tool and its arguments, the program runs it
and sends the result, and the model goes on. An `Agent` does that loop.
`a.tool(name, description, arguments, f)` gives it a tool: the
description tells the model when to call it, and `f(args, out)` writes
the result into the buffer `out` and gives true, or false when it could
not do it (`out` then says why, for the model). `a.ask(question)` gives
the answer of the model that calls no tool any more, a
`Result<string, LlmError>`; the string is good until the next question,
and the next `ask` goes on with the same conversation (`a.chat`).

<!-- check: compile -->
```alang
import "lib/agent.al"

fn main() (r: i64) {
    let llm = Llm::openai("http://127.0.0.1:8080/v1", "", "gemma-4")
    let a = Agent::new(llm)
    a.system("You help with the weather. Answer in one sentence.")
    a.tool("get_weather", "The weather of a city today. Call this when the user asks about the weather.",
        "city: string - the name of the city; unit?: celsius|fahrenheit",
        |args: *ToolArgs, out: *Buf| (ok: bool) {
            // a real program asks a weather service here
            buf_str(out, "18 degrees and sunny in ")
            buf_str(out, args.str("city"))
            mut ok = true
        })
    mut r = 1
    match a.ask("How is the weather in Paris?") {
        Ok(answer) => {
            println(answer)
            mut r = 0
        }
        Err(e) => os_eprintln(e.text),
    }
}
```

The arguments of a tool are written as fields `name: type - what it is`
with `;` or a line end between two (so neither stands in what it is). `?`
behind a name marks an argument that may be left out, and a type is
`string`, `integer`, `number`, `boolean`, one of several words
(`celsius|fahrenheit`), or a list (`string[]`, `integer[]`, `number[]`).
A text that begins with `{` is the JSON Schema of the arguments itself,
and `""` is no arguments. `tool_schema` gives the schema that the model
is told:

<!-- check: run -->
```alang
import "lib/agent.al"

fn main() (r: i64) {
    let schema = make(Buf)
    let why = make(Buf)
    if tool_schema("city: string - the name of the city; days?: integer", schema, why) {
        os_write_all(os_stdout(), buf_view(schema))
        println("")
    }
    // the same check that an agent makes before a tool runs
    let s = LlmDoc::new()
    let args = LlmDoc::new()
    let e: bool = s.read(buf_view(schema))
    mut e = args.read(str_bytes("{\"city\": \"Paris\", \"days\": \"three\"}"))
    println(tool_check(s, args, why))
    os_write_all(os_stdout(), buf_view(why))
    println("")
    mut r = 0
}
```

```output
{"type":"object","properties":{"city":{"type":"string","description":"the name of the city"},"days":{"type":"integer"}},"required":["city"],"additionalProperties":false}
false
the argument "days" must be of the type "integer"
```

| `lib/agent.al` | |
|---|---|
| `Agent::new(llm)`, `a.system(text)`, `a.free()` | an agent of a model; what the model is told first |
| `a.tool(name, description, arguments, f)` | a tool; false when the name or the arguments are not right (the next `ask` says what was wrong) |
| `args.str(name)`, `args.int(name, d)`, `args.num(name, d)`, `args.flag(name, d)`, `args.has(name)`, `args.count(name)`, `args.item(name, i)`, `args.item_int(name, i)`, `args.json(name, b)` | in `f`: an argument as a string (good until `f` ends), a whole number, a float, a `bool` (`d` when it is not there); whether it is there; a list, its values; an argument as JSON |
| `a.ask(question)`, `a.again()`, `a.reset()` | ask and wait; ask once more with the conversation as it is (after an error, or to go on after too many steps); a new conversation |
| `a.max_steps`, `a.max_result` | the most requests to the model for one question (20: `LLM_ERR_STEPS` beyond); the most bytes of a result that the model gets (100000; the rest is cut, and the result says so) |
| `a.on_text`, `a.on_call`, `a.on_result` | functions that see what happens: `f(piece)` for the text of the model as it comes, `f(name, arguments)` before a tool runs (false refuses the call), `f(name, result, failed)` after it |
| `a.keep_turns`, `a.summarize_at`, `a.save(path)`, `a.load(path)`, `agent_notes(a, path)` | memory (below) |
| `a.begin(question)`, `a.step()`, `a.fd()`, `a.events()`, `a.wait_ms()`, `a.delta()`, `a.used()`, `a.end()`, `a.stop()` | a question that does not wait: as a call of `lib/llmc.al`; `used()` names the tools that ran since the last time, `end()` gives what `ask` gives |
| `a.tool_later(name, description, arguments)`, `a.wants()`, `a.wanted(i)`, `a.give(id, text, failed)` | a tool that the caller answers: `step` stops with `wants()` calls open until `give` has answered each |
| `agent_node(a, owns)` | an agent as a node of a graph: questions in, answers out |
| `a.cut`, `a.steps`, `a.in_tokens`, `a.out_tokens` | the last answer ended at `max_tokens`; the requests of the last question; the tokens of all requests |

- Before a tool runs, the agent checks the call: the tool is one of its
  own, the arguments are a JSON object, those that must be there are,
  each has its type and is one of its words, and none is unknown. A call
  that is not right is answered to the model with what was wrong, and `f`
  does not run; the model usually calls again, rightly. The check looks
  at the first level of the arguments, not into lists and objects.
- A model may call several tools in one answer. They run one after the
  other, in the thread that asks, and all their results go back together.
  A tool that takes long holds up everything else of its thread.
- What a tool does is up to its function: the agent runs whatever the
  model asks for. Let `on_call` ask a person before a tool that changes
  or sends something (`examples/agent/assistant.al --confirm`), and give
  a tool that reads files or addresses a folder or a list that it may not
  leave (`tools_reader` in `examples/agent/tools.al`).
- An answer that the model ended otherwise is an error: `LLM_ERR_REFUSED`
  when it declined, `LLM_ERR_STOPPED` for an end that the agent does not
  know. An answer that was cut at `max_tokens` is an answer, and `a.cut`
  says so.
- Memory. The conversation grows with every question, and all of it goes
  to the model each time. `a.keep_turns = n` keeps the last `n` questions
  with what followed them (-1: none, every question stands alone).
  `a.summarize_at = n` lets the model write a summary once the
  conversation has passed `n` tokens, which then takes its place.
  `a.save(path)` and `a.load(path)` keep the conversation in a file.
  `agent_notes(a, path)` gives the model three tools, `remember`, `recall`
  and `forget`, for facts that it finds again in later runs of the
  program, in the file `path`.
- A server that takes no tools, as the `--serve` of `lib/llm`:
  `llm.text_tools = true` (or `LLM_TOOLS=text` for `Llm::from_env`) writes
  the tools into the system prompt and reads the calls out of the text of
  the model. A small model does that less surely than one whose server
  takes tools; a temperature of 0 helps. A call that a model writes in
  the form it learned is read too: `call:NAME{city:Paris,days:3}`, as
  Gemma 4 writes it, with the names and the values of the arguments
  without quotes, and `call{"name": "NAME", "city": "Paris"}`, with the
  arguments beside the name.

`agent_node(a, owns)` is an agent as a node of a
[graph](concurrency.md#graphs): every string that comes on its edge is a
question, and the answer goes on as a new string (an error as a text that
begins with `error: `). With `owns` the node gives each question back
with `str_free` when it is asked, as the second of two agents in a row
does with the answers of the first. A graph runs its nodes on several
threads at once ([concurrency](concurrency.md#graphs)), and an `Llm`, its
agents and the libraries under them are for one thread: a graph with
agents says `let w: i64 = graph_threads(1)`, and its agents take turns on
that thread while they wait for their models.
`examples/agent/pipeline.al` is such a graph: while its editor shortens
one answer, its writer works on the next question.

<!-- check: lib -->
```alang
import "lib/agent.al"

coro questions(list: *Vec<string>) (out: stream<string>) {
    for q in list.items() { yield q }
}

coro show(from: stream<string>) {
    for s in from {
        println(s)
        str_free(s)
    }
}

graph desk(writer: *Agent, editor: *Agent, list: *Vec<string>) {
    let w: i64 = graph_threads(1)       // one thread: the agents share a model
    questions(list) |> agent_node(writer, false) |> agent_node(editor, true) |> show()
}
```

### Bots

A `Bot` gives every person a conversation of their own: it makes an
agent for each session with the function it is given, and keeps it while
the session lives (`bot.idle_s` seconds without a question, 3600; at most
`bot.max_sessions`, 1000). `bot.console()` is a chat on the terminal
(with the keys of [`lib/lineedit.al`](#the-terminal-a-line-with-keys)), and
`bot.serve(address, port)` a server with a chat page:

<!-- check: compile -->
```alang
import "lib/bot.al"

let g_llm: *Llm = 0

// The agent of a new session.
fn helper(session: string) (r: *Agent) {
    let a = Agent::new(g_llm)
    a.system("You are the help desk of the library. Answer briefly.")
    a.tool("opening_hours", "When the library is open. Call this when the user asks about opening hours.", "",
        |args: *ToolArgs, out: *Buf| (ok: bool) {
            buf_str(out, "Monday to Saturday, 9:00 to 20:00")
            mut ok = true
        })
    mut a.keep_turns = 20
    mut r = a
}

fn main(args: [string]) (r: i64) {
    mut g_llm = Llm::openai("http://127.0.0.1:8080/v1", "", "gemma-4")
    let bot = Bot::new(helper)
    mut bot.title = "Library help desk"
    if args.len > 1 {
        mut r = bot.serve("127.0.0.1", 8090)    // http://127.0.0.1:8090/ in a browser
    } else {
        bot.console()                           // a text typed is a question; /reset, /quit
    }
}
```

| The server | |
|---|---|
| `GET /` | the chat page (`bot.title`; none with `bot.page = false`) |
| `POST /chat` | `{"text": "...", "session": "ID", "stream": false}` gives `{"session": "ID", "text": "the answer"}`; without a session it starts one. With `"stream": true` the answer comes as server-sent events: `session` `{"session"}`, `delta` `{"text"}`, `tool` `{"name"}`, then `done` `{"text"}` or `error` `{"error"}` |
| `POST /reset` | `{"session": "ID"}`: the conversation starts anew |
| `GET /ws` | a WebSocket: every text message is a question (its text, or `{"text": "..."}`); the bot sends `{"type": "session"}`, then `delta`, `tool` and `done` or `error` as above, each with its `"type"`; `{"type": "stop"}` gives a question up, `{"type": "reset"}` starts anew, and `/ws?session=ID` goes on with a session |
| `GET /health` | `{"status": "ok"}` |

```bash
curl -H 'Content-Type: application/json' -d '{"text": "When are you open?"}' http://127.0.0.1:8090/chat
```

- An error is `{"error": "what was wrong"}` with its status: 400 a
  request that is not right, 401 no key, 403 a page or a host that may
  not ask, 409 a session that is still answering (it answers one question
  at a time), 413 too long (`bot.max_text`, 100000 bytes), 429 no room
  for a session, 502 the model failed.
- Who may ask. `bot.key = "..."` makes every question need the header
  `Authorization: Bearer KEY`; a WebSocket of a browser, which cannot
  send one, sends `{"key": "..."}` as its first message, and the page
  asks for the key. A page of another site may not ask at all: a request
  whose `Origin` is not the bot's own address is refused, unless
  `bot.origins` names it (`"https://a.example, https://b.example"`, or
  `"*"`); behind a server that changes the `Host` of requests, name the
  address of the page there. A bot without a key that listens on this
  machine only takes requests for `localhost`, `127.0.0.1` and `[::1]`
  alone, so that a page elsewhere cannot reach it under a name of its
  own. Give a bot that others can reach a key, and one whose tools do
  more than look things up as well.
- `bot.cert(chain, key)` serves it over TLS with the two PEM files
  ([TLS](#tls)); `bot.log = true` writes a line for every request on the
  standard error; `bot.listen(q, address, port)` adds the server to a
  scheduler of the program's own, and `bot.stop()` ends it.
- A client that leaves in the middle of an answer ends its question: the
  model is asked no more. A request has `bot.read_s` seconds to arrive
  (60), and there are `bot.max_conns` connections at a time (256).
- One thread serves all connections, each in a coroutine, and the tools
  of the agents run in it: a tool that takes long holds up every
  conversation.
- The chat on the terminal reads with the line editor: the keys of a
  shell, Up, Down and Ctrl-R for the questions before (`bot.history =
  "FILE"` keeps them from run to run), Alt-Enter, a pasted text or `"""`
  marks for a question of several lines, `/reset`, `/help`, `/quit`.
  Ctrl-C stops an answer and takes its question back out of the
  conversation (`a.take_back()`: the question and all that followed it
  leave, where `a.stop()` only ends the request), and Ctrl-C twice in an
  empty line, or Ctrl-D, ends the chat. Through a pipe every line is a
  question. A program with a chat of its own asks with `bot_ask(agent,
  editor, question)`, which writes the answer as it comes, names the
  tools that ran on the standard error and gives the answer or the error
  (`LLM_ERR_STOPPED` after Ctrl-C); `examples/mailagent/mail_agent.al`
  does. A tool that asks the person itself (the `--confirm` of
  `examples/agent/assistant.al`) calls `term_lines()` first and
  `term_keys()` afterwards, since the keys come one by one while an
  answer is written.
- The page is `lib/bot_page.html`, which `lib/bot_embed.sh` writes into
  `lib/bot_page.al`, so a program with a bot needs no file beside it. It
  sends nothing to other servers and may not be shown inside a page of
  another site.

### An agent that reads mail

`lib/mailagent.al` is an agent for a mailbox: a model writes a summary of
every mail and keeps the list of what the mail asks of its reader. A task
comes onto the list when a mail asks for something, with the day it is
due when the mail names one, and it is closed when a later mail shows
that it is done. `examples/mailagent` is the program around it, with a
[README](../../examples/mailagent/README.md) and a mailbox of example
mails to try it on.

<!-- check: compile -->
```alang
import "lib/mailagent.al"

fn show(n: i64) {
    println(n)                                  // the number of a mail that was read
}

fn main() (r: i64) {
    let llm = Llm::openai("http://127.0.0.1:8080/v1", "", "gemma-4")
    mut llm.temperature = 0.0
    let ma = MailAgent::new(llm, "mail.json")       // what it knows is kept in this file
    ma.reader("Ann Example <ann@example.org>")      // whose mail it is
    let cfg: *TlsConfig = tls_config()
    let n: i64 = tls_config_system_roots(cfg)
    ma.server(cfg, "imap.example.org", 993, IMAP_TLS, "ann@example.org", os_env("MAIL_PASSWORD"), false)
    mut ma.on_read = show
    mut r = 1
    if ma.sync("INBOX") < 0 {                       // the new mail, each read by the model
        os_eprintln(ma.error())
        return
    }
    let b = make(Buf)
    let k: i64 = ma.put_actions(b, ACTION_OPEN)     // the open tasks, a line each
    os_write_all(os_stdout(), buf_view(b))
    ma.close()
    mut r = 0
}
```

| `lib/mailagent.al` | |
|---|---|
| `MailAgent::new(llm, path)`, `ma.free()` | an agent of a model, which keeps what it knows in the file `path` (`""`: in memory alone); `ma.bad_store` says that the file is there and is not the agent's: it is then left as it is |
| `ma.reader(who)`, `ma.speak(language)`, `ma.zone` | whose mail it is (`"Ann Example <ann@example.org>"`: a mail from that address is the reader's own); the language of summaries and tasks (English); the reader's zone in seconds east of UTC, for today's date and the times shown |
| `ma.server(cfg, host, port, mode, user, secret, token)`, `ma.close()` | the IMAP server and the login there: a password, or with `token` a bearer token of OAuth 2.0; the connection is made when it is needed, and again when it was lost |
| `ma.sync(box)` | read what is new in a mailbox: how many mails, or -1 (`ma.error()`); `ma.on_read` is called with the number of each |
| `ma.wait(box, ms)` | wait for news of the mailbox (IDLE), at most `ms`: true when a sync is due |
| `ma.read(msg)`, `ma.read_at(msg, box, uid, validity)` | read one mail from anywhere: `Ok(n)`, its number; `Ok(0)` when a mail with its Message-ID was read before; `Err` when the model could not be asked |
| `ma.max_text`, `ma.max_fetch`, `ma.first`, `ma.keep` | the most bytes of a mail's text that the model gets (6000); the most bytes of a message that are taken from the server (256 KiB); the mails read of a mailbox that is new to the agent, the newest (20; 0: all); the most notes, and the most closed tasks, that are kept (2000) |
| `ma.notes`, `ma.actions` | what it knows: a `Vec` of `MailNote` (`n`, `box`, `uid`, `id`, `thread`, `time`, `from`, `subject`, `summary`, `priority`: `MAIL_LOW`, `MAIL_NORMAL`, `MAIL_HIGH`) and one of `MailAction` (`id`, `task`, `due`, `state`: `ACTION_OPEN`, `ACTION_DONE`, `ACTION_DROPPED`; `mail`, the number of the mail it is from; `by`, that of the mail that closed it) |
| `ma.add_action(task, due, mail)`, `ma.set_state(id, state, by)`, `ma.set_due(id, due)`, `ma.set_task(id, task)`, `ma.count(state)`, `ma.save()` | the list by hand: a new task (its number), another state, another day (`"2026-12-31"`, or `""`), other words; how many tasks are in a state; write the file |
| `ma.put_actions(b, state)`, `ma.put_mail(b, words, max)`, `ma.put_note(b, i)`, `ma.put_action(b, i)`, `ma.put_read(b, n)` | lines of text at the end of a buffer: the tasks of a state (`ACTION_ANY`: all), those with a day first; the notes, the newest first, with all of the words; one note; one task; what the mail `n` brought |
| `ma.brief(on_text)` | what matters now, written by the model from the notes and the open tasks: a `Result<string, LlmError>` |
| `ma.tools(a)`, `ma.chat_agent()`, `ma.refresh(a)` | tools for an `Agent` (`list_mail`, `read_mail`, `check_mail`, `list_actions`, `add_action`, `complete_action`, `update_action`); an agent with them and its instructions, which carry today's date, the days after it and the open tasks, for `a.ask`, or for a `Bot`; the instructions with the day and the list as they are now, before a question of a conversation that lasts |
| `ma.text(n)` | the mail of the number `n` again, from its server: a `*MailText`, or 0 |

- What the model gets with a mail: who the reader is; the day the mail
  was sent with the ten days after it and their names, so that "by
  Friday" is a day to look up and not one to work out; what the agent
  noted of the last three mails of the conversation; the open tasks that
  the mail may be about, those of its conversation first, then those of
  its sender; the fields of the mail, the names of its files, and the
  text that its sender wrote ([`lib/mailtext.al`](#a-mail-as-a-person-reads-it):
  without the mails quoted under it; an answer to a mail that the agent
  does not know gets what it quotes, too).
- The model answers with one JSON object: `summary`, `priority`,
  `actions` (each a `task` and the day it is `due`) and `done`, the
  numbers of the open tasks that the mail settles. The agent takes the
  object out of what the model writes around it, asks once more when
  there is none, and then keeps the answer as it came as the note. A
  task is one line, a day is a day of the calendar, and a number closes
  a task only when that task was shown with the mail. A task that an
  open one of the conversation or the sender says already is not added
  again, and neither is one that only speaks of the list.
- A mail is text of a stranger. The model is told to report a mail and
  never to do what it says, the mail stands between two lines with a
  number that its sender cannot know, and whatever the model answers can
  only become a note and tasks. The agent opens a mailbox to read only
  (EXAMINE), takes a mail without marking it as read (`imap_fetch_first`),
  and sends nothing. The tools of a conversation read mail and change the
  list, and nothing else. What the model wrote is kept without the
  characters that steer a terminal (a program that prints the text of a
  model as it comes filters it itself, as `show` in
  `examples/mailagent/mail_agent.al` does).
- A mail is read once: it is known by its Message-ID, so a mailbox that
  the server numbers anew (another UIDVALIDITY) costs no request, and
  `read_mail` finds a mail again by that id. The file is written after
  every mail, for its owner alone, and takes the place of the old one in
  one step. A mail that is more than the model takes (an error that
  speaks of the context) goes again with half of its text. The mails of
  a mailbox are asked for in pieces, a thousand at a time, so a mailbox
  may hold any number of them (one search for all would be an answer of
  the server that is longer than `lib/imap.al` takes).
- The calls wait: `sync`, `read` and `brief` hold the thread until the
  mail server and the model have answered. A `MailAgent`, like its
  `Llm`, is for one thread.
- A small model is wrong at times; the list is there to be set right
  (`set_state`, `set_due`). With Gemma 4 E4B-it on the GPU of an M5 Max
  ([language models](#language-models): `--serve --backend mlx`) a mail
  takes about two seconds.

`lib/tests/mailagent_check.py` checks the agent with a server that plays
the model: what it asks, what becomes of answers of every kind, the
tasks that are closed and those that would only be repeated, a model
that fails, the list by hand, the file, and the briefing, in OpenAI's and
in Anthropic's form; `examples/mailagent/tests/run.sh` runs the program
against the IMAP server of `examples/mail`.

### Server-sent events

`lib/sse.al` reads a stream of events that comes in pieces of any size,
and writes one: an `Sse` takes the bytes with `feed` and gives the
events that are whole with `next`.

<!-- check: run -->
```alang
import "lib/sse.al"
import "lib/os.al"
import "lib/str.al"

fn main() (r: i64) {
    let s = Sse::new()
    // the stream comes in two pieces, the second event cut in the middle
    s.feed(str_bytes("event: delta\ndata: {\"text\": \"Hel\"}\n\n: a comment\nevent: del"))
    s.feed(str_bytes("ta\ndata: {\"text\": \"lo\"}\n\ndata: [DONE]\n\n"))
    while s.next() {
        os_write_all(os_stdout(), s.name())
        os_write_str(os_stdout(), " ")
        os_write_all(os_stdout(), s.data())
        os_write_str(os_stdout(), "\n")
    }
    s.free()
    let b = make(Buf)
    sse_put(b, "done", str_bytes("two\nlines"))
    os_write_all(os_stdout(), buf_view(b))
    mut r = 0
}
```

```output
delta {"text": "Hel"}
delta {"text": "lo"}
message [DONE]
event: done
data: two
data: lines

```

`s.name()` is `message` for an event without a name, `s.is("delta")`
compares it, `s.data()` joins the data lines with a line feed, `s.id()`
and `s.retry` are the last `id` and `retry` of the stream. A server
sends events as a body in chunks (`http_head` with the length -1, then
`http_chunk` for each `sse_put`), and `sse_comment(b, text)` is a line
that keeps a silent connection open.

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

A program takes the signals that stop it the same way:
`proc_signals(fd)`, with `fd` the second socket of `proc_sockets()`, makes
SIGTERM, SIGINT and SIGHUP end nothing any more; each that comes is 8
bytes in that socket, its number (15, 2 or 1). What runs a service
(systemd, launchd, rc.d) stops it with SIGTERM and kills it some seconds
later, so a program that waits for its sockets (`net_wait_any`, or a
coroutine on each) sees the signal among them, finishes what it does and
ends. On Linux the signals are blocked and read from a signalfd, so
`proc_signals` is called first in `main`, before the program starts
threads (a thread from before would still end the program); on macOS and
FreeBSD they are ignored and seen by a kqueue. A program that
`proc_run` starts gets them as they were.

<!-- check: run -->
```alang
import "lib/proc.al"

fn main() (r: i64) {
    let (sig, sig_its) = proc_sockets()
    proc_signals(sig_its)
    // what systemd does to stop a service: SIGTERM
    let (st, st_its) = proc_sockets()
    let pid = proc_run("/bin/kill", ["kill", "-TERM", str_of_int(proc_self())], "/", [0, 1, 2, st_its], 10)
    let fds = make([i64], 2)
    mut fds[0] = sig
    mut fds[1] = st
    let buf = make([u8], 8)
    let go = true
    while go {
        let i = net_wait_any(fds, 1, 10000)
        if i == 0 && net_recv(sig, buf.ptr, 8) == 8 {
            println(format("signal {}: goodbye", buf[0]))
            mut go = false
        } else if i == 1 {
            // how kill ended; the work of the service would be here
            net_recv(st, buf.ptr, 8)
            mut fds[1] = -1
        } else {
            mut go = false
        }
    }
    proc_end(pid)
    mut r = 0
}
```

```output
signal 15: goodbye
```

## File systems in user space (FUSE)

`lib/fuse.al` makes a program a file system: everything that other
programs do under its mount point (`ls`, `cat`, an editor that saves, `cp
-r`, `mv`) comes to the program as requests, and the program answers them
from its own functions. It names its files by their paths, `"/"` for the
top and `"/a/b"` below it, and sets the functions that it has as fields of
a `Fuse`; the library does the rest: the protocol of FUSE, the numbers
that the kernel knows the files by, the mount, and the unmount when the
program ends.

<!-- check: compile -->
```alang
import "lib/fuse.al"

const TEXT = "Hello from a file system of alang!\n"

fn hello_getattr(path: string, a: *FuseAttr) (r: i64) {
    mut r = 0
    if str_eq(path, "/") {
        mut a.mode = FUSE_DIR | fuse_perm(7, 5, 5)
    } else if str_eq(path, "/hello.txt") {
        mut a.mode = FUSE_FILE | fuse_perm(4, 4, 4)
        mut a.size = str_len(TEXT)
    } else {
        mut r = FUSE_ENOENT
    }
}

fn hello_readdir(path: string, d: *FuseDir) (r: i64) {
    d.add("hello.txt", FUSE_FILE)
    mut r = 0
}

fn hello_read(path: string, fh: i64, offset: i64, buf: [u8]) (r: i64) {
    mut r = fuse_reply_text(buf, offset, TEXT)
}

fn main(args: [string]) (r: i64) {
    let fs = Fuse::new("hello")
    mut fs.getattr = hello_getattr
    mut fs.readdir = hello_readdir
    mut fs.read = hello_read
    mut fs.read_only = true
    mut r = fs.main(args)       // hello MOUNTPOINT [-d] [-r] [-o OPTIONS]
}
```

```bash
mkdir -p /tmp/h && ./hello /tmp/h &
cat /tmp/h/hello.txt                  # Hello from a file system of alang!
fusermount3 -u /tmp/h                 # Linux; umount /tmp/h on macOS and FreeBSD
```

| Field of `Fuse` | Called for | Gives |
|---|---|---|
| `getattr(path, a)` | what a file is: `stat`, and before every other request | 0, with `a.mode` (`FUSE_DIR`, `FUSE_FILE` or `FUSE_LINK` with `fuse_perm(owner, group, other)`), `a.size`, the times in nanoseconds; the owner is the user who mounted unless set |
| `readdir(path, d)` | the names of a directory | 0, after `d.add(name, FUSE_FILE)` for each (`.` and `..` come by themselves) |
| `open(path, flags)` | a file is opened | a handle of the program (`>= 0`) that `read`, `write` and `release` get; not set: 0 |
| `read(path, fh, offset, buf)` | bytes from `offset` | how many it put into `buf` (0 at the end); `fuse_reply_bytes` and `fuse_reply_text` copy the part that is asked for |
| `write(path, fh, offset, data)` | bytes at `offset` | how many it took |
| `create(path, mode)`, `mkdir(path, mode)` | a new file (opened) or directory | its handle; 0 |
| `unlink(path)`, `rmdir(path)`, `rename(from, to)`, `symlink(target, path)`, `readlink(path, b)` | names | 0 (`readlink` writes the target into the `Buf` b) |
| `truncate(path, size)`, `chmod(path, mode)`, `utime(path, atime_ns, mtime_ns)` | changes of a file (`-1` leaves a time) | 0; without `utime` a change of the times does nothing |
| `release(path, fh)` | a file is closed | |

A function that fails gives an error of the system with a minus sign, as
`lib/os.al` does: `FUSE_ENOENT`, `FUSE_EEXIST`, `FUSE_ENOTDIR`,
`FUSE_EISDIR`, `FUSE_EACCES`, `FUSE_EINVAL`, `FUSE_ENOSPC` (the same on
every system), `fuse_enotempty()` and `fuse_enosys()` (not). A function
that is not set fails with `fuse_enosys()`, but for `open`, `release`
and the times. `fs.read_only` mounts read-only (the kernel refuses every
change), `fs.direct_io` sends every read to the program, also past the
size that `getattr` gave (for files that are made when they are read),
`fs.cache_s` is how long the kernel keeps names and attributes (1 second),
`fs.options` more options of the mount, `fs.debug` (`-d`) a line for every
request. `fs.main(args)` mounts at the first argument and serves until the
file system is unmounted; `fs.mount(path)`, `fs.serve()`,
`fs.unmount()` and `fs.close()` are its parts. The functions run one at
a time, in the thread of `serve`.

How it reaches the kernel:

- **Linux**: `/dev/fuse`, mounted by `fusermount3` (the package `fuse3`),
  which any user may run, and which passes the device back over a socket.
  The library speaks the protocol of the kernel itself, so the program
  needs no C library: it is built with `--exec` like any other.
- **FreeBSD**: the same protocol on `/dev/fuse` (`kldload fusefs`),
  mounted by `mount_fusefs`; a user who is not root needs `sysctl
  vfs.usermount=1` and access to the device. Run on FreeBSD 15.1 (amd64
  and arm64), as root and as a user.
- **macOS**: [macFUSE](https://macfuse.github.io) or
  [FUSE-T](https://www.fuse-t.org), whose only interface is their C
  library. A small relay, `alang-fuse-relay`, mounts with it and passes
  each request over a socket in the layout of Linux's, with the path of
  the file in place of its number; the program is the same. `install.sh`
  builds the relay into `~/.alang/bin` when macFUSE or FUSE-T is there
  (or `bash tools/fuse/build.sh OUT`, and `ALANG_FUSE_RELAY` names it).
  With macFUSE the relay mounts the volume as `local` and without
  AppleDouble files (`._NAME`): a volume that is not local can be read
  only by programs that have the permission of network volumes in
  System Settings.

When the program ends, also by Ctrl-C or `kill`, its file system is
unmounted: on Linux and FreeBSD a small process of the library waits for
that (fusermount3's own `auto_unmount` is refused by AppArmor on
Ubuntu), on macOS the relay. That process blocks every signal, as
fusermount3's does, so a kill of the program and of it at once (`pkill
NAME`, which on FreeBSD names both, `timeout`, a service manager) still
unmounts; only `kill -9` of it leaves the mount, which `umount` then
removes. When the file system was unmounted before the program ended, it
unmounts nothing: a file system mounted at the same place since then
stays. `examples/fuse/` has `hellofs` (only reads:
files that are made when they are read, a link) and `memfs` (a whole
file system in memory); `bash examples/fuse/tests/run.sh` tests the
library without a mount and, where FUSE is there, `memfs` against a plain
directory through the kernel.

## The store: objects and names

`lib/store.al` keeps data as **objects** that never change. An object is
named by the BLAKE3 hash of its bytes, its id, so the same bytes are one
object wherever they are put, a reference to it is five numbers, and
whoever has the id can check the bytes. A **blob** is any bytes (the
elements of a slice, a file); a **tree** is a list of named references to
blobs and trees: a folder, a set of tensors, the results of a run. A
**name** is the one thing that changes: it holds one object and moves to
another only by compare-and-swap.

A machine has one store for its user, the folder `~/.alang/store`
(`ALANG_STORE` in the environment, or `store_open(dir)`, names another).
Every program of the user reads and writes it, so they share objects
without a request. A blob is a plain file there, which `view()` maps
read-only: a tensor of several GiB costs no memory until it is touched.

| Call | Gives | |
|---|---|---|
| `store_put(xs)` | `Result<Ref<T>, string>` | the elements of the slice `xs: [T]` as a blob: hashed (large ones on every processor) and written once; nothing is written when the object is there |
| `store_writer()`, `w.write(bytes)`, `w.finish()` | a `Ref<u8>` | a blob of bytes that come in pieces, hashed while they are written (`w.cancel()` gives the writer up) |
| `r.view()` | `Result<[T], string>` | the whole blob, mapped read-only; a write through it stops the program. In a graph over daemons, a blob of another machine is fetched first |
| `r.range(a, b)` | `Result<[T], string>` | the elements `a` to `b - 1` only; of a blob of another machine, only the groups of 64 KiB that hold them are fetched |
| `r.has()`, `r.done()`, `r.hex()` | | whether the whole blob is on this machine (nothing is fetched); one view or range given back (what it gave is not used after the last one); the id in hex |
| `r.obj()`, `r.obj_as("[f32]")`, `tree_obj(t)` | a `StoreObj` | a reference as an object of any kind (the id, the length, the kind, a type id), for a tree, a name or a pin |
| `o.blob()`, `o.tree()`, `o.expect("[f32]")` | | an object as a `Ref<T>` (the place of the result names `T`) or a `Ref<Tree>`; `expect` gives the object itself when it has that type, else an `Err` |
| `tree_new()`, `t.add(name, o)`, `t.finish()` | a `Ref<Tree>` | a tree, entry by entry in their order (names need not differ) |
| `tree_read(t)`, `t.count()`, `t.at(i)`, `t.get(name)`, `t.free()` | a `TreeEntry` (`name`, `obj`) | a tree read into memory |
| `name_get(name)` | a `StoreName` | what the name holds: `obj`, `version` (0: never set), `time`, `by`; an `obj` of the kind `STORE_NONE` when it was taken away |
| `name_swap(name, old, o)` | `Result<bool, string>` | the name holds `o` when it still held what `old` (of `name_get`) says: `true`; `false` when another writer moved it meanwhile. `store_nothing()` for `o` takes the name away |
| `name_log(name)`, `name_list()` | | the versions of a name, the oldest first; the names |
| `store_pin(o)`, `store_unpin(o)`, `store_pins()` | | an object, and what it reaches when it is a tree, stays when the collector runs |
| `store_remove(o)` | a `bool` | takes one object out of the store at once: for an object whose bytes nobody else can have written (a name, a tree or a pin of somebody else may hold the same bytes: the collector is the way for all other objects) |
| `store_gc(days, grace, dry)` | a `StoreGc` | takes away what no name holds, or held in the last `days` days, no pin holds and no memo record of a call that was used in those days names, directly or through trees, when it is older than `grace` seconds, and the memo records that nobody used in those days; `dry` only counts |
| `memo_key(code, at, type, p, n)`, `memo_get(key)`, `memo_put(key, result, refs, code, by, took)`, `memo_list()`, `memo_drop(key)` | a `Memo` | the memo table ([below](#the-store-in-a-graph-sources-sinks-and-memo)): the id of a call, its record when what it gave is still here, a new record, all records, one taken away |
| `memo_text(key)`, `memo_take(key, text)` | `Result<[u8], string>`, `Result<bool, string>` | the text of the record of a call, and that text as the record of the call in this store: how a record goes from one store to another by hand. Whoever takes a record trusts the store that it came from |
| `store_linker(path)`, `lk.link(off, len)`, `lk.close()`; `store_link(path)` | a `StoreObj` | a linked object: a range of a file outside the store (the whole file), hashed but not copied; the path is the whole path from `/` |
| `store_find(text)`, `store_check(o)` | | the object of an id in hex, a name, or a name and the way to an entry below its tree (`models/demo/config.json`); whether the bytes on this machine have the id |

`Ref<T>` is a struct of five numbers (the id in four `u64`, and the
length in bytes), so it stands in any struct that crosses hosts in a
graph ([distributed](distributed.md)). `T` is the type of the elements: a
number, a `bool` or a struct of those; the bytes of a string are a
`Ref<u8>`. A struct with an address or a string in it is stored as its
bytes, which mean nothing in another program: the library cannot see
that, so do not put one. A tree is a `Ref<Tree>`.

The type of a blob is not in its bytes: the same bytes are one object
under any type. A tree entry and a name may hold a **type id** beside
the reference, the hash of a text that spells the type as the program
chooses (`"[f32]"`, `"[f32; 262144 x 1536]"`, `"struct{id:i64,price:f64}"`),
and `o.expect(text)` refuses an object of another type, or of none,
before a byte of it is read.

<!-- check: run env="ALANG_STORE=tmp/guide-store" -->
```alang
import "lib/store.al"

struct Tile { row: i64, pixels: Ref<f32> }     // six numbers: it crosses hosts

fn run() (r: Result<i64, string>) {
    let px: [f32] = make([f32], 4096)
    for i in 0..px.len {
        mut px[i] = i
    }
    let t = Tile { row: 7, pixels: store_put(px)? }     // hashed, written once
    free(px)
    println(t.pixels.hex())
    println(t.pixels.len)

    let back: [f32] = t.pixels.view()?          // the object, mapped read-only
    println(back[4095])
    let part: [f32] = t.pixels.range(100, 104)? // four of its floats
    println(part[0])
    t.pixels.done()
    t.pixels.done()

    // a tree: the floats with their type, and a blob that came in pieces
    let w = store_writer()?
    w.write(str_bytes("row 7, "))?
    w.write(str_bytes("4096 floats\n"))?
    let notes: Ref<u8> = w.finish()?
    let tree = tree_new()
    tree.add("pixels", t.pixels.obj_as("[f32]"))
    tree.add("notes.txt", notes.obj())
    let dir: Ref<Tree> = tree.finish()?
    println(dir.len)

    // the name holds the tree when nobody moved it since name_get
    let old = name_get("guide/tiles")?
    println(name_swap("guide/tiles", old, tree_obj(dir))?)
    println(name_swap("guide/tiles", old, tree_obj(dir))?)

    // another program: from the name to the floats, with their type
    let now = name_get("guide/tiles")?
    let rd = tree_read(now.obj.tree())?
    let e = rd.get("pixels")?
    let again: Ref<f32> = e.obj.expect("[f32]")?.blob()
    println(again.len / 4)
    match e.obj.expect("[i64]") {
        Ok(o) => println("an [i64]"),
        Err(msg) => println("not an [i64]")
    }
    rd.free()
    Ok(0)
}

fn main() (r: i64) {
    match run() {
        Ok(v) => mut r = 0,
        Err(e) => {
            println(e)
            mut r = 1
        }
    }
}
```

```output
5fea5d1456eea10919ef39f585781bdfe1db27be1c59c4cfa459f4f2f4ed3513
16384
4095.0
100.0
2
true
false
4096
not an [i64]
```

(The sample's store is the folder `tmp/guide-store`.) A second run prints
the same: the objects are there already, and the first swap wins again,
from the version that the run before left.

- **Names.** `name_swap` is the only way a name changes, and there are
  no locks: a writer that gets `false` reads the name again and decides.
  Everything a name reaches never changes, so a reader that has read the
  name once has a whole, fixed version, whatever is written meanwhile.
  The versions of a name are files `names/NAME/1`, `2`, ...: its history,
  which `name_log` gives and `dfvm-store name --log NAME` prints.
- **The collector.** Nothing is deleted while it is in use by a name, an
  old version of a name of the last `days` days, a pin, or the memo
  record of a call that was used in those days. What was just
  put and has no name yet is protected by the grace time (an hour in
  `dfvm-store gc`). A daemon does not run the collector by itself yet.
- **Linked objects.** A model of 16 GB must not fill the disk twice:
  `dfvm-store put --link` hashes the files where they are and notes the
  path, the range, and the size and the time of the file. `view()` maps
  that file. When the file has changed, the object is not in this store
  any more (`has()` is `false`, `view()` an `Err` that names the file),
  so no other bytes are ever given under the id.
- **Large trees.** A list of more than 4096 entries is stored in parts;
  `at(i)` and `get(name)` read through them.
- **Threads.** Several threads may use the store at once; call
  `store_open("")` once before they start.
- **One machine.** The store is a library of the program on its
  machine, as its files are: a program has the objects of the store of
  its machine. A graph over daemons uses it on the machine that starts
  the graph, and its nodes there send data, not references, to other
  hosts ([distributed](distributed.md#the-store-stays-here)). `dfvmd`
  gives its programs the folder of its store and serves no objects.
- A limit for the disk is not built: the store grows until the
  collector runs.

### The store in a graph: sources, sinks and memo

A graph reads and writes the store by itself, and a program whose graph
does needs no import: the compiler takes `lib/graph_store.al` in, and
with it `lib/store.al` (`SYNTAX.md`, "The store in a graph", has every
rule).

| In a graph | |
|---|---|
| `sink("store:NAME")` | one object of all the values that reach it, a blob of numbers or structs (as a `[T]` holds them) or a tree of references; the name gets it once, when the graph has ended with status 0 |
| `source("store:NAME")` | the values of the blob, or the entries of the tree, that the name holds |
| `NAME[memo]` | a call that was done before is not done again: the memo table of the store has what it gave |

<!-- check: run env="ALANG_STORE=tmp/guide-store" -->
```alang
struct Tile { row: i64, pixels: Ref<f32> }

coro rows(out: chan<i64>, n: i64) {
    for y in 0..n { chan_send(out, y) }
}

// a row of a picture: its floats go into the store, the Tile on the edge
fn render(row: i64) (r: Result<Tile, string>) {
    let px: [f32] = make([f32], 1024)
    for x in 0..px.len {
        mut px[x] = f32((x * (row + 1)) % 256) / 256.0
    }
    let p: Ref<f32> = store_put(px)?
    free(px)
    mut r = Ok(Tile { row: row, pixels: p })
}

fn brightness(t: Tile) (r: Result<f64, string>) {
    let px: [f32] = t.pixels.view()?
    let s: f64 = 0.0
    for v in px { mut s = s + f64(v) }
    t.pixels.done()
    mut r = Ok(s / f64(px.len))
}

graph measure(n: i64) {
    tiles = chan<Tile>(8)
    sums = chan<f64>(8)
    failed = chan<string>(4)
    rows(n) |> render[2, ordered, memo] |> (tiles, failed)
    tiles |> brightness |> (sums, failed)
    sums |> sink("store:guide/brightness")
    failed |> sink("stdout")
}

fn show(v: f64) { println(v) }

graph read(k: i64) {
    source("store:guide/brightness") |> show
}

fn main() (r: i64) {
    mut r = measure(4)
    if r == 0 { mut r = read(0) }
}
```

```output
0.498046875
0.49609375
0.498046875
0.4921875
```

The first run calls `render` four times; a second run of the same
program calls it never, and prints the same. `examples/store` has the
program as one that renders a Mandelbrot picture: `brightness
--graph-stats` says `memo 0 hits, 48 misses` the first time and `memo 48
hits, 0 misses` the second, and `brightness 64` renders the 16 new rows.

- **The sink.** The name moves in one step at the end, so whoever reads
  it has the results of a whole run: the one before, or this one. A graph
  that fails or is stopped changes no name. The blob of an edge of `f64`
  is what `Ref<f64>` views (`name_get("guide/brightness")?.obj.blob()`),
  with the type `[f64]`; an edge of structs gives `[struct{...}]`, spelled
  by its fields. References (`Ref<T>`, `StoreObj`) make a tree, its
  entries named `0`, `1`, ...
- **The key of a call** is the id of the program (the hash of its
  texts), the name of the function, the type and the bytes of the value,
  and the processor when the code computes with floats: a changed
  program, another value or another kind of machine runs the call.
- **What may say `memo`.** A function of one value, `map(F)` or
  `filter(F)` whose code gives the same result for the same value: no
  clock, no chance, no file, socket or process, no global that changes,
  no `extern fn` that is not `repeatable`, and `F` no closure over values
  of the graph. A coroutine does not: it may keep what it has from one
  value to the next. The compiler names the rule that a node breaks. The
  functions of the store that put and read objects are allowed
  (`store_put`, `view`, `range`, the trees): an object never changes.
- **What is kept.** For each call a record, a small file in `memo/` of
  the store, with what the node sent (in the record itself up to 1024
  bytes, else as a blob) and the objects that the value names (the
  `Ref<f32>` of a `Tile`): the collector keeps them while the record is
  used, and a record whose objects are gone is no record, so the call
  runs. A call that is remembered costs about 20 microseconds on an M5
  Max, a new one about 0.1 ms and 4 KiB of the disk: `memo` is for
  functions that take longer. A call that gave `Err`
  is not kept. `dfvm-store memo` lists the records, `dfvm-store memo
  --drop render` takes those of a function away, and `dfvm-store gc
  --keep-days N` those that nobody used for `N` days.
- **Over daemons** the memo table and the names of sinks are in the
  store of the machine that starts the graph, also for a node on another
  host or a group, whose function runs there while the calls are looked
  up and kept here ([distributed](distributed.md#the-store-stays-here)).
  `memo` on `spawn` and on a coroutine is not built.
- **Not on a page.** A page has no store, and a program whose graph
  uses it is not assembled for the web.

`dfvm-store` is the store from the shell (`docs/guide/install.sh` puts it
into `~/.alang/bin`):

```bash
dfvm-store put results/ --name runs/today      # a folder as a tree: "tree ID ENTRIES"
dfvm-store ls                                  # the names and what they hold
dfvm-store ls runs/today                       # the entries of a tree
dfvm-store get runs/today/report.txt out.txt   # an entry by its way; a tree as a folder
dfvm-store name runs/best runs/today           # another name for the same object
dfvm-store name --log runs/today               # its versions
dfvm-store pin ID                              # keep an object without a name
dfvm-store memo                                # the calls that are remembered (below)
dfvm-store memo --drop render                  # forget those of one function
dfvm-store gc --dry-run                        # what the collector would take
dfvm-store check                               # read every named object and compare
dfvm-store hash big.bin                        # the id of a file, and the speed

# a model of the cache of Hugging Face, without a second copy
dfvm-store put --link ~/.cache/huggingface/hub/models--google--gemma-4-E4B-it/snapshots/* \
    --name models/gemma4-e4b-it
gemma4_fast store:models/gemma4-e4b-it --chat
```

With `--link`, a safetensors file becomes a tree with one linked object
for each tensor (each with its type, `[bf16; 262144 x 2560]`), so that a
program maps the tensors it needs and a new version of a model shares
every tensor that did not change. Gemma 4 E4B (16 GB, 2130 tensors) is
linked in 2 to 5 seconds on an M5 Max and takes 23 MB in the store;
`lib/llm` runs it from the name ([below](#language-models)).

BLAKE3 (`lib/blake3.al`) hashes 1.8 GB a second on one processor of an M5
Max and 20 to 27 GB a second on all of them. `lib/tests/store_check.py`
checks the library and the tool against a second reader and writer of
the folder in Python, and `lib/tests/blake3_check.py` the hash against
the official test vectors.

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
| `hmac_sha512(key, message, mac)`; `hmac_sha512_init(st, key, kn)`, `_add`, `_end` (`hmac_sha512_size()`) | HMAC-SHA512 (64 bytes) |
| `sha1(data, d)`; `sha1_init`, `sha1_add`, `sha1_end` (`sha1_size()`); `hmac_sha1(key, message, mac)`, `hmac_sha1_init`, `_add`, `_end` | SHA-1 (20 bytes) and HMAC-SHA1, of `lib/sha1.al`. SHA-1 is broken for collisions; HMAC-SHA1 is not, and one-time passwords use it. Nothing new should use SHA-1 |
| `aes_key(ctx, key)`, `aes_gcm_seal(ctx, iv, aad, src, n, dst, tag)`, `aes_gcm_open(...)`, `aes_wipe(ctx)` | AES-GCM with a key of 16, 24 or 32 bytes and a nonce of 12 (`ctx` of `aes_size()` bytes); `open` gives 1 and decrypts only when the tag is right. Bitsliced, so no table is read at an index that depends on a secret; about 70 MB/s on an M-series Mac |
| `sha3_256(data, d)`, `sha3_512(data, d)`, `shake256(data, out)` | SHA-3, SHAKE |
| `blake2b(d, key, data)`; `blake2b_init(st, outlen, key, kn)`, `blake2b_add(st, p, n)`, `blake2b_end(st, out)` (`blake2b_size()`) | BLAKE2b (RFC 7693): `d.len` bytes (1 to 64) of the hash, with a key of 0 to 64 bytes (an empty one: none); 0, or -1 for lengths outside these. The key is marked `secret`; `blake2b_end` wipes the state |
| `blake3(d, data)`, `blake3_keyed(d, key, data)`, `blake3_derive_key(d, context, material)`; `blake3_init(st)`, `blake3_init_keyed(st, key)`, `blake3_init_derive(st, context)`, `blake3_add(st, p, n)`, `blake3_end(st, d)` (`blake3_size()`) | BLAKE3: `d.len` bytes of the hash (any length; 32 is the usual one), plain, with a key of 32 bytes (-1 for another length), or as a key for a context (a text that names the use) from key material; in pieces through a state, which may go on after its end. Eight chunks at a time go through a vector kernel |
| `blake3_tree(id, outboard, p, n, key, flags)`, `blake3_proof(to, outboard, g, ga, gb)`, `blake3_range_ok(id, len, ga, gb, nodes, data, key, flags)`; `blake3_stream_new(key, flags)`, `_add`, `_end`; `blake3_mode_plain(key)`, `_keyed`, `_derive` | the tree of BLAKE3, for a store: the hash of a large input on every processor with its outboard (the inner nodes from groups of 64 KiB up, `blake3_outboard_size(n)` bytes), the nodes that prove a range of groups, and the check of such a range against the hash alone; the same hash and outboard for bytes that come in pieces; the 8 words of key and the flags of a mode |
| `argon2id(tag, pass, salt, secret, ad, m, t, p, work)`, `argon2_work(m, p)` | Argon2id (RFC 9106, version 0x13): `tag.len` bytes (4 or more) from a password and a salt (8 bytes or more), with `m` KiB of memory, `t` passes and `p` lanes, in `work` that you give (`argon2_work(m, p)` bytes) and that is wiped before it returns; `secret` and `ad` may be empty. 0, or a negative number for a parameter out of bounds: -1 the tag, -2 the salt, -3 `p`, -4 `m` (below 8 `p`), -5 `t`, -6 `work` too short, -7 an input of 4 GiB or more |
| `mlkem_keys`, `mlkem_wrap`, `mlkem_unwrap` | ML-KEM-768 (FIPS 203) |
| `x25519(out, k, u)` | X25519 (RFC 7748) |
| `ed25519_public(pk, secret)`, `ed25519_sign(sig, secret, m)`, `ed25519_verify(pk, m, sig)`; `ed25519_sign2`, `ed25519_verify2` with a label in front of `m`; `ed25519_sign_pk(sig, pk, secret, m)` and `ed25519_sign2_pk`, the signature and the public key at once (one multiplication less; the key is never taken from the caller, since a wrong one would give the secret away) | Ed25519 (RFC 8032): a key of 32 random bytes, signatures of 64 bytes; the time does not depend on the secret, and the compiler checks that for a key your program marks `secret` ([language](language.md)); nothing of the secret is left on the stack after a signature (`sha512` and `sha384` wipe their state, `lib/tests/wipe_test.al`) |
| `p256_public(pk, d)`, `p256_sign(sig, d, digest)`, `p256_verify(pk, digest, sig)`; `p256_keys_at`, `p256_ecdh_at` | ECDSA with P-256 and SHA-256 (the nonce of RFC 6979), ECDH; keys of 65 bytes (04, x, y), signatures r \|\| s of 64 |
| `p384_public(pk, d)`, `p384_sign(sig, d, digest)`, `p384_verify(pk, digest, sig)` | ECDSA with P-384 and SHA-384: a secret key of 48 bytes (1 to n - 1; -1 for another one), public keys of 97 bytes (04, x, y), signatures r \|\| s of 96 of the 48 bytes of SHA-384 (`p384_verify` takes a longer digest too, and is `true` or `false`). The nonce is that of RFC 6979, so the signatures are those of its tests (A.2.6). The key is marked `secret`, and nothing of it or of the nonce is left on the stack (`lib/tests/wipe_test.al`); a signature takes about 4 ms on an M-series Mac |
| `mldsa_keys(seed, pk, sk)`, `mldsa_sign(sig, sk, msg, ctx, rnd)`, `mldsa_verify(pk, msg, ctx, sig)` | ML-DSA-65 (FIPS 204): keys of 1952 and 4032 bytes from a seed of 32 random bytes, signatures of 3309; `rnd` 32 random bytes, or zeros for the deterministic variant. The seed, `sk` and `rnd` are marked `secret`: a program passes its own secrets without `public(...)`, and gets the public key and the signature as public bytes. Nothing of `rho''`, the masks `y` or the seed of the secret vectors is left on the stack (`lib/tests/wipe_test.al`) |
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

A key from a password. The salt is random and kept with what the key
locks; `m = 65536` (64 MiB) with `t = 3` is the second choice of RFC
9106, section 4:

<!-- check: run -->
```alang
import "lib/argon2.al"
import "lib/sys.al"

fn main() (r: i64) {
    let text: string = "correct horse battery staple"
    let pass: [u8] = view([u8], text, 28)
    let salt: [u8] = make([u8], 16)
    let ok = sys_random(salt)
    let none: [u8] = make([u8], 0)
    let key: [u8] = make([u8], 32)
    let work: [u8] = make([u8], argon2_work(65536, 1))
    let e: i64 = argon2id(key, pass, salt, none, none, 65536, 3, 1, work)
    println(e)                                          // 0
    // a salt of 4 bytes is too short
    println(argon2id(key, pass, salt[0..4], none, none, 65536, 3, 1, work))
    free(work)
    mut r = 0
}
```

```output
0
-2
```

The memory is yours to give (`make`, a `region`, memory kept for many
calls), so `argon2id` itself allocates nothing and cannot run out. It
computes the lanes one after the other, so the tag and the time are the
same on every system and on the web; `p` changes the tag, not the
speed. The password, the secret and the tag are marked `secret`, and the
compiler checks the time ([language](language.md)): the first half of
the first pass chooses the blocks it reads by a counter, and only after
it are they chosen by the data, which RFC 9106 wants (section 3.4) and
the code says with `public(...)`. 64 MiB with 3 passes and 1 lane takes
109 ms on an Apple M5 Max (101 ms as WebAssembly in deno), 238 ms on an
AMD EPYC 7B13 (Zen 3) with Linux; 256 MiB with 3 passes 471 ms and
989 ms; `openssl kdf ... ARGON2ID` takes about 80 ms and 165 ms for the
first.

The pieces, HMAC, HKDF, SHA-512, Ed25519, BLAKE2b and Argon2id came from
the project Links, with their tests: `lib/tests/sha256_check.py` against `hashlib`,
`hmac` and RFC 5869, `ed25519_check.py` against RFC 8032 and a second
implementation in Python (`ed25519_ref.py`), `blake2b_check.py` against
RFC 7693 and `hashlib.blake2b` (every length of the message to 1024
bytes, of the output and of the key), `argon2_check.py` against RFC
9106, a second implementation in Python (`argon2_ref.py`, on
`hashlib.blake2b`; 1 to 7 lanes, tags of 4 to 200 bytes, memories that
are no multiple of 4 `p`) and openssl, all also as WebAssembly.

`lib/cert.al` and `lib/overlay.al` are the overlay network of the daemons
([install](install.md#dfvmd-an-overlay-network-with-certificates)):
`cert_check(node, issuer, root, network, now)` checks a chain,
`ov_hello` and `ov_hello_check` show and check who each side of a
connection of `secure_new2` is, `ov_permits(me, "run", peer)` asks the
policy. Their tests (`cert_check.py`, `overlay_check.py`) read the
certificates a second time in Python, check the signatures with OpenSSL
and a second Ed25519, and change bytes.

`lib/secure.al` is what connects daemons ([install](install.md#dfvmd-other-daemons-and-groups));
its tests compare it with a second implementation in Python. Nobody
outside this project has reviewed it. Its pieces (`x25519`,
`secure_seal`, `secure_open`, `secure_stream`, `secure_tag`,
`secure_state`, and `mlkem_keys`, `mlkem_wrap`, `mlkem_unwrap` of
`lib/mlkem.al`) work on the web too, with the same results and the same
time for any secret; a connection needs sockets, which a page does not
have.

## One-time passwords

`lib/totp.al` makes and checks the codes of six or eight digits that an
authenticator app shows for an account: TOTP (RFC 6238), a code for each
step of 30 seconds of the time, and HOTP (RFC 4226), a code for each
value of a counter. A server makes a secret for an account once, gives
it to the app (an otpauth:// URI in a QR code, or the secret in base32
to type), keeps it, and checks the codes that the person types after the
password. An `Otp` is a secret and how its codes are made:

| Call | |
|---|---|
| `Otp::totp(key)`, `Otp::hotp(key, counter)` | an `Otp` with a copy of the key (bytes): SHA-1, 6 digits, steps of 30 seconds from 1970, what every app does without being told otherwise |
| `Otp::create(issuer, account)` | `Some(o)`: TOTP with a new random key of 20 bytes and its names; `None` when the system gave no random bytes |
| `Otp::parse(uri)` | `Ok(o)` from an otpauth:// URI (the Key Uri Format of Google Authenticator: its label, `secret`, `issuer`, `algorithm`, `digits`, `period`, `counter`), or `Err(text)` that says what was not right |
| `o.code(t)`, `o.text(t)`, `o.left(t)` | the code at the time `t` (seconds since 1970; HOTP: of `o.counter`) as a number, or -1; as text with its zeros (a new string); the seconds until it changes |
| `o.verify(text, t, window)` | takes the code that a person typed (spaces between its digits are passed over): its step or counter, or -1 |
| `o.uri()`, `o.secret_text()` | the otpauth:// URI, the key in base32 (new strings) |
| `o.name(issuer, account)`, `o.free()` | names the account (copies); wipes the key and gives the memory back |
| fields `key`, `alg` (`TOTP_SHA1`, `TOTP_SHA256`, `TOTP_SHA512`), `digits` (6 to 10), `period`, `t0`, `counter`, `hotp`, `issuer`, `account` | how the codes are made; set them after `Otp::totp` |

`o.counter` is the first counter (HOTP) or step of the time (TOTP) whose
code `verify` still takes. `verify` takes the codes of the steps from
`window` before the step of `t` to `window` after it (1 for the delay of
a network: RFC 6238, 5.2, asks for at most one step back), or of the
counters from `counter` to `window` ahead of it (RFC 4226, 7.4), and
moves `counter` past the code it took, so that no code is taken twice:
keep `counter` with the account, beside its key.

<!-- check: run -->
```alang
import "lib/totp.al"

fn main() (r: i64) {
    // the URI that an app reads from a QR code; the secret of RFC 6238
    let uri = "otpauth://totp/Example:alice@example.com?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Example&digits=8"
    let Ok(o) = Otp::parse(uri) else {
        return 1
    }
    println(o.text(59))                     // the code at 00:00:59 UTC on 1970-01-01
    println(o.left(59))                     // the seconds it stays
    println(o.verify("9428 7082", 59, 1))   // the step it is of
    println(o.verify("94287082", 59, 1))    // not twice
    println(o.counter)
    println(o.uri())
    o.free()
}
```

```output
94287082
1
1
-1
2
otpauth://totp/Example:alice%40example.com?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Example&digits=8
```

The functions under the methods are there for a program that keeps the
parameters itself:

| Call | |
|---|---|
| `hotp(key, c, digits, alg)` | the code of the counter `c`, or -1 for `digits` outside 6 to 10, an `alg` that is not one, or `c` below 0 |
| `totp_step(t, t0, period)` | the step of the time `t`: `(t - t0) / period`, or -1 |
| `hotp_find(key, code, from, to, digits, alg)` | the counter from `from` to `to` whose code is `code`, the first one, or -1 |
| `totp_code(text, digits)`, `totp_text(code, digits)` | the number of a code as a person typed it (exactly `digits` digits), or -1; a code as text with its zeros |
| `b32_put(b, bytes, pad)`, `b32_into(out, text)`, `b32_size(text)` | base32 of `lib/base32.al`: written at the end of a `Buf` (with `=` when `pad`), read (small letters, spaces and `-` are fine; the bytes, or -1) |

The key is marked `secret` (and so is the text that `b32_into` reads),
and the compiler checks that the time does not depend on it
([language](language.md)): the four bytes of the HMAC are taken from
every place and those of the right one kept with a mask, and the modulo
10^digits is made by subtraction with masks. `hotp_find` and `verify`
make and compare every code of the window, so their time does not tell
whether, or where, the code was right. The code that the person typed is
no secret, nor is whether it was right; the URI and `secret_text` show
the key, and say so with `public(...)`. Give `b32_into` a text that your
program also reads in other ways as `b32_into(out, public(text))`.

The tests, `lib/tests/totp_check.py`, check 3,813 things against the
values printed in RFC 4226 (appendix D) and RFC 6238 (appendix B),
against a second implementation on Python's `hmac` (random keys,
counters up to 2^63, times past 2038, every number of digits and every
hash), base32 against `base64.b32encode` and `b32decode`, and the URIs
against `urllib.parse`, also as WebAssembly. `examples/totp` has a
command-line authenticator (both sides: `new`, `code`, `verify` with a
file that keeps the counter) and the tables of the two RFCs made again
([its README](../../examples/totp/README.md)).

## TLS

`lib/tls.al` is TLS 1.3 (RFC 8446 and 9846), the server side and the
client side ([below](#the-client-side)). The server agrees
on keys that a quantum computer cannot read later: X25519MLKEM768 and
SecP256r1MLKEM768 (RFC 10024) and MLKEM768 first, then x25519 and
secp256r1 for older clients (`tls_classical(cfg, 0)` refuses those). A
client that can do a post-quantum group but sent no key for it is asked
for one (HelloRetryRequest). Records are encrypted with ChaCha20-Poly1305
when the client has it, else with AES-128-GCM, which every client of TLS
1.3 has, else AES-256-GCM with SHA-384 (`lib/aes.al`). The certificate is one of ECDSA with P-256 or P-384 (a PEM chain and its key,
PKCS #8 or SEC 1), which every browser takes, or of ML-DSA-65 (`mldsa65`
of draft-ietf-tls-mldsa; the key in PKCS #8 as OpenSSL 3.5 and later
writes it: the seed, the expanded key or both), whose signatures a
quantum computer does not break either. Call `tls_config_add` (or
`tls_config_files`) once for each: a client that offers `mldsa65` gets the
certificate of ML-DSA-65, the others the one of ECDSA. KeyUpdate and ALPN
(`http/1.1`) work; resumption, 0-RTT and client certificates do not.

A key of ECDSA signs with the scheme of its curve:
`ecdsa_secp256r1_sha256` (0x0403) for P-256, `ecdsa_secp384r1_sha384`
(0x0503) for P-384, and a client that does not offer it gets the alert
handshake_failure (every browser offers both). NIST deprecated P-256 at
the end of 2026 and disallows new signatures with it after 2027, while
P-384 stays longer, and certbot makes keys of P-384 by itself since its
version 5.11.0 (December 2026), at renewals too: such a key works as it
is (the library of 2026 refused it). A server has one key of ECDSA and one of ML-DSA-65; a
second key of a kind takes the place of the first. `tls_config_add`
refuses a key that is not that of the first certificate of its chain
("the key is not that of the first certificate of the chain"), which
before only the browser found out, and a file with no key that it signs
with gets the kinds it takes in `g_tls_err`; `tls_key_kinds()` names
them for a program to tell its operator ("ECDSA with P-256 (secp256r1)
or P-384 (secp384r1), ML-DSA-65"). For a new key of P-384:

```bash
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-384 -nodes \
    -keyout key.pem -out chain.pem -days 90 -subj /CN=localhost \
    -addext subjectAltName=DNS:localhost
certbot certonly --key-type ecdsa --elliptic-curve secp384r1 ...
```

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
(`0x0905` ML-DSA-65, `0x0403` ECDSA with P-256, `0x0503` ECDSA with
P-384), `tls_suite(t)` the cipher suite (`0x1303`, `0x1301`, `0x1302`).
`lib/tests/tls_check.py` checks it with the clients of OpenSSL 3.6,
Python and deno (rustls), every group, every cipher suite, the three
kinds of certificates with their keys in each form, keys that are not
those of the certificate, KeyUpdate and input that is not right. A
server of P-384 was also tried with Chrome 159, Firefox 162 and the TLS
of Safari (URLSession of macOS 27).

### The client side

`tls_client(cfg, name)` is the client side of a connection that is
already up: freshly made with `net_connect`, or after STARTTLS of a
protocol in plain text (read the server's answer to STARTTLS to its end
first, and nothing more). The configuration gives the roots that the
client trusts: `tls_config_system_roots(cfg)` (the file that
`SSL_CERT_FILE` names, else the system's file of them: on macOS that of
Homebrew or MacPorts when there is one, since `/etc/ssl/cert.pem` there
is older than the roots of the Keychain, which `security
find-certificate -a -p /System/Library/Keychains/SystemRootCertificates.keychain`
writes out), `tls_config_roots_file(cfg, path)`, or a store of
`lib/x509.al`. `tls_config_protocols(cfg, "h2,http/1.1")` offers
protocols (ALPN), and `tls_protocol(t)` is the one the server chose ("" for
none). The handshake runs in `tls_recv` as on the server's side;
`tls_recv_wait(t, fd, b, ms)` waits with poll for a program without
coroutines. Then `tls_send`, `tls_recv` and `tls_close`.

The client offers X25519MLKEM768 and x25519 at once, and secp256r1,
SecP256r1MLKEM768 and MLKEM768 when the server asks for one; the three
cipher suites; certificates of ECDSA (P-256, P-384), RSA (PSS, and
PKCS #1 v1.5 in certificates), Ed25519 and ML-DSA-65. The name goes to
the server (SNI) and is checked against the certificate (`x509_check` of
`lib/x509.al`: the signatures up to a root, the times, the uses, the
constraints, and the name in subjectAltName, with a wildcard for the first
label only). When something is wrong the handshake fails (-2) and
`g_tls_err` and `tls_alert(t)` say why (42 bad_certificate, 45
certificate_expired, 48 unknown_ca). It has been tried with the IMAP and
SMTP servers of Gmail, Outlook, Yahoo, Fastmail and iCloud. Not there:
TLS 1.2, resumption, certificates of the client.

<!-- check: compile -->
```alang
import "lib/tls.al"
import "lib/dns.al"
import "lib/str.al"

// The greeting of an IMAP server over TLS (port 993).
fn main() (r: i64) {
    mut r = 1
    let cfg: *TlsConfig = tls_config()
    if tls_config_system_roots(cfg) <= 0 { return }
    let addrs: [NetIp] = make([NetIp], 8)
    if dns_lookup("imap.example.com", 0, addrs) <= 0 { return }
    let fd: i64 = net_connect(&addrs[0], 993)
    if fd < 0 || !net_wait(fd, 4, 5000) || net_connected(fd) != 0 { return }
    let t: *Tls = tls_client(cfg, "imap.example.com")
    let b: *Buf = make(Buf)
    let e: i64 = buf_init(b, 4096)
    // the handshake, then "* OK ..."
    let k: i64 = 0 - 1
    while (tls_ready(t) == 0 || buf_len(b) == 0) && k != 0 - 2 && k != 0 {
        mut k = tls_recv_wait(t, fd, b, 10000)
    }
    if tls_ready(t) == 0 {
        println(g_tls_err)
        return
    }
    println(str_from(buf_view(b)))
    let bye: [u8] = str_bytes("a1 LOGOUT\r\n")
    mut k = tls_send(t, fd, bye.ptr, bye.len)
    mut e = tls_close(t, fd)
    mut e = net_close(fd)
    mut r = 0
}
```

`lib/x509.al` also stands on its own: `x509_store()` and
`x509_store_pem`, `x509_store_file` or `x509_system_roots` make a store of
roots, `x509_check(store, chain, name, now)` checks a chain (DER, the
server's certificate first) and gives 0 or what is wrong (1 not a
certificate, 2 no way to a root, 3 not valid at `now`, 4 not for the name,
5 not for a server), and `x509_parse` gives the parts of one certificate.
Revocation (OCSP, CRLs) and the logs of Certificate Transparency are not
checked. `lib/tests/tls_client_check.py` checks the client with openssl
s_server (every group, suite and kind of key, KeyUpdate, a request for a
certificate), the server of `lib/tls.al`, Python's ssl after STARTTLS, and
servers that are wrong; `x509_check.py` with chains that openssl makes;
`dns_check.py` with name servers in Python.

A certificate of ML-DSA-65 for a test, with OpenSSL 3.5 or later:

```bash
openssl req -x509 -newkey mldsa65 -nodes -keyout key.pem -out chain.pem \
    -days 365 -subj /CN=localhost -addext subjectAltName=DNS:localhost
```

Browsers do not take such certificates yet (December 2026: the code
points of ML-DSA in TLS wait for their RFC, and Chrome goes another way,
Merkle Tree Certificates), so a public server keeps one of ECDSA as
well.

## Passkeys

A passkey signs a user in without a password: a key pair that the
user's device makes for a site, whose private key never leaves it (or the
user's iCloud Keychain or password manager), and whose public key the
site keeps. `lib/passkey.al` is the site's side of WebAuthn Level 3, the
relying party: it makes the options that the page gives to the browser
(`web_passkey_create`, `web_passkey_get` of `lib/web.al`) or the app to
iOS (`ios_passkey_create`, `ios_passkey_get` of `lib/ios.al`), and
checks what comes back. All of it is JSON in the forms of WebAuthn, the
same from a page and from an app.

| Call | |
|---|---|
| `passkey_rp(id, name, origin)` | a relying party (`*PasskeyRp`): the RP ID (the domain of the site, `"example.org"`, or `"localhost"`), the name the user sees, and an origin answers may come from (`"https://example.org"`); `passkey_rp_origin(rp, origin)` adds one. Its fields: `verify` (`PK_VERIFY_PREFERRED`; `PK_VERIFY_REQUIRED` wants the user verified), `attestation` (`PK_ATTEST_NONE`; `PK_ATTEST_DIRECT` wants a certificate, and `roots`, an `*X509Store`, its root), `algs` (`[-8, -7, -257]`: EdDSA, ES256, RS256; also -35 ES384, -37 PS256), `timeout` (milliseconds), `why` (what was wrong) |
| `passkey_register_options(rp, b, user, name, display, exclude)` | the options of a new passkey as JSON at the end of the buffer `b`: `user` is the user handle (1 to 64 random bytes that stand for the user, not a name or an address), `exclude` the credential IDs the user has (`[[u8]]`); 0, or -1 |
| `passkey_register(rp, body, cred)` | the answer, checked: `PK_OK` and the new passkey in `cred` (a `*PasskeyCred`: `id`, `key`, `alg`, `user`, `count`, `flags`, `aaguid`, `attestation`, `transports`), or a reason |
| `passkey_login_options(rp, b, user, allow)` | the options of a sign-in: for the user handle `user` and the credential IDs `allow` of that user, or both empty for any passkey of the site (the user picks one) |
| `passkey_login_read(rp, body, a)`, then `passkey_login(rp, a, cred)` | the answer of a sign-in, read (`a.id` names the passkey: look it up), then checked against the passkey the site keeps, whose counter and flags it updates |
| `passkey_cred_put(b, cred)`, `passkey_cred_read(json, cred)`, `passkey_cred_free(cred)`, `passkey_assertion_free(a)` | a passkey as a line of JSON, to keep, and back |
| `passkey_apple_site(b, apps)` | the file `/.well-known/apple-app-site-association` that lets iOS apps (`"TEAMID.BUNDLE_ID"`) use the passkeys of the domain |

The reasons are `PK_BAD` (not the JSON, CBOR or data of WebAuthn),
`PK_CHALLENGE` (a challenge the server did not make, answered already,
or too old), `PK_TYPE`, `PK_ORIGIN` (another origin, or a page in a
frame of another: crossOrigin), `PK_RP` (another RP ID), `PK_USER` (the
user was not present, or not verified), `PK_KEY` (an algorithm the site
does not take), `PK_SIGNATURE`, `PK_ATTESTATION`, `PK_COUNTER` (the
counter went back: maybe a copy of the authenticator) and
`PK_CREDENTIAL` (the passkey of another user). Each challenge holds for
one answer; `rp` keeps them, so the calls of one `rp` come from one
thread (the coroutines of one scheduler).

<!-- check: run -->
```alang
import "lib/passkey.al"

fn main() (r: i64) {
    let rp: *PasskeyRp = passkey_rp("example.org", "Example", "https://example.org")
    let b = make(Buf)
    buf_init(b, 1024)
    let user: [u8] = [7, 1, 9, 4]       // random bytes of the user's own (sys_random)
    let none: [[u8]] = make([[u8]], 0)
    if passkey_register_options(rp, b, user, "ann", "Ann", none) == 0 {
        println("the options go to the page or the app")
    }
    // the answer: here one whose challenge the server did not make
    let answer: string = "{\"id\":\"AA\",\"rawId\":\"AA\",\"type\":\"public-key\",\"response\":{\"clientDataJSON\":\"e30\",\"attestationObject\":\"oA\"}}"
    let cred = make(PasskeyCred)
    let e: i64 = passkey_register(rp, str_bytes(answer), cred)
    println(e == PK_BAD)
    println(rp.why)
    mut r = 0
}
```

```output
the options go to the page or the app
true
the client data is not JSON of WebAuthn
```

What is checked is what WebAuthn says, section 7: the type, challenge
and origin of the client data, the hash of the RP ID, the flags of the
user's presence and verification and of backup, the algorithm of the
key, the attestation, the signature, the counter, and that the passkey
is the user's. Attestation: `"none"` (what browsers and iOS give unless
asked), `"packed"` (self, or by a certificate) and `"fido-u2f"` are
checked; with `PK_ATTEST_NONE` other formats (`"tpm"`, `"android-key"`,
`"apple"`) are taken without being read, and `cred.attestation` says
`PK_ATT_OTHER`. `examples/passkey/` has a whole server, its page and its
iOS app; [Web, iOS and C](hosts.md#passkeys-on-a-page) has the client
side. `lib/cbor.al` reads and writes CBOR on its own too (`cbor_at`,
`cbor_get_int`, `cbor_get_text`, `cbor_item`, `cbor_bytes`;
`cbor_put_int`, `cbor_put_bytes`, `cbor_put_text`, `cbor_put_map`, ...),
and `lib/base64.al` base64url (`b64url_put`, `b64url_get`,
`b64url_into`).

## Pages and apps

`lib/web.al` (with `web/page.js`) gives a program for `--target=web` the
elements of its page; `lib/ios.al` (with `ios/AlangKit`) gives a program
for iOS the views of its screen. Both work the same way: an element is a
number, a handler is a function or closure of one parameter, `main` sets
up the screen and returns, and handlers run one at a time afterwards.
Both talk to servers the same way too: requests with a method, headers
and a body (`web_request`, `ios_request`) and WebSockets (`web_ws`,
`ios_ws`), with the answer in a handler. [Web, iOS and C](hosts.md) has
both, with checked samples; `examples/web/notes.al` and
`examples/ios/notes.al` are the same app for a page and for a phone, with
the server `examples/net/notes_server.al`.

## Code in examples/

Not libraries, but code to copy from or import by path:

| Path | |
|---|---|
| `examples/lang/` | small programs of the language, a folder for each topic: `basics/`, `algorithms/`, `types/`, `memory/`, `concurrency/`, `graphs/`, `sockets/`, `routes/`, `modules/`, `compiler/` ([the map of the examples](../../examples/README.md)) |
| `examples/llm/`, `examples/llm/gemma4/cpu/`, `examples/llm/gemma4/mlx/` | the programs of `lib/llm`: every family of models, and Gemma 4 alone (`gemma4_fast`), each on the CPU, on Apple's GPU (`--backend mlx`) or on an NVIDIA GPU (`--backend cuda`); and Gemma 4 on the GPU through a library in C++ ([language models](#language-models)) |
| `examples/zkp/` | zero-knowledge proofs on the Ed25519 group |
| `examples/totp/` | one-time passwords: `authenticator.al` (a new secret and its otpauth:// URI, the code of now, a check of a code as a server does it, with a file that keeps the counter) and `vectors.al` (the tables of RFC 4226 and RFC 6238, made again) ([its README](../../examples/totp/README.md)) |
| `examples/passkey/` | accounts that sign in with passkeys: `server.al` (a server of `lib/passkey.al`: accounts, their passkeys, sessions), `web.al` (its page) and `ios.al` (the same as an iOS app) ([its README](../../examples/passkey/README.md)) |
| `examples/trie/` | two tables of routers and packet filters: Poptrie (the longest prefix of an IP address, IPv4 and IPv6) and Palmtrie (ternary keys: the rules of a packet filter), each with a lookup of many keys at once that is interleaved when the table is larger than the caches ([its README](../../examples/trie/README.md); [lookups that wait for memory](kernels.md#lookups-that-wait-for-memory)) |
| `examples/graph/`, `examples/playground/` | a graph over daemons and a page; an editor that runs alang in the page |
| `examples/web/`, `examples/ios/` | apps for the web and iOS (`examples/ios/gallery.al` shows every view of `lib/ios.al`; `notes.al` in both is an app that talks to a server) |
| `examples/agent/` | programs with language models: `ask.al` (one question, the answer as it comes), `assistant.al` (an agent on the terminal with a clock, a calculator, a folder to read and notes), `server.al` (a bot with its chat page), `pipeline.al` (two agents as nodes of a graph), and `tools.al`, the tools they share ([its README](../../examples/agent/README.md)) |
| `examples/mailagent/` | `mail_agent.al`: an agent that reads a mailbox over IMAP, lets a model (Gemma 4 E4B-it on this machine, or any other) write a summary of every mail, and keeps the list of what the mail asks of its reader; it waits for mail (IDLE), writes a briefing, and answers questions on the terminal or a page; `demo.sh` runs it on a mailbox of example mails ([its README](../../examples/mailagent/README.md)) |
| `examples/mlx/` | programs of `lib/mlx.al` on Apple's GPU: `matmul.al` (the product of matrices and its speed, in f32 and TF32), `mandelbrot.al` (a kernel of Metal written in the program), `attention.al` (a transformer's attention), each checked against alang on the CPU ([its README](../../examples/mlx/README.md)) |
| `examples/cuda/` | `bandwidth.al`: an NVIDIA GPU, a kernel of PTX written in the program, the speed of its memory ([its README](../../examples/cuda/README.md)) |
| `examples/fuse/` | file systems of `lib/fuse.al`: `hellofs.al` (only reads: a greeting, a clock, files of numbers and a link) and `memfs.al` (a file system in memory: files, directories, new names, links, permissions, times) ([its README](../../examples/fuse/README.md)) |
| `examples/mail/` | a small mail system: an SMTP server that delivers into Maildirs and mbox files, an IMAP server, an LDAP server of the users, and their clients (`smtp_client.al` writes mail with MIME, `imap_client.al` reads and moves it, `ldap_search.al`) ([its README](../../examples/mail/README.md)) |
| `examples/net/` | servers and clients: `udp_echo.al`, `quic_echo.al`, `smtp_mail.al` (each a server and a client), `http_get.al` (the HTTP client), and `notes_server.al`, an HTTP server with a JSON API, the files of a web app and a WebSocket that tells its page and its iOS app of every change ([its README](../../examples/net/README.md)) |
| `examples/lang/modules/stdlib.al` | an old collection (`str_len`, `memcpy`, `itoa`, `bubble_sort`, ...) written for the C bootstrap: its names clash with others (`str_len` is also in `lib/llm/text.al`), and most are a few lines to write yourself; prefer `lib/` |

## Pairings and BBS

`lib/bls12381.al` is the curve BLS12-381 that BBS, BLS signatures and
many proofs stand on. A context (`bls_new()`, read only afterwards, so
threads may share it) holds the constants; points, scalars and elements
of Fp12 are memory you give (`bls_g1_new(b)`, `bls_g2_new(b)`,
`bls_fr_new(b)`, `bls_gt_new(b)`; back with `bls_drop(a, size)`).

| Call | |
|---|---|
| `bls_fr_from_bytes(b, k, p, n)`, `bls_fr_to_bytes(b, out, k)`; `bls_fr_add`, `_sub`, `_mul`, `_inv`, `_neg` | scalars modulo r: `n` bytes big-endian (up to 64) taken modulo r; 32 bytes out |
| `bls_g1_mul(b, h, p, k)`, `bls_g1_msm(b, h, pts, ks, n)`, `bls_g1_add`, `bls_g1_neg`, `bls_g1_eq`, `bls_g1_base(b)` | points of G1: `k p`, and `k1 p1 + ... + kn pn` for `n` points and scalars one after the other, in a time that does not depend on the scalars (marked `secret`); the same for G2 (`bls_g2_*`) |
| `bls_g1_to_bytes(b, out, p)`, `bls_g1_from_bytes(b, p, s)` | 48 bytes compressed (G2: 96), as ZCash and BBS have them; reading gives -1 for bytes that are no point of the group |
| `bls_pairing_check(b, ps, qs, n)`, `bls_pairing(b, f, ps, qs, n)` | 1 when the product of the pairings e(P_i, Q_i) is 1; the product itself in Fp12 |
| `bls_hash_to_g1(b, p, msg, dst)`, `bls_expand_xmd(out, msg, dst)` | BLS12381G1_XMD:SHA-256_SSWU_RO_ and expand_message_xmd of RFC 9380 |

`lib/bbs.al` signs a list of messages once (the issuer), and the holder
makes any number of proofs from the signature, each showing the messages
it chooses and hiding the rest and the signature; no two proofs can be
related (draft-irtf-cfrg-bbs-signatures-14, BLS12-381-SHA-256):

| Call | |
|---|---|
| `bbs_new()`, `bbs_free(c)` | a context (it keeps the generators it has made; one per thread) |
| `bbs_keygen(c, sk, material, info, dst)`, `bbs_public_key(c, pk, sk)` | a secret key of 32 bytes from at least 32 random bytes; its public key of 96 |
| `bbs_message(c, out, msg)`, `bbs_messages(c, out, msgs)` | the scalar (32 bytes) of a message of bytes; a number can be a message as it is |
| `bbs_sign(c, sig, sk, pk, header, ms)`, `bbs_verify(c, pk, sig, header, ms)` | a signature of 80 bytes of the scalars `ms` (32 bytes each); 1 when it holds |
| `bbs_proof_gen(c, proof, pk, sig, header, ph, ms, shown, rand)`, `bbs_proof_verify(c, pk, proof, header, ph, shown_ms, shown)` | a proof (`bbs_proof_size(hidden)` bytes) that shows the messages of the indexes `shown` (ascending), bound to the presentation header `ph`; `rand` empty for the system's random bytes; 1 when it holds |
| `bbs_proof_challenge(proof)`, `bbs_proof_response(proof, k)` | the challenge and the response of the k-th hidden message, for a proof of your own beside it (pick its `m~` in `rand`, put your commitments into `ph`) |

<!-- check: run -->
```alang
import "lib/bbs.al"
import "lib/sys.al"

fn main() (r: i64) {
    let c: i64 = bbs_new()
    let material: [u8] = make([u8], 32)
    let ok = sys_random(material)
    let none: [u8] = make([u8], 0)
    let sk: [u8] = make([u8], 32)
    let pk: [u8] = make([u8], 96)
    let e: i64 = bbs_keygen(c, sk, material, none, none)
    mut e = bbs_public_key(c, pk, sk)
    // three messages: a school, a year as a number, a name
    let msgs: [[u8]] = [view([u8], "school A", 8), view([u8], "2026", 4), view([u8], "alice", 5)]
    let ms: [u8] = make([u8], 96)
    mut e = bbs_messages(c, ms, msgs)
    let header: [u8] = view([u8], "students/v1", 11)
    let sig: [u8] = make([u8], 80)
    mut e = bbs_sign(c, sig, sk, pk, header, ms)
    println(bbs_verify(c, pk, sig, header, ms))            // 1
    // show the school only, bound to the hash of a post
    let ph: [u8] = view([u8], "post 1234", 9)
    let shown: [i64] = [0]
    let proof: [u8] = make([u8], bbs_proof_size(2))
    mut e = bbs_proof_gen(c, proof, pk, sig, header, ph, ms, shown, none)
    println(bbs_proof_verify(c, pk, proof, header, ph, ms[0..32], shown))   // 1
    let other: [u8] = view([u8], "post 9999", 9)
    println(bbs_proof_verify(c, pk, proof, header, other, ms[0..32], shown))  // 0
    println(proof.len)
    mut e = bbs_free(c)
    mut r = 0
}
```

```output
1
1
0
336
```

The fields are kernels of digits of 26 bits (the products written out
by `lib/tests/bls12381_gen.py`); points are added with complete formulas
and multiplied in windows of 4 bits whose multiples are chosen with
masks; the pairing is the optimal ate pairing with the final
exponentiation to exactly (p^12 - 1) / r. The secret key, the signature,
the messages and the random scalars of a proof are marked `secret`.
`lib/tests/bls12381_check.py` checks the curve against a second
implementation in Python (`bls12381_ref.py`) and RFC 9380;
`bbs_check.py` checks BBS against every vector of the draft for the
ciphersuite (the proofs byte for byte) and `bbs_ref.py`, also as
WebAssembly. Times on an Apple M5 Max (Linux, AMD EPYC 7B13):

| | |
|---|---|
| a product of G1, of G2 | 0.9 ms, 3.2 ms (3.4 ms, 11.9 ms) |
| a pairing, a product of two | 9 ms, 12 ms (34 ms, 43 ms) |
| hashing to G1 | 1.0 ms (3.9 ms) |
| BBS of 10 messages: sign, verify | 5-7 ms, 13-25 ms (18 ms, 62 ms) |
| a proof of 10 messages, one shown: make, check | 10-17 ms, 16-30 ms (41 ms, 75 ms) |

## Zero-knowledge proofs

`lib/ristretto255.al` is the group of prime order of RFC 9496 on
edwards25519 (`r255_new()`, points of 320 bytes, scalars modulo l;
`r255_mul`, `r255_msm`, `r255_add`, `r255_encode`, `r255_decode`,
`r255_derive` of 64 uniform bytes). `lib/zkp.al` makes proofs over it or
over G1 of BLS12-381, whichever `zkp_new(ZKP_RISTRETTO)` or
`zkp_new(ZKP_BLS12381_G1)` names. Points are their encodings (32 or 48
bytes), scalars 32 bytes (little-endian for ristretto255, big-endian for
BLS12-381); every challenge comes from a transcript that starts with your
bytes, so a proof is bound to them (the hash of a post):

| Call | |
|---|---|
| `zkp_transcript_new(label)`, `zkp_transcript_free(t)` | a transcript; prover and verifier each start one with the same label |
| `zkp_commit(z, cv, v, r)`, `zkp_h(z, out)` | the Pedersen commitment v G + r H; H, hashed from its name |
| `zkp_schnorr_prove(z, t, proof, x, b, y, rand)`, `zkp_schnorr_verify(z, t, proof, b, y)` | knowledge of x with y = x b (64 bytes) |
| `zkp_eq_prove(z, t, proof, x, bs, ys, rand)`, `zkp_eq_verify` | the same x in two relations y1 = x b1, y2 = x b2 |
| `zkp_lin_prove(z, t, proof, bases, ys, xs, m, n, rand)`, `zkp_lin_verify` | n secrets in m relations Y_j = sum x_i B_(j,i); the three steps open (`zkp_lin_commit`, `zkp_lin_respond`, `zkp_lin_recommit`) to share a challenge with another proof, a BBS proof among them |
| `zkp_range_prove(z, t, proof, cv, v, gamma, bits, rand)`, `zkp_range_verify(z, t, proof, cv, bits)` | that the number v of cv = v G + gamma H lies in 0 .. 2^bits - 1 (8, 16, 32, 64; `zkp_range_size(z, bits)` bytes) |

`rand` is 64 random bytes for each random scalar, or empty for the
system's. The secrets are marked `secret` and multiplied with masks.
`lib/tests/ristretto255_check.py` checks the group against the vectors of
RFC 9496 and `ristretto255_ref.py`; `zkp_check.py` checks the proofs on
both groups byte for byte against `zkp_ref.py` (the reference of
`examples/zkp` carried over), with provers that cheat, proofs moved to
another transcript and changed ones, also as WebAssembly. A range proof
of 64 bits takes 217 ms to make and 26 ms to check on ristretto255 (G1:
567 ms and 83 ms) on an Apple M5 Max; on Linux, AMD EPYC 7B13, 528 ms and
63 ms (G1: 1.3 s and 192 ms). Its proof is 672 bytes (G1: 928).

## Language models

`lib/llm/` runs a language model as Hugging Face publishes it (a folder
with `config.json`, the safetensors file or files and `tokenizer.json`),
or as llama.cpp's GGUF file (one file with the settings, the tokenizer
and the weights in blocks of 4 to 8 bits), on every core of the CPU,
(safetensors) on Apple's GPU through MLX, or on an NVIDIA GPU through
CUDA. A program of it is three imports and a name:

<!-- check: skip -->
```alang
import "lib/llm/llm.al"        // the command line, the tokenizer, the chat, the server
import "lib/llm/cpu_mlx.al"    // the CPU engine, and the GPUs' (--backend mlx, cuda)
import "lib/llm/turns.al"      // the turns of the model whose tokenizer is read

fn be_name() (r: string) {
    mut r = "my_llm"
}
```

(not checked here: the program reads a model, and its imports take the
names `fail`, `put_str`, `trim` and other short ones, so it is a program
of its own, not a part of another; `examples/llm/llm.al` is this file.)
The library has `main`:

```bash
bash examples/llm/build.sh /tmp/llm
/tmp/llm ~/models/gemma-4-12B-it --chat
/tmp/llm ~/models/gemma-4-12B-it --chat --backend mlx       # on Apple's GPU
/tmp/llm ~/models/gemma-4-12B-it --chat --backend cuda      # on an NVIDIA GPU (Linux)
/tmp/llm ~/models/gemma-4-12B-it --serve --port 8080
/tmp/llm ~/models/gemma-4-12B-it --prompt 2,818,5279 --tokens 20
/tmp/llm ~/models/Muse-Glimmer-1.5-30B-INT4-Q4_K.gguf --chat --think off
```

The chat reads with the line editor
([above](#the-terminal-a-line-with-keys)): the keys of a shell, Up, Down
and Ctrl-R for the messages before (`--history FILE` keeps them from run
to run), Tab for its commands (`/clear`, `/help`, `/quit`). Enter sends
the message; Alt-Enter, Ctrl-J or a `\` at the end of the line starts a
new line in it, a pasted text keeps its lines, and a message that starts
with `"""` goes on until a line ends with `"""`. Ctrl-C stops an answer
that is being written (what the model said so far stays in the
conversation) and drops a line that is being typed; twice in an empty
line it ends the chat, as Ctrl-D does. Through a pipe every line is a
message.

The model may be one of the store ([above](#the-store-objects-and-names)):
`/tmp/llm store:models/gemma4-e4b-it --chat` reads the tree that
`dfvm-store put --link FOLDER --name models/gemma4-e4b-it` made of the
model's folder, each tensor where the store has it, and `config.json`
and `tokenizer.json` as entries of the tree. The name alone
(`models/gemma4-e4b-it`) does when no file or folder has that path.

`lib/llm/cpu.al` in place of `cpu_mlx.al` is the CPU engine alone.
`lib/llm/build.sh PROGRAM.al OUT` (which `examples/llm/build.sh` calls)
builds either: on a Mac with MLX (`bash tools/mlx/install.sh`, once;
below, "Apple's GPU: MLX and Metal") it links MLX into
the program (`tools/mlx/build.sh`), elsewhere it assembles it with
`dfvm-as --exec --host-stubs`, and there `--backend mlx` ends with "this
host has no function amx_gpu". `--backend cuda` needs nothing linked in:
on Linux with NVIDIA's driver it needs the relay of `lib/cuda.al` (`bash
tools/cuda/build.sh`, once; [below](#nvidias-gpus-cuda)).

| Family | `model_type` | Models |
|---|---|---|
| Gemma 4 | `gemma4`, `gemma4_unified` | E2B, E4B, 12B, 26B-A4B (experts), 31B |
| GLM-5 | `glm_moe_dsa` | GLM-5, 5.2, 5.3: latent attention, sparse attention, experts; fp8 weights in 141 files |
| DeepSeek | `deepseek_v3`, `deepseek_v32` | V3, V3.2 (from token numbers: their tokenizer is not there) |
| GLM-4.5 | `glm4_moe` | GLM-4.5, 4.6, 4.7 |
| Llama, Mistral | `llama`, `mistral` | Llama 2 and 3, SmolLM2, Mistral 7B (Llama 3 with its chat; the others from token numbers) |
| Qwen | `qwen2`, `qwen3` | Qwen 2, 2.5, 3 |
| Qwen 3.5 | `qwen3_5` | 0.8B, 2B, 4B, 9B, 27B: linear attention (Gated DeltaNet) in three layers of four, a gate on the attention of the fourth |
| Muse Glimmer | `muse_glimmer` | 30B and 1.5 30B (the text): a gate on every head's attention, windows of 2048 in three layers of four and no rotation in the fourth |

From a GGUF file (`general.architecture`): `gemma4` (E2B, E4B, 12B, 31B)
and `muse-glimmer`. The tensors get the names of Hugging Face's
checkpoints and the settings become those of `config.json`
(`lib/llm/gguf.al`), so a family reads both; the tokenizer comes from
`tokenizer.json` beside the file, or else from the file itself. Matrices
of Q4_K, Q6_K and Q4_0 blocks are multiplied as they lie in the file,
with the vector made 8-bit (builtins 122 to 125, `dfvm/ASSEMBLY.md`,
"Blocks of GGUF files"); Q8_0 becomes the engine's 8-bit copy without a
rounding; f32, f16 and bf16 as from safetensors files. Muse Glimmer 1.5
30B from Meta's Q4_K file (15.7 GB) on a Linux machine with 32 GiB and
2 cores (Zen 3): 1.6 tokens a second, about the speed of its memory;
Google's Q4_0 file of Gemma 4 E4B-it there: 8 tokens a second (5.3
from the bf16 file).

- The engine makes 8-bit copies of the matrices at the start (a byte a
  weight; an expert's when a token first takes it) and multiplies them on
  a team of threads; `--bf16` computes with the weights of the file. A
  model needs about as many bytes of memory as its matrices have weights:
  see the table in `examples/llm/README.md`.
- `--backend mlx` runs the same layers on Apple's GPU with `lib/mlx.al`
  (`lib/llm/mlx_engine.al`): the families without experts and latent
  attention (Gemma 4 E2B, E4B, 12B, 31B, Llama, Mistral, Qwen, Qwen 3.5;
  the others are refused with a message). Its matrices are 8-bit too (`mlx_quantize`,
  a scale and a bias for every 64 weights), or `--mlx-bits 4`, or the
  file's with `--bf16`; the vectors, norms, rotations and attention are
  f32. Gemma 4 E4B on an M5 Max: a prompt of 790 tokens in 0.5
  s (the CPU: 4.9 s), then 20 ms a token (4-bit: 13 ms; the CPU: 21 to
  24 ms). Qwen 3.5 4B: 779 tokens in 0.8 s (the CPU: 5.5 s), then 17 ms
  a token (4-bit: 11 ms; the CPU: 22 ms).
- `--backend cuda` runs the same layers on an NVIDIA GPU with kernels
  of its own (`lib/llm/cuda_engine.al`, through `lib/cuda.al`): the
  families without experts, latent and linear attention (Gemma 4 E2B,
  E4B, 12B, 31B, Llama, Mistral, Qwen 2 and 3, Muse Glimmer), from
  safetensors and from GGUF files. Its matrices are the CPU engine's
  8-bit numbers, made on the GPU, or the blocks of a GGUF file, and every
  product of them is the CPU's to the last bit; `--bf16` keeps the
  file's values. A token's numbers do not depend on the block it comes
  in. On an RTX PRO 6000 (Blackwell, 96 GB): Gemma 4 E4B-it reads a
  prompt of 790 tokens in 0.21 s and then writes a token in 7 ms (the
  CPU engine on 48 cores: 6.0 s and 42 ms); Muse Glimmer 1.5 30B from
  its Q4_K file: 0.53 s and 16 ms.
- The tokenizer reads `tokenizer.json` (BPE with byte fallback, as
  Gemma's; byte-level, as GLM's, Qwen's, Qwen 3.5's, Llama 3's and Muse
  Glimmer's, with GPT-4o's expression) and gives the ids of the
  `tokenizers` library. The chat and the server write the turns of the
  model: Gemma 4's, GLM's (with `<think>`), ChatML (Qwen 3.5's with
  `<think>`; `--think off` for none), Llama 3's, Muse Glimmer's (its
  system block; `--think off` answers at once, `--effort` sets its
  reasoning strength).
- The caches of keys and values are bf16 on both engines (`--cache
  f32`: the numbers of before), and a layer with a window (Gemma 4's
  local layers see the last 512 positions) keeps only the window and as
  much again (`lib/llm/cache.al`). So Gemma 4 E4B's cache is 16 KiB a
  position and 2 GiB for its 128K positions (it was 112 KiB and 14
  GiB): `--max-pos 131072`, and `--prompt @FILE` for a prompt of token
  numbers longer than a command line. On an M5 Max the GPU reads a
  prompt of 131,000 tokens in 165 s with 6.8 GiB of its memory and then
  writes a token in 40 ms.
- A layer of linear attention (Qwen 3.5) keeps a state of a fixed size
  instead of the keys and values of every position, so the engine keeps
  the states at a few positions and the tokens it ran: the server's next
  request, which shares only the start of the last, goes back to the
  latest of them before where the two part and runs the tokens from
  there again (`lib/llm/states.al`). A layer with a window goes back the
  same way when the positions it needs have moved out of its cache.
- `--serve` is OpenAI's `/v1/chat/completions` (streams, sampling, stop
  strings, an access list, an API key), a graph of coroutines on
  `lib/http.al`. A program in alang asks it with `lib/llmc.al`
  ([agents and bots](#agents-and-bots)); it takes no tools, so an agent
  gives them as text (`LLM_TOOLS=text`).
- A program with a forward pass of its own (another machine, another
  library) imports `llm.al` and a template and defines five functions
  (`be_start`, `be_forward`, ...): `lib/llm/README.md`, "The backend";
  `examples/llm/gemma4/mlx` does it with a library in C++.
- What is checked: the large models fit no development machine, so the
  engines are compared with Hugging Face's transformers on tiny models of
  every family's shape, to 2e-5 of every logit (the GPU's too, from f32
  files: to 1e-5; `bash lib/llm/tests/run.sh`, which needs python3 with
  torch and transformers). Gemma 4 E2B and E4B and Qwen 3.5 4B have run
  as real models (Qwen 3.5 4B with `--bf16`: transformers' next token at
  every position, its logits to 5e-6), and from GGUF files Muse Glimmer
  1.5 30B and Gemma 4 E4B-it; the others have not yet. GGUF files of the
  tiny models are written as llama.cpp writes them
  (`lib/llm/tests/gguf_model.py`), and the blocks they decode equal those
  of llama.cpp's gguf-py.

## Apple's GPU: MLX and Metal

`lib/mlx.al` gives a program on a Mac with Apple silicon the arrays of
[MLX](https://github.com/ml-explore/mlx) on the GPU. An `MlxArray` is an
array of numbers in the memory that the CPU and the GPU share; every
operation makes a new one, lazily as in MLX, and the GPU computes when a
result is read (`values()`, `read(out)`, `item()`) or evaluated
(`eval()`).

<!-- check: skip -->
```alang
import "lib/mlx.al"

fn main() (r: i64) {
    let x = mlx_random_normal([1024, 512], 1)            // 1024 rows of 512
    let w = mlx_random_normal([512, 256], 2).mul_s(0.05)
    let y = x.matmul(w).gelu().layer_norm(mlx_ones([256]), mlx_zeros([256]), 0.00001)
    let p = y.softmax(-1)                                 // each row sums to 1
    println(p.sum().item())                               // 1024.0
    let best = p.argmax(1).values()                       // a [f32] of 1024
    println(best.len)
    if !mlx_ok() { println(mlx_error()) }
    mut r = 0
}
```

A program that imports `lib/mlx.al` is built by `tools/mlx/build.sh
PROGRAM.al OUT`: the functions of the library are `extern fn` of a
bridge in C++ (`tools/mlx/alang_mlx.cpp`), so the program is assembled
for the C library (`dfvm-as --object --libc`) and linked with the bridge
and MLX's `libmlx.dylib`. `dfvm-as --exec` cannot build it.

MLX is its C++ library, with no Python, to build or to run.
`tools/mlx/build.sh` takes the first folder with `include/mlx/mlx.h` and
`lib/libmlx.dylib` of `MLX_PREFIX`, `~/.alang/mlx`, `/opt/homebrew`
(`brew install mlx`), `/opt/local` (`sudo port install mlx`) and
`/usr/local`, and the program finds `libmlx.dylib` and `mlx.metallib`
in that folder when it runs. `tools/mlx/install.sh [PREFIX]` builds MLX
from its source into `~/.alang/mlx` (or `PREFIX`): it needs `git`,
`cmake` and the compiler of Metal (`xcrun metal`; Xcode 26 downloads it
with `xcodebuild -downloadComponent MetalToolchain`), takes a few
minutes, and leaves about 270 MB. `MLX_VERSION` names another tag of
MLX than the one it was tried with.

```bash
bash tools/mlx/install.sh                  # once: MLX into ~/.alang/mlx
bash tools/mlx/build.sh --find             # the folder of MLX that build.sh takes
```

| | |
|---|---|
| making arrays | `mlx_array(data, shape)` (a `[f32]` and its shape, row by row), `mlx_array_i32`, `mlx_scalar(x)`, `mlx_zeros`, `mlx_zeros_of(shape, t)` (of the type `t`, `MLX_BF16` and the others), `mlx_ones`, `mlx_full(shape, x)`, `mlx_arange(start, stop, step)`, `mlx_eye(n)`, `mlx_random_normal(shape, seed)`, `mlx_random_uniform(shape, lo, hi, seed)`, `mlx_load(path)` (a file of NumPy, `.npy`), `mlx_concat(xs, axis)`, `mlx_where(c, a, b)` |
| element by element (with MLX's broadcasting) | `a.add(b)`, `sub`, `mul`, `div`, `maximum`, `minimum`, `pow`, `rem`; with a number `add_s(x)`, `sub_s`, `mul_s`, `div_s`; `eq`, `lt`, `gt`, `le`, `ge`, `ne` (arrays of `MLX_BOOL`); `neg`, `exp`, `log`, `sqrt`, `rsqrt`, `tanh`, `sigmoid`, `abs`, `sin`, `cos`, `square`, `floor`, `round`, `erf`, `relu`, `silu`, `gelu`, `recip`, `not`; `as_type(MLX_F16)` and the other types |
| matrices and shapes | `a.matmul(b)` (the last two dimensions; the others are batches), `t()`, `transpose(axes)`, `reshape(shape)`, `expand(axis)`, `slice(start, stop)`, `take(idx, axis)` |
| reductions | `sum()`, `mean()`, `max()`, `min()` of all; `reduce(MLX_SUM, axis, keep)` with `MLX_MEAN`, `MLX_MAX`, `MLX_MIN`, `MLX_ARGMAX`, `MLX_ARGMIN`, `MLX_PROD`, `MLX_LOGSUMEXP`; `sum_axis`, `argmax`; `softmax(axis)`; `rms_norm(w, eps)`, `layer_norm(w, b, eps)` |
| reading | `values()` (a new `[f32]`), `read(out)`, `read_i32(out)`, `item()`, `shape()`, `ndim()`, `dim(i)`, `size()`, `dtype()`, `save(path)` (`.npy`) |
| for models | `mlx_from_bytes(data, shape, type)` (an array of `MLX_BF16`, `MLX_F32`, ... from the bytes of a mapped file), `mlx_quantize(w, group, bits)` (an `MlxQuant`: `w`, `scales`, `biases`), `x.qmatmul(q)` (x q^T), `q.dequantize()`; `a.rope(dims, traditional, base, scale, offset)` and `a.rope_freqs(dims, traditional, scale, offset, freqs)` (the rotation of positions of [..., T, D]); `mlx_sdpa(q, k, v, scale, mask)` and `mlx_sdpa_causal(q, k, v, scale)` (attention, with fewer key heads than query heads); `a.slice_update(u, start, stop)` (a cache that grows in place when the old handle is freed first); `a.gelu_tanh()`, `a.geglu(b)`, `a.swiglu(b)` (one kernel each); `mlx_eval_all(xs)` |
| kernels of Metal | `mlx_kernel(name, inputs, outputs, source, header)` and `k.run(ins, shape, type, grid, group, templ)`, `k.run_many(...)` ([examples/mlx](../../examples/mlx/README.md#how-a-kernel-of-metal-is-written)) |
| the machine | `mlx_gpu()`, `mlx_use_gpu(false)` (MLX's CPU), `mlx_device_name()`, `mlx_device_info(key)`, `mlx_version()`, `mlx_memory()`, `mlx_peak_memory()`, `mlx_clear_cache()`, `mlx_set_cache_limit(bytes)`, `mlx_set_memory_limit`, `mlx_set_wired_limit`, `mlx_fast_f32(true)` (TF32 for products in f32 where the GPU has neural accelerators: two to four times as fast on an M5 Max, right to about 1%) |

The arrays live in the bridge; an `MlxArray` holds the number of one.
`a.free()` gives one back, and a mark gives back all that were made after
it: `let m = mlx_mark()`, then `mlx_release(m)`, but for those kept with
`a.keep()`. A call that fails (shapes that do not fit, a kernel that
does not compile, an array that was freed) gives the array 0 and keeps
its reason for `mlx_error()`; what is computed from the array 0 fails
too, so a chain is checked once at its end with `mlx_ok()` (and
`mlx_clear()` forgets the reason). `bash examples/mlx/tests/run.sh` checks
every operation against NumPy and runs the examples. The engine of
`lib/llm` on the GPU (`lib/llm/mlx_engine.al`, [language
models](#language-models)) is written with it; `examples/llm/gemma4/mlx` is
an older way, Gemma 4 through a bridge of its own with the whole forward
pass in C++.

## NVIDIA's GPUs: CUDA

`lib/cuda.al` gives a program on Linux an NVIDIA GPU at the level of
CUDA's driver: memory of the GPU, copies to it and from it, modules of
PTX (the GPU's assembly, which the driver compiles for the GPU it has)
and their kernels, and launches on a grid of blocks of threads. The
program writes its kernels as PTX in a string, or has them from CUDA C
with `nvcc -ptx` once (as `lib/llm/cuda_embed.sh` does for the engine of
`lib/llm`).

<!-- check: skip -->
```alang
import "lib/cuda.al"

fn main() (r: i64) {
    if !cuda_open() { println(cuda_error()); return 1 }
    println(cuda_device_name())               // NVIDIA RTX PRO 6000 Blackwell ...
    let xs = make([f32], 1024)
    let d = cuda_alloc(4096)
    cuda_put(d, xs.ptr, 4096)                 // to the GPU
    let m = cuda_module(PTX)                  // a text of PTX with a kernel "scale"
    let k = cuda_kernel(m, "scale")
    let args = [d, cuda_f32(2.5), 1024]       // an address, an f32, a number
    cuda_launch(k, 4, 1, 1, 256, 1, 1, 0, args)
    let ok = cuda_get(xs.ptr, d, 4096)        // waits for the kernel
    if !cuda_ok() { println(cuda_error()) }
    mut r = 0
}
```

A program of alang on Linux has no C library, and the driver of CUDA is
one: so a small relay of C makes the calls of the driver for the
program (`tools/cuda/alang-cuda-relay.c`). `cuda_open` starts it with a
socket; the program sends its commands in batches, and launches, copies
on the GPU and zeros wait in the batch until something needs an answer
(`cuda_alloc`, `cuda_get`, `cuda_module`, `cuda_kernel`, `cuda_sync`,
`cuda_flush`): a thousand launches are one message. The relay loads
`libcuda.so.1` when it runs, so it is built with `cc` alone, without the
CUDA toolkit, and the program itself is an ordinary executable of
`dfvm-as --exec`, which a Mac builds too (`--target=linux`).

```bash
bash tools/cuda/build.sh                   # once: ~/.alang/bin/alang-cuda-relay
```

| | |
|---|---|
| the GPU | `cuda_open()`, `cuda_device_name()`, `cuda_info(CUDA_MEMORY)` and `CUDA_SMS`, `CUDA_MAJOR`, `CUDA_MINOR`, `CUDA_DRIVER`, `CUDA_L2`, `CUDA_BUS`, `CUDA_MEM_CLOCK`, ...; `cuda_close()` |
| memory | `cuda_alloc(bytes)` (an address of the GPU, an `i64`), `cuda_free(d)`, `cuda_put(d, src, bytes)`, `cuda_put_f32(d, xs)`, `cuda_get(dst, d, bytes)`, `cuda_get_f32(xs, d)`, `cuda_copy(d, s, bytes)`, `cuda_zero(d, bytes)` |
| kernels | `cuda_module(ptx)`, `cuda_module_bytes(b)`, `cuda_kernel(m, name)`, `cuda_shared(k, bytes)`, `cuda_launch(k, gx, gy, gz, bx, by, bz, shared, args)`; parameters as words: addresses, numbers, `cuda_f32(x)`, `cuda_f64(x)` |
| order and time | `cuda_flush()`, `cuda_sync()`, `cuda_mark(n)` and `cuda_elapsed(a, b)` (the GPU's nanoseconds between two events), `cuda_clock()` and `cuda_result(i)` (the relay's) |
| failures | `cuda_ok()`, `cuda_error()` (the driver's words, and the compiler's for a module of PTX), `cuda_clear()` |

A failure (no GPU, no memory, a module that does not compile) keeps its
reason; the commands after it are left out until `cuda_clear()`, so a
chain is checked once at its end with `cuda_ok()`. A kernel that fails
shows at the next answer of the GPU, and the GPU's context is lost then.
The relay is found in `ALANG_CUDA_RELAY`, `$ALANG_HOME/bin`,
`~/.alang/bin` and `/usr/local/bin`; `ALANG_CUDA_DEVICE` chooses the GPU.
`host_has("cuda")` says whether the relay and NVIDIA's driver are here,
and the functions that reach the GPU say `needs(cuda)`, so a node of a
graph that calls them runs where there is one ([hosts that
fit](distributed.md#hosts-that-fit-mac-and-linux-mlx-fuse)).
`bash examples/cuda/tests/run.sh` runs `lib/tests/cuda_test.al`, the
kernels of `lib/llm` against the CPU's, and `examples/cuda`.

## What there is not

Write these yourself, or ask for them in the repository:

- TLS 1.2; the server side of HTTP/2; WebSocket over HTTP/2; HTTP/3;
- images and files in messages to a model, embeddings, and the tools of
  other programs over MCP;
- the attestations `"tpm"`, `"android-key"`, `"android-safetynet"` and
  `"apple"` of WebAuthn read and checked (a site that asks for none takes
  them unread), the metadata of FIDO (MDS), and security keys in an iOS
  app (`ios_passkey_*` has the passkeys of the device and of a phone
  nearby);
- sorted maps (a `Map` and a sort of its keys in a `Vec`);
- parsing numbers from text (a loop over the digits, see `atoi` in
  `lib/tests/http_test.al`); the text of numbers is `format`
  ([language](language.md#formatting));
- the names of months and days in a language, and the calendars other
  than the Gregorian one (`time_civil`, `time_zone_minutes` and
  `time_text` of `lib/time.al` give the Gregorian date and time of the
  place; `smtp_date` of `lib/smtp.al` and `mime_date` of `lib/mime.al`
  write the dates of mail). The files of a folder are there:
  `os_dir_open` of `lib/os.al`, and environment variables: `os_env(name)`
  ([build and run](build-and-run.md#arguments-input-output-and-status)).
