// Structs: values that are copied as a whole, the same structs behind an
// address, in slices, in the variants of an enum, in closures and on their
// way through a channel.

struct Point { x: i64, y: i64 }
struct Line { from: Point, to: Point, name: string }

// A struct in memory that points to the next one.
struct Item { at: Point, next: *Item }

enum Shape { Dot(Point), Stroke(Line), Outline([Point]), Nothing }

let g_origin: Point = Point { x: 100, y: 200 }

fn add(a: Point, b: Point) (r: Point) { Point { x: a.x + b.x, y: a.y + b.y } }

fn show(p: Point) {
    print(p.x)
    print(" ")
    println(p.y)
}

// Several results, one of them a struct.
fn longest(lines: [Line]) (r: Line, size: i64) {
    for l in lines {
        let d = (l.to.x - l.from.x) * (l.to.x - l.from.x) + (l.to.y - l.from.y) * (l.to.y - l.from.y)
        if d > size {
            mut size = d
            mut r = l
        }
    }
}

fn points(s: Shape) (r: i64) {
    match s {
        Dot(p) => 1
        Stroke(l) => 2
        Outline(ps) => ps.len
        Nothing => 0
    }
}

// A function that changes the struct at an address.
fn move_by(p: *Point, d: Point) { mut *p = add(*p, d) }

let g_steps: i64 = 0
fn count(i: i64) { mut g_steps += i }

coro walk(out: chan<Point>, step: Point, n: i64) {
    let p = g_origin
    for i in 0..n {
        __chan_send_b(out, p)
        count(i)
        mut p = add(p, step)
    }
    __chan_close(out)
}
coro total(from: chan<Point>) {
    let sum: Point
    for p in from { mut sum = add(sum, p) }
    print("sum of the walk ")
    show(sum)
}

fn main() (r: i64) {
    // a copy is a value of its own
    let a = Point { x: 1, y: 2 }
    let b = a
    mut b.x = 10
    show(a)
    show(b)
    show(add(a, b))

    let lines = make([Line], 3)
    for i in 0..3 {
        mut lines[i].to = Point { x: i * 3, y: 4 }
        mut lines[i].name = "line"
    }
    mut lines[1].to.y = 40
    mut lines[1].name = "the long one"
    let (l, size) = longest(lines)
    println(l.name)
    println(size)

    println(points(Dot(a)) + points(Stroke(l)) * 10 + points(Outline(make([Point], 5))) * 100 + points(Nothing))

    // a list in memory
    let list: *Item = 0
    for i in 0..4 {
        let it = make(Item)
        mut *it = Item { at: Point { x: i, y: i * i }, next: list }
        mut list = it
    }
    move_by(&list.next.at, Point { x: 1000, y: 0 })
    while list != 0 {
        let it = list
        show(it.at)
        mut list = it.next
        free(it)
    }

    // a closure takes the whole struct over
    let shift = |p: Point| add(p, b)
    mut b.x = 0
    show(shift(Point { x: 5, y: 5 }))

    let q = __sched_create()
    let c: chan<Point> = __chan_create(4)
    __sched_spawn(q, __coro_create(walk, c, Point { x: -1, y: 1 }, 100))
    __sched_spawn(q, __coro_create(total, c))
    __sched_run(q)
    println(g_steps)
    mut r = 0
}
