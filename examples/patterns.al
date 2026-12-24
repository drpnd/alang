// Patterns: match takes values apart.  A variant may hold several
// values (Rect(i64, i64)); a pattern may be a name that takes the value,
// alternatives with |, a range of numbers or characters, a struct with
// patterns of its fields, and patterns inside patterns; an arm may have
// a guard (if COND).  if let and while let run a block when a value fits
// a pattern, and let ... else takes it apart or leaves.  The compiler
// checks that every value has an arm and that every arm can run.

enum Shape { Rect(i64, i64), Circle(i64), Line(i64), Dot, Text(Label) }
struct Label { size: i64, text: string }
struct Point { x: i64, y: i64 }

fn describe(s: Shape) (r: string) {
    mut r = match s {
        Rect(w, h) if w == h => format("square {w}"),
        Rect(w, _) | Line(w) => format("wide {w}"),
        Circle(0) => "a dot of a circle",
        Circle(rad) => format("circle {rad}"),
        Text(Label { size: 1..=9, .. }) => "small text",
        Text(Label { text, .. }) => format("text {text}"),
        Dot => "dot",
    }
}

fn kind(c: i64) (r: string) {
    mut r = match c {
        'a' | 'e' | 'i' | 'o' | 'u' => "vowel",
        '0'..='9' => "digit",
        n if n < 0 => "negative",
        _ => "other",
    }
}

fn find(xs: [i64], k: i64) (r: Option<i64>) {
    mut r = None
    for i in 0..xs.len {
        if xs[i] == k { return Some(i) }
    }
}

// Twice the place of k in xs, or None: let ... else returns at once.
fn twice_place(xs: [i64], k: i64) (r: Option<i64>) {
    let Some(i) = find(xs, k) else { return None }
    mut r = Some(i * 2)
}

fn main() (r: i64) {
    let shapes = [Rect(3, 3), Rect(4, 2), Line(7), Circle(0), Circle(5), Dot]
    for s in shapes {
        println(describe(s))
    }
    println(describe(Text(Label { size: 5, text: "hi" })))
    println(describe(Text(Label { size: 12, text: "big" })))
    for c in ['e', '7', -3, 'z'] {
        println(kind(c))
    }

    let xs = [5, 8, 13]
    if let Some(i) = find(xs, 8) {
        println(format("8 is at {i}"))
    } else {
        println("no 8")
    }
    if let Some(i) = find(xs, 9) { println(i) } else { println("no 9") }
    println(unwrap_or(twice_place(xs, 13), -1))
    println(unwrap_or(twice_place(xs, 1), -1))

    // a struct taken apart, and a match of struct patterns
    let p = Point { x: 3, y: 4 }
    let Point { x, y } = p
    println(x * y)
    match p {
        Point { x: 0, y: on } => println(format("on the y axis at {on}")),
        Point { x: px, y: 4 } => println(format("x {px} at the height 4")),
        _ => println("elsewhere"),
    }

    // a value of if let, and a loop of while let
    let area = if let Rect(a, b) = Rect(6, 7) { a * b } else { 0 }
    println(area)
    let stack: [Option<i64>] = [Some(1), Some(2), None, Some(4)]
    let i = 0
    while let Some(k) = stack[i] {
        println(k)
        mut i = i + 1
    }
    mut r = 0
}
