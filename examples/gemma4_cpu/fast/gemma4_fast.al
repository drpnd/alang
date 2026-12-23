// Gemma 4 on the CPU, in alang, with every core.
//
//   gemma4_fast MODEL [--tokens N] [--prompt T,T,...] [--workers W]
//               [--bf16] [--alang-kernels] [--batch B] [--block-kib K]
//               [--max-pos P] [--shared S] [--trace]
//   gemma4_fast MODEL --chat [--system TEXT] [--reply N] [--tokenizer FILE]
//               [--workers W] [--max-pos P] ...
//   gemma4_fast MODEL --serve [--host H] [--port P] [--api-key KEY]
//               [--model-name NAME] [--system TEXT] [--reply N] ...
//   gemma4_fast --tokenizer FILE --encode TEXTS | --decode
//
// A program of the LLM library (lib/llm): the library's CPU engine
// (lib/llm/cpu.al; engine.al describes it and its options) with the
// turns of Gemma 4 (lib/llm/gemma4_turns.al).  The library has main and
// the options of every program (lib/llm/main.al), the safetensors files,
// the tokenizer, the chat and the server.
//
// MODEL is the model.safetensors file of google/gemma-4-E2B or -E4B, or
// the folder of any Gemma 4 model with its config.json (12B, 26B-A4B and
// 31B need it).  Without --chat or --serve the prompt is "The capital of
// France is" ([2, 818, 5279, 529, 7001, 563]) unless --prompt gives
// other token numbers, and the last line of the output is the N tokens
// that follow it (3 by default); the speeds go to the standard error.
//
// Built by the self-hosting compiler and the DFVM assembler
// (examples/gemma4_cpu/fast/build.sh, from the top of the repository: the
// imports below name paths from there).
//
// examples/llm is the same engine for every family of models the library
// knows; gemma4_mlx (examples/gemma4_mlx/gemma4_mlx.al) is the library's
// other backend: Gemma 4 on Apple's GPU.

import "lib/llm/llm.al"
import "lib/llm/cpu.al"
import "lib/llm/gemma4_turns.al"

fn be_name() (r: string) {
    mut r = "gemma4_fast"
}
