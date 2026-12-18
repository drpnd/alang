// The functions of src/count.al on small texts.
import "src/count.al"

fn show(text: string) (r: i64) {
    let (l, w, i) = count_text(i64(text), __str_len(text), 0)
    print(l)
    print(" ")
    print(w)
    print(" ")
    println(i)
    mut r = 0
}

fn main() (r: i64) {
    let e: i64 = show("")
    mut e = show("one")
    mut e = show("one two\n")
    mut e = show("  spaced   out  \n\nthree\n")
    // a word cut between two calls counts once
    let (l1, w1, i1) = count_text(i64("hel"), 3, 0)
    let (l2, w2, i2) = count_text(i64("lo world\n"), 9, i1)
    println(w1 + w2)
    mut r = 0
}
