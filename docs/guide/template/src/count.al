// src/count.al: counting the lines and words of a text.
//
// The functions of a file start with its name (count_), so that the
// names of several files never clash when they are imported together.

// true for a space, a tab or a line end.
fn count_is_space(c: i64) (r: bool) {
    mut r = c == ' ' || c == 9 || c == 10 || c == 13
}

// The lines and the words of the bytes.  in_word carries a word that the
// bytes before have begun; the third result says whether the bytes end
// inside a word, for the next call.
fn count_text(bytes: [u8], in_word: bool) (lines: i64, words: i64, inside: bool) {
    mut lines = 0
    mut words = 0
    mut inside = in_word
    for c in bytes {
        if c == 10 {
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
