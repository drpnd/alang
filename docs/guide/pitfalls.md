# Pitfalls

Everything in this list was tried with the compiler and assembler of this
repository. The compiler rejects what it does not know and what does not
fit, with the file and the line. Look here first when a number is off. The
chapter named in each entry shows it in a program.

## Silent mistakes

The compiler accepts these and says nothing:

| Written | What happens | Write instead |
|---|---|---|
| a call or store as the last statement of a function that never sets its result | its value becomes the result | end with `mut r = ...` |
| an `if` or `match` as the last statement where one branch gives no value | no branch sets the result, which is 0 | a value in every branch |
| `a + 1 > 0` with `a: i32` at its largest value | holds: arithmetic has 64 bits, and only the store cuts | store it in an `i32` first when you want the wrap |
| `__call_fn(f, x)` with a function value in an `i64` | the arguments are not checked or converted, and the result is a number, also for a float | a function type, `f: fn(f64) (f64)`, and `f(x)` |
| `println(__mem_load(p))` where a text is | prints the address | `let s: string = __mem_load(p)` |
| `let a = s[0]`, then `mut a.x = 1`, with `s: [Point]` | changes the copy `a`, not the element | `mut s[0].x = 1`, or `let a = &s[0]` |
| `free(p)`, then `p.x` | reads memory that is free, or somebody else's by now | `free` as the last use |

<!-- check: run -->
```alang
struct Pair { a: i64, b: i64 }

fn main() (r: i64) {
    let a: i32 = 2147483647
    println(a + 1 > 0)             // computed in 64 bits
    mut a = a + 1
    println(a > 0)                 // stored in 32
    let half: i64 = |v: f64| v / 2
    println(__call_fn(half, 3))    // the bits of 3 as a float, halved
    let ps = make([Pair], 2)
    let p = ps[0]
    mut p.a = 7
    println(ps[0].a)               // p is a copy
    let q = &ps[0]
    mut q.a = 7
    println(ps[0].a)               // q is the address
    mut r = 0
}
```

```output
true
false
2
0
7
```

## What the compiler stops

These compiled silently in older versions, or do in other languages. Now
each is an error with its line:

| Written | Write instead |
|---|---|
| `x = 2`, `a[i] = v`, `p.x = v` | `mut x = 2`, `mut a[i] = v`, `mut p.x = v` |
| `f(x)` where `f` is an `i64` (a function value kept as a number: its arguments were not checked or converted) | a function type: `f: fn(i64) (i64)` |
| a function of another type where `fn(...) (...)` is wanted | a function or closure that takes and gives those types |
| `mut cuont = 2` with no variable `cuont` | the right name; a new variable starts with `let` |
| `x + 1` or `x == 2` as a statement | `mut x = x + 1`, `mut x = 2` |
| `match n { 1 => ..., 2 => ... }`, or a match of an enum without one of its variants (for another value no arm ran) | the arm `_` (`_ => {}` when the others need nothing), or an arm for the variant |
| `let a = 5` with a line `-1` below it, `let b = f` with a line `(3)` below it (these went on with the line above: `a` was 4, `f` was called) | `5 -` at the end of the line, or `(5` and `- 1)` in parentheses; `f(3)` on one line |
| `let n: i64 = x` with a float `x` | `i64(x)` |
| `if n`, `while n`, `n && m` with numbers | `n != 0` |
| `let ok: bool = n` | `n != 0` |
| `let s: i64 = "text"` | `string`, or `i64("text")` for the address |
| `let b: u8 = 300` | a wider type |
| `let b: u8 = n` with `n: i64` (it kept the low 8 bits, 44 for 300) | `u8(n)` for the low bits, or a wider type |
| `let x = 2` in a block where `x` is there already | `mut x = 2`, or another name |
| a variable of a block behind the block | declare it before the block |
| `u < n` with `u: u64` and `n: i64` | `i64(u) < n` or `u < u64(n)` |
| `s[0]` of a string | `str_at(s, 0)`, or `str_bytes(s)[0]` with `lib/str.al` |
| `fn main(argc: i64, argv: i64)` | `fn main(args: [string])`: `args.len`, `args[i]` |
| `parse(s)` as a statement, where `parse` gives a Result (its `Err` was lost) | `parse(s)?`, a `match`, or `let _ = parse(s)` to drop it |
| `f(x)?` where `f` gives a number, or in `main` | a Result, or a check by hand: `if n < 0 { ... }` ([language](language.md#errors)) |
| `println(if c { 1 } else { 2 })` | `let v = if c { 1 } else { 2 }`, then `println(v)` |
| `yield` in a `fn` | `coro` |
| `1_000`, `0b102`, `x as i32`, `+x` | the language has none of them |
| `&x` of a variable | a value made with `make(T)`, or a result |
| `p.z` with no field `z`, a field twice in `P { ... }` | the right name |
| `if p == q` with structs | `p.x == q.x && p.y == q.y` |
| a misspelled call | the message is `unknown function: NAME`; `extern fn` declares one of another object file |
| the same function, global, struct, field or parameter twice | one of them |

## Numbers and text

- `/` truncates toward zero and `%` takes the sign of the dividend:
  `-7 / 2` is -3, `-7 % 2` is -1. `>>` keeps the sign: `-8 >> 1` is -4.
- A division by 0 ends the program: `FILE:LINE: division by zero`, status
  101. A float divided by 0.0 is `inf` or `NaN`.
- `println(x)` of a float writes as many digits as it needs. For a fixed
  number of them, `format("{x:.2}")` ([language](language.md#formatting)).
  It rounds the exact value of the float, so `{x:.2}` of 2.675 is `2.67`:
  2.675 is a little less than that as a float.
- A `NaN` is not equal to itself: `x != x` finds it.
- A `string` of 0 is no string. It is not equal to `""`, though
  `str_len(0)` is 0.
- `let h: f64 = n / 2` with `n: i64` divides whole numbers first: write
  `let h: f64 = n` and then `mut h = h / 2.0`.
- `str_cat`, `str_of_int` and `format` take new memory every time and
  never give it back by themselves: in loops and servers, put the work in a
  `region { }`, give it back with `str_free(s)`, or use a buffer of
  `lib/buf.al` and `buf_format`. `println(format(...))` makes no string.
- The text of `format` is a string literal: `format(t)` of a variable is
  an error, and so is an expression in the braces (`{a + b}`, `{xs[0]}`):
  put it after the text, `format("{}", a + b)`. `{` and `}` in the text
  are `{{` and `}}`.

## Functions, structs and closures

- Structs are copied when they are assigned, passed and returned. To change
  the caller's struct, take its address (`p: *Point`) or give a new one
  back.
- `&s[i]` and `p.x` behind an address stay good only as long as the memory
  is there. Nothing checks it.
- Closures capture by copy, when they are made: a later change of the
  variable is not seen, and a closure that assigns a captured local
  changes only its copy (globals are shared).
- Several results `let (a, b) = f()` must be called as such; a use of one
  of them in one-value context is an error.
- Recursion deeper than about 100 000 calls overflows the stack (status
  139, `stack overflow` on the standard error).
- Generic functions, structs and enums are copies for their types, but
  the name without types is not: `(r: Result)` of the prelude's `enum
  Result<T, E>` takes `T` as one word, so `!parse(s)?` with a `bool` in that `Ok` is the
  `!` of a number. Write `(r: Result<bool, string>)`, or `let ok: bool =
  parse(s)?` first. `let o = None` is such a value too; give it a type,
  `let o: Option<i64> = None`. There are methods (`impl` blocks) but no
  traits: a generic function calls no method of a type parameter.
- A method that changes its value takes `self: *T`, and a variable has no
  address: `let c = Counter { n: 0 }` then `c.inc()` is an error. Make the
  value with `make(Counter)`, or call the method on a field or an element
  behind an address (`h.counter.inc()`). A method with `self` (a copy)
  changes nothing the caller sees.
- `Option`, `Result`, `Some`, `None`, `Ok` and `Err` are the prelude's in
  every program: an enum of the program with a variant `Ok` or `None`
  (`enum Status { Ok, Failed }`) is an error; name it otherwise
  (`Fine`, `Nothing`).
- In a generic function, a value of a type parameter has only what its
  constraints give: `a < b` needs `<T: Comparable>`, `a + b` and `T(0)`
  `<T: Numeric>`, `a == b` `<T: Hashable>` (or `Numeric`), `println(a)`
  `<T: Display>`. Strings are not `Comparable` (no `<` on strings), floats
  not `Hashable`.
- Words of the language cannot be names (`in`, `loop`, `route`, `graph`,
  `match`, `use`, `pub`, `package`, `true`, ...): an error says so.
  [Language](language.md#variables) lists all 30.

## Memory

- Nothing is freed for you outside a `region { }`. `make(T)`,
  `make([T], n)`, `__malloc` and joined strings stay until the program
  ends; `free(p)`, `free(xs)` and `__release(p, n)` give them back. Enum
  values are values, like structs, and take no memory.
- `format(...)` is a new string each time, except right inside
  `println(format(...))` and `print(format(...))`: in a loop, give it
  back with `str_free(s)`, or write into one buffer with `buf_format`.
- `Vec`, `Map` and `Set` of `lib/` go back with `v.free()`. The slices of
  `v.items()`, `m.keys()` and `m.values()` are the collection's own
  memory: after the next `push` or `put` they may point to memory that
  went back, so take them again after a change.
- What is made in a `region { }` goes at its end, so it cannot leave:
  a string or slice of the region cannot go into a variable from before
  it, out with `return`, into a channel or to `free`; the compiler says
  so. Hand out numbers, or copy text into a buffer made before the
  region. A function the region calls takes the heap, not the region.
- `__region_create` and its friends are fixed-size regions of the
  runtime, unrelated to `region { }`, and not safe across threads.
- `__alloca(n)` takes `n` new bytes of the stack every time the call
  runs, and gives them back only when the function returns: in a loop it
  takes them for every turn. Call it once, before the loop.
- A function that calls itself for something inside something (a filter
  in a filter, a list in a list) needs a bound when its input comes from
  outside: the stack has 8 MiB, and a text of a few kilobytes, `((((...`,
  can use them up and end the program. The libraries count the depth
  and refuse beyond a bound (`json_parse` 64, MIME parts, the filters of
  LDAP 100, the keys of an IMAP SEARCH 32).
- `__release(p, n)` needs the `n` that `__malloc(n)` had: with another
  size the piece goes to the wrong list of the heap and is handed out
  twice later. A mapped file goes back with `__os_release`, not
  `__release`.
- `__mem_load(0)` and other wrong addresses crash (status 139, with the
  place on the standard error); slices are checked, raw memory is not. `view([T], p, n)` trusts `n`.
- `make([T], n)` with a length from outside (a file, a request) stops the
  program with status 101 when `n` is negative, its elements would take
  more than 2^48 bytes, or there is no memory: check the length first
  when the program should go on (`no memory for N elements of S bytes`).
- Addresses of atomic operations must be multiples of 8.

## Coroutines, channels and threads

- A coroutine waits (`yield`, `chan_recv`, `io_wait_read` / `io_wait_write`, `for v in
  channel`) only in its own body. In a function it calls, `io_wait_read` / `io_wait_write` makes
  the whole thread wait, and `chan_send`/`chan_recv` do not wait
  at all ([concurrency](concurrency.md)).
- Several readers of one channel: asking whether a value is there and
  then `chan_try_recv` is a race; use `for v in c`.
- `chan_try_recv` gives 0 for an empty channel, which may also be a value.
- A `select` whose channels are all closed, and that has no `after` or
  `_`, runs no arm and ends at once: a `while` around it goes round for
  ever. End the loop when the senders are done, or give it an `after`
  arm. Its arms are tried in their order, so the first channel that is
  always full wins every time: put the one that matters most first.
- A scheduler without `sched_workers` runs everything on one thread,
  in order; with workers, coroutines share memory like threads.
- The memory of finished coroutines stays: a server with a coroutine per
  connection uses `spawn` of `lib/spawn.al`.
- Your globals and memory are not safe across threads; regions and slabs
  neither. Channels, `make` and `free`, strings and printing are.
- Two nodes of a graph that print, two `sink("stdout")` for example, print
  in any order, and so do the copies of a node. For one order bring the
  edges together with `concat`, or print in one node.
- A graph takes `lib/graph.al` as an import would, from the folder the
  compiler runs in or from `$ALANG_HOME`; without either the compiler
  says that a graph needs it: source `~/.alang/env.sh`.
- What `spawn NAME` starts gets the value last, after the edges it writes
  and its arguments: `coro serve(out: chan<Job>, k: i64, fd: i64)` for
  `spawn serve(k)`. It reads no edge of the graph: give it what it needs
  in the value, or make it a graph whose nodes read.
- On a group of hosts (`@workers[]/spawn steps`) what a copy sends goes
  on only when the copy has ended, all at once, so that a lost host's
  value can start again elsewhere. A copy that sends for ever (a server
  of a connection) never gets its results out there: put it on one host,
  `@left/spawn serve`.
- A node on another host that opens a file, a socket or a process, or uses
  the store, also through a library, does not start: files and the store
  stay on the machine that starts the graph
  ([distributed](distributed.md#the-store-stays-here)). The message names
  the call (`load (os_open in load_rows) stays on the machine that starts
  the graph`): read there, and send the other host the data, numbers or a
  message, not a `Ref<T>`.
- A node that needs what this machine lacks (`needs("a100")`, `needs(mlx)`
  on Linux) ends the graph at its start when the program runs by itself:
  `graph main: infer needs a100, which this machine lacks (it has
  macos,aarch64,fuse,here)`. Run it on a
  daemon that has it (`dfvmd --has a100`), set `ALANG_HAS` to try it
  here, or choose at run time with `if host_has("mlx") { ... }`, which
  does not count ([hosts that fit](distributed.md#hosts-that-fit-mac-and-linux-mlx-fuse)).
- A graph with checkpoints refuses at its start a coroutine that keeps
  something of its own from one value to the next (a count in a
  variable), `stdin`, sockets, and `window_ms`, `timeout` and `debounce`;
  the message names the node. Give the coroutine `state`, or use `scan`.
  After a crash `sink("stdout")` prints again what it printed after the
  last checkpoint; a sink of a file does not
  ([checkpoints](concurrency.md#checkpoints-a-long-graph-that-goes-on-after-a-crash)).
- A loop of edges waits for ever from the start unless one of its edges
  starts with a value: `chan<i64>(1, first: [0])`, or `delay(0)` on the
  chain ([loops](concurrency.md#loops-edges-that-start-with-values)).
- A global that two nodes share, while one of them changes it, does not
  compile; on one thread (`graph_threads(1)`) it does. Pass the value
  over an edge instead, or keep it in memory that a node owns.
- A source of numbers reads 8 bytes for each, not text: `echo 5 |
  ./program` gives it no number. Text comes over an edge of `msg`, or
  line by line over an edge of `string`.
- `window` and `window_ms` give a new slice for each window: the node
  that gets it calls `free(xs)`, or the heap grows.
- An edge with `full:` loses values by design, and so does `fail: skip`:
  `--graph-stats` says how many were dropped and how many failed. A
  failure in a node without `fail:` still stops the whole graph.
- `ticks` never ends by itself: a chain that reads it ends when its other
  end does, for example through `zip` with a stream that ends.
- A node that says `memo` runs a call once for a program and a value:
  what it prints, and anything else it does besides the values it sends,
  happens the first time only. A changed line anywhere in the program,
  also in a library it imports, is another program, and every call runs
  again. `dfvm-store memo --drop NAME` forgets the calls of a function.
- The name of `sink("store:NAME")` moves when the graph has ended well,
  not while it runs: a program that reads the name earlier, or a graph
  that never ends (a `ticks`, a server), sees the object of the run
  before.
- A struct on an edge is a copy and costs nothing to give back. A slice
  on an edge is an address: a node that makes one for every value with
  `make([T], n)` takes heap memory each time, which stays. Put the
  numbers into a struct, or let the node that gets it call `free(xs)`.
- A string, a slice, an address or an enum does not go from one host to
  another, and neither does a struct that holds one: the compiler says
  which field is in the way. Send a struct of numbers, or a `msg`.
- In a graph with a standby, a node outside a group may start again with
  the same values and must send and print the same: no clock, no random
  numbers ([distributed](distributed.md#a-graph-that-outlives-its-daemon)).
  `parser --emit-graph` says whether a graph gives the same output in
  every run, and the viewer marks the node that keeps it from it.

## Imports and building

- An import looks next to the importing file first, then in the folder
  the compiler runs in, then in `$ALANG_HOME`: a file of the project with
  the name of a library (`src/lib/json.al` for `import "lib/json.al"` in
  `src/main.al`) comes before the library
  ([build and run](build-and-run.md#a-project-of-your-own)).
- The compiler writes errors and warnings to the standard error and ends
  with status 1 when there was an error; it then writes no output file.
- `dfvmd` started by its name through `PATH` cannot find its `dfvm-as`:
  start it by its path ([install](install.md#dfvmd-first-start)).
- The tools do not follow the source: after a `git pull` of the alang
  repository, run `docs/guide/install.sh` again. `env.sh` says so when a
  shell sources it, and the compiler after a syntax error (`note: the
  compiler ... was built from other sources`): a word of the guide that
  the compiler refuses is then likely newer than the compiler
  ([install](install.md#updating)).
- A running `dfvmd` stays the version it was started as, and the daemons
  of one graph must be of one version: after an update, start every
  daemon of your graphs again, the standby and the relays too
  ([install](install.md#updating)).
- macOS checks each new executable at its first start (0.1 to 0.2 s);
  time the second run.

## Interpreter and targets

- `parser --run-dfvm` (the interpreter) runs no system calls, threads,
  sockets, vector kernels or `select`. Programs are run as machine code
  (`--exec`, `--run`).
- The web has one thread, no sockets, no `__syscall`, no vector builtins
  or `kernel fn`, and files in memory ([hosts](hosts.md#the-web)).
- `--libc` is macOS only; iOS always uses it. `__syscall` numbers belong to
  one system, and the compiler warns about a `__syscall` unless its
  function says `needs(linux)` (or the system it is for) or the call is
  in an `if` of `__target_os()`: prefer the named builtins
  (`__os_kill`, `__os_fstat`, ...) and `lib/`.
- x86-64 builds use AVX2 when the processor has it (`--simd=auto`); there
  is no AVX-512. macOS on x86-64 is not a target.

## The seed

Only for changing the compiler itself: `selfhost/parser.al`,
`selfhost/dfvm_as.al` and the files they import are first compiled by the seed, the compiler of the
tag in `selfhost/SEED`, so they use only what that compiler knows; a
feature that you add to the compiler can be used in it only after a new
tag. A clone without its tags cannot build the seed (`git fetch
--tags`). Programs of a project never meet it. See the repository's
`AGENTS.md`.
