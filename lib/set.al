// lib/set.al: Set<T>, a set of whole numbers, bools or strings.
//
// A Set is a Map from its values to true (lib/map.al), behind an address
// as a Map is: Set::new() makes an empty one, whose type comes from the
// place it goes to.  Its values lie in the order they came, and items()
// gives them as a slice; a remove moves the last value into the place of
// the one that leaves.
//
//   let seen: *Set<string> = Set::new()
//   for w in ["to", "be", "or", "not", "to", "be"] {
//       if !seen.add(w) { println(w) }              // to, be: seen before
//   }
//   println(seen.len())                             // 4
//   seen.free()
//
// In a region { } block, Set::new_in(region_arena()) makes a Set whose
// memory comes from the region (see lib/vec.al).  A Set is for one thread
// at a time.
//
// Import it as import "lib/set.al".

import "lib/map.al"

struct Set<T: Hashable> {
    map: Map<T, bool>
}

impl<T: Hashable> Set<T> {
    // A new, empty Set on the heap.
    fn new() (r: *Set<T>) {
        mut r = make(Set<T>)
    }

    // A new, empty Set whose memory comes from the arena of a region
    // block: Set::new_in(region_arena()) in the block.
    fn new_in(arena: *u8) (r: *Set<T>) {
        mut r = __arena_take(i64(arena), __size_of(Set<T>))
        mut r.map = Map { len: 0, arena: arena }
    }

    // x in the set: true when it was not there before.
    fn add(self: *Self, x: T) (r: bool) {
        mut r = self.map.put(x, true).is_none()
    }

    // true when x is in the set.
    fn has(self: *Self, x: T) (r: bool) {
        mut r = self.map.index(x) >= 0
    }

    // x out of the set: true when it was there.
    fn remove(self: *Self, x: T) (r: bool) {
        mut r = self.map.remove(x).is_some()
    }

    // The number of values.
    fn len(self: *Self) (r: i64) {
        mut r = self.map.len
    }

    // The values, in the order they came: the memory of the Set, good until
    // the next add or remove.
    fn items(self: *Self) (r: [T]) {
        mut r = self.map.keys()
    }

    // A Set without values, which keeps its room.
    fn clear(self: *Self) {
        self.map.clear()
    }

    // Gives the memory back (unless it is a region's).  The Set must not be
    // used afterwards.
    fn free(self: *Self) {
        if self.map.arena == 0 {
            vec_room_free(self.map.arena, self.map.keys)
            vec_room_free(self.map.arena, self.map.vals)
            vec_room_free(self.map.arena, self.map.hashes)
            vec_room_free(self.map.arena, self.map.slots)
            free(self)
        }
    }
}
