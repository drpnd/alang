# alang Tools

## The graph of a program (graphview)

`tools/graphview/graphview.sh PROG.al` writes one HTML page that draws
the graph that the self-hosting compiler writes with `--emit-graph`: the
processes of the program (main, coroutines, threads) and the channels
between them, the calls of every function, `graph` blocks and routes.
`graphview.sh --edit PROG.al` serves it to edit the `graph` block and
the capacities of channels, and writes the edits to the source.
See [graphview/README.md](graphview/README.md), and
[graphview/FORMAT.md](graphview/FORMAT.md) for the JSON.

## Proofs of contracts (verify)

`tools/verify/alang-verify PROG.al` proves the contracts of a program
(`requires`, `ensures`, `invariant`, `decreases`, `assert`) with the SMT solver Z3:
the compiler writes their claims with `--emit-vc`, Z3 answers each, and
the script says which are proved, which do not hold (with values for
which they are false) and which got no answer in time.
`alang-verify PROG.al OUT.dfasm` then builds the program with the proofs:
a claim that does not hold stops the build, and the checks of the proved
ones are left out. See `SYNTAX.md`, "Proofs".

dfv (the IR of the C bootstrap as a graph) and aldb (a debugger on top of
the C bootstrap) went with the bootstrap; they are at the tag
c-bootstrap.
