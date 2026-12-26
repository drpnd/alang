# Apple's GPU from alang: MLX and Metal

Programs of [`lib/mlx.al`](../../lib/mlx.al), the arrays of
[MLX](https://github.com/ml-explore/mlx) on the GPU of a Mac with Apple
silicon: operations on arrays that the GPU computes, and kernels of Metal
Shading Language that the program writes itself.
[The guide](../../docs/guide/libraries.md#apples-gpu-mlx-and-metal)
explains the library.

| File | What |
|---|---|
| `matmul.al` | the product of two matrices of N x N floats (2048), its speed, rows of it against alang on the CPU; then with TF32 where the GPU has neural accelerators |
| `mandelbrot.al` | a kernel of Metal in a string of the program: the Mandelbrot set as a picture (`mandelbrot.pgm`), and the same set computed by alang on the CPU to compare |
| `attention.al` | the attention of a transformer (`softmax(q kᵀ / √d + mask) v` for 8 heads) with the operations of the library, against alang on the CPU |
| `tests/run.sh` | the tests: `lib/tests/mlx_test.al` (and `mlx_check.py`, every operation against NumPy) and the three examples |

## What it needs

- A Mac with Apple silicon and the Command Line Tools (`clang++`).
- MLX's C++ library: `bash tools/mlx/install.sh` builds it from its
  source into `~/.alang/mlx` (it needs `cmake` and the compiler of
  Metal); `brew install mlx` and `sudo port install mlx` give it too, and
  `MLX_PREFIX` names any other folder with `include/mlx/mlx.h` and
  `lib/libmlx.dylib`. No Python is needed, to build or to run. MLX 0.29,
  0.32 and 0.33 were tried. The tests need Python with NumPy.

## Build and run

```bash
bash tools/mlx/install.sh            # once: MLX into ~/.alang/mlx
bash tools/mlx/build.sh examples/mlx/matmul.al /tmp/matmul
/tmp/matmul                          # N 2048, 10 times
/tmp/matmul 4096 5
```

`tools/mlx/build.sh PROGRAM.al OUT` compiles the program with the
self-hosting compiler, assembles it as an object file that calls the C
library (`dfvm-as --object --libc`: the `extern fn` of `lib/mlx.al` are
functions of C), and links it with `tools/mlx/alang_mlx.cpp` and
`libmlx`. A program that imports `lib/mlx.al` is built this way only:
`dfvm-as --exec` has no C library to link.

On an M5 Max with MLX 0.32.5 (`matmul 2048`): 6.4 TFLOP/s in f32, rows
right to 17 millionths; 25.8 TFLOP/s with TF32, right to about 1.3%.
`mandelbrot`: 1200 x 800 pixels in 60 ms on the GPU with the compile of
the kernel, 1.4 s in alang on one core of the CPU, and the two agree on
99.7% of the pixels (the GPU fuses a multiplication and an addition,
which points at the edge of the set feel). `attention` with 8 heads of
256 positions: under a millisecond on the GPU, 120 ms on the CPU, the
same to a millionth.

## How a kernel of Metal is written

```alang
const KERNEL = "
    uint i = thread_position_in_grid.x;
    out[i] = a[i] * a[i] + b[i];
"
let k = mlx_kernel("square_add", ["a", "b"], ["out"], KERNEL, "")
let out = k.run([a, b], [64], MLX_F32, [64, 1, 1], [32, 1, 1], "")
```

The body is that of a function of Metal whose parameters MLX makes from
the names of the inputs and outputs (`a`, `b`, `out` as pointers to their
elements, and `a_shape`, `a_strides`, `a_ndim` when the body uses them),
as `mx.fast.metal_kernel` of MLX does; the attributes of Metal
(`thread_position_in_grid`, ...) are there when the body names them.
`run` takes the shape and type of the output, the threads of the grid and
of a group, and template arguments such as `"T=f32,N=4"`; `run_many`
gives several outputs. A kernel is compiled when it first runs, and a
mistake in it is the reason of the failure (`mlx_error()`).

## Tests

```bash
bash examples/mlx/tests/run.sh
```

`lib/tests/mlx_test.al` writes its inputs and 84 results of
operations as files of NumPy, which `lib/tests/mlx_check.py` computes
again with NumPy in f64 (85 checks); it checks itself what NumPy cannot
see (130 checks, 132 with an MLX that has TF32): the handles and marks, failures and their reasons,
three kernels of Metal (with a template, two outputs, a header, and one
that does not compile), the CPU of MLX against its GPU, TF32. The three
examples check themselves against alang on the CPU.
