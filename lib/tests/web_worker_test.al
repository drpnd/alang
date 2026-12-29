// The program in the worker of the test of lib/web_worker.al
// (web_worker_check.js): web_worker_page.al starts it, and the address of
// the page says what it does (?mode=...):
//
//   checks   the files of the browser, locks, connections, keys and the
//            messages of the page, then "N of N checks passed"
//   spin     writes a version of d/data again and again: d/tmp written,
//            synced and renamed over d/data ("spin N" after each)
//   verify   reads d/data: "whole N" when it is version N, whole
//   lock     takes the lock of the file lockfile: "got" at once, or "busy"
//            and "got later" once it has it; then holds it
//   wait     waits in web_recv on a connection that sends nothing, as long
//            as ?ms= says: "waited MS r=R"
//   journal  notes a rename of j/new over j/old, as a page that was closed
//            in the middle of it leaves it
//   journaled  "new (none) 1": the next worker has finished it
//   plain    on a page without shared memory: "plain -38 -38 -38"
//   dialing  dials /never, which never answers ("dialing C D"), and posts
//            back each "ping" of the page meanwhile until "stop" comes;
//            then gives the line up and dials /echo and /none: "dialed
//            STILL GONE UP ECHO DOWN SAID" (web_dialed of /never before
//            it was given up and after, of /echo, its echo, of /none, and
//            how often web_wait gave /never)
//
// Everything it says goes to the page with web_post.

import "lib/web_worker.al"
import "lib/os.al"
import "lib/str.al"

let g_checks: i64 = 0
let g_failed: i64 = 0

fn say(text: string)
{
    let ok = web_post(0, str_bytes(text))
}

fn check(name: string, ok: bool)
{
    mut g_checks = g_checks + 1
    if !ok {
        mut g_failed = g_failed + 1
        say(__str_cat("FAIL: ", name))
    }
}

// The value of ?name= in the address of the page, or "".
fn param(name: string) (v: string)
{
    let url = web_url()
    let key = __str_cat(__str_cat("?", name), "=")
    let at = str_find(url, key, 0)
    if at < 0 {
        mut key = __str_cat(__str_cat("&", name), "=")
        mut at = str_find(url, key, 0)
    }
    mut v = ""
    if at >= 0 {
        let from = at + __str_len(key)
        let end = from
        let n = __str_len(url)
        while end < n && __byte_load(url, end) != '&' && __byte_load(url, end) != '#' { mut end = end + 1 }
        mut v = str_part(url, from, end)
    }
}

// The address of the server's WebSocket at path ("/echo").
fn ws_url(path: string) (r: string)
{
    let url = web_url()
    // http://HOST:PORT/...: the host and port
    let from = str_find(url, "//", 0) + 2
    let end = str_find(url, "/", from)
    mut r = __str_cat(__str_cat("ws://", str_part(url, from, end)), path)
}

fn text_of(fd: i64) (s: string)
{
    let buf: [u8] = make([u8], 256)
    let n = os_read(fd, buf)
    mut s = ""
    if n >= 0 { mut s = str_from(view([u8], buf.ptr, n)) }
    free(buf)
}

fn write_text(path: string, text: string) (r: i64)
{
    let fd = os_create(path)
    mut r = fd
    if fd >= 0 {
        mut r = os_write(fd, str_bytes(text))
        let e = os_close(fd)
    }
}

fn read_text(path: string) (s: string)
{
    let fd = os_open(path)
    mut s = "(none)"
    if fd >= 0 {
        mut s = text_of(fd)
        let e = os_close(fd)
    }
}

// The names of a directory, "name/kind name/kind ...".
fn listing(path: string) (s: string)
{
    mut s = ""
    let d = os_dir_open(path)
    if d == 0 { return }
    while os_dir_next(d) {
        if __str_len(s) > 0 { mut s = __str_cat(s, " ") }
        mut s = __str_cat(s, __str_cat(str_from(d.name), __str_cat("/", __str_fmt_int(d.kind))))
    }
    os_dir_close(d)
}

fn file_checks()
{
    // a folder that a run before may have left
    let e = os_remove("t/a/f1")
    mut e = os_remove("t/a/f2")
    mut e = os_remove("t/lock")
    mut e = os_remove("t/big")
    mut e = os_rmdir("t/a")
    mut e = os_rmdir("t")

    check("mkdirs", os_mkdirs("t/a") == 0)
    check("mkdir of one that is there", os_mkdir("t/a") == -17)
    check("open of nothing", os_open("t/none") == -2)

    check("create and write", write_text("t/a/f1", "hello") == 5)
    check("read", str_eq(read_text("t/a/f1"), "hello"))

    let fd = os_open_rw("t/a/f1")
    check("open to read and write", fd >= 0)
    check("size", os_size(fd) == 5)
    check("seek to the end", os_seek_end(fd, 0) == 5)
    check("write at the end", os_write(fd, str_bytes(" world")) == 6)
    check("seek back", os_seek_to(fd, 6) == 6)
    check("read in the middle", str_eq(text_of(fd), "world"))
    check("truncate", os_truncate(fd, 3) == 0)
    check("sync", os_sync(fd) == 0)
    check("size after truncate", os_size(fd) == 3)
    check("close", os_close(fd) == 0)
    check("close twice", os_close(fd) == -9)
    check("what is left", str_eq(read_text("t/a/f1"), "hel"))

    check("create_new where there is one", os_create_new("t/a/f1") == -17)
    let fd2 = os_create_new("t/a/f2")
    check("create_new", fd2 >= 0)
    check("write the new one", os_write(fd2, str_bytes("second")) == 6)
    check("sync the new one", os_sync(fd2) == 0)
    check("rename over a file that is there", os_rename("t/a/f2", "t/a/f1") == 0)
    check("the new descriptor goes on after the rename", os_write(fd2, str_bytes("!")) == 1)
    let e2 = os_close(fd2)
    check("the file at the new name", str_eq(read_text("t/a/f1"), "second!"))
    check("nothing at the old name", os_open("t/a/f2") == -2)
    check("rename of nothing", os_rename("t/a/none", "t/a/x") == -2)

    check("list of a folder", str_eq(listing("t/a"), "f1/8"))
    check("list of the folder above", str_eq(listing("t"), "a/4"))
    check("rmdir of a folder with a file", os_rmdir("t/a") == -39)
    check("remove", os_remove("t/a/f1") == 0)
    check("remove twice", os_remove("t/a/f1") == -2)
    check("rmdir", os_rmdir("t/a") == 0)
    check("list after rmdir", str_eq(listing("t"), ""))

    // locks: two descriptors of one file are two holders, as with flock
    let l1 = os_create("t/lock")
    let l2 = os_open("t/lock")
    check("lock alone", os_lock(l1, OS_LOCK_ALONE | OS_LOCK_NOWAIT) == 0)
    check("a second holder waits", os_again(os_lock(l2, OS_LOCK_ALONE | OS_LOCK_NOWAIT)))
    check("unlock", os_lock(l1, OS_UNLOCK) == 0)
    check("the second holder now", os_lock(l2, OS_LOCK_ALONE | OS_LOCK_NOWAIT) == 0)
    check("shared while one holds it alone", os_again(os_lock(l1, OS_LOCK_SHARED | OS_LOCK_NOWAIT)))
    mut e = os_close(l2)
    check("the lock ends with the descriptor", os_lock(l1, OS_LOCK_SHARED | OS_LOCK_NOWAIT) == 0)
    mut e = os_close(l1)

    // more than the room of the shared memory, at once
    let big: [u8] = make([u8], 3 * 1048576 + 17)
    for i in 0..big.len { mut big[i] = (i * 7 + (i >> 11)) & 255 }
    let fb = os_create("t/big")
    check("write 3 MiB", os_write_all(fb, big) == big.len)
    mut e = os_close(fb)
    let back = os_read_file("t/big")
    let same = back.len == big.len
    let i = 0
    while same && i < big.len {
        if back[i] != big[i] { mut same = false }
        mut i = i + 1
    }
    check("read 3 MiB back", same)
    mut e = os_remove("t/big")
    mut e = os_remove("t/lock")
    check("rmdir at the end", os_rmdir("t") == 0)
}

fn key_checks()
{
    let e = web_key_drop("test")
    check("make a key", web_key_make("test") == 1)
    check("make it again", web_key_make("test") == 0)
    let a: [u8] = make([u8], 32)
    let b: [u8] = make([u8], 32)
    check("a code", web_key_mac("test", str_bytes("abc"), a) == 32)
    check("the same code again", web_key_mac("test", str_bytes("abc"), b) == 32)
    let same = true
    for i in 0..32 { if a[i] != b[i] { mut same = false } }
    check("the codes are the same", same)
    check("another text", web_key_mac("test", str_bytes("abd"), b) == 32)
    let differ = false
    for i in 0..32 { if a[i] != b[i] { mut differ = true } }
    check("another text, another code", differ)
    check("drop", web_key_drop("test") == 1)
    check("drop twice", web_key_drop("test") == 0)
    check("no code without the key", web_key_mac("test", str_bytes("abc"), a) == 0)
}

fn connection_checks()
{
    let c = web_dial(ws_url("/echo"), 5000)
    check("dial", c >= 2)
    check("send", web_send(c, str_bytes("ping")) == 4)
    let buf: [u8] = make([u8], 16)
    let n = web_recv(c, buf, 5000)
    check("recv", n == 4 && buf[0] == 'p' && buf[3] == 'g')
    check("wait says the connection", web_send(c, str_bytes("again")) == 5 && web_wait(5000) == c)
    mut n = web_recv(c, view([u8], buf.ptr, 2), 0)
    check("a part of a message", n == 2 && buf[0] == 'a')
    mut n = web_recv(c, buf, 0)
    check("the rest of it", n == 3 && buf[0] == 'a' && buf[2] == 'n')
    check("the time is over", web_recv(c, buf, 100) == WEB_AGAIN)
    web_close(c)
    check("no such connection", web_recv(c, buf, 0) == -9)
    check("refused", web_dial(ws_url("/none"), 5000) == WEB_REFUSED)
    check("not a ws address", web_dial("http://example.org/", 100) == -22)
}

fn checks()
{
    check("shared memory", web_isolated())
    // the page sent "hello worker" when it started the worker
    let got = web_wait(5000)
    check("a message of the page", got == WEB_PAGE)
    if got == WEB_PAGE {
        let m: [u8] = web_message()
        check("its bytes", str_eq(str_from(m), "hello worker"))
        free(m)
    }
    check("nothing more waits", web_wait(0) == WEB_TIME_OVER)
    let t0 = __clock_ns()
    check("nothing comes", web_wait(200) == WEB_TIME_OVER)
    check("after the time", __clock_ns() - t0 >= 190000000)
    file_checks()
    key_checks()
    connection_checks()
    let text = __str_cat(__str_fmt_int(g_checks - g_failed), __str_cat(" of ", __str_fmt_int(g_checks)))
    say(__str_cat(text, " checks passed"))
}

// --- spin and verify ---

// The bytes of version v: "v N\n", 4000 bytes that depend on N, "end N\n".
fn version(v: i64) (bytes: [u8])
{
    let head = __str_cat(__str_cat("v ", __str_fmt_int(v)), "\n")
    let tail = __str_cat(__str_cat("end ", __str_fmt_int(v)), "\n")
    let h = __str_len(head)
    let t = __str_len(tail)
    mut bytes = make([u8], h + 4000 + t)
    for i in 0..h { mut bytes[i] = __byte_load(head, i) }
    for i in 0..4000 { mut bytes[h + i] = 'a' + (i * 13 + v) % 26 }
    for i in 0..t { mut bytes[h + 4000 + i] = __byte_load(tail, i) }
}

fn spin()
{
    let e = os_mkdir("d")
    let v = 1
    let go = true
    while go {
        let bytes = version(v)
        let fd = os_create("d/tmp")
        let ok = fd >= 0 && os_write_all(fd, bytes) == bytes.len && os_sync(fd) == 0
        mut ok = os_close(fd) == 0 && ok
        mut ok = ok && os_rename("d/tmp", "d/data") == 0
        free(bytes)
        if !ok {
            say(__str_cat("FAIL: spin ", __str_fmt_int(v)))
            mut go = false
        } else {
            say(__str_cat("spin ", __str_fmt_int(v)))
        }
        mut v = v + 1
    }
}

fn verify()
{
    let got = os_read_file("d/data")
    if got.len == 0 {
        say("none")
        return
    }
    // the number of the version in its first line
    let v = 0
    let i = 2
    while i < got.len && got[i] >= '0' && got[i] <= '9' {
        mut v = v * 10 + got[i] - '0'
        mut i = i + 1
    }
    let want = version(v)
    let same = want.len == got.len
    mut i = 0
    while same && i < got.len {
        if got[i] != want[i] { mut same = false }
        mut i = i + 1
    }
    if same {
        say(__str_cat("whole ", __str_fmt_int(v)))
    } else {
        say(__str_cat(__str_cat("broken ", __str_fmt_int(v)), __str_cat(" bytes ", __str_fmt_int(got.len))))
    }
}

// --- lock and wait ---

fn lock()
{
    let fd = os_open("lockfile")
    if fd == -2 { mut fd = os_create("lockfile") }
    if os_lock(fd, OS_LOCK_ALONE | OS_LOCK_NOWAIT) == 0 {
        say("got")
    } else {
        say("busy")
        if os_lock(fd, OS_LOCK_ALONE) == 0 { say("got later") }
    }
    // holds it as long as the page is there
    while web_wait(-1) >= 0 {
        let m: [u8] = web_message()
        free(m)
    }
}

fn wait()
{
    let ms = 3000
    let text = param("ms")
    if __str_len(text) > 0 {
        mut ms = 0
        for i in 0..__str_len(text) { mut ms = ms * 10 + __byte_load(text, i) - '0' }
    }
    let c = web_dial(ws_url("/silent"), 5000)
    let buf: [u8] = make([u8], 16)
    let t0 = __clock_ns()
    let r = web_recv(c, buf, ms)
    let took = (__clock_ns() - t0) / 1000000
    say(__str_cat(__str_cat("waited ", __str_fmt_int(took)), __str_cat(" r=", __str_fmt_int(r))))
}

fn dialing()
{
    let c = web_dial_begin(ws_url("/never"))
    let first = web_dialed(c)
    say(format("dialing {c} {first}"))
    let said = 0
    let go = true
    while go {
        let got = web_wait(-1)
        if got == WEB_PAGE {
            let m: [u8] = web_message()
            if m.len == 4 && m[0] == 's' {
                mut go = false
            } else if m.len == 4 && m[0] == 'p' {
                let ok = web_post(0, m)
            }
            free(m)
        } else if got == c {
            mut said = said + 1
            let d = web_dialed(c)
        } else if got < 0 {
            mut go = false
        }
    }
    let still = web_dialed(c)
    web_close(c)
    let gone = web_dialed(c)
    // dial again: one that stands, then one that does not come about
    let e = web_dial_begin(ws_url("/echo"))
    let up = WEB_LINE_DIALED
    let tries = 0
    while up == WEB_LINE_DIALED && tries < 100 {
        let got = web_wait(5000)
        if got == WEB_PAGE {
            let m: [u8] = web_message()
            free(m)
        }
        mut up = web_dialed(e)
        mut tries = tries + 1
    }
    let echo = 0
    if up == WEB_LINE_UP && web_send(e, str_bytes("again")) == 5 {
        let buf: [u8] = make([u8], 16)
        if web_recv(e, buf, 5000) == 5 && buf[0] == 'a' { mut echo = 1 }
    }
    web_close(e)
    let n = web_dial_begin(ws_url("/none"))
    let down = WEB_LINE_DIALED
    mut tries = 0
    while down == WEB_LINE_DIALED && tries < 100 {
        let got = web_wait(5000)
        mut down = web_dialed(n)
        mut tries = tries + 1
    }
    // said once, web_wait gives it no more: only its end, for web_recv
    let after = web_wait(0)
    let buf: [u8] = make([u8], 16)
    let end = web_recv(n, buf, 0)
    web_close(n)
    say(format("dialed {still} {gone} {up} {echo} {down} {said} {after} {end}"))
}

fn main() (r: i64)
{
    let mode = param("mode")
    if str_eq(mode, "checks") {
        checks()
    } else if str_eq(mode, "spin") {
        spin()
    } else if str_eq(mode, "verify") {
        verify()
    } else if str_eq(mode, "lock") {
        lock()
    } else if str_eq(mode, "wait") {
        wait()
    } else if str_eq(mode, "journal") {
        // a rename that a page left noted, as if it was closed in the
        // middle of it: the next worker finishes it
        let e = os_mkdir("j")
        let e1 = write_text("j/new", "new")
        let e2 = write_text("j/old", "old")
        let e3 = write_text(".alang-rename", "j/new\nj/old\n")
        say("noted")
    } else if str_eq(mode, "journaled") {
        let gone = os_open(".alang-rename") == -2 && str_find(listing(""), "j/4", 0) >= 0
        say(__str_cat(__str_cat(read_text("j/old"), " "), __str_cat(read_text("j/new"), __str_cat(" ", __str_fmt_int(i64(gone))))))
    } else if str_eq(mode, "dialing") {
        dialing()
    } else if str_eq(mode, "plain") {
        // a page without cross-origin isolation: nothing waits
        let w = web_wait(0)
        let f = os_open("anything")
        let c = web_dial(ws_url("/echo"), 100)
        say(__str_cat(__str_cat(__str_cat("plain ", __str_fmt_int(w)), __str_cat(" ", __str_fmt_int(f))), __str_cat(" ", __str_fmt_int(c))))
    } else {
        say(__str_cat("no such mode: ", mode))
    }
    mut r = 0
}
