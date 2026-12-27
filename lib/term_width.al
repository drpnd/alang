// lib/term_width.al: the characters that take no column on a terminal and
// those that take two, for term_width of lib/term.al.
//
// Written by lib/tests/term_width.py from the tables of Unicode 16.0.0 (the
// rule of wcwidth: marks and format characters none, wide and fullwidth
// characters two); do not edit it by hand.  Each text is, for every
// range from U+0300 on, how far it starts behind the end of the one
// before, and its length (term_ranges of lib/term.al reads them).

// The characters of no column.
const TERM_WIDTH_NONE = 368        // ranges
fn term_width_none(t: [i64]) (n: i64) {
    mut n = 0
    mut n = term_ranges(t, n, "768 112 275 7 263 45 1 1 1 2 1 2 1 1 56 6 10 11 1 1 46 21 16 1 101 8 1 6 2 2 1 4 33 1 1 1")
    mut n = term_ranges(t, n, "30 27 91 11 58 9 9 1 24 4 1 9 1 3 1 5 43 3 52 2 5 9 42 57 55 1 1 1 4 8 4 1 3 7 10 2 29 1")
    mut n = term_ranges(t, n, "58 1 4 4 8 1 20 2 26 1 2 2 57 1 4 2 4 2 2 3 3 1 30 2 3 1 11 2 57 1 4 5 1 2 4 1 20 2 22 6 1")
    mut n = term_ranges(t, n, "1 58 1 2 1 1 4 8 1 7 2 11 2 30 1 61 1 12 1 50 1 3 1 55 1 1 3 5 3 1 4 7 2 11 2 29 1 58 1 2")
    mut n = term_ranges(t, n, "1 6 1 5 2 20 2 28 2 57 2 4 4 8 1 20 2 29 1 72 1 7 3 1 1 90 1 2 7 12 8 98 1 2 9 11 7 73 2")
    mut n = term_ranges(t, n, "27 1 1 1 1 1 55 14 1 5 1 2 5 11 1 36 9 1 102 4 1 6 1 2 2 2 25 2 4 3 16 4 13 1 2 2 6 1 15 1")
    mut n = term_ranges(t, n, "194 160 349 3 946 3 29 2 30 2 30 2 64 2 1 7 8 1 2 11 9 1 45 5 117 2 34 1 118 3 4 2 9 1 6 3")
    mut n = term_ranges(t, n, "219 2 2 1 58 1 1 7 1 1 1 1 2 8 6 10 2 1 48 31 49 4 48 1 1 5 1 1 5 1 40 9 12 2 32 4 2 2 1 3")
    mut n = term_ranges(t, n, "56 1 1 2 3 1 1 3 58 8 2 2 152 3 1 13 1 7 4 1 6 1 3 2 198 64 523 5 26 5 49 5 1 10 96 33")
    mut n = term_ranges(t, n, "3070 3 141 1 96 32 554 4 107 2 30164 4 1 10 32 2 80 2 272 1 3 1 4 1 25 2 5 1 151 2 26 18")
    mut n = term_ranges(t, n, "13 1 38 8 25 11 46 3 48 1 2 4 2 2 39 1 67 6 2 2 2 2 12 1 8 1 47 1 51 1 1 3 2 2 5 2 1 1 42")
    mut n = term_ranges(t, n, "2 8 1 238 1 2 1 4 1 20272 1 737 16 16 16 207 1 249 3 513 1 226 1 149 5 1670 3 1 2 5 4 40 3")
    mut n = term_ranges(t, n, "4 1 165 2 573 4 65 5 317 2 79 4 70 11 49 4 123 1 54 15 41 1 2 2 10 3 49 4 2 2 2 1 4 1 10 1")
    mut n = term_ranges(t, n, "50 3 36 5 1 8 62 1 12 2 52 9 10 4 2 1 95 3 2 1 1 2 6 1 2 1 157 1 3 8 21 2 57 2 3 1 37 7 3")
    mut n = term_ranges(t, n, "5 70 6 13 1 1 1 1 1 14 2 85 8 2 3 1 1 23 1 84 6 1 1 4 2 1 2 238 4 6 2 1 2 27 2 85 8 2 1 1")
    mut n = term_ranges(t, n, "2 106 1 1 1 2 6 1 1 101 1 1 1 2 4 1 5 259 9 1 2 256 2 1 1 4 1 144 4 2 2 4 1 32 10 40 6 2 4")
    mut n = term_ranges(t, n, "8 1 9 6 2 3 46 13 1 2 406 7 1 6 1 1 82 22 2 7 1 2 1 2 122 6 3 1 1 2 1 7 1 1 72 2 3 1 1 1")
    mut n = term_ranges(t, n, "347 2 11 2 52 5 5 1 1 1 23 1 5333 17 6 15 11464 12 3 3 2496 5 59 7 1048 1 63 4 81 1 19640")
    mut n = term_ranges(t, n, "2 1 4 4700 46 2 23 544 3 9 16 2 7 30 4 148 3 1979 55 4 50 8 1 14 1 22 5 1 15 1360 7 1 17 2")
    mut n = term_ranges(t, n, "7 1 2 1 5 100 1 160 7 375 1 61 4 508 4 254 2 736 7 109 7 792246 1 30 96 128 240")
}

// The characters of two columns.
const TERM_WIDTH_TWO = 123        // ranges
fn term_width_two(t: [i64]) (n: i64) {
    mut n = 0
    mut n = term_ranges(t, n, "4352 96 4538 2 13 2 190 4 3 1 2 1 521 2 21 2 26 8 16 12 43 1 10 6 3 1 13 1 8 2 17 2 5 2 8")
    mut n = term_ranges(t, n, "1 5 1 21 1 7 2 1 1 4 1 2 1 7 1 4 2 28 1 35 1 1 1 4 3 1 1 61 3 24 1 14 1 859 2 51 1 4 1 810")
    mut n = term_ranges(t, n, "26 1 89 12 214 26 58 4 17 2 86 4 101 5 43 1 94 1 86 9 48 1 40 8 29245 3 55 1177 29 643")
    mut n = term_ranges(t, n, "11172 8540 512 784 10 22 35 1 19 1 4 149 96 127 7 28665 4 12 2 14 6136 8 1238 41 10 8935 4")
    mut n = term_ranges(t, n, "1 7 1 2 1 291 15 1 29 3 2 1 14 4 8 396 8196 87 9 23 7309 1 202 1 190 1 2 10 101 3 13 44 4")
    mut n = term_ranges(t, n, "9 7 2 14 6 154 33 12 9 1 70 1 22 12 43 4 5 12 17 3 1 3 71 1 1 1 187 2 63 13 4 1 24 18 1 26")
    mut n = term_ranges(t, n, "2 13 1 86 85 48 70 6 1 3 3 2 3 4 4 11 2 7 9 227 12 4 1 283 47 1 10 1 185 112 13 3 10 5 56")
    mut n = term_ranges(t, n, "7 15 2 11 6 9 1287 65534 2 65534")
}
