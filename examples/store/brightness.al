// The store in a graph: a picture whose rows are rendered once.
//
//   brightness [ROWS]            (48 rows without the number)
//
// render makes a row of a Mandelbrot picture, 4096 floats, puts them into
// the store (lib/store.al) and gives a Tile with their reference: 48
// bytes on the edge, whatever the row weighs.  It says memo, so a row that
// was rendered by this program before is not rendered again: the memo
// table of the store has what the call gave.  brightness reads the floats
// of a tile and gives their mean, and the sink makes one blob of the means
// and gives it the name runs/brightness when the graph has ended well.
//
//   brightness --graph-stats 48    says how many calls of render ran
//   show                           prints the means (show.al)
//   dfvm-store memo render         lists the calls that are remembered
//
// The first run renders 48 rows ("memo 0 hits, 48 misses"), the second one
// none ("memo 48 hits, 0 misses"), and brightness 64 renders the 16 new
// ones.  The store is ~/.alang/store, or the folder that ALANG_STORE
// names.  A program whose graph says memo or names a place store:NAME has
// the store without an import.

struct Tile { row: i64, pixels: Ref<f32> }

const WIDTH = 4096
const ROWS = 48

coro rows(out: chan<i64>, n: i64) {
    for y in 0..n { chan_send(out, y) }
}

// Row y of the picture: for each point how soon it leaves the circle of
// radius 2, from 0.0 (at once) to 1.0 (not in 200 steps).
fn render(row: i64) (r: Result<Tile, string>) {
    let px: [f32] = make([f32], WIDTH)
    let ci: f64 = f64(row) / f64(ROWS) * 2.0 - 1.0
    for x in 0..WIDTH {
        let cr: f64 = f64(x) / f64(WIDTH) * 3.0 - 2.0
        let zr: f64 = 0.0
        let zi: f64 = 0.0
        let k: i64 = 0
        while k < 200 && zr * zr + zi * zi <= 4.0 {
            let t: f64 = zr * zr - zi * zi + cr
            mut zi = 2.0 * zr * zi + ci
            mut zr = t
            mut k = k + 1
        }
        mut px[x] = f32(k) / 200.0
    }
    let p: Ref<f32> = store_put(px)?
    free(px)
    mut r = Ok(Tile { row: row, pixels: p })
}

// The mean of the floats of a tile, which are mapped from the store.
fn brightness(t: Tile) (r: Result<f64, string>) {
    let px: [f32] = t.pixels.view()?
    let s: f64 = 0.0
    for v in px { mut s = s + f64(v) }
    t.pixels.done()
    mut r = Ok(s / f64(px.len))
}

graph main {
    tiles = chan<Tile>(8)
    sums = chan<f64>(8)
    failed = chan<string>(4)
    let n: i64 = graph_num(0, ROWS)
    rows(n) |> render[0, ordered, memo] |> (tiles, failed)
    tiles |> brightness |> (sums, failed)
    sums |> sink("store:runs/brightness")
    failed |> sink("stdout")
}
