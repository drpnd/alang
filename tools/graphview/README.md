# graphview: the graph of an alang program

A viewer and editor of the graph that the compiler writes
(`parser --emit-graph`, [FORMAT.md](FORMAT.md)): the graph editor of
`docs/design/26-graph-editor.md` in the design documents. It draws the
processes of a program (the main thread, coroutines and threads) with
the channels between them, the calls inside every function, the `graph`
blocks and the routes, and it keeps where you move the cards in a file
beside the source. With `graphview.sh --edit` it also edits the `graph`
blocks and the capacities of channels, and writes the edits to the
source ([Editing](#editing)), and it runs the program and draws on its
graph what it does ([The live view](#the-live-view)).

```bash
ALANG_COMPILER=/tmp/alang-fp/g1/parser tools/graphview/graphview.sh examples/gemma4_cpu/fast/gemma4_fast.al
open gemma4_fast.html
```

`graphview.sh PROG.al [OUT.html]` runs the compiler (`ALANG_COMPILER`,
else `parser` on the PATH) and writes one HTML page with the graph, the
source files it names and the layout of `PROG.layout.json` (when there
is one) in it: the page works from disk, with no server and nothing from
the network. It needs python3 to put the page together.
`GRAPHVIEW_JSON=FILE` keeps the graph too.

`graphview.html` opened as it is (beside `graphview.js`) reads a graph
that the compiler wrote: Open graph, or drop the file on the page. It
then has no sources to show.

## Views

The list on the left has the views and every function, by file; find a
function by typing part of its name.

- **Processes.** A box for each process: main, every coroutine that
  `__coro_create` or `__sched_spawn` starts, every thread of
  `__thread_spawn` and the workers of `__par_for`, found from main by
  following calls. Inside a box, the functions on the way from its start
  to a channel, a spawn, a wait, a yield or an `__io_wait`, with what
  each does to the topology. Thick arrows are channels with their
  capacity, from the function that sends to the one that receives (a
  card of its own for a channel with more ends); dotted arrows start,
  resume or wake a process. A stacked box has many instances (it is
  started in a loop: ×N), a heavy border is threads, and the yellow box
  is one coroutine that many instances send to (the model of the Gemma 4
  server). **Functions** off draws one card a process, for programs
  with many functions on the way (dfvmd); it is off when there are more
  than 40. **Shared globals** draws the globals that a coroutine or a
  thread writes and another one uses (main left out).
- **A function** (`#fn/NAME`). Its calls from top to bottom, with the
  builtins of the topology; loops are boxes with an arrow back, a branch
  has a box for each arm (`else if` chains are arms of one box). A grey
  arrow carries a variable from the call that sets it to the next call
  that uses it; click a call to see all of its variables. A card of a
  parameter is at the top, one of the results at the bottom.
- **A graph block** (`#graph/NAME`), one view for every graph of the
  program (the list says which one runs): its nodes on their hosts, a
  stack for a group of hosts or copies, the channels between them with
  their type and capacity. A node is a coroutine, a function, a part of
  `lib/graph.al` (`source`, `map`, ...; its card shows its place or its
  function), a route or another graph, each drawn in its own way. A
  coroutine that yields (its results are `stream<TYPE>`, the edges it
  writes) says `yields` on its card. A `spawn NAME` node, which starts a
  new coroutine or graph for every value, is a stack titled `spawn NAME`
  that says how many may run at once; it opens the graph or the
  coroutine that it starts. The
  edges that are parameters of the graph are cards with a dotted border
  at its two ends: those it reads on the left, those it writes on the
  right. The nodes stand in columns from left to right along their
  edges; when the columns would be wider than about 1000 pixels, they
  wrap into bands of about the same width, one below the other, so a
  long chain does not make one wide row.
- **A route** (`#route/NAME`): its handlers and their conditions.

Click a card for what it is on the right: where it is in the source and
the lines, its parameters and results, who calls it and what it calls,
its channels and globals. Double-click it (or press Enter on it twice)
to open the calls of its function, the route it calls, or the graph
that a node is (and the function of a part: `map(double)` opens
`double`). The graph block of a graph says which graphs it is a node
of. Click the label of an arrow for its channel; for an edge of a
graph block that is the nodes that write it and those that read it. The
cards and the panel show the arguments of a node as the source has them
(a closure too). The browser's back button goes back.

## Layout

Drag a card to move it, or a box by its title to move what is in it;
drag the background to scroll, and zoom with the buttons or with the
wheel and Ctrl or Cmd. Positions are kept in the browser
(`localStorage`, by program) and **Export layout** saves them as
`PROG.layout.json`: put it beside `PROG.al` (decision E4), and
graphview.sh puts it into the next page. **Reset layout** puts the
cards of the view back where the layout file, or the automatic layout,
has them.

```
{"alang_layout": 1, "program": "examples/graph/mandel.al",
 "views": {"processes:calls": {"main/main": [60, 66], ...},
           "fn:compute": {"compute/rows#1": [40, 190], ...}}}
```

A view is `processes` (one card a process), `processes:calls`,
`fn:NAME`, `graph:NAME` or `route:NAME`; a card is named by its path in
the program: `PROCESS/FUNCTION` in the processes, `FUNCTION/CALLEE#K`
(the K-th call of CALLEE) in a function, `GRAPH/FN#K` in a graph (the
K-th node of the block that runs FN, from 1) and `GRAPH/:NAME` for the
edge NAME that is a parameter of it.

## Editing

```bash
ALANG_COMPILER=/tmp/alang-fp/g1/parser tools/graphview/graphview.sh --edit examples/graph/mandel.al --open
```

`graphview.sh --edit PROG.al [--port N] [--open]` (or `graphedit.py`)
serves the page on 127.0.0.1 and prints its address, with a key in it
that every request needs. Run it where you compile the program: the
paths of imports are relative to that directory. Then:

- **A node** of a graph block (click it): its host (`@HOST/`, or a group
  of hosts, `@HOST[]/`), its copies, its arguments, and the edge that
  each of its channels reads or writes (of the same type). **Remove
  the node**: a node with one edge in and one out of the same type
  leaves its place to the edge in; else what only lived through it (the
  edges it alone wrote or read, and the nodes that would be left
  without an edge) goes too, and the page asks first, with the list.
- **An edge** (click its label): its name, its type (any type a channel
  carries: the page offers the number types and the types that the
  program's edges and functions use) and its capacity; an edge without
  a name (`A |> B`) gets one and a declaration. An edge that is a
  parameter of the graph has only its name, which changes at the
  parameter and in the chains. **Insert a node on the edge**: anything
  that reads one edge and writes one, or a new coroutine, which is
  written before the block (it passes on what it reads).
- **Nothing chosen**: add a node that reads and writes edges that are
  there.
- **spawn**, in both forms: the new node is `spawn NAME`, a new NAME for
  every value of the one edge it reads: a coroutine of channels or a
  graph with parameters, whose last parameter is the value and whose
  channels it writes; its copies are then how many run at once. A node
  that is `spawn NAME` keeps the word when it changes.
- **What a node can be**, in both forms: a coroutine or a function of
  one value (not the coroutines of `lib/graph.al` that run the parts; a
  coroutine that yields writes the edges of its results
  `stream<TYPE>`; one without a channel may read one edge and yield one
  value for each), a new coroutine, another graph with parameters (it reads
  and writes its edges that are parameters, and takes its other
  parameters as arguments), a route (one edge for all its arms, or one
  for each) and a part of `lib/graph.al`, with its function or place as
  its arguments: `filter` with `|x| x > 2`, `sink` with `"stdout"`. A
  part of several edges (`merge`, `concat`, `broadcast`) takes up to
  four here; the text takes more.
- **Nodes into a graph of their own.** Shift and a click choose nodes
  (the chosen ones have a heavy border); with a name, **Move** writes a
  new graph before the block and puts it in their place as one node.
  The edges that only they use go with them; the edges to the other
  nodes become its parameters (`from` and `to` for edges without a
  name), and so does every `let` and parameter of the block that their
  text names. Refused: all nodes of the block (the new graph would have
  no edge to the rest), nodes that both read and write an edge of
  others, and a `let` without a type.
- **A channel made by `__chan_create`**, in any view (click it): its
  capacity, at each place that makes it.
- **Undo** and **Redo** in the bar, for the edits made here.

Every edit is a change of the text at the places the compiler gave
([FORMAT.md](FORMAT.md), "Places in the source"). The page makes it
(`graphview.js`, "Editing") and refuses one that would leave an edge
without a node that writes it or one that reads it, or a node without
its channels, as the compiler does. The server applies it to a copy of
the files, compiles the copy (`--emit-graph`), and writes the files only
when it compiles; else the page shows the errors and nothing changes.
A statement of the block whose nodes change is written again, one node
or chain of nodes a line (a comment inside it is lost; one after it on
its line stays). The positions of the cards are written to
`PROG.layout.json` as you move them, and stay after an edit. The page
asks every two seconds whether a file changed on disk: an edit in a
text editor shows in the graph, and while the program does not compile
the page shows the errors and the last graph that compiled, and edits
wait.

A graph with parameters is edited like the one that runs. Its edges
that are parameters stay: the page refuses an edit after which no node
would use one, or a node would write one that the graph reads (to add
or take away a parameter, change the text: the nodes that use the graph
change with it).

Not edited here: the code of functions, the arms of a route, the
parameters of a graph, and the processes view beyond capacities (the
topology there is code: decision E1). A coroutine that a removed node
ran stays in the source, and so does a graph that no node uses any
more.

## The live view

**Run** in the bar of the edit server builds the program (the compiler,
then `dfvm-as --exec`: `DFVM_AS`, else the `dfvm-as` beside the compiler
or on the PATH), runs it in the directory of the server with the
arguments in the box beside it and with `--graph-live`, and asks for what
it says every 300 ms while it runs. The program writes a line of JSON
about its graph about every 100 ms ([FORMAT.md](FORMAT.md), "The live
view"). On the view of a graph block:

- under each card what its copies do: how many run (or may run), wait
  for a value, wait for room in an edge, wait for a descriptor, or have
  ended. A green card runs, a red one waits for room in an edge (what
  comes after it is slow), an amber one waits for I/O; one that has
  ended is pale. A card that is a graph sums its nodes.
- on each edge how many values wait in it of how many fit (`3/8`), red
  when it is full, pale and dashed when it has ended.
- on a `spawn` card how many copies run and how many it has started; the
  view of the graph that it starts sums all of its copies (`12/24, 6
  copies` on an edge).

The bar says how long it runs and how many of the threads of the graph
are busy, or how it ended; a box below the graph has the last lines of
its output (`!` before the error output). **Stop** ends it, and so does
the end of the server. The processes view and the function views show no
live state, and a graph that a daemon runs on several hosts is not run
here.

## The checks of the compiler

The graph has what the checks of the compiler found ([FORMAT.md](FORMAT.md),
"Checks"), and the page shows it without a run:

- the view of a function: a card **contracts** beside its parameters
  with its `requires`, `ensures`, `invariant`, `decreases`, `assert` and
  `secret`. With `graphview.sh --verify PROG.al` (or `--edit --verify`,
  which proves again after each edit) the compiler proves them with Z3
  (`parser --emit-graph --verify`) and each gets a mark: ✓ proved, ✗ does
  not hold, ? not proved; the card is green, red or amber, and the details
  give the values for which a claim does not hold, and the claims of
  indexes, divisors and calls that are not proved.
- the list of functions marks them ✓, ✗ or ? and `secret` (the checker of
  secrets follows secrets through them; the details say in which
  parameters).
- the view of a graph block that may wait for ever (the warning of the
  compiler): the nodes that would wait are red (for room) or amber (for a
  value), with what they wait for under them, and the edges between them
  dashed red, as the live view shows a graph that is stuck.

## Files

- `graphview.sh`: writes the page (`--verify`: with the proofs), or
  serves it to edit (`--edit`).
- `graphview.html`: the page, its styles and the key.
- `graphview.js`: the model, the views and the edits (no DOM: `test.js`
  and `test_edit.js` run them in deno), then the page.
- `graphedit.py`: the server that writes the edits and runs the program
  for the live view (python3, nothing else).
- `test.js`, `test_edit.js`, `test_server.py`: tests of the views (and
  of what a line of the live view puts on them), of the edits (each
  compiles, and the edited programs run) and of the server, with Run
  and Stop (`selfhost/tests/run_graph_tests.sh` runs them with the other
  tests of the graph).
- `FORMAT.md`: the JSON of `--emit-graph`.
