// lib/tests/lineedit_test.al: the line editor (lib/lineedit.al) and the
// terminal (lib/term.al), for lineedit_check.py.
//
//   lineedit_test --widths
//       the columns of every character, U+0000 to U+10FFFF, one digit each
//   lineedit_test --script COLS ROWS [WORD...]
//       the standard input is the keys of a person at a terminal of COLS
//       columns and ROWS rows; every read is one line of the output:
//       what read gave (0 end, 1 text, 2 stop), the byte of the cursor,
//       the text and what the terminal got, both as x and hexadecimal
//       digits.  The WORDs are completed by Tab.
//   lineedit_test --chat [--keep FILE]
//       a conversation with a program that says the text back: for a
//       terminal that is one (a pty) and for a pipe.  "/slow" writes
//       dots until Ctrl-C stops it ("/wait" the same with a watch of its
//       own, after the terminal gave whole lines again and one was
//       typed), "/quit" ends.

import "lib/lineedit.al"

fn put_hex(b: *Buf, t: [u8]) {
    for c in t {
        buf_hex(b, c, 2)
    }
}

fn out(b: *Buf) {
    let e: i64 = os_write_all(os_stdout(), buf_view(b))
    buf_clear(b)
}

fn number(s: string) (r: i64) {
    mut r = 0
    for c in str_bytes(s) {
        mut r = r * 10 + c - '0'
    }
}

fn widths() {
    let b = make(Buf)
    for c in 0..0x110000 {
        buf_byte(b, '0' + term_width(c))
        if b.len >= 65536 { out(b) }
    }
    out(b)
}

fn script(args: [string]) {
    let ed = LineEdit::scripted(number(args[2]), number(args[3]))
    for i in 4..args.len {
        ed.complete(args[i])
    }
    let piece: [u8] = make([u8], 65536)
    let n: i64 = os_read(os_stdin(), piece)
    while n > 0 {
        ed.feed(piece[0..n])
        mut n = os_read(os_stdin(), piece)
    }
    let b = make(Buf)
    let got: i64 = LINE_TEXT
    while got != LINE_END {
        mut got = ed.read("> ")
        buf_num(b, got)
        buf_byte(b, ' ')
        buf_num(b, ed.at)
        buf_str(b, " x")
        put_hex(b, ed.text())
        buf_str(b, " x")
        put_hex(b, buf_view(&ed.shown))
        buf_byte(b, '\n')
        buf_clear(&ed.shown)
        out(b)
    }
    ed.free()
}

fn chat(args: [string]) {
    let ed = LineEdit::new()
    ed.complete("/slow")
    ed.complete("/wait")
    ed.complete("/size")
    ed.complete("/quit")
    if args.len >= 4 && args[2] == "--keep" { ed.keep(args[3]) }
    let b = make(Buf)
    let stops: i64 = 0
    let go: bool = true
    while go {
        let got: i64 = ed.read_watch("> ")
        if got == LINE_END {
            mut go = false
            if !ed.on_terminal() { os_write_str(os_stdout(), "\n") }
        } else if got == LINE_STOP {
            if ed.dropped_nothing() {
                mut stops = stops + 1
                if stops == 2 { mut go = false } else { os_write_str(os_stdout(), "(again to end)\n") }
            }
        } else {
            mut stops = 0
            let t: [u8] = ed.text()
            if t.len == 5 && line_find(t, str_bytes("/quit")) == 0 {
                mut go = false
            } else if t.len == 5 && line_find(t, str_bytes("/size")) == 0 {
                let (cols, rows) = term_size()
                buf_str(b, "size ")
                buf_num(b, cols)
                buf_byte(b, ' ')
                buf_num(b, rows)
                buf_byte(b, '\n')
                out(b)
            } else if t.len == 5 && (line_find(t, str_bytes("/slow")) == 0 || line_find(t, str_bytes("/wait")) == 0) {
                // an answer that takes long: Ctrl-C stops it
                if t[1] == 'w' {
                    // whole lines until one was typed, then a watch
                    ed.unwatch()
                    os_write_str(os_stdout(), "whole lines\n")
                    let line: [u8] = make([u8], 64)
                    let n: i64 = term_read(line)
                    free(line)
                    ed.watch()
                }
                let k: i64 = 0
                while k < 200 && !ed.stopped() {
                    os_write_str(os_stdout(), ".")
                    ed.wait(-1, 0, 20)
                    mut k = k + 1
                }
                if k < 200 { os_write_str(os_stdout(), "\n(stopped)\n") } else { os_write_str(os_stdout(), "\n(done)\n") }
            } else {
                buf_str(b, "got ")
                put_hex(b, t)
                buf_byte(b, '\n')
                out(b)
            }
        }
    }
    ed.free()
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len >= 2 && args[1] == "--widths" {
        widths()
        mut r = 0
    } else if args.len >= 4 && args[1] == "--script" {
        script(args)
        mut r = 0
    } else if args.len >= 2 && args[1] == "--chat" {
        chat(args)
        mut r = 0
    } else {
        os_eprintln("usage: lineedit_test --widths | --script COLS ROWS [WORD...] | --chat [--keep FILE]")
    }
}
