// Generic structs and enums: Pair<i64, f64> and Option<string> are copies
// of the declarations for those types, with fields and variants of those
// types.  A value takes its types from its parts (Some(3) is an
// Option<i64>) or from the place it goes to (None where an Option<f64> is
// wanted).  Option<T> is the enum of the prelude, which every program
// has: enum Option<T> { Some(T), None }.

struct Pair<A, B> { a: A, b: B }
struct Node<T> { v: T, next: *Node<T> }

fn swap<A, B>(p: Pair<A, B>) (r: Pair<B, A>) {
    Pair { a: p.b, b: p.a }
}

fn get_or<T>(o: Option<T>, d: T) (r: T) {
    match o {
        Some(v) => v,
        None => d,
    }
}

// The place of the first x in s, if there is one.  T is Hashable: it has
// == (a whole number, a bool or a string).
fn find<T: Hashable>(s: [T], x: T) (r: Option<i64>) {
    for i in 0..s.len {
        if s[i] == x { return Some(i) }
    }
    None
}

fn push<T>(head: *Node<T>, v: T) (r: *Node<T>) {
    let n: *Node<T> = make(Node<T>)
    mut n.v = v
    mut n.next = head
    mut r = n
}

fn main() (r: i64) {
    let p = Pair { a: 1, b: 2.5 }
    let q = swap(p)
    println(str_cat("swap: ", str_cat(str_of_f64(q.a), str_cat(" ", str_of_int(q.b)))))

    let words = ["alpha", "beta", "gamma"]
    println(str_cat("beta at ", str_of_int(get_or(find(words, "beta"), -1))))
    println(str_cat("delta at ", str_of_int(get_or(find(words, "delta"), -1))))
    let nothing: Option<f64> = None
    println(str_cat("default ", str_of_f64(get_or(nothing, 0.5))))

    let list: *Node<string> = 0
    mut list = push(list, "c")
    mut list = push(list, "b")
    mut list = push(list, "a")
    let n = list
    while n != 0 {
        print(n.v)
        mut n = n.next
    }
    println("")
    mut r = 0
}
