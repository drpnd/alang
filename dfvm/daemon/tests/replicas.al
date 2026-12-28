// The graph of replica_check.py: values that name objects of the store,
// made and read on groups of hosts (DAEMON.md, "The store").  Its
// arguments are
//
//   0  the rows of the first chain: render on the group workers puts the
//      floats of a row into the store of its daemon, and total on the
//      host reader reads them
//   1  how many milliseconds total waits before it reads the first row
//   2  how many milliseconds render takes for a row
//   3  the values of the second chain: make on the host maker puts a blob
//      into the store of its daemon, and use on the group users reads it
//   4  how many milliseconds lie between two values of the second chain
//   5  the rows of the third chain: shade on the group workers says memo
//   6  a number in the floats of the chains without memo: a run with
//      another one makes other objects
//   7  the values of the fourth chain: pack on the host maker makes a
//      tree of two blobs, hand on the group users passes its reference
//      on without a look at it, and open on the host reader reads it
//
// render, shade and use write a line to the error output each time they
// run: "render ROW PLACE", "shade ROW" and "use V PLACE HAS", with PLACE
// the number of the host in its group and HAS 1 when the store of its
// daemon had the object before.  total writes "sum ROW S" to the output,
// and open "pack V S".

import "lib/proc.al"

struct Tile { row: i64, pixels: Ref<f32> }
struct Pack { row: i64, dir: Ref<Tree> }

coro rows(out: chan<i64>, n: i64, ms: i64) {
    for y in 0..n {
        if ms > 0 { proc_sleep(ms) }
        chan_send(out, y)
    }
}

// The floats of a row: 16 KiB that no other row and no other salt has.
fn tile(row: i64, salt: i64, scale: f32) (t: Tile) {
    let px: [f32] = make([f32], 4096)
    for i in 0..4096 {
        mut px[i] = f32(row * 4096 + i + salt) * scale
    }
    match store_put(px) {
        Ok(p) => { mut t = Tile { row: row, pixels: p } },
        Err(e) => { graph_fail(e) },
    }
    free(px)
}

coro render(from: chan<i64>, to: chan<Tile>, ms: i64, salt: i64) {
    let place: i64 = graph_place()
    for row in from {
        if ms > 0 { proc_sleep(ms) }
        os_eprintln(format("render {row} {place}"))
        let t: Tile = tile(row, salt, 0.5)
        chan_send(to, t)
    }
}

coro total(from: chan<Tile>, wait: i64) {
    let first: bool = true
    for t in from {
        if first && wait > 0 { proc_sleep(wait) }
        mut first = false
        let s: f64 = f64(t.row)
        match t.pixels.view() {
            Ok(px) => {
                for v in px { mut s = s + f64(v) }
                t.pixels.done()
            },
            Err(e) => { graph_fail(e) },
        }
        println(format("sum {t.row} {s}"))
    }
}

coro make_blob(from: chan<i64>, to: chan<Tile>, salt: i64) {
    for v in from {
        let t: Tile = tile(v, salt, 0.125)
        chan_send(to, t)
    }
}

coro use_blob(from: chan<Tile>, to: chan<i64>) {
    let place: i64 = graph_place()
    for t in from {
        let has: i64 = 0
        if t.pixels.has() { mut has = 1 }
        match t.pixels.view() {
            Ok(px) => { t.pixels.done() },
            Err(e) => { graph_fail(e) },
        }
        os_eprintln(format("use {t.row} {place} {has}"))
        chan_send(to, t.row)
    }
}

coro count(from: chan<i64>) {
    let n: i64 = 0
    for v in from { mut n = n + 1 }
    println(format("used {n}"))
}

// A tree of the two blobs of v.
coro pack(from: chan<i64>, to: chan<Pack>, salt: i64) {
    for v in from {
        let x: Tile = tile(v, salt, 2.0)
        let y: Tile = tile(v, salt, 4.0)
        let t = tree_new()
        t.add("x", x.pixels.obj())
        t.add("y", y.pixels.obj())
        match t.finish() {
            Ok(dir) => {
                let p: Pack = Pack { row: v, dir: dir }
                chan_send(to, p)
            },
            Err(e) => { graph_fail(e) },
        }
    }
}

coro hand(from: chan<Pack>, to: chan<Pack>) {
    for p in from { chan_send(to, p) }
}

// The floats of the blob o, summed.
fn blob_sum(o: StoreObj) (s: f64) {
    let r: Ref<f32> = o.blob()
    mut s = 0.0
    match r.view() {
        Ok(px) => {
            for v in px { mut s = s + f64(v) }
            r.done()
        },
        Err(e) => { graph_fail(e) },
    }
}

coro open(from: chan<Pack>) {
    for p in from {
        let s: f64 = f64(p.row)
        match tree_read(p.dir) {
            Ok(t) => {
                for i in 0..t.count() {
                    match t.at(i) {
                        Ok(e) => { mut s = s + blob_sum(e.obj) },
                        Err(why) => { graph_fail(why) },
                    }
                }
                t.free()
            },
            Err(e) => { graph_fail(e) },
        }
        println(format("pack {p.row} {s}"))
    }
}

fn shade(row: i64) (t: Tile) {
    os_eprintln(format("shade {row}"))
    let px: [f32] = make([f32], 4096)
    for i in 0..4096 {
        mut px[i] = f32(row * 4096 + i) * 0.25
    }
    match store_put(px) {
        Ok(p) => { mut t = Tile { row: row, pixels: p } },
        Err(e) => { graph_fail(e) },
    }
    free(px)
}

graph main {
    let n: i64 = graph_num(0, 0)
    let wait: i64 = graph_num(1, 0)
    let slow: i64 = graph_num(2, 0)
    let m: i64 = graph_num(3, 0)
    let gap: i64 = graph_num(4, 0)
    let k: i64 = graph_num(5, 0)
    let salt: i64 = graph_num(6, 0)
    let j: i64 = graph_num(7, 0)
    rows(n, 0) |> @workers[]/render[2](slow, salt) |> @reader/total(wait)
    rows(m, gap) |> @maker/make_blob(salt) |> @users[]/use_blob[1] |> count
    rows(k, 0) |> @workers[]/shade[2, memo] |> @reader/total(0)
    rows(j, 0) |> @maker/pack(salt) |> @users[]/hand[1] |> @reader/open
}
