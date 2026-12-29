// A test of the life of an iOS app (lib/ios.al, AlangKit) in the
// simulator: an app that the system starts in the background for a remote
// notification, its events, and its notification service extension
// (ios_wake_service.al).  selfhost/tests/run_ios_tests.sh builds it with
// ios/alang-xcode.py (the keys of ios_wake.plist, the entitlements of
// ios_wake.entitlements) and drives it with xcrun simctl:
//
//   - launch it and put it behind another app: its events;
//   - terminate it and send it a push with content-available: iOS starts
//     it in the background, main runs, and the push is handled on a
//     thread with a socket of lib/net.al to the test's server, whose port
//     is in the push;
//   - send a push with mutable-content: the extension's lines;
//   - hand it addresses of its scheme alangwake from another app
//     (ios_open.al), while it runs and to start it; alangwake://test-open
//     has it open an address of a scheme that no app has, one of the web
//     that no app takes, and one of its own (ios_open_app).
//
// Each line of what happened goes into wake.log of the app group
// group.org.alang.waketest, which the extension writes too; the script
// reads it there.

import "lib/ios.al"
import "lib/json.al"
import "lib/net.al"
import "lib/os.al"
import "lib/sha256.al"
import "lib/str.al"

let g_log: string = ""

// A line at the end of the log.
fn log(line: string)
{
    if str_len(g_log) == 0 { return }
    let fd: i64 = os_open_rw(g_log)
    if fd < 0 { mut fd = os_create(g_log) }
    if fd < 0 { return }
    let e: i64 = os_seek_end(fd, 0)
    let n: i64 = os_write_str(fd, __str_cat(line, "\n"))
    mut e = os_close(fd)
}

// The member port of the JSON of the push, or 0.
fn json_port(s: [u8]) (r: i64)
{
    mut r = 0
    let tape: [i64] = make([i64], json_tape_words(s.len))
    if json_parse(s, tape) > 0 {
        let m: i64 = json_member(s, tape, 0, "port")
        if m >= 0 { mut r = json_int(s, tape, m) }
    }
    free(tape)
}

// "wake" to the server at 127.0.0.1:port and its answer: a line of text,
// "" when none came within 3 seconds.
fn ask(port: i64, what: string) (r: string)
{
    mut r = ""
    let a: *NetIp = make(NetIp)
    net_ip_parse(str_bytes("127.0.0.1"), a)
    let fd: i64 = net_connect(a, port)
    free(a)
    if fd < 0 { return }
    if net_wait(fd, 4, 3000) && net_connected(fd) == 0 {
        let k: i64 = net_send(fd, what + 0, str_len(what))
        let buf: [u8] = make([u8], 256)
        if net_wait(fd, 1, 3000) {
            let n: i64 = net_recv(fd, buf.ptr, 255)
            if n > 0 {
                while n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r') { mut n = n - 1 }
                mut r = str_from(buf[0..n])
            }
        }
        free(buf)
    }
    net_close(fd)
}

let g_push_port: i64 = 0
let g_group: string = ""

// The work of a push or a fetch, on a thread of its own: an answer of the
// server at the port of the push, or of the file port in the app group
// (a fetch has no push).
fn push_work(n: i64) (r: i64)
{
    let port: i64 = g_push_port
    if port == 0 {
        let b: [u8] = os_read_file(__str_cat(g_group, "/port"))
        for i in 0..b.len {
            if b[i] >= '0' && b[i] <= '9' { mut port = port * 10 + b[i] - '0' }
        }
    }
    let answer: string = ask(port, "wake\n")
    log(__str_cat("work answer ", answer))
    let result: i64 = 2
    if str_len(answer) > 0 { mut result = 0 }
    let ok: bool = ios_done(n, result)
    log(__str_cat("work done ", str_of_int(i64(ok))))
    // the work ended once
    log(__str_cat("work done again ", str_of_int(i64(ios_done(n, 0)))))
    mut r = 0
}

// ios_open_app for a scheme that no app has, an address of the web that
// no app takes (Safari must not open it), and one of this app.
fn open_apps()
{
    ios_open_app("alangnobody://x/#y", |ok| {
        log(__str_cat("open nobody ", str_of_int(ok)))
        ios_open_app("https://example.invalid/wallet#z", |web| {
            log(__str_cat("open web ", str_of_int(web)))
            ios_open_app("alangwake://self/#me", |own| log(__str_cat("open self ", str_of_int(own))))
        })
    })
}

fn event(name: string)
{
    ios_on_app(name, |x| log(__str_cat(__str_cat("event ", name), __str_cat(" ", str_of_int(x)))))
}

fn main() (r: i64)
{
    let group: string = ios_folder("group.org.alang.waketest")
    mut g_group = group
    if str_len(group) > 0 {
        mut g_log = __str_cat(group, "/wake.log")
    } else {
        mut g_log = __str_cat(ios_folder("documents"), "/wake.log")
    }
    log(__str_cat("main ", ios_info("kind")))
    log(__str_cat("group ", str_of_int(i64(str_len(group) > 0))))
    log(__str_cat("bundle ", ios_info("bundle")))
    log(__str_cat("network before ", str_of_int(ios_network())))
    event("active")
    event("inactive")
    event("background")
    event("foreground")
    ios_on_app("network", |kind| log(__str_cat("network ", str_of_int(i64(kind > 0)))))
    ios_on_app("push", |n| {
        let m: [u8] = ios_message()
        mut g_push_port = json_port(m)
        log(__str_cat("push port ", str_of_int(i64(g_push_port > 0))))
        if !ios_thread(push_work, n) {
            log("push no thread")
            let ok: bool = ios_done(n, 2)
        }
    })
    ios_on_app("fetch", |n| {
        log("fetch")
        if !ios_thread(push_work, n) {
            log("fetch no thread")
            let ok: bool = ios_done(n, 2)
        }
    })
    ios_on_app("token", |ok| log(__str_cat("token ", str_of_int(ok))))
    ios_on_app("url", |x| {
        let m: [u8] = ios_message()
        let address: string = str_from(m)
        if str_starts(address, "alangwake://long/") {
            // a long one (ios_open.al --long N): its length and SHA-256
            let hex: [u8] = make([u8], 64)
            let e: i64 = sha256_hex(m, hex)
            log(__str_cat(__str_cat("url long ", str_of_int(m.len)), __str_cat(" ", str_from(hex))))
            free(hex)
        } else {
            log(__str_cat("url ", address))
        }
        if str_eq(address, "alangwake://test-open") { open_apps() }
    })
    // a task of the Info.plist, and one that is not there
    log(__str_cat("task ", str_of_int(i64(ios_task("org.alang.waketest.refresh", |n| {
        log("task ran")
        let ok: bool = ios_done(n, 1)
    })))))
    log(__str_cat("task not listed ", str_of_int(i64(ios_task("org.alang.waketest.other", |n| log("no"))))))
    // the simulator takes no background tasks
    log(__str_cat("task scheduled ", str_of_int(i64(ios_task_schedule("org.alang.waketest.refresh", 900, false)))))
    // after main the app has finished starting: too late for a task
    ios_after(0, |t| {
        log(__str_cat("task late ", str_of_int(i64(ios_task("org.alang.waketest.refresh", |n| log("no"))))))
    })
    ios_push_register()
    ios_notify_allow(true, |ok| log(__str_cat("notify allowed ", str_of_int(ok))))
    let screen: i64 = ios_root()
    let text: i64 = ios_new("text")
    ios_set_text(text, "Wake")
    ios_add(screen, text)
    log("main end")
    mut r = 0
}
