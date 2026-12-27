// examples/agent/assistant.al: an assistant on the terminal: a language
// model with tools (lib/agent.al, lib/bot.al).
//
//   assistant [--folder DIR] [--notes FILE] [--confirm] [--history FILE] [QUESTION]
//
// With a question it answers that one and ends; without, it is a chat:
// every text typed is a question, /reset starts a new conversation, /quit
// ends it.  On a terminal the chat has the keys of a shell (the arrows,
// Ctrl-A, Ctrl-E, Ctrl-W, ..., Up and Ctrl-R for the questions before,
// which --history FILE keeps from run to run), Alt-Enter starts a new
// line in a question, and Ctrl-C stops an answer (lib/lineedit.al, /help).
// The model can look up the date and the time (now) and calculate
// (calculate); with --folder it can read the text files of that folder
// (read_file); with --notes it writes down what is worth keeping and
// finds it again the next time (remember, recall, forget).  --confirm
// asks on the terminal before every call of a tool.
//
// The model is the one that the environment names (Llm::from_env): a
// server with OpenAI's chat completions at LLM_URL (LLM_MODEL, LLM_KEY;
// LLM_TOOLS=text for a server that takes no tools, such as the --serve of
// lib/llm), or the key of a provider in its usual variable.
//
//   LLM_URL=http://127.0.0.1:11434/v1 LLM_MODEL=gemma4:e4b \
//       ./assistant --notes notes.json 'What is 17.5% of 2480?'
//
// Build, from the top of the repository:
//
//   parser examples/agent/assistant.al assistant.dfasm
//   dfvm-as assistant.dfasm assistant --exec

import "lib/bot.al"
import "examples/agent/tools.al"

let g_llm: *Llm = 0
let g_folder: string = ""       // --folder: the folder the model may read, "" none
let g_notes: string = ""        // --notes: the file of its notes, "" none
let g_confirm: bool = false     // --confirm
let g_history: string = ""      // --history: the file of the questions asked, "" none

// Ask the person at the terminal whether the tool may run.  Without a
// terminal nobody can say yes, and the answer is no.
fn confirm(name: string, args: string) (r: bool) {
    let tty: i64 = os_open_rw("/dev/tty")
    mut r = false
    if tty < 0 { return }
    os_write_str(tty, "\nRun ")
    os_write_str(tty, name)
    os_write_str(tty, " ")
    os_write_str(tty, args)
    os_write_str(tty, "? [y/N] ")
    // a whole line, shown as it is typed: while the chat waits for an
    // answer the keys come one by one (lib/term.al)
    let keys: bool = term_mode() == TERM_KEYS
    term_lines()
    let line: [u8] = make([u8], 64)
    let n: i64 = os_read(tty, line)
    mut r = n > 0 && (line[0] == 'y' || line[0] == 'Y')
    free(line)
    os_close(tty)
    if keys { term_keys() }
}

// The agent of a session: what it is told, and its tools.
fn assistant(session: string) (r: *Agent) {
    let a = Agent::new(g_llm)
    a.system("You are a helpful assistant in a terminal. Answer briefly and in plain text, without Markdown. Use your tools when they help: never guess the date, and never do arithmetic in your head.")
    tools_clock(a)
    tools_calculator(a)
    if str_len(g_folder) > 0 { tools_reader(a, g_folder) }
    if str_len(g_notes) > 0 { agent_notes(a, g_notes) }
    if g_confirm { mut a.on_call = confirm }
    mut r = a
}

fn show(piece: [u8]) {
    os_write_all(os_stdout(), piece)
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    let question: string = ""
    let i: i64 = 1
    while i < args.len {
        if args[i] == "--folder" && i + 1 < args.len {
            mut g_folder = args[i + 1]
            mut i = i + 1
        } else if args[i] == "--notes" && i + 1 < args.len {
            mut g_notes = args[i + 1]
            mut i = i + 1
        } else if args[i] == "--confirm" {
            mut g_confirm = true
        } else if args[i] == "--history" && i + 1 < args.len {
            mut g_history = args[i + 1]
            mut i = i + 1
        } else if str_len(question) == 0 && str_at(args[i], 0) != '-' {
            mut question = args[i]
        } else {
            os_eprintln("usage: assistant [--folder DIR] [--notes FILE] [--confirm] [--history FILE] [QUESTION]")
            return
        }
        mut i = i + 1
    }
    mut g_llm = match Llm::from_env() {
        Some(l) => l,
        None => {
            os_eprintln("assistant: the environment names no model: set LLM_URL to a server with OpenAI's chat completions")
            return
        }
    }
    if str_len(question) == 0 {
        // a chat
        let bot = Bot::new(assistant)
        mut bot.history = g_history
        bot.console()
        return 0
    }
    // one question
    let a = assistant("once")
    mut a.on_text = show
    mut r = 1
    match a.ask(question) {
        Ok(answer) => {
            os_write_str(os_stdout(), "\n")
            mut r = 0
        }
        Err(e) => {
            os_write_str(os_stderr(), "assistant: ")
            os_eprintln(e.text)
        }
    }
}
