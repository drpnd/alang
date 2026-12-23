// The test program of lib/agent.al (lib/tests/agent_check.py): it does
// what the lines of its standard input say, each a JSON object, and
// answers most of them with a line of JSON.
//
//   {"do":"llm","api":"openai","url":"http://127.0.0.1:P/v1","model":"m"}
//                                         a new Llm and a new Agent
//   {"do":"llm_set","name":"text_tools","value":true}
//   {"do":"system","text":"..."}
//   {"do":"tool","name":"..","description":"..","spec":"..","kind":K}
//       K: echo (the arguments as JSON), typed (what the functions of
//       ToolArgs give), fail, empty, big (n bytes), zero (a zero byte in
//       the result), later (the caller answers it); the answer says
//       whether the tool was taken
//   {"do":"raw","definition":"{...}"}     a tool of the provider
//   {"do":"set","name":"max_steps","value":3}     also max_result,
//       keep_turns, summarize_at, deny (a tool that on_call refuses),
//       watch (on_text, on_call and on_result write the list "events")
//   {"do":"ask","text":"..","mode":"wait"|"coro"|"steps"}
//   {"do":"again"}                        ask once more, as it is
//   {"do":"node","questions":["..",".."]} a graph with agent_node
//   {"do":"chat"}, {"do":"reset"}
//   {"do":"save","path":".."}, {"do":"load","path":".."}
//   {"do":"notes","path":".."}            agent_notes
//   {"do":"schema","spec":".."}           tool_schema

import "lib/agent.al"
import "lib/str.al"

let g_llm: *Llm = 0
let g_agent: *Agent = 0
let g_in: *Buf = 0
let g_out: *Buf = 0
let g_events: *Buf = 0          // what the hooks saw: values of a JSON list
let g_seen: *Buf = 0            // the text that on_text or delta gave
let g_deny: string = ""
let g_watch: bool = false

fn out_line() {
    buf_byte(g_out, '\n')
    os_write_all(os_stdout(), buf_view(g_out))
    buf_clear(g_out)
}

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

// --- the tools of the tests ---

fn tool_echo(args: *ToolArgs, out: *Buf) (ok: bool) {
    buf_str(out, "echo:")
    args.doc.json_into(0, out)
    mut ok = true
}

fn tool_typed(args: *ToolArgs, out: *Buf) (ok: bool) {
    buf_str(out, "s=")
    buf_str(out, args.str("s"))
    buf_str(out, " i=")
    buf_num(out, args.int("i", -1))
    buf_str(out, " x1000=")
    buf_num(out, i64(args.num("x", -1.5) * 1000.0))
    buf_str(out, " b=")
    if args.flag("b", false) { buf_str(out, "true") } else { buf_str(out, "false") }
    buf_str(out, " has_s=")
    if args.has("s") { buf_str(out, "true") } else { buf_str(out, "false") }
    buf_str(out, " has_z=")
    if args.has("z") { buf_str(out, "true") } else { buf_str(out, "false") }
    buf_str(out, " list=")
    for i in 0..args.count("list") {
        buf_str(out, args.item("list", i))
        buf_byte(out, ',')
    }
    buf_str(out, " nums=")
    for i in 0..args.count("nums") {
        buf_num(out, args.item_int("nums", i))
        buf_byte(out, ',')
    }
    buf_str(out, " o=")
    args.json("o", out)
    mut ok = true
}

fn tool_fail(args: *ToolArgs, out: *Buf) (ok: bool) {
    buf_str(out, "it broke")
    mut ok = false
}

fn tool_empty(args: *ToolArgs, out: *Buf) (ok: bool) {
    mut ok = !args.flag("fail", false)
}

fn tool_big(args: *ToolArgs, out: *Buf) (ok: bool) {
    for i in 0..args.int("n", 10) {
        if i % 3 == 0 {
            // a character of three bytes, so that a cut may fall into it
            buf_str(out, "\u65e5")
        } else {
            buf_byte(out, 'a' + i % 26)
        }
    }
    mut ok = true
}

fn tool_zero(args: *ToolArgs, out: *Buf) (ok: bool) {
    buf_str(out, "before")
    buf_byte(out, 0)
    buf_str(out, "after")
    mut ok = true
}

// --- the hooks ---

fn event(kind: string, a: [u8], b: [u8]) {
    llm_comma(g_events)
    buf_byte(g_events, '[')
    json_put_cstr(g_events, kind)
    buf_byte(g_events, ',')
    json_put_str(g_events, a)
    buf_byte(g_events, ',')
    json_put_str(g_events, b)
    buf_byte(g_events, ']')
}

fn on_text(piece: [u8]) {
    buf_add(g_seen, piece)
}

fn on_call(name: string, args: string) (r: bool) {
    mut r = name != g_deny
    if g_watch { event("call", llm_lit(name), llm_lit(args)) }
}

fn on_result(name: string, text: [u8], failed: bool) {
    if g_watch {
        if failed { event("failed", llm_lit(name), text) } else { event("result", llm_lit(name), text) }
    }
}

// --- asking ---

fn put_answer(x: Result<string, LlmError>) {
    let a: *Agent = g_agent
    match x {
        Ok(answer) => {
            buf_str(g_out, "{\"ok\":true")
            llm_member(g_out, "answer", answer)
        }
        Err(e) => {
            buf_str(g_out, "{\"ok\":false")
            llm_key(g_out, "code")
            buf_num(g_out, e.code)
            llm_key(g_out, "status")
            buf_num(g_out, e.status)
            llm_member(g_out, "kind", e.kind)
            llm_member(g_out, "text", e.text)
        }
    }
    llm_key(g_out, "steps")
    buf_num(g_out, a.steps)
    llm_key(g_out, "cut")
    if a.cut { buf_str(g_out, "true") } else { buf_str(g_out, "false") }
    llm_key(g_out, "in")
    buf_num(g_out, a.in_tokens)
    llm_key(g_out, "out")
    buf_num(g_out, a.out_tokens)
    llm_key(g_out, "size")
    buf_num(g_out, a.size)
    llm_key(g_out, "seen")
    json_put_str(g_out, buf_view(g_seen))
    llm_key(g_out, "events")
    buf_byte(g_out, '[')
    buf_add(g_out, buf_view(g_events))
    buf_str(g_out, "]}")
    out_line()
}

// The question in a coroutine, which waits itself and takes the text
// with delta.
coro asker(a: *Agent, text: string) {
    a.begin(text)
    while !a.step() {
        let e: i64 = 0
        if a.events() == 4 {
            mut e = io_wait_write_for(a.fd(), a.wait_ms())
        } else {
            mut e = io_wait_read_for(a.fd(), a.wait_ms())
        }
        buf_add(g_seen, a.delta())
    }
    buf_add(g_seen, a.delta())
}

// Step by step, and the tools of the caller answered here.
fn by_steps(a: *Agent, text: string, again: bool) {
    if again { a.again() } else { a.begin(text) }
    while !a.step() {
        if a.wants() > 0 {
            // all of them are read before the first is answered
            let n: i64 = a.wants()
            let ids: [string] = make([string], n)
            let outs: [string] = make([string], n)
            for i in 0..n {
                let c = a.wanted(i)
                mut ids[i] = c.id
                mut outs[i] = str_cat(str_cat(c.name, " later:"), c.text)
                if g_watch { event("wanted", llm_lit(c.name), llm_lit(c.text)) }
            }
            for i in 0..n {
                a.give(ids[i], outs[i], str_find(outs[i], "\"fail\"", 0) >= 0)
            }
        } else {
            a.wait()
        }
        buf_add(g_seen, a.delta())
    }
    buf_add(g_seen, a.delta())
}

// --- an agent in a graph ---

coro questions_of(list: *Vec<string>) (out: stream<string>) {
    for q in list.items() {
        yield q
    }
}

coro collect(from: stream<string>, into: *Vec<string>) {
    for s in from {
        into.push(s)
    }
}

graph ask_all(a: *Agent, list: *Vec<string>, into: *Vec<string>) {
    let w: i64 = graph_threads(1)
    questions_of(list) |> agent_node(a, false) |> collect(into)
}

fn main() (r: i64) {
    mut g_in = make(Buf)
    mut g_out = make(Buf)
    mut g_events = make(Buf)
    mut g_seen = make(Buf)
    let d = LlmDoc::new()
    let line: [u8] = next_line()
    while line.len > 0 {
        if d.read(line) {
            let what: i64 = d.get(0, "do")
            let text: string = d.text(d.get(0, "text"))
            let name: string = d.text(d.get(0, "name"))
            let a: *Agent = g_agent
            buf_clear(g_events)
            buf_clear(g_seen)
            if d.is(what, "llm") {
                let url: string = d.text(d.get(0, "url"))
                let model: string = d.text(d.get(0, "model"))
                if d.is(d.get(0, "api"), "anthropic") {
                    mut g_llm = Llm::anthropic_at(url, "k", model)
                } else {
                    mut g_llm = Llm::openai(url, "k", model)
                }
                mut g_llm.retries = 0
                mut g_agent = Agent::new(g_llm)
                mut g_agent.on_call = on_call
                mut g_agent.on_result = on_result
            } else if d.is(what, "llm_set") {
                let on: bool = d.kind(d.get(0, "value")) == 3
                if name == "text_tools" { mut g_llm.text_tools = on }
                if name == "stream" { mut g_llm.stream = on }
            } else if d.is(what, "system") {
                a.system(text)
            } else if d.is(what, "tool") {
                let about: string = d.text(d.get(0, "description"))
                let spec: string = d.text(d.get(0, "spec"))
                let kind: i64 = d.get(0, "kind")
                let ok: bool = false
                if d.is(kind, "typed") {
                    mut ok = a.tool(name, about, spec, tool_typed)
                } else if d.is(kind, "fail") {
                    mut ok = a.tool(name, about, spec, tool_fail)
                } else if d.is(kind, "empty") {
                    mut ok = a.tool(name, about, spec, tool_empty)
                } else if d.is(kind, "big") {
                    mut ok = a.tool(name, about, spec, tool_big)
                } else if d.is(kind, "zero") {
                    mut ok = a.tool(name, about, spec, tool_zero)
                } else if d.is(kind, "later") {
                    mut ok = a.tool_later(name, about, spec)
                } else {
                    mut ok = a.tool(name, about, spec, tool_echo)
                }
                if ok { buf_str(g_out, "{\"ok\":true}") } else { buf_str(g_out, "{\"ok\":false}") }
                out_line()
            } else if d.is(what, "raw") {
                a.tool_raw(d.text(d.get(0, "definition")))
            } else if d.is(what, "set") {
                let v: i64 = d.get(0, "value")
                if name == "max_steps" { mut a.max_steps = d.int(v) }
                if name == "max_result" { mut a.max_result = d.int(v) }
                if name == "keep_turns" { mut a.keep_turns = d.int(v) }
                if name == "summarize_at" { mut a.summarize_at = d.int(v) }
                if name == "deny" { mut g_deny = d.text(v) }
                if name == "watch" {
                    mut g_watch = d.kind(v) == 3
                    if g_watch { mut a.on_text = on_text } else { mut a.on_text = 0 }
                }
            } else if d.is(what, "ask") || d.is(what, "again") {
                let mode: i64 = d.get(0, "mode")
                if d.is(what, "again") {
                    by_steps(a, text, true)
                    put_answer(a.end())
                } else if d.is(mode, "coro") {
                    let q: i64 = sched_new()
                    sched_spawn(q, coro_new(asker, a, text))
                    sched_run(q)
                    put_answer(a.end())
                } else if d.is(mode, "steps") {
                    by_steps(a, text, false)
                    put_answer(a.end())
                } else {
                    put_answer(a.ask(text))
                }
            } else if d.is(what, "node") {
                let list: *Vec<string> = Vec::new()
                let into: *Vec<string> = Vec::new()
                let qs: i64 = d.get(0, "questions")
                for i in 0..d.count(qs) {
                    list.push(d.text(d.item(qs, i)))
                }
                ask_all(a, list, into)
                buf_byte(g_out, '[')
                for s in into.items() {
                    llm_comma(g_out)
                    json_put_cstr(g_out, s)
                    str_free(s)
                }
                buf_byte(g_out, ']')
                out_line()
            } else if d.is(what, "chat") {
                a.chat.save(g_out)
                out_line()
            } else if d.is(what, "reset") {
                a.reset()
            } else if d.is(what, "save") || d.is(what, "load") {
                let path: string = d.text(d.get(0, "path"))
                let ok: bool = false
                if d.is(what, "save") { mut ok = a.save(path) } else { mut ok = a.load(path) }
                if ok { buf_str(g_out, "{\"ok\":true}") } else { buf_str(g_out, "{\"ok\":false}") }
                out_line()
            } else if d.is(what, "notes") {
                let notes = agent_notes(a, d.text(d.get(0, "path")))
                buf_num(g_out, notes.notes.len())
                out_line()
            } else if d.is(what, "schema") {
                let why = make(Buf)
                let schema = make(Buf)
                if tool_schema(d.text(d.get(0, "spec")), schema, why) {
                    buf_str(g_out, "{\"ok\":true,\"schema\":")
                    buf_add(g_out, buf_view(schema))
                    buf_byte(g_out, '}')
                } else {
                    buf_str(g_out, "{\"ok\":false,\"why\":")
                    json_put_str(g_out, buf_view(why))
                    buf_byte(g_out, '}')
                }
                out_line()
            }
            str_free(text)
            str_free(name)
        }
        free(line)
        mut line = next_line()
    }
    mut r = 0
}
