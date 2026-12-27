// lib/lineedit.al: read a line from the terminal with the keys that the
// shells have: the arrows, Home and End, the keys of Emacs (Ctrl-A,
// Ctrl-E, Ctrl-K, Ctrl-W, Ctrl-Y, ...), the lines typed before (Up, Down,
// Ctrl-R), and a text of several lines.
//
//   import "lib/lineedit.al"
//
//   let ed = LineEdit::new()
//   let go: bool = true
//   while go {
//       let got: i64 = ed.read("> ")
//       if got == LINE_END {              // Ctrl-D, or the end of the input
//           mut go = false
//       } else if got == LINE_TEXT {      // Enter: the text is ed.text()
//           os_write(os_stdout(), ed.text())
//           os_write_str(os_stdout(), "\n")
//       }                                 // LINE_STOP: Ctrl-C, the line is dropped
//   }
//   ed.free()
//
// ed.text() is the line without its end, as UTF-8, good until the next
// read.  It may have several lines (line feeds in it).
//
// The keys, on a terminal (term_on of lib/term.al):
//
//   Left, Right, Ctrl-B, Ctrl-F           one character
//   Alt-Left, Alt-Right, Ctrl-Left, Ctrl-Right, Alt-B, Alt-F    one word
//   Home, End, Ctrl-A, Ctrl-E             the start and the end of the line
//   Alt-<, Alt->, Ctrl-Home, Ctrl-End     the start and the end of the text
//   Up, Down, Ctrl-P, Ctrl-N              a row up or down in a text of
//                                         several; from the first and the
//                                         last row, the lines read before
//   Ctrl-R                                look for a line read before that
//                                         holds what is typed next (Ctrl-R
//                                         again: an older one; Enter takes
//                                         it; Ctrl-G or Esc gives it up)
//   Backspace, Ctrl-H; Delete, Ctrl-D     the character before the
//                                         cursor; the one under it
//   Ctrl-K, Ctrl-U                        the rest of the line; its start
//   Ctrl-W, Alt-Backspace; Alt-D          the word before; the word after
//   Ctrl-Y                                what the last of these took away
//   Ctrl-T                                the two characters change places
//   Ctrl-_, Ctrl-X Ctrl-U                 the last change is undone
//   Tab                                   the rest of a word that starts
//                                         the line, of those given with
//                                         ed.complete (twice: all of them)
//   Ctrl-L                                an empty screen
//   Enter                                 the text is read
//   Alt-Enter, Ctrl-J, Shift-Enter where the terminal tells it apart,
//   and Enter behind a \ at the end       a new line in the text (the \
//                                         goes; a text that ends with
//                                         one takes a blank behind it)
//   Ctrl-C                                the line is dropped: LINE_STOP
//   Ctrl-D in an empty line               LINE_END
//   Ctrl-Z                                the shell, until `fg`
//
// A text that is pasted keeps its lines (the terminal marks it: bracketed
// paste).  A text that starts with """ goes on over lines until a line
// ends with """, also when Enter is pressed and also without a terminal;
// the marks are not part of the text:
//
//   > """
//     def f():
//         return 1
//     Why is this slow?"""
//
// Without a terminal (the input is a file or a pipe, the output is, or
// TERM is "dumb") read writes the prompt and takes the next line as it
// is, and at the end of the input it gives what is left as a last line.
//
// The prompt starts a row: what the program wrote before a read ends
// with a line feed (the editor clears the row it starts in).
//
// The lines read are kept for Up, Down and Ctrl-R (the last 1000);
// ed.keep(path) reads them from a file and adds every new one to it (one
// line each, a line feed as \n, a backslash as \\; only its owner may
// read the file).
//
// While the program writes an answer, it can let the person stop it:
//
//   let got: i64 = ed.read_watch("> ")    // as read; with a text, Ctrl-C
//                                         // is a key from here on
//   while more && !ed.stopped() { ... }   // true once Ctrl-C was typed
//   ...                                   // the next read_watch, or
//   ed.unwatch()                          // the terminal as it was
//
// Between a text and the next read the terminal stays with the editor, so
// that no Ctrl-C falls between the two and ends the program.  What is
// typed meanwhile is not shown, and the next read starts with it.  The
// program still writes as ever.  It calls ed.unwatch() before it ends, or
// before something else reads the terminal (ed.free() does it too);
// ed.watch() starts a watch that no read began.  ed.wait(fd, events, ms)
// waits for a key, for the descriptor (1 to read, 4 to write), or for the
// time.  Without a terminal these do nothing, and Ctrl-C ends the program
// as ever.
//
// Import it as import "lib/lineedit.al" (it imports lib/term.al, buf.al,
// vec.al, str.al and os.al).  One LineEdit for a terminal.

import "lib/term.al"
import "lib/buf.al"
import "lib/vec.al"
import "lib/str.al"
import "lib/os.al"

// What read gives.
const LINE_END = 0          // the input has ended (Ctrl-D in an empty line)
const LINE_TEXT = 1         // a text: ed.text()
const LINE_STOP = 2         // Ctrl-C: the line was dropped

const LINE_HISTORY = 1000   // so many lines are kept
const LINE_UNDO = 200       // so many changes can be undone
const LINE_ESC_MS = 100     // an Esc that nothing follows for so long is the key Esc

// The keys.  A key is the code of a character, a control character (1 to
// 31, 127), or one of the LK_ numbers behind them.
const LK_CTRL_A = 1
const LK_CTRL_B = 2
const LK_CTRL_C = 3
const LK_CTRL_D = 4
const LK_CTRL_E = 5
const LK_CTRL_F = 6
const LK_CTRL_G = 7
const LK_CTRL_H = 8         // also Backspace on some terminals
const LK_TAB = 9
const LK_CTRL_J = 10        // a line feed
const LK_CTRL_K = 11
const LK_CTRL_L = 12
const LK_ENTER = 13
const LK_CTRL_N = 14
const LK_CTRL_P = 16
const LK_CTRL_R = 18
const LK_CTRL_T = 20
const LK_CTRL_U = 21
const LK_CTRL_V = 22
const LK_CTRL_W = 23
const LK_CTRL_X = 24
const LK_CTRL_Y = 25
const LK_CTRL_Z = 26
const LK_ESCAPE = 27        // the byte that starts the sequences of the other keys
const LK_CTRL_BACKSLASH = 28
const LK_CTRL_UNDERSCORE = 31
const LK_BACKSPACE = 127

const LK_NONE = 0x200000    // a sequence that means nothing here
const LK_END = 0x200001     // the terminal gives no more
const LK_UP = 0x200002
const LK_DOWN = 0x200003
const LK_LEFT = 0x200004
const LK_RIGHT = 0x200005
const LK_HOME = 0x200006
const LK_TO_END = 0x200007
const LK_DELETE = 0x200008
const LK_WORD_LEFT = 0x200009
const LK_WORD_RIGHT = 0x20000A
const LK_CUT_WORD = 0x20000B    // Alt-D: the word after the cursor
const LK_RUB_WORD = 0x20000C    // Alt-Backspace: the word before it
const LK_NEWLINE = 0x20000D     // Alt-Enter, Shift-Enter
const LK_TOP = 0x20000E
const LK_BOTTOM = 0x20000F
const LK_PASTE = 0x200010       // a pasted text follows
const LK_ESC = 0x200011

// What the key before did, for the keys that go on with it.
const LINE_DID_OTHER = 0
const LINE_DID_TYPE = 1     // a character: the next one is the same change
const LINE_DID_CUT = 2      // Ctrl-K and the like: the next one adds to what Ctrl-Y gives
const LINE_DID_ROW = 3      // Up, Down: the next one keeps the column
const LINE_DID_TAB = 4      // Tab: the next one lists the words

// The rows of the text on the screen: three numbers each in rows, the
// byte where the row starts, the one behind its end, and what starts it.
const LINE_ROW_FIRST = 0    // the prompt
const LINE_ROW_MORE = 1     // a line after the first: the prompt of those
const LINE_ROW_WRAP = 2     // the rest of a line that is wider than the screen

struct LineEdit {
    tty: bool,              // the keys are read one by one; else whole lines
    line: Buf,              // the text
    at: i64,                // the cursor: a byte of the text
    inq: Buf,               // what was typed and not looked at yet (without a terminal: read)
    inq_at: i64,            //   how far it is looked at
    eof: bool,              // the input has ended
    piece: [u8],            // room for one read
    out: Buf,               // what the terminal gets with the next write
    prompt: Buf,            // the prompt of this read
    more: Buf,              // what starts the lines after the first
    more_set: bool,         //   the program chose it (set_more)
    cols: i64,              // the columns of the terminal at the last drawing
    shown_at: i64,          // the row of the cursor below the first row drawn
    top: i64,               // the first row drawn (of a text higher than the screen)
    col: i64,               // the column of the cursor
    cur_row: i64,           // its row
    rows: *Vec<i64>,        // the rows of the text (LINE_ROW_...)
    goal: i64,              // the column that Up and Down keep
    hist: *Vec<string>,     // the lines read before, the oldest first
    hist_at: i64,           // the one that is shown; hist.len(): the new line
    stash: Buf,             // the new line while an old one is shown
    path: string,           // the file of the lines (keep), 0: none
    cut: Buf,               // what Ctrl-K and the like took last
    undo_text: *Vec<string>,    // the texts before the last changes
    undo_at: *Vec<i64>,     //   and their cursors
    did: i64,               // what this key does (LINE_DID_...)
    prev: i64,              // what the key before did
    searching: bool,        // Ctrl-R: the keys go to the search
    query: Buf,             //   what is looked for
    s_at: i64,              //   the line that was found
    s_fail: bool,           //   no older line holds it
    s_text: Buf,            //   the text, the cursor and the line shown before the search
    s_cur: i64,
    s_hist: i64,
    sp: Buf,                //   its prompt
    words: *Vec<string>,    // the words that Tab completes
    watching: bool,         // between watch and unwatch
    then_watch: bool,       // read_watch: a text starts the watch
    stop: bool,             //   Ctrl-C came
    was_empty: bool,        // the line was empty when Ctrl-C dropped it
    tmp: Buf,               // room for a piece of text
    tmp2: Buf,
    script: bool,           // for tests: the keys are those of feed, the screen is shown
    script_rows: i64,
    shown: Buf              // what the terminal would have got
}

// The keys of the editor in a few lines on the descriptor fd, for the
// /help of a program.
fn line_help(fd: i64) {
    os_write_str(fd, "Enter sends the text.  A new line in it: Alt-Enter, Ctrl-J, or a \\ at the end\n")
    os_write_str(fd, "of the line; a pasted text keeps its lines; a text that starts with \"\"\" goes\n")
    os_write_str(fd, "on until a line ends with \"\"\".\n")
    os_write_str(fd, "Ctrl-C drops the line, or stops the answer.  Up, Down: the lines before;\n")
    os_write_str(fd, "Ctrl-R looks for one.  Left, Right, Home, End, Ctrl-A, Ctrl-E, Alt-B, Alt-F\n")
    os_write_str(fd, "move; Ctrl-W, Ctrl-U, Ctrl-K, Alt-D take away, Ctrl-Y gives back, Ctrl-_\n")
    os_write_str(fd, "undoes; Tab ends a command; Ctrl-L clears the screen; Ctrl-D ends.\n")
}

// true for a byte of a word: a letter, a digit, _ and every byte of a
// character beyond ASCII.
fn line_word(c: i64) (r: bool) {
    mut r = c >= 128 || c == '_' || (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
}

// true for a blank, a tab, a line feed and a carriage return.
fn line_space(c: i64) (r: bool) {
    mut r = c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

// The character c as UTF-8 at the end of b.
fn line_put_rune(b: *Buf, c: i64) {
    if c < 0x80 {
        buf_byte(b, c)
    } else if c < 0x800 {
        buf_byte(b, 0xC0 | (c >> 6))
        buf_byte(b, 0x80 | (c & 63))
    } else if c < 0x10000 {
        buf_byte(b, 0xE0 | (c >> 12))
        buf_byte(b, 0x80 | ((c >> 6) & 63))
        buf_byte(b, 0x80 | (c & 63))
    } else {
        buf_byte(b, 0xF0 | (c >> 18))
        buf_byte(b, 0x80 | ((c >> 12) & 63))
        buf_byte(b, 0x80 | ((c >> 6) & 63))
        buf_byte(b, 0x80 | (c & 63))
    }
}

// The text t at the end of b as a line editor keeps it: a line feed for
// every line end (CR LF, CR), and no other control character but the tab.
fn line_clean(b: *Buf, t: [u8]) {
    let i: i64 = 0
    while i < t.len {
        let c: i64 = t[i]
        if c == '\r' {
            buf_byte(b, '\n')
            if i + 1 < t.len && t[i + 1] == '\n' { mut i = i + 1 }
        } else if c == '\n' || c == '\t' || (c >= 32 && c != 127) {
            buf_byte(b, c)
        }
        mut i = i + 1
    }
}

// Where the text q starts in t: the first place, or -1.
fn line_find(t: [u8], q: [u8]) (r: i64) {
    mut r = -1
    let i: i64 = 0
    while r < 0 && i + q.len <= t.len {
        let k: i64 = 0
        while k < q.len && t[i + k] == q[k] {
            mut k = k + 1
        }
        if k == q.len { mut r = i }
        mut i = i + 1
    }
}

// A text between """ marks: 0 when t does not start with """ (after
// blanks), 1 when it does and no """ ends it yet, 2 when one does.
fn line_block(t: [u8]) (r: i64) {
    mut r = 0
    let a: i64 = 0
    while a < t.len && line_space(t[a]) {
        mut a = a + 1
    }
    let b: i64 = t.len
    while b > a && line_space(t[b - 1]) {
        mut b = b - 1
    }
    if b - a >= 3 && t[a] == '"' && t[a + 1] == '"' && t[a + 2] == '"' {
        mut r = 1
        if b - a >= 6 && t[b - 1] == '"' && t[b - 2] == '"' && t[b - 3] == '"' { mut r = 2 }
    }
}

// The text between the marks of a block that line_block calls 2, without
// the line end behind the first mark and the one before the last.
fn line_unblock(t: [u8]) (r: [u8]) {
    let a: i64 = 0
    while a < t.len && line_space(t[a]) {
        mut a = a + 1
    }
    let b: i64 = t.len
    while b > a && line_space(t[b - 1]) {
        mut b = b - 1
    }
    mut a = a + 3
    mut b = b - 3
    if a < b && t[a] == '\r' { mut a = a + 1 }
    if a < b && t[a] == '\n' { mut a = a + 1 }
    if a < b && t[b - 1] == '\n' { mut b = b - 1 }
    if a < b && t[b - 1] == '\r' { mut b = b - 1 }
    mut r = t[a..b]
}

// The character at t[i] when the cursor is in column col of cols: its
// bytes and its columns.  A tab goes to the next column that 8 divides.
fn line_cell(t: [u8], i: i64, col: i64, cols: i64) (n: i64, w: i64) {
    mut n = 1
    mut w = 0
    if t[i] == '\t' {
        mut w = 8 - col % 8
        if col < cols && col + w > cols { mut w = cols - col }
        return
    }
    let (c, k) = term_rune(t, i)
    mut n = k
    mut w = term_width(c)
    return
}

impl LineEdit {
    // An editor for the standard input and output: with the keys when
    // they are a terminal (term_on), else for whole lines.
    fn new() (r: *LineEdit) {
        mut r = make(LineEdit)
        mut r.tty = term_on()
        mut r.piece = make([u8], 4096)
        let rows: *Vec<i64> = Vec::new()
        mut r.rows = rows
        let hist: *Vec<string> = Vec::new()
        mut r.hist = hist
        let ut: *Vec<string> = Vec::new()
        mut r.undo_text = ut
        let ua: *Vec<i64> = Vec::new()
        mut r.undo_at = ua
        let words: *Vec<string> = Vec::new()
        mut r.words = words
        mut r.goal = -1
        mut r.cols = 80
    }

    // For tests: an editor with the keys, whose keys are the bytes given
    // with feed and whose terminal has cols columns and rows rows; what
    // the terminal would get is in ed.shown.
    fn scripted(cols: i64, rows: i64) (r: *LineEdit) {
        mut r = LineEdit::new()
        mut r.tty = true
        mut r.script = true
        mut r.cols = cols
        mut r.script_rows = rows
    }

    // More keys for a scripted editor.
    fn feed(self: *LineEdit, keys: [u8]) {
        if self.inq_at >= self.inq.len {
            buf_clear(&self.inq)
            mut self.inq_at = 0
        }
        buf_add(&self.inq, keys)
    }

    fn free(self: *LineEdit) {
        self.unwatch()
        buf_free(&self.line)
        buf_free(&self.inq)
        buf_free(&self.out)
        buf_free(&self.prompt)
        buf_free(&self.more)
        buf_free(&self.stash)
        buf_free(&self.cut)
        buf_free(&self.query)
        buf_free(&self.s_text)
        buf_free(&self.sp)
        buf_free(&self.tmp)
        buf_free(&self.tmp2)
        buf_free(&self.shown)
        for s in self.hist.items() { str_free(s) }
        self.hist.free()
        for s in self.undo_text.items() { str_free(s) }
        self.undo_text.free()
        self.undo_at.free()
        for s in self.words.items() { str_free(s) }
        self.words.free()
        self.rows.free()
        if i64(self.path) != 0 { str_free(self.path) }
        free(self.piece)
        free(self)
    }

    // true when the keys are read one by one: the standard input and
    // output are a terminal.
    fn on_terminal(self: *LineEdit) (r: bool) {
        mut r = self.tty
    }

    // The text that read gave, good until the next read.
    fn text(self: *LineEdit) (r: [u8]) {
        mut r = buf_view(&self.line)
    }

    // true when the line that Ctrl-C dropped (LINE_STOP) was empty.
    fn dropped_nothing(self: *LineEdit) (r: bool) {
        mut r = self.was_empty
    }

    // A word that Tab completes at the start of a line ("/help").
    fn complete(self: *LineEdit, word: string) {
        self.words.push(str_from(str_bytes(word)))
    }

    // What starts the lines after the first of a text (without it: blanks
    // as wide as the prompt).
    fn set_more(self: *LineEdit, s: string) {
        buf_clear(&self.more)
        buf_str(&self.more, s)
        mut self.more_set = true
    }

    // === The lines read before ===

    // The text t joins the lines for Up, Down and Ctrl-R (read does it
    // for every text it gives), unless it is empty or the last one again.
    fn add(self: *LineEdit, t: [u8]) {
        let blank: bool = true
        for c in t {
            if !line_space(c) { mut blank = false }
        }
        if blank { return }
        let n: i64 = self.hist.len()
        if n > 0 {
            let last: [u8] = str_bytes(self.hist.get(n - 1))
            if last.len == t.len && line_find(last, t) == 0 { return }
        }
        self.hist.push(str_from(t))
        if self.hist.len() > LINE_HISTORY {
            str_free(self.hist.remove(0))
        }
        if i64(self.path) != 0 {
            buf_clear(&self.tmp2)
            self.file_line(&self.tmp2, t)
            let fd: i64 = __os_open(self.path, 1)
            if fd < 0 { mut fd = __os_create_new(self.path, 384) }
            if fd >= 0 {
                let e: i64 = __os_seek(fd, 0, 2)
                mut e = os_write_all(fd, buf_view(&self.tmp2))
                mut e = __os_close(fd)
            }
        }
    }

    // The text t as a line of the file: \n for a line feed, \\ for a
    // backslash.
    fn file_line(self: *LineEdit, b: *Buf, t: [u8]) {
        for c in t {
            if c == '\n' {
                buf_str(b, "\\n")
            } else if c == '\\' {
                buf_str(b, "\\\\")
            } else {
                buf_byte(b, c)
            }
        }
        buf_byte(b, '\n')
    }

    // The lines of the file at path join the lines read before, and every
    // text read from now on is added to it.  A file that is not there is
    // made with the first text (0600: only its owner reads it); one with
    // more than 1000 lines keeps the last 1000.
    fn keep(self: *LineEdit, path: string) {
        if i64(self.path) != 0 { str_free(self.path) }
        mut self.path = 0
        let bytes: [u8] = os_read_file(path)
        let lines: i64 = 0
        let i: i64 = 0
        while i < bytes.len {
            // one line, with its \n and \\ read back
            buf_clear(&self.tmp)
            while i < bytes.len && bytes[i] != '\n' {
                let c: i64 = bytes[i]
                if c == '\\' && i + 1 < bytes.len && bytes[i + 1] == 'n' {
                    mut c = '\n'
                    mut i = i + 1
                } else if c == '\\' && i + 1 < bytes.len && bytes[i + 1] == '\\' {
                    mut i = i + 1
                }
                buf_byte(&self.tmp, c)
                mut i = i + 1
            }
            mut i = i + 1
            buf_clear(&self.tmp2)
            line_clean(&self.tmp2, buf_view(&self.tmp))
            if self.tmp2.len > 0 {
                self.add(buf_view(&self.tmp2))
                mut lines = lines + 1
            }
        }
        if bytes.len > 0 { free(bytes) }
        mut self.path = str_from(str_bytes(path))
        if lines > LINE_HISTORY {
            // the file again, with the lines that are kept
            buf_clear(&self.tmp2)
            for s in self.hist.items() {
                self.file_line(&self.tmp2, str_bytes(s))
            }
            let fd: i64 = __os_create(path, 384)
            if fd >= 0 {
                let e: i64 = os_write_all(fd, buf_view(&self.tmp2))
                mut e = __os_close(fd)
            }
        }
    }

    // === Reading without the keys ===

    // The next line of the input at the end of b, without its line end:
    // false at the end of the input when nothing was left.
    fn plain_line(self: *LineEdit, b: *Buf) (r: bool) {
        mut r = false
        let go: bool = true
        while go {
            let t: [u8] = buf_view(&self.inq)
            let e: i64 = self.inq_at
            while e < t.len && t[e] != '\n' {
                mut e = e + 1
            }
            if e < t.len {
                buf_add(b, t[self.inq_at..e])
                mut self.inq_at = e + 1
                mut r = true
                mut go = false
            } else if self.eof {
                if self.inq_at < t.len {
                    buf_add(b, t[self.inq_at..t.len])
                    mut self.inq_at = t.len
                    mut r = true
                }
                mut go = false
            } else {
                // more of the input; what is left of the line moves to
                // the front
                buf_drop(&self.inq, self.inq_at)
                mut self.inq_at = 0
                let n: i64 = term_read(self.piece)
                if n <= 0 {
                    mut self.eof = true
                } else {
                    buf_add(&self.inq, self.piece[0..n])
                }
            }
        }
    }

    // A line of the input as it is; a text that starts with """ takes
    // lines until one ends with """ (or the input ends).
    fn read_plain(self: *LineEdit, prompt: string) (r: i64) {
        mut r = LINE_END
        let e: i64 = os_write_str(os_stdout(), prompt)
        if !self.plain_line(&self.line) { return }
        mut r = LINE_TEXT
        let more: bool = true
        while more && line_block(buf_view(&self.line)) == 1 {
            buf_clear(&self.tmp)
            mut more = self.plain_line(&self.tmp)
            if more {
                buf_byte(&self.line, '\n')
                buf_add(&self.line, buf_view(&self.tmp))
            }
        }
        self.unblock()
    }

    // A text between """ marks loses them.
    fn unblock(self: *LineEdit) {
        if line_block(buf_view(&self.line)) == 2 {
            buf_clear(&self.tmp)
            buf_add(&self.tmp, line_unblock(buf_view(&self.line)))
            buf_clear(&self.line)
            buf_add(&self.line, buf_view(&self.tmp))
        }
    }

    // === The keys ===

    // What is drawn goes to the terminal.
    fn flush(self: *LineEdit) {
        if self.out.len > 0 {
            if self.script {
                buf_add(&self.shown, buf_view(&self.out))
            } else {
                let e: i64 = os_write_all(os_stdout(), buf_view(&self.out))
            }
            buf_clear(&self.out)
        }
    }

    // The next byte that was typed (it waits for one): -1 when the
    // terminal gives no more.
    fn byte(self: *LineEdit) (c: i64) {
        mut c = -1
        if self.inq_at >= self.inq.len {
            buf_clear(&self.inq)
            mut self.inq_at = 0
            self.flush()
            if self.script { return }
            let n: i64 = term_read(self.piece)
            if n <= 0 { return }
            buf_add(&self.inq, self.piece[0..n])
        }
        mut c = __byte_load(self.inq.ptr, self.inq_at)
        mut self.inq_at = self.inq_at + 1
    }

    // The next byte when it comes within ms milliseconds, else -1.
    fn byte_soon(self: *LineEdit, ms: i64) (c: i64) {
        mut c = -1
        if self.inq_at >= self.inq.len {
            self.flush()
            if self.script || !term_ready(ms) { return }
        }
        mut c = self.byte()
    }

    // The next key: a character, a control character, or an LK_.
    fn key(self: *LineEdit) (k: i64) {
        mut k = self.byte()
        if k < 0 {
            mut k = LK_END
        } else if k == LK_ESCAPE {
            mut k = self.escape()
        } else if k >= 128 {
            // a character of several bytes
            let more: i64 = 0
            if k >= 0xC2 && k < 0xE0 {
                mut more = 1
                mut k = k & 31
            } else if k >= 0xE0 && k < 0xF0 {
                mut more = 2
                mut k = k & 15
            } else if k >= 0xF0 && k < 0xF5 {
                mut more = 3
                mut k = k & 7
            } else {
                mut k = LK_NONE
            }
            while more > 0 {
                let d: i64 = self.byte()
                if d < 0 {
                    mut k = LK_END
                    mut more = 0
                } else if (d & 0xC0) != 0x80 {
                    // not the rest of a character: it is looked at again
                    mut self.inq_at = self.inq_at - 1
                    mut k = LK_NONE
                    mut more = 0
                } else {
                    mut k = (k << 6) | (d & 63)
                    mut more = more - 1
                }
            }
        }
    }

    // The key behind an Esc.
    fn escape(self: *LineEdit) (k: i64) {
        mut k = LK_NONE
        let c: i64 = self.byte_soon(LINE_ESC_MS)
        if c < 0 {
            mut k = LK_ESC
        } else if c == '[' {
            mut k = self.sequence()
        } else if c == 'O' {
            // the arrows and Home, End of a keypad
            let d: i64 = self.byte_soon(LINE_ESC_MS)
            if d == 'A' {
                mut k = LK_UP
            } else if d == 'B' {
                mut k = LK_DOWN
            } else if d == 'C' {
                mut k = LK_RIGHT
            } else if d == 'D' {
                mut k = LK_LEFT
            } else if d == 'H' {
                mut k = LK_HOME
            } else if d == 'F' {
                mut k = LK_TO_END
            } else if d == 'M' {
                mut k = LK_ENTER
            } else if d == 'c' {
                mut k = LK_WORD_RIGHT
            } else if d == 'd' {
                mut k = LK_WORD_LEFT
            }
        } else if c == LK_ESCAPE {
            // Esc Esc [ D: an arrow with Alt on some terminals
            mut k = self.escape()
            if k == LK_LEFT {
                mut k = LK_WORD_LEFT
            } else if k == LK_RIGHT {
                mut k = LK_WORD_RIGHT
            }
        } else if c == 'b' || c == 'B' {
            mut k = LK_WORD_LEFT
        } else if c == 'f' || c == 'F' {
            mut k = LK_WORD_RIGHT
        } else if c == 'd' || c == 'D' {
            mut k = LK_CUT_WORD
        } else if c == LK_BACKSPACE || c == LK_CTRL_H {
            mut k = LK_RUB_WORD
        } else if c == LK_ENTER || c == LK_CTRL_J {
            mut k = LK_NEWLINE
        } else if c == '<' {
            mut k = LK_TOP
        } else if c == '>' {
            mut k = LK_BOTTOM
        }
    }

    // The key of a control sequence, Esc [ numbers ; ... and a last byte.
    fn sequence(self: *LineEdit) (k: i64) {
        mut k = LK_NONE
        let p0: i64 = 0
        let p1: i64 = 0
        let p2: i64 = 0
        let np: i64 = 0
        let last: i64 = 0
        while last == 0 {
            let c: i64 = self.byte_soon(LINE_ESC_MS)
            if c < 0 {
                return
            } else if c >= '0' && c <= '9' {
                if np == 0 {
                    mut p0 = p0 * 10 + c - '0'
                } else if np == 1 {
                    mut p1 = p1 * 10 + c - '0'
                } else if np == 2 {
                    mut p2 = p2 * 10 + c - '0'
                }
            } else if c == ';' || c == ':' {
                mut np = np + 1
            } else if c >= 0x40 && c <= 0x7E {
                mut last = c
            }
        }
        // 1 + Shift 1, Alt 2, Ctrl 4
        let held: i64 = 0
        if p1 > 0 { mut held = p1 - 1 }
        if last == 'A' {
            mut k = LK_UP
        } else if last == 'B' {
            mut k = LK_DOWN
        } else if last == 'C' {
            mut k = LK_RIGHT
            if (held & 6) != 0 { mut k = LK_WORD_RIGHT }
        } else if last == 'D' {
            mut k = LK_LEFT
            if (held & 6) != 0 { mut k = LK_WORD_LEFT }
        } else if last == 'H' {
            mut k = LK_HOME
            if (held & 4) != 0 { mut k = LK_TOP }
        } else if last == 'F' {
            mut k = LK_TO_END
            if (held & 4) != 0 { mut k = LK_BOTTOM }
        } else if last == '~' {
            // a key by its number: 1 and 7 Home, 4 and 8 End, 3 Delete,
            // 200 the start of a pasted text
            if p0 == 1 || p0 == 7 {
                mut k = LK_HOME
            } else if p0 == 4 || p0 == 8 {
                mut k = LK_TO_END
            } else if p0 == 3 {
                mut k = LK_DELETE
                if (held & 6) != 0 { mut k = LK_CUT_WORD }
            } else if p0 == 200 {
                mut k = LK_PASTE
            } else if p0 == 27 && p2 == LK_ENTER {
                // Enter with Shift, Alt or Ctrl (Esc [ 27 ; held ; 13 ~,
                // xterm's modifyOtherKeys)
                mut k = LK_NEWLINE
            }
        } else if last == 'u' {
            // a key by its code, with what is held (the kitty protocol)
            if p0 == LK_ENTER && held != 0 {
                mut k = LK_NEWLINE
            } else if p0 == LK_ENTER {
                mut k = LK_ENTER
            } else if p0 == LK_BACKSPACE && (held & 6) != 0 {
                mut k = LK_RUB_WORD
            } else if p0 == LK_BACKSPACE {
                mut k = LK_BACKSPACE
            } else if p0 == LK_ESCAPE {
                mut k = LK_ESC
            } else if p0 == LK_TAB && held == 0 {
                mut k = LK_TAB
            } else if (held & 4) != 0 && p0 >= 'a' && p0 <= 'z' {
                // Ctrl with a letter: its control character
                mut k = p0 - 'a' + LK_CTRL_A
            } else if (held & 6) == 0 && p0 >= ' ' {
                mut k = p0
            }
        }
    }

    // === The text ===

    // The bytes t at the cursor, which moves behind them.
    fn insert(self: *LineEdit, t: [u8]) {
        let n: i64 = t.len
        if n == 0 || buf_room(&self.line, n) == 0 { return }
        let p: i64 = self.line.ptr
        let i: i64 = self.line.len - 1
        while i >= self.at {
            __byte_store(p, i + n, __byte_load(p, i))
            mut i = i - 1
        }
        for j in 0..n {
            __byte_store(p, self.at + j, t[j])
        }
        mut self.line.len = self.line.len + n
        mut self.at = self.at + n
    }

    // The bytes from a to b leave.  keep 1: they are what Ctrl-Y gives
    // (after what the key before took), keep -1: before it, keep 0: not.
    fn remove(self: *LineEdit, a: i64, b: i64, keep: i64) {
        if a >= b { return }
        let t: [u8] = buf_view(&self.line)
        if keep != 0 {
            if self.prev != LINE_DID_CUT { buf_clear(&self.cut) }
            if keep > 0 {
                buf_add(&self.cut, t[a..b])
            } else {
                buf_clear(&self.tmp)
                buf_add(&self.tmp, t[a..b])
                buf_add(&self.tmp, buf_view(&self.cut))
                buf_clear(&self.cut)
                buf_add(&self.cut, buf_view(&self.tmp))
            }
            mut self.did = LINE_DID_CUT
        }
        if b < t.len {
            buf_copy(self.line.ptr + a, self.line.ptr + b, t.len - b)
        }
        mut self.line.len = t.len - (b - a)
        if self.at >= b {
            mut self.at = self.at - (b - a)
        } else if self.at > a {
            mut self.at = a
        }
    }

    // The whole text is t, with the cursor at its end.
    fn set(self: *LineEdit, t: [u8]) {
        buf_clear(&self.line)
        buf_add(&self.line, t)
        mut self.at = self.line.len
    }

    // Where the character before the one at i starts (with the marks
    // that go with it).
    fn left_of(self: *LineEdit, i: i64) (r: i64) {
        let t: [u8] = buf_view(&self.line)
        mut r = i
        let go: bool = r > 0
        while go {
            mut r = r - 1
            while r > 0 && (t[r] & 0xC0) == 0x80 {
                mut r = r - 1
            }
            let (c, n) = term_rune(t, r)
            mut go = r > 0 && c >= 32 && term_width(c) == 0
        }
    }

    // Where the character behind the one at i starts.
    fn right_of(self: *LineEdit, i: i64) (r: i64) {
        let t: [u8] = buf_view(&self.line)
        mut r = i
        if r >= t.len { return }
        let (c, n) = term_rune(t, r)
        mut r = r + n
        let go: bool = r < t.len
        while go {
            let (c2, n2) = term_rune(t, r)
            if c2 >= 32 && term_width(c2) == 0 {
                mut r = r + n2
                mut go = r < t.len
            } else {
                mut go = false
            }
        }
    }

    // The start and the end of the line of the text that holds byte i.
    fn line_start(self: *LineEdit, i: i64) (r: i64) {
        let t: [u8] = buf_view(&self.line)
        mut r = i
        while r > 0 && t[r - 1] != '\n' {
            mut r = r - 1
        }
    }

    fn line_end(self: *LineEdit, i: i64) (r: i64) {
        let t: [u8] = buf_view(&self.line)
        mut r = i
        while r < t.len && t[r] != '\n' {
            mut r = r + 1
        }
    }

    // The start of the word before i, and the end of the word behind it.
    fn word_left(self: *LineEdit, i: i64) (r: i64) {
        let t: [u8] = buf_view(&self.line)
        mut r = i
        while r > 0 && !line_word(t[r - 1]) {
            mut r = r - 1
        }
        while r > 0 && line_word(t[r - 1]) {
            mut r = r - 1
        }
    }

    fn word_right(self: *LineEdit, i: i64) (r: i64) {
        let t: [u8] = buf_view(&self.line)
        mut r = i
        while r < t.len && !line_word(t[r]) {
            mut r = r + 1
        }
        while r < t.len && line_word(t[r]) {
            mut r = r + 1
        }
    }

    // The start of what stands before i up to a blank (Ctrl-W).
    fn blank_left(self: *LineEdit, i: i64) (r: i64) {
        let t: [u8] = buf_view(&self.line)
        mut r = i
        while r > 0 && line_space(t[r - 1]) {
            mut r = r - 1
        }
        while r > 0 && !line_space(t[r - 1]) {
            mut r = r - 1
        }
    }

    // === Undo ===

    // The text as it is, kept for Ctrl-_ before a change.
    fn mark(self: *LineEdit) {
        self.undo_text.push(str_from(buf_view(&self.line)))
        self.undo_at.push(self.at)
        if self.undo_text.len() > LINE_UNDO {
            str_free(self.undo_text.remove(0))
            let a: i64 = self.undo_at.remove(0)
        }
    }

    fn undo(self: *LineEdit) {
        match self.undo_text.pop() {
            Some(s) => {
                self.set(str_bytes(s))
                str_free(s)
                mut self.at = self.undo_at.pop().unwrap_or(0)
                if self.at > self.line.len { mut self.at = self.line.len }
            }
            None => self.bell()
        }
    }

    fn undo_clear(self: *LineEdit) {
        for s in self.undo_text.items() { str_free(s) }
        self.undo_text.clear()
        self.undo_at.clear()
    }

    fn bell(self: *LineEdit) {
        buf_byte(&self.out, '\a')
    }

    // === The screen ===

    // Esc [ n c: the cursor n rows up (A) or n columns right (C).
    fn csi(self: *LineEdit, n: i64, c: i64) {
        buf_str(&self.out, "\x1b[")
        buf_num(&self.out, n)
        buf_byte(&self.out, c)
    }

    // The prompt as it is drawn now: the one of the search while it runs.
    fn prompt_now(self: *LineEdit) (r: [u8]) {
        mut r = buf_view(&self.prompt)
        if self.searching {
            buf_clear(&self.sp)
            if self.s_fail {
                buf_str(&self.sp, "(no line with: ")
            } else {
                buf_str(&self.sp, "(search: ")
            }
            buf_add(&self.sp, buf_view(&self.query))
            buf_str(&self.sp, ") ")
            mut r = buf_view(&self.sp)
        }
    }

    // One more row for the layout.
    fn row(self: *LineEdit, start: i64, end: i64, kind: i64) {
        self.rows.push(start)
        self.rows.push(end)
        self.rows.push(kind)
    }

    // The rows of the text on a terminal of cols columns (self.rows), and
    // the row and the column of the cursor.  A row that is full to the
    // last column is followed by one that starts with the next character,
    // so the cursor is never behind the last column.
    fn layout(self: *LineEdit, cols: i64) {
        self.rows.clear()
        mut self.cols = cols
        let t: [u8] = buf_view(&self.line)
        let more_w: i64 = term_text_width(buf_view(&self.more))
        let col: i64 = term_text_width(self.prompt_now())
        let start: i64 = 0
        let kind: i64 = LINE_ROW_FIRST
        let i: i64 = 0
        let go: bool = true
        while go {
            let ends: bool = i >= t.len || t[i] == '\n'
            let n: i64 = 0
            let w: i64 = 0
            if !ends {
                mut (n, w) = line_cell(t, i, col, cols)
            }
            if (ends && col >= cols) || (!ends && w > 0 && col + w > cols && col > 0) {
                self.row(start, i, kind)
                mut start = i
                mut kind = LINE_ROW_WRAP
                mut col = 0
                if !ends {
                    mut (n, w) = line_cell(t, i, col, cols)
                }
            }
            if i == self.at {
                mut self.cur_row = self.rows.len() / 3
                mut self.col = col
            }
            if i >= t.len {
                mut go = false
            } else if ends {
                self.row(start, i, kind)
                mut start = i + 1
                mut kind = LINE_ROW_MORE
                mut col = more_w
                mut i = i + 1
            } else {
                mut col = col + w
                mut i = i + n
            }
        }
        self.row(start, t.len, kind)
    }

    // Row k of the layout into out: the column behind its last character.
    fn draw_row(self: *LineEdit, k: i64) (col: i64) {
        let t: [u8] = buf_view(&self.line)
        let i: i64 = self.rows.get(k * 3)
        let end: i64 = self.rows.get(k * 3 + 1)
        let kind: i64 = self.rows.get(k * 3 + 2)
        mut col = 0
        if kind == LINE_ROW_FIRST {
            let p: [u8] = self.prompt_now()
            buf_add(&self.out, p)
            mut col = term_text_width(p)
        } else if kind == LINE_ROW_MORE {
            buf_add(&self.out, buf_view(&self.more))
            mut col = term_text_width(buf_view(&self.more))
        }
        while i < end {
            let (n, w) = line_cell(t, i, col, self.cols)
            if t[i] == '\t' {
                for j in 0..w { buf_byte(&self.out, ' ') }
            } else if t[i] >= 32 {
                buf_add(&self.out, t[i..i + n])
            }
            mut col = col + w
            mut i = i + n
        }
    }

    // The byte of row k that is nearest to the column goal from the left.
    fn in_row(self: *LineEdit, k: i64, goal: i64) (r: i64) {
        let t: [u8] = buf_view(&self.line)
        mut r = self.rows.get(k * 3)
        let end: i64 = self.rows.get(k * 3 + 1)
        let kind: i64 = self.rows.get(k * 3 + 2)
        let col: i64 = 0
        if kind == LINE_ROW_FIRST {
            mut col = term_text_width(self.prompt_now())
        } else if kind == LINE_ROW_MORE {
            mut col = term_text_width(buf_view(&self.more))
        }
        let go: bool = r < end
        while go {
            let (n, w) = line_cell(t, r, col, self.cols)
            if w > 0 && col + w > goal {
                mut go = false
            } else {
                mut col = col + w
                mut r = r + n
                mut go = r < end
            }
        }
    }

    // The size of the terminal: its columns (8 at least) and its rows.
    fn size(self: *LineEdit) (cols: i64, rows: i64) {
        mut cols = self.cols
        mut rows = self.script_rows
        if !self.script {
            mut (cols, rows) = term_size()
        }
        if cols < 8 { mut cols = 8 }
        return
    }

    // The text on the screen as it is now, and the cursor at its place.
    // What was drawn before goes first: from its first row to the end of
    // the screen.  Of a text with more rows than the screen has, the rows
    // around the cursor are drawn.
    fn refresh(self: *LineEdit) {
        let (cols, height) = self.size()
        self.layout(cols)
        let total: i64 = self.rows.len() / 3
        let room: i64 = height - 1
        if room < 1 { mut room = 1 }
        if total <= room {
            mut self.top = 0
        } else {
            if self.cur_row < self.top { mut self.top = self.cur_row }
            if self.cur_row >= self.top + room { mut self.top = self.cur_row - room + 1 }
            if self.top + room > total { mut self.top = total - room }
        }
        let last: i64 = self.top + room
        if last > total { mut last = total }
        if self.shown_at > 0 { self.csi(self.shown_at, 'A') }
        buf_str(&self.out, "\r\x1b[J")
        let drawn: i64 = 0      // the column behind the last row drawn
        for k in self.top..last {
            mut drawn = self.draw_row(k)
            if k + 1 < last { buf_str(&self.out, "\r\n") }
        }
        // the cursor to its place, unless it is there: behind the text
        let up: i64 = last - 1 - self.cur_row
        if up > 0 || self.col != drawn {
            if up > 0 { self.csi(up, 'A') }
            buf_byte(&self.out, '\r')
            if self.col > 0 { self.csi(self.col, 'C') }
        }
        mut self.shown_at = self.cur_row - self.top
    }

    // The cursor goes below the text, to the start of a row of its own.
    fn leave(self: *LineEdit) {
        mut self.at = self.line.len
        self.refresh()
        buf_str(&self.out, "\r\n")
        mut self.shown_at = 0
        mut self.top = 0
    }

    // === What the keys do ===

    // The line number i of those read before is the text; hist.len() is
    // the new line, which is put aside while another one is shown.
    fn recall(self: *LineEdit, i: i64) {
        if self.hist_at == self.hist.len() {
            buf_clear(&self.stash)
            buf_add(&self.stash, buf_view(&self.line))
        }
        if i == self.hist.len() {
            self.set(buf_view(&self.stash))
        } else {
            self.set(str_bytes(self.hist.get(i)))
        }
        mut self.hist_at = i
    }

    // A row up (by -1) or down (by 1), in the column where the first of
    // such keys in a row started; beyond the first and the last row, an
    // older or a newer line.
    fn row_by(self: *LineEdit, by: i64) {
        let total: i64 = self.rows.len() / 3
        let k: i64 = self.cur_row + by
        if k >= 0 && k < total {
            let goal: i64 = self.col
            if self.prev == LINE_DID_ROW && self.goal >= 0 { mut goal = self.goal }
            mut self.at = self.in_row(k, goal)
            mut self.goal = goal
            mut self.did = LINE_DID_ROW
        } else if by < 0 && self.hist_at > 0 {
            self.recall(self.hist_at - 1)
        } else if by > 0 && self.hist_at < self.hist.len() {
            self.recall(self.hist_at + 1)
        } else {
            self.bell()
        }
    }

    // A character was typed.
    fn type_rune(self: *LineEdit, c: i64) {
        if self.prev != LINE_DID_TYPE { self.mark() }
        mut self.did = LINE_DID_TYPE
        buf_clear(&self.tmp)
        line_put_rune(&self.tmp, c)
        let w: i64 = term_width(c)
        let (cols, height) = self.size()
        // at the end of a text that is all on the screen, with room in
        // the row, the character alone is drawn
        if self.at == self.line.len && self.top == 0 && w > 0 && self.col + w < cols && cols == self.cols {
            self.insert(buf_view(&self.tmp))
            buf_add(&self.out, buf_view(&self.tmp))
            mut self.col = self.col + w
            // (the last row of the layout ends behind it)
            if self.rows.len() >= 3 { self.rows.set(self.rows.len() - 2, self.line.len) }
        } else {
            self.insert(buf_view(&self.tmp))
            self.refresh()
        }
    }

    // The pasted text up to its end mark, Esc [ 201 ~, at the cursor.
    fn paste(self: *LineEdit) {
        buf_clear(&self.tmp)
        let go: bool = true
        while go {
            let c: i64 = self.byte()
            if c < 0 {
                mut go = false
            } else {
                buf_byte(&self.tmp, c)
                let n: i64 = self.tmp.len
                if c == '~' && n >= 6 {
                    let e: [u8] = buf_view(&self.tmp)[n - 6..n]
                    if e[0] == LK_ESCAPE && e[1] == '[' && e[2] == '2' && e[3] == '0' && e[4] == '1' {
                        buf_cut(&self.tmp, n - 6)
                        mut go = false
                    }
                }
            }
        }
        buf_clear(&self.tmp2)
        line_clean(&self.tmp2, buf_view(&self.tmp))
        if self.tmp2.len > 0 {
            self.mark()
            self.insert(buf_view(&self.tmp2))
        }
    }

    // Ctrl-T: the character before the cursor and the one under it change
    // places (at the end of the text: the last two).
    fn swap(self: *LineEdit) {
        let n: i64 = self.line.len
        let m: i64 = self.at
        if m == n { mut m = self.left_of(n) }
        let a: i64 = self.left_of(m)
        let b: i64 = self.right_of(m)
        if a == m || m == b {
            self.bell()
            return
        }
        self.mark()
        let t: [u8] = buf_view(&self.line)
        buf_clear(&self.tmp)
        buf_add(&self.tmp, t[m..b])
        buf_add(&self.tmp, t[a..m])
        buf_copy(self.line.ptr + a, self.tmp.ptr, b - a)
        mut self.at = b
    }

    // Tab: the rest of the word at the start of the line, as far as the
    // words that start with it agree; a second Tab lists them.
    fn tab(self: *LineEdit) {
        let t: [u8] = buf_view(&self.line)
        let fits: bool = self.words.len() > 0 && self.at > 0
        for c in t[0..self.at] {
            if line_space(c) { mut fits = false }
        }
        if !fits { return }
        let count: i64 = 0
        let first: [u8] = t[0..0]
        let same: i64 = 0
        for s in self.words.items() {
            let w: [u8] = str_bytes(s)
            if w.len >= self.at && line_find(w[0..self.at], t[0..self.at]) == 0 {
                if count == 0 {
                    mut first = w
                    mut same = w.len
                } else {
                    let k: i64 = 0
                    while k < same && k < w.len && w[k] == first[k] {
                        mut k = k + 1
                    }
                    mut same = k
                }
                mut count = count + 1
            }
        }
        mut self.did = LINE_DID_TAB
        if count == 0 {
            self.bell()
        } else if same > self.at {
            self.mark()
            buf_clear(&self.tmp)
            buf_add(&self.tmp, first[self.at..same])
            self.insert(buf_view(&self.tmp))
        } else if count > 1 && self.prev == LINE_DID_TAB {
            // the words, on a row below the text
            let at: i64 = self.at
            self.leave()
            for s in self.words.items() {
                let w: [u8] = str_bytes(s)
                if w.len >= at && line_find(w[0..at], buf_view(&self.line)[0..at]) == 0 {
                    buf_add(&self.out, w)
                    buf_str(&self.out, "  ")
                }
            }
            buf_str(&self.out, "\r\n")
            mut self.at = at
        } else if count > 1 {
            self.bell()
        }
    }

    // Ctrl-R, or a key of the search: the newest line from number from
    // down that holds the query is the text.
    fn search(self: *LineEdit, from: i64) {
        let q: [u8] = buf_view(&self.query)
        let i: i64 = from
        if i >= self.hist.len() { mut i = self.hist.len() - 1 }
        mut self.s_fail = true
        while i >= 0 && self.s_fail {
            let e: [u8] = str_bytes(self.hist.get(i))
            let p: i64 = line_find(e, q)
            if p >= 0 {
                self.set(e)
                mut self.at = p
                mut self.s_at = i
                mut self.hist_at = i
                mut self.s_fail = false
            }
            mut i = i - 1
        }
    }

    // A key while the search runs: true when the search took it, false
    // when the key ends the search and is a key of the text.
    fn search_key(self: *LineEdit, k: i64) (r: bool) {
        mut r = true
        if k == LK_CTRL_R {
            self.search(self.s_at - 1)
        } else if k == LK_CTRL_G || k == LK_CTRL_C || k == LK_ESC {
            // given up: the text as it was
            self.set(buf_view(&self.s_text))
            mut self.at = self.s_cur
            mut self.hist_at = self.s_hist
            mut self.searching = false
        } else if k == LK_CTRL_H || k == LK_BACKSPACE {
            let n: i64 = self.query.len
            if n > 0 {
                mut n = n - 1
                while n > 0 && (__byte_load(self.query.ptr, n) & 0xC0) == 0x80 {
                    mut n = n - 1
                }
                buf_cut(&self.query, n)
            }
            self.search(self.hist.len() - 1)
        } else if k >= ' ' && k < LK_NONE && k != LK_BACKSPACE {
            line_put_rune(&self.query, k)
            self.search(self.s_at)
        } else {
            mut self.searching = false
            mut r = false
        }
    }

    // What the key k does: -1 to go on, or what read gives.
    fn act(self: *LineEdit, k: i64) (r: i64) {
        mut r = -1
        if self.searching {
            if self.search_key(k) {
                self.refresh()
                return
            }
        }
        mut self.prev = self.did
        mut self.did = LINE_DID_OTHER
        if k >= ' ' && k < LK_NONE && k != LK_BACKSPACE {
            self.type_rune(k)
            return
        }
        let n: i64 = self.line.len
        if k == LK_END {
            buf_str(&self.out, "\r\n")
            mut r = LINE_END
            return
        } else if k == LK_NONE || k == LK_ESC {
            return
        } else if k == LK_ENTER {
            let t: [u8] = buf_view(&self.line)
            if self.at == n && n > 0 && t[n - 1] == '\\' {
                // a \ at the end: the text goes on in a new line
                self.mark()
                self.remove(n - 1, n, 0)
                self.insert(str_bytes("\n"))
            } else if line_block(t) == 1 {
                self.mark()
                self.insert(str_bytes("\n"))
            } else {
                self.leave()
                self.unblock()
                self.add(buf_view(&self.line))
                mut r = LINE_TEXT
                return
            }
        } else if k == LK_CTRL_J || k == LK_NEWLINE {
            self.mark()
            self.insert(str_bytes("\n"))
        } else if k == LK_CTRL_C {
            mut self.was_empty = n == 0
            mut self.at = n
            self.refresh()
            buf_str(&self.out, "^C\r\n")
            buf_clear(&self.line)
            mut self.at = 0
            mut r = LINE_STOP
            return
        } else if k == LK_CTRL_D && n == 0 {
            buf_str(&self.out, "\r\n")
            mut r = LINE_END
            return
        } else if k == LK_CTRL_D || k == LK_DELETE {
            if self.at < n {
                self.mark()
                self.remove(self.at, self.right_of(self.at), 0)
            }
        } else if k == LK_CTRL_H || k == LK_BACKSPACE {
            if self.at > 0 {
                self.mark()
                self.remove(self.left_of(self.at), self.at, 0)
            }
        } else if k == LK_CTRL_A || k == LK_HOME {
            mut self.at = self.line_start(self.at)
        } else if k == LK_CTRL_E || k == LK_TO_END {
            mut self.at = self.line_end(self.at)
        } else if k == LK_CTRL_B || k == LK_LEFT {
            mut self.at = self.left_of(self.at)
        } else if k == LK_CTRL_F || k == LK_RIGHT {
            mut self.at = self.right_of(self.at)
        } else if k == LK_WORD_LEFT {
            mut self.at = self.word_left(self.at)
        } else if k == LK_WORD_RIGHT {
            mut self.at = self.word_right(self.at)
        } else if k == LK_TOP {
            mut self.at = 0
        } else if k == LK_BOTTOM {
            mut self.at = n
        } else if k == LK_CTRL_P || k == LK_UP {
            self.row_by(-1)
        } else if k == LK_CTRL_N || k == LK_DOWN {
            self.row_by(1)
        } else if k == LK_CTRL_K {
            // Ctrl-K: to the end of the line; at its end, the line end
            let e: i64 = self.line_end(self.at)
            if e == self.at && e < n { mut e = e + 1 }
            if e > self.at {
                self.mark()
                self.remove(self.at, e, 1)
            }
        } else if k == LK_CTRL_U {
            // Ctrl-U: to the start of the line; at its start, the line
            // end before it
            let s: i64 = self.line_start(self.at)
            if s == self.at && s > 0 { mut s = s - 1 }
            if s < self.at {
                self.mark()
                self.remove(s, self.at, -1)
            }
        } else if k == LK_CTRL_W {
            if self.at > 0 {
                self.mark()
                self.remove(self.blank_left(self.at), self.at, -1)
            }
        } else if k == LK_RUB_WORD {
            if self.at > 0 {
                self.mark()
                self.remove(self.word_left(self.at), self.at, -1)
            }
        } else if k == LK_CUT_WORD {
            if self.at < n {
                self.mark()
                self.remove(self.at, self.word_right(self.at), 1)
            }
        } else if k == LK_CTRL_Y {
            if self.cut.len > 0 {
                self.mark()
                buf_clear(&self.tmp)
                buf_add(&self.tmp, buf_view(&self.cut))
                self.insert(buf_view(&self.tmp))
            }
        } else if k == LK_CTRL_T {
            self.swap()
        } else if k == LK_CTRL_UNDERSCORE {
            self.undo()
        } else if k == LK_CTRL_X {
            // Ctrl-X Ctrl-U
            if self.key() == LK_CTRL_U { self.undo() }
        } else if k == LK_CTRL_V {
            // Ctrl-V: the next key as it is, when it is a tab or Enter
            let v: i64 = self.key()
            if v == LK_TAB {
                self.mark()
                self.insert(str_bytes("\t"))
            } else if v == LK_ENTER || v == LK_CTRL_J {
                self.mark()
                self.insert(str_bytes("\n"))
            }
        } else if k == LK_CTRL_R {
            // Ctrl-R: the search starts
            buf_clear(&self.s_text)
            buf_add(&self.s_text, buf_view(&self.line))
            mut self.s_cur = self.at
            mut self.s_hist = self.hist_at
            if self.hist_at == self.hist.len() {
                buf_clear(&self.stash)
                buf_add(&self.stash, buf_view(&self.line))
            }
            buf_clear(&self.query)
            mut self.s_at = self.hist.len()
            mut self.s_fail = false
            mut self.searching = true
        } else if k == LK_TAB {
            self.tab()
        } else if k == LK_CTRL_L {
            buf_str(&self.out, "\x1b[H\x1b[2J")
            mut self.shown_at = 0
        } else if k == LK_CTRL_Z {
            // Ctrl-Z: the shell, until it goes on with the program
            let at: i64 = self.at
            self.leave()
            mut self.at = at
            buf_str(&self.out, "\x1b[?2004l")
            self.flush()
            if !self.script { term_suspend() }
            buf_str(&self.out, "\x1b[?2004h")
        } else if k == LK_PASTE {
            self.paste()
        } else {
            return
        }
        self.refresh()
    }

    // Read a text: the prompt, then what the person types until Enter.
    // LINE_TEXT with the text in ed.text(), LINE_STOP after Ctrl-C,
    // LINE_END at the end of the input (Ctrl-D in an empty line).  The
    // cursor is at the start of a row behind the text then (without a
    // terminal nothing is written but the prompt).
    fn read(self: *LineEdit, prompt: string) (r: i64) {
        buf_clear(&self.line)
        mut self.at = 0
        mut self.was_empty = true
        if !self.tty {
            mut r = self.read_plain(prompt)
            return
        }
        buf_clear(&self.prompt)
        buf_str(&self.prompt, prompt)
        if !self.more_set {
            buf_clear(&self.more)
            for i in 0..term_text_width(buf_view(&self.prompt)) {
                buf_byte(&self.more, ' ')
            }
        }
        mut self.top = 0
        mut self.shown_at = 0
        mut self.hist_at = self.hist.len()
        buf_clear(&self.stash)
        self.undo_clear()
        mut self.did = LINE_DID_OTHER
        mut self.goal = -1
        mut self.searching = false
        // a watch ends here; the terminal stays as it is for the keys
        mut self.watching = false
        if !self.script { term_keys() }
        // a pasted text comes between marks
        buf_str(&self.out, "\x1b[?2004h")
        self.refresh()
        mut r = -1
        while r < 0 {
            mut r = self.act(self.key())
        }
        buf_str(&self.out, "\x1b[?2004l")
        self.flush()
        if !self.script {
            if r == LINE_TEXT && self.then_watch {
                // the watch starts with the keys as they are: no Ctrl-C
                // falls between the text and the answer
                self.watch()
            } else {
                term_lines()
            }
        }
    }

    // As read; when it gives a text, the watch for Ctrl-C has begun
    // (watch).  The next read or read_watch goes on from it; unwatch
    // ends it.
    fn read_watch(self: *LineEdit, prompt: string) (r: i64) {
        mut self.then_watch = true
        mut r = self.read(prompt)
        mut self.then_watch = false
    }

    // === While the program writes ===

    // From here on Ctrl-C is a key that stopped tells of; what else is
    // typed waits for the next read and is not shown.  Nothing changes
    // when the watch is on already.
    fn watch(self: *LineEdit) {
        if self.watching { return }
        mut self.stop = false
        if self.tty && !self.script {
            term_keys()
            mut self.watching = true
            // a Ctrl-C that was typed right behind the Enter of the text
            // is among what the last read left: it stops this answer
            let t: [u8] = buf_view(&self.inq)
            for i in self.inq_at..t.len {
                if t[i] == LK_CTRL_C {
                    mut self.stop = true
                    mut self.inq_at = i + 1
                }
            }
        }
    }

    // true when Ctrl-C was typed since watch.  It does not wait.
    fn stopped(self: *LineEdit) (r: bool) {
        if self.watching {
            let go: bool = term_ready(0)
            while go {
                let n: i64 = term_read(self.piece)
                if n <= 0 {
                    mut go = false
                } else {
                    if self.inq_at >= self.inq.len {
                        buf_clear(&self.inq)
                        mut self.inq_at = 0
                    }
                    for c in self.piece[0..n] {
                        if c == LK_CTRL_C {
                            // what was typed before it goes with it
                            mut self.stop = true
                            buf_clear(&self.inq)
                            mut self.inq_at = 0
                        } else if c == LK_CTRL_Z {
                            term_suspend()
                        } else if c != LK_CTRL_BACKSLASH {
                            buf_byte(&self.inq, c)
                        }
                    }
                    mut go = term_ready(0)
                }
            }
        }
        mut r = self.stop
    }

    // Waits for a key, for the descriptor fd (events: 1 to read, 4 to
    // write; -1: none) or for ms milliseconds, whichever is first.
    fn wait(self: *LineEdit, fd: i64, events: i64, ms: i64) {
        if self.watching {
            let k: bool = term_wait(fd, events, ms)
        } else {
            let p: i64 = __alloca(16)
            let n: i64 = 0
            if fd >= 0 {
                __mem_store(p, (fd & 4294967295) | (events << 32))
                mut n = 1
            }
            let e: i64 = __poll(p, n, ms)
        }
    }

    // The watch ends: the terminal gives whole lines again, and Ctrl-C
    // ends the program.
    fn unwatch(self: *LineEdit) {
        if self.watching {
            term_lines()
            mut self.watching = false
        }
    }
}
