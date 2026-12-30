// A test of lib/ios.al and AlangKit (ios/AlangKit) in the iOS simulator.
// The app checks what each function does to the views, the screens, the
// canvas and the timers, and the passkeys of Passkey.swift against
// lib/passkey.al (the test vector "ES256 Credential with No Attestation"
// of WebAuthn Level 3), prints a line for each check that fails and
// "N of N checks passed", and ends with status 0 when all passed.  When
// the variable ALANG_TEST_SERVER of its environment is the address of the
// server of lib/tests/net_serve.js ("http://127.0.0.1:18961"), it also
// checks the requests and the WebSocket (the app then needs --local).
// selfhost/tests/run_ios_tests.sh builds and runs it:
//
//   ios/alang-app.sh lib/tests/ios_test.al OUT ios/app/AlangApp.swift \
//       lib/tests/ios_test.swift
//   xcrun simctl install booted OUT/Ios_test.app
//   xcrun simctl launch --console-pty booted org.alang.ios_test

import "lib/ios.al"
import "lib/str.al"
import "lib/passkey.al"
import "lib/time.al"
import "lib/os.al"
import "lib/sha256.al"

// the hooks of ios_test.swift
extern fn test_describe(v: i64) (r: string)
extern fn test_event(v: i64, name: string, x: f64, y: f64, arg: i64)
extern fn test_color(text: string) (r: string)
extern fn test_font(text: string) (r: string)
extern fn test_env(name: string) (r: string)
extern fn test_passkey_options(kind: string, json: string) (r: string)
extern fn test_passkey_registration(id: [u8], client: [u8], ao: [u8]) (r: string)
extern fn test_passkey_assertion(id: [u8], client: [u8], auth: [u8], sig: [u8], user: [u8]) (r: string)

let g_checks: i64 = 0
let g_failed: i64 = 0
let g_waiting: i64 = 0

fn check(name: string, ok: bool)
{
    mut g_checks = g_checks + 1
    if !ok {
        mut g_failed = g_failed + 1
        println(__str_cat("FAIL: ", name))
    }
}

// The same text, or a line with both.
fn same(name: string, got: string, want: string)
{
    let ok = __str_eq(got, want) == 1
    check(name, ok)
    if !ok {
        println(__str_cat("  got:  ", got))
        println(__str_cat("  want: ", want))
    }
}

fn finish()
{
    if g_waiting == 0 {
        print(g_checks - g_failed)
        print(" of ")
        print(g_checks)
        println(" checks passed")
        if g_failed > 0 {
            __os_exit(1)
        }
        __os_exit(0)
    }
}

fn done()
{
    mut g_waiting = g_waiting - 1
    finish()
}

// --- a secret that opens only for the person (request 59) ---

let g_guard_answered: i64 = 0

// In a start of its own: run_ios_tests.sh enrolls a face in the
// simulator, and shows it (pearl.match) three seconds after "note:
// asking".
fn test_guard()
{
    let e = ios_secret_drop("alang.guarded", "")
    check("a guarded secret is kept", ios_secret_guard("alang.guarded", str_bytes("the whole identity")))
    let out: [u8] = make([u8], 64)
    check("ios_secret does not give its bytes", ios_secret("alang.guarded", "", out) == IOS_GUARDED && out[0] == 0)
    println("note: asking")
    mut g_waiting = g_waiting + 1
    ios_secret_ask("alang.guarded", "Open the wallet", |ok| {
        mut g_guard_answered = 1
        let m: [u8] = ios_message()
        check("ios_secret_ask gives its bytes after the question", ok == 1 && str_eq(str_from(m), "the whole identity"))
        // a secret that is not guarded is none for ios_secret_ask
        check("a plain secret", ios_secret_set("alang.plain", str_bytes("plain"), ""))
        ios_secret_ask("alang.plain", "", |plain| {
            check("ios_secret_ask of a secret that is not guarded: none", plain == -1)
            let e2 = ios_secret_drop("alang.plain", "")
            check("a guarded secret is dropped", ios_secret_drop("alang.guarded", ""))
            ios_secret_ask("alang.guarded", "", |gone| {
                check("ios_secret_ask after the drop: none", gone == -1)
                done()
            })
        })
    })
    ios_after(2000, |t| check("no answer before the question was answered", g_guard_answered == 0))
}

// --- the files themselves of what was picked or taken (request 57) ---

extern fn test_pick_file(path: string, name: string)
extern fn test_notes(data: [u8]) (r: string)
extern fn test_camera_file(path: string) (r: string)

// The bytes of file i, read with ios_file_read in pieces of 1000.
fn file_bytes(i: i64) (r: [u8])
{
    let size = ios_file_size(i)
    if size < 0 { mut size = 0 }
    mut r = make([u8], size)
    let piece: [u8] = make([u8], 1000)
    let at: i64 = 0
    while at < size {
        let n = ios_file_read(i, at, piece)
        if n <= 0 { break }
        for k in 0..n { mut r[at + k] = piece[k] }
        mut at = at + n
    }
    free(piece)
}

fn same_bytes(a: [u8], b: [u8]) (yes: bool)
{
    mut yes = a.len == b.len
    if !yes { return }
    for i in 0..a.len {
        if a[i] != b[i] {
            mut yes = false
            return
        }
    }
}

// lib/tests/pictures/place.heic: 640 by 480, written with ImageIO as an
// iPhone writes a photo, with a place (35.68123 N, 139.76712 E), the
// model "test camera" and the time it was taken in its notes.
fn test_picked_files()
{
    let folder = test_env("ALANG_TEST_PICTURES")
    if str_len(folder) == 0 { return }
    let path = format("{folder}/place.heic")
    let original = os_read_file(path)
    same("the photo has its place in its Exif", test_notes(original),
        "place 35.68123 139.76712, model test camera, taken 2026:12:29 10:20:30")
    test_pick_file(path, "IMG_0001")
    same("a picked photo's file: its name ends as the file does", ios_file_name(0), "IMG_0001.heic")
    check("its size", ios_file_size(0) == original.len)
    check("its bytes, as they were picked", same_bytes(file_bytes(0), original))
    check("no second file", ios_file_size(1) == -1 && str_len(ios_file_name(1)) == 0)
    // what goes to others has none of it
    mut g_waiting = g_waiting + 1
    ios_picture_open(0, 0, |ok| {
        let (w, h) = ios_picture_size()
        let rgba: [u8] = make([u8], w * h * 4)
        check("the photo opens", ok == 1 && w == 640 && h == 480 && ios_picture_rgba(rgba))
        ios_jpeg(rgba, w, h, 80, |made| {
            let j: [u8] = ios_answer_data()
            same("what ios_jpeg makes of it has no Exif", test_notes(j), "none")
            check("nor any other note", jpeg_plain(j))
            done()
        })
    })
    // the camera's picture as a file: HEIC with the camera's notes
    let made = test_camera_file(path)
    check("the camera's picture: a file of HEIC", str_ends(made, ".heic"))
    same("with the camera's notes, and no place", test_notes(os_read_file(made)),
        "model test camera, taken 2026:12:29 10:20:30")
}

// --- what a view says (request 56D) ---

extern fn test_insets(text: string) (r: string)
extern fn test_border(text: string) (r: string)
extern fn test_weight(text: string) (yes: bool)
extern fn test_flow(sizes: string, width: f64, spacing: f64, align: string) (r: string)
extern fn test_focus() (v: i64)

fn test_looks()
{
    // padding: top leading bottom trailing
    same("padding: one number", test_insets("8"), "8 8 8 8")
    same("padding: above and below, then the sides", test_insets("8 16"), "8 16 8 16")
    same("padding: three numbers", test_insets("8 16 4"), "8 16 4 16")
    same("padding: four, top right bottom left", test_insets("1 2 3 4"), "1 4 3 2")
    same("padding: not a number", test_insets("8 x"), "none")
    same("padding: five numbers", test_insets("1 2 3 4 5"), "none")
    same("border: a width and a color of light and dark", test_border("1 #d0d6da/#30383d"), "1 208 214 218 1")
    same("border: a color with spaces", test_border("0.5 rgb(0 0 255)"), "0.5 0 0 255 1")
    same("border: no color", test_border("2"), "none")
    check("weight: the four", test_weight("regular") && test_weight("medium") && test_weight("semibold") && test_weight("bold"))
    check("weight: another", !test_weight("heavy"))
    // a flow: two lines of 210 and 160 points in 260, 10 apart
    same("flow: lines at the leading side", test_flow("100x20 100x30 100x20 50x10", 260.0, 10.0, "leading"),
        "0,5 110,0 0,40 110,45 / 210x60")
    same("flow: lines in the middle", test_flow("100x20 100x30 100x20 50x10", 260.0, 10.0, "center"),
        "25,5 135,0 50,40 160,45 / 210x60")
    same("flow: at the trailing side", test_flow("100x20 50x10", 200.0, 10.0, "trailing"), "40,0 150,5 / 160x20")
    same("flow: one wider than the row has a line of its own", test_flow("50x10 300x20 50x10", 260.0, 10.0, "leading"),
        "0,0 0,20 0,50 / 300x60")
    same("flow: nothing", test_flow("", 260.0, 10.0, "leading"), " / 0x0")
    same("flow: at the top of their line", test_flow("100x20 100x30 100x20 50x10", 260.0, 10.0, "top"),
        "0,0 110,0 0,40 110,40 / 210x60")
    same("flow: at the bottom of their line", test_flow("100x20 100x30 100x20 50x10", 260.0, 10.0, "bottom"),
        "0,10 110,0 0,40 110,50 / 210x60")
    // the grey text of a field apart from its label
    let named = ios_new("field")
    ios_set_label(named, "Message to Alice")
    ios_set_hint(named, "Write a message")
    same("ios_set_hint", test_describe(named), "field label=\"Message to Alice\" hint=\"Write a message\"")
    ios_remove(named)
    // the cursor, for a field that is not on the screen yet (no keyboard
    // comes up here: lib/tests/ios_views.al shows one)
    let field = ios_new("field")
    ios_focus(field)
    check("ios_focus: the field", test_focus() == field)
    ios_focus(0)
    check("ios_focus(0): none", test_focus() == 0)
    ios_remove(field)
    // the size of the window and of the letters
    let w = ios_info("width")
    let h = ios_info("height")
    check("ios_info: the width of the window", str_len(w) > 0 && !str_eq(w, "0"))
    check("ios_info: its height", str_len(h) > 0 && !str_eq(h, "0"))
    same("ios_info: the usual size of the letters", ios_info("letters"), "100")
    ios_say("checked")
}

// --- the languages of the app (ios/alang-app.sh --strings) ---

extern fn test_localized(key: string) (r: string)
extern fn test_localization() (r: string)

// The texts of lib/tests/ios_strings in the language lang, which the
// app was started in (-AppleLanguages).
fn test_strings(lang: string)
{
    same("the language the app runs in", test_localization(), lang)
    if str_eq(lang, "ja") {
        same("what iOS asks for the camera, in Japanese", test_localized("NSCameraUsageDescription"),
            "lib/ios.alの試験で、QRコードを読み取り、写真を撮ります。")
        same("the name below the icon, in Japanese", test_localized("CFBundleDisplayName"), "alangテスト")
    } else {
        same("what iOS asks for the camera, in English", test_localized("NSCameraUsageDescription"),
            "The test of lib/ios.al reads QR codes and takes pictures.")
        same("the name below the icon, in English", test_localized("CFBundleDisplayName"), "AlangTest")
    }
    same("the languages the person has set, as the app sees them", ios_info("languages"), lang)
}

// --- the main thread, from another one (ios_main) ---

extern fn test_on_main() (yes: bool)

const MAIN_CALLS = 1000

let g_main_next: i64 = 0     // the number that the next call should have
let g_main_wrong: i64 = 0    // calls out of their order
let g_main_off: i64 = 0      // calls not on the main thread

// A thread of its own that asks for MAIN_CALLS calls on the main thread,
// each with its number.
fn main_caller(x: i64)
{
    for i in 0..MAIN_CALLS {
        ios_main(|y| {
            if i != g_main_next { mut g_main_wrong = g_main_wrong + 1 }
            if !test_on_main() { mut g_main_off = g_main_off + 1 }
            mut g_main_next = g_main_next + 1
            if g_main_next == MAIN_CALLS {
                check("ios_main: a thousand calls of another thread, in their order", g_main_wrong == 0)
                check("ios_main: each on the main thread", g_main_off == 0)
                done()
            }
        })
    }
}

let g_main_early: i64 = 0

fn test_main_thread()
{
    ios_main(|y| { mut g_main_early = 1 })
    check("ios_main: not in the call that asks for it", g_main_early == 0)
    mut g_waiting = g_waiting + 1
    check("ios_main: a thread that calls it", ios_thread(main_caller, 0))
}

// --- views ---

fn test_views()
{
    let root = ios_root()
    check("the root is 0", root == 0)
    let a = ios_new("column")
    let b = ios_new("text")
    let c = ios_new("button")
    check("new views have numbers", a > 0 && b > a && c > b)
    ios_add(root, a)
    ios_add(a, b)
    ios_add(a, c)
    check("count", ios_count(a) == 2)
    check("first child", ios_child(a, 0) == b)
    check("second child", ios_child(a, 1) == c)
    check("no third child", ios_child(a, 2) == 0)
    check("no child -1", ios_child(a, -1) == 0)
    check("a text has no children", ios_count(b) == 0)
    check("an unknown view has none", ios_count(9999) == 0)

    // a view is in one place: adding it again moves it
    ios_add(a, b)
    check("moved to the end", ios_child(a, 1) == b && ios_count(a) == 2)
    let d = ios_new("row")
    ios_add(a, d)
    ios_add(d, c)
    check("moved into another", ios_count(a) == 2 && ios_child(d, 0) == c)
    // a view cannot go into itself or into one inside it
    ios_add(c, a)
    check("not into one inside it", ios_count(c) == 0 && ios_count(a) == 2)
    ios_add(a, a)
    check("not into itself", ios_count(a) == 2)
    ios_add(a, root)
    check("the root goes nowhere", ios_count(a) == 2)

    ios_remove(d)
    check("removed", ios_count(a) == 1 && ios_child(a, 0) == b)
    check("its children are gone too", ios_count(d) == 0)
    ios_set_text(c, "gone")
    same("a removed view keeps no text", ios_text(c), "")
    ios_clear(a)
    check("cleared", ios_count(a) == 0)
    ios_remove(a)
    check("the root is empty again", ios_count(root) == 0)

    // texts
    let t = ios_new("text")
    same("no text yet", ios_text(t), "")
    ios_set_text(t, "Grüße, 世界 🌸")
    same("text comes back", ios_text(t), "Grüße, 世界 🌸")
    ios_set_text(t, "")
    same("empty text", ios_text(t), "")
    ios_remove(t)
}

fn test_values()
{
    let s = ios_new("slider")
    same("a slider goes from 0 to 100", test_describe(s), "slider value=0 range=0..100")
    ios_set_value(s, 42.5)
    check("value", ios_value(s) == 42.5)
    ios_set_range(s, 10.0, 20.0)
    ios_set_range(s, 5.0, 5.0)
    ios_set_range(s, 9.0, 1.0)
    ios_set_step(s, 0.5)
    ios_set_step(s, 0.0 - 1.0)
    same("range and step", test_describe(s), "slider value=42.5 range=10..20 step=0.5")

    let st = ios_new("stepper")
    same("a stepper counts by 1 to 100", test_describe(st), "stepper value=0 range=0..100 step=1")

    let p = ios_new("picker")
    ios_set_text(p, "Size")
    ios_set_options(p, "S\nM\n\nL")
    ios_set_value(p, 1.0)
    same("options", test_describe(p), "picker \"Size\" value=1 options=S|M||L")
    ios_set_options(p, "")
    same("no options", test_describe(p), "picker \"Size\" value=1")

    let b = ios_new("button")
    ios_set_text(b, "Go")
    ios_set_label(b, "Go on")
    ios_set_enabled(b, false)
    ios_style(b, "font", "headline")
    ios_style(b, "color", "red")
    same("label, off, styles", test_describe(b),
        "button \"Go\" label=\"Go on\" disabled color=red font=headline")
    ios_set_enabled(b, true)
    ios_style(b, "color", "blue")
    same("on again", test_describe(b), "button \"Go\" label=\"Go on\" color=blue font=headline")

    let list = ios_new("list")
    let sec = ios_new("section")
    ios_set_text(sec, "Things")
    ios_add(list, sec)
    let tog = ios_new("toggle")
    ios_set_text(tog, "On")
    ios_set_value(tog, 1.0)
    ios_add(sec, tog)
    same("a list", test_describe(list), "list\n  section \"Things\"\n    toggle \"On\" value=1")
    ios_remove(list)
    check("the toggle went with it", ios_count(sec) == 0)
    ios_remove(s)
    ios_remove(st)
    ios_remove(p)
    ios_remove(b)
}

// --- events ---

let g_taps: i64 = 0
let g_last: i64 = 0

fn test_events()
{
    let b = ios_new("button")
    let n = 5
    ios_on(b, "tap", |v| {
        mut g_taps = g_taps + n
        mut g_last = v
    })
    same("a handler", test_describe(b), "button on=tap")
    test_event(b, "tap", 0.0, 0.0, 0)
    check("tap: the closure ran with what it took", g_taps == 5)
    check("tap: it was given the view", g_last == b)
    test_event(b, "change", 0.0, 0.0, 0)
    check("no handler, nothing", g_taps == 5)
    ios_on(b, "tap", 0)
    same("no handler", test_describe(b), "button")
    test_event(b, "tap", 0.0, 0.0, 0)
    check("a handler that is gone", g_taps == 5)

    // a list that deletes is given the row
    let list = ios_new("list")
    let row = ios_new("text")
    ios_add(list, row)
    ios_on(list, "delete", |r| {
        mut g_last = r
        ios_remove(r)
    })
    test_event(list, "delete", 0.0, 0.0, row)
    check("delete: the row", g_last == row && ios_count(list) == 0)

    // touches on a canvas
    let c = ios_new("canvas")
    ios_on(c, "touchmove", |v| {
        mut g_taps = i64(ios_x() * 10.0 + ios_y())
    })
    test_event(c, "touchmove", 3.5, 4.0, 0)
    check("touch: x and y", g_taps == 39)
    ios_remove(list)
    ios_remove(b)
    ios_remove(c)
}

// --- screens ---

let g_closed: i64 = 0
let g_answer: i64 = -1

fn test_screens()
{
    let root = ios_root()
    same("the root", test_describe(root), "column padding=16")
    ios_set_title("Test")
    let s = ios_new("column")
    ios_on(s, "close", |v| {
        mut g_closed = g_closed + 1
    })
    ios_push(s, "Second")
    ios_push(s, "Again")
    same("pushed once", test_describe(root), "title \"Test\"\npush \"Second\"\ncolumn padding=16")
    ios_alert("Sure?", "Really", |ok| {
        mut g_answer = ok
    })
    same("an alert", test_describe(root),
        "title \"Test\"\npush \"Second\"\nalert \"Sure?\" \"Really\"\ncolumn padding=16")
    let s2 = ios_new("column")
    ios_push(s2, "Third")
    ios_remove(s)
    same("removing a screen takes those above it", test_describe(root),
        "title \"Test\"\nalert \"Sure?\" \"Really\"\ncolumn padding=16")
    ios_pop()

    // a screen that goes away gets close, once the screen shows it
    let s3 = ios_new("column")
    ios_on(s3, "close", |v| {
        mut g_closed = g_closed + 10
    })
    ios_push(s3, "Fourth")
    mut g_waiting = g_waiting + 1
    ios_after(800, |t| {
        ios_pop()
        ios_after(800, |t2| {
            check("close after pop", g_closed == 10)
            same("no screens", test_describe(0), "title \"Test\"\nalert \"Sure?\" \"Really\"\ncolumn padding=16")
            done()
        })
    })
}

// --- canvas ---

fn test_canvas()
{
    let c = ios_new("canvas")
    ios_fill_rect(c, 0.0, 0.0, 10.0, 10.0, "red")
    same("no drawing before its size", test_describe(c), "canvas")
    ios_canvas(c, 100, 50)
    ios_fill_rect(c, 10.0, 10.0, 20.0, 20.0, "red")
    ios_fill_circle(c, 50.0, 25.0, 5.0, "#00ff00")
    ios_line(c, 0.0, 0.0, 100.0, 50.0, 2.0, "rgb(0 0 255 / 50%)")
    ios_draw_text(c, "hi", 5.0, 40.0, "bold 12px", "white")
    ios_line(c, 0.0, 0.0, 1.0, 1.0, 1.0, "no such color")
    same("four shapes", test_describe(c), "canvas canvas=100x50 drawing=4")
    ios_fill_rect(c, 0.0, 0.0, 100.0, 50.0, "rgba(0,0,0,0.5)")
    same("a rect that lets through adds", test_describe(c), "canvas canvas=100x50 drawing=5")
    ios_fill_rect(c, 0.0 - 1.0, 0.0, 120.0, 60.0, "black")
    same("a rect over all clears", test_describe(c), "canvas canvas=100x50 drawing=1")
    let px = make([u8], 100 * 50 * 4)
    ios_pixels(c, px)
    same("pixels clear the shapes", test_describe(c), "canvas canvas=100x50 pixels")
    ios_fill_circle(c, 1.0, 1.0, 1.0, "white")
    same("shapes over pixels", test_describe(c), "canvas canvas=100x50 pixels drawing=1")
    let small = make([u8], 16)
    ios_canvas(c, 4, 4)
    ios_pixels(c, small)
    ios_pixels(c, px)
    same("pixels of a smaller size, too many is fine", test_describe(c), "canvas canvas=4x4 pixels")
    ios_canvas(c, 2, 2)
    ios_pixels(c, small)
    ios_canvas(c, 4, 4)
    ios_pixels(c, make([u8], 8))
    same("too few pixels do nothing", test_describe(c), "canvas canvas=4x4")
    ios_remove(c)

    same("#rgb", test_color("#f00"), "255 0 0 1")
    same("#rrggbbaa", test_color("#336699cc"), "51 102 153 0.8")
    same("rgb with commas", test_color("rgb(10, 20, 30)"), "10 20 30 1")
    same("rgb with a slash", test_color("rgb(56 189 248 / 60%)"), "56 189 248 0.6")
    same("rgba", test_color("rgba(0,0,0,0.5)"), "0 0 0 0.5")
    same("a name", test_color("Teal"), "0 128 128 1")
    same("transparent", test_color("transparent"), "0 0 0 0")
    same("not a color", test_color("nonsense"), "none")
    same("not a number", test_color("#12345g"), "none")

    same("a size", test_font("bold 12px"), "12 bold upright default")
    same("the default", test_font(""), "16 regular upright default")
    same("mono", test_font("italic 20pt mono"), "20 regular italic monospaced")
    same("700", test_font("700 9px serif"), "9 bold upright serif")
}

// --- time ---

let g_ticks: i64 = 0
let g_every: i64 = 0

fn test_time()
{
    mut g_waiting = g_waiting + 3
    let t = ios_after(100, |now| {
        check("after: later than asked", now >= 100)
        done()
    })
    let gone = ios_after(50, |now| {
        check("a stopped timer does not run", false)
    })
    ios_stop(gone)
    check("timers have numbers", t > 0 && gone > t)
    mut g_every = ios_every(30, |now| {
        mut g_ticks = g_ticks + 1
        if g_ticks == 3 {
            ios_stop(g_every)
            ios_after(200, |n| {
                check("every: stopped at 3", g_ticks == 3)
                done()
            })
        }
    })
    ios_frame(|now| {
        check("frame: a time", now > 0)
        done()
    })
}

fn test_data()
{
    check("save", ios_save("test", "line 1\nline 2 ü"))
    same("load", ios_load("test"), "line 1\nline 2 ü")
    same("nothing saved", ios_load("no such name"), "")
    ios_save("test", "")
    same("saved empty", ios_load("test"), "")
    // names: localhost is 127.0.0.1 or ::1, an address is itself
    let local: string = ios_resolve("localhost")
    check("resolve localhost", str_find(local, "127.0.0.1", 0) >= 0 || str_find(local, "::1", 0) >= 0)
    same("resolve an address", ios_resolve("192.0.2.1"), "192.0.2.1")
    same("resolve no name", ios_resolve("no-such-name.invalid"), "")
}

// --- passkeys ---

// The bytes of a text in hex.
fn unhex(t: string) (r: [u8]) {
    let n: i64 = str_len(t) / 2
    mut r = make([u8], n)
    for i in 0..n {
        let hi: i64 = str_at(t, 2 * i)
        let lo: i64 = str_at(t, 2 * i + 1)
        if hi >= 'a' { mut hi = hi - 'a' + 10 } else { mut hi = hi - '0' }
        if lo >= 'a' { mut lo = lo - 'a' + 10 } else { mut lo = lo - '0' }
        mut r[i] = u8(hi * 16 + lo)
    }
}

fn text_of(b: *Buf) (r: string) {
    mut r = str_from(buf_view(b))
}

// A challenge of the test in place of one that rp made.
fn put_challenge(rp: *PasskeyRp, kind: i64, c: [u8], user: [u8]) {
    let made: [u8] = pk_pending_add(rp, kind, user)
    for i in 0..32 {
        mut made[i] = c[i]
    }
}

// What Passkey.swift reads of the options of lib/passkey.al, and what it
// writes of what iOS gives (here the test vector "ES256 Credential with No
// Attestation" of WebAuthn Level 3), which lib/passkey.al takes; then a
// request of iOS itself for a domain that does not name this app, which
// must end with a reason.
fn test_passkey()
{
    let rp: *PasskeyRp = passkey_rp("example.org", "Example", "https://example.org")
    let b = make(Buf)
    buf_init(b, 1024)
    let user: [u8] = [1, 2, 3, 4, 5]
    let ids: [[u8]] = make([[u8]], 1)
    mut ids[0] = [9, 9, 9]
    passkey_register_options(rp, b, user, "ann", "Ann Example", ids)
    let o: string = test_passkey_options("create", text_of(b))
    check("passkey: the options of a new passkey are read", str_starts(o, "example.org ")
        && str_ends(o, " 0102030405 ann Ann Example [090909] preferred none"))
    buf_clear(b)
    passkey_login_options(rp, b, user, ids)
    let o2: string = test_passkey_options("get", text_of(b))
    check("passkey: the options of a sign-in are read", str_starts(o2, "example.org ") && str_ends(o2, " [090909] preferred"))
    same("passkey: options that are not JSON", test_passkey_options("get", "{"), "none")

    let id: [u8] = unhex("f91f391db4c9b2fde0ea70189cba3fb63f579ba6122b33ad94ff3ec330084be4")
    put_challenge(rp, PK_REGISTER, unhex("00c30fb78531c464d2b6771dab8d7b603c01162f2fa486bea70f283ae556e130"), user)
    let json: string = test_passkey_registration(id, unhex("7b2274797065223a22776562617574686e2e637265617465222c226368616c6c656e6765223a22414d4d507434557878475453746e63647134313759447742466938767049612d7077386f4f755657345441222c226f726967696e223a2268747470733a2f2f6578616d706c652e6f7267222c2263726f73734f726967696e223a66616c73652c22657874726144617461223a22636c69656e74446174614a534f4e206d617920626520657874656e6465642077697468206164646974696f6e616c206669656c647320696e20746865206675747572652c207375636820617320746869733a20426b5165446a646354427258426941774a544c453551227d"), unhex("a363666d74646e6f6e656761747453746d74a068617574684461746158a4bfabc37432958b063360d3ad6461c9c4735ae7f8edd46592a5e0f01452b2e4b559000000008446ccb9ab1db374750b2367ff6f3a1f0020f91f391db4c9b2fde0ea70189cba3fb63f579ba6122b33ad94ff3ec330084be4a5010203262001215820afefa16f97ca9b2d23eb86ccb64098d20db90856062eb249c33a9b672f26df61225820930a56b87a2fca66334b03458abf879717c12cc68ed73290af2e2664796b9220"))
    let cred = make(PasskeyCred)
    let e: i64 = passkey_register(rp, str_bytes(json), cred)
    check("passkey: lib/passkey.al takes the registration that Passkey.swift writes", e == PK_OK)
    if e != PK_OK { println(rp.why) }
    check("passkey: with the transports of a passkey of the device", str_eq(cred.transports, "internal,hybrid"))
    put_challenge(rp, PK_LOGIN, unhex("39c0e7521417ba54d43e8dc95174f423dee9bf3cd804ff6d65c857c9abf4d408"), user)
    let json2: string = test_passkey_assertion(id, unhex("7b2274797065223a22776562617574686e2e676574222c226368616c6c656e6765223a224f63446e55685158756c5455506f334a5558543049393770767a7a59425039745a63685879617630314167222c226f726967696e223a2268747470733a2f2f6578616d706c652e6f7267222c2263726f73734f726967696e223a66616c73657d"), unhex("bfabc37432958b063360d3ad6461c9c4735ae7f8edd46592a5e0f01452b2e4b51900000000"), unhex("3046022100f50a4e2e4409249c4a853ba361282f09841df4dd4547a13a87780218deffcd380221008480ac0f0b93538174f575bf11a1dd5d78c6e486013f937295ea13653e331e87"), user)
    let a = make(PasskeyAssertion)
    mut e = passkey_login_read(rp, str_bytes(json2), a)
    if e == PK_OK { mut e = passkey_login(rp, a, cred) }
    check("passkey: lib/passkey.al takes the sign-in that Passkey.swift writes", e == PK_OK)
    if e != PK_OK { println(rp.why) }

    // iOS itself: it has passkeys
    mut g_waiting = g_waiting + 1
    ios_passkey_ready(|bits| {
        check("passkey: ready", (bits & 1) == 1)
        done()
    })
    // a request for a domain that does not name this app ends with a
    // reason (an app without the entitlement of the domain)
    buf_clear(b)
    passkey_register_options(rp, b, user, "ann", "Ann Example", ids[0..0])
    mut g_waiting = g_waiting + 1
    ios_passkey_create(text_of(b), |ok| {
        check("passkey: a request of an app that the domain does not name fails", ok == 0)
        check("passkey: with a reason", str_len(ios_answer()) > 0)
        println(__str_cat("note: iOS said ", ios_answer()))
        // then options that are not right, which end at once
        ios_passkey_get("not json", false, |ok2| {
            check("passkey: options that are not JSON fail", ok2 == 0 && str_starts(ios_answer(), "TypeError"))
            done()
        })
    })
}

// --- requests and WebSocket, with the server of net_serve.js ---

let g_message: [u8]
let g_echoes: i64 = 0

fn test_requests(base: string)
{
    let none: [u8] = make([u8], 1)
    mut g_waiting = g_waiting + 6
    ios_request("POST", __str_cat(base, "/echo"), "X-Token: abc\nContent-Type: text/plain", str_bytes("hello, server"), |status| {
        check("POST: the status", status == 201)
        same("POST: the text", ios_answer(), "HELLO, SERVER")
        same("POST: a header of the answer", ios_answer_header("x-got"), "POST abc text/plain")
        same("POST: no such header", ios_answer_header("x-none"), "")
        let d: [u8] = ios_answer_data()
        check("POST: the bytes", d.len == 13 && d[0] == 'H' && d[12] == 'R')
        done()
    })
    ios_request("GET", __str_cat(base, "/bytes"), "", none[0..0], |status| {
        check("GET: the status", status == 200)
        let d: [u8] = ios_answer_data()
        let bad: i64 = 0
        for i in 0..d.len {
            if d[i] != i % 256 { mut bad = bad + 1 }
        }
        check("GET: 1000 bytes of every value", d.len == 1000 && bad == 0)
        same("GET: its type", ios_answer_header("Content-Type"), "application/octet-stream")
        done()
    })
    ios_request("DELETE", __str_cat(base, "/item/7"), "", none[0..0], |status| {
        check("DELETE: the status", status == 204)
        same("DELETE: no text", ios_answer(), "")
        same("DELETE: what the server saw", ios_answer_header("x-got"), "DELETE /item/7")
        done()
    })
    ios_request("PUT", __str_cat(base, "/missing"), "", str_bytes("x"), |status| {
        check("a path that is not there", status == 404)
        same("... and its text", ios_answer(), "no")
        done()
    })
    // nothing listens at port 9 of this machine
    ios_request("POST", "http://127.0.0.1:9/", "", str_bytes("x"), |status| {
        check("no server: status 0", status == 0)
        same("no server: no text", ios_answer(), "")
        done()
    })
    ios_fetch(__str_cat(base, "/nothing/here"), |status| {
        check("ios_fetch", status == 404)
        same("ios_fetch: its text", ios_answer(), "no")
        done()
    })
}

fn ws_opened(ws: i64)
{
    check("send 1 byte", ios_ws_send(ws, g_message[0..1]))
    check("send 300 bytes", ios_ws_send(ws, g_message[0..300]))
    check("send 70000 bytes", ios_ws_send(ws, g_message))
}

fn ws_got(ws: i64)
{
    let m: [u8] = ios_message()
    let want: i64 = 1
    if g_echoes == 1 { mut want = 300 }
    if g_echoes == 2 { mut want = 70000 }
    check("the length of an echo", m.len == want)
    let bad: i64 = 0
    for i in 0..m.len {
        if m[i] != g_message[i] { mut bad = bad + 1 }
    }
    check("the bytes of an echo", bad == 0)
    mut g_echoes = g_echoes + 1
    if g_echoes == 3 { ios_ws_close(ws) }
}

fn ws_closed(ws: i64)
{
    check("three echoes before the close", g_echoes == 3)
    check("no send after the close", !ios_ws_send(ws, g_message[0..1]))
    done()
}

fn test_ws(base: string)
{
    mut g_message = make([u8], 70000)
    for i in 0..70000 {
        mut g_message[i] = (i * 7 + i / 300) % 256
    }
    mut g_waiting = g_waiting + 2
    // http://... is ws://... for a WebSocket
    let url: string = __str_cat(__str_cat("ws", str_part(base, 4, str_len(base))), "/ws")
    let ws: i64 = ios_ws(url, ws_opened, ws_got, ws_closed)
    check("a WebSocket has a number", ws > 0)
    // an address that is none closes at once
    let none: i64 = ios_ws("not an address", |w| check("no open without an address", false), |w| check("no message", false), |w| {
        check("closed without an address", true)
        done()
    })
    check("... and has a number too", none > ws)
}

// --- for the apps: secrets, conversations, the place, copying ---

extern fn test_color_dark(text: string) (r: string)
extern fn test_pasteboard() (r: string)
extern fn test_backup(path: string) (r: string)
extern fn test_zone_minutes(s: i64) (m: i64)

let g_thread_secret: i64 = 0

fn secret_thread(x: i64)
{
    let out: [u8] = make([u8], 8)
    let n = ios_secret("alang.test", "", out)
    let r = 0
    if n == 3 && out[0] == 'n' && out[2] == 'w' { mut r = 1 } else { mut r = 2 }
    __atomic_store(g_thread_secret, r)
}

fn test_secrets()
{
    let e = ios_secret_drop("alang.test", "")
    let out: [u8] = make([u8], 16)
    check("no secret yet", ios_secret("alang.test", "", out) == IOS_NONE)
    check("a secret is kept", ios_secret_set("alang.test", str_bytes("old secret"), ""))
    check("and read", ios_secret("alang.test", "", out) == 10 && out[0] == 'o' && out[9] == 't')
    check("a new value of it", ios_secret_set("alang.test", str_bytes("new"), ""))
    let small: [u8] = make([u8], 2)
    check("a room too small says the length", ios_secret("alang.test", "", small) == 3 && small[0] == 'n')
    check("the new value", ios_secret("alang.test", "", out) == 3 && out[2] == 'w')
    // from a thread of its own
    mut g_thread_secret = __malloc(8)
    __mem_store(g_thread_secret, 0)
    check("a thread for the secret", ios_thread(secret_thread, 0))
    mut g_waiting = g_waiting + 1
    ios_after(500, |t| {
        check("a secret read on a thread", __atomic_load(g_thread_secret) == 1)
        check("drop", ios_secret_drop("alang.test", ""))
        check("gone after drop", ios_secret("alang.test", "", out) == IOS_NONE)
        check("drop of nothing", ios_secret_drop("alang.test", ""))
        done()
    })
    // for the extension (ios_secret_ext.al), and for the next start of the
    // app (ALANG_TEST_AGAIN=1), which run_ios_tests.sh runs after this one
    check("a secret of the group", ios_secret_set("alang.shared", str_bytes("from the app"), "ALANGTEST1.org.alang.shared"))
    check("a secret for the next start", ios_secret_set("alang.stays", str_bytes("still here"), ""))
    // a folder out of backups
    let dir = __str_cat(ios_folder("support"), "/store")
    let made = __os_mkdir(dir, 448)
    check("a folder kept here", ios_keep_here(dir))
    let attr = test_backup(dir)
    check("it is in no backup", str_starts(attr, "1 "))
    // the simulator has no protection of files: "none" there
    check("and protected until the first unlock", str_eq(attr, "1 NSFileProtectionCompleteUntilFirstUserAuthentication")
        || str_eq(attr, "1 none"))
    check("nothing there: false", !ios_keep_here(__str_cat(dir, "/none")))
    // ios_confirm asks the person, so only when the test is told to
    // (ALANG_TEST_CONFIRM=1): the simulator shows its question of the code
    if str_eq(test_env("ALANG_TEST_CONFIRM"), "1") {
        mut g_waiting = g_waiting + 1
        ios_confirm("a test", |r| {
            println(__str_cat("note: ios_confirm gave ", __str_fmt_int(r)))
            done()
        })
    }
}

fn test_talk()
{
    let talk = ios_new("talk")
    let a = ios_new("text")
    ios_set_text(a, "a")
    let b = ios_new("text")
    ios_set_text(b, "b")
    let c = ios_new("text")
    ios_set_text(c, "c")
    ios_add(talk, b)
    ios_insert(talk, a, b)
    ios_insert(talk, c, 0)
    same("insert before and at the end", test_describe(talk), "talk\n  text \"a\"\n  text \"b\"\n  text \"c\"")
    ios_insert(talk, c, a)
    same("insert moves a view", test_describe(talk), "talk\n  text \"c\"\n  text \"a\"\n  text \"b\"")
    ios_acts(b, "Reply\nCopy\nDelete")
    ios_on(b, "act", |v| {
        check("an act with its number", ios_value(v) == 2)
    })
    same("acts", test_describe(b), "text \"b\" on=act acts=Reply|Copy|Delete")
    ios_set_value(b, 2)
    test_event(b, "act", 0, 0, 0)
    ios_acts(b, "")
    same("no acts", test_describe(b), "text \"b\" value=2 on=act")
    ios_scroll_to(talk, a)
    let bar = ios_new("bar")
    let field = ios_new("field")
    ios_style(field, "lines", "1 6")
    ios_add(bar, field)
    same("a bar with a field of lines", test_describe(bar), "bar\n  field lines=1 6")
    let text = ios_new("text")
    ios_style(text, "select", "1")
    ios_style(text, "color", "#ffffff/#101416")
    same("two colors: light", test_color("#ffffff/#101416"), "255 255 255 1")
    same("two colors: dark", test_color_dark("#ffffff/#101416"), "16 20 22 1")
    same("rgb with / is one color", test_color("rgb(0 0 255 / 50%)"), "0 0 255 0.5")
    same("a pair that is not one", test_color("#ffffff/nothing"), "none")
    let tabs = ios_new("tabs")
    let chats = ios_new("column")
    ios_style(chats, "tab", "Chats")
    ios_style(chats, "symbol", "message")
    ios_style(chats, "badge", "3")
    ios_add(tabs, chats)
    let date = ios_new("date")
    ios_set_value(date, 1767225600.0)
    ios_style(date, "date", "date")
    check("a day", ios_value(date) == 1767225600.0)
    // a sheet: shown, then taken away with "close"
    let sheet = ios_new("column")
    ios_sheet(sheet, "New")
    check("a sheet", str_find(test_describe(0), "sheet \"New\"", 0) >= 0)
    mut g_waiting = g_waiting + 1
    ios_on(sheet, "close", |v| {
        check("the sheet is gone", str_find(test_describe(0), "sheet", 0) < 0)
        done()
    })
    ios_after(300, |t| ios_pop())
}

fn test_place()
{
    let langs = ios_info("languages")
    check("languages", str_len(langs) >= 2)
    let hours = ios_info("hours")
    check("hours", str_eq(hours, "12") || str_eq(hours, "24"))
    check("a zone", str_len(ios_info("zone")) > 0)
    println(__str_cat(__str_cat("note: zone ", ios_info("zone")), __str_cat(", languages ", langs)))
    // lib/time.al and Foundation agree, on both sides of the changes of
    // summer time of 2026 in Europe and in the United States
    let bad = 0
    let moments: [i64] = make([i64], 8)
    mut moments[0] = time_days(2026, 3, 29) * 86400 + 3600
    mut moments[1] = time_days(2026, 10, 25) * 86400 + 3600
    mut moments[2] = time_days(2026, 3, 8) * 86400 + 7 * 3600
    mut moments[3] = time_days(2026, 11, 1) * 86400 + 6 * 3600
    mut moments[4] = time_days(2026, 4, 5) * 86400 - 16 * 3600
    mut moments[5] = time_days(2026, 10, 4) * 86400 - 16 * 3600
    mut moments[6] = time_days(2000, 1, 1) * 86400
    mut moments[7] = time_now_s()
    for i in 0..8 {
        for d in 0..2 {
            let s = moments[i] - d
            if time_zone_minutes(s) != test_zone_minutes(s) { mut bad = bad + 1 }
        }
    }
    check("time_zone_minutes as Foundation says", bad == 0)
    let s = time_now_s()
    println(__str_cat("note: the time here ", time_text(s + 60 * time_zone_minutes(s))))
    // copying: there, and gone after the time
    ios_copy("an invitation", 2)
    same("copied", test_pasteboard(), "an invitation")
    mut g_waiting = g_waiting + 1
    ios_after(3500, |t| {
        same("gone after 2 seconds", test_pasteboard(), "")
        done()
    })
}

// --- pictures (request 40) ---

// The markers of the segments of a JPEG ("d8 db c0 c4 da d9"), or "".
fn jpeg_markers(b: [u8]) (s: string)
{
    mut s = ""
    if b.len < 4 || b[0] != 255 || b[1] != 216 { return }
    let i = 0
    let go = true
    while go && i + 1 < b.len {
        if b[i] != 255 {
            mut go = false
        } else {
            let m = b[i + 1]
            mut s = format("{s}{m:02x} ")
            if m == 216 {
                mut i = i + 2
            } else if m == 217 || m == 218 || i + 3 >= b.len {
                // the scan and what follows it are no segments
                mut go = false
            } else {
                mut i = i + 2 + (b[i + 2] << 8 | b[i + 3])
            }
        }
    }
}

// Whether a JPEG has nothing but what a picture needs: no APPn (Exif,
// JFIF, XMP, ICC) and no comment.
fn jpeg_plain(b: [u8]) (yes: bool)
{
    let s = jpeg_markers(b)
    mut yes = str_len(s) > 0
    let i = 0
    while i + 1 < str_len(s) {
        let a = __byte_load(s, i)
        let c = __byte_load(s, i + 1)
        if a == 'e' || (a == 'f' && c == 'e') { mut yes = false }
        mut i = i + 3
    }
}

// "w h top bottom" of the picture that is open: its size, and whether the
// point in the middle near the top is red and the one near the bottom
// blue (the test photograph, upright).
fn picture_check(w: i64, h: i64, rgba: [u8]) (s: string)
{
    let top = "?"
    let bottom = "?"
    if rgba.len == w * h * 4 && h > 4 {
        let t = ((2 * w) + w / 2) * 4
        let b = (((h - 3) * w) + w / 2) * 4
        if rgba[t] > 150 && rgba[t + 2] < 100 { mut top = "red" }
        if rgba[t + 2] > 150 && rgba[t] < 100 { mut top = "blue" }
        if rgba[b] > 150 && rgba[b + 2] < 100 { mut bottom = "red" }
        if rgba[b + 2] > 150 && rgba[b] < 100 { mut bottom = "blue" }
    }
    mut s = format("{w} {h} {top} {bottom}")
}

// --- the camera and pictures (requests 39, 40) ---

extern fn test_pick_data(data: [u8])
extern fn test_pictures(v: i64) (n: i64)

let g_photo: [u8]

fn test_pictures_all()
{
    // the scanner: the simulator has no camera (run_ios_tests.sh lets the
    // app use one, so that nobody is asked)
    let scanner = ios_new("scanner")
    mut g_waiting = g_waiting + 1
    ios_on(scanner, "denied", |v| {
        check("the scanner: no camera in the simulator", ios_value(v) == 2)
        ios_remove(v)
        done()
    })
    ios_on(scanner, "found", |v| check("nothing found without a camera", false))
    ios_add(ios_root(), scanner)
    mut g_waiting = g_waiting + 1
    ios_camera(1, |n| {
        check("ios_camera: no camera", n == -1)
        done()
    })
    let folder = test_env("ALANG_TEST_PICTURES")
    if str_len(folder) == 0 {
        println("note: no ALANG_TEST_PICTURES, the pictures are left out")
        return
    }
    mut g_photo = os_read_file(format("{folder}/photo.jpg"))
    check("the photograph", g_photo.len > 500)
    let original = jpeg_markers(g_photo)
    check("the photograph has Exif and a comment", str_find(original, "e1 ", 0) >= 0 && str_find(original, "fe ", 0) >= 0)
    mut g_waiting = g_waiting + 1
    ios_picture_read(g_photo, 0, |ok| {
        check("opened", ok == 1)
        let (w, h) = ios_picture_size()
        let rgba: [u8] = make([u8], w * h * 4)
        check("its points", ios_picture_rgba(rgba))
        same("upright: 20 by 40, red at the top", picture_check(w, h, rgba), "20 40 red blue")
        ios_jpeg(rgba, w, h, 80, |made| {
            check("a JPEG", made == 1)
            let j: [u8] = ios_answer_data()
            let markers = jpeg_markers(j)
            check("nothing in it but the picture", jpeg_plain(j))
            if !jpeg_plain(j) { println(__str_cat("  markers: ", markers)) }
            ios_picture_read(j, 0, |again| {
                let (w2, h2) = ios_picture_size()
                let rgba2: [u8] = make([u8], w2 * h2 * 4)
                let got = ios_picture_rgba(rgba2)
                same("it opens again, upright", picture_check(w2, h2, rgba2), "20 40 red blue")
                pictures_more(folder)
            })
        })
    })
}

fn pictures_more(folder: string)
{
    ios_picture_read(g_photo, 10, |ok| {
        let (w, h) = ios_picture_size()
        check("smaller: no side above 10", ok == 1 && w == 5 && h == 10)
        let huge = os_read_file(format("{folder}/huge.png"))
        ios_picture_read(huge, 0, |ok2| {
            check("a PNG that says 100,000 by 100,000 points is refused", ok2 == 0 && huge.len < 200)
            // what the picker gives: the same photograph
            test_pick_data(g_photo)
            let p = make(IosPicked)
            check("picked", ios_picked(0, p))
            check("picked: a picture, as it is shown", p.kind == 1 && p.width == 20 && p.height == 40 && p.bytes == g_photo.len)
            check("no second item", !ios_picked(1, p))
            ios_picture_open(0, 0, |ok3| {
                let (w3, h3) = ios_picture_size()
                check("item 0 opened", ok3 == 1 && w3 == 20 && h3 == 40)
                // three hundred pictures in a list
                let list = ios_new("list")
                for i in 0..300 {
                    let v = ios_new("image")
                    ios_set_picture(v, g_photo)
                    ios_add(list, v)
                }
                ios_after(3000, |t| {
                    check("300 pictures from bytes in a list", test_pictures(list) == 300)
                    done()
                })
            })
        })
    })
}

// --- for the first version: notifications, files, the position, what is
// in a picture, the check for nudity, a map (requests 47, 42b, 48, 50,
// 51, 49) ---

extern fn test_delivered() (r: string)
extern fn test_badge() (n: i64)
extern fn test_files_from(path: string)

let g_map_changes: i64 = 0
let g_big_sum: string = ""
let g_big_ok: i64 = 0

// The whole number at the start of the text.
fn whole_of(t: string) (n: i64)
{
    mut n = 0
    let i = 0
    while i < str_len(t) && __byte_load(t, i) >= '0' && __byte_load(t, i) <= '9' {
        mut n = n * 10 + __byte_load(t, i) - '0'
        mut i = i + 1
    }
}

fn test_notifications()
{
    mut g_waiting = g_waiting + 1
    ios_notify_allow(true, |ok| {
        ios_notify_with("alang.t1", "Ann", "a quiet one", 0, "chat", "passive")
        ios_notify_with("alang.t2", "Bob", "another", 0, "work", "active")
        ios_badge(3)
        ios_after(1000, |t| {
            let d = test_delivered()
            same("delivered: a passive one in its thread", d, "alang.t1 chat passive|alang.t2 work active")
            check("the number on the icon", test_badge() == 3)
            ios_notify_drop_thread("chat")
            ios_notify_drop("alang.t2")
            ios_badge(0)
            ios_after(800, |t2| {
                same("taken back", test_delivered(), "")
                check("no number", test_badge() == 0)
                done()
            })
        })
    })
}

fn big_thread(x: i64)
{
    let st = __malloc(sha256_size())
    let e = sha256_init(st)
    let buf: [u8] = make([u8], 1048576)
    let at = 0
    let go = true
    let before = whole_of(ios_info("memory"))
    while go {
        let n = ios_file_read(0, at, buf)
        if n > 0 {
            mut e = sha256_add(st, buf.ptr, n)
            mut at = at + n
        } else {
            mut go = false
        }
    }
    let out: [u8] = make([u8], 32)
    mut e = sha256_end(st, out.ptr)
    let text = ""
    for i in 0..32 {
        let b = out[i]
        mut text = format("{text}{b:02x}")
    }
    let grew = (whole_of(ios_info("memory")) - before) / 1048576
    mut g_big_sum = format("{at} {text} {grew}")
    __atomic_store(g_big_ok, 1)
}

fn test_files()
{
    let big = test_env("ALANG_TEST_BIG")
    test_files_from(big)
    same("the name of a file", ios_file_name(0), "big.bin")
    check("its size", ios_file_size(0) == 104857600)
    check("no second file", ios_file_size(1) == -1)
    mut g_big_ok = __malloc(8)
    __mem_store(g_big_ok, 0)
    check("read on a thread", ios_thread(big_thread, 0))
    mut g_waiting = g_waiting + 1
    let every = ios_every(200, |t| {
        if __atomic_load(g_big_ok) == 1 {
            __mem_store(g_big_ok, 2)
            let want = test_env("ALANG_TEST_BIG_SHA")
            check("100 MB in, in pieces: the same SHA-256", str_starts(g_big_sum, format("104857600 {want} ")))
            // what the memory of the app grew while it read: the last word
            let sp = str_len(g_big_sum) - 1
            while sp > 0 && __byte_load(g_big_sum, sp - 1) != ' ' { mut sp = sp - 1 }
            let grew = whole_of(str_part(g_big_sum, sp, str_len(g_big_sum)))
            check("with less than 20 MB of memory", __byte_load(g_big_sum, sp) != '-' && grew < 20 || __byte_load(g_big_sum, sp) == '-')
            println(__str_cat("note: the file of 100 MB: ", g_big_sum))
            done()
        }
    })
}

fn test_find()
{
    let folder = test_env("ALANG_TEST_PICTURES")
    if str_len(folder) == 0 { return }
    let sign = os_read_file(format("{folder}/sign.png"))
    mut g_waiting = g_waiting + 1
    ios_picture_read(sign, 0, |ok| {
        let (w, h) = ios_picture_size()
        let rgba: [u8] = make([u8], w * h * 4)
        let got = ios_picture_rgba(rgba)
        ios_find_in(rgba, w, h, 2, |n| {
            check("writing found", n >= 1)
            let box: [f64] = make([f64], 4)
            check("its place", ios_found(0, box))
            // the words are drawn from (40, 90), 48 points high
            check("where the words are", box[0] < 80.0 && box[1] > 60.0 && box[1] < 140.0 && box[2] > 150.0)
            check("only n places", !ios_found(n, box))
            ios_find_in(rgba, w, h, 1, |faces| {
                check("no face in a sign", faces == 0)
                if faces != 0 { println(format("  faces: {faces}")) }
                check("the check for nudity is off without its entitlement", !ios_sensitive_ready())
                ios_sensitive(rgba, w, h, |r| {
                    check("so it answers -1", r == -1)
                    done()
                })
            })
        })
    })
}

fn test_map()
{
    let map = ios_new("map")
    ios_style(map, "height", "300")
    ios_on(map, "change", |v| { mut g_map_changes = g_map_changes + 1 })
    ios_add(ios_root(), map)
    ios_map(map, 35.68123, 139.76712, 200.0)
    let at: [f64] = make([f64], 3)
    check("the place of the map", ios_map_at(map, at) && at[0] == 35.68123 && at[1] == 139.76712 && at[2] == 200.0)
    mut g_waiting = g_waiting + 1
    ios_after(2500, |t| {
        let got = ios_map_at(map, at)
        let dlat = (at[0] - 35.68123) * 111000.0
        let dlon = (at[1] - 139.76712) * 90000.0
        check("still there within a meter", dlat * dlat + dlon * dlon < 1.0)
        check("no change of the person", g_map_changes == 0)
        ios_remove(map)
        done()
    })
}

fn test_position(mode: string)
{
    mut g_waiting = g_waiting + 1
    // none within the time: a time too short for any
    let ms = 4000
    if str_eq(mode, "none") { mut ms = 1 }
    ios_position(ms, |r| {
        let p: [f64] = make([f64], 5)
        let got = ios_position_read(p)
        let lat = p[0]
        let lon = p[1]
        let err = p[2]
        let sim = p[4]
        println(format("position {r} {lat:.5} {lon:.5} {err:.0} {sim:.0}"))
        if str_eq(mode, "granted") {
            check("a position", r == 1 && got)
            check("where simctl put it", lat > 35.68122 && lat < 35.68124 && lon > 139.76711 && lon < 139.76713)
            check("and iOS says that it was simulated", sim == 1.0)
        } else if str_eq(mode, "denied") {
            check("the person said no", r == -1)
        } else {
            check("no position within the time", r == 0)
        }
        done()
    })
}

// --- video (request 41) ---

extern fn test_make_video(path: string, seconds: i64, noise: i64) (ok: bool)
extern fn test_pick_video(path: string)
extern fn test_video_info(path: string) (r: string)

let g_progress: i64 = 0
let g_frames: i64 = 0
let g_frame: [u8]
let g_video_path: string = ""
let g_given_most: i64 = 0
let g_ready_at: i64 = -1
let g_video_bytes: [u8]

// A red rectangle in the middle of each frame, on the thread of the video.
fn paint(ms: i64)
{
    let w = ios_frame_width()
    let h = ios_frame_height()
    if g_frame.len != w * h * 4 { mut g_frame = make([u8], w * h * 4) }
    let got = ios_frame_read(g_frame)
    for y in h / 4..3 * h / 4 {
        for x in w / 4..3 * w / 4 {
            let p = (y * w + x) * 4
            mut g_frame[p] = 230
            mut g_frame[p + 1] = 20
            mut g_frame[p + 2] = 20
        }
    }
    let put = ios_frame_write(g_frame)
    __atomic_add(g_frames, 1)
}

// The first place of the bytes of "kind" in b, or -1.
fn find4(b: [u8], kind: string) (at: i64)
{
    mut at = -1
    let i = 0
    while at < 0 && i + 4 <= b.len {
        if b[i] == __byte_load(kind, 0) && b[i + 1] == __byte_load(kind, 1) && b[i + 2] == __byte_load(kind, 2)
            && b[i + 3] == __byte_load(kind, 3) {
            mut at = i
        }
        mut i = i + 1
    }
}

fn test_video()
{
    let tmp = ios_folder("tmp")
    let source = format("{tmp}/source.mov")
    check("a video of a phone", test_make_video(source, 3, 0))
    let before = os_read_file(source)
    check("it has the place, the time and the device", find4(before, "+35.") >= 0 && find4(before, "2026") >= 0
        && find4(before, "Alan") >= 0)
    test_pick_video(source)
    let p = make(IosPicked)
    check("picked: a video, its size and length", ios_picked(0, p) && p.kind == 2 && p.width == 1280 && p.height == 720
        && p.ms == 3000)
    mut g_frames = __malloc(8)
    __mem_store(g_frames, 0)
    ios_video_frames(paint)
    ios_on_progress(|k| { mut g_progress = g_progress + 1 })
    mut g_video_path = format("{tmp}/made.mp4")
    mut g_waiting = g_waiting + 1
    ios_video_make(0, 500, 2500, 360, false, 0, g_video_path, |ok| {
        check("made anew", ok == 1)
        ios_video_frames(0)
        ios_on_progress(0)
        check("each frame through the program", __atomic_load(g_frames) >= 55 && __atomic_load(g_frames) <= 65)
        check("the progress said", g_progress > 5)
        same("640 by 360, two seconds, red in the middle", test_video_info(g_video_path), "640 360 2000 red")
        let after = os_read_file(g_video_path)
        check("no place, no time, no device in it", find4(after, "+35.") < 0 && find4(after, "2026") < 0
            && find4(after, "Alan") < 0 && find4(after, "udta") < 0)
        // the time of creation of mvhd: after its version and flags
        let m = find4(after, "mvhd")
        check("the time of creation is 0", m > 0 && after[m + 5] == 0 && after[m + 6] == 0 && after[m + 7] == 0
            && after[m + 8] == 0 && after[m + 9] == 0 && after[m + 10] == 0)
        test_video_from()
    })
}

// A video of about 50 MB that plays from bytes the program gives: it is
// ready before the program gave its second megabyte.
fn test_video_from()
{
    let tmp = ios_folder("tmp")
    let big = format("{tmp}/big.mov")
    check("a video of about 50 MB", test_make_video(big, 14, 100))
    mut g_video_bytes = os_read_file(big)
    check("its size", g_video_bytes.len > 40000000)
    let v = ios_new("video")
    ios_style(v, "height", "200")
    ios_add(ios_root(), v)
    ios_video_from(v, g_video_bytes.len, |at| {
        // 256 KiB from at, a moment later, as from a store
        let later = ios_after(20, |t| {
            let n = g_video_bytes.len - at
            if n > 262144 { mut n = 262144 }
            if at + n > g_given_most { mut g_given_most = at + n }
            ios_video_give(v, at, view([u8], g_video_bytes.ptr + at, n))
        })
    })
    let every = ios_every(20, |t| {
        if g_ready_at < 0 && ios_video_state(v) == 1 { mut g_ready_at = g_given_most }
    })
    ios_after(5000, |t| {
        ios_stop(every)
        check("ready to play", g_ready_at > 0)
        check("before its second megabyte", g_ready_at <= 2 * 1048576)
        println(format("note: the video of {g_video_bytes.len} bytes was ready after {g_ready_at}"))
        ios_remove(v)
        done()
    })
}

// --- video with sound, and stopped (request 61) ---

extern fn test_repeat_video(path: string, times: i64, out: string) (ok: bool)
extern fn test_video_sound(path: string) (r: string)

// One video made anew: from which file, the part, with its sound or not,
// whether its frames go through the program, where it is stopped (in
// thousandths, -1 not), and what it must be ("video_ms frames sound_ms
// clicks first last" of test_video_sound; sound_ms -1: none).
struct VideoRun {
    file: string,
    from: i64,
    to: i64,
    sound: bool,
    paint: bool,
    stop: i64,
    want: string
}

let g_runs: [VideoRun]
let g_run: i64 = 0
let g_stopped: i64 = 0
let g_sound_folder: string = ""

// The k-th number of the words of s.
fn word_number(s: string, k: i64) (r: i64)
{
    mut r = 0
    let i = 0
    let n = str_len(s)
    let word = 0
    while i < n && word < k {
        if __byte_load(s, i) == ' ' { mut word = word + 1 }
        mut i = i + 1
    }
    let minus = i < n && __byte_load(s, i) == '-'
    if minus { mut i = i + 1 }
    while i < n && __byte_load(s, i) >= '0' && __byte_load(s, i) <= '9' {
        mut r = r * 10 + __byte_load(s, i) - '0'
        mut i = i + 1
    }
    if minus { mut r = -r }
}

// Whether the numbers of got are those of want, the lengths and the
// times of the clicks within a few milliseconds.
fn sound_like(got: string, want: string) (ok: bool)
{
    let near: [i64] = [40, 0, 50, 0, 15, 15]
    mut ok = true
    for k in 0..6 {
        let d = word_number(got, k) - word_number(want, k)
        if d > near[k] || d < -near[k] { mut ok = false }
    }
    // a video that could not be read
    if str_eq(got, "none") { mut ok = false }
}

fn video_run(r: VideoRun, k: i64)
{
    let p = format("{g_sound_folder}/{r.file}")
    test_pick_video(p)
    mut g_stopped = 0
    __mem_store(g_frames, 0)
    if r.paint { ios_video_frames(paint) } else { ios_video_frames(0) }
    ios_on_progress(|at| {
        if g_stopped == 0 && g_runs[g_run].stop >= 0 && at >= g_runs[g_run].stop {
            mut g_stopped = at
            ios_video_stop()
        }
    })
    let out = format("{g_sound_folder}/made{k}.mp4")
    ios_video_make(0, r.from, r.to, 0, r.sound, 0, out, |ok| {
        let run = g_runs[g_run]
        let made = format("{g_sound_folder}/made{g_run}.mp4")
        let what = format("{run.file} from {run.from} to {run.to}, sound {run.sound}")
        if run.stop >= 0 {
            check(format("{what}, stopped at {run.stop} of 1000 (at {g_stopped}): f(0)"), ok == 0 && g_stopped > 0)
            if run.paint {
                let frames = __atomic_load(g_frames)
                println(format("note: {what}: stopped at {g_stopped} of 1000, after {frames} frames"))
                check(format("{what}: stopped before its end ({frames} frames)"), frames < 900)
            }
            let fd = os_open(made)
            check(format("{what}, stopped: no file"), fd < 0)
            if fd >= 0 { os_close(fd) }
        } else {
            check(format("{what}: made"), ok == 1)
            let got = test_video_sound(made)
            let like = sound_like(got, run.want)
            println(format("note: {what}: {got}"))
            check(format("{what}: whole"), like)
            if !like {
                println(format("  got:  {got}"))
                println(format("  want: {run.want}"))
            }
            if run.paint {
                let frames = __atomic_load(g_frames)
                check(format("{what}: each frame through the program ({frames})"), frames == word_number(run.want, 1))
                let info = test_video_info(made)
                check(format("{what}: red in the middle ({info})"), str_ends(info, " red"))
            }
            let gone = os_remove(made)
        }
        mut g_run = g_run + 1
        if g_run < g_runs.len {
            video_run(g_runs[g_run], g_run)
        } else {
            ios_video_frames(0)
            ios_on_progress(0)
            done()
        }
    })
}

// In a start of its own: sound.mov of lib/tests/pictures (three seconds,
// H.264 and AAC, a click at 1 and at 2 seconds) and a video of 30 seconds
// of it ten times, made anew whole with their sound and without it, and
// stopped at 10, 50 and 90 of 100: f(0) each time, and the next one made.
fn test_video_sound_all()
{
    let folder = test_env("ALANG_TEST_PICTURES")
    if str_len(folder) == 0 {
        println("note: no ALANG_TEST_PICTURES, the videos with sound are left out")
        return
    }
    mut g_sound_folder = ios_folder("tmp")
    let short = format("{g_sound_folder}/sound.mov")
    let e = os_write_file(short, os_read_file(format("{folder}/sound.mov")))
    check("sound.mov", e > 0)
    check("a video of 30 seconds with sound", test_repeat_video(short, 10, format("{g_sound_folder}/long.mov")))
    same("what is in it", test_video_sound(format("{g_sound_folder}/long.mov")), "30000 900 30000 20 1000 29000")
    mut g_frames = __malloc(8)
    let both = "3000 90 3000 2 1000 2000"
    let long = "30000 900 30000 20 1000 29000"
    mut g_runs = [
        VideoRun { file: "sound.mov", from: 0, to: 0, sound: true, paint: true, stop: -1, want: both },
        VideoRun { file: "sound.mov", from: 0, to: 0, sound: false, paint: false, stop: -1, want: "3000 90 -1 0 -1 -1" },
        VideoRun { file: "sound.mov", from: 500, to: 0, sound: true, paint: false, stop: -1,
            want: "2500 75 2500 2 500 1500" },
        VideoRun { file: "long.mov", from: 0, to: 0, sound: true, paint: true, stop: -1, want: long },
        VideoRun { file: "long.mov", from: 0, to: 0, sound: false, paint: false, stop: -1,
            want: "30000 900 -1 0 -1 -1" },
        VideoRun { file: "sound.mov", from: 0, to: 0, sound: true, paint: false, stop: 500, want: "" },
        VideoRun { file: "long.mov", from: 0, to: 0, sound: true, paint: true, stop: 100, want: "" },
        VideoRun { file: "long.mov", from: 0, to: 0, sound: true, paint: false, stop: 500, want: "" },
        VideoRun { file: "long.mov", from: 0, to: 0, sound: true, paint: false, stop: 900, want: "" },
        VideoRun { file: "long.mov", from: 0, to: 0, sound: false, paint: false, stop: 100, want: "" },
        VideoRun { file: "long.mov", from: 0, to: 0, sound: false, paint: true, stop: 500, want: "" },
        VideoRun { file: "long.mov", from: 0, to: 0, sound: false, paint: false, stop: 900, want: "" },
        VideoRun { file: "long.mov", from: 0, to: 0, sound: true, paint: false, stop: -1, want: long },
        VideoRun { file: "sound.mov", from: 0, to: 0, sound: true, paint: false, stop: -1, want: both }
    ]
    mut g_run = 0
    mut g_waiting = g_waiting + 1
    video_run(g_runs[0], 0)
}

// The second start of the app: the secret of the first one is there.
fn again()
{
    let out: [u8] = make([u8], 16)
    let n = ios_secret("alang.stays", "", out)
    check("the secret is there after a new start", n == 10 && out[0] == 's' && out[9] == 'e')
    check("and goes", ios_secret_drop("alang.stays", "") && ios_secret("alang.stays", "", out) == IOS_NONE)
    finish()
}

fn main() (r: i64)
{
    if str_eq(test_env("ALANG_TEST_AGAIN"), "1") {
        again()
        return
    }
    // the file of 100 MB, in a start of its own (the memory of the app is
    // measured while it reads)
    if str_len(test_env("ALANG_TEST_BIG")) > 0 {
        // after the start of the app, whose memory grows while it starts
        ios_after(2000, |t| {
            test_files()
            done()
        })
        mut g_waiting = g_waiting + 1
        return
    }
    // the videos with sound, and stopped, in a start of its own
    if str_eq(test_env("ALANG_TEST_VIDEO"), "1") {
        test_video_sound_all()
        ios_after(0, |t| done())
        mut g_waiting = g_waiting + 1
        return
    }
    // the guarded secret, in a start of its own
    if str_eq(test_env("ALANG_TEST_GUARD"), "1") {
        test_guard()
        ios_after(0, |t| done())
        mut g_waiting = g_waiting + 1
        return
    }
    // the languages, in a start of its own for each
    let strings = test_env("ALANG_TEST_STRINGS")
    if str_len(strings) > 0 {
        test_strings(strings)
        ios_after(0, |t| done())
        mut g_waiting = g_waiting + 1
        return
    }
    // the position, in a start of its own for each answer
    let pos = test_env("ALANG_TEST_POSITION")
    if str_len(pos) > 0 {
        test_position(pos)
        ios_after(0, |t| done())
        mut g_waiting = g_waiting + 1
        return
    }
    let server: string = test_env("ALANG_TEST_SERVER")
    if str_len(server) > 0 {
        test_requests(server)
        test_ws(server)
    } else {
        println("note: no ALANG_TEST_SERVER, the requests and the WebSocket are left out")
    }
    test_views()
    test_values()
    test_events()
    test_screens()
    test_canvas()
    test_time()
    test_data()
    test_passkey()
    test_secrets()
    test_talk()
    test_place()
    test_pictures_all()
    test_notifications()
    test_find()
    test_main_thread()
    test_looks()
    test_picked_files()
    // views of their own on the screen, after the checks of the screens
    mut g_waiting = g_waiting + 1
    ios_after(2000, |t| {
        test_map()
        test_video()
        done()
    })
    // a test that never ends fails
    ios_after(60000, |t| {
        println("FAIL: still waiting after 60 seconds")
        __os_exit(2)
    })
    mut g_waiting = g_waiting + 1
    ios_after(0, |t| done())
    mut r = 0
}
