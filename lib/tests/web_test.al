// A test of lib/web.al and web/page.js in a browser.  web_test.html runs
// it; the page lists what went wrong, or says that all is well.
//
//   bash lib/tests/web_test.sh OUT
//   deno run -A lib/tests/web_serve.js OUT    (then open http://127.0.0.1:8000)

import "lib/web.al"

let g_list: i64 = 0
let g_checks: i64 = 0
let g_failed: i64 = 0
let g_waiting: i64 = 0

// the page under test calls this to make an event
extern fn test_event(e: i64, name: string, key: string, x: f64, y: f64, buttons: i64)
// and gives the address of the WebSocket that echoes (web_serve.js)
extern fn test_ws_url() (r: string)

fn say(text: string)
{
    let p: i64 = web_new("li")
    web_set_text(p, text)
    web_add(g_list, p)
}

fn check(name: string, ok: bool)
{
    mut g_checks = g_checks + 1
    if !ok {
        mut g_failed = g_failed + 1
        say(__str_cat("FAIL: ", name))
    }
}

fn same(a: string, b: string) (r: bool)
{
    mut r = __str_eq(a, b) == 1
}

fn finish()
{
    if g_waiting == 0 {
        let end: i64 = web_find("#end")
        let text: string = __str_cat(__str_fmt_int(g_checks - g_failed), __str_cat(" of ", __str_fmt_int(g_checks)))
        web_set_text(end, __str_cat(text, " checks passed"))
    }
}

fn later_done()
{
    mut g_waiting = g_waiting - 1
    finish()
}

let g_hits: i64 = 0

fn plain_handler(e: i64)
{
    mut g_hits = g_hits + 100
}

fn nothing(x: i64)
{
}

let g_echoed: i64 = 0

fn main() (r: i64)
{
    let body: i64 = web_find("main")
    mut g_list = web_find("#log")

    // elements
    check("find gives 0 for nothing", web_find("#none") == 0)
    check("find gives the same number", web_find("#log") == g_list)
    let box: i64 = web_new("div")
    web_set(box, "id", "box")
    check("not in the page yet", web_find("#box") == 0)
    web_add(body, box)
    check("in the page now", web_find("#box") == box)
    web_set_text(box, "a <b>bold</b> café 漢")
    check("text is not HTML", web_find("#box b") == 0)
    check("text comes back", same(web_text(box), "a <b>bold</b> café 漢"))
    check("attribute", same(web_get(box, "id"), "box"))
    check("no attribute", same(web_get(box, "title"), ""))
    web_set(box, "title", "t")
    web_unset(box, "title")
    check("attribute gone", same(web_get(box, "title"), ""))
    web_class(box, "red", true)
    web_class(box, "blue", true)
    web_class(box, "blue", false)
    check("classes", same(web_get(box, "class"), "red"))
    web_style(box, "color", "rgb(1, 2, 3)")
    check("style", same(web_get(box, "style"), "color: rgb(1, 2, 3);"))
    let a: i64 = web_new("i")
    web_set(a, "id", "inner")
    web_set_text(box, "")
    web_add(box, a)
    check("inside", web_find("#box #inner") == a)
    web_clear(box)
    check("cleared", web_find("#inner") == 0)

    // forms
    let field: i64 = web_new("input")
    web_add(box, field)
    web_set_value(field, "written")
    check("value", same(web_value(field), "written"))
    let tick: i64 = web_new("input")
    web_set(tick, "type", "checkbox")
    web_add(box, tick)
    check("unchecked", same(web_value(tick), ""))
    web_set_value(tick, "1")
    check("checked", same(web_value(tick), "1"))

    // events
    let sum: i64 = 0
    let canvas: i64 = web_new("canvas")
    web_canvas(canvas, 200, 100)
    web_style(canvas, "width", "400px")
    web_style(canvas, "height", "200px")
    web_add(box, canvas)
    web_on(canvas, "ping", plain_handler)
    web_on(canvas, "ping", |e| {
        // a variable of the closure keeps its value from call to call
        mut sum = sum + 1
        mut g_hits = g_hits + sum
        check("the handler gets its element", e == canvas)
        check("key", same(web_key(), "Enter"))
        check("x in the pixels of the canvas", web_x() == 50.0)
        check("y in the pixels of the canvas", web_y() == 25.0)
        check("buttons", web_buttons() == 3)
    })
    test_event(canvas, "ping", "Enter", 100.0, 50.0, 3)
    test_event(canvas, "ping", "Enter", 100.0, 50.0, 3)
    check("both handlers ran twice", g_hits == 203)
    check("no event outside a handler", same(web_key(), ""))

    // drawing
    web_canvas(canvas, 2, 2)
    let picture: [u8] = make([u8], 16)
    for i in 0..16 {
        mut picture[i] = 255
    }
    web_pixels(canvas, picture)
    web_fill_rect(canvas, 0.0, 0.0, 1.0, 1.0, "#000")
    web_fill_circle(canvas, 1.0, 1.0, 0.1, "red")
    web_line(canvas, 0.0, 0.0, 2.0, 2.0, 0.1, "blue")
    web_draw_text(canvas, "x", 0.0, 1.0, "4px serif", "green")

    // data
    check("nothing kept", same(web_load("web_test_none"), ""))
    check("save", web_save("web_test", "kept ä"))
    check("load", same(web_load("web_test"), "kept ä"))

    // later
    mut g_waiting = 5
    let stopped: i64 = web_after(1, |t| check("a stopped timer runs", false))
    web_stop(stopped)
    let soon: i64 = web_after(5, |t| {
        check("the time goes on", t >= 5)
        later_done()
    })
    let times: i64 = 0
    let timer: i64 = 0
    mut timer = web_every(2, |t| {
        mut times = times + 1
        if times == 3 {
            later_done()
        }
    })
    let frame: i64 = web_frame(|t| later_done())
    web_fetch("hello.txt", |status| {
        check("fetch", status == 200)
        check("answer", same(web_answer(), "hello from the server\n"))
        later_done()
    })
    web_fetch("none.txt", |status| {
        check("fetch of nothing", status == 404)
        later_done()
    })

    // random bytes and the time of day of the browser
    let ra: [u8] = make([u8], 64)
    let rb: [u8] = make([u8], 64)
    check("random bytes", __random(ra.ptr, 64) + __random(rb.ptr, 64) == 0)
    let same_bytes: i64 = 0
    for i in 0..64 {
        if ra[i] == rb[i] { mut same_bytes = same_bytes + 1 }
    }
    check("random bytes differ", same_bytes < 8)
    check("the time of day", __time_ns() > 1790000000000000000)

    // bytes that the browser keeps: kept, found, dropped, not found
    let bytes: [u8] = make([u8], 4)
    mut bytes[0] = 1
    mut bytes[3] = 250
    mut g_waiting = g_waiting + 1
    web_keep("web_test_bytes", bytes, |ok| {
        check("keep", ok == 1)
        web_kept("web_test_bytes", |n| {
            let d: [u8] = web_data()
            check("kept", n == 4 && d.len == 4 && d[0] == 1 && d[1] == 0 && d[3] == 250)
            free(d)
            web_drop("web_test_bytes", |gone| {
                check("drop", gone == 1)
                web_kept("web_test_bytes", |none| {
                    check("nothing kept after drop", none == 0 - 1)
                    later_done()
                })
            })
        })
    })
    mut g_waiting = g_waiting + 1
    web_persist(|yes| {
        check("persist answers", yes == 0 || yes == 1)
        later_done()
    })

    // WebSocket: a message to the echo and back, then the close
    let message: [u8] = make([u8], 3)
    mut message[0] = 7
    mut message[2] = 255
    mut g_waiting = g_waiting + 2
    let ws: i64 = web_ws(test_ws_url(), |c| {
        check("send", web_ws_send(c, message))
    }, |c| {
        let m: [u8] = web_message()
        check("echo", m.len == 3 && m[0] == 7 && m[1] == 0 && m[2] == 255)
        mut g_echoed = g_echoed + 1
        web_ws_close(c)
    }, |c| {
        check("closed after the echo", g_echoed == 1)
        check("no send after the close", !web_ws_send(c, message))
        later_done()
    })
    check("a connection has a number", ws > 0)
    let nowhere: i64 = web_ws("ws://127.0.0.1:1/none", |c| check("opened nowhere", false), nothing, |c| later_done())

    web_remove(box)
    check("removed", web_find("#box") == 0)
    mut r = 0
}
