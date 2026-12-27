# Debugging and testing

Contents: [Messages of the tools](#messages-of-the-tools) ·
[Mistakes that give no message](#mistakes-that-give-no-message) ·
[Slice checks](#slice-checks) · [Crashes](#crashes) ·
[Printing](#printing) · [Reading the DFVM assembly](#reading-the-dfvm-assembly) ·
[Seeing the graph of a program](#seeing-the-graph-of-a-program) ·
[Timing](#timing) · [Testing a program](#testing-a-program)

## Messages of the tools

| Who | Form | Examples |
|---|---|---|
| the compiler | `error: line N: MESSAGE`, for an imported file `error: FILE: line N: MESSAGE`, on standard error; status 1, no output file | `error: line 3: undefined variable or function: y`, `error: src/util.al: line 18: unknown function: helper` |
| the compiler | `warning: line N: MESSAGE`; the output is written | `warning: line 9: unreachable code after return, break or continue` |
| the assembler | `FILE.dfasm:N: error: MESSAGE`, status 1, no output file | `unknown function: nothere` (an `extern fn` that nobody defines) |
| a program | `FILE.al:N: index I out of range for length N` on standard error, status 101 | a failed slice check |
| a program | `FILE.al:N: division by zero` on standard error, status 101 | `/` or `%` by 0 |
| a program | `FILE.al:N: segmentation fault in F, address 0x0` and the calls on standard error, status 139 (128 + the signal; also `stack overflow`, `bus error`, ...) | a null pointer, a stack overflow ([crashes](#crashes)) |

The compiler goes on after an error and shows the errors of several places
in one run; the first one is the one to trust, since a later one may only
follow from it. The assembler's lines are lines of the `.dfasm` file:
search it for the name in the message to find the alang function.

[Language](language.md#what-the-compiler-reports) lists what the
compiler reports and what it does not.

## Mistakes that give no message

Some mistakes compile and run, with a wrong result. Check these first when
a number is off ([pitfalls](pitfalls.md) has the whole list):

- What is kept in an `i64` has no type that can be checked: an address, a
  word from `__mem_load`, a function value.
- Arithmetic has 64 bits, and a value of a narrow type is cut when it goes
  back into its variable, element or field: `a + 1 > 0` holds for the
  largest `i32` `a`, and `mut a = a + 1` wraps.
- `println` of a string that is kept in an `i64` prints the address.
- A struct that was taken out of a slice or from behind an address is a
  copy: a change of it does not reach the original.
- An address that is used after `free`, or freed twice. Leave the `free`
  out to see whether the mistake goes away.

## Slice checks

Every index of a slice is checked. A failed check prints the file, the
line, the index and the length, and ends the program with status 101:

<!-- check: run exit=101 file=walk.al -->
```alang
fn main() (r: i64) {
    let xs: [i64] = make([i64], 4)
    let i: i64 = 0
    while i <= 4 {
        mut xs[i] = i
        mut i = i + 1
    }
    mut r = 0
}
```

```output
walk.al:5: index 4 out of range for length 4
```

A range gives `range end E out of range for length N` or `range starts at
S but ends at E`, and a contract that does not hold `requires does not
hold` (or `ensures`, `invariant`, `assert`: [contracts](language.md#contracts)),
with the line of the contract. `parser --no-bounds-check` leaves the checks out (and
the program writes past the end instead): use it only for measured hot
code that is known to be right. Memory through `__mem_load`, `__mem_store`
and `view` of a wrong length is never checked.

## Crashes

A program that crashes says where and how it got there on the standard
error, and then ends by the signal as before: a shell shows status 139
for a wrong address (128 + the signal), and a core file is written where
the system keeps them:

<!-- check: run exit=139 file=walk.al -->
```alang
fn read_at(table: i64, i: i64) (r: i64) {
    mut r = table[i]
}

fn walk(table: i64, n: i64) (r: i64) {
    let total: i64 = 0
    for i in 0..n {
        mut total = total + read_at(table, i)
    }
    mut r = total
}

fn main() (r: i64) {
    let table: i64 = 0          // never set
    println(walk(table, 3))
    mut r = 0
}
```

```output
walk.al:2: segmentation fault in read_at, address 0x0
  called from walk (walk.al:8), main (walk.al:15)
```

The first line is the place (file and line), what happened, the function
and the address that was read or written. Then come the calls, the
innermost first, each the function and the line of its call. What
happened is one of

| Report | Status in a shell | |
|---|---|---|
| `segmentation fault` | 139 | a wrong address: 0, freed memory, the end of a mapped file |
| `stack overflow` | 139 | a recursion that does not end; the calls of one line come once, with their number: `down (deep.al:3) 149364 times` |
| `bus error` | 138 (macOS, FreeBSD), 135 (Linux) | a wrong address of another kind |
| `trap`, `illegal instruction` | 133, 132 | the end of a function was reached without a result (a bug of the compiler) |
| `arithmetic error` | 136 | x86-64: a division by zero with `--no-div-check` |

Of a long chain of calls the first 20 and the last 4 are shown, with the
number between them. A function of the runtime has its `rt.` name
(`rt.coro_resume`), a closure the compiler's name (`__cl_0`); a crash
inside a routine of the runtime, such as printing a string that is no
string, gives the line of its call. A crash in a thread shows the calls of
that thread; a thread whose stack overflows ends without a report.

Every program with `main` from `--exec`, `--object` and `--run` has this,
on macOS, Linux and FreeBSD: the assembler puts a table of the places
behind the code (about a tenth of the program) and a handler of the
signals (about 10 KB). `dfvm-as --strip` leaves both out; the program then
ends by the signal without a word. A process that runs the program, such
as `dfvmd`, sees the signal either way. With `--libc` and on iOS the system's
own crash reports remain (`dfvm/ASSEMBLY.md`, "Crash reports").

A debugger shows the lines too. An object file (`--object`) carries the
lines and the functions as DWARF, which `gdb` and `lldb` read; link it
and run the program under the debugger, which stops at the signal before
the report:

```bash
parser walk.al walk.dfasm
dfvm-as walk.dfasm walk.o --object
ld -o walk walk.o
gdb -batch -ex run -ex bt ./walk
```

```
Program received signal SIGSEGV, Segmentation fault.
0x000000000040102e in read_at () at walk.al:2
2	    mut r = table[i]
#0  0x000000000040102e in read_at () at walk.al:2
#1  0x00000000004010b1 in walk () at walk.al:8
#2  0x000000000040111a in main () at walk.al:15
```

Breakpoints on lines and functions work as well: `break walk.al:8` or
`break walk` (gdb), `b walk.al:8` (lldb). On macOS link with
`ld -arch arm64 -platform_version macos 14.0 14.0 -o walk walk.o -l System
-syslibroot "$(xcrun --show-sdk-path)" -e _main` and run
`lldb --batch -o run -k bt ./walk`; lldb reads the lines from `walk.o`,
so keep it where it was, or run `dsymutil walk` to keep them in
`walk.dSYM`. The names of the files are the ones the compiler got: start
the debugger in that folder, or give the compiler whole paths. The symbol
of an alang function is `dfvm.NAME`. The debugger does not show variables
yet, and executable files from `--exec` have no DWARF: use `--object`
for the debugger.

Common causes:

- `__mem_load(0)`: a pointer that was never set (a global of a string is
  0 until `main` sets it), a closed channel or a failed `__malloc`.
- Recursion deeper than about 100 000 calls overflows the stack
  (`stack overflow`). Use a loop, or a thread, which gets 8 MiB of stack.
- Memory given back with `__release` or `free` and used again, or given
  back with another size than it was asked for (the piece then goes out
  twice).

## Printing

`println(x)` for numbers, floats and strings, and for the standard error
`os_eprintln("text")` of `lib/os.al` or a buffer of `lib/buf.al`. A line is one
system call and goes out at once, so the last line before a crash is
printed.

## Reading the DFVM assembly

The `.dfasm` file is text, one instruction per line, a function between
`.func @NAME` and `.endfunc` (`.coro`, `.kernel` for the others). It shows
what the compiler made of a line:

```bash
parser prog.al prog.dfasm
grep -n '^\.func\|^\.coro\|^\.kernel' prog.dfasm      # the functions
sed -n '/^\.func @walk/,/^\.endfunc/p' prog.dfasm      # one of them
```

When a statement seems to do something else, look at it there.
`dfvm/ASSEMBLY.md` describes
every instruction. To try a change quickly, `dfvm-as prog.dfasm --run`
runs the text without writing a file.

`dfvm-as --registers=0` writes the machine code of every function the
simpler way, with all values on the machine stack. A program must do the
same both ways. When it does not, the fault is in the assembler and not
in your program: keep the `.dfasm` file and report it.

## Seeing the graph of a program

`parser --emit-graph prog.al prog.json` writes the program as a graph:
its functions with their calls, the coroutines, threads and channels
between them, the `graph` blocks and the routes
(`tools/graphview/FORMAT.md`). `tools/graphview` draws it in one HTML file
that works from disk:

```bash
bash "$ALANG_HOME/tools/graphview/graphview.sh" src/main.al build/main.html
open build/main.html
```

The views show the processes (main, every coroutine, thread and worker of
`par_for`) with the channels between them, each function's calls with
loops and branches, and every `graph` block: its nodes on their hosts
(coroutines, functions, parts of the library, routes and other graphs;
a coroutine that yields says `yields`), its edges with their types, and
its parameters. Double-click a node that
is a graph to open that graph.

With `graphview.sh --edit` the viewer also edits the `graph` blocks and
the capacities of channels, and writes each edit back into the source
when the program still compiles with it (`tools/graphview/README.md`):

```bash
bash "$ALANG_HOME/tools/graphview/graphview.sh" --edit src/main.al --open
```

- Click a node to change its host, copies, arguments and edges, or to
  remove it; click the label of an edge to change its name, type and
  capacity, or to insert a node on it.
- A new node is a coroutine or a function of the program, a new
  coroutine, a part of the library with its function or place (`filter`
  with `|x| x > 2`, `sink` with `"stdout"`), a route, or a graph with
  parameters.
- Shift and a click choose several nodes; **Move** puts them into a new
  graph with parameters and leaves that graph in their place as one
  node. This is the way to split a graph that has grown.
- **spawn** in the forms makes the new node `spawn NAME`, a new coroutine
  or graph for every value of the edge it reads; its copies are then how
  many run at once.

**Run** builds the program, runs it with the arguments in the box beside
it, and draws on the views of its `graph` blocks what it does while it
runs: under each node what its copies do (run, wait for a value, wait
for room in an edge, wait for a socket, ended; a red card waits for room,
so what comes after it is slow) and how busy it was since the line
before, on each edge how many values wait in it of how many fit and how
many go through a second, and on a `spawn` node how many copies run and
how many it started. The node that limits the graph has a thick red
frame and says "limits the graph": it runs most of the time and seldom
waits for room, while the nodes before it wait for room and those behind
it for values. The view of a graph that `spawn` starts sums all its copies. The
last lines of the output stand in a box below the graph; **Stop** ends the
program. The view of the processes shows no live state.

The program tells it itself: started as `PROGRAM --graph-live=FD ARGS`
(a descriptor) or `--graph-live=FILE`, it writes a line of JSON about its
graph every 100 ms and one at its end (`tools/graphview/FORMAT.md`, "The
live view"), which costs nothing when the option is not given. A thread
looks at the graph every 2 ms for it; the runtime counts the values that
go into every channel.

Started as `PROGRAM --graph-stats ARGS`, it writes a table of the whole
run on the error output when the graph ends: for each node the share of
the time its copies ran and waited for a value, for room and for a
descriptor, for each edge how many values went through it, how many a
second and how often it was full, and the node that limits the graph:

```text
graph main: 169 ms on 6 threads, 76 looks
  node                        copies    run  value   room    i/o
  count                            1    14%     0%    83%     0%
  map                              1    38%     0%    59%     0%
  slow                             1    97%     0%     0%     0%
  reduce                           1    41%    57%     0%     0%
  sink                             1     0%    97%     0%     0%
  edge                          values  per second   full
  from count to map             200000     1176470    89%
  from map to slow              200000     1176470    60%
  from slow to reduce           200000     1176470    36%
  from reduce to sink                1           5     0%
  the node that limits the graph: slow, which runs 97% of the time while others wait
```

The options go together, and before the arguments of the graph. An edge
that drops values (`full:`) has `dropped N` behind its line, a node that
may fail (`fail:`) `failed N`, and a node that says `memo` how many of
its calls the memo table of the store had and how many ran: `memo 48
hits, 0 misses` ([memo](concurrency.md#calls-that-are-remembered-memo)).

`--graph-tap` (with `--graph-live`) puts in each line the last 4 values
that went into each edge of numbers or `bool`; the editor runs a program
so in its Run mode, and writes them on the edges while it runs.

To find out why a graph gave what it gave, keep what its sources gave and
give it to the graph again:

```sh
./prog --graph-record=run.rec input.txt    # keeps what the sources read
./prog --graph-replay=run.rec input.txt    # the sources do not run: the record does
```

The sources are the nodes that read no edge: a file, a connection, the
clock, a coroutine that makes values. A graph that gives the same output
every run ([concurrency](concurrency.md#graphs-that-give-the-same-output-every-run))
gives the output of the recorded run, also when the input has changed
since; then a change of a node can be tried on the very values that went
wrong.

Run `graphview.sh` from the folder that the imports of the program are
relative to.

### Contracts, proofs, secrets and waiting graphs

The graph also has what the checks of the compiler found, and the viewer
shows it:

```bash
bash "$ALANG_HOME/tools/graphview/graphview.sh" --verify src/main.al build/main.html
```

- Beside the parameters of a function a card **contracts** lists its
  `requires`, `ensures`, `invariant`, `decreases`, `assert` and `secret`.
  With `--verify` (Z3, as `parser --verify`) each has a mark: ✓ proved, ✗
  does not hold, ? not proved; the card is green, red or amber, and the
  details on the right give the values for which a claim does not hold.
  Claims that are no contract (an index, a divisor, a `requires` of a
  function it calls) stand there when they are not proved.
- The list on the left marks a function ✓, ✗ or ?, and `secret` when the
  checker of secrets follows secrets through it ("secrets in" says which
  parameters hold them).
- A `graph` block that may wait for ever (the warning of the compiler)
  shows, without a run, who would wait for what: the nodes in red (room)
  and amber (a value) with the words under them, the edges dashed red,
  as **Run** shows a graph that is stuck.

A claim that does not hold is a warning here, so that the page is made;
`parser --verify` makes it an error of the build. `graphview.sh --edit
--verify` proves the contracts again after every edit.

## Timing

`time_clock_ns()` of `lib/time.al` is a clock in nanoseconds that never
goes back:

<!-- check: run -->
```alang
import "lib/time.al"

fn main() (r: i64) {
    let t0: i64 = time_clock_ns()
    let s: i64 = 0
    for i in 0..10000000 {
        mut s = s + i % 7
    }
    let ms: i64 = (time_clock_ns() - t0) / 1000000
    print("ms: ")
    println(ms)
    mut r = 0
}
```

- macOS checks every new executable at its first start (0.1 to 0.2 s,
  more when many start at once): run a new build once before timing it.
- Machine code from `dfvm-as` has no optimizer; time with the vector
  builtins and kernel functions in place ([kernels](kernels.md)), and with
  the slice checks (they cost little in kernel loops).
- On a shared machine, check that nothing else is running before you
  trust a number, and repeat.

## Where the time goes

Two tools say more than a clock. The first says **where**: build the
program with `--profile`, run it as always, and it prints at its end
which functions and which lines of the source had the time:

```bash
dfvm-as prog.dfasm prog --exec --profile
./prog
```

```
profile: 631 samples in 0.63 s of processor time
  time by function
     90.0%  spin
     10.0%  cold
  time by line
     85.3%  prog.al:4 in spin
     10.0%  prog.al:12 in cold
      4.8%  prog.al:3 in spin
```

The report goes to the standard error, so the output of the program
stays as it is; a program that you stop with Ctrl-C reports too. It
works on macOS and Linux; let the program run for a second or more, so
that there are a few hundred samples. A function's share is exact. A
line's share is exact on x86-64; on an Apple processor a sample may show
a line or two behind the one that took the time
(`dfvm/ASSEMBLY.md`, "Profiles"). `--profile=instructions` adds the
shares of single instructions (`spin+0x1a4, prog.al:4`), to read beside
a disassembly of the object file.

The second says **why**: `lib/perf.al` measures a stretch of code in
time and, on macOS, in the instructions that the processor ran and the
cycles that it took.

<!-- check: compile -->
```alang
import "lib/perf.al"

fn work(n: i64) (r: i64) {
    let s: i64 = 0
    for i in 0..n {
        mut s = s + (i ^ (i >> 3))
    }
    mut r = s
}

fn main() (r: i64) {
    let p = perf_new()
    perf_start(p)
    let e = work(100000000)
    perf_stop(p)
    perf_print(p, "a turn of the loop", 100000000)
    perf_free(p)
    mut r = 0
}
```

```
a turn of the loop: 0.4 ns, 7.0 instructions and 1.0 cycles each (6.68 instructions a cycle)
```

Many instructions for what the code does means that the code is long:
a call for every element where a loop in one function would do, a
division where a shift would do, variables of a kernel function that
found no register. Few instructions a cycle (below 1) means that the
processor waits: for memory that is not in its caches
([lookups that wait for memory](kernels.md#lookups-that-wait-for-memory)),
for a branch that it guessed wrong, or for a chain of steps that each
need the one before (a count of bits on the way to the next address).
On Linux, FreeBSD and the web the library gives the time only
(`p.counters` is false).

A third tool says where the variables of a function live, in registers
or in memory: `dfvm-as --locals`
([variables and registers](kernels.md#variables-and-registers)).

When the numbers do not say why, write the hot function a second way
and measure both: that is how the lookup of `examples/trie` lost half
its time (`examples/trie/README.md`, "Where the time went").

## Testing a program

A test is a function `test fn NAME() { ... }` next to the code it checks,
which says what must hold with `assert`. A build leaves the tests out;
`parser --test FILE.al` runs those of the file, each in a process of its
own:

<!-- check: lib -->
```alang
fn mean(s: [i64]) (r: i64) {
    let t = 0
    for x in s { mut t = t + x }
    mut r = t / s.len
}

test fn mean() {
    assert(mean([2, 4, 6]) == 4)
    assert(mean([5]) == 5)
}

test fn mean_of_none() {
    let none: [i64] = make([i64], 0)
    assert(mean(none) == 0)
}
```

```
$ parser --test stats.al
test mean ... ok
stats.al:4: division by zero
test mean_of_none ... FAILED (status 101)
2 tests: 1 passed, 1 failed
```

- A test passes when it returns. An `assert` that does not hold, a
  check that fails (an index, a division, a contract) and a crash end its
  process with the place, and the next test runs. `parser --test` ends
  with 1 when a test failed, else 0, so a script or CI can run it.
- `graph_eval(NODE(ARGUMENTS), VALUES)` runs a graph, a coroutine or a
  function that reads one edge and writes one on the values of a slice
  and gives what it wrote, as a slice: a test of a graph on given values.

<!-- check: lib -->
```alang
fn twice(v: i64) (r: i64) { mut r = v * 2 }

graph evens(from: stream<i64>, least: i64) (to: stream<i64>) {
    from |> twice |> filter(|v| v >= least) |> to
}

test fn evens() {
    let r: [i64] = graph_eval(evens(4), [1, 2, 3])
    assert(r.len == 2 && r[0] == 4 && r[1] == 6)
    free(r)
}
```

- The tests are those of the file named; a library keeps its tests in its
  own file and is tested by itself (`parser --test src/util.al`). The
  program's `main` is left out, so a test calls the functions.
- A test has the name space of its own: `test fn mean` stands next to
  `fn mean`. It takes nothing and gives nothing.
- `parser --test` runs the tests with `dfvm-as --run` (`DFVM_AS`, else
  `dfvm-as` next to the compiler or on the `PATH`). `parser --test
  stats.al stats_test.dfasm` writes the program of the tests instead,
  which `dfvm-as` builds like any program, also for another system
  (`--target=linux --x86-64`).
- The template's `tests/run.sh` runs the tests of every file of `src/`,
  and compares the output of whole programs: a program `tests/NAME.al`
  and its output `tests/NAME.out`, for what is best seen in the output.
- A test of a whole program (`main`, its arguments and its exit status)
  runs the program: `tests/main.in` and `tests/main.out` of the template.
- Compare numbers against a second implementation where you can: the
  repository checks its JSON reader, SHA-256, the encryption and the
  vector kernels against Python, byte for byte.
- A server is tested by starting it, sending requests (with `curl` or
  Python) and comparing the answers, then stopping it:
  `lib/tests/http_check.py` is an example.
- Build every test for each target you ship: the DFVM assembly is the
  same, but `dfvm-as --target=linux --x86-64` and a run on that machine
  find the differences of the system.
