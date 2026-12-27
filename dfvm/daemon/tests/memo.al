// The graph of memo_check.py: the store in a graph over daemons
// (DAEMON.md, "The store in a graph").  Its arguments are
//
//   0  how many rows
//   1  what the node late on the host left does: 0 nothing, 1 it fails
//      after a while, when the sinks have all they get, 2 it never ends
//
// render on the host left says memo: for a row it puts 64 floats into the
// store of its daemon and gives a Tile with their reference.  total on
// the host right reads them, which its daemon fetches from the daemon of
// left, and its sums go to the name d/sums, in the store of the daemon of
// right.  square, with memo too, and the name d/squares are on the host
// of the program.  A node that says memo writes a line to the error output
// each time it runs: "render ROW", "square ROW".

import "lib/proc.al"

struct Tile { row: i64, pixels: Ref<f32> }

coro rows(out: chan<i64>, n: i64) {
    for y in 0..n { chan_send(out, y) }
}

fn render(row: i64) (t: Tile) {
    os_eprintln(format("render {row}"))
    let px: [f32] = make([f32], 64)
    for i in 0..64 {
        mut px[i] = f32(row * 64 + i) * 0.5
    }
    match store_put(px) {
        Ok(p) => { mut t = Tile { row: row, pixels: p } },
        Err(e) => { graph_fail(e) },
    }
    free(px)
}

fn total(t: Tile) (s: f64) {
    mut s = f64(t.row)
    match t.pixels.view() {
        Ok(px) => {
            for v in px { mut s = s + f64(v) }
            t.pixels.done()
        },
        Err(e) => { graph_fail(e) },
    }
}

fn square(v: i64) (r: i64) {
    os_eprintln(format("square {v}"))
    mut r = v * v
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
    rows(n) |> @left/render[2, ordered, memo] |> @right/total |> @right/sink("store:d/sums")
    rows(n) |> square[memo] |> sink("store:d/squares")
    modes(mode) |> @left/late |> @right/ignore
}
