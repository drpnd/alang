# Quick start

This page takes you from a clone of the repository to a program of your
own in about fifteen minutes: install the tools, build a first program,
read what the compiler says, prove a contract before the program runs,
start a project from the template, write a graph, and build for other
systems. Every alang program on this page is compiled and run by
`check_samples.py`, so what it prints is what you will see.

Contents: [1. Install the tools](#1-install-the-tools) ·
[2. Hello, world](#2-hello-world) ·
[3. A program with arguments](#3-a-program-with-arguments) ·
[4. When something is wrong](#4-when-something-is-wrong) ·
[5. Contracts, proved before the program runs](#5-contracts-proved-before-the-program-runs) ·
[6. A project of your own](#6-a-project-of-your-own) ·
[7. Data flow: a graph](#7-data-flow-a-graph) ·
[8. Other systems and the web](#8-other-systems-and-the-web) ·
[9. Where to go next](#9-where-to-go-next)

## 1. Install the tools

You need a Mac with Apple silicon and the Xcode Command Line Tools
(`xcode-select --install`). The first compiler is built from C there, once;
on Linux and FreeBSD you bring tools that a Mac wrote
([install](install.md#install-on-linux-or-freebsd)).

```bash
git clone https://github.com/drpnd/alang.git ~/projects/alang
cd ~/projects/alang
bash docs/guide/install.sh       # builds the tools into ~/.alang
. ~/.alang/env.sh                # put this line into ~/.zshrc as well
```

`install.sh` puts four programs into `~/.alang/bin`: `parser` (the
compiler), `dfvm-as` (the assembler), `dfvmd` (the daemon) and
`alang-verify` (the prover of contracts, step 5). The first time it also
builds the seed, the compiler that builds the compiler, from the tag
`c-bootstrap`: a clone without its tags needs `git fetch --tags` first.
That takes a minute or two; later installs take seconds. It also writes
this guide as HTML pages, `~/.alang/doc/index.html`.

```bash
which parser dfvm-as             # ~/.alang/bin/parser, ~/.alang/bin/dfvm-as
cat ~/.alang/VERSION             # the commit the tools come from
```

The tools do not follow the source by themselves: after a `git pull`,
`env.sh` and the compiler say `the tools in ... are older than the
sources` until you run `install.sh` again. For step 5, install the solver
Z3 as well (`brew install z3` on a Mac, `apt install z3` on Linux);
nothing else needs it.

## 2. Hello, world

Write `hello.al` in an empty folder:

<!-- check: run file=hello.al -->
```alang
// The first program.
fn main() {
    println("Hello, world!")
}
```

Then build it and run it:

```bash
parser hello.al hello.dfasm          # alang to DFVM assembly
dfvm-as hello.dfasm hello --exec     # DFVM assembly to a program
./hello
```

```output
Hello, world!
```

A program is built in two steps. The compiler writes DFVM assembly, a
text that is the same for every system; the assembler turns it into a
program for one system. `hello` is a single file that needs no C library
and no linker. `dfvm-as hello.dfasm --run` runs the program at once,
without writing a file.

Comments are `// to the end of the line` and `/* ... */`, which nest:
`/* a /* b */ c */` is one comment, so code with comments in it can be
commented out.

## 3. A program with arguments

`stats.al` prints the count, the sum, the range and the mean of the
numbers it is given:

<!-- check: run file=stats.al args="3 -4 10 8" -->
```alang
struct Stats { count: i64, sum: i64, least: i64, most: i64 }

// The number that the text s holds: digits, perhaps after a '-'.
fn to_number(s: string) (r: i64) {
    let sign: i64 = 1
    let i: i64 = 0
    if str_at(s, 0) == '-' {
        mut sign = -1
        mut i = 1
    }
    mut r = 0
    while i < str_len(s) {
        mut r = r * 10 + str_at(s, i) - '0'
        mut i = i + 1
    }
    mut r = r * sign
}

fn stats_of(xs: [i64]) (r: Stats) {
    mut r = Stats { count: xs.len, sum: 0, least: xs[0], most: xs[0] }
    for x in xs {
        mut r.sum = r.sum + x
        if x < r.least { mut r.least = x }
        if x > r.most { mut r.most = x }
    }
}

fn main(args: [string]) (r: i64) {
    if args.len < 2 {
        println("usage: stats NUMBER...")
        mut r = 2
        return
    }
    let xs: [i64] = make([i64], args.len - 1)
    for i in 1..args.len {
        mut xs[i - 1] = to_number(args[i])
    }
    let s: Stats = stats_of(xs)
    print("count ")
    println(s.count)
    print("sum   ")
    println(s.sum)
    print("range ")
    print(s.least)
    print(" .. ")
    println(s.most)
    let mean: f64 = s.sum
    print("mean  ")
    println(mean / f64(s.count))
    mut r = 0
}
```

```bash
parser stats.al stats.dfasm && dfvm-as stats.dfasm stats --exec
./stats 3 -4 10 8
```

```output
count 4
sum   17
range -4 .. 10
mean  4.25
```

What it shows:

- A function names its results in its signature, `(r: i64)`, and sets
  them like variables: what they hold when the function ends is what it
  gives back. `return` alone ends it there, `return e` gives `e`, and a
  function whose body is one expression gives that. The result of `main`
  is the exit status; a `main` without one ends with 0.
- `mut` assigns: `mut r = 0`, `mut xs[i] = v`, `mut r.sum = ...`. A new
  variable starts with `let`. A line `r = 0` is an error.
- `main(args: [string])` gets the arguments as a slice of strings:
  `args[0]` is the path of the program, `args[i]` argument `i`, and
  `args.len` counts them all. `os_args()` gives the same slice in any
  function. `str_at(s, i)` is the byte `i` of the text `s`, and
  `str_len(s)` its length; they need no import, and `lib/str.al` has
  more (`str_eq`, `str_find`, `str_part`). Names that start with `__` are
  the builtins under the libraries: a program does not call them, and the
  compiler warns when one does ([builtins](builtins.md#for-programs)).
- `struct Stats { ... }` is a value: assignments, arguments and results
  copy it whole. `mut r.sum = ...` changes one field.
- `make([i64], n)` makes a slice of `n` zeros, `[3, 1, 4]` one of those
  values. `xs.len` is its length, `for x in xs` visits its elements, and
  every index is checked.
- `for i in 1..args.len` counts from 1 up to `args.len - 1`; `while` and
  `loop` are there as well.
- A whole number goes into a float by itself (`let mean: f64 = s.sum`), a
  float into a whole number only with `i64(x)`, and a wider whole number
  into a narrower type only with `u8(n)` and the like.

## 4. When something is wrong

The compiler stops at what it does not know, with the line, and never
guesses. Three mistakes that everyone makes in the first hour:

<!-- check: error -->
```alang
fn main() (r: i64) {
    let total: i64 = 0
    for i in 0..10 {
        total = total + i
    }
    mut r = 0
}
```

```output
error: line 4: an assignment begins with mut, as in mut x = 1, and a new variable with let
```

<!-- check: error -->
```alang
fn main() (r: i64) {
    let n = 7
    if n {
        println("seven")
    }
    let half: i64 = 2.5
    mut r = 0
}
```

```output
error: line 3: expected bool, and this is i64
error: line 6: expected i64, and this is a float: half
```

Write `mut total = total + i`, `if n != 0` and `i64(2.5)` (or a variable
of type `f64`). A `let` of a name that a block around it has already is
an error as well: assign it with `mut` instead.

The compiler also stops what would lose an error or a value without a
word:

<!-- check: error -->
```alang
fn half(n: i64) (r: Result<i64, string>) {
    if n % 2 != 0 { return Err("odd") }
    Ok(n / 2)
}

fn main() {
    half(7)
    let n: i64 = 300
    let b: u8 = n
    println(b)
}
```

```output
error: line 7: nothing looks at the Result of this call, so an Err would be lost
error: line 9: a value of the type i64 may not fit in u8
```

There are no exceptions: a function that can fail gives a `Result`, an
enum that every program has (with `Option`, the prelude), and `f(x)?` in
a function that gives one passes its `Err` on. Take it apart
with `match`, or drop it on purpose with `let _ = half(7)`; write `u8(n)`
for the low 8 bits. In the same way a `match` needs an arm for every
value: every variant of an enum, or `_` for the rest.

What only shows when the program runs ends it with the file, the line and
status 101: an index outside a slice, or a division by zero.

<!-- check: run file=tens.al exit=101 -->
```alang
fn main() (r: i64) {
    let xs: [i64] = make([i64], 3)
    for i in 0..=3 {
        mut xs[i] = i * 10
    }
    mut r = 0
}
```

```output
tens.al:4: index 3 out of range for length 3
```

`0..=3` includes 3; `0..3` would not. [Pitfalls](pitfalls.md) lists what
compiles and still does the wrong thing, and
[debugging](debugging.md) how to find a crash.

## 5. Contracts, proved before the program runs

A function can say what it needs and what it gives: `requires` and
`ensures` after its results, `invariant` and `decreases` after the
condition of a `while`, `assert(E)` anywhere. The program checks them
when it runs. Save this as `prefix.al`:

<!-- check: run file=prefix.al exit=101 -->
```alang
// The sum of the first n numbers of xs.
fn sum_first(xs: [i64], n: i64) (s: i64)
    requires 0 <= n && n <= xs.len
{
    let i: i64 = 0
    while i < n
        invariant 0 <= i && i <= n
        decreases n - i
    {
        mut s = s + xs[i]
        mut i = i + 1
    }
}

fn main() {
    let xs: [i64] = [3, 1, 4, 1, 5]
    println(sum_first(xs, 3))
    println(sum_first(xs, 6))
}
```

```output
8
prefix.al:3: requires does not hold
```

The second call asks for 6 numbers of 5, and the program stops there with
status 101. `alang-verify` finds that before the program runs: it proves
each claim with Z3 for every value, not only for those that a test tries.

```text
$ alang-verify prefix.al
prefix.al:7: invariant before the first turn: proved
prefix.al:8: decreases (at least 0 in a turn): proved
prefix.al:10: index inside the slice: proved
prefix.al:7: invariant after a turn: proved
prefix.al:8: decreases (smaller after a turn): proved
prefix.al:17: requires of sum_first (line 3): proved
prefix.al:18: requires of sum_first (line 3): does not hold
6 of 7 claims proved
```

The index `xs[i]` can never be outside the slice, the loop ends, and the
call on line 18 is wrong. With `sum_first(xs, 5)` there, every claim is
proved, and `alang-verify` builds the program without the checks that
it proved:

```bash
alang-verify prefix.al prefix.dfasm    # 7 of 7 claims proved; their checks are left out
dfvm-as prefix.dfasm prefix --exec && ./prefix    # 8, then 14
```

A claim that does not hold stops that build as a compile error.
[Contracts](language.md#contracts) has the rest: `ensures` with `old(x)`,
what the prover knows and what it does not, and `secret`, with which the
compiler checks that the time a function takes does not tell its key.

## 6. A project of your own

`docs/guide/template` is a small project, a `wc` that prints its counts as
JSON, with a build script and tests. Copy it out of the repository:

```bash
cp -R ~/projects/alang/docs/guide/template ~/projects/myapp
cd ~/projects/myapp && git init
bash build.sh                        # writes build/wc
printf 'hello world\n' | build/wc    # {"lines":1,"words":2,"bytes":12}
bash tests/run.sh                    # 2 passed, 0 failed
```

```
myapp/
  AGENTS.md       what a coding agent must read; keep it
  build.sh        builds build/wc from src/main.al
  src/main.al     main: reads the input, prints the JSON
  src/count.al    the counting
  tests/run.sh    builds and runs every tests/*.al, then the program on tests/main.in
  lib -> $ALANG_HOME/lib    a link that build.sh makes
```

- An import looks next to the file that imports, then in the folder that
  the compiler runs in, then in `$ALANG_HOME`. `build.sh` runs it at the
  top of the project, so `src/main.al` writes `import "src/count.al"` (or
  `import "count.al"`) and `import "lib/json.al"`; the link `lib`, or
  `ALANG_HOME`, brings in the libraries of the repository.
- A test is a program `tests/NAME.al` that prints, and `tests/NAME.out`
  is what it must print.
- `bash build.sh --target=linux --x86-64` writes the same program for
  Linux: any options after `build.sh` go to `dfvm-as`.

Rename `wc` and replace `src/` and `tests/` with your own.
[Build and run](build-and-run.md#a-project-of-your-own) has the rest.

## 7. Data flow: a graph

alang is a data flow language: a `graph` wires steps together with
channels, and every step runs on its own, on as many processor cores as
the graph needs. A graph named `main` takes the place of `fn main`. Save
this one as `sums.al` and build it as before:

<!-- check: run file=sums.al -->
```alang
// The numbers 1 to n, one after another.
coro count(n: i64) (r: stream<i64>) {
    for i in 1..=n { yield i }
}

fn square(x: i64) (r: i64) { mut r = x * x }

graph main {
    let n: i64 = graph_num(0, 10)
    count(n) |> map(square) |> filter(|x| x % 2 == 1) |> reduce(|v, sum| v + sum, 0) |> sink("stdout")
}
```

```output
165
```

- `|>` sends what one node writes to the next. A node is a coroutine
  (`count` yields its values), a function of one value (`square`), or a
  part of `lib/graph.al`: `map`, `filter`, `reduce`, `source`, `sink`
  and others. The compiler adds `lib/graph.al` by itself, from the folder
  it runs in or from `$ALANG_HOME`.
- `|x| x % 2 == 1` is a closure; the compiler checks it, and every other
  node, against the type of the edge it reads.
- `graph_num(0, 10)` is the first argument of the program as a number, or
  10: `./sums 100` prints 166650.
- `map[4](square)` would run four copies of `square` at once; `@host/NODE`
  puts a node on another machine ([distributed graphs](distributed.md)).
- The compiler checks that the graph can always go on: a graph of
  coroutines in which every node could come to wait while nothing comes
  gets a warning with the nodes and the edges they wait for.

Text goes over an edge of `msg`, bytes of any length. This one reads the
standard input and writes it back in capitals (`upper.al`):

<!-- check: run file=upper.al stdin="hello, data flow\n" -->
```alang
fn upper(m: msg) (r: msg) {
    let b: [u8] = msg_bytes(m)
    for i in 0..b.len {
        if b[i] >= 'a' && b[i] <= 'z' { mut b[i] = b[i] - 32 }
    }
    mut r = m
}

graph main {
    source("stdin") |> upper |> sink("stdout")
}
```

```bash
echo "hello, data flow" | ./upper
```

```output
HELLO, DATA FLOW
```

To see a program as a graph, and to edit its graphs and watch them run,
open it in the viewer:

```bash
bash "$ALANG_HOME/tools/graphview/graphview.sh" --edit sums.al --open
```

[Concurrency](concurrency.md#graphs) has edges of every type, graphs in
graphs, `spawn` for servers, and the coroutines, channels and threads
underneath.

## 8. Other systems and the web

The DFVM assembly is the same for every system, and any machine writes
programs for every other one:

```bash
dfvm-as hello.dfasm hello-linux --exec --target=linux --x86-64     # or --aarch64
dfvm-as hello.dfasm hello-bsd --exec --target=freebsd --x86-64
dfvm-as hello.dfasm hello.wasm --exec --target=web
deno run -A "$ALANG_HOME/selfhost/tests/web_run.js" hello.wasm      # Hello, world!
```

A program for the web runs in a page through `web/alang.js` and changes
the page with `lib/web.al`:

<!-- check: web file=button.al -->
```alang
import "lib/web.al"

fn main() {
    let button: i64 = web_new("button")
    web_set_text(button, "Click me")
    web_add(web_find("body"), button)
    web_on(button, "click", |e| web_set_text(e, "Hello, world!"))
}
```

```bash
mkdir -p site && parser button.al button.dfasm && dfvm-as button.dfasm site/app.wasm --exec --target=web
cp "$ALANG_HOME"/web/alang.js "$ALANG_HOME"/web/page.js site/
```

[Web, iOS and C](hosts.md#a-page) has the `index.html` that starts
`app.wasm` from `page.js`, iOS apps with Swift, and programs that call C
or are called by it.

## 9. Where to go next

| To | Read |
|---|---|
| see the whole language on one page | [quick reference](quickref.md) |
| learn every construct, with programs | [the language](language.md) |
| avoid what compiles and does the wrong thing | [pitfalls](pitfalls.md) |
| prove contracts, keep keys out of the time a program takes | [contracts](language.md#contracts), [secrets and time](language.md#secrets-and-time) |
| files, strings, clocks and random bytes without `__` builtins | [builtins for programs](builtins.md#for-programs), [libraries](libraries.md#files-strings-clocks-and-the-system) |
| use coroutines, channels, threads and graphs | [concurrency](concurrency.md) |
| read JSON, serve and fetch HTTP, TLS, hashes and passwords (Argon2id) | [libraries](libraries.md) |
| run graphs over several machines with `dfvmd` | [install](install.md#dfvmd-first-start), [distributed graphs](distributed.md) |
| find a crash, time a program, write tests | [debugging](debugging.md) |

These pages are also built as HTML, with a menu and a search:
`python3 docs/guide/make_html.py` writes them, and `install.sh` puts them
into `~/.alang/doc` (open `~/.alang/doc/index.html`).
