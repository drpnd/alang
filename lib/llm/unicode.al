// The LLM library (lib/llm): letters, numbers and white space of
// Unicode, and the marks, as the regular expressions of the tokenizers
// library have them (\\p{L}, \\p{N}, \\s, \\p{M}), for the tokenizer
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
//   uni_upper(c)    1 when it is a capital letter (\p{Lu}, and \p{Lt},
//                   such as Dz)
//   uni_lower(c)    1 when it is a small letter (\p{Ll}); a letter that
//                   is neither (\p{Lm}, \p{Lo}: of scripts without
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

// The letters: 141028 characters in 677 ranges.
fn uni_letter_table() (r: [i64]) {
    let t: [i64] = make([i64], 1354)
    let n: i64 = 0
    mut n = uni_ranges(t, n, "65 26 6 26 47 1 10 1 4 1 5 23 1 31 1 458 4 12 14 5 7 1 1 1 129 5 1 2 2 4 1 1 6 1 1 3 1 1")
    mut n = uni_ranges(t, n, "1 20 1 83 1 139 8 166 1 38 2 1 6 41 71 27 4 4 45 43 35 2 1 99 1 1 15 2 7 2 10 3 2 1 16 1")
    mut n = uni_ranges(t, n, "1 30 29 89 11 1 24 33 9 2 4 1 5 22 4 1 9 1 3 1 23 25 7 11 5 24 1 6 17 42 58 54 3 1 18 1")
    mut n = uni_ranges(t, n, "7 10 15 16 4 8 2 2 2 22 1 7 1 1 3 4 3 1 16 1 13 2 1 3 14 2 10 1 8 6 4 2 2 22 1 7 1 2 1 2")
    mut n = uni_ranges(t, n, "1 2 31 4 1 1 19 3 16 9 1 3 1 22 1 7 1 2 1 5 3 1 18 1 15 2 23 1 11 8 2 2 2 22 1 7 1 2 1 5")
    mut n = uni_ranges(t, n, "3 1 30 2 1 3 15 1 17 1 1 6 3 3 1 4 3 2 1 1 1 2 3 2 3 3 3 12 22 1 52 8 1 3 1 23 1 16 3 1")
    mut n = uni_ranges(t, n, "26 3 2 1 2 2 30 1 4 8 1 3 1 23 1 10 1 5 3 1 31 2 1 2 15 2 17 9 1 3 1 41 2 1 16 1 5 3 8 3")
    mut n = uni_ranges(t, n, "24 6 5 18 3 24 1 9 1 1 2 7 58 48 1 2 12 7 58 2 1 1 1 5 1 24 1 1 1 10 1 2 9 1 2 5 1 1 21")
    mut n = uni_ranges(t, n, "4 32 1 63 8 1 36 27 5 115 43 20 1 16 6 4 4 3 1 3 2 7 3 4 13 12 1 17 38 1 1 5 1 2 43 1")
    mut n = uni_ranges(t, n, "333 1 4 2 7 1 1 1 4 2 41 1 4 2 33 1 4 2 7 1 1 1 4 2 15 1 57 1 4 2 67 37 16 16 86 2 6 3")
    mut n = uni_ranges(t, n, "620 2 17 1 26 5 75 6 8 7 18 13 19 14 18 14 13 1 3 15 52 35 1 4 1 67 89 7 5 2 34 1 1 5 70")
    mut n = uni_ranges(t, n, "10 31 49 30 2 5 11 44 4 26 54 23 9 53 82 1 93 47 17 8 54 30 13 2 10 44 26 36 41 3 10 36")
    mut n = uni_ranges(t, n, "2 11 5 43 2 3 41 4 1 6 1 2 3 1 5 192 64 278 2 6 2 38 2 6 2 8 1 1 1 1 1 1 1 31 2 53 1 7 1")
    mut n = uni_ranges(t, n, "1 3 3 1 7 3 4 2 6 4 13 5 3 1 7 116 1 13 1 16 13 101 1 4 1 2 10 1 1 3 5 6 1 1 1 1 1 1 4 1")
    mut n = uni_ranges(t, n, "11 2 4 5 5 4 1 52 2 2683 229 6 4 3 2 12 38 1 1 5 1 2 56 7 1 16 23 9 7 1 7 1 7 1 7 1 7 1")
    mut n = uni_ranges(t, n, "7 1 7 1 7 80 1 469 2 42 5 5 2 4 86 6 3 1 90 1 4 5 43 1 94 17 32 48 16 512 6592 64 22157")
    mut n = uni_ranges(t, n, "67 46 2 269 3 16 10 2 20 47 16 31 2 70 49 9 2 103 2 67 2 2 1 1 1 8 21 16 1 3 1 4 1 23 29")
    mut n = uni_ranges(t, n, "52 14 50 62 6 3 1 1 2 11 28 10 23 25 29 7 47 28 1 16 5 1 10 10 5 1 41 23 3 1 8 20 23 3 1")
    mut n = uni_ranges(t, n, "3 50 1 1 3 2 2 5 2 1 1 1 24 3 2 11 7 3 12 6 2 6 2 6 9 7 1 7 1 43 1 14 6 115 29 11172 12")
    mut n = uni_ranges(t, n, "23 4 49 8452 366 2 106 38 7 12 5 5 1 1 10 1 13 1 5 1 1 1 2 1 2 1 108 33 363 18 64 2 54")
    mut n = uni_ranges(t, n, "40 12 116 5 1 135 36 26 6 26 11 89 3 6 2 6 2 6 2 3 35 12 1 26 1 19 1 2 1 15 2 14 34 123")
    mut n = uni_ranges(t, n, "389 29 3 49 47 32 13 20 1 8 6 38 10 30 2 36 4 8 48 158 18 36 4 36 4 40 8 52 12 11 1 15 1")
    mut n = uni_ranges(t, n, "7 1 2 1 11 1 15 1 7 1 2 3 52 12 311 9 22 10 8 24 6 1 42 1 9 69 6 2 1 1 44 1 2 3 1 2 23")
    mut n = uni_ranges(t, n, "10 23 9 31 65 19 1 2 10 22 10 26 70 56 6 2 64 1 15 4 1 3 1 29 42 29 3 29 35 8 1 28 27 54")
    mut n = uni_ranges(t, n, "10 22 10 19 13 18 110 73 55 51 13 51 13 36 38 28 9 23 250 42 6 2 16 3 59 29 10 1 8 22 42")
    mut n = uni_ranges(t, n, "18 46 21 27 23 12 53 57 2 2 1 13 45 32 25 26 36 29 1 2 1 8 35 3 1 12 48 14 4 21 1 1 1 35")
    mut n = uni_ranges(t, n, "18 1 25 19 2 63 7 1 1 1 4 1 15 1 10 7 47 38 8 2 2 2 22 1 7 1 2 1 5 3 1 18 1 12 5 30 10 1")
    mut n = uni_ranges(t, n, "1 2 1 1 38 1 1 25 1 1 1 44 53 18 4 20 3 30 48 20 2 1 1 184 47 41 4 36 48 20 1 59 43 13 1")
    mut n = uni_ranges(t, n, "71 27 37 7 185 44 116 64 31 8 2 1 2 8 1 2 1 24 15 1 1 1 94 8 2 39 16 1 1 1 28 1 10 40 7")
    mut n = uni_ranges(t, n, "1 21 1 11 46 19 1 18 73 199 33 31 9 1 37 17 1 49 30 112 7 1 2 1 38 21 1 25 6 1 2 1 32 14")
    mut n = uni_ranges(t, n, "1 327 19 15 1 1 13 1 34 124 1 79 922 230 196 2636 97 15 1072 17 6 25 3995 5 583 6841 30")
    mut n = uni_ranges(t, n, "1762 569 7 31 17 79 17 30 18 48 16 4 31 21 5 19 432 45 211 64 128 75 5 1 66 13 64 2 1 1")
    mut n = uni_ranges(t, n, "28 6136 8 1238 41 10 8935 4 1 7 1 2 1 291 15 1 29 3 2 1 14 4 8 396 2308 107 5 13 3 9 7")
    mut n = uni_ranges(t, n, "10 5990 85 1 71 1 2 2 1 2 2 2 4 1 12 1 1 1 7 1 65 1 4 2 8 1 7 1 28 1 4 1 5 1 1 3 7 1 340")
    mut n = uni_ranges(t, n, "2 25 1 25 1 31 1 25 1 31 1 25 1 31 1 25 1 31 1 25 1 8 1844 31 6 6 261 62 146 45 10 7 16")
    mut n = uni_ranges(t, n, "1 321 30 18 44 484 28 228 30 2 1 495 7 1 4 1 2 1 15 1 197 59 68 7 1 1204 4 1 27 1 2 1 1")
    mut n = uni_ranges(t, n, "2 1 1 10 1 4 1 1 1 1 6 1 4 1 1 1 1 1 1 3 1 2 1 1 2 1 1 1 1 1 1 1 1 1 1 2 1 1 2 4 1 7 1 4")
    mut n = uni_ranges(t, n, "1 4 1 1 1 10 1 17 5 3 1 5 1 17 4420 42720 32 4154 6 222 2 5762 14 7473 15 622 2466 542")
    mut n = uni_ranges(t, n, "1506 4939 5 4192")
    mut r = t
}

// The numbers: 1911 characters in 144 ranges.
fn uni_number_table() (r: [i64]) {
    let t: [i64] = make([i64], 288)
    let n: i64 = 0
    mut n = uni_ranges(t, n, "48 10 120 2 5 1 2 3 1441 10 134 10 198 10 412 10 118 10 4 6 108 10 118 10 118 10 2 6 110")
    mut n = uni_ranges(t, n, "13 115 10 8 7 103 10 104 7 7 19 109 10 96 10 118 10 70 20 268 10 70 10 719 20 881 3 239")
    mut n = uni_ranges(t, n, "10 6 10 22 10 300 10 128 11 165 10 6 10 182 10 86 10 134 10 6 10 1046 1 3 6 6 10 198 51")
    mut n = uni_ranges(t, n, "2 5 726 60 78 22 630 30 1385 1 777 1 25 9 14 3 343 4 138 10 30 8 1 15 32 10 39 15 29536")
    mut n = uni_ranges(t, n, "10 188 10 320 6 154 10 38 10 198 10 22 10 86 10 406 10 21270 10 493 45 12 57 17 2 341 27")
    mut n = uni_ranges(t, n, "36 4 29 1 8 1 134 5 202 10 942 8 25 7 39 9 75 5 22 6 160 2 2 16 2 46 64 9 52 2 30 3 75 5")
    mut n = uni_ranges(t, n, "104 8 24 8 41 7 330 6 48 10 6 10 278 31 158 10 42 4 112 7 134 30 128 10 60 10 144 10 7")
    mut n = uni_ranges(t, n, "20 251 10 342 10 118 10 374 10 102 10 6 20 76 12 420 19 93 10 662 10 86 29 227 10 70 10")
    mut n = uni_ranges(t, n, "422 10 102 21 1067 111 15553 10 2342 10 86 10 134 10 1 7 526 10 262 23 24153 10 1478 20")
    mut n = uni_ranges(t, n, "12 20 108 25 1109 50 2368 10 422 10 502 10 247 10 716 9 128 10 791 59 1 3 1 4 76 45 1 15")
    mut n = uni_ranges(t, n, "962 13 2787 10")
    mut r = t
}

// The marks: 2501 characters in 321 ranges.
fn uni_mark_table() (r: [i64]) {
    let t: [i64] = make([i64], 642)
    let n: i64 = 0
    mut n = uni_ranges(t, n, "768 112 275 7 263 45 1 1 1 2 1 2 1 1 72 11 48 21 16 1 101 7 2 6 2 2 1 4 35 1 30 27 91 11")
    mut n = uni_ranges(t, n, "58 9 9 1 24 4 1 9 1 3 1 5 43 3 59 9 42 24 1 33 54 3 1 18 1 7 10 2 29 3 56 1 1 7 2 2 2 3")
    mut n = uni_ranges(t, n, "9 1 10 2 26 1 2 3 56 1 1 5 4 2 2 3 3 1 30 2 3 1 11 3 56 1 1 8 1 3 1 3 20 2 22 6 1 3 56 1")
    mut n = uni_ranges(t, n, "1 7 2 2 2 3 7 3 10 2 30 1 59 5 3 3 1 4 9 1 40 5 55 1 1 7 1 3 1 4 7 2 11 2 29 3 56 1 1 7")
    mut n = uni_ranges(t, n, "1 3 1 4 7 2 11 2 15 1 12 4 55 2 1 7 1 3 1 4 9 1 10 2 29 3 70 1 4 6 1 1 1 8 18 2 61 1 2 7")
    mut n = uni_ranges(t, n, "12 8 98 1 2 9 11 7 73 2 27 1 1 1 1 1 4 2 49 20 1 2 5 11 1 36 9 1 100 20 23 4 4 3 1 3 2 7")
    mut n = uni_ranges(t, n, "3 4 13 12 1 1 10 4 703 3 946 4 28 3 29 2 30 2 64 32 9 1 45 3 1 1 117 2 34 1 118 12 4 12")
    mut n = uni_ranges(t, n, "219 5 57 10 1 29 2 1 48 31 49 5 47 17 38 9 12 3 30 13 56 14 48 20 152 3 1 21 4 1 6 1 2 3")
    mut n = uni_ranges(t, n, "198 64 720 33 3070 3 141 1 96 32 554 6 105 2 30164 4 1 10 32 2 80 2 272 1 3 1 4 1 23 5 4")
    mut n = uni_ranges(t, n, "1 83 2 50 18 26 18 13 1 38 8 25 13 44 4 47 14 36 1 67 14 12 1 8 2 45 3 50 1 1 3 2 2 5 2")
    mut n = uni_ranges(t, n, "1 1 41 5 5 2 236 8 1 2 20272 1 737 16 16 16 973 1 226 1 149 5 1670 3 1 2 5 4 40 3 4 1")
    mut n = uni_ranges(t, n, "165 2 573 4 65 5 317 2 79 4 70 11 49 4 122 3 53 15 41 1 2 2 10 4 45 11 7 1 61 3 36 14 16")
    mut n = uni_ranges(t, n, "2 44 1 12 3 48 14 8 4 1 2 92 12 6 1 2 1 157 12 21 4 55 2 1 7 2 2 2 3 9 1 10 2 2 7 3 5 67")
    mut n = uni_ranges(t, n, "9 1 1 2 1 1 4 1 5 1 1 14 2 82 18 23 1 81 20 235 7 2 9 27 2 82 17 106 13 101 15 256 15")
    mut n = uni_ranges(t, n, "245 6 1 2 2 4 1 1 1 2 141 7 2 7 3 1 28 10 40 7 1 4 8 1 9 11 46 16 405 8 1 8 82 22 1 14")
    mut n = uni_ranges(t, n, "122 6 3 1 1 2 1 7 1 1 66 5 1 2 1 5 347 4 9 2 1 1 48 7 3 5 23 1 5349 1 6 15 11464 18 2496")
    mut n = uni_ranges(t, n, "5 59 7 1048 1 1 55 7 4 81 1 11 2 19627 2 4705 46 2 23 542 5 3 6 8 8 2 7 30 4 148 3 1979")
    mut n = uni_ranges(t, n, "55 4 50 8 1 14 1 22 5 1 15 1360 7 1 17 2 7 1 2 1 5 100 1 160 7 375 1 61 4 508 4 254 2")
    mut n = uni_ranges(t, n, "736 7 109 7 792501 240")
    mut r = t
}

// The capitals: 1889 characters in 654 ranges.
fn uni_upper_table() (r: [i64]) {
    let t: [i64] = make([i64], 1308)
    let n: i64 = 0
    mut n = uni_ranges(t, n, "65 26 101 23 1 7 33 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 2 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 2 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 2 1 1 1")
    mut n = uni_ranges(t, n, "1 3 2 1 1 1 2 1 3 2 4 1 2 1 3 3 2 1 2 1 1 1 1 1 2 1 1 2 1 1 2 1 3 1 1 1 2 3 1 7 2 1 2 1")
    mut n = uni_ranges(t, n, "2 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 2 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 2 2 1 1 1 3 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 7 2 1 2 2 1 1 4 1 1 1 1 1 1 1 1 289 1 1 1 3 1 8 1 6 1 1 3 1 1 1 2")
    mut n = uni_ranges(t, n, "1 17 1 9 35 1 2 3 3 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 5 1 2 1 1 2 2 51 48 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 9 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 2")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 2 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 2 38 2889 38 1 1 5 1 722 86 2195 1 6 43 2 3 320")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 9 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 9 8 8 6 10 8 8 8 8 6 11 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 8 8 24 8 8 8 8 8 8 5 11 5 11 4 12 5 11 5 261 1 4 1 3 3 2 3 2 1 3 5 6 1 1 1 1 1 1 4 2")
    mut n = uni_ranges(t, n, "4 10 2 5 1 61 1 2684 48 48 1 1 3 2 1 1 1 1 1 1 4 1 1 2 1 8 3 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 8 1 1 1")
    mut n = uni_ranges(t, n, "4 1 31053 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 19 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 135 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 3 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 10 1 1 1 1 2 1 1 1 1 1 1 1 1 4 1 1 1 2 1 1")
    mut n = uni_ranges(t, n, "1 3 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 5 1 5 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 4 1 1 1")
    mut n = uni_ranges(t, n, "2 3 1 5 1 1 1 1 1 1 1 24 1 22315 26 1221 40 136 36 156 11 1 15 1 7 1 2 1770 51 157 22")
    mut n = uni_ranges(t, n, "2874 32 21888 32 26016 26 26 26 26 26 26 1 1 2 2 1 2 2 2 4 1 8 26 26 26 2 1 4 2 8 1 7 27")
    mut n = uni_ranges(t, n, "2 1 4 1 5 1 1 3 7 27 26 26 26 26 26 26 26 26 26 26 26 30 25 33 25 33 25 33 25 33 25 33 1")
    mut n = uni_ranges(t, n, "4405 34")
    mut r = t
}

// The small letters: 2258 characters in 662 ranges.
fn uni_lower_table() (r: [i64]) {
    let t: [i64] = make([i64], 1324)
    let n: i64 = 0
    mut n = uni_ranges(t, n, "97 26 58 1 41 24 1 8 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 2 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 2 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 2 1 1 1")
    mut n = uni_ranges(t, n, "1 3 2 1 1 1 2 1 3 2 4 1 2 1 3 3 2 1 2 1 1 1 1 1 2 1 1 2 1 1 2 1 3 1 1 1 2 2 2 3 6 1 2 1")
    mut n = uni_ranges(t, n, "2 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 2 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 2 2 1 1 1 3 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 7 2 1 2 2 1 1 4 1 1 1 1 1 1 1 1 69 1 27 193 1 1 1 3 1 3 3 18 1 27")
    mut n = uni_ranges(t, n, "35 1 2 3 3 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 5 1 1 2 1 2 2 51 48 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 9 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 2 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 2 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 48 41 2887 43 2 3 760 6 2178 9 1 1 117 44 63 13 1 34 102")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 9 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 9 8 6 10 8 8 8 8 6 10 8 8 8 8 14 2 8")
    mut n = uni_ranges(t, n, "8 8 8 8 8 5 1 2 6 1 3 3 1 2 8 4 2 2 8 8 10 3 1 2 274 1 3 2 3 1 27 1 4 1 4 1 2 2 8 4 4 1")
    mut n = uni_ranges(t, n, "53 1 2731 48 1 1 3 2 1 1 1 1 1 1 4 1 1 2 1 6 5 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 2 7 1 1 1 4 1 12 38 1")
    mut n = uni_ranges(t, n, "1 5 1 30995 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 19 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 135 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 3 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1")
    mut n = uni_ranges(t, n, "1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 8 1 1 1 1 2 1 1 1 1 1 1 1 1 1 4 1 1 1")
    mut n = uni_ranges(t, n, "2 1 1 3 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 5 1 5 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 4 1")
    mut n = uni_ranges(t, n, "1 1 2 1 3 1 1 1 1 1 1 1 1 1 1 1 26 1 3 1 821 43 5 9 7 80 20288 7 12 5 1065 26 1229 40")
    mut n = uni_ranges(t, n, "136 36 155 11 1 15 1 7 1 2 1795 51 125 22 2874 32 21888 32 26010 26 26 7 1 18 26 26 26 4")
    mut n = uni_ranges(t, n, "1 1 1 7 1 11 26 26 26 26 26 26 26 26 26 26 26 26 26 26 26 26 26 28 28 25 1 6 26 25 1 6")
    mut n = uni_ranges(t, n, "26 25 1 6 26 25 1 6 26 25 1 6 1 1 1844 10 1 20 6 6 2551 34")
    mut r = t
}
