// The LLM library (examples/llm): the turns of Gemma 4's chat template.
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
//   tpl_close()           the end of an answer the program cut (the
//                         model's own end token is already in the cache)
//   tpl_stop(tok)         1 when tok ends an answer
//   tpl_prompt(p)         the prompt of the token mode (no --prompt) into
//                         p; its length
//
// Gemma 4, as the chat template of the instruction-tuned models writes
// it (Gemma 3's <start_of_turn> and <end_of_turn> when the tokenizer has
// no <|turn>):
//
//   <bos><|turn>system\n{system}<turn|>\n
//   <|turn>user\n{message}<turn|>\n<|turn>model\n{answer}<turn|>\n
//   <|turn>user\n...

let g_id_bos: i64 = 0
let g_id_eos: i64 = 0
let g_id_turn: i64 = 0     // <|turn>
let g_id_end: i64 = 0      // <turn|>

fn tpl_ready() (r: i64) {
    mut g_id_bos = tk_find_str("<bos>")
    mut g_id_eos = tk_find_str("<eos>")
    mut g_id_turn = tk_find_str("<|turn>")
    mut g_id_end = tk_find_str("<turn|>")
    if g_id_turn < 0 {
        mut g_id_turn = tk_find_str("<start_of_turn>")
        mut g_id_end = tk_find_str("<end_of_turn>")
    }
    mut r = 1
    if g_id_turn < 0 {
        mut r = 0
    }
}

// <bos>
fn tpl_begin() (r: i64) {
    mut r = tt_add(g_id_bos)
}

// <|turn>{role}\n{the text t}<turn|> and "\n"; the assistant's role is
// "model".
fn tpl_turn(role: string, t: [u8]) (r: i64) {
    let name: string = role
    if text_is(cs(role), "assistant") == 1 {
        mut name = "model"
    }
    mut r = tt_add(g_id_turn)
    mut r = seg_start(name)
    mut r = seg_byte(10)
    mut r = seg_text(t)
    mut r = seg_encode()
    mut r = tt_add(g_id_end)
    mut r = seg_start("")
    mut r = seg_byte(10)
    mut r = seg_encode()
}

// <|turn>model\n
fn tpl_reply() (r: i64) {
    mut r = tt_add(g_id_turn)
    mut r = seg_start("model")
    mut r = seg_byte(10)
    mut r = seg_encode()
}

// <turn|> and "\n"
fn tpl_close() (r: i64) {
    mut r = tt_add(g_id_end)
    mut r = seg_start("")
    mut r = seg_byte(10)
    mut r = seg_encode()
}

fn tpl_stop(tok: i64) (r: i64) {
    mut r = 0
    if tok == g_id_end || tok == g_id_eos || tok == g_id_turn {
        mut r = 1
    }
}

// <bos>The capital of France is
fn tpl_prompt(p: [i64]) (r: i64) {
    mut p[0] = 2
    mut p[1] = 818
    mut p[2] = 5279
    mut p[3] = 529
    mut p[4] = 7001
    mut p[5] = 563
    mut r = 6
}
