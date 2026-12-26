// lib/tests/mailagent_test.al: lib/mailagent.al by commands on the
// standard input, for lib/tests/mailagent_check.py.  The model is the one
// of the environment (LLM_URL: the server that plays it).  Bytes are in
// hex ("-" for none); every command prints one line.
//
//   mailagent_test STATE        STATE: the file of the agent ("-" for none)
//
//   object HEX          mailagent_object: the object, in hex
//   alike HEX HEX       mailagent_alike: 1 or 0
//   notask HEX          mailagent_no_task: 1 or 0
//   names HEX ID        mailagent_names_task: 1 or 0
//   reader HEX          ma.reader: the address it found, in hex
//   speak HEX           ma.speak
//   set NAME N          text, keep, zone: ma.max_text, ma.keep, ma.zone
//   read FILE           ma.read of the message in the file: "ok N", or
//                       "err CODE STATUS TEXT" (TEXT in hex)
//   add HEX HEX MAIL    ma.add_action(task, due, mail): its number
//   state ID STATE BY   ma.set_state: 1 or 0
//   due ID HEX          ma.set_due: 1 or 0
//   task ID HEX         ma.set_task: 1 or 0
//   actions STATE       ma.put_actions: "COUNT TEXT" (TEXT in hex; STATE -1 for all)
//   mail HEX MAX        ma.put_mail: "COUNT TEXT"
//   shown N             ma.put_read: the text in hex
//   count STATE         ma.count
//   save                ma.save: 1 or 0
//   requests            the requests to the model so far
//   brief               ma.brief: "ok TEXT" or "err CODE STATUS TEXT"
//   bad                 ma.bad_store: 1 or 0
//   error               ma.error(), in hex

import "lib/mailagent.al"

let g_in: [u8]
let g_at: i64 = 0

fn word() (r: [u8]) {
    while g_at < g_in.len && g_in[g_at] == ' ' {
        mut g_at = g_at + 1
    }
    let start: i64 = g_at
    while g_at < g_in.len && g_in[g_at] != ' ' && g_in[g_at] != '\n' {
        mut g_at = g_at + 1
    }
    mut r = g_in[start..g_at]
}

fn digit(c: i64) (r: i64) {
    mut r = c - '0'
    if c >= 'a' { mut r = c - 'a' + 10 }
}

// The bytes of a word in hex as a new string.
fn unhex() (r: string) {
    let w: [u8] = word()
    let n: i64 = w.len / 2
    if w.len == 1 && w[0] == '-' { mut n = 0 }
    let t: [u8] = make([u8], n + 1)
    for i in 0..n {
        mut t[i] = u8(digit(w[2 * i]) * 16 + digit(w[2 * i + 1]))
    }
    mut r = llm_string(t[0..n])
    free(t)
}

fn num() (r: i64) {
    let w: [u8] = word()
    let neg: bool = w.len > 0 && w[0] == '-'
    mut r = 0
    for c in w {
        if c >= '0' && c <= '9' { mut r = r * 10 + c - '0' }
    }
    if neg { mut r = 0 - r }
}

fn hex(b: *Buf, p: [u8]) {
    if p.len == 0 { buf_byte(b, '-') }
    for c in p {
        buf_hex(b, c, 2)
    }
}

fn is(w: [u8], s: string) (r: bool) {
    mut r = llm_same(w, s)
}

fn flag(b: *Buf, v: bool) {
    if v { buf_byte(b, '1') } else { buf_byte(b, '0') }
}

fn put_error(b: *Buf, e: LlmError) {
    buf_str(b, "err ")
    buf_num(b, e.code)
    buf_byte(b, ' ')
    buf_num(b, e.status)
    buf_byte(b, ' ')
    hex(b, llm_lit(e.text))
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len != 2 { return }
    let llm: *Llm = match Llm::from_env() {
        Some(l) => l,
        None => { return }
    }
    mut llm.retries = 0
    let path: string = args[1]
    if path == "-" { mut path = "" }
    let ma = MailAgent::new(llm, path)
    let all = make(Buf)
    let piece: [u8] = make([u8], 65536)
    let k: i64 = os_read(os_stdin(), piece)
    while k > 0 {
        buf_add(all, piece[0..k])
        mut k = os_read(os_stdin(), piece)
    }
    mut g_in = buf_view(all)
    let out = make(Buf)
    let t = make(Buf)
    while g_at < g_in.len {
        let w: [u8] = word()
        buf_clear(out)
        buf_clear(t)
        if is(w, "object") {
            let s: string = unhex()
            hex(out, mailagent_object(llm_lit(s)))
            str_free(s)
        } else if is(w, "alike") {
            let a: string = unhex()
            let b: string = unhex()
            flag(out, mailagent_alike(a, b))
            str_free(a)
            str_free(b)
        } else if is(w, "notask") {
            let s: string = unhex()
            flag(out, mailagent_no_task(s))
            str_free(s)
        } else if is(w, "names") {
            let s: string = unhex()
            flag(out, mailagent_names_task(s, num()))
            str_free(s)
        } else if is(w, "reader") {
            let s: string = unhex()
            ma.reader(s)
            hex(out, llm_lit(ma.me_addr))
            str_free(s)
        } else if is(w, "speak") {
            let s: string = unhex()
            ma.speak(s)
            buf_str(out, "ok")
            str_free(s)
        } else if is(w, "set") {
            let name: [u8] = word()
            let v: i64 = num()
            if is(name, "text") { mut ma.max_text = v }
            if is(name, "keep") { mut ma.keep = v }
            if is(name, "zone") { mut ma.zone = v }
            buf_str(out, "ok")
        } else if is(w, "read") {
            let file: string = llm_string(word())
            let msg: [u8] = os_read_file(file)
            match ma.read(msg) {
                Ok(n) => {
                    buf_str(out, "ok ")
                    buf_num(out, n)
                }
                Err(e) => put_error(out, e),
            }
            if msg.len > 0 { free(msg) }
            str_free(file)
        } else if is(w, "add") {
            let task: string = unhex()
            let due: string = unhex()
            buf_num(out, ma.add_action(task, due, num()))
            str_free(task)
            str_free(due)
        } else if is(w, "state") {
            let id: i64 = num()
            let state: i64 = num()
            flag(out, ma.set_state(id, state, num()))
        } else if is(w, "due") {
            let id: i64 = num()
            let s: string = unhex()
            flag(out, ma.set_due(id, s))
            str_free(s)
        } else if is(w, "task") {
            let id: i64 = num()
            let s: string = unhex()
            flag(out, ma.set_task(id, s))
            str_free(s)
        } else if is(w, "actions") {
            buf_num(out, ma.put_actions(t, num()))
            buf_byte(out, ' ')
            hex(out, buf_view(t))
        } else if is(w, "mail") {
            let s: string = unhex()
            buf_num(out, ma.put_mail(t, s, num()))
            buf_byte(out, ' ')
            hex(out, buf_view(t))
            str_free(s)
        } else if is(w, "shown") {
            ma.put_read(t, num())
            hex(out, buf_view(t))
        } else if is(w, "count") {
            buf_num(out, ma.count(num()))
        } else if is(w, "save") {
            flag(out, ma.save())
        } else if is(w, "requests") {
            buf_num(out, ma.requests)
        } else if is(w, "brief") {
            match ma.brief(0) {
                Ok(text) => {
                    buf_str(out, "ok ")
                    hex(out, llm_lit(text))
                    str_free(text)
                }
                Err(e) => put_error(out, e),
            }
        } else if is(w, "bad") {
            flag(out, ma.bad_store)
        } else if is(w, "error") {
            hex(out, llm_lit(ma.error()))
        } else {
            buf_str(out, "unknown")
        }
        buf_byte(out, '\n')
        os_write_all(os_stdout(), buf_view(out))
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    ma.free()
    mut r = 0
}
