// lib/llmc.al: a client of language models over HTTP: the chat
// completions of OpenAI, which most servers of models speak (llama.cpp,
// vLLM, Ollama, the --serve of lib/llm), and the Messages API of
// Anthropic.
//
//   let llm = Llm::openai("http://127.0.0.1:8080/v1", "", "gemma-4")
//   let chat = LlmChat::new()
//   chat.set_system("You answer in one sentence.")
//   chat.user("Why is the sky blue?")
//   match llm.ask(chat, []) {                  // no tools
//       Ok(reply) => println(chat.answer()),
//       Err(e) => os_eprintln(e.text),
//   }
//
// An Llm is a server and a model: Llm::openai(url, key, model) for a
// server with OpenAI's API (the url up to its /v1), Llm::anthropic(key,
// model) for Anthropic's, Llm::anthropic_at(url, key, model) for another
// server with that API, and Llm::from_env() for the one that the
// environment names (LLM_URL, LLM_API, LLM_KEY, LLM_MODEL, LLM_TOOLS; else
// ANTHROPIC_API_KEY; else OPENAI_API_KEY and OPENAI_MODEL).  Its fields
// say how it asks: max_tokens, temperature (below 0: the server's own),
// effort ("low" to "max"; "": the server's own), stream (the answer comes
// as server-sent events, as it is written; true at the start), retries,
// timeout_ms, extra (more members of the request, as JSON without the
// braces).
//
// An LlmChat is a conversation: the system prompt and the messages, each
// a role and its parts (text, calls of tools, results of tools, and
// blocks of the provider that go back as they came, such as the thinking
// of a model).  chat.user(text) adds what a person says; ask adds the
// answer of the model and gives an LlmReply: why the model stopped
// (reply.stop), and the tokens it took.  chat.answer() is the text of
// the last answer.
//
// Tools.  ask takes the tools the model may call, a slice of LlmTool
// (name, description, and the JSON Schema of the arguments).  When the
// model calls some, reply.stop is LlmStopTools and the last message has
// the calls (parts of the kind LlmToolCall: id, name, and the arguments
// as JSON in text); chat.result(id, name, text, failed) adds the result of
// each, and the next ask goes on.  lib/agent.al does all of that.  A
// server that takes no tools gets them described in the system prompt
// and its calls read out of the text when llm.text_tools is true.
//
// Without waiting.  ask holds the thread until the answer is whole
// (ask_stream calls a function with every piece of text as it comes).  A
// coroutine starts the request and waits itself:
//
//   let call = llm.start(chat, tools)
//   while !call.step() {
//       let fd = call.fd()                       // -1: only time to wait for
//       if call.events() == 4 { io_wait_write_for(fd, call.wait_ms()) }
//       else { io_wait_read_for(fd, call.wait_ms()) }
//       ... call.delta() is the text that came since the last delta ...
//   }
//   match call.close(chat) { ... }               // as ask; the call is gone
//
// Errors.  An LlmError has a code (LLM_ERR_...), the status of HTTP, the
// provider's name for the error (kind) and a text; kind and text are
// good until the next request on the Llm ends.  A request that the
// server could not take for now (429, 500 and above, a lost connection)
// is sent again, llm.retries times, after the time the server names
// (Retry-After) or after a time that doubles.
//
// Anthropic's API: the system prompt and the messages are cached at the
// provider (llm.cache), the blocks of thinking go back as they came, and a
// request that a classifier declined is answered by another model when
// llm.fallbacks is true (Llm::anthropic sets it for the models that have
// it).  reply.stop is LlmStopRefusal when the model declined.
//
// An Llm, its chats and its calls are for one thread at a time.  Import
// it as import "lib/llmc.al" (it imports lib/httpc.al, lib/json.al,
// lib/sse.al, lib/vec.al, lib/os.al and lib/time.al).

import "lib/httpc.al"
import "lib/json.al"
import "lib/sse.al"
import "lib/vec.al"
import "lib/os.al"
import "lib/time.al"

// Whose API a server speaks.
enum LlmApi { LlmOpenAi, LlmAnthropic }

// Who a message is from.  LlmResults is the message with the results of
// the tools that the message before it called.
enum LlmRole { LlmSystem, LlmUser, LlmAssistant, LlmResults }

// What a part of a message is.
enum LlmKind { LlmText, LlmToolCall, LlmToolResult, LlmThinking, LlmRaw }

// Why an answer ended: the model was done, it called tools, it reached
// max_tokens, it declined, the server paused a turn that it goes on with
// when the chat is sent again, or something else (reply.reason).
enum LlmStop { LlmStopEnd, LlmStopTools, LlmStopLength, LlmStopRefusal, LlmStopPause, LlmStopOther }

const LLM_ERR_CONNECT = 1       // no connection to the server
const LLM_ERR_TIMEOUT = 2       // the server said nothing for timeout_ms
const LLM_ERR_HTTP = 3          // an answer with a status that is no success
const LLM_ERR_FORMAT = 4        // an answer that is not what the API gives
const LLM_ERR_STREAM = 5        // an answer that broke off while it came
const LLM_ERR_REFUSED = 6       // lib/agent.al: the model declined
const LLM_ERR_STEPS = 7         // lib/agent.al: too many steps for one question
const LLM_ERR_STOPPED = 8       // lib/agent.al: an answer that ended in no usable way

const LLM_SENT = 1              // the states of a call: its request is on the way, or its answer comes
const LLM_PAUSE = 2             //   it waits before the request goes again
const LLM_DONE = 3
const LLM_FAILED = 4

const LLM_IDLE_CONNS = 4        // connections that an Llm keeps open between requests

struct LlmPart {
    kind: LlmKind,
    text: string,       // LlmText: the text; LlmToolCall: the arguments, a JSON object;
                        // LlmToolResult: what the tool gave; LlmThinking: what the model shows of it
    id: string,         // LlmToolCall, LlmToolResult: the id of the call
    name: string,       // LlmToolCall, LlmToolResult: the tool
    raw: string,        // the block of the provider as JSON, which goes back as it is; "" none
    failed: bool        // LlmToolResult: the tool failed
}

struct LlmMsg {
    role: LlmRole,
    parts: *Vec<LlmPart>
}

struct LlmChat {
    system: string,
    msgs: *Vec<LlmMsg>,
    joined: string      // what answer() gave last
}

// A tool as the model is told of it.
struct LlmTool {
    name: string,
    description: string,
    schema: string,     // the JSON Schema of its arguments, an object; "" for no arguments
    raw: string         // or the whole definition as JSON (a tool that the provider runs); "" else
}

struct LlmReply {
    stop: LlmStop,
    reason: string,     // the provider's word for it; good until the next answer of the Llm
    detail: string,     // more on a refusal (its category), or ""; as reason
    calls: i64,         // the tools that the message calls
    in_tokens: i64,     // the tokens of the request, those of the provider's cache too
    out_tokens: i64,    // the tokens of the answer
    cached_tokens: i64  // of in_tokens, those that the provider had in its cache
}

struct LlmError {
    code: i64,          // LLM_ERR_...
    status: i64,        // the status of HTTP, or 0
    kind: string,       // the provider's name for the error, or ""
    text: string        // what went wrong
}

struct Llm {
    api: LlmApi,
    secure: bool,
    host: string,
    port: i64,
    base: string,           // the path in front of /chat/completions or /messages
    bad_url: bool,
    key: string,
    model: string,
    max_tokens: i64,        // the most tokens of an answer; 0: the server's own
    limit_name: string,     // the member of the request that says so
    temperature: f64,       // below 0: the server's own
    effort: string,         // "low", "medium", "high", "xhigh", "max"; "": the server's own
    stream: bool,           // the answer comes as it is written
    text_tools: bool,       // the tools go into the system prompt, and calls are read out of the text
    cache: bool,            // Anthropic: the prompt is cached at the provider
    fallbacks: bool,        // Anthropic: another model answers what a classifier declined
    eager: bool,            // Anthropic: the arguments of a call come as they are written
    version: string,        // Anthropic: the version of the API
    beta: string,           // Anthropic: values of the header anthropic-beta, with commas; "" none
    extra: string,          // more members of the request, as JSON without its braces; "" none
    retries: i64,           // how often a request goes again
    timeout_ms: i64,        // how long the server may say nothing
    cfg: *TlsConfig,        // the roots for TLS; 0: those of the system, made at the first request
    idle: *Vec<*Hc>,        // connections that are open and not in use
    doc: *LlmDoc,
    tmp: Buf,
    err_kind: Buf,
    err_text: Buf,
    reason: Buf,
    detail: Buf,
    total_in: i64,          // the tokens of all requests so far
    total_out: i64
}

// A piece of an answer that comes as a stream.
struct LlmBlock {
    kind: i64,          // 0 none yet, 1 text, 2 a call of a tool, 3 a block of Anthropic
    text: Buf,          // the text; the arguments; what the deltas of a block added
    sig: Buf,           // Anthropic: the signature of thinking
    cites: Buf,         // Anthropic: citations that came, each as JSON behind a comma
    id: Buf,
    name: Buf,
    start: Buf,         // Anthropic: the block as it started, JSON
    field: i64          // Anthropic: what the deltas add to: 0 nothing, 1 text, 2 input, 3 thinking
}

struct LlmCall {
    llm: *Llm,
    hc: *Hc,
    q: *HcReq,
    body: Buf,              // the request, kept for when it goes again
    state: i64,
    tries: i64,
    wake: i64,              // LLM_PAUSE: when it ends (time_clock_ns)
    deadline: i64,          // LLM_SENT: when the server has said nothing for too long
    seen: i64,              // how much of the answer was there at the last step
    head: bool,             // the status and the headers were looked at
    events: bool,           // the answer is a stream of events
    read: i64,              // how much of its body went into the events
    ended: bool,            // the last event came
    any: bool,              // a piece of the answer came (it cannot go again unseen)
    has_tools: bool,
    names: Buf,             // the names of the tools, each with a line feed behind it
    sse: *Sse,
    blocks: *Vec<LlmBlock>,
    text: Buf,              // the text of the answer so far
    told: i64,              // how much of it delta gave
    shown: Buf,             // at the end: the text of the answer
    msg: LlmMsg,            // at the end: the answer
    has_msg: bool,
    stop: LlmStop,
    reason: Buf,
    detail: Buf,
    in_tokens: i64,
    out_tokens: i64,
    cached_tokens: i64,
    err: i64,               // LLM_FAILED: LLM_ERR_...
    err_status: i64,
    err_kind: Buf,
    err_text: Buf
}

// === Strings ===

// A new string of the bytes, without the zero bytes among them.
fn llm_string(bytes: [u8]) (r: string) {
    let n: i64 = 0
    for c in bytes {
        if c != 0 { mut n = n + 1 }
    }
    let p: i64 = __malloc(n + 1)
    let k: i64 = 0
    for c in bytes {
        if c != 0 {
            __byte_store(p, k, c)
            mut k = k + 1
        }
    }
    __byte_store(p, n, 0)
    mut r = p
}

// A copy of s that the library owns ("" of no string).
fn llm_str(s: string) (r: string) {
    mut r = llm_string(view([u8], s, str_len(s)))
}

// The bytes of a string in the source.
fn llm_lit(s: string) (r: [u8]) {
    mut r = view([u8], s, str_len(s))
}

// true when the bytes t are the string w.
fn llm_same(t: [u8], w: string) (r: bool) {
    mut r = str_len(w) == t.len
    let i: i64 = 0
    while r && i < t.len {
        if t[i] != str_at(w, i) { mut r = false }
        mut i = i + 1
    }
}

// true when the bytes t begin with the string w.
fn llm_begins(t: [u8], w: string) (r: bool) {
    let n: i64 = str_len(w)
    mut r = t.len >= n
    let i: i64 = 0
    while r && i < n {
        if t[i] != str_at(w, i) { mut r = false }
        mut i = i + 1
    }
}

// true when the bytes t begin with the bytes w.
fn llm_starts(t: [u8], w: [u8]) (r: bool) {
    mut r = t.len >= w.len
    let i: i64 = 0
    while r && i < w.len {
        if t[i] != w[i] { mut r = false }
        mut i = i + 1
    }
}

// Where the string w begins in t at or behind from, or -1.
fn llm_find(t: [u8], w: string, from: i64) (r: i64) {
    let n: i64 = str_len(w)
    let i: i64 = from
    mut r = -1
    while r < 0 && i + n <= t.len {
        if llm_begins(t[i..], w) { mut r = i }
        mut i = i + 1
    }
}

// The buffer as a string: a zero byte behind its bytes, which stays out
// of its length.  Good until the buffer changes.
fn llm_cstr(b: *Buf) (r: string) {
    buf_byte(b, 0)
    mut b.len = b.len - 1
    mut r = b.ptr
}

// The buffer gets the bytes t in place of its own.
fn llm_set(b: *Buf, t: [u8]) {
    buf_clear(b)
    buf_add(b, t)
}

// === JSON that is read ===

// A JSON text and its tape (lib/json.al), with short names for what the
// library asks of it.  A node is a number, -1 for none; every function
// takes -1 and gives nothing for it.
struct LlmDoc {
    s: [u8],
    tape: [i64],
    ok: bool,
    tmp: Buf
}

impl LlmDoc {
    fn new() (r: *LlmDoc) {
        mut r = make(LlmDoc)
    }

    // Read the text s, which must stay while its nodes are asked for: true
    // when it is JSON.  Node 0 is the whole of it.
    fn read(self: *LlmDoc, s: [u8]) (r: bool) {
        let need: i64 = json_tape_words(s.len)
        if self.tape.len < need {
            if self.tape.len > 0 { free(self.tape) }
            mut self.tape = make([i64], need + need / 2 + 64)
        }
        mut self.s = s
        mut self.ok = json_parse(s, self.tape) > 0
        mut r = self.ok
    }

    fn kind(self: *LlmDoc, n: i64) (r: i64) {
        mut r = 0
        if self.ok && n >= 0 { mut r = json_kind(self.tape, n) }
    }

    // The member name of the object n.
    fn get(self: *LlmDoc, n: i64, name: string) (r: i64) {
        mut r = -1
        if self.kind(n) == 7 { mut r = json_member(self.s, self.tape, n, name) }
    }

    // The values of the array n, or the members of the object n.
    fn count(self: *LlmDoc, n: i64) (r: i64) {
        mut r = 0
        if self.kind(n) >= 6 { mut r = json_count(self.tape, n) }
    }

    // Value i of the array n.
    fn item(self: *LlmDoc, n: i64, i: i64) (r: i64) {
        mut r = -1
        if self.kind(n) == 6 { mut r = json_item(self.tape, n, i) }
    }

    // true when n is the string w.
    fn is(self: *LlmDoc, n: i64, w: string) (r: bool) {
        mut r = false
        if self.kind(n) == 5 { mut r = json_str_is(self.s, self.tape, n, w) == 1 }
    }

    fn int(self: *LlmDoc, n: i64) (r: i64) {
        mut r = 0
        if self.kind(n) == 4 { mut r = json_int(self.s, self.tape, n) }
    }

    // The string n, decoded, at the end of b.
    fn text_into(self: *LlmDoc, n: i64, b: *Buf) {
        if self.kind(n) == 5 {
            let m: i64 = json_str_max(self.tape, n)
            if m > 0 && buf_room(b, m) == 1 {
                let k: i64 = json_str(self.s, self.tape, n, view([u8], b.ptr + b.len, m))
                if k > 0 { mut b.len = b.len + k }
            }
        }
    }

    // The string n as bytes, good until the next call of bytes or text.
    fn bytes(self: *LlmDoc, n: i64) (r: [u8]) {
        buf_clear(&self.tmp)
        self.text_into(n, &self.tmp)
        mut r = buf_view(&self.tmp)
    }

    // The string n as a new string ("" when n is none).
    fn text(self: *LlmDoc, n: i64) (r: string) {
        mut r = llm_string(self.bytes(n))
    }

    // The node n as JSON at the end of b.
    fn json_into(self: *LlmDoc, n: i64, b: *Buf) {
        if self.kind(n) > 0 {
            json_put_node(b, self.s, self.tape, n)
        }
    }

    fn free(self: *LlmDoc) {
        if self.tape.len > 0 { free(self.tape) }
        buf_free(&self.tmp)
        free(self)
    }
}

// === JSON that is written ===

// A comma, unless the buffer ends with the bracket that opened.
fn llm_comma(b: *Buf) {
    if b.len > 0 {
        let c: i64 = __byte_load(b.ptr, b.len - 1)
        if c != '{' && c != '[' { buf_byte(b, ',') }
    }
}

// "name": as the next member of an object.
fn llm_key(b: *Buf, name: string) {
    llm_comma(b)
    json_put_key(b, name)
}

// "name":"value" as the next member.
fn llm_member(b: *Buf, name: string, value: string) {
    llm_key(b, name)
    json_put_str(b, llm_lit(value))
}

// === Messages ===

fn llm_part(kind: LlmKind, text: [u8], id: [u8], name: [u8], raw: [u8]) (r: LlmPart) {
    mut r = LlmPart {
        kind: kind,
        text: llm_string(text),
        id: llm_string(id),
        name: llm_string(name),
        raw: llm_string(raw),
        failed: false
    }
}

fn llm_part_free(p: LlmPart) {
    str_free(p.text)
    str_free(p.id)
    str_free(p.name)
    str_free(p.raw)
}

fn llm_msg_free(m: LlmMsg) {
    for p in m.parts.items() {
        llm_part_free(p)
    }
    m.parts.free()
}

// The text of a message at the end of out: its text parts, one after the
// other.
fn llm_msg_text(m: LlmMsg, out: *Buf) {
    for p in m.parts.items() {
        match p.kind {
            LlmText => buf_str(out, p.text),
            _ => {}
        }
    }
}

// The calls of tools in a message.
fn llm_msg_calls(m: LlmMsg) (r: i64) {
    mut r = 0
    for p in m.parts.items() {
        match p.kind {
            LlmToolCall => { mut r = r + 1 }
            _ => {}
        }
    }
}

impl LlmChat {
    fn new() (r: *LlmChat) {
        mut r = make(LlmChat)
        mut r.system = llm_str("")
        mut r.msgs = Vec::new()
        mut r.joined = llm_str("")
    }

    // The system prompt, which stands before the messages.
    fn set_system(self: *LlmChat, text: string) {
        str_free(self.system)
        mut self.system = llm_str(text)
    }

    // A new message of one part.
    fn add(self: *LlmChat, role: LlmRole, part: LlmPart) {
        let parts: *Vec<LlmPart> = Vec::new()
        parts.push(part)
        self.msgs.push(LlmMsg { role: role, parts: parts })
    }

    // What a person says.
    fn user(self: *LlmChat, text: string) {
        self.add(LlmUser, llm_part(LlmText, llm_lit(text), llm_lit(""), llm_lit(""), llm_lit("")))
    }

    // What the model said: for a conversation that is made up or read
    // back.  ask adds the answers of the model itself.
    fn assistant(self: *LlmChat, text: string) {
        self.add(LlmAssistant, llm_part(LlmText, llm_lit(text), llm_lit(""), llm_lit(""), llm_lit("")))
    }

    // A word of the system in the middle of the conversation.
    fn note(self: *LlmChat, text: string) {
        self.add(LlmSystem, llm_part(LlmText, llm_lit(text), llm_lit(""), llm_lit(""), llm_lit("")))
    }

    // The result of the call id of the tool name: into the message of
    // results at the end, or a new one.  failed: the tool could not do it,
    // and text says why.
    fn result(self: *LlmChat, id: string, name: string, text: string, failed: bool) {
        let p = llm_part(LlmToolResult, llm_lit(text), llm_lit(id), llm_lit(name), llm_lit(""))
        mut p.failed = failed
        let n: i64 = self.msgs.len()
        let open: bool = false
        if n > 0 {
            match self.msgs.get(n - 1).role {
                LlmResults => { mut open = true }
                _ => {}
            }
        }
        if open {
            self.msgs.get(n - 1).parts.push(p)
        } else {
            self.add(LlmResults, p)
        }
    }

    // The number of messages.
    fn len(self: *LlmChat) (r: i64) {
        mut r = self.msgs.len()
    }

    // The text of the last message when the model wrote it, else "".
    // Good until the next call of answer, or until the chat is freed.
    fn answer(self: *LlmChat) (r: string) {
        let b = make(Buf)
        let n: i64 = self.msgs.len()
        if n > 0 {
            let m = self.msgs.get(n - 1)
            match m.role {
                LlmAssistant => llm_msg_text(m, b),
                _ => {}
            }
        }
        str_free(self.joined)
        mut self.joined = llm_string(buf_view(b))
        buf_free(b)
        free(b)
        mut r = self.joined
    }

    // The calls of tools in the last message: its parts of the kind
    // LlmToolCall, in a new Vec that the caller frees (the strings stay
    // the chat's).
    fn calls(self: *LlmChat) (r: *Vec<LlmPart>) {
        mut r = Vec::new()
        let n: i64 = self.msgs.len()
        if n > 0 {
            for p in self.msgs.get(n - 1).parts.items() {
                match p.kind {
                    LlmToolCall => r.push(p),
                    _ => {}
                }
            }
        }
    }

    // The thinking of the model leaves every message: after a change of
    // the messages before it, a provider does not take it back.
    fn drop_thinking(self: *LlmChat) (r: i64) {
        mut r = 0
        for m in self.msgs.items() {
            let i: i64 = 0
            while i < m.parts.len() {
                let p = m.parts.get(i)
                let gone: bool = false
                match p.kind {
                    LlmThinking => { mut gone = true }
                    _ => {}
                }
                if gone {
                    llm_part_free(m.parts.remove(i))
                    mut r = r + 1
                } else {
                    mut i = i + 1
                }
            }
        }
    }

    // The first n messages leave the chat.
    fn drop_first(self: *LlmChat, n: i64) {
        let k: i64 = n
        if k > self.msgs.len() { mut k = self.msgs.len() }
        for i in 0..k {
            llm_msg_free(self.msgs.get(i))
        }
        let rest: i64 = self.msgs.len() - k
        for i in 0..rest {
            self.msgs.set(i, self.msgs.get(i + k))
        }
        while self.msgs.len() > rest {
            self.msgs.pop()
        }
    }

    // No messages; the system prompt stays.
    fn clear(self: *LlmChat) {
        self.drop_first(self.msgs.len())
    }

    // Gives the memory back; self must not be used afterwards.
    fn free(self: *LlmChat) {
        self.clear()
        self.msgs.free()
        str_free(self.system)
        str_free(self.joined)
        free(self)
    }

    // The chat as JSON at the end of b, to keep it in a file:
    // {"system":"...","messages":[{"role":"user","parts":[{"kind":"text",
    // "text":"..."}]}, ...]}.  LlmChat::load reads it back.
    fn save(self: *LlmChat, b: *Buf) {
        buf_byte(b, '{')
        llm_member(b, "system", self.system)
        llm_key(b, "messages")
        buf_byte(b, '[')
        for m in self.msgs.items() {
            llm_comma(b)
            buf_byte(b, '{')
            llm_member(b, "role", llm_role_name(m.role))
            llm_key(b, "parts")
            buf_byte(b, '[')
            for p in m.parts.items() {
                llm_comma(b)
                buf_byte(b, '{')
                llm_member(b, "kind", llm_kind_name(p.kind))
                llm_member(b, "text", p.text)
                if str_len(p.id) > 0 { llm_member(b, "id", p.id) }
                if str_len(p.name) > 0 { llm_member(b, "name", p.name) }
                if str_len(p.raw) > 0 { llm_member(b, "raw", p.raw) }
                if p.failed {
                    llm_key(b, "failed")
                    buf_str(b, "true")
                }
                buf_byte(b, '}')
            }
            buf_str(b, "]}")
        }
        buf_str(b, "]}")
    }

    // The chat that save wrote; None when the text is not one.
    fn load(text: [u8]) (r: Option<*LlmChat>) {
        let d = LlmDoc::new()
        let msgs: i64 = -1
        if d.read(text) { mut msgs = d.get(0, "messages") }
        if d.kind(msgs) != 6 {
            d.free()
            return None
        }
        let c = LlmChat::new()
        let sys = d.text(d.get(0, "system"))
        c.set_system(sys)
        str_free(sys)
        for i in 0..d.count(msgs) {
            let m: i64 = d.item(msgs, i)
            let parts: *Vec<LlmPart> = Vec::new()
            let ps: i64 = d.get(m, "parts")
            for k in 0..d.count(ps) {
                let p: i64 = d.item(ps, k)
                let part = LlmPart {
                    kind: llm_kind_of(d.bytes(d.get(p, "kind"))),
                    text: d.text(d.get(p, "text")),
                    id: d.text(d.get(p, "id")),
                    name: d.text(d.get(p, "name")),
                    raw: d.text(d.get(p, "raw")),
                    failed: d.kind(d.get(p, "failed")) == 3
                }
                parts.push(part)
            }
            c.msgs.push(LlmMsg { role: llm_role_of(d.bytes(d.get(m, "role"))), parts: parts })
        }
        d.free()
        mut r = Some(c)
    }
}

fn llm_role_name(role: LlmRole) (r: string) {
    match role {
        LlmSystem => "system",
        LlmUser => "user",
        LlmAssistant => "assistant",
        LlmResults => "results",
    }
}

fn llm_role_of(t: [u8]) (r: LlmRole) {
    mut r = LlmUser
    if llm_same(t, "system") { mut r = LlmSystem }
    if llm_same(t, "assistant") { mut r = LlmAssistant }
    if llm_same(t, "results") { mut r = LlmResults }
}

fn llm_kind_name(kind: LlmKind) (r: string) {
    match kind {
        LlmText => "text",
        LlmToolCall => "call",
        LlmToolResult => "result",
        LlmThinking => "thinking",
        LlmRaw => "raw",
    }
}

fn llm_kind_of(t: [u8]) (r: LlmKind) {
    mut r = LlmText
    if llm_same(t, "call") { mut r = LlmToolCall }
    if llm_same(t, "result") { mut r = LlmToolResult }
    if llm_same(t, "thinking") { mut r = LlmThinking }
    if llm_same(t, "raw") { mut r = LlmRaw }
}

// === The server and the model ===

// The parts of "http://host:port/path" into the Llm: false when the text
// is no such address.  [v6]:port names an address of IPv6.
fn llm_url(l: *Llm, url: string) (r: bool) {
    let t: [u8] = llm_lit(url)
    let at: i64 = 0
    mut r = false
    if llm_begins(t, "https://") {
        mut l.secure = true
        mut l.port = 443
        mut at = 8
    } else if llm_begins(t, "http://") {
        mut l.secure = false
        mut l.port = 80
        mut at = 7
    } else {
        return
    }
    let end: i64 = at
    if end < t.len && t[end] == '[' {
        while end < t.len && t[end] != ']' {
            mut end = end + 1
        }
        if end == t.len { return }
        str_free(l.host)
        mut l.host = llm_string(t[at + 1..end])
        mut end = end + 1
    } else {
        while end < t.len && t[end] != ':' && t[end] != '/' {
            mut end = end + 1
        }
        if end == at { return }
        str_free(l.host)
        mut l.host = llm_string(t[at..end])
    }
    if end < t.len && t[end] == ':' {
        mut l.port = 0
        mut end = end + 1
        while end < t.len && t[end] >= '0' && t[end] <= '9' && l.port < 65536 {
            mut l.port = l.port * 10 + (t[end] - '0')
            mut end = end + 1
        }
        if l.port < 1 || l.port > 65535 { return }
    }
    if end < t.len && t[end] != '/' { return }
    // the path, without a "/" at its end
    let stop: i64 = t.len
    while stop > end && t[stop - 1] == '/' {
        mut stop = stop - 1
    }
    for c in t[end..stop] {
        if c <= ' ' || c == '?' || c == '#' || c >= 127 { return }
    }
    str_free(l.base)
    mut l.base = llm_string(t[end..stop])
    mut r = true
}

// A key as it goes into a header: up to its first space or control
// character (a key read from a file ends with a line feed).
fn llm_key_text(key: string) (r: string) {
    let t: [u8] = llm_lit(key)
    let n: i64 = 0
    while n < t.len && t[n] > ' ' && t[n] < 127 {
        mut n = n + 1
    }
    mut r = llm_string(t[0..n])
}

// The models of Anthropic whose refusals another model can answer in
// the same request (the parameter fallbacks).
fn llm_has_fallbacks(model: string) (r: bool) {
    let t: [u8] = llm_lit(model)
    mut r = llm_begins(t, "claude-fable-5") || llm_begins(t, "claude-mythos-5") ||
        llm_begins(t, "claude-opus-5") || llm_begins(t, "claude-sonnet-5-5") ||
        llm_begins(t, "claude-sonnet-5-6")
}

impl Llm {
    fn blank(api: LlmApi, key: string, model: string) (r: *Llm) {
        mut r = make(Llm)
        mut r.api = api
        mut r.host = llm_str("")
        mut r.base = llm_str("")
        mut r.key = llm_key_text(key)
        mut r.model = llm_str(model)
        mut r.max_tokens = 16000
        mut r.limit_name = "max_tokens"
        mut r.temperature = -1.0
        mut r.effort = ""
        mut r.stream = true
        mut r.version = "2026-10-21"
        mut r.beta = ""
        mut r.extra = ""
        mut r.retries = 2
        mut r.timeout_ms = 600000
        mut r.idle = Vec::new()
        mut r.doc = LlmDoc::new()
    }

    // A server with the chat completions of OpenAI at url, which ends
    // before /chat/completions ("https://api.openai.com/v1",
    // "http://127.0.0.1:8080/v1").  key is "" for a server that asks for
    // none.
    fn openai(url: string, key: string, model: string) (r: *Llm) {
        mut r = Llm::blank(LlmOpenAi, key, model)
        mut r.bad_url = !llm_url(r, url)
        // OpenAI's own models take the limit under its newer name
        if str_ends(r.host, "openai.com") { mut r.limit_name = "max_completion_tokens" }
    }

    // The Messages API of Anthropic.
    fn anthropic(key: string, model: string) (r: *Llm) {
        mut r = Llm::blank(LlmAnthropic, key, model)
        mut r.bad_url = !llm_url(r, "https://api.anthropic.com/v1")
        mut r.cache = true
        mut r.eager = true
        mut r.fallbacks = llm_has_fallbacks(model)
    }

    // A server with the Messages API at url, which ends before /messages.
    fn anthropic_at(url: string, key: string, model: string) (r: *Llm) {
        mut r = Llm::blank(LlmAnthropic, key, model)
        mut r.bad_url = !llm_url(r, url)
    }

    // The server and the model that the environment names; None when it
    // names none.  LLM_URL is a server with OpenAI's API, or with
    // Anthropic's when LLM_API is "anthropic", with the key LLM_KEY and
    // the model LLM_MODEL; LLM_TOOLS=text is for a server that takes no
    // tools (text_tools).  Without it, ANTHROPIC_API_KEY is Anthropic
    // (ANTHROPIC_MODEL, else claude-opus-5-6; ANTHROPIC_BASE_URL for
    // another address), and OPENAI_API_KEY with OPENAI_MODEL is OpenAI
    // (OPENAI_BASE_URL for another address).
    fn from_env() (r: Option<*Llm>) {
        let url: string = os_env("LLM_URL")
        if url != 0 {
            let key: string = os_env("LLM_KEY")
            if key == 0 { mut key = "" }
            let model: string = os_env("LLM_MODEL")
            if model == 0 { mut model = "default" }
            let api: string = os_env("LLM_API")
            let l: *Llm = 0
            if api != 0 && api == "anthropic" {
                mut l = Llm::anthropic_at(url, key, model)
            } else {
                mut l = Llm::openai(url, key, model)
            }
            let tools: string = os_env("LLM_TOOLS")
            if tools != 0 && tools == "text" { mut l.text_tools = true }
            return Some(l)
        }
        let akey: string = os_env("ANTHROPIC_API_KEY")
        if akey != 0 && str_len(akey) > 0 {
            let model: string = os_env("ANTHROPIC_MODEL")
            if model == 0 { mut model = "claude-opus-5-6" }
            let l = Llm::anthropic(akey, model)
            let at: string = os_env("ANTHROPIC_BASE_URL")
            if at != 0 && str_len(at) > 0 {
                // the address of the API without its /v1, as the SDKs take it
                let whole: string = str_cat(at, "/v1")
                if str_ends(at, "/") { mut whole = str_cat(at, "v1") }
                mut l.bad_url = !llm_url(l, whole)
                str_free(whole)
            }
            return Some(l)
        }
        let okey: string = os_env("OPENAI_API_KEY")
        let omodel: string = os_env("OPENAI_MODEL")
        if okey != 0 && str_len(okey) > 0 && omodel != 0 {
            let at: string = os_env("OPENAI_BASE_URL")
            if at == 0 || str_len(at) == 0 { mut at = "https://api.openai.com/v1" }
            return Some(Llm::openai(at, okey, omodel))
        }
        None
    }

    // A connection for a request: one that is open and not in use, or a
    // new one.
    fn conn(self: *Llm) (r: *Hc) {
        mut r = 0
        while r == 0 && self.idle.len() > 0 {
            match self.idle.pop() {
                Some(c) => {
                    // one that the server has closed while it waited is given back
                    if net_gone(hc_fd(c)) == 1 { hc_end(c) } else { mut r = c }
                }
                None => {}
            }
        }
        if r == 0 {
            let cfg: *TlsConfig = 0
            if self.secure {
                if self.cfg == 0 {
                    mut self.cfg = tls_config()
                    tls_config_system_roots(self.cfg)
                }
                mut cfg = self.cfg
            }
            mut r = hc_new(cfg, self.host, self.port)
        }
    }

    // A connection that a request is done with: kept when it is still
    // open, else given back.
    fn done_conn(self: *Llm, c: *Hc, keep: bool) {
        if keep && c.fd >= 0 && c.state == 3 && c.first == 0 && self.idle.len() < LLM_IDLE_CONNS {
            self.idle.push(c)
        } else {
            hc_end(c)
        }
    }

    // Start a request: the chat with the tools (an empty slice for none)
    // goes to the model.  The chat must not change until the call is
    // closed.
    fn start(self: *Llm, chat: *LlmChat, tools: [LlmTool]) (r: *LlmCall) {
        let c = make(LlmCall)
        mut c.llm = self
        mut c.sse = Sse::new()
        mut c.blocks = Vec::new()
        mut c.has_tools = tools.len > 0
        for t in tools {
            if str_len(t.name) > 0 {
                buf_str(&c.names, t.name)
                buf_byte(&c.names, '\n')
            }
        }
        buf_init(&c.body, 4096)
        llm_body(self, chat, tools, &c.body)
        if self.bad_url {
            c.fail(LLM_ERR_CONNECT, 0, "", "the address of the server is none: it is http://HOST[:PORT][/PATH] or https://...")
        } else {
            c.send()
        }
        mut r = c
    }

    // Ask the model and wait for its answer, which becomes the last
    // message of the chat.
    fn ask(self: *Llm, chat: *LlmChat, tools: [LlmTool]) (r: Result<LlmReply, LlmError>) {
        let call = self.start(chat, tools)
        while !call.step() {
            call.wait()
        }
        call.close(chat)
    }

    // As ask; on_text gets every piece of the text of the answer as it
    // comes.
    fn ask_stream(self: *Llm, chat: *LlmChat, tools: [LlmTool], on_text: fn([u8])) (r: Result<LlmReply, LlmError>) {
        let call = self.start(chat, tools)
        let go: bool = true
        while go {
            mut go = !call.step()
            let d: [u8] = call.delta()
            if d.len > 0 { on_text(d) }
            if go { call.wait() }
        }
        call.close(chat)
    }

    // One question, one answer, with no chat to keep: the answer as a new
    // string, which str_free gives back.
    fn prompt(self: *Llm, system: string, text: string) (r: Result<string, LlmError>) {
        let chat = LlmChat::new()
        chat.set_system(system)
        chat.user(text)
        let asked = self.ask(chat, llm_no_tools())
        let out: string = llm_str(chat.answer())
        chat.free()
        match asked {
            Ok(reply) => Ok(out),
            Err(e) => {
                str_free(out)
                Err(e)
            }
        }
    }

    // Closes the connections that wait, and gives the memory back; self
    // must not be used afterwards.  Its calls are closed before.
    fn free(self: *Llm) {
        for c in self.idle.items() {
            hc_end(c)
        }
        self.idle.free()
        self.doc.free()
        buf_free(&self.tmp)
        buf_free(&self.err_kind)
        buf_free(&self.err_text)
        buf_free(&self.reason)
        buf_free(&self.detail)
        str_free(self.host)
        str_free(self.base)
        str_free(self.key)
        str_free(self.model)
        free(self)
    }
}

let g_llm_none: [LlmTool]

// No tools: the empty slice that ask takes.
fn llm_no_tools() (r: [LlmTool]) {
    mut r = g_llm_none
}

// === The request ===

// The schema of a tool at the end of b: its own when that is a JSON
// object, else one of an object without members.
fn llm_put_schema(l: *Llm, schema: string, b: *Buf) {
    let s: [u8] = llm_lit(schema)
    if s.len > 0 && l.doc.read(s) && l.doc.kind(0) == 7 {
        buf_add(b, s)
    } else {
        buf_str(b, "{\"type\":\"object\",\"properties\":{}}")
    }
}

// The arguments of a call at the end of b: its own when they are a JSON
// object, else an empty one.
fn llm_put_args(l: *Llm, args: string, b: *Buf) {
    let s: [u8] = llm_lit(args)
    if s.len > 0 && l.doc.read(s) && l.doc.kind(0) == 7 {
        buf_add(b, s)
    } else {
        buf_str(b, "{}")
    }
}

// The system prompt at the end of out, and behind it, when the tools go
// as text, what they are and how the model calls one.
fn llm_system_text(l: *Llm, chat: *LlmChat, tools: [LlmTool], out: *Buf) {
    buf_str(out, chat.system)
    if l.text_tools && tools.len > 0 {
        if out.len > 0 { buf_str(out, "\n\n") }
        buf_str(out, "# Tools\n\nYou can call the tools below. Each line is one tool: its name, what it does, and the JSON Schema of its arguments.\n\n")
        for t in tools {
            if str_len(t.raw) == 0 {
                buf_byte(out, '{')
                llm_member(out, "name", t.name)
                llm_member(out, "description", t.description)
                llm_key(out, "parameters")
                llm_put_schema(l, t.schema, out)
                buf_str(out, "}\n")
            }
        }
        buf_str(out, "\nTo call a tool, write a block of exactly this form, and nothing else in that message:\n\n```tool_call\n{\"name\": \"TOOL_NAME\", \"arguments\": {\"ARGUMENT\": \"VALUE\"}}\n```\n\nThe block begins with ```tool_call, holds one JSON object with the name of the tool and its arguments, and ends with ```. Do not write code, and do not make up the result: the next message gives you the result in a tool_result block, and then you answer, or call another tool. Call a tool only when the answer needs it, and never write a tool_result block yourself.")
    }
}

// The calls of an assistant message as text, for a server that takes no
// tools: a tool_call block for each.
fn llm_calls_text(l: *Llm, m: LlmMsg, out: *Buf) {
    for p in m.parts.items() {
        match p.kind {
            LlmToolCall => {
                if out.len > 0 { buf_byte(out, '\n') }
                buf_str(out, "```tool_call\n{")
                llm_member(out, "name", p.name)
                llm_key(out, "arguments")
                llm_put_args(l, p.text, out)
                buf_str(out, "}\n```")
            }
            _ => {}
        }
    }
}

// The results of tools as text, for a server that takes no tools.
fn llm_results_text(m: LlmMsg, out: *Buf) {
    for p in m.parts.items() {
        match p.kind {
            LlmToolResult => {
                if out.len > 0 { buf_byte(out, '\n') }
                buf_str(out, "```tool_result\n{")
                llm_member(out, "name", p.name)
                if p.failed {
                    llm_member(out, "error", p.text)
                } else {
                    llm_member(out, "result", p.text)
                }
                buf_str(out, "}\n```")
            }
            _ => {}
        }
    }
}

// {"role":"ROLE","content":"TEXT"} as the next value.
fn llm_plain_msg(b: *Buf, role: string, text: [u8]) {
    llm_comma(b)
    buf_byte(b, '{')
    llm_member(b, "role", role)
    llm_key(b, "content")
    json_put_str(b, text)
    buf_byte(b, '}')
}

// One message in the form of OpenAI's chat completions.
fn llm_openai_msg(l: *Llm, m: LlmMsg, b: *Buf, t: *Buf) {
    buf_clear(t)
    match m.role {
        LlmSystem => {
            llm_msg_text(m, t)
            llm_plain_msg(b, "system", buf_view(t))
        }
        LlmUser => {
            llm_msg_text(m, t)
            llm_plain_msg(b, "user", buf_view(t))
        }
        LlmAssistant => {
            llm_msg_text(m, t)
            if l.text_tools {
                llm_calls_text(l, m, t)
                llm_plain_msg(b, "assistant", buf_view(t))
            } else {
                let calls: i64 = llm_msg_calls(m)
                llm_comma(b)
                buf_str(b, "{\"role\":\"assistant\",\"content\":")
                if t.len == 0 && calls > 0 {
                    buf_str(b, "null")
                } else {
                    json_put_str(b, buf_view(t))
                }
                if calls > 0 {
                    buf_str(b, ",\"tool_calls\":[")
                    for p in m.parts.items() {
                        match p.kind {
                            LlmToolCall => {
                                llm_comma(b)
                                buf_byte(b, '{')
                                llm_member(b, "id", p.id)
                                llm_member(b, "type", "function")
                                llm_key(b, "function")
                                buf_byte(b, '{')
                                llm_member(b, "name", p.name)
                                // the arguments are a string that holds JSON
                                buf_clear(t)
                                llm_put_args(l, p.text, t)
                                llm_key(b, "arguments")
                                json_put_str(b, buf_view(t))
                                buf_str(b, "}}")
                            }
                            _ => {}
                        }
                    }
                    buf_byte(b, ']')
                }
                buf_byte(b, '}')
            }
        }
        LlmResults => {
            if l.text_tools {
                llm_results_text(m, t)
                llm_plain_msg(b, "user", buf_view(t))
            } else {
                for p in m.parts.items() {
                    match p.kind {
                        LlmToolResult => {
                            llm_comma(b)
                            buf_byte(b, '{')
                            llm_member(b, "role", "tool")
                            llm_member(b, "tool_call_id", p.id)
                            llm_member(b, "content", p.text)
                            buf_byte(b, '}')
                        }
                        _ => {}
                    }
                }
            }
        }
    }
}

// The request in the form of OpenAI's chat completions.
fn llm_openai_body(l: *Llm, chat: *LlmChat, tools: [LlmTool], b: *Buf) {
    let t = make(Buf)
    buf_byte(b, '{')
    llm_member(b, "model", l.model)
    llm_key(b, "messages")
    buf_byte(b, '[')
    llm_system_text(l, chat, tools, t)
    if t.len > 0 { llm_plain_msg(b, "system", buf_view(t)) }
    for m in chat.msgs.items() {
        llm_openai_msg(l, m, b, t)
    }
    buf_byte(b, ']')
    if tools.len > 0 && !l.text_tools {
        llm_key(b, "tools")
        buf_byte(b, '[')
        for tool in tools {
            llm_comma(b)
            if str_len(tool.raw) > 0 {
                buf_str(b, tool.raw)
            } else {
                buf_str(b, "{\"type\":\"function\",\"function\":{")
                llm_member(b, "name", tool.name)
                llm_member(b, "description", tool.description)
                llm_key(b, "parameters")
                llm_put_schema(l, tool.schema, b)
                buf_str(b, "}}")
            }
        }
        buf_byte(b, ']')
    }
    if l.max_tokens > 0 {
        llm_key(b, l.limit_name)
        buf_num(b, l.max_tokens)
    }
    if l.temperature >= 0.0 {
        llm_key(b, "temperature")
        let x: string = str_of_f64(l.temperature)
        buf_str(b, x)
        str_free(x)
    }
    if str_len(l.effort) > 0 { llm_member(b, "reasoning_effort", l.effort) }
    if l.stream {
        llm_key(b, "stream")
        buf_str(b, "true")
        llm_key(b, "stream_options")
        buf_str(b, "{\"include_usage\":true}")
    }
    if str_len(l.extra) > 0 {
        llm_comma(b)
        buf_str(b, l.extra)
    }
    buf_byte(b, '}')
    buf_free(t)
    free(t)
}

// {"type":"text","text":TEXT} as the next block.
fn llm_text_block(b: *Buf, text: [u8]) {
    llm_comma(b)
    buf_str(b, "{\"type\":\"text\",\"text\":")
    json_put_str(b, text)
    buf_byte(b, '}')
}

// One message in the form of Anthropic's Messages API.  A message that
// has nothing to say is left out, since the API takes no empty one.
fn llm_anthropic_msg(l: *Llm, m: LlmMsg, b: *Buf, t: *Buf) {
    buf_clear(t)
    match m.role {
        LlmSystem => {
            llm_msg_text(m, t)
            if t.len > 0 { llm_plain_msg(b, "system", buf_view(t)) }
        }
        LlmUser => {
            llm_msg_text(m, t)
            if t.len > 0 {
                llm_comma(b)
                buf_str(b, "{\"role\":\"user\",\"content\":[")
                llm_text_block(b, buf_view(t))
                buf_str(b, "]}")
            }
        }
        LlmAssistant => {
            // the blocks into t first: an answer without one is left out
            for p in m.parts.items() {
                match p.kind {
                    LlmText => {
                        if str_len(p.raw) > 0 {
                            llm_comma(t)
                            buf_str(t, p.raw)
                        } else if str_len(p.text) > 0 {
                            llm_text_block(t, llm_lit(p.text))
                        }
                    }
                    LlmToolCall => {
                        if !l.text_tools {
                            llm_comma(t)
                            buf_str(t, "{\"type\":\"tool_use\"")
                            llm_member(t, "id", p.id)
                            llm_member(t, "name", p.name)
                            llm_key(t, "input")
                            llm_put_args(l, p.text, t)
                            buf_byte(t, '}')
                        }
                    }
                    LlmThinking => {
                        if str_len(p.raw) > 0 {
                            llm_comma(t)
                            buf_str(t, p.raw)
                        }
                    }
                    LlmRaw => {
                        if str_len(p.raw) > 0 {
                            llm_comma(t)
                            buf_str(t, p.raw)
                        }
                    }
                    LlmToolResult => {}
                }
            }
            if l.text_tools && llm_msg_calls(m) > 0 {
                let calls = make(Buf)
                llm_calls_text(l, m, calls)
                llm_text_block(t, buf_view(calls))
                buf_free(calls)
                free(calls)
            }
            if t.len > 0 {
                llm_comma(b)
                buf_str(b, "{\"role\":\"assistant\",\"content\":[")
                buf_add(b, buf_view(t))
                buf_str(b, "]}")
            }
        }
        LlmResults => {
            if l.text_tools {
                llm_results_text(m, t)
                if t.len > 0 {
                    llm_comma(b)
                    buf_str(b, "{\"role\":\"user\",\"content\":[")
                    llm_text_block(b, buf_view(t))
                    buf_str(b, "]}")
                }
            } else {
                for p in m.parts.items() {
                    match p.kind {
                        LlmToolResult => {
                            llm_comma(t)
                            buf_str(t, "{\"type\":\"tool_result\"")
                            llm_member(t, "tool_use_id", p.id)
                            llm_member(t, "content", p.text)
                            if p.failed {
                                llm_key(t, "is_error")
                                buf_str(t, "true")
                            }
                            buf_byte(t, '}')
                        }
                        _ => {}
                    }
                }
                if t.len > 0 {
                    llm_comma(b)
                    buf_str(b, "{\"role\":\"user\",\"content\":[")
                    buf_add(b, buf_view(t))
                    buf_str(b, "]}")
                }
            }
        }
    }
}

// The request in the form of Anthropic's Messages API.
fn llm_anthropic_body(l: *Llm, chat: *LlmChat, tools: [LlmTool], b: *Buf) {
    let t = make(Buf)
    buf_byte(b, '{')
    llm_member(b, "model", l.model)
    llm_key(b, "max_tokens")
    if l.max_tokens > 0 { buf_num(b, l.max_tokens) } else { buf_num(b, 16000) }
    llm_system_text(l, chat, tools, t)
    if t.len > 0 {
        llm_key(b, "system")
        json_put_str(b, buf_view(t))
    }
    llm_key(b, "messages")
    buf_byte(b, '[')
    for m in chat.msgs.items() {
        llm_anthropic_msg(l, m, b, t)
    }
    buf_byte(b, ']')
    if tools.len > 0 && !l.text_tools {
        llm_key(b, "tools")
        buf_byte(b, '[')
        for tool in tools {
            llm_comma(b)
            if str_len(tool.raw) > 0 {
                buf_str(b, tool.raw)
            } else {
                buf_byte(b, '{')
                llm_member(b, "name", tool.name)
                llm_member(b, "description", tool.description)
                llm_key(b, "input_schema")
                llm_put_schema(l, tool.schema, b)
                if l.eager && l.stream {
                    llm_key(b, "eager_input_streaming")
                    buf_str(b, "true")
                }
                buf_byte(b, '}')
            }
        }
        buf_byte(b, ']')
    }
    if l.temperature >= 0.0 {
        llm_key(b, "temperature")
        let x: string = str_of_f64(l.temperature)
        buf_str(b, x)
        str_free(x)
    }
    if str_len(l.effort) > 0 {
        llm_key(b, "output_config")
        buf_byte(b, '{')
        llm_member(b, "effort", l.effort)
        buf_byte(b, '}')
    }
    if l.cache {
        llm_key(b, "cache_control")
        buf_str(b, "{\"type\":\"ephemeral\"}")
    }
    if l.fallbacks { llm_member(b, "fallbacks", "default") }
    if l.stream {
        llm_key(b, "stream")
        buf_str(b, "true")
    }
    if str_len(l.extra) > 0 {
        llm_comma(b)
        buf_str(b, l.extra)
    }
    buf_byte(b, '}')
    buf_free(t)
    free(t)
}

// The request for the chat and the tools, at the end of b.
fn llm_body(l: *Llm, chat: *LlmChat, tools: [LlmTool], b: *Buf) {
    match l.api {
        LlmOpenAi => llm_openai_body(l, chat, tools, b),
        LlmAnthropic => llm_anthropic_body(l, chat, tools, b),
    }
}

// === The answer ===

// A block of Anthropic's content (node n of d) as a part.
fn llm_anthropic_part(d: *LlmDoc, n: i64) (r: LlmPart) {
    let ty: i64 = d.get(n, "type")
    let raw = make(Buf)
    d.json_into(n, raw)
    if d.is(ty, "text") {
        // its text alone says all, unless it cites something
        let text: string = d.text(d.get(n, "text"))
        let keep: [u8] = llm_lit("")
        if d.kind(d.get(n, "citations")) == 6 { mut keep = buf_view(raw) }
        mut r = llm_part(LlmText, llm_lit(text), llm_lit(""), llm_lit(""), keep)
        str_free(text)
    } else if d.is(ty, "tool_use") {
        let id: string = d.text(d.get(n, "id"))
        let name: string = d.text(d.get(n, "name"))
        let args = make(Buf)
        d.json_into(d.get(n, "input"), args)
        mut r = llm_part(LlmToolCall, buf_view(args), llm_lit(id), llm_lit(name), llm_lit(""))
        str_free(id)
        str_free(name)
        buf_free(args)
        free(args)
    } else if d.is(ty, "thinking") || d.is(ty, "redacted_thinking") {
        let text: string = d.text(d.get(n, "thinking"))
        mut r = llm_part(LlmThinking, llm_lit(text), llm_lit(""), llm_lit(""), buf_view(raw))
        str_free(text)
    } else {
        mut r = llm_part(LlmRaw, llm_lit(""), llm_lit(""), llm_lit(""), buf_view(raw))
    }
    buf_free(raw)
    free(raw)
}

// A block that came as a stream, put together again as JSON at the end
// of out: the block as it started, with what its deltas added.  false
// when the arguments of a call are no JSON object (they are {} in out
// then).
fn llm_block_json(d: *LlmDoc, k: *LlmBlock, out: *Buf) (r: bool) {
    mut r = true
    let name: string = ""
    if k.field == 1 { mut name = "text" }
    if k.field == 2 { mut name = "input" }
    if k.field == 3 { mut name = "thinking" }
    // the arguments first, since d is needed for the start afterwards
    let args_ok: bool = true
    if k.field == 2 {
        mut args_ok = k.text.len > 0 && d.read(buf_view(&k.text)) && d.kind(0) == 7
        if k.text.len == 0 { mut args_ok = true }
    }
    if !d.read(buf_view(&k.start)) || d.kind(0) != 7 {
        buf_str(out, "{\"type\":\"text\",\"text\":\"\"}")
        return false
    }
    let put_field: bool = k.field == 0
    let put_sig: bool = k.sig.len == 0
    let put_cites: bool = k.cites.len == 0
    let node: i64 = 1
    let end: i64 = json_next(d.tape, 0)
    buf_byte(out, '{')
    while node < end {
        let value: i64 = node + 1
        llm_comma(out)
        d.json_into(node, out)
        buf_byte(out, ':')
        if k.field != 0 && d.is(node, name) {
            if k.field == 2 {
                if k.text.len > 0 && args_ok { buf_add(out, buf_view(&k.text)) } else { buf_str(out, "{}") }
            } else {
                // the text of the start, then what came
                let whole = make(Buf)
                d.text_into(value, whole)
                buf_add(whole, buf_view(&k.text))
                json_put_str(out, buf_view(whole))
                buf_free(whole)
                free(whole)
            }
            mut put_field = true
        } else if k.sig.len > 0 && d.is(node, "signature") {
            json_put_str(out, buf_view(&k.sig))
            mut put_sig = true
        } else if k.cites.len > 0 && d.is(node, "citations") {
            buf_byte(out, '[')
            buf_add(out, buf_view(&k.cites)[1..])
            buf_byte(out, ']')
            mut put_cites = true
        } else {
            d.json_into(value, out)
        }
        mut node = json_next(d.tape, value)
    }
    if !put_field {
        llm_key(out, name)
        if k.field == 2 {
            if k.text.len > 0 && args_ok { buf_add(out, buf_view(&k.text)) } else { buf_str(out, "{}") }
        } else {
            json_put_str(out, buf_view(&k.text))
        }
    }
    if !put_sig {
        llm_key(out, "signature")
        json_put_str(out, buf_view(&k.sig))
    }
    if !put_cites {
        llm_key(out, "citations")
        buf_byte(out, '[')
        buf_add(out, buf_view(&k.cites)[1..])
        buf_byte(out, ']')
    }
    buf_byte(out, '}')
    mut r = args_ok
}

// What OpenAI's finish_reason, or Anthropic's stop_reason, means.
fn llm_stop_of(t: [u8]) (r: LlmStop) {
    mut r = LlmStopOther
    if llm_same(t, "stop") || llm_same(t, "end_turn") || llm_same(t, "stop_sequence") || t.len == 0 { mut r = LlmStopEnd }
    if llm_same(t, "tool_calls") || llm_same(t, "function_call") || llm_same(t, "tool_use") { mut r = LlmStopTools }
    if llm_same(t, "length") || llm_same(t, "max_tokens") { mut r = LlmStopLength }
    if llm_same(t, "content_filter") || llm_same(t, "refusal") { mut r = LlmStopRefusal }
    if llm_same(t, "pause_turn") { mut r = LlmStopPause }
}

// true when name is one of the names, each of which ends with a line
// feed.
fn llm_name_known(names: [u8], name: [u8]) (r: bool) {
    let at: i64 = 0
    mut r = false
    while at < names.len {
        let e: i64 = at
        while e < names.len && names[e] != '\n' {
            mut e = e + 1
        }
        if e - at == name.len && llm_starts(names[at..e], name) { mut r = true }
        mut at = e + 1
    }
}

// One call that a model wrote as text: the JSON object body with "name"
// and "arguments" (or "parameters"; without either, its other members
// are the arguments) becomes a part of parts, whose id is call_N.  false
// when body is no such object, or, with names, names no tool of them.
fn llm_text_call(d: *LlmDoc, body: [u8], names: [u8], parts: *Vec<LlmPart>, n: i64) (r: bool) {
    let name: i64 = -1
    let root: i64 = 0
    mut r = false
    if d.read(body) {
        // the call itself, or an object around it: {"tool_call": {...}}
        let inner: i64 = d.get(0, "tool_call")
        if d.kind(inner) == 7 { mut root = inner }
        mut name = d.get(root, "name")
    }
    if d.kind(name) != 5 { return }
    let args: i64 = d.get(root, "arguments")
    if args < 0 { mut args = d.get(root, "parameters") }
    let nm: string = d.text(name)
    if names.len == 0 || (llm_name_known(names, llm_lit(nm)) && (args < 0 || d.kind(args) == 7)) {
        let j = make(Buf)
        if d.kind(args) == 7 {
            d.json_into(args, j)
        } else {
            // no arguments of their own: the members beside the name are
            // the arguments ({"name": "get_weather", "city": "Paris"})
            buf_byte(j, '{')
            let k: i64 = root + 1
            for m in 0..d.count(root) {
                let v: i64 = json_next(d.tape, k)
                if !d.is(k, "name") {
                    llm_comma(j)
                    d.json_into(k, j)
                    buf_byte(j, ':')
                    d.json_into(v, j)
                }
                mut k = json_next(d.tape, v)
            }
            buf_byte(j, '}')
        }
        let id = make(Buf)
        buf_str(id, "call_")
        buf_num(id, n)
        parts.push(llm_part(LlmToolCall, buf_view(j), buf_view(id), llm_lit(nm), llm_lit("")))
        buf_free(j)
        free(j)
        buf_free(id)
        free(id)
        mut r = true
    }
    str_free(nm)
}

fn llm_name_byte(c: i64) (r: bool) {
    mut r = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_'
}

// Where the name of an argument and its colon end, when they stand at
// t[at] behind spaces ("city:"), else -1.
fn llm_loose_name(t: [u8], at: i64) (r: i64) {
    let i: i64 = at
    while i < t.len && (t[i] == ' ' || t[i] == '\n') {
        mut i = i + 1
    }
    let from: i64 = i
    while i < t.len && llm_name_byte(t[i]) {
        mut i = i + 1
    }
    mut r = -1
    if i > from && i < t.len && t[i] == ':' { mut r = i + 1 }
}

// One value that a model wrote without the marks of JSON, as JSON at the
// end of out: a number, true, false and null as they are, anything else
// as a string (without quotes around it, and without the mark <|"|>
// that a model puts there).
fn llm_loose_value(v: [u8], out: *Buf) {
    let a: i64 = 0
    let e: i64 = v.len
    while a < e && (v[a] == ' ' || v[a] == '\n') {
        mut a = a + 1
    }
    while e > a && (v[e - 1] == ' ' || v[e - 1] == '\n') {
        mut e = e - 1
    }
    let go: bool = true
    while go {
        mut go = false
        if e - a >= 5 && llm_begins(v[a..e], "<|\"|>") {
            mut a = a + 5
            mut go = true
        }
        if e - a >= 5 && llm_begins(v[e - 5..e], "<|\"|>") {
            mut e = e - 5
            mut go = true
        }
    }
    if e - a >= 2 && v[a] == '"' && v[e - 1] == '"' {
        mut a = a + 1
        mut e = e - 1
    }
    let t: [u8] = v[a..e]
    // a number: digits, with a sign before and a point among them
    let digits: i64 = 0
    let points: i64 = 0
    let number: bool = t.len > 0
    for i in 0..t.len {
        if t[i] >= '0' && t[i] <= '9' {
            mut digits = digits + 1
        } else if t[i] == '.' && i > 0 && i + 1 < t.len {
            mut points = points + 1
        } else if !(t[i] == '-' && i == 0) {
            mut number = false
        }
    }
    if (number && digits > 0 && points <= 1 && digits <= 15) || llm_same(t, "true") || llm_same(t, "false") || llm_same(t, "null") {
        buf_add(out, t)
    } else {
        json_put_str(out, t)
    }
}

// The arguments of a call as a model writes them that learned another
// form than JSON, {city:Paris,days:3,tags:[a,b]}, as a JSON object at the
// end of out: names without quotes, and values without them, each up to
// the comma before the next name or to the brace that ends t.  false
// when t is not of that form.
fn llm_loose_args(t: [u8], out: *Buf) (r: bool) {
    mut r = false
    if t.len < 2 || t[0] != '{' || t[t.len - 1] != '}' { return }
    let end: i64 = t.len - 1
    buf_byte(out, '{')
    let i: i64 = 1
    while i < end && (t[i] == ' ' || t[i] == '\n') {
        mut i = i + 1
    }
    let ok: bool = true
    while i < end && ok {
        let v: i64 = llm_loose_name(t, i)
        if v < 0 {
            mut ok = false
        } else {
            // the name, without the spaces before it
            let a: i64 = i
            while t[a] == ' ' || t[a] == '\n' {
                mut a = a + 1
            }
            llm_comma(out)
            json_put_str(out, t[a..v - 1])
            buf_byte(out, ':')
            // the value: up to a comma that a name follows, or to the end
            let e: i64 = v
            let depth: i64 = 0
            let found: bool = false
            while e < end && !found {
                if t[e] == '[' { mut depth = depth + 1 }
                if t[e] == ']' && depth > 0 { mut depth = depth - 1 }
                if t[e] == ',' && depth == 0 && llm_loose_name(t, e + 1) >= 0 { mut found = true } else { mut e = e + 1 }
            }
            let value: [u8] = llm_trim_end(t[v..e])
            let first: i64 = 0
            while first < value.len && value[first] == ' ' {
                mut first = first + 1
            }
            if first < value.len && value[first] == '[' && value[value.len - 1] == ']' {
                // a list: its values between commas
                buf_byte(out, '[')
                let k: i64 = first + 1
                while k < value.len - 1 {
                    let c: i64 = k
                    while c < value.len - 1 && value[c] != ',' {
                        mut c = c + 1
                    }
                    if llm_trim_end(value[k..c]).len > 0 {
                        llm_comma(out)
                        llm_loose_value(value[k..c], out)
                    }
                    mut k = c + 1
                }
                buf_byte(out, ']')
            } else {
                llm_loose_value(value, out)
            }
            mut i = e + 1
        }
    }
    buf_byte(out, '}')
    mut r = ok
}

// The bytes without the spaces and line ends at their end.
fn llm_trim_end(t: [u8]) (r: [u8]) {
    let n: i64 = t.len
    while n > 0 && (t[n - 1] == ' ' || t[n - 1] == '\n' || t[n - 1] == '\r' || t[n - 1] == '\t') {
        mut n = n - 1
    }
    mut r = t[0..n]
}

// The calls that a model wrote into its text, for a server that takes no
// tools: blocks ```tool_call ... ``` or <tool_call> ... </tool_call>, each
// a JSON object with "name" and "arguments".  A small model leaves the
// marks out at times: so a JSON object of that form that names one of
// the tools (names) and stands at the end of the text, from the start of
// a line on, alone or in a block of ``` or ```json, is a call too, and so
// is call:NAME{...} with the arguments as JSON, or as Gemma writes them,
// {city:Paris,days:3} (llm_loose_args), and call{"name": "NAME", ...}.  The
// text before the first call goes to shown, the calls to parts (their ids
// count from n0): how many.
fn llm_text_calls(d: *LlmDoc, text: [u8], names: [u8], shown: *Buf, parts: *Vec<LlmPart>, n0: i64) (r: i64) {
    mut r = 0
    let at: i64 = 0
    let first: i64 = -1
    let go: bool = true
    while go {
        let a: i64 = llm_find(text, "```tool_call", at)
        let b: i64 = llm_find(text, "<tool_call>", at)
        let open: i64 = a
        let from: i64 = a + 12
        let close: string = "```"
        if a < 0 || (b >= 0 && b < a) {
            mut open = b
            mut from = b + 11
            mut close = "</tool_call>"
        }
        if open < 0 {
            mut go = false
        } else {
            let e: i64 = llm_find(text, close, from)
            let body: [u8] = text[from..]
            if e >= 0 { mut body = text[from..e] }
            if llm_text_call(d, body, llm_lit(""), parts, n0 + r) {
                if first < 0 { mut first = open }
                mut r = r + 1
            }
            if e < 0 {
                mut go = false
            } else {
                mut at = e + str_len(close)
            }
        }
    }
    if r == 0 && names.len > 0 {
        // without the marks: an object at the end, from the start of a line
        let whole: [u8] = llm_trim_end(text)
        if whole.len >= 3 && llm_starts(whole[whole.len - 3..], llm_lit("```")) {
            mut whole = llm_trim_end(whole[0..whole.len - 3])
        }
        let i: i64 = 0
        while i < whole.len && r == 0 {
            if i == 0 || whole[i - 1] == '\n' {
                // call:NAME{...}, as a model writes it that learned its calls so
                let rest: [u8] = whole[i..]
                if llm_begins(rest, "call{") || llm_begins(rest, "call:{") {
                    // call{"name": "NAME", ...}: the object behind the word
                    let open: i64 = 4
                    if rest[open] == ':' { mut open = 5 }
                    if llm_text_call(d, rest[open..], names, parts, n0) {
                        mut r = 1
                        mut first = i
                    }
                } else if llm_begins(rest, "call:") {
                    let brace: i64 = 5
                    while brace < rest.len && rest[brace] != '{' && rest[brace] != '\n' {
                        mut brace = brace + 1
                    }
                    if brace < rest.len && rest[brace] == '{' && llm_name_known(names, rest[5..brace]) {
                        let j = make(Buf)
                        buf_str(j, "{\"name\":")
                        json_put_str(j, rest[5..brace])
                        buf_str(j, ",\"arguments\":")
                        buf_add(j, rest[brace..])
                        buf_byte(j, '}')
                        if llm_text_call(d, buf_view(j), names, parts, n0) {
                            mut r = 1
                            mut first = i
                        } else {
                            // the arguments in the form of the model's own: {city:Paris}
                            buf_clear(j)
                            buf_str(j, "{\"name\":")
                            json_put_str(j, rest[5..brace])
                            buf_str(j, ",\"arguments\":")
                            if llm_loose_args(rest[brace..], j) {
                                buf_byte(j, '}')
                                if llm_text_call(d, buf_view(j), names, parts, n0) {
                                    mut r = 1
                                    mut first = i
                                }
                            }
                        }
                        buf_free(j)
                        free(j)
                    }
                }
            }
            if r == 0 && whole[i] == '{' && (i == 0 || whole[i - 1] == '\n') {
                if llm_text_call(d, whole[i..], names, parts, n0) {
                    mut r = 1
                    mut first = i
                    // the line before it that opens a block, or names one without
                    // its marks, is no text
                    let before: [u8] = llm_trim_end(text[0..i])
                    let line: i64 = before.len
                    while line > 0 && before[line - 1] != '\n' {
                        mut line = line - 1
                    }
                    let word: [u8] = before[line..]
                    while word.len > 0 && word[0] == '`' {
                        mut word = word[1..]
                    }
                    if word.len == 0 || llm_same(word, "json") || llm_same(word, "tool_call") { mut first = line }
                }
            }
            mut i = i + 1
        }
    }
    let keep: [u8] = text
    if first >= 0 { mut keep = llm_trim_end(text[0..first]) }
    buf_add(shown, keep)
}

// How much of the text of an answer may be shown while it comes, when
// calls are read out of the text: up to where a call starts, or may be
// starting: a mark of one, or a line that begins with { or with a block.
// What is held back is shown at the end, when it was no call.
fn llm_text_safe(text: [u8]) (r: i64) {
    mut r = text.len
    let a: i64 = llm_find(text, "```tool_call", 0)
    let b: i64 = llm_find(text, "<tool_call>", 0)
    if a >= 0 { mut r = a }
    if b >= 0 && b < r { mut r = b }
    let i: i64 = 0
    while i < r {
        if i == 0 || text[i - 1] == '\n' {
            // a line that begins as a call may, or as the word of one
            let line: [u8] = text[i..]
            if line[0] == '{' || line[0] == '`' { mut r = i }
            if llm_starts(line, llm_lit("tool_call")) || (line.len < 9 && llm_starts(llm_lit("tool_call"), line)) { mut r = i }
            if llm_starts(line, llm_lit("call:")) || llm_starts(line, llm_lit("call{")) || (line.len < 5 && llm_starts(llm_lit("call:"), line)) { mut r = i }
        }
        mut i = i + 1
    }
    if r == text.len {
        // an end of the text that a mark starts with is held back too
        let k: i64 = 11
        if k > text.len { mut k = text.len }
        let held: i64 = 0
        while k > 0 && held == 0 {
            let tail: [u8] = text[text.len - k..]
            if llm_starts(llm_lit("```tool_call"), tail) || llm_starts(llm_lit("<tool_call>"), tail) { mut held = k }
            mut k = k - 1
        }
        mut r = text.len - held
    }
}

impl LlmCall {
    // The block number i of the answer that comes.
    fn block(self: *LlmCall, i: i64) (r: *LlmBlock) {
        while self.blocks.len() <= i {
            self.blocks.push(LlmBlock { kind: 0 })
        }
        mut r = &self.blocks.items[i]
    }

    // The request goes out (again).
    fn send(self: *LlmCall) {
        let l: *Llm = self.llm
        mut self.hc = l.conn()
        let path: string = ""
        match l.api {
            LlmOpenAi => { mut path = str_cat(l.base, "/chat/completions") }
            LlmAnthropic => { mut path = str_cat(l.base, "/messages") }
        }
        let q: *HcReq = hc_request(self.hc, "POST", path)
        str_free(path)
        hc_add(q, "content-type", "application/json")
        if l.stream { hc_add(q, "accept", "text/event-stream") } else { hc_add(q, "accept", "application/json") }
        hc_add(q, "user-agent", "alang-llmc")
        match l.api {
            LlmOpenAi => {
                if str_len(l.key) > 0 {
                    let bearer: string = str_cat("Bearer ", l.key)
                    hc_add(q, "authorization", bearer)
                    str_free(bearer)
                }
            }
            LlmAnthropic => {
                if str_len(l.key) > 0 { hc_add(q, "x-api-key", l.key) }
                hc_add(q, "anthropic-version", l.version)
                if l.fallbacks && str_len(l.beta) > 0 {
                    let both: string = str_cat("server-side-fallback-2026-07-01,", l.beta)
                    hc_add(q, "anthropic-beta", both)
                    str_free(both)
                } else if l.fallbacks {
                    hc_add(q, "anthropic-beta", "server-side-fallback-2026-07-01")
                } else if str_len(l.beta) > 0 {
                    hc_add(q, "anthropic-beta", l.beta)
                }
            }
        }
        mut self.q = q
        mut self.state = LLM_SENT
        mut self.tries = self.tries + 1
        mut self.head = false
        mut self.events = false
        mut self.read = 0
        mut self.ended = false
        mut self.seen = 0
        mut self.deadline = time_clock_ns() + l.timeout_ms * 1000000
        hc_send(self.hc, q, buf_view(&self.body))
    }

    // The request and its connection are given up.
    fn unsend(self: *LlmCall, keep: bool) {
        if self.q != 0 {
            if !hc_done(self.q) { hc_cancel(self.hc, self.q) }
            hc_free(self.hc, self.q)
            mut self.q = 0
        }
        if self.hc != 0 {
            self.llm.done_conn(self.hc, keep)
            mut self.hc = 0
        }
    }

    // The call has failed.
    fn fail(self: *LlmCall, code: i64, status: i64, kind: string, text: string) {
        self.unsend(false)
        mut self.state = LLM_FAILED
        mut self.err = code
        mut self.err_status = status
        llm_set(&self.err_kind, llm_lit(kind))
        llm_set(&self.err_text, llm_lit(text))
    }

    // The request goes again after ms milliseconds (below 0: a time that
    // doubles with every try), or the call has failed when it went often
    // enough.
    fn again(self: *LlmCall, ms: i64, code: i64, status: i64, kind: string, text: string) {
        if self.tries > self.llm.retries || self.any || ms > 60000 {
            self.fail(code, status, kind, text)
        } else {
            let pause: i64 = ms
            if pause < 0 {
                mut pause = 500
                for i in 1..self.tries {
                    mut pause = pause * 2
                }
                if pause > 8000 { mut pause = 8000 }
                // a quarter more or less, so that many clients do not come at once
                let b: [u8] = make([u8], 8)
                __random(b.ptr, 8)
                mut pause = pause - pause / 4 + (pause / 2) * b[0] / 255
                free(b)
            }
            self.unsend(false)
            self.sse.reset()
            mut self.state = LLM_PAUSE
            mut self.wake = time_clock_ns() + pause * 1000000
        }
    }

    // The error that the body of an answer names: its type into err_kind
    // and its text into err_text; true when it may go away by itself.
    fn read_error(self: *LlmCall, status: i64, body: [u8]) (r: bool) {
        let d: *LlmDoc = self.llm.doc
        buf_clear(&self.err_kind)
        buf_clear(&self.err_text)
        mut r = status == 408 || status == 409 || status == 429 || status >= 500
        if d.read(body) {
            let e: i64 = d.get(0, "error")
            if d.kind(e) == 7 {
                d.text_into(d.get(e, "type"), &self.err_kind)
                d.text_into(d.get(e, "message"), &self.err_text)
                // a limit of spending does not go away by waiting
                if d.is(d.get(d.get(e, "details"), "error_code"), "enforced_spend_limit_reached") { mut r = false }
                if d.is(d.get(e, "code"), "insufficient_quota") { mut r = false }
            } else if d.kind(e) == 5 {
                d.text_into(e, &self.err_text)
            }
        }
        if self.err_text.len == 0 {
            // no JSON: the start of what the server said
            let n: i64 = body.len
            if n > 200 { mut n = 200 }
            buf_add(&self.err_text, body[0..n])
        }
    }

    // The number of a header such as Retry-After, or -1.
    fn header_num(self: *LlmCall, name: string) (r: i64) {
        let v: [u8] = hc_get(self.q, name)
        mut r = -1
        if v.len > 0 && v.len < 10 {
            mut r = 0
            for c in v {
                if c < '0' || c > '9' { return -1 }
                mut r = r * 10 + (c - '0')
            }
        }
    }

    // The tokens that a "usage" object counts.
    fn usage(self: *LlmCall, d: *LlmDoc, u: i64) {
        if d.kind(u) != 7 { return }
        match self.llm.api {
            LlmOpenAi => {
                mut self.in_tokens = d.int(d.get(u, "prompt_tokens"))
                mut self.out_tokens = d.int(d.get(u, "completion_tokens"))
                mut self.cached_tokens = d.int(d.get(d.get(u, "prompt_tokens_details"), "cached_tokens"))
            }
            LlmAnthropic => {
                // the counts of a stream grow: a later one takes the place of an earlier one
                let a: i64 = d.get(u, "input_tokens")
                if a >= 0 {
                    mut self.cached_tokens = d.int(d.get(u, "cache_read_input_tokens"))
                    mut self.in_tokens = d.int(a) + self.cached_tokens + d.int(d.get(u, "cache_creation_input_tokens"))
                }
                let o: i64 = d.get(u, "output_tokens")
                if o >= 0 { mut self.out_tokens = d.int(o) }
            }
        }
    }

    // Why the answer stopped, as the member name of the object n says.
    fn stopped(self: *LlmCall, d: *LlmDoc, n: i64) {
        if d.kind(n) == 5 {
            llm_set(&self.reason, d.bytes(n))
        }
    }

    // An event of a stream of OpenAI's chat completions.
    fn openai_event(self: *LlmCall, data: [u8]) {
        let d: *LlmDoc = self.llm.doc
        if llm_same(data, "[DONE]") {
            mut self.ended = true
            return
        }
        if !d.read(data) { return }
        let e: i64 = d.get(0, "error")
        if d.kind(e) == 7 || d.kind(e) == 5 {
            let retry: bool = self.read_error(500, data)
            let kind: string = llm_str(llm_cstr(&self.err_kind))
            let text: string = llm_str(llm_cstr(&self.err_text))
            self.again(-1, LLM_ERR_STREAM, 0, kind, text)
            str_free(kind)
            str_free(text)
            return
        }
        self.usage(d, d.get(0, "usage"))
        let choice: i64 = d.item(d.get(0, "choices"), 0)
        if choice < 0 { return }
        self.stopped(d, d.get(choice, "finish_reason"))
        let delta: i64 = d.get(choice, "delta")
        let content: i64 = d.get(delta, "content")
        if d.kind(content) == 5 {
            let k: *LlmBlock = self.block(0)
            mut k.kind = 1
            let piece: [u8] = d.bytes(content)
            if piece.len > 0 { mut self.any = true }
            buf_add(&k.text, piece)
            buf_add(&self.text, piece)
        }
        let refusal: i64 = d.get(delta, "refusal")
        if d.kind(refusal) == 5 {
            d.text_into(refusal, &self.detail)
        }
        let calls: i64 = d.get(delta, "tool_calls")
        for i in 0..d.count(calls) {
            let c: i64 = d.item(calls, i)
            let at: i64 = 1 + d.int(d.get(c, "index"))
            let id: [u8] = d.bytes(d.get(c, "id"))
            let k: *LlmBlock = self.block(at)
            // a server that gives every call the index 0: a new id is a new call
            if id.len > 0 && k.id.len > 0 && !llm_same(id, llm_cstr(&k.id)) {
                mut at = self.blocks.len()
                mut k = self.block(at)
            }
            mut k.kind = 2
            mut self.any = true
            if id.len > 0 { llm_set(&k.id, id) }
            let f: i64 = d.get(c, "function")
            d.text_into(d.get(f, "name"), &k.name)
            let args: i64 = d.get(f, "arguments")
            if d.kind(args) == 5 {
                d.text_into(args, &k.text)
            } else if d.kind(args) == 7 {
                d.json_into(args, &k.text)
            }
        }
    }

    // An event of a stream of Anthropic's Messages API.
    fn anthropic_event(self: *LlmCall, data: [u8]) {
        let d: *LlmDoc = self.llm.doc
        if !d.read(data) { return }
        let ty: i64 = d.get(0, "type")
        if d.is(ty, "content_block_delta") {
            let k: *LlmBlock = self.block(d.int(d.get(0, "index")))
            let delta: i64 = d.get(0, "delta")
            let dt: i64 = d.get(delta, "type")
            mut self.any = true
            if d.is(dt, "text_delta") {
                let piece: [u8] = d.bytes(d.get(delta, "text"))
                mut k.field = 1
                buf_add(&k.text, piece)
                if k.kind == 1 { buf_add(&self.text, piece) }
            } else if d.is(dt, "input_json_delta") {
                mut k.field = 2
                d.text_into(d.get(delta, "partial_json"), &k.text)
            } else if d.is(dt, "thinking_delta") {
                mut k.field = 3
                d.text_into(d.get(delta, "thinking"), &k.text)
            } else if d.is(dt, "signature_delta") {
                d.text_into(d.get(delta, "signature"), &k.sig)
            } else if d.is(dt, "citations_delta") {
                buf_byte(&k.cites, ',')
                d.json_into(d.get(delta, "citation"), &k.cites)
            }
        } else if d.is(ty, "content_block_start") {
            let k: *LlmBlock = self.block(d.int(d.get(0, "index")))
            let cb: i64 = d.get(0, "content_block")
            mut k.kind = 3
            if d.is(d.get(cb, "type"), "text") {
                mut k.kind = 1
                let piece: [u8] = d.bytes(d.get(cb, "text"))
                buf_add(&self.text, piece)
            }
            buf_clear(&k.start)
            d.json_into(cb, &k.start)
            mut self.any = true
        } else if d.is(ty, "message_start") {
            self.usage(d, d.get(d.get(0, "message"), "usage"))
        } else if d.is(ty, "message_delta") {
            let delta: i64 = d.get(0, "delta")
            self.stopped(d, d.get(delta, "stop_reason"))
            let sd: i64 = d.get(delta, "stop_details")
            if d.kind(sd) == 7 {
                buf_clear(&self.detail)
                d.text_into(d.get(sd, "category"), &self.detail)
            }
            self.usage(d, d.get(0, "usage"))
        } else if d.is(ty, "message_stop") {
            mut self.ended = true
        } else if d.is(ty, "error") {
            let retry: bool = self.read_error(500, data)
            let kind: string = llm_str(llm_cstr(&self.err_kind))
            let text: string = llm_str(llm_cstr(&self.err_text))
            if retry && (kind == "overloaded_error" || kind == "api_error" || kind == "rate_limit_error" || kind == "timeout_error") {
                self.again(-1, LLM_ERR_STREAM, 0, kind, text)
            } else {
                self.fail(LLM_ERR_STREAM, 0, kind, text)
            }
            str_free(kind)
            str_free(text)
        }
    }

    // The answer is whole: its message is made of what came.
    fn finish(self: *LlmCall) {
        let l: *Llm = self.llm
        let d: *LlmDoc = l.doc
        let parts: *Vec<LlmPart> = Vec::new()
        let j = make(Buf)
        for i in 0..self.blocks.len() {
            let k: *LlmBlock = &self.blocks.items[i]
            if k.kind == 1 {
                match l.api {
                    LlmOpenAi => {
                        if k.text.len > 0 { parts.push(llm_part(LlmText, buf_view(&k.text), llm_lit(""), llm_lit(""), llm_lit(""))) }
                    }
                    LlmAnthropic => {
                        buf_clear(j)
                        llm_block_json(d, k, j)
                        if d.read(buf_view(j)) { parts.push(llm_anthropic_part(d, 0)) }
                    }
                }
            } else if k.kind == 2 {
                if k.id.len == 0 {
                    buf_str(&k.id, "call_")
                    buf_num(&k.id, i)
                }
                let args: [u8] = buf_view(&k.text)
                if args.len == 0 { mut args = llm_lit("{}") }
                parts.push(llm_part(LlmToolCall, args, buf_view(&k.id), buf_view(&k.name), llm_lit("")))
            } else if k.kind == 3 {
                buf_clear(j)
                let whole: bool = llm_block_json(d, k, j)
                if d.read(buf_view(j)) {
                    let p = llm_anthropic_part(d, 0)
                    if !whole {
                        // arguments that are no JSON: kept as they came, so that the caller sees them
                        str_free(p.text)
                        mut p.text = llm_string(buf_view(&k.text))
                    }
                    parts.push(p)
                }
            }
        }
        buf_free(j)
        free(j)
        mut self.msg = LlmMsg { role: LlmAssistant, parts: parts }
        mut self.has_msg = true
        self.settle()
    }

    // The message is there: the text that is shown, the calls that count,
    // why it stopped.
    fn settle(self: *LlmCall) {
        let l: *Llm = self.llm
        let parts: *Vec<LlmPart> = self.msg.parts
        mut self.stop = llm_stop_of(buf_view(&self.reason))
        if l.text_tools && self.has_tools {
            // the calls stand in the text
            let all = make(Buf)
            llm_msg_text(self.msg, all)
            let i: i64 = 0
            while i < parts.len() {
                let gone: bool = false
                match parts.get(i).kind {
                    LlmText => { mut gone = true }
                    _ => {}
                }
                if gone { llm_part_free(parts.remove(i)) } else { mut i = i + 1 }
            }
            let shown = make(Buf)
            let calls: *Vec<LlmPart> = Vec::new()
            let n: i64 = llm_text_calls(l.doc, buf_view(all), buf_view(&self.names), shown, calls, 1)
            if shown.len > 0 { parts.push(llm_part(LlmText, buf_view(shown), llm_lit(""), llm_lit(""), llm_lit(""))) }
            for p in calls.items() {
                parts.push(p)
            }
            let ended: bool = false
            match self.stop {
                LlmStopEnd => { mut ended = true }
                _ => {}
            }
            if n > 0 && ended { mut self.stop = LlmStopTools }
            calls.free()
            buf_free(all)
            free(all)
            buf_free(shown)
            free(shown)
        }
        let calls: i64 = llm_msg_calls(self.msg)
        let stop: i64 = i64(self.stop)
        // a server that says "stop" and gives calls means the calls
        if calls > 0 && stop == i64(LlmStopEnd) { mut self.stop = LlmStopTools }
        if calls == 0 && stop == i64(LlmStopTools) { mut self.stop = LlmStopEnd }
        // calls of an answer that was cut off or declined cannot be run, and
        // must not go back without their results: they leave the message
        if calls > 0 && i64(self.stop) != i64(LlmStopTools) {
            let i: i64 = 0
            while i < parts.len() {
                let gone: bool = false
                match parts.get(i).kind {
                    LlmToolCall => { mut gone = true }
                    _ => {}
                }
                if gone { llm_part_free(parts.remove(i)) } else { mut i = i + 1 }
            }
        }
        buf_clear(&self.shown)
        llm_msg_text(self.msg, &self.shown)
        self.unsend(true)
        mut self.state = LLM_DONE
    }

    // An answer that came whole, as JSON.
    fn whole(self: *LlmCall, body: [u8]) {
        let l: *Llm = self.llm
        let d: *LlmDoc = l.doc
        if !d.read(body) || d.kind(0) != 7 {
            self.fail(LLM_ERR_FORMAT, hc_status(self.q), "", "the answer of the server is no JSON object")
            return
        }
        let parts: *Vec<LlmPart> = Vec::new()
        match l.api {
            LlmOpenAi => {
                let choice: i64 = d.item(d.get(0, "choices"), 0)
                let m: i64 = d.get(choice, "message")
                if d.kind(m) != 7 {
                    parts.free()
                    self.fail(LLM_ERR_FORMAT, hc_status(self.q), "", "the answer of the server has no choices[0].message")
                    return
                }
                let content: i64 = d.get(m, "content")
                let text = make(Buf)
                if d.kind(content) == 5 {
                    d.text_into(content, text)
                } else {
                    // parts: [{"type":"text","text":"..."}]
                    for i in 0..d.count(content) {
                        d.text_into(d.get(d.item(content, i), "text"), text)
                    }
                }
                if text.len > 0 { parts.push(llm_part(LlmText, buf_view(text), llm_lit(""), llm_lit(""), llm_lit(""))) }
                buf_free(text)
                free(text)
                d.text_into(d.get(m, "refusal"), &self.detail)
                let calls: i64 = d.get(m, "tool_calls")
                for i in 0..d.count(calls) {
                    let c: i64 = d.item(calls, i)
                    let f: i64 = d.get(c, "function")
                    let id: string = d.text(d.get(c, "id"))
                    if str_len(id) == 0 {
                        str_free(id)
                        let made: string = str_of_int(i + 1)
                        mut id = str_cat("call_", made)
                        str_free(made)
                    }
                    let name: string = d.text(d.get(f, "name"))
                    let args = make(Buf)
                    let a: i64 = d.get(f, "arguments")
                    if d.kind(a) == 5 { d.text_into(a, args) } else { d.json_into(a, args) }
                    if args.len == 0 { buf_str(args, "{}") }
                    parts.push(llm_part(LlmToolCall, buf_view(args), llm_lit(id), llm_lit(name), llm_lit("")))
                    str_free(id)
                    str_free(name)
                    buf_free(args)
                    free(args)
                }
                self.stopped(d, d.get(choice, "finish_reason"))
            }
            LlmAnthropic => {
                let content: i64 = d.get(0, "content")
                if d.kind(content) != 6 {
                    parts.free()
                    self.fail(LLM_ERR_FORMAT, hc_status(self.q), "", "the answer of the server has no content")
                    return
                }
                for i in 0..d.count(content) {
                    parts.push(llm_anthropic_part(d, d.item(content, i)))
                }
                self.stopped(d, d.get(0, "stop_reason"))
                let sd: i64 = d.get(0, "stop_details")
                if d.kind(sd) == 7 { d.text_into(d.get(sd, "category"), &self.detail) }
            }
        }
        self.usage(d, d.get(0, "usage"))
        mut self.msg = LlmMsg { role: LlmAssistant, parts: parts }
        mut self.has_msg = true
        self.settle()
    }

    // What came of the answer is looked at.
    fn look(self: *LlmCall) {
        let q: *HcReq = self.q
        let l: *Llm = self.llm
        let now: i64 = time_clock_ns()
        let body: [u8] = hc_body(q)
        let size: i64 = body.len
        if hc_has_head(q) { mut size = size + 1 }
        if size != self.seen {
            mut self.seen = size
            mut self.deadline = now + l.timeout_ms * 1000000
        }
        if hc_has_head(q) && !self.head {
            mut self.head = true
            let status: i64 = hc_status(q)
            mut self.events = status >= 200 && status < 300 && llm_begins(hc_get(q, "content-type"), "text/event-stream")
        }
        if self.events {
            if body.len > self.read {
                self.sse.feed(body[self.read..])
                mut self.read = body.len
            }
            while self.state == LLM_SENT && !self.ended && self.sse.next() {
                match l.api {
                    LlmOpenAi => self.openai_event(self.sse.data()),
                    LlmAnthropic => self.anthropic_event(self.sse.data()),
                }
            }
            if self.state != LLM_SENT { return }
            if self.ended && !hc_done(q) {
                // the last event came: the body ends soon, or is given up
                if self.deadline > now + 2000000000 { mut self.deadline = now + 2000000000 }
                if now >= self.deadline { self.finish() }
                return
            }
        }
        if hc_done(q) {
            let status: i64 = hc_status(q)
            if hc_error(q) != 0 && !(self.events && self.ended) {
                if hc_error(q) == -2 {
                    self.again(-1, LLM_ERR_CONNECT, 0, "", "no connection to the server")
                } else if self.events {
                    self.again(-1, LLM_ERR_STREAM, status, "", "the connection ended in the middle of the answer")
                } else {
                    self.again(-1, LLM_ERR_CONNECT, 0, "", "the connection ended before the answer")
                }
            } else if status < 200 || status >= 300 {
                let retry: bool = self.read_error(status, body)
                let kind: string = llm_str(llm_cstr(&self.err_kind))
                let text: string = llm_str(llm_cstr(&self.err_text))
                if retry {
                    let ms: i64 = self.header_num("retry-after-ms")
                    if ms < 0 {
                        mut ms = self.header_num("retry-after")
                        if ms >= 0 { mut ms = ms * 1000 }
                    }
                    self.again(ms, LLM_ERR_HTTP, status, kind, text)
                } else {
                    self.fail(LLM_ERR_HTTP, status, kind, text)
                }
                str_free(kind)
                str_free(text)
            } else if self.events {
                if self.ended || self.reason.len > 0 {
                    self.finish()
                } else {
                    self.again(-1, LLM_ERR_STREAM, status, "", "the answer ended before its last event")
                }
            } else {
                self.whole(body)
            }
        } else if now >= self.deadline {
            self.again(-1, LLM_ERR_TIMEOUT, 0, "", "the server said nothing for too long")
        }
    }

    // Go on as far as it can without waiting: true when the call has
    // ended, with an answer or without.
    fn step(self: *LlmCall) (r: bool) {
        if self.state == LLM_PAUSE && time_clock_ns() >= self.wake {
            self.send()
        }
        if self.state == LLM_SENT {
            hc_step(self.hc)
            self.look()
        }
        mut r = self.state >= LLM_DONE
    }

    // What to wait for before the next step: the descriptor (-1: only
    // time), 4 for room to write or 1 for something to read, and for how
    // many milliseconds at most.
    fn fd(self: *LlmCall) (r: i64) {
        mut r = -1
        if self.state == LLM_SENT { mut r = hc_fd(self.hc) }
    }

    fn events(self: *LlmCall) (r: i64) {
        mut r = 1
        if self.state == LLM_SENT { mut r = hc_events(self.hc) }
    }

    fn wait_ms(self: *LlmCall) (r: i64) {
        let now: i64 = time_clock_ns()
        mut r = 1
        if self.state == LLM_PAUSE {
            mut r = (self.wake - now) / 1000000 + 1
        } else if self.state == LLM_SENT {
            mut r = (self.deadline - now) / 1000000 + 1
            // a connection that is not there yet is tried again soon
            if hc_fd(self.hc) < 0 && r > 50 { mut r = 50 }
        }
        if r < 1 { mut r = 1 }
        if r > 60000 { mut r = 60000 }
    }

    // Wait for that (poll: the thread is held), for a program without
    // coroutines.
    fn wait(self: *LlmCall) {
        if self.state >= LLM_DONE { return }
        let fd: i64 = self.fd()
        if fd >= 0 {
            net_wait(fd, self.events(), self.wait_ms())
        } else {
            __poll(0, 0, self.wait_ms())
        }
    }

    // true when the call has ended.
    fn over(self: *LlmCall) (r: bool) {
        mut r = self.state >= LLM_DONE
    }

    // The text of the answer that came since the last delta; good until
    // the next step.  Where calls are read out of the text, the text of a
    // call is not part of it.
    fn delta(self: *LlmCall) (r: [u8]) {
        let all: [u8] = buf_view(&self.text)
        let upto: i64 = all.len
        if self.state == LLM_DONE {
            mut all = buf_view(&self.shown)
            mut upto = all.len
        } else if self.llm.text_tools && self.has_tools {
            mut upto = llm_text_safe(all)
        }
        if self.told > upto { mut self.told = upto }
        mut r = all[self.told..upto]
        mut self.told = upto
    }

    // The end of the call: the answer becomes the last message of the
    // chat, and the result says why it stopped; or the error.  The memory
    // of the call goes back: it must not be used afterwards.  A call that
    // has not ended is given up.
    fn close(self: *LlmCall, chat: *LlmChat) (r: Result<LlmReply, LlmError>) {
        let l: *Llm = self.llm
        if self.state == LLM_DONE {
            llm_set(&l.reason, buf_view(&self.reason))
            llm_set(&l.detail, buf_view(&self.detail))
            mut l.total_in = l.total_in + self.in_tokens
            mut l.total_out = l.total_out + self.out_tokens
            let reply = LlmReply {
                stop: self.stop,
                reason: llm_cstr(&l.reason),
                detail: llm_cstr(&l.detail),
                calls: llm_msg_calls(self.msg),
                in_tokens: self.in_tokens,
                out_tokens: self.out_tokens,
                cached_tokens: self.cached_tokens
            }
            chat.msgs.push(self.msg)
            mut self.has_msg = false
            self.drop()
            return Ok(reply)
        }
        if self.state != LLM_FAILED {
            self.fail(LLM_ERR_STREAM, 0, "", "the call was closed before its answer")
        }
        llm_set(&l.err_kind, buf_view(&self.err_kind))
        llm_set(&l.err_text, buf_view(&self.err_text))
        let e = LlmError {
            code: self.err,
            status: self.err_status,
            kind: llm_cstr(&l.err_kind),
            text: llm_cstr(&l.err_text)
        }
        self.drop()
        Err(e)
    }

    // Gives the call up and its memory back.
    fn drop(self: *LlmCall) {
        self.unsend(false)
        if self.has_msg { llm_msg_free(self.msg) }
        for i in 0..self.blocks.len() {
            let k: *LlmBlock = &self.blocks.items[i]
            buf_free(&k.text)
            buf_free(&k.sig)
            buf_free(&k.cites)
            buf_free(&k.id)
            buf_free(&k.name)
            buf_free(&k.start)
        }
        self.blocks.free()
        self.sse.free()
        buf_free(&self.body)
        buf_free(&self.names)
        buf_free(&self.text)
        buf_free(&self.shown)
        buf_free(&self.reason)
        buf_free(&self.detail)
        buf_free(&self.err_kind)
        buf_free(&self.err_text)
        free(self)
    }
}
