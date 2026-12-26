// The test program of lib/imap.al, which lib/tests/imap_check.py drives.
//
//   imap_test HOST PORT MODE ROOTS
//
// MODE is plain, starttls or tls; ROOTS a PEM file of the roots it trusts
// (- for none, system for those of the system).  The lines of the standard input are steps, each done
// before the next (its command given, then imap_wait until it is done);
// each prints one line.  Arguments in hex where they may hold anything.
//
//   login USER PASS          imap_login (hex): status text
//   oauth USER TOKEN         imap_oauth (hex)
//   select NAME, examine NAME   (hex): status exists uidvalidity uidnext text
//   search CRITERIA          (hex): status uid uid ...
//   fetch UID MAX            status size flags(hex) bytes sha256
//   cofetch UID MAX          the same, waiting in a coroutine
//   first UID MAX            imap_fetch_first: as fetch, of the first MAX bytes
//   flags UID HOW FLAGS      HOW add, remove or set; FLAGS hex
//   move UID NAME            (hex)
//   list REF PATTERN         (hex): status count name(hex)/flags(hex) ...
//   idle MS                  IDLE for MS ms, then DONE: status news exists
//   idlecmd MS               IDLE, then after MS ms a NOOP that ends it
//   noop                     status news exists
//   cmd TEXT                 imap_command (hex): status data(hex)
//   piece N, idletime MS, max N   the settings
//   forgetting 1             every step from here gives its command back (imap_forget)
//   held                     how many commands the client keeps
//   can WORD                 imap_can: 1 or 0
//   logout                   LOGOUT, then the client stops: closed 1
//   utf7 HEX, from7 HEX      imap_utf7, imap_from_utf7: result hex
//   queue N                  the next N steps go out together (each
//                            given, then all waited for)

import "lib/imap.al"
import "lib/os.al"
import "lib/sha256.al"

let g_in: [u8]
let g_at: i64 = 0
let g_c: *Imap = 0
let g_forget: bool = false      // forgetting 1: every command is given back when it was reported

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

// The bytes of a word in hex ("-" for none) as a new string.
fn unhex() (r: string) {
    let w: [u8] = word()
    let n: i64 = w.len / 2
    if w.len == 1 && w[0] == '-' { mut n = 0 }
    let p: i64 = __malloc(n + 1)
    for i in 0..n {
        __byte_store(p, i, digit(w[2 * i]) * 16 + digit(w[2 * i + 1]))
    }
    __byte_store(p, n, 0)
    mut r = p
}

fn unhex_bytes() (r: [u8]) {
    let s: string = unhex()
    mut r = view([u8], s, str_len(s))
}

fn num() (r: i64) {
    let w: [u8] = word()
    mut r = 0
    for i in 0..w.len {
        mut r = r * 10 + w[i] - '0'
    }
}

fn hex(p: [u8]) {
    if p.len == 0 {
        print("-")
        return
    }
    let b = make(Buf)
    let e: i64 = buf_init(b, p.len * 2 + 1)
    for i in 0..p.len {
        mut e = buf_hex(b, p[i], 2)
    }
    print(str_from(buf_view(b)))
    mut e = buf_free(b)
    free(b)
}

fn is(w: [u8], s: string) (r: bool) {
    mut r = w.len == str_len(s)
    for i in 0..w.len {
        if r && w[i] != str_at(s, i) { mut r = false }
    }
}

// Wait until the command m is done (or the client stops).
fn wait_for(m: *ImapCmd) {
    let turns: i64 = 0
    while !imap_done(m) && !imap_closed(g_c) && turns < 3000 {
        let w: bool = imap_wait(g_c, 1000)
        mut turns = turns + 1
    }
}

fn status(m: *ImapCmd) {
    print(imap_status(m))
}

coro drive(m: *ImapCmd) (r: stream<i32>) {
    let guard: i64 = 0
    while !imap_done(m) && !imap_closed(g_c) && guard < 100000 {
        if imap_fd(g_c) < 0 {
            let e: i64 = imap_step(g_c)
        } else {
            if imap_events(g_c) == 4 {
                let e: i64 = io_wait_write(imap_fd(g_c))
            } else {
                let e: i64 = io_wait_read_for(imap_fd(g_c), 1000)
            }
            let e: i64 = imap_step(g_c)
        }
        mut guard = guard + 1
    }
    yield 0
}

// What a done command gave, on one line.
fn report(m: *ImapCmd) {
    status(m)
    let k: i64 = m.kind
    if k == IMAP_K_SELECT {
        print(" ")
        print(imap_exists(g_c))
        print(" ")
        print(imap_uidvalidity(g_c))
        print(" ")
        print(imap_uidnext(g_c))
    } else if k == IMAP_K_SEARCH {
        let u: [i64] = imap_uids(m)
        for i in 0..u.len {
            print(" ")
            print(u[i])
        }
    } else if k == IMAP_K_FETCH {
        print(" ")
        print(imap_size(m))
        print(" ")
        hex(imap_flags_of(m))
        print(" ")
        print(imap_data(m).len)
        print(" ")
        let d: [u8] = make([u8], 32)
        let e: i64 = sha256(imap_data(m), d)
        hex(d)
    } else if k == IMAP_K_LIST {
        print(" ")
        print(imap_list_count(m))
        for i in 0..imap_list_count(m) {
            print(" ")
            hex(imap_list_name(m, i))
            print("/")
            hex(imap_list_flags(m, i))
        }
    } else if k == IMAP_K_OTHER {
        print(" ")
        hex(imap_data(m))
    } else if k == IMAP_K_IDLE || k == IMAP_K_NOOP {
        print(" ")
        print(imap_news(g_c))
        print(" ")
        print(imap_exists(g_c))
    }
    print(" ")
    hex(imap_text(m))
    println("")
}

// The command of one step, or 0 for a step that has none.
fn step(w: [u8]) (r: *ImapCmd) {
    mut r = 0
    if is(w, "login") {
        mut r = imap_login(g_c, unhex(), unhex())
    } else if is(w, "oauth") {
        mut r = imap_oauth(g_c, unhex(), unhex())
    } else if is(w, "select") {
        mut r = imap_select(g_c, unhex())
    } else if is(w, "examine") {
        mut r = imap_examine(g_c, unhex())
    } else if is(w, "search") {
        mut r = imap_search(g_c, unhex())
    } else if is(w, "fetch") {
        let uid: i64 = num()
        mut r = imap_fetch(g_c, uid, num())
    } else if is(w, "first") {
        let uid: i64 = num()
        mut r = imap_fetch_first(g_c, uid, num())
    } else if is(w, "flags") {
        let uid: i64 = num()
        let how: [u8] = word()
        let h: i64 = IMAP_SET
        if is(how, "add") { mut h = IMAP_ADD }
        if is(how, "remove") { mut h = IMAP_REMOVE }
        mut r = imap_flags(g_c, uid, h, unhex())
    } else if is(w, "move") {
        let uid: i64 = num()
        mut r = imap_move(g_c, uid, unhex())
    } else if is(w, "list") {
        let ref: string = unhex()
        mut r = imap_list(g_c, ref, unhex())
    } else if is(w, "noop") {
        mut r = imap_noop(g_c)
    } else if is(w, "cmd") {
        mut r = imap_command(g_c, unhex())
    }
}

fn main(args: [string]) (r: i64) {
    let cap: i64 = 1 << 20
    mut g_in = make([u8], cap)
    let n: i64 = 0
    let k: i64 = 1
    while k > 0 && n < cap {
        mut k = __os_read(0, g_in.ptr + n, cap - n)
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
    let mode: i64 = IMAP_PLAIN
    if str_eq(args[3], "starttls") { mut mode = IMAP_STARTTLS }
    if str_eq(args[3], "tls") { mut mode = IMAP_TLS }
    let cfg: *TlsConfig = 0
    if str_eq(args[4], "system") {
        mut cfg = tls_config()
        let got: i64 = tls_config_system_roots(cfg)
    } else if !str_eq(args[4], "-") {
        mut cfg = tls_config()
        let got: i64 = tls_config_roots_file(cfg, args[4])
    }
    let port: i64 = 0
    let pa: [u8] = str_bytes(args[2])
    for i in 0..pa.len {
        mut port = port * 10 + pa[i] - '0'
    }
    mut g_c = imap_new(cfg, args[1], port, mode)
    let queued: [i64] = make([i64], 32)
    let nq: i64 = 0
    let together: i64 = 0
    while g_at < g_in.len {
        let w: [u8] = word()
        let m: *ImapCmd = step(w)
        if m != 0 {
            if together > 0 {
                mut queued[nq] = i64(m)
                mut nq = nq + 1
                mut together = together - 1
                if together == 0 {
                    for i in 0..nq {
                        wait_for(queued[i])
                    }
                    for i in 0..nq {
                        report(queued[i])
                    }
                    mut nq = 0
                }
            } else {
                wait_for(m)
                report(m)
                if g_forget { imap_forget(g_c, m) }
            }
        } else if is(w, "queue") {
            mut together = num()
        } else if is(w, "cofetch") {
            let uid: i64 = num()
            let f: *ImapCmd = imap_fetch(g_c, uid, num())
            let s: i64 = sched_new()
            sched_spawn(s, coro_new(drive, f))
            sched_run(s)
            report(f)
        } else if is(w, "idle") || is(w, "idlecmd") {
            let ms: i64 = num()
            let m2: *ImapCmd = imap_idle(g_c)
            let until: i64 = __time_ns() / 1000000 + ms
            while __time_ns() / 1000000 < until && !imap_closed(g_c) && !imap_done(m2) {
                let x: bool = imap_wait(g_c, until - __time_ns() / 1000000)
            }
            if is(w, "idle") {
                imap_idle_done(g_c)
                wait_for(m2)
                report(m2)
            } else {
                let nop: *ImapCmd = imap_noop(g_c)
                wait_for(m2)
                wait_for(nop)
                report(m2)
                report(nop)
            }
        } else if is(w, "piece") {
            imap_piece(g_c, num())
            println("ok")
        } else if is(w, "idletime") {
            imap_idle_time(g_c, num())
            println("ok")
        } else if is(w, "max") {
            imap_max(g_c, num())
            println("ok")
        } else if is(w, "forgetting") {
            mut g_forget = num() != 0
            println("ok")
        } else if is(w, "held") {
            // the commands that the client keeps
            let held: i64 = 0
            let k2: *ImapCmd = g_c.first
            while k2 != 0 {
                mut held = held + 1
                mut k2 = k2.next
            }
            println(held)
        } else if is(w, "can") {
            let s: string = str_from(word())
            if imap_can(g_c, s) { println("1") } else { println("0") }
        } else if is(w, "logout") {
            imap_logout(g_c)
            let turns: i64 = 0
            while !imap_closed(g_c) && turns < 100 {
                let x: bool = imap_wait(g_c, 1000)
                mut turns = turns + 1
            }
            if imap_closed(g_c) { println("closed 1") } else { println("closed 0") }
        } else if is(w, "utf7") {
            let b = make(Buf)
            let e: i64 = imap_utf7(b, unhex_bytes())
            print(e)
            print(" ")
            hex(buf_view(b))
            println("")
        } else if is(w, "from7") {
            let b = make(Buf)
            let e: i64 = imap_from_utf7(b, unhex_bytes())
            print(e)
            print(" ")
            hex(buf_view(b))
            println("")
        } else if is(w, "error") {
            println(g_imap_err)
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    imap_free(g_c)
    mut r = 0
}
