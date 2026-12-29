// The LLM library (lib/llm): the template of a program for every
// family: the turns of the model whose tokenizer was read.
//
// A template gives the conversation (chat.al) and the server (serve.al)
// the tokens of the turns (gemma4_turns.al names its functions).  This
// one looks at the special tokens of the tokenizer and takes the turns
// that have them all:
//
//   gemma4   <|turn> ... <turn|>  (or Gemma 3's <start_of_turn>)   turns_gemma4.al
//   glm      [gMASK]<sop> <|user|> <|assistant|>                   turns_glm.al
//   llama3   <|begin_of_text|> <|start_header_id|> <|eot_id|>      turns_chatml.al
//   chatml   <|im_start|> <|im_end|>  (Qwen and others)            turns_chatml.al
//   muse     <|start|> <|message|> <|eot|> <|eom|>  (Muse Glimmer)   turns_muse.al
//
//   --template NAME   take these turns whatever the tokenizer has
//   --effort E        GLM: the line of the effort (low, high, max; none
//                     for no line); Muse Glimmer: its reasoning strength
//                     (low, medium, high, xhigh)
//   --think off       Qwen 3.5, Muse Glimmer: answer without thoughts
//                     (on: think first, the default)
//   --date D          Muse Glimmer: the date its system block says
//                     (YYYY-MM-DD; today's without it)

import "lib/llm/turns_gemma4.al"
import "lib/llm/turns_glm.al"
import "lib/llm/turns_chatml.al"
import "lib/llm/turns_muse.al"

const TPL_NONE = 0
const TPL_GEMMA4 = 1
const TPL_GLM = 2
const TPL_LLAMA3 = 3
const TPL_CHATML = 4
const TPL_MUSE = 5

let g_tpl: i64 = 0          // TPL_*: the turns in use
let g_tpl_force: i64 = 0    // TPL_* of --template

fn tpl_option(a: i64, v: i64) (r: i64) {
    mut r = 0
    if arg_is(a, "--template") == 1 {
        if v == 0 {
            mut r = fail("--template takes a name: gemma4, glm, llama3, chatml or muse")
        }
        if arg_is(v, "gemma4") == 1 {
            mut g_tpl_force = TPL_GEMMA4
        } else if arg_is(v, "glm") == 1 {
            mut g_tpl_force = TPL_GLM
        } else if arg_is(v, "llama3") == 1 {
            mut g_tpl_force = TPL_LLAMA3
        } else if arg_is(v, "chatml") == 1 {
            mut g_tpl_force = TPL_CHATML
        } else if arg_is(v, "muse") == 1 {
            mut g_tpl_force = TPL_MUSE
        } else {
            mut r = fail("--template takes one of gemma4, glm, llama3, chatml, muse")
        }
        mut r = 2
    }
    if arg_is(a, "--think") == 1 {
        if v == 0 {
            mut r = fail("--think takes on or off")
        }
        if arg_is(v, "on") == 1 {
            mut g_cml_thinking = 1
            mut g_muse_think = 1
        } else if arg_is(v, "off") == 1 {
            mut g_cml_thinking = 0
            mut g_muse_think = 0
        } else {
            mut r = fail("--think takes on or off")
        }
        mut r = 2
    }
    if arg_is(a, "--effort") == 1 {
        if v == 0 {
            mut r = fail("--effort takes one of low, medium, high, xhigh, max, none")
        }
        // GLM's and Muse Glimmer's words: each takes those it has
        let glm: i64 = glm_effort(v)
        let muse: i64 = muse_effort(v)
        if glm == 0 && muse == 0 {
            mut r = fail("--effort takes one of low, medium, high, xhigh (Muse Glimmer), max, none (GLM)")
        }
        mut r = 2
    }
    if arg_is(a, "--date") == 1 {
        if v == 0 || str_len(v) != 10 {
            mut r = fail("--date takes a date as YYYY-MM-DD")
        }
        mut g_muse_date = v
        mut r = 2
    }
}

// The turns the tokenizer has the tokens for (or those of --template):
// 1 when there are such.
fn tpl_ready() (r: i64) {
    mut g_tpl = TPL_NONE
    let want: i64 = g_tpl_force
    if (want == 0 || want == TPL_GEMMA4) && g4_ready() == 1 {
        mut g_tpl = TPL_GEMMA4
    } else if (want == 0 || want == TPL_GLM) && glm_ready() == 1 {
        mut g_tpl = TPL_GLM
    } else if (want == 0 || want == TPL_MUSE) && muse_ready() == 1 {
        mut g_tpl = TPL_MUSE
    } else if (want == 0 || want == TPL_LLAMA3) && l3_ready() == 1 {
        mut g_tpl = TPL_LLAMA3
    } else if (want == 0 || want == TPL_CHATML) && cml_ready() == 1 {
        mut g_tpl = TPL_CHATML
    }
    mut r = 0
    if g_tpl != TPL_NONE {
        mut r = 1
    }
}

fn tpl_begin() (r: i64) {
    if g_tpl == TPL_GEMMA4 {
        mut r = g4_begin()
    } else if g_tpl == TPL_GLM {
        mut r = glm_begin()
    } else if g_tpl == TPL_LLAMA3 {
        mut r = l3_begin()
    } else if g_tpl == TPL_MUSE {
        mut r = muse_begin()
    } else {
        mut r = cml_begin()
    }
}

fn tpl_turn(role: string, t: [u8]) (r: i64) {
    if g_tpl == TPL_GEMMA4 {
        mut r = g4_turn(role, t)
    } else if g_tpl == TPL_GLM {
        mut r = glm_turn(role, t)
    } else if g_tpl == TPL_LLAMA3 {
        mut r = l3_turn(role, t)
    } else if g_tpl == TPL_MUSE {
        mut r = muse_turn(role, t)
    } else {
        mut r = cml_turn(role, t)
    }
}

fn tpl_reply() (r: i64) {
    if g_tpl == TPL_GEMMA4 {
        mut r = g4_reply()
    } else if g_tpl == TPL_GLM {
        mut r = glm_reply()
    } else if g_tpl == TPL_LLAMA3 {
        mut r = l3_reply()
    } else if g_tpl == TPL_MUSE {
        mut r = muse_reply()
    } else {
        mut r = cml_reply()
    }
}

fn tpl_close() (r: i64) {
    if g_tpl == TPL_GEMMA4 {
        mut r = g4_close()
    } else if g_tpl == TPL_GLM {
        mut r = glm_close()
    } else if g_tpl == TPL_LLAMA3 {
        mut r = l3_close()
    } else if g_tpl == TPL_MUSE {
        mut r = muse_close()
    } else {
        mut r = cml_close()
    }
}

fn tpl_stop(tok: i64) (r: i64) {
    if g_tpl == TPL_GEMMA4 {
        mut r = g4_stop(tok)
    } else if g_tpl == TPL_GLM {
        mut r = glm_stop(tok)
    } else if g_tpl == TPL_LLAMA3 {
        mut r = l3_stop(tok)
    } else if g_tpl == TPL_MUSE {
        mut r = muse_stop(tok)
    } else {
        mut r = cml_stop(tok)
    }
}

// The prompt of the token mode without --prompt: Gemma's "The capital
// of France is" for a vocabulary of Gemma's size; for any other model
// the tokens must be given.
fn tpl_prompt(p: [i64]) (r: i64) {
    mut r = 0
    if g_vocab == 0 || g_vocab == 262144 {
        mut r = g4_prompt(p)
    }
}
