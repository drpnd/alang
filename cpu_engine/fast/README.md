# gemma4_fast: Gemma 4 on every core of the CPU, in alang

`gemma4_fast.al` runs Gemma 4 E2B and E4B from their `model.safetensors`
files. It is built by the self-hosting compiler and the DFVM assembler
alone (`--exec`: no C compiler, linker or library), and it computes the
same forward pass as the first engine in `cpu_engine/` (`alang_forward.al`,
built by the C bootstrap and linked with libm), with the same tokens.

```
bash cpu_engine/fast/build.sh /tmp/gemma4_fast
/tmp/gemma4_fast ~/.cache/huggingface/hub/models--google--gemma-4-E4B/snapshots/*/model.safetensors --tokens 32
```

The last line of the output is the tokens that follow the prompt; the
size of the model, the time to start and the speed go to the standard
error. Options: `--tokens N`, `--prompt T,T,...` (token numbers),
`--workers W`, `--block-kib K`, `--max-pos P`, `--shared S`, `--trace`
(see the top of `gemma4_fast.al`).

## Why it is fast

Producing one token reads every weight once: 9.3 GB for E4B and 4.6 GB
for E2B in bf16. The speed is how fast the memory delivers them, so the
program is built around that:

- **The file is mapped, not read.** `__os_map_file` (DFVM builtin 74)
  maps all of `model.safetensors`; the weights are used as bf16 where
  they lie. The first engine read every layer from the file for every
  token, and every row of the output layer with a call of its own.
- **One kernel per matrix block.** `__vec_matvec_bf16_f32` (builtin 115)
  multiplies a block of bf16 rows with an f32 vector in NEON, SSE2 or
  AVX2 code. GELU, tanh, exp, norms, rotations, softmax and the sums of
  the attention are kernels too (`dfvm/ASSEMBLY.md`, "Vector kernels"),
  so no alang loop runs over the elements of a vector.
- **All cores, fast and slow.** Every matrix (q, k and v together; gate
  and up together, with GELU and the product done by the worker that
  computed the block) is cut into blocks of rows. `__par_for` starts one
  part per worker, and each part takes the next block from a counter
  (`__atomic_add`) until none is left, so the efficiency cores of a Mac
  take fewer blocks instead of holding up the rest. The workers spin a
  little between matrices instead of sleeping (`par_for` in
  `dfvm/ASSEMBLY.md`).

A row is always summed in the same order, whichever worker takes it, so
the output does not depend on the number of workers.

## Checks

- `test_mock.sh`: `mock_model.py` writes small files with the tensors of
  Gemma 4; the tokens must equal those of `reference.py` (the same steps
  in numpy) at every position, with 1 and 4 workers. The first engine
  gives the same tokens on these files.
- `test_e2e.sh`: the real E2B and E4B files; the tokens must be those of
  `cpu_engine/test_e2e.sh` ("9079 236761 108" and "496 3207 600").
  `GEMMA_BENCH=32 GEMMA_WORKERS="6 12 18"` also measures the speed.
