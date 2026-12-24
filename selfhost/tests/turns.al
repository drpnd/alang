// Loops of kernel functions whose turns are independent
// (dfvm/ASSEMBLY.md, "Turns that wait for memory"): every kernel here
// has such a loop, in another shape, and main prints sums of what they
// give for many numbers of turns.  run_kernel_tests.sh builds this file
// with --pipeline=0, 1 and 2 and several --turns, and the outputs must
// be the same.  With an argument: the number of a case that ends the
// program (a check of an index that fails inside a turn).

// out[i] = t[x[i]]: one load that waits.
kernel fn gather(t: [u64], x: [u32], out: [u64]) (r: i64) {
    let i: i64 = 0
    while i < x.len && i < out.len {
        mut out[i] = t[x[i]]
        mut i = i + 1
    }
    mut r = i
}

// Three steps from one element to the next, with a branch.
kernel fn chase3(next: [u32], val: [u64], x: [u32], out: [u64]) (r: i64) {
    let i: i64 = 0
    while i < x.len && i < out.len {
        let a: u64 = next[x[i]]
        let b: u64 = next[a]
        let v: u64 = val[b]
        if (v & 1) != 0 {
            mut v = v + val[next[b]]
        } else {
            mut v = v ^ a
        }
        mut out[i] = v
        mut i = i + 1
    }
    mut r = i
}

// A walk of as many steps as the data says: a loop in the turn, with a
// break and a continue of its own.
kernel fn walk(next: [u32], val: [u64], x: [u32], out: [u64], limit: i64) (r: i64) {
    let i: i64 = 0
    while i < x.len && i < out.len {
        let p: u64 = x[i]
        let sum: u64 = 0
        let steps: i64 = 0
        while p != 0 {
            mut steps = steps + 1
            if steps > limit {
                break
            }
            let v: u64 = val[p]
            mut p = next[p]
            if (v & 3) == 0 {
                continue
            }
            mut sum = sum + v
        }
        mut out[i] = sum * 31 + u64(steps)
        mut i = i + 1
    }
    mut r = i
}

// Two slices are written, and a step of 2: a turn reads x[i] and
// x[i + 1].
kernel fn pairs(t: [u64], x: [u32], lo: [u64], hi: [u32]) (r: i64) {
    let i: i64 = 0
    while i + 1 < x.len && i < lo.len && i < hi.len {
        let a: u64 = t[x[i]]
        let b: u64 = t[x[i + 1]]
        mut lo[i] = a + b
        mut hi[i] = u32(((a ^ b) >> 7) & 0xffffffff)
        mut i = i + 2
    }
    mut r = i
}

struct Acc {
    n: i64,
    best: u64,
    f: f64
}

// A struct, floats and the bit counts in a turn, and a for loop.
kernel fn mixed(t: [u64], w: [f64], x: [u32], out: [u64]) (r: i64) {
    let i: i64 = 0
    while i < x.len && i < out.len {
        let acc: Acc = Acc { n: 0, best: 0, f: 0.5 }
        let k: u64 = x[i]
        for j in 0..3 {
            let v: u64 = t[(k + u64(j) * 17) % u64(t.len)]
            mut acc.n = acc.n + popcount(v) + ctz(v | 256) + clz(v | 1)
            if v > acc.best {
                mut acc.best = v
            }
            mut acc.f = acc.f + w[v % u64(w.len)] * 0.25
            mut k = v >> 3
        }
        mut out[i] = acc.best + u64(acc.n * 1000 + i64(acc.f * 8.0))
        mut i = i + 1
    }
    mut r = i
}

// A tree in two slices (the children of node n are kid[2 * n] and
// kid[2 * n + 1], 0 for none), searched with a stack of the turn's own:
// the sum of val over the nodes below x[i] that key lets through.
kernel fn tree(kid: [u32], val: [u64], x: [u32], out: [u64]) (r: i64) {
    let i: i64 = 0
    while i < x.len && i < out.len {
        let st: [u32] = frame([u32], 48)
        let sp: i64 = 1
        let sum: u64 = 0
        let key: u64 = x[i]
        mut st[0] = u32(1 + key % 7)
        while sp > 0 {
            mut sp = sp - 1
            let n: u64 = st[sp]
            let v: u64 = val[n]
            mut sum = sum + v
            if ((v ^ key) & 1) == 0 && sp < 46 {
                let a: u64 = kid[2 * n]
                let b: u64 = kid[2 * n + 1]
                if a != 0 {
                    mut st[sp] = u32(a)
                    mut sp = sp + 1
                }
                if b != 0 {
                    mut st[sp] = u32(b)
                    mut sp = sp + 1
                }
            }
        }
        mut out[i] = sum
        mut i = i + 1
    }
    mut r = i
}

// The slice that is written is read too, each turn at its own element.
kernel fn in_place(t: [u64], a: [u64]) (r: i64) {
    let i: i64 = 0
    while i < a.len {
        let v: u64 = a[i]
        mut a[i] = t[v % u64(t.len)] + v
        mut i = i + 1
    }
    mut r = i
}

// Entries on the stack below the address of a load that waits, and many
// locals of the function: more than there are registers for.
kernel fn deep(t: [u64], u: [u64], x: [u32], out: [u64], c0: i64, c1: i64, c2: i64, c3: i64, c4: i64, c5: i64, c6: i64, c7: i64) (r: i64) {
    let i: i64 = 0
    let d0: i64 = c0 + c1
    let d1: i64 = c2 * 3
    let d2: i64 = c3 ^ c4
    let d3: i64 = c5 - c6
    let d4: i64 = c7 + 11
    while i < x.len && i < out.len {
        let k: u64 = x[i]
        let p: u64 = u64(c0) + t[k] * (u64(d0) + u[t[k] % u64(u.len)])
        let q: u64 = u64(d1) + (t[(k * 7 + u64(c1)) % u64(t.len)] ^ (u64(d2) & u[(k + u64(c2)) % u64(u.len)]))
        mut out[i] = (p ^ q) + u64(c3 * d3 + c4 + c5 * d4 + c6 + c7)
        mut i = i + 1
    }
    mut r = i
}

// Not independent: the turns share a sum.  It stays as it is written.
kernel fn total(t: [u64], x: [u32]) (r: u64) {
    let i: i64 = 0
    let sum: u64 = 0
    while i < x.len {
        mut sum = sum * 3 + t[x[i]]
        mut i = i + 1
    }
    mut r = sum
}

// A loop of independent turns inside a loop that is not: every row of
// the outer loop runs the inner one.
kernel fn rows(t: [u64], x: [u32], out: [u64], n: i64) (r: i64) {
    let row: i64 = 0
    let done: i64 = 0
    while row < n {
        let j: i64 = 0
        while j < x.len && j < out.len {
            mut out[j] = out[j] + t[(x[j] + row) % t.len]
            mut j = j + 1
        }
        mut done = done + j
        mut row = row + 1
    }
    mut r = done
}

// What a turn has in its locals where it waits: a value on its way
// into a sum while the table is read (its last use), one that is read
// behind the wait under a condition only, and one that is set only
// there.
kernel fn across(t: [u64], x: [u32], out: [u64]) (r: i64) {
    let i: i64 = 0
    while i < x.len && i < out.len {
        let k: u64 = x[i]
        let a: u64 = k * 5 + 1
        let b: u64 = k ^ 0x55
        let v: u64 = a + t[k]
        let c: u64 = v >> 3
        if (v & 1) != 0 {
            mut c = c + b
        }
        let m: u64 = c & 32767
        mut out[i] = c + t[m]
        mut i = i + 1
    }
    mut r = i
}

// An index that is out of range in one of the turns: the program ends
// there with the message of the check.
kernel fn fails(t: [u64], x: [u32], out: [u64]) (r: i64) {
    let i: i64 = 0
    while i < x.len && i < out.len {
        let k: u64 = x[i]
        let v: u64 = t[k]
        mut out[i] = t[v]
        mut i = i + 1
    }
    mut r = i
}

fn mix(s: u64) (r: u64) {
    let x: u64 = s
    mut x = x ^ (x >> 12)
    mut x = x ^ (x << 25)
    mut x = x ^ (x >> 27)
    mut r = x * 0x2545f4914f6cdd1d
}

fn sum_of(a: [u64], n: i64) (r: u64) {
    mut r = 0
    for i in 0..n {
        mut r = r * 1000003 + a[i]
    }
}

fn main(args: [string]) (r: i64) {
    let size: i64 = 1 << 15
    let t: [u64] = make([u64], size)
    let u: [u64] = make([u64], 4096)
    let next: [u32] = make([u32], size)
    let kid: [u32] = make([u32], 2 * size)
    let w: [f64] = make([f64], 1024)
    let s: u64 = 0x1234567
    for i in 0..size {
        mut s = mix(s + u64(i))
        mut t[i] = s
        mut s = mix(s)
        // a step goes to a lower element, so every walk ends at 0
        mut next[i] = 0
        if i > 0 {
            mut next[i] = u32(s % u64(i))
        }
    }
    for i in 0..4096 {
        mut s = mix(s)
        mut u[i] = s >> 20
    }
    for i in 0..1024 {
        mut w[i] = i * 0.125
    }
    // a tree: the children of n have higher numbers
    for n in 1..size {
        mut s = mix(s)
        if 2 * n + 1 < size && (s & 7) != 0 {
            mut kid[2 * n] = 2 * n
            mut kid[2 * n + 1] = 2 * n + 1
        }
    }
    let x: [u32] = make([u32], 6000)
    let out: [u64] = make([u64], 6000)
    let hi: [u32] = make([u32], 6000)
    for i in 0..6000 {
        mut s = mix(s)
        mut x[i] = u32(s % u64(size))
    }

    if args.len > 1 {
        // the check that fails: turn 100 of 300, and no other, loads
        // from the table at its length
        let ft: [u64] = make([u64], 1024)
        let fx: [u32] = make([u32], 300)
        for i in 0..1024 {
            mut ft[i] = (i * 7) % 1024
        }
        for i in 0..300 {
            mut fx[i] = (i * 3) % 1024
        }
        mut ft[fx[100]] = 1024
        let e = fails(ft, fx, out)
        println("not reached")
        return 1
    }

    let counts: [i64] = [0, 1, 2, 3, 7, 8, 9, 15, 16, 17, 31, 33, 64, 255, 256, 257, 1000, 2500, 6000]
    for n in counts {
        let xs = x[0..n]
        let e: i64 = gather(t, xs, out)
        println(sum_of(out, n) + e)
        mut e = chase3(next, t, xs, out)
        println(sum_of(out, n) + e)
        mut e = walk(next, t, xs, out, 9)
        println(sum_of(out, n) + e)
        mut e = pairs(t, xs, out, hi)
        println(sum_of(out, n) + hi[n / 2] + e)
        mut e = mixed(t, w, xs, out)
        println(sum_of(out, n) + e)
        mut e = tree(kid, t, xs, out)
        println(sum_of(out, n) + e)
        for i in 0..n {
            mut out[i] = x[i]
        }
        mut e = in_place(t, out[0..n])
        println(sum_of(out, n) + e)
        mut e = deep(t, u, xs, out, 1, 2, 3, 4, 5, 6, 7, 8)
        println(sum_of(out, n) + e)
        println(total(t, xs))
        mut e = rows(t, xs, out, 3)
        println(sum_of(out, n) + e)
        mut e = across(t, xs, out)
        println(sum_of(out, n) + e)
    }

    // The loop of gather entered very often with few turns, as a
    // program does that looks up a handful of keys at a time: what the
    // loop has learned stays from one run of it to the next.
    let acc: u64 = 0
    for rep in 0..3000 {
        let from = (rep * 13) % 5000
        let e: i64 = gather(t, x[from..from + 40], out)
        mut acc = acc * 7 + out[rep % 40] + e
    }
    println(acc)

    // The slice that is written is the table that is read: the turns
    // depend on each other, and the loop runs as it is written.
    let both: [u64] = make([u64], 4096)
    for i in 0..4096 {
        mut both[i] = (i * 2654435761) % 4096
    }
    let xb: [u32] = make([u32], 4096)
    for i in 0..4096 {
        mut xb[i] = (i * 40503) % 4096
    }
    let e: i64 = gather(both, xb, both)
    println(sum_of(both, 4096) + e)

    // Very many turns over a table that is larger than the caches of a
    // processor: the loop looks at the clock again while it runs, and
    // goes on in pieces of either copy.
    let big: [u64] = make([u64], 1 << 22)
    for i in 0..big.len {
        mut s = s * 6364136223846793005 + 1442695040888963407
        mut big[i] = s >> 11
    }
    let bx: [u32] = make([u32], 250000)
    let bout: [u64] = make([u64], 250000)
    for i in 0..bx.len {
        mut s = s * 6364136223846793005 + 1442695040888963407
        mut bx[i] = u32((s >> 40) & 0x3fffff)
    }
    for rep in 0..4 {
        mut e = gather(big, bx[rep..250000], bout)
        println(sum_of(bout, e) + e)
    }
    mut r = 0
}
