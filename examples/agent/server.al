// examples/agent/server.al: a bot as a server (lib/bot.al): a chat page
// for a browser, POST /chat for programs (whole answers, or server-sent
// events), and a WebSocket at /ws.  Every visitor has a conversation of
// their own with an agent that can look up the time and calculate.
//
//   server PORT [ADDRESS]
//
// ADDRESS is where it listens: 127.0.0.1 without one (this machine
// only), 0.0.0.0 or :: for every address of the machine.  BOT_KEY in the
// environment is a key that every request must then bring (Authorization:
// Bearer KEY); set one when others can reach the server.  The model is
// the one that the environment names (Llm::from_env): LLM_URL, LLM_MODEL,
// LLM_KEY, LLM_TOOLS, or the key of a provider.
//
//   LLM_URL=http://127.0.0.1:8080/v1 ./server 8090
//   open http://127.0.0.1:8090/
//   curl -H 'Content-Type: application/json' \
//        -d '{"text": "What is 12 * 34?"}' http://127.0.0.1:8090/chat
//
// Build, from the top of the repository:
//
//   parser examples/agent/server.al server.dfasm
//   dfvm-as server.dfasm server --exec

import "lib/bot.al"
import "examples/agent/tools.al"

let g_llm: *Llm = 0

fn assistant(session: string) (r: *Agent) {
    let a = Agent::new(g_llm)
    a.system("You are a helpful assistant on a web page. Answer briefly and in plain text, without Markdown. Use your tools when they help: never guess the date, and never do arithmetic in your head.")
    tools_clock(a)
    tools_calculator(a)
    // a conversation of many turns keeps its last twenty
    mut a.keep_turns = 20
    mut r = a
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len < 2 || args.len > 3 {
        os_eprintln("usage: server PORT [ADDRESS]")
        return
    }
    let port: i64 = 0
    for c in llm_lit(args[1]) {
        if c < '0' || c > '9' || port > 65535 { mut port = 100000 } else { mut port = port * 10 + (c - '0') }
    }
    if port < 1 || port > 65535 {
        os_eprintln("server: the port is a number from 1 to 65535")
        return
    }
    let address: string = "127.0.0.1"
    if args.len > 2 { mut address = args[2] }
    mut g_llm = match Llm::from_env() {
        Some(l) => l,
        None => {
            os_eprintln("server: the environment names no model: set LLM_URL to a server with OpenAI's chat completions")
            return
        }
    }
    let bot = Bot::new(assistant)
    mut bot.title = "alang assistant"
    mut bot.log = true
    let key: string = os_env("BOT_KEY")
    if key != 0 { mut bot.key = key }
    let q: i64 = sched_new()
    mut r = 1
    if bot.listen(q, address, port) < 0 {
        os_eprintln("server: cannot listen at this address and port")
        return
    }
    print("the bot is at http://")
    print(address)
    print(":")
    println(port)
    sched_run(q)
    mut r = 0
}
