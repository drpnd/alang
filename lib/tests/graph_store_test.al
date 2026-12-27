// The store in a graph (lib/graph_store.al; graph_store_check.py runs it):
// source("store:NAME"), sink("store:NAME") and NAME[memo].  The store is
// the folder that ALANG_STORE names.
//
//   graph_store_test memo N C     rows 0..N-1 through render[C, ordered,
//                                 memo], which puts 64 floats for a row
//                                 into the store and gives a Tile with
//                                 their reference; brightness sums them;
//                                 the sums go to the name t/sums.  A row
//                                 that ends in 7 gives Err
//   graph_store_test sums         the values of t/sums, a line each
//   graph_store_test ints N [W]   numbers of five types into t/i32, t/u8,
//                                 t/f32, t/bool and t/pair; on W threads
//                                 when W is given (five sinks on one
//                                 thread: none keeps it while it waits)
//   graph_store_test back         the values of those five, a line each
//   graph_store_test tree N       references to N blobs into the tree
//                                 t/tree
//   graph_store_test refs         the sum of each blob of t/tree
//   graph_store_test objs         the entries of t/tree as objects
//   graph_store_test trees N      references to N trees into t/trees
//   graph_store_test subs         the entries of each tree of t/trees
//   graph_store_test parts N C    filter[C, memo] and map[memo] with
//                                 closures
//   graph_store_test text N       a struct in and a string out of a node
//                                 that says memo
//   graph_store_test msgs N       a message in and out of one
//   graph_store_test wide N       a string of 3000 bytes out of one: a
//                                 result that is a blob of the store
//   graph_store_test same N C     N times the same value through C copies
//                                 of a slow node that says memo
//   graph_store_test fail N       as memo into t/fail, and a node that
//                                 fails after the sink has all it gets
//   graph_store_test hang N       as memo into t/hang, and a node that
//                                 never ends
//   graph_store_test wrong        t/sums on an edge of i32
//   graph_store_test notree       t/sums on an edge of references
//   graph_store_test unset        a name that is not set
//   graph_store_test value        a place of the store that is a value,
//                                 not a string in the graph
//
// A node that says memo writes a line to the error output each time it
// runs: "render ROW", "even V", "name A", "upper N", "wide V", "slow V".

import "lib/str.al"
import "lib/os.al"

struct Tile { row: i64, pixels: Ref<f32> }
struct Pair { a: i64, b: f64 }

coro rows(out: chan<i64>, n: i64) {
    for y in 0..n { chan_send(out, y) }
}

// --- memo, and a sink of values ---

fn render(row: i64) (r: Result<Tile, string>) {
    os_eprintln(format("render {row}"))
    if row % 10 == 7 {
        return Err(format("no row {row}"))
    }
    let px: [f32] = make([f32], 64)
    for i in 0..64 {
        mut px[i] = f32(row * 64 + i) * 0.5
    }
    let p: Ref<f32> = store_put(px)?
    free(px)
    mut r = Ok(Tile { row: row, pixels: p })
}

fn brightness(t: Tile) (r: Result<f64, string>) {
    let px: [f32] = t.pixels.view()?
    let s: f64 = 0.0
    for v in px { mut s = s + f64(v) }
    t.pixels.done()
    mut r = Ok(s + f64(t.row))
}

fn failure(s: string) {
    println(format("failed: {s}"))
}

graph memo_graph(n: i64, c: i64) {
    tiles = chan<Tile>(8)
    sums = chan<f64>(8)
    failed = chan<string>(4)
    rows(n) |> render[c, ordered, memo] |> (tiles, failed)
    tiles |> brightness |> (sums, failed)
    sums |> sink("store:t/sums")
    failed |> failure
}

fn show_f64(v: f64) {
    println(format("f64 {v}"))
}

graph sums_graph(k: i64) {
    source("store:t/sums") |> show_f64
}

// --- numbers of every width, bool and structs ---

fn to_i32(v: i64) (r: i32) { mut r = i32(v * 1000003 - 4000000) }
fn to_u8(v: i64) (r: u8) { mut r = u8((v * 37) % 256) }
fn to_f32(v: i64) (r: f32) { mut r = f32(v) * 0.25 - 3.0 }
fn to_bool(v: i64) (r: bool) { mut r = v % 3 == 0 }
fn to_pair(v: i64) (r: Pair) { mut r = Pair { a: v * v, b: f64(v) * 1.5 } }

graph ints_graph(n: i64, threads: i64) {
    let w: i64 = graph_threads(threads)
    a = chan<i64>(8)
    b = chan<i64>(8)
    c = chan<i64>(8)
    d = chan<i64>(8)
    e = chan<i64>(8)
    rows(n) |> broadcast |> (a, b, c, d, e)
    a |> to_i32 |> sink("store:t/i32")
    b |> to_u8 |> sink("store:t/u8")
    c |> to_f32 |> sink("store:t/f32")
    d |> to_bool |> sink("store:t/bool")
    e |> to_pair |> sink("store:t/pair")
}

fn show_i32(v: i32) { println(format("i32 {v}")) }
fn show_u8(v: u8) { println(format("u8 {v}")) }
fn show_f32(v: f32) { println(format("f32 {v}")) }
fn show_bool(v: bool) {
    if v { println("bool 1") } else { println("bool 0") }
}
fn show_pair(p: Pair) { println(format("pair {p.a} {p.b}")) }

graph back_graph(k: i64) {
    source("store:t/i32") |> show_i32
    source("store:t/u8") |> show_u8
    source("store:t/f32") |> show_f32
    source("store:t/bool") |> show_bool
    source("store:t/pair") |> show_pair
}

// --- trees of references ---

fn put(v: i64) (r: Ref<f32>) {
    let xs: [f32] = make([f32], 3 + v % 4)
    for i in 0..xs.len {
        mut xs[i] = f32(v * 10 + i)
    }
    match store_put(xs) {
        Ok(x) => { mut r = x },
        Err(e) => { graph_fail(e) },
    }
    free(xs)
}

graph tree_graph(n: i64) {
    rows(n) |> put |> sink("store:t/tree")
}

fn total(x: Ref<f32>) (s: f64) {
    mut s = 0.0
    match x.view() {
        Ok(xs) => {
            for v in xs { mut s = s + f64(v) }
            x.done()
        },
        Err(e) => { graph_fail(e) },
    }
}

graph refs_graph(k: i64) {
    source("store:t/tree") |> total |> show_f64
}

fn show_obj(o: StoreObj) {
    let typed: i64 = 0
    if store_typed(o) { mut typed = 1 }
    println(format("obj {o.kind} {o.len} {typed}"))
}

graph objs_graph(k: i64) {
    source("store:t/tree") |> show_obj
}

fn sub(v: i64) (r: Ref<Tree>) {
    let t: *Tree = tree_new()
    let xs: [u8] = make([u8], 1 + v)
    for i in 0..xs.len {
        mut xs[i] = u8(v + i)
    }
    match store_put(xs) {
        Ok(x) => {
            for k in 0..v % 3 + 1 {
                t.add(format("part{k}"), x.obj_as("[u8]"))
            }
        },
        Err(e) => { graph_fail(e) },
    }
    free(xs)
    match t.finish() {
        Ok(made) => { mut r = made },
        Err(e) => { graph_fail(e) },
    }
}

graph trees_graph(n: i64) {
    rows(n) |> sub |> sink("store:t/trees")
}

fn entries(x: Ref<Tree>) (r: i64) {
    mut r = -1
    match tree_read(x) {
        Ok(t) => {
            mut r = t.count()
            t.free()
        },
        Err(e) => { graph_fail(e) },
    }
}

fn show_i64(v: i64) { println(format("i64 {v}")) }

graph subs_graph(k: i64) {
    source("store:t/trees") |> entries |> show_i64
}

// --- parts, structs, strings and messages with memo ---

fn even(v: i64) (r: bool) {
    os_eprintln(format("even {v}"))
    mut r = v % 2 == 0
}

graph parts_graph(n: i64, c: i64) {
    rows(n) |> filter[c, memo](even) |> map[memo](|v: i64| v * 3 + 1) |> filter[memo](|v: i64| v % 5 != 0) |> show_i64
}

fn pair_of(v: i64) (r: Pair) {
    mut r = Pair { a: v % 4, b: f64(v % 4) * 0.5 }
}

fn name_of(p: Pair) (r: string) {
    os_eprintln(format("name {p.a}"))
    mut r = format("pair-{p.a}-{p.b}")
}

fn say(s: string) { println(s) }

graph text_graph(n: i64) {
    rows(n) |> pair_of |> name_of[memo] |> say
}

fn to_msg(v: i64) (m: msg) {
    let n: i64 = v % 3 + 1
    mut m = msg_new(n)
    let b: [u8] = msg_bytes(m)
    for i in 0..n {
        mut b[i] = u8('a' + (v + i) % 3)
    }
}

fn upper(m: msg) (r: msg) {
    let b: [u8] = msg_bytes(m)
    os_eprintln(format("upper {b.len}"))
    mut r = msg_new(b.len * 2)
    let o: [u8] = msg_bytes(r)
    for i in 0..b.len {
        mut o[i * 2] = b[i] - 32
        mut o[i * 2 + 1] = b[i]
    }
    msg_free(m)
}

fn show_msg(m: msg) {
    let text: string = str_from(msg_bytes(m))
    println(format("msg {text}"))
    msg_free(m)
}

graph msgs_graph(n: i64) {
    rows(n) |> to_msg |> upper[memo] |> show_msg
}

fn wide(v: i64) (r: string) {
    os_eprintln(format("wide {v}"))
    let b: [u8] = make([u8], 3000)
    for i in 0..b.len {
        mut b[i] = u8('a' + (v + i) % 26)
    }
    mut r = str_from(b)
    free(b)
}

fn show_len(s: string) {
    let n: i64 = str_len(s)
    let c: i64 = str_at(s, 0)
    println(format("len {n} {c}"))
}

graph wide_graph(n: i64) {
    rows(n) |> wide[memo] |> show_len
}

// --- a call that runs is waited for ---

coro fives(out: chan<i64>, n: i64) {
    for y in 0..n { chan_send(out, 5) }
}

fn slow(v: i64) (r: i64) {
    os_eprintln(format("slow {v}"))
    let x: i64 = 0
    for k in 0..100000000 { mut x = x + (k ^ v) % 7 }
    mut r = v + x % 2
}

graph same_graph(n: i64, c: i64) {
    fives(n) |> slow[c, memo] |> show_i64
}

// --- a graph that does not end well ---

fn boom(v: i64) {
    if v >= 10 { graph_fail("boom") }
}

graph fail_graph(n: i64) {
    rows(n) |> to_pair |> sink("store:t/fail")
    ticks(20) |> boom
}

fn idle(v: i64) { }

graph hang_graph(n: i64) {
    rows(n) |> to_pair |> sink("store:t/hang")
    ticks(20) |> idle
}

// --- what a source refuses ---

graph wrong_graph(k: i64) {
    source("store:t/sums") |> show_i32
}

graph notree_graph(k: i64) {
    source("store:t/sums") |> total |> show_f64
}

graph unset_graph(k: i64) {
    source("store:t/none") |> show_i64
}

graph value_graph(k: i64) {
    let place: string = "store:t/sums"
    source(place) |> show_f64
}

fn number(s: string) (r: i64) {
    mut r = 0
    for i in 0..str_len(s) { mut r = r * 10 + str_at(s, i) - '0' }
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len >= 2 {
        let mode: string = args[1]
        let n: i64 = 0
        let c: i64 = 1
        if args.len >= 3 { mut n = number(args[2]) }
        if args.len >= 4 { mut c = number(args[3]) }
        if str_eq(mode, "memo") { mut r = memo_graph(n, c) }
        if str_eq(mode, "sums") { mut r = sums_graph(0) }
        if str_eq(mode, "ints") {
            let threads: i64 = 0
            if args.len >= 4 { mut threads = c }
            mut r = ints_graph(n, threads)
        }
        if str_eq(mode, "back") { mut r = back_graph(0) }
        if str_eq(mode, "tree") { mut r = tree_graph(n) }
        if str_eq(mode, "refs") { mut r = refs_graph(0) }
        if str_eq(mode, "objs") { mut r = objs_graph(0) }
        if str_eq(mode, "trees") { mut r = trees_graph(n) }
        if str_eq(mode, "subs") { mut r = subs_graph(0) }
        if str_eq(mode, "parts") { mut r = parts_graph(n, c) }
        if str_eq(mode, "text") { mut r = text_graph(n) }
        if str_eq(mode, "msgs") { mut r = msgs_graph(n) }
        if str_eq(mode, "wide") { mut r = wide_graph(n) }
        if str_eq(mode, "same") { mut r = same_graph(n, c) }
        if str_eq(mode, "fail") { mut r = fail_graph(n) }
        if str_eq(mode, "hang") { mut r = hang_graph(n) }
        if str_eq(mode, "wrong") { mut r = wrong_graph(0) }
        if str_eq(mode, "notree") { mut r = notree_graph(0) }
        if str_eq(mode, "unset") { mut r = unset_graph(0) }
        if str_eq(mode, "value") { mut r = value_graph(0) }
    }
}
