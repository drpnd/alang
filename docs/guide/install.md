# Installing and configuring the toolchain and dfvmd

This chapter installs the programs that every alang project uses,
and sets up `dfvmd`, the daemon that runs DFVM programs sent to it over
HTTP and runs graphs over several machines.

| Program | Source | What it does |
|---|---|---|
| `parser` | `selfhost/parser.al` | the compiler: alang to DFVM assembly (`.dfasm`) |
| `dfvm-as` | `selfhost/dfvm_as.al` | the assembler: DFVM assembly to an executable, an object file, WebAssembly, or a run from memory |
| `dfvmd` | `dfvm/daemon/dfvmd.al` | the daemon: takes DFVM assembly over HTTP, assembles it and runs it |
| `dfvm-control` | `dfvm/control/control.al` | the control plane of an overlay network of daemons: certificates, policy, map, deny list |
| `dfvm-store` | `dfvm/store/store.al` | the store of this machine from the shell: objects named by their hash, names, pins, the memo table, the collector ([the store](libraries.md#the-store-objects-and-names)) |
| `alang-verify` | `tools/verify/alang-verify` | proves the contracts of a program with the solver Z3, which it needs ([contracts](language.md#proving-contracts)) |
| `alang-fuse-relay` | `tools/fuse/alang-fuse-relay.c` | macOS only, when macFUSE or FUSE-T is there: mounts the file systems of `lib/fuse.al` ([file systems](libraries.md#file-systems-in-user-space-fuse)) |

The first five are alang programs. They are built from the source of the
repository, so the tools always match the libraries in `lib/` next to them;
`alang-verify` is a shell script that runs `parser --emit-vc` and Z3.

Contents: [Requirements](#requirements) ·
[Install on macOS](#install-on-macos) ·
[Install on Linux or FreeBSD](#install-on-linux-or-freebsd) ·
[What the script does](#what-the-script-does) ·
[Updating](#updating) · [Checking an install](#checking-an-install) ·
[dfvmd: first start](#dfvmd-first-start) ·
[dfvmd: options and the folder](#dfvmd-options-and-the-folder) ·
[dfvmd: who may use it](#dfvmd-who-may-use-it) ·
[dfvmd: other daemons and groups](#dfvmd-other-daemons-and-groups) ·
[dfvmd: an overlay network with certificates](#dfvmd-an-overlay-network-with-certificates) ·
[dfvmd: a standby](#dfvmd-a-standby) ·
[dfvmd: pages and TLS](#dfvmd-pages-and-tls) ·
[dfvmd as a service](#dfvmd-as-a-service) ·
[dfvmd: when something fails](#dfvmd-when-something-fails)

## Requirements

| | macOS (arm64) | Linux, FreeBSD (aarch64, x86-64) |
|---|---|---|
| build the first tools | Xcode Command Line Tools (`cc`, `yacc`, `flex`, `ld`), once, for the seed; a clone with its tags | the network and `curl` (or `wget`, `fetch`), once: the seed is downloaded from the release of its tag and checked against `selfhost/SEED.sha256`; without a network, a seed or tools that a Mac wrote |
| build with existing tools | nothing else | nothing else |
| tests of the repository | `python3`; `deno` for the web tests | `python3` |
| web programs | `deno` (command line) or a browser | the same |
| iOS programs | Xcode with a simulator; for an iPhone or iPad your Apple ID in Xcode (a free Personal Team is enough for your own devices) | not possible |
| Apple's GPU (`lib/mlx.al`; `--backend mlx` of `lib/llm`) | Apple silicon, `clang++`, and MLX's C++ library: `bash tools/mlx/install.sh` builds it from its source into `~/.alang/mlx` (it needs `cmake` and the compiler of Metal), or `brew install mlx`, or `sudo port install mlx`; no Python (NumPy for its tests) | not possible (`lib/llm`'s programs are built with the CPU engine alone) |
| NVIDIA's GPUs (`lib/cuda.al`; `--backend cuda` of `lib/llm`) | not possible (a Mac builds such programs for Linux: `--target=linux`) | Linux with an NVIDIA GPU (compute capability 8.0 or later: Ampere, Ada, Hopper, Blackwell) and NVIDIA's driver; `bash tools/cuda/build.sh` builds the relay `alang-cuda-relay` with `cc`, no CUDA toolkit |
| file systems (`lib/fuse.al`) | [macFUSE](https://macfuse.github.io) (its kernel extension allowed in System Settings, or its FSKit module turned on) or [FUSE-T](https://www.fuse-t.org); `install.sh` then builds `alang-fuse-relay` | Linux: `/dev/fuse` and `fusermount3` (the package `fuse3`); FreeBSD: `kldload fusefs`, and `sysctl vfs.usermount=1` for users who are not root |

The programs that the tools write need nothing: an executable for macOS,
Linux or FreeBSD is one static file without a C library (unless you ask
for one with `--libc`, see [build and run](build-and-run.md)).

The toolchain has been run on macOS (arm64), Linux (x86-64, Ubuntu),
Linux aarch64 in QEMU, and FreeBSD 15.1 in QEMU, where the fixed point
passes (amd64) and so do the file systems of `lib/fuse.al` (amd64 and
arm64); nobody has run `dfvmd` on FreeBSD yet. The scripts of the
repository are bash scripts, run as `bash SCRIPT`: FreeBSD needs `pkg
install bash`.

## Install on macOS

From a clone of the repository:

```bash
cd ~/src/alang
bash docs/guide/install.sh            # into ~/.alang; about a minute
. ~/.alang/env.sh
```

`install.sh` checks the self-hosting fixed point with
`selfhost/tests/run_fixed_point.sh`, which builds the compiler and the
assembler with the seed, and builds the five programs in alang again
with the self-hosting tools. The seed (`selfhost/seed.sh`) is the compiler and
the assembler of the commit at the tag that `selfhost/SEED` names. The
first time, it is built from the C bootstrap at the tag `c-bootstrap`,
the last commit that had one (this needs the Command Line Tools and the
tags: `git fetch --tags` in a clone that lacks them), and kept in
`~/.cache/alang/seed` for the next time. It writes:

```
~/.alang/bin/parser       the compiler
~/.alang/bin/dfvm-as      the assembler
~/.alang/bin/dfvmd        the daemon (it uses the dfvm-as next to it)
~/.alang/bin/dfvm-control the control plane of an overlay network of daemons
~/.alang/bin/dfvm-store   the store of objects named by their hash
~/.alang/bin/alang-verify the prover of contracts (a script; it needs Z3)
~/.alang/bin/alang-fuse-relay   with macFUSE or FUSE-T: the relay of lib/fuse.al
~/.alang/env.sh           ALANG_HOME, ALANG_COMPILER, DFVM_AS, PATH
~/.alang/VERSION          the commit the tools come from
~/.alang/SOURCE           what the sources of the tools were then (a size, a checksum)
~/.alang/doc/index.html   this guide and the manual as HTML pages (needs python3)
~/.alang/build/           logs and intermediate files
```

`env.sh` sets:

| Variable | Value | Used by |
|---|---|---|
| `ALANG_HOME` | the repository (`~/src/alang`) | projects: `lib/` is `$ALANG_HOME/lib` |
| `ALANG_COMPILER` | `~/.alang/bin/parser` | the test scripts of the repository, `check_samples.py`, project build scripts |
| `DFVM_AS` | `~/.alang/bin/dfvm-as` | the same |
| `PATH` | `~/.alang/bin` in front | the shell |

Add the line `. ~/.alang/env.sh` to `~/.zshrc` (or `~/.bashrc`) to have
them in every shell. Another folder works as well:
`bash docs/guide/install.sh /opt/alang`.

## Install on Linux or FreeBSD

The same steps as on a Mac:

```bash
git clone https://github.com/drpnd/alang.git ~/src/alang
cd ~/src/alang
bash docs/guide/install.sh            # into ~/.alang
. ~/.alang/env.sh
```

The seed is built from C on macOS only (the C bootstrap writes programs
for macOS), so on Linux and FreeBSD `selfhost/seed.sh` downloads it the
first time from the [release](https://github.com/drpnd/alang/releases)
of the tag that `selfhost/SEED` names, `alang-seed-Linux-x86_64.tar.gz`
and the like, and keeps it in `~/.cache/alang/seed` only when each of
its four files has the SHA-256 that `selfhost/SEED.sha256` names:

```
seed.sh: downloading the seed seed-const for Linux-x86_64 from https://github.com/drpnd/alang/releases/download/seed-const/alang-seed-Linux-x86_64.tar.gz
seed.sh: the seed is in /home/you/.cache/alang/seed/seed-const/Linux-x86_64
```

Two seeds of one tag differ in a few bytes, the path of the folder they
were built in, but they are the same compiler: with every push, CI's
Linux job checks the fixed point once from the tools that the Mac's seed,
built from C, wrote and once from the downloaded seed, and both write the
same compiler and assembler, byte for byte. `ALANG_SEED_URL` names
another place to download from (a
mirror: `ALANG_SEED_URL/TAG/alang-seed-SYSTEM.tar.gz`), and an empty
`ALANG_SEED_URL=` downloads nothing.

Without a network, the first tools come from a Mac. On the Mac:

```bash
bash docs/guide/install.sh ~/alang-linux --target=linux --x86-64
# or --target=linux --aarch64, --target=freebsd --x86-64, --target=freebsd --aarch64
```

`~/alang-linux/bin` now has `parser`, `dfvm-as`, `dfvmd`, `dfvm-control`
and `dfvm-store` as static ELF files for that system. Copy them and the repository to the other machine
(`git clone`, or `git bundle` when it has no access to the remote), then
there:

```bash
cd ~/alang
ALANG_COMPILER=~/alang-linux/bin/parser DFVM_AS=~/alang-linux/bin/dfvm-as \
    bash docs/guide/install.sh ~/.alang
. ~/.alang/env.sh
```

With `ALANG_COMPILER` and `DFVM_AS` set, the script builds the tools twice
on that machine, the second time with the tools of the first round, and
fails unless the compiler compiles itself to the same text both times.
The result is byte for byte the same as what the Mac writes for that
system, because the DFVM assembly is the same for every system and only
the assembler's options pick one.

A seed for that machine does the same for the test scripts of the
repository, which build their tools from the seed when `ALANG_COMPILER`
and `DFVM_AS` are not set. On the Mac, `selfhost/seed.sh --target=linux
--x86-64` writes it and prints its folder
(`~/.cache/alang/seed/TAG/Linux-x86_64`, where TAG is the tag that
`selfhost/SEED` names, such as `seed-const`); copy that folder to the
same place on the other machine, and `selfhost/seed.sh` takes it as it
is, with no download.

## What the script does

The same by hand:

```bash
selfhost/seed.sh                                    # the seed: built (macOS) or downloaded once, then kept
./selfhost/tests/run_fixed_point.sh /tmp/alang-fp   # tools of generation 1, 2, 3
F=/tmp/alang-fp/g1
$F/parser selfhost/parser.al parser.dfasm     && $F/dfvm-as parser.dfasm parser --exec
$F/parser selfhost/dfvm_as.al dfvm_as.dfasm   && $F/dfvm-as dfvm_as.dfasm dfvm-as --exec
$F/parser dfvm/daemon/dfvmd.al dfvmd.dfasm    && $F/dfvm-as dfvmd.dfasm dfvmd --exec
$F/parser dfvm/control/control.al dfvm-control.dfasm && $F/dfvm-as dfvm-control.dfasm dfvm-control --exec
$F/parser dfvm/store/store.al dfvm-store.dfasm && $F/dfvm-as dfvm-store.dfasm dfvm-store --exec
```

Run the compiler from the root of the repository: imports are relative to
the folder it runs in. `bash dfvm/daemon/build.sh OUT [--target=...]`
builds only `dfvmd`, its `dfvm-as`, `dfvm-control` and `dfvm-store`.

## Updating

The tools do not follow the source: after a `git pull`, run
`bash docs/guide/install.sh` again. `cat ~/.alang/VERSION` says which
commit the installed tools come from, and

```bash
git -C "$ALANG_HOME" log --oneline "$(cut -d' ' -f1 ~/.alang/VERSION)"..HEAD -- selfhost lib dfvm/daemon
```

lists the commits since then that touch them. Two places say so by
themselves when the sources in `ALANG_HOME` are not those the tools were
built from (`~/.alang/SOURCE`): `env.sh`, when a shell sources it,

```
alang: the tools in /Users/you/.alang/bin are older than the sources in /Users/you/alang (b699b5b ...): run /Users/you/alang/docs/guide/install.sh again
```

and the compiler after a syntax error, when it runs with `ALANG_HOME`
and `ALANG_COMPILER` set: a word that the guide shows and the compiler
refuses is then likely a word that is newer than the compiler.

```
error: line 2: expected an expression, not: [
note: the compiler in /Users/you/.alang/bin/parser was built from other sources than /Users/you/alang has now; if the guide shows what is refused here, run docs/guide/install.sh again
```

A program that was built
with older tools keeps working; rebuild it to get fixes of the compiler and
of `lib/`. A running `dfvmd` keeps the assembler it started with until it
is started again, and assembles every program again when the assembler
has changed (its programs are kept per digest of the assembler).

The daemons of one graph must be of one version: the hub, the hosts and
the standby speak to each other in ways that only their own version
knows, and a graph does not run with an older daemon among them. After an
update that changes `dfvm/daemon`, run `install.sh` on every machine and
start every `dfvmd` again, with `dfvm-control` and the relays of an
overlay network. The updates of 2026-12-29 are such updates: a node
says what its host must have (`needs`, checked by each daemon), the
daemons of a graph take checkpoints together, and the store left the
daemons (`c7fb48b5`): `dfvmd` serves no objects, names or records of the
memo table any more, and the state that a standby gets has version 3.

## Checking an install

```bash
cd "$(mktemp -d)"
cat > hello.al <<'EOF'
fn main() (r: i64) {
    println("hello, alang")
    mut r = 0
}
EOF
parser hello.al hello.dfasm && dfvm-as hello.dfasm hello --exec && ./hello
```

It prints `hello, alang`. The compiler itself writes nothing unless there
is an error or a warning, which go to the standard error.

For more, the test scripts of the repository take the installed tools from
`ALANG_COMPILER` and `DFVM_AS`:

```bash
cd ~/src/alang
bash selfhost/tests/run_tests.sh          # the language, a few minutes
bash lib/tests/run.sh                     # the libraries; run.sh json tls: those named
bash dfvm/daemon/tests/run.sh             # dfvmd, about 20 s
python3 docs/guide/check_samples.py       # every sample of this guide
```

## dfvmd: first start

```bash
~/.alang/bin/dfvmd
```

```
dfvmd: http://127.0.0.1:3386/v1
dfvmd: the token is in /Users/you/.dfvmd/token
```

The daemon runs in the foreground and writes a line to its standard error
for every program and run; stop it with Ctrl-C. At its first start it makes
the folder `~/.dfvmd` and a token of 64 hex digits in `~/.dfvmd/token`.
Every request needs the token, also from the same machine.

Start it by its path, not by its name alone: it looks for `dfvm-as` in the
folder of the path it was started by, so `dfvmd` found through `PATH` looks
in the current folder and stops with `cannot read the assembler
(--dfvm-as)`. `"$(command -v dfvmd)"` or `--dfvm-as ~/.alang/bin/dfvm-as`
work as well.

In another shell:

```bash
T="Authorization: Bearer $(cat ~/.dfvmd/token)"
curl -s -H "$T" http://127.0.0.1:3386/v1
```

```
{"name":"dfvmd","system":"macos","processor":"aarch64","cpus":18,"runs":0,"max_runs":8,"max_seconds":600,"max_bytes":16777216}
```

Send a program, then run it with arguments:

```bash
cat > args.al <<'EOF'
fn main(args: [string]) (r: i64) {
    for a in args[1..] {
        println(a)
    }
    mut r = args.len
}
EOF
parser args.al args.dfasm
ID=$(curl -s -H "$T" --data-binary @args.dfasm http://127.0.0.1:3386/v1/programs | sed 's/.*"id":"\([0-9a-f]*\)".*/\1/')
curl -s -N -H "$T" -X POST "http://127.0.0.1:3386/v1/programs/$ID/run?arg=one&arg=two"
```

```
{"run":1}
{"out":"one\ntwo\n"}
{"status":3,"ms":92}
```

The ID is the SHA-256 of the text; the daemon keeps the program, also
after a restart, and a second `POST /v1/programs` of the same text is 200
instead of 201. The first run of a new program on macOS takes up to 0.2 s
more (92 ms here, 1 ms for the second run): the system checks every new
executable once. All requests and their
answers are in `dfvm/daemon/DAEMON.md`, "Requests". From a program, the
same is `web/dfvm.js` (`connect(url, token)`) in JavaScript; see
[distributed graphs](distributed.md).

## dfvmd: options and the folder

```
dfvmd [--host ADDRESS]... [--port N] [--allow NETS] [--deny NETS]
      [--dir DIR] [--dfvm-as PATH] [--runs N] [--seconds N]
      [--silence N] [--wait N] [--record MIB] [--read N]
      [--connections N] [--per-address N] [--store DIR]
```

| Option | Default | |
|---|---|---|
| `--host` | `127.0.0.1` | an address to listen on: `0.0.0.0`, `::`, `192.0.2.7`, `192.0.2.7:4000`, `[2001:db8::7]:4000`; give it again for more addresses. IP addresses only, no names |
| `--port` | 3386 | the port of every `--host` without one |
| `--allow`, `--deny` | everyone | networks of clients, separated by commas: `10.0.0.0/8,fd00::/8`, `192.0.2.7`, `all`; see below |
| `--dir` | `~/.dfvmd` | the folder of the daemon; needed when there is no `HOME` (a service) |
| `--dfvm-as` | `dfvm-as` next to `dfvmd` | the assembler |
| `--runs` | 8 | programs that may run at once (1 to 100); one more gets 503 |
| `--seconds` | 600 | the longest run; 0 is no limit; a request may ask for less (`?seconds=N`) |
| `--silence` | 20 | seconds without a sign of life after which another host of a graph is lost (3 to 3600) |
| `--wait` | 60 | seconds a graph waits for a host of a group when it has none left (1 to 86400); with a standby also for other hosts and the client |
| `--record` | 4096 | MiB that a graph with a standby may keep of what its hosts outside groups got, in the store |
| `--read` | 10 | seconds in which a request must come: its head from when the daemon waits for it, and its body without a pause that long (1 to 3600); an idle connection closes after it too |
| `--connections` | 128 | connections open at once (2 to 4096); the system's limit of open files must allow them and the runs |
| `--per-address` | 16 | connections of one address that have not shown the token yet, once half of `--connections` are open (1 to 4096); an IPv6 address counts as its `/64` |
| `--store` | `ALANG_STORE`, else `~/.alang/store` | the folder of the store of objects ([the store](libraries.md#the-store-objects-and-names)), which the daemon makes at its start and shares with the programs it runs; needed when there is no `HOME` and no `ALANG_STORE` (a service) |

The folder:

| Path | |
|---|---|
| `DIR/token` | the token, made at the first start; only the user of the daemon can read it |
| `DIR/hosts` | other daemons by name (you write it, see below) |
| `DIR/programs-DIGEST/` | the programs, assembled, per digest of the assembler |
| `DIR/files/` | the working folder of every run |
| `DIR/tmp/` | files of the assembler while it works |

Every run is a process of its own with the arguments of the request, the
body of the request as its standard input, an environment with
`ALANG_STORE` alone (the store of the daemon), and
`DIR/files` as its working folder. It runs as the user of the daemon, with
everything that user may do.

## dfvmd: who may use it

**Whoever has the token can do on the machine what the user of the daemon
can do.** There is no sandbox. Keep to these rules:

1. Run the daemon as a user of its own with little to lose, or in a
   container or a virtual machine, when it runs programs that you did not
   write.
2. Leave `--host` at `127.0.0.1` unless other machines must reach it.
   Requests are plain HTTP and carry the token: from another machine,
   use an SSH tunnel or a web server with TLS in front (next sections).
3. When it listens on a network, say who may come in:
   `--allow 10.0.0.0/8 --deny all`. The first rule (in the order of the
   options) whose network holds the address of the client decides; an
   address that no rule holds may come in only when there is no
   `--allow`. A client that may not come in gets 403
   `{"error":"this client address may not come in"}`.
4. To change the token, delete `DIR/token` (a new one is made) or write
   one of 16 characters or more into it, and start the daemon again.
   Update the `hosts` files of the daemons that use this one.

An SSH tunnel needs no configuration on the daemon:

```bash
ssh -N -L 3386:127.0.0.1:3386 user@server     # then use http://127.0.0.1:3386 here
```

## dfvmd: other daemons and groups

A graph (see [concurrency](concurrency.md#graphs))
can run its nodes on several daemons. The daemon that gets the request,
the hub, starts a part of the program on every other daemon and passes
the values between them. Only the hub needs to reach the others.

Give other daemons names in `DIR/hosts` of the hub, one line per daemon,
three words: the name, the address and the token of that daemon.

```
right  http://192.0.2.7:3386  9f2c...the token of that daemon...
gpu1   http://[2001:db8::7]:3386  41aa...
```

- The address is `http://`, an IP address (or `localhost`) and a port. No
  host names, and no `https://`: the connection between daemons is
  encrypted by the daemons themselves (Noise `NNpsk0` with X25519 and
  ML-KEM-768, the token as the shared secret). There is nothing to set up
  for it, but all daemons of a graph need the same version of the daemon,
  and they must reach each other directly, not through an HTTP proxy.
- Keep the file readable by the user of the daemon only
  (`chmod 600 ~/.dfvmd/hosts`): it holds tokens. The daemon reads it at
  each request, so a change needs no restart.
- The request that starts the graph names the hosts of its `@NAME`s:
  `"here"`, a name of this file, `{"url":...,"token":...}`, `"join"` for a
  page, or a list of these for a group `@NAME[]`.

```bash
curl -N -H "$T" http://127.0.0.1:3386/v1/programs/$ID/graph \
     -d '{"hosts":{"workers":["here","right","gpu1"]},"args":["480"],"seconds":60}'
```

A host of a group (`@workers[]/node`) may be lost while the graph runs: its
work goes to the other hosts and comes back to it when it is there again.
The hub itself and hosts outside of groups are protected only when the
graph has a standby (next section): otherwise the graph ends when one of
them is lost.

Checked for this guide: two daemons on one Mac, a group of both (`"here"`
and a name of `hosts`), a wrong token in `hosts`, a host name and an
`https://` address (both refused), and `--allow 10.0.0.0/8` refusing
`127.0.0.1`.

## dfvmd: an overlay network with certificates

Instead of tokens in `DIR/hosts`, daemons can be nodes of an overlay
network: each has a key that never leaves it and a certificate for a day,
which a control plane of yours signs and renews. What a node may do is
in its certificate (roles and groups) and in the policy of the network,
so taking a node out is one command, and no daemon keeps a list of keys
or tokens of the others. `dfvm/daemon/DAEMON.md`, "The overlay network",
has the details.

Set up the root and the control plane once. The root's folder needs to be
on a machine only when it signs, so keep it offline:

```bash
dfvm-control root init --dir ~/lab-root --network lab
dfvm-control init --dir ~/.dfvm-control --network lab
dfvm-control root sign --dir ~/lab-root --to ~/.dfvm-control
dfvm-control serve --host 0.0.0.0:3387 --public 192.0.2.10:3387
```

`dfvm-control` is built with dfvmd (`bash dfvm/daemon/build.sh OUT` puts
it in `OUT`). `--public` is the address that the nodes dial. For each
machine, make an invite on the control plane, and join with it on the
machine:

```bash
dfvm-control invite laptop hub lab          # a hub of the group lab
dfvm-control invite gpu1 worker gpu,lab     # a worker of gpu and lab
dfvmd join dfvm1-0362...                    # on gpu1, with its code
dfvmd --net --host 0.0.0.0                  # and from now on
```

An invite holds for 15 minutes and once. A request on the hub then names
nodes of the network as hosts, with no token:

```bash
curl -N -H "$T" http://127.0.0.1:3386/v1/programs/$ID/graph \
     -d '{"hosts":{"left":"net:gpu1","workers":"net:group:gpu"},"args":["480"],"seconds":60}'
```

- `dfvm-control nodes`, `status` and `audit` show the nodes, what they
  report, and who started what where. On another machine,
  `dfvm-control nodes --as ~/.dfvmd` asks as that node, which needs the
  role `admin` (`invite laptop hub,admin lab`).
- `dfvm-control policy FILE` puts a new policy in force, for example
  `run from role:hub group:lab on group:gpu`; without one, hubs may run
  on every node. A node may narrow it with `~/.dfvmd/net/policy`.
- `dfvm-control remove gpu1` ends its renewals and takes it out of the
  maps; `dfvm-control deny gpu1` shuts it out within seconds.
- The store has no part in the network: it is a library of the programs
  on the machine that starts a graph. `fetch` in the policy is a
  standby's, which reads the parts of the records of a hub (`fetch from
  role:hub group:lab`; without a line, the hubs may).
- Nodes renew their certificates by themselves. A node whose daemon was
  off for longer than its certificate lives joins again with a new invite.
- A machine behind NAT or a firewall starts with `dfvmd --net --hidden`:
  the hub reaches it through a relay, a daemon of the network with a
  public address, the role `relay` (`invite relay1 relay -`) and
  `dfvmd --relay --host 0.0.0.0`. The relay only passes encrypted bytes
  on; the two nodes check each other as they do directly. The control
  plane and the relay need addresses that every node reaches.

Checked for this guide: a control plane and three daemons on one Mac
(`dfvm/daemon/tests/overlay_check.py`): graphs without tokens, a group of
the network, the policy and a local one, renewed certificates, a node
denied and one removed, a join with an approval, a hidden node through a
relay, the relay stopped and started again, connections that are
refused, and the control plane stopped and started again.

## dfvmd: a standby

A graph can go on when the daemon that started it is lost, if its request
names other daemons as its standby
([distributed](distributed.md#a-graph-that-outlives-its-daemon)). There is
no option to turn on; what the machines need is:

1. Three daemons of the same version, or two when one loss is enough. Each
   has the lines of the others in its `DIR/hosts`, as above, and a line for
   itself:

   ```
   left   http://192.0.2.6:3386  30ab...
   right  http://192.0.2.7:3386  9f2c...
   third  http://192.0.2.8:3386  77d0...
   ```

   With the same file on all of them, the same request works on each.
2. Every daemon listens on an address that the others, the client and the
   pages reach (`--host 192.0.2.7 --allow 192.0.2.0/24 --deny all`).
   `127.0.0.1` is right only for daemons on one machine. What the client and
   pages send and get is plain HTTP, as for any request: keep it inside a
   network that you trust.
3. The request has all of them: `"standby": ["left", "right", "third"]`.
   The daemon that starts the graph is no standby for itself, but it may be
   one later for the daemon that took over, when it is back.
4. A service manager that starts a lost daemon again (next sections), so
   that there is a standby again.

To try it on one machine, start three daemons with a folder and a port
each, kill the first one while a graph runs, and ask the second one for
the rest:

```bash
for i in 1 2 3; do ~/.alang/bin/dfvmd --dir /tmp/d$i --port 340$i & done
sleep 1
for d in 1 2 3; do for i in 1 2 3; do
    echo "d$i http://127.0.0.1:340$i $(cat /tmp/d$i/token)"
done > /tmp/d$d/hosts; done
```

Options that matter: `--silence` is how long a daemon that hangs counts as
alive (one whose process or machine is gone is noticed at once, or when
its connection fails), `--wait` is how long a graph waits for the client to
come back, `--record` how much of the disk the record of a graph may
take in the store, on the hub and on the standby, and a graph that a
daemon follows counts for its `--runs`.

## dfvmd: pages and TLS

A web page can use a daemon with `web/dfvm.js` (`connect(url, token)`) and
take part in a graph with `web/graph.js` ([distributed](distributed.md)).
The daemon answers the preflight requests of browsers and allows every
origin (`Access-Control-Allow-Origin: *`), because the token protects it.

A page served over `https://` may not talk to `http://` or `ws://` on
another machine, so put a web server with TLS in front of the daemon and
give pages its `https://` address; `web/dfvm.js` and `web/graph.js` turn
it into `wss://` for graphs. What the web server must do:

- pass every path to the daemon, WebSockets included (`/v1/graphs/KEY`
  is a WebSocket);
- pass answers on as they come, without collecting them first (a run
  answers one JSON line per event while the program runs);
- allow request bodies up to 16 MiB (`max_bytes`) and connections that
  stay open as long as the longest run;
- send a request at once, not in pieces slower than `--read` seconds.

Keep the daemon on `127.0.0.1` behind the web server; it then sees every
client as `127.0.0.1`, so restrict clients in the web server, not with
`--allow`, and give the daemon a `--per-address` as large as
`--connections`: otherwise, when half of its connections are open, pages
that join a graph (they have a key, not the token) would count as one
client. Daemons of a graph still reach each other directly (previous
section), not through the web server.

Caddy (gets a certificate by itself for a public name):

```
dfvmd.example.org {
    reverse_proxy 127.0.0.1:3386 {
        flush_interval -1
    }
}
```

nginx:

```nginx
map $http_upgrade $connection_upgrade {
    default upgrade;
    ''      close;
}
server {
    listen 443 ssl;
    server_name dfvmd.example.org;
    ssl_certificate     /etc/letsencrypt/live/dfvmd.example.org/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/dfvmd.example.org/privkey.pem;
    client_max_body_size 16m;
    location / {
        proxy_pass http://127.0.0.1:3386;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;
        proxy_buffering off;
        proxy_read_timeout 1h;
        proxy_send_timeout 1h;
    }
}
```

These two were written from the manuals of Caddy and nginx and were not
run for this guide (neither is installed on the Mac it was written on).
Try `curl https://dfvmd.example.org/v1` with the token, a run (the lines
must come one by one), and `examples/graph` (a page in a graph) before you
rely on them.

For a page on `http://localhost`, no TLS is needed: browsers allow
`http://127.0.0.1:3386` from there.

## dfvmd as a service

The daemon stays in the foreground, writes its log to its standard error,
and ends on `SIGTERM`. When it ends, its runs end at once on Linux, and at
the end of their time (`--seconds`) on macOS and FreeBSD. It does not
start again by itself; the service manager does that. Always give `--dir`
in a service.

### macOS: launchd

As an agent of your user, which runs while you are logged in. Save as
`~/Library/LaunchAgents/org.alang.dfvmd.plist`, with your user name in the
paths:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>org.alang.dfvmd</string>
    <key>ProgramArguments</key>
    <array>
        <string>/Users/you/.alang/bin/dfvmd</string>
        <string>--dir</string>
        <string>/Users/you/.dfvmd</string>
        <string>--host</string>
        <string>127.0.0.1</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>5</integer>
    <key>StandardErrorPath</key>
    <string>/Users/you/.dfvmd/dfvmd.log</string>
</dict>
</plist>
```

```bash
mkdir -p ~/.dfvmd                                   # the log goes there
plutil -lint ~/Library/LaunchAgents/org.alang.dfvmd.plist
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/org.alang.dfvmd.plist
launchctl print gui/$(id -u)/org.alang.dfvmd | grep state
launchctl kickstart -k gui/$(id -u)/org.alang.dfvmd # restart, after an update
launchctl bootout gui/$(id -u)/org.alang.dfvmd      # stop and unload
```

For a machine where nobody logs in, put the file into
`/Library/LaunchDaemons/` (owned by root, mode 644), add the keys
`UserName` (a user of its own) and use `system` instead of `gui/$(id -u)`
with `sudo`. The log grows without end; rotate it with `newsyslog`
(`/etc/newsyslog.d/`). The file above passes `plutil -lint`; it was not
loaded for this guide.

### Linux: systemd

As a system service with a user of its own. On the server:

```bash
sudo useradd --system --home-dir /var/lib/dfvmd --shell /usr/sbin/nologin dfvmd
sudo install -d /opt/alang/bin
sudo install -m 755 ~/.alang/bin/dfvmd ~/.alang/bin/dfvm-as /opt/alang/bin/
```

`/etc/systemd/system/dfvmd.service`:

```ini
[Unit]
Description=dfvmd, the daemon that runs DFVM programs
Wants=network-online.target
After=network-online.target

[Service]
User=dfvmd
Group=dfvmd
StateDirectory=dfvmd
StateDirectoryMode=0700
ExecStart=/opt/alang/bin/dfvmd --dir /var/lib/dfvmd --host 127.0.0.1
Restart=on-failure
RestartSec=2
# fences around what the programs of the daemon may do
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
ReadWritePaths=/var/lib/dfvmd

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now dfvmd
journalctl -u dfvmd -f                       # the log
sudo cat /var/lib/dfvmd/token                # the token
sudo systemctl restart dfvmd                 # after an update
```

`systemctl stop` ends the daemon and every run with it (the runs are in
its control group). The lines under "fences" keep the programs from
writing anywhere but `/var/lib/dfvmd`; remove them if your programs must
write elsewhere. As a user service instead, put the file without `User`,
`Group` and the fences into `~/.config/systemd/user/`, with
`--dir %h/.dfvmd`, and use `systemctl --user` (and `loginctl
enable-linger` to keep it running after you log out). A user service gets
no fences: the systemd of a user may leave them out without a word.

Checked for this guide on Ubuntu 26.04 (x86-64, systemd 259): the unit
passes `systemd-analyze verify`, and the daemon, built on the Mac with
`--target=linux --x86-64`, ran as a unit of `systemd-run --user`,
answered `/v1`, ran a program, wrote its log to the journal and ended
with `systemctl stop`. The system service with its own user (and so the
fences) was not tried, for want of root on that machine.

### FreeBSD: rc.d

`/usr/local/etc/rc.d/dfvmd`, mode 755:

```sh
#!/bin/sh
# PROVIDE: dfvmd
# REQUIRE: LOGIN NETWORKING
# KEYWORD: shutdown

. /etc/rc.subr

name=dfvmd
rcvar=dfvmd_enable
load_rc_config $name

: ${dfvmd_enable:="NO"}
: ${dfvmd_user:="dfvmd"}
: ${dfvmd_dir:="/var/db/dfvmd"}
: ${dfvmd_args:="--host 127.0.0.1"}

pidfile="/var/run/${name}.pid"
procname="/usr/local/alang/bin/dfvmd"
command="/usr/sbin/daemon"
command_args="-p ${pidfile} -T ${name} -u ${dfvmd_user} ${procname} --dir ${dfvmd_dir} ${dfvmd_args}"
start_precmd="dfvmd_prestart"

dfvmd_prestart()
{
    install -d -o ${dfvmd_user} -m 700 ${dfvmd_dir}
}

run_rc_command "$1"
```

```bash
pw useradd dfvmd -d /var/db/dfvmd -s /usr/sbin/nologin -c "dfvmd"
sysrc dfvmd_enable=YES
service dfvmd start          # the log goes to syslog, /var/log/messages
```

The options are in `dfvmd_args`, not `dfvmd_flags` (rc.subr would give
those to `daemon(8)`). This script follows the manuals of `rc.subr(8)` and
`daemon(8)` and was not run, and `dfvmd` itself has not run on FreeBSD
yet (the compiler, the assembler and `lib/fuse.al` have, in QEMU).

## dfvmd: when something fails

| Message | Meaning |
|---|---|
| `dfvmd: cannot listen on http://...` | another program has the port, or the address is not one of this machine |
| `there is no HOME; say --dir` | a service without `HOME`: give `--dir` |
| `cannot read the assembler (--dfvm-as): PATH` | `dfvm-as` is not next to `dfvmd`; copy both, or give `--dfvm-as` |
| `cannot read the assembler (--dfvm-as)` with the current folder in it | `dfvmd` was started by its name through `PATH`: start it by its path |
| 401 `the request needs the header Authorization: Bearer TOKEN` | no token or a wrong one |
| 403 `this client address may not come in` | `--allow`/`--deny` refuse the client |
| 400 `the assembler refused the program` | `messages` has the lines of the assembler, such as `program:1: error: unknown instruction: garbage` |
| 404 `no such program` on a run | the daemon does not have the program (it was deleted, or the assembler is another one): send the text again |
| 503 | `--runs` programs run already |
| `{"signal":14,"reason":"time"}` | the run took longer than `--seconds` or `?seconds=` |
| `no daemon of this version` | the other daemon of a graph is older; update all daemons of a graph together |
| `http://... has another token` | the line of `DIR/hosts` (or the request) has a wrong token for that daemon |
| `no host of this group is left` | every host of a group is lost or could not be reached |
| `{"standby":null,"lost":...}` | no daemon of `"standby"` follows the graph just now, and why; the hub asks again |
| `this host started again and did not do the same as before` | a node outside a group depends on the time, on chance or on a file: see [distributed](distributed.md#a-graph-that-outlives-its-daemon) |
| 409 `this daemon does not have the line that comes next` | this is not the standby of the last moment: ask the hub, or the daemon of the last line `standby` |
| `hosts: not an address like http://192.0.2.1:3386` | a host name or `https://` in a graph request or in `hosts` |

`bash dfvm/daemon/tests/run.sh` tests the daemon, also with two daemons, a
page (with `deno`) and hosts that are lost. `dfvm/daemon/DAEMON.md` is the
full description of the daemon, its requests and its graphs.
