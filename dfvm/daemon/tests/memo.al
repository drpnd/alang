// The graph of memo_check.py: the store in a graph over daemons
// (DAEMON.md, "The store in a graph").  Its arguments are
//
//   0  how many rows
//   1  what the node late on the host left does: 0 nothing, 1 it fails
//      after a while, when the sinks have all they get, 2 it never ends
//
// render on the host left says memo: for a row it sums 64 floats.  Its
// calls are kept in the store of the hub, the machine that starts the
// graph, which looks each row up before it goes to left.  total on the
// host right adds the row, and the sums go to the name d/sums.  square,
// with memo too, and the name d/squares are on the host of the program;
// cube on the group crowd says memo, and its results go to d/cubes.  All
// names are in the store of the hub.  A node that says memo writes a line
// to the error output each time it runs: "render ROW", "square ROW",
// "cube ROW".

import "lib/proc.al"

struct Tile { row: i64, sum: f64 }

coro rows(out: chan<i64>, n: i64) {
    for y in 0..n { chan_send(out, y) }
}

fn render(row: i64) (t: Tile) {
    os_eprintln(format("render {row}"))
    let s: f64 = 0.0
    for i in 0..64 {
        mut s = s + f64(f32(row * 64 + i) * 0.5)
    }
    mut t = Tile { row: row, sum: s }
}

fn total(t: Tile) (s: f64) {
    mut s = f64(t.row) + t.sum
}

fn square(v: i64) (r: i64) {
    os_eprintln(format("square {v}"))
    mut r = v * v
}

fn cube(v: i64) (r: i64) {
    os_eprintln(format("cube {v}"))
    mut r = v * v * v
}

coro modes(out: chan<i64>, mode: i64) {
    chan_send(out, mode)
}

fn late(v: i64) (r: i64) {
    if v == 1 {
        proc_sleep(600)
        graph_fail("boom")
    }
    if v == 2 {
        while true { proc_sleep(50) }
    }
    mut r = v
}

fn ignore(v: i64) { }

graph main {
    let n: i64 = graph_num(0, 8)
    let mode: i64 = graph_num(1, 0)
    rows(n) |> @left/render[2, ordered, memo] |> @right/total |> sink("store:d/sums")
    rows(n) |> square[memo] |> sink("store:d/squares")
    rows(n) |> @crowd[]/cube[2, memo] |> sink("store:d/cubes")
    modes(mode) |> @left/late |> @right/ignore
}
