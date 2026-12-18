// Gallery: the views of lib/ios.al in one iOS app, written in alang.
//
//   bash examples/ios/build.sh --app gallery
//
// The first screen is a list, as in Settings, whose rows open three
// screens of their own: the controls of SwiftUI, a to-do list that the
// app keeps, and drawing on a canvas.  Every view is a control of iOS, so
// VoiceOver, Dynamic Type and dark mode work as in any other app.

import "lib/ios.al"
import "lib/buf.al"

let g_text: *Buf = 0        // a buffer for texts made of parts

// screens, made when they are first opened
let g_controls: i64 = 0
let g_todo: i64 = 0
let g_drawing: i64 = 0

// the controls screen
let g_hello: i64 = 0
let g_secret: i64 = 0
let g_star: i64 = 0
let g_volume: i64 = 0
let g_meter: i64 = 0
let g_level: i64 = 0
let g_cups: i64 = 0
let g_answer: i64 = 0

// the to-do screen
let g_new: i64 = 0
let g_items: i64 = 0

// the drawing screen
let g_canvas: i64 = 0
let g_waves: i64 = 3
let g_dots: i64 = 0          // how many dots there are
let g_dot_x: [f64]           // where they are
let g_dot_y: [f64]

// The text of the buffer, which the view copies at once.
fn text_of(b: *Buf) (r: i64)
{
    buf_byte(b, 0)
    mut r = buf_ptr(b)
}

fn add(parent: i64, kind: string) (r: i64)
{
    mut r = ios_new(kind)
    ios_add(parent, r)
}

fn add_text(parent: i64, kind: string, text: string) (r: i64)
{
    mut r = add(parent, kind)
    ios_set_text(r, text)
}

fn add_section(list: i64, heading: string) (r: i64)
{
    mut r = add_text(list, "section", heading)
}

// --- the controls of SwiftUI ---

fn show_volume()
{
    buf_clear(g_text)
    buf_str(g_text, "Volume ")
    buf_num(g_text, i64(ios_value(g_volume)))
    ios_set_text(g_level, text_of(g_text))
    ios_set_value(g_meter, ios_value(g_volume) / 100.0)
}

fn show_cups()
{
    buf_clear(g_text)
    buf_str(g_text, "Cups of tea: ")
    buf_num(g_text, i64(ios_value(g_cups)))
    ios_set_text(g_cups, text_of(g_text))
}

fn controls() (r: i64)
{
    mut r = ios_new("list")

    let words = add_section(r, "Text")
    let name = add(words, "field")
    ios_set_label(name, "Your name")
    mut g_hello = add_text(words, "text", "Hello")
    ios_on(name, "change", |v| {
        buf_clear(g_text)
        buf_str(g_text, "Hello, ")
        buf_str(g_text, ios_text(v))
        ios_set_text(g_hello, text_of(g_text))
    })
    let password = add(words, "secure")
    ios_set_label(password, "Password")
    mut g_secret = add_text(words, "text", "No password yet")
    ios_on(password, "change", |v| {
        buf_clear(g_text)
        buf_num(g_text, __str_len(ios_text(v)))
        buf_str(g_text, " characters")
        ios_set_text(g_secret, text_of(g_text))
    })

    let choices = add_section(r, "Choices")
    let size = add_text(choices, "picker", "Size")
    ios_set_options(size, "Small\nMedium\nLarge")
    ios_style(size, "picker", "segmented")
    ios_set_value(size, 1.0)
    let color = add_text(choices, "picker", "Color")
    ios_set_options(color, "Blue\nGreen\nOrange")
    let line = add(choices, "row")
    mut g_star = add_text(line, "image", "star.fill")
    ios_set_label(g_star, "A star in your color")
    ios_style(g_star, "color", "blue")
    add_text(line, "text", "Your color")
    ios_on(color, "change", |v| {
        let i = i64(ios_value(v))
        if i == 0 {
            ios_style(g_star, "color", "blue")
        }
        if i == 1 {
            ios_style(g_star, "color", "green")
        }
        if i == 2 {
            ios_style(g_star, "color", "orange")
        }
    })
    ios_on(size, "change", |v| {
        let i = i64(ios_value(v))
        if i == 0 {
            ios_style(g_star, "font", "caption")
        }
        if i == 1 {
            ios_style(g_star, "font", "body")
        }
        if i == 2 {
            ios_style(g_star, "font", "largetitle")
        }
    })
    let quiet = add_text(choices, "toggle", "Quiet hours")
    ios_set_value(quiet, 1.0)

    let numbers = add_section(r, "Numbers")
    mut g_volume = add(numbers, "slider")
    ios_set_value(g_volume, 40.0)
    mut g_meter = add(numbers, "progress")
    mut g_level = add(numbers, "text")
    show_volume()
    ios_on(g_volume, "change", |v| show_volume())
    mut g_cups = add(numbers, "stepper")
    ios_set_range(g_cups, 0.0, 10.0)
    ios_set_value(g_cups, 2.0)
    show_cups()
    ios_on(g_cups, "change", |v| show_cups())
    let busy = add(numbers, "progress")
    ios_set_value(busy, 0.0 - 1.0)

    let actions = add_section(r, "Actions")
    let ask = add_text(actions, "button", "Ask a question")
    mut g_answer = add_text(actions, "text", "No answer yet")
    ios_on(ask, "tap", |v| ios_alert("A question", "Is alang on iOS fun?", |ok| {
        if ok == 1 {
            ios_set_text(g_answer, "You said OK")
        } else {
            ios_set_text(g_answer, "You said Cancel")
        }
    }))
    let off = add_text(actions, "button", "A button that is off")
    ios_set_enabled(off, false)
}

// --- a to-do list ---

// The items as lines, "1 text" for one that is done and "0 text" for one
// that is not, kept by the app.
fn save_items()
{
    buf_clear(g_text)
    for i in 0..ios_count(g_items) {
        let row = ios_child(g_items, i)
        let mark = ios_child(row, 0)
        if __str_eq(ios_text(mark), "checkmark.circle.fill") == 1 {
            buf_str(g_text, "1 ")
        } else {
            buf_str(g_text, "0 ")
        }
        buf_str(g_text, ios_text(ios_child(row, 1)))
        buf_byte(g_text, 10)
    }
    ios_save("todo", text_of(g_text))
}

fn add_item(text: i64, done: i64)
{
    let row = add(g_items, "row")
    let mark = add(row, "image")
    ios_set_text(mark, "circle")
    ios_set_label(mark, "Not done")
    if done == 1 {
        ios_set_text(mark, "checkmark.circle.fill")
        ios_set_label(mark, "Done")
    }
    let words = add(row, "text")
    ios_set_text(words, text)
    add(row, "spacer")
    ios_on(row, "tap", |v| {
        let m = ios_child(v, 0)
        if __str_eq(ios_text(m), "circle") == 1 {
            ios_set_text(m, "checkmark.circle.fill")
            ios_set_label(m, "Done")
        } else {
            ios_set_text(m, "circle")
            ios_set_label(m, "Not done")
        }
        save_items()
    })
}

fn load_items()
{
    let s: string = ios_load("todo")
    let line = make(Buf)
    buf_init(line, 64)
    let i = 0
    while __byte_load(s, i) != 0 {
        let c = __byte_load(s, i)
        if c == 10 {
            if buf_len(line) >= 2 {
                let done = __byte_load(buf_ptr(line), 0) - '0'
                buf_byte(line, 0)
                add_item(buf_ptr(line) + 2, done)
            }
            buf_clear(line)
        } else {
            buf_byte(line, c)
        }
        mut i = i + 1
    }
    buf_free(line)
}

fn add_new()
{
    let text: string = ios_text(g_new)
    if __str_len(text) > 0 {
        add_item(i64(text), 0)
        ios_set_text(g_new, "")
        save_items()
    }
}

fn todo() (r: i64)
{
    mut r = ios_new("column")
    ios_style(r, "padding", "0")
    let top = add(r, "row")
    ios_style(top, "padding", "16")
    mut g_new = add(top, "field")
    ios_set_label(g_new, "Something to do")
    ios_on(g_new, "submit", |v| add_new())
    add_text(top, "button", "Add")
    ios_on(ios_child(top, 1), "tap", |v| add_new())
    mut g_items = add(r, "list")
    ios_style(g_items, "list", "plain")
    ios_on(g_items, "delete", |row| {
        ios_remove(row)
        save_items()
    })
    load_items()
    if ios_count(g_items) == 0 {
        add_item(i64("Tap an item when it is done"), 0)
        add_item(i64("Swipe an item to the left to delete it"), 0)
        add_item(i64("Write in alang"), 1)
    }
}

// --- drawing on a canvas ---

// The sine of x, close enough for a picture.
fn sine(x: f64) (r: f64)
{
    let pi = 3.141592653589793
    let t = x
    while t > pi {
        mut t = t - 2.0 * pi
    }
    while t < 0.0 - pi {
        mut t = t + 2.0 * pi
    }
    let t2 = t * t
    mut r = t * (1.0 - t2 / 6.0 * (1.0 - t2 / 20.0 * (1.0 - t2 / 42.0 * (1.0 - t2 / 72.0))))
}

fn draw()
{
    let c = g_canvas
    ios_fill_rect(c, 0.0, 0.0, 320.0, 200.0, "#101828")
    // bars
    for i in 0..8 {
        let h = 20.0 + 15.0 * f64((i * 5) % 8)
        let x = 16.0 + 36.0 * f64(i)
        ios_fill_rect(c, x, 180.0 - h, 24.0, h, "rgb(56 189 248 / 60%)")
    }
    // the axes
    ios_line(c, 10.0, 180.0, 310.0, 180.0, 1.5, "#94a3b8")
    ios_line(c, 10.0, 20.0, 10.0, 180.0, 1.5, "#94a3b8")
    // a wave of g_waves periods
    let px = 10.0
    let py = 100.0
    for i in 1..101 {
        let x = 10.0 + 3.0 * f64(i)
        let y = 100.0 - 60.0 * sine(f64(g_waves) * 2.0 * 3.141592653589793 * f64(i) / 100.0)
        ios_line(c, px, py, x, y, 3.0, "#fbbf24")
        mut px = x
        mut py = y
    }
    // the dots that a finger left
    for i in 0..g_dots {
        ios_fill_circle(c, g_dot_x[i], g_dot_y[i], 5.0, "#f472b6")
    }
    buf_clear(g_text)
    buf_num(g_text, g_waves)
    buf_str(g_text, " waves, ")
    buf_num(g_text, g_dots)
    buf_str(g_text, " dots")
    ios_draw_text(c, text_of(g_text), 18.0, 34.0, "bold 16px", "white")
}

fn drawing() (r: i64)
{
    mut r = ios_new("column")
    ios_style(r, "padding", "16")
    ios_style(r, "spacing", "16")
    mut g_canvas = add(r, "canvas")
    ios_canvas(g_canvas, 320, 200)
    ios_set_label(g_canvas, "A chart with bars and a wave. Touch it to put dots on it.")
    mut g_dot_x = make([f64], 1000)
    mut g_dot_y = make([f64], 1000)
    let put_dot = |v| {
        if g_dots < 1000 {
            mut g_dot_x[g_dots] = ios_x()
            mut g_dot_y[g_dots] = ios_y()
            mut g_dots = g_dots + 1
            ios_fill_circle(g_canvas, ios_x(), ios_y(), 5.0, "#f472b6")
        }
    }
    ios_on(g_canvas, "touchdown", put_dot)
    ios_on(g_canvas, "touchmove", put_dot)
    ios_on(g_canvas, "touchup", |v| draw())
    let waves = add_text(r, "stepper", "Waves")
    ios_set_range(waves, 1.0, 8.0)
    ios_set_value(waves, 3.0)
    ios_on(waves, "change", |v| {
        mut g_waves = i64(ios_value(v))
        draw()
    })
    add_text(r, "text", "Touch the picture and move your finger to draw.")
    let clear = add_text(r, "button", "Clear the dots")
    ios_on(clear, "tap", |v| {
        mut g_dots = 0
        draw()
    })
    draw()
}

// --- the first screen ---

fn open(text: string, f: i64) (r: i64)
{
    mut r = ios_new("button")
    ios_set_text(r, text)
    ios_on(r, "tap", f)
}

fn main() (r: i64)
{
    mut g_text = make(Buf)
    buf_init(g_text, 256)
    ios_set_title("Gallery")
    let screen = ios_root()
    ios_style(screen, "padding", "0")
    let list = add(screen, "list")
    let screens = add_section(list, "Screens")
    ios_add(screens, open("Controls", |v| {
        if g_controls == 0 {
            mut g_controls = controls()
        }
        ios_push(g_controls, "Controls")
    }))
    ios_add(screens, open("To-do list", |v| {
        if g_todo == 0 {
            mut g_todo = todo()
        }
        ios_push(g_todo, "To-do list")
    }))
    ios_add(screens, open("Drawing", |v| {
        if g_drawing == 0 {
            mut g_drawing = drawing()
        }
        ios_push(g_drawing, "Drawing")
    }))
    let about = add_section(list, "About")
    add_text(about, "text", "Written in alang and drawn by SwiftUI: every view is a control of iOS.")
    mut r = 0
}
