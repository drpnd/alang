// A program of needs_check.py without a graph: its main needs the label
// ssd (the line ".needs @main ssd"), so a daemon without it refuses to
// run it.

fn fast() (r: i64) needs("ssd") {
    mut r = 42
}

fn main() (r: i64) {
    println(fast())
    mut r = 0
}
