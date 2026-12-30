# The alang developer guide

A guide and manual for people and coding agents who write programs in
alang outside this repository: how to install the tools, what the
language does as it is built today, the libraries, the targets (macOS,
Linux, FreeBSD, the web, iOS, C) and the daemon `dfvmd`. Where the design
documents and the compiler differ, the guide follows the compiler; every
program in it is compiled and run by `check_samples.py`.

## Reading order

1. [Quick start](quickstart.md): from a clone to a program, a map and
   methods, a crash report, a proved contract, a project with its tests
   and a graph of your own in about fifteen minutes, then a language
   model on your Mac. A person new to alang starts here.
2. [Quick reference](quickref.md): the language and the tools on one
   page. An agent loads this first.
3. [Install and configure](install.md): the toolchain into `~/.alang`, and
   `dfvmd` (tokens, listening, other daemons and groups, an overlay
   network with certificates and its control plane, TLS for pages,
   launchd, systemd and rc.d).
4. [Build and run](build-and-run.md): the compiler and the assembler,
   every target, the layout of a project, arguments and input.
5. [The language](language.md): every construct, with what it does and
   what it does not: `format`, generic functions and types, patterns with
   `if let` and `let else`, methods, `Option` and `Result` of the prelude,
   constants, contracts and their proofs, secrets and time.
6. [Pitfalls](pitfalls.md): what compiles and does the wrong thing.

Then, as the work needs it:

| Chapter | |
|---|---|
| [Concurrency](concurrency.md) | coroutines, channels, `select` with `after`, the scheduler, sockets in coroutines and waits that end at a time, threads, `par_for`, graphs: ports, loops with `delay` and `scan`, graphs that repeat, `spawn`, joins, windows and time, edges that drop, copies in order and by key with a state, failures, checkpoints from which a graph goes on after a crash |
| [Builtins](builtins.md) | the names a program uses (`str_len`, `chan_send`, `lib/os.al`, ...), and every `__` builtin under them: memory, strings, files, sockets, time, channels, threads, system calls by name |
| [Libraries](libraries.md) | `lib/`: files, strings, clocks, buffers, a line editor for the terminal, lists, maps and sets, JSON, TCP, UDP, HTTP and WebSocket servers, the HTTP client, mail (SMTP and IMAP clients and servers, mailboxes on the disk, MIME, SPF, DKIM, DMARC), directories (LDAP), QUIC, agents and bots, an agent that reads mail, processes, file systems in user space (FUSE), hashes, passwords (Argon2id), one-time passwords (TOTP, HOTP), passkeys (WebAuthn), CBOR, encryption, TLS 1.3, pairings and BBS signatures, zero-knowledge proofs, the store of objects named by their hash, pages, iOS, the time of a place, language models on the CPU, on Apple's GPU and on NVIDIA's GPUs, from safetensors or GGUF files, with long contexts (`lib/llm`), arrays and kernels on Apple's GPU (MLX, Metal), memory and kernels on NVIDIA's GPUs (CUDA) |
| [Kernels](kernels.md) | vector builtins (also the 4-bit and 6-bit blocks of GGUF files), `kernel fn`, fast loops, kernels on every core |
| [Web, iOS and C](hosts.md) | `extern fn`/`export fn`, pages with `lib/web.al` and without a script of their own (`web/start.js`, `web/alang-web.sh`), a program in a worker that waits (`lib/web_worker.al`), the service worker, JavaScript, iOS apps (conversations, the Keychain, the camera, pictures, video, the position, maps), passkeys on a page and in an app, TestFlight and the App Store, C on macOS |
| [Distributed graphs](distributed.md) | graphs over daemons and pages, `dfvmd` from programs and JavaScript, the hosts that fit a node (`needs`), checkpoints over several daemons, files and the store on the machine that starts the graph, `memo` on other hosts |
| [Debugging and testing](debugging.md) | messages, slice checks, the reports of crashes and lldb, the DFVM text, the graph viewer, `--graph-stats`, `--graph-record` and `--graph-replay`, timing, `test fn` and `parser --test` |
| [Examples](../../examples/README.md) | the map of `examples/`: small programs of the language by topic (`examples/lang/`), language models, and the apps |
| [Language models](../../examples/llm/README.md) | `llm`, a program of `lib/llm` for every family of models it knows, on the CPU, on Apple's GPU or on an NVIDIA GPU, from safetensors or a GGUF file: build, models and their memory, the chat, the server, the options |
| [Network examples](../../examples/net/README.md) | servers and clients of UDP, QUIC, SMTP and HTTP, and a notes server with a page and an iOS app |
| [Mail examples](../../examples/mail/README.md) | a small mail system: SMTP, IMAP and LDAP servers and their clients, over Maildirs |
| [Agents and bots](../../examples/agent/README.md) | programs with a language model: one question, an assistant with tools on the terminal, a bot with a chat page, two agents as a graph |
| [A mail agent](../../examples/mailagent/README.md) | an agent that reads a mailbox over IMAP, writes a summary of every mail with a model on this machine or elsewhere, and keeps the list of what the mail asks of its reader |
| [NVIDIA's GPUs](../../examples/cuda/README.md) | `lib/cuda.al` on Linux: what the GPU is and how fast its memory goes, with a kernel of PTX written in the program |
| [The store in a graph](../../examples/store/README.md) | a graph whose nodes read and write the store of objects: a picture whose rows are rendered once, however often the program runs (`memo`) |

The references behind the guide, in this repository: `SYNTAX.md` (the
grammar), `dfvm/ASSEMBLY.md` (DFVM, the assembler, the targets),
`dfvm/daemon/DAEMON.md` (the daemon and the page),
`tools/graphview/README.md` (the graph viewer), `tools/README.md` (the
graph viewer and `alang-verify`), [`lib/README.md`](../../lib/README.md)
(the map of the libraries).

## The guide as HTML pages

For reading in a browser, `make_html.py` writes the guide and the manual
(`SYNTAX.md`, `dfvm/ASSEMBLY.md`, `dfvm/daemon/DAEMON.md`, the tools)
as HTML pages, with a menu of all of them, the headings of each page, a
search through every page and a button that copies a sample:

```bash
python3 docs/guide/make_html.py          # docs/guide/html/index.html (not in git)
python3 docs/guide/make_html.py OUT      # into another folder
```

`install.sh` writes them into `~/.alang/doc`: open
`~/.alang/doc/index.html`. They need no server and nothing from the
network, and Python alone writes them. A link to a file of the repository
that is no page goes to the file, relative to the pages, or under a URL
with `--source-url https://github.com/OWNER/alang/blob/master/`.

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
as a new project gets it, and runs its `tests/run.sh`, and writes the HTML
pages with `make_html.py --check`, which fails when a link goes to a page,
a heading or a file that is not there. An HTML comment before a block says how to check it:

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

The guide was first written against commit `e1b60b1` (2026-12-17) and
brought up to `2394b010` (2026-12-30); its samples pass there on macOS
(arm64).
