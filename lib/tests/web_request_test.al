// The requests of lib/web.al and web/page.js without a browser:
// web_request_check.js runs this module in deno with page.js and the
// server of net_serve.js at the address in the first argument.  A POST with headers
// and a body, a GET of bytes, a DELETE without an answer body, a page
// that is not there, a server that is not there, and web_fetch.

import "lib/web.al"
import "lib/buf.al"
import "lib/str.al"

let g_checks: i64 = 0
let g_failed: i64 = 0
let g_left: i64 = 6
let g_base: string = ""

fn check(name: string, ok: bool)
{
    mut g_checks = g_checks + 1
    if !ok {
        mut g_failed = g_failed + 1
        print("FAIL: ")
        println(name)
    }
}

// One of the requests has its answer: the last one prints the result.
fn done()
{
    mut g_left = g_left - 1
    if g_left == 0 {
        print(g_checks - g_failed)
        print(" of ")
        print(g_checks)
        println(" checks of web_request passed")
    }
}

// The address of the server with path behind it.
fn at(path: string) (r: string)
{
    let b = make(Buf)
    buf_init(b, 128)
    buf_str(b, g_base)
    buf_str(b, path)
    mut r = str_from(buf_view(b))
    buf_free(b)
    free(b)
}

fn main(args: [string]) (r: i64)
{
    mut g_base = args[1]
    let none: [u8] = make([u8], 1)
    web_request("POST", at("/echo"), "X-Token: abc\nContent-Type: text/plain", str_bytes("hello, server"), |status| {
        check("POST: the status", status == 201)
        check("POST: the text", str_eq(web_answer(), "HELLO, SERVER"))
        check("POST: a header of the answer", str_eq(web_answer_header("x-got"), "POST abc text/plain"))
        check("POST: no such header", str_eq(web_answer_header("x-none"), ""))
        let d: [u8] = web_answer_data()
        check("POST: the bytes", d.len == 13 && d[0] == 'H' && d[12] == 'R')
        free(d)
        done()
    })
    web_request("GET", at("/bytes"), "", none[0..0], |status| {
        check("GET: the status", status == 200)
        let d: [u8] = web_answer_data()
        let bad: i64 = 0
        for i in 0..d.len {
            if d[i] != i % 256 { mut bad = bad + 1 }
        }
        check("GET: 1000 bytes of every value", d.len == 1000 && bad == 0)
        check("GET: its type", str_eq(web_answer_header("Content-Type"), "application/octet-stream"))
        free(d)
        done()
    })
    web_request("DELETE", at("/item/7"), "", none[0..0], |status| {
        check("DELETE: the status", status == 204)
        check("DELETE: no text", str_eq(web_answer(), ""))
        check("DELETE: what the server saw", str_eq(web_answer_header("x-got"), "DELETE /item/7"))
        done()
    })
    web_request("PUT", at("/missing"), "", str_bytes("x"), |status| {
        check("a path that is not there", status == 404)
        check("... and its text", str_eq(web_answer(), "no"))
        done()
    })
    // nothing listens at port 9 of this machine
    web_request("POST", "http://127.0.0.1:9/", "", str_bytes("x"), |status| {
        check("no server: status 0", status == 0)
        check("no server: no text", str_eq(web_answer(), ""))
        done()
    })
    // deno has no page: its address is "" there (a browser gives it)
    check("the address of the page", str_eq(web_url(), ""))
    web_fetch(at("/bytes"), |status| {
        check("web_fetch as before", status == 200)
        done()
    })
    mut r = 0
}
