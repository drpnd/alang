// examples/trie/palmtrie_bench.al: how fast Palmtrie finds the rule for
// a packet.
//
//   parser examples/trie/palmtrie_bench.al bench.dfasm    (in the top folder)
//   dfvm-as bench.dfasm bench --exec
//   ./bench [Q...]
//   ./bench LIST PACKETS [N]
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
// measures which is faster while it runs.  On macOS more lines say what
// a lookup costs the processor: its instructions and its cycles
// (lib/perf.al).
//
// With two files it measures a list and packets of the C code of the
// paper instead (its datasets, as its program palmtrie_eval_acl reads
// them): LIST has an entry a line, "KEY MASK PRIORITY VALUE", and
// PACKETS a key a line; a key is 32 hexadecimal digits, the 16 bytes of
// its 128 bits from the lowest byte.  At most N packets are read (all,
// up to 2^24, when N is not given), and each is looked up 3 times.  The
// priorities of the file may be below 0 (those of the largest list of
// the paper are): 2^20 is added to each.  The value of an entry is that
// priority plus 1 here, and the sum of what all packets found is
// printed, to compare with the C code.

import "examples/trie/acl.al"
import "examples/trie/addr.al"
import "lib/time.al"
import "lib/str.al"
import "lib/perf.al"

// How often the packets are looked up; the best time counts.
let g_runs: i64 = 5

fn rate(n: i64, ns: i64) (r: f64) {
    mut r = f64(n * 100000 / (ns + 1)) / 100.0
}

// The best time of RUNS runs of the lookups of the keys in the sorted
// list, with their sum.
fn time_sorted(s: *SortedList, keys: [u64]) (ns: i64, sum: u64) {
    mut ns = 0x7fffffffffffffff
    // (a long list is slow: fewer packets)
    let n: i64 = keys.len / 2
    for run in 0..g_runs {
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
    for run in 0..g_runs {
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
    for run in 0..g_runs {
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
    for run in 0..g_runs {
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

// What a lookup costs the processor, where the system counts it: the
// instructions and the cycles of a lookup in the Palmtrie+ p, with one
// call for all keys and with a call for each.
fn cost(p: *PalmPlus, name: string, keys: [u64], out: [u64], stack: [u32]) {
    let n: i64 = keys.len / 2
    let c = perf_new()
    if c.counters {
        perf_start(c)
        let e = pplus_lookup_n(p, keys, out, stack)
        perf_stop(c)
        perf_print(c, format("    a lookup, {name}, all at once"), n)
        let sum: u64 = 0
        perf_start(c)
        for i in 0..n {
            mut sum = sum + pplus_lookup(p, keys[2 * i], keys[2 * i + 1], stack)
        }
        perf_stop(c)
        perf_print(c, format("    a lookup, {name}, one by one"), n)
    }
    perf_free(c)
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
    cost(p6, "Palmtrie+ (6)", keys, out, stack)
    cost(p8, "Palmtrie+ (8)", keys, out, stack)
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

// --- A list and packets from the files of the C code ---

// The 128 bits that the 32 hexadecimal digits at `at` of text are, the
// first two digits the lowest byte; next is the place behind them, -1
// when they are not 32 digits.
fn hex_key(text: [u8], at: i64) (hi: u64, lo: u64, next: i64) {
    mut hi = 0
    mut lo = 0
    mut next = at + 32
    if next > text.len {
        mut next = -1
        return
    }
    for i in 0..16 {
        let a: i64 = hex_digit(text[at + 2 * i])
        let b: i64 = hex_digit(text[at + 2 * i + 1])
        if a < 0 || b < 0 {
            mut next = -1
        } else if i < 8 {
            mut lo = lo | (u64(a * 16 + b) << (8 * i))
        } else {
            mut hi = hi | (u64(a * 16 + b) << (8 * (i - 8)))
        }
    }
    return
}

// What is added to the priorities of a file, so that none is below 0.
const LIST_PRIORITY = 1048576

// The entries of the text into the Palmtrie t, each with its priority
// (plus LIST_PRIORITY) plus 1 as its value.  Gives how many lines had
// one, or minus the number of the first line that is none.
fn list_read(t: *Palmtrie, text: [u8]) (r: i64) {
    let at: i64 = 0
    let line: i64 = 0
    mut r = 0
    while at < text.len && r >= 0 {
        mut line = line + 1
        let a: i64 = word_start(text, at)
        if a < text.len && text[a] != '\n' && text[a] != '\r' && text[a] != '#' {
            let (dhi, dlo, n1) = hex_key(text, a)
            let m: i64 = a
            if n1 >= 0 {
                mut m = word_start(text, n1)
            }
            let (mhi, mlo, n2) = hex_key(text, m)
            let prio: i64 = -1
            if n1 >= 0 && n2 >= 0 {
                let w: i64 = word_start(text, n2)
                if w < text.len && text[w] == '-' {
                    let (v, n3) = read_number(text, w + 1)
                    if v >= 0 {
                        mut prio = LIST_PRIORITY - v
                    }
                } else {
                    let (v, n3) = read_number(text, w)
                    if v >= 0 {
                        mut prio = LIST_PRIORITY + v
                    }
                }
            }
            if prio < 0 {
                mut r = -line
            } else {
                let e = palmtrie_add(t, dhi, dlo, mhi, mlo, prio, u64(prio + 1))
                mut r = r + 1
            }
        }
        mut at = line_end(text, at)
    }
}

// The keys of the packets of the text, at most max of them: two numbers
// each.
fn packets_read(text: [u8], max: i64) (keys: [u64]) {
    let lines: i64 = 1
    for i in 0..text.len {
        if text[i] == '\n' {
            mut lines = lines + 1
        }
    }
    if lines > max {
        mut lines = max
    }
    let all: [u64] = make([u64], 2 * lines)
    let n: i64 = 0
    let at: i64 = 0
    while at < text.len && n < lines {
        let a: i64 = word_start(text, at)
        let (hi, lo, next) = hex_key(text, a)
        if next >= 0 {
            mut all[2 * n] = hi
            mut all[2 * n + 1] = lo
            mut n = n + 1
        }
        mut at = line_end(text, at)
    }
    mut keys = all[0..2 * n]
}

fn from_files(list: string, packets: string, max: i64) (r: i64) {
    mut g_runs = 3
    let text = os_read_file(list)
    if g_os_err != 0 {
        println(format("cannot read {list}"))
        return 2
    }
    let t0 = time_clock_ns()
    let t8 = palmtrie_new(8)
    let n8 = list_read(t8, text)
    if n8 < 0 {
        let line = -n8
        println(format("{list}: line {line} is no entry"))
        return 2
    }
    let t1 = time_clock_ns()
    let p8 = palmtrie_commit(t8)
    let t2 = time_clock_ns()
    let t6 = palmtrie_new(6)
    let n6 = list_read(t6, text)
    let p6 = palmtrie_commit(t6)
    free(text)
    let ms_add = (t1 - t0) / 1000000
    let ms_commit = (t2 - t1) / 1000000
    let kb6 = pplus_bytes(p6) / 1024
    let kb8 = pplus_bytes(p8) / 1024
    let live = t8.live
    println(format("{n8} lines, {live} keys; a Palmtrie of them in {ms_add} ms (with reading the text), its Palmtrie+ in {ms_commit} ms; Palmtrie+ (6) {kb6} KiB, Palmtrie+ (8) {kb8} KiB"))
    let ptext = os_read_file(packets)
    if g_os_err != 0 {
        println(format("cannot read {packets}"))
        return 2
    }
    let keys = packets_read(ptext, max)
    free(ptext)
    let n: i64 = keys.len / 2
    let out: [u64] = make([u64], n)
    let stack: [u32] = make([u32], PALM_STACK)
    let (a6, s6) = time_plus(p6, keys, stack)
    let (a6n, s6n) = time_plus_n(p6, keys, out, stack)
    let (a8, s8) = time_plus(p8, keys, stack)
    let (a8n, s8n) = time_plus_n(p8, keys, out, stack)
    let r6 = rate(n, a6)
    let r6n = rate(n, a6n)
    let r8 = rate(n, a8)
    let r8n = rate(n, a8n)
    let same: bool = s6n == s6 && s8 == s6 && s8n == s6
    println(format("{n} packets: Palmtrie+ (6) {r6:.2}, all at once {r6n:.2}, Palmtrie+ (8) {r8:.2}, all at once {r8n:.2} million lookups a second; the same results: {same}; their sum: {s6}"))
    cost(p6, "Palmtrie+ (6)", keys, out, stack)
    cost(p8, "Palmtrie+ (8)", keys, out, stack)
    mut r = 0
    if !same {
        mut r = 1
    }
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
    if args.len > 2 && (str_at(args[1], 0) < '0' || str_at(args[1], 0) > '9') {
        let max: i64 = 1 << 24
        if args.len > 3 {
            mut max = number(args[3])
        }
        mut r = from_files(args[1], args[2], max)
        return
    }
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
