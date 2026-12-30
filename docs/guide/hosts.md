# Web, iOS and C

A program can run inside something else, its **host**: a web page, an iOS
app, or a C program. It calls functions of the host that it declares with
`extern fn`, and the host calls the program's `export fn`s.

<!-- check: web -->
```alang
extern fn set_title(text: string)                    // the host has it
extern fn measure(text: string, size: f64) (r: f64)

export fn on_resize(width: i64, height: i64) {       // the host calls it
    set_title(str_cat("Width ", str_of_int(width)))
}
```

Parameters and results may be whole numbers, floats, `bool`, `string` and
slices. A function value or closure goes to the host as a number, and
comes back through an `export fn` that calls it with `__call_fn`; the
libraries for the page and the screen do this for you. `repeatable`
behind an `extern fn` says that it gives the same result for the same
arguments, so that a node of a graph that says `memo` may call it
([memo](concurrency.md#calls-that-are-remembered-memo)): `extern fn
blur(px: [f32], w: i64) (r: i64) repeatable`.

Contents: [The web](#the-web) · [A page](#a-page) ·
[Your own JavaScript functions](#your-own-javascript-functions) ·
[iOS](#ios) · [C on macOS](#c-on-macos)

## The web

`--target=web` writes a WebAssembly module. `web/alang.js` runs it, in a
page or in `deno`:

<!-- check: web -->
```alang
fn main() (r: i64) {
    println("from WebAssembly")
    println(6 * 7)
    mut r = 0
}
```

```output
from WebAssembly
42
```

```bash
parser hello.al hello.dfasm && dfvm-as hello.dfasm hello.wasm --exec --target=web
deno run -A "$ALANG_HOME/selfhost/tests/web_run.js" hello.wasm   # on the command line
```

What differs on the web (`dfvm/ASSEMBLY.md`, "What is different on the
web"):

- One thread: `par_for` runs its parts one after
  the other, a scheduler runs its coroutines on that thread.
- No sockets, no `__syscall`, no vector builtins (errors of the
  assembler where the program can reach them). A `kernel fn` runs, with
  its vectors as those of WebAssembly (SIMD128), so `x25519`,
  `secure_seal`, `secure_open` and the rest of `lib/secure.al`, and
  `lib/mlkem.al`, work in a page; only the connections of `lib/secure.al`
  need sockets.

<!-- check: web -->
```alang
import "lib/secure.al"
import "lib/sys.al"

kernel fn sum8(a: [f32]) (r: f32) {
    let acc: f32x8 = 0.0
    let i: i64 = 0
    while i + 8 <= a.len {
        mut acc = acc + load(f32x8, a, i)
        mut i = i + 8
    }
    mut r = sum(acc)
}

fn main() (r: i64) {
    let v: [f32] = make([f32], 16)
    for i in 0..16 { mut v[i] = i }
    println(sum8(v))                             // a kernel fn on the web
    // two key pairs of X25519 (lib/secure.al) give one shared secret
    let a: [u8] = make([u8], 32)
    let b: [u8] = make([u8], 32)
    let base: [u8] = make([u8], 32)
    mut base[0] = 9
    let got = sys_random(a) && sys_random(b)
    let e: i64 = 0
    let pa: [u8] = make([u8], 32)
    let pb: [u8] = make([u8], 32)
    mut e = x25519(pa, a, base) + x25519(pb, b, base)
    let s1: [u8] = make([u8], 32)
    let s2: [u8] = make([u8], 32)
    mut e = x25519(s1, a, pb) + x25519(s2, b, pa)
    // every byte compared (the keys are secret: "Secrets and time")
    let d: i64 = 0
    for i in 0..32 { mut d = d | (s1[i] ^ s2[i]) }
    let same: i64 = 0
    if public(d == 0) { mut same = 1 }
    println(same)
    mut r = 0
}
```

```output
120.0
1
```
- Files are in memory (`MemoryFiles` of `alang.js`, or the option
  `files`); output goes to `print` of the options, or the console.
- Nothing may wait inside a call from the host: give the host a function
  to call later instead (`web_after`, `web_on`).
- A division by zero or a wrong address stops the program with an
  exception of WebAssembly.
- `sys_os()` is `SysWeb`, `sys_cpu()` `SysWasm`. `--strip` leaves out the
  names of functions.

## A page

`lib/web.al` gives a program the page, and `web/page.js` starts it. An
element is a number; a handler is a function or closure of one
parameter; `main` builds the page and returns, and the handlers run one at
a time afterwards.

<!-- check: web -->
```alang
import "lib/web.al"

let g_count: i64 = 0
let g_label: i64 = 0

fn main() (r: i64) {
    let body: i64 = web_find("body")
    mut g_label = web_new("h1")
    web_set_text(g_label, "0")
    let button: i64 = web_new("button")
    web_set_text(button, "Add one")
    web_on(button, "click", |e| {
        mut g_count = g_count + 1
        web_set_text(g_label, str_of_int(g_count))
    })
    web_add(body, g_label)
    web_add(body, button)
    mut r = 0
}
```

The page names its program and holds no script of its own
(`web/start.js` reads `data-program` from its element):

```html
<!DOCTYPE html>
<html lang="en">
<head><meta charset="utf-8"><title>Counter</title></head>
<body>
<p id="failed" hidden>This page needs a browser with WebAssembly.</p>
<script type="module" src="start.js" data-program="counter.wasm" data-failed="#failed"></script>
</body>
</html>
```

```bash
mkdir -p site-src && cp index.html site-src/      # the page above, a style sheet, icons, ...
"$ALANG_HOME"/web/alang-web.sh counter.al site --site site-src
python3 "$ALANG_HOME"/web/serve.py site 8000      # then open http://localhost:8000
```

`alang-web.sh SOURCE.al OUT` compiles the program into `OUT/NAME.wasm`
(the name of the source), copies the files of `web/` that a page needs
(`alang.js`, `page.js`, `start.js`, `keys.js`, `media.js`, `video.js`;
with `--worker` also those of a worker), the folder of `--site` as it is
(or one file as `index.html` with `--page`), and writes `files.json`. A
page must come from a web server (`file://` cannot load modules). Checked
for this guide in a browser: three clicks show 3.

`page.js` loads `keys.js`, `media.js` and `video.js` the first time the
program makes a key, takes the camera, a picture, a file or a video: a
page whose program does none of these needs only `alang.js` and
`page.js` next to its `.wasm`, as in the quick start.

### A page without a script of its own

A page whose server sends a strict policy runs no script that is written
in the page, and loads scripts and modules only from its own site:

```text
Content-Security-Policy: default-src 'self'; script-src 'self' 'wasm-unsafe-eval';
  require-trusted-types-for 'script'; trusted-types alang
```

(one line). The last two parts ask for Trusted Types where the browser
has them: no text becomes a script (`innerHTML`, `eval`, the address of
a worker as a string). `web/page.js` starts its workers and `web/start.js`
the service worker through a policy of its own named `alang`, which makes
addresses only of the scripts in the folder of `page.js`; the page allows
it by name. A browser without Trusted Types passes over the two parts.

`web/start.js` starts the program under that policy:
`<script type="module" src="start.js" data-program="app.wasm">`, with
`data-args` for the arguments of `main` (separated by spaces) and
`data-failed`, the selector of an element that it shows (it takes away
`hidden`) when the program cannot be started; the reason goes to the
console. The policy also refuses a `style` element and `style=""`
attributes in the page (a style sheet of the site, `<link
rel="stylesheet" href="app.css">`, is allowed; `web_style` of a program
sets styles through the DOM, which the policy allows), `data:` and
`blob:` addresses, and connections to other sites: a WebSocket to the
page's own host is allowed (`'self'` covers `ws:` and `wss:` there).

`files.json`, which `alang-web.sh` writes, lists every file of the site
with its size and SHA-256, sorted by path:

```json
{
 "files": [
  {
   "path": "alang.js",
   "size": 20481,
   "sha256": "9a0c..."
  }
 ]
}
```

so that whoever wants to know what runs in the browser has one list to
compare with what the browser loaded. Two builds of the same sources
with the same tools give the same list. Only the browser's own question
for `favicon.ico` is not in it, unless the site has one.

`web/serve.py OUT [PORT]` serves a folder to try it: the policy above,
the two headers that a program in a worker needs to wait (below; leave
them out with `--no-isolation`), `nosniff`, the types of `.wasm`, `.js`,
`.webmanifest`. It listens on 127.0.0.1 (`--host` for another address);
browsers give passkeys, workers that wait and the files of the browser
only to https pages and to the machine itself. A server of your own sends
the same headers.

| `lib/web.al` | |
|---|---|
| `web_find(selector)`, `web_new(tag)`, `web_add(parent, e)`, `web_remove(e)`, `web_clear(e)` | elements |
| `web_set_text`, `web_text`, `web_set_value`, `web_value` | text and the value of form elements |
| `web_set(e, name, value)`, `web_get`, `web_unset`, `web_style(e, name, value)`, `web_class(e, name, on)`, `web_focus` | attributes, styles, classes |
| `web_on(e, "click", f)`; in a handler `web_key()`, `web_x()`, `web_y()`, `web_buttons()`, `web_prevent()` | events |
| `web_after(ms, f)`, `web_every(ms, f)`, `web_frame(f)`, `web_stop(t)` | time; `f(t)` gets milliseconds since the page opened |
| `web_canvas(e, w, h)`, `web_fill_rect`, `web_fill_circle`, `web_line`, `web_draw_text`, `web_pixels(e, rgba)` | drawing |
| `web_load(name)`, `web_save(name, text)` | text kept by the browser |
| `web_keep(name, bytes, f)` (then `f(1)`), `web_kept(name, f)` (then `f(n)` and `web_data()` in `f`, -1 for none), `web_drop(name, f)` | bytes kept by the browser (IndexedDB), as many as it allows |
| `web_persist(f)` | asks the browser not to throw the site's data away when space runs short; `f(1)` when it will |
| `web_url()` | the address of the page, by which a program finds the server it came from |
| `web_fetch(url, f)`, then `web_answer()` in `f` | a request; `f(status)` runs when the answer is there (0: none) |
| `web_request(method, url, headers, body, f)`; in `f` also `web_answer_data()`, `web_answer_header(name)` | a request with a method (`"POST"`, `"DELETE"`), header lines (`"Content-Type: application/json\nX-Token: ..."`, `""` for none) and a body of bytes; the answer as text, as bytes and its headers |
| `web_ws(url, opened, got, closed)`, `web_ws_send(ws, bytes)`, `web_ws_waiting(ws)`, `web_ws_close(ws)`; `web_message()` in `got` | a WebSocket (`wss://...`): messages of bytes both ways |
| `sys_random(buf)`, `time_now_ns()` | random bytes of the browser, the time of day (`lib/sys.al`, `lib/time.al`, as everywhere) |
| `web_passkey_create(options, f)`, `web_passkey_get(options, autofill, f)`, `web_passkey_cancel()`, `web_passkey_ready(f)` | passkeys ([below](#passkeys-on-a-page)) |
| `web_key_make(name, f)`, `web_key_mac(name, data, f)`, `web_key_drop(name, f)` | keys of HMAC-SHA-256 that the browser keeps and no script can read ([below](#keys-that-the-browser-keeps)) |
| `web_camera(e, facing, f)`, `web_camera_read`, `web_pick(what, most, f)`, `web_picture_open`, `web_jpeg`, `web_set_picture` | the camera, pictures picked, opened and written anew ([below](#the-camera-and-pictures-on-a-page)) |
| `web_file_pick`, `web_file_read`, `web_file_save`, `web_position`, `web_video_make`, `web_set_video`, `web_video_from` | files in and out, the position, video ([below](#files-the-position-and-video-on-a-page)) |
| `web_held()`, `web_add_before(parent, e, next)`, `web_scroll_at(e)`, `web_scroll_room(e)`, `web_scroll_to(e, y)` | keys held and words of input methods; an element in front of another; where an element is scrolled ([below](#keys-that-are-held-and-scrolling)) |
| `web_notify_allow(f)`, `web_notify(id, title, text)`, `web_notify_drop(id)`, `web_badge(n)`, `web_push_register(key, f)`, `web_push_drop(f)`, `web_done(n, result)` | notifications and pushes, with the service worker of the site ([below](#the-service-worker-no-network-releases-pushes)) |
| `web_on_app(name, f)`, `web_forward(name)`, `web_info(name)`, `web_hash_clear()`, `web_copy(text, f)` | the life of the page, the person's language and clock, the home screen, the address, the clipboard ([below](#the-life-of-a-page-the-persons-language-the-clipboard)) |
| `web_worker(name, f)`, `web_post(w, bytes)`, `web_worker_status(w)`, `web_worker_stop(w)`, `web_isolated()`; `web_message()` in `f` | a program in a worker of the page, which may wait ([below](#a-program-in-a-worker)) |

`web_data()`, `web_message()` and `web_answer_data()` give a new slice
each time; `free` gives it back. The handlers of `web_ws` get the number of the connection:

<!-- check: web -->
```alang
import "lib/web.al"

fn opened(ws: i64) {
    let hello: [u8] = make([u8], 2)
    mut hello[0] = 104
    mut hello[1] = 105
    let sent: bool = web_ws_send(ws, hello)
}

fn got(ws: i64) {
    let m: [u8] = web_message()
    print("bytes: ")
    println(m.len)
    free(m)
    web_ws_close(ws)
}

fn closed(ws: i64) {
    println("closed")
}

fn main() (r: i64) {
    let ws: i64 = web_ws("wss://echo.example.org/", opened, got, closed)
    mut r = 0
}
```

A handler that takes long holds up the page: cut long work into pieces
with `web_after` or `web_frame`. `examples/web/` has whole apps:
`bash examples/web/build.sh OUT` builds the game of Life, and `--app
notes` a list of notes that the server `examples/net/notes_server.al`
keeps and serves (`web_request`, `web_ws`, `web_url`).

### The life of a page, the person's language, the clipboard

`web_on_app(name, f)` gives a page its events, as `ios_on_app` gives an
app its own; each comes once:

<!-- check: web -->
```alang
import "lib/web.al"

fn main() (r: i64) {
    web_on_app("background", |x| println("not seen: keep what must stay now"))
    web_on_app("active", |x| println("seen again"))
    web_on_app("leave", |kept| println("left: close the connections"))
    web_on_app("network", |kind| println(format("network {kind}")))
    web_on_app("back", |left| {
        let step = web_answer()
        println(format("back from {step}, {left} left"))
    })
    // a screen over the page: back takes it away instead of leaving
    web_forward("chat")
    mut r = 0
}
```

| event | when, and what `f` gets |
|---|---|
| `active`, `background` | the page is seen again, or not any more (another tab or app, the screen off): `f(0)`. A browser may stop the timers and connections of a page that is not seen, and end it without a word |
| `leave` | the page is left (closed, reloaded, another page in the tab): `f(1)` when the browser keeps it to come back to (the back-forward cache), else `f(0)` |
| `network` | at once and at each change: `f(kind)`, 0 none, 1 Wi-Fi, 2 cellular, 3 wired, 4 another or one the browser does not name |
| `back` | back over a step of `web_forward(name)`: `f(steps left)`, the name of the step in `web_answer()` |

`web_info(name)`: `languages` (`"ja-JP en"`, the person's order),
`region` (`"JP"`), `hours` (`"12"` or `"24"`), `zone`
(`"Asia/Tokyo"`), `isolated` (`"1"` with shared memory), `standalone`
(`"1"` when the page runs from the home screen or as an app of its own,
`"0"` in a tab), `evicts` (`"1"` in a browser that deletes what a site
kept after seven days of use without a visit: Safari and the browsers of
iOS, all of them WebKit; a page from the home screen counts its own days
of use), `push` (`"1"` where the browser has pushes and the person allowed
notifications, `"ask"` where they were not asked yet, `"0"` where they
refused or the browser has no pushes, as Safari of an iPhone in a tab).
A page that keeps what matters tells the person to put it on the
home screen when `evicts` is `"1"` and `standalone` is `"0"`, and nobody
else; one offers its switch for pushes where `push` is not `"0"`. A program in a worker has `web_info` too (`standalone` is `""`
there). `time_zone_minutes(s)` of `lib/time.al` gives the browser's
minutes ahead of UTC there ([libraries](libraries.md#the-time-of-a-place)).

`web_hash_clear()` takes what stands behind the `#` of the address out of
it, without a new step (`history.replaceState`): an invitation that came
that way is read with `web_url()` and then does not stay in the address,
nor come back with a reload or with back to a step that had it.

`web_copy(text, f)` puts the text on the clipboard: `f(1)`, or `f(0)`
when the browser refuses (most allow it only in the handler of a click or
a key, on https or on the machine itself).

Tried in Chrome (`lib/tests/web_page_check.js`): the time in Berlin and
Tokyo on both sides of the changes of 2026 with the zone of the tab set,
the languages and clock of `de-DE`, `ja-JP` and `en-US`, each event of a
page once (hidden and seen, offline and back, two steps back, the page
left), a click that copies, `standalone` and `evicts` in a tab and as
Safari of an iPhone from the home screen (its agent and
`navigator.standalone`), and an address without its `#` after the call,
after back twice and after a reload.

### Files, the position and video on a page

| | |
|---|---|
| `web_file_pick(accept, most, f)`; `web_file_name(i)`, `web_file_size(i)`, `web_file_read(i, at, buf, f)` | files that the person chooses (or drops on an element with a handler of `drop`), read in pieces |
| `web_file_save(name, type, f)` with `web_file_piece(bytes)` | `f(k)` asks for piece `k` of a file the person keeps: to the place the person chooses where the browser has `showSaveFilePicker`, else a download |
| `web_worker_files(w)` | the files to a program in a worker, which reads them with `web_file_read(i, at, buf)` as a call that waits |
| `web_share(text, f)`, `web_open(url)` | the system's sheet where there is one; another tab, with `noopener` and `noreferrer` |
| `web_position(ms, f)`, `web_position_read(out)` | one reading, as `ios_position` (a browser does not say whether it was simulated) |
| `web_video_ready(f)`, `web_video_make(i, from, to, lines, sound, most_bytes, f)`, `web_video_frames(frame)`, `web_frame_read`, `web_frame_write`, `web_on_progress(f)`, `web_video_stop()` | a video made anew with WebCodecs, as `ios_video_make`, its bytes in `web_data()`, with its sound (below) |
| `web_set_video(e, bytes)` | an element `video` plays the bytes (`media-src 'self' blob:` in a strict policy) |
| `web_video_from(e, size, f)`, `web_video_give(e, at, bytes)` | as `ios_video_from`: an element `video` plays a video of `size` bytes before all of it is there; `f(at)` asks for the bytes at `at` (also after a jump), and the program gives as many as it has from there, now or later |

The sound of a video made anew: AAC, what phones record, is taken over as
it is for the part that was chosen (with the frame before it, which the
first one needs, left out by the edit list of the track), so that it is
neither decoded nor made worse; other sound (Opus, FLAC, MP3) is decoded
and made anew as AAC where the browser has `AudioEncoder` for it, in step
with the picture (the samples that the encoder puts in front are measured
once and left out the same way). `web_video_ready(f)` says beforehand what
stays: `f(WEB_VIDEOS_ANY_SOUND)` (2) any sound that the browser reads,
`f(WEB_VIDEOS)` (1) only AAC (other sound is left out), `f(0)` no video
is made here. `sound` false leaves it out.

`web_video_from` reads the file where its box `moov` is (the MP4 of
`web_video_make` and of `ios_video_make` has it in front, and its samples
in turns of a second of each track; a file with `moov` at its end costs
the asks that find it), then gives the samples of the next 30 seconds to
`MediaSource` (`ManagedMediaSource` in Safari on an iPhone) as fragments,
a source buffer for each track, and takes away what lies 20 seconds
behind. It keeps at most 32 MiB that came and wait for their turn; an
answer of no bytes is asked again a second later. `f(-1)` once when the
browser cannot play it so (no `MediaSource`, as in Safari on an iPhone
before iOS 17.1, or a file that it cannot read): then the program may give
the whole file to `web_set_video`.

<!-- check: web -->
```alang
import "lib/web.al"

let g_video: [u8]           // the bytes, as they came: here all of them
let g_element: i64 = 0

fn main() (r: i64) {
    mut g_element = web_new("video")
    web_set(g_element, "controls", "")
    web_add(web_find("body"), g_element)
    web_request("GET", "clip.mp4", "", make([u8], 0), |status| {
        mut g_video = web_answer_data()
        web_video_from(g_element, g_video.len, |at| {
            if at < 0 {
                web_set_video(g_element, g_video)
            } else {
                let end = at + 262144
                if end > g_video.len { mut end = g_video.len }
                web_video_give(g_element, at, g_video[at..end])
            }
        })
    })
    mut r = 0
}
```

Tried in Chrome: 100 MB in, read in pieces of 1 MiB with the same
SHA-256, and 100 MB out in 100 pieces as a download, the memory of the
program at most 1 MB more; a position set through DevTools, none in
time, and the person's no; a video of a phone (turned, with its place in
the metadata) made anew 160 lines high, upright, with a red square
painted into each of its 45 frames and nothing of its metadata left, then
played; videos with their sound made anew from 500 ms (AAC of `ffmpeg`,
Opus, and a file of QuickTime of AVFoundation), whose click and white
frame come together at 0.5 and 1.5 seconds as the browser itself plays
them; a video of 50 MB given in pieces of 256 KiB, each 5 ms later, that
plays after 1.1 MB and goes on after a jump to three quarters of it,
having been given 17 MB, and files of QuickTime and with `moov` at their
end given in pieces. By hand in Safari: not yet.

### Keys that are held, and scrolling

`web_held()` in a handler of a key, a click or a pointer: the keys held,
added up, `WEB_SHIFT`, `WEB_CTRL`, `WEB_ALT`, `WEB_META` (command), and
`WEB_COMPOSING` while an input method composes a word. In Japanese,
Chinese and Korean the return that chooses a word is no return that
sends:

<!-- check: web -->
```alang
import "lib/web.al"
import "lib/str.al"

fn main() (r: i64) {
    let field = web_find("#message")
    web_on(field, "keydown", |e| {
        let held = web_held()
        if str_eq(web_key(), "Enter") && (held & (WEB_COMPOSING | WEB_SHIFT)) == 0 {
            println(web_value(e))           // send it
            web_set_value(e, "")
            web_prevent()
        }
    })
    mut r = 0
}
```

`web_add_before(parent, e, next)` puts an element in front of another
(`0`: at the end). `web_scroll_at(e)`, `web_scroll_room(e)` and
`web_scroll_to(e, y)` read and set where an element is scrolled; a list
that gets lines above what the person reads stays there when the program
scrolls it on by what the room grew (Safari does not do it by itself).
Tried in Chrome: a return while a word of an input method is chosen
sends nothing, and the return after it the whole sentence; Ctrl and
command held; fifty lines above, and the same line at the top.

### The service worker: no network, releases, pushes

`data-service` of `web/start.js` names a program for the service worker
of the site (`web/service.js`), which the browser keeps while no page is
open; `alang-web.sh --service SOURCE.al` builds it and copies
`service.js`:

```html
<script type="module" src="start.js" data-program="app.wasm" data-service="service.wasm"></script>
```

- **No network.** The service worker keeps the files of `files.json` in a
  cache of the release and serves the pages and workers of the site from
  it; `files.json` itself is asked of the server first.
- **Releases.** `start.js` registers `service.js` with the SHA-256 of
  `files.json`, so a new list is a new release. It is taken only when
  every file came with the size and the SHA-256 of the list; otherwise
  the release before stays, and serves the pages as before.
- **Pushes.** The program of the service worker (`lib/web.al`) gets
  `web_on_app("push", f)` with the bytes in `web_message()`, and
  `web_on_app("open", f)` when the person pressed a notification; it
  ends each with `web_done(n, result)`. `web_notify(id, title, text)`,
  `web_notify_drop(id)` and `web_badge(n)` work there and on a page;
  requests, kept bytes and keys work there as well, elements do not.

<!-- check: web -->
```alang
import "lib/web.al"
import "lib/str.al"

// service.al: a push shows a notification
fn main() (r: i64) {
    web_on_app("push", |n| {
        let m: [u8] = web_message()
        web_notify("message", "New message", str_from(m))
        free(m)
        web_badge(1)
        let ended = web_done(n, 0)
    })
    mut r = 0
}
```

On the page, `web_notify_allow(f)` asks the person (in the handler of a
click), and `web_push_register(key, f)` subscribes with the public key of
the server (VAPID, base64url): `f(1)` with the subscription as JSON in
`web_answer()`, for the server; `f(0)` with the reason, also when the page
has had no service worker for five seconds (it registered none, or its
service worker could not be installed) or none started in thirty;
`web_push_drop(f)` ends it. The server
sends its pushes with Web Push (RFC 8030, the encryption of RFC 8291).
Safari on an iPhone gets pushes only for a web app that the person put on
the home screen (a manifest with `"display": "standalone"`).

Tried in Chrome (`lib/tests/web_service_check.js`): the page opens with
the network off; a release whose `index.html` came changed on the way is
not taken and the one before stays; the right one is taken; a push to
the service worker shows a notification while no page of the site is open.
Not tried: Safari on an iPhone's home screen, and a push from a server
through a push service (the test gives the push to the service worker
through DevTools).

### The camera and pictures on a page

As on an iPhone ([pictures](#the-camera-and-pictures)): the camera in an
element `video`, and pictures that the person picks, opened, written
anew and shown.

| | |
|---|---|
| `web_camera(e, facing, f)` | the camera in the `video` element `e` (`facing`: `"environment"`, `"user"`, `""`): `f(1)`, `f(0)` with the reason in `web_answer()` (`NotAllowedError`, `NotFoundError`) |
| `web_camera_read(e, w, h, rgba)`, `web_camera_stop(e)` | its picture now at `w` by `h`, RGBA (a program reads a QR code from it); the camera stops |
| `web_pick(what, most, f)`, `web_take(what, f)` | files that the person chooses (in the handler of a click); one from the camera where the browser has one for it (a phone): `f(n)` |
| `web_picked(i, p)` | item `i` into a `WebPicked`: `kind` (1 picture, 2 video, 3 another file), `width`, `height`, `bytes`, `ms` |
| `web_picture_open(i, most, f)`, `web_picture_read(bytes, most, f)`, `web_picture_size()`, `web_picture_rgba(out)` | opened upright, no side longer than `most`, the size read from the first bytes and refused above 100,000,000 points or a side of 32768 |
| `web_jpeg(rgba, w, h, quality, f)` | a JPEG with nothing but the picture: `f(1)`, its bytes in `web_data()` |
| `web_set_picture(e, bytes)` | an `img` shows the picture |

`web_set_picture` gives the browser the bytes as an address `blob:`, so a
strict policy allows it for pictures:
`Content-Security-Policy: default-src 'self'; script-src 'self'
'wasm-unsafe-eval'; img-src 'self' blob:`. Nothing else here needs more
than the strict policy. The camera works on https and on the machine
itself. Tried in Chrome (`lib/tests/web_page_check.js`, with Chrome's own
camera): the picture of the camera ten times a second; the photograph of
the iPhone's test upright and written anew with nothing but the picture;
the PNG of 100,000 by 100,000 points refused; 300 pictures in a list; a
file picked through the browser's dialog.

### Passkeys on a page

The server makes the options (`lib/passkey.al`, [libraries](libraries.md#passkeys)),
the page gives them to the browser, which asks the user (Touch ID,
Windows Hello, a phone, a security key), and the page sends the answer
back to the server:

<!-- check: web -->
```alang
import "lib/web.al"
import "lib/str.al"

fn created(ok: i64) {
    if ok == 1 {
        // the answer of the browser, for passkey_register on the server
        web_request("POST", "/register", "Content-Type: application/json", str_bytes(web_answer()), |status| {
            println(status)
        })
    } else {
        println(web_answer())       // "NotAllowedError: ..." when the user said no
    }
}

fn main() (r: i64) {
    web_request("POST", "/register/options", "", str_bytes("ann"), |status| {
        if status == 200 { web_passkey_create(web_answer(), created) }
    })
    mut r = 0
}
```

| | |
|---|---|
| `web_passkey_create(options, f)` | a new passkey with the options of `passkey_register_options`: `f(1)` with the answer in `web_answer()`, for `passkey_register`; `f(0)` with what went wrong (`"NotAllowedError: ..."`, `"InvalidStateError: ..."` when the authenticator has a passkey of the user already) |
| `web_passkey_get(options, autofill, f)` | sign in with the options of `passkey_login_options`, the answer for `passkey_login_read`. With `autofill` the browser asks nothing now and offers the passkeys of the site in the autofill of a field whose `autocomplete` is `"username webauthn"`; `f` comes when the user picks one |
| `web_passkey_cancel()` | ends the request that waits (one waits at a time: a new one ends it too); its `f` gets 0 and `"AbortError: ..."` |
| `web_passkey_prf(out)` | in `f`: the 32 bytes of the extension `prf` ([below](#passkeys-on-a-page)), 0 when there are none |
| `web_passkey_ready(f)` | `f(bits)`: 0 no passkeys (no WebAuthn, or a page that is not https); 1, plus 2 a platform authenticator that verifies the user, plus 4 autofill |

Browsers take passkeys on `https://` pages, and on `http://localhost`
while you write the app (the RP ID is then `localhost`, and the page
opened as `http://localhost:8080`, not `127.0.0.1`).
`examples/passkey/` is a whole app: `build.sh` builds the server, the
page and the iOS app, and its test signs in in Chrome with the virtual
authenticator of DevTools.

**Bytes from a passkey (prf).** A passkey can give 32 bytes that only
it gives, for a salt that the program chooses (the extension `prf` of
WebAuthn Level 3): the same passkey and the same salt give the same bytes
on every device that has the passkey. Ask for them in the options, as
base64url, and read them in `f`:

```text
"extensions": {"prf": {"eval": {"first": "SALT IN BASE64URL"}}}
```

`web_passkey_prf(out)` puts the 32 bytes of `first` into `out` (and the
32 of `eval.second`, when the options have one and `out` has room for
64); it gives how many, 0 when there are none (an authenticator or a
browser without prf, a passkey made without `"prf": {}` in the
extensions of its options). The answer's JSON has them as well
(`clientExtensionResults.prf.results.first`, base64url), which is for a
server; a program that keeps them on the device uses `web_passkey_prf`
and gives them to nobody. `web/page.js` turns the base64url of `eval`
and `evalByCredential` into bytes itself where the browser has no
`parseRequestOptionsFromJSON`, and the bytes of the results back into
base64url where it has no `toJSON`. Tried in Chrome with its virtual
authenticator: the same passkey and salt gave the same 32 bytes four
times, twice with the browser's JSON functions and twice with page.js's
(`lib/tests/web_page_check.js`).

### Keys that the browser keeps

A key of HMAC-SHA-256 that the browser makes and keeps for the site
(WebCrypto, not extractable, in the IndexedDB `alang-keys`): a script of
the site can make codes with it but never read it, so a copy of the
site's data alone opens nothing that needs the key too. With the 32
bytes of a passkey above, two halves together:

<!-- check: web -->
```alang
import "lib/web.al"
import "lib/str.al"

fn main() (r: i64) {
    web_key_make("files", |made| {
        // 1: made now; 0: it was there
        web_key_mac("files", str_bytes("the key of the store"), |n| {
            if n == 32 {
                let code: [u8] = web_data()
                println(code.len)
                free(code)
            }
        })
    })
    mut r = 0
}
```

| | |
|---|---|
| `web_key_make(name, f)` | makes the key: `f(1)`; `f(0)` when there is one of that name (never replaced); `f(-5)` when the browser cannot |
| `web_key_mac(name, data, f)` | `f(32)` with the 32 bytes of HMAC-SHA-256 in `web_data()`; `f(0)` when there is no such key |
| `web_key_drop(name, f)` | `f(1)` when the key is gone, `f(0)` when there was none |

A program in a worker has the same three as calls that wait
(`web_key_mac(name, data, out)` gives 32 and the bytes in `out`), so that
the page never sees the code ([below](#a-program-in-a-worker)). Tried in
Chrome: a key made before a reload gives the same code after it, and
`crypto.subtle.exportKey` refuses it (`InvalidAccessError`). The person
can remove it with the data of the site, as everything a browser keeps.

## A program in a worker

A page may never wait. A program in a worker of the page may: it waits
for a message of the page, for a connection, for the files of the browser.
It is a program of its own, a `.wasm` of the same site that imports
`lib/web_worker.al` (in place of `lib/web.al`) and `lib/os.al`, and that
the page starts with `web_worker`:

<!-- check: web -->
```alang
import "lib/web.al"
import "lib/str.al"

fn heard(w: i64) {
    if web_worker_status(w) != -1 {
        println("the worker has ended")
        return
    }
    let m: [u8] = web_message()
    web_set_text(web_find("#said"), str_from(m))
    free(m)
}

fn main() (r: i64) {
    let w = web_worker("store.wasm", heard)
    let sent = web_post(w, str_bytes("count"))
    mut r = 0
}
```

<!-- check: web -->
```alang
import "lib/web_worker.al"
import "lib/os.al"
import "lib/str.al"

// store.wasm: counts in a file that stays, one more for every message
fn main() (r: i64) {
    let e = os_mkdir("store")
    while web_wait(-1) == WEB_PAGE {
        let m: [u8] = web_message()
        free(m)
        let n = 0
        let fd = os_open("store/count")
        if fd >= 0 {
            let buf: [u8] = make([u8], 20)
            let k = os_read(fd, buf)
            for i in 0..k { mut n = n * 10 + buf[i] - '0' }
            free(buf)
            mut e = os_close(fd)
        }
        let text = str_of_int(n + 1)
        // a new version, whole, then over the old one
        let out = os_create("store/count.new")
        mut e = os_write(out, str_bytes(text))
        mut e = os_sync(out)
        mut e = os_close(out)
        mut e = os_rename("store/count.new", "store/count")
        let sent = web_post(0, str_bytes(text))
    }
    mut r = 0
}
```

```bash
"$ALANG_HOME"/web/alang-web.sh page.al site --worker store.al --site site-src
python3 "$ALANG_HOME"/web/serve.py site
```

`web_worker(name, f)` starts the program at the address `name` (of the
same site; 0 when it cannot); `f(w)` gets every message that it posts
(`web_message()`), and once more when it has ended, when
`web_worker_status(w)` gives its status (-1 while it runs, -2 when it
crashed, 137 after `web_worker_stop`). `web_post(w, bytes)` sends to it.

| `lib/web_worker.al` | |
|---|---|
| `web_post(0, bytes)` | to the page |
| `web_wait(ms)` | waits at most `ms` (-1: no end, 0: only look): `WEB_PAGE` (1) for a message of the page (`web_message()`), the number of a connection that has something to read or has ended (or of `web_dial_begin` that stands or did not come about), `WEB_TIME_OVER` (0), `-38` without shared memory |
| `web_dial(url, ms)` | a connection (a WebSocket, `wss://...`): its number, 2 or more; `-111` refused, `-110` not within the time |
| `web_dial_begin(url)`, `web_dialed(c)` | a connection that is dialed while the program goes on: its number at once; `web_wait` gives it when it stands or did not come about, and `web_dialed` says which: `WEB_LINE_UP` (1), `WEB_LINE_DIALED` (0, not yet), `WEB_LINE_DOWN` (-1); `web_close(c)` gives it up at any time |
| `web_send(c, bytes)`, `web_recv(c, buf, ms)`, `web_close(c)` | one message out; the next message in, as much as fits into `buf` (the rest with the next call), 0 at the end, `-11` (`WEB_AGAIN`, `os_again`) when the time is over |
| `web_key_make(name)`, `web_key_mac(name, data, out)`, `web_key_drop(name)` | keys of HMAC-SHA-256 that the browser keeps and no script can read ([above](#keys-that-the-browser-keeps)) |
| `os_open`, `os_create`, `os_create_new`, `os_read`, `os_write`, `os_seek_to`, `os_truncate`, `os_sync`, `os_rename`, `os_remove`, `os_mkdir`, `os_rmdir`, `os_dir_open`, `os_lock` (`lib/os.al`) | the files of the browser for the site (the origin private file system), which stay when the page is closed |

`web_dial` waits, and hears nothing of its page meanwhile: on a network
that has gone silent (a train), a worker that dials again and again would
leave a press of the person without an answer for as long as it tries.
`web_dial_begin` dials while the worker goes on waiting in `web_wait` for
its page and for the line:

<!-- check: web -->
```alang
import "lib/web_worker.al"

fn main() (r: i64) {
    let line = web_dial_begin("wss://example.org/wallet")
    let go = true
    while go {
        let got = web_wait(-1)
        if got == WEB_PAGE {
            let m: [u8] = web_message()
            let ok = web_post(0, m)         // answered at once
            free(m)
        } else if got == line {
            if web_dialed(line) == WEB_LINE_DOWN {
                web_close(line)             // and later dial again
                mut go = false
            }
            // WEB_LINE_UP: web_send and web_recv on it
        } else if got < 0 {
            mut go = false
        }
    }
    mut r = 0
}
```

Tried in Chrome: a worker whose line to an address that never answers is
dialed heard ten messages of its page each within a millisecond, gave the
line up, and dialed again a line that stood and carried its bytes and
one that did not come about.

The files are those of the site in this browser, the same in every tab;
another browser, or another profile, has others, and the person can clear
them with the data of the site (`web_persist` asks the browser not to do
so by itself when space runs short). `os_lock` holds against the workers
of the other tabs of the site as well (a lock of the Web Locks API), and
ends with the descriptor, `OS_UNLOCK`, or the tab. A file that a worker
of another tab has open to read or write cannot be opened to read or
write here (`-16`, `EBUSY`); open alone, to take a lock, works.

**What a rename promises.** `os_rename(from, to)` notes first what it
does (in the file `.alang-rename` at the top, which the program never
sees in a directory), moves the file, and takes the note away. A page
that is closed, a tab whose process is killed, a browser that ends, in
the middle of a rename: the next worker of the site finishes the rename
before it answers anything else. So the file at `to` is the old one or
the new one, each whole, never neither. Whole means as the program wrote
it before the rename: write, `os_sync`, close, then rename, as above. Tried
in Chrome: a worker that wrote, synced and renamed a file 2,218 times
while its tab was crashed or closed at random moments 20 times; after
each, the file was one of the versions, whole (`lib/tests/web_worker.sh`).
A machine that loses its power is a matter of the browser and the disk.

**Shared memory.** Waiting needs it, and a browser gives it only to a
page that is cross-origin isolated: its server sends these two headers
(with the page and with every script and module):

```text
Cross-Origin-Opener-Policy: same-origin
Cross-Origin-Embedder-Policy: require-corp
```

`web_isolated()` says whether the page has it. Without them the program
in the worker still runs and `web_post(0, ...)` still reaches the page,
but every function of `lib/web_worker.al` that waits answers `-38` at
once, every file too, and `web_post(w, ...)` of the page gives false: so
a program can tell "this browser cannot" from a failure. With them, a
page loads nothing from another site that does not allow it
(`Cross-Origin-Resource-Policy`), and a window that it opens is no longer
its `opener`.

Two workers run the program: `web/worker.js` runs it, and
`web/worker-host.js` does what it waits for (the files, the locks, the
WebSockets, the keys) and answers through shared memory, on which the
first one waits (`Atomics.wait`). The worker's own `alang.js` reads the
module; `alang-web.sh --worker` copies both.

## Your own JavaScript functions

Declare them with `extern fn` and give them to `load` (or to `start` of
`page.js`, option `host`). The host may call `export fn`s through
`app.exports`.

<!-- check: web -->
```alang
extern fn js_scale() (r: f64)
extern fn js_log(text: string)

// The host calls this with a Float64Array.
export fn total(xs: [f64]) (r: f64) {
    let s: f64 = 0.0
    for i in 0..xs.len {
        mut s = s + xs[i]
    }
    js_log(str_cat("items: ", str_of_int(xs.len)))
    mut r = s * js_scale()
}

fn main() (r: i64) {
    println("main ran")
    mut r = 0
}
```

```js
import { load } from "./alang.js";

const app = await load("calc.wasm", {
    host: {
        js_scale: () => 2,
        js_log: (text) => console.log("log:", text),
    },
    print: (text, fd) => console.log(text),
});
app.run();                                               // main
console.log(app.exports.total(new Float64Array([1, 2, 3.5])));
```

This prints `main ran`, `log: items: 3` and `13` (checked with deno).
JavaScript gets a string for a `string`, a typed array for a slice,
`true`/`false` for a `bool`, and a number (a BigInt above 2^53) for an
`i64`. An array that JavaScript passes is lent for the call; a string the
program gets from JavaScript is the program's.

The options of `load`: `host`, `print(text, fd)` or `write(bytes, fd)`,
`stdin`, `files` (`{ "name": text or bytes }`), `name`, `stubs`. `App`
has `run(...args)`, `exports`, `status`, and `bytes`, `string`,
`newString`, `slice`, `newSlice` for the memory of the program
(`web/alang.js` documents each).

## iOS

`--target=ios-simulator` (or `--target=ios` for a device) writes an
object file for an app. `lib/ios.al` gives the program the screen, which
the Swift package `ios/AlangKit` draws with the controls of SwiftUI: a
list is a list of iOS, a switch a switch, so VoiceOver, Dynamic Type and
dark mode work as in any other app. A canvas draws what controls do not.
It is `lib/web.al` for iOS:

<!-- check: ios -->
```alang
import "lib/ios.al"

let g_count: i64 = 0
let g_label: i64 = 0
let g_step: i64 = 0

fn add(parent: i64, kind: string, text: string) (r: i64) {
    mut r = ios_new(kind)
    ios_set_text(r, text)
    ios_add(parent, r)
}

fn main() (r: i64) {
    ios_set_title("Counter")
    let screen = ios_root()
    ios_style(screen, "padding", "0")
    let list = add(screen, "list", "")
    let top = add(list, "section", "Count")
    mut g_label = add(top, "title", "0")
    let button = add(top, "button", "Add")
    ios_on(button, "tap", |v| {
        mut g_count = g_count + i64(ios_value(g_step))
        ios_set_text(g_label, str_of_int(g_count))
    })
    let more = add(list, "section", "More")
    mut g_step = add(more, "stepper", "Step 1")
    ios_set_range(g_step, 1.0, 10.0)
    ios_set_value(g_step, 1.0)
    ios_on(g_step, "change", |v| {
        ios_set_text(v, str_cat("Step ", str_of_int(i64(ios_value(v)))))
    })
    let reset = add(more, "button", "Start again")
    ios_on(reset, "tap", |v| ios_alert("Start again?", "The count goes back to 0.", |ok| {
        if ok == 1 {
            mut g_count = 0
            ios_set_text(g_label, "0")
        }
    }))
    mut r = 0
}
```

`ios/app/AlangApp.swift` is the app around any such program: it starts
`main` once and shows the screen (`AlangScreen`). An app with more to do
in Swift writes its own:

```swift
import SwiftUI
import AlangKit

@main
struct CounterApp: App {
    init() { Alang.start() }                      // runs main once
    var body: some Scene { WindowGroup { AlangScreen() } }
}
```

### Build and run

In the simulator, without an Xcode project:

```bash
$ALANG_HOME/ios/alang-app.sh counter.al out       # out/Counter.app
xcrun simctl install booted out/Counter.app
xcrun simctl launch booted org.alang.counter
```

`alang-app.sh` compiles the program in the current directory (where
`lib/` is) with the tools of `~/.alang/env.sh` (or `ALANG_COMPILER` and
`DFVM_AS`), and links it with `swiftc`, the sources of AlangKit and
`AlangApp.swift` (or the Swift files given after `out`). Its options:
`--name NAME`, `--id BUNDLE_ID`, `--root DIR` (where the imports are
found), `--local` ([requests](#requests-and-websocket)), `--plist` and
`--entitlements` ([keys and entitlements](#infoplist-keys-entitlements-and-capabilities)),
`--assets` (the icon, below).

On an iPhone or iPad, with Xcode, which signs the app:

```bash
python3 $ALANG_HOME/ios/alang-xcode.py --team TEAM . counter.al:Counter:com.example.counter
open Counter.xcodeproj
```

- The project compiles the program before the Swift sources (a Run
  Script phase that calls `ios/alang-object.sh`, for the simulator or a
  device as Xcode builds), links it with the package AlangKit, and runs
  on iOS 18 and later.
- Signing is automatic. `TEAM` is the team ID of your Apple ID (Xcode,
  Settings, Accounts); without `--team`, choose it in Xcode under Signing
  & Capabilities. The free Personal Team of an Apple ID is enough for
  your own devices. TestFlight, the App Store and devices of other people
  need a paid membership of the Apple Developer Program.
- A bundle ID (`com.example.counter`) belongs to the first team that
  registers it: take one of your own domain.
- The first time on a device: turn on Developer Mode (Settings, Privacy
  & Security), and for a Personal Team trust the developer (Settings,
  General, VPN & Device Management).
- The app has the icon of alang (`ios/app/Assets.xcassets`), or that of
  its own asset catalog: `--assets Counter.xcassets` after the app (of
  `alang-app.sh` too), with
  the icon as `AppIcon` (`AppIcon.appiconset`, one picture of 1024 by
  1024 pixels without transparency) and the pictures the app shows.
- `examples/ios/build.sh` builds the examples `life.al`, `gallery.al`
  and `notes.al` (`--app gallery`, `--app notes`) these ways: in the simulator, with `--xcode`, and on
  the connected device with `--device` (`IOS_TEAM`, `IOS_BUNDLE_ID`);
  `--archive` and `--upload` build it for the App Store
  ([TestFlight](#testflight-and-the-app-store)).

### Views, events and screens

| `ios_new(kind)` | what it is |
|---|---|
| `column`, `row`, `scroll` | views below each other or side by side; a column that scrolls |
| `flow` | views side by side that go on in the next line when there is no room ([below](#what-a-view-says)) |
| `list`, `section` | a list of rows as in Settings; a group of rows with its text as heading |
| `text`, `title`, `image` | a line of text, a large one, a symbol of SF Symbols (`"star.fill"`) |
| `button` | a button |
| `field`, `secure`, `editor` | a line to write in, a password, several lines |
| `toggle`, `slider`, `stepper`, `picker`, `progress` | a value: 0 or 1, a range, - and +, a choice (`ios_set_options`), a bar or a spinner |
| `canvas` | a picture (below) |
| `divider`, `spacer` | a line; room that pushes views apart |
| `talk`, `bar` | a conversation, and a row above the keyboard ([below](#a-conversation)) |
| `tabs`, `date`, `split` | screens beside each other; a day or a time; two columns where there is room |
| `scanner` | the camera, which reads QR codes ([below](#the-camera-and-pictures)) |
| `map`, `video` | a map with a point and a circle; a video that plays ([below](#notifications-files-the-position-a-map-video)) |

- `ios_set_text`, `ios_set_value`, `ios_set_range`, `ios_set_step`,
  `ios_set_options("A\nB\nC")`, `ios_set_enabled`; `ios_text` and
  `ios_value` read what the user changed; `ios_count`, `ios_child`,
  `ios_remove`, `ios_clear`.
- `ios_set_label(v, text)`: what VoiceOver says for an image or a canvas,
  and the gray text of an empty field.
- Events (`ios_on(v, name, f)`): `tap` (a button, or any view: a row
  becomes a button), `change`, `submit` (return in a field), `touchdown`,
  `touchmove`, `touchup` (a canvas, `ios_x()` and `ios_y()` in its
  units), `close` (a screen that goes), and `delete` of a list, which
  gives f the row the user swiped away: the program removes it.
- Screens: `ios_set_title` (no title, no bar), `ios_push(v, title)` shows
  v as a screen with a button back, `ios_pop()`, and `ios_alert(title,
  message, f)` with OK, or OK and Cancel (`f(1)`, `f(0)`).
- Styles (`ios_style`): `color`, `background` (the colors of the web:
  `#204060`, `rgb(32 64 96 / 50%)`, `teal`), `font` (`largetitle`,
  `title`, `title2`, `title3`, `headline`, `body`, `caption`, `mono`,
  ...), `padding`,
  `corner`, `width`, `height`, `align`, `spacing`, `picker`
  (`segmented`, `wheel`, ...), `list` (`plain`, `grouped`), and `scheme`
  (`dark`, `light`) of `ios_root()`. The root has a padding of 16.
  `weight`, `border`, `padding` of several numbers and what VoiceOver
  is told are [below](#what-a-view-says).
  `content` of a field says what it holds, for the keyboard and
  autofill: `username` (which offers passwords and passkeys), `email`,
  `password`, `newpassword`, `code`, `url`, `phone`.
- Also timers (`ios_after`, `ios_every`, `ios_frame`, `ios_stop`),
  `ios_load`/`ios_save` (text the app keeps), `ios_log`, and
  `ios_resolve(name)`: the addresses of a DNS name from the system's
  resolver, one line of text each, for an app (which has no
  `/etc/resolv.conf` for `lib/dns.al`).

### A conversation

The views of a conversation: a talk, which begins at its end and keeps
its place, and a bar at the bottom with a field that grows:

<!-- check: ios -->
```alang
import "lib/ios.al"

let g_talk: i64 = 0
let g_field: i64 = 0

fn say(text: string) {
    let v = ios_new("text")
    ios_set_text(v, text)
    ios_style(v, "padding", "8")
    ios_style(v, "corner", "12")
    ios_style(v, "background", "#e8f0ff/#1c2a40")   // light / dark
    ios_style(v, "select", "1")
    ios_acts(v, "Reply\nCopy\nDelete")
    ios_on(v, "act", |m| {
        if ios_value(m) == 2 { ios_remove(m) }
    })
    ios_add(g_talk, v)
}

fn main() (r: i64) {
    let root = ios_root()
    ios_style(root, "padding", "0")
    mut g_talk = ios_new("talk")
    ios_style(g_talk, "align", "leading")
    ios_add(root, g_talk)
    for i in 0..100 { say(format("message {i}")) }
    ios_on(g_talk, "top", |t| {
        // older messages, above what is seen: the place stays
        let old = ios_new("text")
        ios_set_text(old, "an older one")
        ios_insert(g_talk, old, ios_child(g_talk, 0))
    })
    let bar = ios_new("bar")
    mut g_field = ios_new("field")
    ios_style(g_field, "lines", "1 6")
    ios_set_label(g_field, "Message")
    let send = ios_new("button")
    ios_set_text(send, "Send")
    ios_on(send, "tap", |b| {
        say(ios_text(g_field))
        ios_set_text(g_field, "")
    })
    ios_add(bar, g_field)
    ios_add(bar, send)
    ios_add(root, bar)
    mut r = 0
}
```

- `talk`: a column in a scroll that begins at its end, draws only the
  views in sight (ten thousand are fine), keeps its place while views are
  put before (`ios_insert(talk, v, before)`) or after what is seen, and
  follows the end while the end is in sight, also when the keyboard
  comes and goes; one that was scrolled up stays where it is. `top` and `end` come when the
  person scrolls near one of them; `ios_scroll_to(talk, v)` shows `v`.
  Views that are fewer than the room stand at its lower end, above the
  `bar`, and stay there when one comes as the app comes back to the
  front; there is nothing to scroll then, and `ios_scroll_to` leaves
  them where they are.
- `bar`: a row at the bottom of the screen it is in (the root, or a screen
  of `ios_push`), above the keyboard. Its ground is iOS's material of
  bars, or its `background`, which takes the place of the material and
  reaches the lower edge of the screen, behind the keyboard too: a bar of
  the page's color has no edge, and nothing that scrolls is seen through
  it (`clear`: no ground). With `keyboard` = `"over"` the keyboard covers
  the bar, as it covers the tabs of an app, and a bar of the views above
  it (the field of a conversation) stands right on the keys. A `field` with the style `lines` =
  `"1 6"` grows from one line to six as the person writes, then scrolls;
  return is a new line in it, from the keyboard on the screen and from one
  with keys alike, so a button sends (and command-return on a keyboard
  with keys, the event `submit`). While a word is being composed (in
  Japanese, say), return takes the word over and nothing else; in a field
  of one line too, where the next return is `submit`.
- `ios_acts(v, "Reply\nCopy")`: acts on any view, shown on a long press,
  on a swipe of a row of a list, and offered by VoiceOver; `act` comes
  with the number in `ios_value(v)`.
- A style that takes a color takes two, for light and for dark mode:
  `"#ffffff/#101416"`. `select` = `"1"`: a text that the person can select
  and copy.
- `tabs`: screens beside each other, each child a screen whose styles
  `tab`, `symbol` and `badge` make its tab; the value is the screen in
  front. `ios_sheet(v, title)`: a screen that comes from below (`close`
  when it goes; `ios_pop()` takes it away).
- A list with a handler of `pull` is pulled down to be loaded anew;
  `date` is a day or a time (its value: seconds since 1970; the style
  `date`: `date`, `time` or `both`); `split` shows its two views side by
  side where there is room (an iPad, a large iPhone turned), else the
  first, or the second when its value is 1.

Tried in the simulator (`lib/tests/ios_talk.al`): ten thousand messages
of one to forty lines begin at the last; fifty put above and one below
keep the end in sight, and keep the place when the person had scrolled to
the middle; the keyboard coming and going for the field of the bar keeps
the last message in sight above it, and keeps the place in the middle. Scrolling on an iPhone and VoiceOver were not tried here.

### What a view says

<!-- check: ios -->
```alang
import "lib/ios.al"
import "lib/str.al"

fn chip(parent: i64, text: string, chosen: bool) (v: i64) {
    mut v = ios_new("text")
    ios_set_text(v, text)
    ios_style(v, "padding", "4 10")                   // above and below, at the sides
    ios_style(v, "border", "1 #d0d6da/#30383d")       // light / dark
    ios_style(v, "corner", "12")
    if chosen {
        ios_style(v, "weight", "semibold")
        ios_style(v, "chosen", "1")                   // VoiceOver: selected
    }
    ios_add(parent, v)
}

fn main() (r: i64) {
    let root = ios_root()
    ios_style(root, "background", "#f4f6f8/#101416")  // to the edges of the screen
    let title = ios_new("text")
    ios_set_text(title, "Tags")
    ios_style(title, "heading", "1")
    ios_add(root, title)
    let tags = ios_new("flow")
    let a = chip(tags, "family", true)
    let b = chip(tags, "a long way from home", false)
    let c = chip(tags, "2026", false)
    ios_add(root, tags)
    let field = ios_new("field")
    ios_add(root, field)
    ios_focus(field)                                  // the cursor, and the keyboard up
    ios_on_app("size", |x| ios_log(str_cat("letters ", ios_info("letters"))))
    mut r = 0
}
```

- `flow`: views side by side that go on in the next line when there is
  no room, as wide as each wants (no wider than the row), 8 points apart
  unless `spacing` says, the lines at the leading side unless `align`
  says. `align` = `top` or `bottom` of a `row` or a `flow` puts its views
  at the top or the bottom (a round sign beside a long message).
- `over`: views on each other, the first at the bottom, where `align`
  says (`topleading`, `top`, `toptrailing`, `leading`, `center`,
  `trailing`, `bottomleading`, `bottom`, `bottomtrailing`): a number on
  the corner of a symbol.
- `lines` = `"1 2"` of a text: two lines at most, then it ends with `…`.
  A text in a row with a `spacer` has the room that the others leave
  before it breaks. A `date` with an empty text is as wide as what is
  chosen.
- `edge` = `"0"` of a field, a secure field or an editor: no frame and no
  ground of its own, for a field in a box of the program.
  `ios_set_hint(v, text)` is the grey text of an empty field, apart from
  its label, which VoiceOver says.
- `padding`: `"8"` on every side, `"8 16"` above and below then at the
  sides, `"8 16 4"`, `"8 16 4 0"` above, right, below, left, as in CSS.
  `border`: a line of a width in points and a color, along `corner`.
  `weight`: `regular`, `medium`, `semibold` or `bold`, for any `font`.
- `background` of `ios_root()`, of a screen of `ios_push` and of a sheet
  reaches the edges of the screen, behind the clock and under the bar at
  the bottom.
- An `image` with `fill` = `"1"` and a `width` and a `height` shows the
  middle of its picture in that frame, cut at its edges (and at the
  round corners of `corner`); one without `fill` shows its picture whole,
  with the round corners of `corner` too.
- `behind` = the number of an `image`: its picture is the ground of the
  view, filling it and cut at its `corner`, without making it larger (a
  button of one line and one of three, a card); one picture serves many
  views, and a `background` lies over it, so that a color that lets it
  through darkens it.
- A `progress` has its `color` in the part filled and its `background`
  in the rest.
- What VoiceOver is told: `heading` = `"1"` (it goes from heading to
  heading), `chosen` = `"1"` (selected: which of three buttons is the
  one), `hidden` = `"1"` (nothing of the view, a symbol that it would read
  by its name), `on` = `"1"` or `off` = `"1"` (a switch of the program's
  own, on or off); a picture with `ios_set_label` is one with that text,
  and so is a view with `tap`: a button of that name, also when nothing in
  it is read (a symbol that is `hidden`, a drawing).
  `ios_say(text)` reads out what has just changed, an answer that came.
- `ios_focus(v)` puts the cursor into a field, a secure field or an
  editor (one not on the screen yet gets it when it comes), and
  `ios_focus(0)` takes it out and the keyboard away; so does dragging a
  `scroll`, a `list` or a `talk`.
- `ios_info("width")` and `ios_info("height")`: the app's window in
  points; `ios_info("letters")`: the size of the letters that the person
  chose, in percent (`100` the usual, `82` to `312`); the event `size` of
  `ios_on_app` comes when one of them changes (the device turns, an iPad's
  window is made narrower, the letters grow).

Tried in the simulator (`lib/tests/ios_views.al`, a page of each of them):
the Accessibility Inspector reads the three texts as a heading, as
selected, and not at all, and the switch of the page as a toggle of 1
and 0; the cursor goes into the field and out with the keyboard, and out
when the page is dragged; `xcrun simctl ui booted content_size
extra-large` brings `size` with `letters` 112. Return with the command
key was not tried (the simulator's keyboard of the Mac).

### The camera and pictures

A picture leaves the device only after it was opened and written anew,
so that none of the camera's notes on place, time and device go along;
in between, the program cuts it and covers parts of it on its points,
the same alang on the iPhone and in a browser:

<!-- check: ios -->
```alang
import "lib/ios.al"

fn main() (r: i64) {
    let choose = ios_new("button")
    ios_set_text(choose, "Choose a picture")
    ios_on(choose, "tap", |b| {
        ios_pick(1, 1, |n| {
            if n == 0 { return }
            // upright, no side longer than 2048
            ios_picture_open(0, 2048, |ok| {
                if ok == 0 { return }
                let (w, h) = ios_picture_size()
                let rgba: [u8] = make([u8], w * h * 4)
                let got = ios_picture_rgba(rgba)
                // ... cover a part of it here, on rgba ...
                ios_jpeg(rgba, w, h, 85, |made| {
                    let jpeg: [u8] = ios_answer_data()      // nothing in it but the picture
                    println(jpeg.len)
                })
            })
        })
    })
    ios_add(ios_root(), choose)
    mut r = 0
}
```

| | |
|---|---|
| `ios_new("scanner")` | the camera's picture, which reads QR codes: `found` with the text in `ios_text(v)`; `denied` with 1 in `ios_value(v)` when the person said no, 2 without a camera. The camera stops when the view goes |
| `ios_pick(what, most, f)` | the system's picker (no right to the library is needed): pictures (1), videos (2) or both (3), at most `most`; `f(n)` |
| `ios_camera(what, f)` | a picture or a video from the camera alone: `f(1)`, `f(0)` given up, `f(-1)` no camera |
| `ios_picked(i, p)` | item `i` into an `IosPicked`: `kind` (1 picture, 2 video), `width`, `height` (as shown), `bytes`, `ms` |
| `ios_file_name(i)`, `ios_file_size(i)`, `ios_file_read(i, at, buf)` | the file itself of item `i` (below) |
| `ios_picture_open(i, most, f)`, `ios_picture_read(bytes, most, f)` | opened by the system (JPEG, HEIC, PNG, WebP) on a thread, upright, no side longer than `most`; the size is read first, and more than 100,000,000 points or a side above 32768 is refused before the points are unpacked |
| `ios_picture_size()`, `ios_picture_rgba(out)` | its width and height; its points, RGBA |
| `ios_jpeg(rgba, w, h, quality, f)` | a JPEG with no segment but those a picture needs (no Exif, JFIF, XMP, ICC or comment): `f(1)`, its bytes in `ios_answer_data()` |
| `ios_set_picture(v, bytes)` | a view `image` shows the picture (style `fill` = `"1"` fills it), opened on a thread |

The file itself of item `i` of `ios_pick` and `ios_camera` is file `i` of
`ios_file_name`, `ios_file_size` and `ios_file_read`, as for
`ios_file_pick`: byte for byte as the library has it (a photo of an
iPhone is HEIC with its Exif, the place too), or as the camera took it
(a picture in HEIC, or JPEG where HEIC cannot be written, with the
camera's notes; a video as its file), under a name that ends as the file
does (`IMG_0001.heic`, `.jpeg`, `.mov`). It is for the person's own
keeping, a vault that they read themselves; what goes to others is the
picture made anew. The camera's notes have no place unless `what` has
`IOS_WITH_PLACE` and the app may know where the device is
(`ios_position`) and iOS knows it from the last five minutes. Tried in
the simulator: a HEIC photo with a place, picked, comes back byte for
byte, and what `ios_jpeg` makes of it has no Exif
(`lib/tests/ios_test.al`, and by hand with the picker,
`lib/tests/ios_pick.al`); the file of the camera was written from a
picture with its notes, without a camera (the simulator has none).

The app's Info.plist has `NSCameraUsageDescription` for the scanner and
the camera (iOS ends an app that asks without it; `--plist`, as
`lib/tests/ios_test.plist`). Tried in the simulator: a photograph that
lies on its side, with the place, the time and the device in its Exif and
a comment, opens upright and comes out of `ios_jpeg` with the markers of
SOI, DQT, SOF, DHT, SOS and EOI alone; a PNG of 69 bytes that says it has
100,000 by 100,000 points is refused; a list of 300 pictures from bytes;
the scanner says `denied` 2 there (no camera). Reading a code with the
camera of an iPhone, and the pickers with a person, need a device.

### Notifications, files, the position, a map, video

| | |
|---|---|
| `ios_notify_with(id, title, body, ms, thread, level)` | as `ios_notify`, in a thread and with a level: `"passive"` (no light, no sound), `"active"`, `"time-sensitive"` |
| `ios_notify_drop(id)`, `ios_notify_drop_thread(thread)`, `ios_badge(n)` | what was read on the phone goes from the lock screen; the number on the icon |
| `ios_file_pick(most, f)`; `ios_file_name(i)`, `ios_file_size(i)`, `ios_file_read(i, at, buf)` | files that the person chooses (copies of the app's own), read in pieces from any thread |
| `ios_file_save(name, path, f)`, `ios_share(text, path)`, `ios_open(url)` | the person says where a file goes; the system's sheet; another app (an `https` address whose app is not there opens in Safari) |
| `ios_open_app(url, f)` | the address only in an app that takes it, a universal link or a scheme: `f(1)`, or `f(0)` and nothing was opened ([addresses that open an app](#addresses-that-open-an-app)) |
| `ios_position(ms, f)`, `ios_position_read(out)` | one reading, asked "while using the app" and never "always": `f(1)`, `f(0)` none in time, `f(-1)` no; latitude, longitude, error in meters, age, 1 when simulated |
| `ios_find_in(rgba, w, h, what, f)`, `ios_found(i, out)` | where faces (1) or writing (2) are in a picture (Vision), as x, y, width, height; nothing says who it is or what is written |
| `ios_sensitive_ready()`, `ios_sensitive(rgba, w, h, f)` | Apple's check for nudity on the device (SensitiveContentAnalysis): `f(1)`, `f(0)`, `f(-1)` off or not signed for it |
| `ios_new("map")`, `ios_map(v, lat, lon, meters)`, `ios_map_at(v, out)` | a map with a point and a circle; `change` when the person moved it or tapped a point; the device's place only with the style `me` = `"1"` |
| `ios_video_make(i, from, to, lines, sound, most_bytes, path, f)`, `ios_video_frames(frame)`, `ios_frame_read`, `ios_frame_write`, `ios_on_progress(f)`, `ios_video_stop()` | a video of `ios_pick` made anew: H.264 and AAC in an MP4 with no metadata and times of creation of 0, upright, each frame through the program on a thread, its pictures and its sound side by side; `ios_video_stop()` before `f` came gives `f(0)` and no file, as does a writer that failed |
| `ios_new("video")`, `ios_video_file(v, path)`, `ios_video_from(v, size, f)` with `ios_video_give(v, at, bytes)`, `ios_video_play(v, on)`, `ios_video_state(v)` | a video played from a file, or from bytes that the program gives by range, so that it begins before all of it is there and no server is asked |

Keys of the Info.plist (`--plist`): `NSLocationWhenInUseUsageDescription`
for the position, `NSCameraUsageDescription` for the camera.
Entitlements: `com.apple.developer.sensitivecontentanalysis.client`
(`["analysis"]`) for the check for nudity, which only a team of the paid
programme can sign; Apple's rule is that its answer does not leave the
device. A notification service extension may show nothing at all
(`"show": false` in its answer) only with
`com.apple.developer.usernotifications.filtering`, which Apple gives on
request; without it the notification shows as it came.

Tried in the simulator: a passive notification in its thread taken back
with its thread, another by its id, the number on the icon; a file of 100
MB read in pieces of 1 MiB on a thread, the same SHA-256, the memory of
the app 1 MB more; the position that `xcrun simctl location` set,
simulated, and the answer -1 when the app may not; writing found in a
sign and no face in it; the check for nudity off without its entitlement
(`f(-1)`); a map whose place stays within a meter; a video of a phone
(with place, time and device in its metadata) made anew at 360 lines with
a red square painted into each frame, and nothing of its metadata left;
a video of 49 MB that played after 512 KB of it were given. On a device
only: faces at speed, the check for nudity with Apple's test profile,
Face ID, a push.

### Secrets, the person, and files out of backups

<!-- check: ios -->
```alang
import "lib/ios.al"
import "lib/os.al"
import "lib/sys.al"

fn main() (r: i64) {
    let key: [u8] = make([u8], 32)
    let out: [u8] = make([u8], 32)
    let n = ios_secret("store", "", out)
    if n == IOS_NONE {
        let made = sys_random(key)
        let kept = ios_secret_set("store", key, "")
    } else if n == IOS_NOT_NOW {
        println("the device was not unlocked since it started")
    }
    // the files of the store: in no backup, and closed until the first
    // unlock
    let support = ios_folder("support")
    let dir = format("{support}/store")
    let e = os_mkdir_mode(dir, 448)
    let out_of_backups = ios_keep_here(dir)
    mut r = 0
}
```

- `ios_secret_set(name, bytes, group)`, `ios_secret(name, group, out)`,
  `ios_secret_drop(name, group)`: a few bytes in the Keychain that this
  device alone opens, after its first unlock (in no backup, on no other
  device). `ios_secret` gives the length, or `IOS_NONE` (-1, there is
  none), `IOS_NOT_NOW` (-2, before the first unlock), `IOS_CANNOT` (-3).
  `group` is `""` for the app's own, or a keychain access group of the
  entitlements (`keychain-access-groups`, `"TEAMID.org.example.shared"`)
  that an extension of the app reads too. From any thread, and in an
  extension. The app is signed with an application identifier: Xcode does
  it; `alang-app.sh` for the simulator with `--entitlements` (as
  `lib/tests/ios_test.entitlements`), without which the Keychain answers
  `IOS_CANNOT`.
- `ios_confirm(reason, f)`: Face ID, Touch ID or the code of the device:
  `f(1)` it is the person, `f(0)` no, `f(-1)` the device has no code. The
  Info.plist has `NSFaceIDUsageDescription` (`--plist`). It is only a
  question beside a secret: for one that opens only for the person, keep
  it guarded.
- `ios_secret_guard(name, bytes)`: a secret of the app's own that iOS
  gives only after it asked the person (an access control of
  `userPresence`), and only while the device has a code (iOS deletes it
  when the code is taken away); `false` on a device without a code.
  `ios_secret` never gives its bytes (`IOS_GUARDED`, -4);
  `ios_secret_ask(name, reason, f)` has iOS ask, then `f(1)` with the
  bytes in `ios_message()` (wiped after that call), `f(0)` when the
  person gave up or was not the one, `f(-1)` when there is no such
  secret. `ios_secret_drop` drops it as any other.
- `ios_keep_here(path)`: the file or folder is in no backup and protected
  until the first unlock; what is made in the folder later is too.

<!-- check: ios -->
```alang
import "lib/ios.al"
import "lib/sys.al"

fn main() (r: i64) {
    if ios_secret("identity", "", make([u8], 0)) == IOS_NONE {
        let key: [u8] = make([u8], 32)
        let made = sys_random(key)
        let kept = ios_secret_guard("identity", key)    // false without a code
    }
    let open = ios_new("button")
    ios_set_text(open, "Open the wallet")
    ios_on(open, "tap", |b| {
        ios_secret_ask("identity", "Open your wallet", |ok| {
            if ok == 1 {
                let key: [u8] = ios_message()       // in this call only
                // ... open what the key opens, keep nothing of it ...
            }
        })
    })
    ios_add(ios_root(), open)
    mut r = 0
}
```

Tried in the simulator: a secret kept, changed, read on a thread, there
after the app started anew, read by a program linked as an extension with
the same keychain group, gone after `ios_secret_drop`; the attribute of a
folder read back (the simulator has no protection of files). Each answer
of `ios_confirm` needs a device. A guarded secret, with a face enrolled
in the simulator: `ios_secret` gives `IOS_GUARDED`, `ios_secret_ask`
answers only after the face was shown (`xcrun simctl spawn booted
notifyutil -p com.apple.BiometricKit_Sim.pearl.match`), and gives `-1`
for a secret that is not guarded and after the drop. The simulator does
not hold its Keychain to access controls (it gives the bytes to any
query), so there the label of the secret and the question are what keep
it; that iOS itself refuses the bytes without the person needs a device.

### The person's language, time and clipboard

`ios_info` also says what the person set: `languages` (`"ja-JP en-US"`,
in their order), `region` (`"JP"`), `hours` (`"12"` or `"24"`) and `zone`
(`"Asia/Tokyo"`); `time_zone_minutes(s)` of `lib/time.al` gives the
minutes ahead of UTC ([libraries](libraries.md#the-time-of-a-place)),
the same as Foundation in the simulator in Berlin, on both sides of its
summer time. The size of the window and of the letters are
[above](#what-a-view-says). `ios_copy(text, seconds)` puts a text on the clipboard of
this device only, gone after that many seconds (0: it stays).

### Requests and WebSocket

An app talks to servers as a page does, through the networking of the
system (URLSession: redirects, HTTP/2 and HTTP/3 where the server speaks
them, the certificates of https checked):

| `lib/ios.al` | |
|---|---|
| `ios_fetch(url, f)`, then `ios_answer()` in `f` | a GET; `f(status)` runs on the main thread when the answer is there (0: none) |
| `ios_request(method, url, headers, body, f)`; in `f` also `ios_answer_header(name)`, `ios_answer_data()` | a request with a method (`"POST"`, `"DELETE"`), header lines (`"Content-Type: application/json\nX-Token: ..."`, `""` for none) and a body of bytes; the answer as text, its headers, and its bytes |
| `ios_ws(url, opened, got, closed)`, `ios_ws_send(ws, bytes)`, `ios_ws_close(ws)`; `ios_message()` in `got` | a WebSocket (`wss://...`): messages of bytes both ways |

The bytes of `ios_answer_data()` and `ios_message()` are the host's and
stay for that call only: copy what is to stay, and do not `free` them
(on a page `web_answer_data()` and `web_message()` give a new slice
instead).

iOS lets an app talk without TLS (`http://`, `ws://`) only to the local
network, and only when its Info.plist says so. For an app whose server
runs on your machine while you write it, `ios/alang-app.sh --local` and
an app `SOURCE.al:NAME:BUNDLE_ID:local` of `ios/alang-xcode.py` put that
in (NSAllowsLocalNetworking, and the line iOS shows when it asks the
user for the local network). In the simulator 127.0.0.1 is your Mac.
`examples/ios/notes.al` is such an app, with the server
`examples/net/notes_server.al`.

### Passkeys in an app

`ios_passkey_create(options, f)`, `ios_passkey_get(options, autofill, f)`,
`ios_passkey_cancel()` and `ios_passkey_ready(f)` are the functions of
[a page](#passkeys-on-a-page) for an app, with the answer in
`ios_answer()`: the same options from the server, the same JSON back.
With `autofill` iOS offers the passkeys above the keyboard of a field
whose style `content` is `username`. iOS asks the user with Face ID,
Touch ID or the code of the device, and offers a passkey of another
device nearby too.

iOS gives the passkeys of a domain only to an app that the domain
names: the app is signed with the entitlement
`com.apple.developer.associated-domains` holding
`webcredentials:example.org` (a team of the paid Apple Developer Program:
a Personal Team cannot sign it), and the site serves
`https://example.org/.well-known/apple-app-site-association` with the
app's `TEAMID.BUNDLE_ID` (`passkey_apple_site` writes it). iOS writes
`https://example.org` as the origin of the app, so the server takes the
app and the page of that origin alike. An app without the entitlement
gets `f(0)` and iOS's reason. `examples/passkey/ios.al` is such an app,
and its README says how to set the domain up.

### Drawing

`ios_canvas(v, w, h)` sets the size of the picture in units; the screen
shows it as large as it fits. Then, as on a canvas of a web page:
`ios_fill_rect`, `ios_fill_circle`, `ios_line` (round ends),
`ios_draw_text(v, text, x, y, "bold 16px", color)` with y at the base
line, and `ios_pixels(v, rgba)` for the whole picture at once (it stays
sharp). A rectangle of one color over the whole canvas begins a new
picture, so a program draws everything again when something changes.

- More functions of Swift: declare them with `extern fn` in alang and
  write them in Swift with `@_cdecl("NAME")`.
- Handlers run on the main thread of the app, one at a time; long work
  goes in pieces or to a thread of its own (`ios_thread(f, x)`). Only the
  main thread touches the views: a thread that has something to show
  calls `ios_main(f)`, and `f(0)` runs on the main thread soon after, the
  calls of one thread in their order.

<!-- check: ios -->
```alang
import "lib/ios.al"
import "lib/str.al"

let g_label: i64 = 0

// on a thread of its own: it waits for the network, then tells the screen
fn listen(x: i64) (r: i64) {
    let n = 0
    while n < 3 {
        // ... wait for what comes, keep it ...
        mut n = n + 1
        // the closure has its own copy of n
        ios_main(|y| ios_set_text(g_label, str_cat(str_of_int(n), " new")))
    }
    mut r = 0
}

fn main() (r: i64) {
    mut g_label = ios_new("text")
    ios_add(ios_root(), g_label)
    let ok = ios_thread(listen, 0)
    mut r = 0
}
```

### Info.plist keys, entitlements and capabilities

Push, work in the background and what an app shares with its extensions
are set in the app's Info.plist and in the entitlements it is signed
with. Both scripts take them as files of the app, which stay where they
are: writing the project again keeps them.

```bash
python3 $ALANG_HOME/ios/alang-xcode.py --team TEAM . wallet.al:Wallet:com.example.wallet \
    --plist Wallet.plist --entitlements Wallet.entitlements --strings languages --swift WalletApp.swift \
    --extension notify.al:WalletNotify --entitlements WalletNotify.entitlements
$ALANG_HOME/ios/alang-app.sh --plist Wallet.plist --entitlements Wallet.entitlements \
    --strings languages wallet.al out
```

- `--plist FILE`: keys added to the Info.plist that Xcode makes
  (`UIBackgroundModes` with `remote-notification`, `fetch`,
  `processing`; `BGTaskSchedulerPermittedIdentifiers`;
  `CFBundleURLTypes` for the schemes of the app). An app with
  `:local` and keys of its own has `NSAppTransportSecurity` there
  itself, as `ios/app/Local.plist`.
- `--entitlements FILE`: `aps-environment` (`development` or
  `production`) for remote notifications,
  `com.apple.developer.associated-domains` (`webcredentials:DOMAIN`) for
  passkeys, `applinks:DOMAIN` for universal links,
  `com.apple.security.application-groups` for a folder that the app
  shares with its extensions, `keychain-access-groups` for keys they
  share. `alang-app.sh` puts them into the program as the simulator reads
  them, as Xcode does for it; the simulator checks no profile.
- `--strings DIR`: the app's languages. `DIR` has a folder for each
  (`en.lproj`, `ja.lproj`, ...) with `InfoPlist.strings`, the texts of
  the Info.plist in that language: what iOS asks the person for the app
  (`NSCameraUsageDescription`, `NSFaceIDUsageDescription`,
  `NSLocalNetworkUsageDescription`, ...) and the name below the icon
  (`CFBundleDisplayName`). The keys stay in `--plist`, in the language
  that is shown when the phone's is none of the app's.

  ```text
  /* ja.lproj/InfoPlist.strings */
  "CFBundleDisplayName" = "ウォレット";
  "NSCameraUsageDescription" = "QRコードを読み取ります。";
  ```

  `alang-app.sh` writes them into the app as Xcode does, with
  `CFBundleLocalizations` naming the languages; the project of
  `alang-xcode.py` has each file as a localized resource and knows the
  languages. iOS shows the texts in the language that the person set
  for the phone, and offers the app's languages in Settings (Apps, the
  app, Language), where the person may choose another one for the app
  (`lib/tests/ios_strings`; tried in the simulator: the question for the
  camera in Japanese on a phone set to Japanese, in English on one set
  to English).
- `--swift FILE`: Swift files of the app instead of
  `ios/app/AlangApp.swift` (once for each file); after `--extension`, of
  the extension.
- An option is for the app or the `--extension` named before it.

What a team can sign (Apple's table "Supported capabilities (iOS)"): an
Apple Account without a membership, Xcode's Personal Team, has app
groups, background modes, keychain sharing and data protection, but not
push notifications, Time Sensitive or Communication Notifications,
associated domains, iCloud or network extensions. Remote notifications
need a paid membership of the Apple Developer Program, and an APNs key
of that team for the server that sends them.

### The life of the app

`ios_on_app(name, f)` gives the program the events of the app, also
when iOS starts it in the background, with no screen: `main` runs first,
then the event.

| Event | |
|---|---|
| `active`, `inactive`, `background`, `foreground` | the app came to the front and gets touches; is in front without them; went behind (iOS suspends it a few seconds later); comes back (before `active`): `f(0)` |
| `network` | at once and whenever the way to the network changes: `f(kind)`, 0 none, 1 Wi-Fi, 2 cellular, 3 wired, 4 another (`ios_network()` gives the last one) |
| `push` | a remote notification came, in front or in the background (background mode `remote-notification`): `f(n)`, its JSON in `ios_message()` |
| `fetch` | iOS asks the app to fetch what is new (background mode `fetch`): `f(n)`; `xcrun simctl push` of a notification with `content-available` comes this way in the simulator |
| `token` | the device token of `ios_push_register()`: `f(1)` with its bytes in `ios_message()`, or `f(0)` with the reason |
| `open` | the user opened a notification: `f(0)`, its JSON in `ios_message()` |
| `url` | an address opened the app, a scheme of its own or a universal link: `f(0)`, the whole address, with what stands behind its `#`, as text in `ios_message()` ([addresses that open an app](#addresses-that-open-an-app)) |
| `expire` | the time of a background task is over: `f(n)` |

`push`, `fetch` and background tasks are work: iOS gives the app about
30 seconds and wants to hear when it is done. A push with only
`content-available` is a hint that iOS delivers when it sees fit: it may
hold such pushes back, and it starts no app that the user swiped away. The program ends the work
`n` with `ios_done(n, result)` (0 something new, 1 nothing new, 2 failed),
at once or later, from any thread:

<!-- check: ios -->
```alang
import "lib/ios.al"
import "lib/net.al"

// on a thread of its own: the sockets of lib/net.al may wait here
fn fetch_new(n: i64) (r: i64) {
    // ... ask the server what waits, keep it in a file ...
    let ok = ios_done(n, 0)
    mut r = 0
}

fn main() (r: i64) {
    let work = |n: i64| {
        if !ios_thread(fetch_new, n) { let ok = ios_done(n, 2) }
    }
    ios_on_app("push", work)
    ios_on_app("fetch", work)
    ios_on_app("background", |x| ios_log("behind the others"))
    ios_on_app("network", |kind| ios_log(str_cat("network ", str_of_int(kind))))
    let listed = ios_task("com.example.wallet.refresh", work)   // in main, while the app starts
    let asked = ios_task_schedule("com.example.wallet.refresh", 900, false)
    ios_push_register()                                // the event "token"
    mut r = 0
}
```

- `ios/app/AlangApp.swift` gives the app `AlangAppDelegate`, which passes
  the calls of iOS on, and `AlangScreen` passes on the addresses that
  open the app (`Alang.url(url)` for an app that has Swift of its own). An app with a delegate of its own makes it a
  subclass of that one, or passes them on itself with `Alang.work(name,
  bytes) { result in ... }` and `Alang.event(name, x, bytes)`.
- Background tasks: `ios_task(id, f)` in `main` for each `id` of
  `BGTaskSchedulerPermittedIdentifiers` (false otherwise),
  `ios_task_schedule(id, seconds, processing)` asks iOS to run it, a
  refresh or with `processing` a longer task that needs the network. The
  simulator runs no background tasks (`ios_task_schedule` gives false
  there).
- Notifications: `ios_notify_allow(quiet, f)` asks the user (with
  `quiet`, nothing is asked: they go quietly to the Notification Center
  until the user decides), `ios_notify(id, title, text, ms)` shows one
  (also while the app is in front).
- `ios_folder(name)`: `documents`, `support`, `caches`, `tmp`, or an app
  group of the entitlements (`group.com.example.wallet`), the folder the
  app shares with its extensions; `ios_info(name)`: `bundle`, `version`,
  `kind` (`app` or `extension`), `memory` (the bytes iOS counts against
  the process), `available` (what it may still take; 0 where there is no
  limit, as in the simulator).

### Addresses that open an app

An app gets what another one hands it as an address: an `https` link of
its maker's domain (Apple's universal links), or a scheme of its own
(`wallet://`). Both come as the event `url`, with the whole address, also
what stands behind its `#`: a part that no server sees when the link is
opened in a browser instead. When the address started the app, `main`
runs first and the event comes after it. `ios_open_app(url, f)` hands an
address to the app that takes it, and to nothing else: an `https`
address goes only to an app of its domain, never to Safari in its place,
so what was meant for an app is not handed to a web server's page.

<!-- check: ios -->
```alang
import "lib/ios.al"
import "lib/str.al"

fn main() (r: i64) {
    ios_on_app("url", |x| {
        let address = str_from(ios_message())    // https://wallet.example.org/hand#k=...
        ios_log(str_cat("opened with ", address))
    })
    // hand a code to the wallet, or to nobody
    ios_open_app("https://wallet.example.org/hand#k=abc", |ok| {
        if ok == 0 { ios_alert("No wallet", "Install the wallet first.", 0) }
    })
    mut r = 0
}
```

- How long: an address is handed over whole, as it was sent, neither cut
  nor decoded. Tried in the simulator with a scheme, from one app to
  another with `ios_open_app`: 16 KiB, 64 KiB, 88,000 characters (a
  request of a wallet of 64 kB in base64url), 256 KiB and 1 MiB behind
  the `#` came whole, with the same SHA-256, both to an app that ran and
  to one that the address started (`lib/tests/ios_open.al --long N`; the
  suite tries 88,000 and 1 MiB). A universal link needs a domain of the
  developer's served with its `apple-app-site-association` and was not
  tried; Apple says nothing of a longest address.
- A scheme: `CFBundleURLTypes` in the file of `--plist`, with
  `CFBundleURLSchemes` naming it (`lib/tests/ios_wake.plist` has
  `alangwake`). `xcrun simctl openurl booted "alangwake://x/#abc"` opens
  the app in the simulator after the person said "Open" in the system's
  question; an address that another app hands to it with `ios_open_app`
  comes without one (`lib/tests/ios_open.al`). Any app may say it has a
  scheme: what comes that way is not known to come from anyone in
  particular.
- A universal link: `applinks:wallet.example.org` in
  `com.apple.developer.associated-domains` (`--entitlements`; a team of
  the paid programme), and the domain serves
  `https://wallet.example.org/.well-known/apple-app-site-association`
  over HTTPS, as JSON, with no redirect. Apple's servers fetch it when
  the app is installed, not the phone (`applinks:DOMAIN?mode=developer`
  has a phone in developer mode fetch it itself):

  ```json
  {"applinks": {"details": [{"appIDs": ["TEAMID.com.example.wallet"],
                             "components": [{"/": "/hand/*"}]}]}}
  ```

  Match the path: the part behind `#` comes to the app whatever the
  components say of it. A file with `webcredentials` for
  [passkeys](#notifications-files-the-position-a-map-video) has both
  keys side by side. A link typed into Safari's address bar opens the
  page, not the app: universal links open apps when they are tapped, or
  given to `ios_open_app` and `ios_open`.

### An extension without a screen

A notification service extension runs before a remote notification with
`mutable-content` shows, for at most about 30 seconds, as a process of
its own with little memory: it fetches what waits, opens it, and sets
the text. `--extension SOURCE.al[:NAME[:BUNDLE_ID]]` of `alang-xcode.py`
adds one to the app before it, built from a program of its own (which
imports what it shares with the app's), linked with `AlangCore` of
`ios/AlangKit` only: the part of the package without SwiftUI or UIKit.
The program has the functions of `lib/ios.al` that need no screen (the
events of the life of the app but `push`, `token` and the tasks;
time, data, requests, WebSocket, names, folders), and the sockets,
threads and files of any program.

`ios/app/NotificationService.swift`, the Swift of the extension unless
`--swift` gives another, starts `main` once and calls the program's
handler of `notification` with the JSON of the notification. The program
answers with `ios_reply(n, bytes)`, a JSON object of what shows:

<!-- check: ios -->
```alang
import "lib/buf.al"
import "lib/ios.al"
import "lib/json.al"
import "lib/str.al"

fn main() (r: i64) {
    ios_on_app("notification", |n| {
        let sent: [u8] = ios_message()            // the payload: "aps" and the sender's keys
        // ... on a thread: fetch what waits, open it with the keys of
        // the app group's folder (ios_folder("group.com.example.wallet")) ...
        let b = make(Buf)
        buf_init(b, 128)
        buf_add(b, str_bytes("{\"title\":\"Wallet\",\"body\":"))
        json_put_cstr(b, "A message from Ann")
        buf_add(b, str_bytes("}"))
        let ok = ios_reply(n, buf_view(b))        // "title", "subtitle", "body", "badge", "sound", "thread"
        buf_free(b)
    })
    mut r = 0
}
```

An empty answer, or none before the time is over, shows the notification
as it was sent. The Swift of an app calls such handlers too:
`Alang.call(name, bytes) { reply in ... }` gives the bytes of
`ios_reply`.

Memory: the program of `lib/tests/ios_wake_service.al` (a socket, X25519
on a thread, its answer) takes 4.4 MB in a process linked as the
extension is (`phys_footprint`, in the simulator of iOS 27.3; iOS ends an
extension that takes more than its limit, which Apple does not state:
`ios_info("available")` gives what is left on a device). `xcrun simctl
push` does not start a notification service extension, so the tests run
it in a host of their own (`lib/tests/ios_service_host.swift`); on a
device it needs a real push, through APNs.

### Sockets in an app

`lib/net.al`, `lib/udp.al`, `lib/quic.al`, `lib/tls.al` and the waits
of a coroutine for a descriptor or a time (`io_wait_read_for`) work in
an app and in its extensions as elsewhere, through the C library. What
iOS adds:

- Names: an app has no `/etc/resolv.conf` for `lib/dns.al`. It looks
  names up with `ios_resolve(name)`, the system's resolver, and connects
  to the addresses: `quic_connect_to(cfg, name, addrs, port)` for QUIC,
  with the name that the certificate is checked against.
- Suspended: a few seconds after `background` iOS suspends the app, and
  it may take the resources of its sockets back. Such a socket is
  "defunct": it still has its number, but every call on it fails. When
  the app runs again (`foreground`, `push`, `fetch`), close its sockets
  and open new ones; a server can not listen from a suspended app.
- The network changes (`network`, Wi-Fi to cellular and back): a TCP
  connection, a TLS one and a connection of `lib/quic.al`, which does not
  migrate, do not outlive it: connect again. A UDP socket bound to any
  address (`0.0.0.0`) sends from the new address, so the other side sees
  a new address and port; one with a fixed other end (`udp_connect`)
  may keep the address it had, which is gone: open it again.
- A program in the simulator may have 256 descriptors open at once (the
  tests met the limit); count on no more in an app.

The checks of this guide only assemble the iOS samples;
`bash selfhost/tests/run_ios_tests.sh` builds the examples and the Xcode
project, runs the test of `lib/ios.al` (`lib/tests/ios_test.al`), the
life of an app with its extension (`lib/tests/ios_wake.al`: events, a
start in the background by `xcrun simctl push`, the network on a
thread, addresses that another app hands to it), `lib/udp.al`,
`lib/quic.al` and the timed waits, and programs in the simulator.

### TestFlight and the App Store

An app goes to testers with TestFlight, and to everyone with the App
Store, from App Store Connect. That needs a paid membership of the Apple
Developer Program; Xcode signs the app for it with automatic signing, as
for a device.

1. In App Store Connect (appstoreconnect.apple.com), Apps, +, New App:
   iOS, a name that no other app of the App Store has (it is not the name
   under the icon, `CFBundleDisplayName`), the language, the bundle ID
   of the app (Xcode registered it when the app first ran on a device;
   else register it under Certificates, Identifiers & Profiles), and a
   SKU of your own. Only the account holder or an admin of the team can.
2. Build it for the App Store and send it:

   ```bash
   bash $ALANG_HOME/examples/ios/build.sh --app gallery --upload /tmp/gallery
   ```

   For an app of your own project, the two commands that `build.sh`
   runs, in its directory:

   ```bash
   xcodebuild -project Counter.xcodeproj -scheme Counter -configuration Release \
       -destination generic/platform=iOS -archivePath out/Counter.xcarchive \
       -allowProvisioningUpdates archive CURRENT_PROJECT_VERSION=20261227.930
   xcodebuild -exportArchive -archivePath out/Counter.xcarchive -exportPath out/export \
       -exportOptionsPlist ExportOptions.plist -allowProvisioningUpdates
   ```

   with `method` `app-store-connect` and `destination` `upload` in
   `ExportOptions.plist` (`build.sh` writes one;
   `destination` `export` writes `Counter.ipa` instead, for the
   Transporter app). The first time, Xcode makes the team's distribution
   certificate (Apple Distribution) and a profile for the App Store.
3. In TestFlight of App Store Connect, once Apple has processed the
   build (a quarter of an hour or so): Internal Testing, a group with
   yourself and the members of the team; they install the app with the
   TestFlight app. Testers outside the team (External Testing) need a
   review of the build by Apple first, and the app's test information.

What App Store Connect wants of a build:

- A build number (`CFBundleVersion`, `CURRENT_PROJECT_VERSION`) higher
  than the last one of the same version (`MARKETING_VERSION`, 1.0):
  `build.sh` takes the date and the time, `YYYYMMDD.HMM`, or `IOS_BUILD`.
- An icon: the asset catalog of the app (above).
- A privacy manifest, which says why the app calls the APIs that Apple
  asks a reason for: AlangCore has its own
  (`ios/AlangKit/Sources/AlangCore/PrivacyInfo.xcprivacy`: the time since
  the start for timers, `UserDefaults` for `ios_save` and `ios_load`).
  Swift code of the app's own that calls more of them (the dates of
  files, the free space of the disk) needs a `PrivacyInfo.xcprivacy` of
  the app with those reasons (in Xcode: the target's Copy Bundle
  Resources).
- The export of encryption: an app that encrypts nothing itself (TLS of
  the system's requests is exempt) says so with `--plist`, a file with
  `ITSAppUsesNonExemptEncryption` `false` (as `examples/ios/gallery.plist`),
  and App Store Connect asks no more for each build. An app with
  `lib/tls.al`, `lib/secure.al` or `lib/quic.al` answers Apple's
  questions about its encryption instead.

## C on macOS

With `--object --libc` the program calls the C library instead of the
kernel, and `extern fn`/`export fn` are functions of C: `int64_t` for
`i64`, `double` for `f64`, `bool`, `const char *` for `string`, and a
pointer and an `int64_t` length for a slice. Link with `cc`.

<!-- check: libc -->
```alang
extern fn c_add(a: i64, b: i64) (r: i64)
extern fn c_greet(name: string)

export fn alang_sum(xs: [i64]) (r: i64) {
    mut r = 0
    for i in 0..xs.len {
        mut r = r + xs[i]
    }
}

fn main() (r: i64) {
    println(c_add(20, 22))
    c_greet("alang")
    mut r = 0
}
```

```c
#include <stdint.h>
#include <stdio.h>

int64_t alang_sum(const int64_t *xs, int64_t n);

int64_t c_add(int64_t a, int64_t b) { return a + b; }

void c_greet(const char *name)
{
    int64_t xs[] = {1, 2, 3, 4};
    printf("hello, %s; sum %lld\n", name, (long long) alang_sum(xs, 4));
    fflush(stdout);
}
```

```output
42
hello, alang; sum 10
```

```bash
parser prog.al prog.dfasm && dfvm-as prog.dfasm prog.o --object --libc
cc prog.o host.c -o prog && ./prog
```

- With a `main` in alang, the object file has the C `main`. Without one,
  it is a library: a C program with its own `main` calls the `export
  fn`s (`alang_sum` above).
- alang prints with `write` at once, C with `printf` into a buffer:
  `fflush(stdout)` in C before alang prints again, or the lines come out
  of order.
- A string from C is copied into the program; strings and slices the
  program gives C are lent for the call. C may call exported functions
  from any thread, one call at a time per thread.
- `--libc` is for macOS (and is what iOS uses). On Linux and FreeBSD the
  object files call the kernel; link them with `ld`, and call between C
  and alang through the `dfvm.NAME` symbols only if you follow the
  machine code's own calling convention (`dfvm/ASSEMBLY.md`, "The machine
  code").
