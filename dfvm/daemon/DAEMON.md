# Running DFVM programs: the daemon and the page

A program in DFVM assembly, the text that the alang compiler writes, can
be loaded and run while something else is running, in two places:

- **`dfvmd`**, a daemon for macOS, Linux and FreeBSD on aarch64 and
  x86-64, takes programs over HTTP, translates them to machine code and
  runs them as processes.
- **A web page** translates them to WebAssembly and runs them in web
  workers. Nothing is installed and no server is asked: the compiler and
  the assembler are WebAssembly modules themselves.

`web/dfvm.js` is one JavaScript library for both. The same text gives the
same output in both places.

A program with a graph of coroutines can also run in several of these
places at once: some nodes on one daemon, some on another and some in a
page (see "Graphs over several hosts").

## The daemon

```sh
bash dfvm/daemon/build.sh OUT                        # for this machine
bash dfvm/daemon/build.sh OUT --target=linux --x86-64   # for another one
OUT/dfvmd
```

`OUT` gets two programs, `dfvmd` and the assembler `dfvm-as`. They need
nothing else. The daemon writes to its standard error where it listens,
where its token is, and a line for every program and run.

```
dfvmd [--host ADDRESS]... [--port N] [--allow NETS] [--deny NETS]
      [--dir DIR] [--dfvm-as PATH] [--runs N] [--seconds N]
```

| Option | Default | |
|---|---|---|
| `--host` | `127.0.0.1` | an address to listen on, also `ADDRESS:PORT` and `[IPv6]:PORT`; several are possible |
| `--port` | 3386 | |
| `--allow`, `--deny` | everyone | networks of clients (`10.0.0.0/8`, `fd00::/8`, `all`); the first rule that holds an address decides, and an address that none holds may come in only when there is no `--allow` |
| `--dir` | `~/.dfvmd` | the folder of the daemon: `token`, the translated programs, and `files`, the folder that programs run in |
| `--dfvm-as` | `dfvm-as` next to `dfvmd` | the assembler |
| `--runs` | 8 | how many programs may run at once (up to 100) |
| `--seconds` | 600 | how long one may run; 0 is as long as it wants |

### Who may use it

**Whoever has the token can do on the machine what the user of the daemon
can do.** A program may open files, sockets and processes; there is no
sandbox around it. So:

- Every request needs the token (`Authorization: Bearer TOKEN`), also
  from the same machine: any page in a browser can send requests to
  `127.0.0.1`. The daemon makes it at its first start from 32 random bytes
  and keeps it in `DIR/token`, which only its user can read. To change
  it, delete or edit the file and start the daemon again.
- The daemon listens on this machine alone unless `--host` says
  otherwise. HTTP is not encrypted, the token included. To reach it from
  elsewhere, use a tunnel, `ssh -L 3386:127.0.0.1:3386 HOST`, or a proxy
  with TLS.
- For programs that you do not trust, run the daemon as a user that may do
  little, or in a container or a virtual machine.

### Requests

Answers are JSON. An error is `{"error": MESSAGE}` with a status from 400
on.

| Request | Answer |
|---|---|
| `GET /v1` | `{"name":"dfvmd","system":"linux","processor":"x86-64","cpus":2,"runs":0,"max_runs":8,"max_seconds":600,"max_bytes":16777216}` |
| `POST /v1/programs` with the DFVM assembly as the body | 201 `{"id":ID}`, or 200 when the daemon has the program; 400 `{"error":...,"messages":...}` with the messages of the assembler, which calls the text `program` |
| `GET /v1/programs/ID` | 200 when the daemon has the program, or 404 |
| `DELETE /v1/programs/ID` | forgets it |
| `POST /v1/programs/ID/run?arg=A&arg=B&seconds=N` with the standard input as the body | runs it, see below; 503 when `--runs` programs run |
| `POST /v1/programs/ID/graph` with `{"hosts":{...},"args":[...],"seconds":N}` | runs its graph on several hosts, see "Graphs over several hosts" |
| `GET /v1/runs` | `{"runs":[{"run":7,"program":ID,"ms":1200}]}` |
| `DELETE /v1/runs/N` | stops the run N |

The ID is the SHA-256 of the text. A program is translated once; the
daemon has it also after it was started again. Another version of the
assembler translates it again, so a client sends the text once more when
an ID gives 404.

The answer to a run comes while the program runs, a JSON object on each
line:

```
{"run":7}
{"out":"square 1, sum 1\n"}
{"err":"a warning\n"}
{"out64":"/w=="}
{"status":0,"ms":3}
```

`out` and `err` are the standard output and the standard error as text;
`out64` and `err64` are bytes in base64 that are no UTF-8. The last line is
the end: `status`, or `signal` (the number of the signal that ended the
program, 11 for a wrong address) with the `reason` `"time"` or `"stopped"`
when it was the daemon.

```sh
T="Authorization: Bearer $(cat ~/.dfvmd/token)"
parser hello.al hello.dfasm
curl -H "$T" --data-binary @hello.dfasm http://127.0.0.1:3386/v1/programs
curl -N -H "$T" -X POST "http://127.0.0.1:3386/v1/programs/ID/run?arg=5"
```

### Runs

Every run is a process of its own, so a crash ends that run and nothing
else. The program gets the name `program` and the arguments, its input, an
empty environment, no other open files, and the folder `DIR/files`.

- It is stopped by `SIGALRM` (signal 14) when its time is over, and by
  `SIGKILL` on `DELETE /v1/runs/N` and when the client closes the
  connection. The processes that it has started end with it. The time
  includes the start of the process: the first one of a new program takes
  macOS about 0.2 s, and more than a second when many new programs start.
- When the client reads slowly, the program waits; the daemon keeps no
  more than some KiB of its output.
- When the daemon itself is killed, its programs end at once on Linux, and
  at the end of their time on macOS and FreeBSD.

Not there yet: programs that go on without a client, input while a
program runs, and calls of the `export fn`s of a program.

### Graphs over several hosts

In a graph of coroutines (`SYNTAX.md`, "Graphs of coroutines") `@NAME`
says on which host a node runs:

```
graph main {
    jobs = chan<i64>(8)
    tiles = chan<msg>(8)
    rows(graph_num(0, 480)) |> jobs
    jobs |> @left/compute[0] |> tiles
    jobs |> @right/compute[0] |> tiles
    tiles |> @page/draw
}
```

The names mean nothing to the program. The request that starts the graph
says what they are:

```sh
curl -N -H "$T" http://127.0.0.1:3386/v1/programs/ID/graph -d '{
    "hosts": {
        "right": {"url": "http://192.0.2.7:3386", "token": "..."},
        "page": "join"
    },
    "args": ["480"], "seconds": 60 }'
```

| A host is | |
|---|---|
| `"here"` | a process of this daemon; so is every host that is left out, and the nodes without `@` |
| `{"url":URL,"token":TOKEN}` | another daemon, at an address with a port (`http://192.0.2.7:3386`, `http://[2001:db8::7]:3386`) |
| a name | a daemon in the file `DIR/hosts`, which has the lines `NAME URL TOKEN`; so the tokens stay on the machine |
| `"join"` | a page, which comes with a key |

There is one program for all hosts. Each host runs it as one **part**, a
process of its own (or a module in the page) with the nodes for this host;
hosts that are the same place are one part. The daemon that got the
request, the **hub**, starts the parts, sends the program to a daemon that
does not have it, and passes on what goes over the edges between them. So
only the hub must reach the other daemons, and the pages the hub; the
daemons and the pages need no way to each other.

The answer has a JSON object on each line, as for a run:

```
{"run":8,"join":{"page":KEY},"graph":{...}}
{"host":"here+left","ready":1}
{"started":true}
{"host":"right","out":"some output\n"}
{"host":"right","status":0}
{"status":0,"ms":131,"edges":[{"edge":0,"name":"jobs","values":480,"bytes":3840}]}
```

The first line has the number of the run, the keys of the pages, and the
nodes and edges of the graph. `edges` at the end has the edges that went
over the hub. When the graph fails, the last line says why and on which
host: `{"error":"ended by signal 11","host":"right","ms":40,"edges":[...]}`,
with the `reason` `"time"` or `"stopped"` as for a run.

**Edges.** The size of an edge, `chan<i64>(8)`, holds between hosts, too:
its writers on one host may be that many values ahead of what the readers
have got, and then they wait. So nothing is lost and no memory fills up
when a reader is slow. When several hosts read an edge, each gets new
values as it takes them, so a fast host does more of the work, and the size
is divided among them. The values that one node writes reach one reader in
their order.

The size is also what makes a far host fast or slow. Values travel
together, but a writer that is `size` values ahead waits for the answer of
the other side. An edge moves at most about `size` values in the time of a
round trip: with 240 ms between two machines, 100 values take 24 s with
size 1, and a million take 10 s with size 65536. Between two daemons on one
machine (M5 Max) a round trip takes 0.12 ms, a million numbers 0.4 s, and
messages of 1 MiB go at 530 MB/s.

**Failure.** A graph runs as a whole or not at all. When a part ends before
its nodes have finished (a crash, `graph_fail`, `__os_exit`), when a daemon
or a page goes away, when the time is over, on `DELETE /v1/runs/N` and when
the client leaves, the hub stops all parts. Nothing is started again by
itself.

**Who may do what.** The request needs the token of the hub, and the hub
the tokens of the other daemons. Whoever has the key of a page, 32 random
digits, may take part in this graph, once, in the place of that page, and
read the program and its arguments; nothing else. The connections are
not encrypted: take `ssh -L` to reach a daemon on another machine, and give
the hub the address of the tunnel.

| Request | |
|---|---|
| `GET /v1/graphs/KEY` | `{"host":"page","args":["480"],"program":ID}`, without a token |
| `GET /v1/graphs/KEY/program` | the program as DFVM assembly |
| `GET /v1/graphs/KEY` as a WebSocket | take part; the messages are the frames that `lib/graph.al` describes |
| `POST /v1/programs/ID/part` | used between daemons |

Functions of a page (`extern fn`) that a node on a daemon calls end its
part with status 126 and a message: they are there only in the page.

All parts must see the same graph, so the program may not decide by its
host which nodes and edges there are. The limits are 32 hosts, 1024 nodes
and edges, 4096 copies of a node, and 256 MiB for a message.

### How it works

`dfvmd.al` is an alang program on the libraries of `lib/`. One thread
serves all connections, each in a coroutine (`lib/http.al`, `lib/net.al`).
`lib/proc.al` starts the assembler and the programs, with a small second
process next to each that waits for its end and writes the status into a
socket, so that a coroutine can wait for it as for everything else.
`lib/spawn.al` gives the memory of finished coroutines back.
`graph.al` is the hub: it has a queue for every edge between hosts, and
counts how many values each writer may still send and each reader still
take. A part on the same machine is connected by a socket pair, another
daemon by an HTTP connection that both use as a plain one after its first
answer, a page by a WebSocket (`lib/ws.al`).

`bash dfvm/daemon/tests/run.sh` tests it. It has run on macOS (aarch64)
and Linux (x86-64); the numbers of the system calls for Linux on aarch64
and for FreeBSD are there, but nobody has tried them yet.

## The page

A folder for a page gets `dfvm.js`, `dfvm-worker.js` and `alang.js` from
`web/` (and `graph.js` for graphs), and the two tools as modules:

```sh
parser selfhost/parser.al parser.dfasm
parser selfhost/dfvm_as.al dfvm_as.dfasm
dfvm-as parser.dfasm parser.wasm --exec --target=web --strip
dfvm-as dfvm_as.dfasm dfvm-as.wasm --exec --target=web --strip
```

```js
import { Tools, local, connect } from "./dfvm.js";

const tools = new Tools();
const text = await tools.compile(`fn main() (r: i32) { println(6 * 7) mut r = 0 }`);

const here = local(tools);                                   // WebAssembly
const there = await connect("http://127.0.0.1:3386", token); // the daemon

for (const host of [here, there]) {
    const program = await host.load(text);
    const { status, out, ms } = await program.run(["an", "argument"]).result;
}
```

- `tools.compile(source, { files, imports })` gives the DFVM assembly of an
  alang program. `files` has the files that it imports, and `imports` is an
  async function that gets the others by name.
- `host.load(text)` translates a program. `compile` and `load` throw a
  `ProgramError` with `messages` when the compiler or the assembler
  refuses the program.
- `program.run(args, options)` starts it. `options` are `stdin`,
  `print(text, fd)` or `write(bytes, fd)` for the output as it comes,
  `seconds`, `maxOutput` and, in the page, `files`. `stop()` of what it
  gives stops the program, and `result` is a promise of
  `{ status, reason, detail, ms, out, err }`; `reason` is `"exit"`,
  `"crash"`, `"time"`, `"output"` or `"stopped"`.
- `host.info` has `name`, `system` and `processor`.
- In the page only, `program.app(options)` starts a program outside of a
  worker, for one with `extern fn` and `export fn`: it gives an `App` of
  `alang.js` (`dfvm/ASSEMBLY.md`, "The web").

A program in the page has what a module has there: one thread, files in
memory, no sockets, no vector kernels.

### A page in a graph

`web/graph.js` starts a graph on a daemon and takes part in it:

```js
import { runGraph, joinGraph } from "./graph.js";

const program = await there.load(text);
const run = runGraph(program, ["480"], {
    hosts: { right: { url, token } },
    join: { page: { tools }, helper: { tools, worker: true } },
    print: (text, fd, host) => console.log(host, text),
});
const { status, detail, host, edges } = await run.result;
```

- `hosts` is that of the request. `join` has the hosts that this page is
  itself: `tools` translates the program, `worker: true` runs the nodes in
  a web worker, so that the page goes on while they compute, and `host` has
  the functions of JavaScript that the nodes call. For `lib/web.al` they
  come from `pageOptions()` of `page.js`: `join: { page: { tools,
  ...pageOptions() } }`.
- Another page gets the key (`runGraph` gives it to the option `key(host,
  key)`) and calls `joinGraph(url, key, { tools })`. It needs no token.
- `stop()` stops the graph. A part ends the whole graph when its page is
  closed.
- In the page, not in a worker, a node runs until it waits, and the page
  stands still meanwhile. A handler of the page may send into a channel
  and then calls `graph_go()`, which lets the nodes go on. (A graph that a
  page runs alone, with no daemon, says with `graph_keep()` that it waits
  for such values; otherwise it ends with an error when every node waits.)

`bash examples/graph/build.sh OUT` builds an example, a picture of the
Mandelbrot set that two daemons and a web worker compute together and the
page draws; a click zooms in. The colors at the left show who has computed
which rows.

### The playground

`bash examples/playground/build.sh OUT` builds a page on this library: an
editor for alang programs that compiles them and runs them in the page or
on a daemon. `OUT/playground.html` is that page in one file.

The older interpreter for DFVM bytecode in a page (`dfvm/dfvm.js`,
`dfvm.wasm`, `dfvm_wasm.c`) knows only a part of the instructions.

## Which is faster

That depends on the program. WebAssembly goes through the optimizing
compiler of the browser; the machine code of the daemon comes straight
from the DFVM instructions, without an optimizer, but has threads and the
vector kernels. On an M5 Max, `fib(38)` by recursion takes 65 ms in V8 and
365 ms on the daemon. Loading a small program takes less than 10 ms in
both places.
