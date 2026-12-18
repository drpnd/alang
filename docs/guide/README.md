# The alang developer guide

A guide and manual for people and coding agents who write programs in
alang outside this repository: how to install the tools, what the
language does as it is built today, the libraries, the targets (macOS,
Linux, FreeBSD, the web, iOS, C) and the daemon `dfvmd`. Where the design
documents and the compiler differ, the guide follows the compiler; every
program in it is compiled and run by `check_samples.py`.

## Reading order

1. [Quick reference](quickref.md): the language and the tools on one
   page. An agent loads this first.
2. [Install and configure](install.md): the toolchain into `~/.alang`, and
   `dfvmd` (tokens, listening, other daemons and groups, TLS for pages,
   launchd, systemd and rc.d).
3. [Build and run](build-and-run.md): the compiler and the assembler,
   every target, the layout of a project, arguments and input.
4. [The language](language.md): every construct, with what it does and
   what it does not.
5. [Pitfalls](pitfalls.md): what compiles and does the wrong thing.

Then, as the work needs it:

| Chapter | |
|---|---|
| [Concurrency](concurrency.md) | coroutines, channels, the scheduler, sockets in coroutines, threads, `par_for`, graphs |
| [Builtins](builtins.md) | every `__` builtin: memory, strings, files, sockets, time, channels, threads |
| [Libraries](libraries.md) | `lib/`: buffers, JSON, TCP, HTTP and WebSocket servers, processes, hashes, encryption, pages, iOS |
| [Kernels](kernels.md) | vector builtins, `kernel fn`, fast loops, kernels on every core |
| [Web, iOS and C](hosts.md) | `extern fn`/`export fn`, pages with `lib/web.al`, JavaScript, iOS apps, C on macOS |
| [Distributed graphs](distributed.md) | graphs over daemons and pages, `dfvmd` from programs and JavaScript |
| [Debugging and testing](debugging.md) | messages, slice checks, crashes in lldb, the DFVM text, the graph viewer, timing, tests |

The references behind the guide, in this repository: `SYNTAX.md` (the
grammar), `dfvm/ASSEMBLY.md` (DFVM, the assembler, the targets),
`dfvm/daemon/DAEMON.md` (the daemon and the page),
`tools/graphview/README.md` (the graph viewer).

## Starting a new project

```bash
bash ~/projects/alang/docs/guide/install.sh        # once, and after each pull
. ~/.alang/env.sh                                  # add to ~/.zshrc
cp -R ~/projects/alang/docs/guide/template ~/projects/myapp
cd ~/projects/myapp && bash build.sh && bash tests/run.sh
```

[`template/`](template/README.md) is a small program with a build script,
tests and an `AGENTS.md` that sends a coding agent to this guide
(`$ALANG_HOME/docs/guide/quickref.md` first, then `pitfalls.md`). Keep
the project outside this repository; it uses the tools of `~/.alang` and
the libraries through a link `lib -> $ALANG_HOME/lib`.

## How the samples are checked

```bash
python3 docs/guide/check_samples.py               # every chapter
python3 docs/guide/check_samples.py docs/guide/kernels.md -v
```

It takes the tools from `ALANG_COMPILER` and `DFVM_AS` (or the `PATH`),
compiles each ```` ```alang ```` block from the top of the repository,
runs it, and compares what it prints with the ```` ```output ```` block
under it. Without files it also copies `template/` out of the repository,
as a new project gets it, and runs its `tests/run.sh`. An HTML comment before a block says how to check it:

```
<!-- check: MODE [args="A B"] [stdin="TEXT"] [env="K=V"] [exit=N] [file=NAME] [port=N] [get="/a /b"] [timeout=S] -->
```

| Mode | |
|---|---|
| `run` (default) | build with `--exec`, run, compare the output and the exit status |
| `compile` | build only |
| `lib` | a part of a program: built with an empty `main` |
| `error` | the compiler or the assembler must refuse it; the output lines must be in the messages |
| `web` | build with `--target=web`; run with `deno` when there is an output block |
| `ios` | assemble with `--object --target=ios-simulator` |
| `libc` | assemble with `--object --libc`, link with the next ```` ```c ```` block (macOS) |
| `serve` | start it, GET the paths from `port`, compare the bodies, stop it |
| `skip` | not checked |

Run it after every change of the compiler, the assembler or `lib/`: a
sample that fails is either a regression or a page to update. Shell
commands, configuration files and JavaScript in the guide are not checked
by it; each chapter says which of them were tried by hand.

The guide was written against commit `e1b60b1` (2026-12-17); its samples
pass there on macOS (arm64).
