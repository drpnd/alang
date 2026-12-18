# graphview: the graph of an alang program

A viewer and editor of the graph that the compiler writes
(`parser --emit-graph`, [FORMAT.md](FORMAT.md)): phases 1 and 2 of the
graph editor of `docs/design/26-graph-editor.md` in the design
documents. It draws the processes of a program (the main thread,
coroutines and threads) with the channels between them, the calls
inside every function, the `graph` blocks and the routes, and it keeps
where you move the cards in a file beside the source. With
`graphview.sh --edit` it also edits the `graph` block and the
capacities of channels, and writes the edits to the source
([Editing](#editing)).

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
- **A graph block** (`#graph/NAME`): its nodes on their hosts, a stack
  for a group of hosts or copies, the channels between them with their
  type and capacity. The parts of `lib/graph.al` (`source`, `map`, ...)
  and routes are nodes like the others.
- **A route** (`#route/NAME`): its handlers and their conditions.

Click a card for what it is on the right: where it is in the source and
the lines, its parameters and results, who calls it and what it calls,
its channels and globals. Double-click it (or press Enter on it twice)
to open the calls of its function, or the route it calls. Click the label of an
arrow for its channel. The browser's back button goes back.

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
K-th node of the block that runs FN, from 1).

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
- **An edge** (click its label): its name, type and capacity; an edge
  without a name (`A |> B`) gets one and a declaration. **Insert a node
  on the edge**: a function of one channel in and one out, or a new
  coroutine, which is written before the block (it passes on what it
  reads).
- **Nothing chosen**: add a node that reads and writes edges that are
  there, of a function or a new coroutine.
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

Not edited here: the code of
functions, and the processes view beyond capacities (the topology there
is code: decision E1). A coroutine that a removed node ran stays in the
source. The language has one graph block a program and no graph inside
another, so nodes cannot be grouped into a subgraph yet (E6, declared
topology, is phase 3).

## Files

- `graphview.sh`: writes the page, or serves it to edit (`--edit`).
- `graphview.html`: the page, its styles and the key.
- `graphview.js`: the model, the views and the edits (no DOM: `test.js`
  and `test_edit.js` run them in deno), then the page.
- `graphedit.py`: the server that writes the edits (python3, nothing
  else).
- `test.js`, `test_edit.js`, `test_server.py`: tests of the views, of
  the edits (each compiles, and the edited programs run) and of the
  server (`selfhost/tests/run_graph_tests.sh` runs them with the other
  tests of the graph).
- `FORMAT.md`: the JSON of `--emit-graph`.
