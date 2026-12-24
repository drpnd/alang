// The notification service extension of the test ios_wake.al: a program
// without a screen (AlangCore of ios/AlangKit only), which
// ios/app/NotificationService.swift calls with the JSON of a remote
// notification.  On a thread of its own it asks the test's server (the
// port is in the push) with a socket of lib/net.al, makes a key and a
// shared secret with lib/secure.al, and answers with the text that shows;
// its lines go into wake.log of the app group that it shares with the
// app, with the memory it takes.

import "lib/buf.al"
import "lib/ios.al"
import "lib/json.al"
import "lib/net.al"
import "lib/os.al"
import "lib/secure.al"
import "lib/str.al"

let g_log: string = ""
let g_port: i64 = 0

// A line at the end of the log, and on the standard output (which the
// test's host of the extension shows).
fn log(line: string)
{
    println(line)
    if str_len(g_log) == 0 { return }
    let fd: i64 = os_open_rw(g_log)
    if fd < 0 { mut fd = os_create(g_log) }
    if fd < 0 { return }
    let e: i64 = os_seek_end(fd, 0)
    let n: i64 = os_write_str(fd, __str_cat(line, "\n"))
    mut e = os_close(fd)
}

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

// Two keys of X25519 agree on their secret.
fn keys_agree() (r: bool)
{
    let a: [u8] = make([u8], 32)
    let b: [u8] = make([u8], 32)
    let pa: [u8] = make([u8], 32)
    let pb: [u8] = make([u8], 32)
    let s1: [u8] = make([u8], 32)
    let s2: [u8] = make([u8], 32)
    let nine: [u8] = make([u8], 32)
    mut nine[0] = 9
    __random(a.ptr, 32)
    __random(b.ptr, 32)
    let k: i64 = x25519(pa, a, nine) + x25519(pb, b, nine)
    mut k = k + x25519(s1, a, pb) + x25519(s2, b, pa)
    let diff: i64 = 0
    for i in 0..32 {
        mut diff = diff | (s1[i] ^ s2[i])
    }
    // a test may look at what the keys made
    mut r = public(k) == 4 && public(diff) == 0
    free(a)
    free(b)
    free(pa)
    free(pb)
    free(s1)
    free(s2)
    free(nine)
}

fn work(n: i64) (r: i64)
{
    let answer: string = ask(g_port, "service\n")
    log(__str_cat("service answer ", answer))
    log(__str_cat("service keys ", str_of_int(i64(keys_agree()))))
    log(__str_cat("service memory ", ios_info("memory")))
    log(__str_cat("service available ", ios_info("available")))
    let b = make(Buf)
    buf_init(b, 256)
    buf_add(b, str_bytes("{\"title\":\"Wake\",\"body\":"))
    json_put_cstr(b, __str_cat("from the extension: ", answer))
    buf_add(b, str_bytes("}"))
    let ok: bool = ios_reply(n, buf_view(b))
    buf_free(b)
    free(b)
    log(__str_cat("service reply ", str_of_int(i64(ok))))
    mut r = 0
}

fn main() (r: i64)
{
    let group: string = ios_folder("group.org.alang.waketest")
    if str_len(group) > 0 {
        mut g_log = __str_cat(group, "/wake.log")
    }
    log(__str_cat("service main ", ios_info("kind")))
    ios_on_app("notification", |n| {
        let m: [u8] = ios_message()
        let tape: [i64] = make([i64], json_tape_words(m.len))
        if json_parse(m, tape) > 0 {
            let p: i64 = json_member(m, tape, 0, "port")
            if p >= 0 { mut g_port = json_int(m, tape, p) }
        }
        free(tape)
        log(__str_cat("service push ", str_of_int(i64(g_port > 0))))
        if !ios_thread(work, n) {
            let ok: bool = ios_done(n, 2)
        }
    })
    mut r = 0
}
