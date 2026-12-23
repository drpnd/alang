// The test program of lib/bot.al (lib/tests/bot_check.py): a bot whose
// agents have two tools, add and shout.
//
//   bot_test console MODEL_URL
//   bot_test serve PORT MODEL_URL [NAME=VALUE]...
//
// MODEL_URL is a server with OpenAI's chat completions.  The values:
// address (127.0.0.1), key, origins, title, max_sessions, idle (seconds),
// read (seconds), max_text, tls (CHAIN,KEY: two PEM files), page (0: no
// page), log (1: a line for every request).  It writes "listening" when
// it serves.

import "lib/bot.al"
import "lib/str.al"

let g_llm: *Llm = 0
let g_made: i64 = 0

fn helper(session: string) (r: *Agent) {
    let a = Agent::new(g_llm)
    mut g_made = g_made + 1
    let who: string = str_cat("You are a test bot. Session: ", session)
    a.system(who)
    str_free(who)
    a.tool("add", "Add two whole numbers.", "a: integer; b: integer", |args: *ToolArgs, out: *Buf| (ok: bool) {
        buf_num(out, args.int("a", 0) + args.int("b", 0))
        mut ok = true
    })
    a.tool("shout", "Write a text in capitals.", "text: string", |args: *ToolArgs, out: *Buf| (ok: bool) {
        for c in str_bytes(args.str("text")) {
            if c >= 'a' && c <= 'z' { buf_byte(out, c - 32) } else { buf_byte(out, c) }
        }
        mut ok = true
    })
    mut r = a
}

fn number(s: string) (r: i64) {
    mut r = 0
    for c in str_bytes(s) {
        if c >= '0' && c <= '9' { mut r = r * 10 + (c - '0') }
    }
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len < 3 { return }
    let bot = Bot::new(helper)
    if args[1] == "console" {
        mut g_llm = Llm::openai(args[2], "", "mock-model")
        mut g_llm.retries = 0
        bot.console()
        return 0
    }
    if args.len < 4 { return }
    mut g_llm = Llm::openai(args[3], "", "mock-model")
    mut g_llm.retries = 0
    let address: string = "127.0.0.1"
    for a in args[4..] {
        let eq: i64 = str_find(a, "=", 0)
        if eq > 0 {
            let name: string = str_part(a, 0, eq)
            let value: string = str_part(a, eq + 1, str_len(a))
            if name == "address" { mut address = value }
            if name == "key" { mut bot.key = value }
            if name == "origins" { mut bot.origins = value }
            if name == "title" { mut bot.title = value }
            if name == "max_sessions" { mut bot.max_sessions = number(value) }
            if name == "idle" { mut bot.idle_s = number(value) }
            if name == "read" { mut bot.read_s = number(value) }
            if name == "max_text" { mut bot.max_text = number(value) }
            if name == "page" { mut bot.page = number(value) != 0 }
            if name == "log" { mut bot.log = number(value) != 0 }
            if name == "tls" {
                let comma: i64 = str_find(value, ",", 0)
                if !bot.cert(str_part(value, 0, comma), str_part(value, comma + 1, str_len(value))) {
                    os_eprintln("bot_test: the certificate or the key is not right")
                    return 1
                }
            }
        }
    }
    let q: i64 = sched_new()
    if bot.listen(q, address, number(args[2])) < 0 {
        os_eprintln("bot_test: cannot listen")
        return 1
    }
    println("listening")
    sched_run(q)
    mut r = 0
}
