// The LLM library (lib/llm): what a byte-level tokenizer does before
// its BPE (GLM, Qwen, Llama 3, GPT-2 and their like), for tokenizer.al.
//
// Such a tokenizer.json splits the text into pieces with a regular
// expression, writes every byte of a piece as a character of its own (a
// printable one for each of the 256 bytes), and merges within a piece.
// The library has the expressions it knows as code (bl_next), and takes
// the texts of the vocabulary back to their bytes (bl_to_bytes), so that
// it works on the bytes of the text itself.
//
//   bl_setup(pre)        which expression the pre-tokenizer of the file
//                        has (pre: its JSON); the program stops when it is
//                        none of these
//   bl_next(s, p)        where the piece of s that starts at p ends
//   bl_to_bytes(t)       the text t of a token as its bytes, in place:
//                        their number, or -1 when it has a character that
//                        stands for no byte
//
// The expressions:
//
//   cl100k (GLM, Llama 3)
//     (?i:'s|'t|'re|'ve|'m|'ll|'d) | [^\r\n\p{L}\p{N}]?\p{L}+ | \p{N}{1,3}
//     |  ?[^\s\p{L}\p{N}]+[\r\n]* | \s*[\r\n]+ | \s+(?!\S) | \s+
//   Qwen: the same with \p{N} for \p{N}{1,3}
//   Qwen 3.5: Qwen's with marks in words and not in signs:
//     ... | [^\r\n\p{L}\p{N}]?[\p{L}\p{M}]+ | \p{N}
//     |  ?[^\s\p{L}\p{M}\p{N}]+[\r\n]* | ...
//   GPT-2 (ByteLevel with use_regex)
//     's|'t|'re|'ve|'m|'ll|'d |  ?\p{L}+ |  ?\p{N}+ |  ?[^\s\p{L}\p{N}]+
//     | \s+(?!\S) | \s+
//   GPT-4o (o200k; Llama 4, Muse Glimmer): words by their capitals, with
//   the endings of English behind them
//     [^\r\n\p{L}\p{N}]?[\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]*[\p{Ll}\p{Lm}\p{Lo}\p{M}]+
//       (?i:'s|'t|'re|'ve|'m|'ll|'d)?
//     | [^\r\n\p{L}\p{N}]?[\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]+[\p{Ll}\p{Lm}\p{Lo}\p{M}]*
//       (?i:'s|'t|'re|'ve|'m|'ll|'d)?
//     | \p{N}{1,3} |  ?[^\s\p{L}\p{N}]+[\r\n/]* | \s*[\r\n]+ | \s+(?!\S) | \s+
//
// At every place the first of the alternatives that matches is taken, as
// the library of regular expressions does (not the longest).  Letters,
// numbers, white space and marks are those of unicode.al.

import "lib/llm/unicode.al"

const BL_OTHER = 0
const BL_LETTER = 1
const BL_NUMBER = 2
const BL_SPACE = 3
const BL_MARK = 4       // only when the expression names \p{M} (g_bl_marks)

let g_bl_split: i64 = 0     // 0: the whole text is one piece
let g_bl_ci: i64 = 0        // 1: 's, 't ... in capitals too
let g_bl_lead: i64 = 0      // 1: a word may begin with any one character that
                            // is no letter, number, \r or \n; 0: with a space
let g_bl_digits: i64 = 0    // the most numbers of a piece; 0: any number of
                            // them, and a space before them
let g_bl_lines: i64 = 0     // 1: \r and \n end a piece of signs, and
                            // white space up to its last \r or \n is a piece
let g_bl_marks: i64 = 0     // 1: marks are part of words and not signs
let g_bl_case: i64 = 0      // 1: the words of GPT-4o, by their capitals (bl_case)
let g_bl_slash: i64 = 0     // 1: a / ends a piece of signs as \r and \n do
let g_u8_len: i64 = 0       // the bytes of the character utf8_at read

// The code of the character of s at p, with its bytes in g_u8_len; a byte
// that begins no character of UTF-8 counts as a character of its own
// (its code plus 0x110000, so that it is no letter, number or space).
fn utf8_at(s: [u8], p: i64) (r: i64) {
    let c: i64 = s[p]
    mut g_u8_len = 1
    mut r = c
    if c >= 128 {
        let n: i64 = 0
        let v: i64 = 0
        if c >= 194 && c <= 223 {
            mut n = 2
            mut v = c & 31
        } else if c >= 224 && c <= 239 {
            mut n = 3
            mut v = c & 15
        } else if c >= 240 && c <= 244 {
            mut n = 4
            mut v = c & 7
        }
        mut r = c + 1114112
        if n > 0 && p + n <= s.len {
            let ok: i64 = 1
            let k: i64 = 1
            while k < n {
                let d: i64 = s[p + k]
                if d < 128 || d > 191 {
                    mut ok = 0
                }
                mut v = v * 64 + (d & 63)
                mut k = k + 1
            }
            if ok == 1 {
                mut r = v
                mut g_u8_len = n
            }
        }
    }
}

fn bl_class(c: i64) (r: i64) {
    mut r = BL_OTHER
    if uni_space(c) == 1 {
        mut r = BL_SPACE
    } else if uni_letter(c) == 1 {
        mut r = BL_LETTER
    } else if uni_number(c) == 1 {
        mut r = BL_NUMBER
    } else if g_bl_marks == 1 && uni_mark(c) == 1 {
        mut r = BL_MARK
    }
}

// The class of the character of s at p (g_u8_len its bytes), or -1 at the
// end of s.
fn bl_at(s: [u8], p: i64) (r: i64) {
    mut r = -1
    mut g_u8_len = 0
    if p < s.len {
        mut r = bl_class(utf8_at(s, p))
    }
}

// The byte of s at p as a small letter when capitals count as such, or
// -1 at the end.
fn bl_low(s: [u8], p: i64) (r: i64) {
    mut r = -1
    if p < s.len {
        mut r = s[p]
        if g_bl_ci == 1 && r >= 65 && r <= 90 {
            mut r = r + 32
        }
    }
}

// Where the run of characters of class cl that starts at p ends.
fn bl_run(s: [u8], p: i64, cl: i64) (r: i64) {
    mut r = p
    while bl_at(s, r) == cl {
        mut r = r + g_u8_len
    }
}

// 1 when the class cl is of a word: a letter, or a mark (only there when
// marks are part of words).
fn bl_wordy(cl: i64) (r: i64) {
    mut r = 0
    if cl == BL_LETTER || cl == BL_MARK {
        mut r = 1
    }
}

// Where the run of letters and marks that starts at p ends.
fn bl_word(s: [u8], p: i64) (r: i64) {
    mut r = p
    while bl_wordy(bl_at(s, r)) == 1 {
        mut r = r + g_u8_len
    }
}

// === The words of GPT-4o ===
//
// A word is one character that may lead it (no letter, number, \r or
// \n), or none, then by the first of these that matches: capitals and
// letters of both kinds as many as there are, then small letters and
// letters of both kinds, at least one (CASE_LOW); or capitals and letters
// of both kinds, at least one, then small letters and letters of both
// kinds (CASE_HIGH); then 's, 't, 're, 've, 'm, 'll or 'd, if it is there,
// in capitals too.  Letters of both kinds are those of scripts without
// capitals and the marks.  As the expression backtracks, the first form
// ends its capitals at the last letter of both kinds among them, when no
// small letter follows them.

const CASE_UPPER = 1        // \p{Lu}, \p{Lt}
const CASE_LOWER = 2        // \p{Ll}
const CASE_BOTH = 3         // \p{Lm}, \p{Lo}, \p{M}
const CASE_LOW = 1          // [U]*[L]+
const CASE_HIGH = 2         // [U]+[L]*

// CASE_* of the character of s at p (its bytes in g_u8_len), 0 for
// another one or the end.
fn bl_case_at(s: [u8], p: i64) (r: i64) {
    mut r = 0
    mut g_u8_len = 0
    if p < s.len {
        let c: i64 = utf8_at(s, p)
        if uni_letter(c) == 1 {
            if uni_upper(c) == 1 {
                mut r = CASE_UPPER
            } else if uni_lower(c) == 1 {
                mut r = CASE_LOWER
            } else {
                mut r = CASE_BOTH
            }
        } else if uni_mark(c) == 1 {
            mut r = CASE_BOTH
        }
    }
}

// Where a word of the form form (CASE_LOW, CASE_HIGH) that starts at q
// ends, before its ending of English; -1 when there is none.
fn bl_case_word(s: [u8], q: i64, form: i64) (r: i64) {
    // the capitals and letters of both kinds, and the last of both kinds
    let e: i64 = q
    let both: i64 = -1
    let k: i64 = bl_case_at(s, e)
    while k == CASE_UPPER || k == CASE_BOTH {
        if k == CASE_BOTH {
            mut both = e
        }
        mut e = e + g_u8_len
        mut k = bl_case_at(s, e)
    }
    mut r = -1
    let start: i64 = -1
    if form == CASE_LOW {
        if k == CASE_LOWER {
            mut start = e
        } else {
            mut start = both
        }
    } else if e > q {
        mut start = e
    }
    if start >= 0 {
        mut r = start
        mut k = bl_case_at(s, r)
        while k == CASE_LOWER || k == CASE_BOTH {
            mut r = r + g_u8_len
            mut k = bl_case_at(s, r)
        }
    }
}

// Where the word of GPT-4o that starts at p (whose character has the
// class cl, l0 bytes and the first byte c0) ends, its ending included;
// -1 when no word starts there.
fn bl_case(s: [u8], p: i64, cl: i64, l0: i64, c0: i64) (r: i64) {
    let c: i64 = utf8_at(s, p)
    let letter: i64 = uni_letter(c)
    let mark: i64 = uni_mark(c)
    mut r = -1
    if letter == 1 {
        mut r = bl_case_word(s, p, CASE_LOW)
        if r < 0 {
            mut r = bl_case_word(s, p, CASE_HIGH)
        }
    } else if cl != BL_NUMBER && c0 != '\r' && c0 != '\n' {
        // the character may lead the word
        mut r = bl_case_word(s, p + l0, CASE_LOW)
        if r < 0 && mark == 1 {
            mut r = bl_case_word(s, p, CASE_LOW)
        }
        if r < 0 {
            mut r = bl_case_word(s, p + l0, CASE_HIGH)
        }
    }
    if r >= 0 && r < s.len && s[r] == '\'' {
        let a: i64 = bl_low(s, r + 1)
        let b: i64 = bl_low(s, r + 2)
        if a == 's' || a == 't' || a == 'm' || a == 'd' {
            mut r = r + 2
        } else if (a == 'r' && b == 'e') || (a == 'v' && b == 'e') || (a == 'l' && b == 'l') {
            mut r = r + 3
        }
    }
}

// Where the piece of s that starts at p (below s.len) ends.
fn bl_next(s: [u8], p: i64) (r: i64) {
    if g_bl_split == 0 {
        return s.len
    }
    let cl: i64 = bl_at(s, p)
    let l0: i64 = g_u8_len
    let c0: i64 = s[p]
    if g_bl_case == 1 {
        mut r = bl_case(s, p, cl, l0, c0)
        if r >= 0 {
            return
        }
    }
    // 's 't 're 've 'm 'll 'd
    if c0 == '\'' && g_bl_case == 0 {
        let a: i64 = bl_low(s, p + 1)
        let b: i64 = bl_low(s, p + 2)
        if a == 's' || a == 't' || a == 'm' || a == 'd' {
            return p + 2
        }
        if (a == 'r' && b == 'e') || (a == 'v' && b == 'e') || (a == 'l' && b == 'l') {
            return p + 3
        }
    }
    // letters (and marks), after one character that is none (or after a
    // space); a word that starts with a mark is the same whether the
    // mark leads or not
    let q: i64 = -1
    if g_bl_case == 1 {
        // (no word starts here)
    } else if bl_wordy(cl) == 1 {
        mut q = p
    } else if g_bl_lead == 1 {
        if cl != BL_NUMBER && c0 != '\r' && c0 != '\n' {
            mut q = p + l0
        }
    } else if c0 == ' ' {
        mut q = p + 1
    }
    if q >= 0 {
        if bl_wordy(bl_at(s, q)) == 1 {
            return bl_word(s, q)
        }
    }
    // numbers
    if g_bl_digits > 0 {
        if cl == BL_NUMBER {
            mut r = p + l0
            let k: i64 = 1
            while k < g_bl_digits && bl_at(s, r) == BL_NUMBER {
                mut r = r + g_u8_len
                mut k = k + 1
            }
            return
        }
    } else {
        mut q = p
        if c0 == ' ' {
            mut q = p + 1
        }
        if bl_at(s, q) == BL_NUMBER {
            return bl_run(s, q, BL_NUMBER)
        }
    }
    // signs, after a space or not, and the ends of lines behind them
    mut q = p
    if c0 == ' ' {
        mut q = p + 1
    }
    if bl_at(s, q) == BL_OTHER {
        mut r = bl_run(s, q, BL_OTHER)
        if g_bl_lines == 1 {
            while r < s.len && (s[r] == '\r' || s[r] == '\n' || (s[r] == '/' && g_bl_slash == 1)) {
                mut r = r + 1
            }
        }
        return
    }
    // white space: up to its last \r or \n; else all but its last
    // character when something follows; else all
    let e: i64 = p
    let last: i64 = p       // where its last character starts
    let line: i64 = -1   // behind its last \r or \n
    let n: i64 = 0
    while bl_at(s, e) == BL_SPACE {
        mut last = e
        if s[e] == '\r' || s[e] == '\n' {
            mut line = e + 1
        }
        mut e = e + g_u8_len
        mut n = n + 1
    }
    if n == 0 {
        // (no alternative takes it: one character alone)
        return p + l0
    }
    if g_bl_lines == 1 && line >= 0 {
        return line
    }
    if e < s.len && n >= 2 {
        return last
    }
    mut r = e
}

// Which expression the pre-tokenizer has: pre is its JSON (as it stands
// in tokenizer.json, with the backslashes of JSON).
fn bl_setup(pre: [u8]) (r: i64) {
    mut r = 0
    mut g_bl_split = 0
    mut g_bl_ci = 0
    mut g_bl_lead = 0
    mut g_bl_digits = 0
    mut g_bl_lines = 0
    mut g_bl_marks = 0
    mut g_bl_case = 0
    mut g_bl_slash = 0
    let rx: i64 = find_text(pre, 0, "\"Regex\"")
    if rx >= 0 {
        mut g_bl_split = 1
        // the expressions the library knows, by their parts
        if find_text(pre, rx, "'s|'t|'re|'ve|'m|'ll|'d") < 0 || find_text(pre, rx, "\\\\s+(?!\\\\S)|\\\\s+") < 0 {
            mut r = fail("the tokenizer splits the text by a regular expression the library does not have")
        }
        if find_text(pre, rx, "(?i:") >= 0 {
            mut g_bl_ci = 1
        }
        if find_text(pre, rx, "[^\\\\r\\\\n\\\\p{L}\\\\p{N}]?\\\\p{L}+") >= 0 {
            mut g_bl_lead = 1
        } else if find_text(pre, rx, "[^\\\\r\\\\n\\\\p{L}\\\\p{N}]?[\\\\p{Lu}\\\\p{Lt}\\\\p{Lm}\\\\p{Lo}\\\\p{M}]*[\\\\p{Ll}\\\\p{Lm}\\\\p{Lo}\\\\p{M}]+") >= 0 {
            // GPT-4o: words by their capitals, marks in them (and in signs)
            if find_text(pre, rx, "[^\\\\r\\\\n\\\\p{L}\\\\p{N}]?[\\\\p{Lu}\\\\p{Lt}\\\\p{Lm}\\\\p{Lo}\\\\p{M}]+[\\\\p{Ll}\\\\p{Lm}\\\\p{Lo}\\\\p{M}]*") < 0 || find_text(pre, rx, " ?[^\\\\s\\\\p{L}\\\\p{N}]+") < 0 {
                mut r = fail("the tokenizer splits the text by a regular expression the library does not have")
            }
            mut g_bl_lead = 1
            mut g_bl_case = 1
        } else if find_text(pre, rx, "[^\\\\r\\\\n\\\\p{L}\\\\p{N}]?[\\\\p{L}\\\\p{M}]+") >= 0 {
            // Qwen 3.5: marks in words, and so not in signs
            if find_text(pre, rx, " ?[^\\\\s\\\\p{L}\\\\p{M}\\\\p{N}]+") < 0 {
                mut r = fail("the tokenizer splits the text by a regular expression the library does not have")
            }
            mut g_bl_lead = 1
            mut g_bl_marks = 1
        } else if find_text(pre, rx, " ?\\\\p{L}+") < 0 {
            mut r = fail("the tokenizer splits the text by a regular expression the library does not have")
        }
        if find_text(pre, rx, "\\\\p{N}{1,3}") >= 0 {
            mut g_bl_digits = 3
        } else if find_text(pre, rx, " ?\\\\p{N}+") >= 0 {
            mut g_bl_digits = 0
        } else if find_text(pre, rx, "|\\\\p{N}|") >= 0 {
            mut g_bl_digits = 1
        } else {
            mut r = fail("the tokenizer splits the text by a regular expression the library does not have")
        }
        if find_text(pre, rx, "[\\\\r\\\\n]*|\\\\s*[\\\\r\\\\n]+") >= 0 {
            mut g_bl_lines = 1
        } else if find_text(pre, rx, "[\\\\r\\\\n/]*|\\\\s*[\\\\r\\\\n]+") >= 0 {
            mut g_bl_lines = 1
            mut g_bl_slash = 1
        }
    } else {
        // ByteLevel alone: GPT-2's expression unless use_regex is false
        let ur: i64 = find_text(pre, 0, "\"use_regex\"")
        let on: i64 = 1
        if ur >= 0 {
            let v: i64 = find_byte(pre, ur + 11, ':')
            if v >= 0 {
                let w: i64 = v + 1
                while w < pre.len && (pre[w] == ' ' || pre[w] == '\n' || pre[w] == '\r' || pre[w] == '\t') {
                    mut w = w + 1
                }
                if w < pre.len && pre[w] == 'f' {
                    mut on = 0
                }
            }
        }
        mut g_bl_split = on
    }
    if find_text(pre, 0, "\"add_prefix_space\": true") >= 0 || find_text(pre, 0, "\"add_prefix_space\":true") >= 0 {
        mut r = fail("a tokenizer that puts a space before the text (add_prefix_space) is not one the library has")
    }
    mut r = 0
}

// The byte that the character with the code c stands for in the texts of
// a byte-level vocabulary, or -1: the printable characters of Latin-1
// stand for themselves, and the 68 other bytes are the characters from
// U+0100 on, in their order.
fn bl_byte(c: i64) (r: i64) {
    mut r = -1
    if (c >= 33 && c <= 126) || (c >= 161 && c <= 172) || (c >= 174 && c <= 255) {
        mut r = c
    } else if c >= 256 && c < 256 + 68 {
        let k: i64 = c - 256
        if k < 33 {
            mut r = k
        } else if k < 67 {
            mut r = 127 + k - 33
        } else {
            mut r = 173
        }
    }
}

// The text t of a token of a byte-level vocabulary as its bytes, at the
// start of t: their number, or -1 (and t as it was) when a character of
// it stands for no byte.
fn bl_to_bytes(t: [u8]) (r: i64) {
    let p: i64 = 0
    mut r = 0
    while p < t.len {
        if bl_byte(utf8_at(t, p)) < 0 {
            return -1
        }
        mut p = p + g_u8_len
    }
    mut p = 0
    while p < t.len {
        let b: i64 = bl_byte(utf8_at(t, p))
        mut p = p + g_u8_len
        mut t[r] = b
        mut r = r + 1
    }
}
