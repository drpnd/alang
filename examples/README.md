# Examples

Programs in alang, from a few lines to whole apps. `lang/` has the small
ones, a folder for each topic of the language; every other folder is one
program or a few that belong together, with a README of its own.

A program is built in two steps from the top of the repository, where
the paths of its imports start (`import "lib/json.al"`):

```
parser examples/lang/algorithms/fizzbuzz.al fizzbuzz.dfasm
dfvm-as fizzbuzz.dfasm fizzbuzz --exec
./fizzbuzz
```

The folders with a `build.sh` build their programs with it (it builds
the compiler and the assembler with the seed when `ALANG_COMPILER` and
`DFVM_AS` do not name them), and those with `tests/run.sh` check them
with it.

## lang/: the language, a small program for each thing

| Folder | |
|---|---|
| `basics/` | numbers and their operators, `if`, loops, `break` and `continue`, functions, globals, printing |
| `algorithms/` | small whole programs: factorial, Fibonacci, primes, GCD, Collatz, FizzBuzz, counting words, map, filter and reduce |
| `types/` | structs, enums and `match`, patterns, generics, closures, floats and whole numbers of every width, strings, `Result` and `?` |
| `memory/` | memory by hand: arrays, a linked list, a vector, regions and slabs |
| `concurrency/` | coroutines, channels, the scheduler, `select`, streams |
| `graphs/` | graphs of data flow: pipelines, ports, loops of edges, `spawn`, graphs in graphs, structs on the edges, graphs over TCP |
| `sockets/` | a TCP client and an echo server on the socket builtins |
| `routes/` | `route`, which calls a handler by what a value is: a firewall, a load balancer, a packet classifier |
| `modules/` | `import`; `stdlib.al`, an old collection written for the C bootstrap (prefer `lib/`), and the programs that use it |
| `compiler/` | cases that once found a bug of the compiler or the assembler: many locals, large constants, deep recursion, byte stores on a new page; `kernels_check.al`, every kernel of `lib/kernels.al` against its builtin |

`selfhost/tests/run_examples.sh` builds every one of them and runs it,
and compares its exit status and its output with
`selfhost/tests/examples.expect`, where each has its lines under its
path (`== lang/basics/arith 13`); a new program here needs them.
`run_cross_compile.sh` builds them for every system, `run_web_tests.sh`
runs them as WebAssembly, and `run_ios_tests.sh` in the iOS simulator.

## Programs with a folder of their own

| Folder | |
|---|---|
| [`llm/`](llm/README.md) | language models of `lib/llm`: `llm.al` for every family it knows, on the CPU, on Apple's GPU or on an NVIDIA GPU; [`llm/gemma4/`](llm/gemma4/README.md) has the programs for Gemma 4 alone: `cpu/` (`gemma4_fast`), `mlx/` (`gemma4_mlx`, its forward pass in C++ on MLX) and `plain/` (the first engine, in one file) |
| [`net/`](net/README.md) | servers and clients of UDP, QUIC, SMTP and HTTP, and a notes server with a page and an iOS app |
| [`mail/`](mail/README.md) | a small mail system: SMTP, IMAP and LDAP servers and their clients, over Maildirs |
| [`agent/`](agent/README.md) | programs with a language model: one question, an assistant with tools, a bot with a chat page, two agents as a graph |
| [`mailagent/`](mailagent/README.md) | an agent that reads a mailbox over IMAP, writes a summary of every mail with a language model and keeps the list of what the mail asks of its reader (`demo.sh` runs it on example mails) |
| [`passkey/`](passkey/README.md) | accounts that sign in with passkeys: a server of `lib/passkey.al`, a page and an iOS app |
| `web/` | apps in a page: the game of Life, and the notes of `net/` (`build.sh --app life` or `notes`) |
| `ios/` | iOS apps: Life, Gallery (every view of `lib/ios.al`) and Notes, with their Xcode project (`build.sh`) |
| `graph/` | the Mandelbrot set from two daemons and a page (`build.sh`) |
| `playground/` | an editor in a page that compiles alang and runs it, in the page or on a daemon (`build.sh`) |
| [`mlx/`](mlx/README.md) | `lib/mlx.al` on Apple's GPU: the product of matrices, a kernel of Metal, attention |
| [`cuda/`](cuda/README.md) | `lib/cuda.al` on an NVIDIA GPU: a kernel of PTX written in the program, the speed of the GPU's memory |
| [`store/`](store/README.md) | the store in a graph: a picture whose rows are rendered once (`memo`), and whose results get a name of the store (`sink("store:NAME")`) |
| [`fuse/`](fuse/README.md) | file systems in user space: `hellofs.al` and `memfs.al` |
| [`trie/`](trie/README.md) | Poptrie and Palmtrie, the tables of routers and packet filters, with lookups of many keys at once |
| [`zkp/`](zkp/README.md) | zero-knowledge proofs on the Ed25519 group: Schnorr, a range proof, 3-coloring, Bulletproofs |
| [`totp/`](totp/README.md) | one-time passwords (TOTP and HOTP): an authenticator on the command line, the server's side too, and the tables of RFC 4226 and RFC 6238 |
