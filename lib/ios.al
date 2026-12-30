// lib/ios.al: the screen of an iOS app, for programs made with
// dfvm-as --object --target=ios (or ios-simulator) and linked into an
// app with the Swift package ios/AlangKit, which draws the views with
// the controls of SwiftUI.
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
// main runs when the app starts (Alang.start() in Swift), also when the
// system starts it in the background with no screen, and ends when the
// screen is set up; what comes later are calls of the handlers, one at a
// time, on the main thread of the app.  A handler that takes long holds
// up the screen, so long work goes in pieces through ios_after or
// ios_frame, or to a thread of its own (ios_thread).
//
// These are functions of Swift in ios/AlangKit, called with the C calling
// convention.  An app declares more `extern fn`s in the same way and
// writes them in Swift with @_cdecl("NAME").  A program only needs the
// functions it calls: an extension of the app (a notification service
// extension, ios/alang-xcode.py --extension) links AlangCore only,
// without SwiftUI, and has those of "the life of the app" (but the
// remote notifications and the tasks), time, data, requests, WebSocket
// and names, not the views.
//
// Import it as import "lib/ios.al".

// --- views ---

// The screen: a column of views, from the top, with a padding of 16
// points (ios_style(ios_root(), "padding", "0") for a list that fills the
// screen).
extern fn ios_root() (r: i64)

// A new view of a kind:
//   "column", "row"   views below each other or side by side
//   "flow"            views side by side that go on in the next line when
//                     there is no room (8 points between them unless
//                     "spacing" says; the lines at the leading side unless
//                     "align" says, and the views in the middle of their
//                     line unless "align" is "top" or "bottom")
//   "over"            views on each other, the first one at the bottom,
//                     where "align" says: "topleading", "top",
//                     "toptrailing", "leading", "center" (the default),
//                     "trailing", "bottomleading", "bottom",
//                     "bottomtrailing" (a number at the corner of a symbol)
//   "scroll"          a column that scrolls when it is longer than the
//                     screen (dragging it puts the keyboard away)
//   "list"            a list of rows that scrolls, as in Settings; each
//                     view in it is a row, or a "section"
//   "section"         a group of rows of a list, with its text as the
//                     heading
//   "text", "title"   a line of text, plain or large
//   "image"           a symbol of SF Symbols, named by its text
//                     ("star.fill"), or a picture of ios_set_picture (the
//                     style "fill" = "1" fills the view, cut at its sides)
//   "button"          a button with a text
//   "field"           a field the user writes a line of text into
//                     (ios_focus puts the cursor there)
//   "secure"          a field for a password: it shows dots
//   "editor"          a box the user writes several lines into
//   "toggle"          a switch with a text; its value is 0 or 1
//   "slider"          a value between two numbers (ios_set_range,
//                     ios_set_step)
//   "stepper"         a value with - and + buttons, and a text
//   "picker"          one of several choices (ios_set_options); its value
//                     is the number of the choice, from 0
//   "progress"        a bar from 0 to 1 (ios_set_range); a value below
//                     the range shows a spinner instead
//   "canvas"          a picture (ios_canvas, the drawing functions)
//   "divider"         a line between views
//   "spacer"          room that pushes the others apart
//   "talk"            a conversation: a column in a scroll that begins at
//                     its end, draws only the views in sight (ten thousand
//                     are fine), keeps its place while views are put before
//                     or after what is seen, and follows the end while the
//                     end is in sight, also when the keyboard comes and goes
//                     (one scrolled up stays where it is); the events "top"
//                     and "end" come when the person scrolls near one of
//                     them (load what is older at "top"); ios_scroll_to
//                     shows one of them.  Views that are fewer than the
//                     room stand at its lower end, also when one comes as
//                     the app comes back to the front, and there is
//                     nothing to scroll.  Dragging it puts the keyboard
//                     away, as dragging a scroll or a list does
//   "bar"             a row at the bottom of the screen that it is in (the
//                     root, a screen of ios_push), which stays above the
//                     keyboard: the field and the button of a conversation
//                     (with the style "keyboard" = "over" under it: the
//                     tabs of an app); its ground is iOS's material of
//                     bars, or its style "background"
//   "tabs"            screens beside each other, a tab for each at the
//                     bottom: each view in it is a screen, and its styles
//                     "tab" (the text), "symbol" (of SF Symbols) and "badge"
//                     (a number, "" or "0" for none) make its tab; the value
//                     is the number of the screen in front, "change" when
//                     the person chooses another
//   "date"            a day, or a time, chosen: its value is seconds since
//                     1970 (UTC); the style "date" is "date", "time" or
//                     "both" (the default); with an empty text it is as
//                     wide as what is chosen
//   "scanner"         the picture of the camera, which reads QR codes:
//                     "found" with the text in ios_text(v), "denied" with 1
//                     in ios_value(v) when the person said no, 2 when the
//                     device has no camera; the camera stops when the view
//                     goes.  The app's Info.plist has NSCameraUsageDescription
//   "video"           a video that plays: from a file (ios_video_file), or
//                     from bytes that the program gives by range
//                     (ios_video_from), so that it begins before all of it
//                     is there; ios_video_play starts and stops it
//   "map"             a map with a point and a circle (ios_map): "change"
//                     when the person moved the map or tapped a point, the
//                     place in the middle in ios_map_at.  It shows where the
//                     device is only with the style "me" = "1"
//   "split"           two columns where there is room (an iPad, a large
//                     iPhone turned): its first view and its second; where
//                     there is not, the first, or the second when its value
//                     is 1
// ios_add puts it into parent as the last one; a view that is in the
// screen already moves there.  ios_insert puts it in front of the view
// before (0: as the last one).
extern fn ios_new(kind: string) (r: i64)
extern fn ios_add(parent: i64, v: i64)
extern fn ios_insert(parent: i64, v: i64, before: i64)

// Scroll the talk v until its view child is in sight (in the middle, or
// as near to it as the talk can scroll; a talk whose views all have room
// does not scroll).
extern fn ios_scroll_to(v: i64, child: i64)

// The acts of v, one a line ("Reply\nCopy\nDelete"): a long press on v
// shows them, a swipe shows them on a row of a list, and VoiceOver offers
// them.  The event "act" of v comes with the number of the act (from 0) in
// ios_value(v).  "" takes them away.
extern fn ios_acts(v: i64, lines: string)

// Take v, and everything in it, out of the screen; its number is free
// then.  ios_clear takes out what is in v.
extern fn ios_remove(v: i64)
extern fn ios_clear(v: i64)

// How many views are in v, and the one at place i (from 0; 0 when there
// is none).
extern fn ios_count(v: i64) (r: i64)
extern fn ios_child(v: i64, i: i64) (r: i64)

// The text of a text, a title, a button, a field, a toggle, a stepper,
// a picker (its label), a section (its heading) or an image (its
// symbol).
extern fn ios_set_text(v: i64, text: string)
extern fn ios_text(v: i64) (r: string)

// The value of a slider, a stepper, a toggle, a picker or a progress
// bar, their range and the step of a slider or a stepper (0: a slider
// moves freely; a stepper's step is 1 unless set).
extern fn ios_set_value(v: i64, value: f64)
extern fn ios_value(v: i64) (r: f64)
extern fn ios_set_range(v: i64, low: f64, high: f64)
extern fn ios_set_step(v: i64, step: f64)

// The choices of a picker, one a line: "Red\nGreen\nBlue".
extern fn ios_set_options(v: i64, lines: string)

// Whether the user can use v (a button, a field, ...); true at first.
extern fn ios_set_enabled(v: i64, on: bool)

// What VoiceOver says for v.  A text, a button and the like say their
// text by themselves; an image or a canvas needs a label.  The label of
// a field or a secure field is also the gray text it shows while it is
// empty, unless ios_set_hint gives another one.  A view with a handler of
// "tap" that is not a control is one button for VoiceOver, with the
// texts in it, or with its label: a button of that name also when nothing
// in it is read (a symbol, a drawing).
extern fn ios_set_label(v: i64, text: string)

// The gray text of a field, a secure field or a field that grows while it
// is empty ("Write a message"), apart from its label, which VoiceOver
// says ("Message to Alice").
extern fn ios_set_hint(v: i64, text: string)

// How v looks:
//   "color", "background"   "#204060", "#204060cc", "rgb(32 64 96)",
//                           "red", ... (the colors of lib/web.al); the
//                           background of ios_root(), of a screen of
//                           ios_push and of a sheet reaches the edges of
//                           the screen, behind the clock and under the bar
//                           at the bottom; that of a "bar" takes the place
//                           of iOS's material of bars and reaches the lower
//                           edge of the screen, also behind the keyboard
//                           ("clear": no ground at all); "color" of a
//                           "progress" is the part filled, and its
//                           "background" the rest
//   "behind"                the number of an "image" (ios_new) whose
//                           picture is the ground of v: it fills v, cut at
//                           its "corner", and does not make v larger; one
//                           picture serves many views, and "background"
//                           lies over it (a color that lets it through
//                           darkens it)
//   "font"                  "largetitle", "title", "title2", "title3",
//                           "headline", "body", "callout", "caption",
//                           "footnote", "mono"
//   "weight"                of the letters of any font: "regular",
//                           "medium", "semibold", "bold"
//   "padding"               points of room around v: "8" on every side,
//                           "8 16" above and below, then at the sides,
//                           "8 16 4" above, at the sides, below, "8 16 4
//                           0" above, right, below, left (as in CSS)
//   "corner"                points: round corners of its background, its
//                           border, the picture behind it, and of a picture
//                           of an image (one shown whole too)
//   "border"                a line around v: its width in points and its
//                           color, "1 #d0d6da/#30383d"
//   "width", "height"       points
//   "fill"                  of an image: "1", the picture fills the width
//                           and height and is cut at their edges
//   "align"                 "leading", "center" or "trailing": the views
//                           of a column, or the lines of a text; "top",
//                           "bottom" (or "center"): the views of a row and
//                           of a flow; and where the views of an "over" lie
//   "spacing"               points between the views of a column or a
//                           row (12 unless set)
//   "picker"                "menu", "segmented", "wheel" or "inline"
//   "list"                  "inset", "plain" or "grouped"
//   "scheme"                of ios_root(): "dark" or "light"
//   "content"               of a field or a secure field, what it holds,
//                           for the keyboard and autofill: "username",
//                           "email", "password", "newpassword", "code"
//                           (a one-time code), "url", "phone"
//   "lines"                 of a field: "1 6", a field that grows from one
//                           line to six as the person writes, then
//                           scrolls; return is a new line in it, from any
//                           keyboard, and return with the command key of a
//                           keyboard is "submit", as in an editor.  While
//                           a word is composed (Japanese), return takes it
//                           over and nothing else.  Of a text or a
//                           title: "1 2", at most two lines, then it ends
//                           with "…"
//   "keyboard"              of a bar: "over", the keyboard covers it (the
//                           tabs of an app), and a bar of the views above
//                           it (the field of a conversation) stands right
//                           on the keys; without it a bar stays above the
//                           keyboard
//   "edge"                  of a field, a secure field or an editor: "0",
//                           no frame and no ground of its own (a field in
//                           a box of the program)
//   "select"                of a text: "1", the person can select and copy
//                           it
//   "heading", "chosen"     "1": VoiceOver says that v is a heading (and
//                           goes from heading to heading), that v is the
//                           one chosen (a tab, a choice of several)
//   "hidden"                "1": VoiceOver says nothing of v (a picture
//                           that only adorns, a symbol that VoiceOver would
//                           read by its name, a text that a label says)
//   "on", "off"             "1": VoiceOver says that v is a switch, and
//                           that it is on or off (a switch of the program's
//                           own, a view with "tap")
// A style that takes a color takes two as well, for light and for dark
// mode: "#ffffff/#101416".
extern fn ios_style(v: i64, name: string, value: string)

// Put the cursor into the field, secure field or editor v, and the
// keyboard up; 0 takes the cursor out of any, and the keyboard away.  A
// field that is not on the screen yet gets it when it comes.
extern fn ios_focus(v: i64)

// Have VoiceOver read text out now, while it is on, as what has just
// changed: an answer that came, a message that was sent.
extern fn ios_say(text: string)

// --- screens ---

// The title above the screen; without one there is no bar.
extern fn ios_set_title(title: string)

// Show v as a screen of its own above the others, with a title and a
// button that goes back; ios_pop goes back from the top one.  When a
// screen goes, by either way, v gets the event "close".
extern fn ios_push(v: i64, title: string)
extern fn ios_pop()

// Show v as a screen that comes from below (a sheet), with a title; the
// person pulls it down, or ios_pop takes it away, and v gets "close".  One
// at a time.
extern fn ios_sheet(v: i64, title: string)

// A message with a button OK.  With a function f there is also Cancel,
// and f(1) is called for OK and f(0) for Cancel.
extern fn ios_alert(title: string, message: string, f: i64)

// --- events ---

// Call f(v) whenever the event name comes to v:
//   "tap"         a button, or any other view that is touched (a row of
//                 a list, a text, a canvas)
//   "change"      a field, an editor, a toggle, a slider, a stepper, a
//                 picker
//   "submit"      a field when the user presses return
//   "touchdown", "touchmove", "touchup"   a canvas
//   "close"       a screen of ios_push or ios_sheet that goes away
//   "top", "end"  a talk scrolled near its top or its end
//   "act"         an act of ios_acts: its number in ios_value(v)
//   "pull"        a list pulled down to be loaded anew
// and f(row) for "delete" of a list: the user swiped row away.  The row
// stays until the program removes it.
extern fn ios_on(v: i64, name: string, f: i64)

// The place of the touch being handled, in the units of the canvas.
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

// The size of the picture in units, from (0, 0) at the top left;
// setting it clears the picture.  The screen shows it as large as it
// fits.
extern fn ios_canvas(v: i64, width: i64, height: i64)

// Shapes and text, as on a canvas of a web page: the colors are those of
// ios_style, the font is a size and words ("16px", "bold 20px mono",
// "italic 12px serif", "700 9px rounded"), y of a text is its base line,
// and lines have round ends.  Each one is drawn over what is there; a
// rectangle of one color (not see-through) over the whole canvas begins
// a new picture.  A color that is not one draws nothing.
extern fn ios_fill_rect(v: i64, x: f64, y: f64, w: f64, h: f64, color: string)
extern fn ios_fill_circle(v: i64, x: f64, y: f64, radius: f64, color: string)
extern fn ios_line(v: i64, x1: f64, y1: f64, x2: f64, y2: f64, width: f64, color: string)
extern fn ios_draw_text(v: i64, text: string, x: f64, y: f64, font: string, color: string)

// The whole picture at once, one pixel for each unit: 4 bytes for a
// pixel, red, green, blue and opacity, row by row.  The pixels stay sharp
// when the picture is shown larger; shapes drawn later go over them.
extern fn ios_pixels(v: i64, rgba: [u8])

// --- data ---

// Text that the app keeps under a name, also when it is started again.
// ios_load gives "" when there is none.
extern fn ios_load(name: string) (r: string)
extern fn ios_save(name: string, text: string) (r: bool)

// A line in the log of the app (Xcode's console, or
// xcrun simctl spawn booted log stream).
extern fn ios_log(text: string)

// The addresses of a DNS name from the resolver of the system
// (getaddrinfo), which is what an app on iOS has instead of
// /etc/resolv.conf: one line of text for each address ("192.0.2.1",
// "2001:db8::1"), "" when there is none.  net_ip_parse of lib/net.al reads
// each line; lib/dns.al does the same elsewhere.  It waits for the
// answer, so call it away from the main thread when it may take long.
extern fn ios_resolve(name: string) (r: string)

// --- requests ---
//
// As web_fetch and web_request of lib/web.al, with the networking of the
// system (URLSession): it follows redirects, speaks HTTP/2 and HTTP/3
// where the server does, and checks the certificates of https.  iOS lets
// an app talk without TLS (http://, ws://) only to the local network, and
// only when the app says so in its Info.plist (the option --local of
// ios/alang-app.sh and ios/alang-xcode.py).

// Read the address url and call f(status) on the main thread when the
// answer is there: the status of HTTP (200, 404, ...), or 0 without an
// answer.  ios_answer is its text, in that call only.
extern fn ios_fetch(url: string, f: i64)
extern fn ios_answer() (r: string)

// A request with a method ("POST", "PUT", "DELETE", ...), header lines
// ("Content-Type: application/json\nAuthorization: Bearer ..."; "" for
// none) and a body (an empty slice for none).  f(status) is called as for
// ios_fetch; in that call ios_answer is the text of the answer,
// ios_answer_header(name) one of its headers ("" when it has none of
// that name), and ios_answer_data its bytes.  These bytes are the
// host's and stay for that call only: copy what is to stay (do not free
// them).
extern fn ios_request(method: string, url: string, headers: string, body: [u8], f: i64)
extern fn ios_answer_data() (r: [u8])
extern fn ios_answer_header(name: string) (r: string)

// --- WebSocket ---

// A connection of WebSocket to url ("wss://example.org/path"): its
// number.  opened(ws) is called when it is open, got(ws) for every message
// that comes (ios_message gives its bytes, the host's, in that call only;
// a message of text comes as its bytes in UTF-8), and closed(ws) once at
// the end, also when it could not open.  ios_ws_send sends the bytes as
// one message: true, or false when the connection is not open.
// ios_ws_close closes it; closed comes after that too.
extern fn ios_ws(url: string, opened: i64, got: i64, closed: i64) (r: i64)
extern fn ios_ws_send(ws: i64, data: [u8]) (r: bool)
extern fn ios_ws_close(ws: i64)
extern fn ios_message() (r: [u8])

// --- passkeys ---
//
// The client side of lib/passkey.al, as web_passkey_* of lib/web.al: the
// options that the server made go to iOS, which asks the user (Face ID,
// Touch ID, the code of the device, or a passkey of another device), and
// its answer goes back to the server, all as the JSON of WebAuthn Level
// 3 that a browser writes.  iOS takes the passkeys of a domain only for
// an app that the domain names: the app has the entitlement
// com.apple.developer.associated-domains with webcredentials:DOMAIN (the
// RP ID of the options; ios/alang-xcode.py --entitlements), and the site
// serves /.well-known/apple-app-site-association (passkey_apple_site).
// Only in an app, not in its extensions.

// A new passkey with the options: f(1) with the answer, which ios_answer
// gives in that call, for passkey_register; or f(0) with what went wrong
// in ios_answer ("NotAllowedError: ..." when the user said no,
// "InvalidStateError: ..." when the device has a passkey of the user
// already, "UnknownError: ..." for the rest, such as an app that the
// domain does not name).
extern fn ios_passkey_create(options: string, f: i64)

// Sign in with a passkey: f as above, the answer for passkey_login_read.
// With autofill iOS asks nothing now: it offers the passkeys of the site
// above the keyboard of a field whose style "content" is "username", and
// f comes when the user picks one.  One request waits at a time: a new
// one, or ios_passkey_cancel, ends the one before, whose f gets 0 and
// "AbortError: ...".
extern fn ios_passkey_get(options: string, autofill: bool, f: i64)
extern fn ios_passkey_cancel()

// What the device has, as web_passkey_ready: f(bits), 1 passkeys, plus 2
// when the device has a code (without one iOS makes no passkey), plus 4
// autofill.
extern fn ios_passkey_ready(f: i64)

// --- the life of the app, and work for the host ---

// Call f whenever the event name comes to the app:
//   "active"      the app is in front and gets touches: f(0)
//   "inactive"    it is in front and gets none (a call comes, the user
//                 looks at the other apps): f(0)
//   "background"  it went behind the others: f(0).  iOS suspends it a few
//                 seconds later; its sockets may not work after that
//                 (see the guide)
//   "foreground"  it comes to the front again, before "active": f(0)
//   "network"     at once, and when the way to the network changes:
//                 f(kind), 0 none, 1 Wi-Fi, 2 cellular, 3 wired, 4 another
//                 (a new address on the same kind comes as well)
//   "push"        a remote notification came, in front or in the
//                 background; the app's Info.plist has the background
//                 mode remote-notification.  f(n), with the notification
//                 as JSON in ios_message(); the program ends the work n
//                 with ios_done(n, 0) when it got something new, 1 when
//                 not, 2 when it failed.  In the background iOS gives it
//                 about 30 seconds, and starts the app for it when it
//                 does not run (main runs first, with no screen)
//   "fetch"       iOS asks the app to fetch what is new (background
//                 mode fetch): f(n), as "push" without a notification.
//                 xcrun simctl push of a notification with
//                 content-available comes this way in the simulator
//   "token"       the device token of remote notifications
//                 (ios_push_register): f(1) with the token's bytes in
//                 ios_message(), or f(0) with the reason as text
//   "open"        the user opened a notification: f(0), its userInfo as
//                 JSON in ios_message()
//   "url"         an address opened the app: a scheme of its own
//                 (CFBundleURLTypes of its Info.plist) or a universal
//                 link (https of a domain of its associated domains,
//                 applinks:).  f(0), the whole address, with what stands
//                 behind its # too, as text in ios_message().  When the
//                 address started the app, main runs first and the event
//                 comes after it; an address that came before the program
//                 had a handler waits for one
//   "expire"      the time of the background task n is over: f(n); the
//                 task has ended as failed
//   "size"        the window got another width or height (the device
//                 turned, the iPad's window was made narrower), or the
//                 person chose letters of another size: f(0); ios_info
//                 says them
// Any other name is the app's own: Alang.call(name, bytes) of its Swift
// calls f(n) with the bytes in ios_message(), and the program answers
// with ios_reply(n, bytes) (or ios_done).  The notification service
// extension of ios/app/NotificationService.swift calls "notification".
// f = 0 takes the handler away.
extern fn ios_on_app(name: string, f: i64)

// The end of the work n of "push", "fetch", a background task or a call
// of the Swift of the app: a result, or bytes for Alang.call.  At once in
// the handler or later, from any thread; false when n had ended (twice,
// or after "expire").
extern fn ios_done(n: i64, result: i64) (r: bool)
extern fn ios_reply(n: i64, data: [u8]) (r: bool)

// The kind of the last event "network" (as there), or -1 before the
// first.
extern fn ios_network() (r: i64)

// What the app is: "bundle" (its bundle ID), "name", "version", "build",
// "kind" ("app", or "extension" in an extension of the app), "system"
// (the version of iOS), "memory" (the bytes that iOS counts against the
// limit of the process, its footprint), "available" (the bytes it may
// still take before iOS ends it; 0 where iOS has no limit, as in the
// simulator).  And what the person set: "languages" (theirs, in their
// order: "ja-JP en-US"), "region" ("JP"), "hours" ("12" or "24", the
// clock of their settings), "zone" (the time zone, "Asia/Tokyo"; the
// minutes ahead of UTC are time_zone_minutes of lib/time.al), "width"
// and "height" (of the app's window, in points: "402"), "letters" (the
// size of the letters that the person chose, in percent: "100" the
// usual, "82" the smallest, "312" the largest; the event "size" comes
// when one of the three changes; "" in an extension).
extern fn ios_info(name: string) (r: string)

// The path of a folder of the app: "documents", "library", "support"
// (Application Support, made when it is not there), "caches", "tmp", or
// an app group of the app's entitlements ("group.com.example.app"),
// which the app shares with its extensions; "" when there is none.
extern fn ios_folder(name: string) (r: string)

// Run f(x) on a thread of its own, for work that waits (sockets of
// lib/net.al, files) while the main thread goes on; true when it runs.
// It may end the work of a handler with ios_done or ios_reply.
fn ios_thread(f: i64, x: i64) (r: bool)
{
    mut r = __thread_spawn(f, x) == 1
}

// Call f(0) on the main thread, soon: from any thread, for a thread of
// ios_thread that has to tell the views (which only the main thread
// touches) that something came.  The calls of one thread come in their
// order; one made on the main thread comes after the handler that made
// it.  Also in an extension.
extern fn ios_main(f: i64)

// --- secrets, the person, and files out of backups ---
//
// A secret is a few bytes in the Keychain (a generic password of the
// service "alang"), which this device alone opens, and only after its
// first unlock since it was started: it is in no backup and goes to no
// other device.  group is "" for the app's own, or a keychain access
// group of the app's entitlements (keychain-access-groups,
// "TEAMID.org.example.shared"), which an extension of the app with the
// same group reads too.  They may be called from any thread, and in an
// extension (--extension).

// What ios_secret gives besides the length of a secret.
const IOS_NONE = -1             // there is no secret of the name
const IOS_NOT_NOW = -2          // not before the first unlock of the device
const IOS_CANNOT = -3           // another error (an app not signed for the group)
const IOS_GUARDED = -4          // a guarded secret: only ios_secret_ask gives it

// Keep the bytes as the secret name: true when they are kept.
extern fn ios_secret_set(name: string, data: [u8], group: string) (r: bool)

// The secret name into out: its length (the bytes that fit are in out; a
// length above out.len says how much room it needs), IOS_NONE, IOS_NOT_NOW,
// IOS_CANNOT, or IOS_GUARDED for a secret of ios_secret_guard, whose
// bytes it never gives.
extern fn ios_secret(name: string, group: string, out: [u8]) (n: i64)

// Keep the bytes as a guarded secret name of the app's own: iOS gives
// them only after it asked the person (Face ID, Touch ID or the code of
// the device: an access control of userPresence), and only while the
// device has a code (WhenPasscodeSetThisDeviceOnly: iOS deletes it when
// the code is taken away).  It takes the place of a secret of the name.
// true when they are kept; false when the device has no code.
extern fn ios_secret_guard(name: string, data: [u8]) (r: bool)

// iOS asks the person for the guarded secret name, with the reason (what
// it shows for Touch ID and the code; for Face ID the app's Info.plist has
// NSFaceIDUsageDescription): f(1) with its bytes in ios_message(), in that
// call only (then they are wiped), f(0) when the person gave up or was
// not the one, f(-1) when there is no such secret (also after the code of
// the device was taken away, or for a secret that is not guarded).  The
// question holds no thread of the program.  Only in an app.
extern fn ios_secret_ask(name: string, reason: string, f: i64)

// The secret name is gone, guarded or not: true, also when there was
// none.
extern fn ios_secret_drop(name: string, group: string) (r: bool)

// Ask the person who holds the device who they are: Face ID, Touch ID or
// the code of the device.  f(1) it is them, f(0) no or given up, f(-1) the
// device has no code set (so nothing to ask).  The app's Info.plist has
// NSFaceIDUsageDescription, the reason that iOS shows for Face ID; reason
// is what it shows for Touch ID and the code.  Only in an app.
extern fn ios_confirm(reason: string, f: i64)

// The file or folder at path is in no backup of the device (iCloud, or a
// computer), and protected until the first unlock after the device
// started: what is made in a folder later is protected so too.  true when
// both are set.
extern fn ios_keep_here(path: string) (r: bool)

// --- pictures and videos ---
//
// A picture leaves the device only after it was opened and written anew
// with ios_jpeg, so that none of the camera's notes on place, time and
// device go along: the program cuts it and covers parts of it on its
// points in between.  Only in an app.

// Show the system's picker of pictures (what 1), videos (2) or both (3),
// at most most of them (0: any number): it hands over what the person
// chose and needs no right to the library.  f(n): how many were chosen,
// 0 when the person gave up.
extern fn ios_pick(what: i64, most: i64, f: i64)

// A picture (what 1) or a video (2; 3 either) from the camera alone, with
// no way to the library: f(1), f(0) when the person gave up, f(-1) when
// the device has no camera (the simulator) or the person said no.  The
// app's Info.plist has NSCameraUsageDescription.  The file of the item
// (ios_file_read) is the picture as the camera took it, HEIC (or JPEG),
// with the camera's notes (the time, the device, its settings), or the
// video; with what + IOS_WITH_PLACE also the place of the device, when the
// app may know it (ios_position) and iOS knows it from the last five
// minutes, else none.
extern fn ios_camera(what: i64, f: i64)

const IOS_WITH_PLACE = 4        // ios_camera: the place in the notes of the picture

// What ios_pick or ios_camera gave, item i (from 0).  The file itself of
// item i, as it was picked or taken, is file i of ios_file_name,
// ios_file_size and ios_file_read: the original, with its notes, for the
// person's own keeping; what goes to others is made anew with ios_jpeg or
// ios_video_make.
struct IosPicked {
    kind: i64,          // 1 a picture, 2 a video
    width: i64,         // points, as it is to be shown
    height: i64,
    bytes: i64,         // the size of its file
    ms: i64             // the length of a video
}

extern fn ios_picked_info(i: i64, out: [i64]) (r: bool)

// Item i into out: true, or false when there is none.
fn ios_picked(i: i64, out: *IosPicked) (r: bool)
{
    let info: [i64] = make([i64], 5)
    mut r = ios_picked_info(i, info)
    if r {
        mut out.kind = info[0]
        mut out.width = info[1]
        mut out.height = info[2]
        mut out.bytes = info[3]
        mut out.ms = info[4]
    }
    free(info)
}

// Open the picture of item i, or of bytes that came from somebody (JPEG,
// HEIC, PNG, WebP), by the system on a thread of its own: upright, no
// side longer than most (0: as it is).  Its width and height are read
// first, and a picture of more than 100,000,000 points or a side above
// 32768 is refused before its points are unpacked.  f(1): it is open
// (ios_picture_size, ios_picture_rgba); f(0): it is none, or too large.
extern fn ios_picture_open(i: i64, most: i64, f: i64)
extern fn ios_picture_read(data: [u8], most: i64, f: i64)

extern fn ios_picture_width() (r: i64)
extern fn ios_picture_height() (r: i64)

// The size of the picture that is open.
fn ios_picture_size() (w: i64, h: i64)
{
    mut w = ios_picture_width()
    mut h = ios_picture_height()
    return
}

// Its points, 4 bytes each (red, green, blue, opacity), row by row, into
// out of width * height * 4 bytes: true, false when the size is not that.
extern fn ios_picture_rgba(out: [u8]) (r: bool)

// The points as a JPEG with nothing in the file but the picture (no Exif,
// no place, no time, no device, no profile), quality 1 to 100: f(1) with
// its bytes in ios_answer_data (the host's, in that call only), f(0).
extern fn ios_jpeg(rgba: [u8], width: i64, height: i64, quality: i64, f: i64)

// Show the picture of the bytes (a JPEG, ...) in the view v, of the kind
// "image": opened on a thread of its own, as large as a screen shows it.
extern fn ios_set_picture(v: i64, data: [u8])

// --- video ---

// Make item i of ios_pick (a video) anew, on a thread of its own: from
// from_ms to to_ms (0: to its end), lines high (0: as it is), upright,
// as H.264 and AAC in an MP4 with nothing else in it (no place, no time,
// no device; the times of creation in its boxes are 0), with its sound or
// without it, no larger than most_bytes (0: as it comes), into the file at
// path.  f(1) when it is written, f(0) when not (or ios_video_stop).
extern fn ios_video_make(i: i64, from_ms: i64, to_ms: i64, lines: i64, sound: bool, most_bytes: i64, path: string, f: i64)

// Stop the video that is made: its f gets 0 (also when it was written just
// before), and nothing is left at its path.
extern fn ios_video_stop()

// f(thousandths) on the main thread while a video is made (0 takes it
// away).
extern fn ios_on_progress(f: i64)

// frame(ms) for each frame of the video that is made, on its thread (not
// the main one): ios_frame_read gives the frame as RGBA (ios_frame_width
// by ios_frame_height points), ios_frame_write puts it back changed (a
// person in the background covered).  0 takes it away.
extern fn ios_video_frames(frame: i64)
extern fn ios_frame_width() (r: i64)
extern fn ios_frame_height() (r: i64)
extern fn ios_frame_read(rgba: [u8]) (r: bool)
extern fn ios_frame_write(rgba: [u8]) (r: bool)

// The view v, a "video", plays the file at path.
extern fn ios_video_file(v: i64, path: string)

// The view v plays a video of size bytes that the program gives: f(at)
// asks for the bytes at at (on the main thread), and the program answers
// with ios_video_give(v, at, bytes), as many as it has from there, now or
// later.  No server is asked.
extern fn ios_video_from(v: i64, size: i64, f: i64)
extern fn ios_video_give(v: i64, at: i64, data: [u8])

// Play or stop the video of v; its state: 1 ready to play, 0 not yet, -1
// failed or none.
extern fn ios_video_play(v: i64, on: bool)
extern fn ios_video_state(v: i64) (r: i64)

// --- a map ---

// The map v shows the place (degrees) in the middle with a circle of that
// radius around it.
extern fn ios_map(v: i64, lat: f64, lon: f64, meters: f64)

// The place in the middle of the map v and its radius into out (3
// numbers): latitude, longitude, meters.  true, false for no map.
extern fn ios_map_at(v: i64, out: [f64]) (r: bool)

// --- files in and out, sharing, other apps ---

// Files that the person chooses (copies of the app's own, which stay
// until the app ends), at most most (0: any number): f(n), 0 when the
// person gave up.
extern fn ios_file_pick(most: i64, f: i64)

// The name and the size of file i, and its bytes from at on into buf: as
// many as fit, 0 at its end, -1 when there is no such file.  ios_file_read
// may be called from any thread (ios_thread), in pieces, for files of any
// size.  The files are those of the last ios_file_pick, ios_pick or
// ios_camera: of the latter two the files of their items, byte for byte
// as the library has them (a photo of an iPhone: HEIC with its Exif) or
// as the camera took them, under a name that ends as the file does
// (".heic", ".jpeg", ".mov"); "" and -1 for an item without one.
extern fn ios_file_name(i: i64) (r: string)
extern fn ios_file_size(i: i64) (r: i64)
extern fn ios_file_read(i: i64, at: i64, buf: [u8]) (n: i64)

// The file at path saved where the person says, under the name: f(1),
// f(0) when the person gave up.
extern fn ios_file_save(name: string, path: string, f: i64)

// The system's sheet that shares the text, the file at path, or both
// ("" for none) with another app.
extern fn ios_share(text: string, path: string)

// Open the address in another app (Safari for https, Mail for mailto):
// true when iOS got it.  An https address whose app is not on the phone
// opens in Safari: what is meant for an app goes with ios_open_app.
extern fn ios_open(url: string) (r: bool)

// Open the address only in an app that takes it: a universal link for
// https (never Safari in its place), a scheme as it is.  f(1) when an app
// took it, f(0) when none did, and then nothing was opened and nothing
// left this app.
extern fn ios_open_app(url: string, f: i64)

// --- the position, once ---

// One reading of where the device is, at most ms milliseconds.  The first
// call asks the person, for "while using the app" and never for "always";
// the app's Info.plist has NSLocationWhenInUseUsageDescription.  f(1)
// there is one, f(0) none within the time, f(-1) the person said no or
// the device has it off.
extern fn ios_position(ms: i64, f: i64)

// The reading into out (5 numbers): latitude, longitude, the error in
// meters (kilometers when the person turned the precise position off),
// its age in seconds, and 1 when iOS says that it was simulated.  false
// before a reading.
extern fn ios_position_read(out: [f64]) (r: bool)

// --- where faces and writing are in a picture ---

// Look for faces (what 1) or writing (2) in the picture of RGBA points,
// on a thread: f(n) how many were found, f(-1) when it could not look.
// Only where they are: nothing says who it is or what is written.
extern fn ios_find_in(rgba: [u8], w: i64, h: i64, what: i64, f: i64)

// The place of what was found, i (from 0), into out (4 numbers): x, y,
// width and height in the points of the picture, from its top left.
extern fn ios_found(i: i64, out: [f64]) (r: bool)

// --- Apple's check for nudity ---

// Whether the check of Apple (SensitiveContentAnalysis) is on: the person
// turned it on (or Screen Time for a child), and the app is signed with
// com.apple.developer.sensitivecontentanalysis.client.
extern fn ios_sensitive_ready() (r: bool)

// Check the picture of RGBA points on the device: f(1) it is nudity, f(0)
// no, f(-1) the check is off or the app is not signed for it.  Apple's
// rule: the answer does not leave the device.
extern fn ios_sensitive(rgba: [u8], w: i64, h: i64, f: i64)

// --- copying ---

// The text onto the clipboard, for this device only (not to the person's
// other devices), and gone after seconds (0: it stays).  Only in an app.
extern fn ios_copy(text: string, seconds: i64)

// --- remote notifications, background tasks and notifications ---
//
// Only in an app.  These need entitlements and keys of the app's
// Info.plist (ios/alang-xcode.py --entitlements and --plist).

// Ask iOS for the device token of remote notifications: it comes as the
// event "token".  The app is signed with the entitlement aps-environment
// (a paid membership of the Apple Developer Program).
extern fn ios_push_register()

// Ask the user whether the app may show notifications: f(1) yes, f(0)
// no.  iOS asks once; later calls give the answer at once.  quiet asks
// nothing for now: iOS lets the app's notifications go quietly into the
// Notification Center, where the user decides to keep or end them
// (provisional authorization).  f may be 0.
extern fn ios_notify_allow(quiet: bool, f: i64)

// Show a notification after ms milliseconds (0: now), with a title and a
// text; id names it ("" for a new name each time), and a new one of the
// same id takes the place of the one before.  It shows also when the
// app is in front.
extern fn ios_notify(id: string, title: string, body: string, ms: i64)

// As ios_notify, in a thread (the conversation it belongs to; "" for
// none) and with a level: "passive" (no light and no sound), "active",
// "time-sensitive" (with its entitlement).
extern fn ios_notify_with(id: string, title: string, body: string, ms: i64, thread: string, level: string)

// Take the notification id away, shown or yet to show; ios_notify_drop_
// thread all of a thread: what was read on the phone goes from the lock
// screen.
extern fn ios_notify_drop(id: string)
extern fn ios_notify_drop_thread(thread: string)

// The number on the icon of the app (0: none).
extern fn ios_badge(n: i64)

// The handler of the background task id: f(n) when iOS runs it, and the
// program ends the work n with ios_done(n, 0) (or 1; 2: it failed).  id
// is in BGTaskSchedulerPermittedIdentifiers of the app's Info.plist, and
// ios_task is called in main, before the app finished starting: false
// otherwise.
extern fn ios_task(id: string, f: i64) (r: bool)

// Ask iOS to run the task id not before seconds from now: a refresh (a
// short task, background mode fetch) or, with processing, a longer one
// that needs the network (background mode processing).  false when iOS
// does not take it (always in the simulator).
extern fn ios_task_schedule(id: string, seconds: i64, processing: bool) (r: bool)

// --- the way back ---

// AlangKit calls every handler through this function.
export fn ios_call(f: i64, x: i64)
{
    let r: i64 = __call_fn(f, x)
}
