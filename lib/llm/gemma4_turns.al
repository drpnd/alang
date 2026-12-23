// The LLM library (lib/llm): the template of a program for Gemma 4
// alone: its turns (turns_gemma4.al) as the template of the program.
//
// A template gives the conversation (chat.al) and the server (serve.al)
// the tokens of the turns, written into g_tt with tt_add and seg_*:
//
//   tpl_ready()           find the special tokens after tk_load; 1 when
//                         the tokenizer has them
//   tpl_begin()           the start of a conversation
//   tpl_turn(role, t)     a turn of role "system", "user" or "assistant"
//                         with the text t
//   tpl_reply()           the start of the model's answer
//   tpl_close()           the end of an answer, before the next turn
//                         (the token that ended it, tpl_stop, was not run)
//   tpl_stop(tok)         1 when tok ends an answer
//   tpl_prompt(p)         the prompt of the token mode (no --prompt) into
//                         p; its length
//   tpl_option(a, v)      an option of the template, as be_option
//                         (backend.al): none here
//
// turns.al is the template for every family the library has turns for.

import "lib/llm/turns_gemma4.al"

fn tpl_ready() (r: i64) {
    mut r = g4_ready()
}

fn tpl_begin() (r: i64) {
    mut r = g4_begin()
}

fn tpl_turn(role: string, t: [u8]) (r: i64) {
    mut r = g4_turn(role, t)
}

fn tpl_reply() (r: i64) {
    mut r = g4_reply()
}

fn tpl_close() (r: i64) {
    mut r = g4_close()
}

fn tpl_stop(tok: i64) (r: i64) {
    mut r = g4_stop(tok)
}

fn tpl_prompt(p: [i64]) (r: i64) {
    mut r = g4_prompt(p)
}

fn tpl_option(a: i64, v: i64) (r: i64) {
    mut r = 0
}
