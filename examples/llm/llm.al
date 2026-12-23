// llm: a language model on the CPU, in alang, with every core.
//
//   llm MODEL [--tokens N] [--prompt T,T,...] [--workers W] [--bf16]
//       [--batch B] [--max-pos P] [--trace] ...
//   llm MODEL --chat [--system TEXT] [--reply N] [--tokenizer FILE] ...
//   llm MODEL --serve [--host H] [--port P] [--api-key KEY] ...
//   llm --tokenizer FILE --encode TEXTS | --decode
//
// A program of the LLM library (lib/llm): the library's CPU engine
// (lib/llm/cpu.al; engine.al describes it and its options) for every
// family of models it knows, and their turns (lib/llm/turns.al).  MODEL
// is the folder of a model as Hugging Face has it (config.json, the
// safetensors file or files, tokenizer.json), or its safetensors file.
//
// Built by the self-hosting compiler and the DFVM assembler
// (examples/llm/build.sh, from the top of the repository: the imports
// below name paths from there).

import "lib/llm/llm.al"
import "lib/llm/cpu.al"
import "lib/llm/gemma4_turns.al"

fn be_name() (r: string) {
    mut r = "llm"
}
