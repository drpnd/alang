// The LLM library (lib/llm): the turns of Muse Glimmer's chat template
// (muse_*, for turns.al), without tools.
//
//   <|begin_of_text|><|start|>system<|message|>{the system block}<|eot|>
//   <|start|>user<|message|>{message}<|eot|>
//   <|start|>assistant to=self<|message|>{thoughts}<|eom|>
//   <|start|>assistant to=user<|message|>{answer}<|eot|>
//
// The system block is the template's parts with a blank line between
// them: who the model is, its knowledge cutoff, today's date (--date
// YYYY-MM-DD for another), the first system message, the line "Reasoning
// strength: N." (unless the system message has one; --effort low,
// medium, high or xhigh: 8, 32, 256, 512, the template's default), and
// whom its messages may go to.  A system message later on is a turn of
// its own.  "<|" in the text of a message is written "< |" (and
// "<image>", "<video>" with a space), as the template does, so that no
// text stands for its tokens.
//
// An answer starts with <|start|>assistant: the model writes to whom
// (" to=self" for its thoughts, " to=user" for the answer), <|message|>,
// the text, then <|eom|> when another message of its own follows and
// <|eot|> at the end of the answer.  The chat and the server give all of
// it as the answer's text, these tokens as their text.  --think off
// starts the answer with <|start|>assistant to=user<|message|>: the
// model answers at once.  An answer of before (the server's messages) is
// written as the template writes it: <|start|>assistant to=user<|message|>,
// the text after the last <|message|> of the answer, <|eot|>.

let g_muse_bot: i64 = -1
let g_muse_eos: i64 = -1    // <|end_of_text|>
let g_muse_start: i64 = -1
let g_muse_message: i64 = -1
let g_muse_eot: i64 = -1
let g_muse_eom: i64 = -1
let g_muse_strength: i64 = 512  // --effort
let g_muse_date: string = 0     // --date, or today's
let g_muse_pending: i64 = 0     // 1: the system block is still to come
let g_muse_think: i64 = 1       // --think off: 0

fn muse_ready() (r: i64) {
    mut g_muse_bot = tk_find_str("<|begin_of_text|>")
    mut g_muse_eos = tk_find_str("<|end_of_text|>")
    mut g_muse_start = tk_find_str("<|start|>")
    mut g_muse_message = tk_find_str("<|message|>")
    mut g_muse_eot = tk_find_str("<|eot|>")
    mut g_muse_eom = tk_find_str("<|eom|>")
    mut r = 1
    if g_muse_bot < 0 || g_muse_start < 0 || g_muse_message < 0 || g_muse_eot < 0 || g_muse_eom < 0 {
        mut r = 0
        return
    }
    // the tokens of the channels are written as their text
    mut r = tk_show(g_muse_start)
    mut r = tk_show(g_muse_message)
    mut r = tk_show(g_muse_eom)
    mut r = 1
}

// --effort: 1 when v is one of low, medium, high, xhigh.
fn muse_effort(v: i64) (r: i64) {
    mut r = 1
    if arg_is(v, "low") == 1 {
        mut g_muse_strength = 8
    } else if arg_is(v, "medium") == 1 {
        mut g_muse_strength = 32
    } else if arg_is(v, "high") == 1 {
        mut g_muse_strength = 256
    } else if arg_is(v, "xhigh") == 1 {
        mut g_muse_strength = 512
    } else {
        mut r = 0
    }
}

// The date of the day d days after 1970-01-01 as YYYY-MM-DD (the
// calendar of today backward, as days_from_civil turned around).
fn muse_day(d: i64) (r: [u8]) {
    let z: i64 = d + 719468
    let era: i64 = z / 146097
    let doe: i64 = z - era * 146097
    let yoe: i64 = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    let y: i64 = yoe + era * 400
    let doy: i64 = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp: i64 = (5 * doy + 2) / 153
    let day: i64 = doy - (153 * mp + 2) / 5 + 1
    let m: i64 = mp + 3
    if m > 12 {
        mut m = m - 12
    }
    if m <= 2 {
        mut y = y + 1
    }
    mut r = make([u8], 10)
    mut r[0] = '0' + (y / 1000) % 10
    mut r[1] = '0' + (y / 100) % 10
    mut r[2] = '0' + (y / 10) % 10
    mut r[3] = '0' + y % 10
    mut r[4] = '-'
    mut r[5] = '0' + m / 10
    mut r[6] = '0' + m % 10
    mut r[7] = '-'
    mut r[8] = '0' + day / 10
    mut r[9] = '0' + day % 10
}

// The text t into the segment as the template writes the text of a
// message: "<|" as "< |", "<image>" and "<video>" with a space after <.
fn muse_esc(t: [u8]) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < t.len {
        mut r = seg_byte(t[i])
        if t[i] == '<' {
            let rest: [u8] = t[i + 1..]
            if (rest.len > 0 && rest[0] == '|') || (rest.len >= 6 && same(rest[..6], cs("image>")) == 1) || (rest.len >= 6 && same(rest[..6], cs("video>")) == 1) {
                mut r = seg_byte(' ')
            }
        }
        mut i = i + 1
    }
}

// The text of the system message with "Reasoning effort" as "Reasoning
// strength" (in the four ways of writing it the template knows) into the
// segment; 1 when it has "reasoning strength:" in any case.
fn muse_instructions(t: [u8]) (r: i64) {
    let i: i64 = 0
    let n: i64 = g_seg_n
    let e: i64 = 0
    while i < t.len {
        let k: i64 = 0
        if i + 16 <= t.len {
            let w: [u8] = t[i..i + 16]
            if same(w, cs("Reasoning effort")) == 1 {
                mut e = seg_text(cs("Reasoning strength"))
                mut k = 16
            } else if same(w, cs("Reasoning Effort")) == 1 {
                mut e = seg_text(cs("Reasoning Strength"))
                mut k = 16
            } else if same(w, cs("reasoning effort")) == 1 {
                mut e = seg_text(cs("reasoning strength"))
                mut k = 16
            } else if same(w, cs("REASONING EFFORT")) == 1 {
                mut e = seg_text(cs("REASONING STRENGTH"))
                mut k = 16
            }
        }
        if k == 0 {
            mut e = muse_esc(t[i..i + 1])
            mut k = 1
        }
        mut i = i + k
    }
    // "reasoning strength:" in any case among the bytes written
    mut r = 0
    let w: [u8] = g_seg[n..g_seg_n]
    let want: [u8] = cs("reasoning strength:")
    let p: i64 = 0
    while p + want.len <= w.len && r == 0 {
        let j: i64 = 0
        let ok: i64 = 1
        while j < want.len && ok == 1 {
            let c: i64 = w[p + j]
            if c >= 'A' && c <= 'Z' {
                mut c = c + 32
            }
            if c != want[j] {
                mut ok = 0
            }
            mut j = j + 1
        }
        if ok == 1 {
            mut r = 1
        }
        mut p = p + 1
    }
}

// The system block with the system message t (none when t is empty).
fn muse_system(t: [u8]) (r: i64) {
    mut g_muse_pending = 0
    mut r = tt_add(g_muse_start)
    mut r = seg_start("system")
    mut r = seg_encode()
    mut r = tt_add(g_muse_message)
    mut r = seg_start("You are an open source large language model trained by Meta Superintelligence Labs\n\nKnowledge cutoff: 2026-02-28.\n\nCurrent date: ")
    if g_muse_date != 0 {
        mut r = seg_text(cs(g_muse_date))
    } else {
        mut r = seg_text(muse_day(__time_ns() / 86400000000000))
    }
    mut r = seg_text(cs("."))
    let has: i64 = 0
    if t.len > 0 {
        mut r = seg_text(cs("\n\n"))
        mut has = muse_instructions(t)
    }
    if has == 0 {
        mut r = seg_text(cs("\n\nReasoning strength: "))
        let n: [u8] = make([u8], 24)
        let k: i64 = 0
        let v: i64 = g_muse_strength
        let d: i64 = 1
        while d * 10 <= v {
            mut d = d * 10
        }
        while d > 0 {
            mut n[k] = '0' + (v / d) % 10
            mut k = k + 1
            mut d = d / 10
        }
        mut r = seg_text(n[..k])
        mut r = seg_text(cs("."))
    }
    mut r = seg_text(cs("\n\nUse the appropriate recipient for each message:\n\n- \"self\": private reasoning and tool planning.\n- \"commentary\": user-visible intermediate updates while the assistant will continue working, including messages sent to the user before or between tool calls.\n- \"user\": messages that end the assistant turn, such as a completed response or clarification question that waits for the user's reply; do not use for pre-tool updates or partial responses.\n\n# Valid recipients: \"self\", \"commentary\", \"user\"."))
    mut r = seg_encode()
    mut r = tt_add(g_muse_eot)
}

fn muse_begin() (r: i64) {
    mut r = tt_add(g_muse_bot)
    mut g_muse_pending = 1
}

// The system block without a system message, when it is still to come.
fn muse_flush() (r: i64) {
    mut r = 0
    if g_muse_pending == 1 {
        mut r = muse_system(make([u8], 0))
    }
}

// <|start|>ROLE<|message|>, the text, <|eot|>
fn muse_message(head: string, t: [u8]) (r: i64) {
    mut r = tt_add(g_muse_start)
    mut r = seg_start(head)
    mut r = seg_encode()
    mut r = tt_add(g_muse_message)
    if t.len > 0 {
        mut r = seg_start("")
        mut r = muse_esc(t)
        mut r = seg_encode()
    }
    mut r = tt_add(g_muse_eot)
}

fn muse_turn(role: string, t: [u8]) (r: i64) {
    if text_is(cs(role), "system") == 1 && g_muse_pending == 1 {
        mut r = muse_system(t)
        return
    }
    mut r = muse_flush()
    if text_is(cs(role), "assistant") == 1 {
        // the answer: what stands after its last <|message|>
        let body: [u8] = t
        let m: i64 = find_text(body, 0, "<|message|>")
        while m >= 0 {
            mut body = body[m + 11..]
            mut m = find_text(body, 0, "<|message|>")
        }
        let e: i64 = find_text(body, 0, "<|eot|>")
        if e >= 0 {
            mut body = body[..e]
        }
        mut r = muse_message("assistant to=user", body)
    } else if text_is(cs(role), "system") == 1 {
        mut r = muse_message("system", t)
    } else {
        mut r = muse_message("user", t)
    }
}

// <|start|>assistant, and to=user<|message|> with --think off
fn muse_reply() (r: i64) {
    mut r = muse_flush()
    mut r = tt_add(g_muse_start)
    if g_muse_think == 0 {
        mut r = seg_start("assistant to=user")
    } else {
        mut r = seg_start("assistant")
    }
    mut r = seg_encode()
    if g_muse_think == 0 {
        mut r = tt_add(g_muse_message)
    }
}

// The answer ends with <|eot|>, which was not run.
fn muse_close() (r: i64) {
    mut r = tt_add(g_muse_eot)
}

fn muse_stop(tok: i64) (r: i64) {
    mut r = 0
    if tok == g_muse_eot || tok == g_muse_eos {
        mut r = 1
    }
}
