# Web, iOS and C

A program can run inside something else, its **host**: a web page, an iOS
app, or a C program. It calls functions of the host that it declares with
`extern fn`, and the host calls the program's `export fn`s.

<!-- check: web -->
```alang
extern fn set_title(text: string)                    // the host has it
extern fn measure(text: string, size: f64) (r: f64)

export fn on_resize(width: i64, height: i64) {       // the host calls it
    set_title(__str_cat("Width ", __str_fmt_int(width)))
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

- One thread: `__thread_spawn` fails, `__par_for` runs its parts one after
  the other, a scheduler runs its coroutines on that thread.
- No sockets, no `__syscall`, no vector builtins, no `kernel fn` (errors
  of the assembler where the program can reach them).
- Files are in memory (`MemoryFiles` of `alang.js`, or the option
  `files`); output goes to `print` of the options, or the console.
- Nothing may wait inside a call from the host: give the host a function
  to call later instead (`web_after`, `web_on`).
- A division by zero or a wrong address stops the program with an
  exception of WebAssembly.
- `__target_os()` is 3, `__target_cpu()` 2. `--strip` leaves out the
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
        web_set_text(g_label, __str_fmt_int(g_count))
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
| `web_fetch(url, f)`, then `web_answer()` in `f` | a request; `f` runs when the answer is there |

A handler that takes long holds up the page: cut long work into pieces
with `web_after` or `web_frame`. `examples/web/` (the game of Life) is a
whole app; `bash examples/web/build.sh OUT` builds it.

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
    js_log(__str_cat("items: ", __str_fmt_int(xs.len)))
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
the Swift package `ios/AlangKit` draws with SwiftUI. It is `lib/web.al`
for iOS:

<!-- check: ios -->
```alang
import "lib/ios.al"

let g_count: i64 = 0
let g_label: i64 = 0

fn main() (r: i64) {
    let col: i64 = ios_new("column")
    mut g_label = ios_new("title")
    ios_set_text(g_label, "0")
    let button: i64 = ios_new("button")
    ios_set_text(button, "Add one")
    ios_on(button, "tap", |v| {
        mut g_count = g_count + 1
        ios_set_text(g_label, __str_fmt_int(g_count))
    })
    ios_add(col, g_label)
    ios_add(col, button)
    ios_add(ios_root(), col)
    mut r = 0
}
```

The app around it, in Swift:

```swift
import SwiftUI
import AlangKit

@main
struct CounterApp: App {
    init() { Alang.start() }                      // runs main once
    var body: some Scene { WindowGroup { AlangScreen() } }
}
```

- In Xcode: add the package `ios/AlangKit`, add the object file to the
  app target (Link Binary With Libraries), and exclude x86_64 from the
  simulator's architectures (`EXCLUDED_ARCHS[sdk=iphonesimulator*] =
  x86_64`): the object file is arm64 only.
- Without Xcode's project files: `examples/ios/build.sh` compiles the
  program, links it with `swiftc`, the sources of AlangKit and the app's
  Swift file, signs the app and starts it in the booted simulator. Copy it
  for your app; `--device` builds for an iPhone with your signing identity.
- Views (`ios_new`): `column`, `row`, `text`, `title`, `button`,
  `slider`, `toggle`, `field`, `canvas`, `spacer`. Events (`ios_on`):
  `tap`, `change`, `touchdown`, `touchmove`, `touchup`. Also
  `ios_style(v, "color", "#204060")`, timers (`ios_after`, `ios_every`,
  `ios_frame`), `ios_pixels`, `ios_load`/`ios_save`, `ios_log`.
- More functions of Swift: declare them with `extern fn` in alang and
  write them in Swift with `@_cdecl("NAME")`.
- Handlers run on the main thread of the app, one at a time; long work
  goes in pieces or to threads.

The checks of this guide only assemble the iOS sample;
`bash selfhost/tests/run_ios_tests.sh` runs programs in the simulator.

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
