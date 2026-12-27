// examples/mailagent/mail_agent.al: an agent that reads the mail of a
// mailbox, writes a summary of each mail, and keeps the list of what the
// mail asks of its reader (lib/mailagent.al, lib/imap.al, lib/llmc.al,
// lib/bot.al).
//
//   mail_agent [OPTIONS] COMMAND
//
//   sync                the new mail is read: a summary of each, and the tasks it brought
//   watch [SECONDS]     sync, then wait for mail and read it as it comes
//                       (for SECONDS; without, until it is stopped)
//   brief               what matters now, written by the model
//   mail [WORDS]        the mail that was read, the newest first (with these words)
//   actions [all|done|dropped]   the list: the open tasks, or the others
//   add TASK [DAY]      a task by hand, due on DAY (2026-12-31)
//   done ID..., drop ID..., reopen ID...   tasks that are done, not wanted, open again
//   due ID DAY          another day for a task (none: no day)
//   ask QUESTION        one question about the mail and the list
//   chat                a conversation on the terminal (/reset, /quit, /help;
//                       the keys of a shell, questions of several lines,
//                       Ctrl-C stops an answer: lib/lineedit.al)
//   serve PORT [ADDRESS]   the conversation as a page of a browser
//
//   --imap HOST[:PORT]  the IMAP server: over TLS (port 993), or with
//   --starttls, --plain STARTTLS or no protection (port 143)
//   --user NAME         the login there; the password is in the variable
//                       MAIL_PASSWORD of the environment, a bearer token
//                       of OAuth 2.0 in MAIL_TOKEN
//   --box NAME          a mailbox to read (INBOX); more than once for several
//   --roots FILE        the roots for the server's certificate (those of the system)
//   --state FILE        where the agent keeps what it read (mail_agent.json)
//   --me WHO            whose mail it is: "Ann Example <ann@example.org>"
//                       (the login, when that is an address)
//   --language NAME     the language of summaries and answers (English)
//   --zone +HHMM        the reader's zone, for today's date and the times shown (+0000)
//   --first N           the mails read of a mailbox that is new to the agent (20; 0: all)
//   --text BYTES        the most bytes of a mail's text that the model gets (6000)
//
// The model is the one that the environment names (Llm::from_env:
// LLM_URL with LLM_MODEL, LLM_KEY and LLM_TOOLS=text, or the key of a
// provider); without one it is the server of this machine at port 8080,
// where the --serve of lib/llm listens:
//
//   gemma4_fast ~/.cache/huggingface/hub/models--google--gemma-4-E4B-it/snapshots/*/model.safetensors --serve &
//   MAIL_PASSWORD=... mail_agent --imap imap.example.org --user ann@example.org sync
//
// sync, watch and brief need the server of the mail (not brief) and the
// model; mail, actions, add, done, drop, reopen and due only the file.
// The agent opens a mailbox to read only and marks nothing as read; it
// sends no mail.  It ends with 0, with 1 when the mail or the model could
// not be reached, and with 2 for a command line that is not right.
//
// Build, from the top of the repository:
//
//   parser examples/mailagent/mail_agent.al mail_agent.dfasm
//   dfvm-as mail_agent.dfasm mail_agent --exec

import "lib/mailagent.al"
import "lib/bot.al"

let g_ma: *MailAgent = 0

fn usage() {
    os_eprintln("usage: mail_agent [--imap HOST[:PORT]] [--starttls|--plain] [--user NAME] [--box NAME]... [--roots FILE] [--state FILE] [--me WHO] [--language NAME] [--zone +HHMM] [--first N] [--text BYTES] sync | watch [SECONDS] | brief | mail [WORDS] | actions [all|done|dropped] | add TASK [DAY] | done ID... | drop ID... | reopen ID... | due ID DAY | ask QUESTION | chat | serve PORT [ADDRESS]")
}

// The number that s is, or -1 when it is none.
fn number(s: string) (r: i64) {
    mut r = 0
    for c in llm_lit(s) {
        if c < '0' || c > '9' || r < 0 || r > 100000000000 { mut r = -1 } else { mut r = r * 10 + (c - '0') }
    }
    if str_len(s) == 0 { mut r = -1 }
}

fn out(b: *Buf) {
    os_write_all(os_stdout(), buf_view(b))
    buf_clear(b)
}

let g_held: bool = false        // the byte 0xC2 of the model's text waits for the one behind it

// A piece of what the model writes, to the standard output, without
// what steers a terminal: the control characters but the line end and
// the tab, also those of two bytes (U+0080 to U+009F).  A model can be
// brought to write them by a mail.
fn show(piece: [u8]) {
    let b = make(Buf)
    for c in piece {
        if g_held {
            mut g_held = false
            if c < 0x80 || c > 0x9f {
                buf_byte(b, 0xc2)
                if c == 0xc2 { mut g_held = true } else if (c >= ' ' && c != 0x7f) || c == '\n' || c == '\t' { buf_byte(b, c) }
            }
        } else if c == 0xc2 {
            mut g_held = true
        } else if (c >= ' ' && c != 0x7f) || c == '\n' || c == '\t' {
            buf_byte(b, c)
        }
    }
    os_write_all(os_stdout(), buf_view(b))
    buf_free(b)
    free(b)
}

// A conversation on the terminal: a text typed there is a question (with
// the keys of lib/lineedit.al, and several lines if wanted), or a line of
// the standard input; /reset starts anew; /quit, Ctrl-D and the end of
// the input end it, and Ctrl-C stops an answer and takes its question
// back.  Before every question the agent is told the day and the open
// tasks as they are then; the names of the tools it calls go to the
// standard error.
fn chat() {
    let a: *Agent = g_ma.chat_agent()
    mut a.on_text = show
    let ed = LineEdit::new()
    ed.complete("/reset")
    ed.complete("/help")
    ed.complete("/quit")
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
                g_ma.refresh(a)
                match bot_ask(a, ed, q) {
                    Ok(answer) => os_write_str(os_stdout(), "\n"),
                    Err(e2) => {
                        if e2.code == LLM_ERR_STOPPED {
                            os_write_str(os_stderr(), "\n(stopped: the question is taken back)\n")
                        } else {
                            os_write_str(os_stderr(), "mail_agent: the model: ")
                            os_eprintln(e2.text)
                        }
                    }
                }
            }
            str_free(q)
        }
    }
    ed.free()
    a.free()
}

// A mail was read: its note, and the tasks it added and closed.
fn was_read(n: i64) {
    let b = make(Buf)
    g_ma.put_read(b, n)
    buf_byte(b, '\n')
    out(b)
    buf_free(b)
    free(b)
}

// The open tasks, under a line that says how many.
fn open_tasks() {
    let b = make(Buf)
    let n: i64 = g_ma.count(ACTION_OPEN)
    if n == 0 {
        buf_str(b, "No open tasks.\n")
    } else {
        buf_str(b, "Open tasks:\n")
        let k: i64 = g_ma.put_actions(b, ACTION_OPEN)
    }
    out(b)
    buf_free(b)
    free(b)
}

// Read what is new in every mailbox: how many mails, or -1 (the reason
// on the standard error).
fn sync_all(boxes: *Vec<string>) (r: i64) {
    mut r = 0
    for name in boxes.items() {
        let n: i64 = g_ma.sync(name)
        if n < 0 {
            os_write_str(os_stderr(), "mail_agent: ")
            os_eprintln(g_ma.error())
            return -1
        }
        mut r = r + n
    }
}

// The agent of a conversation.
fn talker(session: string) (r: *Agent) {
    mut r = g_ma.chat_agent()
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    let host: string = ""
    let port: i64 = -1
    let mode: i64 = IMAP_TLS
    let user: string = ""
    let roots: string = ""
    let state: string = "mail_agent.json"
    let me: string = ""
    let language: string = ""
    let zone: i64 = 0
    let first: i64 = -1
    let text: i64 = -1
    let boxes: *Vec<string> = Vec::new()
    let words: *Vec<string> = Vec::new()
    let i: i64 = 1
    while i < args.len {
        let a: string = args[i]
        let more: bool = i + 1 < args.len
        if a == "--imap" && more {
            // HOST, HOST:PORT, [ADDRESS]:PORT
            let v: [u8] = llm_lit(args[i + 1])
            let e: i64 = v.len
            let colon: i64 = -1
            for k in 0..v.len {
                if v[k] == ':' { mut colon = k }
            }
            let bracket: bool = v.len > 0 && v[0] == '['
            if colon > 0 && (!bracket || v[colon - 1] == ']') {
                // one colon, or the one behind the bracket: a port follows
                let colons: i64 = 0
                for c in v {
                    if c == ':' { mut colons = colons + 1 }
                }
                if colons == 1 || bracket {
                    mut port = number(llm_string(v[colon + 1..]))
                    mut e = colon
                    if port < 1 || port > 65535 {
                        os_eprintln("mail_agent: the port is a number from 1 to 65535")
                        return
                    }
                }
            }
            if bracket && e > 1 && v[e - 1] == ']' { mut host = llm_string(v[1..e - 1]) } else { mut host = llm_string(v[0..e]) }
            mut i = i + 1
        } else if a == "--starttls" {
            mut mode = IMAP_STARTTLS
        } else if a == "--plain" {
            mut mode = IMAP_PLAIN
        } else if a == "--tls" {
            mut mode = IMAP_TLS
        } else if a == "--user" && more {
            mut user = args[i + 1]
            mut i = i + 1
        } else if a == "--box" && more {
            boxes.push(args[i + 1])
            mut i = i + 1
        } else if a == "--roots" && more {
            mut roots = args[i + 1]
            mut i = i + 1
        } else if a == "--state" && more {
            mut state = args[i + 1]
            mut i = i + 1
        } else if a == "--me" && more {
            mut me = args[i + 1]
            mut i = i + 1
        } else if a == "--language" && more {
            mut language = args[i + 1]
            mut i = i + 1
        } else if a == "--zone" && more {
            // +HHMM or -HHMM
            let v: [u8] = llm_lit(args[i + 1])
            let n: i64 = -1
            if v.len == 5 && (v[0] == '+' || v[0] == '-') { mut n = number(llm_string(v[1..])) }
            if n < 0 || n % 100 > 59 || n > 1400 {
                os_eprintln("mail_agent: the zone is written as +0900 or -0500")
                return
            }
            mut zone = (n / 100) * 3600 + (n % 100) * 60
            if v[0] == '-' { mut zone = 0 - zone }
            mut i = i + 1
        } else if a == "--first" && more {
            mut first = number(args[i + 1])
            if first < 0 {
                os_eprintln("mail_agent: --first takes a number")
                return
            }
            mut i = i + 1
        } else if a == "--text" && more {
            mut text = number(args[i + 1])
            if text < 100 {
                os_eprintln("mail_agent: --text takes a number of bytes, 100 or more")
                return
            }
            mut i = i + 1
        } else if str_len(a) > 1 && str_at(a, 0) == '-' && str_at(a, 1) == '-' {
            usage()
            return
        } else {
            words.push(a)
        }
        mut i = i + 1
    }
    if words.len() == 0 {
        usage()
        return
    }
    let cmd: string = words.get(0)
    let nw: i64 = words.len()
    let server: bool = cmd == "sync" || cmd == "watch"
    let talks: bool = cmd == "ask" || cmd == "chat" || cmd == "serve"
    let model: bool = server || talks || cmd == "brief"
    let known: bool = model || cmd == "mail" || cmd == "actions" || cmd == "add" || cmd == "done" || cmd == "drop" || cmd == "reopen" || cmd == "due"
    if !known {
        usage()
        return
    }
    if server && str_len(host) == 0 {
        os_eprintln("mail_agent: name the server of the mail: --imap HOST[:PORT] --user NAME, and the password in MAIL_PASSWORD")
        return
    }
    if boxes.len() == 0 { boxes.push("INBOX") }
    // the model: the one of the environment, else the server of this machine
    let llm: *Llm = 0
    if model {
        mut llm = match Llm::from_env() {
            Some(l) => l,
            None => {
                let l = Llm::openai("http://127.0.0.1:8080/v1", "", "gemma-4")
                mut l.text_tools = true
                l
            }
        }
        if llm.bad_url {
            os_eprintln("mail_agent: the address of the model is not one: LLM_URL is a server with OpenAI's chat completions, up to its /v1")
            return
        }
        let named: string = os_env("LLM_URL")
        if named != 0 || os_env("ANTHROPIC_API_KEY") == 0 && os_env("OPENAI_API_KEY") == 0 {
            // a model on a server of one's own: the same answer every time, and no endless one
            mut llm.temperature = 0.0
            mut llm.max_tokens = 2000
        }
    }
    mut g_ma = MailAgent::new(llm, state)
    if g_ma.bad_store {
        os_write_str(os_stderr(), "mail_agent: ")
        os_write_str(os_stderr(), state)
        os_eprintln(" is not a file that the agent wrote: name another with --state")
        return
    }
    if str_len(me) > 0 {
        g_ma.reader(me)
    } else if str_find(user, "@", 0) > 0 {
        g_ma.reader(user)
    }
    if str_len(language) > 0 { g_ma.speak(language) }
    mut g_ma.zone = zone
    if first >= 0 { mut g_ma.first = first }
    if text >= 0 { mut g_ma.max_text = text }
    if str_len(host) > 0 {
        let secret: string = os_env("MAIL_PASSWORD")
        let token: bool = false
        if secret == 0 || str_len(secret) == 0 {
            mut secret = os_env("MAIL_TOKEN")
            mut token = true
        }
        if secret == 0 || str_len(secret) == 0 || str_len(user) == 0 {
            os_eprintln("mail_agent: the login is --user NAME, and the password is in MAIL_PASSWORD of the environment (a bearer token in MAIL_TOKEN)")
            return
        }
        let cfg: *TlsConfig = 0
        if mode != IMAP_PLAIN {
            mut cfg = tls_config()
            let got: i64 = 0
            if str_len(roots) > 0 { mut got = tls_config_roots_file(cfg, roots) } else { mut got = tls_config_system_roots(cfg) }
        }
        if port < 0 {
            mut port = 143
            if mode == IMAP_TLS { mut port = 993 }
        }
        g_ma.server(cfg, host, port, mode, user, secret, token)
    }
    let b = make(Buf)
    mut r = 1
    if cmd == "sync" {
        mut g_ma.on_read = was_read
        let n: i64 = sync_all(boxes)
        if n >= 0 {
            buf_num(b, n)
            if n == 1 { buf_str(b, " new mail. ") } else { buf_str(b, " new mails. ") }
            out(b)
            open_tasks()
            mut r = 0
        }
        g_ma.close()
    } else if cmd == "watch" {
        let secs: i64 = -1
        if nw > 1 { mut secs = number(words.get(1)) }
        if nw > 2 || (nw > 1 && secs < 0) {
            usage()
            return 2
        }
        mut g_ma.on_read = was_read
        let until: i64 = time_clock_ns() / 1000000 + secs * 1000
        let go: bool = sync_all(boxes) >= 0
        if go {
            println("watching")
            mut r = 0
        }
        while go {
            let left: i64 = 300000
            if secs >= 0 {
                let rest: i64 = until - time_clock_ns() / 1000000
                if rest < left { mut left = rest }
            }
            if left <= 0 {
                mut go = false
            } else {
                // news of the first mailbox, or five minutes: then all are looked at
                let news: bool = g_ma.wait(boxes.get(0), left)
                let lost: bool = str_len(g_ma.error()) > 0
                if lost {
                    // the server is away: a pause, then the sync tries again
                    os_write_str(os_stderr(), "mail_agent: ")
                    os_eprintln(g_ma.error())
                    mailagent_sleep(5000)
                }
                let over: bool = secs >= 0 && time_clock_ns() / 1000000 >= until
                if (news || lost || boxes.len() > 1) && !over {
                    let n: i64 = sync_all(boxes)
                    if n > 0 { open_tasks() }
                }
            }
        }
        g_ma.close()
    } else if cmd == "brief" {
        match g_ma.brief(show) {
            Ok(text2) => {
                println("")
                mut r = 0
            }
            Err(e) => {
                os_write_str(os_stderr(), "mail_agent: the model: ")
                os_eprintln(e.text)
            }
        }
    } else if cmd == "mail" {
        // the words of the command line, joined
        let w = make(Buf)
        for k in 1..nw {
            if k > 1 { buf_byte(w, ' ') }
            buf_str(w, words.get(k))
        }
        if g_ma.put_mail(b, llm_cstr(w), 50) == 0 { buf_str(b, "No mail of that kind was read.\n") }
        out(b)
        mut r = 0
    } else if cmd == "actions" {
        let which: i64 = ACTION_OPEN
        if nw > 1 && words.get(1) == "all" {
            mut which = ACTION_ANY
        } else if nw > 1 && words.get(1) == "done" {
            mut which = ACTION_DONE
        } else if nw > 1 && words.get(1) == "dropped" {
            mut which = ACTION_DROPPED
        } else if nw > 1 {
            usage()
            return 2
        }
        if g_ma.put_actions(b, which) == 0 { buf_str(b, "No such tasks.\n") }
        out(b)
        mut r = 0
    } else if cmd == "add" {
        if nw < 2 || nw > 3 || (nw == 3 && mailtext_day(llm_lit(words.get(2))) < 0) {
            os_eprintln("mail_agent: add TASK [DAY], the day as 2026-12-31")
            return 2
        }
        let due: string = ""
        if nw == 3 { mut due = words.get(2) }
        let id: i64 = g_ma.add_action(words.get(1), due, 0)
        if g_ma.save() {
            g_ma.put_action(b, g_ma.action(id))
            out(b)
            mut r = 0
        }
    } else if cmd == "done" || cmd == "drop" || cmd == "reopen" {
        let to: i64 = ACTION_DONE
        if cmd == "drop" { mut to = ACTION_DROPPED }
        if cmd == "reopen" { mut to = ACTION_OPEN }
        if nw < 2 {
            usage()
            return 2
        }
        mut r = 0
        for k in 1..nw {
            let id: i64 = number(words.get(k))
            if g_ma.set_state(id, to, 0) {
                g_ma.put_action(b, g_ma.action(id))
            } else {
                os_write_str(os_stderr(), "mail_agent: there is no task ")
                os_eprintln(words.get(k))
                mut r = 1
            }
        }
        if !g_ma.save() { mut r = 1 }
        out(b)
    } else if cmd == "due" {
        if nw != 3 {
            usage()
            return 2
        }
        let day: string = words.get(2)
        if day == "none" { mut day = "" }
        let id: i64 = number(words.get(1))
        if g_ma.set_due(id, day) && g_ma.save() {
            g_ma.put_action(b, g_ma.action(id))
            out(b)
            mut r = 0
        } else {
            os_eprintln("mail_agent: due ID DAY, with the number of a task and a day as 2026-12-31, or none")
        }
    } else if cmd == "ask" {
        if nw != 2 {
            usage()
            return 2
        }
        let a: *Agent = g_ma.chat_agent()
        mut a.on_text = show
        match a.ask(words.get(1)) {
            Ok(answer) => {
                println("")
                mut r = 0
            }
            Err(e) => {
                os_write_str(os_stderr(), "mail_agent: the model: ")
                os_eprintln(e.text)
            }
        }
        g_ma.close()
    } else if cmd == "chat" {
        chat()
        g_ma.close()
        mut r = 0
    } else {
        // serve PORT [ADDRESS]
        let at: i64 = -1
        if nw > 1 { mut at = number(words.get(1)) }
        if nw < 2 || nw > 3 || at < 1 || at > 65535 {
            os_eprintln("mail_agent: serve PORT [ADDRESS], the port a number from 1 to 65535")
            return 2
        }
        let address: string = "127.0.0.1"
        if nw > 2 { mut address = words.get(2) }
        let bot = Bot::new(talker)
        mut bot.title = "Mail agent"
        mut bot.log = true
        let key: string = os_env("BOT_KEY")
        if key != 0 { mut bot.key = key }
        let q: i64 = sched_new()
        if bot.listen(q, address, at) < 0 {
            os_eprintln("mail_agent: cannot listen at this address and port")
            return 1
        }
        print("the agent is at http://")
        print(address)
        print(":")
        println(at)
        sched_run(q)
        mut r = 0
    }
    buf_free(b)
    free(b)
}
