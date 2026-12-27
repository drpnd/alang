// lib/bot.al: bots: agents (lib/agent.al) that people talk to, each
// person in a conversation of their own, on a terminal, over HTTP, as
// server-sent events and over a WebSocket, with a chat page for a
// browser.
//
//   fn helper(session: string) (r: *Agent) {
//       let a = Agent::new(g_llm)
//       a.system("You are the help desk of the library.")
//       ... a.tool(...) ...
//       mut r = a
//   }
//
//   let bot = Bot::new(helper)
//   bot.console()                          // a chat on the terminal, with
//                                          // the keys of lib/lineedit.al
//   bot.serve("127.0.0.1", 8080)           // or a server, until bot.stop()
//
// A Bot makes an agent for every session with the function it is given,
// and keeps it while the session lives: until nobody has written to it
// for bot.idle_s seconds, or until there are more than bot.max_sessions
// and it is the one that waited longest.  A session has an id, which the
// client gives (letters, digits, _ . - up to 64) or gets.  Whoever knows
// the id of a session can go on with it: the ids that the bot makes
// cannot be guessed, so let it make them unless the clients are your own.
//
// The server (bot.serve, or bot.listen for a scheduler of the program's
// own) answers:
//
//   GET  /            the chat page (bot.title; bot.page = false: none)
//   POST /chat        {"text": "...", "session": "ID", "stream": false}
//                     -> {"session": "ID", "text": "the answer"}
//                     with "stream": true the answer comes as server-sent
//                     events: session {"session"}, delta {"text"}, tool
//                     {"name"}, done {"text", "cut"}, error {"error"}
//   POST /reset       {"session": "ID"}: the conversation starts anew
//   GET  /ws          a WebSocket: every text message is a question (its
//                     text, or {"text": "..."}); the bot sends
//                     {"type": "session", "session"}, then for a question
//                     "delta" {"text"}, "tool" {"name"}, "done" {"text"}
//                     or "error" {"text"}; {"type": "stop"} gives a
//                     question up, {"type": "reset"} starts anew.
//                     /ws?session=ID goes on with a session
//   GET  /health      {"status": "ok"}
//
// An error is {"error": "what was wrong"} with its status: 400 a request
// that is not right, 401 no key, 403 a page or a host that may not ask,
// 409 a session that is still answering, 429 too many sessions at work,
// 502 the model failed.
//
// Who may ask.  bot.key = "..." makes every request need the header
// Authorization: Bearer KEY (a WebSocket of a browser, which cannot send
// one, sends {"key": "..."} as its first message).  A page of another
// site may not ask at all: a request with an Origin other than the bot's
// own address is refused, unless bot.origins names it ("https://a.example,
// https://b.example", or "*").  A bot without a key that listens on this
// machine only (127.0.0.1, ::1) takes requests for localhost alone, so
// that a page elsewhere cannot reach it under a name of its own.  Give a
// bot whose tools do more than read a key, and one that others can reach
// too; bot.cert(chain, key) serves it over TLS.
//
// One thread serves all connections, each in a coroutine, and the tools
// of the agents run in that thread: a tool that takes long holds up
// every conversation.
//
// The chat on the terminal (bot.console) reads with the line editor of
// lib/lineedit.al: the keys of a shell, the questions before with Up,
// Down and Ctrl-R (bot.history = "FILE" keeps them from run to run), a
// question of several lines (Alt-Enter, a pasted text, """ marks), and
// Ctrl-C, which stops an answer and takes its question back.  A program
// with a chat of its own asks with bot_ask(agent, editor, question).
//
// Import it as import "lib/bot.al" (it imports lib/agent.al, lib/http.al,
// lib/ws.al, lib/tls.al, lib/map.al, lib/spawn.al, lib/lineedit.al and
// lib/bot_page.al).

import "lib/agent.al"
import "lib/http.al"
import "lib/ws.al"
import "lib/tls.al"
import "lib/map.al"
import "lib/spawn.al"
import "lib/lineedit.al"
import "lib/bot_page.al"

const BOT_READ = 0          // the states of a connection: a request of HTTP is read
const BOT_TURN = 1          //   the agent of its session answers
const BOT_WS = 2            //   a WebSocket waits for a message
const BOT_CLOSE = 3

const BOT_PLAIN = 0         // how an answer goes back: whole, as JSON
const BOT_EVENTS = 1        //   as server-sent events
const BOT_SOCKET = 2        //   as messages of a WebSocket

const BOT_MAX_REQUEST = 1114112     // the most bytes of a request: 1 MiB and its head

struct BotSession {
    id: string,
    agent: *Agent,
    busy: bool,             // a question is being answered
    held: i64,              // the WebSockets that are open on it
    last: i64,              // when it was last asked (time_clock_ns)
    asked: i64              // its questions so far
}

struct Bot {
    make: fn(string) (*Agent),      // the agent of a new session, from its id
    drop: fn(*Agent),               // what a session's agent goes to at its end; 0: a.free()
    sessions: *Map<string, *BotSession>,
    max_sessions: i64,
    idle_s: i64,                    // seconds after which a silent session ends; 0: never
    key: string,                    // "": no key is asked for
    origins: string,                // origins of pages that may ask beside the bot's own; "*": any
    title: string,
    history: string,                // console: the file that keeps the questions; "": none
    page: bool,                     // the chat page is served
    log: bool,                      // a line on the standard error for every request
    max_text: i64,                  // the most bytes of a question
    max_conns: i64,                 // connections at a time
    read_s: i64,                    // seconds a request may take to arrive
    conns: i64,
    stopped: bool,
    local: bool,                    // it listens on this machine only
    tls: *TlsConfig                 // 0: plain HTTP
}

// One connection of the server.
struct BotConn {
    http: *Http,
    state: i64,
    mode: i64,
    session: *BotSession,           // the session whose agent answers, in BOT_TURN
    mine: *BotSession,              // the session of a WebSocket, once it may ask
    want: string,                   // the id of that session
    authed: bool,                   // a WebSocket: the key was given
    last: bool,                     // the connection ends after what is sent
    until: i64,                     // BOT_READ: when the request must be in
    quiet: i64                      // BOT_WS: since when the client has said nothing
}

// === Sessions ===

// true when the bytes are an id: 1 to 64 letters, digits, _ . and -.
fn bot_id_ok(t: [u8]) (r: bool) {
    mut r = t.len >= 1 && t.len <= 64
    for c in t {
        let letter: bool = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
        if !letter && c != '_' && c != '-' && c != '.' { mut r = false }
    }
}

// A new id that nobody can guess: 32 digits of hexadecimal.  "" when the
// kernel gives no random bytes: an id that others can guess would let
// them into the conversation, and "" is no id (bot_id_ok), so the
// request that wanted a new one is refused.
fn bot_new_id() (r: string) {
    let bytes: [u8] = make([u8], 16)
    let b = make(Buf)
    if __random(bytes.ptr, 16) == 0 {
        for c in bytes {
            buf_hex(b, c, 2)
        }
    }
    mut r = llm_string(buf_view(b))
    buf_free(b)
    free(b)
    free(bytes)
}

// true when a and b are the same bytes, in a time that does not say
// where they differ.
fn bot_same(a: [u8], b: [u8]) (r: bool) {
    let d: i64 = a.len ^ b.len
    for i in 0..a.len {
        if b.len > 0 { mut d = d | (a[i] ^ b[i % b.len]) }
    }
    mut r = d == 0
}

impl Bot {
    // A bot whose sessions get their agent from make.
    fn new(make_agent: fn(string) (*Agent)) (r: *Bot) {
        mut r = make(Bot)
        mut r.make = make_agent
        mut r.sessions = Map::new()
        mut r.max_sessions = 1000
        mut r.idle_s = 3600
        mut r.key = ""
        mut r.origins = ""
        mut r.title = "Chat"
        mut r.page = true
        mut r.max_text = 100000
        mut r.max_conns = 256
        mut r.read_s = 60
    }

    // The session ends: its agent goes back.
    fn end(self: *Bot, s: *BotSession) {
        let gone = self.sessions.remove(s.id)
        if self.drop != 0 {
            let f = self.drop
            f(s.agent)
        } else {
            s.agent.free()
        }
        str_free(s.id)
        free(s)
    }

    // The sessions that nobody wrote to for idle_s seconds end.
    fn sweep(self: *Bot) {
        if self.idle_s <= 0 { return }
        let old: i64 = time_clock_ns() - self.idle_s * 1000000000
        let i: i64 = 0
        while i < self.sessions.len() {
            let s: *BotSession = self.sessions.values()[i]
            if !s.busy && s.held == 0 && s.last < old {
                self.end(s)             // the last one takes its place
            } else {
                mut i = i + 1
            }
        }
    }

    // The session id, made when there is none yet; 0 when there are
    // max_sessions and every one is at work.
    fn session(self: *Bot, id: string) (r: *BotSession) {
        match self.sessions.get(id) {
            Some(s) => { return s }
            None => {}
        }
        self.sweep()
        if self.sessions.len() >= self.max_sessions {
            // the one that waited longest makes room
            let oldest: *BotSession = 0
            for s in self.sessions.values() {
                if !s.busy && s.held == 0 && (oldest == 0 || s.last < oldest.last) { mut oldest = s }
            }
            if oldest == 0 { return 0 }
            self.end(oldest)
        }
        let s = make(BotSession)
        mut s.id = llm_str(id)
        let f = self.make
        mut s.agent = f(s.id)
        mut s.last = time_clock_ns()
        let was = self.sessions.put(s.id, s)
        mut r = s
    }

    // The server is to take requests over TLS, with the certificate chain
    // and the key of the two PEM files: true when they are right.
    fn cert(self: *Bot, chain_path: string, key_path: string) (r: bool) {
        let cfg: *TlsConfig = tls_config()
        mut r = tls_config_files(cfg, chain_path, key_path) == 1
        if r { mut self.tls = cfg }
    }

    // Listen at the address ("127.0.0.1", "::1", "0.0.0.0", "::") and the
    // port, and serve in the scheduler q, whose sched_run the program
    // calls: 0, or -1 when the address is none or the port is taken.
    fn listen(self: *Bot, q: i64, address: string, port: i64) (r: i64) {
        let a: *NetIp = make(NetIp)
        mut r = -1
        if net_ip_parse(llm_lit(address), a) >= 0 {
            let sfd: i64 = net_listen_at(a, port, 128)
            if sfd >= 0 {
                mut self.local = address == "::1" || llm_begins(llm_lit(address), "127.")
                sched_spawn(q, coro_new(bot_listener, self, q, sfd))
                mut r = 0
            }
        }
        free(a)
    }

    // Listen and serve until stop: 0, or -1 when it cannot listen.
    fn serve(self: *Bot, address: string, port: i64) (r: i64) {
        let q: i64 = sched_new()
        mut r = self.listen(q, address, port)
        if r == 0 { sched_run(q) }
    }

    // The server takes no more connections, and those there end when
    // their answer is sent.
    fn stop(self: *Bot) {
        mut self.stopped = true
    }

    // A chat on the terminal: a text typed there (lib/lineedit.al: the
    // keys of a shell, several lines if wanted) or a line of the standard
    // input is a question, and the answer is written as it comes.  Ctrl-C
    // stops an answer and takes its question back; /reset starts anew;
    // /quit, Ctrl-D, Ctrl-C twice in an empty line and the end of the
    // input end it.
    fn console(self: *Bot) {
        let s: *BotSession = self.session("console")
        let a: *Agent = s.agent
        let ed = LineEdit::new()
        ed.complete("/reset")
        ed.complete("/help")
        ed.complete("/quit")
        if str_len(self.history) > 0 { ed.keep(self.history) }
        let stops: i64 = 0
        let go: bool = true
        while go {
            let got: i64 = ed.read_watch("> ")
            if got == LINE_END {
                mut go = false
            } else if got == LINE_STOP {
                if ed.dropped_nothing() {
                    mut stops = stops + 1
                    if stops >= 2 {
                        mut go = false
                    } else {
                        os_write_str(os_stderr(), "(Ctrl-C again, Ctrl-D or /quit ends)\n")
                    }
                }
            } else {
                mut stops = 0
                let q: string = llm_string(tool_trim(ed.text()))
                if q == "/quit" {
                    mut go = false
                } else if q == "/reset" {
                    a.reset()
                    os_write_str(os_stdout(), "(a new conversation)\n")
                } else if q == "/help" {
                    os_write_str(os_stderr(), "/reset   start a new conversation\n/quit    end the program\n")
                    if ed.on_terminal() { line_help(os_stderr()) }
                } else if str_len(q) > 0 {
                    match bot_ask(a, ed, q) {
                        Ok(text) => os_write_str(os_stdout(), "\n"),
                        Err(err) => {
                            if err.code == LLM_ERR_STOPPED {
                                os_write_str(os_stderr(), "\n(stopped: the question is taken back)\n")
                            } else {
                                os_write_str(os_stderr(), "\nerror: ")
                                os_eprintln(err.text)
                            }
                        }
                    }
                }
                str_free(q)
            }
        }
        ed.free()
    }
}

// One question of a chat on the terminal, as ask of an agent: the text of
// the model goes to the standard output as it comes (unless the agent has
// an on_text of its own), the names of the tools that ran to the standard
// error ("[add, now]"), and the answer, or the error, is the result.
// While it waits, the person at the terminal of the editor ed can stop it
// with Ctrl-C: the question is taken back (a.take_back), and the error
// has the code LLM_ERR_STOPPED.  The editor's watch for Ctrl-C is on
// afterwards (ed.read_watch began it with the question, or it begins
// here): the next read goes on from it, and ed.unwatch() or ed.free()
// ends it.
fn bot_ask(a: *Agent, ed: *LineEdit, q: string) (r: Result<string, LlmError>) {
    let note = make(Buf)
    ed.watch()
    a.begin(q)
    let over: bool = false
    while !over {
        mut over = a.step()
        os_write_all(os_stdout(), a.delta())
        // the tools that ran, on a line of their own
        let used: [u8] = a.used()
        if used.len > 0 {
            buf_clear(note)
            buf_str(note, "[")
            for c in used[0..used.len - 1] {
                if c == '\n' { buf_str(note, ", ") } else { buf_byte(note, c) }
            }
            buf_str(note, "]\n")
            os_write_all(os_stderr(), buf_view(note))
        }
        if !over {
            if a.state == AGENT_TOOLS {
                // nobody else answers the tools of the caller here
                let open = a.open_calls()
                for p in open.items() {
                    a.give(p.id, "This tool cannot be run here.", true)
                }
                open.free()
            } else {
                ed.wait(a.fd(), a.events(), a.wait_ms())
            }
            if ed.stopped() {
                a.take_back()
                mut over = true
            }
        }
    }
    buf_free(note)
    free(note)
    mut r = a.end()
}

// === The server: what does not wait ===

// The value of the header name of the request as bytes (empty for none).
fn bot_header(c: *Http, name: string) (r: [u8]) {
    let at: i64 = http_header(c, name)
    mut r = llm_lit("")
    if at >= 0 { mut r = view([u8], c.got.ptr + at, g_http_vlen) }
}

// {"error": text} with the status.
fn bot_error(c: *Http, status: i64, text: string) {
    let b: *Buf = http_scratch(c)
    buf_clear(b)
    buf_str(b, "{\"error\":")
    json_put_cstr(b, text)
    buf_str(b, "}\n")
    if status == 401 {
        http_respond(c, status, "application/json", buf_view(b), "WWW-Authenticate: Bearer\r\n")
    } else {
        http_respond(c, status, "application/json", buf_view(b), 0)
    }
}

// true when the request has the key of the bot (or the bot has none).
fn bot_has_key(b: *Bot, c: *Http) (r: bool) {
    mut r = str_len(b.key) == 0
    if !r {
        let v: [u8] = bot_header(c, "authorization")
        if v.len > 7 && (llm_begins(v, "Bearer ") || llm_begins(v, "bearer ")) {
            mut r = bot_same(v[7..], llm_lit(b.key))
        }
    }
}

// A host as a request names it, without its port.
fn bot_host_name(h: [u8]) (r: [u8]) {
    let e: i64 = h.len
    if h.len > 0 && h[0] == '[' {
        mut e = 0
        while e < h.len && h[e] != ']' {
            mut e = e + 1
        }
        if e < h.len { mut e = e + 1 }
    } else {
        mut e = 0
        while e < h.len && h[e] != ':' {
            mut e = e + 1
        }
    }
    mut r = h[0..e]
}

// May the request ask at all?  0 yes; else the status, and why says why.
// See "Who may ask" at the top of this file.
fn bot_may_ask(b: *Bot, c: *Http) (r: i64) {
    let host: [u8] = bot_header(c, "host")
    let origin: [u8] = bot_header(c, "origin")
    mut r = 0
    if b.local && str_len(b.key) == 0 {
        let name: [u8] = bot_host_name(host)
        if !llm_same(name, "localhost") && !llm_same(name, "127.0.0.1") && !llm_same(name, "[::1]") {
            return 403
        }
    }
    if origin.len > 0 && b.origins != "*" {
        // the bot's own address, as a page of it names it
        let own: bool = false
        if llm_begins(origin, "http://") { mut own = bot_same(origin[7..], host) }
        if llm_begins(origin, "https://") { mut own = bot_same(origin[8..], host) }
        if !own {
            // one of the list
            let list: [u8] = llm_lit(b.origins)
            let at: i64 = 0
            let found: bool = false
            while at < list.len {
                let e: i64 = at
                while e < list.len && list[e] != ',' {
                    mut e = e + 1
                }
                let one: [u8] = tool_trim(list[at..e])
                if one.len > 0 && one.len == origin.len && llm_starts(origin, one) { mut found = true }
                mut at = e + 1
            }
            if !found { mut r = 403 }
        }
    }
}

// The headers that go with the page.
fn bot_page_headers() (r: string) {
    mut r = "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nCache-Control: no-cache\r\n"
}

// A line for the log: what was asked and what became of it.
fn bot_log(b: *Bot, c: *Http, status: i64, session: string) {
    if !b.log { return }
    let line = make(Buf)
    let a: *NetIp = make(NetIp)
    let text: [u8] = make([u8], 64)
    buf_str(line, "[bot] ")
    if net_peer(http_fd(c), a) >= 0 {
        let n: i64 = net_ip_text(a, text)
        if n > 0 { buf_add(line, text[0..n]) }
    }
    buf_byte(line, ' ')
    buf_bytes(line, c.got.ptr + c.method, c.method_len)
    buf_byte(line, ' ')
    for ch in http_path(c) {
        // what a terminal would take as a command is not written
        if ch < ' ' || ch == 127 { buf_byte(line, '?') } else { buf_byte(line, ch) }
    }
    buf_byte(line, ' ')
    buf_num(line, status)
    if str_len(session) > 0 {
        buf_byte(line, ' ')
        buf_str(line, session)
    }
    buf_byte(line, '\n')
    os_write_all(os_stderr(), buf_view(line))
    buf_free(line)
    free(line)
    free(a)
    free(text)
}

// A message of a WebSocket: {"type": kind, name: text}.
fn bot_ws_say(c: *Http, kind: string, name: string, text: [u8]) {
    let b: *Buf = http_scratch(c)
    buf_clear(b)
    buf_str(b, "{\"type\":")
    json_put_cstr(b, kind)
    if str_len(name) > 0 {
        buf_byte(b, ',')
        json_put_key(b, name)
        json_put_str(b, text)
    }
    buf_byte(b, '}')
    ws_put(&c.out, 1, buf_view(b))
}

// An event of an answer that comes as server-sent events: {name: text}.
fn bot_event(c: *Http, event: string, name: string, text: [u8], cut: bool) {
    let b: *Buf = http_scratch(c)
    let j = make(Buf)
    buf_byte(j, '{')
    json_put_key(j, name)
    json_put_str(j, text)
    if cut { buf_str(j, ",\"cut\":true") }
    buf_byte(j, '}')
    buf_clear(b)
    sse_put(b, event, buf_view(j))
    http_chunk(c, buf_view(b))
    buf_free(j)
    free(j)
}

// A question for the session s starts on the connection x.
fn bot_begin(x: *BotConn, s: *BotSession, text: string) {
    mut s.busy = true
    mut s.last = time_clock_ns()
    mut s.asked = s.asked + 1
    mut x.session = s
    mut x.state = BOT_TURN
    s.agent.begin(text)
}

// The turn of the connection x is over, with an answer or without: its
// session is free again.
fn bot_turn_end(x: *BotConn) {
    if x.session != 0 {
        mut x.session.busy = false
        mut x.session.last = time_clock_ns()
        mut x.session = 0
    }
}

// What the agent has said since the last time goes to the client, and
// when the agent is done (over), the end of the answer.
fn bot_progress(b: *Bot, x: *BotConn, over: bool) {
    let c: *Http = x.http
    let s: *BotSession = x.session
    let a: *Agent = s.agent
    let d: [u8] = a.delta()
    let used: [u8] = a.used()
    if x.mode != BOT_PLAIN {
        // the text that came, then the tools that ran after it
        if d.len > 0 {
            if x.mode == BOT_EVENTS {
                bot_event(c, "delta", "text", d, false)
            } else {
                bot_ws_say(c, "delta", "text", d)
            }
        }
        let at: i64 = 0
        while at < used.len {
            let e: i64 = at
            while e < used.len && used[e] != '\n' {
                mut e = e + 1
            }
            if x.mode == BOT_EVENTS {
                bot_event(c, "tool", "name", used[at..e], false)
            } else {
                bot_ws_say(c, "tool", "name", used[at..e])
            }
            mut at = e + 1
        }
    }
    if !over { return }
    let ok: bool = false
    let text: string = ""
    let cut: bool = a.cut
    match a.end() {
        Ok(answer) => {
            mut ok = true
            mut text = answer
        }
        Err(e) => { mut text = e.text }
    }
    if x.mode == BOT_SOCKET {
        if ok { bot_ws_say(c, "done", "text", llm_lit(text)) } else { bot_ws_say(c, "error", "text", llm_lit(text)) }
        mut x.state = BOT_WS
        mut x.quiet = time_clock_ns()
    } else {
        if x.mode == BOT_EVENTS {
            if ok { bot_event(c, "done", "text", llm_lit(text), cut) } else { bot_event(c, "error", "error", llm_lit(text), false) }
            http_chunk_end(c)
            bot_log(b, c, 200, s.id)
        } else if ok {
            let j: *Buf = http_scratch(c)
            buf_clear(j)
            buf_str(j, "{\"session\":")
            json_put_cstr(j, s.id)
            buf_str(j, ",\"text\":")
            json_put_cstr(j, text)
            if cut { buf_str(j, ",\"cut\":true") }
            buf_str(j, "}\n")
            http_respond(c, 200, "application/json", buf_view(j), 0)
            bot_log(b, c, 200, s.id)
        } else {
            bot_error(c, 502, text)
            bot_log(b, c, 502, s.id)
        }
        if http_keep(c) == 0 { mut x.last = true }
        http_next(c)
        mut x.state = BOT_READ
        mut x.until = time_clock_ns() + b.read_s * 1000000000
    }
    bot_turn_end(x)
}

// The session that the member "session" of the request d names, or a new
// one when it names none; 0, and the answer is written, when the id is
// not right or there is no room.
fn bot_session_of(b: *Bot, c: *Http, d: *LlmDoc) (r: *BotSession) {
    let id: string = d.text(d.get(0, "session"))
    mut r = 0
    if str_len(id) == 0 {
        str_free(id)
        mut id = bot_new_id()
    }
    if !bot_id_ok(llm_lit(id)) {
        bot_error(c, 400, "the id of a session is 1 to 64 letters, digits, _ . and -")
    } else {
        mut r = b.session(id)
        if r == 0 { bot_error(c, 429, "too many sessions are at work: try again later") }
    }
    str_free(id)
}

// A whole request of HTTP is in: it is answered, or the turn of an
// agent begins, or the connection becomes a WebSocket.
fn bot_request(b: *Bot, x: *BotConn, d: *LlmDoc) {
    let c: *Http = x.http
    let path: [u8] = http_path(c)
    let get: bool = http_method_is(c, "GET") == 1
    let post: bool = http_method_is(c, "POST") == 1
    let status: i64 = 200
    let done: bool = true           // the request is answered here
    let origin: [u8] = bot_header(c, "origin")
    // a page of an origin that may ask reads the answers; any other does not
    http_cors(c, 1)
    let refused: i64 = bot_may_ask(b, c)
    if refused == 0 && origin.len > 0 { http_cors(c, 2) }
    if refused != 0 {
        mut status = refused
        bot_error(c, status, "this address may not ask the bot")
    } else if http_method_is(c, "OPTIONS") == 1 {
        // a page of another origin asks first what it may send
        mut status = 204
        http_respond(c, 204, 0, llm_lit(""), "Access-Control-Allow-Methods: GET, POST\r\nAccess-Control-Allow-Headers: content-type, authorization\r\nAccess-Control-Max-Age: 600\r\n")
    } else if get && llm_same(path, "/health") {
        http_respond(c, 200, "application/json", llm_lit("{\"status\":\"ok\"}\n"), 0)
    } else if get && (llm_same(path, "/") || llm_same(path, "/index.html")) && b.page {
        let page = make(Buf)
        bot_page(page, llm_lit(b.title))
        http_respond(c, 200, "text/html; charset=utf-8", buf_view(page), bot_page_headers())
        buf_free(page)
        free(page)
    } else if get && llm_same(path, "/ws") {
        if ws_asked(c) != 1 {
            mut status = 400
            bot_error(c, 400, "/ws is a WebSocket")
        } else if str_len(b.key) > 0 && bot_header(c, "authorization").len > 0 && !bot_has_key(b, c) {
            mut status = 401
            bot_error(c, 401, "the key is not right")
        } else {
            // /ws?session=ID goes on with a session
            let t: [u8] = http_target(c)
            let at: i64 = llm_find(t, "session=", 0)
            let id: string = 0
            if at >= 0 {
                let e: i64 = at + 8
                while e < t.len && t[e] != '&' {
                    mut e = e + 1
                }
                mut id = llm_string(t[at + 8..e])
            } else {
                mut id = bot_new_id()
            }
            if !bot_id_ok(llm_lit(id)) {
                str_free(id)
                mut status = 400
                bot_error(c, 400, "the id of a session is 1 to 64 letters, digits, _ . and -")
            } else {
                mut status = 101
                mut x.authed = bot_has_key(b, c)
                mut x.want = id
                ws_accept(c)
                bot_log(b, c, 101, id)
                http_next(c)
                mut x.mode = BOT_SOCKET
                mut x.state = BOT_WS
                mut x.quiet = time_clock_ns()
                // its session is made once it may ask: now, or when its key has come
                if x.authed { bot_ws_session(b, x) }
                return
            }
        }
    } else if post && (llm_same(path, "/chat") || llm_same(path, "/reset")) {
        if !bot_has_key(b, c) {
            mut status = 401
            bot_error(c, 401, "this bot asks for a key: Authorization: Bearer KEY")
        } else if !llm_begins(bot_header(c, "content-type"), "application/json") {
            mut status = 400
            bot_error(c, 400, "the body is JSON, with Content-Type: application/json")
        } else if !d.read(http_body(c)) || d.kind(0) != 7 {
            mut status = 400
            bot_error(c, 400, "the body is no JSON object")
        } else if llm_same(path, "/reset") {
            let id: string = d.text(d.get(0, "session"))
            match b.sessions.get(id) {
                Some(s) => {
                    if s.busy {
                        mut status = 409
                        bot_error(c, 409, "the session is still answering")
                    } else {
                        s.agent.reset()
                        http_respond(c, 200, "application/json", llm_lit("{\"ok\":true}\n"), 0)
                    }
                }
                None => http_respond(c, 200, "application/json", llm_lit("{\"ok\":true}\n"), 0),
            }
            str_free(id)
        } else {
            let text: string = d.text(d.get(0, "text"))
            let stream: bool = d.kind(d.get(0, "stream")) == 3
            if str_len(text) == 0 {
                mut status = 400
                bot_error(c, 400, "the request has no text")
            } else if str_len(text) > b.max_text {
                mut status = 413
                bot_error(c, 413, "the text is too long")
            } else {
                let s: *BotSession = bot_session_of(b, c, d)
                if s == 0 {
                    mut status = 400
                } else if s.busy {
                    mut status = 409
                    bot_error(c, 409, "the session is still answering")
                } else {
                    mut done = false
                    mut x.mode = BOT_PLAIN
                    if stream {
                        mut x.mode = BOT_EVENTS
                        http_head(c, 200, "text/event-stream", -1, "Cache-Control: no-cache\r\nX-Accel-Buffering: no\r\n")
                        bot_event(c, "session", "session", llm_lit(s.id), false)
                    }
                    bot_begin(x, s, text)
                }
            }
            str_free(text)
        }
    } else if llm_same(path, "/chat") || llm_same(path, "/reset") || llm_same(path, "/ws") || llm_same(path, "/health") || (b.page && llm_same(path, "/")) {
        mut status = 405
        bot_error(c, 405, "this path takes another method")
    } else {
        mut status = 404
        bot_error(c, 404, "there is nothing at this path")
    }
    if done {
        bot_log(b, c, status, "")
        if http_keep(c) == 0 { mut x.last = true }
        http_next(c)
        mut x.until = time_clock_ns() + b.read_s * 1000000000
    }
}

// The WebSocket x may ask: it gets its session, and is told its id.  At
// no room for one it is told so, and ends.
fn bot_ws_session(b: *Bot, x: *BotConn) {
    let s: *BotSession = b.session(x.want)
    if s == 0 {
        bot_ws_say(x.http, "error", "text", llm_lit("too many sessions are at work: try again later"))
        ws_put(&x.http.out, 8, llm_lit(""))
        mut x.last = true
        return
    }
    mut x.mine = s
    mut s.held = s.held + 1
    bot_ws_say(x.http, "session", "session", llm_lit(s.id))
}

// A message of the WebSocket x, when a whole one has come: 1; 0 when more
// bytes must come first.  The connection ends (BOT_CLOSE) at its close
// and at bytes that are not right.
fn bot_ws_message(b: *Bot, x: *BotConn, d: *LlmDoc) (r: i64) {
    let c: *Http = x.http
    let kind: i64 = ws_take(&c.got, b.max_text + 1024)
    mut r = 1
    if kind == 0 { return 0 }
    if kind < 0 || kind == 8 {
        if kind == 8 { ws_put(&c.out, 8, llm_lit("")) }
        mut x.state = BOT_CLOSE
        mut x.last = true
        return
    }
    mut x.quiet = time_clock_ns()
    let m: [u8] = view([u8], c.got.ptr + g_ws_at, g_ws_len)
    if kind == 9 {
        ws_put(&c.out, 10, m)
    } else if kind == 1 {
        // a question as it is, or an object with what is wanted
        let text: string = 0
        let ty: i64 = -1
        let object: bool = m.len > 0 && m[0] == '{' && d.read(m) && d.kind(0) == 7
        if object {
            mut ty = d.get(0, "type")
            mut text = d.text(d.get(0, "text"))
            let key: i64 = d.get(0, "key")
            if d.kind(key) == 5 && !x.authed {
                mut x.authed = bot_same(d.bytes(key), llm_lit(b.key))
                if x.authed { bot_ws_session(b, x) } else { bot_ws_say(c, "error", "text", llm_lit("the key is not right")) }
            }
        } else {
            mut text = llm_string(m)
        }
        if !x.authed {
            if !object || d.kind(d.get(0, "key")) != 5 { bot_ws_say(c, "error", "text", llm_lit("this bot asks for a key: send {\"key\": \"...\"} first")) }
        } else if x.mine == 0 {
            // no session: the end is on its way
        } else if d.is(ty, "stop") {
            if x.state == BOT_TURN {
                x.session.agent.stop()
                bot_turn_end(x)
                mut x.state = BOT_WS
            }
            bot_ws_say(c, "stopped", "", llm_lit(""))
        } else if d.is(ty, "reset") {
            if x.state == BOT_TURN {
                bot_ws_say(c, "error", "text", llm_lit("the session is still answering"))
            } else {
                x.mine.agent.reset()
                bot_ws_say(c, "reset", "", llm_lit(""))
            }
        } else if str_len(text) > 0 {
            if x.state == BOT_TURN || x.mine.busy {
                bot_ws_say(c, "error", "text", llm_lit("the session is still answering"))
            } else if str_len(text) > b.max_text {
                bot_ws_say(c, "error", "text", llm_lit("the text is too long"))
            } else {
                bot_begin(x, x.mine, text)
            }
        }
        str_free(text)
    }
    ws_drop(&c.got)
}

// === The server: what waits ===

// One connection.  All of its waiting is here: a coroutine waits in its
// own body only.
coro bot_conn(b: *Bot, c: *Http) {
    let fd: i64 = http_fd(c)
    let x = make(BotConn)
    let d = LlmDoc::new()
    let e: i64 = 0
    mut x.http = c
    mut x.state = BOT_READ
    mut x.until = time_clock_ns() + b.read_s * 1000000000
    while x.state != BOT_CLOSE {
        if x.state == BOT_READ {
            let k: i64 = http_ready(c)
            if k == 0 {
                if b.stopped || io_wait_read_until(fd, x.until) == 0 {
                    mut x.state = BOT_CLOSE
                } else {
                    let n: i64 = http_recv(c)
                    if n == 0 || n < -1 { mut x.state = BOT_CLOSE }
                }
            } else if k < 0 {
                // a request that is not right gets its status, and the end
                if k < -1 { bot_error(c, 0 - k, "the request is not right") }
                mut x.last = true
            } else {
                bot_request(b, x, d)
            }
        } else if x.state == BOT_TURN {
            // the agent goes on, and what it said goes out
            let a: *Agent = x.session.agent
            let over: bool = a.step()
            bot_progress(b, x, over)
            if !over {
                let ms: i64 = a.wait_ms()
                if ms > 200 { mut ms = 200 }
                if a.events() == 4 {
                    mut e = io_wait_write_for(a.fd(), ms)
                } else {
                    mut e = io_wait_read_for(a.fd(), ms)
                }
                // meanwhile the client may have left, or said something
                if x.mode == BOT_SOCKET {
                    let n: i64 = http_recv(c)
                    if n == 0 || n < -1 {
                        mut x.state = BOT_CLOSE
                    } else {
                        while x.state == BOT_TURN && bot_ws_message(b, x, d) == 1 { }
                    }
                } else if net_gone(fd) == 1 {
                    mut x.state = BOT_CLOSE
                }
            }
        } else if x.state == BOT_WS {
            if bot_ws_message(b, x, d) == 0 {
                // no whole message: wait, and say something now and then,
                // so that the connection stays open
                if b.stopped || time_clock_ns() - x.quiet > 600 * 1000000000 {
                    ws_put(&c.out, 8, llm_lit(""))
                    mut x.last = true
                } else if io_wait_read_for(fd, 30000) == 0 {
                    ws_put(&c.out, 9, llm_lit(""))
                } else {
                    let n: i64 = http_recv(c)
                    if n == 0 || n < -1 { mut x.state = BOT_CLOSE }
                }
            }
        }
        // what there is to send goes out; a client that takes nothing for
        // half a minute is gone
        let sent: i64 = 1
        if http_pending(c) == 1 { mut sent = http_send(c) }
        while sent == 0 {
            if io_wait_write_for(fd, 30000) == 0 {
                mut sent = -1
            } else {
                mut sent = http_send(c)
            }
        }
        if sent < 0 || http_broken(c) == 1 || x.last { mut x.state = BOT_CLOSE }
    }
    // a question that nobody waits for any more is given up
    if x.session != 0 {
        x.session.agent.stop()
        bot_turn_end(x)
    }
    if x.mine != 0 { mut x.mine.held = x.mine.held - 1 }
    if x.want != 0 { str_free(x.want) }
    d.free()
    free(x)
    http_close(c)
    mut b.conns = b.conns - 1
}

// A coroutine for every connection that comes, until the bot stops.
coro bot_listener(b: *Bot, q: i64, sfd: i64) {
    while !b.stopped {
        if io_wait_read_for(sfd, 1000) != 0 {
            let fd: i64 = net_accept(sfd)
            while fd >= 0 {
                let c: *Http = 0
                if b.conns < b.max_conns { mut c = http_open(fd, BOT_MAX_REQUEST) }
                if c == 0 {
                    net_close(fd)
                } else {
                    if b.tls != 0 { tls_http(c, tls_new(b.tls)) }
                    mut b.conns = b.conns + 1
                    spawn(q, coro_new(bot_conn, b, c))
                }
                mut fd = net_accept(sfd)
            }
        } else {
            b.sweep()
        }
    }
    net_close(sfd)
}
