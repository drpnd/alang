# Quick start

This page takes you from a clone of the repository to a program of your
own in about fifteen minutes: install the tools, build a first program,
keep values in a map and give a struct its methods, read what the
compiler and a crash say, prove a contract before the program runs,
start a project with its tests, write a graph, build for other systems,
and talk to a language model that runs on your Mac. Every alang program
on this page is compiled and run by `check_samples.py`, so what it
prints is what you will see.

Contents: [1. Install the tools](#1-install-the-tools) ·
[2. Hello, world](#2-hello-world) ·
[3. A program with arguments](#3-a-program-with-arguments) ·
[4. Lists, maps and methods](#4-lists-maps-and-methods) ·
[5. When something is wrong](#5-when-something-is-wrong) ·
[6. Contracts, proved before the program runs](#6-contracts-proved-before-the-program-runs) ·
[7. A project of your own](#7-a-project-of-your-own) ·
[8. Data flow: a graph](#8-data-flow-a-graph) ·
[9. Other systems and the web](#9-other-systems-and-the-web) ·
[10. A language model on your Mac](#10-a-language-model-on-your-mac) ·
[11. Where to go next](#11-where-to-go-next)

## 1. Install the tools

You need a Mac with Apple silicon and the Xcode Command Line Tools
(`xcode-select --install`), or Linux (x86-64) or FreeBSD with `curl`.
The first compiler is built from C on a Mac, once; Linux and FreeBSD
download the one that a Mac builds, once, and check it against the
hashes in the repository
([install](install.md#install-on-linux-or-freebsd)).

```bash
git clone https://github.com/drpnd/alang.git ~/src/alang
cd ~/src/alang
bash docs/guide/install.sh       # builds the tools into ~/.alang
. ~/.alang/env.sh                # put this line into ~/.zshrc as well
```

`install.sh` puts six programs into `~/.alang/bin`: `parser` (the
compiler), `dfvm-as` (the assembler), `dfvmd` (the daemon that runs
graphs over several machines), `dfvm-control` (the control plane of a
network of daemons), `dfvm-store` (the store of objects named by their
hash) and `alang-verify` (the prover of contracts, step 6); with macFUSE
or FUSE-T also `alang-fuse-relay`, by which file systems of
`lib/fuse.al` mount. The first time on a Mac it also
builds the seed, the compiler that builds the compiler, from the tag
`c-bootstrap`: a clone without its tags needs `git fetch --tags` first.
That takes a minute or two; later installs take seconds. On Linux and
FreeBSD it downloads the seed instead (about 1 MB). It also writes
this guide as HTML pages, `~/.alang/doc/index.html`.

```bash
which parser dfvm-as             # ~/.alang/bin/parser, ~/.alang/bin/dfvm-as
cat ~/.alang/VERSION             # the commit the tools come from
```

The tools do not follow the source by themselves: after a `git pull`,
`env.sh` and the compiler say `the tools in ... are older than the
sources` until you run `install.sh` again. For step 6, install the solver
Z3 as well (`brew install z3` on a Mac, `apt install z3` on Linux): the
compiler runs it with `--verify`, and `alang-verify` too. Nothing else
needs it.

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
const USAGE = "usage: stats NUMBER..."

struct Stats { count: i64, sum: i64, least: i64, most: i64 }

// The number that the text s holds (digits, perhaps after a '-'), or None.
fn to_number(s: string) (r: Option<i64>) {
    let sign: i64 = 1
    let i: i64 = 0
    if str_at(s, 0) == '-' {
        mut sign = -1
        mut i = 1
    }
    if i == str_len(s) {
        return None
    }
    let v: i64 = 0
    while i < str_len(s) {
        let c: i64 = str_at(s, i)
        match c {
            '0'..='9' => mut v = v * 10 + c - '0',
            _ => return None,
        }
        mut i = i + 1
    }
    Some(v * sign)
}

// The numbers of all the texts, or None when there are none or one of
// them is no number.
fn numbers(texts: [string]) (r: Option<[i64]>) {
    if texts.len == 0 {
        return None
    }
    let xs: [i64] = make([i64], texts.len)
    for i in 0..texts.len {
        mut xs[i] = to_number(texts[i])?
    }
    Some(xs)
}

// The smaller and the larger of two values of any type of numbers.
fn smaller<T: Comparable>(a: T, b: T) (r: T) {
    if a < b { a } else { b }
}

fn larger<T: Comparable>(a: T, b: T) (r: T) {
    if a > b { a } else { b }
}

fn stats_of(xs: [i64]) (r: Stats) {
    mut r = Stats { count: xs.len, sum: 0, least: xs[0], most: xs[0] }
    for x in xs {
        mut r.sum = r.sum + x
        mut r.least = smaller(r.least, x)
        mut r.most = larger(r.most, x)
    }
}

fn main(args: [string]) (r: i64) {
    let Some(xs) = numbers(args[1..]) else {
        println(USAGE)
        return 2
    }
    let s = stats_of(xs)
    let mean = f64(s.sum) / f64(s.count)
    println(format("count {s.count}"))
    println(format("sum   {s.sum}"))
    println(format("range {s.least} .. {s.most}"))
    println(format("mean  {mean:.2}"))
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

`./stats 3 x 4` and `./stats` print the usage and end with status 2.
What it shows:

- A function names its results in its signature, `(r: i64)`, and sets
  them like variables: what they hold when the function ends is what it
  gives back. `return` alone ends it there, `return e` gives `e`, and a
  last expression (`Some(xs)`, `if a < b { a } else { b }`) is the
  result too. The result of `main` is the exit status; a `main` without
  one ends with 0.
- `mut` assigns: `mut r = 0`, `mut xs[i] = v`, `mut r.sum = ...`. A new
  variable starts with `let`. A line `r = 0` is an error. `const NAME =
  VALUE` names a value that never changes.
- `main(args: [string])` gets the arguments as a slice of strings:
  `args[0]` is the path of the program, `args[i]` argument `i`, and
  `args.len` counts them all; `args[1..]` is the slice without the first.
  `os_args()` gives the same slice in any function. `str_at(s, i)` is the
  byte `i` of the text `s`, and `str_len(s)` its length; they need no
  import, and `lib/str.al` has more (`str_eq`, `str_find`, `str_part`).
  Names that start with `__` are the builtins under the libraries: a
  program does not call them, and the compiler warns when one does
  ([builtins](builtins.md#for-programs)).
- `format("range {s.least} .. {s.most}")` is the text with the values of
  the names in its braces, and `{mean:.2}` writes a float with two digits
  behind the point; `{n:>8}`, `{n:05}` and `{n:#x}` pad and write in hex,
  as in Rust ([language](language.md#formatting)). The compiler checks
  each name and that the spec fits its type. `println(format(...))`
  writes the text; a `format` kept in a variable is new memory, which
  `str_free` of `lib/str.al` gives back.
- `Option<T>` and `Result<T, E>` are in every program (the prelude): a
  value that may be missing is `Some(v)` or `None`. In a function that
  gives an `Option`, `to_number(t)?` is the number, or the function gives
  `None` at once. `let Some(xs) = ... else { ... }` takes the value out of
  the `Some`, or runs the block, which must leave (`return`, `break`).
- `match c { '0'..='9' => ..., _ => ... }` runs the first arm whose
  pattern fits: `'0'..='9'` is the characters from 0 to 9, `_` any other.
  Patterns also take enums and structs apart, `Some(Rect(w, _))`,
  `Point { x: 0, y }`, and `n if n < 0` adds a condition
  ([patterns](language.md#patterns)).
- `smaller<T: Comparable>` is generic: the compiler makes a copy of it for
  each type it is called with (`i64` here), and `Comparable` says that
  `T` has `<` and `>`. `Numeric` gives arithmetic as well.
- `struct Stats { ... }` is a value: assignments, arguments and results
  copy it whole. `mut r.sum = ...` changes one field.
- `make([i64], n)` makes a slice of `n` zeros, `[3, 1, 4]` one of those
  values. `xs.len` is its length, `for x in xs` visits its elements, and
  every index is checked.
- A whole number goes into a float by itself (`let mean: f64 = s.sum`), a
  float into a whole number only with `i64(x)`, and a wider whole number
  into a narrower type only with `u8(n)` and the like.

## 4. Lists, maps and methods

`lib/` has the collections that a program needs: `Vec<T>`, a list that
grows, `Map<K, V>`, a hash map, and `Set<T>`. `words.al` counts the words
it is given and prints them, the most frequent first:

<!-- check: run file=words.al args="the cat and the dog and the bird" -->
```alang
import "lib/vec.al"
import "lib/map.al"
import "lib/str.al"

struct Count { word: string, n: i64 }

impl Count {
    // Whether self goes before o: more often, or as often and first in
    // the alphabet.
    fn before(self, o: Count) (r: bool) {
        self.n > o.n || self.n == o.n && str_cmp(self.word, o.word) < 0
    }

    fn how_often(self) (r: string) {
        match self.n {
            1 => "once",
            2 | 3 => "a few times",
            _ => "often",
        }
    }
}

fn main(args: [string]) {
    let count: *Map<string, i64> = Map::new()
    for w in args[1..] {
        count.put(w, count.get_or(w, 0) + 1)
    }
    let all: *Vec<Count> = Vec::new()
    for i in 0..count.len() {
        all.push(Count { word: count.keys()[i], n: count.values()[i] })
    }
    all.sort(|a: Count, b: Count| a.before(b))
    for c in all.items() {
        let how = c.how_often()
        println(format("{c.word:<5} {c.n}  {how}"))
    }
    if let Some(n) = count.get("cow") {
        println(format("cow: {n}"))
    } else {
        println("no cow")
    }
    count.free()
    all.free()
}
```

```bash
parser words.al words.dfasm && dfvm-as words.dfasm words --exec
./words the cat and the dog and the bird
```

```output
the   3  a few times
and   2  a few times
bird  1  once
cat   1  once
dog   1  once
no cow
```

- `import "lib/map.al"` brings in a library of the repository. The
  compiler finds it in `$ALANG_HOME`, which `env.sh` sets, so the import
  works in any folder.
- `Map::new()` makes an empty map, which lives behind an address, and its
  type comes from the place it goes to: `*Map<string, i64>` maps strings
  to numbers. `count.get_or(w, 0)` is the count of `w`, or 0;
  `count.get(w)` is an `Option<i64>`. `keys()` and `values()` are slices
  in the order in which the keys came.
- `impl Count { ... }` gives the struct its functions. One whose first
  parameter is `self` is a method, called as `c.before(o)`; with
  `self: *Count` it could change the struct. Each call goes to the one
  function that the compiler knows: there are no classes and no traits
  ([methods](language.md#methods)).
- `all.sort(less)` takes a closure that says whether `a` goes before `b`,
  and keeps the order of equal values.
- `match` gives a value too, here the result of `how_often`; `2 | 3` is
  either. `if let Some(n) = count.get("cow") { } else { }` runs the first
  block when there is a value, with `n` set to it.
- `{c.word:<5}` writes the word, then spaces up to 5 characters.
- Nothing is freed for you: `count.free()` and `all.free()` give the
  memory back. In a `region { }` block, `Vec::new_in(region_arena())`
  makes a list that the block gives back at its end
  ([lists, maps and sets](libraries.md#lists-maps-and-sets)).

## 5. When something is wrong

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

`0..=3` includes 3; `0..3` would not. A program that reads a wrong
address says where, and how it got there, before it ends by the signal
(status 139 in a shell):

<!-- check: run file=list.al exit=139 -->
```alang
struct Node { val: i64, next: *Node }

fn second(n: *Node) (r: i64) {
    mut r = n.next.val
}

fn main() {
    let first = make(Node)
    mut first.val = 1
    println(second(first))
}
```

```output
list.al:4: segmentation fault in second, address 0x0
  called from main (list.al:10)
```

`make(Node)` gives a `Node` of zeros, so `first.next` is 0, no address.
[Pitfalls](pitfalls.md) lists what compiles and still does the wrong
thing, and [debugging](debugging.md#crashes) has the reports of crashes
and how to read them in a debugger.

## 6. Contracts, proved before the program runs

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
status 101. The compiler finds that before the program runs when you
build with `--verify`: it proves each claim with Z3 for every value, not
only for those that a test tries, and a claim that does not hold is an
error:

```text
$ parser --verify prefix.al prefix.dfasm
error: line 18: the prover finds that this claim does not hold: requires of sum_first (line 3)
```

With `sum_first(xs, 5)` on line 18, every claim is proved: the index
`xs[i]` is always inside the slice, the loop ends, and both calls give
what `sum_first` requires. The program is then built without the checks
that were proved:

```bash
parser --verify prefix.al prefix.dfasm    # 7 of 7 claims proved; their checks are left out
dfvm-as prefix.dfasm prefix --exec && ./prefix    # 8, then 14
```

`alang-verify prefix.al` lists every claim with what the solver said of
it (`prefix.al:10: index inside the slice: proved`, ...).
[Contracts](language.md#contracts) has the rest: `ensures` with `old(x)`,
what the prover knows and what it does not, and `secret`, with which the
compiler checks that the time a function takes does not tell its key.

## 7. A project of your own

`docs/guide/template` is a small project, a `wc` that prints its counts as
JSON, with a build script and tests. Copy it out of the repository:

```bash
cp -R ~/src/alang/docs/guide/template ~/src/myapp
cd ~/src/myapp && git init
bash build.sh                        # writes build/wc
printf 'hello world\n' | build/wc    # {"lines":1,"words":2,"bytes":12}
bash tests/run.sh                    # 2 passed, 0 failed
```

```
myapp/
  AGENTS.md       what a coding agent must read; keep it
  build.sh        builds build/wc from src/main.al
  src/main.al     main: reads the input, prints the JSON
  src/count.al    the counting, and its tests (test fn)
  tests/run.sh    runs the program on tests/main.in, and the tests of src/
  lib -> $ALANG_HOME/lib    a link that build.sh makes
```

A test is a function `test fn NAME()` next to the code it checks, which
says with `assert` what must hold; a build leaves it out. In
`src/count.al`:

<!-- check: skip -->
```alang
test fn words_and_lines() {
    let (l, w, i) = count_text(str_bytes("one two\n"), false)
    assert(l == 1 && w == 2 && !i)
}
```

```text
$ parser --test src/count.al
test empty ... ok
test words_and_lines ... ok
test word_across_calls ... ok
3 tests: 3 passed, 0 failed
```

Each test runs in a process of its own, so one that fails, crashes or
breaks a contract does not stop the others; `parser --test` ends with 1
when one failed.

- An import looks next to the file that imports, then in the folder that
  the compiler runs in, then in `$ALANG_HOME`. `build.sh` runs it at the
  top of the project, so `src/main.al` writes `import "src/count.al"` (or
  `import "count.al"`) and `import "lib/json.al"`; the link `lib`, or
  `ALANG_HOME`, brings in the libraries of the repository.
- `tests/run.sh` also builds every program `tests/NAME.al` and compares
  what it prints with `tests/NAME.out`, for what is best seen in the
  output ([testing](debugging.md#testing-a-program)).
- `bash build.sh --target=linux --x86-64` writes the same program for
  Linux: any options after `build.sh` go to `dfvm-as`.

Rename `wc` and replace `src/` and `tests/` with your own.
[Build and run](build-and-run.md#a-project-of-your-own) has the rest.

## 8. Data flow: a graph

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
- `map[4](square)` would run four copies of `square` at once, and
  `map[4, ordered](square)` keeps the order of the values; `@host/NODE`
  puts a node on another machine ([distributed graphs](distributed.md)).
- A failure in a node (an index outside a slice, a division by zero)
  stops the whole graph, unless the node says otherwise: `f[fail: skip]`
  loses only the value whose call failed, and `f[fail: errors]` sends the
  text of each failure to the edge `errors`
  ([when a node fails](concurrency.md#when-a-node-fails)).
- The compiler checks that the graph can always go on: a graph of
  coroutines in which every node could come to wait while nothing comes
  gets a warning with the nodes and the edges they wait for. Two nodes
  that change the same global are an error.
- `./sums --graph-stats 1000000` prints, when the graph ends, how long
  each node ran and waited, how many values went through each edge, and
  the node that limits the graph.
- An edge may start with values (`back = chan<i64>(1, first: [0])`), so a
  graph can feed a value back to an earlier node; `scan(F, FIRST)` gives
  every running total, `delay(V)` puts a value in front
  ([loops](concurrency.md#loops-edges-that-start-with-values)).
- `zip`, `join` and `window(N)` put values of two edges, or of one, together;
  `ticks(MS)`, `timeout(MS, V)` and `debounce(MS)` work with time
  ([joins, windows and time](concurrency.md#joins-windows-and-time)).
- `./sums --graph-record=in.rec 100` keeps the values that the sources
  made (here `count`), and `./sums --graph-replay=in.rec` gives them to
  the graph again instead of running the sources: a failure that comes
  only now and then can be tried again and again
  ([debugging](debugging.md#seeing-the-graph-of-a-program)).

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
graphs, `spawn` for servers, a node that keeps a state for each key, and
the coroutines, channels and threads underneath, which a program can use
by itself: `select { v <- a => ..., w <- b => ..., after(100) => ... }`
waits for the first of several channels, or for the time
([select](concurrency.md#waiting-for-several-channels-select)). A graph
that runs for hours keeps its state in a file with one line,
`let k: i64 = graph_checkpoint("file:run.ck", 60)`, and its program goes
on from there when it is started again after a crash
([checkpoints](concurrency.md#checkpoints-a-long-graph-that-goes-on-after-a-crash)).

## 9. Other systems and the web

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

The page names its program and holds no script of its own:

```html
<!DOCTYPE html>
<html lang="en">
<head><meta charset="utf-8"><title>Button</title></head>
<body>
<script type="module" src="start.js" data-program="button.wasm"></script>
</body>
</html>
```

`web/alang-web.sh` compiles the program, copies the scripts of `web/`
that the page needs and the page itself, and lists every file with its
hash in `files.json`; `web/serve.py` serves the folder:

```bash
"$ALANG_HOME"/web/alang-web.sh button.al site --page index.html
python3 "$ALANG_HOME"/web/serve.py site 8000      # then open http://localhost:8000
```

[Web, iOS and C](hosts.md#a-page) has the rest of a page (workers, the
service worker for a site without a network, the camera, files, video),
iOS apps with Swift, and programs that call C or are called by it.

## 10. A language model on your Mac

`lib/llm` runs a language model as Hugging Face publishes it, on every
core of the CPU, or on the GPU of a Mac with Apple silicon through MLX:
Gemma 4, Qwen 3.5, GLM, Llama, Muse Glimmer and others.
`examples/llm/llm.al`, the program for all of them, is three imports and
a name. Build it and fetch a model; Gemma 4 E4B-it is 16 GB of files and
takes 4.9 GiB of memory when it runs:

```bash
bash "$ALANG_HOME/tools/mlx/install.sh"              # once, for the GPU: MLX into ~/.alang/mlx
bash "$ALANG_HOME/examples/llm/build.sh" /tmp/llm    # built /tmp/llm (the CPU and MLX)
hf download google/gemma-4-E4B-it                    # the command line of Hugging Face
M=$(echo ~/.cache/huggingface/hub/models--google--gemma-4-E4B-it/snapshots/*)
```

`tools/mlx/install.sh` builds MLX from its source in a few minutes, with
`cmake` and the compiler of Metal and no Python. Without it the program
has the CPU engine alone, and `build.sh` says so. Then ask the model:

```bash
echo "What is the capital of France?" | /tmp/llm $M --chat
```

```text
> The capital of France is **Paris**.
```

```bash
/tmp/llm $M --chat                       # a conversation on the terminal
/tmp/llm $M --chat --backend mlx         # the same on the GPU
/tmp/llm $M --serve --port 8080          # an HTTP server with OpenAI's chat completions
curl http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' \
    -d '{"model": "gemma", "messages": [{"role": "user", "content": "Hello!"}]}'
```

A whole file goes into one message between `"""` marks, and
`--max-pos 131072` gives the model room for all of Gemma 4's context:

```bash
{ echo '"""'; cat "$ALANG_HOME/docs/guide/install.md"
  echo 'Which command updates the tools after a git pull? Answer in one plain sentence.'
  echo '"""'; } | /tmp/llm $M --chat --backend mlx --max-pos 131072
```

```text
> Run `bash docs/guide/install.sh` again.
```

On an M5 Max the GPU reads the 11,400 tokens or so of that page in 9 s
and then writes 40 tokens a second; a prompt of 131,000 tokens takes
165 s.

On Linux with an NVIDIA GPU the same program runs on the GPU with
`--backend cuda`: it needs only NVIDIA's driver and a small relay that
`cc` builds once (no CUDA toolkit), and the program built on the Mac
runs there (`dfvm-as --exec --target=linux`, or `examples/llm/build.sh`
on the Linux machine):

```bash
bash "$ALANG_HOME/tools/cuda/build.sh"                 # once: ~/.alang/bin/alang-cuda-relay
/tmp/llm $M --chat --backend cuda
```

- On the terminal the chat reads with the keys of a shell: the arrows,
  Ctrl-A, Ctrl-E, Ctrl-W, Up and Ctrl-R for the messages before. Enter
  sends the message; Alt-Enter, Ctrl-J or a `\` at the end of the line
  starts a new line in it, and a pasted text keeps its lines. Ctrl-C
  stops an answer, `/clear` starts over, `/help` lists the keys, and
  Ctrl-D or `/quit` ends
  ([the terminal](libraries.md#the-terminal-a-line-with-keys)).
- The program makes 8-bit copies of the matrices when it starts, and
  the CPU engine multiplies them on every core. On an M5 Max, E4B-it
  writes a token in 21 to 24 ms on the CPU and in 20 ms on the GPU,
  which reads a prompt of 790 tokens in 0.5 s (the CPU: 4.9 s).
  `--bf16` computes with the weights of the file instead.
- The model (`$M`) is a folder with `config.json`, the safetensors
  files and `tokenizer.json`, or a name in the store of this machine,
  `store:models/gemma4-e4b-it`, which `dfvm-store put --link FOLDER
  --name models/gemma4-e4b-it` makes without a second copy
  ([the store](libraries.md#the-store-objects-and-names)). It may also
  be one GGUF file of llama.cpp, Gemma 4's or Muse Glimmer's, whose
  blocks of 4 to 8 bits a weight are multiplied where they lie: Google's
  `gemma-4-E4B_q4_0-it.gguf` is 5.2 GB and needs about as much memory
  ([a model](../../examples/llm/README.md#a-model)).
- A conversation has room for 4096 positions; `--max-pos 131072` gives
  Gemma 4 all of its context. The cache of keys and values is bf16 and
  E4B's takes 2 GiB at that length, beside the 4.9 GiB of its 8-bit
  weights (`--cache f32` keeps it f32, twice the memory).
- A Qwen 3.5 model thinks before it answers; `--think off` has it answer
  at once.
- A program in alang asks the server, or any other model, with
  `lib/llmc.al`, and gives it tools with `lib/agent.al`
  ([agents and bots](libraries.md#agents-and-bots)).

[Language models](../../examples/llm/README.md) has every family and its
memory, the options and the tests; `examples/llm/gemma4/` has
`gemma4_fast`, the same program for Gemma 4 alone.

## 11. Where to go next

| To | Read |
|---|---|
| see the whole language on one page | [quick reference](quickref.md) |
| learn every construct, with programs | [the language](language.md) |
| write generic functions and types, use `Option` and `Result` | [generic functions](language.md#generic-functions), [errors](language.md#errors) |
| take values apart with patterns, `if let` and `let else` | [patterns](language.md#patterns) |
| keep values in lists, maps and sets; give a type its methods; write text with `format` | [lists, maps and sets](libraries.md#lists-maps-and-sets), [methods](language.md#methods), [formatting](language.md#formatting) |
| avoid what compiles and does the wrong thing | [pitfalls](pitfalls.md) |
| prove contracts, keep keys out of the time a program takes | [contracts](language.md#contracts), [secrets and time](language.md#secrets-and-time) |
| files, strings, clocks and random bytes without `__` builtins | [builtins for programs](builtins.md#for-programs), [libraries](libraries.md#files-strings-clocks-and-the-system) |
| find the library for a task | [the map of `lib/`](../../lib/README.md), [libraries](libraries.md) |
| read a line on the terminal with the keys of a shell, for a chat or a prompt | [the terminal](libraries.md#the-terminal-a-line-with-keys) |
| use coroutines, channels, threads and graphs | [concurrency](concurrency.md) |
| wait for several channels; join, window and time the values of a graph; keep a graph going past a failure, or after a crash from its checkpoint | [select](concurrency.md#waiting-for-several-channels-select), [joins, windows and time](concurrency.md#joins-windows-and-time), [when a node fails](concurrency.md#when-a-node-fails), [checkpoints](concurrency.md#checkpoints-a-long-graph-that-goes-on-after-a-crash) |
| read JSON, serve and fetch HTTP, TLS, hashes and passwords (Argon2id) | [libraries](libraries.md) |
| sign people in with passkeys (WebAuthn) or one-time passwords (TOTP) | [passkeys](libraries.md#passkeys), [on a page and in an app](hosts.md#passkeys-on-a-page), [one-time passwords](libraries.md#one-time-passwords), [examples/passkey](../../examples/passkey/README.md) |
| send mail, UDP and QUIC, a page or an app that talks to a server | [mail](libraries.md#mail), [networks](libraries.md#networks), [QUIC](libraries.md#quic), [pages and apps](libraries.md#pages-and-apps), [examples/net](../../examples/net/README.md) |
| build an app for an iPhone or a browser: a conversation, the camera and pictures, files, the position, video, secrets in the Keychain, a site that works without a network | [iOS](hosts.md#ios), [a conversation](hosts.md#a-conversation), [the camera and pictures](hosts.md#the-camera-and-pictures), [secrets](hosts.md#secrets-the-person-and-files-out-of-backups), [a page without a script of its own](hosts.md#a-page-without-a-script-of-its-own), [the service worker](hosts.md#the-service-worker-no-network-releases-pushes), [a program in a worker](hosts.md#a-program-in-a-worker) |
| put an iOS app on TestFlight and the App Store | [TestFlight and the App Store](hosts.md#testflight-and-the-app-store) |
| read a mailbox (IMAP), take a mail apart (MIME), check its sender (SPF, DKIM, DMARC), sign the mail that goes out | [IMAP](libraries.md#reading-a-mailbox-imap), [MIME](libraries.md#a-mail-and-its-parts-mime), [the checks of a mail's sender](libraries.md#the-checks-of-a-mails-sender) |
| run a mail server: SMTP and IMAP over Maildirs, the users in LDAP | [serving mailboxes](libraries.md#serving-mailboxes-imap), [mailboxes on the disk](libraries.md#mailboxes-on-the-disk-mbox-maildir-mh), [LDAP](libraries.md#directories-ldap), [examples/mail](../../examples/mail/README.md) |
| ask a language model, give it tools, put it in front of people | [agents and bots](libraries.md#agents-and-bots), [examples/agent](../../examples/agent/README.md) |
| let a model read a mailbox, summarize the mail and keep the list of what it asks | [an agent that reads mail](libraries.md#an-agent-that-reads-mail), [examples/mailagent](../../examples/mailagent/README.md) |
| run a language model on the CPU, Apple's GPU or an NVIDIA GPU (Gemma 4, GLM, DeepSeek, Llama, Qwen, Qwen 3.5, Muse Glimmer), from its safetensors or a GGUF file, with Gemma 4's 128K positions of context | [language models](libraries.md#language-models), [examples/llm](../../examples/llm/README.md) |
| compute with arrays on Apple's GPU, write kernels of Metal | [MLX and Metal](libraries.md#apples-gpu-mlx-and-metal), [examples/mlx](../../examples/mlx/README.md) |
| use an NVIDIA GPU on Linux: its memory and kernels of PTX | [CUDA](libraries.md#nvidias-gpus-cuda), [examples/cuda](../../examples/cuda/README.md) |
| answer for a tree of files that the kernel mounts | [file systems in user space](libraries.md#file-systems-in-user-space-fuse), [examples/fuse](../../examples/fuse/README.md) |
| keep data as objects named by their hash, remember the calls of a graph (`memo`, also on other hosts, kept on the machine that starts the graph) | [the store](libraries.md#the-store-objects-and-names), [the store in a graph](libraries.md#the-store-in-a-graph-sources-sinks-and-memo), [examples/store](../../examples/store/README.md), [the store stays here](distributed.md#the-store-stays-here) |
| run graphs over several machines with `dfvmd`, each node on a host that has what it needs (a Mac for MLX, Linux, a label of your own), in a network of daemons with certificates | [install](install.md#dfvmd-first-start), [an overlay network](install.md#dfvmd-an-overlay-network-with-certificates), [distributed graphs](distributed.md), [hosts that fit](distributed.md#hosts-that-fit-mac-and-linux-mlx-fuse) |
| find a crash, time a program, see where the time goes, write tests | [crashes](debugging.md#crashes), [timing](debugging.md#timing), [where the time goes](debugging.md#where-the-time-goes), [testing](debugging.md#testing-a-program) |

These pages are also built as HTML, with a menu and a search:
`python3 docs/guide/make_html.py` writes them, and `install.sh` puts them
into `~/.alang/doc` (open `~/.alang/doc/index.html`).
