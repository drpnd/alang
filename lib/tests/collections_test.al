// Tests of lib/vec.al, lib/map.al and lib/set.al: random steps of a
// generator that collections_check.py runs too, on Python's list and
// dict, and one line for every result.  The maps and sets run once on the
// heap and once in a region { } block.
//
//   parser lib/tests/collections_test.al t.dfasm && dfvm-as t.dfasm t --exec
//   python3 lib/tests/collections_check.py ./t

import "lib/vec.al"
import "lib/map.al"
import "lib/set.al"

struct Pair { key: i64, at: i64 }

// The generator: 64 bits of state, 31 random bits from each step.
fn next(g: *u64) (r: i64) {
    mut *g = *g * 6364136223846793005 + 1442695040888963407
    mut r = i64(*g >> 33)
}

fn show_opt(what: string, o: Option<i64>) {
    print(what)
    match o {
        Some(v) => println(v),
        None => println("none"),
    }
}

fn vec_steps(n: i64) {
    let g = make(u64)
    mut *g = 1
    let v: *Vec<i64> = Vec::new()
    for step in 0..n {
        let r = next(g)
        let op = r % 8
        let len = v.len()
        if op <= 2 {
            v.push(step)
        } else if op == 3 {
            show_opt("pop ", v.pop())
        } else if op == 4 && len > 0 {
            let i = (r / 8) % len
            print("get ")
            println(v.get(i))
            v.set(i, step)
        } else if op == 5 {
            v.insert((r / 8) % (len + 1), step)
        } else if op == 6 && len > 0 {
            print("remove ")
            println(v.remove((r / 8) % len))
        } else if op == 7 {
            show_opt("last ", v.last())
        }
    }
    print("len ")
    println(v.len())
    let sum: i64 = 0
    for x in v.items() {
        mut sum = sum * 31 + x
    }
    print("sum ")
    println(sum)
    v.sort(|a: i64, b: i64| a % 1000 < b % 1000)
    for x in v.items()[..20] {
        print(" ")
        print(x)
    }
    println("")
    v.free()
}

// A stable sort: pairs with few keys keep the order they came in.
fn sort_steps(n: i64) {
    let g = make(u64)
    mut *g = 7
    let v: *Vec<Pair> = Vec::new()
    for i in 0..n {
        v.push(Pair { key: next(g) % 10, at: i })
    }
    v.sort(|a: Pair, b: Pair| a.key < b.key)
    let ok = true
    let xs = v.items()
    for i in 1..xs.len {
        if xs[i - 1].key > xs[i].key || xs[i - 1].key == xs[i].key && xs[i - 1].at > xs[i].at {
            mut ok = false
        }
    }
    print("stable ")
    println(ok)
    v.free()
}

fn map_steps(m: *Map<i64, i64>, n: i64) {
    let g = make(u64)
    mut *g = 2
    for step in 0..n {
        let r = next(g)
        let op = r % 8
        let k = (r / 8) % 600
        if op <= 2 {
            show_opt("put ", m.put(k, step))
        } else if op <= 4 {
            show_opt("remove ", m.remove(k))
        } else if op == 5 {
            show_opt("get ", m.get(k))
        } else if op == 6 {
            print("has ")
            println(m.has(k))
        } else {
            print("index ")
            println(m.index(k))
        }
    }
    print("len ")
    println(m.len())
    for i in 0..m.len() {
        print(m.keys()[i])
        print(" ")
        println(m.values()[i])
    }
}

fn smap_steps(m: *Map<string, i64>, n: i64) {
    let g = make(u64)
    mut *g = 3
    for step in 0..n {
        let r = next(g)
        let op = r % 4
        let k = str_cat("k", str_of_int((r / 4) % 300))
        if op <= 1 {
            m.put(k, m.get_or(k, 0) + step)
        } else if op == 2 {
            show_opt("remove ", m.remove(k))
        } else {
            show_opt("get ", m.get(k))
        }
    }
    print("len ")
    println(m.len())
    let ks = m.keys()
    let vs = m.values()
    for i in 0..ks.len {
        print(ks[i])
        print(" ")
        println(vs[i])
    }
}

fn set_steps(s: *Set<i64>, n: i64) {
    let g = make(u64)
    mut *g = 4
    for step in 0..n {
        let r = next(g)
        let op = r % 3
        let x = (r / 3) % 400 - 200
        if op == 0 {
            print("add ")
            println(s.add(x))
        } else if op == 1 {
            print("remove ")
            println(s.remove(x))
        } else {
            print("has ")
            println(s.has(x))
        }
    }
    print("len ")
    println(s.len())
    for x in s.items() {
        print(" ")
        print(x)
    }
    println("")
}

fn main() {
    vec_steps(20000)
    sort_steps(5000)
    let m: *Map<i64, i64> = Map::new()
    map_steps(m, 20000)
    m.clear()
    print("clear ")
    println(m.len())
    m.free()
    let sm: *Map<string, i64> = Map::new()
    smap_steps(sm, 20000)
    sm.free()
    let s: *Set<i64> = Set::new()
    set_steps(s, 20000)
    s.free()
    // the same in a region, where the memory comes from its arena
    region {
        let rm: *Map<i64, i64> = Map::new_in(region_arena())
        map_steps(rm, 20000)
        let rsm: *Map<string, i64> = Map::new_in(region_arena())
        smap_steps(rsm, 20000)
        let rs: *Set<i64> = Set::new_in(region_arena())
        set_steps(rs, 20000)
    }
    // hash of the language: two equal strings, two others
    let a = str_cat("ha", "sh")
    println(hash(a) == hash("hash"))
    println(hash("hash") != hash("hasH"))
    println(hash(7) == hash(i64(7)))
}
