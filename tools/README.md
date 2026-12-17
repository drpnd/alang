# alang Tools

## The graph of a program (graphview)

`tools/graphview/graphview.sh PROG.al` writes one HTML page that draws
the graph that the self-hosting compiler writes with `--emit-graph`: the
processes of the program (main, coroutines, threads) and the channels
between them, the calls of every function, `graph` blocks and routes.
`graphview.sh --edit PROG.al` serves it to edit the `graph` block and
the capacities of channels, and writes the edits to the source.
See [graphview/README.md](graphview/README.md), and
[graphview/FORMAT.md](graphview/FORMAT.md) for the JSON. dfv and aldb
below are tools of the C bootstrap.

## Data Flow Visualizer (dfv)

Generates Graphviz DOT output from alang DFIR (Data Flow IR).

### Usage

```bash
# Generate DOT from alang source
bootstrap/tools/dfv input.al > output.dot

# Create PNG image (requires graphviz)
bootstrap/tools/dfv input.al | dot -Tpng > output.png

# Create SVG
bootstrap/tools/dfv input.al | dot -Tsvg > output.svg
```

### Features

- Visualizes SSA def-use chains as data flow graphs
- Each instruction becomes a node with opcode, result, and operands
- Color-coded by instruction type:
  - Yellow: constants
  - Blue: arithmetic (add, sub, mul, div)
  - Pink: comparisons
  - Salmon: control flow (br, ret)
  - Cyan: function/syscall calls
  - Wheat: memory operations (load, store)
  - Plum: data flow primitives (send, recv, yield)
  - Khaki: phi nodes
- Shape-coded by instruction category:
  - Ellipse: constants
  - Diamond: control flow
  - Box3D: calls
  - Cylinder: memory ops
  - Hexagon: data flow ops
- Function clusters with block subclusters
- Graph-level visualization for data flow graphs

## alang Debugger (aldb)

Interactive debugger for inspecting alang programs at the IR level.

### Usage

```bash
bootstrap/tools/aldb input.al
```

### Commands

| Command | Description |
|---------|-------------|
| `info func [name]` | List all functions, or show details of a specific function |
| `info stats` | Show IR statistics (functions, blocks, instructions) |
| `dfir` | Print the full DFIR in textual format |
| `dot` | Generate DOT graph (same as `dfv`) |
| `break <func>` | Set a breakpoint at a function |
| `list` | List all breakpoints |
| `help` | Show available commands |
| `quit` | Exit the debugger |

### Example Session

```
$ bootstrap/tools/aldb examples/gemma4_cpu/legacy/gemma4_alang.al
aldb — alang Debugger
Loaded: examples/gemma4_cpu/legacy/gemma4_alang.al
IR Statistics:
  Functions: 10
  Blocks: 80
  Instructions: 564
  Graphs: 0
  Globals: 4

aldb> info func
Functions:
  [0] sys_write (1 blocks)
  [1] print_str (4 blocks)
  [2] print_line (1 blocks)
  ...
  [9] main (4 blocks)

aldb> info func print_str
Function: print_str
  Type: function
  Blocks: 4
  Args: 1
  Block $entry: 4 instructions
  ...

aldb> quit
```
