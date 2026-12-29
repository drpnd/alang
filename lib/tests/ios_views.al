// A page of what a view of lib/ios.al says (request 56D), to look at in
// the simulator and with the Accessibility Inspector:
//
//   - a flow of words that go on in the next line;
//   - three texts that VoiceOver is told are a heading, chosen, and
//     nothing (hidden);
//   - room of two and of four numbers, a border, the weights of letters;
//   - the background of the screen to its edges;
//   - a picture that fills its frame and is cut there;
//   - a field that a button puts the cursor into, and one that grows and
//     sends with command-return;
//   - the size of the window and of the letters, again when one changes;
//   - a button that has VoiceOver say something;
//   - a row whose views stand at its top, a text of two lines at most, a
//     text that keeps to its line before a spacer, a time without a text,
//     a number on the corner of a symbol (over), a field without a frame
//     in a box of its own, a field whose grey text is not its label, and
//     a switch of the page's own that VoiceOver says is on or off.
//
// It prints "views: width W height H letters L" when it starts and
// whenever the event "size" comes, and with the argument --quit it ends
// after 10 seconds.  selfhost/tests/run_ios_tests.sh builds it, starts it
// and changes the size of the letters with xcrun simctl ui content_size:
//
//   ios/alang-app.sh lib/tests/ios_views.al OUT
//   xcrun simctl install booted OUT/Ios_views.app
//   xcrun simctl launch --console-pty booted org.alang.ios-views

import "lib/ios.al"
import "lib/str.al"

let g_sizes: i64 = 0

fn text(parent: i64, s: string) (v: i64)
{
    mut v = ios_new("text")
    ios_set_text(v, s)
    ios_add(parent, v)
}

// The width and height of the window and the size of the letters, as
// ios_info says them.
fn sizes() (r: string)
{
    mut r = __str_cat("width ", ios_info("width"))
    mut r = __str_cat(r, __str_cat(" height ", ios_info("height")))
    mut r = __str_cat(r, __str_cat(" letters ", ios_info("letters")))
}

fn show_sizes()
{
    let s: string = sizes()
    println(__str_cat("views: ", s))
    ios_set_text(g_sizes, s)
}

// A picture of 200 by 100 points: red on the left, blue on the right, a
// white band in the middle; a frame of 80 by 80 that it fills shows the
// white band between a little red and blue.
fn picture(v: i64)
{
    let w: i64 = 200
    let h: i64 = 100
    let rgba: [u8] = make([u8], w * h * 4)
    for y in 0..h {
        for x in 0..w {
            let i: i64 = (y * w + x) * 4
            if x >= 90 && x < 110 {
                mut rgba[i] = 255
                mut rgba[i + 1] = 255
                mut rgba[i + 2] = 255
            } else if x < 100 {
                mut rgba[i] = 220
            } else {
                mut rgba[i + 2] = 220
            }
            mut rgba[i + 3] = 255
        }
    }
    ios_jpeg(rgba, w, h, 90, |ok| {
        if ok == 1 { ios_set_picture(v, ios_answer_data()) }
    })
}

fn main(args: [string]) (r: i64)
{
    mut r = 0
    let root: i64 = ios_root()
    ios_style(root, "background", "#e8f0f4/#102028")
    let scroll: i64 = ios_new("scroll")
    ios_style(scroll, "align", "leading")
    ios_add(root, scroll)

    // what VoiceOver is told of three texts
    let heading: i64 = text(scroll, "A heading")
    ios_style(heading, "heading", "1")
    ios_style(heading, "font", "title")
    let chosen: i64 = text(scroll, "The one chosen")
    ios_style(chosen, "chosen", "1")
    let hidden: i64 = text(scroll, "Not for VoiceOver")
    ios_style(hidden, "hidden", "1")

    // words that go on in the next line
    let flow: i64 = ios_new("flow")
    ios_style(flow, "spacing", "6")
    let words: [string] = ["alang", "SwiftUI", "a flow", "of words", "that go on", "in the next line",
        "when", "there is no room", "for them"]
    for i in 0..words.len {
        let w: i64 = text(flow, words[i])
        ios_style(w, "padding", "4 10")
        ios_style(w, "background", "#ffffff/#203038")
        ios_style(w, "border", "1 #d0d6da/#30383d")
        ios_style(w, "corner", "12")
    }
    ios_add(scroll, flow)

    // room on one side, a border, the weights
    let room: i64 = text(scroll, "Room: 0 above, 40 at the left")
    ios_style(room, "padding", "0 0 0 40")
    ios_style(room, "border", "2 #c03030")
    let weights: i64 = ios_new("row")
    let regular: i64 = text(weights, "regular")
    ios_style(regular, "weight", "regular")
    let medium: i64 = text(weights, "medium")
    ios_style(medium, "weight", "medium")
    let semibold: i64 = text(weights, "semibold")
    ios_style(semibold, "weight", "semibold")
    let bold: i64 = text(weights, "bold")
    ios_style(bold, "weight", "bold")
    ios_add(scroll, weights)

    // a picture that fills its frame and is cut there
    let image: i64 = ios_new("image")
    ios_style(image, "fill", "1")
    ios_style(image, "width", "80")
    ios_style(image, "height", "80")
    ios_style(image, "corner", "8")
    ios_set_label(image, "A picture cut to a square")
    ios_add(scroll, image)
    picture(image)

    // the cursor
    let field: i64 = ios_new("field")
    ios_set_label(field, "A field")
    ios_add(scroll, field)
    let buttons: i64 = ios_new("row")
    let focus: i64 = ios_new("button")
    ios_set_text(focus, "Cursor there")
    ios_on(focus, "tap", |v| ios_focus(field))
    ios_add(buttons, focus)
    let away: i64 = ios_new("button")
    ios_set_text(away, "Keyboard away")
    ios_on(away, "tap", |v| ios_focus(0))
    ios_add(buttons, away)
    let say: i64 = ios_new("button")
    ios_set_text(say, "Say it")
    ios_on(say, "tap", |v| ios_say("Something has just changed"))
    ios_add(buttons, say)
    ios_add(scroll, buttons)
    let grows: i64 = ios_new("field")
    ios_set_label(grows, "Lines; command-return sends")
    ios_style(grows, "lines", "1 4")
    ios_add(scroll, grows)
    let sent: i64 = text(scroll, "")
    ios_on(grows, "submit", |v| {
        ios_set_text(sent, __str_cat("sent: ", ios_text(grows)))
        ios_set_text(grows, "")
    })

    // a row whose views stand at its top: a round sign beside a long message
    let message: i64 = ios_new("row")
    ios_style(message, "align", "top")
    let sign: i64 = ios_new("image")
    ios_set_text(sign, "person.crop.circle.fill")
    ios_style(sign, "hidden", "1")
    ios_add(message, sign)
    let long: i64 = text(message, "A message of a few lines, which stands beside the round sign of the person who wrote it, at its top.")
    ios_style(long, "align", "leading")
    ios_add(scroll, message)
    // two lines at most
    let two: i64 = text(scroll, "A text of many words that has room for two lines at most, and ends with three dots when there is more of it than that.")
    ios_style(two, "lines", "1 2")
    ios_style(two, "align", "leading")
    // a name that keeps to its line before a spacer, and a time without a text
    let line: i64 = ios_new("row")
    let name: i64 = text(line, "Alexandra")
    let gap: i64 = ios_new("spacer")
    ios_add(line, gap)
    let when: i64 = ios_new("date")
    ios_style(when, "date", "time")
    ios_set_value(when, 1767052800.0)
    ios_add(line, when)
    ios_add(scroll, line)
    // a number on the corner of a symbol
    let corner: i64 = ios_new("over")
    ios_style(corner, "align", "toptrailing")
    let bell: i64 = ios_new("image")
    ios_set_text(bell, "bell.fill")
    ios_style(bell, "font", "title")
    ios_style(bell, "padding", "6")
    ios_set_label(bell, "Messages")
    ios_add(corner, bell)
    let count: i64 = text(corner, "3")
    ios_style(count, "font", "caption")
    ios_style(count, "color", "white")
    ios_style(count, "background", "red")
    ios_style(count, "padding", "1 5")
    ios_style(count, "corner", "8")
    ios_add(scroll, corner)
    // a field without a frame, in a box of its own, with a grey text that
    // is not its label
    let box: i64 = ios_new("row")
    ios_style(box, "padding", "8 12")
    ios_style(box, "border", "1 #d0d6da/#30383d")
    ios_style(box, "corner", "18")
    let plain: i64 = ios_new("field")
    ios_style(plain, "edge", "0")
    ios_set_label(plain, "Message to Alexandra")
    ios_set_hint(plain, "Write a message")
    ios_add(box, plain)
    ios_add(scroll, box)
    // a switch of the page's own
    let switch_on: bool = true
    let toggle: i64 = text(scroll, "Notifications: on")
    ios_style(toggle, "on", "1")
    ios_on(toggle, "tap", |v| {
        mut switch_on = !switch_on
        if switch_on {
            ios_set_text(toggle, "Notifications: on")
            ios_style(toggle, "off", "")
            ios_style(toggle, "on", "1")
        } else {
            ios_set_text(toggle, "Notifications: off")
            ios_style(toggle, "on", "")
            ios_style(toggle, "off", "1")
        }
    })

    // the size of the window and of the letters
    mut g_sizes = text(scroll, "")
    show_sizes()
    ios_on_app("size", |x| show_sizes())

    if args.len > 1 && str_eq(args[1], "--quit") {
        ios_after(10000, |t| __os_exit(0))
    }
}
