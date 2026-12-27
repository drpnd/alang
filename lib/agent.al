// lib/agent.al: agents: a language model that calls functions of the
// program, its tools, until it has an answer.
//
//   let llm = Llm::openai("http://127.0.0.1:8080/v1", "", "gemma-4")
//   let a = Agent::new(llm)
//   a.system("You help with the weather. Answer in one sentence.")
//   a.tool("get_weather", "The weather of a city today.",
//          "city: string - the name of the city; unit?: celsius|fahrenheit",
//          |args: *ToolArgs, out: *Buf| (ok: bool) {
//              buf_str(out, "18 degrees and sunny in ")
//              buf_str(out, args.str("city"))
//              mut ok = true
//          })
//   match a.ask("How is the weather in Paris?") {
//       Ok(answer) => println(answer),
//       Err(e) => os_eprintln(e.text),
//   }
//
// An Agent has a model (an Llm of lib/llmc.al), a conversation (a.chat)
// and tools.  ask adds the question to the conversation and asks the
// model; while the model answers with calls of tools, the agent runs them
// and sends the results, up to a.max_steps requests; the answer of the
// model that calls no tool is the answer of ask, a string that is good
// until the next question.  The next ask goes on with the same
// conversation.
//
// A tool is a name, a description that tells the model when to call it,
// its arguments, and a function.  The arguments are written as
// `name: type - what it is`, with `;` or a line end between two (so
// neither stands in what it is), `?` behind the name of one that may be
// left out, and a type of string, integer, number, boolean, one of
// several words (`a|b|c`), or a list (`string[]`, `integer[]`,
// `number[]`); or as the JSON Schema of an object, a text that begins
// with `{`.  The function gets the arguments
// (args.str(name), args.int(name, default), args.num, args.flag,
// args.has, args.json) and a buffer for its result, and gives true, or
// false when it could not do it (the buffer then says why, for the
// model).  Arguments that are not what the tool says are answered to the
// model as an error, and the function does not run.
//
// What the agent does can be watched and stopped: a.on_text gets the
// text of the model as it comes, a.on_call the name and the arguments of
// a tool before it runs (false refuses the call), a.on_result its result.
// a.stop() gives a question up, and a.take_back() also takes it out of
// the conversation with what followed it.
// The functions of a tool run one after the other, in the thread that
// asks: one that takes long holds up everything else of that thread.
//
// Memory.  a.keep_turns = n keeps the last n questions with what followed
// them, and forgets what is older (-1 keeps none: every question stands
// alone).  a.summarize_at = n makes the model
// write a summary of the conversation when it has grown beyond n tokens,
// which then takes its place.  a.save(path) and a.load(path) keep the
// conversation in a file.  agent_notes(a, path) gives the model tools to
// write notes down and find them again in later conversations.
//
// Without waiting.  ask holds the thread.  A coroutine drives the agent
// itself, as a call of lib/llmc.al:
//
//   a.begin(question)
//   while !a.step() {
//       if a.events() == 4 { io_wait_write_for(a.fd(), a.wait_ms()) }
//       else { io_wait_read_for(a.fd(), a.wait_ms()) }
//       ... a.delta() is the text that came since the last delta ...
//   }
//   match a.end() { Ok(answer) => ..., Err(e) => ... }
//
// A tool that must wait itself (for another server, for a person) has no
// function (a.tool_later): the agent then stops with a.wants() calls that
// a.wanted(i) names, and goes on when a.give(id, text, failed) has
// answered each.  agent_node(a, owns) is an agent as a node of a graph:
// questions in, answers out (in a graph of one thread: graph_threads(1)).
//
// An Agent is for one thread at a time.  Import it as import
// "lib/agent.al" (it imports lib/llmc.al).

import "lib/llmc.al"

const AGENT_IDLE = 0            // the states of an agent: no question
const AGENT_SUMMING = 1         //   the model writes the summary of the conversation
const AGENT_ASKING = 2          //   a request to the model is on its way
const AGENT_TOOLS = 3           //   tools of the caller have not answered yet
const AGENT_DONE = 4            //   the answer is there
const AGENT_FAILED = 5

const AGENT_MAX_PAUSES = 5      // turns that a server may pause in a row

// The arguments of one call of a tool.
struct ToolArgs {
    doc: *LlmDoc,           // the arguments, a JSON object, read
    made: *Vec<string>      // the strings that str gave: they go back with the call
}

struct Tool {
    name: string,
    description: string,
    schema: string,         // the JSON Schema of its arguments
    run: fn(*ToolArgs, *Buf) (bool)     // 0: the caller answers its calls (a.give)
}

// The answer of a question, as a coroutine or a graph passes it on.
struct AgentAnswer {
    ok: bool,
    text: string            // the answer, or what went wrong; a new string
}

struct Agent {
    llm: *Llm,
    chat: *LlmChat,
    tools: *Vec<Tool>,
    defs: *Vec<LlmTool>,        // the tools as the model is told of them
    max_steps: i64,             // the most requests to the model for one question
    max_result: i64,            // the most bytes of a result that go to the model
    keep_turns: i64,            // the questions that stay in the conversation; 0: all, below 0: none
    summarize_at: i64,          // the tokens beyond which a summary takes the place of the conversation; 0: never
    on_text: fn([u8]),
    on_call: fn(string, string) (bool),
    on_result: fn(string, [u8], bool),
    state: i64,
    call: *LlmCall,
    steps: i64,                 // requests for the question so far
    pauses: i64,
    mended: bool,               // the thinking was dropped once after an error
    cut: bool,                  // the last answer ended at max_tokens
    size: i64,                  // the tokens of the conversation at the last request
    in_tokens: i64,             // the tokens of all requests of the agent
    out_tokens: i64,
    question: Buf,              // the question that waits for the summary
    asked_at: i64,              // the messages of the conversation before the last question
    text: Buf,                  // the text of the model for delta
    told: i64,
    out: Buf,                   // the result of a tool
    ran: Buf,                   // the names of the tools that ran, for used
    ran_told: i64,
    adoc: *LlmDoc,
    sdoc: *LlmDoc,
    err_code: i64,
    err_status: i64,
    err_kind: Buf,
    err_text: Buf,
    bad: Buf                    // what was wrong with a tool that was added
}

// === The arguments of a tool ===

impl ToolArgs {
    // The member name of the arguments as a node of args.doc, or -1.
    fn node(self: *ToolArgs, name: string) (r: i64) {
        mut r = self.doc.get(0, name)
    }

    // true when the call gives the argument name.
    fn has(self: *ToolArgs, name: string) (r: bool) {
        mut r = self.doc.kind(self.node(name)) > 1
    }

    // The argument name as a string, "" when it is none; good until the
    // tool has run.
    fn str(self: *ToolArgs, name: string) (r: string) {
        mut r = self.doc.text(self.node(name))
        self.made.push(r)
    }

    // The argument name as a whole number, or d when it is none.
    fn int(self: *ToolArgs, name: string, d: i64) (r: i64) {
        let n: i64 = self.node(name)
        mut r = d
        if self.doc.kind(n) == 4 { mut r = self.doc.int(n) }
    }

    // The argument name as a float, or d when it is none.
    fn num(self: *ToolArgs, name: string, d: f64) (r: f64) {
        let n: i64 = self.node(name)
        mut r = d
        if self.doc.kind(n) == 4 { mut r = json_f64(self.doc.s, self.doc.tape, n) }
    }

    // The argument name as true or false, or d when it is neither.
    fn flag(self: *ToolArgs, name: string, d: bool) (r: bool) {
        let k: i64 = self.doc.kind(self.node(name))
        mut r = d
        if k == 3 { mut r = true }
        if k == 2 { mut r = false }
    }

    // How many values the list name has.
    fn count(self: *ToolArgs, name: string) (r: i64) {
        mut r = 0
        let n: i64 = self.node(name)
        if self.doc.kind(n) == 6 { mut r = self.doc.count(n) }
    }

    // Value i of the list name as a string (as str).
    fn item(self: *ToolArgs, name: string, i: i64) (r: string) {
        mut r = self.doc.text(self.doc.item(self.node(name), i))
        self.made.push(r)
    }

    // Value i of the list name as a whole number.
    fn item_int(self: *ToolArgs, name: string, i: i64) (r: i64) {
        mut r = self.doc.int(self.doc.item(self.node(name), i))
    }

    // The argument name as JSON at the end of b.
    fn json(self: *ToolArgs, name: string, b: *Buf) {
        self.doc.json_into(self.node(name), b)
    }
}

// === The arguments a tool takes ===

fn tool_space(c: i64) (r: bool) {
    mut r = c == ' ' || c == '\t' || c == '\r'
}

fn tool_trim(t: [u8]) (r: [u8]) {
    let a: i64 = 0
    let b: i64 = t.len
    while a < b && tool_space(t[a]) {
        mut a = a + 1
    }
    while b > a && tool_space(t[b - 1]) {
        mut b = b - 1
    }
    mut r = t[a..b]
}

// true when the bytes are a name: letters, digits, _ and -, 1 to 64.
fn tool_name_ok(t: [u8]) (r: bool) {
    mut r = t.len >= 1 && t.len <= 64
    for c in t {
        let letter: bool = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
        if !letter && c != '_' && c != '-' { mut r = false }
    }
}

// The schema of one type of the short form at the end of b: false when
// the type is none.
fn tool_type(ty: [u8], b: *Buf) (r: bool) {
    mut r = true
    if llm_same(ty, "string") {
        buf_str(b, "\"type\":\"string\"")
    } else if llm_same(ty, "integer") || llm_same(ty, "int") {
        buf_str(b, "\"type\":\"integer\"")
    } else if llm_same(ty, "number") || llm_same(ty, "float") {
        buf_str(b, "\"type\":\"number\"")
    } else if llm_same(ty, "boolean") || llm_same(ty, "bool") {
        buf_str(b, "\"type\":\"boolean\"")
    } else if llm_same(ty, "object") {
        buf_str(b, "\"type\":\"object\"")
    } else if ty.len > 2 && ty[ty.len - 2] == '[' && ty[ty.len - 1] == ']' {
        buf_str(b, "\"type\":\"array\",\"items\":{")
        mut r = tool_type(tool_trim(ty[0..ty.len - 2]), b)
        buf_byte(b, '}')
    } else {
        // words with | between them: one of them
        let bar: bool = false
        for c in ty {
            if c == '|' { mut bar = true }
        }
        if !bar { return false }
        buf_str(b, "\"type\":\"string\",\"enum\":[")
        let at: i64 = 0
        while at <= ty.len {
            let e: i64 = at
            while e < ty.len && ty[e] != '|' {
                mut e = e + 1
            }
            let word: [u8] = tool_trim(ty[at..e])
            if word.len == 0 { return false }
            llm_comma(b)
            json_put_str(b, word)
            mut at = e + 1
        }
        buf_byte(b, ']')
    }
}

// The JSON Schema of the arguments that the text spec describes, at the
// end of b: false when spec is not right, and why then says what.  spec
// is "" (no arguments), the schema itself (it begins with "{"), or fields
// `name: type - description` with `;` or a line end between two; `name?`
// may be left out.
fn tool_schema(spec: string, b: *Buf, why: *Buf) (r: bool) {
    let t: [u8] = tool_trim(llm_lit(spec))
    mut r = true
    if t.len > 0 && t[0] == '{' {
        let d = LlmDoc::new()
        if d.read(t) && d.kind(0) == 7 {
            buf_add(b, t)
        } else {
            buf_str(why, "the schema is no JSON object")
            mut r = false
        }
        d.free()
        return
    }
    let need = make(Buf)
    buf_str(b, "{\"type\":\"object\",\"properties\":{")
    let at: i64 = 0
    while at < t.len && r {
        let e: i64 = at
        while e < t.len && t[e] != ';' && t[e] != '\n' {
            mut e = e + 1
        }
        let field: [u8] = tool_trim(t[at..e])
        mut at = e + 1
        if field.len > 0 {
            let colon: i64 = 0
            while colon < field.len && field[colon] != ':' {
                mut colon = colon + 1
            }
            let name: [u8] = tool_trim(field[0..colon])
            let optional: bool = name.len > 0 && name[name.len - 1] == '?'
            if optional { mut name = tool_trim(name[0..name.len - 1]) }
            // the type ends at " - ", where the description begins
            let rest: [u8] = llm_lit("")
            if colon < field.len { mut rest = field[colon + 1..] }
            let dash: i64 = llm_find(rest, " - ", 0)
            let ty: [u8] = tool_trim(rest)
            let about: [u8] = llm_lit("")
            if dash >= 0 {
                mut ty = tool_trim(rest[0..dash])
                mut about = tool_trim(rest[dash + 3..])
            }
            if !tool_name_ok(name) || colon == field.len {
                buf_str(why, "an argument is written as name: type - description, and this is not: ")
                buf_add(why, field)
                mut r = false
            } else {
                llm_comma(b)
                json_put_str(b, name)
                buf_str(b, ":{")
                if !tool_type(ty, b) {
                    buf_str(why, "the type of an argument is string, integer, number, boolean, words with | between them, or one of the first three with [] behind it, and this is: ")
                    buf_add(why, ty)
                    mut r = false
                }
                if about.len > 0 {
                    buf_str(b, ",\"description\":")
                    json_put_str(b, about)
                }
                buf_byte(b, '}')
                if !optional {
                    if need.len > 0 { buf_byte(need, ',') }
                    json_put_str(need, name)
                }
            }
        }
    }
    buf_str(b, "},\"required\":[")
    buf_add(b, buf_view(need))
    buf_str(b, "],\"additionalProperties\":false}")
    buf_free(need)
    free(need)
}

// true when the value v of the arguments a is of the type that the
// string node ty of the schema s names.
fn tool_is_type(s: *LlmDoc, ty: i64, a: *LlmDoc, v: i64) (r: bool) {
    let k: i64 = a.kind(v)
    mut r = true
    if s.is(ty, "string") { mut r = k == 5 }
    if s.is(ty, "number") { mut r = k == 4 }
    if s.is(ty, "boolean") { mut r = k == 2 || k == 3 }
    if s.is(ty, "array") { mut r = k == 6 }
    if s.is(ty, "object") { mut r = k == 7 }
    if s.is(ty, "null") { mut r = k == 1 }
    if s.is(ty, "integer") {
        mut r = k == 4
        if r {
            // a number without a fraction and without an exponent
            for c in a.s[a.tape[v * 4 + 1]..a.tape[v * 4 + 2]] {
                if c == '.' || c == 'e' || c == 'E' { mut r = false }
            }
        }
    }
}

// Check the arguments a (read, an object) against the schema s (read):
// the arguments that must be there are, each one that the schema knows
// has its type and is one of its words, and none is unknown when the
// schema takes no others.  false, and why says what, when not.  It looks
// at the first level of the arguments, not into lists and objects.
fn tool_check(s: *LlmDoc, a: *LlmDoc, why: *Buf) (r: bool) {
    mut r = true
    let props: i64 = s.get(0, "properties")
    let need: i64 = s.get(0, "required")
    for i in 0..s.count(need) {
        let name: i64 = s.item(need, i)
        let w: string = s.text(name)
        if a.kind(a.get(0, w)) == 0 && r {
            buf_str(why, "the argument \"")
            buf_str(why, w)
            buf_str(why, "\" is missing")
            mut r = false
        }
        str_free(w)
    }
    if !r { return }
    // the members of the arguments: name, value, name, value
    let node: i64 = 1
    let end: i64 = json_next(a.tape, 0)
    while node < end && r {
        let value: i64 = node + 1
        let w: string = a.text(node)
        let p: i64 = s.get(props, w)
        if p < 0 {
            if s.kind(s.get(0, "additionalProperties")) == 2 {
                buf_str(why, "there is no argument \"")
                buf_str(why, w)
                buf_str(why, "\"")
                mut r = false
            }
        } else {
            let ty: i64 = s.get(p, "type")
            let fits: bool = true
            if s.kind(ty) == 5 {
                mut fits = tool_is_type(s, ty, a, value)
            } else if s.kind(ty) == 6 {
                mut fits = false
                for i in 0..s.count(ty) {
                    if tool_is_type(s, s.item(ty, i), a, value) { mut fits = true }
                }
            }
            if !fits {
                buf_str(why, "the argument \"")
                buf_str(why, w)
                buf_str(why, "\" must be of the type ")
                s.json_into(ty, why)
                mut r = false
            }
            let words: i64 = s.get(p, "enum")
            if fits && s.kind(words) == 6 && a.kind(value) == 5 {
                let one: bool = false
                let got: string = a.text(value)
                for i in 0..s.count(words) {
                    if s.is(s.item(words, i), got) { mut one = true }
                }
                str_free(got)
                if !one {
                    buf_str(why, "the argument \"")
                    buf_str(why, w)
                    buf_str(why, "\" must be one of ")
                    s.json_into(words, why)
                    mut r = false
                }
            }
        }
        str_free(w)
        mut node = json_next(a.tape, value)
    }
}

// === The agent ===

impl Agent {
    // A new agent that asks the model llm.
    fn new(llm: *Llm) (r: *Agent) {
        mut r = make(Agent)
        mut r.llm = llm
        mut r.chat = LlmChat::new()
        mut r.tools = Vec::new()
        mut r.defs = Vec::new()
        mut r.max_steps = 20
        mut r.max_result = 100000
        mut r.adoc = LlmDoc::new()
        mut r.sdoc = LlmDoc::new()
    }

    // What the model is told before the conversation: who it is, what it
    // is for, how it answers.
    fn system(self: *Agent, text: string) {
        self.chat.set_system(text)
    }

    // A tool: its name, when the model is to call it, its arguments (see
    // the top of this file), and the function that does it.  false when
    // the name or the arguments are not right; the next ask then says
    // what was wrong.
    fn tool(self: *Agent, name: string, description: string, spec: string, run: fn(*ToolArgs, *Buf) (bool)) (r: bool) {
        let schema = make(Buf)
        let why = make(Buf)
        mut r = tool_schema(spec, schema, why)
        if !tool_name_ok(llm_lit(name)) {
            buf_clear(why)
            buf_str(why, "the name of a tool is 1 to 64 letters, digits, _ and -")
            mut r = false
        }
        for t in self.tools.items() {
            if t.name == name {
                buf_clear(why)
                buf_str(why, "there is a tool of this name already")
                mut r = false
            }
        }
        if r {
            let t = Tool {
                name: llm_str(name),
                description: llm_str(description),
                schema: llm_string(buf_view(schema)),
                run: run
            }
            self.tools.push(t)
            self.defs.push(LlmTool { name: t.name, description: t.description, schema: t.schema, raw: "" })
        } else if self.bad.len == 0 {
            buf_str(&self.bad, "the tool ")
            buf_str(&self.bad, name)
            buf_str(&self.bad, ": ")
            buf_add(&self.bad, buf_view(why))
        }
        buf_free(schema)
        free(schema)
        buf_free(why)
        free(why)
    }

    // A tool that the caller answers: when the model calls it, the agent
    // stops (wants, wanted) until give has the result.
    fn tool_later(self: *Agent, name: string, description: string, spec: string) (r: bool) {
        mut r = self.tool(name, description, spec, 0)
    }

    // A tool that the provider of the model runs itself, as its JSON
    // (Anthropic: {"type":"web_search_20260318","name":"web_search"}).
    fn tool_raw(self: *Agent, definition: string) {
        self.defs.push(LlmTool { name: "", description: "", schema: "", raw: llm_str(definition) })
    }

    fn find(self: *Agent, name: string) (r: i64) {
        mut r = -1
        for i in 0..self.tools.len() {
            if self.tools.get(i).name == name { mut r = i }
        }
    }

    // The agent has failed.
    fn fail(self: *Agent, code: i64, status: i64, kind: string, text: string) {
        mut self.state = AGENT_FAILED
        mut self.err_code = code
        mut self.err_status = status
        llm_set(&self.err_kind, llm_lit(kind))
        llm_set(&self.err_text, llm_lit(text))
    }

    // The conversation goes to the model.
    fn request(self: *Agent) {
        mut self.call = self.llm.start(self.chat, self.defs.items())
        mut self.state = AGENT_ASKING
        mut self.steps = self.steps + 1
    }

    // The user turns of the conversation.
    fn turns(self: *Agent) (r: i64) {
        mut r = 0
        for m in self.chat.msgs.items() {
            match m.role {
                LlmUser => { mut r = r + 1 }
                _ => {}
            }
        }
    }

    // What is older than the last keep_turns questions leaves.
    fn forget(self: *Agent) {
        if self.keep_turns < 0 {
            self.chat.clear()
            mut self.size = 0
            return
        }
        let over: i64 = self.turns() - self.keep_turns
        if self.keep_turns == 0 || over <= 0 { return }
        // up to the question number over + 1
        let seen: i64 = 0
        let cut: i64 = 0
        for i in 0..self.chat.msgs.len() {
            let user: bool = false
            match self.chat.msgs.get(i).role {
                LlmUser => { mut user = true }
                _ => {}
            }
            if user {
                if seen == over && cut == 0 { mut cut = i }
                mut seen = seen + 1
            }
        }
        if cut > 0 {
            self.chat.drop_first(cut)
            // thinking is bound to the messages before it, which have changed
            self.chat.drop_thinking()
        }
    }

    // Start a question: it joins the conversation, and the first request
    // goes out (after the summary, when the conversation has grown too
    // long).  step goes on.
    fn begin(self: *Agent, text: string) {
        self.stop()
        mut self.steps = 0
        mut self.pauses = 0
        mut self.mended = false
        mut self.cut = false
        buf_clear(&self.text)
        mut self.told = 0
        buf_clear(&self.ran)
        mut self.ran_told = 0
        if self.bad.len > 0 {
            self.fail(LLM_ERR_FORMAT, 0, "", llm_cstr(&self.bad))
            return
        }
        if self.summarize_at > 0 && self.size > self.summarize_at && self.chat.len() > 0 {
            llm_set(&self.question, llm_lit(text))
            mut self.asked_at = self.chat.len()
            self.chat.user("The conversation above is about to be replaced by a summary of it, so that it can go on in less space. Write that summary now: what the user wants, what has been done and found so far (with the exact names, numbers, paths and results that later steps need), what was decided, and what is still open. Write only the summary, and call no tool.")
            mut self.call = self.llm.start(self.chat, self.defs.items())
            mut self.state = AGENT_SUMMING
            return
        }
        self.forget()
        mut self.asked_at = self.chat.len()
        self.chat.user(text)
        self.request()
    }

    // Ask the model once more with the conversation as it is: after an
    // error, or to let it go on after it ran out of steps.
    fn again(self: *Agent) {
        self.stop()
        mut self.steps = 0
        mut self.pauses = 0
        mut self.cut = false
        buf_clear(&self.text)
        mut self.told = 0
        self.request()
    }

    // The last message of the conversation leaves.
    fn drop_last(self: *Agent) {
        match self.chat.msgs.pop() {
            Some(m) => llm_msg_free(m),
            None => {}
        }
    }

    // The summary came (or did not): the conversation is replaced, and
    // the question that waited goes out.
    fn summed(self: *Agent, x: Result<LlmReply, LlmError>) {
        let ok: bool = false
        match x {
            Ok(reply) => { mut ok = str_len(self.chat.answer()) > 0 }
            Err(e) => {}
        }
        let q = make(Buf)
        if ok {
            buf_str(q, "This conversation was long, and what came before this message was replaced by this summary of it:\n\n<summary>\n")
            buf_str(q, self.chat.answer())
            buf_str(q, "\n</summary>\n\n")
            self.chat.clear()
            mut self.size = 0
        } else {
            // no summary: the request for it leaves, and the conversation stays
            let n: i64 = self.chat.len()
            let last_is_answer: bool = false
            if n > 0 {
                match self.chat.msgs.get(n - 1).role {
                    LlmAssistant => { mut last_is_answer = true }
                    _ => {}
                }
            }
            if last_is_answer { self.drop_last() }
            self.drop_last()
            self.forget()
        }
        buf_add(q, buf_view(&self.question))
        mut self.asked_at = self.chat.len()
        self.chat.user(llm_cstr(q))
        buf_free(q)
        free(q)
        self.request()
    }

    // Look at one call before it runs: the number of its tool, or -1
    // when it cannot run, and self.out says why: no such tool, arguments
    // that are no JSON object or not what the tool takes, or a call that
    // on_call refused.  The arguments are read into self.adoc.
    fn check(self: *Agent, name: string, args: string) (r: i64) {
        let out: *Buf = &self.out
        buf_clear(out)
        mut r = self.find(name)
        if r < 0 {
            buf_str(out, "There is no tool \"")
            buf_str(out, name)
            buf_str(out, "\". The tools are:")
            for t in self.tools.items() {
                buf_byte(out, ' ')
                buf_str(out, t.name)
            }
            return
        }
        if !self.adoc.read(llm_lit(args)) || self.adoc.kind(0) != 7 {
            // arguments that are no JSON object go back to the model as they came
            buf_str(out, "{\"INVALID_JSON\":")
            json_put_str(out, llm_lit(args))
            buf_byte(out, '}')
            return -1
        }
        if self.sdoc.read(llm_lit(self.tools.get(r).schema)) && !tool_check(self.sdoc, self.adoc, out) {
            return -1
        }
        if self.on_call != 0 {
            let asked = self.on_call
            if !asked(name, args) {
                buf_str(out, "The user declined this call of the tool.")
                return -1
            }
        }
    }

    // Run the tool number i with the arguments that check read: the
    // result into self.out; false when it failed.
    fn run(self: *Agent, i: i64) (r: bool) {
        let t = self.tools.get(i)
        if t.run == 0 {
            buf_str(&self.out, "This tool cannot be run here.")
            return false
        }
        let ta = make(ToolArgs)
        mut ta.doc = self.adoc
        mut ta.made = Vec::new()
        let f = t.run
        mut r = f(ta, &self.out)
        for s in ta.made.items() {
            str_free(s)
        }
        ta.made.free()
        free(ta)
    }

    // The result in self.out joins the conversation as that of the call.
    fn record(self: *Agent, id: string, name: string, ok: bool) {
        let out: *Buf = &self.out
        if out.len == 0 {
            if ok { buf_str(out, "(done; the tool gave no output)") } else { buf_str(out, "(the tool failed and said nothing)") }
        }
        if out.len > self.max_result {
            // the start stays; a cut inside a character of UTF-8 moves back to its start
            let keep: i64 = self.max_result
            while keep > 0 && (__byte_load(out.ptr, keep) & 192) == 128 {
                mut keep = keep - 1
            }
            let more: i64 = out.len - keep
            buf_cut(out, keep)
            buf_str(out, "\n[the result was cut here: ")
            buf_num(out, more)
            buf_str(out, " more bytes]")
        }
        // a zero byte would end the text
        for i in 0..out.len {
            if __byte_load(out.ptr, i) == 0 { __byte_store(out.ptr, i, ' ') }
        }
        if self.on_result != 0 {
            let seen = self.on_result
            seen(name, buf_view(out), !ok)
        }
        self.chat.result(id, name, llm_cstr(out), !ok)
        buf_str(&self.ran, name)
        buf_byte(&self.ran, '\n')
    }

    // The model called tools: each call is looked at, and those with a
    // function run now; false when some wait for the caller.
    fn run_tools(self: *Agent) (r: bool) {
        mut r = true
        let calls = self.chat.calls()
        for c in calls.items() {
            let i: i64 = self.check(c.name, c.text)
            if i < 0 {
                self.record(c.id, c.name, false)
            } else if self.tools.get(i).run == 0 {
                mut r = false
            } else {
                let ok: bool = self.run(i)
                self.record(c.id, c.name, ok)
            }
        }
        calls.free()
    }

    // The calls of the last answer that have no result yet.
    fn open_calls(self: *Agent) (r: *Vec<LlmPart>) {
        mut r = Vec::new()
        let n: i64 = self.chat.len()
        if n == 0 { return }
        // the answer with the calls is the last message, or the one before the results
        let at: i64 = n - 1
        let results: i64 = -1
        match self.chat.msgs.get(at).role {
            LlmResults => {
                mut results = at
                mut at = at - 1
            }
            _ => {}
        }
        if at < 0 { return }
        let answer: bool = false
        match self.chat.msgs.get(at).role {
            LlmAssistant => { mut answer = true }
            _ => {}
        }
        if !answer { return }
        for p in self.chat.msgs.get(at).parts.items() {
            let call: bool = false
            match p.kind {
                LlmToolCall => { mut call = true }
                _ => {}
            }
            let answered: bool = false
            if call && results >= 0 {
                for x in self.chat.msgs.get(results).parts.items() {
                    if x.id == p.id { mut answered = true }
                }
            }
            if call && !answered { r.push(p) }
        }
    }

    // How many calls wait for the caller's answer, and call number i of
    // them: its id, its name, and its arguments as JSON in text.
    fn wants(self: *Agent) (r: i64) {
        mut r = 0
        if self.state == AGENT_TOOLS {
            let open = self.open_calls()
            mut r = open.len()
            open.free()
        }
    }

    fn wanted(self: *Agent, i: i64) (r: LlmPart) {
        let open = self.open_calls()
        mut r = open.get(i)
        open.free()
    }

    // The caller's answer to the call id: what the tool gave, or, with
    // failed, why it could not.  When every call has its answer, step
    // goes on.
    fn give(self: *Agent, id: string, text: string, failed: bool) {
        if self.state != AGENT_TOOLS { return }
        let open = self.open_calls()
        for p in open.items() {
            if p.id == id {
                llm_set(&self.out, llm_lit(text))
                self.record(p.id, p.name, !failed)
            }
        }
        open.free()
    }

    // A request ended: its answer is looked at.
    fn answered(self: *Agent, x: Result<LlmReply, LlmError>) {
        match x {
            Err(e) => {
                // thinking that a provider no longer takes back: once without it
                let thinking: bool = false
                if e.status == 400 && !self.mended {
                    mut self.mended = true
                    mut thinking = self.chat.drop_thinking() > 0
                }
                if thinking {
                    mut self.steps = self.steps - 1
                    self.request()
                } else {
                    self.fail(e.code, e.status, e.kind, e.text)
                }
            }
            Ok(reply) => {
                mut self.size = reply.in_tokens + reply.out_tokens
                mut self.in_tokens = self.in_tokens + reply.in_tokens
                mut self.out_tokens = self.out_tokens + reply.out_tokens
                match reply.stop {
                    LlmStopEnd => { mut self.state = AGENT_DONE }
                    LlmStopLength => {
                        mut self.cut = true
                        mut self.state = AGENT_DONE
                    }
                    LlmStopTools => {
                        mut self.pauses = 0
                        mut self.state = AGENT_TOOLS
                        if self.run_tools() { self.next() }
                    }
                    LlmStopPause => {
                        mut self.pauses = self.pauses + 1
                        if self.pauses > AGENT_MAX_PAUSES {
                            self.fail(LLM_ERR_STOPPED, 0, reply.reason, "the server paused the turn again and again")
                        } else {
                            self.next()
                        }
                    }
                    LlmStopRefusal => {
                        if str_len(reply.detail) > 0 {
                            self.fail(LLM_ERR_REFUSED, 0, reply.reason, reply.detail)
                        } else {
                            self.fail(LLM_ERR_REFUSED, 0, reply.reason, "the model declined to answer")
                        }
                    }
                    LlmStopOther => self.fail(LLM_ERR_STOPPED, 0, reply.reason, "the answer of the model ended in a way that the agent does not know"),
                }
            }
        }
    }

    // The next request of the question, unless it has had its steps.
    fn next(self: *Agent) {
        if self.steps >= self.max_steps {
            self.fail(LLM_ERR_STEPS, 0, "", "the model called tools for more steps than max_steps allows")
        } else {
            self.request()
        }
    }

    // The text of the call so far goes to on_text, or waits for delta.
    fn pass_text(self: *Agent) {
        let d: [u8] = self.call.delta()
        if d.len == 0 { return }
        // a new answer of the same question starts in a new paragraph
        if self.steps > 1 && self.call.told == d.len && self.text.len > 0 {
            buf_str(&self.text, "\n\n")
        }
        buf_add(&self.text, d)
        if self.on_text != 0 {
            let show = self.on_text
            show(buf_view(&self.text)[self.told..])
            mut self.told = self.text.len
        }
    }

    // Go on as far as it can without waiting: true when the question has
    // its answer, or has failed.
    fn step(self: *Agent) (r: bool) {
        if self.state == AGENT_SUMMING {
            if self.call.step() {
                let call = self.call
                mut self.call = 0
                self.summed(call.close(self.chat))
            }
        } else if self.state == AGENT_ASKING {
            let over: bool = self.call.step()
            self.pass_text()
            if over {
                let call = self.call
                mut self.call = 0
                self.answered(call.close(self.chat))
            }
        } else if self.state == AGENT_TOOLS {
            let open = self.open_calls()
            if open.len() == 0 { self.next() }
            open.free()
        }
        mut r = self.state >= AGENT_DONE || self.state == AGENT_IDLE
    }

    // What to wait for before the next step, as for a call of lib/llmc.al:
    // the descriptor (-1: only time), 4 to write or 1 to read, and for how
    // many milliseconds at most.
    fn fd(self: *Agent) (r: i64) {
        mut r = -1
        if self.call != 0 { mut r = self.call.fd() }
    }

    fn events(self: *Agent) (r: i64) {
        mut r = 1
        if self.call != 0 { mut r = self.call.events() }
    }

    fn wait_ms(self: *Agent) (r: i64) {
        mut r = 50
        if self.call != 0 { mut r = self.call.wait_ms() }
    }

    // Wait for that (poll: the thread is held).
    fn wait(self: *Agent) {
        if self.call != 0 {
            self.call.wait()
        } else if self.state == AGENT_TOOLS {
            __poll(0, 0, 50)
        }
    }

    // The text of the model that came since the last delta, when on_text
    // is not set; good until the next step.
    fn delta(self: *Agent) (r: [u8]) {
        mut r = buf_view(&self.text)[self.told..]
        mut self.told = self.text.len
    }

    // The names of the tools that were called since the last call of
    // used, each followed by a line feed; good until the next step.  A
    // program that shows what the agent is doing reads them after a step.
    fn used(self: *Agent) (r: [u8]) {
        mut r = buf_view(&self.ran)[self.ran_told..]
        mut self.ran_told = self.ran.len
    }

    // The answer of the question that step ended: the text of the model,
    // good until the next question, or the error.
    fn end(self: *Agent) (r: Result<string, LlmError>) {
        if self.state == AGENT_DONE {
            return Ok(self.chat.answer())
        }
        if self.state != AGENT_FAILED {
            self.stop()
            self.fail(LLM_ERR_STOPPED, 0, "", "the question was given up before its answer")
        }
        Err(LlmError {
            code: self.err_code,
            status: self.err_status,
            kind: llm_cstr(&self.err_kind),
            text: llm_cstr(&self.err_text)
        })
    }

    // Ask a question and wait for the answer.
    fn ask(self: *Agent, text: string) (r: Result<string, LlmError>) {
        self.begin(text)
        while !self.step() {
            if self.state == AGENT_TOOLS {
                // nobody else answers the tools of the caller here
                let open = self.open_calls()
                for p in open.items() {
                    self.give(p.id, "This tool cannot be run here.", true)
                }
                open.free()
            } else {
                self.wait()
            }
        }
        self.end()
    }

    // Give up the question that is asked.
    fn stop(self: *Agent) {
        if self.call != 0 {
            self.call.drop()
            mut self.call = 0
        }
        mut self.state = AGENT_IDLE
    }

    // Give up the question that was asked last, and take it out of the
    // conversation with everything that followed it (what the model
    // said, the calls of tools and their results): the conversation is
    // as it was before the question, for a person who stops an answer
    // and asks something else.
    fn take_back(self: *Agent) {
        self.stop()
        while self.chat.len() > self.asked_at {
            self.drop_last()
        }
    }

    // A new conversation: the messages go, the system prompt and the
    // tools stay.
    fn reset(self: *Agent) {
        self.stop()
        self.chat.clear()
        mut self.size = 0
    }

    // The conversation into the file path: true when it was written.
    fn save(self: *Agent, path: string) (r: bool) {
        let b = make(Buf)
        self.chat.save(b)
        mut r = os_write_file(path, buf_view(b)) >= 0
        buf_free(b)
        free(b)
    }

    // The conversation that save wrote takes the place of this one: false
    // when the file is none.
    fn load(self: *Agent, path: string) (r: bool) {
        let bytes: [u8] = os_read_file(path)
        mut r = false
        if bytes.len > 0 {
            match LlmChat::load(bytes) {
                Some(c) => {
                    self.stop()
                    // the system prompt of the agent stays
                    c.set_system(self.chat.system)
                    self.chat.free()
                    mut self.chat = c
                    mut self.size = 0
                    mut r = true
                }
                None => {}
            }
            free(bytes)
        }
    }

    // Gives the memory back; self must not be used afterwards.  The Llm
    // stays.
    fn free(self: *Agent) {
        self.stop()
        self.chat.free()
        for t in self.tools.items() {
            str_free(t.name)
            str_free(t.description)
            str_free(t.schema)
        }
        for d in self.defs.items() {
            if str_len(d.raw) > 0 { str_free(d.raw) }
        }
        self.tools.free()
        self.defs.free()
        self.adoc.free()
        self.sdoc.free()
        buf_free(&self.question)
        buf_free(&self.text)
        buf_free(&self.out)
        buf_free(&self.ran)
        buf_free(&self.err_kind)
        buf_free(&self.err_text)
        buf_free(&self.bad)
        free(self)
    }
}

// === An agent in a graph ===

// One question to the agent, from a coroutine: the answer when it is
// there.  The coroutine that calls this must be the one that waits, so
// the waiting is written where it is used (agent_node below, and the
// connections of lib/bot.al); this function is the part that does not
// wait.
fn agent_answer(a: *Agent) (r: AgentAnswer) {
    match a.end() {
        Ok(text) => { mut r = AgentAnswer { ok: true, text: llm_str(text) } }
        Err(e) => { mut r = AgentAnswer { ok: false, text: llm_str(e.text) } }
    }
}

// An agent as a node of a graph: every question that comes on its edge
// is asked, one after the other, and its answer goes on (a new string,
// which str_free gives back; an error as a text that begins with
// "error: ").  With owns, the node gives each question back with
// str_free when it is asked, as the next node of a chain of agents does
// with the answers of the one before it:
//
//   let w: i64 = graph_threads(1)
//   questions |> agent_node(writer, false) |> agent_node(editor, true) |> answers
//
// A graph runs its nodes on several threads at once, and an Llm, its
// agents and the libraries under them are for one thread: a graph with
// agents runs on one (graph_threads(1)), where the agents take turns
// while they wait for their models.
coro agent_node(questions: stream<string>, a: *Agent, owns: bool) (answers: stream<string>) {
    for q in questions {
        a.begin(q)
        if owns { str_free(q) }
        while !a.step() {
            let e: i64 = 0
            if a.events() == 4 {
                mut e = io_wait_write_for(a.fd(), a.wait_ms())
            } else {
                mut e = io_wait_read_for(a.fd(), a.wait_ms())
            }
        }
        let x = agent_answer(a)
        if x.ok {
            yield x.text
        } else {
            let text: string = str_cat("error: ", x.text)
            str_free(x.text)
            yield text
        }
    }
}

// === Notes: what an agent keeps between conversations ===

struct AgentNote {
    id: i64,
    time: i64,          // when it was written (seconds since 1970)
    text: string
}

struct AgentNotes {
    path: string,       // the file they are kept in
    notes: *Vec<AgentNote>,
    next: i64           // the id of the next note
}

impl AgentNotes {
    // The notes of the file path (none when there is no such file yet).
    fn open(path: string) (r: *AgentNotes) {
        mut r = make(AgentNotes)
        mut r.path = llm_str(path)
        mut r.notes = Vec::new()
        mut r.next = 1
        let bytes: [u8] = os_read_file(path)
        if bytes.len > 0 {
            let d = LlmDoc::new()
            if d.read(bytes) {
                let list: i64 = d.get(0, "notes")
                for i in 0..d.count(list) {
                    let n: i64 = d.item(list, i)
                    let note = AgentNote { id: d.int(d.get(n, "id")), time: d.int(d.get(n, "time")), text: d.text(d.get(n, "text")) }
                    r.notes.push(note)
                    if note.id >= r.next { mut r.next = note.id + 1 }
                }
            }
            d.free()
            free(bytes)
        }
    }

    // Write the file: true when that worked.
    fn store(self: *AgentNotes) (r: bool) {
        let b = make(Buf)
        buf_str(b, "{\"notes\":[")
        for n in self.notes.items() {
            llm_comma(b)
            buf_str(b, "{\"id\":")
            buf_num(b, n.id)
            buf_str(b, ",\"time\":")
            buf_num(b, n.time)
            llm_member(b, "text", n.text)
            buf_byte(b, '}')
        }
        buf_str(b, "]}\n")
        mut r = os_write_file(self.path, buf_view(b)) >= 0
        buf_free(b)
        free(b)
    }

    // A new note: its id.
    fn add(self: *AgentNotes, text: string) (r: i64) {
        mut r = self.next
        self.notes.push(AgentNote { id: r, time: time_now_s(), text: llm_str(text) })
        mut self.next = r + 1
    }

    // The note id leaves: true when it was there.
    fn remove(self: *AgentNotes, id: i64) (r: bool) {
        mut r = false
        for i in 0..self.notes.len() {
            if !r && self.notes.get(i).id == id {
                str_free(self.notes.remove(i).text)
                mut r = true
            }
        }
    }

    // The notes that have most of the words of query, the newest first
    // among equals, at most max of them, as lines "ID: text" at the end
    // of out; with no word in query, the newest ones.  How many.
    fn find(self: *AgentNotes, query: string, max: i64, out: *Buf) (r: i64) {
        let n: i64 = self.notes.len()
        let score: [i64] = make([i64], n + 1)
        let q: [u8] = agent_lower(llm_lit(query))
        let words: i64 = 0
        let at: i64 = 0
        while at < q.len {
            // a word: letters, digits and bytes of UTF-8 beyond ASCII
            while at < q.len && !agent_word_byte(q[at]) {
                mut at = at + 1
            }
            let e: i64 = at
            while e < q.len && agent_word_byte(q[e]) {
                mut e = e + 1
            }
            if e - at >= 2 {
                mut words = words + 1
                for i in 0..n {
                    let text: [u8] = agent_lower(llm_lit(self.notes.get(i).text))
                    if agent_has(text, q[at..e]) { mut score[i] = score[i] + 1 }
                    free(text)
                }
            }
            mut at = e
        }
        mut r = 0
        let best: i64 = words
        while r < max && best >= 0 {
            // the newest first: from the end
            let i: i64 = n - 1
            while i >= 0 && r < max {
                if score[i] == best && (best > 0 || words == 0) {
                    buf_num(out, self.notes.get(i).id)
                    buf_str(out, ": ")
                    buf_str(out, self.notes.get(i).text)
                    buf_byte(out, '\n')
                    mut r = r + 1
                }
                mut i = i - 1
            }
            mut best = best - 1
        }
        free(score)
        free(q)
    }
}

fn agent_word_byte(c: i64) (r: bool) {
    mut r = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c >= 128
}

// The bytes in lower case (ASCII), in new memory.
fn agent_lower(t: [u8]) (r: [u8]) {
    mut r = make([u8], t.len)
    for i in 0..t.len {
        let c: i64 = t[i]
        if c >= 'A' && c <= 'Z' { mut c = c + 32 }
        mut r[i] = u8(c)
    }
}

// true when the bytes w stand somewhere in t.
fn agent_has(t: [u8], w: [u8]) (r: bool) {
    mut r = false
    let i: i64 = 0
    while !r && i + w.len <= t.len {
        if llm_starts(t[i..], w) { mut r = true }
        mut i = i + 1
    }
}

// The agent gets tools to keep notes in the file path, which a later
// run of the program finds again: remember(note), recall(query) and
// forget(id).  The notes that came back.
fn agent_notes(a: *Agent, path: string) (r: *AgentNotes) {
    let notes = AgentNotes::open(path)
    a.tool("remember", "Write down a fact that will matter in later conversations: a preference of the user, a decision, a name, a date. Call this when the user tells you something worth keeping, or asks you to remember it. One fact a note, in a full sentence.",
        "note: string - the fact, in a sentence that can be understood alone",
        |args: *ToolArgs, out: *Buf| (ok: bool) {
            let id: i64 = notes.add(args.str("note"))
            mut ok = notes.store()
            if ok {
                buf_str(out, "Remembered as note ")
                buf_num(out, id)
                buf_byte(out, '.')
            } else {
                buf_str(out, "The note could not be written to its file.")
            }
        })
    a.tool("recall", "Look up what was written down in earlier conversations. Call this before you answer a question that may depend on what the user told you before, or when the user asks what you remember.",
        "query: string - words to look for, or nothing for the newest notes",
        |args: *ToolArgs, out: *Buf| (ok: bool) {
            if notes.find(args.str("query"), 8, out) == 0 {
                buf_str(out, "There are no notes about that.")
            }
            mut ok = true
        })
    a.tool("forget", "Delete a note that is wrong or no longer wanted. Call recall first to find its number.",
        "id: integer - the number of the note",
        |args: *ToolArgs, out: *Buf| (ok: bool) {
            mut ok = notes.remove(args.int("id", 0))
            if ok {
                mut ok = notes.store()
                buf_str(out, "Forgotten.")
            } else {
                buf_str(out, "There is no note of that number.")
            }
        })
    mut r = notes
}
