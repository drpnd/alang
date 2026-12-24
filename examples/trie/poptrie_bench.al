// examples/trie/poptrie_bench.al: how fast Poptrie looks addresses up.
//
//   parser examples/trie/poptrie_bench.al bench.dfasm     (in the top folder)
//   dfvm-as bench.dfasm bench --exec
//   ./bench [ROUTES [HOSTS]]
//
// It makes two tables, one with the shape of the IPv4 table of the
// Internet (ROUTES routes, 1000000 when not given) and one of HOSTS
// single addresses in 10.0.0.0/8 (4000000), which is larger than the
// caches of a processor, and measures for each the lookups of 2^20
// random addresses: one call for each address, one call for all of them
// (poptrie_lookup4_n, whose loop the assembler may run for several
// addresses at once), and one call for every 32 of them, as a program
// does that gets its packets in small bunches.  It prints millions of
// lookups a second, the best of 8 runs.  Built with --pipeline=0 the
// loops run as they are written, with --pipeline=2 always interleaved;
// the default measures which is faster while it runs.

import "examples/trie/poptrie.al"
import "examples/trie/tables.al"
import "lib/time.al"
import "lib/str.al"

const RUNS = 8

// Millions a second for n lookups in ns nanoseconds, with one digit
// behind the point.
fn rate(n: i64, ns: i64) (r: f64) {
    mut r = f64(n * 10000 / (ns + 1)) / 10.0
}

fn measure(t: *Poptrie, name: string, keys: [u32]) {
    let n: i64 = keys.len
    let out: [u16] = make([u16], n)
    let best1: i64 = 0x7fffffffffffffff
    let bestn: i64 = 0x7fffffffffffffff
    let best32: i64 = 0x7fffffffffffffff
    let sum1: i64 = 0
    let sumn: i64 = 0
    let sum32: i64 = 0
    for run in 0..RUNS {
        mut sum1 = 0
        let t0 = time_clock_ns()
        for i in 0..n {
            mut sum1 = sum1 + poptrie_lookup4(t, keys[i])
        }
        let t1 = time_clock_ns()
        let e: i64 = poptrie_lookup4_n(t.dir, t.nodes, t.leaves, t.s, keys, out)
        let t2 = time_clock_ns()
        mut sumn = 0
        for i in 0..n {
            mut sumn = sumn + out[i]
        }
        let t3 = time_clock_ns()
        let at: i64 = 0
        while at + 32 <= n {
            mut e = poptrie_lookup4_n(t.dir, t.nodes, t.leaves, t.s, keys[at..at + 32], out[at..at + 32])
            mut at = at + 32
        }
        let t4 = time_clock_ns()
        mut sum32 = 0
        for i in 0..n {
            mut sum32 = sum32 + out[i]
        }
        if t1 - t0 < best1 {
            mut best1 = t1 - t0
        }
        if t2 - t1 < bestn {
            mut bestn = t2 - t1
        }
        if t4 - t3 < best32 {
            mut best32 = t4 - t3
        }
    }
    let r1 = rate(n, best1)
    let rn = rate(n, bestn)
    let r32 = rate(n, best32)
    let same: bool = sum1 == sumn && sum1 == sum32
    println(format("{name}: one by one {r1:.1}, all at once {rn:.1}, 32 at once {r32:.1} million lookups a second; the same results: {same}"))
    free(out)
}

fn number(s: string, d: i64) (r: i64) {
    mut r = 0
    let i: i64 = 0
    while str_at(s, i) >= '0' && str_at(s, i) <= '9' {
        mut r = r * 10 + (str_at(s, i) - '0')
        mut i = i + 1
    }
    if i == 0 {
        mut r = d
    }
}

fn main(args: [string]) (r: i64) {
    let routes: i64 = 1000000
    let hosts: i64 = 4000000
    if args.len > 1 {
        mut routes = number(args[1], routes)
    }
    if args.len > 2 {
        mut hosts = number(args[2], hosts)
    }
    let n: i64 = 1 << 20
    let g = rng_new(99)
    let keys: [u32] = make([u32], n)

    let t = poptrie_new(18, 21, 23)
    let added = routes_internet4(t.rib, routes, 60, 7)
    let t0 = time_clock_ns()
    let e = poptrie_build(t)
    let ms = (time_clock_ns() - t0) / 1000000
    let kb = poptrie_bytes(t) / 1024
    println(format("Internet: {added} routes, made in {ms} ms: {t.nb.used} nodes, {t.lb.used} leaves, {kb} KiB"))
    for i in 0..n {
        mut keys[i] = u32(rng_next(g) >> 32)
    }
    measure(t, "  random addresses", keys)
    // addresses that have a route
    let j: i64 = 0
    while j < n {
        let a: u32 = u32(rng_next(g) >> 32)
        if poptrie_lookup4(t, a) != 0 {
            mut keys[j] = a
            mut j = j + 1
        }
    }
    measure(t, "  addresses with a route", keys)
    poptrie_free(t)

    if hosts > 0 {
        let h = poptrie_new(18, 23, 24)
        let hn = routes_hosts4(h.rib, hosts, 250, 5)
        mut t0 = time_clock_ns()
        mut e = poptrie_build(h)
        mut ms = (time_clock_ns() - t0) / 1000000
        mut kb = poptrie_bytes(h) / 1024
        println(format("Hosts: {hn} routes, made in {ms} ms: {h.nb.used} nodes, {h.lb.used} leaves, {kb} KiB"))
        if e != 0 {
            println("  (not all of them: the table has no more room)")
        }
        for i in 0..n {
            mut keys[i] = u32(0x0a000000 | (rng_next(g) >> 40))
        }
        measure(h, "  addresses of 10.0.0.0/8", keys)
        poptrie_free(h)
    }
    mut r = 0
}
