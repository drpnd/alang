// examples/trie/tables.al: routing tables and addresses to try them with.
//
// The tables are made up, from a seed, so that every run has the same
// one: no file of real routes is needed.  routes_internet4 has the shape
// of the IPv4 table of the Internet (most routes are /24, a few are
// short, and routes lie in clusters that share next hops);
// routes_hosts4 is the table of a network with very many single
// addresses, which does not fit in the caches; routes_internet6 is an
// IPv6 table.  Each adds its routes to a Rib (rib.al).

import "examples/trie/rib.al"

// Random numbers: xorshift64*, from a seed that is not 0.
struct Rng {
    s: u64
}

fn rng_new(seed: u64) (r: *Rng) {
    mut r = make(Rng)
    mut r.s = seed * 0x9e3779b97f4a7c15 + 0x2545f4914f6cdd1d
    if r.s == 0 {
        mut r.s = 1
    }
}

// The next 64 random bits.
fn rng_next(g: *Rng) (r: u64) {
    let x: u64 = g.s
    mut x = x ^ (x >> 12)
    mut x = x ^ (x << 25)
    mut x = x ^ (x >> 27)
    mut g.s = x
    mut r = x * 0x2545f4914f6cdd1d
}

// A random number from 0 to n - 1 (n up to 2^32).
fn rng_below(g: *Rng, n: i64) (r: i64) {
    mut r = ((rng_next(g) >> 32) * n) >> 32
}

// How many of 10000 routes of the Internet have each length from 8 to
// 24 (the counts of a table of 2024, rounded), and what is left for /25
// to /32.
fn len4_share(len: i64) (r: i64) {
    mut r = match len {
        8 => 1,
        9 => 1,
        10 => 1,
        11 => 2,
        12 => 4,
        13 => 7,
        14 => 13,
        15 => 21,
        16 => 142,
        17 => 86,
        18 => 144,
        19 => 262,
        20 => 448,
        21 => 524,
        22 => 1109,
        23 => 1027,
        24 => 6158,
        _ => 0
    }
}

// The length of a route of the Internet, by those shares; a few of
// 10000 are longer than /24.
fn len4_random(g: *Rng) (r: i64) {
    let x: i64 = rng_below(g, 10000)
    mut r = 8
    let done: bool = false
    while r <= 24 && !done {
        let share = len4_share(r)
        if x < share {
            mut done = true
        } else {
            mut x = x - share
            mut r = r + 1
        }
    }
    if !done {
        mut r = 25 + rng_below(g, 8)
    }
}

// About n routes with the shape of the IPv4 table of the Internet, with
// next hops from 1 to hops.  Routes come in clusters: a route starts
// with one of `n / 12` blocks of 16 bits, and 7 of 10 routes in a block
// have the next hop of the block.  Gives the number of routes added
// (routes made twice count once).
fn routes_internet4(t: *Rib, n: i64, hops: i64, seed: u64) (r: i64) {
    let g = rng_new(seed)
    let nblocks: i64 = n / 12 + 1
    if nblocks > 40000 {
        mut nblocks = 40000
    }
    let blocks: [u32] = make([u32], nblocks)
    let bhop: [u16] = make([u16], nblocks)
    for b in 0..nblocks {
        // the first byte from 1 to 223
        mut blocks[b] = ((1 + rng_below(g, 223)) << 8) | rng_below(g, 256)
        mut bhop[b] = 1 + rng_below(g, hops)
    }
    let before: i64 = t.routes
    for i in 0..n {
        let len: i64 = len4_random(g)
        let b: i64 = rng_below(g, nblocks)
        // blocks with low numbers are taken more often
        if rng_below(g, 2) == 0 {
            mut b = rng_below(g, nblocks / 8 + 1)
        }
        let a: u64 = (blocks[b] << 16) | rng_below(g, 65536)
        // the bits behind the length are 0
        mut a = (a >> (32 - len)) << (32 - len)
        let hop: i64 = bhop[b]
        if rng_below(g, 10) >= 7 {
            mut hop = 1 + rng_below(g, hops)
        }
        rib_add(t, a << 32, 0, len, hop)
    }
    mut r = t.routes - before
    free(blocks)
    free(bhop)
    free(g)
}

// n routes of single addresses (/32) spread over 10.0.0.0/8, each with
// a next hop of its own choosing from 1 to hops, under one route for
// the whole /8.  Nothing can be joined, so the table is large.
fn routes_hosts4(t: *Rib, n: i64, hops: i64, seed: u64) (r: i64) {
    let g = rng_new(seed)
    let before: i64 = t.routes
    rib_add(t, 0x0a00000000000000, 0, 8, 1)
    for i in 0..n {
        let a: u64 = 0x0a000000 | rng_below(g, 1 << 24)
        rib_add(t, a << 32, 0, 32, 1 + rng_below(g, hops))
    }
    mut r = t.routes - before
    free(g)
}

// About n routes of an IPv6 table: routes of 2000::/3 from /29 to /48
// (most are /32, /40, /44 and /48) in clusters, and some /64 and /128.
fn routes_internet6(t: *Rib, n: i64, hops: i64, seed: u64) (r: i64) {
    let g = rng_new(seed)
    let nblocks: i64 = n / 6 + 1
    let blocks: [u32] = make([u32], nblocks)
    let bhop: [u16] = make([u16], nblocks)
    for b in 0..nblocks {
        // 2000::/3, then 29 random bits: a block is a /32
        mut blocks[b] = 0x20000000 | rng_below(g, 1 << 29)
        mut bhop[b] = 1 + rng_below(g, hops)
    }
    let before: i64 = t.routes
    for i in 0..n {
        let x: i64 = rng_below(g, 100)
        let len: i64 = 48
        if x < 20 {
            mut len = 32
        } else if x < 30 {
            mut len = 29 + rng_below(g, 8)
        } else if x < 42 {
            mut len = 40
        } else if x < 54 {
            mut len = 44
        } else if x < 92 {
            mut len = 48
        } else if x < 97 {
            mut len = 64
        } else {
            mut len = 128
        }
        let b: i64 = rng_below(g, nblocks)
        let hi: u64 = (blocks[b] << 32) | (rng_next(g) >> 32)
        let lo: u64 = rng_next(g)
        // the bits behind the length are 0
        if len < 64 {
            mut hi = (hi >> (64 - len)) << (64 - len)
            mut lo = 0
        } else if len == 64 {
            mut lo = 0
        }
        let hop: i64 = bhop[b]
        if rng_below(g, 10) >= 7 {
            mut hop = 1 + rng_below(g, hops)
        }
        rib_add(t, hi, lo, len, hop)
    }
    mut r = t.routes - before
    free(blocks)
    free(bhop)
    free(g)
}
