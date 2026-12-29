// The view of a conversation (ios_new("talk")) on the screen of the
// simulator: ten thousand messages of one to forty lines, and a bar with
// a field and a button.  It checks what the talk shows (test_seen of
// ios_test.swift: the first and the last message in view, and whether
// its end is in view) as it begins, when fifty are put above and one
// below while the end is in view, when it is scrolled to one in the
// middle and then fifty are put above and one below, and that "top"
// comes near the top.  Prints a line for each check that fails and "N of
// N checks passed".  run_ios_tests.sh builds it with ios_test.swift.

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
                ios_scroll_to(g_talk, g_ids[5000])
                ios_after(1500, |t| {
                    let a = seen(0)
                    let b = seen(1)
                    check("scrolled to the middle", a <= g_ids[5000] && b >= g_ids[5000] && seen(3) == 0)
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
                })
            })
        })
    })
    mut r = 0
}
