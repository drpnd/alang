// The LLM library (lib/llm): three engines as the backend, the CPU engine
// (engine.al), the engine on Apple's GPU (mlx_engine.al) and the one on
// NVIDIA's GPUs (cuda_engine.al), one chosen by an option:
//
//   --backend cpu   the CPU engine (the default)
//   --backend mlx   the GPU, through MLX (macOS on Apple silicon)
//   --backend cuda  an NVIDIA GPU, through CUDA (Linux, with the driver
//                   and the relay of tools/cuda: lib/cuda.al)
//
// (--backend=cpu, --backend=mlx and --backend=cuda too.)  A program imports the library
// (llm.al), this file and a template, and defines be_name:
//
//   import "lib/llm/llm.al"
//   import "lib/llm/cpu_mlx.al"
//   import "lib/llm/gemma4_turns.al"
//
// and is built by tools/mlx/build.sh, which links MLX into it (on macOS
// with MLX: tools/mlx/install.sh), or with dfvm-as --exec --host-stubs,
// whose program has the CPU engine alone (Linux, FreeBSD; examples/
// llm/gemma4/cpu/build.sh chooses).  The options of both engines are
// taken whichever runs: --bf16 means the weights of the file in both.
// The engine of the GPU runs where host_has("mlx") (lib/host.al): so a
// node of a graph that runs the model needs no host with MLX (SYNTAX.md,
// "The hosts that a node needs"), and --backend mlx in a program without
// MLX says so at once.  The engine of CUDA needs nothing linked into the
// program: it runs where host_has("cuda"), a program built anywhere
// (dfvm-as --exec, from a Mac too) with the relay of tools/cuda on the
// machine, and a node of a graph that runs the model needs no NVIDIA GPU
// either.

import "lib/host.al"
import "lib/llm/cpu_engine.al"
import "lib/llm/mlx_engine.al"
import "lib/llm/cuda_engine.al"

const BACKEND_CPU = 0
const BACKEND_MLX = 1
const BACKEND_CUDA = 2

let g_backend: i64 = 0      // BACKEND_*: --backend

fn be_start(model: i64, lrows: i64, t0: i64) (r: i64) {
    if g_backend == BACKEND_MLX && host_has("mlx") {
        mut r = mlxe_start(model, lrows, t0)
    } else if g_backend == BACKEND_CUDA && host_has("cuda") {
        mut r = cudae_start(model, lrows, t0)
    } else {
        mut r = cpu_start(model, lrows, t0)
    }
}

fn be_forward(toks: [i64], pos: i64, lf: i64) (r: i64) {
    if g_backend == BACKEND_MLX && host_has("mlx") {
        mut r = mlxe_forward(toks, pos, lf)
    } else if g_backend == BACKEND_CUDA && host_has("cuda") {
        mut r = cudae_forward(toks, pos, lf)
    } else {
        mut r = cpu_forward(toks, pos, lf)
    }
}

// The engine named by the text at a: 1, or 0 when it is no engine.
fn be_choose(a: i64) (r: i64) {
    mut r = 1
    if arg_is(a, "cpu") == 1 {
        mut g_backend = BACKEND_CPU
    } else if arg_is(a, "mlx") == 1 {
        mut g_backend = BACKEND_MLX
        if !host_has("mlx") {
            mut r = fail("--backend mlx: this program has no MLX (tools/mlx/build.sh links it, on a Mac with Apple silicon)")
        }
    } else if arg_is(a, "cuda") == 1 {
        mut g_backend = BACKEND_CUDA
        if !host_has("cuda") {
            mut r = fail("--backend cuda: no NVIDIA GPU here (Linux with NVIDIA's driver, and alang-cuda-relay: tools/cuda/build.sh)")
        }
    } else {
        mut r = fail_about(a, ": no such backend (--backend cpu, mlx or cuda)")
    }
}

fn be_option(a: i64, v: i64) (r: i64) {
    if arg_is(a, "--backend") == 1 {
        if v == 0 {
            mut r = fail("--backend takes cpu, mlx or cuda")
        }
        mut r = be_choose(v)
        mut r = 2
    } else if arg_starts(a, "--backend=") == 1 {
        mut r = be_choose(a + 10)
        mut r = 1
    } else {
        mut r = cpu_option(a, v)
        if r == 0 {
            mut r = mlxe_option(a, v)
        }
        if r == 0 {
            mut r = cudae_option(a, v)
        }
    }
}

fn be_usage() (r: string) {
    mut r = " [--backend cpu|mlx|cuda] [--workers W] [--bf16] [--alang-kernels] [--block-kib K] [--shared S] [--cache bf16|f32] [--mlx-bits B] [--mlx-group G]"
}
