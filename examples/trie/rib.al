// examples/trie/rib.al: a routing table as a binary radix tree.
//
// This is the table that routes are added to and taken from (the RIB),
// and the plain way to look one up: a walk of one bit a step, keeping
// the last route passed.  poptrie.al compiles it into the table that is
// fast to search (the FIB), and the tests compare the two.
//
// An address is 128 bits, written as two numbers (hi, lo) with its first
// bit at the top of hi.  An IPv6 address fills both; an IPv4 address a
// is (a << 32, 0), so that its 32 bits are the first 32 of the key.  A
// route is an address, the number of bits that count (its length) and a
// next hop: a number from 1 to 65535 (0 says "no route").
//
// The tree lives in three slices, a node being an index: left[n] and
// right[n] are the nodes for a next bit 0 and 1 (0: none), and hop[n] is
// the next hop of the route that ends at n (0: none).  The root is node
// RIB_ROOT; node 0 is never used.

const RIB_ROOT = 1

struct Rib {
    left: [u32],
    right: [u32],
    hop: [u16],
    n: i64,         // the nodes in use
    routes: i64     // the routes in the table
}

// Bit i of the address (hi, lo), bit 0 being the first one.
fn key_bit(hi: u64, lo: u64, i: i64) (r: i64) {
    if i < 64 {
        mut r = (hi >> (63 - i)) & 1
    } else {
        mut r = (lo >> (127 - i)) & 1
    }
}

// An empty table.
fn rib_new() (r: *Rib) {
    mut r = make(Rib)
    mut r.left = make([u32], 1024)
    mut r.right = make([u32], 1024)
    mut r.hop = make([u16], 1024)
    mut r.n = 2
}

// The memory of the table given back.
fn rib_free(t: *Rib) {
    free(t.left)
    free(t.right)
    free(t.hop)
    free(t)
}

// A new node: twice the room when the slices are full.
fn rib_node(t: *Rib) (r: i64) {
    if t.n == t.left.len {
        let cap = t.n * 2
        let l: [u32] = make([u32], cap)
        let rt: [u32] = make([u32], cap)
        let h: [u16] = make([u16], cap)
        for i in 0..t.n {
            mut l[i] = t.left[i]
            mut rt[i] = t.right[i]
            mut h[i] = t.hop[i]
        }
        free(t.left)
        free(t.right)
        free(t.hop)
        mut t.left = l
        mut t.right = rt
        mut t.hop = h
    }
    mut r = t.n
    mut t.n = t.n + 1
}

// The route (hi, lo)/len gets the next hop `hop` (1 to 65535).  Gives the
// next hop it had before, 0 for a new route.
fn rib_add(t: *Rib, hi: u64, lo: u64, len: i64, hop: i64) (r: i64) {
    let n: i64 = RIB_ROOT
    for i in 0..len {
        let next: i64 = 0
        if key_bit(hi, lo, i) == 0 {
            mut next = t.left[n]
            if next == 0 {
                mut next = rib_node(t)
                mut t.left[n] = next
            }
        } else {
            mut next = t.right[n]
            if next == 0 {
                mut next = rib_node(t)
                mut t.right[n] = next
            }
        }
        mut n = next
    }
    mut r = t.hop[n]
    if r == 0 {
        mut t.routes = t.routes + 1
    }
    mut t.hop[n] = hop
}

// The route (hi, lo)/len is taken away.  Gives the next hop it had, 0
// when there was no such route.  The nodes of its path stay: an empty
// node costs little, and a route that goes often comes back.
fn rib_del(t: *Rib, hi: u64, lo: u64, len: i64) (r: i64) {
    let n: i64 = RIB_ROOT
    let i: i64 = 0
    let there: bool = true
    while i < len && there {
        if key_bit(hi, lo, i) == 0 {
            mut n = t.left[n]
        } else {
            mut n = t.right[n]
        }
        if n == 0 {
            mut there = false
        }
        mut i = i + 1
    }
    mut r = 0
    if there {
        mut r = t.hop[n]
        if r != 0 {
            mut t.hop[n] = 0
            mut t.routes = t.routes - 1
        }
    }
}

// The next hop of the route (hi, lo)/len itself, 0 when the table has no
// such route.
fn rib_lookup_exact(t: *Rib, hi: u64, lo: u64, len: i64) (r: i64) {
    let n: i64 = RIB_ROOT
    let i: i64 = 0
    while i < len && n != 0 {
        if key_bit(hi, lo, i) == 0 {
            mut n = t.left[n]
        } else {
            mut n = t.right[n]
        }
        mut i = i + 1
    }
    mut r = 0
    if n != 0 {
        mut r = t.hop[n]
    }
}

// The next hop of the longest route that the address (hi, lo) lies in,
// 0 when no route has it.
fn rib_lookup(t: *Rib, hi: u64, lo: u64) (r: i64) {
    let n: i64 = RIB_ROOT
    let i: i64 = 0
    mut r = t.hop[RIB_ROOT]
    while i < 128 {
        if key_bit(hi, lo, i) == 0 {
            mut n = t.left[n]
        } else {
            mut n = t.right[n]
        }
        if n == 0 {
            mut i = 128
        } else {
            if t.hop[n] != 0 {
                mut r = t.hop[n]
            }
            mut i = i + 1
        }
    }
}

// The node below `n` along the next `bits` bits of `path` (its lowest
// `bits` bits, the first of them at the top), and the next hop that
// holds there: `hop` unless a route ends on the way or at that node.
// The node is 0 when the tree ends before it.
fn rib_walk(t: *Rib, n: i64, hop: i64, path: i64, bits: i64) (node: i64, h: i64) {
    mut node = n
    mut h = hop
    let i: i64 = bits - 1
    while i >= 0 && node != 0 {
        if ((path >> i) & 1) == 0 {
            mut node = t.left[node]
        } else {
            mut node = t.right[node]
        }
        if node != 0 {
            if t.hop[node] != 0 {
                mut h = t.hop[node]
            }
        }
        mut i = i - 1
    }
    return
}

// The one next hop of every address below node `n` when they all have
// the same one (`hop` is what holds above `n`), else -1.
fn rib_uniform(t: *Rib, n: i64, hop: i64) (r: i64) {
    if n == 0 {
        mut r = hop
    } else {
        let h: i64 = hop
        if t.hop[n] != 0 {
            mut h = t.hop[n]
        }
        let l: i64 = t.left[n]
        let rt: i64 = t.right[n]
        if l == 0 && rt == 0 {
            mut r = h
        } else {
            mut r = rib_uniform(t, l, h)
            if r >= 0 {
                if rib_uniform(t, rt, h) != r {
                    mut r = -1
                }
            }
        }
    }
}
