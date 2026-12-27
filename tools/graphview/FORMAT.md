# The graph of a program: the JSON of `--emit-graph`

```bash
parser --emit-graph prog.al prog.graph.json
```

writes the graph of a program instead of its DFVM assembly. The
compiler compiles the program all the same and writes nothing when it
has an error, so a graph is always that of a program that compiles
(decision E2 of `docs/design/26-graph-editor.md` in the design
documents). `tools/graphview` draws it; this file is for other tools.

The file is one JSON object. Its version is `"alang_graph": 2`: a field
may be added without a new version, a field that changes its meaning
gets one ("Versions" at the end). A field that has nothing to say is
left out, unless it is a list (`[]`).

```
{"alang_graph": 2,
 "program": "examples/graph/mandel.al",   the file given to the compiler
 "files": [PATH, ...],                     every file read, in order
 "texts": {PATH: TEXT, ...},               those that are texts of the compiler
 "functions": [FUNCTION, ...],
 "globals": [GLOBAL, ...],
 "graphs": [GRAPH, ...],
 "routes": [ROUTE, ...],
 "channels": [CHANNEL, ...]}
```

`file` anywhere is an index into `files`; `line` counts from 1. Paths are
those the compiler opened: relative to the directory it ran in when the
program was given so.

`texts` has the text of each file of `files` that is no file on disk but
a text in the compiler: `prelude`, which every program has (`SYNTAX.md`,
"The prelude"), `tests`, the main of `parser --test` ("Tests"), and
`format`, the functions that `format(...)` calls, in a program that
formats ("Formatting"). A reader takes their text from there; they are
not edited.

## Functions

```
{"name": "srv_model", "kind": "coro", "export": 1,
 "file": 10, "line": 715, "end": 797,
 "params": [{"name": "x", "type": "i64"}],
 "results": [{"name": "r", "type": "stream<i32>"}],
 "body": [STEP, ...],
 "reads": ["g_srv_jobs", ...], "writes": ["g_pos", ...]}
```

- `kind`: `fn`, `coro`, `kernel` (a `kernel fn`) or `extern` (no file,
  no line and no body). `export` is there for `export fn`.
- `line` and `end`: the first and the last line of the function.
- `type`: as the source writes it (`i64`, `[f32]`, `chan<msg>`,
  `stream<i32>`, a struct).
- `reads`, `writes`: the globals the function itself reads and writes
  (not those of the functions it calls).
- The functions come in the order of the source, files in the order they
  were read, then the `extern` ones.

### Steps

A body is the list of what the function does that the graph shows, in
the order of the source: its calls of the functions of the program, the
builtins that make or use the topology, and the loops, branches and
closures that hold them. Arithmetic, loads and stores are left out: the
graph stops at calls (decision E5). Every step has a `line` and one of
these:

| Step | Fields |
|---|---|
| a call | `"call"`: the function; `"route": 1` when it is a route |
| a builtin | `"op"`: what it does (below), `"name"`: the builtin (`__chan_send`) |
| a loop | `"loop"`: its condition as text (`"i < n"`), or `"in CH"` for `for x in CH` over a channel; `"body"`: its steps |
| a branch | `"branch"`: `"if"` or `"match"`; `"text"`: the condition or the value matched; `"arms"`: a list of steps for each arm (an `if` has two, the second for `else`, empty when there is none); `"labels"`: the pattern of each arm of a `match` |
| a closure | `"closure": "closure"`, `"body"`: its steps |

A loop, a closure or a branch with no step inside is left out. The
`line` of a loop or a branch is that of its condition.

Calls and builtins can have:

- `set`: the variable (or global) the result goes to;
- `use`: the variables and globals in the arguments;
- `refs`: functions of the program given as values (a callback, a
  function for `__par_for`);
- `chan`: the channels (ids into `channels`) of a send, a receive, a
  close, or of `__chan_create`; a list, since a channel can come from
  more than one place;
- `cap`: the capacity given to `__chan_create`, as text; `cap_at`: its
  place in the file of the function (see "Places in the source");
- `fn`: the function a coroutine, a thread or `__par_for` runs, or the
  coroutine that `__coro_resume`, `__sched_spawn` or `await` works on,
  when the compiler can tell;
- `sched`: 1 when the coroutine goes to the scheduler at once
  (`__sched_spawn(q, __coro_create(f, ...))` is one step);
- `on`: the first argument of `__io_wait`, `__thread_wait`,
  `__thread_wake` and the other input and output builtins, as text (the
  descriptor or the word waited on);
- `port`: the port of a `__yield_to`.

The kinds of `op`:

| op | builtins |
|---|---|
| `chan` | `__chan_create` |
| `send` | `__chan_send`, `__chan_send_b` |
| `recv` | `__chan_recv`, `__chan_recv_b`, `__chan_wait_recv` |
| `close` | `__chan_close` |
| `coro` | `__coro_create` |
| `spawn` | `__sched_spawn` (of a coroutine made elsewhere) |
| `run` | `__sched_run` |
| `resume` | `__coro_resume` |
| `yield` | `yield`, `__yield_to` |
| `await` | `await` |
| `thread` | `__thread_spawn` |
| `par` | `__par_for` |
| `wait`, `wake` | `__thread_wait`, `__thread_wake` |
| `io` | `__io_wait`, files (`__os_read`, `__os_write`, `__os_open`, `__os_create`, `__os_map_file`) and sockets (`__socket_*`) |

## Channels

A channel is a value, so the compiler follows it from `__chan_create` to
where it is kept and from there to every send and receive: through
globals, fields, words of memory (`__mem_store(j + 24, ch)`), locals,
results of functions, and arguments of calls into parameters,
coroutines included.

```
{"id": 1, "name": "g_srv_jobs", "via": "global", "cap": "256",
 "fn": "srv_serve", "file": 10, "line": 1702}
```

- `id`: its index in `channels`, which steps and graphs use.
- `via`: where it is kept: `global`, `field`, `memory` (`name` is then
  `+K`, the offset of the word in its block), `local` (of `fn`),
  `result` (of a function), `param` (a channel that only comes in as a
  parameter, whose making the compiler did not find), or `edge` (an
  edge of a graph block, `graph`).
- `cap`, `fn`, `file`, `line`: the capacity as text and where it is
  made; `type`: the type of an edge of a graph block, as it is written
  in `chan<...>` (`i64`, `Point`, `[f64]`, `string`).
- `param`: on an edge that is a parameter of its graph, the place of the
  parameter among the parameters (from 0). Such an edge has no `cap`: it
  is the edge that the graph is given where it is a node.
- `first`: on an edge of a graph block that holds values when the graph
  starts, their texts: those of `first: [...]` of its declaration, then
  the value of every `delay(V)` that writes it (`"first": ["0"]`).
- `full`: on an edge that drops values when it is full, what it drops:
  `drop_new`, `drop_oldest` or `latest`.

The sends and receives of a coroutine that is a node have the edges of
its graph as their channels, in every graph of the program.

A send or a receive whose channel cannot be followed gets a channel of
its own, `via` `param` or `local`, with no `cap`.

## Globals

```
{"name": "g_srv_jobs", "type": "i64", "file": 10, "line": 41}
```

## Graphs and routes

Every `graph` block of the program (`SYNTAX.md`, "Graphs"), in the order
of the source:

```
{"name": "stage", "file": 0, "line": 54,
 "params": [{"name": "from", "type": "chan<i64>", "edge": 0, "way": "in"},
            {"name": "to", "type": "chan<i64>", "edge": 1, "way": "out"},
            {"name": "k", "type": "i64"}],
 "edges": [0, 1, 2],
 "nodes": [{"fn": "square", "kind": "fn", "line": 57,
            "reads": [0], "writes": [2]},
           {"fn": "scale", "kind": "coro", "line": 57, "args": "k",
            "reads": [2], "writes": [1]}]}
```

- `main`: 1 on the graph that is the program (the one without
  parameters when the program has no `main`); at most one has it.
- `params`: the parameters of a graph that is a node of other graphs. A
  parameter that is an edge has `edge`, its channel, and `way`: `in`
  when the nodes of the graph read it, `out` when they write it. The
  others are values, with their `type`. A graph with ports
  (`graph g(from: stream<i64>, k: i64) (to: stream<i64>)`) has its
  streams, then its results (`"type": "stream<i64>"`, way `out`), then
  its values, the order of the parameters of `NAME.graph`.
- `edges` are channels (`via` `edge`), those that are parameters first;
  a node `reads` and `writes` them.
- A node: `host` is its `@HOST`, `group` 1 for `@HOST[]`, `copies` the
  text of its count, `args` the text of its other arguments. `ordered`
  is 1 when its copies keep the order of the values, `by` the text of F
  when each value goes to the copy of its key, `fail` what a failure in
  it does (`stop`, `skip`, `restart`, or the name of the edge that gets
  the texts), `state` 1 when the library keeps the state of its copies
  (`args` then leaves out the last parameter, which the library gives),
  `memo` 1 when a call of it that was done before is not done again
  (`SYNTAX.md`, "The store in a graph").
  `fused` is the number of the first node of the run of
  functions that runs as one node with it (`SYNTAX.md`, "Parts of the
  library"). `kind` says what `fn` names:

| `kind` | `fn` |
|---|---|
| `coro` | a coroutine of the program; one whose results are `stream<TYPE>` writes its results (`writes` in their order), and one of them without a channel among its parameters may read one edge, for each of whose values it yields one; one with parameters `stream<TYPE>` reads those (`reads` in their order), and its other parameters are its arguments |
| `fn` | a function of one value |
| `graph` | another graph of the program, with parameters: its edges that are parameters are the `reads` and `writes` of the node, in their order |
| `route` | a route of the program (`routes` below) |
| `part` | a part of `lib/graph.al` (`source`, `sink`, `map`, `filter`, `reduce`, `scan`, `delay`, `broadcast`, `merge`, `concat`, `split`, `route`, `zip`, `combine_latest`, `join`, `window`, `ticks`, `window_ms`, `timeout`, `debounce`); its `args` are its place, its functions or its values |

A node `spawn NAME` has `"spawn": 1`, and its `kind` is that of what it
starts: `coro` or `graph`. It `reads` one edge, whose values it starts
NAME for, and `writes` the edges that every copy writes; its `copies`
are how many may run at once (on each host, with `"group": 1`).

```
{"fn": "source", "kind": "part", "line": 16, "args": "\"stdin\"",
 "reads": [], "writes": [0]}
{"fn": "stage", "kind": "graph", "line": 62, "args": "2",
 "reads": [4], "writes": [3]}
```

For every graph the compiler writes a coroutine `NAME.graph`, and for a
route that is a node `NAME.node`; both are in `functions`, as is the
`main` that it writes for the graph that is the program.

A route:

```
{"name": "Firewall", "file": 0, "line": 17,
 "arms": [{"to": "allow_http", "when": "pkt == 80"}, ...,
          {"to": "drop_packet"}]}
```

An arm without `when` is the default (`_`).

## Places in the source

So that a tool can change the source of what it shows (the editor of
`tools/graphview`), the parts of every `graph` block and the
capacities of `__chan_create` have their places in their file:
`[START, END]`, the bytes START to END (not included) from the start of
the file. They count bytes of UTF-8, not characters.

For this block, at byte 356 of its file:

```
graph main {
    work = chan<i64>(8)
    let n: i64 = graph_num(0, 5)

    numbers(n) |> twice |> work
    work |> @left/square[2] |> print
}
```

the graph has `"at"`:

```
"at": {"span": [356, 497],          from `graph` to its `}`
       "open": 368,                  the byte after `{`
       "close": 496,                 the byte of `}`
       "stmts": [["edge", 373, 392], ["let", 397, 425],
                 ["chain", 431, 458], ["chain", 463, 495]]}
```

`stmts` are its statements in order: an edge (`NAME = chan<T>(SIZE)`),
a `let` or a chain of nodes and edges (`A |> B |> C`), from their first
byte to the end of their last token.

A parameter of a graph has `"at"`, the place of its name between the
parentheses: `"at": [1455, 1459]` for `from` of `graph stage(from:
chan<i64>, ...)`.

A node has `"at"`; that of `square`:

```
"at": {"stmt": 3, "span": [471, 486], "host": [471, 477],
       "name": [477, 483], "copies": [483, 486]}
```

`stmt`: the statement it is in (an index into `stmts`); `span`: all of
it, `@left/square[2]`; `host`: `@left/` (or `@left[]/`); `name`: the
function; `copies`: `[2]`; `args`: its arguments with their parentheses,
`(n)`. A part the node does not have is left out.

An edge (a channel `via` `edge`) has `"at"`; that of `work`:

```
"at": {"uses": [[454, 458], [463, 467]], "stmt": 0,
       "name": [373, 377], "type": [385, 388], "size": [390, 391],
       "after": 389}
```

`uses`: the names of the edge in the chains; `stmt`: its declaration;
`name`, `type` (inside `<>`) and `size` (inside `()`) in it; `after`:
the byte after `>`, where a size goes when it has none. An edge without
a name (`A |> B`) has only `"uses": []`, and an edge that is a parameter
only its `uses`: its name is at the parameter of the graph.

## The live view

A program with a graph started as `PROGRAM --graph-live=WHERE ARGUMENTS`
(`WHERE` a descriptor or a file) writes a line of JSON about its graph
about every 100 ms, and a last one with `"end": 1` when the graph has
ended (`lib/graph.al`, "The live view"; not on a page):

```
{"graph": "main", "t": 1200, "end": 0, "workers": 5, "busy": 3,
 "nodes": [{"name": "numbers", "in": [["main", 0]], "copies": 1, "run": 0,
            "value": 0, "room": 1, "io": 0, "done": 0,
            "waits": "room in the edge from numbers to steps"},
           {"name": "steps", "in": [["main", 1]], "copies": 1, "run": 0,
            "value": 1, "room": 0, "io": 0, "done": 0,
            "spawn": {"live": 6, "made": 43}},
           {"name": "walk", "in": [["main", 1], ["steps", 0]], "copies": 6,
            "run": 5, "value": 0, "room": 1, "io": 0, "done": 0, "of": 6}, ...],
 "edges": [{"name": "counts", "in": [["main", 0]], "size": 16, "len": 3,
            "writers": 7, "readers": 1}, ...]}
```

A node and an edge of the graph itself (not of a copy that `spawn`
started) also say how the time since the line before went, and how many
values went through:

```
{"name": "slow", "in": [["main", 2]], "copies": 1, "run": 1, ...,
 "time": {"run": 94, "value": 0, "room": 0, "io": 0}, "slow": true}
{"name": "", "in": [["main", 1]], "size": 8, "len": 8, ...,
 "sent": 100000, "rate": 1333333, "full": 85}
```

- `t`: milliseconds since the graph started; `workers` and `busy`: the
  threads of its scheduler, and how many of them run coroutines.
- `in`: where the node or the edge stands, a list of `[BLOCK, NUMBER]`
  from the graph of the program down: number NUMBER among the nodes (or
  the edges) of the graph block BLOCK, as `graphs` has them here. A node
  of a graph that stands in another one, or that `spawn` started, has a
  pair for each graph on the way: `[["main", 1], ["steps", 0]]` is node 0
  of `steps`, in the copies that node 1 of `main` started.
- A node: its copies (`copies`) by what they do: `run` (running or ready
  to), `value` (waits for a value of an edge), `room` (waits for room in
  one), `io` (waits for a descriptor), `done` (ended). `waits` says for
  what one of them waits. A `spawn` node has `spawn`: how many copies run
  (`live`) and how many it has started (`made`).
- An edge: `size`, how many values fit; `len`, how many wait in it;
  `writers` and `readers`, the copies of nodes that still write and read
  it (both 0 when it has ended).
- The nodes and edges of the copies that one `spawn` node started are one
  entry each, the sums over `of` copies.
- `time`: the share in percent of the time since the line before that the
  copies of the node ran, waited for a value, for room and for a
  descriptor (a thread looks every 2 ms). `slow`: the node that limits the
  graph: it ran at least half of that time and waited for room less than
  a fifth of it, while another node waited for a third or more.
- `sent`: how many values have gone into the edge (the runtime counts them
  in the channel); `rate`: how many a second since the line before;
  `full`: the share in percent of the looks that found it full;
  `dropped`: on an edge with `full:`, how many values it dropped.
- `failed`: on a node with `fail:`, how many failures it had.
- `memo`: on a node that says `memo`, `{"hits": N, "misses": M}`: the
  calls that the memo table of the store had, and those that ran.
- `last`: with `--graph-tap` too, on an edge of numbers or `bool`, the last
  values that went into it, up to 4, the newest last (a float as its
  digits, `null` for one that JSON cannot write). The editor writes them on
  the edge while the program runs.

`PROGRAM --graph-stats ARGUMENTS` writes the same for the whole run as a
table to the error output when the graph has ended; the options may
stand in front of the arguments in any order.

## Checks

What the checks of the compiler found, after the types (the rest of the
graph is the program as it was read):

```
"checks": {
  "contracts": [{"function": "half", "kind": "requires", "file": 0, "line": 3,
                 "text": "x >= 0"}, ...],
  "claims": [{"function": "bump", "file": 0, "line": 4,
              "what": "ensures (at the end)", "answer": "does not hold",
              "values": "x = 255"}, ...],
  "secrets": [{"function": "same", "params": ["key"], "declared": ["key"],
               "result": 1}, ...],
  "waits": [{"graph": "main", "file": 0, "line": 25, "node": "feed",
             "waits": "room", "edge": "right"}, ...],
  "repeat": [{"graph": "stage", "repeatable": true},
             {"graph": "main", "repeatable": false, "node": 3,
              "why": "merge takes the values of its edges as they come"}, ...]}
```

- `contracts`: every `requires`, `ensures`, `decreases` and `secret` of a
  function, and the `invariant`s, `decreases` of its loops and `assert`s
  in its body, in the order of the source. `kind` is the word, `text` the
  expression (for `secret` the name of the parameter).
- `claims`: what the prover says of each claim ("Proofs" in `SYNTAX.md`):
  `answer` is `proved`, `does not hold` (with the values of the
  parameters in `values` when it has them) or `not proved`. Only with
  `--verify` or `--proofs`, else `[]`; `what` is as `alang-verify` writes
  it (`requires of half (line 3)` is at a call of `half`).
- `secrets`: the functions that the checker of secrets follows with
  secrets (`SYNTAX.md`, "Secrets and time"): `params` the parameters that
  hold one (their value or their memory) in some call, `declared` those
  of its `secret`, `result` 1 when its result may be one. `[]` in a
  program without `secret`.
- `waits`: for a graph that may wait for ever (the warning of the
  compiler), each node that would wait: `waits` is `room` or `value`,
  `edge` the name of the edge, or `from` and `to`, the nodes of an edge
  without a name.
- `repeat`: for every graph, in the order of `graphs`, whether it gives
  the same output in every run (`SYNTAX.md`, "Graphs that repeat"); when
  not, `why`, and `node`, the number of the node that makes it so among
  the nodes of the graph (left out when an edge does).

## Text of expressions

Conditions, capacities and arguments are written back as alang text with
parentheses around inner operations (`(i < n) && (__mem_load(j + 16) ==
0)`); a text longer than 60 characters ends in `…`.

## Versions

Since the compiler that knows `spawn` a node may have `"spawn": 1`; a
reader of version 2 that does not know it sees a coroutine or a graph.
Since the prelude (compiler `5ff72d5`) `files` has `prelude`, whose text
is in `texts`; a reader that does not know `texts` finds no such file.

- **2**: `graphs` has every graph block of the program, not only the one
  that runs, which now has `"main": 1`. A graph has `params`, and no
  `kind` any more (version 1 had `"kind": "coro"` on its one graph). A
  node always has a `kind`: `coro`, `fn` and `graph` are new beside
  `part` and `route`. An edge that is a parameter has `param`. The type
  of an edge is any type that a channel carries.
- **1**: the first version.
