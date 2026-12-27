# The store in a graph

Two small programs whose graph reads and writes the store of objects
(`lib/store.al`): a picture whose rows are rendered once, however often
the program runs. [The guide](../../docs/guide/libraries.md#the-store-in-a-graph-sources-sinks-and-memo)
has the calls and the rules; `SYNTAX.md`, "The store in a graph", every
rule.

| File | What it is |
|---|---|
| `brightness.al` | renders the rows of a Mandelbrot picture, each 4096 floats that go into the store, and gives the mean of every row the name `runs/brightness` |
| `show.al` | prints those means from the name |

```bash
parser examples/store/brightness.al brightness.dfasm && dfvm-as brightness.dfasm brightness --exec
parser examples/store/show.al show.dfasm && dfvm-as show.dfasm show --exec

./brightness --graph-stats 2>&1 | grep render     # memo 0 hits, 48 misses
./brightness --graph-stats 2>&1 | grep render     # memo 48 hits, 0 misses
./brightness --graph-stats 64 2>&1 | grep render  # memo 48 hits, 16 misses
./show                                            # row   0  0.0175 ...
dfvm-store memo render                            # the calls that are remembered
dfvm-store name --log runs/brightness             # a version for every run
```

The graph of `brightness.al`:

```
rows(n) |> render[0, ordered, memo] |> (tiles, failed)
tiles |> brightness |> (sums, failed)
sums |> sink("store:runs/brightness")
failed |> sink("stdout")
```

- `render` is a function of one value that says `memo`: for a row it
  puts 4096 floats into the store and gives a `Tile`, the row and a
  reference of 40 bytes. The memo table of the store keeps what each call
  gave, under the program, the function, the value and the processor (the
  code computes with floats). The second run finds every call there; a
  changed program, or a row that was not rendered yet, runs.
- `brightness` maps the floats of a tile from the store (`view()`), and
  gives their mean.
- The sink makes one blob of the means, in the order of the rows
  (`ordered`), and the name `runs/brightness` gets it when the graph has
  ended well. A run that fails or is killed leaves the name as it was.

The programs need no import: a graph that says `memo` or names a place
`store:NAME` has the store. The store is `~/.alang/store`, or the folder
that `ALANG_STORE` names; `dfvm-store gc` takes away what no name and no
record that is in use holds.

`lib/tests/graph_store_check.py` (the suite `lib`) builds both programs
and checks the hits and misses of three runs, the name, the output of
`show`, the live view, and that a changed program renders again.
