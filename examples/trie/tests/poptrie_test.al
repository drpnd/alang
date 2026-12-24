// examples/trie/tests/poptrie_test.al: Poptrie against the radix tree it
// is made from.  Every check prints a line "ok ..." or "FAIL ...", and
// the last line is the number of failures.

import "examples/trie/poptrie.al"
import "examples/trie/tables.al"

let g_fail: i64 = 0

fn check(ok: bool, what: string) {
    if ok {
        print("ok ")
    } else {
        print("FAIL ")
        mut g_fail = g_fail + 1
    }
    println(what)
}

// The number of n random IPv4 addresses for which the trie and the
// radix tree give different next hops.
fn differ4(t: *Poptrie, n: i64, seed: u64) (r: i64) {
    let g = rng_new(seed)
    mut r = 0
    for i in 0..n {
        let a: u64 = rng_next(g) >> 32
        if poptrie_lookup4(t, u32(a)) != rib_lookup(t.rib, a << 32, 0) {
            mut r = r + 1
        }
        if poptrie_lookup(t, a << 32, 0) != rib_lookup(t.rib, a << 32, 0) {
            mut r = r + 1
        }
    }
    free(g)
}

// The same at the edges of routes: for n random addresses, the first
// and the last address of a /len around it and the ones beside them.
fn differ4_edges(t: *Poptrie, n: i64, seed: u64) (r: i64) {
    let g = rng_new(seed)
    mut r = 0
    for i in 0..n {
        let a: u64 = rng_next(g) >> 32
        let len: i64 = 8 + rng_below(g, 25)
        let first: u64 = (a >> (32 - len)) << (32 - len)
        let last: u64 = first + (1 << (32 - len)) - 1
        for k in 0..4 {
            let x: u64 = first
            if k == 1 {
                mut x = (first - 1) & 0xffffffff
            } else if k == 2 {
                mut x = last
            } else if k == 3 {
                mut x = (last + 1) & 0xffffffff
            }
            if poptrie_lookup4(t, u32(x)) != rib_lookup(t.rib, x << 32, 0) {
                mut r = r + 1
            }
        }
    }
    free(g)
}

// The same for the lookup of many addresses at once.
fn differ4_many(t: *Poptrie, n: i64, seed: u64) (r: i64) {
    let g = rng_new(seed)
    let keys: [u32] = make([u32], n)
    let out: [u16] = make([u16], n)
    for i in 0..n {
        mut keys[i] = rng_next(g) >> 32
    }
    let e = poptrie_lookup4_n(t.dir, t.nodes, t.leaves, t.s, keys, out)
    mut r = 0
    for i in 0..n {
        if out[i] != poptrie_lookup4(t, keys[i]) {
            mut r = r + 1
        }
    }
    free(keys)
    free(out)
    free(g)
}

// The same for n random IPv6 addresses; half of them start like a route
// of the table, so that they go deep.
fn differ6(t: *Poptrie, n: i64, seed: u64) (r: i64) {
    let g = rng_new(seed)
    mut r = 0
    for i in 0..n {
        let hi: u64 = rng_next(g)
        let lo: u64 = rng_next(g)
        if (i & 1) == 0 {
            mut hi = 0x2000000000000000 | (hi >> 3)
        }
        if poptrie_lookup(t, hi, lo) != rib_lookup(t.rib, hi, lo) {
            mut r = r + 1
        }
    }
    free(g)
}

// A table of n routes of the Internet with a direct index of s bits,
// made at once.
fn table4(s: i64, n: i64, seed: u64) (r: *Poptrie) {
    mut r = poptrie_new(s, 18, 20)
    let added = routes_internet4(r.rib, n, 60, seed)
    if poptrie_build(r) != 0 {
        println("FAIL no room")
        mut g_fail = g_fail + 1
    }
}

fn main() (r: i64) {
    // made at once, with the direct indexes of the paper and others
    let sizes: [i64] = [18, 16, 12, 6, 0]
    for s in sizes {
        let t = table4(s, 30000, 7)
        check(differ4(t, 100000, 11) == 0, format("IPv4, s = {s}: random addresses"))
        check(differ4_edges(t, 20000, 13) == 0, format("IPv4, s = {s}: the edges of routes"))
        check(differ4_many(t, 50000, 17) == 0, format("IPv4, s = {s}: many at once"))
        poptrie_free(t)
    }

    // route by route, and routes taken away again
    let t = poptrie_new(18, 18, 20)
    let g = rng_new(23)
    let n: i64 = 4000
    let ah: [u64] = make([u64], n)
    let al: [i64] = make([i64], n)
    let bad: i64 = 0
    for i in 0..n {
        let len: i64 = len4_random(g)
        if rng_below(g, 20) == 0 {
            mut len = rng_below(g, 9)
        }
        let a: u64 = ((10 + rng_below(g, 4)) << 24) | rng_below(g, 1 << 24)
        if len == 0 {
            mut a = 0
        } else {
            mut a = (a >> (32 - len)) << (32 - len)
        }
        mut ah[i] = a << 32
        mut al[i] = len
        if poptrie_route_add(t, ah[i], 0, len, 1 + rng_below(g, 50)) != 0 {
            mut bad = bad + 1
        }
    }
    check(bad == 0, "routes added one by one")
    check(differ4(t, 100000, 29) == 0, "after adding: random addresses")
    check(differ4_edges(t, 20000, 31) == 0, "after adding: the edges of routes")
    for i in 0..n {
        if (i % 3) != 0 {
            if poptrie_route_del(t, ah[i], 0, al[i]) < 0 {
                mut bad = bad + 1
            }
        }
    }
    check(bad == 0, "routes taken away")
    check(differ4(t, 100000, 37) == 0, "after taking away: random addresses")
    check(differ4_edges(t, 20000, 41) == 0, "after taking away: the edges of routes")
    // the trie that changes made is the one a new build makes: nothing
    // is lost and nothing is left over
    let nodes_used = t.nb.used
    let leaves_used = t.lb.used
    let fresh = poptrie_new(18, 18, 20)
    for i in 0..n {
        // what is left of the routes (one made twice may be gone)
        let hop = rib_lookup_exact(t.rib, ah[i], 0, al[i])
        if hop != 0 {
            rib_add(fresh.rib, ah[i], 0, al[i], hop)
        }
    }
    let e = poptrie_build(fresh)
    check(fresh.rib.routes == t.rib.routes, "the same routes in a new table")
    check(fresh.nb.used == nodes_used && fresh.lb.used == leaves_used, "as many nodes and leaves as a new build")
    for i in 0..n {
        if (i % 3) == 0 {
            if poptrie_route_del(t, ah[i], 0, al[i]) < 0 {
                mut bad = bad + 1
            }
        }
    }
    check(t.rib.routes == 0 && t.nb.used == 0 && t.lb.used == 0, "an empty table holds no node and no leaf")
    check(poptrie_lookup4(t, 0x0a000001) == 0, "and has no route")
    poptrie_free(fresh)
    poptrie_free(t)

    // too little room: the change is refused and nothing is lost
    let small = poptrie_new(18, 4, 6)
    mut bad = 0
    let refused: i64 = 0
    for i in 0..200 {
        let a: u64 = (0x0a000000 | (i << 8) | i) << 32
        if poptrie_route_add(small, a, 0, 32, 1 + i) != 0 {
            mut refused = refused + 1
            // the route is in the routes but not in the trie: take it
            // out again
            let was = rib_del(small.rib, a, 0, 32)
        }
    }
    check(refused > 0 && refused < 200, "a full table refuses routes")
    check(differ4(small, 50000, 43) == 0, "and still agrees with its routes")
    poptrie_free(small)

    // IPv6
    let t6 = poptrie_new(18, 18, 20)
    let added6 = routes_internet6(t6.rib, 30000, 60, 47)
    check(poptrie_build(t6) == 0, "IPv6: made at once")
    check(differ6(t6, 200000, 53) == 0, "IPv6: random addresses")
    let lo: u64 = 0x1234
    let e6 = poptrie_route_add(t6, 0x20010db800000000, 0, 32, 9)
    mut e6 = poptrie_route_add(t6, 0x20010db8000000ff, lo, 128, 10)
    check(poptrie_lookup(t6, 0x20010db8000000ff, lo) == 10, "IPv6: a route of 128 bits")
    check(poptrie_lookup(t6, 0x20010db8000000ff, lo + 1) == 9, "IPv6: the address beside it")
    check(differ6(t6, 100000, 59) == 0, "IPv6: after two more routes")
    poptrie_free(t6)

    println(g_fail)
    mut r = g_fail
}
