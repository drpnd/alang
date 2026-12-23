// examples/net/notes_server.al: a server for a list of notes, which the
// web app examples/web/notes.al and the iOS app examples/ios/notes.al
// show and change.
//
//   notes_server PORT [ADDRESS [FOLDER]]
//
// ADDRESS is where it listens: 127.0.0.1 without one (this machine only),
// 0.0.0.0 for every address of the machine (a phone on the same network).
// FOLDER has the files of the web app (examples/web/build.sh --app notes
// writes them).
//
//   GET    /notes       the notes as JSON: [{"id":1,"text":"Buy milk"}, ...]
//   POST   /notes       a new note, whose text is the body: 201 and the note
//   DELETE /notes/ID    the note is gone: 204, or 404 for one that is not
//                       there
//   GET    /live        a WebSocket that gets the list as JSON at once and
//                       again after every change
//   GET    /, /NAME     the files of FOLDER (index.html for /)
//
// One coroutine serves each connection (lib/http.al), and a connection
// that has become a WebSocket (lib/ws.al) stays in the list g_live, so
// that every change reaches all of them.  The notes are in memory: they
// are gone when the server ends.
//
// Build and run, from the top of the repository:
//
//   parser examples/net/notes_server.al notes_server.dfasm
//   dfvm-as notes_server.dfasm notes_server --exec
//   ./notes_server 8080
//   curl -d 'Buy milk' http://127.0.0.1:8080/notes
//   curl http://127.0.0.1:8080/notes

import "lib/http.al"
import "lib/ws.al"
import "lib/json.al"
import "lib/spawn.al"
import "lib/os.al"
import "lib/str.al"

const MAX_NOTES = 100       // the most notes it keeps
const MAX_TEXT = 500        // the most bytes of the text of a note
const MAX_LIVE = 64         // the most WebSockets at a time

struct Note {
    id: i64,
    text: string
}

let g_notes: [Note]
let g_count: i64 = 0
let g_next_id: i64 = 1
let g_live: [i64]           // the connections that are WebSockets (*Http)
let g_live_count: i64 = 0
let g_folder: string = ""   // where the files of the web app are, "" none

// --- the notes ---

// The list as JSON into b.
fn notes_json(b: *Buf) {
    buf_clear(b)
    buf_byte(b, '[')
    for i in 0..g_count {
        if i > 0 { buf_byte(b, ',') }
        note_json(b, &g_notes[i])
    }
    buf_byte(b, ']')
}

// One note as JSON at the end of b.
fn note_json(b: *Buf, n: *Note) {
    buf_str(b, "{\"id\":")
    buf_num(b, n.id)
    buf_str(b, ",\"text\":")
    json_put_cstr(b, n.text)
    buf_byte(b, '}')
}

// A new note with the text: where it is in g_notes, or -1 when the text
// is empty or too long, or the list is full.
fn note_add(text: [u8]) (r: i64) {
    mut r = 0 - 1
    if text.len == 0 || text.len > MAX_TEXT || g_count == MAX_NOTES { return }
    mut g_notes[g_count].id = g_next_id
    mut g_notes[g_count].text = str_from(text)
    mut g_next_id = g_next_id + 1
    mut g_count = g_count + 1
    mut r = g_count - 1
}

// The note id is taken out: true when it was there.
fn note_remove(id: i64) (r: bool) {
    mut r = false
    for i in 0..g_count {
        if !r && g_notes[i].id == id {
            str_free(g_notes[i].text)
            // those behind it move up
            for k in i..g_count - 1 {
                mut g_notes[k] = g_notes[k + 1]
            }
            mut g_count = g_count - 1
            mut r = true
        }
    }
}

// --- the WebSockets ---

// Every page and app that listens gets the list as it is now.
fn tell_all() {
    let b = make(Buf)
    buf_init(b, 1024)
    notes_json(b)
    for i in 0..g_live_count {
        let c: *Http = g_live[i]
        ws_put(&c.out, 1, buf_view(b))
        // without waiting: what does not go out now goes with the next
        // message of this connection
        http_send(c)
    }
    buf_free(b)
    free(b)
}

// The connection c has asked for a WebSocket: it is one from now on, and
// gets the list now and after every change (tell_all).  false when there
// are too many already: it is closed at once.
fn live_start(c: *Http) (r: bool) {
    ws_accept(c)
    http_next(c)
    mut r = g_live_count < MAX_LIVE
    if r {
        mut g_live[g_live_count] = i64(c)
        mut g_live_count = g_live_count + 1
        let b: *Buf = http_scratch(c)
        notes_json(b)
        ws_put(&c.out, 1, buf_view(b))
    } else {
        ws_put(&c.out, 8, view([u8], "", 0))
    }
}

// A message of the WebSocket c, when a whole one has come: 1, 0 when more
// bytes must come first, -1 at its end.  A ping gets its pong; what a
// client says otherwise is not needed here.
fn live_message(c: *Http) (r: i64) {
    let kind: i64 = ws_take(&c.got, 4096)
    mut r = 1
    if kind == 0 {
        mut r = 0
    } else if kind < 0 || kind == 8 {
        mut r = 0 - 1
    } else {
        if kind == 9 { ws_put(&c.out, 10, view([u8], c.got.ptr + g_ws_at, g_ws_len)) }
        ws_drop(&c.got)
    }
}

// The WebSocket c has ended: out of the list, where the last one takes
// its place.
fn live_end(c: *Http) {
    for i in 0..g_live_count {
        if g_live[i] == i64(c) {
            mut g_live[i] = g_live[g_live_count - 1]
            mut g_live_count = g_live_count - 1
            return
        }
    }
}

// --- the requests ---

fn is(path: [u8], w: string) (r: bool) {
    mut r = http_same(path.ptr, path.len, w) == 1
}

fn text(c: *Http, status: i64, s: string) {
    http_respond(c, status, "text/plain; charset=utf-8", str_bytes(s), 0)
}

// The number behind "/notes/" in the path, or -1.
fn id_of(path: [u8]) (r: i64) {
    mut r = 0 - 1
    if path.len < 8 || path.len > 16 || !is(path[0..7], "/notes/") { return }
    mut r = 0
    for i in 7..path.len {
        if path[i] < '0' || path[i] > '9' {
            mut r = 0 - 1
            return
        }
        mut r = r * 10 + path[i] - '0'
    }
}

// The type of a file by the end of its name.
fn type_of(name: string) (r: string) {
    mut r = "application/octet-stream"
    if str_ends(name, ".html") { mut r = "text/html; charset=utf-8" }
    if str_ends(name, ".js") { mut r = "text/javascript; charset=utf-8" }
    if str_ends(name, ".css") { mut r = "text/css; charset=utf-8" }
    if str_ends(name, ".wasm") { mut r = "application/wasm" }
}

// A file of the folder: the path names one file there by letters, digits,
// ".", "-" and "_" (so no other folder), "/" is index.html.
fn file(c: *Http, path: [u8]) {
    let name: string = "index.html"
    let ok: bool = path.len > 1 && path[1] != '.'
    for i in 1..path.len {
        let ch: i64 = path[i]
        let letter: bool = (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9')
        if !letter && ch != '.' && ch != '-' && ch != '_' { mut ok = false }
    }
    if path.len > 1 {
        if !ok {
            text(c, 404, "not found\n")
            return
        }
        mut name = str_from(path[1..path.len])
    }
    let bytes: [u8] = os_read_file(str_cat(str_cat(g_folder, "/"), name))
    if bytes.len == 0 {
        text(c, 404, "not found\n")
    } else {
        http_respond(c, 200, type_of(name), bytes, 0)
        free(bytes)
    }
}

// Answer the request that is in c.  true when it changed the notes.
fn answer(c: *Http) (changed: bool) {
    let path: [u8] = http_path(c)
    let b: *Buf = http_scratch(c)
    mut changed = false
    if is(path, "/notes") && http_method_is(c, "GET") == 1 {
        notes_json(b)
        http_respond(c, 200, "application/json", buf_view(b), 0)
    } else if is(path, "/notes") && http_method_is(c, "POST") == 1 {
        let at: i64 = note_add(http_body(c))
        if at < 0 {
            text(c, 400, "a note has 1 to 500 bytes, and there are 100 at most\n")
        } else {
            buf_clear(b)
            note_json(b, &g_notes[at])
            http_respond(c, 201, "application/json", buf_view(b), 0)
            mut changed = true
        }
    } else if id_of(path) >= 0 && http_method_is(c, "DELETE") == 1 {
        if note_remove(id_of(path)) {
            http_respond(c, 204, 0, view([u8], "", 0), 0)
            mut changed = true
        } else {
            text(c, 404, "no such note\n")
        }
    } else if http_method_is(c, "GET") == 1 && str_len(g_folder) > 0 {
        file(c, path)
    } else {
        text(c, 404, "not found\n")
    }
}

// One connection: its requests one after the other, until the client
// leaves; after a request for /live it is a WebSocket, and its messages
// are read until it ends.  The waiting (io_wait_read, io_wait_write) is
// all here: a coroutine waits in its own body only, and a function that
// waited would hold up every other connection.
coro conn(c: *Http) {
    let fd: i64 = http_fd(c)
    let go: bool = true
    let ws: bool = false
    while go {
        let changed: bool = false
        if ws {
            let m: i64 = live_message(c)
            if m == 0 {
                // no whole message yet: wait for more bytes
                io_wait_read(fd)
                let n: i64 = http_recv(c)
                if n == 0 || n < 0 - 1 { mut go = false }
            } else if m < 0 {
                mut go = false
            }
        } else {
            let k: i64 = http_ready(c)
            while k == 0 {
                io_wait_read(fd)
                let n: i64 = http_recv(c)
                if n == 0 || n < 0 - 1 {
                    mut k = 0 - 1               // closed or broken
                } else {
                    mut k = http_ready(c)       // 1: a whole request is in
                }
            }
            if k < 0 {
                // -1: the client left; else a request that is not right,
                // which gets its status (-400, -413, ...)
                if k < 0 - 1 { text(c, 0 - k, "bad request\n") }
                mut go = false
            } else if is(http_path(c), "/live") && ws_asked(c) == 1 {
                mut ws = live_start(c)
                if !ws { mut go = false }
            } else {
                mut changed = answer(c)
                if http_keep(c) == 0 { mut go = false }
                http_next(c)
            }
        }
        // what there is to send goes out, waiting for room in the socket
        while http_send(c) == 0 {
            io_wait_write(fd)
        }
        if http_broken(c) == 1 { mut go = false }
        if changed { tell_all() }
    }
    if ws { live_end(c) }
    http_close(c)
}

// A coroutine for every connection that comes.
coro listener(q: i64, sfd: i64) {
    while true {
        io_wait_read(sfd)
        let fd: i64 = net_accept(sfd)
        while fd >= 0 {
            let c: *Http = http_open(fd, 65536)
            if c == 0 {
                net_close(fd)
            } else {
                spawn(q, coro_new(conn, c))
            }
            mut fd = net_accept(sfd)
        }
    }
}

fn main(args: [string]) (r: i64) {
    mut r = 1
    if args.len < 2 {
        os_eprintln("usage: notes_server PORT [ADDRESS [FOLDER]]")
        return
    }
    let port: i64 = 0
    for ch in str_bytes(args[1]) {
        mut port = port * 10 + ch - '0'
    }
    let address: *NetIp = make(NetIp)
    let where: string = "127.0.0.1"
    if args.len > 2 { mut where = args[2] }
    if net_ip_parse(str_bytes(where), address) < 0 {
        os_eprintln("notes_server: the address is none")
        return
    }
    if args.len > 3 { mut g_folder = args[3] }
    mut g_notes = make([Note], MAX_NOTES)
    mut g_live = make([i64], MAX_LIVE)
    let sfd: i64 = net_listen_at(address, port, 128)
    if sfd < 0 {
        os_eprintln("notes_server: cannot listen at this address and port")
        return
    }
    print("notes at http://")
    print(where)
    print(":")
    println(port)
    let q: i64 = sched_new()
    sched_spawn(q, coro_new(listener, q, sfd))
    sched_run(q)
    mut r = 0
}
