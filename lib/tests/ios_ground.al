// The ground of a bar, a picture behind a view and the small things of
// request 60, on the screen of the simulator.  ALANG_TEST_GROUND says
// which page it shows:
//
//   bar     a talk of sixty rows of strong colors under a bar with a field
//           and a button, the bar and the root of the same colors
//           (#f9f6f0/#182136): the talk at its end and in its middle, with
//           the keyboard away and up (60 j)
//   behind  views whose ground is one picture (the style "behind"): a text
//           of one line and one of three, each beside the same without the
//           picture, a button, and one with a background over the picture;
//           then thirty of them in a scroll that is scrolled for three
//           seconds, and thirty without the picture (60 i)
//   small   a progress in the colors of the program, the letters title,
//           title2, title3 and headline, a picture shown whole with round
//           corners, and a view that is pressed with a symbol that
//           VoiceOver does not read and a label (60 a, b, f, h)
//   tabs    a bar of tabs that the keyboard covers (keyboard = over) under
//           a screen with a field in a bar of its own (60 g)
//
// It prints "screen W" (the width of the screen in points) first, "shot
// NAME CHECK ..." when run_ios_tests.sh is to take a
// picture of the screen, which lib/tests/ios_shot.py looks at (the app
// waits 1.5 seconds after each), "keyboard UP COVER" when it put the
// keyboard up, a line for each check of its own that fails, and "N of N
// checks passed" at its end.  The points of a check "px" are in tenths
// of a point of the screen.  run_ios_tests.sh builds it with
// ios_test.swift (test_ax, test_keyboard, test_smooth_start).

import "lib/ios.al"
import "lib/str.al"

extern fn test_ax(label: string) (r: string)
extern fn test_keyboard() (r: string)
extern fn test_env(name: string) (r: string)
extern fn test_smooth_start(step: f64, frames: i64)
extern fn test_smooth() (r: string)

let g_checks: i64 = 0
let g_failed: i64 = 0
let g_page: string = ""
let g_step: i64 = 0
let g_talk: i64 = 0
let g_field: i64 = 0
let g_rows: [i64]
let g_pic: i64 = 0
let g_red: i64 = 0
let g_smooth: string = ""
let g_plain: string = ""
let g_tries: i64 = 0

fn check(name: string, ok: bool)
{
    mut g_checks = g_checks + 1
    if !ok {
        mut g_failed = g_failed + 1
        println(__str_cat("FAIL: ", name))
    }
}

fn finish()
{
    print(__str_fmt_int(g_checks - g_failed))
    print(" of ")
    print(__str_fmt_int(g_checks))
    println(" checks passed")
    __os_exit(i64(g_failed > 0))
}

// The word k of s, a number with one place after the point at most, in
// tenths: "-559.7" is -5597, "874" 8740.
fn tenths(s: string, k: i64) (n: i64)
{
    let at = 0
    for i in 0..k {
        mut at = str_find(s, " ", at) + 1
    }
    let minus = at < str_len(s) && __byte_load(s, at) == '-'
    if minus {
        mut at = at + 1
    }
    mut n = 0
    let point = false
    let after = 0
    while at < str_len(s) && after == 0 {
        let c = __byte_load(s, at)
        if c == '.' && !point {
            mut point = true
        } else if c >= '0' && c <= '9' {
            mut n = n * 10 + c - '0'
            if point {
                mut after = 1
            }
        } else {
            break
        }
        mut at = at + 1
    }
    if after == 0 {
        mut n = n * 10
    }
    if minus {
        mut n = -n
    }
}

// The next step of the page in ms.
fn later(ms: i64)
{
    mut g_step = g_step + 1
    let t = ios_after(ms, |x| step())
}

fn step()
{
    if str_eq(g_page, "bar") {
        bar_step()
    } else if str_eq(g_page, "behind") {
        behind_step()
    } else if str_eq(g_page, "small") {
        small_step()
    } else {
        tabs_step()
    }
}

// Whether the keyboard is up, and the line that says so.
fn keyboard_up() (up: bool)
{
    let k = test_keyboard()
    println(__str_cat("keyboard ", k))
    mut up = tenths(k, 0) == 10
}

fn text(parent: i64, s: string) (v: i64)
{
    mut v = ios_new("text")
    ios_set_text(v, s)
    ios_add(parent, v)
}

// A picture of w by h points of a color, or of stripes like silk (red < 0),
// made into a JPEG and given to the image v.
fn picture(v: i64, w: i64, h: i64, red: i64, green: i64, blue: i64)
{
    let rgba: [u8] = make([u8], w * h * 4)
    for y in 0..h {
        for x in 0..w {
            let i: i64 = (y * w + x) * 4
            if red < 0 {
                // bands of magenta and teal across, lighter to the right
                let band = ((x + y) / 6) % 2
                let light = x * 60 / w
                if band == 0 {
                    mut rgba[i] = u8(180 + light)
                    mut rgba[i + 1] = u8(40 + light)
                    mut rgba[i + 2] = u8(150 + light)
                } else {
                    mut rgba[i] = u8(30 + light)
                    mut rgba[i + 1] = u8(140 + light)
                    mut rgba[i + 2] = u8(150 + light)
                }
            } else {
                mut rgba[i] = u8(red)
                mut rgba[i + 1] = u8(green)
                mut rgba[i + 2] = u8(blue)
            }
            mut rgba[i + 3] = 255
        }
    }
    ios_jpeg(rgba, w, h, 95, |ok| {
        if ok == 1 {
            ios_set_picture(v, ios_answer_data())
        }
    })
    free(rgba)
}

// --- the ground of a bar (60 j) ---

fn bar_page()
{
    let root = ios_root()
    ios_style(root, "padding", "0")
    ios_style(root, "background", "#f9f6f0/#182136")
    mut g_talk = ios_new("talk")
    ios_style(g_talk, "spacing", "0")
    ios_add(root, g_talk)
    mut g_rows = make([i64], 60)
    let colors = ["#e02020", "#20c040", "#2040e0", "#e0c000"]
    for i in 0..60 {
        let row = ios_new("row")
        let t = text(row, format("row {i}"))
        ios_style(t, "color", "white")
        let s = ios_new("spacer")
        ios_add(row, s)
        ios_style(row, "padding", "12")
        ios_style(row, "background", colors[i % 4])
        ios_add(g_talk, row)
        mut g_rows[i] = row
    }
    let bar = ios_new("bar")
    ios_style(bar, "background", "#f9f6f0/#182136")
    mut g_field = ios_new("field")
    ios_style(g_field, "lines", "1 6")
    ios_set_hint(g_field, "Message")
    ios_add(bar, g_field)
    let send = ios_new("button")
    ios_set_text(send, "Send")
    ios_add(bar, send)
    ios_add(root, bar)
    later(2000)
}

fn bar_step()
{
    if g_step == 1 {
        println("shot end-away band 0 0")
    } else if g_step == 2 {
        ios_scroll_to(g_talk, g_rows[30])
    } else if g_step == 3 {
        println("shot middle-away band 0 0")
    } else if g_step == 4 {
        ios_focus(g_field)
    } else if g_step == 5 {
        let up = i64(keyboard_up())
        check("the keyboard is up for the field of the bar", up == 1)
        let cover = tenths(test_keyboard(), 1)
        println(format("shot middle-up band {up} {cover}"))
    } else if g_step == 6 {
        ios_scroll_to(g_talk, g_rows[59])
    } else if g_step == 7 {
        let up = i64(keyboard_up())
        let cover = tenths(test_keyboard(), 1)
        println(format("shot end-up band {up} {cover}"))
    } else if g_step == 8 {
        ios_focus(0)
    } else {
        println("shot end-away-again band 0 0")
        let t = ios_after(1500, |x| finish())
        return
    }
    later(1500)
}

// --- a picture behind a view (60 i) ---

// A view that is pressed, with a text and the picture behind it or not.
fn tile(parent: i64, name: string, words: string, behind: bool) (v: i64)
{
    mut v = ios_new("column")
    let t = text(v, words)
    ios_style(t, "color", "white")
    ios_style(t, "weight", "semibold")
    ios_style(v, "padding", "12 16")
    ios_style(v, "corner", "14")
    if behind {
        ios_style(v, "behind", __str_fmt_int(g_pic))
    }
    ios_set_label(v, name)
    ios_on(v, "tap", |x| println("tapped"))
    ios_add(parent, v)
}

// The frame of the element of VoiceOver name in tenths of points: x, y,
// width, height (0 0 0 0 when there is none).
fn frame(name: string) (f: [i64])
{
    let a = test_ax(name)
    mut f = make([i64], 4)
    if tenths(a, 0) > 0 {
        for k in 0..4 {
            mut f[k] = tenths(a, k + 2)
        }
    }
}

fn same_size(a: string, b: string)
{
    let fa = frame(a)
    let fb = frame(b)
    let ok = fa[2] > 0 && fa[2] == fb[2] && fa[3] == fb[3]
    check(format("{b} is as large as {a}"), ok)
    if !ok {
        let ta = test_ax(a)
        let tb = test_ax(b)
        println(format("  {a}: {ta}; {b}: {tb}"))
    }
}

fn behind_page()
{
    mut g_pic = ios_new("image")
    picture(g_pic, 240, 120, -1, 0, 0)
    let root = ios_root()
    ios_style(root, "background", "#f9f6f0/#182136")
    ios_style(root, "align", "leading")
    let one = ios_new("row")
    let a = tile(one, "one-a", "One line", false)
    let b = tile(one, "one-b", "One line", true)
    ios_add(root, one)
    let three = ios_new("row")
    let c = tile(three, "three-a", "First line\nSecond line\nThird line", false)
    let d = tile(three, "three-b", "First line\nSecond line\nThird line", true)
    ios_add(root, three)
    let buttons = ios_new("row")
    let e = ios_new("button")
    ios_set_text(e, "Send")
    ios_set_label(e, "send-a")
    ios_add(buttons, e)
    let f = ios_new("button")
    ios_set_text(f, "Send")
    ios_set_label(f, "send-b")
    ios_style(f, "corner", "8")
    ios_style(f, "behind", __str_fmt_int(g_pic))
    ios_add(buttons, f)
    let g = tile(buttons, "dark-b", "One line", true)
    ios_style(g, "background", "#00000080")
    ios_add(root, buttons)
    later(2000)
}

// Thirty views in a scroll on a screen of its own, with the picture
// behind them or a color.
fn thirty(behind: bool)
{
    let s = ios_new("scroll")
    ios_style(s, "background", "#f9f6f0/#182136")
    for i in 0..30 {
        let v = tile(s, format("many {i}"), "First line\nSecond line\nThird line", behind)
        if !behind {
            ios_style(v, "background", "#a03070")
        }
    }
    ios_push(s, "Thirty")
}

// Waits for the scroll of test_smooth_start; f(result) when it ended.
fn smooth_wait(f: i64)
{
    let t = ios_after(500, |x| {
        let r = test_smooth()
        if str_len(r) > 0 {
            ios_call(f, 0)
        } else {
            smooth_wait(f)
        }
    })
}

fn behind_step()
{
    if g_step == 1 {
        same_size("one-a", "one-b")
        same_size("three-a", "three-b")
        same_size("send-a", "send-b")
        same_size("one-b", "dark-b")
        // the picture to the edges of each, cut at its round corners
        // (14 points: 1 point in along the diagonal from the corner is
        // the ground of the page), and the background over it darkens it
        let b = frame("one-b")
        let d = frame("three-b")
        let k = frame("dark-b")
        let x0 = b[0] + 10
        let y0 = b[1] + 10
        let xm = b[0] + 30
        let ym = b[1] + b[3] / 2
        let x1 = d[0] + d[2] - 10
        let y1 = d[1] + d[3] - 10
        let xd = d[0] + d[2] - 30
        let yd = d[1] + d[3] / 2
        let out = b[0] - 30
        let kx = k[0] + 30
        let ky = k[1] + k[3] / 2
        println(format("shot behind px {x0} {y0} root {xm} {ym} picture {x1} {y1} root {xd} {yd} picture {out} {ym} root"))
        println(format("shot darker darker {kx} {ky} {xm} {ym}"))
        later(1500)
    } else if g_step == 2 {
        thirty(true)
        later(1500)
    } else if g_step == 3 {
        test_smooth_start(6.0, 180)
        smooth_wait(|x| {
            mut g_smooth = test_smooth()
            ios_pop()
            later(1500)
        })
    } else if g_step == 4 {
        thirty(false)
        later(1500)
    } else if g_step == 5 {
        test_smooth_start(6.0, 180)
        smooth_wait(|x| {
            mut g_plain = test_smooth()
            println(format("smooth: with the picture {g_smooth}; with a color {g_plain}"))
            // FRAMES LATE MEAN MOST PERIOD
            let late = tenths(g_smooth, 1) / 10
            let plain = tenths(g_plain, 1) / 10
            let mean = tenths(g_smooth, 2)
            let plain_mean = tenths(g_plain, 2)
            check("thirty views with the picture behind them scroll as smoothly as with a color",
                late <= plain + 3 && mean * 100 <= plain_mean * 110 + 10)
            finish()
        })
    }
}

// --- the small things: a progress, letters, a picture shown whole, a
// view that is pressed (60 a, b, f, h) ---

fn small_page()
{
    let root = ios_root()
    ios_style(root, "background", "#f9f6f0/#182136")
    let p = ios_new("progress")
    ios_set_value(p, 0.5)
    ios_style(p, "color", "#e02020")
    ios_style(p, "background", "#20c040")
    ios_set_label(p, "progress-track")
    ios_add(root, p)
    let q = ios_new("progress")
    ios_set_value(q, 0.5)
    ios_style(q, "color", "#e02020")
    ios_set_label(q, "progress-tint")
    ios_add(root, q)
    let fonts = ["title", "title2", "title3", "headline"]
    for i in 0..4 {
        let t = text(root, format("Letters {i}"))
        ios_style(t, "font", fonts[i])
    }
    // a picture of 150 by 100 shown whole in a frame of 200 by 100
    mut g_red = ios_new("image")
    picture(g_red, 150, 100, 224, 32, 32)
    ios_style(g_red, "width", "200")
    ios_style(g_red, "height", "100")
    ios_style(g_red, "corner", "20")
    ios_set_label(g_red, "whole")
    ios_add(root, g_red)
    // pressed, with a symbol that VoiceOver does not read, and a label
    let close = ios_new("row")
    let x = ios_new("image")
    ios_set_text(x, "xmark")
    ios_style(x, "hidden", "1")
    ios_add(close, x)
    ios_set_label(close, "Close")
    ios_on(close, "tap", |v| println("closed"))
    ios_add(root, close)
    later(2000)
}

fn small_step()
{
    if g_step == 1 {
        // the letters: each size smaller than the one before
        let h0 = frame("Letters 0")[3]
        let h1 = frame("Letters 1")[3]
        let h2 = frame("Letters 2")[3]
        let h3 = frame("Letters 3")[3]
        check(format("title, title2, title3, headline: {h0} {h1} {h2} {h3} tenths of points high"),
            h0 > h1 && h1 > h2 && h2 > h3 && h3 > 0)
        let c = test_ax("Close")
        check(format("a view that is pressed with a label and a symbol that is hidden is a button of that name: {c}"),
            str_starts(c, "1 button "))
        // the progress: filled in its color, the rest in the background
        let p = frame("progress-track")
        let q = frame("progress-tint")
        let px1 = p[0] + p[2] / 4
        let px2 = p[0] + p[2] * 3 / 4
        let py = p[1] + p[3] / 2
        let qx = q[0] + q[2] / 4
        let qy = q[1] + q[3] / 2
        // the picture shown whole, 150 by 100 in the middle of its frame
        // of 200 (VoiceOver's frame is the picture's), with round corners
        // of 20 points
        let w = frame("whole")
        let ww = w[2]
        let wh = w[3]
        check(format("the picture shown whole is 150 by 100 points: {ww} {wh}"),
            ww >= 1495 && ww <= 1505 && wh >= 995 && wh <= 1005)
        let wx0 = w[0] + 10
        let wy0 = w[1] + 10
        let wx1 = w[0] + 50
        let wy1 = w[1] + w[3] / 2
        let wx2 = w[0] + w[2] - 10
        let wy2 = w[1] + w[3] - 10
        let wx3 = w[0] - 50
        println(format("shot small px {px1} {py} #e02020 {px2} {py} #20c040 {qx} {qy} #e02020 {wx0} {wy0} root {wx1} {wy1} #e02020 {wx2} {wy2} root {wx3} {wy1} root"))
        later(1500)
    } else {
        finish()
    }
}

// --- a bar of tabs that the keyboard covers (60 g) ---

fn tabs_page()
{
    let root = ios_root()
    ios_style(root, "padding", "0")
    ios_style(root, "background", "#f9f6f0/#182136")
    let screen = ios_new("column")
    mut g_talk = ios_new("talk")
    for i in 0..5 {
        let t = text(g_talk, format("message {i}"))
    }
    ios_add(screen, g_talk)
    let talkbar = ios_new("bar")
    mut g_field = ios_new("field")
    ios_style(g_field, "lines", "1 6")
    ios_set_label(g_field, "Message")
    ios_add(talkbar, g_field)
    let send = ios_new("button")
    ios_set_text(send, "Send")
    ios_add(talkbar, send)
    ios_add(screen, talkbar)
    ios_add(root, screen)
    let tabs = ios_new("bar")
    ios_style(tabs, "keyboard", "over")
    let names = ["Home", "Talk", "Me"]
    for i in 0..3 {
        let b = ios_new("button")
        ios_set_text(b, names[i])
        ios_add(tabs, b)
    }
    ios_add(root, tabs)
    later(2000)
}

fn tabs_step()
{
    if g_step == 1 {
        println("shot tabs-first px")
        let home = test_ax("Home")
        let field = frame("Message")
        let tab = frame("Talk")
        check(format("the tabs are there while the keyboard is away: {home}"), str_starts(home, "1 button "))
        check("the field of the screen is above the tabs", field[3] > 0 && field[1] + field[3] < tab[1])
    } else if g_step == 2 {
        ios_focus(g_field)
    } else if g_step == 3 {
        println("shot tabs-up px")
        let up = keyboard_up()
        check("the keyboard is up for the field", up)
        // the tabs stay at the bottom of the screen, under the keys, and
        // the bar of the field stands on the keys: 8 points below the field
        let top = tenths(ios_info("height"), 0) - tenths(test_keyboard(), 1)
        let home = test_ax("Home")
        let tabs = tenths(home, 3)
        check(format("the tabs are under the keyboard: {home}, the keys from {top}"), tabs >= top)
        let field = frame("Message")
        let bottom = field[1] + field[3] + 80
        check(format("the bar of the field stands on the keyboard: its end {bottom}, the keys from {top}"),
            bottom >= top - 15 && bottom <= top + 15)
    } else if g_step == 4 {
        ios_focus(0)
    } else {
        println("shot tabs-away px")
        let home = test_ax("Home")
        let field = frame("Message")
        let tab = frame("Talk")
        check(format("the tabs are back when the keyboard went: {home}"), str_starts(home, "1 button "))
        check("and the field above them again", field[3] > 0 && field[1] + field[3] < tab[1])
        let t = ios_after(1500, |x| finish())
        return
    }
    later(1500)
}

fn main() (r: i64)
{
    mut r = 0
    let w = ios_info("width")
    println(__str_cat("screen ", w))
    mut g_page = test_env("ALANG_TEST_GROUND")
    if str_eq(g_page, "bar") {
        bar_page()
    } else if str_eq(g_page, "behind") {
        behind_page()
    } else if str_eq(g_page, "small") {
        small_page()
    } else {
        mut g_page = "tabs"
        tabs_page()
    }
}
