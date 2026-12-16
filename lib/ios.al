// lib/ios.al: the screen of an iOS app, for programs made with
// dfvm-as --object --target=ios (or ios-simulator) and linked into an
// app with the Swift package ios/AlangKit, which draws the views with
// SwiftUI.
//
// It is lib/web.al for iOS: a view is a number, which ios_root and
// ios_new give; 0 is no view.  A handler is a function with one
// parameter, by name or as a closure:
//
//   import "lib/ios.al"
//
//   fn main() (r: i64)
//   {
//       let button: i64 = ios_new("button")
//       ios_set_text(button, "Hello")
//       ios_add(ios_root(), button)
//       ios_on(button, "tap", |v| ios_set_text(v, "Hello again"))
//       mut r = 0
//   }
//
// main runs when the app starts (Alang.start() in Swift) and ends when
// the screen is set up; what comes later are calls of the handlers, one
// at a time, on the main thread of the app.  A handler that takes long
// holds up the screen, so long work goes in pieces through ios_after or
// ios_frame, or to threads of its own.
//
// These are functions of Swift in ios/AlangKit (Host.swift), called with
// the C calling convention.  An app declares more `extern fn`s in the
// same way and writes them in Swift with @_cdecl("NAME").
//
// Import it as import "lib/ios.al".

// --- views ---

// The screen: a column of views, from the top.
extern fn ios_root() (r: i64)

// A new view of a kind:
//   "column", "row"   views below each other or side by side
//   "text", "title"   a line of text, plain or large
//   "button"          a button with a text
//   "slider"          a value between two numbers (ios_set_range)
//   "toggle"          a switch with a text; its value is 0 or 1
//   "field"           a field the user writes text into
//   "canvas"          a picture of pixels (ios_canvas, ios_pixels)
//   "spacer"          room that pushes the others apart
// ios_add puts it into parent as the last one; a view that is in the
// screen already moves there.
extern fn ios_new(kind: string) (r: i64)
extern fn ios_add(parent: i64, v: i64)

// Take v, and everything in it, out of the screen; its number is free
// then.  ios_clear takes out what is in v.
extern fn ios_remove(v: i64)
extern fn ios_clear(v: i64)

// The text of a text, a button, a toggle or a field.
extern fn ios_set_text(v: i64, text: string)
extern fn ios_text(v: i64) (r: string)

// The value of a slider or a toggle, and the range of a slider.
extern fn ios_set_value(v: i64, value: f64)
extern fn ios_value(v: i64) (r: f64)
extern fn ios_set_range(v: i64, low: f64, high: f64)

// How v looks: "color" and "background" ("#204060"), "font" ("title",
// "headline", "body", "caption", "mono"), "padding" (points, "8").
extern fn ios_style(v: i64, name: string, value: string)

// --- events ---

// Call f(v) whenever the event name comes to v: "tap" (a button, a
// canvas), "change" (a slider, a toggle, a field), "touchdown",
// "touchmove" and "touchup" (a canvas).
extern fn ios_on(v: i64, name: string, f: i64)

// The place of the touch being handled, in the pixels of the canvas.
extern fn ios_x() (r: f64)
extern fn ios_y() (r: f64)

// --- time ---

// Call f(t) once after ms milliseconds, every ms milliseconds, or before
// the screen shows its next picture; t is the time in milliseconds since
// the app started.  ios_stop ends what one of them gave its number for.
extern fn ios_after(ms: i64, f: i64) (r: i64)
extern fn ios_every(ms: i64, f: i64) (r: i64)
extern fn ios_frame(f: i64) (r: i64)
extern fn ios_stop(timer: i64)

// --- drawing on a canvas ---

// The size of the picture in pixels; setting it clears the picture.  The
// screen shows it as large as it fits, with sharp pixels.
extern fn ios_canvas(v: i64, width: i64, height: i64)

// The whole picture at once: 4 bytes for a pixel, red, green, blue and
// opacity, row by row.
extern fn ios_pixels(v: i64, rgba: [u8])

// --- data ---

// Text that the app keeps under a name, also when it is started again.
// ios_load gives "" when there is none.
extern fn ios_load(name: string) (r: string)
extern fn ios_save(name: string, text: string) (r: bool)

// A line in the log of the app (Xcode's console, or
// xcrun simctl spawn booted log stream).
extern fn ios_log(text: string)

// --- the way back ---

// AlangKit calls every handler through this function.
export fn ios_call(f: i64, x: i64)
{
    let r: i64 = __call_fn(f, x)
}
