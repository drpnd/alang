// src/count.al: counting the lines and words of a text.
//
// The functions of a file start with its name (count_), so that the
// names of several files never clash when they are imported together.

// 1 for a space, a tab or a line end.
fn count_is_space(c: i64) (r: i64) {
    mut r = 0
    if c == ' ' {
        mut r = 1
    }
    if c == 9 {
        mut r = 1
    }
    if c == 10 {
        mut r = 1
    }
    if c == 13 {
        mut r = 1
    }
}

// The lines and the words of the n bytes at p.  in_word carries a word
// that the bytes before p have begun (0 or 1); the third result says
// whether p + n ends inside a word, for the next call.
fn count_text(p: i64, n: i64, in_word: i64) (lines: i64, words: i64, inside: i64) {
    mut lines = 0
    mut words = 0
    mut inside = in_word
    for i in 0..n {
        let c: i64 = __byte_load(p, i)
        if c == 10 {
            mut lines = lines + 1
        }
        if count_is_space(c) == 1 {
            mut inside = 0
        } else {
            if inside == 0 {
                mut words = words + 1
            }
            mut inside = 1
        }
    }
    return
}
