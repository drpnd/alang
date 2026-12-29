// The LLM library (lib/llm): two engines as the backend, the CPU engine
// (engine.al) and the engine on Apple's GPU (mlx_engine.al), one chosen
// by an option:
//
//   --backend cpu   the CPU engine (the default)
//   --backend mlx   the GPU, through MLX (macOS on Apple silicon)
//
// (--backend=cpu and --backend=mlx too.)  A program imports the library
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
// MLX says so at once.

import "lib/host.al"
import "lib/llm/cpu_engine.al"
import "lib/llm/mlx_engine.al"

const BACKEND_CPU = 0
const BACKEND_MLX = 1

let g_backend: i64 = 0      // BACKEND_*: --backend

fn be_start(model: i64, lrows: i64, t0: i64) (r: i64) {
    if g_backend == BACKEND_MLX && host_has("mlx") {
        mut r = mlxe_start(model, lrows, t0)
    } else {
        mut r = cpu_start(model, lrows, t0)
    }
}

fn be_forward(toks: [i64], pos: i64, lf: i64) (r: i64) {
    if g_backend == BACKEND_MLX && host_has("mlx") {
        mut r = mlxe_forward(toks, pos, lf)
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
    } else {
        mut r = fail_about(a, ": no such backend (--backend cpu or mlx)")
    }
}

fn be_option(a: i64, v: i64) (r: i64) {
    if arg_is(a, "--backend") == 1 {
        if v == 0 {
            mut r = fail("--backend takes cpu or mlx")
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
    }
}

fn be_usage() (r: string) {
    mut r = " [--backend cpu|mlx] [--workers W] [--bf16] [--alang-kernels] [--block-kib K] [--shared S] [--cache bf16|f32] [--mlx-bits B] [--mlx-group G]"
}
