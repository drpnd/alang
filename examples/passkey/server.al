// examples/passkey/server.al: a server of accounts that sign in with
// passkeys (lib/passkey.al), for the page examples/passkey/web.al and the
// iOS app examples/passkey/ios.al.
//
//   passkey_server PORT [--address ADDRESS] [--site FOLDER] [--rp ID]
//                  [--origin ORIGIN]... [--app TEAMID.BUNDLE_ID]...
//                  [--keep FILE]
//
// --address is where it listens (127.0.0.1 without it), --site has the
// files of the page (build.sh writes them), --rp the RP ID, the domain of
// the site (localhost without it), --origin where pages and apps may ask
// from (http://localhost:PORT without it; a browser takes passkeys over
// http on localhost only), --app an iOS app that may use the passkeys of
// the domain, and --keep a file where the accounts are kept (in memory
// only without it).  For a domain of the world the server stands behind
// HTTPS (a proxy that has its certificate): --rp example.org --origin
// https://example.org.
//
//   POST /register/options   the options of a new passkey: the body is the
//                            name of a new account; with the header
//                            Authorization: Bearer TOKEN of a session, a
//                            passkey more for its account
//   POST /register           the answer of the browser or of iOS: the
//                            account is made, and the session is in the
//                            answer, {"user":NAME,"token":TOKEN,"passkeys":N}
//   POST /login/options      the options of a sign-in: the body is a name,
//                            or empty for any passkey of the site
//   POST /login              the answer: the session, as above
//   GET  /me                 the account of the session (Authorization)
//   GET  /.well-known/apple-app-site-association   for --app
//   GET  /, /NAME            the files of --site
//
// A refusal is a status of 400 and up with {"error": WHY}.  One coroutine
// serves each connection (lib/http.al) on one scheduler, so the
// challenges of lib/passkey.al and the accounts are touched by one thread.

import "lib/http.al"
import "lib/passkey.al"
import "lib/spawn.al"
import "lib/os.al"
import "lib/str.al"
import "lib/sys.al"

const MAX_USERS = 1000
const MAX_KEYS = 8          // passkeys of an account
const MAX_WAITING = 64      // names asked for that wait for their passkey
const MAX_SESSIONS = 256
const MAX_NAME = 64

struct User {
    name: string,
    handle: [u8],           // the user handle of its passkeys: 16 random bytes
    keys: [PasskeyCred],
    n: i64
}

// A name asked for, until its first passkey comes.
struct Waiting {
    handle: [u8],
    name: string
}

struct Session {
    token: string,
    user: i64               // the place in g_users, -1 for none
}

let g_rp: *PasskeyRp
let g_users: [User]
let g_count: i64 = 0
let g_waiting: [Waiting]
let g_next_waiting: i64 = 0
let g_sessions: [Session]
let g_next_session: i64 = 0
let g_site: string = ""         // the folder of the page, "" none
let g_keep: string = ""         // the file of the accounts, "" none
let g_apps: [string]
let g_n_apps: i64 = 0

// --- accounts ---

// The account of the name, or -1.
fn user_named(name: string) (r: i64) {
    mut r = -1
    for i in 0..g_count {
        if str_eq(g_users[i].name, name) { mut r = i }
    }
}

// The account of the user handle, or -1.
fn user_of(handle: [u8]) (r: i64) {
    mut r = -1
    for i in 0..g_count {
        if pk_same(g_users[i].handle, handle) { mut r = i }
    }
}

// A new account: its place, or -1 when there are too many.
fn user_new(name: string, handle: [u8]) (r: i64) {
    mut r = -1
    if g_count == MAX_USERS { return }
    mut g_users[g_count] = User { name: name, handle: pk_copy(handle), keys: make([PasskeyCred], MAX_KEYS), n: 0 }
    mut g_count = g_count + 1
    mut r = g_count - 1
}

// The account and the place of its passkey whose credential ID is id:
// u is -1 when there is none.
fn key_of(id: [u8]) (u: i64, k: i64) {
    mut u = -1
    mut k = -1
    for i in 0..g_count {
        for j in 0..g_users[i].n {
            if pk_same(g_users[i].keys[j].id, id) {
                mut u = i
                mut k = j
            }
        }
    }
}

// A name of 1 to 64 bytes without control characters.
fn name_ok(name: [u8]) (ok: bool) {
    mut ok = name.len > 0 && name.len <= MAX_NAME
    for c in name {
        if c < 32 || c == 127 { mut ok = false }
    }
}

// Every account into the file of --keep, one line for each passkey:
// {"name":...,"handle":...,"key":{passkey_cred_put}}.  A new file takes
// the place of the old in one step.
fn save() {
    if str_len(g_keep) == 0 { return }
    let b = make(Buf)
    buf_init(b, 4096)
    for i in 0..g_count {
        for j in 0..g_users[i].n {
            buf_str(b, "{\"name\":")
            json_put_cstr(b, g_users[i].name)
            buf_str(b, ",\"handle\":")
            pk_b64_str(b, g_users[i].handle)
            buf_str(b, ",\"key\":")
            passkey_cred_put(b, &g_users[i].keys[j])
            buf_str(b, "}\n")
        }
    }
    let tmp: string = str_cat(g_keep, ".new")
    if os_write_file(tmp, buf_view(b)) == b.len {
        os_rename(tmp, g_keep)
    } else {
        os_eprintln("passkey_server: the accounts could not be kept")
    }
    str_free(tmp)
    buf_free(b)
    free(b)
}

// The accounts of the file of --keep: how many passkeys, or -1 when a
// line is not right.
fn load() (r: i64) {
    mut r = 0
    let all: [u8] = os_read_file(g_keep)
    let at: i64 = 0
    while at < all.len {
        let end: i64 = at
        while end < all.len && all[end] != '\n' {
            mut end = end + 1
        }
        let line: [u8] = all[at..end]
        mut at = end + 1
        if line.len > 0 {
            let tape: [i64] = make([i64], json_tape_words(line.len))
            let ok: bool = json_parse(line, tape) > 0
            let name: string = pk_str(line, tape, json_member(line, tape, 0, "name"))
            let (handle, ok2) = pk_b64(line, tape, json_member(line, tape, 0, "handle"))
            let key: i64 = json_member(line, tape, 0, "key")
            let cred = make(PasskeyCred)
            if ok && ok2 && json_kind(tape, key) == JSON_OBJECT && passkey_cred_read(line[tape[key * 4 + 1]..tape[key * 4 + 2]], cred) {
                let u: i64 = user_named(name)
                if u < 0 { mut u = user_new(name, handle) }
                if u >= 0 && g_users[u].n < MAX_KEYS {
                    mut g_users[u].keys[g_users[u].n] = *cred
                    mut g_users[u].n = g_users[u].n + 1
                    mut r = r + 1
                }
            } else {
                mut r = -1
            }
            free(cred)
            free(handle)
            free(tape)
        }
    }
    free(all)
}

// --- sessions ---

// Random bytes into bytes.  A token or a user handle that is not random
// is one that others can guess, so the server ends when the kernel gives
// none (it gave some when the server started, or no challenge could be
// made).
fn random_or_end(bytes: [u8]) {
    if !sys_random(bytes) {
        os_eprintln("server: the kernel gives no random bytes")
        os_exit(1)
    }
}

// A new session of the account u: its token.
fn session_new(u: i64) (token: string) {
    let bytes: [u8] = make([u8], 32)
    random_or_end(bytes)
    let b = make(Buf)
    buf_init(b, 64)
    b64url_put(b, bytes)
    mut token = str_from(buf_view(b))
    buf_free(b)
    free(b)
    free(bytes)
    // the oldest goes when all places are taken
    let s: *Session = &g_sessions[g_next_session % MAX_SESSIONS]
    if s.user >= 0 { str_free(s.token) }
    mut s.token = token
    mut s.user = u
    mut g_next_session = g_next_session + 1
}

// The account of the session of the request (Authorization: Bearer
// TOKEN), or -1.
fn session_of(c: *Http) (r: i64) {
    mut r = -1
    let v: i64 = http_header(c, "authorization")
    if v < 0 || g_http_vlen < 8 { return }
    let value: [u8] = view([u8], c.got.ptr + v, g_http_vlen)
    if !is(value[0..7], "Bearer ") { return }
    let token: [u8] = value[7..value.len]
    for i in 0..MAX_SESSIONS {
        let s: *Session = &g_sessions[i]
        if s.user >= 0 && pk_same(str_bytes(s.token), token) { mut r = s.user }
    }
}

// --- the requests ---

fn is(path: [u8], w: string) (r: bool) {
    mut r = http_same(path.ptr, path.len, w) == 1
}

fn json(c: *Http, status: i64, b: *Buf) {
    http_respond(c, status, "application/json", buf_view(b), 0)
}

// A refusal: {"error": why}.
fn refuse(c: *Http, status: i64, why: string) {
    let b: *Buf = http_scratch(c)
    buf_clear(b)
    buf_str(b, "{\"error\":")
    json_put_cstr(b, why)
    buf_byte(b, '}')
    json(c, status, b)
}

// The account u is in: a new session, {"user","token","passkeys"}.
fn signed_in(c: *Http, u: i64) {
    let b: *Buf = http_scratch(c)
    buf_clear(b)
    buf_str(b, "{\"user\":")
    json_put_cstr(b, g_users[u].name)
    buf_str(b, ",\"token\":")
    json_put_cstr(b, session_new(u))
    buf_str(b, ",\"passkeys\":")
    buf_num(b, g_users[u].n)
    buf_byte(b, '}')
    json(c, 200, b)
}

// The credential IDs of the passkeys of the account u.
fn ids_of(u: i64) (r: [[u8]]) {
    mut r = make([[u8]], g_users[u].n)
    for i in 0..g_users[u].n {
        mut r[i] = g_users[u].keys[i].id
    }
}

fn register_options(c: *Http) {
    let b: *Buf = http_scratch(c)
    buf_clear(b)
    let u: i64 = session_of(c)
    let e: i64 = -1
    if u >= 0 {
        // a passkey more for the account of the session
        if g_users[u].n == MAX_KEYS {
            refuse(c, 409, "the account has as many passkeys as it may")
            return
        }
        let ids: [[u8]] = ids_of(u)
        mut e = passkey_register_options(g_rp, b, g_users[u].handle, g_users[u].name, g_users[u].name, ids)
        free(ids)
    } else {
        let body: [u8] = http_body(c)
        if !name_ok(body) {
            refuse(c, 400, "a name has 1 to 64 bytes")
            return
        }
        let name: string = str_from(body)
        if user_named(name) >= 0 {
            str_free(name)
            refuse(c, 409, "the name is taken: sign in to add a passkey to it")
            return
        }
        // a new account: its user handle waits with its name
        let w: *Waiting = &g_waiting[g_next_waiting % MAX_WAITING]
        free(w.handle)
        str_free(w.name)
        mut w.handle = make([u8], 16)
        random_or_end(w.handle)
        mut w.name = name
        mut g_next_waiting = g_next_waiting + 1
        let none: [[u8]] = make([[u8]], 0)
        mut e = passkey_register_options(g_rp, b, w.handle, name, name, none)
        free(none)
    }
    if e != 0 {
        refuse(c, 500, "no random bytes")
    } else {
        json(c, 200, b)
    }
}

fn register(c: *Http) {
    let cred = make(PasskeyCred)
    let e: i64 = passkey_register(g_rp, http_body(c), cred)
    if e != PK_OK {
        refuse(c, 400, g_rp.why)
        free(cred)
        return
    }
    let u: i64 = user_of(cred.user)
    if u < 0 {
        for i in 0..MAX_WAITING {
            let w: *Waiting = &g_waiting[i]
            if u < 0 && pk_same(w.handle, cred.user) {
                if user_named(w.name) >= 0 {
                    // two passkeys asked for the same new name at once
                    mut u = -2
                } else {
                    mut u = user_new(str_from(str_bytes(w.name)), cred.user)
                }
            }
        }
    }
    if u < 0 || g_users[u].n == MAX_KEYS {
        refuse(c, 409, "the account is not there any more, the name is taken, or it has as many passkeys as it may")
        passkey_cred_free(cred)
    } else {
        mut g_users[u].keys[g_users[u].n] = *cred
        mut g_users[u].n = g_users[u].n + 1
        save()
        signed_in(c, u)
    }
    free(cred)
}

fn login_options(c: *Http) {
    let b: *Buf = http_scratch(c)
    buf_clear(b)
    let body: [u8] = http_body(c)
    let e: i64 = -1
    if body.len == 0 {
        // any passkey of the site: the user picks one
        let none: [[u8]] = make([[u8]], 0)
        mut e = passkey_login_options(g_rp, b, body, none)
        free(none)
    } else {
        let name: string = str_from(body)
        let u: i64 = user_named(name)
        str_free(name)
        if u < 0 {
            refuse(c, 404, "no account of that name")
            return
        }
        let ids: [[u8]] = ids_of(u)
        mut e = passkey_login_options(g_rp, b, g_users[u].handle, ids)
        free(ids)
    }
    if e != 0 {
        refuse(c, 500, "no random bytes")
    } else {
        json(c, 200, b)
    }
}

fn login(c: *Http) {
    let a = make(PasskeyAssertion)
    let e: i64 = passkey_login_read(g_rp, http_body(c), a)
    if e != PK_OK {
        refuse(c, 400, g_rp.why)
    } else {
        let (u, k) = key_of(a.id)
        if u < 0 {
            refuse(c, 404, "no account has this passkey (it may have been made for another server)")
        } else {
            mut e = passkey_login(g_rp, a, &g_users[u].keys[k])
            if e != PK_OK {
                refuse(c, 401, g_rp.why)
            } else {
                // the new counter
                save()
                signed_in(c, u)
            }
        }
    }
    passkey_assertion_free(a)
    free(a)
}

fn me(c: *Http) {
    let u: i64 = session_of(c)
    if u < 0 {
        refuse(c, 401, "not signed in")
        return
    }
    let b: *Buf = http_scratch(c)
    buf_clear(b)
    buf_str(b, "{\"user\":")
    json_put_cstr(b, g_users[u].name)
    buf_str(b, ",\"passkeys\":")
    buf_num(b, g_users[u].n)
    buf_byte(b, '}')
    json(c, 200, b)
}

// The type of a file by the end of its name.
fn type_of(name: string) (r: string) {
    mut r = "application/octet-stream"
    if str_ends(name, ".html") { mut r = "text/html; charset=utf-8" }
    if str_ends(name, ".js") { mut r = "text/javascript; charset=utf-8" }
    if str_ends(name, ".css") { mut r = "text/css; charset=utf-8" }
    if str_ends(name, ".wasm") { mut r = "application/wasm" }
}

// A file of the site: the path names one file there by letters, digits,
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
            refuse(c, 404, "not found")
            return
        }
        mut name = str_from(path[1..path.len])
    }
    let bytes: [u8] = os_read_file(str_cat(str_cat(g_site, "/"), name))
    if bytes.len == 0 {
        refuse(c, 404, "not found")
    } else {
        http_respond(c, 200, type_of(name), bytes, 0)
        free(bytes)
    }
}

// Answer the request that is in c.
fn answer(c: *Http) {
    let path: [u8] = http_path(c)
    let post: bool = http_method_is(c, "POST") == 1
    let get: bool = http_method_is(c, "GET") == 1
    if post && is(path, "/register/options") {
        register_options(c)
    } else if post && is(path, "/register") {
        register(c)
    } else if post && is(path, "/login/options") {
        login_options(c)
    } else if post && is(path, "/login") {
        login(c)
    } else if get && is(path, "/me") {
        me(c)
    } else if get && is(path, "/.well-known/apple-app-site-association") && g_n_apps > 0 {
        let b: *Buf = http_scratch(c)
        buf_clear(b)
        passkey_apple_site(b, g_apps[0..g_n_apps])
        json(c, 200, b)
    } else if get && str_len(g_site) > 0 {
        file(c, path)
    } else {
        refuse(c, 404, "not found")
    }
}

// One connection: its requests one after the other, until the client
// leaves.
coro conn(c: *Http) {
    let fd: i64 = http_fd(c)
    let go: bool = true
    // the page and the app come from the origins of the site: no other
    // origin may read the answers
    http_cors(c, 1)
    while go {
        let k: i64 = http_ready(c)
        while k == 0 {
            io_wait_read(fd)
            let n: i64 = http_recv(c)
            if n == 0 || n < -1 {
                mut k = -1
            } else {
                mut k = http_ready(c)
            }
        }
        if k < 0 {
            if k < -1 { refuse(c, -k, "bad request") }
            mut go = false
        } else {
            answer(c)
            if http_keep(c) == 0 { mut go = false }
            http_next(c)
        }
        while http_send(c) == 0 {
            io_wait_write(fd)
        }
        if http_broken(c) == 1 { mut go = false }
    }
    http_close(c)
}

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

fn usage() (r: i64) {
    os_eprintln("usage: passkey_server PORT [--address ADDRESS] [--site FOLDER] [--rp ID] [--origin ORIGIN]... [--app TEAMID.BUNDLE_ID]... [--keep FILE]")
    mut r = 2
}

fn main(args: [string]) (r: i64) {
    mut r = 1
    if args.len < 2 {
        mut r = usage()
        return
    }
    let port: i64 = 0
    for ch in str_bytes(args[1]) {
        mut port = port * 10 + ch - '0'
    }
    let where: string = "127.0.0.1"
    let rp_id: string = "localhost"
    let origins: [string] = make([string], PK_ORIGINS)
    let n_origins: i64 = 0
    mut g_apps = make([string], 8)
    let i: i64 = 2
    while i < args.len {
        let a: string = args[i]
        if i + 1 >= args.len {
            mut r = usage()
            return
        }
        let v: string = args[i + 1]
        if str_eq(a, "--address") {
            mut where = v
        } else if str_eq(a, "--site") {
            mut g_site = v
        } else if str_eq(a, "--rp") {
            mut rp_id = v
        } else if str_eq(a, "--origin") && n_origins < PK_ORIGINS {
            mut origins[n_origins] = v
            mut n_origins = n_origins + 1
        } else if str_eq(a, "--app") && g_n_apps < 8 {
            mut g_apps[g_n_apps] = v
            mut g_n_apps = g_n_apps + 1
        } else if str_eq(a, "--keep") {
            mut g_keep = v
        } else {
            mut r = usage()
            return
        }
        mut i = i + 2
    }
    if n_origins == 0 {
        mut origins[0] = str_cat("http://localhost:", str_of_int(port))
        mut n_origins = 1
    }
    mut g_rp = passkey_rp(rp_id, "alang passkeys", origins[0])
    for k in 1..n_origins {
        passkey_rp_origin(g_rp, origins[k])
    }
    mut g_users = make([User], MAX_USERS)
    mut g_waiting = make([Waiting], MAX_WAITING)
    mut g_sessions = make([Session], MAX_SESSIONS)
    for k in 0..MAX_SESSIONS {
        mut g_sessions[k].user = -1
    }
    if str_len(g_keep) > 0 && load() < 0 {
        os_eprintln("passkey_server: a line of the file of accounts is not right")
        return
    }
    let address: *NetIp = make(NetIp)
    if net_ip_parse(str_bytes(where), address) < 0 {
        os_eprintln("passkey_server: the address is none")
        return
    }
    let sfd: i64 = net_listen_at(address, port, 128)
    if sfd < 0 {
        os_eprintln("passkey_server: cannot listen at this address and port")
        return
    }
    print("passkeys of ")
    print(rp_id)
    print(" at http://")
    print(where)
    print(":")
    println(port)
    let q: i64 = sched_new()
    sched_spawn(q, coro_new(listener, q, sfd))
    sched_run(q)
    mut r = 0
}
