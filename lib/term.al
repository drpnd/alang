// lib/term.al: the terminal of the program (macOS, Linux, FreeBSD; not on
// the web).
//
// A terminal gives a program whole lines: it shows what is typed, lets
// the person take a character back, and sends the line at Enter; Ctrl-C
// ends the program.  A program that reads keys itself (the line editor,
// lib/lineedit.al) asks for the keys as they are typed:
//
//   import "lib/term.al"
//
//   if term_on() {                       // a terminal, and one that knows
//       term_keys()                      // the control sequences
//       ...  os_read(os_stdin(), buf) gives every key at once, nothing
//       ...  is shown, and Ctrl-C is the byte 3
//       term_lines()                     // as it was: always, before the end
//   }                                    // (term_end() where the program
//                                        // ends at once, from any thread)
//
// term_on() is true when the standard input and the standard output are a
// terminal and TERM names one that understands control sequences (not
// "dumb", as in an editor's shell buffer).  term_keys() and term_lines()
// change the modes of the standard input; between them the output is as
// ever (a line feed still starts a new line).  A program that ends while
// the keys come one by one leaves the terminal that way (`stty sane`
// mends it), so it calls term_lines() on every way out.
//
//   let (cols, rows) = term_size()       // 80 and 24 when nobody knows
//   if term_ready(100) { ... }           // a key came within 100 ms
//   term_suspend()                       // Ctrl-Z: the shell has the
//                                        // terminal until `fg`
//   term_width(0x3042)                   // 2: the columns of a character
//
// term_width follows wcwidth: 0 for a mark that goes with the character
// before it, 2 for the wide characters of East Asia and most emoji, 1
// otherwise (lib/term_width.al, written by lib/tests/term_width.py).
// term_rune reads one character of UTF-8.
//
// Import it as import "lib/term.al" (it imports lib/os.al).

import "lib/target.al"
import "lib/os.al"
import "lib/term_width.al"

const TERM_LINES = 0        // whole lines, shown as they are typed (as the program found it)
const TERM_KEYS = 1         // every key at once, not shown; Ctrl-C, Ctrl-Z and Ctrl-\ are bytes

const TERM_MODES_SIZE = 128 // room for the modes of every system (72 bytes on macOS)

let g_term_known: bool = false      // term_on has looked
let g_term_is: bool = false         // what it found
let g_term_saved: i64 = 0           // the modes as they were before term_keys
let g_term_work: i64 = 0            // the modes of term_keys
let g_term_mode: i64 = 0            // TERM_LINES or TERM_KEYS
let g_term_none: [i64]              // the ranges of term_width: no column
let g_term_two: [i64]               //   two columns

// The number of a system call: on macOS, on Linux x86-64 and aarch64, on
// FreeBSD.
fn term_sys(mac: i64, x64: i64, a64: i64, bsd: i64) (r: i64) {
    mut r = mac
    if __target_os() == TARGET_LINUX {
        mut r = a64
        if __target_cpu() == TARGET_X86_64 { mut r = x64 }
    }
    if __target_os() == TARGET_FREEBSD { mut r = bsd }
}

// A value of macOS and FreeBSD, or the one of Linux.
fn term_bsd_or(bsd: i64, linux: i64) (r: i64) {
    mut r = bsd
    if __target_os() == TARGET_LINUX { mut r = linux }
}

// ioctl: the request what about the descriptor, with the memory at p.
fn term_ioctl(fd: i64, what: i64, p: i64) (r: i64) {
    mut r = __syscall(term_sys(54, 16, 29, 54), fd, what, p)
}

// The requests: the modes of a terminal into memory (TIOCGETA, TCGETS),
// from memory at once (TIOCSETA, TCSETS), and its size (TIOCGWINSZ).
fn term_req_get() (r: i64) {
    mut r = 0x40487413
    if __target_os() == TARGET_LINUX { mut r = 0x5401 }
    if __target_os() == TARGET_FREEBSD { mut r = 0x402c7413 }
}

fn term_req_set() (r: i64) {
    mut r = 0x80487414
    if __target_os() == TARGET_LINUX { mut r = 0x5402 }
    if __target_os() == TARGET_FREEBSD { mut r = 0x802c7414 }
}

fn term_req_size() (r: i64) {
    mut r = term_bsd_or(0x40087468, 0x5413)
}

// The modes (struct termios) are four words of flags and the control
// characters: the words have 8 bytes on macOS and 4 on Linux and FreeBSD;
// the characters start at byte 32 on macOS, 17 on Linux and 16 on FreeBSD.
const TERM_IN = 0           // the word of the input flags
const TERM_CONTROL = 2      // of the control flags
const TERM_LOCAL = 3        // of the local flags

fn term_flags(t: i64, which: i64) (v: i64) {
    if __target_os() == TARGET_MACOS {
        mut v = __mem_load(t + which * 8)
    } else {
        let p: i64 = t + which * 4
        mut v = __byte_load(p, 0) | (__byte_load(p, 1) << 8) | (__byte_load(p, 2) << 16) | (__byte_load(p, 3) << 24)
    }
}

fn term_flags_put(t: i64, which: i64, v: i64) {
    if __target_os() == TARGET_MACOS {
        __mem_store(t + which * 8, v)
    } else {
        let p: i64 = t + which * 4
        __byte_store(p, 0, v & 255)
        __byte_store(p, 1, (v >> 8) & 255)
        __byte_store(p, 2, (v >> 16) & 255)
        __byte_store(p, 3, (v >> 24) & 255)
    }
}

// The control character number bsd (macOS, FreeBSD) or linux is c.
fn term_char_put(t: i64, bsd: i64, linux: i64, c: i64) {
    let base: i64 = 32
    if __target_os() == TARGET_LINUX { mut base = 17 }
    if __target_os() == TARGET_FREEBSD { mut base = 16 }
    __byte_store(t, base + term_bsd_or(bsd, linux), c)
}

// true when the standard input and the standard output are a terminal
// that understands control sequences.  It looks once.
fn term_on() (r: bool) {
    if !g_term_known {
        mut g_term_known = true
        mut g_term_is = false
        if __target_os() <= TARGET_FREEBSD {
            mut g_term_saved = __malloc(TERM_MODES_SIZE)
            mut g_term_work = __malloc(TERM_MODES_SIZE)
            let i: i64 = 0
            while i < TERM_MODES_SIZE {
                __mem_store(g_term_saved + i, 0)
                __mem_store(g_term_work + i, 0)
                mut i = i + 8
            }
            let name: string = os_env("TERM")
            let known: bool = i64(name) != 0
            if known {
                mut known = __str_len(name) > 0 && name != "dumb"
            }
            if known {
                if term_ioctl(0, term_req_get(), g_term_saved) >= 0 {
                    mut g_term_is = term_ioctl(1, term_req_get(), g_term_work) >= 0
                }
            }
        }
    }
    mut r = g_term_is
}

// TERM_LINES or TERM_KEYS: what the last of term_keys and term_lines set.
fn term_mode() (r: i64) {
    mut r = g_term_mode
}

// Every key comes at once and is not shown; Ctrl-C, Ctrl-Z and Ctrl-\
// are bytes (3, 26, 28) and no signals, Enter is the byte 13.  The modes
// as they are now are kept for term_lines.  Nothing happens without a
// terminal (term_on).
fn term_keys() {
    if !term_on() || g_term_mode == TERM_KEYS { return }
    if term_ioctl(0, term_req_get(), g_term_saved) < 0 { return }
    let i: i64 = 0
    while i < TERM_MODES_SIZE {
        __mem_store(g_term_work + i, __mem_load(g_term_saved + i))
        mut i = i + 8
    }
    // input: no break as a signal, Enter is not made a line feed, no
    // parity check, all 8 bits, Ctrl-S and Ctrl-Q are keys
    // (BRKINT, ICRNL, INPCK, ISTRIP, IXON)
    let off: i64 = 0x2 | 0x100 | 0x10 | 0x20 | term_bsd_or(0x200, 0x400)
    term_flags_put(g_term_work, TERM_IN, term_flags(g_term_work, TERM_IN) & !off)
    // characters of 8 bits (CS8)
    term_flags_put(g_term_work, TERM_CONTROL, term_flags(g_term_work, TERM_CONTROL) | term_bsd_or(0x300, 0x30))
    // local: nothing is shown, no lines, no signals, no other keys of
    // the terminal's own (ECHO, ECHONL, ICANON, ISIG, IEXTEN)
    mut off = 0x8 | term_bsd_or(0x10, 0x40) | term_bsd_or(0x100, 0x2) | term_bsd_or(0x80, 0x1) | term_bsd_or(0x400, 0x8000)
    term_flags_put(g_term_work, TERM_LOCAL, term_flags(g_term_work, TERM_LOCAL) & !off)
    // a read waits for one byte, and for no time (VMIN, VTIME)
    term_char_put(g_term_work, 16, 6, 1)
    term_char_put(g_term_work, 17, 5, 0)
    if term_ioctl(0, term_req_set(), g_term_work) >= 0 {
        mut g_term_mode = TERM_KEYS
    }
}

// The modes that term_keys found: whole lines again.
fn term_lines() {
    if g_term_mode == TERM_KEYS {
        let e: i64 = term_ioctl(0, term_req_set(), g_term_saved)
        mut g_term_mode = TERM_LINES
    }
}

// For the end of the program from any place, also from a thread that is
// not the one that reads the keys: whole lines again, as term_lines
// gives them, without a note of it (it changes no global, so a thread
// that ends the program shares none with the others for it).
fn term_end() {
    if g_term_mode == TERM_KEYS {
        let e: i64 = term_ioctl(0, term_req_set(), g_term_saved)
    }
}

// The columns and the rows of the terminal; 80 and 24 when it does not
// say.
fn term_size() (cols: i64, rows: i64) {
    mut cols = 80
    mut rows = 24
    if term_on() {
        let p: i64 = __alloca(16)
        __mem_store(p, 0)
        if term_ioctl(1, term_req_size(), p) >= 0 {
            let r: i64 = __byte_load(p, 0) | (__byte_load(p, 1) << 8)
            let c: i64 = __byte_load(p, 2) | (__byte_load(p, 3) << 8)
            if c > 0 { mut cols = c }
            if r > 0 { mut rows = r }
        }
    }
    return
}

// true when the standard input has something to read, or gets it within
// ms milliseconds (0: it does not wait).
fn term_ready(ms: i64) (r: bool) {
    let p: i64 = __alloca(16)
    __mem_store(p, 1 << 32)             // the descriptor 0, to read
    mut r = __poll(p, 1, ms) > 0
}

// Waits until the standard input has something to read, the descriptor
// fd is ready (events: 1 to read, 4 to write; fd -1: none), or ms
// milliseconds have passed: true when the standard input has something.
fn term_wait(fd: i64, events: i64, ms: i64) (r: bool) {
    let p: i64 = __alloca(16)
    __mem_store(p, 1 << 32)
    let n: i64 = 1
    if fd >= 0 {
        __mem_store(p + 8, (fd & 4294967295) | (events << 32))
        mut n = 2
    }
    let k: i64 = __poll(p, n, ms)
    mut r = k > 0 && (__byte_load(p, 6) | __byte_load(p, 7)) != 0
}

// What was typed, into buf: how many bytes (it waits for the first one
// with term_keys, for a line without), 0 or less when the terminal is
// gone.  A signal that interrupts the read does not end it.
fn term_read(buf: [u8]) (n: i64) {
    mut n = __os_read(0, buf.ptr, buf.len)
    while n == -4 {
        mut n = __os_read(0, buf.ptr, buf.len)
    }
}

// Ctrl-Z: the terminal goes back to whole lines, and the program and
// those it runs with stop as the terminal's own Ctrl-Z stops them (the
// signal SIGTSTP for the group of the program); the shell has the
// terminal then.  When the shell goes on with the program (`fg`), the
// mode is the one from before.
fn term_suspend() {
    let was: i64 = g_term_mode
    term_lines()
    let e: i64 = __syscall(term_sys(37, 62, 129, 37), 0, term_bsd_or(18, 20), 1)
    if was == TERM_KEYS { term_keys() }
}

// === Characters ===

// The character of UTF-8 at s[i]: its code and how many bytes it has.
// A byte that starts none is the code 0xFFFD in one byte.
fn term_rune(s: [u8], i: i64) (c: i64, n: i64) {
    mut c = s[i]
    mut n = 1
    if c < 128 { return }
    let more: i64 = 0
    if c >= 0xC2 && c < 0xE0 {
        mut more = 1
        mut c = c & 31
    } else if c >= 0xE0 && c < 0xF0 {
        mut more = 2
        mut c = c & 15
    } else if c >= 0xF0 && c < 0xF5 {
        mut more = 3
        mut c = c & 7
    }
    if more == 0 || i + more >= s.len {
        mut c = 0xFFFD
        return
    }
    for k in 1..=more {
        if (s[i + k] & 0xC0) != 0x80 {
            mut c = 0xFFFD
            mut n = 1
            return
        }
        mut c = (c << 6) | (s[i + k] & 63)
    }
    mut n = more + 1
    return
}

// The numbers of the text s (for every range: how far it starts behind
// the end of the one before, and its length) as ranges into t from n on,
// first and behind the last: the next n.  (lib/term_width.al)
fn term_ranges(t: [i64], n: i64, s: string) (r: i64) {
    let v: [u8] = view([u8], s, __str_len(s))
    let last: i64 = 0
    if n > 0 { mut last = t[n - 1] }
    mut r = n
    let x: i64 = 0
    let have: bool = false
    for i in 0..=v.len {
        let c: i64 = ' '
        if i < v.len { mut c = v[i] }
        if c >= '0' && c <= '9' {
            mut x = x * 10 + c - '0'
            mut have = true
        } else if have {
            if r % 2 == 0 {
                mut t[r] = last + x
            } else {
                mut t[r] = t[r - 1] + x
                mut last = t[r]
            }
            mut r = r + 1
            mut x = 0
            mut have = false
        }
    }
}

// true when c is in one of the ranges of t.
fn term_in(t: [i64], c: i64) (r: bool) {
    let lo: i64 = 0
    let hi: i64 = t.len / 2
    while lo < hi {
        let mid: i64 = (lo + hi) / 2
        if c >= t[mid * 2 + 1] {
            mut lo = mid + 1
        } else {
            mut hi = mid
        }
    }
    mut r = lo < t.len / 2 && c >= t[lo * 2]
}

// The columns that the character with the code c takes on a terminal:
// 0 for a mark that goes with the character before it (and for a control
// character, which is not shown), 2 for a wide one, else 1.
fn term_width(c: i64) (w: i64) {
    mut w = 1
    if c < 32 || (c >= 127 && c < 160) {
        mut w = 0
        return
    }
    if c < 768 { return }
    if g_term_none.len == 0 {
        mut g_term_none = make([i64], TERM_WIDTH_NONE * 2)
        mut g_term_two = make([i64], TERM_WIDTH_TWO * 2)
        let a: i64 = term_width_none(g_term_none)
        let b: i64 = term_width_two(g_term_two)
    }
    if term_in(g_term_none, c) {
        mut w = 0
    } else if term_in(g_term_two, c) {
        mut w = 2
    }
}

// The columns of a text on one line.  Control sequences in it (Esc [ ...
// and a letter: a color) take none.
fn term_text_width(s: [u8]) (w: i64) {
    mut w = 0
    let i: i64 = 0
    while i < s.len {
        if s[i] == 27 && i + 1 < s.len && s[i + 1] == '[' {
            mut i = i + 2
            while i < s.len && (s[i] < 0x40 || s[i] > 0x7E) {
                mut i = i + 1
            }
            mut i = i + 1
        } else {
            let (c, n) = term_rune(s, i)
            mut w = w + term_width(c)
            mut i = i + n
        }
    }
}
