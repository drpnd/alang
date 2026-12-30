// The view of a conversation (ios_new("talk")) on the screen of the
// simulator: ten thousand messages of one to forty lines, and a bar with
// a field and a button.  It checks what the talk shows (test_seen of
// ios_test.swift: the first and the last message in view, and whether
// its end is in view) as it begins, when fifty are put above and one
// below while the end is in view, when it is scrolled to one in the
// middle and then fifty are put above and one below, and that "top"
// comes near the top; and when the keyboard comes up for the field of the
// bar and goes again (ios_focus), that the end stays in sight, and that
// a talk scrolled to the middle stays where it is.  With
// ALANG_TEST_SHORT=N it checks a talk of N messages of one line instead
// (request 62, below).  Prints a line for each check that fails and
// "N of N checks passed".  run_ios_tests.sh builds it with ios_test.swift.

import "lib/ios.al"
import "lib/str.al"

extern fn test_seen(v: i64) (r: string)
extern fn test_describe(v: i64) (r: string)

let g_checks: i64 = 0
let g_failed: i64 = 0
let g_talk: i64 = 0
let g_ids: [i64]
let g_tops: i64 = 0
let g_kept: string = ""
let g_field: i64 = 0

fn check(name: string, ok: bool)
{
    mut g_checks = g_checks + 1
    if !ok {
        mut g_failed = g_failed + 1
        println(__str_cat("FAIL: ", name))
    }
}

// The word i of the text of test_seen, as a number.
fn seen(i: i64) (n: i64)
{
    let s = test_seen(g_talk)
    let at = 0
    for k in 0..i {
        mut at = str_find(s, " ", at) + 1
    }
    mut n = 0
    while at < str_len(s) && __byte_load(s, at) >= '0' && __byte_load(s, at) <= '9' {
        mut n = n * 10 + __byte_load(s, at) - '0'
        mut at = at + 1
    }
}

fn message(n: i64, lines: i64) (v: i64)
{
    mut v = ios_new("text")
    let text = __str_cat("message ", __str_fmt_int(n))
    for i in 1..lines {
        mut text = __str_cat(text, __str_cat("\nline ", __str_fmt_int(i + 1)))
    }
    ios_set_text(v, text)
    ios_style(v, "align", "leading")
    ios_style(v, "padding", "8")
    ios_style(v, "background", "#e8f0ff/#1c2a40")
    ios_style(v, "corner", "12")
    ios_acts(v, "Reply\nCopy")
}

fn main() (r: i64)
{
    let short = test_env("ALANG_TEST_SHORT")
    if str_len(short) > 0 {
        short_talk(tenths(short, 0) / 10)
        mut r = 0
        return
    }
    let root = ios_root()
    ios_style(root, "padding", "0")
    mut g_talk = ios_new("talk")
    ios_style(g_talk, "align", "leading")
    ios_add(root, g_talk)
    mut g_ids = make([i64], 10052)
    for i in 0..10000 {
        let v = message(i, (i * 7) % 40 + 1)
        mut g_ids[i] = v
        ios_add(g_talk, v)
    }
    let bar = ios_new("bar")
    let field = ios_new("field")
    mut g_field = field
    ios_style(field, "lines", "1 6")
    ios_set_label(field, "Message")
    let send = ios_new("button")
    ios_set_text(send, "Send")
    ios_add(bar, field)
    ios_add(bar, send)
    ios_add(root, bar)
    ios_on(g_talk, "top", |v| { mut g_tops = g_tops + 1 })

    ios_after(2000, |t| {
        check("it begins at the last message", seen(1) == g_ids[9999] && seen(3) == 1)
        check("and draws only what is in view", seen(2) > 0 && seen(2) < 40)
        let last = seen(1)
        // fifty above, while the end is in view
        let first = g_ids[0]
        for i in 0..50 {
            let v = message(20000 + i, 3)
            ios_insert(g_talk, v, first)
        }
        ios_after(1000, |t| {
            check("fifty above: the end stays in view", seen(1) == last && seen(3) == 1)
            let one = message(30000, 2)
            mut g_ids[10000] = one
            ios_add(g_talk, one)
            ios_after(1000, |t| {
                check("one below while the end is in view: it follows", seen(1) == g_ids[10000])
                // the keyboard comes up: the end stays in sight above it
                ios_focus(g_field)
                ios_after(1500, |t| {
                    check("the keyboard came: the end stays in sight", seen(1) == g_ids[10000] && seen(3) == 1)
                    ios_focus(0)
                    ios_after(1500, |t| {
                        check("the keyboard went: the end stays in sight", seen(1) == g_ids[10000] && seen(3) == 1)
                        middle()
                    })
                })
            })
        })
    })
    mut r = 0
}

let g_settled: i64 = 0
let g_settle_tries: i64 = 0
let g_last_seen: string = ""

// Call f(0) once what the talk shows has stayed the same for 300 ms (a
// scroll over thousands of messages of guessed heights takes a while),
// at most after 6 seconds.
fn settle(f: i64)
{
    mut g_settled = f
    mut g_settle_tries = 0
    mut g_last_seen = test_seen(g_talk)
    ios_after(300, settle_tick)
}

fn settle_tick(t: i64)
{
    let now = test_seen(g_talk)
    mut g_settle_tries = g_settle_tries + 1
    if str_eq(now, g_last_seen) || g_settle_tries >= 20 {
        __call_fn(g_settled, 0)
        return
    }
    mut g_last_seen = now
    ios_after(300, settle_tick)
}

// Scrolled to the middle: the keyboard comes and goes.
fn middle()
{
    ios_scroll_to(g_talk, g_ids[5000])
    ios_after(1000, |t| settle(|x| {
        let a = seen(0)
        let b = seen(1)
        check("scrolled to the middle", a <= g_ids[5000] && b >= g_ids[5000] && seen(3) == 0)
        // the keyboard comes and goes: the talk stays where it is
        let top_before = seen(0)
        ios_focus(g_field)
        ios_after(1000, |t| settle(|y| {
            check("scrolled up, the keyboard came: it stays where it is", seen(0) == top_before && seen(3) == 0)
            ios_focus(0)
            ios_after(1000, |t| settle(|z| {
                check("and went: it stays where it is", seen(0) == top_before && seen(3) == 0)
                kept()
            }))
        }))
    }))
}

// Fifty above and one below a talk scrolled to the middle, then "top".
fn kept()
{
    mut g_kept = test_seen(g_talk)
    let top = g_ids[0]
    for i in 0..50 {
        let v = message(40000 + i, 5)
        ios_insert(g_talk, v, top)
    }
    let below = message(50000, 1)
    ios_add(g_talk, below)
    ios_after(1000, |t| {
        let now = test_seen(g_talk)
        check("fifty above and one below: the place is kept", str_eq(now, g_kept))
        if !str_eq(now, g_kept) {
            println(__str_cat(__str_cat("  before: ", g_kept), __str_cat(", after: ", now)))
        }
        check("no top yet", g_tops == 0)
        ios_scroll_to(g_talk, ios_child(g_talk, 0))
        ios_after(1500, |t| {
            check("top near the top", g_tops == 1)
            print(g_checks - g_failed)
            print(" of ")
            print(g_checks)
            println(" checks passed")
            __os_exit(i64(g_failed > 0))
        })
    })
}

// --- a talk shorter than the screen (request 62) ---
//
// The talk has N messages of one line, and a bar.  The end of the talk is
// at the bar (test_talk_place: the offset of its scroll is the last there
// is, the only one when the messages have room), and every message is in
// view when they have room, else the last one: as it begins and after
// ios_scroll_to to the last one; after one came and went again; after the
// app went behind another app and came back, and one came 0, 50, 200 or
// 500 ms after "active", each ALANG_TEST_ROUNDS times (run_ios_tests.sh
// sends the app away and brings it back whenever it prints "away K"); and
// after ios_scroll_to to the last one again.  A talk longer than the
// screen, scrolled to the middle, keeps its place when one comes below, in
// front and after the app came back.

extern fn test_talk_place() (r: string)
extern fn test_env(name: string) (r: string)

let g_short: i64 = 0
let g_rounds: i64 = 2
let g_step: i64 = 0
let g_away: i64 = 0
let g_gone: i64 = 0
let g_back_f: i64 = 0
let g_next: i64 = 100000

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

// The offset of the scroll and the last one there is, in tenths of a
// point; the first one there is is no lower than the last when the
// messages have room.
fn place_off() (n: i64) { mut n = tenths(test_talk_place(), 0) }

fn place_end() (n: i64)
{
    let p = test_talk_place()
    let low = -tenths(p, 1)
    mut n = tenths(p, 3) + tenths(p, 2) - tenths(p, 4)
    if n < low {
        mut n = low
    }
}

fn place_fits() (yes: bool)
{
    let p = test_talk_place()
    mut yes = tenths(p, 3) + tenths(p, 2) - tenths(p, 4) <= -tenths(p, 1) + 10
}

// The end is at the bar, and every message is in view when they have
// room, else the last one.  The end of messages that have room is their
// only place; else the last one is at the bar, and the space below it
// (8 points) may be behind it.
fn end_check(what: string)
{
    let off = place_off()
    let end = place_end()
    let ok = off <= end + 10 && seen(3) == 1
    let n = ios_count(g_talk)
    if place_fits() {
        mut ok = ok && off >= end - 10 && seen(2) == n
    } else {
        mut ok = ok && off >= end - 100 && seen(1) == ios_child(g_talk, n - 1)
    }
    let lines = g_short
    check(format("a talk of {lines}, {what}: the end is at the bar"), ok)
    if !ok {
        let p = test_talk_place()
        let s = test_seen(g_talk)
        println(format("  place {p}, seen {s}"))
    }
}

fn short_talk(n: i64)
{
    mut g_short = n
    let rounds = test_env("ALANG_TEST_ROUNDS")
    if str_len(rounds) > 0 {
        mut g_rounds = tenths(rounds, 0) / 10
    }
    let root = ios_root()
    ios_style(root, "padding", "0")
    mut g_talk = ios_new("talk")
    ios_style(g_talk, "align", "leading")
    ios_add(root, g_talk)
    for i in 0..n {
        ios_add(g_talk, message(i, 1))
    }
    let bar = ios_new("bar")
    let field = ios_new("field")
    ios_style(field, "lines", "1 6")
    ios_set_label(field, "Message")
    let send = ios_new("button")
    ios_set_text(send, "Send")
    ios_add(bar, field)
    ios_add(bar, send)
    ios_add(root, bar)
    ios_on_app("background", |x| { mut g_gone = 1 })
    ios_on_app("active", |x| {
        if g_gone == 1 && g_back_f != 0 {
            let f = g_back_f
            mut g_gone = 0
            mut g_back_f = 0
            __call_fn(f, 0)
        }
    })
    ios_after(1500, |t| {
        end_check("as it begins")
        let last = ios_child(g_talk, n - 1)
        ios_scroll_to(g_talk, last)
        ios_after(1500, |t| {
            end_check("scrolled to the last one as it begins")
            one_more("one came in front", |x| short_back())
        })
    })
}

// A message comes at the end; a second later it goes again; f(0).
fn one_more(what: string, f: i64)
{
    let v = message(g_next, 1)
    mut g_next = g_next + 1
    ios_add(g_talk, v)
    ios_after(1000, |t| {
        end_check(what)
        ios_remove(v)
        ios_after(700, |t| {
            end_check(__str_cat(what, ", and went"))
            __call_fn(f, 0)
        })
    })
}

// Print "away K": run_ios_tests.sh sends the app behind another one and
// brings it back; f(0) when it is active again.
fn away(f: i64)
{
    mut g_away = g_away + 1
    mut g_back_f = f
    let k = g_away
    println(format("away {k}"))
}

fn delay_of(i: i64) (ms: i64)
{
    if i == 0 {
        mut ms = 0
    } else if i == 1 {
        mut ms = 50
    } else if i == 2 {
        mut ms = 200
    } else {
        mut ms = 500
    }
}

// The app goes away and comes back, and a message comes 0, 50, 200 or
// 500 ms after "active", each g_rounds times.
fn short_back()
{
    if g_step >= 4 * g_rounds {
        short_scroll()
        return
    }
    let ms = delay_of(g_step % 4)
    mut g_step = g_step + 1
    away(|x| {
        ios_after(ms, |t| one_more(format("back, one came after {ms} ms"), |y| short_back()))
    })
}

fn short_scroll()
{
    let n = ios_count(g_talk)
    ios_scroll_to(g_talk, ios_child(g_talk, n - 1))
    ios_after(1500, |t| {
        end_check("scrolled to the last one")
        if place_fits() {
            short_done()
        } else {
            short_kept()
        }
    })
}

// Scrolled to the middle, one comes below in front, then one after the
// app came back: the place is kept.
fn short_kept()
{
    ios_scroll_to(g_talk, ios_child(g_talk, g_short / 2))
    ios_after(1000, |t| settle(|x| {
        let off = place_off()
        let first = seen(0)
        let lines = g_short
        let ok = seen(3) == 0
        check(format("a talk of {lines}, scrolled to the middle"), ok)
        ios_add(g_talk, message(g_next, 1))
        mut g_next = g_next + 1
        ios_after(1000, |t| {
            let kept = seen(0) == first && place_off() - off <= 10 && off - place_off() <= 10
            check(format("a talk of {lines}, scrolled to the middle, one came in front: the place is kept"), kept)
            away(|y| {
                ios_add(g_talk, message(g_next, 1))
                mut g_next = g_next + 1
                ios_after(1000, |t| {
                    let kept2 = seen(0) == first && place_off() - off <= 10 && off - place_off() <= 10
                    check(format("a talk of {lines}, scrolled to the middle, back, one came: the place is kept"), kept2)
                    short_done()
                })
            })
        })
    }))
}

fn short_done()
{
    print(g_checks - g_failed)
    print(" of ")
    print(g_checks)
    println(" checks passed")
    __os_exit(i64(g_failed > 0))
}
