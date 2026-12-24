// examples/trie/poptrie.al: Poptrie, a routing table that is fast to
// search.
//
// Poptrie is the longest-prefix-match table of Asai and Ohara, "Poptrie:
// A Compressed Trie with Population Count for Fast and Scalable Software
// IP Routing Table Lookup" (SIGCOMM 2015).  It is a trie that takes 6
// bits of the address a step, so a node has 64 children, but a node does
// not keep 64 pointers.  It keeps two words of 64 bits and two indexes:
//
//   vector    bit v is 1 when child v is a node, 0 when it is a leaf
//   leafvec   bit v is 1 when the leaf of child v differs from the leaf
//             before it: one stored leaf stands for a run of equal ones
//   base1     the index of its first child node in the array of nodes
//   base0     the index of its first leaf in the array of leaves
//
// The child nodes of a node lie next to each other, and so do its
// leaves.  Child v is found by counting bits (popcount): it is node
// base1 + popcount(vector & ((2 << v) - 1)) - 1, or the leaf at
// base0 + popcount(leafvec & ((2 << v) - 1)) - 1.  A node is 24 bytes
// and a leaf 2 (the next hop), so a table of the whole Internet stays in
// the caches of the processor.
//
// The first s bits of an address do not walk the trie at all: they are
// the index into a plain array of 2^s entries (direct pointing), each of
// which is either a next hop (bit 31 set) or the node to go on from.
//
// Routes are added to and taken from a radix tree (rib.al, the RIB), and
// the trie is made from it.  A change of one route makes again only the
// entries of the direct array that the route covers, in new nodes and
// leaves; an entry is switched to them with one store, and then the old
// ones are given back.  The runs of nodes and leaves come from a buddy
// allocator (buddy.al), as in the paper.
//
// An address is 128 bits as (hi, lo), the first bit at the top of hi; an
// IPv4 address a is (a << 32, 0) (rib.al).  A next hop is a number from
// 1 to 65535, and 0 is "no route".
//
//   let t = poptrie_new(18, 19, 22)
//   let e = poptrie_route_add(t, 0x0a00000000000000, 0, 8, 7)   // 10.0.0.0/8 -> 7
//   println(poptrie_lookup4(t, 0x0a010203))                     // 7
//
// Many routes at once: add them to t.rib with rib_add, then
// poptrie_build(t).

import "examples/trie/rib.al"
import "examples/trie/buddy.al"

const POPTRIE_LEAF = 0x80000000     // in an entry of the direct array: a next hop
const POPTRIE_LEVELS = 24           // more steps than 128 bits take

struct Poptrie {
    s: i64,             // the bits of the direct index, 0 to 24
    dir: [u32],         // the direct array, 2^s entries
    nodes: [u64],       // 3 words a node: vector, leafvec, base1 << 32 | base0
    leaves: [u16],      // the next hops
    nb: *Buddy,         // which nodes and
    lb: *Buddy,         //   which leaves are free
    rib: *Rib,          // the routes
    scr: [i32]          // while a node is made: its 64 children, by level
}

// An empty table with a direct index of s bits and room for 2^node_order
// nodes and 2^leaf_order leaves.  The paper takes s = 16 or 18; for the
// routes of the Internet 2^19 nodes and 2^22 leaves are plenty.
fn poptrie_new(s: i64, node_order: i64, leaf_order: i64) (r: *Poptrie) {
    mut r = make(Poptrie)
    mut r.s = s
    mut r.dir = make([u32], 1 << s)
    mut r.nodes = make([u64], 3 << node_order)
    mut r.leaves = make([u16], 1 << leaf_order)
    mut r.nb = buddy_new(node_order)
    mut r.lb = buddy_new(leaf_order)
    mut r.rib = rib_new()
    mut r.scr = make([i32], POPTRIE_LEVELS * 128)
    for e in 0..r.dir.len {
        mut r.dir[e] = POPTRIE_LEAF
    }
}

// The memory of the table given back, with its routes.
fn poptrie_free(t: *Poptrie) {
    free(t.dir)
    free(t.nodes)
    free(t.leaves)
    free(t.scr)
    buddy_free_all(t.nb)
    buddy_free_all(t.lb)
    rib_free(t.rib)
    free(t)
}

// The bytes of the table that a lookup may read: the direct array, the
// nodes and the leaves in use.
fn poptrie_bytes(t: *Poptrie) (r: i64) {
    mut r = t.dir.len * 4 + t.nb.used * 24 + t.lb.used * 2
}

// --- Making the trie from the radix tree ---

// The node at index `at` and all below it, for the radix node n: every
// address below n that has no longer route has the next hop h.  `at`
// holds no node yet (its words are 0).  lv counts the steps from the
// direct array.  Gives 0, or -1 when the nodes or the leaves ran out;
// then what was made is still a tree that pt_free can give back.
fn pt_node(t: *Poptrie, n: i64, h: i64, at: i64, lv: i64) (r: i64) {
    let rib = t.rib
    let base: i64 = lv * 128
    let vec: u64 = 0
    let lvec: u64 = 0
    let n0: i64 = 0
    let n1: i64 = 0
    let prev: i64 = -1
    // The 64 children: a leaf when all addresses below it have one next
    // hop, else a node.  A leaf that equals the leaf before it is not
    // stored again; a node in between does not end the run, since a
    // lookup that finds the node never asks for the leaf at its place.
    for v in 0..64 {
        let (c, ch) = rib_walk(rib, n, h, v, 6)
        let u: i64 = rib_uniform(rib, c, ch)
        if u >= 0 {
            mut t.scr[base + v] = 0
            mut t.scr[base + 64 + v] = u
            if u != prev {
                mut lvec = lvec | (1 << v)
                mut n0 = n0 + 1
                mut prev = u
            }
        } else {
            mut t.scr[base + v] = c
            mut t.scr[base + 64 + v] = ch
            mut vec = vec | (1 << v)
            mut n1 = n1 + 1
        }
    }
    let b0: i64 = 0
    let b1: i64 = 0
    mut r = 0
    if n0 > 0 {
        mut b0 = buddy_alloc(t.lb, buddy_order(n0))
        if b0 < 0 {
            mut r = -1
        }
    }
    if n1 > 0 && r == 0 {
        mut b1 = buddy_alloc(t.nb, buddy_order(n1))
        if b1 < 0 {
            mut r = -1
            if n0 > 0 {
                buddy_release(t.lb, b0, buddy_order(n0))
            }
        } else {
            for j in 0..n1 {
                mut t.nodes[(b1 + j) * 3] = 0
                mut t.nodes[(b1 + j) * 3 + 1] = 0
                mut t.nodes[(b1 + j) * 3 + 2] = 0
            }
        }
    }
    if r == 0 {
        let j: i64 = 0
        for v in 0..64 {
            if ((lvec >> v) & 1) != 0 {
                mut t.leaves[b0 + j] = t.scr[base + 64 + v]
                mut j = j + 1
            }
        }
        mut t.nodes[at * 3] = vec
        mut t.nodes[at * 3 + 1] = lvec
        mut t.nodes[at * 3 + 2] = (b1 << 32) | b0
        mut j = 0
        for v in 0..64 {
            if ((vec >> v) & 1) != 0 {
                if pt_node(t, t.scr[base + v], t.scr[base + 64 + v], b1 + j, lv + 1) < 0 {
                    mut r = -1
                }
                mut j = j + 1
            }
        }
    }
}

// The nodes and leaves below the node at index `at` are free again (the
// node itself is its owner's).
fn pt_free(t: *Poptrie, at: i64) {
    let vec: u64 = t.nodes[at * 3]
    let lvec: u64 = t.nodes[at * 3 + 1]
    let b: u64 = t.nodes[at * 3 + 2]
    let n1: i64 = popcount(vec)
    let n0: i64 = popcount(lvec)
    if n1 > 0 {
        let b1: i64 = b >> 32
        for j in 0..n1 {
            pt_free(t, b1 + j)
        }
        buddy_release(t.nb, b1, buddy_order(n1))
    }
    if n0 > 0 {
        buddy_release(t.lb, b & 0xffffffff, buddy_order(n0))
    }
}

// What entry e of the direct array has to be for the routes as they are
// now: a next hop, or a new node with all below it.  -1 when the nodes
// or the leaves ran out (nothing is taken then).
fn pt_entry(t: *Poptrie, e: i64) (r: i64) {
    let rib = t.rib
    let (n, h) = rib_walk(rib, RIB_ROOT, rib.hop[RIB_ROOT], e, t.s)
    let u: i64 = rib_uniform(rib, n, h)
    if u >= 0 {
        mut r = POPTRIE_LEAF | u
    } else {
        mut r = buddy_alloc(t.nb, 0)
        if r >= 0 {
            mut t.nodes[r * 3] = 0
            mut t.nodes[r * 3 + 1] = 0
            mut t.nodes[r * 3 + 2] = 0
            if pt_node(t, n, h, r, 0) < 0 {
                pt_free(t, r)
                buddy_release(t.nb, r, 0)
                mut r = -1
            }
        }
    }
}

// The entries first .. first + count - 1 of the direct array are made
// again from the routes.  Each new entry is complete before the one
// store that puts it in place, so a lookup sees the old or the new, and
// only then are the old nodes and leaves given back.  (A lookup in
// another thread may still be in the old ones: a table that is searched
// while it changes has to keep them until those lookups have ended.)
// Gives 0, or -1 when the nodes or the leaves ran out; the entries it
// could not make are as they were.
fn pt_update(t: *Poptrie, first: i64, count: i64) (r: i64) {
    mut r = 0
    for e in first..first + count {
        let old: i64 = t.dir[e]
        let now: i64 = pt_entry(t, e)
        if now < 0 {
            mut r = -1
        } else {
            mut t.dir[e] = now
            if (old & POPTRIE_LEAF) == 0 {
                pt_free(t, old)
                buddy_release(t.nb, old, 0)
            }
        }
    }
}

// The entries of the direct array that the route (hi, lo)/len covers.
fn pt_covered(t: *Poptrie, hi: u64, len: i64) (first: i64, count: i64) {
    mut first = 0
    mut count = 1
    if t.s > 0 {
        mut first = hi >> (64 - t.s)
        if len < t.s {
            mut count = 1 << (t.s - len)
            mut first = first & (0 - count)
        }
    }
    return
}

// The whole trie is made again from the routes of t.rib: after many
// rib_add at once.  Gives 0, or -1 when the nodes or the leaves ran out.
fn poptrie_build(t: *Poptrie) (r: i64) {
    mut r = pt_update(t, 0, t.dir.len)
}

// The route (hi, lo)/len gets the next hop `hop` (1 to 65535), in the
// routes and in the trie.  Gives 0, or -1 when the nodes or the leaves
// ran out.
fn poptrie_route_add(t: *Poptrie, hi: u64, lo: u64, len: i64, hop: i64) (r: i64) {
    let was: i64 = rib_add(t.rib, hi, lo, len, hop)
    mut r = 0
    if was != hop {
        let (first, count) = pt_covered(t, hi, len)
        mut r = pt_update(t, first, count)
    }
}

// The route (hi, lo)/len is taken away.  Gives 0, 1 when there was no
// such route, or -1 when the nodes or the leaves ran out.
fn poptrie_route_del(t: *Poptrie, hi: u64, lo: u64, len: i64) (r: i64) {
    let was: i64 = rib_del(t.rib, hi, lo, len)
    mut r = 1
    if was != 0 {
        let (first, count) = pt_covered(t, hi, len)
        mut r = pt_update(t, first, count)
    }
}

// --- Lookups ---

// The next hop for the address (hi, lo), 0 when no route has it.
fn poptrie_lookup(t: *Poptrie, hi: u64, lo: u64) (r: i64) {
    let s: i64 = t.s
    let d: u64 = 0
    let h: u64 = hi
    let l: u64 = lo
    if s > 0 {
        mut d = t.dir[hi >> (64 - s)]
        // the address without its first s bits
        mut h = (hi << s) | (lo >> (64 - s))
        mut l = lo << s
    } else {
        mut d = t.dir[0]
    }
    if (d & POPTRIE_LEAF) != 0 {
        mut r = d & 0xffff
    } else {
        let v: u64 = h >> 58
        let vec: u64 = t.nodes[d * 3]
        while ((vec >> v) & 1) != 0 {
            let b: u64 = t.nodes[d * 3 + 2]
            mut d = (b >> 32) + popcount(vec & ((2 << v) - 1)) - 1
            mut h = (h << 6) | (l >> 58)
            mut l = l << 6
            mut v = h >> 58
            mut vec = t.nodes[d * 3]
        }
        let lvec: u64 = t.nodes[d * 3 + 1]
        let b0: u64 = t.nodes[d * 3 + 2] & 0xffffffff
        mut r = t.leaves[b0 + popcount(lvec & ((2 << v) - 1)) - 1]
    }
}

// The next hop for the IPv4 address a, 0 when no route has it.
fn poptrie_lookup4(t: *Poptrie, a: u32) (r: i64) {
    let s: i64 = t.s
    let d: u64 = t.dir[a >> (32 - s)]
    if (d & POPTRIE_LEAF) != 0 {
        mut r = d & 0xffff
    } else {
        // the bits behind the first s, at the top of 64
        let key: u64 = a << (32 + s)
        let v: u64 = key >> 58
        let vec: u64 = t.nodes[d * 3]
        while ((vec >> v) & 1) != 0 {
            let b: u64 = t.nodes[d * 3 + 2]
            mut d = (b >> 32) + popcount(vec & ((2 << v) - 1)) - 1
            mut key = key << 6
            mut v = key >> 58
            mut vec = t.nodes[d * 3]
        }
        let lvec: u64 = t.nodes[d * 3 + 1]
        let b0: u64 = t.nodes[d * 3 + 2] & 0xffffffff
        mut r = t.leaves[b0 + popcount(lvec & ((2 << v) - 1)) - 1]
    }
}

// The next hops of many IPv4 addresses: out[i] for keys[i].  It takes
// the three arrays of a table (t.dir, t.nodes, t.leaves) and its s.  A
// kernel function: its loop is one the assembler can run for several
// addresses at once (README.md, "Lookups that wait for memory").
kernel fn poptrie_lookup4_n(dir: [u32], nodes: [u64], leaves: [u16], s: i64, keys: [u32], out: [u16]) (r: i64) {
    let i: i64 = 0
    while i < keys.len && i < out.len {
        let a: u64 = keys[i]
        let d: u64 = dir[a >> (32 - s)]
        let hop: u64 = d & 0xffff
        if (d & POPTRIE_LEAF) == 0 {
            let key: u64 = a << (32 + s)
            let v: u64 = key >> 58
            // the three words of a node are read together: they lie in
            // one or two lines of the cache
            let vec: u64 = nodes[d * 3]
            let lvec: u64 = nodes[d * 3 + 1]
            let b: u64 = nodes[d * 3 + 2]
            while ((vec >> v) & 1) != 0 {
                mut d = (b >> 32) + popcount(vec & ((2 << v) - 1)) - 1
                mut key = key << 6
                mut v = key >> 58
                mut vec = nodes[d * 3]
                mut lvec = nodes[d * 3 + 1]
                mut b = nodes[d * 3 + 2]
            }
            mut hop = leaves[(b & 0xffffffff) + popcount(lvec & ((2 << v) - 1)) - 1]
        }
        mut out[i] = hop
        mut i = i + 1
    }
    mut r = 0
}
