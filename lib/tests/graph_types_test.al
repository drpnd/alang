// What graph_types_check.py runs: structs, slices, strings, addresses and
// enums on the edges of a graph, through the parts of lib/graph.al,
// functions, coroutines, routes and graphs as nodes.  Its arguments are
//
//   0  how many values every chain gets
//   1  the place of a source of Sample values ("file:PATH")
//   2  the place of a sink for the Pair values made of them
//   3  the place of a sink for lines of text
//
// Every chain ends in one number, to which it adds its own multiple of
// 10^15, so that the lines of the output tell which chain gave them.  Two
// chains print a line for a value, and one prints words.

import "lib/graph.al"

struct Point { x: i64, y: i64 }
struct Sum { n: i64, x: i64, y: i64 }
// Not the same on another host: a string and a slice are addresses.
struct Named { name: string, at: Point, tags: [i64] }
// The bytes of a file: 8 for each field.
struct Sample { at: i64, level: f64, ok: bool, kind: u8 }
struct Pair { lo: Sample, hi: i64 }

enum Size { Small, Large(i64), Both(Point) }

coro points(out: chan<Point>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, Point { x: i, y: i * i % 97 }) != 1 { break }
    }
}

coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, i) != 1 { break }
    }
}

fn swap(p: Point) (r: Point) { mut r = Point { x: p.y, y: p.x } }
fn far(p: Point) (r: bool) { mut r = p.x > 10 }
fn add(p: Point, s: Sum) (r: Sum) { mut r = Sum { n: s.n + 1, x: s.x + p.x, y: s.y + p.y } }
fn total(s: Sum) (r: i64) { mut r = s.n + s.x * 7 + s.y * 13 }
fn plus(v: i64, s: i64) (r: i64) { mut r = v + s }
// The order of the values counts.
fn chain(p: Point, before: i64) (r: i64) { mut r = (before * 31 + p.x + p.y * 3) % 1000003 }

// A slice of two numbers on the heap, and its end.  (What make([T], n)
// gives is not given back, and the test makes many.)
fn two(a: i64, b: i64) (r: [i64]) {
    let p: i64 = __heap_alloc(16)
    __mem_store(p, a)
    __mem_store(p + 8, b)
    mut r = view([i64], p, 2)
}
fn done(t: [i64]) (r: i64) {
    __heap_free(t.ptr, 16)
    mut r = 0
}

fn label(p: Point) (r: Named) {
    let s: string = "odd"
    if p.x % 2 == 0 { mut s = "even" }
    mut r = Named { name: s, at: p, tags: two(p.x, p.y) }
}
fn is_even(n: Named) (r: bool) {
    mut r = n.at.x % 2 == 0
    if r == false { done(n.tags) }
}
fn tags(n: Named) (r: [i64]) { mut r = n.tags }
fn width(t: [i64]) (r: i64) {
    mut r = t[0] + t[1] * t.len
    done(t)
}
fn text(n: Named) (r: string) {
    mut r = n.name
    done(n.tags)
}
fn weight(n: Named) (r: i64) {
    mut r = n.at.x + n.at.y * 2 + n.tags[0]
    done(n.tags)
}

// Coroutines with structs on their edges, in a graph that stands in the
// graph with copies.
coro tagger(from: chan<Point>, to: chan<Named>, tag: i64) {
    for p in from {
        if __chan_send_b(to, Named { name: "t", at: p, tags: two(tag, 0) }) != 1 { break }
    }
}

graph tagged(from: chan<Point>, to: chan<Named>, tag: i64) {
    from |> swap |> tagger(tag) |> to
}

// A route of the program takes a struct.
fn near(q: Point) (r: i64) { mut r = 1000 + q.y }
fn away(q: Point) (r: i64) { mut r = 2000 + q.y }

route range {
    q if q.x < 5 => near,
    _ => away
}

// Functions at the end of a chain: one gives nothing, and what the other
// gives nobody takes.
fn show(p: Point) { println(15000000000000000 + p.x * 100 + p.y) }
fn show_swap(p: Point) (r: Point) {
    println(16000000000000000 + p.x * 100 + p.y)
    mut r = Point { x: p.y, y: p.x }
}

// The bytes of a file as structs, and back.
fn widen(s: Sample) (r: Pair) { mut r = Pair { lo: s, hi: s.at * 2 + i64(s.kind) } }
fn good(p: Pair) (r: bool) { mut r = p.lo.ok && p.lo.level < 1000.0 }

// Ends after three values, with more on their way to it.
coro first3(from: chan<Point>, to: chan<i64>) {
    let n: i64 = 0
    for p in from {
        let e: i64 = __chan_send_b(to, p.x + p.y)
        mut n = n + 1
        if n == 3 { break }
    }
}

// Addresses and enums are one word, and stay on their host.
coro boxes(out: chan<*Point>, n: i64) {
    for i in 0..n {
        let p = make(Point)
        mut p.x = i
        mut p.y = 2
        if __chan_send_b(out, p) != 1 { break }
    }
}
fn unbox(p: *Point) (r: i64) {
    mut r = p.x * p.y
    free(p)
}
coro sizes(out: chan<Size>, n: i64) {
    for i in 0..n {
        let s: Size = Small
        if i % 3 == 1 { mut s = Large(i) }
        if i % 3 == 2 { mut s = Both(Point { x: i, y: 1 }) }
        if __chan_send_b(out, s) != 1 { break }
    }
}
fn size_of(s: Size) (r: i64) {
    match s {
        Small => 1,
        Large(k) => k * 2,
        Both(p) => p.x * 3 + p.y
    }
}

graph types {
    let n: i64 = graph_num(0, 100)
    let t: i64 = 1000000000000000
    let k: i64 = 3
    results = chan<i64>(4)

    // functions and closures that take and give structs
    points(n) |> swap |> filter(far) |> map(|p| Point { x: p.x * k, y: p.y }) |> reduce(add, Sum { n: 0, x: 0, y: 0 }) |> total |> map(|v| v + t) |> results
    points(n) |> map(|p| (r: i64) { mut r = p.x + 2 * p.y }) |> reduce(plus, 0) |> map(|v| v + 2 * t) |> results
    numbers(n) |> map(|v| (r: Point) { mut r = Point { x: v, y: v % 7 } }) |> filter(|p| p.x % 3 == 0) |> reduce(|p, s| (r: i64) { mut r = s + p.y + 1 }, 0) |> map(|v| v + 3 * t) |> results

    // every value to each edge, and all edges into one
    b1 = chan<Point>(2)
    b2 = chan<Point>(2)
    b3 = chan<Point>(2)
    points(n) |> broadcast |> (b1, b2, b3)
    (b1, b2, b3) |> merge |> reduce(add, Sum { n: 0, x: 0, y: 0 }) |> total |> map(|v| v + 4 * t) |> results

    // the values that fit and the others, one edge behind the other
    yes = chan<Point>(n + 1)
    no = chan<Point>(n + 1)
    points(n) |> split(|p| p.y % 2 == 0) |> (yes, no)
    (yes, no) |> concat |> reduce(chain, 7) |> map(|v| v + 5 * t) |> results

    // the function names the edge, and -1 none
    r0 = chan<Point>(2)
    r1 = chan<Point>(2)
    r2 = chan<Point>(2)
    points(n) |> route(|p| p.x % 4 - 1) |> (r0, r1, r2)
    r0 |> reduce(add, Sum { n: 0, x: 0, y: 0 }) |> total |> map(|v| v + 6 * t) |> results
    r1 |> reduce(add, Sum { n: 0, x: 0, y: 0 }) |> total |> map(|v| v + 7 * t) |> results
    r2 |> reduce(add, Sum { n: 0, x: 0, y: 0 }) |> total |> map(|v| v + 8 * t) |> results

    // a struct with a string and a slice, slices, strings
    points(n) |> label |> filter(is_even) |> tags |> filter(|s| s[0] > 2 || done(s) != 0) |> width |> reduce(plus, 0) |> map(|v| v + 9 * t) |> results
    points(n) |> label |> text |> filter(|s| __byte_load(s, 0) == 'e') |> sink(graph_arg(3))
    points(n) |> filter(|p| p.x < 6) |> label |> text |> sink("stdout")

    // coroutines, a graph in the graph, copies
    points(n) |> tagged[3](7) |> weight |> reduce(plus, 0) |> map(|v| v + 11 * t) |> results
    points(n) |> map[4](swap) |> filter[2](far) |> reduce(add, Sum { n: 0, x: 0, y: 0 }) |> total |> map(|v| v + 19 * t) |> results

    // a route of the program: one edge, and an edge for each arm
    ra = chan<i64>(2)
    rb = chan<i64>(2)
    points(n) |> range |> reduce(plus, 0) |> map(|v| v + 12 * t) |> results
    points(n) |> range |> (ra, rb)
    ra |> reduce(plus, 0) |> map(|v| v + 13 * t) |> results
    rb |> reduce(plus, 0) |> map(|v| v + 14 * t) |> results

    // functions at the end
    points(n) |> filter(|p| p.x < 3) |> show
    points(n) |> filter(|p| p.x < 2) |> show_swap

    // a file of structs
    source(graph_arg(1)) |> widen |> filter(good) |> sink(graph_arg(2))

    // a reader that ends while values are on their way to it
    points(n) |> swap |> first3 |> reduce(plus, 0) |> map(|v| v + 18 * t) |> results

    // addresses and enums
    boxes(n) |> unbox |> reduce(plus, 0) |> map(|v| v + 20 * t) |> results
    sizes(n) |> filter(|s| size_of(s) != 4) |> size_of |> reduce(plus, 0) |> map(|v| v + 21 * t) |> results

    results |> sink("stdout")
}
