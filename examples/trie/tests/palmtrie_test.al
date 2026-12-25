// examples/trie/tests/palmtrie_test.al: Palmtrie and Palmtrie+ against a
// look at every entry.  Every check prints a line "ok ..." or "FAIL
// ...", and the last line is the number of failures.

import "examples/trie/palmtrie.al"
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

// A random ternary key: plain bits, with a * for each bit of a few
// fields as the rules of a packet filter have them (the end of an
// address, a whole port, single flags), or for scattered bits.
fn random_key(g: *Rng, kind: i64) (dhi: u64, dlo: u64, mhi: u64, mlo: u64) {
    mut dhi = rng_next(g)
    mut dlo = rng_next(g)
    mut mhi = 0
    mut mlo = 0
    if kind == 0 {
        // prefixes of the two halves of hi, fields of lo
        let a: i64 = rng_below(g, 33)
        let b: i64 = rng_below(g, 33)
        mut mhi = (((1 << a) - 1) << 32) | ((1 << b) - 1)
        if rng_below(g, 2) == 0 {
            mut mlo = mlo | 0xff00000000000000
        }
        if rng_below(g, 2) == 0 {
            mut mlo = mlo | 0x00ffff0000000000
        }
        if rng_below(g, 3) == 0 {
            mut mlo = mlo | 0x000000ffff000000
        }
        mut mlo = mlo | (rng_next(g) & rng_next(g) & 0xff0000) | 0xffff
    } else if kind == 1 {
        // a few * anywhere
        mut mhi = rng_next(g) & rng_next(g) & rng_next(g)
        mut mlo = rng_next(g) & rng_next(g) & rng_next(g)
    } else {
        // many * anywhere, and keys that share long starts
        mut mhi = rng_next(g) | rng_next(g)
        mut mlo = rng_next(g) | rng_next(g)
        mut dhi = dhi & 0xff
        mut dlo = dlo & 0xff00
    }
    return
}

// A key to look up: random, or (3 of 4) one that the entry e matches,
// with random bits under its *.
fn query(t: *Palmtrie, g: *Rng) (hi: u64, lo: u64) {
    mut hi = rng_next(g)
    mut lo = rng_next(g)
    if t.entries > 0 && rng_below(g, 4) != 0 {
        let e: i64 = rng_below(g, t.entries)
        mut hi = t.e_dhi[e] | (hi & t.e_mhi[e])
        mut lo = t.e_dlo[e] | (lo & t.e_mlo[e])
    }
    return
}

// The number of n lookups for which the Palmtrie gives another entry
// than a look at every entry does.
fn differ(t: *Palmtrie, n: i64, seed: u64) (r: i64) {
    let g = rng_new(seed)
    mut r = 0
    for i in 0..n {
        let (hi, lo) = query(t, g)
        if palmtrie_find(t, hi, lo) != palmtrie_scan(t, hi, lo) {
            mut r = r + 1
        }
    }
    free(g)
}

// The same for the Palmtrie+ of the table, by the values.
fn differ_plus(t: *Palmtrie, p: *PalmPlus, n: i64, seed: u64) (r: i64) {
    let g = rng_new(seed)
    let stack: [u32] = make([u32], PALM_STACK)
    mut r = 0
    for i in 0..n {
        let (hi, lo) = query(t, g)
        let e: i64 = palmtrie_scan(t, hi, lo)
        let want: u64 = 0
        if e >= 0 {
            mut want = t.e_val[e]
        }
        if pplus_lookup(p, hi, lo, stack) != want {
            mut r = r + 1
        }
        if pplus_walk(p, hi, lo, stack) != want {
            mut r = r + 1
        }
    }
    free(stack)
    free(g)
}

// The same for the lookup of many keys at once.
fn differ_many(t: *Palmtrie, p: *PalmPlus, n: i64, seed: u64) (r: i64) {
    let g = rng_new(seed)
    let stack: [u32] = make([u32], PALM_STACK)
    let keys: [u64] = make([u64], 2 * n)
    let out: [u64] = make([u64], n)
    for i in 0..n {
        let (hi, lo) = query(t, g)
        mut keys[2 * i] = hi
        mut keys[2 * i + 1] = lo
    }
    let e = pplus_lookup_n(p, keys, out, stack)
    mut r = 0
    for i in 0..n {
        if out[i] != pplus_walk(p, keys[2 * i], keys[2 * i + 1], stack) {
            mut r = r + 1
        }
    }
    free(keys)
    free(out)
    free(stack)
    free(g)
}

// A table of n random entries of the stride k, each with a priority of
// its own (so that one entry is the answer) and the value number + 1.
fn table(k: i64, n: i64, kind: i64, seed: u64) (r: *Palmtrie) {
    mut r = palmtrie_new(k)
    let g = rng_new(seed)
    for i in 0..n {
        let (dhi, dlo, mhi, mlo) = random_key(g, kind)
        let e = palmtrie_add(r, dhi, dlo, mhi, mlo, (i * 7919) % 100003 * 100 + i % 100, i + 1)
    }
    free(g)
}

fn main() (r: i64) {
    // every stride, three kinds of keys
    for k in 1..=8 {
        for kind in 0..3 {
            let t = table(k, 3000, kind, 100 + k * 10 + kind)
            check(differ(t, 4000, 7 + k) == 0, format("stride {k}, keys of kind {kind}: Palmtrie"))
            let p = palmtrie_commit(t)
            check(differ_plus(t, p, 4000, 9 + k) == 0, format("stride {k}, keys of kind {kind}: Palmtrie+"))
            check(p.entries == t.live, format("stride {k}, keys of kind {kind}: every entry is a leaf"))
            check(differ_many(t, p, 5000, 13 + k) == 0, format("stride {k}, keys of kind {kind}: many keys at once"))
            pplus_free(p)
            palmtrie_free(t)
        }
    }

    // entries taken away and put back, and a key added twice
    let t = table(4, 2000, 0, 55)
    let g = rng_new(55)
    let n: i64 = t.entries
    let gone: i64 = 0
    for e in 0..n {
        if (e % 3) == 0 {
            if palmtrie_del(t, t.e_dhi[e], t.e_dlo[e], t.e_mhi[e], t.e_mlo[e]) == 0 {
                mut gone = gone + 1
            }
        }
    }
    check(gone > 600 && t.live == n - gone, "entries taken away")
    check(differ(t, 4000, 61) == 0, "after taking away: Palmtrie")
    let p = palmtrie_commit(t)
    check(differ_plus(t, p, 4000, 67) == 0 && p.entries == t.live, "after taking away: Palmtrie+")
    pplus_free(p)
    check(palmtrie_del(t, t.e_dhi[0], t.e_dlo[0], t.e_mhi[0], t.e_mlo[0]) == 1, "an entry is taken away once")
    for e in 0..n {
        if (e % 6) == 0 {
            let x = palmtrie_add(t, t.e_dhi[e], t.e_dlo[e], t.e_mhi[e], t.e_mlo[e], 20000000 + e, e + 1)
        }
    }
    check(t.entries == n, "an entry that comes back is the same entry")
    check(differ(t, 4000, 71) == 0, "after putting back: Palmtrie")
    check(palmtrie_add(t, t.e_dhi[5], t.e_dlo[5], t.e_mhi[5], t.e_mlo[5], 0, 99) == 1 && t.e_val[5] == 6, "a lower priority does not replace an entry")
    check(palmtrie_add(t, t.e_dhi[5], t.e_dlo[5], t.e_mhi[5], t.e_mlo[5], 90000000, 99) == 0 && t.e_val[5] == 99, "a higher one does")
    check(palmtrie_add(t, 1, 2, 3, 4, -1, 5) == -1 && palmtrie_add(t, 1, 2, 3, 4, 1, 0) == -1, "no priority below 0 and no value 0")
    palmtrie_free(t)
    free(g)

    // nothing, one entry, the entry of all *
    let e0 = palmtrie_new(8)
    let stack: [u32] = make([u32], PALM_STACK)
    let p0 = palmtrie_commit(e0)
    check(palmtrie_lookup(e0, 1, 2) == 0 && pplus_lookup(p0, 1, 2, stack) == 0, "an empty table matches nothing")
    pplus_free(p0)
    let all: u64 = 0xffffffffffffffff
    let x1 = palmtrie_add(e0, 0, 0, all, all, 1, 7)
    let p1 = palmtrie_commit(e0)
    check(palmtrie_lookup(e0, 12345, 678) == 7 && pplus_lookup(p1, 12345, 678, stack) == 7, "the key of all * matches every key")
    pplus_free(p1)
    let x2 = palmtrie_add(e0, 5, 6, 0, 0, 2, 8)
    let p2 = palmtrie_commit(e0)
    check(palmtrie_lookup(e0, 5, 6) == 8 && pplus_lookup(p2, 5, 6, stack) == 8, "a key without * matches itself")
    check(palmtrie_lookup(e0, 5, 7) == 7 && pplus_lookup(p2, 5, 7, stack) == 7, "and no other key")
    pplus_free(p2)
    palmtrie_free(e0)

    println(g_fail)
    mut r = g_fail
}
