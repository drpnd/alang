# Distributed graphs and dfvmd

A `graph` block ([concurrency](concurrency.md#graphs)) can
put its nodes on other machines and in web pages. The program stays one
program: `@NAME/node` says which host runs a node, and the request that
starts the graph says what `NAME` is. `dfvmd` (the daemon,
[install](install.md#dfvmd-first-start)) runs such graphs; `web/dfvm.js`
and `web/graph.js` run them from JavaScript and let pages take part.

`dfvm/daemon/DAEMON.md` is the full description. This chapter is how to
write and start such a program.

Contents: [A graph for several hosts](#a-graph-for-several-hosts) ·
[Starting it on a daemon](#starting-it-on-a-daemon) ·
[From JavaScript](#from-javascript) · [Pages in a graph](#pages-in-a-graph) ·
[Groups and lost hosts](#groups-and-lost-hosts) ·
[A copy for every value on a group](#a-copy-for-every-value-on-a-group) ·
[A graph that outlives its daemon](#a-graph-that-outlives-its-daemon) ·
[The store stays here](#the-store-stays-here) ·
[Speed](#speed) · [Limits](#limits)

## A graph for several hosts

<!-- check: run -->
```alang
coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if chan_send(out, i) != 1 { break }
    }
}

coro square(from: chan<i64>, to: chan<i64>) {
    for v in from {
        let e: i64 = chan_send(to, v * v)
    }
}

coro total(from: chan<i64>) {
    let s: i64 = 0
    for v in from { mut s = s + v }
    println(s)
}

graph main {
    work = chan<i64>(8)
    let n: i64 = graph_num(0, 100)
    numbers(n) |> work |> @workers[]/square[2] |> total
}
```

```output
328350
```

Run as a program, every node runs here and `@workers[]` means nothing; it
prints 328350 (36748880 with the argument 480). Run by a daemon, the
nodes `square` run on every host of the group `workers`, two copies on
each, and `numbers` and `total` on the daemon that got the request.

- `@NAME/node` is one host; `@NAME[]/node` is a group of hosts, any of
  which may be lost while the graph runs. A node without `@` runs on the
  daemon that got the request, the **hub**.
- Values between hosts are numbers, `bool`, `msg` (`lib/msg.al`) and
  structs of numbers: their bytes travel, an address does not. The
  compiler refuses an edge that would take a string, a slice, an address
  or a struct that holds one from a host to another
  ([types on edges](concurrency.md#structs-and-other-types-on-edges)).
- Every host runs the same program and must see the same graph: the
  nodes and edges may not depend on which host runs.
- `graph_arg(i)` and `graph_num(i, default)` read the arguments of the
  request on every host; `graph_copy()` is the number of a copy,
  `graph_place()` the number of the host in its group.
- `graph_fail(text)` stops the whole graph with a message.
- A graph starts as soon as one host of each group is ready, and the
  others join when they can. When the node on a group stops reading
  before the end of its edge on one host, a host that has not come yet
  gets no work once no other host reads: how much such a node does
  depends on how many hosts were there in time.

## Starting it on a daemon

Send the DFVM assembly, then start the graph with the hosts of its names:

```bash
T="Authorization: Bearer $(cat ~/.dfvmd/token)"
parser dist.al dist.dfasm
ID=$(curl -s -H "$T" --data-binary @dist.dfasm http://127.0.0.1:3386/v1/programs | sed 's/.*"id":"\([0-9a-f]*\)".*/\1/')
curl -s -N -H "$T" http://127.0.0.1:3386/v1/programs/$ID/graph \
     -d '{"hosts":{"workers":["here","right"]},"args":["480"],"seconds":60}'
```

```
{"run":4,"graph":{"graph":"main","edges":[...],"nodes":[...]}}
{"host":"workers[0]","ready":1}
{"host":"here","ready":1}
{"started":true}
{"host":"here","out":"36748880\n"}
{"host":"workers[0]","status":0}
{"host":"here","status":0}
{"status":0,"ms":10,"edges":[{"edge":0,"name":"work","values":480,"bytes":3840},...]}
```

A host in `hosts` is `"here"` (a process of this daemon), a name of the
file `~/.dfvmd/hosts` (`right` above: `NAME URL TOKEN` per line),
`{"url":"http://192.0.2.7:3386","token":"..."}`, `"join"` for a page, or
a list of these for a group. Every line of the answer is JSON: `ready`,
`started`, output of each host (`out`, `err`), `lost` and `moved` for
hosts of groups, and at the end `status` (or `error` with the host) and
the traffic of each edge. Setting up the hosts and their tokens is in
[install](install.md#dfvmd-other-daemons-and-groups).

Checked for this guide: this program on two daemons of one Mac, with the
group `["here","right"]`.

## From JavaScript

`web/dfvm.js` runs programs on a daemon, or in the page itself with the
compiler and assembler as WebAssembly modules:

```js
import { connect } from "./dfvm.js";

const daemon = await connect("http://127.0.0.1:3386", token);
console.log(daemon.info.system, daemon.info.processor);   // "macos" "aarch64"
const program = await daemon.load(dfasmText);               // throws ProgramError with messages
const { status, out, ms } = await program.run(["480"]).result;
```

Checked with deno against a daemon: it printed `macos aarch64`, then
status 0 and `36748880`. `run(args, options)` takes `stdin`,
`print(text, fd)`, `seconds`; its `stop()` ends the run, and `result`
gives `{ status, reason, detail, ms, out, err }`.

In a page, `new Tools()` loads `parser.wasm` and `dfvm-as.wasm` (built
with `--target=web`, see `DAEMON.md`, "The page"): `tools.compile(source)`
gives the DFVM assembly of alang source, and `local(tools)` is a host
like a daemon that runs programs in web workers. The same text gives the
same output in both places.

## Pages in a graph

`web/graph.js` starts a graph on a daemon and makes the page one of its
hosts:

```js
import { runGraph } from "./graph.js";
import { pageOptions } from "./page.js";

const program = await daemon.load(text);
const run = runGraph(program, ["480"], {
    hosts: { right: "right", page: "join" },
    join: { page: { tools, ...pageOptions() } },   // nodes @page/... run here
    print: (text, fd, host) => console.log(host, text),
});
const { status, detail, host, edges } = await run.result;
```

- `join` has the hosts that this page is; `worker: true` runs their nodes
  in a web worker so the page stays responsive. Nodes on a page may call
  `lib/web.al` (`pageOptions()` gives its functions).
- Another page takes part with the key that `runGraph` gives to the
  option `key(host, key)`: `joinGraph(url, key, { tools })`, with no
  token.
- A page served over `https://` needs the daemon behind a TLS front end
  ([install](install.md#dfvmd-pages-and-tls)).

`bash examples/graph/build.sh OUT` builds a whole example: the Mandelbrot
set computed by two daemons and a web worker as a group and drawn by the
page. `bash examples/playground/build.sh OUT` builds an editor page that
compiles alang and runs it in the page or on a daemon.

## Groups and lost hosts

A host of a group may be lost (its connection ends, it gives no sign of
life for `--silence` seconds, it is killed) and the graph goes on: the
values it had not finished go to the other hosts of the group. Each value
has its results on the edges once, however often hosts are lost. A node
of a group must therefore:

- read one edge, and may write any number of edges;
- keep nothing from one value for the next (the next may go to another
  host, and a value may come again);
- send only while it works on a value it has read.

What a node does besides sending (printing, writing a file, calling
another server) may happen twice. The hub and hosts outside groups are
not protected by groups: when one is lost, the graph ends, unless it has a
standby.

A host of a group that cannot be reached at the start is lost from the
beginning, and the graph starts with the others. Do not count on the order
of its line `lost` and the line `started`: `lost` comes first when the
machine refuses the connection at once, and later when it does not answer.

## Hosts that fit: Mac and Linux, MLX, FUSE

The daemons of one graph may be different machines: a Mac with Apple
silicon, a Linux server with x86-64. Each daemon translates the same DFVM
text with its own assembler, which writes the system calls of its
machine, so a node runs on either. What runs only where the host has
something says so with `needs(...)`, behind the results of a function or
in the brackets of a node:

<!-- check: run env="ALANG_HAS=a100" -->
```alang
import "lib/host.al"

coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n { chan_send(out, i) }
}

// a card that only some machines have: a label of dfvmd --has
fn infer(x: i64) (r: i64) needs("a100") { mut r = x }

fn shade(x: i64) (r: i64) {
    mut r = x * 2
    // the GPU where there is one: a call inside if host_has does not count
    if host_has("mlx") { mut r = r + 0 }
}

fn show(x: i64) { println(x) }

graph main {
    numbers(3) |> @gpu/infer |> @workers[]/shade |> show
}
```

```output
0
2
4
```

- The words are the systems `macos`, `linux`, `freebsd` and `web`, the
  processors `aarch64` and `x86_64`, `fuse`, `mlx` and `cuda` (an NVIDIA
  GPU on Linux, `lib/cuda.al`), `here` (the
  machine that starts the graph), and labels in quotes, which the user of
  a daemon gives it: `dfvmd --has a100`. `A | B` is one of them:
  `needs(linux | freebsd)`.
- **Files stay here.** Files, sockets, processes and the store stay on
  the machine that starts the graph; what other hosts are for is their
  processors, GPUs and memory. A node whose code opens a file, a socket
  or a process, mounts, or uses the store needs `here`, and so does a
  source or a sink at another place than `stdout`: on a group it is an
  error at compile time, and on another host the hub refuses the graph
  at its start, with the call that does it: `load (os_open in load_rows)
  stays on the machine that starts the graph, ...`. Printing is not such
  a call: what a node prints comes to the client. A node on another host
  gets its data over its edges from a node here that reads it.
- The compiler follows the calls of a node: a node that calls a function
  of `lib/mlx.al` (they say `needs(mlx)`) needs `mlx`, one that calls
  `lib/cuda.al` needs `cuda`, one that calls `lib/web.al` needs `web`, a
  page. A call inside `if host_has("mlx")`
  (`lib/host.al`) or an `if` of `__target_os()` does not count, so code
  that chooses at run time runs anywhere.
- Two needs that no host has at once are an error at compile time:
  `macos` and `linux` in one node, or on the nodes of one host.
- Each daemon says what it has (`GET /v1`: `"has":["linux","x86_64",
  "fuse","ssd"]`), and refuses a part whose nodes need more before any of
  it runs. A host outside groups that does not fit ends the graph at its
  start, with the node and what it needs; on a group the host is left out
  and the others do the work.
- Run as a program, the graph checks its nodes here at the start: without
  `ALANG_HAS=a100` the sample above ends with `graph main: infer needs
  a100, which this machine lacks`.

For MLX on a daemon, `bash tools/mlx/build.sh --daemon ~/.alang/bin/mlx`
on a Mac with Apple silicon makes the folder that `dfvmd` (next to it)
uses: programs whose nodes call MLX are linked with it and run on the GPU.
A daemon whose programs mount file systems finds FUSE itself, and one
on Linux with NVIDIA's driver finds the GPU when the relay of
`lib/cuda.al` is there (`bash tools/cuda/build.sh`): it has `cuda` and
gives its programs the relay (`ALANG_CUDA_RELAY`).
`bash dfvm/daemon/tests/mixed.sh HOST` runs a graph over this machine
and another one reached with ssh, a Mac and a Linux server.

## A copy for every value on a group

`spawn NAME` ([a graph for every value](concurrency.md#a-graph-for-every-value-spawn))
on a group of hosts fans a graph out over machines: each value goes to one
host, which starts a copy of `NAME` for it.

<!-- check: run -->
```alang
coro numbers(out: chan<i64>, n: i64) {
    for i in 1..n + 1 {
        if chan_send(out, i) != 1 { break }
    }
}

// the steps of the Collatz sequence from n
coro walk(n: i64) (r: stream<i64>) {
    let x: i64 = n
    while x != 1 {
        if x % 2 == 0 { mut x = x / 2 } else { mut x = 3 * x + 1 }
        yield x
    }
}

fn one(x: i64) (r: i64) { mut r = 1 }
fn add(v: i64, s: i64) (r: i64) { mut r = v + s }

// a copy of this graph for every number, on one of the hosts
graph steps(out: chan<i64>, n: i64) {
    walk(n) |> map(one) |> reduce(add, 0) |> out
}

graph main {
    counts = chan<i64>(64)
    numbers(graph_num(0, 1000)) |> @workers[]/spawn steps[8] |> counts
    counts |> reduce(add, 0) |> sink("stdout")
}
```

```output
59542
```

Run as a program, every copy runs here. Started with
`"hosts": {"workers": ["here", "gpu1", "gpu2"]}`, every host of the group
gets numbers from the hub and runs up to 8 copies of `steps` at once, each
with its own nodes and edges.

- What a copy sends to the edges of the node is the result of its value:
  the host sends it to the hub when the copy has ended, with the word that
  the value is done. When a host is lost, its values start again in new
  copies on the others, and every result comes once.
- Without `[N]` a host runs as many copies at once as the size of the edge
  that the node reads.
- The results of one copy wait on its host until it has ended (256 MiB at
  most). A copy that sends for ever, such as the server of a connection,
  belongs on one host: `@left/spawn serve` runs all copies there.
- `graph_copy()` in the graph of a copy is its number on its host.

## A graph that outlives its daemon

`"standby"` in the request names daemons that may take the graph over
when the one that started it (the hub) is lost:

```bash
curl -s -N -H "$T" http://127.0.0.1:3386/v1/programs/$ID/graph \
     -d '{"hosts":{"workers":["here","right"]},"args":["480"],"seconds":60,"standby":["right","third"]}'
```

```
{"run":4,"key":"5c0e...","graph":{...}}
{"standby":"http://192.0.2.7:3386"}
```

One of them follows every step of the graph. From JavaScript nothing else
is to do: with `standby: ["right", "third"]` in the options of `runGraph`,
the client and the parts in pages go to the standby by themselves, and
`run.result` is the same as without a loss. Another client keeps the key
and the number of lines that it has got (empty lines are signs of life and
do not count). When its connection ends or is silent, it asks the same
daemon and then the standby for the rest; asking the standby makes it the
hub:

```bash
curl -s -N "http://192.0.2.7:3386/v1/graphs/5c0e.../lines?from=12"
```

Every value and every line of the output still comes once, also when a
daemon that hung comes back after the standby took the graph over: of two
daemons that have the graph, the one that took it over later goes on, and
the other one lets it go. What the program has to keep to:

- A node outside a group starts again from its beginning when its host or
  the hub is lost, with the same values. It must do the same again: no
  clock, no random numbers, no files that change. If it does not, the
  graph ends with an error, never with a wrong result. The compiler says
  which graphs do so by their form
  ([graphs that repeat](concurrency.md#graphs-that-give-the-same-output-every-run)).
- What a node does besides sending and printing happens again.
- Nodes with much data belong on a group: what hosts outside groups get is
  kept for the whole run, in the stores of the hub and of the standby, in
  parts of 4 MiB (`--record`, 4096 MiB), and a host that starts again
  reads all of it again.
- A page outside a group may lose its connection, but when it is closed or
  loaded again, the graph ends.

`"here"` is the daemon that runs the graph, so after a loss another one. In
a group, give the first daemon by its name too (`"workers":["left","right"]`),
and it takes part again when it is back.

`DAEMON.md`, "A graph that outlives its daemon", has every line of the
answer, what is still lost and what it costs; setting it up is in
[install](install.md#dfvmd-a-standby).

## Checkpoints: a graph that goes on after a crash

A standby needs a second daemon that follows every step. A cheaper way for
a long graph is a checkpoint now and then: `"checkpoint"` in the request
names a file on the machine of the hub, `DIR/checkpoints/NAME`, and
`"every"` how many seconds lie between two checkpoints (60 without it):

```bash
curl -s -N -H "$T" http://127.0.0.1:3386/v1/programs/$ID/graph \
     -d '{"hosts":{"left":"gpu1","right":"gpu2"},"args":["480"],"seconds":3600,"checkpoint":"nightly","every":60}'
```

When the hub, another daemon or the machine of one of them crashes, the
graph stops, and the file stays. The same request, once the daemons are
back, goes on from it, and says so:

```
{"checkpoint":41,"from":true}
```

The rules are those of a program that runs alone
([checkpoints](concurrency.md#checkpoints-a-long-graph-that-goes-on-after-a-crash)):
the nodes keep their state in what the library can save, and a sink of a
file gets each value once. Files and connections stay on the machine of
the hub: only nodes without `@HOST`, or on `"here"`, may read or write
them, and the other hosts compute. A page, a standby and `"direct"` do not
go with checkpoints. `DAEMON.md`, "Checkpoints", has the details.

## The store stays here

The store of objects ([libraries](libraries.md#the-store-objects-and-names))
is a library of the program on its machine, as its files are. A graph
over daemons uses it on the machine that starts the graph: its sources
and sinks of the store, and the records of `memo`, are there, and the
other hosts compute.

<!-- check: run env="ALANG_STORE=tmp/guide-store" -->
```alang
coro rows(out: chan<i64>, n: i64) {
    for i in 0..n {
        if chan_send(out, i) != 1 { break }
    }
}

// on the hosts of the group: computation only
fn shade(row: i64) (r: f64) {
    let s: f64 = 0.0
    for i in 0..65536 {
        mut s = s + f64(row * 1000 + i % 7)
    }
    mut r = s
}

fn show(s: f64) { println(s) }

graph main {
    rows(graph_num(0, 4)) |> @workers[]/shade[0, memo] |> show
}
```

```output
196603.0
65732603.0
131268603.0
196804603.0
```

Run as one program, as here, every node runs in it. On daemons, with
`"hosts": {"workers": ["gpu1", "gpu2"]}`, `shade` runs on the hosts of the
group, and the machine that starts the graph keeps its calls:

- **`memo` on other hosts.** The graph has three nodes for `shade`:
  `shade.ask` on the hub's machine looks each row up in its store, and
  only a row that was not done before goes to a host; `shade` there sends
  what it gave back, with its processor; `shade.keep` keeps the record
  and sends the values on in their order. So a second run of the graph,
  by any client, shades nothing on any host, whichever hosts the group has
  then, and a run with more rows shades only the new ones. With floats a
  record has the processor of the host that did the call in it: the first
  values of a run on hosts of another processor than the hub's go to them.
- **Sinks of the store** run on the hub's machine:
  `rows(480) |> @workers[]/shade[0, memo] |> sink("store:runs/shades")`
  makes one blob of the values in the store there, and the name
  `runs/shades` moves when the whole graph has ended well. A graph that
  fails, is stopped or loses its hub changes no name. A graph with a
  standby cannot have a sink of the store yet.
- **References stay on one machine.** A `Ref<T>` names an object of the
  store of one machine, so the hub refuses a graph in which an edge of
  references goes from one daemon to another, before anything runs
  (409, `the edge tiles goes between the hosts here and workers, but its
  values are references to objects of the store, ...: send the data
  itself`). A node here reads the object and sends what the other host
  needs, numbers or a message, over the edge.
- The daemons have a store folder each (`dfvmd --store DIR`, else
  `~/.alang/store`) for the programs that they run as a whole, and for
  the records of their graphs that a standby fetches.

## Speed

Values travel through the hub (a star): only the hub must reach the other
daemons. With `"direct": true` in the request, an edge with one writing
and one reading host, both daemons other than the hub (no page, no group,
no standby), goes from the one daemon to the other instead, over an
encrypted link of their own: 2000 messages of 1 MiB took 3.2 s instead of
5.5 s on one M5 Max, and a value there and back 0.12 ms instead of 0.17
ms. The daemons must then reach each other at the addresses that the hub
has for them (`DAEMON.md`, "Edges between daemons"). A link that breaks,
or over which nothing comes for `--silence` seconds, ends the graph with
`a direct edge: ...`, but a daemon says so only five or four seconds
later: when the other daemon is gone or stopped, the hub sees that itself
and names that daemon first. An edge of size `N` lets its writers be `N` values ahead of its
readers, also between hosts, and moves at most about `N` values per round
trip. Between two daemons on one Mac a round trip is 0.11 ms; across 240
ms of network, 100 values take 24 s with size 1 and a million take 10 s
with size 65536. So give edges to far hosts a large size, and send work in
pieces big enough to be worth a round trip (rows of a picture, not
pixels). Connections between daemons are encrypted; messages of 1 MiB go
at about 310 MB/s between two daemons of one M5 Max.

## Limits

- 32 hosts, 1024 nodes and edges, 4096 copies of a node, 256 MiB for a
  message. Files, sockets, processes and the store stay on the machine
  that starts the graph ([above](#the-store-stays-here)).
- A run that outlives its client (a graph with a standby waits `--wait`
  seconds for it), input while a program runs, and calls
  of `export fn`s on a daemon are not there yet.
- Nodes on a daemon cannot call functions of a page (`extern fn`): the
  part ends with status 126; those of `lib/web.al` say `needs(web)`, and
  the graph is refused at its start
  ([hosts that fit](#hosts-that-fit-mac-and-linux-mlx-fuse)).
- Programs run with all rights of the daemon's user: no sandbox
  ([install](install.md#dfvmd-who-may-use-it)).
