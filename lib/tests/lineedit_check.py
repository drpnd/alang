#!/usr/bin/env python3
"""Check lib/lineedit.al and lib/term.al (lib/tests/lineedit_test.al).

    lineedit_check.py LINEEDIT_TEST

The keys.  The program reads keys that this script gives it (--script: no
terminal is needed) and says what each read gave, where the cursor is and
what it wrote to the terminal.  A small terminal written here (a screen
of cells that knows the carriage return, the line feed and the control
sequences the editor uses) takes that, and the screen must show the text
that a layout written here gives for it, with the cursor at its place:
for the cases below, each with the text it must end with, and for keys
drawn at random.  The terminal here refuses what an editor must not rely
on: a character written behind the last column, a wide one that does not
fit, a sequence it does not know.

A pipe.  Whole lines, the last one without a line end, and texts between
\"\"\" marks.

A terminal.  The program runs on a pseudo-terminal: the modes while it
reads and after it has ended, an answer that Ctrl-C stops and what was
typed meanwhile, the size, the file of the lines read, TERM=dumb, and
Ctrl-Z with a shell's part played here (the program stops with the
terminal in its own modes and goes on where it was).
"""
import os
import random
import re
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from ptyterm import Term, LINES, KEYS

prog = sys.argv[1]
fails = count = 0


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL lineedit: {name} {more}')


# --- the columns of a character, from lib/term_width.al ---------------------------------------

def read_table(text, name):
    body = text[text.index('fn %s(' % name):]
    body = body[:body.index('\n}\n')]
    nums = [int(x) for s in re.findall(r'"([0-9 ]*)"', body) for x in s.split()]
    out, last = [], 0
    for k in range(0, len(nums), 2):
        a = last + nums[k]
        out.append((a, a + nums[k + 1]))
        last = a + nums[k + 1]
    return out


TABLE = open(os.path.join(os.path.dirname(HERE), 'term_width.al'), encoding='utf-8').read()
NONE = read_table(TABLE, 'term_width_none')
TWO = read_table(TABLE, 'term_width_two')


def width(ch):
    c = ord(ch)
    if c < 32 or 127 <= c < 160:
        return 0
    if c < 0x300:
        return 1
    if any(a <= c < b for a, b in NONE):
        return 0
    if any(a <= c < b for a, b in TWO):
        return 2
    return 1


def text_width(s):
    return sum(width(ch) for ch in s)


# --- a terminal ---------------------------------------------------------------------------------

class Screen:
    def __init__(self, cols, rows):
        self.cols, self.rows = cols, rows
        self.cells = [[' '] * cols for _ in range(rows)]
        self.r = self.c = 0
        self.full = False       # a character stands in the last column
        self.scrolled = 0
        self.bells = 0
        self.paste = False
        self.errors = []

    def line_feed(self):
        if self.r == self.rows - 1:
            self.cells.pop(0)
            self.cells.append([' '] * self.cols)
            self.scrolled += 1
        else:
            self.r += 1

    def feed(self, data):
        s = data.decode('utf-8')
        i = 0
        while i < len(s):
            ch = s[i]
            i += 1
            if ch == '\x1b':
                m = re.match(r'\[([0-9;?]*)([@-~])', s[i:])
                if not m:
                    self.errors.append('a sequence that is none: %r' % s[i:i + 8])
                    continue
                i += m.end()
                arg, last = m.group(1), m.group(2)
                n = int(arg) if arg.isdigit() else 1
                if last == 'A':
                    self.r = max(0, self.r - n)
                    self.full = False
                elif last == 'C':
                    self.c = min(self.cols - 1, self.c + n)
                    self.full = False
                elif last == 'J' and arg == '':
                    for c in range(self.c, self.cols):
                        self.cells[self.r][c] = ' '
                    for r in range(self.r + 1, self.rows):
                        self.cells[r] = [' '] * self.cols
                elif last == 'J' and arg == '2':
                    self.cells = [[' '] * self.cols for _ in range(self.rows)]
                elif last == 'H' and arg == '':
                    self.r = self.c = 0
                    self.full = False
                elif last in 'hl' and arg == '?2004':
                    self.paste = last == 'h'
                else:
                    self.errors.append('an unknown sequence: Esc [ %s %s' % (arg, last))
            elif ch == '\r':
                self.c = 0
                self.full = False
            elif ch == '\n':
                self.line_feed()
            elif ch == '\a':
                self.bells += 1
            elif ord(ch) < 32 or ord(ch) == 127:
                self.errors.append('a control character: %r' % ch)
            else:
                w = width(ch)
                if w == 0:
                    if self.c > 0 or self.full:
                        at = self.c if self.full else self.c - 1
                        while at > 0 and self.cells[self.r][at] == '':
                            at -= 1
                        self.cells[self.r][at] += ch
                    continue
                if self.full:
                    self.errors.append('%r is written behind the last column' % ch)
                    self.c = 0
                    self.full = False
                    self.line_feed()
                if self.c + w > self.cols:
                    self.errors.append('%r does not fit into the row' % ch)
                    continue
                self.cells[self.r][self.c] = ch
                if w == 2:
                    self.cells[self.r][self.c + 1] = ''
                self.c += w
                if self.c == self.cols:
                    self.c = self.cols - 1
                    self.full = True

    def row(self, r):
        return ''.join(self.cells[r]).rstrip()

    def text(self):
        rows = [self.row(r) for r in range(self.rows)]
        while rows and rows[-1] == '':
            rows.pop()
        return rows


def cell(ch, col, cols):
    if ch == '\t':
        w = 8 - col % 8
        if col < cols and col + w > cols:
            w = cols - col
        return w
    return width(ch)


def layout(prompt, more, text, at, cols):
    """The rows of the text as the editor draws them, and the row and
    column of the cursor (at: a byte of the text)."""
    rows, cur = [], None
    line, col = prompt, text_width(prompt)
    offs, o = [], 0
    for ch in text:
        offs.append(o)
        o += len(ch.encode('utf-8'))
    offs.append(o)
    k = 0
    while True:
        ends = k >= len(text) or text[k] == '\n'
        w = 0 if ends else cell(text[k], col, cols)
        if (ends and col >= cols) or (not ends and w > 0 and col + w > cols and col > 0):
            rows.append(line)
            line, col = '', 0
            if not ends:
                w = cell(text[k], col, cols)
        if offs[k] == at:
            cur = (len(rows), col)
        if k >= len(text):
            break
        if ends:
            rows.append(line)
            line, col = more, text_width(more)
        else:
            line += ' ' * w if text[k] == '\t' else text[k]
            col += w
        k += 1
    rows.append(line)
    return rows, cur


def run_script(keys, cols=40, rows=12, words=()):
    """The reads of the program for the keys: [(what, at, text, shown)]."""
    r = subprocess.run([prog, '--script', str(cols), str(rows)] + list(words), input=keys,
                       capture_output=True, timeout=60)
    out = []
    for l in r.stdout.decode().splitlines():
        what, at, text, shown = l.split(' ')
        out.append((int(what), int(at), bytes.fromhex(text[1:]), bytes.fromhex(shown[1:])))
    return r.returncode, out


LEAVE = b'\r\n\x1b[?2004l'      # what the editor writes when the keys end


def screen_of(reads, cols, rows):
    """The screen after the reads, before the last one (which the end of
    the keys ended) left its text: the screen, and the row where the last
    read started."""
    sc = Screen(cols, rows)
    for what, at, text, shown in reads[:-1]:
        sc.feed(shown)
    base, scrolled = sc.r, sc.scrolled
    shown = reads[-1][3]
    if shown.endswith(LEAVE):
        shown = shown[:-len(LEAVE)]
    sc.feed(shown)
    return sc, base - (sc.scrolled - scrolled)


def case(name, keys, want, at=None, cols=40, rows=12, words=(), screen=None, cursor=None, bells=None,
         model=True):
    """The keys give the reads want, [(what, text)], the last of them the
    one that the end of the keys ends (0); at is the byte of its cursor."""
    rc, reads = run_script(keys, cols, rows, words)
    got = [(w, t.decode('utf-8', 'replace')) for w, a, t, s in reads]
    ok = rc == 0 and got == want
    check(name, ok, '\n  got  %r\n  want %r' % (got, want))
    if not ok or not reads:
        return
    if at is not None:
        check(name + ': the cursor', reads[-1][1] == at, 'at byte %d, want %d' % (reads[-1][1], at))
    sc, base = screen_of(reads, cols, rows)
    check(name + ': what the terminal got', not sc.errors, '; '.join(sc.errors[:3]))
    text = reads[-1][2].decode('utf-8', 'replace')
    if model:
        want_rows, cur = layout('> ', '  ', text, reads[-1][1], cols)
        got_rows = [sc.row(base + k) for k in range(len(want_rows)) if base + k < rows]
        below = [sc.row(r) for r in range(base + len(want_rows), rows)]
        check(name + ': the screen', got_rows == [r.rstrip() for r in want_rows] and not any(below),
              '\n  got  %r %r\n  want %r' % (got_rows, below, want_rows))
        check(name + ': the place of the cursor', (sc.r - base, sc.c) == cur and not sc.full,
              'row %d column %d, want %r' % (sc.r - base, sc.c, cur))
    if screen is not None:
        check(name + ': the rows', sc.text() == screen, '\n  got  %r\n  want %r' % (sc.text(), screen))
    if cursor is not None:
        check(name + ': the cursor on the screen', (sc.r, sc.c) == cursor, repr((sc.r, sc.c)))
    if bells is not None:
        check(name + ': the bell', sc.bells == bells, '%d times' % sc.bells)


UP, DOWN, RIGHT, LEFT = b'\x1b[A', b'\x1b[B', b'\x1b[C', b'\x1b[D'
END = [(0, '')]


def end(text):
    return [(0, text)]


# --- the keys --------------------------------------------------------------------------------------

case('a line', b'hello\r', [(1, 'hello')] + END, screen=['> hello', '>'])
case('no line', b'', END)
case('an empty line', b'\r\r', [(1, ''), (1, '')] + END)
case('left and a character', b'ac' + LEFT + b'b', end('abc'), at=2)
case('left at the start, right at the end', b'ab' + LEFT * 5 + b'x' + RIGHT * 9 + b'y', end('xaby'), at=4)
case('Ctrl-B and Ctrl-F', b'abc\x02\x02\x06X', end('abXc'), at=3)
case('Ctrl-A and Ctrl-E', b'bc\x01a\x05d', end('abcd'), at=4)
case('Home and End', b'bc\x1b[Ha\x1b[Fd', end('abcd'), at=4)
case('Home and End of a keypad', b'bc\x1bOHa\x1bOFd', end('abcd'), at=4)
case('Home and End as numbers', b'bc\x1b[1~a\x1b[4~d\x1b[7~e\x1b[8~f', end('eabcdf'), at=6)
case('the arrows of a keypad', b'ac\x1bODb\x1bOCd', end('abcd'), at=4)
case('a word to the left: Alt-B', b'one two three\x1bb\x1bbX', end('one Xtwo three'), at=5)
case('a word to the right: Alt-F', b'one two three\x01\x1bf\x1bfX', end('one twoX three'), at=8)
case('words with Ctrl and the arrows', b'one two three\x1b[1;5D\x1b[1;5DX\x1b[1;5CY', end('one XtwoY three'), at=9)
case('words with Alt and the arrows', b'one two three\x1b[1;3D\x1b[1;3DX\x1b[1;3CY', end('one XtwoY three'), at=9)
case('words with Esc Esc and the arrows', b'one two\x1b\x1b[DX', end('one Xtwo'), at=5)
case('the start and the end of the text', b'b\x1b\rc\x1b<a\x1b>d', end('ab\ncd'), at=5)
case('Ctrl-Home and Ctrl-End', b'b\x1b\rc\x1b[1;5Ha\x1b[1;5Fd', end('ab\ncd'), at=5)
case('Backspace', b'abc\x7f\x7fd', end('ad'), at=2)
case('Ctrl-H', b'abc\x08d', end('abd'), at=3)
case('Backspace at the start', b'ab\x01\x7f\x7fc', end('cab'), at=1)
case('Delete', b'abc\x01\x1b[3~', end('bc'), at=0)
case('Ctrl-D takes a character', b'abc\x01\x06\x04', end('ac'), at=1)
case('Ctrl-D at the end of a text', b'abc\x04d', end('abcd'), at=4)
case('Ctrl-D in an empty line', b'\x04abc', END)
case('Ctrl-K', b'one two\x01\x1bf\x0b', end('one'), at=3)
case('Ctrl-U', b'one two\x1bb\x15', end('two'), at=0)
case('Ctrl-W', b'one  two  \x17', end('one  '), at=5)
case('Ctrl-W stops at a blank only', b'a b-c.d\x17', end('a '), at=2)
case('Alt-Backspace stops at a sign', b'a b-c.d\x1b\x7f', end('a b-c.'), at=6)
case('Alt-D', b'one two three\x01\x1bd\x1bd', end(' three'), at=0)
case('Ctrl-Y gives back what Ctrl-K took', b'one two\x01\x0b\x19\x19', end('one twoone two'), at=14)
case('Ctrl-W twice is one piece for Ctrl-Y', b'one two three\x17\x17x\x19', end('one xtwo three'), at=14)
case('Alt-D twice is one piece for Ctrl-Y', b'one two three\x01\x1bd\x1bd\x05\x19', end(' threeone two'), at=13)
case('a cut after another key is a new piece', b'one two\x17\x01\x0b\x19\x19', end('one one '), at=8)
case('Ctrl-Y with nothing', b'ab\x19c', end('abc'), at=3)
case('Ctrl-T', b'abc\x01\x06\x14', end('bac'), at=2)
case('Ctrl-T at the end', b'abc\x14', end('acb'), at=3)
case('Ctrl-T at the start', b'abc\x01\x14', end('abc'), at=0, bells=1)
case('Ctrl-_ takes back a cut', b'one two\x17\x1f', end('one two'), at=7)
case('Ctrl-_ takes back what was typed in one go', b'one two\x17\x1f\x1f', end(''), at=0)
case('Ctrl-X Ctrl-U', b'abc\x7f\x18\x15', end('abc'), at=3)
case('Ctrl-_ with nothing to take back', b'\x1f', END, bells=1)
case('Ctrl-_ after a move', b'abc\x01x\x1f', end('abc'), at=0)
case('Ctrl-V and a tab', b'a\x16\tb', end('a\tb'), at=3)
case('a tab alone does nothing', b'a\tb', end('ab'), at=2)
case('Esc alone', b'ab\x1b', end('ab'), at=2)
case('a sequence that means nothing', b'a\x1b[5~\x1b[Z\x1b[2~\x1bOPb\x1bx', end('ab'), at=2)
case('a byte that starts no character', b'a\xffb\x80c', end('abc'), at=3)
case('a character cut short', b'a\xe3\x81b', end('ab'), at=2)
case('Ctrl-A by its code (the kitty protocol)', b'bc\x1b[97;5ua', end('abc'), at=1)

# characters of several bytes, wide ones, and marks
case('Japanese', 'こんにちは'.encode() + LEFT + b'\x7f', end('こんには'), at=9)
case('a mark goes with its letter', 'ae\u0301x'.encode() + LEFT + LEFT + b'|', end('a|e\u0301x'), at=2)
case('Backspace takes the letter with its mark', 'ae\u0301x'.encode() + LEFT + b'\x7f', end('ax'), at=1)
case('Delete takes the letter with its mark', 'e\u0301x'.encode() + b'\x01\x1b[3~', end('x'), at=0)
case('an emoji', '😀a'.encode() + LEFT + LEFT + b'b', end('b😀a'), at=1)
case('a word of two scripts', '東京 tower'.encode() + b'\x1bb\x1bbX', end('X東京 tower'), at=1)

# several lines
case('Alt-Enter', b'one\x1b\rtwo\r', [(1, 'one\ntwo')] + END, screen=['> one', '  two', '>'])
case('Ctrl-J', b'one\ntwo', end('one\ntwo'), at=7)
case('Shift-Enter as the kitty protocol tells it', b'one\x1b[13;2utwo', end('one\ntwo'), at=7)
case('Shift-Enter as xterm tells it', b'one\x1b[27;2;13~two', end('one\ntwo'), at=7)
case('Enter behind a backslash', b'one\\\rtwo\r', [(1, 'one\ntwo')] + END)
case('a backslash that is not at the end', b'a\\b\\' + LEFT + b'\r', [(1, 'a\\b\\')] + END)
case('a block', b'"""\rdef f():\r    return 1\r"""\r', [(1, 'def f():\n    return 1')] + END,
     screen=['> """', '  def f():', '      return 1', '  """', '>'])
case('a block on one line', b'"""one"""\r', [(1, 'one')] + END)
case('a block that ends behind its text', b'"""one\rtwo"""\r', [(1, 'one\ntwo')] + END)
case('a block with an empty line', b'"""\r\rx\r"""\r', [(1, '\nx')] + END)
case('a block that is open when the keys end', b'"""\rone', end('"""\none'), at=7)
case('quotes in a line are no block', b'say """hi\r', [(1, 'say """hi')] + END)
case('Home and End in a text of lines', b'one\ntwo\x01a\x05b' + UP + b'\x01c\x05d', end('coned\natwob'), at=5)
case('Ctrl-K at the end of a line joins', b'one\ntwo' + UP + b'\x05\x0b', end('onetwo'), at=3)
case('Ctrl-U at the start of a line joins', b'one\ntwo\x01\x15', end('onetwo'), at=3)
case('Up and Down in a text', b'one\ntwo\nthree' + UP + b'x' + UP + b'y' + DOWN + DOWN + b'z',
     end('oney\ntwox\nthreze'), at=15)
case('Up keeps the column', b'abcdef\nx\nabcdef' + UP + UP + b'|', end('abcdef|\nx\nabcdef'), at=7)
case('Up into a shorter line', b'ab\nabcdef' + UP + b'|', end('ab|\nabcdef'), at=3)
case('Up under the prompt', b'abcdef\nabcdef\x01' + UP + b'|', end('|abcdef\nabcdef'), at=1)
case('Ctrl-P and Ctrl-N in a text', b'one\ntwo\x10x\x0ey', end('onex\ntwoy'), at=9)
case('a pasted text keeps its lines', b'a\x1b[200~one\r\ntwo\rthree\n\tx\x00\x07\x1b[201~b',
     end('aone\ntwo\nthree\n\txb'), at=18)
case('a pasted text is not read by its Enter', b'\x1b[200~one\rtwo\r\x1b[201~\r', [(1, 'one\ntwo\n')] + END)
case('an end mark alone', b'a\x1b[201~b', end('ab'), at=2)

# the lines read before
case('Up gives the line before', b'one\rtwo\r' + UP + UP + b'\r', [(1, 'one'), (1, 'two'), (1, 'one')] + END)
case('Down comes back', b'one\rtwo\r' + UP + UP + DOWN + b'!', [(1, 'one'), (1, 'two')] + end('two!'))
case('the new line waits', b'one\rdra' + UP + DOWN + b'ft', [(1, 'one')] + end('draft'), at=5)
case('Up at the oldest line', b'one\r' + UP + UP + UP, [(1, 'one')] + end('one'), bells=2)
case('Down in a new line', b'ab' + DOWN, end('ab'), bells=1)
case('a line read twice is kept once', b'one\rone\r' + UP + UP, [(1, 'one'), (1, 'one')] + end('one'), bells=1)
case('an empty line is not kept', b'one\r   \r' + UP, [(1, 'one'), (1, '   ')] + end('one'))
case('a text of lines comes back whole', b'one\ntwo\r' + UP, [(1, 'one\ntwo')] + end('one\ntwo'), at=7)
case('Up in a line that came back', b'one\ntwo\rx\r' + UP + UP + UP + UP,
     [(1, 'one\ntwo'), (1, 'x')] + end('one\ntwo'), at=3, bells=1)
case('a block comes back without its marks', b'"""a\rb"""\r' + UP, [(1, 'a\nb')] + end('a\nb'))
case('Ctrl-P and Ctrl-N', b'one\rtwo\r\x10\x10\x0e', [(1, 'one'), (1, 'two')] + end('two'))
case('Ctrl-R finds the newest', b'alpha\rbeta\rgamma\r\x12a\r', [(1, 'alpha'), (1, 'beta'), (1, 'gamma'), (1, 'gamma')] + END)
case('Ctrl-R twice finds an older one', b'alpha\rbeta\rgamma\r\x12a\x12\r',
     [(1, 'alpha'), (1, 'beta'), (1, 'gamma'), (1, 'beta')] + END)
case('Ctrl-R with more letters', b'alpha\rbeta\rgamma\r\x12al', [(1, 'alpha'), (1, 'beta'), (1, 'gamma')] + end('alpha'),
     at=0, model=False, screen=['> alpha', '> beta', '> gamma', '(search: al) alpha'], cursor=(3, 13))
case('Ctrl-R finds nothing', b'alpha\rbeta\r\x12x', [(1, 'alpha'), (1, 'beta')] + end(''), model=False,
     screen=['> alpha', '> beta', '(no line with: x)'])
case('Ctrl-R, a letter taken back', b'alpha\rbeta\r\x12ax\x7f', [(1, 'alpha'), (1, 'beta')] + end('beta'), at=3,
     model=False)
case('Ctrl-G gives the search up', b'alpha\rbeta\rdraft\x12a\x07!', [(1, 'alpha'), (1, 'beta')] + end('draft!'), at=6)
case('Esc gives the search up', b'alpha\rdraft\x12a\x1b', [(1, 'alpha')] + end('draft'), at=5)
case('a key of the text ends the search', b'alpha\rbeta\r\x12al\x05!', [(1, 'alpha'), (1, 'beta')] + end('alpha!'), at=6)
case('Up after a search goes on from the line found', b'alpha\rbeta\rgamma\r\x12be' + LEFT + UP,
     [(1, 'alpha'), (1, 'beta'), (1, 'gamma')] + end('alpha'))

# Tab
WORDS = ('/clear', '/quit', '/help', '/history')
case('Tab ends a word', b'/c\t\r', [(1, '/clear')] + END, words=WORDS)
case('Tab goes as far as the words agree', b'/h\t', end('/h'), at=2, words=WORDS, bells=1)
case('Tab goes on to where they part', b'/hi\t', end('/history'), at=8, words=WORDS)
case('Tab twice lists the words', b'/h\t\t', end('/h'), at=2, words=WORDS, model=False,
     screen=['> /h', '/help  /history', '> /h'], cursor=(2, 4))
case('Tab with no such word', b'/x\t', end('/x'), words=WORDS, bells=1)
case('Tab behind a blank', b'/c x\t', end('/c x'), words=WORDS, bells=0)
case('Tab without words', b'/c\t', end('/c'), bells=0)

# Ctrl-C, Ctrl-L, Ctrl-Z
case('Ctrl-C drops the line', b'abc\x03de', [(2, '')] + end('de'), screen=['> abc^C', '> de'])
case('Ctrl-C drops a text of lines', b'one\ntwo' + UP + b'\x03', [(2, '')] + END, screen=['> one', '  two^C', '>'])
case('Ctrl-C in an empty line', b'\x03\x03', [(2, ''), (2, '')] + END, screen=['> ^C', '> ^C', '>'])
case('Ctrl-L', b'one\rtw\x0co', [(1, 'one')] + end('two'), model=False, screen=['> two'], cursor=(0, 5))
case('Ctrl-Z', b'ab\x1azc', end('abzc'), model=False, screen=['> ab', '> abzc'], cursor=(1, 6))

# a row that is full, and a text wider than the terminal
case('a row that is just full', b'12345678', end('12345678'), cols=10, screen=['> 12345678'], cursor=(1, 0))
case('one more character', b'123456789', end('123456789'), cols=10, screen=['> 12345678', '9'], cursor=(1, 1))
case('Backspace over the edge', b'123456789\x7f\x7f', end('1234567'), cols=10, screen=['> 1234567'], cursor=(0, 9))
case('a wide character at the edge', '1234567あ'.encode(), end('1234567あ'), cols=10, screen=['> 1234567', 'あ'])
case('a full row and a new line', b'12345678\nx', end('12345678\nx'), cols=10, screen=['> 12345678', '', '  x'])
case('Up and Down over rows of one line', b'0123456789abcdefghijklmn' + UP + b'|' + UP + b'|' + DOWN + DOWN + b'|',
     end('01234|56789abcd|efghijklmn|'), at=27, cols=10)
case('typing in the middle of a long line', b'0123456789abcdef\x01\x06\x06xy', end('01xy23456789abcdef'), at=4, cols=10)
case('a tab is drawn to the next stop', b'\x1b[200~a\tb\t\tc\x1b[201~', end('a\tb\t\tc'), screen=['> a     b               c'])
case('a tab at the edge', b'\x1b[200~123456\tx\x1b[201~', end('123456\tx'), cols=10, screen=['> 123456', 'x'])
case('a prompt, a tab and the cursor', b'\x1b[200~\t\x1b[201~' + LEFT + b'x', end('x\t'), at=1)

# a text higher than the terminal: the rows around the cursor
TALL = b'l1\nl2\nl3\nl4\nl5\nl6'
case('the last rows of a high text', TALL, end('l1\nl2\nl3\nl4\nl5\nl6'), rows=4, model=False,
     screen=['  l4', '  l5', '  l6'], cursor=(2, 4))
case('Up moves the rows', TALL + UP * 4, end('l1\nl2\nl3\nl4\nl5\nl6'), at=5, rows=4, model=False,
     screen=['  l2', '  l3', '  l4'], cursor=(0, 4))
case('to the first row', TALL + UP * 5 + b'x', end('l1x\nl2\nl3\nl4\nl5\nl6'), rows=4, model=False,
     screen=['> l1x', '  l2', '  l3'], cursor=(0, 5))
case('and down again', TALL + UP * 5 + DOWN * 3 + b'x', end('l1\nl2\nl3\nl4x\nl5\nl6'), rows=4, model=False,
     screen=['  l2', '  l3', '  l4x'], cursor=(2, 5))
case('a high text is read whole', TALL + b'\r', [(1, 'l1\nl2\nl3\nl4\nl5\nl6')] + END, rows=4, model=False,
     screen=['  l4', '  l5', '  l6', '>'])

# keys at random: the screen is always the text
rng = random.Random(20261227)
POOL = ([bytes([c]) for c in b'abc xyz-/.'] + ['あ'.encode(), '語'.encode(), 'é'.encode(), '\u0301'.encode(), '😀'.encode()]
        + [UP, DOWN, LEFT, RIGHT, LEFT, RIGHT, b'\x1b[H', b'\x1b[F', b'\x01', b'\x05', b'\x02', b'\x06', b'\x7f', b'\x7f',
           b'\x04', b'\x0b', b'\x15', b'\x17', b'\x19', b'\x14', b'\x1f', b'\x1bb', b'\x1bf', b'\x1bd', b'\x1b\x7f',
           b'\n', b'\x1b\r', b'\x1b[3~', b'\x1b<', b'\x1b>', b'\x10', b'\x0e', b'\x1b[200~p\tq\r\x1b[201~'])
bad = 0
ROUNDS = 300
for n in range(ROUNDS):
    cols = rng.choice([10, 11, 16, 40])
    keys = b''.join(rng.choice(POOL) for _ in range(rng.randrange(1, 60)))
    rc, reads = run_script(b'first line\rsecond\r' + keys, cols, 40)
    ok = rc == 0 and len(reads) >= 3 and reads[-1][0] == 0
    why = 'exit %d, %d reads' % (rc, len(reads))
    if ok:
        sc, base = screen_of(reads, cols, 40)
        text = reads[-1][2].decode('utf-8')
        at = reads[-1][1]
        want_rows, cur = layout('> ', '  ', text, at, cols)
        got_rows = [sc.row(base + k) for k in range(len(want_rows)) if base + k < 40]
        if sc.errors:
            ok, why = False, sc.errors[0]
        elif len(want_rows) > 39:
            pass                                    # higher than the screen: the cases above
        elif got_rows != [r.rstrip() for r in want_rows] or any(sc.row(r) for r in range(base + len(want_rows), 40)):
            ok, why = False, 'the screen %r, want %r' % (got_rows, want_rows)
        elif (sc.r - base, sc.c) != cur or sc.full:
            ok, why = False, 'the cursor %r, want %r' % ((sc.r - base, sc.c), cur)
    if not ok:
        bad += 1
        if bad <= 3:
            print('  keys at random, round %d, %d columns: %s\n  keys %r' % (n, cols, why, keys))
check('keys at random: the screen shows the text, %d rounds' % ROUNDS, bad == 0, '%d rounds failed' % bad)


# --- a pipe ----------------------------------------------------------------------------------------

def piped(data, *args):
    r = subprocess.run([prog, '--chat'] + list(args), input=data, capture_output=True, timeout=60)
    return r.returncode, r.stdout


def got(*texts):
    return b''.join(b'> got ' + t.encode().hex().encode() + b'\n' for t in texts)


check('a pipe: lines', piped(b'one\n two \n\n') == (0, got('one', ' two ', '') + b'> \n'), piped(b'one\n two \n\n'))
check('a pipe: a last line without its end', piped(b'one\ntwo') == (0, got('one', 'two') + b'> \n'), piped(b'one\ntwo'))
check('a pipe: no input', piped(b'') == (0, b'> \n'), piped(b''))
check('a pipe: /quit', piped(b'one\n/quit\ntwo\n') == (0, got('one') + b'> '), piped(b'one\n/quit\ntwo\n'))
check('a pipe: a block', piped(b'"""\ndef f():\n    return 1\n"""\nnext\n') == (0, got('def f():\n    return 1', 'next') + b'> \n'),
      piped(b'"""\ndef f():\n    return 1\n"""\nnext\n'))
check('a pipe: a block on one line, and one that ends behind its text',
      piped(b'  """one"""  \n"""a\nb"""\n') == (0, got('one', 'a\nb') + b'> \n'), piped(b'  """one"""  \n"""a\nb"""\n'))
check('a pipe: a block that the end of the input ends', piped(b'"""\none\ntwo') == (0, got('"""\none\ntwo') + b'> \n'),
      piped(b'"""\none\ntwo'))
check('a pipe: a backslash is a backslash', piped(b'one\\\ntwo\n') == (0, got('one\\', 'two') + b'> \n'), piped(b'one\\\ntwo\n'))
long = b'x' * 200000
check('a pipe: a long line', piped(long + b'\nend\n') == (0, got(long.decode(), 'end') + b'> \n'))
check('a pipe: keys are no keys', piped(b'a\x01b\x1b[D\n') == (0, got('a\x01b\x1b[D') + b'> \n'), piped(b'a\x01b\x1b[D\n'))


# --- a terminal --------------------------------------------------------------------------------------

t = Term([prog, '--chat'])
check('a terminal: the prompt', t.expect(b'> '))
check('a terminal: the keys come one by one while it reads', t.wait_modes(KEYS), repr(t.modes()))
t.send(b'hi\x01o\r')
check('a terminal: a line with a key of the editor', t.expect(b'got 6f6869\r\n'), repr(t.seen))
check('a terminal: the next prompt', t.expect(b'> '))
t.send(b'/sl\t\r')
check('a terminal: an answer that takes long', t.expect(b'...'), repr(t.seen))
check('a terminal: the keys come one by one while it answers', t.modes() == KEYS, repr(t.modes()))
t.send(b'gone')
time.sleep(0.1)
t.send(b'\x03')
check('a terminal: Ctrl-C stops the answer', t.expect(b'(stopped)\r\n'), repr(t.seen))
check('a terminal: and the program goes on', t.expect(b'> ') and t.proc.poll() is None)
t.send(b'/slow\r')
check('a terminal: an answer again', t.expect(b'...'))
t.send(b'\x03ab')
check('a terminal: what is typed behind Ctrl-C is in the next line', t.expect(b'(stopped)\r\n') and t.expect(b'ab'), repr(t.seen))
t.send(b'c\r')
check('a terminal: and is read with it', t.expect(b'got 616263\r\n'), repr(t.seen))
t.expect(b'> ')
t.send(b'/slow\r\x03zz')
check('a terminal: Ctrl-C right behind Enter stops the answer', t.expect(b'(stopped)\r\n') and t.expect(b'> zz'), repr(t.seen))
t.send(b'\x15')
# no Ctrl-C falls between a text and its answer, or between an answer and
# the next prompt: the keys stay with the editor
lost = 0
for k in range(40):
    t.send(b'/slow\r')
    if k % 2 == 1:
        time.sleep(0.002 * (k % 7))
    t.send(b'\x03')
    if not t.expect(b'(stopped)\r\n', 6):
        lost += 1
        t.send(b'\x03')
        t.expect(b'(stopped)\r\n', 6)
check('a terminal: 40 times Ctrl-C behind Enter, and none is lost', lost == 0, '%d lost' % lost)
t.expect(b'> ')
t.send(b'/wait\r')
check('a terminal: whole lines in the middle of an answer', t.expect(b'whole lines\r\n') and t.wait_modes(LINES), repr(t.modes()))
t.send(b'a line\n')
check('a terminal: and a watch of the program\'s own', t.expect(b'a line\r\n') and t.expect(b'...') and t.modes() == KEYS, repr(t.modes()))
t.send(b'\x03')
check('a terminal: which Ctrl-C stops', t.expect(b'(stopped)\r\n') and t.expect(b'> '), repr(t.seen))
t.send(b'x\x03')
check('a terminal: Ctrl-C drops a line', t.expect(b'^C\r\r\n') and t.expect(b'> '), repr(t.seen))
t.send(b'\x03')
check('a terminal: Ctrl-C in an empty line', t.expect(b'^C\r\r\n') and t.expect(b'(again to end)\r\n'), repr(t.seen))
t.expect(b'> ')
t.send(b'\x03')
rc, same = t.end()
check('a terminal: Ctrl-C again ends the program', rc == 0, rc)
check('a terminal: its modes are those from before', same)

t = Term([prog, '--chat'], cols=33, rows=7)
t.expect(b'> ')
t.send(b'/size\r')
check('a terminal: its size', t.expect(b'size 33 7\r\n'), repr(t.seen))
t.expect(b'> ')
t.send(b'\x1b[200~two\nlines\x1b[201~')
time.sleep(0.1)
t.send(b'\r')
check('a terminal: a pasted text', t.expect(b'got 74776f0a6c696e6573\r\n'), repr(t.seen))
t.expect(b'> ')
t.send(b'\x04')
rc, same = t.end()
check('a terminal: Ctrl-D ends the program', rc == 0 and same, (rc, same))

# a terminal that knows no sequences: whole lines, as the terminal gives them
t = Term([prog, '--chat'], term='dumb')
check('a plain terminal: the prompt', t.expect(b'> '))
check('a plain terminal: whole lines', t.modes() == LINES, repr(t.modes()))
t.send(b'hey\n')
check('a plain terminal: a line', t.expect(b'got 686579\r\n'), repr(t.seen))
t.expect(b'> ')
t.send(b'\x04')
rc, same = t.end()
check('a plain terminal: the end of the input', rc == 0 and same, (rc, same))

# the file of the lines read
with tempfile.TemporaryDirectory() as d:
    path = os.path.join(d, 'lines')
    t = Term([prog, '--chat', '--keep', path])
    t.expect(b'> ')
    t.send(b'first\r')
    t.expect(b'got ')
    t.expect(b'> ')
    t.send(b'two\\\rlines \\ here\r')
    t.expect(b'got ')
    t.expect(b'> ')
    t.send(b'\x04')
    rc, same = t.end()
    text = open(path, 'rb').read() if os.path.exists(path) else None
    check('the file of the lines: one line for each text', text == b'first\ntwo\\nlines \\\\ here\n', repr(text))
    check('the file of the lines: only its owner reads it', text is not None and os.stat(path).st_mode & 0o777 == 0o600,
          oct(os.stat(path).st_mode) if text is not None else '')
    t = Term([prog, '--chat', '--keep', path])
    t.expect(b'> ')
    t.send(UP + UP + UP + b'\r')
    check('the file of the lines: Up finds a line of the last run', t.expect(b'got 6669727374\r\n'), repr(t.seen))
    t.expect(b'> ')
    t.send(b'\x12two' + b'\r')
    check('the file of the lines: a text of two lines comes back', t.expect(b'got ' + b'two\nlines \\ here'.hex().encode() + b'\r\n'),
          repr(t.seen))
    t.expect(b'> ')
    t.send(b'\x04')
    t.end()
    text = open(path, 'rb').read()
    check('the file of the lines: a line read again is added once more', text == b'first\ntwo\\nlines \\\\ here\nfirst\ntwo\\nlines \\\\ here\n',
          repr(text))
    open(path, 'wb').write(b''.join(b'line %d\n' % k for k in range(1500)) + b'bad \x1b[31m\x07 line\n')
    t = Term([prog, '--chat', '--keep', path])
    t.expect(b'> ')
    t.send(UP + b'\r')
    check('the file of the lines: no control characters come out of it', t.expect(b'got ' + b'bad [31m line'.hex().encode() + b'\r\n'),
          repr(t.seen))
    t.expect(b'> ')
    t.send(b'\x04')
    t.end()
    lines = open(path, 'rb').read().split(b'\n')
    check('the file of the lines: the last 1000 are kept', len(lines) == 1001 and lines[0] == b'line 501' and lines[-2] == b'bad [31m line',
          (len(lines), lines[0], lines[-2]))

# Ctrl-Z: the program stops with the terminal as it was, and goes on
t = Term([prog, '--chat'], own=True)
check('Ctrl-Z: the prompt', t.expect(b'> '))
t.send(b'ab')
t.expect(b'ab')
t.wait_modes(KEYS)
t.send(b'\x1a')
line = t.proc.stderr.readline()
check('Ctrl-Z: the program stops, and the terminal gives whole lines', line == b'stopped lines=1 shown=1\n', repr(line))
check('Ctrl-Z: it goes on with the line', t.expect(b'> ab'), repr(t.seen))
check('Ctrl-Z: the keys come one by one again', t.wait_modes(KEYS), repr(t.modes()))
t.send(b'c\r')
check('Ctrl-Z: the line is read', t.expect(b'got 616263\r\n'), repr(t.seen))
t.expect(b'> ')
t.send(b'/slow\r')
t.expect(b'...')
t.send(b'\x1a')
line = t.proc.stderr.readline()
check('Ctrl-Z in an answer: the program stops', line == b'stopped lines=1 shown=1\n', repr(line))
check('Ctrl-Z in an answer: it goes on', t.expect(b'...'), repr(t.seen))
t.send(b'\x03')
check('Ctrl-Z in an answer: Ctrl-C still stops it', t.expect(b'(stopped)\r\n'), repr(t.seen))
t.expect(b'> ')
t.send(b'\x04')
rc, same = t.end()
line = t.proc.stderr.readline()
check('Ctrl-Z: the end, with whole lines again', rc == 0 and same and line == b'ended lines=1 shown=1\n', (rc, same, line))

print(f'lineedit: {count - fails} of {count} checks passed')
sys.exit(1 if fails else 0)
