// What a failure in a node does, and functions that give a Result to two
// edges (graph_fail_check.py runs it):
//
//   graph_fail_test skip N      fail: skip on a function and on map
//   graph_fail_test edge N      fail: EDGE: the texts of the failures
//   graph_fail_test restart N   fail: restart(K, MS) of a coroutine, which
//                               stops the graph after K failures
//   graph_fail_test stop N      a failure in a node without fail: in a
//                               graph whose other nodes have it
//   graph_fail_test result N    a function that gives a Result
//   graph_fail_test plain N     no fail: anywhere, an index out of range
//
// Each line it prints is NAME VALUE, or the text of a failure.

import "lib/str.al"

struct P { x: i64, y: i64 }

coro numbers(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}

fn say(name: string, v: i64) (r: i64) {
    println(str_cat(str_cat(name, " "), str_of_int(v)))
    mut r = 0
}

// fails for v % 5 of 3 and 4
fn pick(v: i64) (r: i64) {
    let xs: [i64] = [1, 2, 3]
    mut r = xs[v % 5] * 10 + v * 1000
}
fn picked(v: i64) { let e: i64 = say("pick", v) }
fn mapped(v: i64) { let e: i64 = say("map", v) }
fn failure(s: string) {
    println(s)
    str_free(s)
}

graph skip(n: i64) {
    numbers(n) |> pick[fail: skip] |> picked
    numbers(n) |> map[2, fail: skip](|v| (r: i64) { mut r = 1000 / (v % 3) + v * 10000 }) |> mapped
}

graph edge(n: i64) {
    errs = chan<string>(4)
    numbers(n) |> map[fail: errs](|v| (r: i64) { mut r = 100 / (v % 4) }) |> mapped
    errs |> failure
}

// fails on every value v % 4 of 3, after it has sent v
coro risky(from: stream<i64>) (r: stream<i64>) {
    for v in from {
        yield v
        if v % 4 == 3 { let e: i64 = graph_fail(str_cat("no ", str_of_int(v))) }
    }
}
fn kept(v: i64) { let e: i64 = say("risky", v) }

graph restart(n: i64) {
    numbers(n) |> risky[fail: restart(3, 60000)] |> kept
}

coro plain(from: stream<i64>) (r: stream<i64>) {
    for v in from {
        let xs: [i64] = [1, 2, 3]
        yield xs[v]
    }
}
fn plained(v: i64) { let e: i64 = say("plain", v) }

graph stop(n: i64) {
    numbers(n) |> pick[fail: skip] |> picked
    numbers(n) |> plain |> plained
}

graph plain_only(n: i64) {
    numbers(n) |> plain |> plained
}

fn parse(v: i64) (r: Result<i64, string>) {
    if v % 3 == 0 {
        mut r = Err(str_cat("bad ", str_of_int(v)))
    } else {
        mut r = Ok(v * 10)
    }
}
fn point(v: i64) (r: Result<P, i64>) {
    if v % 2 == 0 {
        mut r = Ok(P { x: v, y: v + 1 })
    } else {
        mut r = Err(0 - v)
    }
}
fn good(v: i64) { let e: i64 = say("ok", v) }
fn shown(p: P) { let e: i64 = say("point", p.x * 1000 + p.y) }
fn negative(v: i64) { let e: i64 = say("odd", v) }

graph result(n: i64) {
    oks = chan<i64>(4)
    errs = chan<string>(4)
    numbers(n) |> parse |> (oks, errs)
    oks |> good
    errs |> failure
    ps = chan<P>(4)
    ns = chan<i64>(4)
    numbers(n) |> point[3, fail: skip] |> (ps, ns)
    ps |> shown
    ns |> negative
}

fn number(s: string) (r: i64) {
    mut r = 0
    for i in 0..str_len(s) { mut r = r * 10 + str_at(s, i) - '0' }
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len >= 3 {
        let mode: string = args[1]
        let n: i64 = number(args[2])
        if str_eq(mode, "skip") { mut r = skip(n) }
        if str_eq(mode, "edge") { mut r = edge(n) }
        if str_eq(mode, "restart") { mut r = restart(n) }
        if str_eq(mode, "stop") { mut r = stop(n) }
        if str_eq(mode, "result") { mut r = result(n) }
        if str_eq(mode, "plain") { mut r = plain_only(n) }
    }
}
