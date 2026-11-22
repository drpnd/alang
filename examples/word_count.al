// Word count: count characters, words, and lines in a string
// Demonstrates string operations, byte access, and conditionals
fn is_space(c: i64) (r: i64) {
    mut r = 0
    if c == 32 { mut r = 1 }
    if c == 10 { mut r = 1 }
    if c == 9 { mut r = 1 }
}

fn main() {
    let s = "Hello World Foo Bar Baz"
    let len = __str_len(s)
    let chars = 0
    let words = 0
    let lines = 1
    let in_word = 0
    let i = 0
    while i < len {
        let c = __str_at(s, i)
        mut chars = chars + 1
        if c == 10 { mut lines = lines + 1 }
        if is_space(c) == 1 {
            if in_word == 1 {
                mut words = words + 1
            }
            mut in_word = 0
        } else {
            mut in_word = 1
        }
        mut i = i + 1
    }
    if in_word == 1 { mut words = words + 1 }
    __print_str(__str_cat("chars: ", __str_fmt_int(chars)))
    println(0)
    __print_str(__str_cat("words: ", __str_fmt_int(words)))
    println(0)
    __print_str(__str_cat("lines: ", __str_fmt_int(lines)))
    println(0)
}
