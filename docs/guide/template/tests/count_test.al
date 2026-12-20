// The functions of src/count.al on small texts.
import "lib/str.al"
import "../src/count.al"

fn show(text: string) {
    let (l, w, i) = count_text(str_bytes(text), false)
    print(l)
    print(" ")
    print(w)
    print(" ")
    println(i)
}

fn main() (r: i64) {
    show("")
    show("one")
    show("one two\n")
    show("  spaced   out  \n\nthree\n")
    // a word cut between two calls counts once
    let (l1, w1, i1) = count_text(str_bytes("hel"), false)
    let (l2, w2, i2) = count_text(str_bytes("lo world\n"), i1)
    println(w1 + w2)
    mut r = 0
}
