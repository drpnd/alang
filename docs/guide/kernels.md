# Vector kernels and fast loops

A function in alang keeps its values in registers: the locals it uses
most and the values of an expression (`--registers` in
[build and run](build-and-run.md#the-assembler)). Beyond that the
assembler has no optimizer: it writes what the program says, one
operation after the other, a number at a time. Arithmetic on many
numbers gets its speed three ways, which combine:

| Way | What | Where |
|---|---|---|
| vector builtins (`__vec_*`) | ready loops over f32 vectors in memory: dot products, sums, matrix times vector, exp, GELU, 8-bit weights | [below](#vector-builtins) |
| kernel functions (`kernel fn`) | your own loops, with vectors of 8 floats, more locals in registers and loops without checks | [below](#kernel-functions) |
| threads (`par_for`) | the same loop on every core | [concurrency](concurrency.md#threads-and-atomic-memory) |

The vector builtins are machine code only: the interpreter does not run
them, and for the web (`--target=web`) they are errors of the
assembler. Kernel functions are machine code or WebAssembly: on the web
their vectors are those of WebAssembly (SIMD128), two for each vector of
8, with the same bits. On the web `par_for` runs its parts one after
the other on its one thread. The results are the same
bits on every processor (NEON on aarch64, SSE2 and AVX2 on x86-64),
except for the sign and payload of a NaN.

Contents: [Vector builtins](#vector-builtins) ·
[Kernel functions](#kernel-functions) · [Fast loops](#fast-loops) ·
[Kernels on all cores](#kernels-on-all-cores) ·
[x86-64 and the options](#x86-64-and-the-options) ·
[Examples to read](#examples-to-read)

## Vector builtins

A vector is the address of its first f32 and a count `n` (for a slice
`v: [f32]`, `v.ptr` and `v.len`). An address needs no alignment.

| Call | Result |
|---|---|
| `__vec_dot_f32(a, b, n)` | the sum of `a[i] * b[i]`, a float |
| `__vec_dot_bf16_f32(w, x, n)` | the same with bf16 weights `w` |
| `__vec_sum_f32(a, n)`, `__vec_sumsq_f32(a, n)` | the sum, the sum of squares |
| `__vec_max_f32(a, n)`, `__vec_argmax_f32(a, n)` | the largest element; its lowest index |
| `__vec_add_f32(d, a, b, n)`, `__vec_sub_f32`, `__vec_mul_f32` | `d[i] = a[i] op b[i]` |
| `__vec_scale_f32(d, a, s, n)` | `d[i] = a[i] * s` |
| `__vec_axpy_f32(y, s, x, n)` | `y[i] = y[i] + s * x[i]` |
| `__vec_sqrt_f32(d, a, n)`, `__vec_exp_f32`, `__vec_tanh_f32`, `__vec_gelu_tanh_f32` | element by element |
| `__vec_fill_f32(d, s, n)` | `d[i] = s` |
| `__vec_bf16_to_f32(d, src, n)` | bf16 to f32 |
| `__vec_matvec_bf16_f32(d, w, x, rows, cols)` | a bf16 matrix (rows one after the other) times `x` |
| `__vec_f32_to_q8(d, a, n)`, `__vec_bf16_to_q8(d, src, n)` | to 8-bit vectors: a scale per 32 values, then the bytes |
| `__vec_matvec_q8(d, w, x, rows, cols)` | a q8 matrix times a q8 vector |
| `sqrt(x)` | the square root of a float |

A destination may be a source (`__vec_add_f32(y, y, x, n)`); other
overlaps give results that depend on the processor. The order in which a
sum is added up is fixed (32 partial sums, folded in halves), so it is not
the sum of a loop in alang, which adds doubles one by one.
`dfvm/ASSEMBLY.md`, "Vector kernels", defines every result to the bit.

## Kernel functions

A `kernel fn` is a function that may compute with vectors of 256 bits.
It is called like any function.

<!-- check: run -->
```alang
kernel fn dot(a: [f32], b: [f32]) (r: f32)
{
    let acc: f32x8 = 0.0
    let i: i64 = 0
    while i + 8 <= a.len && i + 8 <= b.len {
        mut acc = acc + load(f32x8, a, i) * load(f32x8, b, i)
        mut i = i + 8
    }
    let s: f32 = sum(acc)
    while i < a.len && i < b.len {
        mut s = s + a[i] * b[i]
        mut i = i + 1
    }
    mut r = s
}

// y = y * k, eight at a time
kernel fn scale(y: [f32], k: f32) (r: i64)
{
    let kv: f32x8 = f32x8(k)
    let i: i64 = 0
    while i + 8 <= y.len {
        store(y, i, load(f32x8, y, i) * kv)
        mut i = i + 8
    }
    while i < y.len {
        mut y[i] = y[i] * k
        mut i = i + 1
    }
    mut r = 0
}

fn main() (r: i64) {
    let a: [f32] = make([f32], 20)
    let b: [f32] = make([f32], 20)
    for i in 0..20 {
        mut a[i] = i
        mut b[i] = 1
    }
    println(dot(a, b))
    let e: i64 = scale(a, 2.5)
    println(dot(a, b))
    // the builtins on the same memory
    println(__vec_dot_f32(a.ptr, b.ptr, 20))
    println(__vec_max_f32(a.ptr, 20))
    println(__vec_argmax_f32(a.ptr, 20))
    println(sqrt(2))
    mut r = 0
}
```

```output
190.0
475.0
475.0
47.5
19
1.4142135623730951
```

Rules (the compiler reports a break of them):

- A kernel function is a leaf: it calls no function (`error: a kernel fn
  calls no function: NAME`), allocates, prints and yields nothing. It may
  use `+ - * /`, comparisons, `if`, `while`, slices of its parameters and
  the operations below.
- Parameters and the result are numbers, floats or slices; vector types
  are for its locals only.
- An expression holds at most 3 vectors and 6 numbers at a time: give a
  part of a deeper one a name.
- It is machine code only (not `--dfvm`, not the interpreter).

| Type | Lanes |
|---|---|
| `f32x8` | 8 `f32` |
| `i32x8` | 8 whole numbers of 32 bits |
| `i8x32` | 32 signed bytes |
| `i16x16` | 16 of 16 bits (no operations yet) |

| Operation | Gives |
|---|---|
| `a + b`, `a - b`, `a * b`, `a / b` | `f32x8`, lane by lane (a number on one side is in every lane); no fused multiply-add |
| `a + b`, `a - b`, `a ^ b`, `rotl(a, K)` | `i32x8`, in 32 bits |
| `load(f32x8, s, i)`, `load(i32x8, s, i)`, `load(i8x32, s, i)` | lanes from `s[i]` on (`[f32]` or `[bf16]`, `[i32]` or `[u32]`, `[i8]`) |
| `store(s, i, v)` | `v` into `s[i]` on |
| `min`, `max`, `sqrt` | `f32x8`, lane by lane |
| `sum(a)`, `hmax(a)` | the lanes added (or the largest) in halves: a number |
| `dot4(a, b)` | two `i8x32` to the `i32x8` of sums of 4 products |
| `hadd(a, b)` | two `i32x8`, lanes added in pairs |
| `f32x8(v)`, `i32x8(v)` | convert lanes, or a number into every lane |

`load` and `store` check their index as `s[i]` does, except inside
`while i + C <= s.len` when the lanes fit into `C`, as in `dot` above.

## Fast loops

A `while` loop of a kernel function becomes a counted loop, with moving
pointers and no checks, when

- its condition is only `V + C <= LIMIT` (or `<`, `>=`, `>`) joined by
  `&&`, with `V` an `i64` local that grows by a power of two each turn,
  `C` a constant and `LIMIT` a local or the length of a slice; and
- its body is only vector operations, `load` and `store`, with whole
  numbers that are sums of locals times constants (no `if`, no `sum`, no
  single-number load or store).

`--loops` makes the assembler say what became of each loop:

```bash
dfvm-as prog.dfasm prog --exec --loops
```

```
prog.dfasm:15: counted loop, one turn at a time
prog.dfasm:57: loop as written: an instruction of the body
```

The first loop of `dot` and of `scale` is counted; their second loops (one
float at a time, for the rest) are not, and need not be.

`--pipeline=0|1|2` picks how such loops are written: as written, counted
(the default), or counted with turns that overlap (software pipelining).
On an M5 Max and an AMD Zen 3, `1` is what helps; `2` is for small
in-order processors. The results are the same bits in every mode.

## Kernels on all cores

`par_for(n, f, ctx)` splits `0..n` over the cores; `f` may be a closure
that captures slices. Each part calls the kernel on its rows:

<!-- check: run -->
```alang
kernel fn dot(a: [f32], b: [f32]) (r: f32)
{
    let acc: f32x8 = 0.0
    let i: i64 = 0
    while i + 8 <= a.len && i + 8 <= b.len {
        mut acc = acc + load(f32x8, a, i) * load(f32x8, b, i)
        mut i = i + 8
    }
    let s: f32 = sum(acc)
    while i < a.len && i < b.len {
        mut s = s + a[i] * b[i]
        mut i = i + 1
    }
    mut r = s
}

// out[r] = row r of w (rows x cols) times x, the rows split over the cores
fn matvec(out: [f32], w: [f32], x: [f32], rows: i64, cols: i64) (r: i64) {
    let part = |start: i64, end: i64, ctx: i64| {
        for row in start..end {
            mut out[row] = dot(w[row * cols..row * cols + cols], x)
        }
    }
    mut r = par_for(rows, part, 0)
}

fn main() (r: i64) {
    let rows: i64 = 1000
    let cols: i64 = 256
    let w: [f32] = make([f32], rows * cols)
    let x: [f32] = make([f32], cols)
    let out: [f32] = make([f32], rows)
    for i in 0..rows * cols {
        mut w[i] = i % 7
    }
    for j in 0..cols {
        mut x[j] = 1
    }
    let e: i64 = matvec(out, w, x, rows, cols)
    println(out[0])
    println(out[999])
    println(__vec_sum_f32(out.ptr, rows))
    mut r = 0
}
```

```output
762.0
765.0
767994.0
```

`par_for` costs a few microseconds per call, so it pays for work of
more than some tens of microseconds. Writes to `out` from different parts
must not overlap.

## x86-64 and the options

On x86-64 every kernel has an SSE2 and an AVX2 body; `--simd` chooses:

| Option | |
|---|---|
| `--simd=auto` (default) | both bodies; the program asks the processor once and takes AVX2 when it can |
| `--simd=sse2` | SSE2 only: runs on every x86-64 |
| `--simd=avx2` | AVX2 only: stops with an illegal instruction on a processor without it |

There is no AVX-512. On aarch64 the option changes nothing; `dot4` is
`sdot` for macOS and plain NEON for Linux and FreeBSD.

## Examples to read

- `lib/kernels.al`: the builtins `__vec_dot_f32`, `__vec_matvec_q8`
  and others written as kernel functions with the same bits, and
  `kmatmul_q8`/`kmatmul_bf16`, which multiply a matrix by several vectors
  at once. `examples/kernels_check.al` checks them against the builtins.
- `lib/llm/` (`team.al`, `attn.al`): language models on every core,
  built from these pieces ([libraries](libraries.md#language-models)).
- `lib/secure.al`: ChaCha20 with `i32x8` (`^`, `rotl`).
- `selfhost/tests/run_kernel_tests.sh`, `run_vec_tests.sh`: the tests.
