// src/count.al: counting the lines and words of a text.
//
// The functions of a file start with its name (count_), so that the
// names of several files never clash when they are imported together.

import "lib/str.al"

// true for a space, a tab or a line end.
fn count_is_space(c: i64) (r: bool) {
    mut r = c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

// The lines and the words of the bytes.  in_word carries a word that the
// bytes before have begun; the third result says whether the bytes end
// inside a word, for the next call.
fn count_text(bytes: [u8], in_word: bool) (lines: i64, words: i64, inside: bool) {
    mut lines = 0
    mut words = 0
    mut inside = in_word
    for c in bytes {
        if c == '\n' {
            mut lines = lines + 1
        }
        if count_is_space(c) {
            mut inside = false
        } else {
            if !inside {
                mut words = words + 1
            }
            mut inside = true
        }
    }
    return
}

// The tests of this file: parser --test src/count.al runs them, and so
// does tests/run.sh.  A build leaves them out.

test fn empty() {
    let (l, w, i) = count_text(str_bytes(""), false)
    assert(l == 0 && w == 0 && !i)
}

test fn words_and_lines() {
    let (l, w, i) = count_text(str_bytes("one two\n"), false)
    assert(l == 1 && w == 2 && !i)
    let (l2, w2, i2) = count_text(str_bytes("  spaced   out  \n\nthree\n"), false)
    assert(l2 == 3 && w2 == 3 && !i2)
}

// a word cut between two calls counts once
test fn word_across_calls() {
    let (l1, w1, i1) = count_text(str_bytes("hel"), false)
    let (l2, w2, i2) = count_text(str_bytes("lo world\n"), i1)
    assert(i1 && w1 + w2 == 2 && !i2)
}
