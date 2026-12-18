# The graph of a program: the JSON of `--emit-graph`

```bash
parser --emit-graph prog.al prog.graph.json
```

writes the graph of a program instead of its DFVM assembly. The
compiler compiles the program all the same and writes nothing when it
has an error, so a graph is always that of a program that compiles
(decision E2 of `docs/design/26-graph-editor.md` in the design
documents). `tools/graphview` draws it; this file is for other tools.

The file is one JSON object. Its version is `"alang_graph": 1`: a field
may be added without a new version, a field that changes its meaning
gets one. A field that has nothing to say is left out, unless it is a
list (`[]`).

```
{"alang_graph": 1,
 "program": "examples/graph/mandel.al",   the file given to the compiler
 "files": [PATH, ...],                     every file read, in order
 "functions": [FUNCTION, ...],
 "globals": [GLOBAL, ...],
 "graphs": [GRAPH, ...],
 "routes": [ROUTE, ...],
 "channels": [CHANNEL, ...]}
```

`file` anywhere is an index into `files`; `line` counts from 1. Paths are
those the compiler opened: relative to the directory it ran in when the
program was given so.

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
  made; `type`: the type of an edge of a graph block.

A send or a receive whose channel cannot be followed gets a channel of
its own, `via` `param` or `local`, with no `cap`.

## Globals

```
{"name": "g_srv_jobs", "type": "i64", "file": 10, "line": 41}
```

## Graphs and routes

A `graph` block (`SYNTAX.md`, "Graphs"):

```
{"name": "mandel", "kind": "coro", "file": 0, "line": 274,
 "edges": [0, 1],
 "nodes": [{"fn": "compute", "line": 278, "host": "workers", "group": 1,
            "copies": "0", "args": "graph_place()",
            "reads": [0], "writes": [1]}, ...]}
```

`edges` are channels (`via` `edge`); a node `reads` and `writes` them.
`host` is the `@HOST` of a node, `group` 1 for `@HOST[]`, `copies` the
text of its count, `args` the text of its other arguments. `fn` is a
coroutine, a function or a graph of the program; with `"kind": "part"` it
is a part of `lib/graph.al` (`source`, `sink`, `map`, `filter`, `reduce`,
`broadcast`, `merge`, `concat`, `split`, `route`), whose `args` are its
place or its function, and with `"kind": "route"` a route of the program
(`routes` below):

```
{"fn": "source", "kind": "part", "line": 16, "args": "\"stdin\"",
 "reads": [], "writes": [0]}
```

A route:

```
{"name": "Firewall", "file": 0, "line": 17,
 "arms": [{"to": "allow_http", "when": "pkt == 80"}, ...,
          {"to": "drop_packet"}]}
```

An arm without `when` is the default (`_`).

## Places in the source

So that a tool can change the source of what it shows (the editor of
`tools/graphview`), the parts of a `graph` block of coroutines and the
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
a name (`A |> B`) has only `"uses": []`.

## Text of expressions

Conditions, capacities and arguments are written back as alang text with
parentheses around inner operations (`(i < n) && (__mem_load(j + 16) ==
0)`); a text longer than 60 characters ends in `…`.
