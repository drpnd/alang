#!/bin/bash
# Writes lib/bot_page.al from lib/bot_page.html: the chat page that
# lib/bot.al serves, as a function that adds its text to a buffer, so
# that a program with a bot needs no file beside it.  Run it after every
# change to bot_page.html; lib/tests/run.sh checks that it was (--check
# writes nothing and fails when bot_page.al is not what it would write).
#
#   bash lib/bot_embed.sh [--check]
HERE="$(cd "$(dirname "$0")" && pwd)"
python3 - "$HERE/bot_page.html" "$HERE/bot_page.al" "$1" <<'PY'
import sys
src, dst, mode = sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else ''
out = ['// lib/bot_page.al: the chat page of lib/bot.al.  lib/bot_embed.sh wrote',
       '// this file from lib/bot_page.html: change that one, and run the script.',
       '',
       'import "lib/buf.al"',
       '',
       '// The page at the end of b, with title (plain text) as its title.',
       'fn bot_page(b: *Buf, title: [u8]) (r: i64) {']


def lit(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'


for line in open(src, encoding='ascii').read().split('\n'):
    parts = line.split('@TITLE@')
    for i, part in enumerate(parts):
        last = i == len(parts) - 1
        if last:
            out.append('    mut r = buf_str(b, ' + lit(part)[:-1] + '\\n")')
        else:
            if part:
                out.append('    mut r = buf_str(b, ' + lit(part) + ')')
            out.append('    mut r = bot_page_text(b, title)')
out += ['}', '',
        '// Text as it stands in HTML: & < > and the quotes escaped.',
        'fn bot_page_text(b: *Buf, t: [u8]) (r: i64) {',
        '    mut r = 1',
        '    for c in t {',
        "        if c == '&' {",
        '            mut r = buf_str(b, "&amp;")',
        "        } else if c == '<' {",
        '            mut r = buf_str(b, "&lt;")',
        "        } else if c == '>' {",
        '            mut r = buf_str(b, "&gt;")',
        "        } else if c == '\"' {",
        '            mut r = buf_str(b, "&quot;")',
        '        } else if c == 39 {',
        '            mut r = buf_str(b, "&#39;")',
        '        } else {',
        '            mut r = buf_byte(b, c)',
        '        }',
        '    }',
        '}', '']
text = '\n'.join(out)
if mode == '--check':
    try:
        same = open(dst).read() == text
    except OSError:
        same = False
    if not same:
        print('lib/bot_page.al is not what lib/bot_embed.sh writes from lib/bot_page.html: run it')
        sys.exit(1)
else:
    open(dst, 'w').write(text)
PY
