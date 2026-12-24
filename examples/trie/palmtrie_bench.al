// examples/trie/palmtrie_bench.al: how fast Palmtrie finds the rule for
// a packet.
//
//   parser examples/trie/palmtrie_bench.al bench.dfasm    (in the top folder)
//   dfvm-as bench.dfasm bench --exec
//   ./bench [Q...]
//
// For every Q (0 to 16; 4, 8, 12 and 16 when none is given) it makes
// the access list of a campus network of 2^Q departments, 18 * 2^Q
// ternary keys (acl.al), as a sorted list (up to Q = 8), a Palmtrie of
// the stride 8 and the Palmtrie+ of the strides 6 and 8, and measures
// the lookups of 2^18 packets of two kinds of traffic: uniform (a
// packet for a random key of the list) and a scan of the addresses of
// the network.  It prints millions of lookups a second, the best of 5
// runs: one call for each packet, and for the Palmtrie+ one call for
// all packets (pplus_lookup_n, whose loop the assembler may run for
// several packets at once).  Built with --pipeline=0 the loops run as
// they are written, with --pipeline=2 always interleaved; the default
// measures which is faster while it runs.

import "examples/trie/acl.al"
import "lib/time.al"
import "lib/str.al"

const RUNS = 5

fn rate(n: i64, ns: i64) (r: f64) {
    mut r = f64(n * 100000 / (ns + 1)) / 100.0
}

// The best time of RUNS runs of the lookups of the keys in the sorted
// list, with their sum.
fn time_sorted(s: *SortedList, keys: [u64]) (ns: i64, sum: u64) {
    mut ns = 0x7fffffffffffffff
    // (a long list is slow: fewer packets)
    let n: i64 = keys.len / 2
    for run in 0..RUNS {
        mut sum = 0
        let t0 = time_clock_ns()
        for i in 0..n {
            mut sum = sum + sorted_lookup(s, keys[2 * i], keys[2 * i + 1])
        }
        let dt = time_clock_ns() - t0
        if dt < ns {
            mut ns = dt
        }
    }
    return
}

fn time_palmtrie(t: *Palmtrie, keys: [u64]) (ns: i64, sum: u64) {
    mut ns = 0x7fffffffffffffff
    let n: i64 = keys.len / 2
    for run in 0..RUNS {
        mut sum = 0
        let t0 = time_clock_ns()
        for i in 0..n {
            mut sum = sum + palmtrie_lookup(t, keys[2 * i], keys[2 * i + 1])
        }
        let dt = time_clock_ns() - t0
        if dt < ns {
            mut ns = dt
        }
    }
    return
}

fn time_plus(p: *PalmPlus, keys: [u64], stack: [u32]) (ns: i64, sum: u64) {
    mut ns = 0x7fffffffffffffff
    let n: i64 = keys.len / 2
    for run in 0..RUNS {
        mut sum = 0
        let t0 = time_clock_ns()
        for i in 0..n {
            mut sum = sum + pplus_lookup(p, keys[2 * i], keys[2 * i + 1], stack)
        }
        let dt = time_clock_ns() - t0
        if dt < ns {
            mut ns = dt
        }
    }
    return
}

fn time_plus_n(p: *PalmPlus, keys: [u64], out: [u64], stack: [u32]) (ns: i64, sum: u64) {
    mut ns = 0x7fffffffffffffff
    let n: i64 = keys.len / 2
    for run in 0..RUNS {
        let t0 = time_clock_ns()
        let e = pplus_lookup_n(p, keys, out, stack)
        let dt = time_clock_ns() - t0
        if dt < ns {
            mut ns = dt
        }
    }
    mut sum = 0
    for i in 0..n {
        mut sum = sum + out[i]
    }
    return
}

fn traffic(name: string, q: i64, t: *Palmtrie, sl: *SortedList, p6: *PalmPlus, p8: *PalmPlus, keys: [u64]) {
    let n: i64 = keys.len / 2
    let out: [u64] = make([u64], n)
    let stack: [u32] = make([u32], PALM_STACK)
    print(format("  {name}:"))
    let want: u64 = 0
    let same: bool = true
    if q <= 8 {
        // (fewer packets for a list that is tried key by key)
        let m: i64 = n >> q
        let (ns, sum) = time_sorted(sl, keys[0..2 * m])
        let rs = rate(m, ns)
        print(format(" sorted list {rs:.2},"))
    }
    let (nt, st) = time_palmtrie(t, keys)
    mut want = st
    let (n6, s6) = time_plus(p6, keys, stack)
    let (n6n, s6n) = time_plus_n(p6, keys, out, stack)
    let (n8, s8) = time_plus(p8, keys, stack)
    let (n8n, s8n) = time_plus_n(p8, keys, out, stack)
    mut same = s6 == want && s6n == want && s8 == want && s8n == want
    let rt = rate(n, nt)
    let r6 = rate(n, n6)
    let r6n = rate(n, n6n)
    let r8 = rate(n, n8)
    let r8n = rate(n, n8n)
    println(format(" Palmtrie {rt:.2}, Palmtrie+ (6) {r6:.2}, all at once {r6n:.2}, Palmtrie+ (8) {r8:.2}, all at once {r8n:.2}; the same results: {same}"))
    free(out)
    free(stack)
}

fn one(q: i64) {
    let n: i64 = 1 << 18
    let t0 = time_clock_ns()
    let t8 = palmtrie_new(8)
    let keys8 = acl_campus(t8, q)
    let t1 = time_clock_ns()
    let p8 = palmtrie_commit(t8)
    let t2 = time_clock_ns()
    let t6 = palmtrie_new(6)
    let keys6 = acl_campus(t6, q)
    let p6 = palmtrie_commit(t6)
    let sl = sorted_list(t8)
    let ms_add = (t1 - t0) / 1000000
    let ms_commit = (t2 - t1) / 1000000
    let kb6 = pplus_bytes(p6) / 1024
    let kb8 = pplus_bytes(p8) / 1024
    println(format("D{q}: {keys8} keys; a Palmtrie of them in {ms_add} ms, its Palmtrie+ in {ms_commit} ms; Palmtrie+ (6) {kb6} KiB, Palmtrie+ (8) {kb8} KiB"))
    let g = rng_new(31 + q)
    let keys: [u64] = make([u64], 2 * n)
    acl_uniform(t8, g, keys)
    traffic("uniform", q, t8, sl, p6, p8, keys)
    acl_scan(g, keys, 0)
    traffic("scan", q, t8, sl, p6, p8, keys)
    free(keys)
    free(g)
    sorted_free(sl)
    pplus_free(p6)
    pplus_free(p8)
    palmtrie_free(t6)
    palmtrie_free(t8)
}

fn number(s: string) (r: i64) {
    mut r = 0
    let i: i64 = 0
    while str_at(s, i) >= '0' && str_at(s, i) <= '9' {
        mut r = r * 10 + (str_at(s, i) - '0')
        mut i = i + 1
    }
}

fn main(args: [string]) (r: i64) {
    println("millions of lookups a second")
    if args.len > 1 {
        for i in 1..args.len {
            let q: i64 = number(args[i])
            if q <= 16 {
                one(q)
            }
        }
    } else {
        one(4)
        one(8)
        one(12)
        one(16)
    }
    mut r = 0
}
