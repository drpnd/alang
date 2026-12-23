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
libraries for the page and the screen do this for you.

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

`index.html` next to `app.wasm`, `alang.js` and `page.js` (copied from
`$ALANG_HOME/web/`):

```html
<!DOCTYPE html>
<html lang="en">
<head><meta charset="utf-8"><title>Counter</title></head>
<body>
<script type="module">
  import { start } from "./page.js";
  start("app.wasm").catch((e) => { document.body.textContent = "The program did not start: " + e.message; });
</script>
</body>
</html>
```

```bash
parser counter.al counter.dfasm && dfvm-as counter.dfasm site/app.wasm --exec --target=web
cp "$ALANG_HOME"/web/alang.js "$ALANG_HOME"/web/page.js site/
python3 -m http.server -d site 8000      # then open http://localhost:8000
```

A page must come from a web server (`file://` cannot load modules).
Checked for this guide in a browser: three clicks show 3.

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
found), and `--local` ([requests](#requests-and-websocket)).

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
- `examples/ios/build.sh` builds the examples `life.al`, `gallery.al`
  and `notes.al` (`--app gallery`, `--app notes`) these ways: in the simulator, with `--xcode`, and on
  the connected device with `--device` (`IOS_TEAM`, `IOS_BUNDLE_ID`).

### Views, events and screens

| `ios_new(kind)` | what it is |
|---|---|
| `column`, `row`, `scroll` | views below each other or side by side; a column that scrolls |
| `list`, `section` | a list of rows as in Settings; a group of rows with its text as heading |
| `text`, `title`, `image` | a line of text, a large one, a symbol of SF Symbols (`"star.fill"`) |
| `button` | a button |
| `field`, `secure`, `editor` | a line to write in, a password, several lines |
| `toggle`, `slider`, `stepper`, `picker`, `progress` | a value: 0 or 1, a range, - and +, a choice (`ios_set_options`), a bar or a spinner |
| `canvas` | a picture (below) |
| `divider`, `spacer` | a line; room that pushes views apart |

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
  `title`, `headline`, `body`, `caption`, `mono`, ...), `padding`,
  `corner`, `width`, `height`, `align`, `spacing`, `picker`
  (`segmented`, `wheel`, ...), `list` (`plain`, `grouped`), and `scheme`
  (`dark`, `light`) of `ios_root()`. The root has a padding of 16.
- Also timers (`ios_after`, `ios_every`, `ios_frame`, `ios_stop`),
  `ios_load`/`ios_save` (text the app keeps), `ios_log`, and
  `ios_resolve(name)`: the addresses of a DNS name from the system's
  resolver, one line of text each, for an app (which has no
  `/etc/resolv.conf` for `lib/dns.al`).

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
  goes in pieces or to threads.

The checks of this guide only assemble the iOS sample;
`bash selfhost/tests/run_ios_tests.sh` builds the examples and the Xcode
project, and runs the test of `lib/ios.al` (`lib/tests/ios_test.al`) and
programs in the simulator.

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
