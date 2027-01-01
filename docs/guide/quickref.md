# alang quick reference

Load this page first. It is the language and the tools on one page, as
the compiler of this repository builds them; the other chapters of
`docs/guide/` have the details and checked samples.

## Tools

```bash
. ~/.alang/env.sh                       # ALANG_HOME, ALANG_COMPILER, DFVM_AS, PATH
parser src/main.al build/app.dfasm      # alang -> DFVM assembly (run from the project top)
dfvm-as build/app.dfasm build/app --exec                        # this machine
dfvm-as build/app.dfasm build/app --exec --target=linux --x86-64   # Linux; also --aarch64, --target=freebsd
dfvm-as build/app.dfasm app.wasm --exec --target=web            # WebAssembly
$ALANG_HOME/web/alang-web.sh src/main.al site --page index.html  # a site: the program, the scripts of web/, files.json
dfvm-as build/app.dfasm --run ARGS...   # run from memory, no file
```

- Install or update the tools: `bash $ALANG_HOME/docs/guide/install.sh`
  ([install](install.md)). It also installs `dfvmd` (the daemon that runs
  graphs over several machines), `dfvm-control` (the control plane of an
  overlay network of daemons), `dfvm-store` (the store of objects named
  by their hash) and `alang-verify` (contracts proved with Z3). A running
  `dfvmd` keeps its version: start every daemon of a graph again after an
  update, since the daemons of one graph must be of one version.
- An import looks next to the importing file, then in the folder the
  compiler runs in, then in `$ALANG_HOME` (`import "lib/json.al"` works
  anywhere once `~/.alang/env.sh` is sourced).
- Errors go to the standard error with status 1: `error: line N: ...` for
  the file that is compiled, `error: FILE: line N: ...` for an imported
  one. What the compiler does not know is an error, never a guess.
- A failed slice check prints `FILE:LINE: index I out of range for length
  N` and exits 101, a division by 0 `FILE:LINE: division by zero`. A
  crash prints `FILE:LINE: segmentation fault in F, address 0x0` and the
  calls, then ends by the signal (139 in a shell): [debugging](debugging.md#crashes).

## A program

<!-- check: run -->
```alang
import "lib/buf.al"
import "lib/os.al"

struct Point { x: i64, y: i64 }
enum Shape { Circle(i64), Square(i64), Empty }

let g_calls: i64 = 0                       // a global: a constant value
const MAX_SIDE = 1000                      // a constant: a name for a value

fn area(s: Shape) (r: i64) {
    match s {
        Circle(rad) => mut r = 3 * rad * rad,
        Square(side) => mut r = side * side,
        Empty => mut r = 0
    }
}

fn div_mod(a: i64, b: i64) (q: i64, rem: i64) {   // two results
    mut q = a / b
    mut rem = a % b
}

fn sum(xs: [i64]) (r: i64) {
    mut g_calls = g_calls + 1
    mut r = 0
    for x in xs {
        mut r = r + x
    }
}

fn main(args: [string]) (r: i64) {
    let p: Point = Point { x: 3, y: 4 }
    mut p.x = p.x * 10
    let xs: [i64] = make([i64], 5)
    for i in 0..xs.len {
        mut xs[i] = i * i
    }
    let (q, rem) = div_mod(17, 5)
    let k: i64 = 2
    let scale = |v: i64| v * k              // copies k
    let b = make(Buf)
    buf_init(b, 64)
    buf_str(b, "p.x=")
    buf_num(b, p.x)
    buf_str(b, " sum=")
    buf_num(b, sum(xs[1..4]))
    buf_str(b, "\n")
    os_write(os_stdout(), buf_view(b))
    println(area(Circle(2)) + area(Square(3)))
    println(q * 10 + rem)
    println(scale(21))
    if p.y > 3 && args.len == 1 {
        println("one argument")
    } else {
        println("other")
    }
    let i: i64 = 0
    while i < 3 {
        mut i = i + 1
    }
    println(i + g_calls)
    mut r = 0
}
```

```output
p.x=30 sum=14
21
32
42
one argument
4
```

## The language in brief

| | |
|---|---|
| comments | `// to the end of the line`, `/* over lines */`; block comments nest: `/* a /* b */ c */` is one |
| lines | a statement ends with its line; an expression goes on when its line ends with an operator or `,`, when the next begins with `+`, `==`, `.` and the like, and inside `( )` `[ ]`; a line that begins with `-` `*` `&` `(` `[` is a new statement |
| declare | `let x: i64 = 0` (type optional: `let x = 0`) |
| assign | `mut x = x + 1`, `mut a[i] = v`, `mut p.x = v`; also `+= -= *= /= %= &= \|= ^= <<= >>=` with `mut` |
| numbers | `42`, `-7`, `0xff`, `0b101`, `'a'`, `1.5`, `2e-3`; no `1_000` |
| types | `i8`...`i64`, `u8`...`u64` (arithmetic in 64 bits, cut to its type when stored; a wider type into a narrower needs `u8(n)`), `f64`, `f32`, `bool`, `string` (a C string's address), `[T]` slices, `chan<T>`, `msg`, structs, enums, `*T` (an address) |
| conversions | by themselves: a whole number into a type that holds all its values, whole number to float, `f64` to `f32`, `bool` to a number, `i64` to an address or `string`; written: `i64(x)` of a float, a string, an address, an enum; `u8(x)` (a wider whole number into a narrower type: its low bits), `f64(n)`, ...; `n != 0` for a `bool` |
| scope | a variable lives in its block; no shadowing: a `let` of a name that is there is an error |
| words | not names: `await break continue coro else enum extend extern false fn for graph if import in let loop match mod mut package pipeline pub return route struct true use while yield` |
| functions | `fn f(a: i64, b: f64) (r: i64) { ...; mut r = ... }`; `(q: i64, rem: i64)` for two results, `let (a, b) = f()`; `return` alone ends |
| generics | `fn max<T: Comparable>(a: T, b: T) (r: T)`: one copy for each list of types (`max(3, 7)` is `max<i64>`); the types come from the arguments, else from the place of the result (`let z: f64 = zero()`); `[T]`, `make([T], n)` in the body; `let f: fn(i64, i64) (i64) = max` |
| constraints | `<T: Numeric>` numbers: `+ - * /`, `T(x)`, `<`; `Comparable` numbers: `< <= > >=`; `Hashable` whole numbers, `bool`, `string`: `==`; `Display` those and floats: `print`; `T: Numeric + Hashable` whole numbers: `% & \| ^ << >>`; without one, only passed on; no traits of the program's own |
| main | `fn main(args: [string]) (r: i64)` (`args[0]` the program, `args.len`) or `fn main()`; the result is the exit status, none for 0; `os_args()` is `args` anywhere |
| control | `if c { } else if d { } else { }`, `while c { }`, `for i in 0..n { }`, `for i in 0..=n { }`, `for x in slice { }`, `loop { }`, `break`, `continue` |
| conditions | `&& \|\| !` on `bool`s; `a && b` computes `b` only when `a` holds, `a \|\| b` only when it does not |
| match | `match v { 0 => stmt, -1 => { ... }, _ => stmt }` on numbers, characters, strings, `bool`s, enum variants and structs, with the patterns below; an arm for every value: `_`, every variant and its values, or `true` and `false` |
| values | `let v = if c { 1 } else { 2 }`, `mut v = match n { 0 => 5, _ => 6 }`, `return if ...`; also as the last statement of a function |
| structs | `struct P { x: i64, y: i64 }`, `let p: P = P { x: 1, y: 2 }`, `let q: P` (all 0), `P { x: 1 }.x`; values: copied by assignments, calls, results, closures and channels; `[P]`, `g: P = P { ... }`; no `==` |
| addresses | `let n = make(Node)` (a `*Node`, all 0), `n.next.val`, `*n`, `mut *n = v`, `&s[i]`, `&n.val`, `n == 0`, `free(n)`, `__size_of(T)`; no `&x` of a variable |
| enums | `enum E { A(i64), B, C(i64, string) }`, `match e { A(v) => stmt, B => { ... }, C(n, s) => ... }`; a variant holds no value, one (also a struct or a slice) or several; a value is words like a struct (no memory) |
| patterns | `Some(Rect(w, _))`, `Point { x: 0, y }` (`..` for the other fields), `'0'..='9'`, `0..10`, `'a' \| 'e'`, a small-letter name takes the value, `_`; a guard `n if n < 0 =>`; `if let Some(v) = o { } else { }`, `while let Some(j) = next(q) { }`, `let Some(v) = o else { return None }`, `let Point { x, y } = p`; every value needs an arm and every arm must be able to run |
| generic types | `struct Pair<A, B> { a: A, b: B }`, and `Option<T>` of the prelude: `Pair<i64, f64>`, `Option<string>` are copies with those types; `Pair { a: 1, b: 2.5 }`, `Some(3)` take their types from their parts, `let o: Option<i64> = None` from the place; `*Node<T>`, `[Pair<i64, f64>]`, `Option<Option<i64>>`; the name without types is the old unchecked form |
| prelude | in every program: `enum Option<T> { Some(T), None }`, `enum Result<T, E> { Ok(T), Err(E) }`, `unwrap_or(o, d)`, `ok_or(o, e)`, `map_err(x, f)`, `is_some`, `is_none`, `is_ok`, `is_err`; a program declares no enum, struct or variant of these names |
| errors | `fn f() (r: Result<i64, string>) { let n = g()? Ok(n + 1) }`: `g()?` is what `Ok` holds, or `f` returns the `Err` (also into another copy whose `Err` is the same type); on an `Option`, `o?` is what `Some` holds, or the function returns `None`; a Result that nothing looks at is an error, `let _ = g()` drops one |
| tests | `test fn add() { assert(add(1, 2) == 3) }` next to the code, left out of builds; `parser --test prog.al` runs each test of `prog.al` in a process of its own, `test add ... ok`, status 1 when one failed; `parser --test prog.al t.dfasm` writes them |
| contracts | `fn f(x: i64) (r: i64) requires x >= 0 ensures r > old(x) { ... }`, `while i < n invariant i <= n decreases n - i { }`, `assert(c)`; `parser --verify prog.al prog.dfasm` proves them with Z3 and builds without the proved checks; checked when the program runs, exit 101 (`--no-contract-check`); proved before it runs by `alang-verify prog.al` (Z3); `alang-verify prog.al prog.dfasm` builds without the checks it proved |
| secrets | `fn f(key: [u8]) (r: i64) secret key { ... }`: the compiler checks that the time does not depend on `key` (no branch, index, address, `/` or `%` on it); `public(e)` says that a value may be known |
| slices | of any type; `make([T], n)` (zeroed; `free(s)` gives it back), `[1, 2, 3]` (new, of those values; `let b: [u8] = [1, 2]`), `view([T], ptr, n)`, `s.len`, `s.ptr`, `s[a..b]`, `s[a..]`; indexes checked |
| closures | `\|x: i64\| x * k`, `\|x: i64\| (r: i64) { ... }`; capture by copy; call `f(x)`; the type of a function value is `fn(i64, f64) (f64)` (`fn(i64)` gives nothing): `fn apply(f: fn(i64) (i64), x: i64) (r: i64) { mut r = f(x) }` |
| builtins | `__NAME(...)` are for the libraries: a program uses `lib/os.al`, `lib/str.al`, `lib/time.al`, `lib/sys.al` and the names below ([builtins](builtins.md#for-programs)) |
| memory | `make`, `free`, slices, `region { }`; `sys_mem_peak()` (most held, bytes) |
| time, random | `time_clock_ns()` (to measure), `time_now_ns()` (since 1970, UTC) of `lib/time.al`; `sys_random(buf)` (`true`: random bytes of the kernel in `buf`) of `lib/sys.al` |
| files | `lib/os.al`: `os_open(path)`, `os_create(path)`, `os_read(fd, buf)`, `os_write(fd, bytes)`, `os_write_str(fd, s)`, `os_read_file(path)`, `os_close(fd)`, `os_seek_end(fd, 0)`, `os_sync(fd)`, `os_stdout()` |
| regions | `region { ... }`: `make` and new strings in the block go back at its end (also at `return`, `break`, `continue`); what may be its memory cannot leave it, numbers can; `Vec::new_in(region_arena())` and `Map::new_in(region_arena())` make a list or map in it |
| lists, maps, sets | `lib/vec.al`: `let v: *Vec<i64> = Vec::new()`, `v.push(x)`, `v.pop()` (an `Option`), `v.get(i)`, `v.items()` (a `[T]` for `for`), `v.sort(\|a: i64, b: i64\| a < b)`; `lib/map.al`: `let m: *Map<string, i64> = Map::new()`, `m.put(k, v)`, `m.get(k)` (an `Option`), `m.get_or(k, d)`, `m.remove(k)`, `m.keys()`, `m.values()` in the order they came; `lib/set.al`: `s.add(x)`, `s.has(x)`; keys are whole numbers, `bool` or strings, hashed by `hash(x)` |
| methods | `impl Point { fn len2(self) (r: i64) { ... } fn move_by(self: *Point, d: i64) { ... } fn origin() (r: Self) { ... } }`: `p.len2()`, `q.move_by(1)` (`q` an address, or a field behind one), `Point::origin()`; `impl<T> Stack<T> { ... }` for a generic one; `o.unwrap_or(d)`, `x.is_ok()` of the prelude; no traits |
| print | `println(x)`, `print(x)` of numbers, floats (shortest exact digits), `bool`s (`true`, `false`) and strings |
| format | `format("{name}: {n} items, {p.x:>8.3} {s:?}")` a new string; in the braces a name, a field, or `{}` for the next value after the text (`format("{} + {}", a, b)`); spec `[[fill]align][+][#][0][width][.precision][x\|X\|o\|b\|?]` as in Rust (`{n:05}`, `{n:#x}`, `{x:.2}`, `{s:*^9}`); `println(format(...))` makes no string; `buf_format(b, "...")` into a `*Buf` of `lib/buf.al`; `{{` `}}` one brace; the compiler checks names, types and specs |
| strings | `a == b`; `lib/str.al`: `str_len`, `str_cmp`, `str_at`, `str_cat`, `str_of_int`, `str_of_f64`, `str_bytes`, `str_find` (new strings, also of `format`, go back with `str_free(s)`) |
| imports | `import "lib/json.al"`, `import "src/util.al"`: next to the importing file, then the folder the compiler runs in, then `$ALANG_HOME`; each file once |
| coroutines | `coro f(n: i64) (r: i64) { ... yield v ... }`, `coro_new(f, args)`, `coro_resume(c)`, `coro_done(c)` |
| channels | `chan_new(n)`, `chan_send(c, v)` / `chan_recv(c)` (wait in a coro), `for v in c` (in a coro), `chan_close(c)`, `chan_free(c)` (memory back) |
| select | `select { v <- a => ..., out <- x => ..., after(100) => ..., _ => ... }`: the first arm in order that can go; `after(MS)` when none could for MS ms, `_` when none can at once (no wait); a coroutine waits on all channels without a processor, `main` and functions wait on the thread; a closed channel lets no arm go, and with every channel closed and no `after` or `_` the select runs no arm |
| scheduler | `sched_new()`, `sched_spawn(q, c)`, `sched_workers(q, 0)`, `sched_run(q)`; `io_wait_read(fd)`, `io_wait_write(fd)` in a coro; `io_wait_read_for(fd, ms)` / `_write_for` (0: the time passed), `io_wait_read_until(fd, t)` |
| threads | `par_for(n, f, ctx)` with `f(start, end, ctx)`, `atomic_add(p, v)`, ...; a scheduler with workers (`sched_workers`) runs coroutines on threads |
| graphs | `graph main { e = chan<i64>(8)  a(n) \|> e \|> b[4] \|> c }` (with `lib/graph.al`, which the compiler adds), a coroutine that yields its edges: `coro c(from: chan<i64>) (a: stream<i64>, b: stream<Point>) { for v in from { yield a <- v } }`, ports in the signature: `coro c(from: stream<i64>, k: i64) (a: stream<i64>)`, `graph g(from: stream<i64>) (to: stream<i64>) { ... }`, ports by name: `x \|> c \|> (b: e2, a: e1)`; an edge that starts with values: `back = chan<i64>(1, first: [0])`, `back \|> delay(0) \|> acc`; a global that two nodes share and one changes is an error (`graph_threads(1)` allows it); `PROGRAM --graph-stats` prints where the time goes, `@host/node`, `@group[]/node`; edges of any type (`chan<Point>`, `chan<string>`, `chan<[i64]>`), between hosts numbers, `bool`, `msg` and structs of numbers; a graph as a node: `graph part(from: chan<i64>, to: chan<i64>, k: i64) { from \|> b(k) \|> to }`, `a(n) \|> part(3) \|> c`; a new coroutine or graph for every value: `conns(port) \|> spawn serve[64](k) \|> jobs` (`serve` gets the edges it writes, `k`, then the value), on the hosts of a group `nums \|> @workers[]/spawn steps[8] \|> counts`; a graph whose parameters are all values is a function too, `let e: i64 = total(10, at)` runs it; parts of the library: `source("stdin")`, `sink("stdout")`, `map(F)`, `filter(F)`, `reduce(F, FIRST)`, `scan(F, FIRST)`, `delay(V)`, `broadcast`, `merge`, `concat`, `split(F)`, `route(F)`, `zip(F)`, `combine_latest(F)`, `join(KA, KB, N, F)`, `window(N)` (slices to `free`), `ticks(MS)`, `window_ms(MS)`, `timeout(MS, V)`, `debounce(MS)`; sources `"udp:PORT"`, `"listen:PORT"` (descriptors for `spawn`), lines on an edge of `string`; a `route` of the program as a node; an edge that drops when full: `chan<T>(8, full: drop_oldest)`, `drop_new`, `latest`; options in the brackets: `f[4, ordered]`, `f[8, by key]`, `f[fail: skip]`, `fail: restart(3, 1000)`, `fail: errors` (an edge of strings), `f[4, by key, state]` (the last parameter `st: *S`, a struct that the library keeps for each copy and gives back after a failure; a source with state yields to one edge and changes its state after the yield); checkpoints of the whole graph in a file, from which a program that was killed goes on: `let k: i64 = graph_checkpoint("file:run.ck", 60)` in the graph, `PROGRAM --graph-checkpoint=file:PATH,SECONDS` or `=off`; `f[4, ordered, memo]` (a function of one value whose calls the store remembers: a call that was done is not done again; no clock, file or changing global in it; on another host or a group, `@workers[]/f[0, memo]`, the machine that starts the graph keeps the calls), `sink("store:NAME")` and `source("store:NAME")` (the values as a blob, references as a tree of the store; the name moves when the graph has ended well); what the host must have: `fn f(x: i64) (r: i64) needs(linux, "ssd")`, `extern fn amx_add(...) (...) needs(mlx)`, `f[needs(x86_64 \| aarch64)]`, carried through calls (`if host_has("mlx") { ... }` and an `if` of `__target_os()` do not count), checked by each daemon (`dfvmd --has ssd`); files, sockets, processes and the store stay on the machine that starts the graph (`here`); a function that gives `Result<T, E>` writes two edges, `parse \|> (good, bad)`; `graph_eval(stage(3), [1, 2])` in a test; `PROGRAM --graph-record=FILE` / `--graph-replay=FILE`, `--graph-tap` |
| kernels | `kernel fn dot(a: [f32], b: [f32]) (r: f32) { let acc: f32x8 = 0.0 ... load(f32x8, a, i) ... sum(acc) }`; a loop `while i < keys.len { ... mut out[i] = v  mut i = i + 1 }` whose turns are independent runs several turns at once while they wait for memory; `let st: [u32] = frame([u32], 64)` is memory of the frame, a turn's own |
| bits | `popcount(x)`, `clz(x)`, `ctz(x)`: the 1 bits, the 0 bits above the highest and below the lowest 1 bit (64 for 0); `prefetch(p)` |
| host | `extern fn name(x: i64) (r: i64)`, `export fn name(...)` (web, iOS, C) |

## The things that go wrong most

1. Types are checked, but not what is kept in an `i64`: an address or a
   word of memory. Give a value its own type: `*T`, `string`, `[u8]`,
   `fn(i64) (i64)`.
2. A float goes into a whole number only with `i64(x)`, and conditions are
   `bool`s: `if n != 0`.
3. A `let` in a block is gone behind the block: declare the variable before
   it and assign it with `mut`.
4. Structs are copies: `let a = s[0]` and `mut a.x = 1` leave `s[0]` as it
   was; write `mut s[0].x = 1`, or take the address `&s[0]`.
5. There are no exceptions: a function that can fail gives a
   `Result<T, E>` (or an `Option<T>`), which every program has from the
   prelude and does not declare, and `f(x)?` passes its `Err` (or `None`)
   on; many functions of the libraries give negative numbers, checked by
   hand.
6. `if` and `match` give a value only behind `let v =`, `mut v =` and
   `return`, and at the end of a function; not as an argument.
7. Nothing is freed for you: `make(T)` and `make([T], n)` need a `free`,
   and a `str_cat` or `format` in a loop a `str_free(s)`, unless
   they are made in a `region { }`, which gives them all back at its end
   (`println(format(...))` makes no string).
8. An import looks next to the importing file before the folder the
   compiler runs in and `$ALANG_HOME`.

[Pitfalls](pitfalls.md) has the whole list.

## Libraries (`lib/`)

`os`, `str`, `time` and `sys` (files, strings, clocks, random bytes: the
names over the `__` builtins; `time_zone_minutes(s)`, the time of the
device's place), `buf` (growing buffers), `lineedit` (a
line from the terminal with the keys of a shell: `ed.read("> ")`, texts
of several lines, Ctrl-C that stops an answer; `term` below it), `vec`, `map`,
`set` (lists, hash maps, sets, with methods), `json` (parse to a tape,
write), `net` (TCP for coroutines, a wait for several sockets, IPv6, access lists), `udp`, `dns`
(addresses, TXT, MX and PTR records), `http` (server), `ws` (WebSocket
server), `httpc` (HTTP/2 and HTTP/1.1 client, with `hpack`), `quic`
(QUIC, client and server), `sse` (server-sent events), `proc` (start
programs; SIGTERM and its like as bytes on a socket), `fuse` (file systems in user space: a tree of files that the
program answers for, mounted on Linux, FreeBSD and macOS), `spawn`
(coroutines that free their memory), `msg` and `graph` (graphs), `perf`
(what a stretch of code costs: time, instructions, cycles); mail: `smtp` (client and server, with a password or a token of OAuth 2.0), `imap` (client), `imapd`
(server, over Maildir), `sasl` (the responses with a token of OAuth 2.0), `mailbox` (mbox, Maildir, MH), `ldap` (client,
server, filters, LDIF, a directory in memory), `mail`
(header fields, addresses), `mime` (the parts of a mail), `mailtext` (a
mail as a person reads it: its text without tags and quotes, its date),
`charset` (mail and web character sets to UTF-8), `base64` (and
base64url), `spf`, `dkim` (checks, and
signing), `dmarc`, `mailauth` (all three, Authentication-Results);
`cbor` (CBOR, read and written), `passkey` (passkeys: the server side of
WebAuthn, for `web_passkey_*` and `ios_passkey_*`);
`store` (objects named by their hash: `store_put(xs)` gives a `Ref<T>`
of five numbers, `r.view()` maps it; trees, names that swap, pins, a
collector, the memo table of calls that need not run again;
`dfvm-store` in the shell), `graph_store` (the store in a graph, which
the compiler adds: `sink("store:NAME")`, `source("store:NAME")`, nodes
that say `memo`, also on other hosts, whose calls the machine that
starts the graph keeps), `blake3` (also large inputs on
every processor, and proofs of ranges);
`sha256` (and HMAC, HKDF), `sha512` (and SHA-384, HMAC-SHA512), `sha1`
(and HMAC-SHA1), `sha3`, `blake2b`, `argon2` (Argon2id, for passwords),
`totp` (one-time passwords: `Otp::parse(uri)`, `o.text(time_now_s())`,
`o.verify(code, t, 1)`; HOTP, otpauth:// URIs), `base32`, `aes` (AES-GCM), `mlkem`, `secure`
(encrypted connections), `ed25519`, `p256`, `mldsa`, `bigint`, `rsa`
(checks, and signatures in constant time), `p384` (signatures in
constant time, and checks), `x509` (Web PKI),
`tls` (TLS 1.3 server and client, post-quantum; certificates of P-256,
P-384 and ML-DSA-65), `cert` and `overlay`
(the certificates and the nodes of an overlay network of daemons),
`bls12381` (pairings),
`bbs` (BBS signatures and their proofs), `ristretto255`, `zkp`
(commitments, Schnorr, range proofs); `llmc` (language models:
`Llm::openai(url, key, model)`, `llm.ask(chat, tools)`), `agent`
(`a.tool(...)`, `a.ask(question)`), `bot` (`bot.console()`,
`bot.serve(address, port)`), `mailagent` (a model reads a mailbox:
`ma.sync("INBOX")`, summaries, the list of tasks), `llm/` (a language
model on the CPU, on Apple's GPU with `--backend mlx`, or on an NVIDIA
GPU with `--backend cuda`, from its safetensors or GGUF file; a cache of bf16, Gemma 4's 128K positions with
`--max-pos 131072`), `mlx` (arrays and kernels of Metal on Apple's GPU, built
by `tools/mlx/build.sh`), `cuda` (memory and kernels of PTX on an NVIDIA
GPU, through the relay of `tools/cuda`), `kernels` (vector kernels); `web` (page:
elements, events, requests, files, the camera, video, passkeys, the
service worker), `web_worker` (a program in a worker of the page, which
may wait), `ios` (screen: views, a conversation, the camera and
pictures, files, video, the position, secrets of the Keychain,
addresses that open the app; `ios_main(f)` from any thread).
No fixed number of digits for floats: [libraries](libraries.md).
`lib/README.md` is the map of every file of `lib/`.

## Where to look

| Need | Chapter |
|---|---|
| install, update, dfvmd setup and services | [install](install.md) |
| build per target, project layout, arguments, environment | [build and run](build-and-run.md) |
| every construct with a sample | [language](language.md) |
| contracts, proofs with Z3, constant time for keys | [contracts](language.md#contracts) |
| coroutines, channels, sockets, threads, graphs | [concurrency](concurrency.md) |
| every builtin | [builtins](builtins.md) |
| libraries | [libraries](libraries.md) |
| SIMD and fast loops | [kernels](kernels.md) |
| web pages, iOS apps, C | [hosts](hosts.md) |
| graphs over machines, dfvmd from programs | [distributed](distributed.md) |
| generic functions and types, `Option`, `Result`, constants | [language](language.md#generic-functions) |
| patterns, `if let`, `let else`; methods; `format` | [patterns](language.md#patterns), [methods](language.md#methods), [formatting](language.md#formatting) |
| lists, maps, sets | [libraries](libraries.md#lists-maps-and-sets) |
| `select`; joins, windows, time, failures and state in graphs | [select](concurrency.md#waiting-for-several-channels-select), [graphs](concurrency.md#joins-windows-and-time) |
| a long graph that goes on after a crash | [checkpoints](concurrency.md#checkpoints-a-long-graph-that-goes-on-after-a-crash), [over several daemons](distributed.md#checkpoints-a-graph-that-goes-on-after-a-crash) |
| nodes on the hosts that have what they need (`needs`), Mac and Linux in one graph | [hosts that fit](distributed.md#hosts-that-fit-mac-and-linux-mlx-fuse) |
| an app for a browser or an iPhone: a site without a network, a worker, a conversation, the camera, files, video, secrets | [a page](hosts.md#a-page), [the service worker](hosts.md#the-service-worker-no-network-releases-pushes), [a program in a worker](hosts.md#a-program-in-a-worker), [iOS](hosts.md#ios), [a conversation](hosts.md#a-conversation), [the camera and pictures](hosts.md#the-camera-and-pictures), [secrets](hosts.md#secrets-the-person-and-files-out-of-backups) |
| mail: SMTP, IMAP, MIME, SPF, DKIM, DMARC | [mail](libraries.md#mail) |
| errors, crashes, tests (`test fn`, `parser --test`), timing, `--graph-stats`, `--graph-record` | [debugging](debugging.md) |
| servers and clients to start from | [network examples](../../examples/net/README.md) |
| language models, agents with tools, bots | [agents and bots](libraries.md#agents-and-bots), [examples](../../examples/agent/README.md) |
| an agent that reads mail, summarizes it and keeps the tasks | [an agent that reads mail](libraries.md#an-agent-that-reads-mail), [examples/mailagent](../../examples/mailagent/README.md) |
| a language model on the CPU, Apple's GPU or an NVIDIA GPU, long contexts | [language models](libraries.md#language-models), [examples/llm](../../examples/llm/README.md) |
| arrays and kernels of Metal on Apple's GPU | [MLX and Metal](libraries.md#apples-gpu-mlx-and-metal) |
| memory and kernels on an NVIDIA GPU | [CUDA](libraries.md#nvidias-gpus-cuda), [examples/cuda](../../examples/cuda/README.md) |
| passkeys, one-time passwords | [passkeys](libraries.md#passkeys), [one-time passwords](libraries.md#one-time-passwords) |
| mail and LDAP servers, mailboxes on the disk | [serving mailboxes](libraries.md#serving-mailboxes-imap), [LDAP](libraries.md#directories-ldap), [mail examples](../../examples/mail/README.md) |
| file systems in user space | [FUSE](libraries.md#file-systems-in-user-space-fuse) |
| objects named by their hash, the store on the machine that starts a graph | [the store](libraries.md#the-store-objects-and-names), [the store stays here](distributed.md#the-store-stays-here) |
| what a stretch of code costs, a profile | [where the time goes](debugging.md#where-the-time-goes) |
| a prompt on the terminal with the keys of a shell | [the terminal](libraries.md#the-terminal-a-line-with-keys) |
| grammar, DFVM, daemon in full | `SYNTAX.md`, `dfvm/ASSEMBLY.md`, `dfvm/daemon/DAEMON.md` |
