// lib/msg.al: messages, blocks of bytes that coroutines hand to each
// other through channels.
//
// A message is a number, the address of its block, so it fits into a
// channel (chan<msg>).  Who holds it owns it: a send hands it over, and
// the last one gives it back with msg_free.  Between two hosts of a graph
// (lib/graph.al) its bytes travel, and the other side gets a message of
// its own.
//
//   let m: msg = msg_new(n)            // n bytes, not cleared
//   let b: [u8] = msg_bytes(m)
//   mut b[0] = 65
//   let e: i64 = __chan_send_b(out, m)      // not ours any more
//
//   for m in in_channel {
//       ...  msg_bytes(m)  ...
//       msg_free(m)
//   }
//
// Blocks that came back are used again, so a message costs little.  Any
// thread may call these functions.
//
// Import it as import "lib/msg.al".

// A block: +0 how many bytes the message has, +8 its size class, +16 the
// bytes.  Class k has blocks of 64 << k bytes, up to 1 MiB (k 14); class
// 15 is a block of its own size, +8 holds 15 | size << 8 then.

let g_msg_pool: i64 = 0     // 24 bytes a class: a lock, the first free
                            // block (the next one is at its +0), how many

// Called by graph_begin, and by the first msg_new of a program without a
// graph; a program that makes messages on several threads without a graph
// calls it first.
fn msg_init() (r: i64) {
    if g_msg_pool == 0 { mut g_msg_pool = __malloc(16 * 24) }
    mut r = 0
}

// Take the lock at address a (0 free, 1 taken).
fn msg_lock(a: i64) (r: i64) {
    let n: i64 = 0
    while __atomic_swap(a, 1) != 0 {
        mut n = n + 1
        if n > 50 {
            let e: i64 = __thread_yield()
            mut n = 0
        }
    }
    mut r = 0
}

// The size class for a message of n bytes.
fn msg_class(n: i64) (r: i64) {
    mut r = 0
    while r < 15 && (64 << r) < n + 16 { mut r = r + 1 }
}

// New blocks of class k: one of them, the rest goes to the free ones.
fn msg_more(k: i64) (r: i64) {
    let size: i64 = 64 << k
    let chunk: i64 = 65536
    if size > chunk { mut chunk = size }
    let p: i64 = __malloc(chunk)
    mut r = 0
    if p > 0 {
        mut r = p
        let l: i64 = g_msg_pool + k * 24
        let at: i64 = size
        let e: i64 = msg_lock(l)
        while at + size <= chunk {
            __mem_store(p + at, __mem_load(l + 8))
            __mem_store(l + 8, p + at)
            __mem_store(l + 16, __mem_load(l + 16) + 1)
            mut at = at + size
        }
        __atomic_store(l, 0)
    }
}

// A message of n bytes, whatever they hold; 0 without memory.
fn msg_new(n: i64) (r: msg) {
    let e: i64 = 0
    let k: i64 = msg_class(n)
    if g_msg_pool == 0 { mut e = msg_init() }
    if k == 15 {
        mut r = __malloc(n + 16)
        if r > 0 {
            __mem_store(r, n)
            __mem_store(r + 8, 15 | ((n + 16) << 8))
        } else {
            mut r = 0
        }
    } else {
        let l: i64 = g_msg_pool + k * 24
        mut e = msg_lock(l)
        mut r = __mem_load(l + 8)
        if r != 0 {
            __mem_store(l + 8, __mem_load(r))
            __mem_store(l + 16, __mem_load(l + 16) - 1)
        }
        __atomic_store(l, 0)
        if r == 0 { mut r = msg_more(k) }
        if r != 0 {
            __mem_store(r, n)
            __mem_store(r + 8, k)
        }
    }
}

// Give the message back.
fn msg_free(m: msg) (r: i64) {
    mut r = 0
    if m != 0 {
        let k: i64 = __mem_load(m + 8) & 255
        if k == 15 {
            mut r = __release(m, __mem_load(m + 8) >> 8)
        } else {
            let l: i64 = g_msg_pool + k * 24
            let keep: i64 = 1
            mut r = msg_lock(l)
            // of the big blocks only a few are kept
            if k >= 10 && __mem_load(l + 16) >= 64 { mut keep = 0 }
            if keep == 1 {
                __mem_store(m, __mem_load(l + 8))
                __mem_store(l + 8, m)
                __mem_store(l + 16, __mem_load(l + 16) + 1)
            }
            __atomic_store(l, 0)
            if keep == 0 { mut r = __release(m, 64 << k) }
        }
        mut r = 0
    }
}

// How many bytes the message has.
fn msg_len(m: msg) (r: i64) {
    mut r = __mem_load(m)
}

// Keep the first n bytes.
fn msg_cut(m: msg, n: i64) (r: i64) {
    if n >= 0 && n < __mem_load(m) { __mem_store(m, n) }
    mut r = __mem_load(m)
}

// The bytes of the message, or its numbers: valid until it is sent or
// given back.
fn msg_bytes(m: msg) (r: [u8]) {
    mut r = view([u8], m + 16, __mem_load(m))
}
fn msg_i32s(m: msg) (r: [i32]) {
    mut r = view([i32], m + 16, __mem_load(m) / 4)
}
fn msg_i64s(m: msg) (r: [i64]) {
    mut r = view([i64], m + 16, __mem_load(m) / 8)
}
fn msg_f32s(m: msg) (r: [f32]) {
    mut r = view([f32], m + 16, __mem_load(m) / 4)
}
fn msg_f64s(m: msg) (r: [f64]) {
    mut r = view([f64], m + 16, __mem_load(m) / 8)
}

// Copy n bytes from address s to address d, which do not overlap.
fn msg_move(d: i64, s: i64, n: i64) (r: i64) {
    let i: i64 = 0
    while i + 8 <= n {
        __mem_store(d + i, __mem_load(s + i))
        mut i = i + 8
    }
    while i < n {
        __byte_store(d, i, __byte_load(s, i))
        mut i = i + 1
    }
    mut r = 0
}

// A message with a copy of the bytes b; 0 without memory.
fn msg_of(b: [u8]) (r: msg) {
    mut r = msg_new(b.len)
    if r != 0 {
        let e: i64 = msg_move(r + 16, b.ptr, b.len)
    }
}
