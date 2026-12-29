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
      [--silence N] [--wait N] [--record MIB] [--read N]
      [--connections N] [--per-address N] [--store DIR]
      [--has LABELS] [--mlx DIR] [--net | --relay] [--hidden]
dfvmd join CODE [--dir DIR]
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
| `--silence` | 20 | after how many seconds without a sign of life another host of a graph is lost (3 to 3600) |
| `--wait` | 60 | for how many seconds a graph waits for a host of a group when it has none left; with a standby also for a host outside a group and for the client |
| `--record` | 4096 | how many MiB a graph with a standby may keep of what its hosts outside groups got, in the store, see "A graph that outlives its daemon" |
| `--read` | 10 | in how many seconds a request must come (1 to 3600), see "Limits" |
| `--connections` | 128 | how many connections may be open at once (2 to 4096) |
| `--per-address` | 16 | how many of them one address may have that have not shown the token, once half of them are open (1 to 4096) |
| `--store` | `ALANG_STORE`, else `~/.alang/store` | the folder of the store of objects, which the programs of the daemon share with it (see "The store") |
| `--has` | | labels of this machine for the needs of nodes, words with commas: `ssd,a100` (see "Hosts that fit") |
| `--mlx` | `mlx` next to `dfvm-as`, when it is there | the folder that `tools/mlx/build.sh --daemon DIR` made: programs whose extern fns need MLX are linked with it, and the daemon has the word `mlx` (see "Hosts that fit") |
| `--net` | | be a node of the overlay network that `dfvmd join` has joined (see "The overlay network") |
| `--relay` | | `--net`, and a relay of the network too (its certificate needs the role `relay`) |
| `--hidden` | | give the map of the network no address: other nodes come through a relay |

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
  otherwise. The requests of `curl` and of pages are HTTP, which is not
  encrypted, the token included. To send them from elsewhere, use a
  tunnel, `ssh -L 3386:127.0.0.1:3386 HOST`, or a web server with TLS in
  front; `https://` addresses work in `web/dfvm.js` and `web/graph.js`.
  What one daemon sends to another is encrypted ("Between daemons").
- For programs that you do not trust, run the daemon as a user that may do
  little, or in a container or a virtual machine.

### Limits

What a client without the token can make the daemon do is little:

- The daemon reads the body of a request only when its head has the
  token (or comes over an encrypted connection). A request without it gets
  401 as soon as its head is in, also when it says
  `Expect: 100-continue`, and the connection closes; a client that sends
  the body anyway still gets the answer, since the daemon drops what comes
  for two more seconds before it closes. The head may have 64 KiB, the body
  16 MiB (413).
- A request must come in time: its head within `--read` seconds (10) from
  when the daemon waits for it, that is from when the connection opened or
  the answer before was sent, and its body without a pause of that length.
  Otherwise the daemon closes the connection without an answer. So a
  connection that a client keeps open without using it ends after
  `--read` seconds as well. While a program runs or a graph goes on, the
  daemon does not wait for a request, and this limit does not count.
- At most `--connections` (128) are open at once; the daemon closes
  others at once. When half of them are open, an address whose
  `--per-address` (16) connections have not shown the token yet gets no
  more: its new ones are closed at once, and the log says so, at most
  every 10 seconds. A connection shows the token with its first request
  that has it, or with the handshake of an encrypted one, and counts no
  more from then on. An IPv6 address counts as its network `/64`, since
  one machine may have many of them.

Behind a web server (see "The page" and the guide) every client has the
address of the web server: give it a large `--per-address`, and limit
clients in the web server.

### Requests

Answers are JSON. An error is `{"error": MESSAGE}` with a status from 400
on.

| Request | Answer |
|---|---|
| `GET /v1` | `{"name":"dfvmd","system":"linux","processor":"x86-64","cpus":2,"runs":0,"max_runs":8,"max_seconds":600,"max_bytes":16777216,"has":["linux","x86_64","fuse","ssd"]}`: `has` are the words of "Hosts that fit" |
| `POST /v1/programs` with the DFVM assembly as the body | 201 `{"id":ID}`, or 200 when the daemon has the program; 400 `{"error":...,"messages":...}` with the messages of the assembler, which calls the text `program` |
| `GET /v1/programs/ID` | 200 when the daemon has the program, or 404 |
| `DELETE /v1/programs/ID` | forgets it |
| `POST /v1/programs/ID/run?arg=A&arg=B&seconds=N` with the standard input as the body | runs it, see below; 503 when `--runs` programs run; 409 `{"error":...,"lacks":"ssd","has":...}` when the program needs what this machine lacks ("Hosts that fit") |
| `POST /v1/programs/ID/graph` with `{"hosts":{...},"args":[...],"seconds":N,"standby":[...],"direct":true,"replicas":N}` | runs its graph on several hosts, see "Graphs over several hosts" |
| `GET /v1/graphs/KEY/lines?from=N`, `DELETE /v1/graphs/KEY` | for a graph with a standby: goes on with its answer, and stops it; see "A graph that outlives its daemon" |
| `GET /v1/runs` | `{"runs":[{"run":7,"program":ID,"ms":1200}]}` |
| `DELETE /v1/runs/N` | stops the run N |
| `HEAD`, `GET`, `PUT /v1/objects/ID`; `GET`, `PUT /v1/names/NAME`; `GET`, `PUT /v1/memo/CALL` | the objects, the names and the records of the memo table of the store, see "The store" |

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
environment with the variables `ALANG_STORE`, the folder of the daemon's
store of objects (a part of a graph also has the address of the daemon
and a key, by which it asks for objects of other daemons: "The store"),
and `ALANG_HAS`, the words of the machine (with `ALANG_FUSE_RELAY` on
macOS, the relay of `lib/fuse.al`: "Hosts that fit"),
no other open files (not the connections of other
clients either, also when the daemon has more than 1024 descriptors), and
the folder `DIR/files`.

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

In a graph (`SYNTAX.md`, "Graphs") `@NAME`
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

`@NAME[]` is a group of hosts, any of which may be lost while the graph
runs; "Groups of hosts" is about them.

A node `spawn NAME`, which starts a new coroutine or graph for every
value (`SYNTAX.md`, "A graph for every value"), starts its copies on its
host: `@left/spawn render[8]` runs every copy of `render` in the part of
`left`, and what the copies send goes on from there like the values of
any node. On a group, `@workers[]/spawn render[8]` shares the values
among the hosts of the group, and each host starts the copies of its own
values ("Groups of hosts").

The parts of `lib/graph.al` and the routes of the program are nodes like
any other and run on the host that they name: `@left/map(square)`,
`@workers[]/filter(even)`, `@page/sink("stdout")`. What a part prints is
the output of its host. A source or a sink opens its file or its
connection on the host where it runs; `source("stdin")` is not there in
such a graph, since the standard input of a part is its link to the
daemon. A page has the files that it was given, and no sockets.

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
| a list of these | for a group: one host for each place |

There is one program for all hosts. Each host runs it as one **part**, a
process of its own (or a module in the page) with the nodes for this host;
hosts that are the same place are one part. The daemon that got the
request, the **hub**, starts the parts, sends the program to a daemon that
does not have it, and passes on what goes over the edges between them. So
only the hub must reach the other daemons, and the pages the hub; the
daemons and the pages need no way to each other. With `"direct": true` in
the request, an edge between two other daemons goes from the one to the
other instead ("Edges between daemons").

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
over the hub (not those that went directly between two daemons). When the graph fails, the last line says why and on which
host: `{"error":"ended by signal 11","host":"right","ms":40,"edges":[...]}`,
with the `reason` `"time"` or `"stopped"` as for a run.

**Values.** What goes from one host to another are numbers, `bool`,
messages (`msg`) and structs of those; the compiler refuses a graph in
which a string, a slice, an address or a struct that holds one would
(`SYNTAX.md`, "Types on the edges"). A struct travels as its bytes, 8 for
each number in it, and the first line shows its edge as
`{"type":"msg","of":"Point"}`: to the daemons it is a message of that
many bytes.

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
machine (M5 Max) a round trip takes 0.11 ms, a million numbers 0.4 s, and
messages of 1 MiB go at 310 MB/s; before the connections were encrypted it
was 530 MB/s.

A part does not take `graph_checkpoint` of its program; the request
says whether the graph has checkpoints ("Checkpoints").

**Failure.** When a part ends before its nodes have finished (a crash,
`graph_fail`, `__os_exit`), when the time is over, on `DELETE /v1/runs/N`
and when the client leaves, the hub stops all parts. So it does when a
daemon or a page is lost, unless it is a host of a group or the graph has a
standby. Lost is a host whose connection ends, or that gives no sign of life for 20 seconds
(`--silence`): daemons and pages say every few seconds that they are there,
also when the graph has nothing to send.

**Who may do what.** The request needs the token of the hub, and the hub
the tokens of the other daemons. Whoever has the key of a page, 32 random
digits, may take part in this graph in the place of that page, and read the
program and its arguments; nothing else. The key is good for one page at a
time, and, outside of a group, once.

| Request | |
|---|---|
| `GET /v1/graphs/KEY` | `{"host":"page","args":["480"],"program":ID}`, without a token; 409 while another page has this place, 404 when no graph waits for one |
| `GET /v1/graphs/KEY/program` | the program as DFVM assembly |
| `GET /v1/graphs/KEY` as a WebSocket | take part; the messages are the frames that `lib/graph.al` describes |
| `POST /v1/programs/ID/part`, `POST /v1/programs/ID/standby` | used between daemons, over an encrypted connection only |

When the graph is over, the daemon closes the WebSocket with the code 1000
when all went well, and with 4000 and the reason (`far: ended by signal
11`) when it failed. It then waits for the answer of the page, two seconds
at most, before it closes the connection, so that a page that is sending
at that moment still gets the reason.

Functions of a page (`extern fn`) that a node on a daemon calls end its
part with status 126 and a message: they are there only in the page.
Those of `lib/web.al` say `needs(web)`, so a node that calls one is
refused on a daemon at the start ("Hosts that fit"); so is a node that
calls MLX on a daemon without it.

All parts must see the same graph, so the program may not decide by its
host which nodes and edges there are. The limits are 32 hosts, 1024 nodes
and edges, 4096 copies of a node, and 256 MiB for a message. The nodes
and edges of a graph that stands in another one (`SYNTAX.md`, "Graphs in
graphs") are nodes and edges of the one graph that runs, with names like
`stage.square` and `stage#1.mid`, and count for these limits; `@HOST/` in
front of such a graph is the host of its nodes that name none.

### Hosts that fit

The same DFVM text runs on every daemon of a graph, and each translates
it with its own `dfvm-as`, which writes the system calls of its machine:
`write` is 4 with `svc #0x80` on macOS on aarch64, 1 with `syscall` on
Linux on x86-64 (`dfvm/ASSEMBLY.md`, "System calls by name"). So a node
runs on a Mac and on Linux alike, and values cross between them in one
form. What runs only where the host has something says so in the
program, `needs(...)` of a function or a node (`SYNTAX.md`, "The hosts
that a node needs"):

```
extern fn amx_matmul(a: i64, b: i64) (r: i64) needs(mlx)    // lib/mlx.al
fn save(t: Tile) (r: i64) needs(linux, "ssd") { ... }

graph main {
    frames() |> @gpu/infer |> @nas/save |> @workers[]/shade[needs(x86_64)] |> show
}
```

A daemon knows its machine by the words of `lib/host.al`, and `GET /v1`
shows them as `has`:

| Word | The daemon has it |
|---|---|
| `macos`, `linux`, `freebsd` | its system |
| `aarch64`, `x86_64` | its processor |
| `fuse` | `lib/fuse.al` can mount here: on Linux `/dev/fuse` that its user may open and `fusermount3`, on FreeBSD `/dev/fuse`, on macOS the relay of `tools/fuse` |
| `mlx` | `--mlx DIR`, or a folder `mlx` next to its `dfvm-as`, that `bash tools/mlx/build.sh --daemon DIR` made on a Mac with Apple silicon: a program whose extern fns need `mlx` is assembled for the C library and linked with MLX (`DIR/link`), and its nodes run on the GPU |
| labels | `--has ssd,a100`: what the compiler cannot see, a disk, a card, a room |

A page has `web` and `wasm`.

The description of the graph has what each node needs (`"needs"`), and
the hub sends the needs of the nodes of a part with its request. A daemon
that lacks one refuses the part before anything of it runs (409, with
`lacks` and `has`), and so does the hub for its own parts and for pages:

- A host outside groups that does not fit ends the graph at its start;
  the last line names the nodes and what they need:
  `{"error":"infer needs mlx, which http://192.0.2.7:3386 lacks (it has linux,x86_64,fuse)","host":"gpu",...}`.
- A host of a group that does not fit is lost for good, and the others
  do the work: `{"host":"workers[0]","lost":"shade needs x86_64, which this daemon lacks (it has macos,aarch64,mlx)","moved":0}`.
  When no host of the group fits, the graph ends: `no host of this group
  is left: ...`. In the overlay network, `net:group:gpu` is every node of
  the group, and those that do not fit are left out the same way.
- A run (`/v1/programs/ID/run`) of a program without a graph whose `main`
  needs what the machine lacks gets 409; `dfvm-as` itself refuses one
  whose needs name another system or processor.

The programs that a daemon runs get its words in `ALANG_HAS`, so
`host_has("ssd")` of `lib/host.al` holds in them, and on macOS
`ALANG_FUSE_RELAY`, since their environment has no `HOME`. A graph that
runs as one program checks its nodes against what its machine has at the
start.

`dfvm/daemon/tests/mixed.sh SSH_HOST` runs one graph over this machine and
another one reached through ssh, of another system: with a Mac hub and a
Linux x86-64 daemon, the node that needs Linux ran there, the one that
needs macOS on the Mac, the Mac was left out of a group whose node needs
x86-64, and a graph with each node on the other machine was refused at
its start.

### Groups of hosts

```
graph main {
    jobs = chan<i64>(8)
    tiles = chan<msg>(8)
    rows(graph_num(0, 480)) |> jobs |> @workers[]/compute[0] |> tiles |> draw
}
```

`@workers[]/compute` runs on every host of the group `workers`, and the
request has a list of places for it:

```json
{"hosts": {"workers": ["here", "gpu1", {"url": "http://192.0.2.7:3386", "token": "..."}, "join"]}}
```

Without a list there is one host, `here`. Each place is a part of its own,
also when the same place is there twice, and the answer calls them
`workers[0]`, `workers[1]` and so on. The graph starts when all other hosts
and one of each group are ready; the rest joins when it can. A node that
stops reading its edge before the end (a copy that takes ten values and
ends) has finished early, and then a host of its group that is not ready
yet no longer keeps the edge open: when no host of the group reads it any
more, the edge ends, and a host that comes later gets no work.

Every value of the edge that such a node reads is a piece of work. What the
node sends before it asks for the next value is the result, and it goes to
the hub together with the word that the work is done, in one step. Until
then the hub keeps the value. When the host is lost, the hub gives the
values that were not done to the other hosts, before all that wait. So each
value has its results **once** on the edges, no matter how often hosts are
lost. What a node does besides (a line that it prints, a file, a request to
another server) may happen twice.

The answer says what happens:

```
{"host":"workers[2]","lost":"no sign of life from http://192.0.2.7:3386","moved":6}
{"host":"workers[2]","ready":1}
```

`moved` is the number of values that go to other hosts. The hub tries a
lost host again after 1, 2, 4 and up to 30 seconds (a try that fails is
another line `lost`), and a page may come back with its key. A host that is
back gets work like any other.

| | |
|---|---|
| Lost, and the graph goes on | the connection of a daemon or a page ends; 20 seconds without a sign of life (`--silence`); a daemon that cannot be reached; a process that is ended from outside, by `SIGKILL` (also when the system has no memory left), `SIGTERM`, `SIGINT` or `SIGHUP` |
| The graph stops | the program itself fails (another signal, a status, `graph_fail`); one value was on 5 hosts that were lost, so that it may be the reason; a group has had no host for a minute (`--wait`), or none of its hosts can be reached at the start; the time is over |

Not protected by this are the hub, with which the graph ends, and the hosts
outside of groups: nobody else has what their nodes know. For them there is
the standby, the next section. A node that hangs on a host that is fine is
not noticed before the time is over.

What a node on a group must keep to:

- It reads one edge. It may write any number of edges, and send any number
  of values for each one that it reads.
- It keeps nothing from one value for the next: the next may go to another
  host, and the last may come again.
- It sends only while it works on a value. When it sends before it has got
  the first value, or after the end of the edge, the graph fails.

`graph_copy()` in its arguments is the number of the copy on its host, and
`graph_place()` the number of the host in the list. A host has at most the
size of the edge and one value for each copy at a time; for hosts far away
a larger size keeps them busy, but more has to be done again when they are
lost.

**spawn on a group.** `spawn NAME` on a group fans a graph out over
machines, a copy for every value:

```
graph render(tiles: chan<msg>, y: i64) {
    columns(y) |> shade |> pack(y) |> tiles
}

graph main {
    rows(graph_num(0, 480)) |> @workers[]/spawn render[4] |> @page/draw
}
```

Every value of the edge that the node reads goes to one host of the group,
which starts a new `render` for it, a coroutine or a copy of a graph with
nodes and edges of its own (`SYNTAX.md`, "A graph for every value"). All
that the copy sends to the edges of the node, from any of its nodes, is the
result of the value: the host keeps it until the last coroutine of the copy
has ended, and then sends it to the hub with the word that the value is
done, in one step. So a value whose host is lost starts again in a new copy
on another host, and its results come once, as for any node on a group;
the copy keeps to the rules above by itself. A host runs at most `N` copies
at once (`render[4]`), and without `[N]` as many as the size of the edge;
it has up to the size of the edge more values that wait. The results of one
copy may take 256 MiB at most, as those of any value: a copy that sends
without end belongs on one host, `@left/spawn`. `graph_copy()` in the
graph of a copy is its number on its host.

### A graph that outlives its daemon

With `"standby"` in the request, the graph goes on when the daemon that
started it is lost, and when a host outside of the groups is:

```json
{"hosts": {"left": "gpu1", "workers": ["here", "gpu1", "gpu2"]},
 "standby": ["gpu1", "gpu2", {"url": "http://192.0.2.5:3386", "token": "..."}]}
```

The list has up to 8 daemons, each a name of the file `hosts` or an address
and its token. One of them, the **standby**, follows the graph: the hub
sends it the state once and then everything that happens, and it does the
same steps. The others are asked when this one is lost. The client, and not
the standby, decides when the hub is lost, since only one daemon may run the
graph. So the client has to do something for it; `web/graph.js` does all of
this by itself.

1. The first line of the answer has the key of the graph, and a line says
   where the standby is, as soon as it has the state:

   ```
   {"run":8,"key":"5c0e...","graph":{...}}
   {"standby":"http://192.0.2.7:3386"}
   ```

   `{"standby":null,"lost":WHY}` says that there is none just now. An
   empty line comes at least every 5 seconds.
2. When the connection ends before the last line, or is silent for longer
   than the client likes to wait, it asks the hub again and then the
   standby, with the number of lines that it has (empty ones do not count):

   ```sh
   curl -N "http://192.0.2.7:3386/v1/graphs/KEY/lines?from=12"
   ```

   The hub goes on with line 12. **The standby takes the graph over with
   this request**, and then goes on with line 12. 404 says that this daemon
   does not know the graph, 409 that it does not have line 12 (it is not the
   standby of the last moment; ask the other one again).
3. The new hub says so, and looks for a standby of its own in the same
   list:

   ```
   {"takeover":true,"run":3}
   {"host":"here","lost":"the daemon that ran the graph is gone"}
   {"host":"here","ready":1}
   {"standby":"http://192.0.2.5:3386"}
   ```

`DELETE /v1/graphs/KEY` stops the graph. Neither request needs a token:
whoever has the key of a graph may read its output and stop it, and nothing
else. A client that is away for longer than `--wait` ends the graph.

Put the daemon that starts the graph in the list too. It is no standby for
itself, but when it is back, it can be the standby of the daemon that took
over, and so on for as long as there are two. When none of the list
answers, the hub asks again after 2 seconds, then less often, and at least
every 30 seconds; until one follows, the loss of the hub ends the graph.

**What is the same, and what is not.** Every value is counted once on the
edges, and every line of the output comes once, however many daemons are
lost one after the other. `"here"` is then the new hub; a daemon that is to
take part in a group again when it is back needs its name or address there,
also when it starts the graph. Hosts of groups do the work again that was
not done. A host outside of a group starts again
from its beginning, with all the values that it got before, which the hub
has kept; what it sends and prints is compared with what is known and left
out until it has caught up. So:

- A node outside of a group must **do the same again when it gets the same
  values**. It may not depend on the time, on chance or on a file that
  changes. When it sends or prints something else, the graph ends with the
  error `this host started again and did not do the same as before`, and
  never with a wrong result. Several copies of a node may take their values
  in another order, and the copies that a node `spawn` starts may send
  theirs in another order.
- What a node does besides, such as writing a file or asking another
  server, it does again.
- The values that it got are kept for as long as the graph runs, on the
  hub and on the standby: the **record** of the host. It is in the store
  of each of the two daemons, not in their memory: whenever the values
  that a host got over an edge take 4 MiB, they become a blob of the
  store, a part of the record, and only the last values are in memory. A
  record of 284 MiB took 14 MB of the memory of the hub (M5 Max). With
  more than `--record` MiB (4096) for the hosts of one graph,
  `{"host":"left","unprotected":WHY}` says that the graph ends when the
  host with the longest record is lost. Nodes with much data still
  belong on a group, which needs nothing of this: the values go to the
  disk twice, and a host that starts again reads them all again.
- The parts of a record are the daemon's own: each has the mark of the
  graph on that daemon in front, so no other object has their bytes. The
  daemon pins them, notes them in `DIR/records`, and takes them out of
  the store when the graph is over; a daemon that starts takes away what
  an earlier one left. A standby that begins to follow a graph that has
  such parts gets their ids with the state, fetches them from the store
  of the hub over the link of the run for objects ("The store"), and
  writes them under its own mark. Only then does it follow: the hub says
  `{"standby":URL}` when the standby has the record.
- The output of hosts outside of groups comes in whole lines.

The same holds when such a host is lost and the hub is not: its process is
killed, or its daemon is gone and comes back. The hub tries again after 1,
2, 4 seconds and so on, at most a quarter of `--wait`.

A page outside of a group does not start again, since what it shows is
there. It comes back to the hub or to the standby and goes on where it was:
both sides count the bytes and send again what the other one does not have.
`{"host":"page","away":1}` says that it is away, and `"away":0` that it is
back.

| | |
|---|---|
| The graph goes on | the hub or the standby is killed, its machine is gone, or it is silent; a daemon or a process of any host is; the connection of the client or of a page is; also one after the other, and several at once as long as the hub or the standby is left |
| The graph stops | the hub and the standby are lost before another one follows (some milliseconds, or longer when there is much to send); a page outside of a group is closed or loaded again; a host outside of a group is away for longer than `--wait`, or was lost 5 times without getting any further; the program itself fails; the time of the graph is over, which the standby counts on |

**What it needs.** The standby has to reach the daemons of the graph, as it
may be the hub one day, and the client and the pages have to reach the
standby at the address of the list: `127.0.0.1` there is right for daemons
on one machine only. The hub sends it the tokens of the other daemons, over
the encrypted connection. It has to have the program, which the hub sends,
and all daemons need this version. A graph that a daemon follows counts for
its `--runs`.

**What it costs.** The client and pages outside of groups see a line or a
value only after the standby has it, one round trip later, and everything
that goes over the hub goes to the standby as well. On an M5 Max, with
three daemons on this machine, 2000 round trips between two hosts take 0.31
instead of 0.26 s, a million numbers 0.54 instead of 0.43 s, and 1000
messages of 1 MiB 7.0 instead of 3.4 s. Without a standby nothing is
slower than before.

Two daemons never run the same graph for a client: a hub that has lost its
standby shows nothing more to the client and to pages before it knows
whether the standby has taken over, and stops when it has. A hub that was
silent for a while may come back after its standby took over, without
knowing it, and the new hub may call it as its own standby: of two daemons
that have the graph, the one that has taken it over more often goes on
with it, as the client came to that one later, and the other one stops.

### Checkpoints

With `"checkpoint"` in the request, the hub keeps the state of the graph
in a file of its own machine every so many seconds, and a graph that a
crash stopped goes on from there when the client asks for it again:

```json
{"hosts": {"left": "gpu1", "right": "gpu2"}, "args": ["480"],
 "checkpoint": "nightly", "every": 60}
```

- The file is `DIR/checkpoints/NAME` of the hub (`NAME` of letters,
  digits, `.`, `_` and `-`), and `every` the seconds between two
  checkpoints (60 without it). Each checkpoint replaces the one before in
  one step.
- A checkpoint is taken at a quiet moment, as in a program that runs
  alone (`SYNTAX.md`, "Checkpoints"): the hub tells every part to hold its
  sources, and each part says when nothing runs there and each of its
  nodes is between two values. When all have said so, and nothing has
  come to them since, the hub takes what its queues hold and asks each
  part for what it keeps; then it writes the file and lets the sources go
  on. A value on its way between two hosts, in the queue of the hub or in
  a part that has not taken or not sent it, is in the file once. With
  much in flight this takes a few round trips.
- A request for the same graph (its description; the program may be
  another build of it) with the same arguments and the same name goes on
  from the file. Its answer says so: `{"checkpoint":12,"from":true}`. A
  file of another graph or of other arguments is refused with 409, and the
  file stays. When the graph has ended well the file goes; when it stops,
  for a crash of the hub or of another daemon, the time or `DELETE`, the
  file stays for the next request.
- The file is on the machine of the hub: after a crash of that daemon the
  client asks it again when it is back. A client that copies the file to
  `DIR/checkpoints/NAME` of another daemon may ask that one instead.
- Files and connections stay on one machine: in such a graph only the
  part of the hub itself (`"here"`, and hosts that are left out) may have
  a source or a sink of a file or a socket; a part on another daemon that
  has one stops the graph at its start with a message. A page, a standby
  and edges directly between daemons do not go with checkpoints (400).
  Hosts of groups keep nothing: at a quiet moment none of them has a value
  in work.
- What the parts printed after the last checkpoint comes again; values
  that a sink of a file writes come once.
- When no quiet moment comes while the sources hold (10 seconds, or
  `every` when that is longer), they go on, and the answer says once
  `{"checkpoint":null,"why":"..."}`.

### Between daemons

The connection of the hub to another daemon is encrypted, and both sides
show that they have the token of that daemon without sending it. Who
listens sees how much is sent and when, but neither the program nor the
values, and who changes, repeats or leaves out a byte ends the connection.
There is nothing to set up, and no certificate: the token that the hub has
for a daemon anyway is the secret.

It is a Noise handshake, `NNpsk0` with X25519, ChaCha20-Poly1305 and
SHA-256, and with ML-KEM-768 (FIPS 203) for quantum computers: the keys
depend on both exchanges and on the token, so that who records the traffic
must break X25519 and ML-KEM, and know the token as well. New keys are made
for every connection, so a token that is stolen later does not open what
was recorded. The order of the two exchanges is that of the draft of Noise
for hybrid handshakes; it is no standard yet. `lib/secure.al` and
`lib/mlkem.al` are in alang, and nobody outside of this project has
reviewed them. For a network where that matters, put a tunnel (`ssh`,
WireGuard) around the connection as well.

The hub speaks this way to every daemon, and a daemon takes parts of graphs
in no other one, so all daemons of a graph need a version that has it. A
daemon with an older one is "no daemon of this version". A wrong token
gives `has another token`.

Pages are not encrypted by themselves: a browser gives a page `wss://` when
a web server with TLS stands in front of the daemon. Any one that passes on
WebSockets will do.

### Edges between daemons

With `"direct": true` in the request, an edge between two daemons that are
not the hub goes from the one straight to the other:

```sh
curl -N -H "$T" http://127.0.0.1:3386/v1/programs/ID/graph -d '{
    "hosts": {"src": "left", "dst": "right"},
    "args": ["480"], "seconds": 60, "direct": true }'
```

An edge goes directly when one part writes it and one part reads it, both
on daemons other than the hub, neither of them a page or a host of a
group, in a graph without a standby; the other edges go through the hub
as before. The hub still starts the parts, ends the graph and hears when
each part ends, but the values of such an edge, and what its reader says
about how many it has taken, go between the two daemons only. The last
line of the answer has no entry in `edges` for it.

That saves a hop and a copy. On one Mac (M5 Max) with three daemons, 2000
messages of 1 MiB from one daemon to another took 3.2 s directly and
5.5 s through the hub, which receives, decrypts, encrypts and sends every
byte once more; a value that goes there and back (two edges, one each way)
took 0.12 ms instead of 0.17 ms. Many small values are about as fast
either way: then the parts take the time, and the size of the edge sets
how many values travel at once ("Edges" above).

How a link comes about: the hub makes, for each pair of such daemons, a
link with an id and a secret of 32 random bytes, and gives both to the
two parts in their requests, over its encrypted connections. When every
part is ready, the daemon of the part with the lower number dials the
other daemon at the address that the hub has for it, sends `dfvm-l1`, a
line end and the id, makes the encrypted connection of "Between daemons"
with the secret of the link in the place of the token, and asks `POST
/v1/links/ID` with `Upgrade: dfvm-edge`. After the answer 101 the frames
of `lib/graph.al` for these edges go both ways. The reader's daemon drops
one: how many more values the reader may have (C) after the reader said
that it reads the edge no more (K). A part may send them in that order;
the hub ignores such a C, and the writer would stop at it. A connection
that came with the id of a link may make this one request only, and only
while that graph waits for it; the secret opens nothing else, and only
for this graph.

So the daemon that dials must reach the other one at the address in the
request (with the hosts of `DIR/hosts`, at that address on the hub). When
it cannot, the graph ends with `a direct edge: cannot reach the other
daemon`; a link that breaks ends it with `a direct edge: the link to the
other daemon broke`. A daemon that sees its link break does not know why,
so it waits five seconds before it says so: when the other daemon is gone,
the hub sees that itself and names that daemon (`the connection to URL is
gone`), and when the other daemon ended the link, it has said why. Both
sides of a link give signs of life
as on the connections to the hub, so a link over which nothing comes for
`--silence` seconds ends the graph too (`a direct edge: no sign of life
from the other daemon`), also when both daemons still answer the hub. The
daemon waits four seconds before it says that: when the other daemon has
stopped, the hub hears the same silence, up to three seconds later, and
names that daemon (`no sign of life from URL`). When
the graph is over, each side sends what is left and ends its half; a
daemon that does not answer then is given up after `--silence` seconds.

### The store

The daemon has the store of objects of its user (`lib/store.al`;
`docs/guide/libraries.md`, "The store: objects and names"): the folder
`~/.alang/store`, the one that `ALANG_STORE` names, or `--store DIR`.
A program that the daemon runs gets that folder in its environment, so
the daemon and its programs put and map the same objects.

| Request | |
|---|---|
| `HEAD /v1/objects/ID` | 200 with `X-Object-Kind` (`blob`, `tree`) and `X-Object-Length` when the object is whole in the store of this daemon, else 404 |
| `GET /v1/objects/ID?from=A&to=B` | a **piece**: the groups of 64 KiB that hold the bytes `A` to `B - 1` of the object (at most 64 of them, 4 MiB, from the first; without `from` and `to`, from the start), with the nodes of its hash tree that prove them against `ID`; 404 when the object is not here, 416 for a range outside it |
| `PUT /v1/objects/ID` with a piece as the body | the piece is checked against `ID`, and its groups are in the store: 201 `{"whole":true}` when the object is whole here now, 202 `{"whole":false}` when groups are still missing, 400 when the bytes do not have that id |
| `GET /v1/names/NAME` | `{"name":"runs/one","version":2,"kind":"blob","id":ID,"len":300000,"time":...}`, with `"type"` when the name has a type id; 404 when the store has no such name |
| `PUT /v1/names/NAME?old=ID&id=ID&kind=K&len=N` | the name holds the object `id` (`kind` `blob` or `tree`, `len` its bytes or entries, `type=HEX` its type id) when it still held `old`: 200 `{"version":N}`; 412 when it held another object. `old=none` is "the name is not there", `id=none` takes it away |
| `GET /v1/names/net:NAME`, `PUT /v1/names/net:NAME?version=N&id=ID&kind=K&len=N` | a name of the overlay network, which its control plane keeps ("The store in the network" below) |
| `GET /v1/memo/CALL` | the record of the call `CALL` (64 hex digits, `memo_key` of `lib/store.al`) in the memo table of this daemon, as the text of its file; on a node of an overlay network with the signed head of that node in front. 404 when there is none |
| `PUT /v1/memo/CALL` with a record as the body | the record is in the memo table of this daemon: 201 `{"taken":true}`; 400 for what is no record or has a signature that does not hold, 403 when the policy of the network does not name the node that signed it |

`kind=tree` in the query says that `ID` is the id of a tree; a tree
comes and goes whole. They need the token, like the other requests. A
piece is 8 bytes `alpiece1`, then four numbers of 8 bytes (the bytes of
the whole object, the first group of the piece, one more than its last,
the bytes of its nodes), the nodes, and the bytes of the groups; a piece
that is the whole object has no nodes, its bytes are hashed
(`lib/store.al`, "Objects between machines"; `lib/blake3.al` has the
tree). Whoever gets a piece trusts nothing but the id.

```sh
curl -H "$T" -I http://127.0.0.1:3386/v1/objects/5fea5d14...3513
curl -H "$T" "http://127.0.0.1:3386/v1/objects/5fea5d14...3513?from=0&to=65536" -o piece
curl -H "$T" http://127.0.0.1:3386/v1/names/runs/today
```

**References between daemons.** A `Ref<T>` on an edge is five numbers,
40 bytes, and crosses hosts like any struct of numbers; nothing else
moves when it arrives. The object may be larger than a message may be
(256 MiB). When a node calls `view()`, `range(a, b)` or `tree_read` and
the object is not in the store of its machine, the library asks the
daemon that runs the part, and the daemon fetches the groups that hold
the bytes that are asked for:

1. The part asks its daemon (`POST /v1/store/fetch` with the key of its
   graph, which only the parts of that graph on this daemon have, in
   their environment).
2. The daemon asks for the object over a connection of its own
   (below): first the daemon that the hub named for it ("Who has an
   object"), else the one that had the last object, then the other
   daemons of the graph one after the other. The one that has it sends
   pieces.
3. Each piece is checked against the id and written into the store of
   the reading daemon: into a file of the whole length of which only
   those groups are there (`objects/ab/cd....part`, with `.have`, a byte
   for each group). The node then maps that file. When every group has
   come, the file is hashed once more and is an object like any other.

So a node that reads a hundredth of a blob moves a hundredth of its
bytes, and a second read of the same part moves nothing. On one Mac (M5
Max, two daemons): a blob of 272 MiB made, passed as a reference and a
hundredth of it read in 0.3 s; 44 of its 4352 groups came (2.9 MB, 1.01%
of its bytes, with 3 KB of nodes), and the whole blob as a view took 1.2
s. The last line of the answer of the hub says what the hub fetched for
its own parts: `"objects":{"asked":1,"bytes":2886952}`.

**Who has an object.** The description of a graph says for each edge
where a value names objects (`"refs":"8b,"` of the edge: the byte of
every `Ref<T>`, `Ref<Tree>` and `StoreObj` in the value; the compiler
writes it). So the hub sees every reference that passes it, and keeps a
table for the run: which daemon has which object.

- A part that sends a reference is said to have the object. A daemon
  that has fetched a blob whole, or taken a copy (below), has it for
  sure, and tells the hub.
- When a value goes to a part on another daemon, the hub first tells
  that daemon who has the objects that the value names, once for each
  object, and that daemon asks there first. The hub's own fetches go by
  the table.
- Asking the other daemons in turn stays the way when the table does not
  know an object or is wrong. The table knows about a million objects;
  past that it begins anew. An edge that goes directly between two
  daemons (`"direct": true`) does not pass the hub: its references are
  found by asking in turn.

**Copies of what a group makes.** The objects that a node on a group
makes are in the store of the host that ran it, and a host of a group
may be lost. So the result of such a node counts only when the objects
that it names are in the stores of two daemons:

```sh
curl -N -H "$T" http://127.0.0.1:3386/v1/programs/ID/graph -d '{
    "hosts": {"workers": ["gpu1", "gpu2"]}, "replicas": 2 }'
```

- The hub takes the copy itself, from the daemon that has the object,
  with a tree all that the tree reaches. When the hub has the object
  (a part of its own made it), it asks another daemon of the graph to
  take one.
- Until the copies are there the hub keeps the result back, and the
  value with it. When the host is lost before, the value goes to another
  host like all work that was not done ("Groups of hosts"), and its
  results come once. After that the loss of one daemon loses no object:
  whoever reads it is sent to a daemon that has it.
- `"replicas"` in the request says on how many daemons (1 to 8; 2
  without it). With 1 a result counts at once, as it did before there
  were copies, and a reader gets an `Err` for an object whose host is
  gone.
- A host has as many values at a time as before, and one whose result
  waits for its copies counts among them: where objects are large, the
  copies set the pace of the group.
- The results of nodes outside groups count at once. Their hosts are not
  to be lost: the graph ends with them, or, with a standby, they start
  again and make their objects again.

| | |
|---|---|
| No other daemon can take a copy now: the graph has no other daemon, or none of them has a part that runs | the result counts with the copies that it has, and `{"host":"workers[0]","unprotected":"..."}` says so, once for the host |
| No daemon of the graph has the object (a host passed a reference on that came from elsewhere) | the result counts; whoever reads the object gets the `Err` |
| The daemon that is said to have the object cannot be reached | that host is gone with its objects: the value goes back to the others, and counts as lost with one host more ("one value was on 5 hosts that were lost") |

The copies stay in the stores when the graph has ended, like every
object, until the collector takes them (`dfvm-store gc`).

**Work near the data.** A node on a group takes values as its hosts
become free. When several hosts can take the next value of an edge and
the value names objects, the hub gives it to a host whose daemon has
them, the one that has the most of them; when none has any, the hosts
get values by turns as before. So a second step on the group that made
the objects reads most of them without a fetch.

**Who may read.** An id alone opens nothing. The daemons of a graph
reach each other's objects by a link that the hub makes for the run: an
id and a secret of 32 random bytes, which every daemon gets with the
request of its part, over the hub's encrypted connection, together with
the addresses of the other daemons. A daemon that fetches dials the
other one, sends `dfvm-o1`, a line end and the id, makes the encrypted
connection of "Between daemons" with the secret of the link in the place
of the token, and asks `GET /v1/objects/ID`. A connection that came so
may read objects and nothing else, also no names. A node may read an
object long after the part that made it has ended, so on a daemon that
ran a part the link lives on: it ends when the hub tells that daemon
that the graph is over (at its end), or, when the hub cannot, after the
time that the graph may take (`seconds`; 7 days for a graph without a
limit). In an overlay network the daemons also show their certificates
on that connection, and the policy is asked ("The store in the network"
below).

**Through the hub.** For values, only the hub must reach every daemon.
A daemon that cannot reach the one that has an object asks through the
hub, on the connection that it has: the hub takes the pieces from its
own store, or fetches them from the other daemons, and passes them on.
It keeps nothing of them, and the daemon that asked checks them as it
checks every piece. A daemon that cannot be reached is tried for
`--read` seconds (10) first.

**What is refused.** A piece whose bytes do not have the id is not
written, whoever sent it: `the bytes do not have the id ...: a piece of
it is refused` is the `Err` that the node gets. So a daemon or a relay
on the way can hold bytes back and cannot change them. The connections
are encrypted as all between daemons; a byte changed on the line ends
the connection, and the fetch with it.

**The store in a graph.** A graph reads and writes the store by itself
(`SYNTAX.md`, "The store in a graph"): `source("store:NAME")`,
`sink("store:NAME")`, and nodes that say `memo`. Each of them uses the
store of the daemon that runs its node:

- **`memo`.** The memo table is in the store of the daemon of the node's
  host: a call that was done there before is not done again, also in
  another run and for another client. A second run of the same graph on
  the same hosts runs none of its nodes that say `memo`. The records are
  those that `dfvm-store --store DIR memo` lists.
- **`memo` on a group.** A node on a group, `@workers[]/render[2,
  memo]`, runs on whichever host is free, so the hub keeps its calls, in
  its own store, and the hosts keep none. Before the hub gives a value
  to a host it looks the call up: when it was done before, what the node
  sent for the value then goes on to its edges, and no host gets the
  value. When a host has done a value, the hub keeps the record with
  the result (with references, once their copies are there: the hub has
  the objects then, and a record stands while it has them). A second run
  of the same graph runs such a node on no host, whichever hosts the
  group has then; the last line of the answer says how many values were
  done before and how many hosts did:
  `"memo":[{"node":"render","hits":480,"misses":0}]`. The key of a call
  whose code computes with floats has the processor in it: the hub looks
  a value up with the processor of every host of the group, since each of
  them may do it, and keeps a record with that of the host that did it.
  With `"replicas": 1` the hub takes no copy, so a record that names
  objects stands only when the hub has them otherwise. `spawn` on a group
  does not take `memo` yet.
- **`source`.** The name is read in the store of the daemon where the
  source runs.
- **`sink`.** The sink makes its object, a blob or a tree, in the store of
  the daemon where it runs, and the name moves there, once, when the whole
  graph has ended well. For that the part does not end with its nodes: it
  says that it waits with names (the frame `N` of `lib/graph.al`). When
  every other part has ended with status 0, the hub tells the parts that
  wait (the frame `W`); each swaps its names and ends, and then the graph
  is over, with status 0. Until the hub's word no name has changed: a
  graph that fails, is stopped (`DELETE /v1/runs/N`, the client that goes
  away, the time) or loses its hub stops these parts as it stops every
  part. A swap that fails ends the part with status 1, and the graph with
  it. With sinks on several daemons each name moves by itself: the names
  of one daemon may have moved when another daemon is lost in that last
  moment.
- A graph with a standby cannot have such a sink yet: the standby would
  not know of the names, so the hub stops the graph with a message when a
  part says `N`.

**With a standby** ("A graph that outlives its daemon") the copies and
the lookups of `memo` go on: that a result counts now, and that a value
was done before or not, are events that the standby follows, so both
daemons give out the same values. Work near the data is off in such a
graph: the hub gives values by turns, as the standby must. After a
takeover the new hub makes a new link for objects, and its table of who
has what begins anew; the copies that were in the store of the old hub
are gone with it, and the hosts that made the objects still have them.
A daemon has the new link when it has taken its part again. A host that
starts again on the new hub may read an object of before at once, so
the hub waits for a daemon whose part is on its way (`--read` seconds at
most) before it asks that daemon for an object.

**Versions.** The daemons of a graph are of one version. The hub of
this version sends the daemons of its parts three frames that older
daemons do not know (who has objects, take a copy, and the answer to
that; `replicas.al` has their form), the answer to the request of a part
has the header `X-Processor`, and the state that a standby gets has the
version 2, with the results that wait for their copies, the link of the
run for objects and the parts of the records in the store: a standby of
another version refuses it and does not follow. In an overlay network
the connection for objects begins with `dfvm-o2` in the place of
`dfvm-o1`; a daemon of an older version does not take it, and a node
does not take `dfvm-o1` for the graph of a hub of the network.

Not there yet: objects for pages, a limit for the disk, the collector
inside the daemon (`dfvm-store gc` is run by hand), `memo` for `spawn`
on a group, a new copy when a daemon with one of two copies is lost
later, and objects of a node that is reached through a relay.

### The overlay network

Daemons can also be nodes of an overlay network of their own, in which
each shows who it is with a certificate instead of the token. A **control
plane**, `dfvm-control`, keeps the list of nodes, signs their
certificates for a day at a time, and tells every node the policy of the
network, a map of the nodes it may deal with, and a deny list. A node
that is removed is not renewed and drops out when its certificate ends; a
node on the deny list is shut out within seconds. No daemon keeps a list
of keys or tokens of others.

```sh
# once, on a machine that then goes offline: the root of the network
dfvm-control root init --dir ROOT --network lab        # prints its fingerprint
# the control plane: its key, signed by the root for a year
dfvm-control init --dir CTL --network lab
dfvm-control root sign --dir ROOT --to CTL
dfvm-control serve --dir CTL --host 0.0.0.0:3387 --public 192.0.2.10:3387

# on the machine of the control plane, for each node
dfvm-control invite gpu1 worker gpu,lab        # prints a code, for 15 minutes
# on the node
dfvmd join dfvm1-0362...                        # makes its key, gets its certificate
dfvmd --net --host 0.0.0.0
```

A node behind NAT starts with `--hidden` and is reached through a relay
("Relays" below). `dfvm-control` is built with dfvmd (`build.sh`). Its folder (`CTL`,
`~/.dfvm-control` without `--dir`) has its key (`control.key`, readable by
its user only), `issuer.crt` and `root.crt`, `state` (the nodes),
`policy` and every version of it (`policy.N`), `audit.log`, and
`store/names`, the names of the network. The root's
folder has `root.key`, which never needs to be on a machine that is
online; `root sign` makes a new control plane certificate when the old one
is lost or ends. `--public` is the address that invites give the nodes
(the first `--host` without it).

| Command (on the machine of the control plane) | |
|---|---|
| `invite NAME ROLES GROUPS [MINUTES]` | a code for `dfvmd join` (15 minutes); ROLES of `hub`, `worker`, `relay`, `admin`, with `,`; `-` for no groups |
| `pending`, `approve NAME [ROLES GROUPS]` | nodes that asked to join without an invite, with the fingerprints of their keys |
| `nodes`, `status` | every node: its state, roles, groups, the end of its certificate, its last sign of life, its addresses; what each reports |
| `set NAME ROLES GROUPS` | other roles or groups, with the next certificate |
| `remove NAME` | no more certificates: the node drops out when its certificate ends, and leaves the maps at once |
| `deny NAME` | on the deny list until its certificate ends: connections to it end, and nobody takes new ones |
| `policy [FILE]` | the policy, or a new one in force at once |
| `audit [N]` | the last lines of the audit log: joins, changes, every program and graph that a node started on another, and every swap of a name of the network |
| `names [NAME]` | the names of the network and what they hold; with a name, its versions |

These commands reach the control plane over an encrypted connection with
the token in `CTL/token`, on its machine; from any other machine, `--as
DIR` makes them a node's, with the key and certificate of the dfvmd
folder `DIR`, which must have the role `admin`: no password, and the
audit log names the node. A node joins either with an invite or, without
one, with `dfvmd join --control HOST:PORT --root FINGERPRINT --network
NAME --name NAME`, which waits (status 3) until an admin approves it; the
node prints the fingerprint of its key for the admin to compare. A join
checks that the other side is the control plane of that root; its key
never leaves the node (`DIR/net/node.key`).

With `--net`, the daemon keeps a connection to the control plane: it gets
the policy, the map and the deny list as they change, and a new
certificate when a third of the life of its own is left; it says where it
listens and what it does. Its files are in `DIR/net/`: `node.key`,
`node.crt`, `issuer.crt`, `root.crt`, `root.id` (the fingerprint of the
root it trusts), `network`, `control`, and the last documents
(`policy.doc`, `map.doc`, `deny.doc`), which it keeps using while the
control plane is away.

In a request, a host may then be a node of the network:

| A host is | |
|---|---|
| `"net:gpu1"`, or `"gpu1"` when `DIR/hosts` has no such name | the node `gpu1`, at the address that the map has for it |
| `"net:group:gpu"` | for a group: every node of the group `gpu` in the map |

```sh
curl -N -H "$T" http://127.0.0.1:3386/v1/programs/ID/graph -d '{
    "hosts": {"left": "net:gpu1", "workers": "net:group:gpu"},
    "args": ["480"], "seconds": 60 }'
```

The hub connects with `dfvm-n2`: the key exchange of "Between daemons"
with the name of the network in the place of the token, then each side
sends its certificate and its issuer's, signed with Ed25519 and ML-DSA-65
over the digest of this handshake (`lib/overlay.al`). Each checks the
chain up to the root it trusts, the deny list, and the signature; the hub
also that the node is the one it asked for and has the role `worker`. The
daemon that is called then asks the policy for every request: `run` for
programs and parts, `standby`, `status` for `GET /v1` and the runs, and
for the store `fetch` (read an object), `store` (put one), `name` (read
or move a name) and `memo` (read or add a record of the memo table).

```
run      from role:hub group:lab   on group:gpu
standby  from role:hub
status   from role:admin
fetch    from role:hub group:lab
memo     from group:lab
```

A line lets a node that meets every condition after `from` do the action
on a node that meets every one after `on` (any node without `on`); a
condition is `any`, `role:NAME`, `group:NAME` or `name:NAME`. Without a
line for an action the defaults hold: `run`, `standby`, `status`,
`fetch`, `store`, `name` and `memo` from `role:hub`, and `status` from
`role:admin`. A daemon may also have
`DIR/net/policy` of the same form, which only narrows: when it has lines
for an action, one of them must hold as well. A request that the policy
does not let through gets 403, and the hub's graph ends with "the policy
of the network does not let this node do that here".

The map of a node has the nodes it may deal with: those that it may act on
or that may act on it, those that share a group with it, and the relays.
A connection lasts as long as the certificate of the other side, or as
long as a newer certificate of the same key in the map, and ends at once
when the deny list has the other side.

#### The store in the network

**Objects.** Knowing an id gives no right: otherwise whoever guesses a
content could learn which node has it. The daemons of a graph whose hub
is a node of the network reach each other's objects as before, by the
link of the run, and in addition:

- The connection begins with `dfvm-o2`. After the handshake with the
  secret of the link both sides send the hello of `dfvm-n2`: their
  certificates, signed over the digest of this handshake. The secret
  alone opens nothing; a node on the deny list is shut out here too.
- The right is that of the hub of the graph, whose code the daemons run.
  A node gives the objects of its store to the daemons of a graph when
  the policy lets that hub `fetch` there; on the hub itself the graph is
  its own. Without the right the daemon that asks gets 403, and the node
  that reads gets the `Err` `no daemon of the graph gives the object
  ...: the policy of the network does not let the hub of this graph read
  objects there (fetch)`.
- A daemon that takes part in such a graph with its token and is no node
  of the network cannot show a certificate: it can give objects (a node
  that asks it with `dfvm-o2` is not taken, and asks once more with
  `dfvm-o1`) and cannot read those of the nodes. A standby that is a
  node shows its certificate to the hub when it fetches the parts of a
  record.

`GET` and `PUT /v1/objects/ID` of a node on the ordinary connection of
the network (`dfvm-n2`) ask the policy for that node: `fetch` and
`store`.

**Records of the memo table.** A record says that this code gave that
result for this value, and a false one would spread. So a node vouches
for the records that it gives, and the policy says whose records a node
takes:

```
memo  from group:lab
```

- `GET /v1/memo/CALL` on a node gives the record with a signed head in
  front: `dfvm-m1`, a line end, four bytes of length, the id of the call,
  a digest of the text of the record (BLAKE3), the certificate of the
  node and its issuer's, and the signatures of the node's two keys
  (Ed25519 and ML-DSA-65) over all of it (`ov_memo_sign` of
  `lib/overlay.al`).
- `PUT /v1/memo/CALL` with such a body: the node takes the record when
  the chain of the certificates holds up to its root, the signer is not
  on the deny list, the signatures hold for this call and this text, and
  the policy lets the signer `memo` here. A signature that does not
  hold is 400, a signer that the policy does not name is 403, and
  neither is taken.
- Whoever has the token of a daemon may do everything there, as before:
  with the token a record is also taken without a signature. Another
  node of the network sends none without.

The hub of a graph keeps and reads the calls of its nodes that say
`memo` in its own table ("The store in a graph"); it does not ask other
daemons for a record yet, and hands none on by itself.

**Names of the network.** A name that begins with `net:` is one of the
network: `net:models/gemma4-e4b-it`. The control plane keeps it, as the
store of a machine keeps its names (`CTL/store/names`: a file for each
version, with the node that set it), and decides its swaps one after the
other: of two swaps that both saw version 4, the first one makes version
5 and the second one does not move the name. Each swap is a line of the
audit log, also one that lost:

```
1798457741 laptop: moved net:models/demo to version 2 (tree b2b2...b2b2)
1798457741 gpu1: did not move net:models/demo: it is at version 2 (tree b2b2...b2b2) of laptop
1798457760 gpu1: may not move net:models/demo
```

A node asks the control plane over the connection that it keeps to it.
Every node may read a name; a swap needs `name` in the policy. The
daemon gives the names to a client with its token and to the programs
that it runs as parts of graphs:

| Request | |
|---|---|
| `GET /v1/names/net:NAME` | what the name holds, as for a name of the store of the daemon, with `"by"`, the node that set it; `"kind":"none"` for a name that was taken away, 404 for one that was never set |
| `PUT /v1/names/net:NAME?version=N&id=ID&kind=K&len=N` | the swap: the name holds the object from now on when it is still at version `N` (or `old=ID`, `old=none`, by what it holds); `id=none` takes it away. 200 `{"version":N}`, 412 when the name has moved since, 403 when the policy does not let this node move names |

In a program, `name_get("net:models/demo")` and `name_swap` of
`lib/store.al` ask the daemon, and so do `source("store:net:NAME")` and
`sink("store:net:NAME")` of a graph. A part of a graph has the address of
its daemon and a key in its environment; any other program says where
its daemon is:

```sh
export ALANG_STORE_DAEMON=127.0.0.1:3386 ALANG_STORE_KEY=$(cat ~/.dfvmd/token)
dfvm-store name net:models/demo models/demo     # the network's name holds what the local one holds
dfvm-store name net:models/demo                 # blob 5fea5d14...3513 300000
```

A name holds an id, not the object: the objects are in the stores of
the nodes, and whoever reads them needs `fetch` as for any object. A
part asks as the node of its daemon, so a sink for a name of the network
runs on a node that may move names: the hub, with the defaults.

While the control plane is away, a read gives what the name held when
this node read it last (`DIR/net/names`), with `"stale":true`, and 503
for a name that the node never read; a swap is not made (503), and
`name_swap` waits and asks again every second, for an hour at most. A
control plane that is started again has its nodes, their certificates
and the names as they were. A control plane of an older version does not
answer a request for a name: the node says after 10 seconds that it is
away.

#### Relays

A node that nobody can reach, behind NAT or a firewall, starts with
`--hidden`: the map gets no address for it, and other nodes reach it
through a relay. A relay is a daemon with `--relay` (in place of `--net`)
whose certificate has the role `relay`, at an address that every node
reaches:

```sh
dfvm-control invite relay1 relay -          # on the control plane
dfvmd join dfvm1-...                        # on the relay's machine
dfvmd --relay --host 0.0.0.0:443            # (a port that firewalls let out)
dfvmd --net --hidden                        # on a node behind NAT
```

Every node keeps a connection to each relay of its map, with its hello
and `GET /v1/relay/attach` (`Upgrade: dfvm-relay`); over it a hub asks for
a session with a node (`to NAME`), the relay tells that node (`call`) and
gives both a ticket of 32 random bytes that holds for 10 seconds, once.
Both open a new connection to the relay with `dfvm-r1\n` and the ticket,
and the relay joins the two in a process of its own that copies the bytes
both ways without reading them. Over it the hub and the node make their
own `dfvm-n2` connection and show each other who they are, as directly:
the relay can drop what they send, but neither read nor change it, nor
take the place of either. A node with no address, a hub that is attached
to a relay, and a request that names it (`net:gpu3`, or in
`net:group:gpu`) are all it needs. On one Mac, 2000 messages of 8 KiB
went to a node in 0.05 s directly and 0.06 s through a relay
(`overlay_check.py`).

Certificates and documents are `lib/cert.al` (dfvm-c1 and dfvm-d1: a
small format of their own, both signatures needed). The design and its
reasons are in the design document of the overlay; what it does not have
yet:

- No hole punching: two nodes that both have no address talk through a
  relay all the time. The control plane needs an address that every node
  reaches, and direct edges (`"direct": true`) need the address of the
  other daemon in the map.
- A node whose certificate has ended (its daemon was off for more than a
  day) joins again with a new invite.
- One control plane: the nodes go on with their certificates and
  documents while it is away, for up to 8 hours with the default life
  of a day.
- A standby (`"standby"`) is still a daemon with a token, and pages join
  with their keys as before.
- The deny list comes from the control plane alone: the number of a
  node's list is in its hello, but nodes do not pass newer lists on to
  each other yet.
- The hub of a graph does not ask other nodes for records of the memo
  table and does not hand its own on: the two requests are there, and
  nothing in the daemon sends them yet. The versions of a name of the
  network are read on the control plane (`dfvm-control names NAME`), not
  through a node.

### How it works

`dfvmd.al` is an alang program on the libraries of `lib/`. One thread
serves all connections, each in a coroutine (`lib/http.al`, `lib/net.al`).
`lib/proc.al` starts the assembler and the programs, with a small second
process next to each that waits for its end and writes the status into a
socket, so that a coroutine can wait for it as for everything else.
`lib/spawn.al` gives the memory of finished coroutines back.
`graph.al` is the hub: it has a queue for every edge between hosts, and
counts how many values each writer may still send and each reader still
take, and which values the hosts of a group have not done yet. A part on
the same machine is connected by a socket pair, another daemon by an
encrypted connection (`lib/secure.al`) with an HTTP request that both use as
a plain one after its first answer, a page by a WebSocket (`lib/ws.al`).
`direct.al` has the links of edges between two daemons (`DLink`).
`store.al` has the store: the requests for objects and names, the link
of a graph for objects, and the fetch of an object for a part (`OStore`,
`OFetch`; a coroutine of its own for every fetch, `obj_fetcher`).
`replicas.al` has the hub's table of who has which object (`OHold`), the
word to a daemon about it, the copies of what a group makes
(`obj_copier`) and the results that wait for them; `memo.al` has the
calls of nodes on groups that say `memo` (`HMemo`).
`net.al` makes the daemon a node of an overlay network: `join`, the
connection to the control plane (`ovd_link`), the hellos of other nodes,
the policy, and the requests for names of the network (`NameAsk`;
`dfvm/control/control.al` is the control plane).
`link.al` says and hears the signs of life. With a standby, `standby.al`
makes every frame from a part, every loss and the end an event with a
number, which the standby gets and does the same steps with; `again.al`
has the record of the hosts outside of groups, whose parts go to the
store (`again_seal`, `rec_copier`), and compares what they do when they
start again.

Its records are structs, with a comment on each field: a run and a
translation (`Run`, `Load`) in `dfvmd.al`; a graph with its parts, edges
and cells (`Graph`, `Part`, `Edge`, `Cell`) and a writer of frames
(`Writer`) in `graph.al`; a link (`Link`) in `link.al`; the graph that a
standby follows (`Follow`) in `standby.al`, and what came from a host
(`Echo`) in `again.al`.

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
- For a group, `hosts` has a list of places, and `join` the options of this
  page, or a list of them for several places: `hosts: { workers: ["here",
  "join"] }, join: { workers: { tools, worker: true } }`. Such a part comes
  back by itself when its connection was gone, with a new start of the
  program; `lost(error)` hears of it. The option `event(message)` gets the
  lines `lost` and `ready` of all hosts.
- `standby` is that of the request ("A graph that outlives its daemon").
  The client and the parts of the page then go to the standby by
  themselves when the daemon is lost, a part outside of a group without a
  new start, and also a part that had no answer at all from the daemon
  yet. `event` gets the lines `standby`, `takeover` and `away` too.
  A daemon that says nothing for `settings.silent` seconds (20, from
  `dfvm.js`) counts as lost. The last line, and so `result`, is the same as
  ever; when neither daemon answers for a minute, it is an error.
- `stop()` stops the graph. When a page is closed, its part ends the whole
  graph, or, when it is a host of a group, leaves its work to the others.
- In the page, not in a worker, a node runs until it waits, and the page
  stands still meanwhile. A handler of the page may send into a channel
  and then calls `graph_go()`, which lets the nodes go on. (A graph that a
  page runs alone, with no daemon, says with `graph_keep()` that it waits
  for such values; otherwise it ends with an error when every node waits.)

`bash examples/graph/build.sh OUT` builds an example, a picture of the
Mandelbrot set that two daemons and a web worker, a group, compute together
and the page draws; a click zooms in. The colors at the left show who has
computed which rows. Stop the second daemon while it runs, and the others
compute its rows; start it again, and it takes part again. Stop the first
one, and the second one runs the graph from then on.

### The playground

`bash examples/playground/build.sh OUT` builds a page on this library: an
editor for alang programs that compiles them and runs them in the page or
on a daemon. `OUT/playground.html` is that page in one file.

## Which is faster

That depends on the program. WebAssembly goes through the optimizing
compiler of the browser; the machine code of the daemon comes straight
from the DFVM instructions, without an optimizer but with the values of
a function in registers (`dfvm/ASSEMBLY.md`, "Register functions"), and
has threads and the vector kernels. On an M5 Max, `fib(38)` by recursion
takes 65 ms in V8 and 168 ms on the daemon. Loading a small program takes less than 10 ms in
both places.
