// A test of lib/web.al and web/page.js in a browser.  web_test.html runs
// it; the page lists what went wrong, or says that all is well.
//
//   bash lib/tests/web_test.sh OUT
//   python3 -m http.server -d OUT       (then open http://localhost:8000)

import "lib/web.al"

let g_list: i64 = 0
let g_checks: i64 = 0
let g_failed: i64 = 0
let g_waiting: i64 = 0

// the page under test calls this to make an event
extern fn test_event(e: i64, name: string, key: string, x: f64, y: f64, buttons: i64)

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

    web_remove(box)
    check("removed", web_find("#box") == 0)
    mut r = 0
}
