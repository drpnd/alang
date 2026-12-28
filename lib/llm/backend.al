// The LLM library (lib/llm): what a backend is.
//
// A program of the library is a backend (the model's forward pass) and a
// template (its turns: turns.al for every family the library has turns
// for, gemma4_turns.al for Gemma 4 alone), with lib/llm/llm.al:
//
//   import "lib/llm/llm.al"
//   import "lib/llm/turns.al"
//   ... the backend's functions ...
//
// lib/llm/cpu.al is the library's own backend, the CPU engine for every
// family of models it knows (engine.al); lib/llm/cpu_mlx.al is that
// engine and the one on Apple's GPU (mlx_engine.al), chosen by --backend.
//
// The library has main (main.al): the options, the token mode, --chat,
// --serve, --encode and --decode.  The backend defines these functions:
//
//   be_name()                   the program's name, for its messages
//   be_option(a, v)             an option of the backend: a is the
//                               argument, v the next one (or 0); 1 when
//                               a is a flag, 2 when it takes v, 0 when
//                               it is no option of the backend
//   be_usage()                  its options, for the usage message
//   be_start(model, lrows, t0)  read the model (MODEL as the command line
//                               gives it) and say so on the standard
//                               error; set g_vocab and make g_logits
//                               (g_vocab floats at least), g_bout and
//                               g_btop (g_bmax each) and g_one (1).
//                               lrows is the most tokens of a block whose
//                               logits are wanted (g_bmax with --trace in
//                               the token mode, else 1), for a backend
//                               that keeps them all in g_logits.  Returns
//                               the path of the model's file, next to
//                               which are tokenizer.json and
//                               generation_config.json.  t0 is the
//                               program's start (__clock_ns)
//   be_forward(toks, pos, lf)   run the tokens toks (at most g_bmax) at
//                               the positions pos .. pos + toks.len - 1:
//                               the cache of keys and values keeps them,
//                               g_bout[b] is the greedy token after token
//                               b and g_btop[b] its logit times 10^6, for
//                               b from lf; g_logits (the first g_vocab)
//                               the logits after the last token.  Returns
//                               the token after the last one
//
// The cache has room for g_max_pos positions (the library's engines: a
// layer with a window, for its window and as much again, cache.al).  A
// later call may start at any position up to the end of the last one:
// the positions from there on are written again (/clear, and the server
// when the next request shares only the start of the last).

let g_vocab: i64 = 0    // the size of the vocabulary (be_start)
let g_max_pos: i64 = 1024  // the room of the cache (--max-pos)
let g_bmax: i64 = 32    // the most tokens of a block (--batch)
let g_bmax_set: i64 = 0 // 1 when --batch gave it
let g_logits: [f32]     // the logits after the last token of a block
let g_bout: [i64]       // the next token after each token of the block
let g_btop: [i64]       // and its logit times 10^6 (where computed)
let g_one: [i64]        // a block of one token
let g_tpl_hint: i64 = 0 // what the backend tells the template of the
                        // model: 1 for Gemma 4 12B (turns_gemma4.al)
