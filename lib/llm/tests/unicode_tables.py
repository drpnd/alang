#!/usr/bin/env python3
"""Write lib/llm/unicode.al: which characters are letters, numbers and
marks, and which letters are capitals and small letters, as the
tokenizers library takes them (its regular expressions' \\p{L}, \\p{N},
\\p{M}, [\\p{Lu}\\p{Lt}] and \\p{Ll}), so that the library's tokenizer
splits a text where tokenizers does.

    unicode_tables.py [OUT]        (OUT: lib/llm/unicode.al)

Every character is asked of the tokenizers library that is installed
(pip install tokenizers), so the tables are of its version of Unicode.
"""
import os
import sys

from tokenizers import Regex, normalizers


def classify(pattern):
    cps = [c for c in range(2, 0x110000) if not 0xD800 <= c <= 0xDFFF]
    text = "".join(chr(c) + "\x00" for c in cps)
    parts = normalizers.Replace(Regex(pattern), "\x01").normalize_str(text).split("\x00")
    assert len(parts) == len(cps) + 1
    return [c for c, p in zip(cps, parts) if p == "\x01"]


def ranges(hit):
    r = []
    for c in hit:
        if r and r[-1][1] == c:
            r[-1][1] = c + 1
        else:
            r.append([c, c + 1])
    return r


def table(name, what, rs):
    """The ranges as texts of numbers: for every range how far it starts
    behind the end of the one before, and how many characters it has."""
    nums = []
    last = 0
    for a, b in rs:
        nums += [a - last, b - a]
        last = b
    lines = []
    cur = ""
    for n in nums:
        t = str(n)
        if len(cur) + len(t) + 1 > 88:
            lines.append(cur)
            cur = ""
        cur += (" " if cur else "") + t
    lines.append(cur)
    out = [f"// {what}: {sum(b - a for a, b in rs)} characters in {len(rs)} ranges.",
           f"fn {name}() (r: [i64]) {{",
           f"    let t: [i64] = make([i64], {len(rs) * 2})",
           "    let n: i64 = 0"]
    for line in lines:
        out.append(f'    mut n = uni_ranges(t, n, "{line}")')
    out += ["    mut r = t", "}", ""]
    return "\n".join(out)


def main():
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..")
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(root, "lib", "llm", "unicode.al")
    letters = ranges(classify(r"\p{L}"))
    numbers = ranges(classify(r"\p{N}"))
    marks = ranges(classify(r"\p{M}"))
    upper = ranges(classify(r"[\p{Lu}\p{Lt}]"))
    lower = ranges(classify(r"\p{Ll}"))
    if marks[0][0] < 768:
        raise SystemExit("unicode_tables.py: a mark below U+0300, which uni_mark takes for none")
    spaces = classify(r"\s")
    want = [9, 10, 11, 12, 13, 32, 0x85, 0xA0, 0x1680] + list(range(0x2000, 0x200B)) + [0x2028, 0x2029, 0x202F, 0x205F, 0x3000]
    if spaces != want:
        raise SystemExit(f"unicode_tables.py: the white space of tokenizers is not what uni_space has: {spaces}")
    head = '''// The LLM library (lib/llm): letters, numbers and white space of
// Unicode, and the marks, as the regular expressions of the tokenizers
// library have them (\\\\p{L}, \\\\p{N}, \\\\s, \\\\p{M}), for the tokenizer
// (bytelevel.al).
//
// Written by lib/llm/tests/unicode_tables.py, which asks the tokenizers
// library about every character; do not edit the tables by hand.
//
//   uni_letter(c)   1 when the character with the code c is a letter
//   uni_number(c)   1 when it is a number (a digit or another numeral)
//   uni_space(c)    1 when it is white space
//   uni_mark(c)     1 when it is a mark (an accent or another character
//                   that goes with the one before it)
//   uni_upper(c)    1 when it is a capital letter (\\p{Lu}, and \\p{Lt},
//                   such as Dz)
//   uni_lower(c)    1 when it is a small letter (\\p{Ll}); a letter that
//                   is neither (\\p{Lm}, \\p{Lo}: of scripts without
//                   capitals) counts as both in the expression of GPT-4o
//                   (bytelevel.al)

let g_uni_letters: [i64]    // ranges: first and behind the last, ascending
let g_uni_numbers: [i64]
let g_uni_marks: [i64]
let g_uni_upper: [i64]
let g_uni_lower: [i64]

// The numbers of the text s (for every range: how far it starts behind
// the end of the one before, and its length) as ranges into t from n on:
// the next n.
fn uni_ranges(t: [i64], n: i64, s: string) (r: i64) {
    let v: [u8] = view([u8], s, __str_len(s))
    let last: i64 = 0
    if n > 0 {
        mut last = t[n - 1]
    }
    let i: i64 = 0
    let k: i64 = 0
    let x: i64 = 0
    let have: i64 = 0
    while i <= v.len {
        let c: i64 = 32
        if i < v.len {
            mut c = v[i]
        }
        if c >= '0' && c <= '9' {
            mut x = x * 10 + c - '0'
            mut have = 1
        } else if have == 1 {
            if k % 2 == 0 {
                mut t[n] = last + x
            } else {
                mut t[n] = t[n - 1] + x
                mut last = t[n]
            }
            mut n = n + 1
            mut k = k + 1
            mut x = 0
            mut have = 0
        }
        mut i = i + 1
    }
    mut r = n
}

// 1 when c is in one of the ranges of t.
fn uni_in(t: [i64], c: i64) (r: i64) {
    let lo: i64 = 0
    let hi: i64 = t.len / 2
    mut r = 0
    while lo < hi {
        let mid: i64 = (lo + hi) / 2
        if c < t[mid * 2] {
            mut hi = mid
        } else if c >= t[mid * 2 + 1] {
            mut lo = mid + 1
        } else {
            mut r = 1
            mut lo = hi
        }
    }
}

fn uni_letter(c: i64) (r: i64) {
    if c < 128 {
        mut r = 0
        if (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') {
            mut r = 1
        }
        return
    }
    if g_uni_letters.len == 0 {
        mut g_uni_letters = uni_letter_table()
    }
    mut r = uni_in(g_uni_letters, c)
}

fn uni_number(c: i64) (r: i64) {
    if c < 128 {
        mut r = 0
        if c >= '0' && c <= '9' {
            mut r = 1
        }
        return
    }
    if g_uni_numbers.len == 0 {
        mut g_uni_numbers = uni_number_table()
    }
    mut r = uni_in(g_uni_numbers, c)
}

fn uni_space(c: i64) (r: i64) {
    mut r = 0
    if (c >= 9 && c <= 13) || c == 32 || c == 133 || c == 160 || c == 5760 || (c >= 8192 && c <= 8202) || c == 8232 || c == 8233 || c == 8239 || c == 8287 || c == 12288 {
        mut r = 1
    }
}

fn uni_mark(c: i64) (r: i64) {
    mut r = 0
    if c < 768 {
        return
    }
    if g_uni_marks.len == 0 {
        mut g_uni_marks = uni_mark_table()
    }
    mut r = uni_in(g_uni_marks, c)
}

fn uni_upper(c: i64) (r: i64) {
    if c < 128 {
        mut r = 0
        if c >= 'A' && c <= 'Z' {
            mut r = 1
        }
        return
    }
    if g_uni_upper.len == 0 {
        mut g_uni_upper = uni_upper_table()
    }
    mut r = uni_in(g_uni_upper, c)
}

fn uni_lower(c: i64) (r: i64) {
    if c < 128 {
        mut r = 0
        if c >= 'a' && c <= 'z' {
            mut r = 1
        }
        return
    }
    if g_uni_lower.len == 0 {
        mut g_uni_lower = uni_lower_table()
    }
    mut r = uni_in(g_uni_lower, c)
}

'''
    with open(out, "w") as f:
        f.write(head)
        f.write(table("uni_letter_table", "The letters", letters))
        f.write("\n")
        f.write(table("uni_number_table", "The numbers", numbers))
        f.write("\n")
        f.write(table("uni_mark_table", "The marks", marks))
        f.write("\n")
        f.write(table("uni_upper_table", "The capitals", upper))
        f.write("\n")
        f.write(table("uni_lower_table", "The small letters", lower))
    return 0


if __name__ == "__main__":
    sys.exit(main())
