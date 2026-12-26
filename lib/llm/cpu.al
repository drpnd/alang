// The LLM library (lib/llm): the CPU engine as the backend.  A program
// imports the library (llm.al), this file and a template (turns.al), and
// defines be_name:
//
//   import "lib/llm/llm.al"
//   import "lib/llm/cpu.al"
//   import "lib/llm/turns.al"
//
//   fn be_name() (r: string) {
//       mut r = "my_llm"
//   }
//
// engine.al describes the engine and its options.  cpu_mlx.al in place
// of this file adds the engine on Apple's GPU (mlx_engine.al), which
// --backend mlx chooses.

import "lib/llm/cpu_engine.al"

fn be_start(model: i64, lrows: i64, t0: i64) (r: i64) {
    mut r = cpu_start(model, lrows, t0)
}

fn be_forward(toks: [i64], pos: i64, lf: i64) (r: i64) {
    mut r = cpu_forward(toks, pos, lf)
}

fn be_option(a: i64, v: i64) (r: i64) {
    mut r = cpu_option(a, v)
}

fn be_usage() (r: string) {
    mut r = cpu_usage()
}
