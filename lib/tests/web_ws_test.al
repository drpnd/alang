// The WebSocket client of lib/web.al and web/page.js without a browser:
// web_ws_check.js runs this module in deno with page.js and an echo server
// at the address in the first argument.  Three messages (0, 1 and 70000
// bytes) go there and come back, then the connection closes.  The data
// that a browser keeps cannot be kept in deno: web_keep, web_kept and
// web_persist still answer, with 0, -1 and 0.

import "lib/web.al"

let g_checks: i64 = 0
let g_failed: i64 = 0
let g_got: i64 = 0
let g_message: [u8]

fn check(name: string, ok: bool)
{
    mut g_checks = g_checks + 1
    if !ok {
        mut g_failed = g_failed + 1
        print("FAIL: ")
        println(name)
    }
}

fn opened(ws: i64)
{
    check("send 0 bytes", web_ws_send(ws, g_message[0..0]))
    check("send 1 byte", web_ws_send(ws, g_message[0..1]))
    check("send 70000 bytes", web_ws_send(ws, g_message))
}

fn got(ws: i64)
{
    let m: [u8] = web_message()
    let want: i64 = 0
    if g_got == 1 { mut want = 1 }
    if g_got == 2 { mut want = 70000 }
    check("the length of an echo", m.len == want)
    let bad: i64 = 0
    for i in 0..m.len {
        if m[i] != g_message[i] { mut bad = bad + 1 }
    }
    check("the bytes of an echo", bad == 0)
    if m.len > 0 { free(m) }
    mut g_got = g_got + 1
    if g_got == 3 { web_ws_close(ws) }
}

fn closed(ws: i64)
{
    check("three echoes before the close", g_got == 3)
    check("no send after the close", !web_ws_send(ws, g_message))
    web_keep("x", g_message[0..4], |ok| {
        check("keep answers", ok == 0 || ok == 1)
        web_kept("nothing here", |n| {
            check("nothing kept", n == 0 - 1)
            web_persist(|yes| {
                check("persist answers", yes == 0 || yes == 1)
                print(g_checks - g_failed)
                print(" of ")
                print(g_checks)
                println(" checks of web_ws passed")
            })
        })
    })
}

fn main(argc: i64, argv: i64) (r: i64)
{
    let url: string = __mem_load(argv + 8)
    mut g_message = make([u8], 70000)
    for i in 0..70000 {
        mut g_message[i] = (i * 7 + i / 300) % 256
    }
    let ws: i64 = web_ws(url, opened, got, closed)
    check("a number", ws > 0)
    mut r = 0
}
