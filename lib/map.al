// lib/map.al: Map<K, V>, a hash map from keys to values.
//
// The keys are whole numbers, bool or strings (K: Hashable); two keys
// are the same when == says so, which for strings compares the bytes.
// The values are of any type.  A Map lives behind an address, *Map<K, V>,
// as a Vec does (lib/vec.al): Map::new() makes an empty one, whose types
// come from the place it goes to.
//
//   let ages: *Map<string, i64> = Map::new()
//   ages.put("ada", 36)
//   ages.put("alan", 41)
//   println(ages.get("ada").unwrap_or(0))             // 36
//   ages.put("ada", ages.get_or("ada", 0) + 1)
//   for i in 0..ages.len() {
//       println(ages.keys()[i])                         // ada, then alan
//   }
//   ages.free()
//
// The entries lie in the order they came, in three slices: the keys, the
// values and the hash of each key.  keys() and values() give the first
// two as slices, for `for` and for an index from 0 to len(); a remove
// moves the last entry into the place of the one that leaves.  A table of
// open addressing (linear probing) leads from the hash of a key to its
// entry; it has at least half again as many places as there are entries,
// and doubles when it has fewer.  The hash is hash(k) of the language,
// the same in every run, so the order and the time of a run do not change
// from run to run (and a program that takes keys from people it does not
// trust gives them a way to make it slow).
//
// In a region { } block, Map::new_in(region_arena()) makes a Map whose
// memory comes from the region, and free gives nothing back (see
// lib/vec.al).  A Map is for one thread at a time.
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

impl<K: Hashable, V> Map<K, V> {
    // A new, empty Map on the heap.
    fn new() (r: *Map<K, V>) {
        mut r = make(Map<K, V>)
    }

    // A new, empty Map whose memory comes from the arena of a region
    // block: Map::new_in(region_arena()) in the block.
    fn new_in(arena: *u8) (r: *Map<K, V>) {
        mut r = __arena_take(i64(arena), __size_of(Map<K, V>))
        mut *r = Map { len: 0, arena: arena }
    }

    // The number of entries.
    fn len(self: *Self) (r: i64) {
        mut r = self.len
    }

    // The place in the table of the entry of k, whose hash is h; -1 when
    // there is none.
    fn slot(self: *Self, k: K, h: u64) (r: i64) {
        mut r = -1
        if self.slots.len > 0 {
            let mask = self.slots.len - 1
            let i = i64(h) & mask
            let s = i64(self.slots[i])
            while s != 0 {
                if self.hashes[s - 1] == h && self.keys[s - 1] == k {
                    mut r = i
                    mut s = 0
                } else {
                    mut i = (i + 1) & mask
                    mut s = i64(self.slots[i])
                }
            }
        }
    }

    // The number of the entry of k, from 0 to len() - 1, which is its
    // place in keys() and values(); -1 when k has none.
    fn index(self: *Self, k: K) (r: i64) {
        let i = self.slot(k, __hash(k))
        mut r = -1
        if i >= 0 {
            mut r = i64(self.slots[i]) - 1
        }
    }

    // The value of k; None when k has none.
    fn get(self: *Self, k: K) (r: Option<V>) {
        let e = self.index(k)
        if e < 0 {
            return None
        }
        mut r = Some(self.vals[e])
    }

    // The value of k, or d when k has none.
    fn get_or(self: *Self, k: K, d: V) (r: V) {
        let e = self.index(k)
        mut r = d
        if e >= 0 {
            mut r = self.vals[e]
        }
    }

    // true when k has a value.
    fn has(self: *Self, k: K) (r: bool) {
        mut r = self.index(k) >= 0
    }

    // The entry e, whose hash is h, in the first free place of the table
    // from the place of h on.
    fn place(self: *Self, e: i64, h: u64) {
        let mask = self.slots.len - 1
        let i = i64(h) & mask
        while self.slots[i] != 0 {
            mut i = (i + 1) & mask
        }
        mut self.slots[i] = u32(e + 1)
    }

    // A table of n places (a power of 2) for the entries there are.
    fn rehash(self: *Self, n: i64) {
        let slots: [u32] = vec_room(self.arena, n)
        vec_room_free(self.arena, self.slots)
        mut self.slots = slots
        for e in 0..self.len {
            self.place(e, self.hashes[e])
        }
    }

    // v as the value of k.  The value k had before, or None when k is new:
    // then it is the last entry.
    fn put(self: *Self, k: K, v: V) (r: Option<V>) {
        let h = __hash(k)
        let i = self.slot(k, h)
        if i >= 0 {
            let e = i64(self.slots[i]) - 1
            mut r = Some(self.vals[e])
            mut self.vals[e] = v
            return
        }
        mut r = None
        if self.len == self.keys.len {
            let cap = self.keys.len * 2
            if cap < 8 {
                mut cap = 8
            }
            let keys: [K] = vec_room(self.arena, cap)
            let vals: [V] = vec_room(self.arena, cap)
            let hashes: [u64] = vec_room(self.arena, cap)
            for e in 0..self.len {
                mut keys[e] = self.keys[e]
                mut vals[e] = self.vals[e]
                mut hashes[e] = self.hashes[e]
            }
            vec_room_free(self.arena, self.keys)
            vec_room_free(self.arena, self.vals)
            vec_room_free(self.arena, self.hashes)
            mut self.keys = keys
            mut self.vals = vals
            mut self.hashes = hashes
        }
        // at most two entries for three places
        if (self.len + 1) * 3 > self.slots.len * 2 {
            let n = self.slots.len * 2
            if n < 16 {
                mut n = 16
            }
            self.rehash(n)
        }
        mut self.keys[self.len] = k
        mut self.vals[self.len] = v
        mut self.hashes[self.len] = h
        self.place(self.len, h)
        mut self.len = self.len + 1
    }

    // The value of k, which leaves the map with k; None when k has none.
    // The last entry takes the place of the one that leaves.
    fn remove(self: *Self, k: K) (r: Option<V>) {
        let hole = self.slot(k, __hash(k))
        if hole < 0 {
            return None
        }
        let e = i64(self.slots[hole]) - 1
        mut r = Some(self.vals[e])
        // the places behind the hole, up to a free one, move into it when
        // their entry may stand there (its own place is not between the
        // hole and them)
        let mask = self.slots.len - 1
        let j = hole
        let s = i64(self.slots[(j + 1) & mask])
        while s != 0 {
            mut j = (j + 1) & mask
            let home = i64(self.hashes[s - 1]) & mask
            if ((j - home) & mask) >= ((j - hole) & mask) {
                mut self.slots[hole] = self.slots[j]
                mut hole = j
            }
            mut s = i64(self.slots[(j + 1) & mask])
        }
        mut self.slots[hole] = 0
        // the last entry into the place of e
        let last = self.len - 1
        if e != last {
            mut self.keys[e] = self.keys[last]
            mut self.vals[e] = self.vals[last]
            mut self.hashes[e] = self.hashes[last]
            let i = i64(self.hashes[e]) & mask
            while i64(self.slots[i]) != last + 1 {
                mut i = (i + 1) & mask
            }
            mut self.slots[i] = u32(e + 1)
        }
        mut self.len = last
    }

    // The keys, in the order of the entries: the memory of the Map, good
    // until the next put or remove.
    fn keys(self: *Self) (r: [K]) {
        mut r = self.keys[..self.len]
    }

    // The values, in the order of the entries (as keys()).  A change of one
    // is a change of the value in the Map.
    fn values(self: *Self) (r: [V]) {
        mut r = self.vals[..self.len]
    }

    // A Map without entries, which keeps its room.
    fn clear(self: *Self) {
        for i in 0..self.slots.len {
            mut self.slots[i] = 0
        }
        mut self.len = 0
    }

    // Gives the memory back: of the entries and the table, and of the Map
    // (unless they are a region's).  The Map must not be used afterwards.
    fn free(self: *Self) {
        if self.arena == 0 {
            vec_room_free(self.arena, self.keys)
            vec_room_free(self.arena, self.vals)
            vec_room_free(self.arena, self.hashes)
            vec_room_free(self.arena, self.slots)
            free(self)
        }
    }
}
