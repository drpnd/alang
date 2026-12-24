// Nodes with state (NAME[N, state]; graph_state_check.py runs it):
//
//   graph_state_test count N C    C copies count and sum the values; one
//                                 that ends in 3 fails half way, and the
//                                 copy starts again with its state from
//                                 before that value (fail: restart)
//   graph_state_test bykey N C    copies by a key keep a count for each
//                                 key, with fail: skip
//   graph_state_test chan N K     a coroutine of channels with an argument
//                                 before its state, and a state of structs
//   graph_state_test edge N       fail: EDGE: the texts of the failures,
//                                 and the state goes on
//   graph_state_test plain N C    state without fail:, no failure
//   graph_state_test stop N       state without fail:: a failure stops
//                                 the graph
//   graph_state_test many N       restart(K, MS) with more than K failures
//   graph_state_test crash N      state without fail:, an index out of
//                                 range: the program stops as without state
//
// Each line it prints is NAME VALUE..., or the text of a failure.

import "lib/str.al"

struct Tally { n: i64, sum: i64 }

coro numbers(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}

fn say(name: string, a: i64, b: i64) (r: i64) {
    println(str_cat(str_cat(str_cat(name, " "), str_cat(str_of_int(a), " ")), str_of_int(b)))
    mut r = 0
}

// counts and sums the values; a value that ends in 3 fails after it has
// been counted, before it is summed
coro count(from: stream<i64>, st: *Tally) (to: stream<i64>) {
    for v in from {
        mut st.n = st.n + 1
        if v % 10 == 3 { let e: i64 = graph_fail(str_cat("no ", str_of_int(v))) }
        mut st.sum = st.sum + v
    }
    yield st.n
    yield st.sum
}
fn counted(v: i64) { let e: i64 = say("count", v, 0) }

graph count_graph(n: i64, c: i64) {
    numbers(n) |> count[c, state, fail: restart(1000000, 1000)] |> counted
}

// a count for each of 8 keys; a value v % 10 == 7 fails half way
struct Keys { k0: i64, k1: i64, k2: i64, k3: i64, k4: i64, k5: i64, k6: i64, k7: i64, seen: i64 }

fn key_of(v: i64) (r: i64) { mut r = v % 8 }

fn bump(st: *Keys, k: i64) (r: i64) {
    if k == 0 { mut st.k0 = st.k0 + 1 }
    if k == 1 { mut st.k1 = st.k1 + 1 }
    if k == 2 { mut st.k2 = st.k2 + 1 }
    if k == 3 { mut st.k3 = st.k3 + 1 }
    if k == 4 { mut st.k4 = st.k4 + 1 }
    if k == 5 { mut st.k5 = st.k5 + 1 }
    if k == 6 { mut st.k6 = st.k6 + 1 }
    if k == 7 { mut st.k7 = st.k7 + 1 }
    mut r = 0
}

coro track(from: stream<i64>, st: *Keys) (to: stream<i64>) {
    for v in from {
        let e: i64 = bump(st, key_of(v))
        mut st.seen = st.seen + 1
        if v % 10 == 7 { mut e = graph_fail("seven") }
    }
    // KEY * 1000000000 + COUNT for each key this copy has seen
    if st.k0 > 0 { yield st.k0 }
    if st.k1 > 0 { yield 1000000000 + st.k1 }
    if st.k2 > 0 { yield 2000000000 + st.k2 }
    if st.k3 > 0 { yield 3000000000 + st.k3 }
    if st.k4 > 0 { yield 4000000000 + st.k4 }
    if st.k5 > 0 { yield 5000000000 + st.k5 }
    if st.k6 > 0 { yield 6000000000 + st.k6 }
    if st.k7 > 0 { yield 7000000000 + st.k7 }
}
fn tracked(v: i64) { let e: i64 = say("key", v / 1000000000, v % 1000000000) }

graph bykey(n: i64, c: i64) {
    numbers(n) |> track[c, by key_of, state, fail: skip] |> tracked
}

// channels, an argument before the state, and a state of structs
struct Two { a: Tally, b: Tally, ok: bool }

coro acc(from: chan<i64>, to: chan<i64>, k: i64, st: *Two) {
    for v in from {
        mut st.a.n = st.a.n + 1
        mut st.b.sum = st.b.sum + v * k
        // a division by 0 for a value that ends in 3
        let q: i64 = 100 / (v % 10 - 3)
        mut st.a.sum = st.a.sum + v
        mut st.b.n = st.b.n + 1
        mut st.ok = true
    }
    let e: i64 = __chan_send_b(to, st.a.n)
    mut e = __chan_send_b(to, st.a.sum)
    mut e = __chan_send_b(to, st.b.n)
    mut e = __chan_send_b(to, st.b.sum)
    if st.ok { mut e = __chan_send_b(to, 1) }
}
fn accd(v: i64) { let e: i64 = say("acc", v, 0) }

graph chan_graph(n: i64, k: i64) {
    numbers(n) |> acc[state, fail: skip](k) |> accd
}

// fail: EDGE
fn failure(s: string) {
    println(s)
    str_free(s)
}

graph edge(n: i64) {
    errs = chan<string>(4)
    numbers(n) |> count[state, fail: errs] |> counted
    errs |> failure
}

// state without fail:
coro total(from: stream<i64>, st: *Tally) (to: stream<i64>) {
    for v in from {
        mut st.n = st.n + 1
        mut st.sum = st.sum + v
    }
    yield st.n
    yield st.sum
}

graph plain(n: i64, c: i64) {
    numbers(n) |> total[c, state] |> counted
}

graph stop(n: i64) {
    numbers(n) |> count[state] |> counted
}

// an index out of range for v % 5 of 3 and 4
coro look(from: stream<i64>, st: *Tally) (to: stream<i64>) {
    let xs: [i64] = [1, 2, 3]
    for v in from {
        mut st.sum = st.sum + xs[v % 5]
        yield st.sum
    }
}

graph crash(n: i64) {
    numbers(n) |> look[state] |> counted
}

graph many(n: i64) {
    numbers(n) |> count[state, fail: restart(3, 60000)] |> counted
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
        let c: i64 = 1
        if args.len >= 4 { mut c = number(args[3]) }
        if str_eq(mode, "count") { mut r = count_graph(n, c) }
        if str_eq(mode, "bykey") { mut r = bykey(n, c) }
        if str_eq(mode, "chan") { mut r = chan_graph(n, c) }
        if str_eq(mode, "edge") { mut r = edge(n) }
        if str_eq(mode, "plain") { mut r = plain(n, c) }
        if str_eq(mode, "stop") { mut r = stop(n) }
        if str_eq(mode, "many") { mut r = many(n) }
        if str_eq(mode, "crash") { mut r = crash(n) }
    }
}
