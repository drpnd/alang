// lib/web.al: the page of a web app, for programs made with
// dfvm-as --target=web and started by web/page.js.
//
// An element of the page is a number, which web_find and web_new give; 0
// is no element.  A handler is a function with one parameter, by name or
// as a closure, which may keep variables of the function around it:
//
//   import "lib/web.al"
//
//   fn main() (r: i64)
//   {
//       let body: i64 = web_find("body")
//       let button: i64 = web_new("button")
//       web_set_text(button, "Hello")
//       web_add(body, button)
//       web_on(button, "click", |e| web_set_text(e, "Hello again"))
//       mut r = 0
//   }
//
// main ends when the page is set up; what comes later are calls of the
// handlers, one at a time.  A handler that takes long holds up the page,
// so long work goes in pieces through web_after or web_frame.
//
// These are functions of JavaScript in web/page.js.  A program declares
// more `extern fn`s in the same way and gives them to start() there.
// Each says needs(web): a node of a graph that calls one runs in a page
// (SYNTAX.md, "The hosts that a node needs").
//
// Import it as import "lib/web.al".

// --- elements ---

// The first element that the CSS selector matches ("#board", "body").
extern fn web_find(selector: string) (r: i64) needs(web)

// A new element, which web_add puts into the page as the last one in
// parent.  An element that is in the page already moves there.
extern fn web_new(tag: string) (r: i64) needs(web)
extern fn web_add(parent: i64, e: i64) needs(web)

// Take e, and everything in it, out of the page.  Their numbers are free
// for new elements then.  web_clear takes out what is in e.
extern fn web_remove(e: i64) needs(web)
extern fn web_clear(e: i64) needs(web)

// The text in e; it is never read as HTML.
extern fn web_set_text(e: i64, text: string) needs(web)
extern fn web_text(e: i64) (r: string) needs(web)

// What the user wrote into or chose in a form element.  For a checkbox it
// is "1" or "".
extern fn web_set_value(e: i64, value: string) needs(web)
extern fn web_value(e: i64) (r: string) needs(web)

// Attributes, styles and classes: web_set(e, "title", "..."),
// web_style(e, "color", "red"), web_class(e, "done", true).
extern fn web_set(e: i64, name: string, value: string) needs(web)
extern fn web_get(e: i64, name: string) (r: string) needs(web)
extern fn web_unset(e: i64, name: string) needs(web)
extern fn web_style(e: i64, name: string, value: string) needs(web)
extern fn web_class(e: i64, name: string, on: bool) needs(web)
extern fn web_focus(e: i64) needs(web)

// --- events ---

// Call f(e) whenever the event name ("click", "input", "keydown",
// "pointermove", ...) comes to e.
extern fn web_on(e: i64, name: string, f: i64) needs(web)

// The event that is being handled: the key ("a", "Enter", "ArrowLeft"),
// the place of the pointer in e (in the pixels of the canvas when e is
// one), and the buttons that are down (1 left, 2 right, 4 middle, added
// up).  web_prevent keeps the browser from doing what it does by itself.
extern fn web_key() (r: string) needs(web)
extern fn web_x() (r: f64) needs(web)
extern fn web_y() (r: f64) needs(web)
extern fn web_buttons() (r: i64) needs(web)
extern fn web_prevent() needs(web)

// --- time ---

// Call f(t) once after ms milliseconds, every ms milliseconds, or before
// the browser draws the next picture; t is the time in milliseconds since
// the page was opened.  web_stop ends what one of them gave its number
// for.
extern fn web_after(ms: i64, f: i64) (r: i64) needs(web)
extern fn web_every(ms: i64, f: i64) (r: i64) needs(web)
extern fn web_frame(f: i64) (r: i64) needs(web)
extern fn web_stop(timer: i64) needs(web)

// --- drawing on a canvas element ---

// The size of the picture in pixels; setting it clears the picture.
extern fn web_canvas(e: i64, width: i64, height: i64) needs(web)

// The colors are CSS colors ("#204060", "rgb(0 0 0 / 50%)"), the font a
// CSS font ("bold 16px sans-serif"); lines have round ends.
extern fn web_fill_rect(e: i64, x: f64, y: f64, w: f64, h: f64, color: string) needs(web)
extern fn web_fill_circle(e: i64, x: f64, y: f64, radius: f64, color: string) needs(web)
extern fn web_line(e: i64, x1: f64, y1: f64, x2: f64, y2: f64, width: f64, color: string) needs(web)
extern fn web_draw_text(e: i64, text: string, x: f64, y: f64, font: string, color: string) needs(web)

// The whole picture at once: 4 bytes for a pixel, red, green, blue and
// opacity, row by row.
extern fn web_pixels(e: i64, rgba: [u8]) needs(web)

// --- data ---

// Text that the browser keeps for this page under a name.  web_load
// gives "" when there is none, web_save false when the browser keeps
// nothing.
extern fn web_load(name: string) (r: string) needs(web)
extern fn web_save(name: string, text: string) (r: bool) needs(web)

// The address of the page ("https://example.org/app/index.html?x=1"),
// by which a program finds the server it came from; "" outside a browser.
extern fn web_url() (r: string) needs(web)

// Read the address url and call f(status) when the answer is there: the
// status of HTTP (200, 404, ...), or 0 without an answer.  web_answer is
// its text, in that call only.
extern fn web_fetch(url: string, f: i64) needs(web)
extern fn web_answer() (r: string) needs(web)

// A request with a method ("POST", "PUT", "DELETE", ...), header lines
// ("Content-Type: application/json\nAuthorization: Bearer ..."; "" for
// none) and a body (an empty slice for none), to a server that the page
// may talk to (its own, or one that allows the page's origin).  f(status)
// is called when the answer is there, as for web_fetch; in that call
// web_answer is its text, web_answer_data its bytes (a new slice that
// free gives back) and web_answer_header(name) one of its headers ("" when
// it has none of that name).
extern fn web_request(method: string, url: string, headers: string, body: [u8], f: i64) needs(web)
extern fn web_answer_data() (r: [u8]) needs(web)
extern fn web_answer_header(name: string) (r: string) needs(web)

// Bytes that the browser keeps for this site under a name (in its
// IndexedDB "alang"), as many as the browser allows.  Each call returns
// at once and calls f later: web_keep with 1 when the bytes are kept and
// 0 when not, web_kept with the number of bytes it found, or -1 when
// there are none (web_data gives them, in that call only, as a new slice
// that free gives back), web_drop with 1 when the name is gone.
extern fn web_keep(name: string, data: [u8], f: i64) needs(web)
extern fn web_kept(name: string, f: i64) needs(web)
extern fn web_data() (r: [u8]) needs(web)
extern fn web_drop(name: string, f: i64) needs(web)

// Ask the browser to keep the data of this site when space runs short
// (navigator.storage.persist()): f(1) when it will, f(0) when not.
extern fn web_persist(f: i64) needs(web)

// Random bytes of the browser (crypto.getRandomValues), as on every other
// system: __random(p, n) puts n of them at p and gives 0.

// --- passkeys ---
//
// The client side of lib/passkey.al: the options that the server made
// (passkey_register_options, passkey_login_options) go to the browser,
// which asks the user (Touch ID, Windows Hello, a phone, a security key),
// and its answer goes back to the server, all as JSON in the forms of
// WebAuthn Level 3.  The page is https, or http on localhost.

// A new passkey (navigator.credentials.create) with the options: f(1)
// with the answer, which web_answer gives in that call, for
// passkey_register; or f(0) with what went wrong in web_answer
// ("NotAllowedError: ..." when the user said no or the time ran out,
// "InvalidStateError: ..." when the authenticator has a passkey of the
// user already).
extern fn web_passkey_create(options: string, f: i64) needs(web)

// Sign in with a passkey (navigator.credentials.get): f as above, the
// answer for passkey_login_read.  With autofill the browser asks nothing
// now: it offers the passkeys of the site in the autofill of a field
// whose attribute autocomplete is "username webauthn", and f comes when
// the user picks one (conditional mediation).  One request waits at a
// time: a new one, or web_passkey_cancel, ends the one before, whose f
// gets 0 and "AbortError: ...".
extern fn web_passkey_get(options: string, autofill: bool, f: i64) needs(web)
extern fn web_passkey_cancel() needs(web)

// Inside f of web_passkey_create or web_passkey_get: the bytes that the
// extension prf gave (WebAuthn Level 3), when the options asked for it
// ("extensions": {"prf": {"eval": {"first": "BASE64URL"}}}): its 32 bytes
// of first go into out, and those of second behind them when out has room
// for both; how many (32 or 64), 0 when there are none (an authenticator
// or browser without prf, or out shorter than 32).  The same passkey with
// the same eval.first gives the same 32 bytes each time, so they can be
// half of a key that opens files: no script sees them unless the program
// gives them away.  web_answer has them too, as base64url in the JSON
// (clientExtensionResults.prf.results).
extern fn web_passkey_prf(out: [u8]) (n: i64) needs(web)

// What the browser has: f(bits), 0 when it has no passkeys (no WebAuthn,
// or a page that is not https); else 1, plus 2 when this device has an
// authenticator that verifies the user (Touch ID, Windows Hello), plus 4
// when it offers passkeys in autofill.
extern fn web_passkey_ready(f: i64) needs(web)

// --- keys that the browser keeps ---
//
// A key of HMAC-SHA-256 that the browser makes and keeps for the site
// (WebCrypto, not extractable, kept in its IndexedDB "alang-keys"): a
// script of the site can make codes with it but never read it, so a copy
// of the site's data alone gives nothing that needs the key.  A program in
// a worker has the same functions as calls that wait (lib/web_worker.al),
// so that the page never sees the codes.

// Make the key of the name: f(1), f(0) when there is one of that name (it
// is never replaced), f(-5) when the browser cannot.
extern fn web_key_make(name: string, f: i64) needs(web)

// HMAC-SHA-256 with the key of the name over data: f(32) with the 32
// bytes in web_data (in that call only), f(0) when there is no such key,
// f(-5) when the browser cannot.
extern fn web_key_mac(name: string, data: [u8], f: i64) needs(web)

// The key of the name is gone: f(1), f(0) when there was none.
extern fn web_key_drop(name: string, f: i64) needs(web)

// --- WebSocket ---

// A connection of WebSocket to url ("wss://example.org/path"): its
// number.  opened(ws) is called when it is open, got(ws) for every message
// that comes (web_message gives its bytes, in that call only, as a new
// slice that free gives back; a message of text comes as its bytes in
// UTF-8), and closed(ws) once at the end, also when it could not open.
// web_ws_send sends the bytes as one message: true, or false when the
// connection is not open; web_ws_waiting is how many bytes sent wait to go
// out.  web_ws_close closes it; closed comes after that too.
extern fn web_ws(url: string, opened: i64, got: i64, closed: i64) (r: i64) needs(web)
extern fn web_ws_send(ws: i64, data: [u8]) (r: bool) needs(web)
extern fn web_ws_waiting(ws: i64) (r: i64) needs(web)
extern fn web_ws_close(ws: i64) needs(web)
extern fn web_message() (r: [u8]) needs(web)

// --- the life of the page ---

// Call f whenever the event name comes to the page, as ios_on_app of
// lib/ios.al:
//   "active"      the page is seen again (another tab, another app, the
//                 screen on): f(0)
//   "background"  it is not seen any more: f(0).  The browser may stop
//                 its timers and connections soon after, and may end it
//                 without another word: keep what must stay now
//   "leave"       the page is being left (closed, reloaded, another page
//                 opened in the tab): f(1) when the browser keeps it to
//                 come back to it (the back-forward cache), f(0) when not.
//                 Close what the page holds open here
//   "network"     at once, and when the way to the network changes:
//                 f(kind), 0 none, 1 Wi-Fi, 2 cellular, 3 wired, 4
//                 another or one the browser does not name
//   "back"        the person went back over a step of web_forward:
//                 f(the steps that are left), with the name of the step
//                 that went in web_answer (in that call)
// Each event comes once.  f = 0 takes the handler away.
extern fn web_on_app(name: string, f: i64) needs(web)

// A step that back (the button of the browser, the gesture of a phone)
// takes away, instead of leaving the page: for a screen that the program
// opens over another.  The event "back" says when it went.
extern fn web_forward(name: string) needs(web)

// What the browser says of the person and the page: "languages" (the
// person's, in their order: "ja-JP en"), "region" ("JP"), "hours" ("12"
// or "24": the clock of the person's language), "zone" (the time zone,
// "Asia/Tokyo"), "isolated" ("1" with shared memory); "" for what it does
// not say.
extern fn web_info(name: string) (r: string) needs(web)

// --- the camera ---

// The camera in the element e, a "video": facing is "environment" (the
// back), "user" (the front) or "" (any).  The browser asks the person
// first.  f(1) when it runs; f(0) with the reason in web_answer
// ("NotAllowedError: ..." when the person said no, "NotFoundError: ..."
// when there is no camera).  Only on https or on the machine itself.
extern fn web_camera(e: i64, facing: string, f: i64) needs(web)

// Its picture now, at width by height points, as RGBA into rgba (width *
// height * 4 bytes): true, false before the first picture came.  A
// program reads a QR code from these points itself.
extern fn web_camera_read(e: i64, width: i64, height: i64, rgba: [u8]) (r: bool) needs(web)

// The camera stops.
extern fn web_camera_stop(e: i64) needs(web)

// --- pictures and videos ---
//
// As those of lib/ios.al: a picture leaves the device only after it was
// opened and written anew with web_jpeg.

// The files that the person chooses: pictures (what 1), videos (2) or both
// (3), at most most (0: any number).  f(n): how many, 0 when the person
// gave up.  Only in the handler of a click or a key.
extern fn web_pick(what: i64, most: i64, f: i64) needs(web)

// One from the camera where the browser has one for it (a phone); the
// files elsewhere: f(1), f(0).
extern fn web_take(what: i64, f: i64) needs(web)

// What web_pick or web_take gave, item i (from 0).
struct WebPicked {
    kind: i64,          // 1 a picture, 2 a video, 3 another file
    width: i64,         // of a picture, before it is turned upright
    height: i64,
    bytes: i64,         // the size of its file
    ms: i64             // the length of a video (from its box mvhd)
}

extern fn web_picked_info(i: i64, out: [i64]) (r: bool) needs(web)

// Item i into out: true, or false when there is none.
fn web_picked(i: i64, out: *WebPicked) (r: bool)
{
    let info: [i64] = make([i64], 5)
    mut r = web_picked_info(i, info)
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
// PNG, WebP, GIF; HEIC where the browser reads it): upright, no side
// longer than most (0: as it is).  The size is read from its first bytes,
// and a picture of more than 100,000,000 points or a side above 32768 is
// refused before its points are unpacked.  f(1): it is open; f(0).
extern fn web_picture_open(i: i64, most: i64, f: i64) needs(web)
extern fn web_picture_read(data: [u8], most: i64, f: i64) needs(web)

extern fn web_picture_width() (r: i64) needs(web)
extern fn web_picture_height() (r: i64) needs(web)

// The size of the picture that is open.
fn web_picture_size() (w: i64, h: i64)
{
    mut w = web_picture_width()
    mut h = web_picture_height()
    return
}

// Its points as RGBA into out (width * height * 4 bytes): true, false
// when the size is not that.
extern fn web_picture_rgba(out: [u8]) (r: bool) needs(web)

// The points as a JPEG with nothing in the file but the picture (no Exif,
// no place, no time, no device), quality 1 to 100: f(1) with its bytes in
// web_data (in that call only, a new slice that free gives back), f(0).
extern fn web_jpeg(rgba: [u8], width: i64, height: i64, quality: i64, f: i64) needs(web)

// Show the picture of the bytes in the element e, an "img".  It is given
// to the browser as an address blob:, which a strict policy allows with
// img-src 'self' blob: (docs/guide/hosts.md).
extern fn web_set_picture(e: i64, data: [u8]) needs(web)

// --- copying ---

// The text onto the clipboard: f(1), or f(0) when the browser does not
// allow it (most browsers allow it only in the handler of a click or a
// key, and only on https or on the machine itself).
extern fn web_copy(text: string, f: i64) needs(web)

// --- a program in a worker, which may wait ---
//
// A page may never wait; a program in a worker of the page may.  It is a
// program of its own (a .wasm of the same site, made with dfvm-as
// --target=web) that imports lib/web_worker.al: it waits there for the
// messages of the page and of connections, and keeps files of the
// browser that stay.  Waiting needs shared memory, which a browser gives
// only to a page whose server sends the two headers of cross-origin
// isolation (web_isolated; docs/guide/hosts.md, "A program in a worker").

// Start the program at the address name in a worker: its number, or 0
// when it cannot be started (another site, no workers).  f(w) is called
// for every message that the program posts, whose bytes web_message gives
// in that call (a new slice that free gives back), and once more when it
// has ended (web_worker_status is not -1 then).
extern fn web_worker(name: string, f: i64) (w: i64) needs(web)

// Send the bytes to the program in the worker w, which web_wait gives
// them to: true, or false when it has ended or cannot wait.
extern fn web_post(w: i64, data: [u8]) (r: bool) needs(web)

// -1 while the program runs; its exit status when it has ended (137 after
// web_worker_stop), -2 when it crashed (the reason is on the console).
extern fn web_worker_status(w: i64) (r: i64) needs(web)

// End the program in the worker now.
extern fn web_worker_stop(w: i64) needs(web)

// Whether the page has shared memory (crossOriginIsolated), which a
// program in a worker needs to wait.
extern fn web_isolated() (r: bool) needs(web)

// --- the way back ---

// page.js calls every handler through this function.
export fn web_call(f: i64, x: i64)
{
    let r: i64 = __call_fn(f, x)
}
