// The graph of memo_check.py: the store in a graph over daemons
// (DAEMON.md, "The store in a graph").  Its arguments are
//
//   0  how many rows
//   1  what the node late on the host left does: 0 nothing, 1 it fails
//      after a while, when the sinks have all they get, 2 it never ends
//   2  the milliseconds that total, pace and pace_odd wait at their first
//      value, and the edges before them fill: 0 none
//
// render on the host left says memo: for a row it sums 64 floats.  Its
// calls are kept in the store of the hub, the machine that starts the
// graph, which looks each row up before it goes to left.  total on the
// host right adds the row, and the sums go to the name d/sums.  square,
// with memo too, and the name d/squares are on the host of the program;
// cube on the group crowd says memo, and its results go through pace, on
// the host of the program, to d/cubes.  filter(third) on the host left
// and half on the host right, which gives a Result, say memo too: the
// rows that third lets through go to d/thirds, the halves of the even
// rows to d/halves and the odd rows, the Err of half, to d/odds (an Err is
// not kept: half runs again for it).  All
// names are in the store of the hub.  A node that says memo writes a line
// to the error output each time it runs: "render ROW", "square ROW",
// "cube ROW", "third ROW", "half ROW".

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
    let wait: i64 = graph_num(2, 0)
    if t.row == 0 && wait > 0 { proc_sleep(wait) }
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

fn pace(v: i64) (r: i64) {
    let wait: i64 = graph_num(2, 0)
    if v == 0 && wait > 0 { proc_sleep(wait) }
    mut r = v
}

fn pace_odd(v: i64) (r: i64) {
    let wait: i64 = graph_num(2, 0)
    if v == 1 && wait > 0 { proc_sleep(wait) }
    mut r = v
}

fn third(v: i64) (r: bool) {
    os_eprintln(format("third {v}"))
    mut r = v % 3 == 0
}

fn half(v: i64) (r: Result<i64, i64>) {
    os_eprintln(format("half {v}"))
    if v % 2 == 1 {
        return Err(v)
    }
    mut r = Ok(v / 2)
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
    rows(n) |> @crowd[]/cube[2, memo] |> pace |> sink("store:d/cubes")
    halves = chan<i64>(8)
    odds = chan<i64>(8)
    rows(n) |> @left/filter[memo](third) |> pace |> sink("store:d/thirds")
    rows(n) |> @right/half[memo] |> (halves, odds)
    halves |> pace |> sink("store:d/halves")
    odds |> pace_odd |> sink("store:d/odds")
    modes(mode) |> @left/late |> @right/ignore
}
