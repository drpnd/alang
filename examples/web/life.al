// Life: Conway's Game of Life as a web app, written in alang.
//
//   bash examples/web/build.sh OUT
//   python3 -m http.server -d OUT       (then open http://localhost:8000)
//
// The program makes every element of the page itself (index.html has the
// colors and nothing else), keeps the board in its own memory, computes
// each generation and hands the picture to the browser as bytes.

import "lib/web.al"
import "lib/buf.al"

let COLS: i64 = 160
let ROWS: i64 = 100

let g_now: [u8]             // the board: 1 for a live cell
let g_next: [u8]            // room for the next generation
let g_age: [u8]             // how many generations a cell has lived, up to 255
let g_rgba: [u8]            // the picture, 4 bytes for a cell

let g_running: i64 = 0
let g_generation: i64 = 0
let g_wait: i64 = 60        // milliseconds between two generations
let g_last: i64 = 0         // the time of the last one
let g_pen: i64 = 1          // what the pointer draws: 1 live, 0 dead
let g_pen_x: i64 = 0        // the cell it was on last
let g_pen_y: i64 = 0
let g_seed: i64 = 88172645463325252

let g_board: i64 = 0        // elements
let g_play: i64 = 0
let g_status: i64 = 0
let g_text: i64 = 0         // a buffer (lib/buf.al) for the text in g_status

// The cell at (x, y); the board has no edges, the left side follows the
// right one.
fn place(x: i64, y: i64) (r: i64)
{
    mut r = ((y + ROWS) % ROWS) * COLS + (x + COLS) % COLS
}

// The next generation.  Returns the number of live cells.
fn step() (r: i64)
{
    let alive: i64 = 0
    for y in 0..ROWS {
        let up: i64 = ((y + ROWS - 1) % ROWS) * COLS
        let here: i64 = y * COLS
        let down: i64 = ((y + 1) % ROWS) * COLS
        for x in 0..COLS {
            let left: i64 = (x + COLS - 1) % COLS
            let right: i64 = (x + 1) % COLS
            let n: i64 = g_now[up + left] + g_now[up + x] + g_now[up + right]
            mut n = n + g_now[here + left] + g_now[here + right]
            mut n = n + g_now[down + left] + g_now[down + x] + g_now[down + right]
            let cell: i64 = 0
            if n == 3 || (n == 2 && g_now[here + x] == 1) {
                mut cell = 1
            }
            mut g_next[here + x] = cell
            mut alive = alive + cell
        }
    }
    let t: [u8] = g_now
    mut g_now = g_next
    mut g_next = t
    mut g_generation = g_generation + 1
    mut r = alive
}

// Draw the board: a new cell is bright and cools down with its age.
fn draw()
{
    let alive: i64 = 0
    for i in 0..COLS * ROWS {
        let age: i64 = 0
        if g_now[i] == 1 {
            mut alive = alive + 1
            mut age = g_age[i] + 1
            if age > 255 {
                mut age = 255
            }
        }
        mut g_age[i] = age
        let p: i64 = i * 4
        if age == 0 {
            mut g_rgba[p] = 15
            mut g_rgba[p + 1] = 23
            mut g_rgba[p + 2] = 42
        } else {
            let heat: i64 = 0
            if age < 24 {
                mut heat = 24 - age
            }
            mut g_rgba[p] = 56 + heat * 8
            mut g_rgba[p + 1] = 189 + heat * 2
            mut g_rgba[p + 2] = 248 - heat * 6
        }
        mut g_rgba[p + 3] = 255
    }
    web_pixels(g_board, g_rgba)
    // one buffer for all these texts: __str_cat would take new memory for
    // every picture
    buf_clear(g_text)
    buf_str(g_text, "Generation ")
    buf_num(g_text, g_generation)
    buf_str(g_text, ", ")
    buf_num(g_text, alive)
    buf_str(g_text, " live cells")
    buf_byte(g_text, 0)
    web_set_text(g_status, buf_ptr(g_text))
}

// Run generations as time goes by, once for every picture of the browser
// at the most.
fn tick(now: i64)
{
    if g_running == 1 {
        if now - g_last >= g_wait {
            mut g_last = now
            step()
            draw()
        }
        web_frame(tick)
    }
}

fn set_running(on: i64)
{
    if on == 1 && g_running == 0 {
        mut g_running = 1
        web_frame(tick)
    }
    mut g_running = on
    if on == 1 {
        web_set_text(g_play, "Pause")
    } else {
        web_set_text(g_play, "Play")
    }
}

// An empty board, or one where about one cell in four lives.
fn fill(random: i64)
{
    for i in 0..COLS * ROWS {
        mut g_now[i] = 0
        mut g_age[i] = 0
        if random == 1 {
            // xorshift
            mut g_seed = g_seed ^ (g_seed << 13)
            mut g_seed = g_seed ^ ((g_seed >> 7) & 144115188075855871)
            mut g_seed = g_seed ^ (g_seed << 17)
            if (g_seed >> 20) & 3 == 0 {
                mut g_now[i] = 1
            }
        }
    }
    mut g_generation = 0
    draw()
}

// The pattern rows of s ('O' a live cell, '/' the next row) with its
// first cell at (x, y).
fn stamp(x: i64, y: i64, s: string)
{
    let i: i64 = 0
    let cx: i64 = x
    let cy: i64 = y
    while __byte_load(s, i) != 0 {
        let c: i64 = __byte_load(s, i)
        if c == '/' {
            mut cx = x
            mut cy = cy + 1
        } else {
            if c == 'O' {
                mut g_now[place(cx, cy)] = 1
            }
            mut cx = cx + 1
        }
        mut i = i + 1
    }
}

fn size(v: i64) (r: i64)
{
    mut r = v
    if v < 0 {
        mut r = 0 - v
    }
}

// Draw from the cell the pointer was on last to the one it is on now: a
// quick pointer skips cells.
fn paint()
{
    let dx: i64 = __f2i(web_x()) - g_pen_x
    let dy: i64 = __f2i(web_y()) - g_pen_y
    let n: i64 = size(dx) + size(dy)
    if n == 0 {
        mut n = 1
    }
    for i in 0..n + 1 {
        mut g_now[place(g_pen_x + dx * i / n, g_pen_y + dy * i / n)] = g_pen
    }
    mut g_pen_x = g_pen_x + dx
    mut g_pen_y = g_pen_y + dy
    draw()
}

// The board in the storage of the browser, as '0' and '1', so that it is
// there when the page is opened again.
fn save()
{
    let n: i64 = COLS * ROWS
    let text: i64 = __malloc(n + 1)
    for i in 0..n {
        __byte_store(text, i, '0' + g_now[i])
    }
    web_save("life", text)
    __release(text, n + 1)
}

// Returns 1 when there was one with a live cell.
fn restore() (r: i64)
{
    let n: i64 = COLS * ROWS
    let text: string = web_load("life")
    mut r = 0
    if __str_len(text) == n {
        for i in 0..n {
            mut g_now[i] = __byte_load(text, i) & 1
            if g_now[i] == 1 {
                mut r = 1
            }
        }
    }
}

fn button(parent: i64, text: string, f: i64) (r: i64)
{
    mut r = web_new("button")
    web_set_text(r, text)
    web_on(r, "click", f)
    web_add(parent, r)
}

fn main() (r: i64)
{
    mut g_now = make([u8], COLS * ROWS)
    mut g_next = make([u8], COLS * ROWS)
    mut g_age = make([u8], COLS * ROWS)
    mut g_rgba = make([u8], COLS * ROWS * 4)
    mut g_seed = g_seed ^ __clock_ns()
    mut g_text = __malloc(24)
    buf_init(g_text, 64)

    let page: i64 = web_find("main")
    let title: i64 = web_new("h1")
    web_set_text(title, "Life")
    web_add(page, title)

    mut g_board = web_new("canvas")
    web_canvas(g_board, COLS, ROWS)
    web_set(g_board, "aria-label", "The board. Draw on it with the pointer.")
    web_add(page, g_board)

    let bar: i64 = web_new("div")
    web_class(bar, "bar", true)
    web_add(page, bar)
    mut g_play = button(bar, "Play", |e| set_running(1 - g_running))
    let one: i64 = button(bar, "Step", |e| {
        set_running(0)
        step()
        draw()
    })
    let mix: i64 = button(bar, "Random", |e| fill(1))
    let gun: i64 = button(bar, "Glider gun", |e| {
        fill(0)
        stamp(10, 10, "........................O/......................O.O/............OO......OO............OO/...........O...O....OO............OO/OO........O.....O...OO/OO........O...O.OO....O.O/..........O.....O.......O/...........O...O/............OO")
        draw()
    })
    let clear: i64 = button(bar, "Clear", |e| {
        set_running(0)
        fill(0)
    })

    let label: i64 = web_new("label")
    web_set_text(label, "Speed ")
    web_add(bar, label)
    let speed: i64 = web_new("input")
    web_set(speed, "type", "range")
    web_set(speed, "min", "0")
    web_set(speed, "max", "200")
    web_set_value(speed, "140")
    web_on(speed, "input", |e| {
        // "0" to "200": the fastest is one generation for each picture
        let s: string = web_value(e)
        let v: i64 = 0
        let i: i64 = 0
        while __byte_load(s, i) != 0 {
            mut v = v * 10 + __byte_load(s, i) - '0'
            mut i = i + 1
        }
        mut g_wait = 200 - v
    })
    web_add(label, speed)

    mut g_status = web_new("p")
    web_set(g_status, "role", "status")
    web_add(page, g_status)

    // the pointer draws with the opposite of the first cell it touches
    web_on(g_board, "pointerdown", |e| {
        mut g_pen_x = __f2i(web_x())
        mut g_pen_y = __f2i(web_y())
        mut g_pen = 1 - g_now[place(g_pen_x, g_pen_y)]
        paint()
    })
    web_on(g_board, "pointermove", |e| {
        if web_buttons() == 1 {
            paint()
        }
    })
    web_on(web_find("body"), "keydown", |e| {
        if __str_eq(web_key(), "p") == 1 {
            set_running(1 - g_running)
        }
    })
    let saver: i64 = web_every(2000, |t| save())

    if restore() == 0 {
        fill(1)
    }
    draw()
    set_running(1)
    mut r = 0
}
