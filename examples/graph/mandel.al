// The Mandelbrot set, computed by several machines at once and drawn by a
// page: one graph of coroutines over daemons and pages.
//
// The node view writes the jobs of a picture, a few rows each.  The
// compute nodes on the hosts of the group workers take them, each as many
// as it can, and draw paints what comes back.  A click into the picture
// starts the next one.  When a host is lost, the others compute its rows,
// and when it is back it takes part again.  With two daemons that goes for
// the one that started the graph, too: the other one takes it over.
//
//   bash examples/graph/build.sh OUT        (and see index.html)
//
// The argument of the graph is a number of pictures after which it ends,
// each one deeper in the set; without it it goes on until it is stopped.

import "lib/graph.al"
import "lib/web.al"

let WIDTH: i64 = 960
let HEIGHT: i64 = 640
let ROWS: i64 = 8             // rows in a job
let LIMIT: i64 = 2000         // iterations after which a point is inside
let STRIP: i64 = 6            // pixels at the left that show the host

// --- the page: what the picture shows ---

let g_picture: i64 = 0          // the number of the picture
let g_x: f64 = -0.6        // its center, and the width of a pixel
let g_y: f64 = 0.0
let g_step: f64 = 0.0035
let g_next: i64 = 0             // a channel that wakes view
let g_left: i64 = 0             // tiles of the picture that are to come
let g_begin: i64 = 0
let g_rows: [i64]               // how many rows each host has computed
let g_pixels: [u8]
let g_canvas: i64 = 0
let g_wait: i64 = 0             // 1: the canvas will be painted soon

fn next_picture(x: f64, y: f64, zoom: f64) (r: i64) {
    mut g_x = x
    mut g_y = y
    mut g_step = g_step / zoom
    mut g_picture = g_picture + 1
    mut r = __chan_send(g_next, 1)
}

// The point of the set under the pointer becomes the center; with the
// right button it goes back out.
fn clicked(e: i64) (r: i64) {
    let x: f64 = g_x + (web_x() - 480.0) * g_step
    let y: f64 = g_y + (web_y() - 320.0) * g_step
    web_prevent()
    if web_buttons() == 2 {
        mut r = next_picture(x, y, 0.25)
    } else {
        mut r = next_picture(x, y, 4.0)
    }
    mut r = graph_go()
}

fn no_menu(e: i64) (r: i64) {
    web_prevent()
    mut r = 0
}

coro view(jobs: chan<msg>) {
    let e: i64 = 0
    let y: i64 = 0
    let p: i64 = 0
    mut g_next = __chan_create(64)
    mut g_canvas = web_find("#picture")
    mut g_pixels = make([u8], WIDTH * HEIGHT * 4)
    mut g_rows = make([i64], 3)
    web_canvas(g_canvas, WIDTH, HEIGHT)
    web_on(g_canvas, "pointerdown", clicked)
    web_on(g_canvas, "contextmenu", no_menu)
    while p >= 0 {
        mut p = g_picture
        mut y = 0
        mut g_begin = __clock_ns()
        mut g_left = HEIGHT / ROWS
        mut g_rows[0] = 0
        mut g_rows[1] = 0
        mut g_rows[2] = 0
        // a click ends this picture and starts the next
        while y < HEIGHT && p == g_picture {
            let m: msg = msg_new(40)
            let n: [i64] = msg_i64s(m)
            let f: [f64] = msg_f64s(m)
            let up: f64 = __i2f(y - HEIGHT / 2)
            mut n[0] = p
            mut n[1] = y
            mut f[2] = g_x - 480.0 * g_step
            mut f[3] = g_y + up * g_step
            mut f[4] = g_step
            mut e = __chan_send_b(jobs, m)
            mut y = y + ROWS
        }
        if p == g_picture {
            if __chan_wait_recv(g_next) == 0 { mut p = 0 - 1 }
        }
        while __chan_len(g_next) > 0 { mut e = __chan_recv(g_next) }
    }
}

// --- on any host: compute rows ---

// A message: the picture, the first row, the host, and a byte for each
// pixel, 0 for a point of the set.
coro compute(jobs: chan<msg>, tiles: chan<msg>, host: i64) {
    for m in jobs {
        let t: msg = msg_new(24 + WIDTH * ROWS)
        let e: i64 = rows(m, t, host)
        mut e = msg_free(m)
        if __chan_send_b(tiles, t) != 1 { break }
    }
}

fn rows(m: msg, t: msg, host: i64) (r: i64) {
    let n: [i64] = msg_i64s(m)
    let f: [f64] = msg_f64s(m)
    let h: [i64] = msg_i64s(t)
    let b: [u8] = msg_bytes(t)
    let step: f64 = f[4]
    let y: i64 = 0
    mut h[0] = n[0]
    mut h[1] = n[1]
    mut h[2] = host
    while y < ROWS {
        let up: f64 = __i2f(y)
        let ci: f64 = f[3] + up * step
        let x: i64 = 0
        while x < WIDTH {
            let right: f64 = __i2f(x)
            let k: i64 = escape(f[2] + right * step, ci)
            mut b[24 + y * WIDTH + x] = k
            mut x = x + 1
        }
        mut y = y + 1
    }
    mut r = 0
}

// The color of the point: 0 inside, else 1 to 255.
fn escape(cr: f64, ci: f64) (r: i64) {
    let x: f64 = 0.0
    let y: f64 = 0.0
    let xx: f64 = 0.0
    let yy: f64 = 0.0
    let k: i64 = 0
    while k < LIMIT && xx + yy < 16.0 {
        mut y = 2.0 * x * y + ci
        mut x = xx - yy + cr
        mut xx = x * x
        mut yy = y * y
        mut k = k + 1
    }
    mut r = 0
    if k < LIMIT { mut r = 1 + (k * 4) % 255 }
}

// --- the page: paint ---

// One of the three parts of a color that goes up and down with v.
fn wave(v: i64, low: i64, high: i64) (r: i64) {
    let u: i64 = v & 255
    if u > 127 { mut u = 255 - u }
    mut r = low + (high - low) * u / 127
}

fn paint(t: i64) (r: i64) {
    mut g_wait = 0
    web_pixels(g_canvas, g_pixels)
    let b: i64 = __malloc(24)
    mut r = buf_init(b, 128)
    let i: i64 = 0
    while i < 3 {
        mut r = buf_clear(b)
        mut r = buf_num(b, g_rows[i])
        mut r = buf_byte(b, 0)
        web_set_text(web_find(host_name(i)), buf_ptr(b))
        mut i = i + 1
    }
    mut r = buf_free(b)
    mut r = __release(b, 24)
}

// The hosts in the order of index.html.
fn host_name(i: i64) (r: string) {
    mut r = "#first"
    if i == 1 { mut r = "#page" }
    if i == 2 { mut r = "#second" }
}

coro draw(tiles: chan<msg>, pictures: i64) {
    let e: i64 = 0
    for m in tiles {
        let h: [i64] = msg_i64s(m)
        if h[0] == g_picture {
            mut e = tile(m)
            mut g_left = g_left - 1
            if g_wait == 0 {
                mut g_wait = 1
                mut e = web_frame(paint)
            }
            if g_left == 0 {
                mut e = print_time()
                if pictures > 0 {
                    if g_picture + 1 == pictures {
                        mut e = __chan_close(g_next)
                    } else {
                        mut e = next_picture(-0.743643887, 0.131825904, 3.0)
                    }
                }
            }
        }
        mut e = msg_free(m)
    }
}

fn tile(m: msg) (r: i64) {
    let h: [i64] = msg_i64s(m)
    let b: [u8] = msg_bytes(m)
    let to: i64 = h[1] * WIDTH * 4
    let i: i64 = 0
    let host: i64 = h[2]
    mut g_rows[host] = g_rows[host] + ROWS
    while i < WIDTH * ROWS {
        let v: i64 = b[24 + i]
        let red: i64 = 0
        let green: i64 = 0
        let blue: i64 = 0
        if v > 0 {
            mut red = wave(v * 2 + 20, 4, 250)
            mut green = wave(v * 2, 8, 220)
            mut blue = wave(v * 2 + 70, 60, 250)
        }
        if i % WIDTH < STRIP {
            // the host: blue, green, orange, as in index.html
            mut red = 56
            mut green = 189
            mut blue = 248
            if host == 1 { mut red = 74 mut green = 222 mut blue = 128 }
            if host == 2 { mut red = 251 mut green = 146 mut blue = 60 }
        }
        mut g_pixels[to + i * 4] = red
        mut g_pixels[to + i * 4 + 1] = green
        mut g_pixels[to + i * 4 + 2] = blue
        mut g_pixels[to + i * 4 + 3] = 255
        mut i = i + 1
    }
    mut r = 0
}

// "picture 0: 120 ms, rows 320 + 240 + 80"
fn print_time() (r: i64) {
    let b: i64 = __malloc(24)
    mut r = buf_init(b, 128)
    mut r = buf_str(b, "picture ")
    mut r = buf_num(b, g_picture)
    mut r = buf_str(b, ": ")
    mut r = buf_num(b, (__clock_ns() - g_begin) / 1000000)
    mut r = buf_str(b, " ms, rows ")
    mut r = buf_num(b, g_rows[0])
    mut r = buf_str(b, " + ")
    mut r = buf_num(b, g_rows[1])
    mut r = buf_str(b, " + ")
    mut r = buf_num(b, g_rows[2])
    mut r = buf_byte(b, 10)
    mut r = __os_write(1, buf_ptr(b), buf_len(b))
    mut r = buf_free(b)
    mut r = __release(b, 24)
}

graph mandel {
    jobs = chan<msg>(16)
    tiles = chan<msg>(16)
    @page/view |> jobs
    jobs |> @workers[]/compute[0](graph_place()) |> tiles
    tiles |> @page/draw(graph_num(0, 0))
}
