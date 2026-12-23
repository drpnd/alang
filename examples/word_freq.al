// The words of a text: how often each comes, the most frequent first,
// and those that come once.  Vec, Map and Set of lib/ with their methods,
// and a struct with methods of its own.

import "lib/vec.al"
import "lib/map.al"
import "lib/set.al"
import "lib/str.al"

struct Count { word: string, n: i64 }

impl Count {
    // a goes before b: more often, or as often and first in the alphabet
    fn before(self, o: Count) (r: bool) {
        mut r = self.n > o.n || self.n == o.n && str_cmp(self.word, o.word) < 0
    }
}

// The words of text: the runs of letters, in lower case.
fn words(text: string) (r: *Vec<string>) {
    mut r = Vec::new()
    let start = -1
    let n = str_len(text)
    for i in 0..n + 1 {
        let c = 0
        if i < n { mut c = str_at(text, i) | 32 }       // a letter in lower case
        let letter = c >= 'a' && c <= 'z'
        if letter && start < 0 {
            mut start = i
        } else if !letter && start >= 0 {
            let w = str_part(text, start, i)
            let b = str_bytes(w)
            for j in 0..b.len { mut b[j] = b[j] | 32 }
            r.push(w)
            mut start = -1
        }
    }
}

fn main() {
    let text = "The cat sat on the mat. The dog sat on the log; a cat and a dog."
    let ws = words(text)
    let count: *Map<string, i64> = Map::new()
    for w in ws.items() {
        count.put(w, count.get_or(w, 0) + 1)
    }
    let all: *Vec<Count> = Vec::new()
    for i in 0..count.len() {
        all.push(Count { word: count.keys()[i], n: count.values()[i] })
    }
    all.sort(|a: Count, b: Count| a.before(b))
    for c in all.items()[..5] {
        print(c.word)
        print(" ")
        println(c.n)
    }
    let once: *Set<string> = Set::new()
    for c in all.items() {
        if c.n == 1 { once.add(c.word) }
    }
    print(once.len())
    print(" words once, first: ")
    println(once.items()[0])
    println(count.get("cow").is_none())
    ws.free()
    count.free()
    all.free()
    once.free()
}
