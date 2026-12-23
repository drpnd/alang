// The LLM library (lib/llm): the turns of GLM's chat template (glm_*,
// for turns.al): GLM-5, 5.2 and 5.3 (and GLM-4.5 to 4.7 without the line
// of the effort).
//
//   [gMASK]<sop><|system|>Reasoning Effort: Max
//   <|system|>{system}<|user|>{message}<|assistant|><think>{thoughts}</think>{answer}
//   <|user|>...
//
// with nothing between the parts (no line ends).  The start of an answer
// is <|assistant|><think>: the model writes its thoughts, </think>, then
// the answer, and ends by starting the next turn (<|user|>, or
// <|observation|> when it called a tool) or with <|endoftext|>.  An
// answer of before is written as the model wrote it: its text up to
// </think> between <think> and </think> (an empty <think></think> when
// it has none), then the rest without the white space around it.
//
// --effort low | high | max sets the line of the effort (Max when it is
// not given); --effort none leaves the line out (GLM-4.5).

let g_glm_gmask: i64 = 0
let g_glm_sop: i64 = 0
let g_glm_system: i64 = 0
let g_glm_user: i64 = 0
let g_glm_assistant: i64 = 0
let g_glm_observation: i64 = 0
let g_glm_eot: i64 = 0          // <|endoftext|>
let g_glm_think: i64 = 0
let g_glm_think_end: i64 = 0
let g_glm_effort: string = "Max"

fn glm_ready() (r: i64) {
    mut g_glm_gmask = tk_find_str("[gMASK]")
    mut g_glm_sop = tk_find_str("<sop>")
    mut g_glm_system = tk_find_str("<|system|>")
    mut g_glm_user = tk_find_str("<|user|>")
    mut g_glm_assistant = tk_find_str("<|assistant|>")
    mut g_glm_observation = tk_find_str("<|observation|>")
    mut g_glm_eot = tk_find_str("<|endoftext|>")
    mut g_glm_think = tk_find_str("<think>")
    mut g_glm_think_end = tk_find_str("</think>")
    mut r = 1
    if g_glm_gmask < 0 || g_glm_sop < 0 || g_glm_user < 0 || g_glm_assistant < 0 || g_glm_system < 0 {
        mut r = 0
    }
}

// A special token, or its text when the tokenizer has none for it.
fn glm_mark(id: i64, text: string) (r: i64) {
    if id >= 0 {
        mut r = tt_add(id)
    } else {
        mut r = seg_start(text)
        mut r = seg_encode()
    }
}

// The text t as tokens.
fn glm_text(t: [u8]) (r: i64) {
    mut r = 0
    if t.len > 0 {
        mut r = seg_start("")
        mut r = seg_text(t)
        mut r = seg_encode()
    }
}

// [gMASK]<sop>, and the line of the effort
fn glm_begin() (r: i64) {
    mut r = tt_add(g_glm_gmask)
    mut r = tt_add(g_glm_sop)
    if __byte_load(g_glm_effort, 0) != 0 {
        mut r = tt_add(g_glm_system)
        mut r = seg_start("Reasoning Effort: ")
        mut r = seg_text(cs(g_glm_effort))
        mut r = seg_encode()
    }
}

fn glm_turn(role: string, t: [u8]) (r: i64) {
    if text_is(cs(role), "assistant") == 1 {
        mut r = tt_add(g_glm_assistant)
        // the thoughts: what stands before </think>, without a <think>
        // before it
        let end: i64 = find_text(t, 0, "</think>")
        mut r = glm_mark(g_glm_think, "<think>")
        let rest: [u8] = t
        if end >= 0 {
            let th: [u8] = t[..end]
            let st: i64 = find_text(th, 0, "<think>")
            while st >= 0 {
                mut th = th[st + 7..]
                mut st = find_text(th, 0, "<think>")
            }
            mut r = glm_text(th)
            mut rest = t[end + 8..]
            let more: i64 = find_text(rest, 0, "</think>")
            while more >= 0 {
                mut rest = rest[more + 8..]
                mut more = find_text(rest, 0, "</think>")
            }
        }
        mut r = glm_mark(g_glm_think_end, "</think>")
        mut r = glm_text(trim(rest))
    } else {
        if text_is(cs(role), "system") == 1 {
            mut r = tt_add(g_glm_system)
        } else {
            mut r = tt_add(g_glm_user)
        }
        mut r = glm_text(t)
    }
}

// <|assistant|><think>
fn glm_reply() (r: i64) {
    mut r = tt_add(g_glm_assistant)
    mut r = glm_mark(g_glm_think, "<think>")
}

// Nothing stands between an answer and the next turn.
fn glm_close() (r: i64) {
    mut r = 0
}

fn glm_stop(tok: i64) (r: i64) {
    mut r = 0
    if tok == g_glm_user || tok == g_glm_eot || tok == g_glm_observation || tok == g_glm_system || tok == g_glm_assistant {
        mut r = 1
    }
}

// --effort E: 1 when E is one of low, high, max, none.
fn glm_effort(v: i64) (r: i64) {
    mut r = 1
    if arg_is(v, "low") == 1 {
        mut g_glm_effort = "Low"
    } else if arg_is(v, "high") == 1 {
        mut g_glm_effort = "High"
    } else if arg_is(v, "max") == 1 {
        mut g_glm_effort = "Max"
    } else if arg_is(v, "none") == 1 {
        mut g_glm_effort = ""
    } else {
        mut r = 0
    }
}
