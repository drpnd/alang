// lib/set.al: Set<T>, a set of whole numbers, bools or strings.
//
// A Set is a Map from its values to true (lib/map.al), behind an address
// as a Map is: set_new() makes an empty one, whose type comes from the
// place it goes to.  Its values lie in the order they came, and
// set_items gives them as a slice; a remove moves the last value into the
// place of the one that leaves.
//
//   let seen: *Set<string> = set_new()
//   for w in ["to", "be", "or", "not", "to", "be"] {
//       if !set_add(seen, w) { println(w) }         // to, be: seen before
//   }
//   println(set_len(seen))                          // 4
//   set_free(seen)
//
// In a region { } block, set_in(region_arena()) makes a Set whose memory
// comes from the region (see lib/vec.al).  A Set is for one thread at a
// time.
//
// Import it as import "lib/set.al".

import "lib/map.al"

struct Set<T: Hashable> {
    map: Map<T, bool>
}

// A new, empty Set on the heap.
fn set_new<T: Hashable>() (r: *Set<T>) {
    mut r = make(Set<T>)
}

// A new, empty Set whose memory comes from the arena of a region block:
// set_in(region_arena()) in the block.
fn set_in<T: Hashable>(arena: *u8) (r: *Set<T>) {
    mut r = __arena_take(i64(arena), __size_of(Set<T>))
    mut r.map = Map { len: 0, arena: arena }
}

// x in the set: true when it was not there before.
fn set_add<T: Hashable>(s: *Set<T>, x: T) (r: bool) {
    mut r = is_none(map_put(&s.map, x, true))
}

// true when x is in the set.
fn set_has<T: Hashable>(s: *Set<T>, x: T) (r: bool) {
    mut r = map_index(&s.map, x) >= 0
}

// x out of the set: true when it was there.
fn set_remove<T: Hashable>(s: *Set<T>, x: T) (r: bool) {
    mut r = is_some(map_remove(&s.map, x))
}

// The number of values.
fn set_len<T: Hashable>(s: *Set<T>) (r: i64) {
    mut r = s.map.len
}

// The values, in the order they came: the memory of the Set, good until
// the next add or remove.
fn set_items<T: Hashable>(s: *Set<T>) (r: [T]) {
    mut r = map_keys(&s.map)
}

// A Set without values, which keeps its room.
fn set_clear<T: Hashable>(s: *Set<T>) {
    map_clear(&s.map)
}

// Gives the memory back (unless it is a region's).  s must not be used
// afterwards.
fn set_free<T: Hashable>(s: *Set<T>) {
    if s.map.arena == 0 {
        vec_room_free(s.map.arena, s.map.keys)
        vec_room_free(s.map.arena, s.map.vals)
        vec_room_free(s.map.arena, s.map.hashes)
        vec_room_free(s.map.arena, s.map.slots)
        free(s)
    }
}
