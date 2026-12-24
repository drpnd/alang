// The parts of lib/graph.al that join edges, make windows and know time
// (graph_joins_check.py runs it):
//
//   graph_joins_test joins N      zip, window, combine_latest and join
//   graph_joins_test time         ticks, timeout, debounce and window_ms
//   graph_joins_test lines PATH   source on an edge of strings
//   graph_joins_test udp PORT     source("udp:PORT") to stdout
//   graph_joins_test send PORT    sink("udp:PORT") of 0, 7 and 14
//   graph_joins_test listen PORT  source("listen:PORT") with spawn
//
// Each line it prints is NAME VALUE.

import "lib/str.al"

struct P { x: i64, y: i64 }

coro numbers(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}

fn pair(a: i64, b: i64) (r: i64) { mut r = a * 1000 + b }
fn point(a: i64, b: i64) (r: P) { mut r = P { x: a, y: b } }
fn swap(p: P, k: i64) (r: P) { mut r = P { x: p.y + k, y: p.x } }
fn sum(xs: [i64]) (r: i64) {
    mut r = 0
    for v in xs { mut r = r + v }
    free(xs)
}
fn psum(xs: [P]) (r: i64) {
    mut r = 0
    for p in xs { mut r = r + p.x * 10 + p.y }
    free(xs)
}
fn fsum(xs: [f32]) (r: f64) {
    mut r = 0.0
    for v in xs { mut r = r + f64(v) }
    free(xs)
}
fn third(v: i64) (r: i64) { mut r = v % 3 }

fn say(name: string, v: i64) (r: i64) {
    println(str_cat(str_cat(name, " "), str_of_int(v)))
    mut r = 0
}
fn zipped(v: i64) { let e: i64 = say("zip", v) }
fn zipped_p(p: P) { let e: i64 = say("zip_p", p.x * 1000 + p.y) }
fn windowed(v: i64) { let e: i64 = say("window", v) }
fn windowed_p(v: i64) { let e: i64 = say("window_p", v) }
fn windowed_f(v: f64) { let e: i64 = say("window_f", i64(v * 2.0)) }
fn combined(v: i64) { let e: i64 = say("combine", v) }
fn combined_p(p: P) { let e: i64 = say("combine_p", p.x * 1000 + p.y) }
fn joined(v: i64) { let e: i64 = say("join", v) }
fn joined_p(v: i64) { let e: i64 = say("join_p", v) }

fn half(v: i64) (r: f32) { mut r = f32(v) * 0.5 }
fn later(t: i64, v: i64) (r: i64) { mut r = v }
fn later_p(t: i64, v: i64) (r: P) { mut r = P { x: v, y: v * 2 } }

graph joins(n: i64) {
    // zip: as many as the shorter edge
    a1 = chan<i64>(4)
    b1 = chan<i64>(4)
    numbers(n) |> a1
    numbers(n + 3) |> map(|v| v * 2) |> b1
    (a1, b1) |> zip(pair) |> zipped
    // zip of structs
    a2 = chan<i64>(4)
    b2 = chan<P>(4)
    numbers(n) |> a2
    numbers(n) |> map(|v| (r: P) { mut r = P { x: v, y: 1 } }) |> b2
    (a2, b2) |> zip(|k, p| swap(p, k)) |> zipped_p
    // windows of numbers, structs and floats
    numbers(n) |> window(4) |> sum |> windowed
    numbers(n) |> map(|v| (r: P) { mut r = P { x: v, y: 3 } }) |> window(3) |> psum |> windowed_p
    numbers(n) |> map(half) |> window(5) |> fsum |> windowed_f
    // combine_latest and join: the second edge comes later, after the
    // first has ended
    a3 = chan<i64>(64)
    b3 = chan<i64>(1)
    t3 = chan<i64>(1)
    b3x = chan<i64>(1)
    numbers(n) |> a3
    ticks(30) |> t3
    numbers(4) |> b3x
    (t3, b3x) |> zip(later) |> b3
    (a3, b3) |> combine_latest(pair) |> combined
    a4 = chan<P>(64)
    b4 = chan<P>(1)
    t4 = chan<i64>(1)
    b4x = chan<i64>(1)
    numbers(n) |> map(|v| (r: P) { mut r = P { x: v, y: 0 } }) |> a4
    ticks(30) |> t4
    numbers(3) |> b4x
    (t4, b4x) |> zip(later_p) |> b4
    (a4, b4) |> combine_latest(|p, q| (r: P) { mut r = P { x: p.x, y: q.y } }) |> combined_p
    a5 = chan<i64>(64)
    b5 = chan<i64>(1)
    t5 = chan<i64>(1)
    b5x = chan<i64>(1)
    numbers(n) |> a5
    ticks(30) |> t5
    numbers(6) |> b5x
    (t5, b5x) |> zip(later) |> b5
    (a5, b5) |> join(third, |v| v % 3, 1000, pair) |> joined
    a6 = chan<P>(64)
    b6 = chan<i64>(1)
    t6 = chan<i64>(1)
    b6x = chan<i64>(1)
    numbers(n) |> map(|v| (r: P) { mut r = P { x: v, y: v % 2 } }) |> a6
    ticks(30) |> t6
    numbers(2) |> b6x
    (t6, b6x) |> zip(later) |> b6
    (a6, b6) |> join(|p| p.y, |k| k, 2, |p, k| p.x * 10 + k) |> joined_p
}

// What comes at 20 ms: 0, 1, 2, then 8 and 9 after a pause.
graph paced() (out: stream<i64>) {
    t = chan<i64>(1)
    c = chan<i64>(1)
    ticks(20) |> t
    numbers(10) |> c
    (t, c) |> zip(later) |> filter(|v| v < 3 || v > 7) |> out
}

fn ticked(v: i64) { let e: i64 = say("ticks", v) }
fn quiet(v: i64) { let e: i64 = say("timeout", v) }
fn bounced(v: i64) { let e: i64 = say("debounce", v) }
fn counted(xs: [i64]) {
    let e: i64 = say("window_ms", xs.len * 1000 + sum(xs))
}

graph time(k: i64) {
    t = chan<i64>(1)
    c = chan<i64>(1)
    ticks(10) |> t
    numbers(5) |> c
    (t, c) |> zip(|k, v| k * 10 + v) |> ticked
    paced |> timeout(50, 0 - 1) |> quiet
    paced |> debounce(50) |> bounced
    paced |> window_ms(100) |> counted
}

fn length(s: string) {
    let e: i64 = say("line", str_len(s))
    str_free(s)
}
fn got(v: i64) { let e: i64 = say("udp", v) }

graph lines(path: string) {
    source(path) |> length
}

graph udp(place: string) {
    source(place) |> got
}

graph send(place: string) {
    numbers(3) |> map(|v| v * 7) |> sink(place)
}

coro serve(fd: i64) {
    let e: i64 = io_wait_write(fd)
    mut e = __os_write(fd, "hello\n", 6)
    mut e = __os_close(fd)
}

graph listen(place: string) {
    source(place) |> spawn serve
}

fn number(s: string) (r: i64) {
    mut r = 0
    for i in 0..str_len(s) { mut r = r * 10 + str_at(s, i) - '0' }
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len >= 2 {
        let mode: string = args[1]
        let at: string = "0"
        if args.len >= 3 { mut at = args[2] }
        if str_eq(mode, "joins") { mut r = joins(number(at)) }
        if str_eq(mode, "time") { mut r = time(0) }
        if str_eq(mode, "lines") { mut r = lines(str_cat("file:", at)) }
        if str_eq(mode, "udp") { mut r = udp(str_cat("udp:", at)) }
        if str_eq(mode, "send") { mut r = send(str_cat("udp:", at)) }
        if str_eq(mode, "listen") { mut r = listen(str_cat("listen:", at)) }
    }
}
