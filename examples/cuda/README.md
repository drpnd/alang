# cuda: an NVIDIA GPU from alang

Programs of [`lib/cuda.al`](../../lib/cuda.al), which gives a program on
Linux an NVIDIA GPU: its memory, modules of PTX (the GPU's assembly,
which the driver compiles for the GPU it has) and their kernels,
launches in batches, and the GPU's events. A program of alang has no C
library, so a small relay of C makes the calls of CUDA's driver for it
(`tools/cuda/alang-cuda-relay.c`); `tools/cuda/build.sh` builds it with
`cc` once, without the CUDA toolkit.

| Program | What |
|---|---|
| `bandwidth.al` | what the GPU is, and how fast its memory goes: a kernel of PTX written in the program (y = 2 x) and the GPU's copy, timed by its events, and the values checked |

```bash
bash tools/cuda/build.sh                          # once: ~/.alang/bin/alang-cuda-relay
parser examples/cuda/bandwidth.al /tmp/bw.dfasm && dfvm-as /tmp/bw.dfasm /tmp/bw --exec
/tmp/bw                                           # 256 MiB; /tmp/bw 1024 for 1 GiB
```

On an RTX PRO 6000 (Blackwell Server Edition, 96 GB):

```text
NVIDIA RTX PRO 6000 Blackwell Server Edition: 95 GiB, compute capability 12.0, 188 SMs, memory of 512 bits (1597 GB/s by its clock)
```

The language models of [`lib/llm`](../../lib/llm/README.md) run on such
a GPU with `--backend cuda`: their kernels are CUDA C
(`lib/llm/cuda_kernels.cu`), which `lib/llm/cuda_embed.sh` turns into
PTX with `nvcc` once, so that the program needs no CUDA toolkit either.

## Tests

```bash
bash examples/cuda/tests/run.sh
```

runs `lib/tests/cuda_test.al` (the relay, memory to the GPU and back,
kernels with every kind of parameter, the order of launches and copies,
events, failures and their reasons), `lib/llm/tests/cuda_check.al`
(the kernels of `lib/llm` against the CPU's kernels, bit for bit) and
`bandwidth.al`. Elsewhere than on Linux with NVIDIA's driver it says so
and passes. `selfhost/tests/run_all.sh cuda` runs it.
