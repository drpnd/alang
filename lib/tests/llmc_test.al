// The test program of lib/llmc.al (lib/tests/llmc_check.py): it does what
// the lines of its standard input say, each a JSON object, and answers
// most of them with a line of JSON.
//
//   {"do":"llm","api":"openai","url":"http://127.0.0.1:P/v1","key":"k","model":"m"}
//   {"do":"env"}                          Llm::from_env(): what it is
//   {"do":"set","name":"stream","value":false}     a field of the Llm
//   {"do":"roots","file":"ca.pem"}        the roots for TLS
//   {"do":"system"|"user"|"assistant"|"note","text":"..."}
//   {"do":"tool","name":"..","description":"..","schema":"..","raw":".."}
//   {"do":"result","id":"..","name":"..","text":"..","failed":false}
//   {"do":"ask","mode":"wait"|"stream"|"coro"}     the answer or the error
//   {"do":"many","n":4}                   n chats at once, in coroutines
//   {"do":"prompt","system":"..","text":".."}
//   {"do":"body"}                         the request as it would be sent
//   {"do":"chat"}                         the chat (save)
//   {"do":"load","chat":"..."}            a chat that save wrote
//   {"do":"drop_thinking"}, {"do":"drop_first","n":2}, {"do":"clear"}
//   {"do":"totals"}                       tokens, connections kept, and
//                                         the protocol of the first of them

import "lib/llmc.al"
import "lib/str.al"

let g_llm: *Llm = 0
let g_chat: *LlmChat = 0
let g_tools: *Vec<LlmTool> = 0
let g_in: *Buf = 0              // what came of the standard input
let g_out: *Buf = 0             // the line that is written
let g_seen: *Buf = 0            // the pieces of text of an answer
let g_pieces: i64 = 0

fn out_line() {
    buf_byte(g_out, '\n')
    os_write_all(os_stdout(), buf_view(g_out))
    buf_clear(g_out)
}

// The next line of the standard input, or an empty slice at its end.
fn next_line() (r: [u8]) {
    mut r = make([u8], 0)
    let piece: [u8] = make([u8], 65536)
    let go: bool = true
    while go {
        let s: [u8] = buf_view(g_in)
        let e: i64 = 0
        while e < s.len && s[e] != '\n' {
            mut e = e + 1
        }
        if e < s.len {
            mut r = make([u8], e)
            for i in 0..e {
                mut r[i] = s[i]
            }
            buf_drop(g_in, e + 1)
            mut go = false
        } else {
            let n: i64 = os_read(os_stdin(), piece)
            if n <= 0 { mut go = false } else { buf_add(g_in, piece[0..n]) }
        }
    }
    free(piece)
}

fn stop_name(s: LlmStop) (r: string) {
    match s {
        LlmStopEnd => "end",
        LlmStopTools => "tools",
        LlmStopLength => "length",
        LlmStopRefusal => "refusal",
        LlmStopPause => "pause",
        LlmStopOther => "other",
    }
}

fn put_reply(b: *Buf, reply: LlmReply, chat: *LlmChat) {
    buf_str(b, "{\"ok\":true")
    llm_member(b, "stop", stop_name(reply.stop))
    llm_member(b, "reason", reply.reason)
    llm_member(b, "detail", reply.detail)
    llm_key(b, "calls")
    buf_num(b, reply.calls)
    llm_key(b, "in")
    buf_num(b, reply.in_tokens)
    llm_key(b, "out")
    buf_num(b, reply.out_tokens)
    llm_key(b, "cached")
    buf_num(b, reply.cached_tokens)
    llm_member(b, "answer", chat.answer())
}

fn put_error(b: *Buf, e: LlmError) {
    buf_str(b, "{\"ok\":false")
    llm_key(b, "code")
    buf_num(b, e.code)
    llm_key(b, "status")
    buf_num(b, e.status)
    llm_member(b, "kind", e.kind)
    llm_member(b, "text", e.text)
}

fn put_result(b: *Buf, x: Result<LlmReply, LlmError>, chat: *LlmChat) {
    match x {
        Ok(reply) => put_reply(b, reply, chat),
        Err(e) => put_error(b, e),
    }
}

fn seen(piece: [u8]) {
    buf_add(g_seen, piece)
    mut g_pieces = g_pieces + 1
}

// One call in a coroutine, which waits itself; its result as JSON into
// the buffer out.
coro asker(llm: *Llm, chat: *LlmChat, tools: [LlmTool], out: *Buf, pieces: *Buf) {
    let call = llm.start(chat, tools)
    while !call.step() {
        let e: i64 = 0
        if call.events() == 4 {
            mut e = io_wait_write_for(call.fd(), call.wait_ms())
        } else {
            mut e = io_wait_read_for(call.fd(), call.wait_ms())
        }
        buf_add(pieces, call.delta())
    }
    buf_add(pieces, call.delta())
    put_result(out, call.close(chat), chat)
}

fn tools() (r: [LlmTool]) {
    mut r = g_tools.items()
}

fn ask(mode: [u8]) {
    buf_clear(g_seen)
    mut g_pieces = 0
    if llm_same(mode, "coro") {
        let q: i64 = sched_new()
        sched_spawn(q, coro_new(asker, g_llm, g_chat, tools(), g_out, g_seen))
        sched_run(q)
    } else if llm_same(mode, "stream") {
        put_result(g_out, g_llm.ask_stream(g_chat, tools(), seen), g_chat)
    } else {
        put_result(g_out, g_llm.ask(g_chat, tools()), g_chat)
    }
    llm_key(g_out, "deltas")
    json_put_str(g_out, buf_view(g_seen))
    llm_key(g_out, "pieces")
    buf_num(g_out, g_pieces)
    buf_byte(g_out, '}')
    out_line()
}

// n copies of the chat asked at once.
fn many(n: i64) {
    let q: i64 = sched_new()
    let outs: [*Buf] = make([*Buf], n)
    let chats: [*LlmChat] = make([*LlmChat], n)
    let saved = make(Buf)
    g_chat.save(saved)
    for i in 0..n {
        mut outs[i] = make(Buf)
        mut chats[i] = match LlmChat::load(buf_view(saved)) {
            Some(c) => c,
            None => LlmChat::new(),
        }
        let word: string = str_of_int(i)
        chats[i].user(word)
        str_free(word)
        sched_spawn(q, coro_new(asker, g_llm, chats[i], tools(), outs[i], make(Buf)))
    }
    sched_run(q)
    buf_byte(g_out, '[')
    for i in 0..n {
        llm_comma(g_out)
        buf_add(g_out, buf_view(outs[i]))
        buf_byte(g_out, '}')
        chats[i].free()
    }
    buf_byte(g_out, ']')
    out_line()
}

fn set(d: *LlmDoc, name: [u8], v: i64) {
    let l: *Llm = g_llm
    let on: bool = d.kind(v) == 3
    if llm_same(name, "stream") { mut l.stream = on }
    if llm_same(name, "text_tools") { mut l.text_tools = on }
    if llm_same(name, "cache") { mut l.cache = on }
    if llm_same(name, "fallbacks") { mut l.fallbacks = on }
    if llm_same(name, "eager") { mut l.eager = on }
    if llm_same(name, "max_tokens") { mut l.max_tokens = d.int(v) }
    if llm_same(name, "retries") { mut l.retries = d.int(v) }
    if llm_same(name, "timeout_ms") { mut l.timeout_ms = d.int(v) }
    if llm_same(name, "temperature") { mut l.temperature = json_f64(d.s, d.tape, v) }
    if llm_same(name, "effort") { mut l.effort = d.text(v) }
    if llm_same(name, "extra") { mut l.extra = d.text(v) }
    if llm_same(name, "beta") { mut l.beta = d.text(v) }
    if llm_same(name, "version") { mut l.version = d.text(v) }
    if llm_same(name, "limit_name") { mut l.limit_name = d.text(v) }
}

fn describe(l: *Llm) {
    buf_byte(g_out, '{')
    match l.api {
        LlmOpenAi => llm_member(g_out, "api", "openai"),
        LlmAnthropic => llm_member(g_out, "api", "anthropic"),
    }
    llm_member(g_out, "host", l.host)
    llm_key(g_out, "port")
    buf_num(g_out, l.port)
    llm_member(g_out, "base", l.base)
    llm_member(g_out, "model", l.model)
    llm_member(g_out, "key", l.key)
    llm_member(g_out, "limit", l.limit_name)
    llm_key(g_out, "secure")
    if l.secure { buf_str(g_out, "true") } else { buf_str(g_out, "false") }
    llm_key(g_out, "bad")
    if l.bad_url { buf_str(g_out, "true") } else { buf_str(g_out, "false") }
    llm_key(g_out, "cache")
    if l.cache { buf_str(g_out, "true") } else { buf_str(g_out, "false") }
    llm_key(g_out, "fallbacks")
    if l.fallbacks { buf_str(g_out, "true") } else { buf_str(g_out, "false") }
    buf_byte(g_out, '}')
    out_line()
}

fn main() (r: i64) {
    mut g_in = make(Buf)
    mut g_out = make(Buf)
    mut g_seen = make(Buf)
    mut g_chat = LlmChat::new()
    mut g_tools = Vec::new()
    let d = LlmDoc::new()
    let line: [u8] = next_line()
    while line.len > 0 {
        if d.read(line) {
            let what: i64 = d.get(0, "do")
            let text: string = d.text(d.get(0, "text"))
            if d.is(what, "llm") {
                let url: string = d.text(d.get(0, "url"))
                let key: string = d.text(d.get(0, "key"))
                let model: string = d.text(d.get(0, "model"))
                if g_llm != 0 { g_llm.free() }
                if d.is(d.get(0, "api"), "anthropic") {
                    if str_len(url) == 0 {
                        mut g_llm = Llm::anthropic(key, model)
                    } else {
                        mut g_llm = Llm::anthropic_at(url, key, model)
                    }
                } else {
                    mut g_llm = Llm::openai(url, key, model)
                }
                if d.kind(d.get(0, "describe")) == 3 { describe(g_llm) }
            } else if d.is(what, "env") {
                match Llm::from_env() {
                    Some(l) => describe(l),
                    None => {
                        buf_str(g_out, "{\"none\":true}")
                        out_line()
                    }
                }
            } else if d.is(what, "set") {
                set(d, d.bytes(d.get(0, "name")), d.get(0, "value"))
            } else if d.is(what, "roots") {
                mut g_llm.cfg = tls_config()
                tls_config_roots_file(g_llm.cfg, d.text(d.get(0, "file")))
            } else if d.is(what, "system") {
                g_chat.set_system(text)
            } else if d.is(what, "user") {
                g_chat.user(text)
            } else if d.is(what, "assistant") {
                g_chat.assistant(text)
            } else if d.is(what, "note") {
                g_chat.note(text)
            } else if d.is(what, "tool") {
                g_tools.push(LlmTool {
                    name: d.text(d.get(0, "name")),
                    description: d.text(d.get(0, "description")),
                    schema: d.text(d.get(0, "schema")),
                    raw: d.text(d.get(0, "raw"))
                })
            } else if d.is(what, "tools_clear") {
                g_tools.clear()
            } else if d.is(what, "result") {
                let id: string = d.text(d.get(0, "id"))
                let name: string = d.text(d.get(0, "name"))
                g_chat.result(id, name, text, d.kind(d.get(0, "failed")) == 3)
            } else if d.is(what, "ask") {
                let mode: string = d.text(d.get(0, "mode"))
                ask(llm_lit(mode))
            } else if d.is(what, "many") {
                many(d.int(d.get(0, "n")))
            } else if d.is(what, "prompt") {
                let system: string = d.text(d.get(0, "system"))
                match g_llm.prompt(system, text) {
                    Ok(s) => {
                        buf_str(g_out, "{\"ok\":true")
                        llm_member(g_out, "text", s)
                        str_free(s)
                    }
                    Err(e) => put_error(g_out, e),
                }
                buf_byte(g_out, '}')
                out_line()
            } else if d.is(what, "body") {
                llm_body(g_llm, g_chat, tools(), g_out)
                out_line()
            } else if d.is(what, "chat") {
                g_chat.save(g_out)
                out_line()
            } else if d.is(what, "load") {
                let saved: string = d.text(d.get(0, "chat"))
                match LlmChat::load(llm_lit(saved)) {
                    Some(c) => {
                        g_chat.free()
                        mut g_chat = c
                        buf_str(g_out, "{\"ok\":true}")
                    }
                    None => buf_str(g_out, "{\"ok\":false}"),
                }
                out_line()
            } else if d.is(what, "drop_thinking") {
                buf_num(g_out, g_chat.drop_thinking())
                out_line()
            } else if d.is(what, "drop_first") {
                g_chat.drop_first(d.int(d.get(0, "n")))
            } else if d.is(what, "clear") {
                g_chat.clear()
            } else if d.is(what, "totals") {
                buf_str(g_out, "{\"in\":")
                buf_num(g_out, g_llm.total_in)
                buf_str(g_out, ",\"out\":")
                buf_num(g_out, g_llm.total_out)
                buf_str(g_out, ",\"idle\":")
                buf_num(g_out, g_llm.idle.len())
                if g_llm.idle.len() > 0 {
                    // 1 HTTP/1.1, 2 HTTP/2
                    buf_str(g_out, ",\"protocol\":")
                    buf_num(g_out, hc_protocol(g_llm.idle.get(0)))
                }
                buf_byte(g_out, '}')
                out_line()
            }
            str_free(text)
        }
        free(line)
        mut line = next_line()
    }
    mut r = 0
}
