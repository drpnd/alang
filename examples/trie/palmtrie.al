// examples/trie/palmtrie.al: Palmtrie, a table of ternary keys.
//
// Palmtrie is the ternary matching table of Asai, "Palmtrie: A Ternary
// Key Matching Algorithm for IP Packet Filtering Rules" (CoNEXT 2020).
// A ternary key is a string of bits each of which is 0, 1 or * ("don't
// care"); an entry is such a key with a value and a priority.  A lookup
// takes a key of plain bits and gives the entry with the highest
// priority among those that match it: every bit of the entry that is no
// * is the bit of the key.  That is what the rules of a packet filter
// are: addresses with prefixes, ports, flags, and "any" for the rest.
//
// A table of N rules that is searched rule by rule takes N steps.  A
// Palmtrie is a trie over the bits of the keys, in three forms:
//
//   - The basic Palmtrie is a Patricia trie with three branches at a
//     node, for 0, 1 and *.  A node tests one bit, bits that all keys
//     below a node share are skipped, and a lookup follows two branches
//     at each node: that of the key's bit and that of *.
//
//   - Palmtrie_k tests k bits at a node (its stride).  A node has 2^k
//     branches for chunks of k plain bits.  A chunk with a * in it goes
//     by the bits in front of its first *: 2^k - 1 more branches, at
//     2^l + p - 1 for l bits of the value p in front of the *.  The
//     chunk behind such a branch starts right behind the *, so chunks
//     are not at fixed places in the key.  A lookup follows k + 1
//     branches at a node: that of the key's chunk, and for each l that
//     of the chunk's first l bits.  It keeps the nodes still to visit on
//     a stack of its own, and leaves out a subtree whose highest
//     priority (kept in its root) cannot beat what it has found.
//
//   - Palmtrie+ is Palmtrie_k made compact for lookups, as Poptrie does
//     with a routing table: the nodes lie in one array, the branches of
//     a node next to each other, and a node holds, instead of
//     2^(k+1) - 1 pointers, two bit maps and two indexes; a branch is
//     found by counting bits (popcount).  The entries are leaves of
//     that array.  It is made from a Palmtrie_k (palmtrie_commit).
//
// Here one structure is both of the first two: the Palmtrie of this
// file has a stride k from 1 to 8, and with k = 1 it is the basic one.
// Entries are added and taken away in it (palmtrie_add, palmtrie_del)
// and it can be searched as it is (palmtrie_lookup).  Its nodes keep
// their branches in a list, not in an array of 2^(k+1) - 1 pointers as
// in the paper, which for k = 8 is 4 KB a node: the fast lookup is that
// of Palmtrie+ (palmtrie_commit, then pplus_lookup, and pplus_lookup_n
// for many keys at once).
//
// As in a Patricia trie, a node is an entry too: it has the key that
// was added when it was made.  A branch leads down to a node with a
// lower bit, or back to a node at or above the one it leaves: then that
// node's entry is what the branch stands for, and the lookup compares
// its key.  A branch that leads back is how the trie has no leaves.
//
// A key is 128 bits here, as two numbers (hi, lo) with bit 127 at the
// top of hi; a ternary key has a second pair, the mask, with a 1 for
// every *.  A priority is a number from 0; the higher one wins.  A value
// is any number but 0, which a lookup gives when nothing matches.

const PALM_BITS = 128
// The most nodes that a lookup has still to visit at a time: a step
// takes one node from its stack and puts at most k + 1 there, and a path
// in the trie has at most 129 nodes.
const PALM_STACK = 1040

struct Palmtrie {
    k: i64,             // the stride, 1 to 8
    // the entries, by their number (e_prio is -1 for one taken away)
    e_dhi: [u64],
    e_dlo: [u64],
    e_mhi: [u64],
    e_mlo: [u64],
    e_prio: [i64],
    e_val: [u64],
    entries: i64,       // entries made (taken away or not)
    live: i64,          // entries in the table
    // the nodes: node n is entry n - 1 (0 is "no node"), tests the k
    // bits from n_bit[n] up, and has the highest priority below it in
    // n_maxp[n]; its branches are a list from n_first[n]
    n_bit: [i32],
    n_maxp: [i64],
    n_first: [u32],
    root: i64,
    // a branch: its slot at the node, the node it leads to, the next
    // branch of the node (0: none)
    b_slot: [u16],
    b_node: [u32],
    b_next: [u32],
    branches: i64,
    // the stack of a lookup: nodes and the bit of the node they were
    // reached from
    s_node: [u32],
    s_bit: [i32]
}

// --- Keys of 128 bits ---

// The n bits (up to 8) of (hi, lo) of which the lowest is bit pos; the
// bits below bit 0 are 0 (pos is above -n).
fn tk_bits(hi: u64, lo: u64, pos: i64, n: i64) (r: i64) {
    let v: u64 = 0
    if pos < 0 {
        mut v = (lo & ((1 << (n + pos)) - 1)) << (0 - pos)
    } else if pos >= 64 {
        mut v = hi >> (pos - 64)
    } else {
        mut v = lo >> pos
        if pos + n > 64 {
            mut v = v | (hi << (64 - pos))
        }
    }
    mut r = v & ((1 << n) - 1)
}

// The highest bit below `below` at which two ternary keys differ (one
// has a * where the other has none, or their bits are not the same), -1
// when there is none.  The bits of a key under its * are 0.
fn tk_diff(ahi: u64, alo: u64, amhi: u64, amlo: u64, bhi: u64, blo: u64, bmhi: u64, bmlo: u64, below: i64) (r: i64) {
    let xhi: u64 = (ahi ^ bhi) | (amhi ^ bmhi)
    let xlo: u64 = (alo ^ blo) | (amlo ^ bmlo)
    if below <= 64 {
        mut xhi = 0
        if below < 64 {
            mut xlo = xlo & ((1 << below) - 1)
        }
    } else if below < 128 {
        mut xhi = xhi & ((1 << (below - 64)) - 1)
    }
    mut r = -1
    if xhi != 0 {
        mut r = 127 - clz(xhi)
    } else if xlo != 0 {
        mut r = 63 - clz(xlo)
    }
}

// The lowest * of the mask (mhi, mlo) above bit `above` and below bit
// `below`, -1 when there is none.
fn tk_low_star(mhi: u64, mlo: u64, above: i64, below: i64) (r: i64) {
    let h: u64 = mhi
    let l: u64 = mlo
    // not the bits from `below` up
    if below <= 64 {
        mut h = 0
        if below < 64 {
            mut l = l & ((1 << below) - 1)
        }
    } else if below < 128 {
        mut h = h & ((1 << (below - 64)) - 1)
    }
    // nor those up to `above`
    if above >= 63 {
        mut l = 0
        if above >= 127 {
            mut h = 0
        } else if above >= 64 {
            mut h = h & (0 - (2 << (above - 64)))
        }
    } else if above >= 0 {
        mut l = l & (0 - (2 << above))
    }
    mut r = -1
    if l != 0 {
        mut r = ctz(l)
    } else if h != 0 {
        mut r = 64 + ctz(h)
    }
}

// --- The Palmtrie ---

// An empty Palmtrie with the stride k (1 to 8; 1 is the basic Palmtrie).
fn palmtrie_new(k: i64) (r: *Palmtrie) {
    mut r = make(Palmtrie)
    mut r.k = k
    mut r.e_dhi = make([u64], 64)
    mut r.e_dlo = make([u64], 64)
    mut r.e_mhi = make([u64], 64)
    mut r.e_mlo = make([u64], 64)
    mut r.e_prio = make([i64], 64)
    mut r.e_val = make([u64], 64)
    mut r.n_bit = make([i32], 65)
    mut r.n_maxp = make([i64], 65)
    mut r.n_first = make([u32], 65)
    mut r.b_slot = make([u16], 128)
    mut r.b_node = make([u32], 128)
    mut r.b_next = make([u32], 128)
    mut r.branches = 1
    mut r.s_node = make([u32], PALM_STACK)
    mut r.s_bit = make([i32], PALM_STACK)
}

// The memory of a Palmtrie given back.
fn palmtrie_free(t: *Palmtrie) {
    free(t.e_dhi)
    free(t.e_dlo)
    free(t.e_mhi)
    free(t.e_mlo)
    free(t.e_prio)
    free(t.e_val)
    free(t.n_bit)
    free(t.n_maxp)
    free(t.n_first)
    free(t.b_slot)
    free(t.b_node)
    free(t.b_next)
    free(t.s_node)
    free(t.s_bit)
    free(t)
}

fn palm_grow_u64(a: [u64], n: i64) (r: [u64]) {
    mut r = make([u64], a.len * 2)
    for i in 0..n {
        mut r[i] = a[i]
    }
    free(a)
}

fn palm_grow_i64(a: [i64], n: i64) (r: [i64]) {
    mut r = make([i64], a.len * 2)
    for i in 0..n {
        mut r[i] = a[i]
    }
    free(a)
}

fn palm_grow_u32(a: [u32], n: i64) (r: [u32]) {
    mut r = make([u32], a.len * 2)
    for i in 0..n {
        mut r[i] = a[i]
    }
    free(a)
}

fn palm_grow_i32(a: [i32], n: i64) (r: [i32]) {
    mut r = make([i32], a.len * 2)
    for i in 0..n {
        mut r[i] = a[i]
    }
    free(a)
}

fn palm_grow_u16(a: [u16], n: i64) (r: [u16]) {
    mut r = make([u16], a.len * 2)
    for i in 0..n {
        mut r[i] = a[i]
    }
    free(a)
}

// A new entry, and its node at the bit `bit`: the number of the node.
fn palm_node(t: *Palmtrie, dhi: u64, dlo: u64, mhi: u64, mlo: u64, prio: i64, val: u64, bit: i64) (r: i64) {
    let e: i64 = t.entries
    if e == t.e_dhi.len {
        mut t.e_dhi = palm_grow_u64(t.e_dhi, e)
        mut t.e_dlo = palm_grow_u64(t.e_dlo, e)
        mut t.e_mhi = palm_grow_u64(t.e_mhi, e)
        mut t.e_mlo = palm_grow_u64(t.e_mlo, e)
        mut t.e_prio = palm_grow_i64(t.e_prio, e)
        mut t.e_val = palm_grow_u64(t.e_val, e)
        mut t.n_bit = palm_grow_i32(t.n_bit, e + 1)
        mut t.n_maxp = palm_grow_i64(t.n_maxp, e + 1)
        mut t.n_first = palm_grow_u32(t.n_first, e + 1)
    }
    mut t.e_dhi[e] = dhi
    mut t.e_dlo[e] = dlo
    mut t.e_mhi[e] = mhi
    mut t.e_mlo[e] = mlo
    mut t.e_prio[e] = prio
    mut t.e_val[e] = val
    mut t.entries = e + 1
    mut t.live = t.live + 1
    mut r = e + 1
    mut t.n_bit[r] = bit
    mut t.n_maxp[r] = prio
    mut t.n_first[r] = 0
}

// The node that the branch `slot` of node n leads to, 0 for none.
fn palm_get(t: *Palmtrie, n: i64, slot: i64) (r: i64) {
    let b: i64 = t.n_first[n]
    mut r = 0
    while b != 0 {
        if t.b_slot[b] == slot {
            mut r = t.b_node[b]
            mut b = 0
        } else {
            mut b = t.b_next[b]
        }
    }
}

// The branch `slot` of node n leads to the node c from now on.
fn palm_put(t: *Palmtrie, n: i64, slot: i64, c: i64) {
    let b: i64 = t.n_first[n]
    let done: bool = false
    while b != 0 && !done {
        if t.b_slot[b] == slot {
            mut t.b_node[b] = c
            mut done = true
        } else {
            mut b = t.b_next[b]
        }
    }
    if !done {
        mut b = t.branches
        if b == t.b_slot.len {
            mut t.b_slot = palm_grow_u16(t.b_slot, b)
            mut t.b_node = palm_grow_u32(t.b_node, b)
            mut t.b_next = palm_grow_u32(t.b_next, b)
        }
        mut t.b_slot[b] = slot
        mut t.b_node[b] = c
        mut t.b_next[b] = t.n_first[n]
        mut t.n_first[n] = b
        mut t.branches = b + 1
    }
}

// The branch that the ternary key (dhi, dlo) with the mask (mhi, mlo)
// takes at a node of the bit b, and the bit down to which the branch
// uses the key: the chunk's value and b when the chunk has no *, else
// 2^k + 2^l + p - 1 for the l bits p in front of its first *, and the
// place of that *.
fn palm_branch(k: i64, dhi: u64, dlo: u64, mhi: u64, mlo: u64, b: i64) (slot: i64, used: i64) {
    let mc: i64 = tk_bits(mhi, mlo, b, k)
    let dc: i64 = tk_bits(dhi, dlo, b, k)
    if mc == 0 {
        mut slot = dc
        mut used = b
    } else {
        let top: i64 = 63 - clz(mc)
        let l: i64 = k - 1 - top
        mut slot = (1 << k) + (1 << l) + (dc >> (top + 1)) - 1
        mut used = b + top
    }
    return
}

// The bit of a new node for a key whose first difference from the keys
// of a subtree is at bit d, when the key is used down to bit `used`:
// chunks of k bits go down from `used`, or from the lowest * of the key
// between the two, behind which a chunk starts; the node is the chunk
// that has d.
fn palm_place(k: i64, mhi: u64, mlo: u64, used: i64, d: i64) (r: i64) {
    let a: i64 = tk_low_star(mhi, mlo, d, used)
    if a < 0 {
        mut a = used
    }
    mut r = a - k * ((a - d + k - 1) / k)
}

// A new node for the key at the bit `bit`, between the branch that led
// to the node c and c: its own branch leads back to itself, and the
// branch of the key of c's subtree (the entry `other`) leads to c.
fn palm_split(t: *Palmtrie, dhi: u64, dlo: u64, mhi: u64, mlo: u64, prio: i64, val: u64, bit: i64, c: i64, other: i64, cmax: i64) (r: i64) {
    mut r = palm_node(t, dhi, dlo, mhi, mlo, prio, val, bit)
    let (s1, u1) = palm_branch(t.k, dhi, dlo, mhi, mlo, bit)
    let (s2, u2) = palm_branch(t.k, t.e_dhi[other], t.e_dlo[other], t.e_mhi[other], t.e_mlo[other], bit)
    palm_put(t, r, s1, r)
    palm_put(t, r, s2, c)
    if cmax > prio {
        mut t.n_maxp[r] = cmax
    }
}

// The entry with the ternary key (dhi, dlo), whose * are the 1 bits of
// (mhi, mlo), the priority prio (0 or more) and the value val (not 0)
// is in the table from now on.  When the table has an entry with that
// key, it gets the priority and the value if prio is not lower than its
// own.  Gives 0, 1 when an entry with that key stays as it is, -1 for
// a priority below 0 or the value 0.
fn palmtrie_add(t: *Palmtrie, dhi: u64, dlo: u64, mhi: u64, mlo: u64, prio: i64, val: u64) (r: i64) {
    let k: i64 = t.k
    // the bits under a * are 0
    let hi: u64 = dhi & (mhi ^ 0xffffffffffffffff)
    let lo: u64 = dlo & (mlo ^ 0xffffffffffffffff)
    mut r = 0
    if prio < 0 || val == 0 {
        mut r = -1
    } else if t.root == 0 {
        // the first entry: a node of the top chunk, its branch back to
        // itself
        mut t.root = palm_node(t, hi, lo, mhi, mlo, prio, val, PALM_BITS - k)
        let (s, u) = palm_branch(k, hi, lo, mhi, mlo, PALM_BITS - k)
        palm_put(t, t.root, s, t.root)
    } else {
        // from: the node whose branch `slot` is followed (0: the root);
        // pbit its bit, used the bit down to which the key is used
        let from: i64 = 0
        let slot: i64 = 0
        let pbit: i64 = PALM_BITS
        let used: i64 = PALM_BITS
        let n: i64 = t.root
        let done: bool = false
        while !done {
            let x: i64 = 0
            if n == 0 {
                // no branch here yet: a node of the next chunk, whose
                // branch leads back to itself
                mut x = palm_node(t, hi, lo, mhi, mlo, prio, val, used - k)
                let (s, u) = palm_branch(k, hi, lo, mhi, mlo, used - k)
                palm_put(t, x, s, x)
                mut done = true
            } else {
                let e: i64 = n - 1
                let nb: i64 = t.n_bit[n]
                if nb >= pbit {
                    // a branch back: the entry of n.  The same key, or
                    // a new node where the two differ
                    let d: i64 = tk_diff(hi, lo, mhi, mlo, t.e_dhi[e], t.e_dlo[e], t.e_mhi[e], t.e_mlo[e], used)
                    if d < 0 {
                        if t.e_prio[e] < 0 {
                            mut t.live = t.live + 1
                        }
                        if prio >= t.e_prio[e] {
                            mut t.e_prio[e] = prio
                            mut t.e_val[e] = val
                        } else {
                            mut r = 1
                        }
                    } else {
                        mut x = palm_split(t, hi, lo, mhi, mlo, prio, val, palm_place(k, mhi, mlo, used, d), n, e, t.e_prio[e])
                    }
                    mut done = true
                } else {
                    // a node below: the keys of its subtree are the key
                    // of n above the chunk of n
                    let d: i64 = tk_diff(hi, lo, mhi, mlo, t.e_dhi[e], t.e_dlo[e], t.e_mhi[e], t.e_mlo[e], used)
                    if d >= nb + k {
                        mut x = palm_split(t, hi, lo, mhi, mlo, prio, val, palm_place(k, mhi, mlo, used, d), n, e, t.n_maxp[n])
                        mut done = true
                    } else {
                        if prio > t.n_maxp[n] {
                            mut t.n_maxp[n] = prio
                        }
                        let (s, u) = palm_branch(k, hi, lo, mhi, mlo, nb)
                        mut from = n
                        mut slot = s
                        mut pbit = nb
                        mut used = u
                        mut n = palm_get(t, n, s)
                    }
                }
            }
            if x != 0 {
                if from == 0 {
                    mut t.root = x
                } else {
                    palm_put(t, from, slot, x)
                }
            }
        }
    }
}

// The entry with that ternary key is taken away.  Gives 0, or 1 when
// the table has no such entry.  Its node stays (other keys branch at
// it); the priorities above it are found again from the root.
fn palmtrie_del(t: *Palmtrie, dhi: u64, dlo: u64, mhi: u64, mlo: u64) (r: i64) {
    let k: i64 = t.k
    let hi: u64 = dhi & (mhi ^ 0xffffffffffffffff)
    let lo: u64 = dlo & (mlo ^ 0xffffffffffffffff)
    let pbit: i64 = PALM_BITS
    let n: i64 = t.root
    let found: i64 = 0
    while n != 0 && found == 0 {
        let nb: i64 = t.n_bit[n]
        if nb >= pbit {
            let e: i64 = n - 1
            if tk_diff(hi, lo, mhi, mlo, t.e_dhi[e], t.e_dlo[e], t.e_mhi[e], t.e_mlo[e], PALM_BITS) < 0 {
                mut found = n
            }
            mut n = 0
        } else {
            let (s, u) = palm_branch(k, hi, lo, mhi, mlo, nb)
            mut pbit = nb
            mut n = palm_get(t, n, s)
        }
    }
    mut r = 1
    if found != 0 {
        if t.e_prio[found - 1] >= 0 {
            mut t.e_prio[found - 1] = -1
            mut t.live = t.live - 1
            let m: i64 = palm_maxp(t, t.root, PALM_BITS)
            mut r = 0
        }
    }
}

// The highest priority below the branch to node n from a node of the
// bit pbit, set again in every node below (-1: no entry is left there).
fn palm_maxp(t: *Palmtrie, n: i64, pbit: i64) (r: i64) {
    if t.n_bit[n] >= pbit {
        mut r = t.e_prio[n - 1]
    } else {
        mut r = -1
        let b: i64 = t.n_first[n]
        while b != 0 {
            let m: i64 = palm_maxp(t, t.b_node[b], t.n_bit[n])
            if m > r {
                mut r = m
            }
            mut b = t.b_next[b]
        }
        mut t.n_maxp[n] = r
    }
}

// The entry of the highest priority that matches the key (hi, lo): its
// number, or -1 when none matches.
fn palmtrie_find(t: *Palmtrie, hi: u64, lo: u64) (r: i64) {
    let k: i64 = t.k
    let best: i64 = -1
    let sp: i64 = 0
    mut r = -1
    if t.root != 0 {
        mut t.s_node[0] = t.root
        mut t.s_bit[0] = PALM_BITS
        mut sp = 1
    }
    while sp > 0 {
        mut sp = sp - 1
        let n: i64 = t.s_node[sp]
        let pbit: i64 = t.s_bit[sp]
        let nb: i64 = t.n_bit[n]
        if nb >= pbit {
            // a branch back: the entry of n
            let e: i64 = n - 1
            if t.e_prio[e] > best {
                if ((hi ^ t.e_dhi[e]) & (t.e_mhi[e] ^ 0xffffffffffffffff)) == 0 {
                    if ((lo ^ t.e_dlo[e]) & (t.e_mlo[e] ^ 0xffffffffffffffff)) == 0 {
                        mut best = t.e_prio[e]
                        mut r = e
                    }
                }
            }
        } else if t.n_maxp[n] > best {
            // the branch of the chunk, and that of every number of its
            // first bits in front of a *
            let c: i64 = tk_bits(hi, lo, nb, k)
            let b: i64 = t.n_first[n]
            while b != 0 {
                let s: i64 = t.b_slot[b]
                let take: bool = s == c
                if s >= (1 << k) {
                    // slot 2^k + 2^l + p - 1: l bits, the value p
                    let q: i64 = s - (1 << k) + 1
                    let l: i64 = 63 - clz(q)
                    mut take = (q - (1 << l)) == (c >> (k - l))
                }
                if take && sp < PALM_STACK {
                    mut t.s_node[sp] = t.b_node[b]
                    mut t.s_bit[sp] = nb
                    mut sp = sp + 1
                }
                mut b = t.b_next[b]
            }
        }
    }
}

// The value of the entry of the highest priority that matches the key
// (hi, lo), 0 when none matches.
fn palmtrie_lookup(t: *Palmtrie, hi: u64, lo: u64) (r: u64) {
    let e: i64 = palmtrie_find(t, hi, lo)
    mut r = 0
    if e >= 0 {
        mut r = t.e_val[e]
    }
}

// The same by looking at every entry: what a table without a trie does,
// and what the tests compare the tries with.
fn palmtrie_scan(t: *Palmtrie, hi: u64, lo: u64) (r: i64) {
    let best: i64 = -1
    mut r = -1
    for e in 0..t.entries {
        if t.e_prio[e] > best {
            if ((hi ^ t.e_dhi[e]) & (t.e_mhi[e] ^ 0xffffffffffffffff)) == 0 {
                if ((lo ^ t.e_dlo[e]) & (t.e_mlo[e] ^ 0xffffffffffffffff)) == 0 {
                    mut best = t.e_prio[e]
                    mut r = e
                }
            }
        }
    }
}

// --- Palmtrie+ ---
//
// The nodes of a Palmtrie+ lie in one slice of numbers, `words` numbers
// a node (6 for a stride up to 7, 10 for 8).  The branches of a node
// are the nodes from an index on, those for plain chunks first (from
// off_c) and then those for chunks with a * (from off_t), each group in
// the order of its slots and without the slots that have no branch: a
// bit map says which slots have one, and the branch of slot s is the
// node at the offset plus the number of 1 bits below bit s.
//
//   a node with branches   word 0: its bit plus 256 in the low half,
//                                  the highest priority below it in the
//                                  high half
//                          word 1: off_c in the low half, off_t in the
//                                  high half
//                          then the bit map of the 2^k slots of plain
//                          chunks, then that of the 2^k - 1 others
//                          (1, 2 or 4 words each)
//   an entry (a leaf)      word 0: PPLUS_LEAF in the low half, the
//                                  priority in the high half
//                          word 1: the value
//                          words 2 to 5: the key and its mask

const PPLUS_LEAF = 0xffffffff

struct PalmPlus {
    k: i64,             // the stride
    words: i64,         // the numbers of a node
    nodes: [u64],
    count: i64,         // nodes in use; node 0 is the root
    entries: i64,       // the leaves among them
    tset: [u64]         // by the chunk of a key: the slots of its
                        // branches in front of a *, as bits (for a stride
                        // above 6 by the first 5 bits of the chunk: the
                        // slots of its first 0 to 5 bits, which are in
                        // the first word of the map)
}

// The bit maps of a node have this many words.
fn pplus_map_words(k: i64) (r: i64) {
    mut r = 1
    if k == 7 {
        mut r = 2
    }
    if k == 8 {
        mut r = 4
    }
}

// 1 when the branch from a node of the bit pbit to node n is one entry:
// a branch back, or a node whose only branch leads back.
fn pplus_is_leaf(t: *Palmtrie, n: i64, pbit: i64) (r: i64) {
    mut r = 0
    if t.n_bit[n] >= pbit {
        mut r = n
    } else {
        let b: i64 = t.n_first[n]
        if b != 0 {
            if t.b_next[b] == 0 && t.n_bit[t.b_node[b]] >= t.n_bit[n] {
                mut r = t.b_node[b]
            }
        }
    }
}

// The highest priority below the branch from a node of the bit pbit to
// node n (-1: no entry).
fn pplus_bound(t: *Palmtrie, n: i64, pbit: i64) (r: i64) {
    if t.n_bit[n] >= pbit {
        mut r = t.e_prio[n - 1]
    } else {
        mut r = t.n_maxp[n]
    }
}

// Node n of the Palmtrie as the node at index `at` of the Palmtrie+,
// with all below it from the index p.count on.  The branches of n are
// put in the order of their slots first (slots is room for 2^(k+1)
// numbers at `base`).
fn pplus_build(p: *PalmPlus, t: *Palmtrie, n: i64, at: i64, slots: [u32], base: i64) {
    let k: i64 = t.k
    let w: i64 = p.words
    let mw: i64 = pplus_map_words(k)
    let nslot: i64 = (2 << k) - 1
    let nb: i64 = t.n_bit[n]
    for s in 0..nslot {
        mut slots[base + s] = 0
    }
    let b: i64 = t.n_first[n]
    let nc: i64 = 0
    let nt: i64 = 0
    while b != 0 {
        // a branch under which no entry is left is no branch
        if pplus_bound(t, t.b_node[b], nb) >= 0 {
            mut slots[base + t.b_slot[b]] = t.b_node[b]
            if t.b_slot[b] < (1 << k) {
                mut nc = nc + 1
            } else {
                mut nt = nt + 1
            }
        }
        mut b = t.b_next[b]
    }
    let first: i64 = p.count
    mut p.count = first + nc + nt
    mut p.nodes[at * w] = (nb + 256) | (t.n_maxp[n] << 32)
    mut p.nodes[at * w + 1] = first | ((first + nc) << 32)
    for i in 0..2 * mw {
        mut p.nodes[at * w + 2 + i] = 0
    }
    let c: i64 = first
    for s in 0..nslot {
        let child: i64 = slots[base + s]
        if child != 0 {
            // its bit in the map of its group
            let g: i64 = s
            let m: i64 = at * w + 2
            if s >= (1 << k) {
                mut g = s - (1 << k)
                mut m = m + mw
            }
            mut p.nodes[m + g / 64] = p.nodes[m + g / 64] | (1 << (g % 64))
            let leaf: i64 = pplus_is_leaf(t, child, nb)
            if leaf != 0 {
                let e: i64 = leaf - 1
                mut p.nodes[c * w] = PPLUS_LEAF | (t.e_prio[e] << 32)
                mut p.nodes[c * w + 1] = t.e_val[e]
                mut p.nodes[c * w + 2] = t.e_dhi[e]
                mut p.nodes[c * w + 3] = t.e_dlo[e]
                mut p.nodes[c * w + 4] = t.e_mhi[e]
                mut p.nodes[c * w + 5] = t.e_mlo[e]
                mut p.entries = p.entries + 1
            } else {
                pplus_build(p, t, child, c, slots, base + nslot + 1)
            }
            mut c = c + 1
        }
    }
}

// The nodes that a Palmtrie+ of node n and all below it takes.
fn pplus_count(t: *Palmtrie, n: i64, pbit: i64) (r: i64) {
    mut r = 1
    if pplus_is_leaf(t, n, pbit) == 0 {
        let b: i64 = t.n_first[n]
        while b != 0 {
            if pplus_bound(t, t.b_node[b], t.n_bit[n]) >= 0 {
                mut r = r + pplus_count(t, t.b_node[b], t.n_bit[n])
            }
            mut b = t.b_next[b]
        }
    }
}

// A Palmtrie+ of the entries that the Palmtrie t has now.
fn palmtrie_commit(t: *Palmtrie) (r: *PalmPlus) {
    let k: i64 = t.k
    mut r = make(PalmPlus)
    mut r.k = k
    mut r.words = 2 + 2 * pplus_map_words(k)
    if r.words < 6 {
        mut r.words = 6
    }
    let n: i64 = 1
    if t.root != 0 && t.live > 0 {
        mut n = pplus_count(t, t.root, PALM_BITS)
    }
    // the slots 2^l + p - 1 of a chunk, for its first l bits p
    if k <= 6 {
        mut r.tset = make([u64], 1 << k)
        for c in 0..1 << k {
            let set: u64 = 0
            for l in 0..k {
                mut set = set | (1 << ((1 << l) + (c >> (k - l)) - 1))
            }
            mut r.tset[c] = set
        }
    } else {
        mut r.tset = make([u64], 32)
        for c in 0..32 {
            let set: u64 = 0
            for l in 0..6 {
                mut set = set | (1 << ((1 << l) + (c >> (5 - l)) - 1))
            }
            mut r.tset[c] = set
        }
    }
    mut r.nodes = make([u64], (n + 1) * r.words)
    mut r.count = 1
    if t.root == 0 || t.live == 0 {
        // nothing: a node with no branch and no priority to look for
        mut r.nodes[0] = 256 | (-1 << 32)
    } else {
        let slots: [u32] = make([u32], (PALM_BITS + 2) * (2 << k))
        pplus_build(r, t, t.root, 0, slots, 0)
        free(slots)
    }
}

fn pplus_free(p: *PalmPlus) {
    free(p.nodes)
    free(p.tset)
    free(p)
}

// The bytes of a Palmtrie+.
fn pplus_bytes(p: *PalmPlus) (r: i64) {
    mut r = p.count * p.words * 8
}

// The value of the entry of the highest priority that matches the key
// (hi, lo), 0 when none matches; stack is room for PALM_STACK numbers.
// It visits the branch of the plain chunk first and then the branches
// in front of a * from the most bits to none (the last one put on the
// stack is the first one taken), as the C code of the paper does.  When
// several entries of the highest priority match, it gives one of them.
// This is the lookup as the paper has it, for every stride; pplus_lookup
// below is what a program calls.
fn pplus_walk(p: *PalmPlus, hi: u64, lo: u64, stack: [u32]) (r: u64) {
    let k: i64 = p.k
    let w: i64 = p.words
    let mw: i64 = pplus_map_words(k)
    let best: i64 = -1
    let sp: i64 = 1
    mut r = 0
    mut stack[0] = 0
    while sp > 0 {
        mut sp = sp - 1
        let x: i64 = stack[sp] * w
        let w0: u64 = p.nodes[x]
        let prio: i64 = i64(w0) >> 32
        if prio > best {
            if (w0 & 0xffffffff) == PPLUS_LEAF {
                if ((hi ^ p.nodes[x + 2]) & (p.nodes[x + 4] ^ 0xffffffffffffffff)) == 0 {
                    if ((lo ^ p.nodes[x + 3]) & (p.nodes[x + 5] ^ 0xffffffffffffffff)) == 0 {
                        mut best = prio
                        mut r = p.nodes[x + 1]
                    }
                }
            } else {
                let c: i64 = tk_bits(hi, lo, (w0 & 0xffffffff) - 256, k)
                let w1: u64 = p.nodes[x + 1]
                // the branches of its first l bits in front of a *, from
                // none to the most bits: slot 2^l + p - 1
                let l: i64 = 0
                while l < k {
                    let s: i64 = (1 << l) + (c >> (k - l)) - 1
                    let mt: u64 = p.nodes[x + 2 + mw + s / 64]
                    if ((mt >> (s % 64)) & 1) != 0 {
                        let at: i64 = (w1 >> 32) + popcount(mt & ((1 << (s % 64)) - 1))
                        for j in 0..s / 64 {
                            mut at = at + popcount(p.nodes[x + 2 + mw + j])
                        }
                        mut stack[sp] = at
                        mut sp = sp + 1
                    }
                    mut l = l + 1
                }
                // and the branch of the chunk itself
                let m: u64 = p.nodes[x + 2 + c / 64]
                if ((m >> (c % 64)) & 1) != 0 {
                    let at: i64 = (w1 & 0xffffffff) + popcount(m & ((1 << (c % 64)) - 1))
                    for j in 0..c / 64 {
                        mut at = at + popcount(p.nodes[x + 2 + j])
                    }
                    mut stack[sp] = at
                    mut sp = sp + 1
                }
            }
        }
    }
}

// --- Many keys at once ---
//
// The lookups of many keys do not need each other, and for a large
// table each of them waits for memory at every node it visits.  The two
// functions below are kernel functions whose loop over the keys has
// independent turns: the assembler runs several lookups at once, each
// going on while the others wait (README.md, "Lookups that wait for
// memory").  Key i is (keys[2 * i], keys[2 * i + 1]), and out[i] gets
// its value.  The stack of a lookup is memory of its own turn, 64
// numbers in the frame; the rare lookup that needs more gets the value
// PPLUS_DEEP, and pplus_lookup_n looks that key up again with
// pplus_walk.  A node is read whole as soon as the lookup comes to it,
// so it waits once a node.

const PPLUS_DEEP = 0xffffffffffffffff

// For a stride up to 6: a node is 6 numbers, its maps one number each.
// tset is the table of the Palmtrie+ (p.tset).  The function is written
// for the few registers of a kernel: the variables of a visit are few,
// a leaf reads its mask only when its priority can win, and the
// branches in front of a * are taken from one number, the slots of the
// chunk (tset) that the node has.  It visits the branch of the plain
// chunk first, then the branches in front of a * from the most bits to
// none, as the C code of the paper does.  The branch of the plain chunk
// does not go through the stack, and the commonest branch in front of a
// *, the one of no bits, is found without counting bits: a count takes
// a dozen cycles on a processor that has to do it in a vector register.
kernel fn pplus_lookup6_n(nodes: [u64], tset: [u64], k: i64, keys: [u64], out: [u64]) (r: i64) {
    let n: i64 = out.len
    if keys.len / 2 < n {
        mut n = keys.len / 2
    }
    let i: i64 = 0
    while i < n {
        let st: [u32] = frame([u32], 64)
        let hi: u64 = keys[2 * i]
        let lo: u64 = keys[2 * i + 1]
        let best: i64 = -1
        let val: u64 = 0
        let sp: i64 = 0
        // the node that is visited, the root first, and the one to visit
        // next when it does not come from the stack (-1: none)
        let x: u64 = 0
        let next: i64 = 0
        while next >= -1 {
            mut next = -1
            let w0: u64 = nodes[x]
            let w1: u64 = nodes[x + 1]
            let w2: u64 = nodes[x + 2]
            let w3: u64 = nodes[x + 3]
            if (i64(w0) >> 32) > best {
                if (w0 & 0xffffffff) == PPLUS_LEAF {
                    // (the mask lies with the rest of the node, which
                    // is here already: saying so keeps a lookup from
                    // waiting for it when lookups take turns)
                    prefetch(nodes.ptr + (x + 4) * 8)
                    if (((hi ^ w2) & (nodes[x + 4] ^ 0xffffffffffffffff)) | ((lo ^ w3) & (nodes[x + 5] ^ 0xffffffffffffffff))) == 0 {
                        mut best = i64(w0) >> 32
                        mut val = w1
                    }
                } else if sp >= 56 {
                    // no room for its branches: not this way
                    mut best = 0x7fffffffffffffff
                    mut val = PPLUS_DEEP
                    mut sp = 0
                } else {
                    // the chunk of the key at the bit of the node
                    let b: i64 = i64(w0 & 0xffffffff) - 256
                    let c: u64 = 0
                    if b >= 64 {
                        mut c = hi >> (b - 64)
                    } else if b >= 0 {
                        mut c = (lo >> b) | ((hi << (63 - b)) << 1)
                    } else {
                        mut c = lo << (0 - b)
                    }
                    mut c = c & ((1 << k) - 1)
                    // The branches in front of a * that are there go on
                    // the stack, the one of the fewest bits first: the
                    // last one put there is the first one taken.  The
                    // branch of no bits and a * is the first of its row,
                    // so it needs no counting (most nodes with such
                    // branches have only this one, and counting bits is
                    // slow on some processors).
                    if (w3 & 1) != 0 {
                        mut st[sp] = u32(w1 >> 32)
                        mut sp = sp + 1
                    }
                    // (tset is a small table that stays in the caches;
                    // asking for its memory says that a lookup need not
                    // wait here.)
                    prefetch(tset.ptr + c * 8)
                    let set: u64 = tset[c] & w3 & 0xfffffffffffffffe
                    while set != 0 {
                        mut st[sp] = u32((w1 >> 32) + u64(popcount(w3 & ((set ^ (set - 1)) >> 1))))
                        mut sp = sp + 1
                        mut set = set & (set - 1)
                    }
                    // and the branch of the chunk itself, which is taken
                    // first: it does not go through the stack
                    if ((w2 >> c) & 1) != 0 {
                        mut next = i64((w1 & 0xffffffff) + u64(popcount(w2 & ((1 << c) - 1))))
                    }
                }
            }
            if next >= 0 {
                mut x = u64(next) * 6
            } else if sp > 0 {
                mut sp = sp - 1
                mut x = st[sp] * 6
            } else {
                // nothing is left: the end of the loop
                mut next = -2
            }
        }
        mut out[i] = val
        mut i = i + 1
    }
    mut r = n
}

// For the stride 8: a node is 10 numbers in two lines of the cache, its
// maps 4 numbers each; tset is the table of the Palmtrie+ (p.tset).  The
// second line is asked for when the lookup comes to the node, with the
// first.  Written as the function above:
// the branches in front of a * go on the stack from none to the most
// bits, the branch of the chunk is taken next without the stack, and
// bits are counted only for a branch that is there.
kernel fn pplus_lookup8_n(nodes: [u64], tset: [u64], keys: [u64], out: [u64]) (r: i64) {
    let n: i64 = out.len
    if keys.len / 2 < n {
        mut n = keys.len / 2
    }
    let all: u64 = 0xffffffffffffffff
    let i: i64 = 0
    while i < n {
        let st: [u32] = frame([u32], 64)
        let hi: u64 = keys[2 * i]
        let lo: u64 = keys[2 * i + 1]
        let best: i64 = -1
        let val: u64 = 0
        let sp: i64 = 0
        let x: u64 = 0
        let next: i64 = 0
        while next >= -1 {
            mut next = -1
            prefetch(nodes.ptr + (x + 8) * 8)
            let w0: u64 = nodes[x]
            let w1: u64 = nodes[x + 1]
            let w2: u64 = nodes[x + 2]
            let w3: u64 = nodes[x + 3]
            let prio: i64 = i64(w0) >> 32
            if prio > best {
                if (w0 & 0xffffffff) == PPLUS_LEAF {
                    prefetch(nodes.ptr + (x + 4) * 8)
                    if (((hi ^ w2) & (nodes[x + 4] ^ all)) | ((lo ^ w3) & (nodes[x + 5] ^ all))) == 0 {
                        mut best = prio
                        mut val = w1
                    }
                } else if sp >= 54 {
                    mut best = 0x7fffffffffffffff
                    mut val = PPLUS_DEEP
                    mut sp = 0
                } else {
                    let b: i64 = i64(w0 & 0xffffffff) - 256
                    let c: u64 = 0
                    if b < 0 {
                        mut c = (lo & ((1 << (8 + b)) - 1)) << (0 - b)
                    } else if b >= 64 {
                        mut c = hi >> (b - 64)
                    } else {
                        mut c = lo >> b
                        if b > 56 {
                            mut c = c | (hi << (64 - b))
                        }
                    }
                    mut c = c & 255
                    // the rest of the node, which is here already (its
                    // second line was asked for with the first): read
                    // in one go, so that no lookup waits for a part of
                    // it when lookups take turns
                    prefetch(nodes.ptr + (x + 6) * 8)
                    let w4: u64 = nodes[x + 4]
                    let w5: u64 = nodes[x + 5]
                    let w6: u64 = nodes[x + 6]
                    let w7: u64 = nodes[x + 7]
                    let w8: u64 = nodes[x + 8]
                    let w9: u64 = nodes[x + 9]
                    // The branch of no bits and a *: the first of its
                    // row.
                    if (w6 & 1) != 0 {
                        mut st[sp] = u32(w1 >> 32)
                        mut sp = sp + 1
                    }
                    // The first 1 to 5 bits and a *: their slots are in
                    // word 0 of the map, and tset has them as a set of
                    // bits for the first 5 bits of the chunk.  The
                    // branches that are there, the one of the fewest bits
                    // first.
                    prefetch(tset.ptr + (c >> 3) * 8)
                    let set: u64 = tset[c >> 3] & w6 & 0x7ffffffffffffffe
                    while set != 0 {
                        let at5: u64 = (w1 >> 32) + u64(popcount(w6 & ((set ^ (set - 1)) >> 1)))
                        mut st[sp] = u32(at5)
                        mut sp = sp + 1
                        mut set = set & (set - 1)
                    }
                    // the first 6: slot 63 + p, in word 0 or 1
                    let s: u64 = 63 + (c >> 2)
                    if s >= 64 {
                        if ((w7 >> (s & 63)) & 1) != 0 {
                            let at6: u64 = (w1 >> 32) + u64(popcount(w6) + popcount(w7 & ((1 << (s & 63)) - 1)))
                            mut st[sp] = u32(at6)
                            mut sp = sp + 1
                        }
                    } else if (w6 >> 63) != 0 {
                        mut st[sp] = u32((w1 >> 32) + u64(popcount(w6 & 0x7fffffffffffffff)))
                        mut sp = sp + 1
                    }
                    // the first 7: slot 127 + p, in the words 1 to 3; the
                    // bits of the words in front are counted only when
                    // the branch is there
                    mut s = 127 + (c >> 1)
                    let m: u64 = w7
                    if s >= 192 {
                        mut m = w9
                    } else if s >= 128 {
                        mut m = w8
                    }
                    if ((m >> (s & 63)) & 1) != 0 {
                        let before: u64 = u64(popcount(w6))
                        if s >= 128 {
                            mut before = before + u64(popcount(w7))
                        }
                        if s >= 192 {
                            mut before = before + u64(popcount(w8))
                        }
                        let at7: u64 = (w1 >> 32) + before + u64(popcount(m & ((1 << (s & 63)) - 1)))
                        mut st[sp] = u32(at7)
                        mut sp = sp + 1
                    }
                    // and the branch of the chunk itself, in the word of
                    // the map that has bit c: it is taken next
                    mut m = w2
                    if c >= 192 {
                        mut m = w5
                    } else if c >= 128 {
                        mut m = w4
                    } else if c >= 64 {
                        mut m = w3
                    }
                    if ((m >> (c & 63)) & 1) != 0 {
                        let ahead: u64 = 0
                        if c >= 64 {
                            mut ahead = u64(popcount(w2))
                        }
                        if c >= 128 {
                            mut ahead = ahead + u64(popcount(w3))
                        }
                        if c >= 192 {
                            mut ahead = ahead + u64(popcount(w4))
                        }
                        mut next = i64((w1 & 0xffffffff) + ahead + u64(popcount(m & ((1 << (c & 63)) - 1))))
                    }
                }
            }
            if next >= 0 {
                mut x = u64(next) * 10
            } else if sp > 0 {
                mut sp = sp - 1
                mut x = st[sp] * 10
            } else {
                mut next = -2
            }
        }
        mut out[i] = val
        mut i = i + 1
    }
    mut r = n
}

// out[i] = the value for key i, (keys[2 * i], keys[2 * i + 1]), for
// every i: of the entry of the highest priority that matches it, 0 when
// none does.  stack is room for PALM_STACK numbers.  No entry has the
// value PPLUS_DEEP.
fn pplus_lookup_n(p: *PalmPlus, keys: [u64], out: [u64], stack: [u32]) (r: i64) {
    let n: i64 = out.len
    if keys.len / 2 < n {
        mut n = keys.len / 2
    }
    if p.k <= 6 {
        mut r = pplus_lookup6_n(p.nodes, p.tset, p.k, keys, out)
    } else if p.k == 8 {
        mut r = pplus_lookup8_n(p.nodes, p.tset, keys, out)
    } else {
        for i in 0..n {
            mut out[i] = PPLUS_DEEP
        }
    }
    for i in 0..n {
        if out[i] == PPLUS_DEEP {
            mut out[i] = pplus_walk(p, keys[2 * i], keys[2 * i + 1], stack)
        }
    }
    mut r = n
}

// The value for one key (hi, lo): of the entry of the highest priority
// that matches it, 0 when none does; stack is room for PALM_STACK
// numbers.  For the strides that have a function for many keys the key
// goes through that function, which is the faster code also for one key
// (its two numbers and the result lie in the first 24 bytes of stack
// meanwhile); the rare lookup that is too deep for it, and every other
// stride, is done by pplus_walk.
fn pplus_lookup(p: *PalmPlus, hi: u64, lo: u64, stack: [u32]) (r: u64) {
    mut r = PPLUS_DEEP
    if p.k <= 6 || p.k == 8 {
        let key: [u64] = view([u64], stack.ptr, 2)
        let out: [u64] = view([u64], stack.ptr + 16, 1)
        mut key[0] = hi
        mut key[1] = lo
        if p.k <= 6 {
            let e = pplus_lookup6_n(p.nodes, p.tset, p.k, key, out)
        } else {
            let e = pplus_lookup8_n(p.nodes, p.tset, key, out)
        }
        mut r = out[0]
    }
    if r == PPLUS_DEEP {
        mut r = pplus_walk(p, hi, lo, stack)
    }
}
