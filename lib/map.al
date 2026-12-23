// lib/map.al: Map<K, V>, a hash map from keys to values.
//
// The keys are whole numbers, bool or strings (K: Hashable); two keys
// are the same when == says so, which for strings compares the bytes.
// The values are of any type.  A Map lives behind an address, *Map<K, V>,
// as a Vec does (lib/vec.al): map_new() makes an empty one, whose types
// come from the place it goes to.
//
//   let ages: *Map<string, i64> = map_new()
//   map_put(ages, "ada", 36)
//   map_put(ages, "alan", 41)
//   println(unwrap_or(map_get(ages, "ada"), 0))       // 36
//   map_put(ages, "ada", map_get_or(ages, "ada", 0) + 1)
//   for i in 0..map_len(ages) {
//       println(map_keys(ages)[i])                     // ada, then alan
//   }
//   map_free(ages)
//
// The entries lie in the order they came, in three slices: the keys, the
// values and the hash of each key.  map_keys and map_values give the
// first two as slices, for `for` and for an index from 0 to map_len; a
// remove moves the last entry into the place of the one that leaves.  A
// table of open addressing (linear probing) leads from the hash of a key
// to its entry; it has at least half again as many places as there are
// entries, and doubles when it has fewer.  The hash is hash(k) of the
// language, the same in every run, so the order and the time of a run do
// not change from run to run (and a program that takes keys from people it
// does not trust gives them a way to make it slow).
//
// In a region { } block, map_in(region_arena()) makes a Map whose memory
// comes from the region, and map_free gives nothing back (see lib/vec.al).
// A Map is for one thread at a time.
//
// Import it as import "lib/map.al".

import "lib/vec.al"

struct Map<K: Hashable, V> {
    keys: [K],      // the key of each entry, in the order they came; the first len are used
    vals: [V],      // the value of each entry
    hashes: [u64],  // the hash of each entry's key
    slots: [u32],   // the table: 0 for a free place, else the number of an entry + 1
    len: i64,       // how many entries there are
    arena: *u8      // the arena of the region it takes its memory from; 0: the heap
}

// A new, empty Map on the heap.
fn map_new<K: Hashable, V>() (r: *Map<K, V>) {
    mut r = make(Map<K, V>)
}

// A new, empty Map whose memory comes from the arena of a region block:
// map_in(region_arena()) in the block.
fn map_in<K: Hashable, V>(arena: *u8) (r: *Map<K, V>) {
    mut r = __arena_take(i64(arena), __size_of(Map<K, V>))
    mut *r = Map { len: 0, arena: arena }
}

// The number of entries.
fn map_len<K: Hashable, V>(m: *Map<K, V>) (r: i64) {
    mut r = m.len
}

// The place in the table of the entry of k, whose hash is h; -1 when
// there is none.
fn map_slot<K: Hashable, V>(m: *Map<K, V>, k: K, h: u64) (r: i64) {
    mut r = -1
    if m.slots.len > 0 {
        let mask = m.slots.len - 1
        let i = i64(h) & mask
        let s = i64(m.slots[i])
        while s != 0 {
            if m.hashes[s - 1] == h && m.keys[s - 1] == k {
                mut r = i
                mut s = 0
            } else {
                mut i = (i + 1) & mask
                mut s = i64(m.slots[i])
            }
        }
    }
}

// The number of the entry of k, from 0 to map_len - 1, which is its place
// in map_keys and map_values; -1 when k has none.
fn map_index<K: Hashable, V>(m: *Map<K, V>, k: K) (r: i64) {
    let i = map_slot(m, k, __hash(k))
    mut r = -1
    if i >= 0 {
        mut r = i64(m.slots[i]) - 1
    }
}

// The value of k; None when k has none.
fn map_get<K: Hashable, V>(m: *Map<K, V>, k: K) (r: Option<V>) {
    let e = map_index(m, k)
    if e < 0 {
        return None
    }
    mut r = Some(m.vals[e])
}

// The value of k, or d when k has none.
fn map_get_or<K: Hashable, V>(m: *Map<K, V>, k: K, d: V) (r: V) {
    let e = map_index(m, k)
    mut r = d
    if e >= 0 {
        mut r = m.vals[e]
    }
}

// true when k has a value.
fn map_has<K: Hashable, V>(m: *Map<K, V>, k: K) (r: bool) {
    mut r = map_index(m, k) >= 0
}

// The entry e, whose hash is h, in the first free place of the table from
// the place of h on.
fn map_place<K: Hashable, V>(m: *Map<K, V>, e: i64, h: u64) {
    let mask = m.slots.len - 1
    let i = i64(h) & mask
    while m.slots[i] != 0 {
        mut i = (i + 1) & mask
    }
    mut m.slots[i] = u32(e + 1)
}

// A table of n places (a power of 2) for the entries there are.
fn map_rehash<K: Hashable, V>(m: *Map<K, V>, n: i64) {
    let slots: [u32] = vec_room(m.arena, n)
    vec_room_free(m.arena, m.slots)
    mut m.slots = slots
    for e in 0..m.len {
        map_place(m, e, m.hashes[e])
    }
}

// v as the value of k.  The value k had before, or None when k is new:
// then it is the last entry.
fn map_put<K: Hashable, V>(m: *Map<K, V>, k: K, v: V) (r: Option<V>) {
    let h = __hash(k)
    let i = map_slot(m, k, h)
    if i >= 0 {
        let e = i64(m.slots[i]) - 1
        mut r = Some(m.vals[e])
        mut m.vals[e] = v
        return
    }
    mut r = None
    if m.len == m.keys.len {
        let cap = m.keys.len * 2
        if cap < 8 {
            mut cap = 8
        }
        let keys: [K] = vec_room(m.arena, cap)
        let vals: [V] = vec_room(m.arena, cap)
        let hashes: [u64] = vec_room(m.arena, cap)
        for e in 0..m.len {
            mut keys[e] = m.keys[e]
            mut vals[e] = m.vals[e]
            mut hashes[e] = m.hashes[e]
        }
        vec_room_free(m.arena, m.keys)
        vec_room_free(m.arena, m.vals)
        vec_room_free(m.arena, m.hashes)
        mut m.keys = keys
        mut m.vals = vals
        mut m.hashes = hashes
    }
    // at most two entries for three places
    if (m.len + 1) * 3 > m.slots.len * 2 {
        let n = m.slots.len * 2
        if n < 16 {
            mut n = 16
        }
        map_rehash(m, n)
    }
    mut m.keys[m.len] = k
    mut m.vals[m.len] = v
    mut m.hashes[m.len] = h
    map_place(m, m.len, h)
    mut m.len = m.len + 1
}

// The value of k, which leaves the map with k; None when k has none.  The
// last entry takes the place of the one that leaves.
fn map_remove<K: Hashable, V>(m: *Map<K, V>, k: K) (r: Option<V>) {
    let hole = map_slot(m, k, __hash(k))
    if hole < 0 {
        return None
    }
    let e = i64(m.slots[hole]) - 1
    mut r = Some(m.vals[e])
    // the places behind the hole, up to a free one, move into it when
    // their entry may stand there (its own place is not between the hole
    // and them)
    let mask = m.slots.len - 1
    let j = hole
    let s = i64(m.slots[(j + 1) & mask])
    while s != 0 {
        mut j = (j + 1) & mask
        let home = i64(m.hashes[s - 1]) & mask
        if ((j - home) & mask) >= ((j - hole) & mask) {
            mut m.slots[hole] = m.slots[j]
            mut hole = j
        }
        mut s = i64(m.slots[(j + 1) & mask])
    }
    mut m.slots[hole] = 0
    // the last entry into the place of e
    let last = m.len - 1
    if e != last {
        mut m.keys[e] = m.keys[last]
        mut m.vals[e] = m.vals[last]
        mut m.hashes[e] = m.hashes[last]
        let i = i64(m.hashes[e]) & mask
        while i64(m.slots[i]) != last + 1 {
            mut i = (i + 1) & mask
        }
        mut m.slots[i] = u32(e + 1)
    }
    mut m.len = last
}

// The keys, in the order of the entries: the memory of the Map, good
// until the next put or remove.
fn map_keys<K: Hashable, V>(m: *Map<K, V>) (r: [K]) {
    mut r = m.keys[..m.len]
}

// The values, in the order of the entries (as map_keys).  A change of
// one is a change of the value in the Map.
fn map_values<K: Hashable, V>(m: *Map<K, V>) (r: [V]) {
    mut r = m.vals[..m.len]
}

// A Map without entries, which keeps its room.
fn map_clear<K: Hashable, V>(m: *Map<K, V>) {
    for i in 0..m.slots.len {
        mut m.slots[i] = 0
    }
    mut m.len = 0
}

// Gives the memory back: of the entries and the table, and of the Map
// (unless they are a region's).  m must not be used afterwards.
fn map_free<K: Hashable, V>(m: *Map<K, V>) {
    if m.arena == 0 {
        vec_room_free(m.arena, m.keys)
        vec_room_free(m.arena, m.vals)
        vec_room_free(m.arena, m.hashes)
        vec_room_free(m.arena, m.slots)
        free(m)
    }
}
