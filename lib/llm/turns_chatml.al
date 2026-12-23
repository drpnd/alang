// The LLM library (lib/llm): the turns of ChatML (cml_*, for turns.al),
// which Qwen and many others use, and those of Llama 3 (l3_*).
//
// ChatML:
//
//   <|im_start|>system\n{system}<|im_end|>\n
//   <|im_start|>user\n{message}<|im_end|>\n<|im_start|>assistant\n{answer}<|im_end|>\n
//   <|im_start|>user\n...
//
// Llama 3:
//
//   <|begin_of_text|><|start_header_id|>system<|end_header_id|>\n\n{system}<|eot_id|>
//   <|start_header_id|>user<|end_header_id|>\n\n{message}<|eot_id|>
//   <|start_header_id|>assistant<|end_header_id|>\n\n{answer}<|eot_id|>...

let g_cml_start: i64 = 0        // <|im_start|>
let g_cml_end: i64 = 0          // <|im_end|>
let g_cml_eot: i64 = 0          // <|endoftext|>

fn cml_ready() (r: i64) {
    mut g_cml_start = tk_find_str("<|im_start|>")
    mut g_cml_end = tk_find_str("<|im_end|>")
    mut g_cml_eot = tk_find_str("<|endoftext|>")
    mut r = 1
    if g_cml_start < 0 || g_cml_end < 0 {
        mut r = 0
    }
}

fn cml_begin() (r: i64) {
    mut r = 0
}

// <|im_start|>{role}\n{the text t}<|im_end|> and "\n"
fn cml_turn(role: string, t: [u8]) (r: i64) {
    mut r = tt_add(g_cml_start)
    mut r = seg_start(role)
    mut r = seg_byte(10)
    mut r = seg_text(t)
    mut r = seg_encode()
    mut r = cml_close()
}

// <|im_start|>assistant\n
fn cml_reply() (r: i64) {
    mut r = tt_add(g_cml_start)
    mut r = seg_start("assistant")
    mut r = seg_byte(10)
    mut r = seg_encode()
}

// <|im_end|> and "\n"
fn cml_close() (r: i64) {
    mut r = tt_add(g_cml_end)
    mut r = seg_start("")
    mut r = seg_byte(10)
    mut r = seg_encode()
}

fn cml_stop(tok: i64) (r: i64) {
    mut r = 0
    if tok == g_cml_end || tok == g_cml_eot || tok == g_cml_start {
        mut r = 1
    }
}

let g_l3_bot: i64 = 0           // <|begin_of_text|>
let g_l3_head: i64 = 0          // <|start_header_id|>
let g_l3_head_end: i64 = 0      // <|end_header_id|>
let g_l3_eot: i64 = 0           // <|eot_id|>
let g_l3_eom: i64 = 0           // <|eom_id|>
let g_l3_end: i64 = 0           // <|end_of_text|>

fn l3_ready() (r: i64) {
    mut g_l3_bot = tk_find_str("<|begin_of_text|>")
    mut g_l3_head = tk_find_str("<|start_header_id|>")
    mut g_l3_head_end = tk_find_str("<|end_header_id|>")
    mut g_l3_eot = tk_find_str("<|eot_id|>")
    mut g_l3_eom = tk_find_str("<|eom_id|>")
    mut g_l3_end = tk_find_str("<|end_of_text|>")
    mut r = 1
    if g_l3_bot < 0 || g_l3_head < 0 || g_l3_head_end < 0 || g_l3_eot < 0 {
        mut r = 0
    }
}

fn l3_begin() (r: i64) {
    mut r = tt_add(g_l3_bot)
}

// <|start_header_id|>{role}<|end_header_id|> and "\n\n"
fn l3_head(role: string) (r: i64) {
    mut r = tt_add(g_l3_head)
    mut r = seg_start(role)
    mut r = seg_encode()
    mut r = tt_add(g_l3_head_end)
}

fn l3_turn(role: string, t: [u8]) (r: i64) {
    mut r = l3_head(role)
    mut r = seg_start("")
    mut r = seg_byte(10)
    mut r = seg_byte(10)
    mut r = seg_text(trim(t))
    mut r = seg_encode()
    mut r = tt_add(g_l3_eot)
}

fn l3_reply() (r: i64) {
    mut r = l3_head("assistant")
    mut r = seg_start("")
    mut r = seg_byte(10)
    mut r = seg_byte(10)
    mut r = seg_encode()
}

fn l3_close() (r: i64) {
    mut r = tt_add(g_l3_eot)
}

fn l3_stop(tok: i64) (r: i64) {
    mut r = 0
    if tok == g_l3_eot || tok == g_l3_eom || tok == g_l3_end || tok == g_l3_head {
        mut r = 1
    }
}
