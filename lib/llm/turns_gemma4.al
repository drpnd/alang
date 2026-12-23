// The LLM library (lib/llm): the turns of Gemma 4's chat template
// (g4_*, for turns.al and gemma4_turns.al).
//
// Gemma 4, as the chat template of the instruction-tuned models writes
// it (Gemma 3's <start_of_turn> and <end_of_turn> when the tokenizer has
// no <|turn>):
//
//   <bos><|turn>system\n{system}<turn|>\n
//   <|turn>user\n{message}<turn|>\n<|turn>model\n{answer}<turn|>\n
//   <|turn>user\n...
//
// The template of Gemma 4 12B starts an answer with an empty channel of
// thoughts unless thinking is asked for: <|turn>model\n<|channel>thought\n
// <channel|>.  The engine says so with g_tpl_hint (backend.al).

let g_id_bos: i64 = 0
let g_id_eos: i64 = 0
let g_id_turn: i64 = 0     // <|turn>
let g_id_end: i64 = 0      // <turn|>
let g_id_chan: i64 = 0     // <|channel>
let g_id_chan_end: i64 = 0 // <channel|>

fn g4_ready() (r: i64) {
    mut g_id_bos = tk_find_str("<bos>")
    mut g_id_eos = tk_find_str("<eos>")
    mut g_id_turn = tk_find_str("<|turn>")
    mut g_id_end = tk_find_str("<turn|>")
    mut g_id_chan = tk_find_str("<|channel>")
    mut g_id_chan_end = tk_find_str("<channel|>")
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
fn g4_begin() (r: i64) {
    mut r = tt_add(g_id_bos)
}

// <|turn>{role}\n{the text t}<turn|> and "\n"; the assistant's role is
// "model".
fn g4_turn(role: string, t: [u8]) (r: i64) {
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

// <|turn>model\n, and for a model whose template closes the channel of
// thoughts at once (g_tpl_hint 1: Gemma 4 12B), <|channel>thought\n<channel|>
fn g4_reply() (r: i64) {
    mut r = tt_add(g_id_turn)
    mut r = seg_start("model")
    mut r = seg_byte(10)
    mut r = seg_encode()
    if g_tpl_hint == 1 && g_id_chan >= 0 && g_id_chan_end >= 0 {
        mut r = tt_add(g_id_chan)
        mut r = seg_start("thought")
        mut r = seg_byte(10)
        mut r = seg_encode()
        mut r = tt_add(g_id_chan_end)
    }
}

// <turn|> and "\n"
fn g4_close() (r: i64) {
    mut r = tt_add(g_id_end)
    mut r = seg_start("")
    mut r = seg_byte(10)
    mut r = seg_encode()
}

fn g4_stop(tok: i64) (r: i64) {
    mut r = 0
    if tok == g_id_end || tok == g_id_eos || tok == g_id_turn {
        mut r = 1
    }
}

// <bos>The capital of France is
fn g4_prompt(p: [i64]) (r: i64) {
    mut p[0] = 2
    mut p[1] = 818
    mut p[2] = 5279
    mut p[3] = 529
    mut p[4] = 7001
    mut p[5] = 563
    mut r = 6
}
