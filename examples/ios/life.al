// Life: Conway's Game of Life as an iOS app, written in alang.  It is
// examples/web/life.al with lib/ios.al in place of lib/web.al.
//
//   bash examples/ios/build.sh             (builds it and starts it in
//                                           the simulator that is booted)
//
// The program makes every view of the screen itself, keeps the board in
// its own memory, computes each generation and hands the picture to the
// screen as bytes.  The app around it is ios/app/AlangApp.swift.

import "lib/ios.al"
import "lib/buf.al"

let COLS: i64 = 96
let ROWS: i64 = 128

let g_now: [u8]             // the board: 1 for a live cell
let g_next: [u8]            // room for the next generation
let g_age: [u8]             // how many generations a cell has lived, up to 255
let g_rgba: [u8]            // the picture, 4 bytes for a cell

let g_running: i64 = 0
let g_generation: i64 = 0
let g_wait: i64 = 60        // milliseconds between two generations
let g_last: i64 = 0         // the time of the last one
let g_pen: i64 = 1          // what a finger draws: 1 live, 0 dead
let g_pen_x: i64 = 0        // the cell it was on last
let g_pen_y: i64 = 0
let g_seed: i64 = 88172645463325252

let g_board: i64 = 0        // views
let g_play: i64 = 0
let g_status: i64 = 0
let g_text: *Buf = 0        // a buffer (lib/buf.al) for the text in g_status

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
    ios_pixels(g_board, g_rgba)
    // one buffer for all these texts: __str_cat would take new memory for
    // every picture
    buf_clear(g_text)
    buf_str(g_text, "Generation ")
    buf_num(g_text, g_generation)
    buf_str(g_text, ", ")
    buf_num(g_text, alive)
    buf_str(g_text, " live cells")
    buf_byte(g_text, 0)
    ios_set_text(g_status, buf_ptr(g_text))
}

// Run generations as time goes by, once for every picture of the screen
// at the most.
fn tick(now: i64)
{
    if g_running == 1 {
        if now - g_last >= g_wait {
            mut g_last = now
            step()
            draw()
        }
        ios_frame(tick)
    }
}

fn set_running(on: i64)
{
    if on == 1 && g_running == 0 {
        mut g_running = 1
        ios_frame(tick)
    }
    mut g_running = on
    if on == 1 {
        ios_set_text(g_play, "Pause")
    } else {
        ios_set_text(g_play, "Play")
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

// The cell under the finger, on the board.
fn finger_x() (r: i64)
{
    mut r = __f2i(ios_x())
    if r < 0 {
        mut r = 0
    }
    if r >= COLS {
        mut r = COLS - 1
    }
}

fn finger_y() (r: i64)
{
    mut r = __f2i(ios_y())
    if r < 0 {
        mut r = 0
    }
    if r >= ROWS {
        mut r = ROWS - 1
    }
}

// Draw from the cell the finger was on last to the one it is on now: a
// quick finger skips cells.
fn paint()
{
    let dx: i64 = finger_x() - g_pen_x
    let dy: i64 = finger_y() - g_pen_y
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

// The board in the storage of the app, as '0' and '1', so that it is
// there when the app is started again.
fn save()
{
    let n: i64 = COLS * ROWS
    let text: i64 = __malloc(n + 1)
    for i in 0..n {
        __byte_store(text, i, '0' + g_now[i])
    }
    __byte_store(text, n, 0)
    ios_save("life", text)
    __release(text, n + 1)
}

// Returns 1 when there was one with a live cell.
fn restore() (r: i64)
{
    let n: i64 = COLS * ROWS
    let text: string = ios_load("life")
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
    mut r = ios_new("button")
    ios_set_text(r, text)
    ios_on(r, "tap", f)
    ios_add(parent, r)
}

fn main() (r: i64)
{
    mut g_now = make([u8], COLS * ROWS)
    mut g_next = make([u8], COLS * ROWS)
    mut g_age = make([u8], COLS * ROWS)
    mut g_rgba = make([u8], COLS * ROWS * 4)
    mut g_seed = g_seed ^ __clock_ns()
    mut g_text = make(Buf)
    buf_init(g_text, 64)

    let screen: i64 = ios_root()
    ios_style(screen, "scheme", "dark")
    let title: i64 = ios_new("title")
    ios_set_text(title, "Life")
    ios_add(screen, title)

    mut g_board = ios_new("canvas")
    ios_canvas(g_board, COLS, ROWS)
    ios_set_label(g_board, "The board. Draw on it with a finger.")
    ios_add(screen, g_board)

    let bar: i64 = ios_new("row")
    ios_add(screen, bar)
    mut g_play = button(bar, "Play", |v| set_running(1 - g_running))
    let one: i64 = button(bar, "Step", |v| {
        set_running(0)
        step()
        draw()
    })
    let clear: i64 = button(bar, "Clear", |v| {
        set_running(0)
        fill(0)
    })

    let bar2: i64 = ios_new("row")
    ios_add(screen, bar2)
    let mix: i64 = button(bar2, "Random", |v| fill(1))
    let gun: i64 = button(bar2, "Glider gun", |v| {
        fill(0)
        stamp(10, 10, "........................O/......................O.O/............OO......OO............OO/...........O...O....OO............OO/OO........O.....O...OO/OO........O...O.OO....O.O/..........O.....O.......O/...........O...O/............OO")
        draw()
    })

    let speed_row: i64 = ios_new("row")
    ios_add(screen, speed_row)
    let label: i64 = ios_new("text")
    ios_set_text(label, "Speed")
    ios_add(speed_row, label)
    let speed: i64 = ios_new("slider")
    ios_set_range(speed, 0.0, 200.0)
    ios_set_value(speed, 140.0)
    // the fastest is one generation for each picture
    ios_on(speed, "change", |v| {
        mut g_wait = 200 - __f2i(ios_value(v))
    })
    ios_add(speed_row, speed)

    mut g_status = ios_new("text")
    ios_style(g_status, "font", "mono")
    ios_add(screen, g_status)

    // a finger draws with the opposite of the first cell it touches
    ios_on(g_board, "touchdown", |v| {
        mut g_pen_x = finger_x()
        mut g_pen_y = finger_y()
        mut g_pen = 1 - g_now[place(g_pen_x, g_pen_y)]
        paint()
    })
    ios_on(g_board, "touchmove", |v| paint())
    let saver: i64 = ios_every(2000, |t| save())

    if restore() == 0 {
        fill(1)
    }
    draw()
    set_running(1)
    mut r = 0
}
