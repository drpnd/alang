// examples/trie/buddy.al: a buddy allocator of runs of indexes.
//
// Poptrie keeps the children of a node next to each other in one array,
// so it needs runs of indexes of many lengths that come and go as routes
// change.  A Buddy hands out runs of 2^k indexes of the range
// 0 .. 2^order - 1 and takes them back; two free runs that are the two
// halves of a run twice as long are joined again (they are buddies), so
// the range does not crumble.
//
// It knows nothing of what lies at the indexes: the owner keeps an array
// of that many elements.  The free runs of each length are a list, kept
// in three slices beside the range (the first index of a free run holds
// the links and the length), so the elements themselves may be as small
// as two bytes.

struct Buddy {
    order: i64,      // the range is 2^order indexes
    head: [i32],     // by k: the first free run of 2^k indexes, -1: none
    next: [i32],     // by the first index of a free run: the next and
    prev: [i32],     //   the one before in its list, -1: none
    free: [u8],      // by the first index of a free run: k + 1; else 0
    used: i64        // the indexes handed out
}

// A Buddy of 2^order indexes, all free.
fn buddy_new(order: i64) (r: *Buddy) {
    mut r = make(Buddy)
    mut r.order = order
    mut r.head = make([i32], order + 1)
    mut r.next = make([i32], 1 << order)
    mut r.prev = make([i32], 1 << order)
    mut r.free = make([u8], 1 << order)
    for k in 0..order {
        mut r.head[k] = -1
    }
    mut r.head[order] = 0
    mut r.next[0] = -1
    mut r.prev[0] = -1
    mut r.free[0] = order + 1
}

fn buddy_free_all(b: *Buddy) {
    free(b.head)
    free(b.next)
    free(b.prev)
    free(b.free)
    free(b)
}

// The run at index i, of 2^k indexes, onto its list.
fn buddy_put(b: *Buddy, i: i64, k: i64) {
    let h: i64 = b.head[k]
    mut b.next[i] = h
    mut b.prev[i] = -1
    if h >= 0 {
        mut b.prev[h] = i
    }
    mut b.head[k] = i
    mut b.free[i] = k + 1
}

// The free run at index i, of 2^k indexes, off its list.
fn buddy_take(b: *Buddy, i: i64, k: i64) {
    let n: i64 = b.next[i]
    let p: i64 = b.prev[i]
    if p >= 0 {
        mut b.next[p] = n
    } else {
        mut b.head[k] = n
    }
    if n >= 0 {
        mut b.prev[n] = p
    }
    mut b.free[i] = 0
}

// The least k with 2^k >= n (n at least 1).
fn buddy_order(n: i64) (r: i64) {
    mut r = 64 - clz(n - 1)
    if n <= 1 {
        mut r = 0
    }
}

// The first index of a run of 2^k free indexes, which are free no more;
// -1 when there is none.
fn buddy_alloc(b: *Buddy, k: i64) (r: i64) {
    let j: i64 = k
    mut r = -1
    while j <= b.order && r < 0 {
        if b.head[j] >= 0 {
            mut r = b.head[j]
        } else {
            mut j = j + 1
        }
    }
    if r >= 0 {
        buddy_take(b, r, j)
        // cut it in halves down to 2^k, the upper halves stay free
        while j > k {
            mut j = j - 1
            buddy_put(b, r + (1 << j), j)
        }
        mut b.used = b.used + (1 << k)
    }
}

// The run of 2^k indexes at i is free again.
fn buddy_release(b: *Buddy, i: i64, k: i64) {
    let at: i64 = i
    let j: i64 = k
    let joined: bool = true
    mut b.used = b.used - (1 << k)
    while j < b.order && joined {
        let other: i64 = at ^ (1 << j)
        if b.free[other] == j + 1 {
            buddy_take(b, other, j)
            if other < at {
                mut at = other
            }
            mut j = j + 1
        } else {
            mut joined = false
        }
    }
    buddy_put(b, at, j)
}
