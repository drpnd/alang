// The page of the test of lib/web_worker.al (web_worker_check.js): it
// starts web_worker_test.wasm in a worker, sends it "hello worker", and
// shows what the worker says, each in a line of the list #said and the
// last one in #last, and its state in #state when it has ended.  #ticks
// counts a timer of the page every 50 ms, so that the test sees that the
// page goes on while the worker waits.  A click on #ping posts "ping" to
// the worker, which the worker of ?mode=dialing posts back: #took says
// "N MS", how many came back and how long the last one took; #stop
// posts "stop".

import "lib/web.al"
import "lib/str.al"

let g_said: i64 = 0
let g_last: i64 = 0
let g_ticks: i64 = 0
let g_count: i64 = 0
let g_worker: i64 = 0
let g_sent: i64 = 0
let g_pongs: i64 = 0

fn heard(w: i64)
{
    let status = web_worker_status(w)
    if status != -1 {
        web_set_text(web_find("#state"), __str_cat("ended ", __str_fmt_int(status)))
        return
    }
    let m: [u8] = web_message()
    let text = str_from(m)
    free(m)
    if str_eq(text, "ping") {
        mut g_pongs = g_pongs + 1
        let took = (__clock_ns() - g_sent) / 1000000
        web_set_text(web_find("#took"), format("{g_pongs} {took}"))
        return
    }
    let li = web_new("li")
    web_set_text(li, text)
    web_add(g_said, li)
    web_set_text(g_last, text)
}

fn tick(t: i64)
{
    mut g_count = g_count + 1
    web_set_text(g_ticks, __str_fmt_int(g_count))
}

fn main() (r: i64)
{
    mut g_said = web_find("#said")
    mut g_last = web_find("#last")
    mut g_ticks = web_find("#ticks")
    let isolated = "no"
    if web_isolated() { mut isolated = "yes" }
    web_set_text(web_find("#isolated"), isolated)
    let w = web_worker("web_worker_test.wasm", heard)
    mut g_worker = w
    web_on(web_find("#ping"), "click", |e| {
        mut g_sent = __clock_ns()
        let ok = web_post(g_worker, str_bytes("ping"))
    })
    web_on(web_find("#stop"), "click", |e| { let ok = web_post(g_worker, str_bytes("stop")) })
    if w == 0 {
        web_set_text(web_find("#state"), "no worker")
    } else {
        let ok = web_post(w, str_bytes("hello worker"))
    }
    let every = web_every(50, tick)
    mut r = 0
}
