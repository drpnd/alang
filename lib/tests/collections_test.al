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
    let v: *Vec<i64> = vec_new()
    for step in 0..n {
        let r = next(g)
        let op = r % 8
        let len = vec_len(v)
        if op <= 2 {
            vec_push(v, step)
        } else if op == 3 {
            show_opt("pop ", vec_pop(v))
        } else if op == 4 && len > 0 {
            let i = (r / 8) % len
            print("get ")
            println(vec_get(v, i))
            vec_set(v, i, step)
        } else if op == 5 {
            vec_insert(v, (r / 8) % (len + 1), step)
        } else if op == 6 && len > 0 {
            print("remove ")
            println(vec_remove(v, (r / 8) % len))
        } else if op == 7 {
            show_opt("last ", vec_last(v))
        }
    }
    print("len ")
    println(vec_len(v))
    let sum: i64 = 0
    for x in vec_items(v) {
        mut sum = sum * 31 + x
    }
    print("sum ")
    println(sum)
    vec_sort(v, |a: i64, b: i64| a % 1000 < b % 1000)
    for x in vec_items(v)[..20] {
        print(" ")
        print(x)
    }
    println("")
    vec_free(v)
}

// A stable sort: pairs with few keys keep the order they came in.
fn sort_steps(n: i64) {
    let g = make(u64)
    mut *g = 7
    let v: *Vec<Pair> = vec_new()
    for i in 0..n {
        vec_push(v, Pair { key: next(g) % 10, at: i })
    }
    vec_sort(v, |a: Pair, b: Pair| a.key < b.key)
    let ok = true
    let xs = vec_items(v)
    for i in 1..xs.len {
        if xs[i - 1].key > xs[i].key || xs[i - 1].key == xs[i].key && xs[i - 1].at > xs[i].at {
            mut ok = false
        }
    }
    print("stable ")
    println(ok)
    vec_free(v)
}

fn map_steps(m: *Map<i64, i64>, n: i64) {
    let g = make(u64)
    mut *g = 2
    for step in 0..n {
        let r = next(g)
        let op = r % 8
        let k = (r / 8) % 600
        if op <= 2 {
            show_opt("put ", map_put(m, k, step))
        } else if op <= 4 {
            show_opt("remove ", map_remove(m, k))
        } else if op == 5 {
            show_opt("get ", map_get(m, k))
        } else if op == 6 {
            print("has ")
            println(map_has(m, k))
        } else {
            print("index ")
            println(map_index(m, k))
        }
    }
    print("len ")
    println(map_len(m))
    for i in 0..map_len(m) {
        print(map_keys(m)[i])
        print(" ")
        println(map_values(m)[i])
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
            map_put(m, k, map_get_or(m, k, 0) + step)
        } else if op == 2 {
            show_opt("remove ", map_remove(m, k))
        } else {
            show_opt("get ", map_get(m, k))
        }
    }
    print("len ")
    println(map_len(m))
    let ks = map_keys(m)
    let vs = map_values(m)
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
            println(set_add(s, x))
        } else if op == 1 {
            print("remove ")
            println(set_remove(s, x))
        } else {
            print("has ")
            println(set_has(s, x))
        }
    }
    print("len ")
    println(set_len(s))
    for x in set_items(s) {
        print(" ")
        print(x)
    }
    println("")
}

fn main() {
    vec_steps(20000)
    sort_steps(5000)
    let m: *Map<i64, i64> = map_new()
    map_steps(m, 20000)
    map_clear(m)
    print("clear ")
    println(map_len(m))
    map_free(m)
    let sm: *Map<string, i64> = map_new()
    smap_steps(sm, 20000)
    map_free(sm)
    let s: *Set<i64> = set_new()
    set_steps(s, 20000)
    set_free(s)
    // the same in a region, where the memory comes from its arena
    region {
        let rm: *Map<i64, i64> = map_in(region_arena())
        map_steps(rm, 20000)
        let rsm: *Map<string, i64> = map_in(region_arena())
        smap_steps(rsm, 20000)
        let rs: *Set<i64> = set_in(region_arena())
        set_steps(rs, 20000)
    }
    // hash of the language: two equal strings, two others
    let a = str_cat("ha", "sh")
    println(hash(a) == hash("hash"))
    println(hash("hash") != hash("hasH"))
    println(hash(7) == hash(i64(7)))
}
