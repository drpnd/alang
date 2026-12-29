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
ones are left out. The compiler does the same by itself with
`parser --verify PROG.al OUT.dfasm`; `alang-verify PROG.al` stays for the
list of every claim. See `SYNTAX.md`, "Proofs".

The graph viewer shows the contracts of each function with what the
prover says of them (`graphview.sh --verify`), the functions that hold
secrets, and the nodes and edges of a graph that may wait for ever
(`docs/guide/debugging.md`, "Contracts, proofs, secrets and waiting
graphs").

## The relay of file systems on macOS (fuse)

`tools/fuse/build.sh [OUT]` builds `alang-fuse-relay` (into
`~/.alang/bin` unless OUT says otherwise; `docs/guide/install.sh` does
it too): the small program in C by which a file system of `lib/fuse.al`
mounts on macOS, with macFUSE or FUSE-T. It mounts with their libfuse
and passes each request over a socket to the program of alang, in the
layout of Linux's FUSE. Linux and FreeBSD need no relay. See
`docs/guide/libraries.md`, "File systems in user space (FUSE)", and
[examples/fuse](../examples/fuse/README.md).

## Programs on Apple's GPU (mlx)

`tools/mlx/build.sh PROG.al OUT` builds a program that imports
`lib/mlx.al`: it compiles it for the C library (`dfvm-as --object
--libc`) and links it with `tools/mlx/alang_mlx.cpp`, the bridge to
MLX's arrays and kernels of Metal, and MLX's `libmlx.dylib`.
`tools/mlx/install.sh [PREFIX]` builds MLX from its source into
`~/.alang/mlx` (or `PREFIX`), where `build.sh` finds it, as it finds
Homebrew's and MacPorts' `mlx` and `MLX_PREFIX`: no Python, to build
or to run. See `docs/guide/libraries.md`,
"Apple's GPU: MLX and Metal", and [examples/mlx](../examples/mlx/README.md).

## Programs on NVIDIA's GPUs (cuda)

`tools/cuda/build.sh [OUT]` builds `alang-cuda-relay` into
`$ALANG_HOME/bin` (else `~/.alang/bin`, or `OUT`) with `cc`: the relay
that makes the calls of CUDA's driver for a program of `lib/cuda.al`,
which has no C library. It loads `libcuda.so.1` when it runs, so it
needs no part of the CUDA toolkit; the programs are built by
`dfvm-as --exec` as any other. See `docs/guide/libraries.md`, "NVIDIA's
GPUs: CUDA", and [examples/cuda](../examples/cuda/README.md).

dfv (the IR of the C bootstrap as a graph) and aldb (a debugger on top of
the C bootstrap) went with the bootstrap; they are at the tag
c-bootstrap.
