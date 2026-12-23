// lib/vec.al: Vec<T>, a list of values of any type that grows.
//
// A Vec lives behind an address, *Vec<T>, so that the methods that change
// it see the same one: Vec::new() makes an empty one, whose type comes
// from the place it goes to, as for every generic value.  Its values lie
// one after the other in a slice from make; when the slice is full, push
// takes one twice as long, copies the values and gives the old one back.
// v.items() is the list as a [T], for `for x in` and for the functions
// that take a slice; it shares the memory of the Vec, so it is good until
// the next push, insert or free.
//
//   let v: *Vec<string> = Vec::new()
//   v.push("pear")
//   v.push("apple")
//   v.sort(|a: string, b: string| str_cmp(a, b) < 0)
//   for s in v.items() { println(s) }           // apple, pear
//   println(v.pop().unwrap_or("none"))          // pear
//   v.free()
//
// In a region { } block, Vec::new_in(region_arena()) makes a Vec whose
// memory comes from the region, as make's does there: it goes back with
// the region, and free gives nothing back.  The compiler keeps such a
// Vec inside the block, as it does what make gives there.
//
// An index outside the list stops the program with its line in this file
// and the numbers, as an index outside a slice does.  A Vec is for one
// thread at a time.
//
// Import it as import "lib/vec.al".

struct Vec<T> {
    items: [T],     // the room: items.len values fit, and the first len are the list
    len: i64,       // how many values the list has
    arena: *u8      // the arena of the region it takes its memory from; 0: the heap
}

// Room for n values, from the arena, or from the heap when arena is 0.
// The memory is all 0.  (lib/map.al takes its room this way too.)
fn vec_room<T>(arena: *u8, n: i64) (r: [T]) {
    if arena == 0 {
        mut r = make([T], n)
    } else {
        let bytes = n * __size_of(T)
        let p = __arena_take(i64(arena), bytes)
        let i: i64 = 0
        while i + 8 <= bytes {
            __mem_store(p + i, 0)
            mut i = i + 8
        }
        while i < bytes {
            __byte_store(p, i, 0)
            mut i = i + 1
        }
        mut r = view([T], p, n)
    }
}

// Gives back what vec_room gave: of the heap at once, of an arena with it.
fn vec_room_free<T>(arena: *u8, xs: [T]) {
    if arena == 0 && xs.len > 0 {
        free(xs)
    }
}

impl<T> Vec<T> {
    // A new, empty Vec on the heap.
    fn new() (r: *Vec<T>) {
        mut r = make(Vec<T>)
    }

    // A new, empty Vec whose memory comes from the arena of a region
    // block: Vec::new_in(region_arena()) in the block.
    fn new_in(arena: *u8) (r: *Vec<T>) {
        mut r = __arena_take(i64(arena), __size_of(Vec<T>))
        mut *r = Vec { len: 0, arena: arena }
    }

    // A new Vec on the heap with the values of xs.
    fn from(xs: [T]) (r: *Vec<T>) {
        mut r = make(Vec<T>)
        r.append(xs)
    }

    // Room for at least n more values.
    fn reserve(self: *Self, n: i64) {
        if self.len + n > self.items.len {
            let cap = self.items.len * 2
            if cap < 8 {
                mut cap = 8
            }
            if cap < self.len + n {
                mut cap = self.len + n
            }
            let ys: [T] = vec_room(self.arena, cap)
            for i in 0..self.len {
                mut ys[i] = self.items[i]
            }
            vec_room_free(self.arena, self.items)
            mut self.items = ys
        }
    }

    // x at the end of the list.
    fn push(self: *Self, x: T) {
        if self.len == self.items.len {
            self.reserve(1)
        }
        mut self.items[self.len] = x
        mut self.len = self.len + 1
    }

    // The values of xs at the end of the list, in their order.
    fn append(self: *Self, xs: [T]) {
        self.reserve(xs.len)
        for x in xs {
            mut self.items[self.len] = x
            mut self.len = self.len + 1
        }
    }

    // The last value, which leaves the list; None when it is empty.
    fn pop(self: *Self) (r: Option<T>) {
        if self.len == 0 {
            return None
        }
        mut self.len = self.len - 1
        mut r = Some(self.items[self.len])
    }

    // The last value, which stays; None when the list is empty.
    fn last(self: *Self) (r: Option<T>) {
        if self.len == 0 {
            return None
        }
        mut r = Some(self.items[self.len - 1])
    }

    // Value number i, from 0.
    fn get(self: *Self, i: i64) (r: T) {
        let xs = self.items[..self.len]
        mut r = xs[i]
    }

    // x in place of value number i.
    fn set(self: *Self, i: i64, x: T) {
        let xs = self.items[..self.len]
        mut xs[i] = x
    }

    // x at place i, 0 to len: the values from i on move one up.
    fn insert(self: *Self, i: i64, x: T) {
        self.reserve(1)
        let xs = self.items[..self.len + 1]     // the list and the place behind it
        let checked = xs[i]                     // i from 0 to len, or the program stops
        let j = self.len
        while j > i {
            mut xs[j] = xs[j - 1]
            mut j = j - 1
        }
        mut xs[i] = x
        mut self.len = self.len + 1
    }

    // Value number i, which leaves the list: the values behind it move one
    // down.
    fn remove(self: *Self, i: i64) (r: T) {
        let xs = self.items[..self.len]
        mut r = xs[i]
        for j in i..self.len - 1 {
            mut xs[j] = xs[j + 1]
        }
        mut self.len = self.len - 1
    }

    // The number of values.
    fn len(self: *Self) (r: i64) {
        mut r = self.len
    }

    // The list as a slice: the memory of the Vec, good until it grows.
    fn items(self: *Self) (r: [T]) {
        mut r = self.items[..self.len]
    }

    // An empty list, which keeps its room.
    fn clear(self: *Self) {
        mut self.len = 0
    }

    // The values in the order that less gives, where less(a, b) is true
    // when a goes before b.  Values that are equal for less keep their
    // order (a merge sort, with as much memory again from the heap while it
    // works).
    fn sort(self: *Self, less: fn(T, T) (bool)) {
        let n = self.len
        if n < 2 {
            return
        }
        let src = self.items[..n]
        let dst = make([T], n)
        let tmp = src
        let width: i64 = 1
        let moved = false
        while width < n {
            let lo: i64 = 0
            while lo < n {
                let mid = lo + width
                if mid > n {
                    mut mid = n
                }
                let hi = lo + width * 2
                if hi > n {
                    mut hi = n
                }
                let a = lo
                let b = mid
                let k = lo
                while k < hi {
                    // from the left run unless the right one's goes first
                    if b < hi && (a >= mid || less(src[b], src[a])) {
                        mut dst[k] = src[b]
                        mut b = b + 1
                    } else {
                        mut dst[k] = src[a]
                        mut a = a + 1
                    }
                    mut k = k + 1
                }
                mut lo = hi
            }
            mut tmp = src
            mut src = dst
            mut dst = tmp
            mut moved = !moved
            mut width = width * 2
        }
        // the sorted values are in src; dst is the other slice
        if moved {
            for i in 0..n {
                mut dst[i] = src[i]
            }
            free(src)
        } else {
            free(dst)
        }
    }

    // Gives the memory back: of the values, and of the Vec (unless they are
    // a region's).  The Vec must not be used afterwards.
    fn free(self: *Self) {
        if self.arena == 0 {
            vec_room_free(self.arena, self.items)
            free(self)
        }
    }
}
