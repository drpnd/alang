// lib/blake3.al: the hash BLAKE3 (https://github.com/BLAKE3-team/BLAKE3),
// in its three modes: plain, with a key of 32 bytes, and as a key
// derivation (a key for a context from key material).  The output has any
// length; 32 bytes are the usual one.
//
//   let d: [u8] = make([u8], 32)
//   blake3(d, msg)                           // d.len bytes of the hash
//   blake3_keyed(d, key, msg)                // key: 32 bytes; -1 otherwise
//   blake3_derive_key(d, "my app 2026 session keys", material)
//
// A message in pieces, in a state the caller keeps (blake3_size() bytes):
//
//   let st: i64 = __alloca(blake3_size())
//   blake3_init(st)                          // or blake3_init_keyed(st, key),
//                                            // blake3_init_derive(st, context)
//   blake3_add(st, p, n)                     // as often as needed
//   blake3_end(st, d)                        // d.len bytes; the state may
//                                            // take more bytes after it
//
// BLAKE3 cuts its input into chunks of 1024 bytes and joins their values
// in a binary tree, so parts of an input can be hashed at once and
// checked alone.  Eight chunks at a time go through a vector kernel
// (blake3_k8), and the functions of the tree use every processor
// (par_for):
//
//   blake3_tree(id, outboard, p, n, key, flags)
//                        the 32 bytes of the hash of the n bytes at p, and
//                        the inner nodes of its tree from the groups of
//                        64 KiB up (the outboard: blake3_outboard_size(n)
//                        bytes, or an empty slice for none)
//   blake3_proof(to, outboard, g, ga, gb)
//                        the nodes that prove the groups ga..gb
//   blake3_range_ok(id, len, ga, gb, nodes, data, key, flags)
//                        whether bytes are those groups of the input with
//                        that hash
//   blake3_stream_new, _add, _end
//                        the same hash and outboard for bytes that come in
//                        pieces
//
// key and flags say the mode: blake3_mode_plain(key) fills the 8 words
// for plain hashing and gives the flags, blake3_mode_keyed(key, bytes)
// and blake3_mode_derive(key, context) those of the other two.  A store
// names objects by such hashes (lib/store.al).
//
// The state at st:
//   0      8 words of 32 bits   the key (the constants of BLAKE3 when
//                               there is none)
//   32     8 words              the value of the chunk being filled
//   64     64 bytes             the block being filled
//   128    word                 the bytes in it
//   136    word                 the blocks of the chunk that are hashed
//   144    word                 the chunks before this one
//   152    word                 the flags of the mode
//   160    word                 the values on the stack
//   168    54 * 32 bytes        the stack: the values of whole subtrees
//   1896   16 words of 32 bits  room for one block
//
// Import it as import "lib/blake3.al" (it imports nothing).  The kernels
// are machine code and WebAssembly (not the interpreter).

const B3_CHUNK_START = 1
const B3_CHUNK_END = 2
const B3_PARENT = 4
const B3_ROOT = 8
const B3_KEYED = 16
const B3_DERIVE_CONTEXT = 32
const B3_DERIVE_MATERIAL = 64

const B3_CHUNK = 1024       // the bytes of a chunk
const B3_GROUP = 65536      // the bytes of a group of 64 chunks, the leaf
                            // of an outboard
const B3_GROUP_CHUNKS = 64

// The places of a state (above).
const B3_ST_CV = 32
const B3_ST_BLOCK = 64
const B3_ST_HAVE = 128
const B3_ST_BLOCKS = 136
const B3_ST_CHUNKS = 144
const B3_ST_FLAGS = 152
const B3_ST_DEPTH = 160
const B3_ST_STACK = 168
const B3_ST_ROOM = 1896

// The words of the room that the functions of a tree work in (b3_room):
// the blocks of 8 chunks side by side, 8 values side by side, two sets of
// counters, a block, an output, a value, and the values of the 64 chunks
// of a group.
const B3_SC_T = 0           // 2048
const B3_SC_CVT = 2048      // 64
const B3_SC_CTR = 2112      // 16
const B3_SC_ZERO = 2128     // 16
const B3_SC_PAD = 2144      // 16
const B3_SC_WIDE = 2160     // 16
const B3_SC_H = 2176        // 8
const B3_SC_CVS = 2184      // 512
const B3_SC_WORDS = 2696

fn blake3_size() (r: i64) {
    mut r = 1960
}

// The compression of BLAKE3 over the blocks of m (16 words each), one
// after the other: h, 8 words, is the value before and after.  t is the
// counter, blen the bytes of each block, flags its flags; the first block
// has the flags first as well, the last one the flags last.  When wide
// has 16 words, it gets the whole output of the last block (the first 8
// are what h gets).  The time does not depend on the bytes.
kernel fn blake3_k(h: [u32], m: [u32], t: i64, blen: i64, flags: i64, first: i64, last: i64, wide: [u32]) (r: i64) {
    let o: i64 = 0
    while o + 16 <= m.len {
        let f: i64 = flags
        if o == 0 { mut f = f | first }
        if o + 32 > m.len { mut f = f | last }
        let v0: i64 = h[0]
        let v1: i64 = h[1]
        let v2: i64 = h[2]
        let v3: i64 = h[3]
        let v4: i64 = h[4]
        let v5: i64 = h[5]
        let v6: i64 = h[6]
        let v7: i64 = h[7]
        let v8: i64 = 0x6a09e667
        let v9: i64 = 0xbb67ae85
        let v10: i64 = 0x3c6ef372
        let v11: i64 = 0xa54ff53a
        let v12: i64 = t & 4294967295
        let v13: i64 = (t >> 32) & 4294967295
        let v14: i64 = blen
        let v15: i64 = f
        // round 1
        mut v0 = (v0 + v4 + m[o + 0]) & 4294967295
        mut v12 = v12 ^ v0
        mut v12 = ((v12 >> 16) | (v12 << 16)) & 4294967295
        mut v8 = (v8 + v12) & 4294967295
        mut v4 = v4 ^ v8
        mut v4 = ((v4 >> 12) | (v4 << 20)) & 4294967295
        mut v0 = (v0 + v4 + m[o + 1]) & 4294967295
        mut v12 = v12 ^ v0
        mut v12 = ((v12 >> 8) | (v12 << 24)) & 4294967295
        mut v8 = (v8 + v12) & 4294967295
        mut v4 = v4 ^ v8
        mut v4 = ((v4 >> 7) | (v4 << 25)) & 4294967295
        mut v1 = (v1 + v5 + m[o + 2]) & 4294967295
        mut v13 = v13 ^ v1
        mut v13 = ((v13 >> 16) | (v13 << 16)) & 4294967295
        mut v9 = (v9 + v13) & 4294967295
        mut v5 = v5 ^ v9
        mut v5 = ((v5 >> 12) | (v5 << 20)) & 4294967295
        mut v1 = (v1 + v5 + m[o + 3]) & 4294967295
        mut v13 = v13 ^ v1
        mut v13 = ((v13 >> 8) | (v13 << 24)) & 4294967295
        mut v9 = (v9 + v13) & 4294967295
        mut v5 = v5 ^ v9
        mut v5 = ((v5 >> 7) | (v5 << 25)) & 4294967295
        mut v2 = (v2 + v6 + m[o + 4]) & 4294967295
        mut v14 = v14 ^ v2
        mut v14 = ((v14 >> 16) | (v14 << 16)) & 4294967295
        mut v10 = (v10 + v14) & 4294967295
        mut v6 = v6 ^ v10
        mut v6 = ((v6 >> 12) | (v6 << 20)) & 4294967295
        mut v2 = (v2 + v6 + m[o + 5]) & 4294967295
        mut v14 = v14 ^ v2
        mut v14 = ((v14 >> 8) | (v14 << 24)) & 4294967295
        mut v10 = (v10 + v14) & 4294967295
        mut v6 = v6 ^ v10
        mut v6 = ((v6 >> 7) | (v6 << 25)) & 4294967295
        mut v3 = (v3 + v7 + m[o + 6]) & 4294967295
        mut v15 = v15 ^ v3
        mut v15 = ((v15 >> 16) | (v15 << 16)) & 4294967295
        mut v11 = (v11 + v15) & 4294967295
        mut v7 = v7 ^ v11
        mut v7 = ((v7 >> 12) | (v7 << 20)) & 4294967295
        mut v3 = (v3 + v7 + m[o + 7]) & 4294967295
        mut v15 = v15 ^ v3
        mut v15 = ((v15 >> 8) | (v15 << 24)) & 4294967295
        mut v11 = (v11 + v15) & 4294967295
        mut v7 = v7 ^ v11
        mut v7 = ((v7 >> 7) | (v7 << 25)) & 4294967295
        mut v0 = (v0 + v5 + m[o + 8]) & 4294967295
        mut v15 = v15 ^ v0
        mut v15 = ((v15 >> 16) | (v15 << 16)) & 4294967295
        mut v10 = (v10 + v15) & 4294967295
        mut v5 = v5 ^ v10
        mut v5 = ((v5 >> 12) | (v5 << 20)) & 4294967295
        mut v0 = (v0 + v5 + m[o + 9]) & 4294967295
        mut v15 = v15 ^ v0
        mut v15 = ((v15 >> 8) | (v15 << 24)) & 4294967295
        mut v10 = (v10 + v15) & 4294967295
        mut v5 = v5 ^ v10
        mut v5 = ((v5 >> 7) | (v5 << 25)) & 4294967295
        mut v1 = (v1 + v6 + m[o + 10]) & 4294967295
        mut v12 = v12 ^ v1
        mut v12 = ((v12 >> 16) | (v12 << 16)) & 4294967295
        mut v11 = (v11 + v12) & 4294967295
        mut v6 = v6 ^ v11
        mut v6 = ((v6 >> 12) | (v6 << 20)) & 4294967295
        mut v1 = (v1 + v6 + m[o + 11]) & 4294967295
        mut v12 = v12 ^ v1
        mut v12 = ((v12 >> 8) | (v12 << 24)) & 4294967295
        mut v11 = (v11 + v12) & 4294967295
        mut v6 = v6 ^ v11
        mut v6 = ((v6 >> 7) | (v6 << 25)) & 4294967295
        mut v2 = (v2 + v7 + m[o + 12]) & 4294967295
        mut v13 = v13 ^ v2
        mut v13 = ((v13 >> 16) | (v13 << 16)) & 4294967295
        mut v8 = (v8 + v13) & 4294967295
        mut v7 = v7 ^ v8
        mut v7 = ((v7 >> 12) | (v7 << 20)) & 4294967295
        mut v2 = (v2 + v7 + m[o + 13]) & 4294967295
        mut v13 = v13 ^ v2
        mut v13 = ((v13 >> 8) | (v13 << 24)) & 4294967295
        mut v8 = (v8 + v13) & 4294967295
        mut v7 = v7 ^ v8
        mut v7 = ((v7 >> 7) | (v7 << 25)) & 4294967295
        mut v3 = (v3 + v4 + m[o + 14]) & 4294967295
        mut v14 = v14 ^ v3
        mut v14 = ((v14 >> 16) | (v14 << 16)) & 4294967295
        mut v9 = (v9 + v14) & 4294967295
        mut v4 = v4 ^ v9
        mut v4 = ((v4 >> 12) | (v4 << 20)) & 4294967295
        mut v3 = (v3 + v4 + m[o + 15]) & 4294967295
        mut v14 = v14 ^ v3
        mut v14 = ((v14 >> 8) | (v14 << 24)) & 4294967295
        mut v9 = (v9 + v14) & 4294967295
        mut v4 = v4 ^ v9
        mut v4 = ((v4 >> 7) | (v4 << 25)) & 4294967295
        // round 2
        mut v0 = (v0 + v4 + m[o + 2]) & 4294967295
        mut v12 = v12 ^ v0
        mut v12 = ((v12 >> 16) | (v12 << 16)) & 4294967295
        mut v8 = (v8 + v12) & 4294967295
        mut v4 = v4 ^ v8
        mut v4 = ((v4 >> 12) | (v4 << 20)) & 4294967295
        mut v0 = (v0 + v4 + m[o + 6]) & 4294967295
        mut v12 = v12 ^ v0
        mut v12 = ((v12 >> 8) | (v12 << 24)) & 4294967295
        mut v8 = (v8 + v12) & 4294967295
        mut v4 = v4 ^ v8
        mut v4 = ((v4 >> 7) | (v4 << 25)) & 4294967295
        mut v1 = (v1 + v5 + m[o + 3]) & 4294967295
        mut v13 = v13 ^ v1
        mut v13 = ((v13 >> 16) | (v13 << 16)) & 4294967295
        mut v9 = (v9 + v13) & 4294967295
        mut v5 = v5 ^ v9
        mut v5 = ((v5 >> 12) | (v5 << 20)) & 4294967295
        mut v1 = (v1 + v5 + m[o + 10]) & 4294967295
        mut v13 = v13 ^ v1
        mut v13 = ((v13 >> 8) | (v13 << 24)) & 4294967295
        mut v9 = (v9 + v13) & 4294967295
        mut v5 = v5 ^ v9
        mut v5 = ((v5 >> 7) | (v5 << 25)) & 4294967295
        mut v2 = (v2 + v6 + m[o + 7]) & 4294967295
        mut v14 = v14 ^ v2
        mut v14 = ((v14 >> 16) | (v14 << 16)) & 4294967295
        mut v10 = (v10 + v14) & 4294967295
        mut v6 = v6 ^ v10
        mut v6 = ((v6 >> 12) | (v6 << 20)) & 4294967295
        mut v2 = (v2 + v6 + m[o + 0]) & 4294967295
        mut v14 = v14 ^ v2
        mut v14 = ((v14 >> 8) | (v14 << 24)) & 4294967295
        mut v10 = (v10 + v14) & 4294967295
        mut v6 = v6 ^ v10
        mut v6 = ((v6 >> 7) | (v6 << 25)) & 4294967295
        mut v3 = (v3 + v7 + m[o + 4]) & 4294967295
        mut v15 = v15 ^ v3
        mut v15 = ((v15 >> 16) | (v15 << 16)) & 4294967295
        mut v11 = (v11 + v15) & 4294967295
        mut v7 = v7 ^ v11
        mut v7 = ((v7 >> 12) | (v7 << 20)) & 4294967295
        mut v3 = (v3 + v7 + m[o + 13]) & 4294967295
        mut v15 = v15 ^ v3
        mut v15 = ((v15 >> 8) | (v15 << 24)) & 4294967295
        mut v11 = (v11 + v15) & 4294967295
        mut v7 = v7 ^ v11
        mut v7 = ((v7 >> 7) | (v7 << 25)) & 4294967295
        mut v0 = (v0 + v5 + m[o + 1]) & 4294967295
        mut v15 = v15 ^ v0
        mut v15 = ((v15 >> 16) | (v15 << 16)) & 4294967295
        mut v10 = (v10 + v15) & 4294967295
        mut v5 = v5 ^ v10
        mut v5 = ((v5 >> 12) | (v5 << 20)) & 4294967295
        mut v0 = (v0 + v5 + m[o + 11]) & 4294967295
        mut v15 = v15 ^ v0
        mut v15 = ((v15 >> 8) | (v15 << 24)) & 4294967295
        mut v10 = (v10 + v15) & 4294967295
        mut v5 = v5 ^ v10
        mut v5 = ((v5 >> 7) | (v5 << 25)) & 4294967295
        mut v1 = (v1 + v6 + m[o + 12]) & 4294967295
        mut v12 = v12 ^ v1
        mut v12 = ((v12 >> 16) | (v12 << 16)) & 4294967295
        mut v11 = (v11 + v12) & 4294967295
        mut v6 = v6 ^ v11
        mut v6 = ((v6 >> 12) | (v6 << 20)) & 4294967295
        mut v1 = (v1 + v6 + m[o + 5]) & 4294967295
        mut v12 = v12 ^ v1
        mut v12 = ((v12 >> 8) | (v12 << 24)) & 4294967295
        mut v11 = (v11 + v12) & 4294967295
        mut v6 = v6 ^ v11
        mut v6 = ((v6 >> 7) | (v6 << 25)) & 4294967295
        mut v2 = (v2 + v7 + m[o + 9]) & 4294967295
        mut v13 = v13 ^ v2
        mut v13 = ((v13 >> 16) | (v13 << 16)) & 4294967295
        mut v8 = (v8 + v13) & 4294967295
        mut v7 = v7 ^ v8
        mut v7 = ((v7 >> 12) | (v7 << 20)) & 4294967295
        mut v2 = (v2 + v7 + m[o + 14]) & 4294967295
        mut v13 = v13 ^ v2
        mut v13 = ((v13 >> 8) | (v13 << 24)) & 4294967295
        mut v8 = (v8 + v13) & 4294967295
        mut v7 = v7 ^ v8
        mut v7 = ((v7 >> 7) | (v7 << 25)) & 4294967295
        mut v3 = (v3 + v4 + m[o + 15]) & 4294967295
        mut v14 = v14 ^ v3
        mut v14 = ((v14 >> 16) | (v14 << 16)) & 4294967295
        mut v9 = (v9 + v14) & 4294967295
        mut v4 = v4 ^ v9
        mut v4 = ((v4 >> 12) | (v4 << 20)) & 4294967295
        mut v3 = (v3 + v4 + m[o + 8]) & 4294967295
        mut v14 = v14 ^ v3
        mut v14 = ((v14 >> 8) | (v14 << 24)) & 4294967295
        mut v9 = (v9 + v14) & 4294967295
        mut v4 = v4 ^ v9
        mut v4 = ((v4 >> 7) | (v4 << 25)) & 4294967295
        // round 3
        mut v0 = (v0 + v4 + m[o + 3]) & 4294967295
        mut v12 = v12 ^ v0
        mut v12 = ((v12 >> 16) | (v12 << 16)) & 4294967295
        mut v8 = (v8 + v12) & 4294967295
        mut v4 = v4 ^ v8
        mut v4 = ((v4 >> 12) | (v4 << 20)) & 4294967295
        mut v0 = (v0 + v4 + m[o + 4]) & 4294967295
        mut v12 = v12 ^ v0
        mut v12 = ((v12 >> 8) | (v12 << 24)) & 4294967295
        mut v8 = (v8 + v12) & 4294967295
        mut v4 = v4 ^ v8
        mut v4 = ((v4 >> 7) | (v4 << 25)) & 4294967295
        mut v1 = (v1 + v5 + m[o + 10]) & 4294967295
        mut v13 = v13 ^ v1
        mut v13 = ((v13 >> 16) | (v13 << 16)) & 4294967295
        mut v9 = (v9 + v13) & 4294967295
        mut v5 = v5 ^ v9
        mut v5 = ((v5 >> 12) | (v5 << 20)) & 4294967295
        mut v1 = (v1 + v5 + m[o + 12]) & 4294967295
        mut v13 = v13 ^ v1
        mut v13 = ((v13 >> 8) | (v13 << 24)) & 4294967295
        mut v9 = (v9 + v13) & 4294967295
        mut v5 = v5 ^ v9
        mut v5 = ((v5 >> 7) | (v5 << 25)) & 4294967295
        mut v2 = (v2 + v6 + m[o + 13]) & 4294967295
        mut v14 = v14 ^ v2
        mut v14 = ((v14 >> 16) | (v14 << 16)) & 4294967295
        mut v10 = (v10 + v14) & 4294967295
        mut v6 = v6 ^ v10
        mut v6 = ((v6 >> 12) | (v6 << 20)) & 4294967295
        mut v2 = (v2 + v6 + m[o + 2]) & 4294967295
        mut v14 = v14 ^ v2
        mut v14 = ((v14 >> 8) | (v14 << 24)) & 4294967295
        mut v10 = (v10 + v14) & 4294967295
        mut v6 = v6 ^ v10
        mut v6 = ((v6 >> 7) | (v6 << 25)) & 4294967295
        mut v3 = (v3 + v7 + m[o + 7]) & 4294967295
        mut v15 = v15 ^ v3
        mut v15 = ((v15 >> 16) | (v15 << 16)) & 4294967295
        mut v11 = (v11 + v15) & 4294967295
        mut v7 = v7 ^ v11
        mut v7 = ((v7 >> 12) | (v7 << 20)) & 4294967295
        mut v3 = (v3 + v7 + m[o + 14]) & 4294967295
        mut v15 = v15 ^ v3
        mut v15 = ((v15 >> 8) | (v15 << 24)) & 4294967295
        mut v11 = (v11 + v15) & 4294967295
        mut v7 = v7 ^ v11
        mut v7 = ((v7 >> 7) | (v7 << 25)) & 4294967295
        mut v0 = (v0 + v5 + m[o + 6]) & 4294967295
        mut v15 = v15 ^ v0
        mut v15 = ((v15 >> 16) | (v15 << 16)) & 4294967295
        mut v10 = (v10 + v15) & 4294967295
        mut v5 = v5 ^ v10
        mut v5 = ((v5 >> 12) | (v5 << 20)) & 4294967295
        mut v0 = (v0 + v5 + m[o + 5]) & 4294967295
        mut v15 = v15 ^ v0
        mut v15 = ((v15 >> 8) | (v15 << 24)) & 4294967295
        mut v10 = (v10 + v15) & 4294967295
        mut v5 = v5 ^ v10
        mut v5 = ((v5 >> 7) | (v5 << 25)) & 4294967295
        mut v1 = (v1 + v6 + m[o + 9]) & 4294967295
        mut v12 = v12 ^ v1
        mut v12 = ((v12 >> 16) | (v12 << 16)) & 4294967295
        mut v11 = (v11 + v12) & 4294967295
        mut v6 = v6 ^ v11
        mut v6 = ((v6 >> 12) | (v6 << 20)) & 4294967295
        mut v1 = (v1 + v6 + m[o + 0]) & 4294967295
        mut v12 = v12 ^ v1
        mut v12 = ((v12 >> 8) | (v12 << 24)) & 4294967295
        mut v11 = (v11 + v12) & 4294967295
        mut v6 = v6 ^ v11
        mut v6 = ((v6 >> 7) | (v6 << 25)) & 4294967295
        mut v2 = (v2 + v7 + m[o + 11]) & 4294967295
        mut v13 = v13 ^ v2
        mut v13 = ((v13 >> 16) | (v13 << 16)) & 4294967295
        mut v8 = (v8 + v13) & 4294967295
        mut v7 = v7 ^ v8
        mut v7 = ((v7 >> 12) | (v7 << 20)) & 4294967295
        mut v2 = (v2 + v7 + m[o + 15]) & 4294967295
        mut v13 = v13 ^ v2
        mut v13 = ((v13 >> 8) | (v13 << 24)) & 4294967295
        mut v8 = (v8 + v13) & 4294967295
        mut v7 = v7 ^ v8
        mut v7 = ((v7 >> 7) | (v7 << 25)) & 4294967295
        mut v3 = (v3 + v4 + m[o + 8]) & 4294967295
        mut v14 = v14 ^ v3
        mut v14 = ((v14 >> 16) | (v14 << 16)) & 4294967295
        mut v9 = (v9 + v14) & 4294967295
        mut v4 = v4 ^ v9
        mut v4 = ((v4 >> 12) | (v4 << 20)) & 4294967295
        mut v3 = (v3 + v4 + m[o + 1]) & 4294967295
        mut v14 = v14 ^ v3
        mut v14 = ((v14 >> 8) | (v14 << 24)) & 4294967295
        mut v9 = (v9 + v14) & 4294967295
        mut v4 = v4 ^ v9
        mut v4 = ((v4 >> 7) | (v4 << 25)) & 4294967295
        // round 4
        mut v0 = (v0 + v4 + m[o + 10]) & 4294967295
        mut v12 = v12 ^ v0
        mut v12 = ((v12 >> 16) | (v12 << 16)) & 4294967295
        mut v8 = (v8 + v12) & 4294967295
        mut v4 = v4 ^ v8
        mut v4 = ((v4 >> 12) | (v4 << 20)) & 4294967295
        mut v0 = (v0 + v4 + m[o + 7]) & 4294967295
        mut v12 = v12 ^ v0
        mut v12 = ((v12 >> 8) | (v12 << 24)) & 4294967295
        mut v8 = (v8 + v12) & 4294967295
        mut v4 = v4 ^ v8
        mut v4 = ((v4 >> 7) | (v4 << 25)) & 4294967295
        mut v1 = (v1 + v5 + m[o + 12]) & 4294967295
        mut v13 = v13 ^ v1
        mut v13 = ((v13 >> 16) | (v13 << 16)) & 4294967295
        mut v9 = (v9 + v13) & 4294967295
        mut v5 = v5 ^ v9
        mut v5 = ((v5 >> 12) | (v5 << 20)) & 4294967295
        mut v1 = (v1 + v5 + m[o + 9]) & 4294967295
        mut v13 = v13 ^ v1
        mut v13 = ((v13 >> 8) | (v13 << 24)) & 4294967295
        mut v9 = (v9 + v13) & 4294967295
        mut v5 = v5 ^ v9
        mut v5 = ((v5 >> 7) | (v5 << 25)) & 4294967295
        mut v2 = (v2 + v6 + m[o + 14]) & 4294967295
        mut v14 = v14 ^ v2
        mut v14 = ((v14 >> 16) | (v14 << 16)) & 4294967295
        mut v10 = (v10 + v14) & 4294967295
        mut v6 = v6 ^ v10
        mut v6 = ((v6 >> 12) | (v6 << 20)) & 4294967295
        mut v2 = (v2 + v6 + m[o + 3]) & 4294967295
        mut v14 = v14 ^ v2
        mut v14 = ((v14 >> 8) | (v14 << 24)) & 4294967295
        mut v10 = (v10 + v14) & 4294967295
        mut v6 = v6 ^ v10
        mut v6 = ((v6 >> 7) | (v6 << 25)) & 4294967295
        mut v3 = (v3 + v7 + m[o + 13]) & 4294967295
        mut v15 = v15 ^ v3
        mut v15 = ((v15 >> 16) | (v15 << 16)) & 4294967295
        mut v11 = (v11 + v15) & 4294967295
        mut v7 = v7 ^ v11
        mut v7 = ((v7 >> 12) | (v7 << 20)) & 4294967295
        mut v3 = (v3 + v7 + m[o + 15]) & 4294967295
        mut v15 = v15 ^ v3
        mut v15 = ((v15 >> 8) | (v15 << 24)) & 4294967295
        mut v11 = (v11 + v15) & 4294967295
        mut v7 = v7 ^ v11
        mut v7 = ((v7 >> 7) | (v7 << 25)) & 4294967295
        mut v0 = (v0 + v5 + m[o + 4]) & 4294967295
        mut v15 = v15 ^ v0
        mut v15 = ((v15 >> 16) | (v15 << 16)) & 4294967295
        mut v10 = (v10 + v15) & 4294967295
        mut v5 = v5 ^ v10
        mut v5 = ((v5 >> 12) | (v5 << 20)) & 4294967295
        mut v0 = (v0 + v5 + m[o + 0]) & 4294967295
        mut v15 = v15 ^ v0
        mut v15 = ((v15 >> 8) | (v15 << 24)) & 4294967295
        mut v10 = (v10 + v15) & 4294967295
        mut v5 = v5 ^ v10
        mut v5 = ((v5 >> 7) | (v5 << 25)) & 4294967295
        mut v1 = (v1 + v6 + m[o + 11]) & 4294967295
        mut v12 = v12 ^ v1
        mut v12 = ((v12 >> 16) | (v12 << 16)) & 4294967295
        mut v11 = (v11 + v12) & 4294967295
        mut v6 = v6 ^ v11
        mut v6 = ((v6 >> 12) | (v6 << 20)) & 4294967295
        mut v1 = (v1 + v6 + m[o + 2]) & 4294967295
        mut v12 = v12 ^ v1
        mut v12 = ((v12 >> 8) | (v12 << 24)) & 4294967295
        mut v11 = (v11 + v12) & 4294967295
        mut v6 = v6 ^ v11
        mut v6 = ((v6 >> 7) | (v6 << 25)) & 4294967295
        mut v2 = (v2 + v7 + m[o + 5]) & 4294967295
        mut v13 = v13 ^ v2
        mut v13 = ((v13 >> 16) | (v13 << 16)) & 4294967295
        mut v8 = (v8 + v13) & 4294967295
        mut v7 = v7 ^ v8
        mut v7 = ((v7 >> 12) | (v7 << 20)) & 4294967295
        mut v2 = (v2 + v7 + m[o + 8]) & 4294967295
        mut v13 = v13 ^ v2
        mut v13 = ((v13 >> 8) | (v13 << 24)) & 4294967295
        mut v8 = (v8 + v13) & 4294967295
        mut v7 = v7 ^ v8
        mut v7 = ((v7 >> 7) | (v7 << 25)) & 4294967295
        mut v3 = (v3 + v4 + m[o + 1]) & 4294967295
        mut v14 = v14 ^ v3
        mut v14 = ((v14 >> 16) | (v14 << 16)) & 4294967295
        mut v9 = (v9 + v14) & 4294967295
        mut v4 = v4 ^ v9
        mut v4 = ((v4 >> 12) | (v4 << 20)) & 4294967295
        mut v3 = (v3 + v4 + m[o + 6]) & 4294967295
        mut v14 = v14 ^ v3
        mut v14 = ((v14 >> 8) | (v14 << 24)) & 4294967295
        mut v9 = (v9 + v14) & 4294967295
        mut v4 = v4 ^ v9
        mut v4 = ((v4 >> 7) | (v4 << 25)) & 4294967295
        // round 5
        mut v0 = (v0 + v4 + m[o + 12]) & 4294967295
        mut v12 = v12 ^ v0
        mut v12 = ((v12 >> 16) | (v12 << 16)) & 4294967295
        mut v8 = (v8 + v12) & 4294967295
        mut v4 = v4 ^ v8
        mut v4 = ((v4 >> 12) | (v4 << 20)) & 4294967295
        mut v0 = (v0 + v4 + m[o + 13]) & 4294967295
        mut v12 = v12 ^ v0
        mut v12 = ((v12 >> 8) | (v12 << 24)) & 4294967295
        mut v8 = (v8 + v12) & 4294967295
        mut v4 = v4 ^ v8
        mut v4 = ((v4 >> 7) | (v4 << 25)) & 4294967295
        mut v1 = (v1 + v5 + m[o + 9]) & 4294967295
        mut v13 = v13 ^ v1
        mut v13 = ((v13 >> 16) | (v13 << 16)) & 4294967295
        mut v9 = (v9 + v13) & 4294967295
        mut v5 = v5 ^ v9
        mut v5 = ((v5 >> 12) | (v5 << 20)) & 4294967295
        mut v1 = (v1 + v5 + m[o + 11]) & 4294967295
        mut v13 = v13 ^ v1
        mut v13 = ((v13 >> 8) | (v13 << 24)) & 4294967295
        mut v9 = (v9 + v13) & 4294967295
        mut v5 = v5 ^ v9
        mut v5 = ((v5 >> 7) | (v5 << 25)) & 4294967295
        mut v2 = (v2 + v6 + m[o + 15]) & 4294967295
        mut v14 = v14 ^ v2
        mut v14 = ((v14 >> 16) | (v14 << 16)) & 4294967295
        mut v10 = (v10 + v14) & 4294967295
        mut v6 = v6 ^ v10
        mut v6 = ((v6 >> 12) | (v6 << 20)) & 4294967295
        mut v2 = (v2 + v6 + m[o + 10]) & 4294967295
        mut v14 = v14 ^ v2
        mut v14 = ((v14 >> 8) | (v14 << 24)) & 4294967295
        mut v10 = (v10 + v14) & 4294967295
        mut v6 = v6 ^ v10
        mut v6 = ((v6 >> 7) | (v6 << 25)) & 4294967295
        mut v3 = (v3 + v7 + m[o + 14]) & 4294967295
        mut v15 = v15 ^ v3
        mut v15 = ((v15 >> 16) | (v15 << 16)) & 4294967295
        mut v11 = (v11 + v15) & 4294967295
        mut v7 = v7 ^ v11
        mut v7 = ((v7 >> 12) | (v7 << 20)) & 4294967295
        mut v3 = (v3 + v7 + m[o + 8]) & 4294967295
        mut v15 = v15 ^ v3
        mut v15 = ((v15 >> 8) | (v15 << 24)) & 4294967295
        mut v11 = (v11 + v15) & 4294967295
        mut v7 = v7 ^ v11
        mut v7 = ((v7 >> 7) | (v7 << 25)) & 4294967295
        mut v0 = (v0 + v5 + m[o + 7]) & 4294967295
        mut v15 = v15 ^ v0
        mut v15 = ((v15 >> 16) | (v15 << 16)) & 4294967295
        mut v10 = (v10 + v15) & 4294967295
        mut v5 = v5 ^ v10
        mut v5 = ((v5 >> 12) | (v5 << 20)) & 4294967295
        mut v0 = (v0 + v5 + m[o + 2]) & 4294967295
        mut v15 = v15 ^ v0
        mut v15 = ((v15 >> 8) | (v15 << 24)) & 4294967295
        mut v10 = (v10 + v15) & 4294967295
        mut v5 = v5 ^ v10
        mut v5 = ((v5 >> 7) | (v5 << 25)) & 4294967295
        mut v1 = (v1 + v6 + m[o + 5]) & 4294967295
        mut v12 = v12 ^ v1
        mut v12 = ((v12 >> 16) | (v12 << 16)) & 4294967295
        mut v11 = (v11 + v12) & 4294967295
        mut v6 = v6 ^ v11
        mut v6 = ((v6 >> 12) | (v6 << 20)) & 4294967295
        mut v1 = (v1 + v6 + m[o + 3]) & 4294967295
        mut v12 = v12 ^ v1
        mut v12 = ((v12 >> 8) | (v12 << 24)) & 4294967295
        mut v11 = (v11 + v12) & 4294967295
        mut v6 = v6 ^ v11
        mut v6 = ((v6 >> 7) | (v6 << 25)) & 4294967295
        mut v2 = (v2 + v7 + m[o + 0]) & 4294967295
        mut v13 = v13 ^ v2
        mut v13 = ((v13 >> 16) | (v13 << 16)) & 4294967295
        mut v8 = (v8 + v13) & 4294967295
        mut v7 = v7 ^ v8
        mut v7 = ((v7 >> 12) | (v7 << 20)) & 4294967295
        mut v2 = (v2 + v7 + m[o + 1]) & 4294967295
        mut v13 = v13 ^ v2
        mut v13 = ((v13 >> 8) | (v13 << 24)) & 4294967295
        mut v8 = (v8 + v13) & 4294967295
        mut v7 = v7 ^ v8
        mut v7 = ((v7 >> 7) | (v7 << 25)) & 4294967295
        mut v3 = (v3 + v4 + m[o + 6]) & 4294967295
        mut v14 = v14 ^ v3
        mut v14 = ((v14 >> 16) | (v14 << 16)) & 4294967295
        mut v9 = (v9 + v14) & 4294967295
        mut v4 = v4 ^ v9
        mut v4 = ((v4 >> 12) | (v4 << 20)) & 4294967295
        mut v3 = (v3 + v4 + m[o + 4]) & 4294967295
        mut v14 = v14 ^ v3
        mut v14 = ((v14 >> 8) | (v14 << 24)) & 4294967295
        mut v9 = (v9 + v14) & 4294967295
        mut v4 = v4 ^ v9
        mut v4 = ((v4 >> 7) | (v4 << 25)) & 4294967295
        // round 6
        mut v0 = (v0 + v4 + m[o + 9]) & 4294967295
        mut v12 = v12 ^ v0
        mut v12 = ((v12 >> 16) | (v12 << 16)) & 4294967295
        mut v8 = (v8 + v12) & 4294967295
        mut v4 = v4 ^ v8
        mut v4 = ((v4 >> 12) | (v4 << 20)) & 4294967295
        mut v0 = (v0 + v4 + m[o + 14]) & 4294967295
        mut v12 = v12 ^ v0
        mut v12 = ((v12 >> 8) | (v12 << 24)) & 4294967295
        mut v8 = (v8 + v12) & 4294967295
        mut v4 = v4 ^ v8
        mut v4 = ((v4 >> 7) | (v4 << 25)) & 4294967295
        mut v1 = (v1 + v5 + m[o + 11]) & 4294967295
        mut v13 = v13 ^ v1
        mut v13 = ((v13 >> 16) | (v13 << 16)) & 4294967295
        mut v9 = (v9 + v13) & 4294967295
        mut v5 = v5 ^ v9
        mut v5 = ((v5 >> 12) | (v5 << 20)) & 4294967295
        mut v1 = (v1 + v5 + m[o + 5]) & 4294967295
        mut v13 = v13 ^ v1
        mut v13 = ((v13 >> 8) | (v13 << 24)) & 4294967295
        mut v9 = (v9 + v13) & 4294967295
        mut v5 = v5 ^ v9
        mut v5 = ((v5 >> 7) | (v5 << 25)) & 4294967295
        mut v2 = (v2 + v6 + m[o + 8]) & 4294967295
        mut v14 = v14 ^ v2
        mut v14 = ((v14 >> 16) | (v14 << 16)) & 4294967295
        mut v10 = (v10 + v14) & 4294967295
        mut v6 = v6 ^ v10
        mut v6 = ((v6 >> 12) | (v6 << 20)) & 4294967295
        mut v2 = (v2 + v6 + m[o + 12]) & 4294967295
        mut v14 = v14 ^ v2
        mut v14 = ((v14 >> 8) | (v14 << 24)) & 4294967295
        mut v10 = (v10 + v14) & 4294967295
        mut v6 = v6 ^ v10
        mut v6 = ((v6 >> 7) | (v6 << 25)) & 4294967295
        mut v3 = (v3 + v7 + m[o + 15]) & 4294967295
        mut v15 = v15 ^ v3
        mut v15 = ((v15 >> 16) | (v15 << 16)) & 4294967295
        mut v11 = (v11 + v15) & 4294967295
        mut v7 = v7 ^ v11
        mut v7 = ((v7 >> 12) | (v7 << 20)) & 4294967295
        mut v3 = (v3 + v7 + m[o + 1]) & 4294967295
        mut v15 = v15 ^ v3
        mut v15 = ((v15 >> 8) | (v15 << 24)) & 4294967295
        mut v11 = (v11 + v15) & 4294967295
        mut v7 = v7 ^ v11
        mut v7 = ((v7 >> 7) | (v7 << 25)) & 4294967295
        mut v0 = (v0 + v5 + m[o + 13]) & 4294967295
        mut v15 = v15 ^ v0
        mut v15 = ((v15 >> 16) | (v15 << 16)) & 4294967295
        mut v10 = (v10 + v15) & 4294967295
        mut v5 = v5 ^ v10
        mut v5 = ((v5 >> 12) | (v5 << 20)) & 4294967295
        mut v0 = (v0 + v5 + m[o + 3]) & 4294967295
        mut v15 = v15 ^ v0
        mut v15 = ((v15 >> 8) | (v15 << 24)) & 4294967295
        mut v10 = (v10 + v15) & 4294967295
        mut v5 = v5 ^ v10
        mut v5 = ((v5 >> 7) | (v5 << 25)) & 4294967295
        mut v1 = (v1 + v6 + m[o + 0]) & 4294967295
        mut v12 = v12 ^ v1
        mut v12 = ((v12 >> 16) | (v12 << 16)) & 4294967295
        mut v11 = (v11 + v12) & 4294967295
        mut v6 = v6 ^ v11
        mut v6 = ((v6 >> 12) | (v6 << 20)) & 4294967295
        mut v1 = (v1 + v6 + m[o + 10]) & 4294967295
        mut v12 = v12 ^ v1
        mut v12 = ((v12 >> 8) | (v12 << 24)) & 4294967295
        mut v11 = (v11 + v12) & 4294967295
        mut v6 = v6 ^ v11
        mut v6 = ((v6 >> 7) | (v6 << 25)) & 4294967295
        mut v2 = (v2 + v7 + m[o + 2]) & 4294967295
        mut v13 = v13 ^ v2
        mut v13 = ((v13 >> 16) | (v13 << 16)) & 4294967295
        mut v8 = (v8 + v13) & 4294967295
        mut v7 = v7 ^ v8
        mut v7 = ((v7 >> 12) | (v7 << 20)) & 4294967295
        mut v2 = (v2 + v7 + m[o + 6]) & 4294967295
        mut v13 = v13 ^ v2
        mut v13 = ((v13 >> 8) | (v13 << 24)) & 4294967295
        mut v8 = (v8 + v13) & 4294967295
        mut v7 = v7 ^ v8
        mut v7 = ((v7 >> 7) | (v7 << 25)) & 4294967295
        mut v3 = (v3 + v4 + m[o + 4]) & 4294967295
        mut v14 = v14 ^ v3
        mut v14 = ((v14 >> 16) | (v14 << 16)) & 4294967295
        mut v9 = (v9 + v14) & 4294967295
        mut v4 = v4 ^ v9
        mut v4 = ((v4 >> 12) | (v4 << 20)) & 4294967295
        mut v3 = (v3 + v4 + m[o + 7]) & 4294967295
        mut v14 = v14 ^ v3
        mut v14 = ((v14 >> 8) | (v14 << 24)) & 4294967295
        mut v9 = (v9 + v14) & 4294967295
        mut v4 = v4 ^ v9
        mut v4 = ((v4 >> 7) | (v4 << 25)) & 4294967295
        // round 7
        mut v0 = (v0 + v4 + m[o + 11]) & 4294967295
        mut v12 = v12 ^ v0
        mut v12 = ((v12 >> 16) | (v12 << 16)) & 4294967295
        mut v8 = (v8 + v12) & 4294967295
        mut v4 = v4 ^ v8
        mut v4 = ((v4 >> 12) | (v4 << 20)) & 4294967295
        mut v0 = (v0 + v4 + m[o + 15]) & 4294967295
        mut v12 = v12 ^ v0
        mut v12 = ((v12 >> 8) | (v12 << 24)) & 4294967295
        mut v8 = (v8 + v12) & 4294967295
        mut v4 = v4 ^ v8
        mut v4 = ((v4 >> 7) | (v4 << 25)) & 4294967295
        mut v1 = (v1 + v5 + m[o + 5]) & 4294967295
        mut v13 = v13 ^ v1
        mut v13 = ((v13 >> 16) | (v13 << 16)) & 4294967295
        mut v9 = (v9 + v13) & 4294967295
        mut v5 = v5 ^ v9
        mut v5 = ((v5 >> 12) | (v5 << 20)) & 4294967295
        mut v1 = (v1 + v5 + m[o + 0]) & 4294967295
        mut v13 = v13 ^ v1
        mut v13 = ((v13 >> 8) | (v13 << 24)) & 4294967295
        mut v9 = (v9 + v13) & 4294967295
        mut v5 = v5 ^ v9
        mut v5 = ((v5 >> 7) | (v5 << 25)) & 4294967295
        mut v2 = (v2 + v6 + m[o + 1]) & 4294967295
        mut v14 = v14 ^ v2
        mut v14 = ((v14 >> 16) | (v14 << 16)) & 4294967295
        mut v10 = (v10 + v14) & 4294967295
        mut v6 = v6 ^ v10
        mut v6 = ((v6 >> 12) | (v6 << 20)) & 4294967295
        mut v2 = (v2 + v6 + m[o + 9]) & 4294967295
        mut v14 = v14 ^ v2
        mut v14 = ((v14 >> 8) | (v14 << 24)) & 4294967295
        mut v10 = (v10 + v14) & 4294967295
        mut v6 = v6 ^ v10
        mut v6 = ((v6 >> 7) | (v6 << 25)) & 4294967295
        mut v3 = (v3 + v7 + m[o + 8]) & 4294967295
        mut v15 = v15 ^ v3
        mut v15 = ((v15 >> 16) | (v15 << 16)) & 4294967295
        mut v11 = (v11 + v15) & 4294967295
        mut v7 = v7 ^ v11
        mut v7 = ((v7 >> 12) | (v7 << 20)) & 4294967295
        mut v3 = (v3 + v7 + m[o + 6]) & 4294967295
        mut v15 = v15 ^ v3
        mut v15 = ((v15 >> 8) | (v15 << 24)) & 4294967295
        mut v11 = (v11 + v15) & 4294967295
        mut v7 = v7 ^ v11
        mut v7 = ((v7 >> 7) | (v7 << 25)) & 4294967295
        mut v0 = (v0 + v5 + m[o + 14]) & 4294967295
        mut v15 = v15 ^ v0
        mut v15 = ((v15 >> 16) | (v15 << 16)) & 4294967295
        mut v10 = (v10 + v15) & 4294967295
        mut v5 = v5 ^ v10
        mut v5 = ((v5 >> 12) | (v5 << 20)) & 4294967295
        mut v0 = (v0 + v5 + m[o + 10]) & 4294967295
        mut v15 = v15 ^ v0
        mut v15 = ((v15 >> 8) | (v15 << 24)) & 4294967295
        mut v10 = (v10 + v15) & 4294967295
        mut v5 = v5 ^ v10
        mut v5 = ((v5 >> 7) | (v5 << 25)) & 4294967295
        mut v1 = (v1 + v6 + m[o + 2]) & 4294967295
        mut v12 = v12 ^ v1
        mut v12 = ((v12 >> 16) | (v12 << 16)) & 4294967295
        mut v11 = (v11 + v12) & 4294967295
        mut v6 = v6 ^ v11
        mut v6 = ((v6 >> 12) | (v6 << 20)) & 4294967295
        mut v1 = (v1 + v6 + m[o + 12]) & 4294967295
        mut v12 = v12 ^ v1
        mut v12 = ((v12 >> 8) | (v12 << 24)) & 4294967295
        mut v11 = (v11 + v12) & 4294967295
        mut v6 = v6 ^ v11
        mut v6 = ((v6 >> 7) | (v6 << 25)) & 4294967295
        mut v2 = (v2 + v7 + m[o + 3]) & 4294967295
        mut v13 = v13 ^ v2
        mut v13 = ((v13 >> 16) | (v13 << 16)) & 4294967295
        mut v8 = (v8 + v13) & 4294967295
        mut v7 = v7 ^ v8
        mut v7 = ((v7 >> 12) | (v7 << 20)) & 4294967295
        mut v2 = (v2 + v7 + m[o + 4]) & 4294967295
        mut v13 = v13 ^ v2
        mut v13 = ((v13 >> 8) | (v13 << 24)) & 4294967295
        mut v8 = (v8 + v13) & 4294967295
        mut v7 = v7 ^ v8
        mut v7 = ((v7 >> 7) | (v7 << 25)) & 4294967295
        mut v3 = (v3 + v4 + m[o + 7]) & 4294967295
        mut v14 = v14 ^ v3
        mut v14 = ((v14 >> 16) | (v14 << 16)) & 4294967295
        mut v9 = (v9 + v14) & 4294967295
        mut v4 = v4 ^ v9
        mut v4 = ((v4 >> 12) | (v4 << 20)) & 4294967295
        mut v3 = (v3 + v4 + m[o + 13]) & 4294967295
        mut v14 = v14 ^ v3
        mut v14 = ((v14 >> 8) | (v14 << 24)) & 4294967295
        mut v9 = (v9 + v14) & 4294967295
        mut v4 = v4 ^ v9
        mut v4 = ((v4 >> 7) | (v4 << 25)) & 4294967295
        if wide.len >= 16 {
            if o + 32 > m.len {
                mut wide[0] = v0 ^ v8
                mut wide[1] = v1 ^ v9
                mut wide[2] = v2 ^ v10
                mut wide[3] = v3 ^ v11
                mut wide[4] = v4 ^ v12
                mut wide[5] = v5 ^ v13
                mut wide[6] = v6 ^ v14
                mut wide[7] = v7 ^ v15
                mut wide[8] = v8 ^ h[0]
                mut wide[9] = v9 ^ h[1]
                mut wide[10] = v10 ^ h[2]
                mut wide[11] = v11 ^ h[3]
                mut wide[12] = v12 ^ h[4]
                mut wide[13] = v13 ^ h[5]
                mut wide[14] = v14 ^ h[6]
                mut wide[15] = v15 ^ h[7]
            }
        }
        mut h[0] = v0 ^ v8
        mut h[1] = v1 ^ v9
        mut h[2] = v2 ^ v10
        mut h[3] = v3 ^ v11
        mut h[4] = v4 ^ v12
        mut h[5] = v5 ^ v13
        mut h[6] = v6 ^ v14
        mut h[7] = v7 ^ v15
        mut o = o + 16
    }
    mut r = 0
}

// The same for 8 inputs at once, one in each lane of a vector.  t holds
// their blocks side by side: word j of block b of input l is t[(b * 16 +
// j) * 8 + l] (blake3_lanes_chunk, blake3_lanes_parent).  Every input
// starts from the 8 words of key; ctr has the low words of the 8 counters,
// then the high ones.  cv gets the 8 values side by side: word i of input
// l is cv[i * 8 + l].
kernel fn blake3_k8(cv: [u32], key: [u32], t: [u32], ctr: [u32], blen: i64, flags: i64, first: i64, last: i64) (r: i64) {
    let h0: i32x8 = i32x8(key[0])
    let h1: i32x8 = i32x8(key[1])
    let h2: i32x8 = i32x8(key[2])
    let h3: i32x8 = i32x8(key[3])
    let h4: i32x8 = i32x8(key[4])
    let h5: i32x8 = i32x8(key[5])
    let h6: i32x8 = i32x8(key[6])
    let h7: i32x8 = i32x8(key[7])
    let q: i64 = 0
    while q + 128 <= t.len {
        let f: i64 = flags
        if q == 0 { mut f = f | first }
        if q + 256 > t.len { mut f = f | last }
        let x0: i32x8 = h0
        let x1: i32x8 = h1
        let x2: i32x8 = h2
        let x3: i32x8 = h3
        let x4: i32x8 = h4
        let x5: i32x8 = h5
        let x6: i32x8 = h6
        let x7: i32x8 = h7
        let x8: i32x8 = i32x8(0x6a09e667)
        let x9: i32x8 = i32x8(0xbb67ae85)
        let x10: i32x8 = i32x8(0x3c6ef372)
        let x11: i32x8 = i32x8(0xa54ff53a)
        let x12: i32x8 = load(i32x8, ctr, 0)
        let x13: i32x8 = load(i32x8, ctr, 8)
        let x14: i32x8 = i32x8(blen)
        let x15: i32x8 = i32x8(f)
        // round 1
        mut x0 = x0 + x4 + load(i32x8, t, q)
        mut x12 = rotl(x12 ^ x0, 16)
        mut x8 = x8 + x12
        mut x4 = rotl(x4 ^ x8, 20)
        mut x0 = x0 + x4 + load(i32x8, t, q + 8)
        mut x12 = rotl(x12 ^ x0, 24)
        mut x8 = x8 + x12
        mut x4 = rotl(x4 ^ x8, 25)
        mut x1 = x1 + x5 + load(i32x8, t, q + 16)
        mut x13 = rotl(x13 ^ x1, 16)
        mut x9 = x9 + x13
        mut x5 = rotl(x5 ^ x9, 20)
        mut x1 = x1 + x5 + load(i32x8, t, q + 24)
        mut x13 = rotl(x13 ^ x1, 24)
        mut x9 = x9 + x13
        mut x5 = rotl(x5 ^ x9, 25)
        mut x2 = x2 + x6 + load(i32x8, t, q + 32)
        mut x14 = rotl(x14 ^ x2, 16)
        mut x10 = x10 + x14
        mut x6 = rotl(x6 ^ x10, 20)
        mut x2 = x2 + x6 + load(i32x8, t, q + 40)
        mut x14 = rotl(x14 ^ x2, 24)
        mut x10 = x10 + x14
        mut x6 = rotl(x6 ^ x10, 25)
        mut x3 = x3 + x7 + load(i32x8, t, q + 48)
        mut x15 = rotl(x15 ^ x3, 16)
        mut x11 = x11 + x15
        mut x7 = rotl(x7 ^ x11, 20)
        mut x3 = x3 + x7 + load(i32x8, t, q + 56)
        mut x15 = rotl(x15 ^ x3, 24)
        mut x11 = x11 + x15
        mut x7 = rotl(x7 ^ x11, 25)
        mut x0 = x0 + x5 + load(i32x8, t, q + 64)
        mut x15 = rotl(x15 ^ x0, 16)
        mut x10 = x10 + x15
        mut x5 = rotl(x5 ^ x10, 20)
        mut x0 = x0 + x5 + load(i32x8, t, q + 72)
        mut x15 = rotl(x15 ^ x0, 24)
        mut x10 = x10 + x15
        mut x5 = rotl(x5 ^ x10, 25)
        mut x1 = x1 + x6 + load(i32x8, t, q + 80)
        mut x12 = rotl(x12 ^ x1, 16)
        mut x11 = x11 + x12
        mut x6 = rotl(x6 ^ x11, 20)
        mut x1 = x1 + x6 + load(i32x8, t, q + 88)
        mut x12 = rotl(x12 ^ x1, 24)
        mut x11 = x11 + x12
        mut x6 = rotl(x6 ^ x11, 25)
        mut x2 = x2 + x7 + load(i32x8, t, q + 96)
        mut x13 = rotl(x13 ^ x2, 16)
        mut x8 = x8 + x13
        mut x7 = rotl(x7 ^ x8, 20)
        mut x2 = x2 + x7 + load(i32x8, t, q + 104)
        mut x13 = rotl(x13 ^ x2, 24)
        mut x8 = x8 + x13
        mut x7 = rotl(x7 ^ x8, 25)
        mut x3 = x3 + x4 + load(i32x8, t, q + 112)
        mut x14 = rotl(x14 ^ x3, 16)
        mut x9 = x9 + x14
        mut x4 = rotl(x4 ^ x9, 20)
        mut x3 = x3 + x4 + load(i32x8, t, q + 120)
        mut x14 = rotl(x14 ^ x3, 24)
        mut x9 = x9 + x14
        mut x4 = rotl(x4 ^ x9, 25)
        // round 2
        mut x0 = x0 + x4 + load(i32x8, t, q + 16)
        mut x12 = rotl(x12 ^ x0, 16)
        mut x8 = x8 + x12
        mut x4 = rotl(x4 ^ x8, 20)
        mut x0 = x0 + x4 + load(i32x8, t, q + 48)
        mut x12 = rotl(x12 ^ x0, 24)
        mut x8 = x8 + x12
        mut x4 = rotl(x4 ^ x8, 25)
        mut x1 = x1 + x5 + load(i32x8, t, q + 24)
        mut x13 = rotl(x13 ^ x1, 16)
        mut x9 = x9 + x13
        mut x5 = rotl(x5 ^ x9, 20)
        mut x1 = x1 + x5 + load(i32x8, t, q + 80)
        mut x13 = rotl(x13 ^ x1, 24)
        mut x9 = x9 + x13
        mut x5 = rotl(x5 ^ x9, 25)
        mut x2 = x2 + x6 + load(i32x8, t, q + 56)
        mut x14 = rotl(x14 ^ x2, 16)
        mut x10 = x10 + x14
        mut x6 = rotl(x6 ^ x10, 20)
        mut x2 = x2 + x6 + load(i32x8, t, q)
        mut x14 = rotl(x14 ^ x2, 24)
        mut x10 = x10 + x14
        mut x6 = rotl(x6 ^ x10, 25)
        mut x3 = x3 + x7 + load(i32x8, t, q + 32)
        mut x15 = rotl(x15 ^ x3, 16)
        mut x11 = x11 + x15
        mut x7 = rotl(x7 ^ x11, 20)
        mut x3 = x3 + x7 + load(i32x8, t, q + 104)
        mut x15 = rotl(x15 ^ x3, 24)
        mut x11 = x11 + x15
        mut x7 = rotl(x7 ^ x11, 25)
        mut x0 = x0 + x5 + load(i32x8, t, q + 8)
        mut x15 = rotl(x15 ^ x0, 16)
        mut x10 = x10 + x15
        mut x5 = rotl(x5 ^ x10, 20)
        mut x0 = x0 + x5 + load(i32x8, t, q + 88)
        mut x15 = rotl(x15 ^ x0, 24)
        mut x10 = x10 + x15
        mut x5 = rotl(x5 ^ x10, 25)
        mut x1 = x1 + x6 + load(i32x8, t, q + 96)
        mut x12 = rotl(x12 ^ x1, 16)
        mut x11 = x11 + x12
        mut x6 = rotl(x6 ^ x11, 20)
        mut x1 = x1 + x6 + load(i32x8, t, q + 40)
        mut x12 = rotl(x12 ^ x1, 24)
        mut x11 = x11 + x12
        mut x6 = rotl(x6 ^ x11, 25)
        mut x2 = x2 + x7 + load(i32x8, t, q + 72)
        mut x13 = rotl(x13 ^ x2, 16)
        mut x8 = x8 + x13
        mut x7 = rotl(x7 ^ x8, 20)
        mut x2 = x2 + x7 + load(i32x8, t, q + 112)
        mut x13 = rotl(x13 ^ x2, 24)
        mut x8 = x8 + x13
        mut x7 = rotl(x7 ^ x8, 25)
        mut x3 = x3 + x4 + load(i32x8, t, q + 120)
        mut x14 = rotl(x14 ^ x3, 16)
        mut x9 = x9 + x14
        mut x4 = rotl(x4 ^ x9, 20)
        mut x3 = x3 + x4 + load(i32x8, t, q + 64)
        mut x14 = rotl(x14 ^ x3, 24)
        mut x9 = x9 + x14
        mut x4 = rotl(x4 ^ x9, 25)
        // round 3
        mut x0 = x0 + x4 + load(i32x8, t, q + 24)
        mut x12 = rotl(x12 ^ x0, 16)
        mut x8 = x8 + x12
        mut x4 = rotl(x4 ^ x8, 20)
        mut x0 = x0 + x4 + load(i32x8, t, q + 32)
        mut x12 = rotl(x12 ^ x0, 24)
        mut x8 = x8 + x12
        mut x4 = rotl(x4 ^ x8, 25)
        mut x1 = x1 + x5 + load(i32x8, t, q + 80)
        mut x13 = rotl(x13 ^ x1, 16)
        mut x9 = x9 + x13
        mut x5 = rotl(x5 ^ x9, 20)
        mut x1 = x1 + x5 + load(i32x8, t, q + 96)
        mut x13 = rotl(x13 ^ x1, 24)
        mut x9 = x9 + x13
        mut x5 = rotl(x5 ^ x9, 25)
        mut x2 = x2 + x6 + load(i32x8, t, q + 104)
        mut x14 = rotl(x14 ^ x2, 16)
        mut x10 = x10 + x14
        mut x6 = rotl(x6 ^ x10, 20)
        mut x2 = x2 + x6 + load(i32x8, t, q + 16)
        mut x14 = rotl(x14 ^ x2, 24)
        mut x10 = x10 + x14
        mut x6 = rotl(x6 ^ x10, 25)
        mut x3 = x3 + x7 + load(i32x8, t, q + 56)
        mut x15 = rotl(x15 ^ x3, 16)
        mut x11 = x11 + x15
        mut x7 = rotl(x7 ^ x11, 20)
        mut x3 = x3 + x7 + load(i32x8, t, q + 112)
        mut x15 = rotl(x15 ^ x3, 24)
        mut x11 = x11 + x15
        mut x7 = rotl(x7 ^ x11, 25)
        mut x0 = x0 + x5 + load(i32x8, t, q + 48)
        mut x15 = rotl(x15 ^ x0, 16)
        mut x10 = x10 + x15
        mut x5 = rotl(x5 ^ x10, 20)
        mut x0 = x0 + x5 + load(i32x8, t, q + 40)
        mut x15 = rotl(x15 ^ x0, 24)
        mut x10 = x10 + x15
        mut x5 = rotl(x5 ^ x10, 25)
        mut x1 = x1 + x6 + load(i32x8, t, q + 72)
        mut x12 = rotl(x12 ^ x1, 16)
        mut x11 = x11 + x12
        mut x6 = rotl(x6 ^ x11, 20)
        mut x1 = x1 + x6 + load(i32x8, t, q)
        mut x12 = rotl(x12 ^ x1, 24)
        mut x11 = x11 + x12
        mut x6 = rotl(x6 ^ x11, 25)
        mut x2 = x2 + x7 + load(i32x8, t, q + 88)
        mut x13 = rotl(x13 ^ x2, 16)
        mut x8 = x8 + x13
        mut x7 = rotl(x7 ^ x8, 20)
        mut x2 = x2 + x7 + load(i32x8, t, q + 120)
        mut x13 = rotl(x13 ^ x2, 24)
        mut x8 = x8 + x13
        mut x7 = rotl(x7 ^ x8, 25)
        mut x3 = x3 + x4 + load(i32x8, t, q + 64)
        mut x14 = rotl(x14 ^ x3, 16)
        mut x9 = x9 + x14
        mut x4 = rotl(x4 ^ x9, 20)
        mut x3 = x3 + x4 + load(i32x8, t, q + 8)
        mut x14 = rotl(x14 ^ x3, 24)
        mut x9 = x9 + x14
        mut x4 = rotl(x4 ^ x9, 25)
        // round 4
        mut x0 = x0 + x4 + load(i32x8, t, q + 80)
        mut x12 = rotl(x12 ^ x0, 16)
        mut x8 = x8 + x12
        mut x4 = rotl(x4 ^ x8, 20)
        mut x0 = x0 + x4 + load(i32x8, t, q + 56)
        mut x12 = rotl(x12 ^ x0, 24)
        mut x8 = x8 + x12
        mut x4 = rotl(x4 ^ x8, 25)
        mut x1 = x1 + x5 + load(i32x8, t, q + 96)
        mut x13 = rotl(x13 ^ x1, 16)
        mut x9 = x9 + x13
        mut x5 = rotl(x5 ^ x9, 20)
        mut x1 = x1 + x5 + load(i32x8, t, q + 72)
        mut x13 = rotl(x13 ^ x1, 24)
        mut x9 = x9 + x13
        mut x5 = rotl(x5 ^ x9, 25)
        mut x2 = x2 + x6 + load(i32x8, t, q + 112)
        mut x14 = rotl(x14 ^ x2, 16)
        mut x10 = x10 + x14
        mut x6 = rotl(x6 ^ x10, 20)
        mut x2 = x2 + x6 + load(i32x8, t, q + 24)
        mut x14 = rotl(x14 ^ x2, 24)
        mut x10 = x10 + x14
        mut x6 = rotl(x6 ^ x10, 25)
        mut x3 = x3 + x7 + load(i32x8, t, q + 104)
        mut x15 = rotl(x15 ^ x3, 16)
        mut x11 = x11 + x15
        mut x7 = rotl(x7 ^ x11, 20)
        mut x3 = x3 + x7 + load(i32x8, t, q + 120)
        mut x15 = rotl(x15 ^ x3, 24)
        mut x11 = x11 + x15
        mut x7 = rotl(x7 ^ x11, 25)
        mut x0 = x0 + x5 + load(i32x8, t, q + 32)
        mut x15 = rotl(x15 ^ x0, 16)
        mut x10 = x10 + x15
        mut x5 = rotl(x5 ^ x10, 20)
        mut x0 = x0 + x5 + load(i32x8, t, q)
        mut x15 = rotl(x15 ^ x0, 24)
        mut x10 = x10 + x15
        mut x5 = rotl(x5 ^ x10, 25)
        mut x1 = x1 + x6 + load(i32x8, t, q + 88)
        mut x12 = rotl(x12 ^ x1, 16)
        mut x11 = x11 + x12
        mut x6 = rotl(x6 ^ x11, 20)
        mut x1 = x1 + x6 + load(i32x8, t, q + 16)
        mut x12 = rotl(x12 ^ x1, 24)
        mut x11 = x11 + x12
        mut x6 = rotl(x6 ^ x11, 25)
        mut x2 = x2 + x7 + load(i32x8, t, q + 40)
        mut x13 = rotl(x13 ^ x2, 16)
        mut x8 = x8 + x13
        mut x7 = rotl(x7 ^ x8, 20)
        mut x2 = x2 + x7 + load(i32x8, t, q + 64)
        mut x13 = rotl(x13 ^ x2, 24)
        mut x8 = x8 + x13
        mut x7 = rotl(x7 ^ x8, 25)
        mut x3 = x3 + x4 + load(i32x8, t, q + 8)
        mut x14 = rotl(x14 ^ x3, 16)
        mut x9 = x9 + x14
        mut x4 = rotl(x4 ^ x9, 20)
        mut x3 = x3 + x4 + load(i32x8, t, q + 48)
        mut x14 = rotl(x14 ^ x3, 24)
        mut x9 = x9 + x14
        mut x4 = rotl(x4 ^ x9, 25)
        // round 5
        mut x0 = x0 + x4 + load(i32x8, t, q + 96)
        mut x12 = rotl(x12 ^ x0, 16)
        mut x8 = x8 + x12
        mut x4 = rotl(x4 ^ x8, 20)
        mut x0 = x0 + x4 + load(i32x8, t, q + 104)
        mut x12 = rotl(x12 ^ x0, 24)
        mut x8 = x8 + x12
        mut x4 = rotl(x4 ^ x8, 25)
        mut x1 = x1 + x5 + load(i32x8, t, q + 72)
        mut x13 = rotl(x13 ^ x1, 16)
        mut x9 = x9 + x13
        mut x5 = rotl(x5 ^ x9, 20)
        mut x1 = x1 + x5 + load(i32x8, t, q + 88)
        mut x13 = rotl(x13 ^ x1, 24)
        mut x9 = x9 + x13
        mut x5 = rotl(x5 ^ x9, 25)
        mut x2 = x2 + x6 + load(i32x8, t, q + 120)
        mut x14 = rotl(x14 ^ x2, 16)
        mut x10 = x10 + x14
        mut x6 = rotl(x6 ^ x10, 20)
        mut x2 = x2 + x6 + load(i32x8, t, q + 80)
        mut x14 = rotl(x14 ^ x2, 24)
        mut x10 = x10 + x14
        mut x6 = rotl(x6 ^ x10, 25)
        mut x3 = x3 + x7 + load(i32x8, t, q + 112)
        mut x15 = rotl(x15 ^ x3, 16)
        mut x11 = x11 + x15
        mut x7 = rotl(x7 ^ x11, 20)
        mut x3 = x3 + x7 + load(i32x8, t, q + 64)
        mut x15 = rotl(x15 ^ x3, 24)
        mut x11 = x11 + x15
        mut x7 = rotl(x7 ^ x11, 25)
        mut x0 = x0 + x5 + load(i32x8, t, q + 56)
        mut x15 = rotl(x15 ^ x0, 16)
        mut x10 = x10 + x15
        mut x5 = rotl(x5 ^ x10, 20)
        mut x0 = x0 + x5 + load(i32x8, t, q + 16)
        mut x15 = rotl(x15 ^ x0, 24)
        mut x10 = x10 + x15
        mut x5 = rotl(x5 ^ x10, 25)
        mut x1 = x1 + x6 + load(i32x8, t, q + 40)
        mut x12 = rotl(x12 ^ x1, 16)
        mut x11 = x11 + x12
        mut x6 = rotl(x6 ^ x11, 20)
        mut x1 = x1 + x6 + load(i32x8, t, q + 24)
        mut x12 = rotl(x12 ^ x1, 24)
        mut x11 = x11 + x12
        mut x6 = rotl(x6 ^ x11, 25)
        mut x2 = x2 + x7 + load(i32x8, t, q)
        mut x13 = rotl(x13 ^ x2, 16)
        mut x8 = x8 + x13
        mut x7 = rotl(x7 ^ x8, 20)
        mut x2 = x2 + x7 + load(i32x8, t, q + 8)
        mut x13 = rotl(x13 ^ x2, 24)
        mut x8 = x8 + x13
        mut x7 = rotl(x7 ^ x8, 25)
        mut x3 = x3 + x4 + load(i32x8, t, q + 48)
        mut x14 = rotl(x14 ^ x3, 16)
        mut x9 = x9 + x14
        mut x4 = rotl(x4 ^ x9, 20)
        mut x3 = x3 + x4 + load(i32x8, t, q + 32)
        mut x14 = rotl(x14 ^ x3, 24)
        mut x9 = x9 + x14
        mut x4 = rotl(x4 ^ x9, 25)
        // round 6
        mut x0 = x0 + x4 + load(i32x8, t, q + 72)
        mut x12 = rotl(x12 ^ x0, 16)
        mut x8 = x8 + x12
        mut x4 = rotl(x4 ^ x8, 20)
        mut x0 = x0 + x4 + load(i32x8, t, q + 112)
        mut x12 = rotl(x12 ^ x0, 24)
        mut x8 = x8 + x12
        mut x4 = rotl(x4 ^ x8, 25)
        mut x1 = x1 + x5 + load(i32x8, t, q + 88)
        mut x13 = rotl(x13 ^ x1, 16)
        mut x9 = x9 + x13
        mut x5 = rotl(x5 ^ x9, 20)
        mut x1 = x1 + x5 + load(i32x8, t, q + 40)
        mut x13 = rotl(x13 ^ x1, 24)
        mut x9 = x9 + x13
        mut x5 = rotl(x5 ^ x9, 25)
        mut x2 = x2 + x6 + load(i32x8, t, q + 64)
        mut x14 = rotl(x14 ^ x2, 16)
        mut x10 = x10 + x14
        mut x6 = rotl(x6 ^ x10, 20)
        mut x2 = x2 + x6 + load(i32x8, t, q + 96)
        mut x14 = rotl(x14 ^ x2, 24)
        mut x10 = x10 + x14
        mut x6 = rotl(x6 ^ x10, 25)
        mut x3 = x3 + x7 + load(i32x8, t, q + 120)
        mut x15 = rotl(x15 ^ x3, 16)
        mut x11 = x11 + x15
        mut x7 = rotl(x7 ^ x11, 20)
        mut x3 = x3 + x7 + load(i32x8, t, q + 8)
        mut x15 = rotl(x15 ^ x3, 24)
        mut x11 = x11 + x15
        mut x7 = rotl(x7 ^ x11, 25)
        mut x0 = x0 + x5 + load(i32x8, t, q + 104)
        mut x15 = rotl(x15 ^ x0, 16)
        mut x10 = x10 + x15
        mut x5 = rotl(x5 ^ x10, 20)
        mut x0 = x0 + x5 + load(i32x8, t, q + 24)
        mut x15 = rotl(x15 ^ x0, 24)
        mut x10 = x10 + x15
        mut x5 = rotl(x5 ^ x10, 25)
        mut x1 = x1 + x6 + load(i32x8, t, q)
        mut x12 = rotl(x12 ^ x1, 16)
        mut x11 = x11 + x12
        mut x6 = rotl(x6 ^ x11, 20)
        mut x1 = x1 + x6 + load(i32x8, t, q + 80)
        mut x12 = rotl(x12 ^ x1, 24)
        mut x11 = x11 + x12
        mut x6 = rotl(x6 ^ x11, 25)
        mut x2 = x2 + x7 + load(i32x8, t, q + 16)
        mut x13 = rotl(x13 ^ x2, 16)
        mut x8 = x8 + x13
        mut x7 = rotl(x7 ^ x8, 20)
        mut x2 = x2 + x7 + load(i32x8, t, q + 48)
        mut x13 = rotl(x13 ^ x2, 24)
        mut x8 = x8 + x13
        mut x7 = rotl(x7 ^ x8, 25)
        mut x3 = x3 + x4 + load(i32x8, t, q + 32)
        mut x14 = rotl(x14 ^ x3, 16)
        mut x9 = x9 + x14
        mut x4 = rotl(x4 ^ x9, 20)
        mut x3 = x3 + x4 + load(i32x8, t, q + 56)
        mut x14 = rotl(x14 ^ x3, 24)
        mut x9 = x9 + x14
        mut x4 = rotl(x4 ^ x9, 25)
        // round 7
        mut x0 = x0 + x4 + load(i32x8, t, q + 88)
        mut x12 = rotl(x12 ^ x0, 16)
        mut x8 = x8 + x12
        mut x4 = rotl(x4 ^ x8, 20)
        mut x0 = x0 + x4 + load(i32x8, t, q + 120)
        mut x12 = rotl(x12 ^ x0, 24)
        mut x8 = x8 + x12
        mut x4 = rotl(x4 ^ x8, 25)
        mut x1 = x1 + x5 + load(i32x8, t, q + 40)
        mut x13 = rotl(x13 ^ x1, 16)
        mut x9 = x9 + x13
        mut x5 = rotl(x5 ^ x9, 20)
        mut x1 = x1 + x5 + load(i32x8, t, q)
        mut x13 = rotl(x13 ^ x1, 24)
        mut x9 = x9 + x13
        mut x5 = rotl(x5 ^ x9, 25)
        mut x2 = x2 + x6 + load(i32x8, t, q + 8)
        mut x14 = rotl(x14 ^ x2, 16)
        mut x10 = x10 + x14
        mut x6 = rotl(x6 ^ x10, 20)
        mut x2 = x2 + x6 + load(i32x8, t, q + 72)
        mut x14 = rotl(x14 ^ x2, 24)
        mut x10 = x10 + x14
        mut x6 = rotl(x6 ^ x10, 25)
        mut x3 = x3 + x7 + load(i32x8, t, q + 64)
        mut x15 = rotl(x15 ^ x3, 16)
        mut x11 = x11 + x15
        mut x7 = rotl(x7 ^ x11, 20)
        mut x3 = x3 + x7 + load(i32x8, t, q + 48)
        mut x15 = rotl(x15 ^ x3, 24)
        mut x11 = x11 + x15
        mut x7 = rotl(x7 ^ x11, 25)
        mut x0 = x0 + x5 + load(i32x8, t, q + 112)
        mut x15 = rotl(x15 ^ x0, 16)
        mut x10 = x10 + x15
        mut x5 = rotl(x5 ^ x10, 20)
        mut x0 = x0 + x5 + load(i32x8, t, q + 80)
        mut x15 = rotl(x15 ^ x0, 24)
        mut x10 = x10 + x15
        mut x5 = rotl(x5 ^ x10, 25)
        mut x1 = x1 + x6 + load(i32x8, t, q + 16)
        mut x12 = rotl(x12 ^ x1, 16)
        mut x11 = x11 + x12
        mut x6 = rotl(x6 ^ x11, 20)
        mut x1 = x1 + x6 + load(i32x8, t, q + 96)
        mut x12 = rotl(x12 ^ x1, 24)
        mut x11 = x11 + x12
        mut x6 = rotl(x6 ^ x11, 25)
        mut x2 = x2 + x7 + load(i32x8, t, q + 24)
        mut x13 = rotl(x13 ^ x2, 16)
        mut x8 = x8 + x13
        mut x7 = rotl(x7 ^ x8, 20)
        mut x2 = x2 + x7 + load(i32x8, t, q + 32)
        mut x13 = rotl(x13 ^ x2, 24)
        mut x8 = x8 + x13
        mut x7 = rotl(x7 ^ x8, 25)
        mut x3 = x3 + x4 + load(i32x8, t, q + 56)
        mut x14 = rotl(x14 ^ x3, 16)
        mut x9 = x9 + x14
        mut x4 = rotl(x4 ^ x9, 20)
        mut x3 = x3 + x4 + load(i32x8, t, q + 104)
        mut x14 = rotl(x14 ^ x3, 24)
        mut x9 = x9 + x14
        mut x4 = rotl(x4 ^ x9, 25)
        mut h0 = x0 ^ x8
        mut h1 = x1 ^ x9
        mut h2 = x2 ^ x10
        mut h3 = x3 ^ x11
        mut h4 = x4 ^ x12
        mut h5 = x5 ^ x13
        mut h6 = x6 ^ x14
        mut h7 = x7 ^ x15
        mut q = q + 128
    }
    store(cv, 0, h0)
    store(cv, 8, h1)
    store(cv, 16, h2)
    store(cv, 24, h3)
    store(cv, 32, h4)
    store(cv, 40, h5)
    store(cv, 48, h6)
    store(cv, 56, h7)
    mut r = 0
}

// The words of 8 chunks that follow each other in inp (2048 words) side
// by side in t (2048 words), for blake3_k8.
kernel fn blake3_lanes_chunk(t: [u32], inp: [u32]) (r: i64) {
    let j: i64 = 0
    let o: i64 = 0
    while j + 1793 <= inp.len && o + 8 <= t.len {
        mut t[o] = inp[j]
        mut t[o + 1] = inp[j + 256]
        mut t[o + 2] = inp[j + 512]
        mut t[o + 3] = inp[j + 768]
        mut t[o + 4] = inp[j + 1024]
        mut t[o + 5] = inp[j + 1280]
        mut t[o + 6] = inp[j + 1536]
        mut t[o + 7] = inp[j + 1792]
        mut j = j + 1
        mut o = o + 8
    }
    mut r = 0
}

// The same for 8 blocks of 16 words that follow each other in inp (128
// words): 8 pairs of values, each the block of a parent.
kernel fn blake3_lanes_parent(t: [u32], inp: [u32]) (r: i64) {
    let j: i64 = 0
    let o: i64 = 0
    while j + 113 <= inp.len && o + 8 <= t.len {
        mut t[o] = inp[j]
        mut t[o + 1] = inp[j + 16]
        mut t[o + 2] = inp[j + 32]
        mut t[o + 3] = inp[j + 48]
        mut t[o + 4] = inp[j + 64]
        mut t[o + 5] = inp[j + 80]
        mut t[o + 6] = inp[j + 96]
        mut t[o + 7] = inp[j + 112]
        mut j = j + 1
        mut o = o + 8
    }
    mut r = 0
}

// The 8 values that lie side by side in cvt (64 words), one after the
// other in to (64 words).
kernel fn blake3_lanes_back(to: [u32], cvt: [u32]) (r: i64) {
    let i: i64 = 0
    let o: i64 = 0
    while i + 8 <= cvt.len && o + 57 <= to.len {
        mut to[o] = cvt[i]
        mut to[o + 8] = cvt[i + 1]
        mut to[o + 16] = cvt[i + 2]
        mut to[o + 24] = cvt[i + 3]
        mut to[o + 32] = cvt[i + 4]
        mut to[o + 40] = cvt[i + 5]
        mut to[o + 48] = cvt[i + 6]
        mut to[o + 56] = cvt[i + 7]
        mut i = i + 8
        mut o = o + 1
    }
    mut r = 0
}

// === Modes ===

// The key and the flags of plain hashing: the 8 constants of BLAKE3 into
// key, and no flag.
fn blake3_mode_plain(key: [u32]) (flags: i64) {
    mut key[0] = 0x6a09e667
    mut key[1] = 0xbb67ae85
    mut key[2] = 0x3c6ef372
    mut key[3] = 0xa54ff53a
    mut key[4] = 0x510e527f
    mut key[5] = 0x9b05688c
    mut key[6] = 0x1f83d9ab
    mut key[7] = 0x5be0cd19
    mut flags = 0
}

// The key and the flags of hashing with a key of 32 bytes.
fn blake3_mode_keyed(key: [u32], bytes: [u8]) (flags: i64) {
    for i in 0..8 {
        mut key[i] = bytes[i * 4] | (bytes[i * 4 + 1] << 8) | (bytes[i * 4 + 2] << 16) | (bytes[i * 4 + 3] << 24)
    }
    mut flags = B3_KEYED
}

// The key and the flags of key derivation for a context: the hash of the
// context is the key under which the material is hashed.
fn blake3_mode_derive(key: [u32], context: [u8]) (flags: i64) {
    let iv: [u32] = view([u32], __alloca(32), 8)
    let f: i64 = blake3_mode_plain(iv)
    let out: [u8] = view([u8], __alloca(32), 32)
    b3_hash(out, context.ptr, context.len, iv, B3_DERIVE_CONTEXT)
    mut flags = blake3_mode_keyed(key, out)
    mut flags = B3_DERIVE_MATERIAL
}

// === A chunk, a parent, the root ===

// The bytes of out from the node of the root: the value cv before its
// last block, that block (16 words), its bytes and its flags.  Block
// number i of the output is the compression with the counter i.
fn b3_root_out(out: [u8], cv: [u32], block: [u32], blen: i64, flags: i64, h: [u32], wide: [u32]) {
    let at: i64 = 0
    let t: i64 = 0
    while at < out.len {
        for i in 0..8 {
            mut h[i] = cv[i]
        }
        blake3_k(h, block, t, blen, flags | B3_ROOT, 0, 0, wide)
        let i: i64 = 0
        while i < 64 && at < out.len {
            mut out[at] = (wide[i >> 2] >> (8 * (i & 3))) & 255
            mut at = at + 1
            mut i = i + 1
        }
        mut t = t + 1
    }
}

// The chunk of the n bytes at p (0 to 1024), chunk number counter, up to
// its last block: cv (8 words) is the value before that block, pad (16
// words) the block, filled with zeros; its bytes and its flags are the
// results.
fn b3_chunk_open(cv: [u32], pad: [u32], p: i64, n: i64, counter: i64, key: [u32], flags: i64) (blen: i64, fl: i64) {
    for i in 0..8 {
        mut cv[i] = key[i]
    }
    // the blocks before the last one, which is never empty unless the
    // chunk is
    let full: i64 = 0
    if n > 0 {
        mut full = (n - 1) / 64
    }
    if full > 0 {
        blake3_k(cv, view([u32], p, full * 16), counter, 64, flags, B3_CHUNK_START, 0, pad[..0])
    }
    mut blen = n - full * 64
    for i in 0..16 {
        mut pad[i] = 0
    }
    let pb: [u8] = view([u8], i64(pad.ptr), 64)
    let src: [u8] = view([u8], p + full * 64, blen)
    for i in 0..blen {
        mut pb[i] = src[i]
    }
    mut fl = flags | B3_CHUNK_END
    if full == 0 {
        mut fl = fl | B3_CHUNK_START
    }
    return
}

// The value of a chunk that is not the root: 8 words into cv.
fn b3_chunk_cv(cv: [u32], pad: [u32], p: i64, n: i64, counter: i64, key: [u32], flags: i64) {
    let (blen, fl) = b3_chunk_open(cv, pad, p, n, counter, key, flags)
    blake3_k(cv, pad, counter, blen, fl, 0, 0, pad[..0])
}

// The value of a parent that is not the root: 8 words into cv from the
// two values at pair (16 words).  cv may be the first half of pair.
fn b3_parent_cv(cv: [u32], pair: [u32], key: [u32], flags: i64, h: [u32]) {
    for i in 0..8 {
        mut h[i] = key[i]
    }
    blake3_k(h, pair, 0, 64, flags | B3_PARENT, 0, 0, pair[..0])
    for i in 0..8 {
        mut cv[i] = h[i]
    }
}

// Room for the functions of a tree: B3_SC_WORDS words, the counters of
// zero set.
fn b3_room(sc: [u32]) {
    for i in 0..16 {
        mut sc[B3_SC_ZERO + i] = 0
    }
}

// The values of the chunks of the n bytes at p (more than none), the
// first of them chunk number c0, one after the other in cvs: how many.
// Eight whole chunks at a time go through the vector kernel.
fn b3_chunks(cvs: [u32], p: i64, n: i64, c0: i64, key: [u32], flags: i64, sc: [u32]) (count: i64) {
    mut count = 0
    let at: i64 = 0
    let t: [u32] = sc[B3_SC_T..B3_SC_T + 2048]
    let cvt: [u32] = sc[B3_SC_CVT..B3_SC_CVT + 64]
    let ctr: [u32] = sc[B3_SC_CTR..B3_SC_CTR + 16]
    let pad: [u32] = sc[B3_SC_PAD..B3_SC_PAD + 16]
    while n - at >= 8 * B3_CHUNK {
        for l in 0..8 {
            let c: i64 = c0 + count + l
            mut ctr[l] = c & 4294967295
            mut ctr[8 + l] = (c >> 32) & 4294967295
        }
        blake3_lanes_chunk(t, view([u32], p + at, 2048))
        blake3_k8(cvt, key, t, ctr, 64, flags, B3_CHUNK_START, B3_CHUNK_END)
        blake3_lanes_back(cvs[count * 8..count * 8 + 64], cvt)
        mut count = count + 8
        mut at = at + 8 * B3_CHUNK
    }
    while at < n {
        let k: i64 = n - at
        if k > B3_CHUNK {
            mut k = B3_CHUNK
        }
        b3_chunk_cv(cvs[count * 8..count * 8 + 8], pad, p + at, k, c0 + count, key, flags)
        mut count = count + 1
        mut at = at + k
    }
}

// One level of the tree: the count values in cvs become the values of
// their pairs, in place; a value without a partner goes up as it is.
// When nodes is not empty, pair number i (the two values, 64 bytes) is
// written to nodes at ((2 * i + 1) * span - 1) * 64, its place in an
// outboard.  Gives the new count.
fn b3_level(cvs: [u32], count: i64, key: [u32], flags: i64, sc: [u32], nodes: [u8], span: i64) (r: i64) {
    let pairs: i64 = count / 2
    let t: [u32] = sc[B3_SC_T..B3_SC_T + 128]
    let cvt: [u32] = sc[B3_SC_CVT..B3_SC_CVT + 64]
    let zero: [u32] = sc[B3_SC_ZERO..B3_SC_ZERO + 16]
    let h: [u32] = sc[B3_SC_H..B3_SC_H + 8]
    if nodes.len > 0 {
        let src: [u8] = view([u8], i64(cvs.ptr), pairs * 64)
        for i in 0..pairs {
            let to: i64 = ((2 * i + 1) * span - 1) * 64
            for k in 0..64 {
                mut nodes[to + k] = src[i * 64 + k]
            }
        }
    }
    let i: i64 = 0
    while i + 8 <= pairs {
        blake3_lanes_parent(t, cvs[i * 16..i * 16 + 128])
        blake3_k8(cvt, key, t, zero, 64, flags | B3_PARENT, 0, 0)
        blake3_lanes_back(cvs[i * 8..i * 8 + 64], cvt)
        mut i = i + 8
    }
    while i < pairs {
        b3_parent_cv(cvs[i * 8..i * 8 + 8], cvs[i * 16..i * 16 + 16], key, flags, h)
        mut i = i + 1
    }
    mut r = pairs
    if count % 2 == 1 {
        for k in 0..8 {
            mut cvs[pairs * 8 + k] = cvs[(count - 1) * 8 + k]
        }
        mut r = pairs + 1
    }
}

// The value (8 words into cv) of a group that is not the root: the n
// bytes at p (1 to B3_GROUP) whose first chunk is number c0.
fn b3_group_cv(cv: [u32], p: i64, n: i64, c0: i64, key: [u32], flags: i64, sc: [u32]) {
    let cvs: [u32] = sc[B3_SC_CVS..B3_SC_CVS + 512]
    let count: i64 = b3_chunks(cvs, p, n, c0, key, flags, sc)
    while count > 1 {
        mut count = b3_level(cvs, count, key, flags, sc, view([u8], 0, 0), 1)
    }
    for i in 0..8 {
        mut cv[i] = cvs[i]
    }
}

// The hash (out.len bytes) of an input of at most one group: the n bytes
// at p.
fn b3_group_root(out: [u8], p: i64, n: i64, key: [u32], flags: i64, sc: [u32]) {
    let cvs: [u32] = sc[B3_SC_CVS..B3_SC_CVS + 512]
    let pad: [u32] = sc[B3_SC_PAD..B3_SC_PAD + 16]
    let wide: [u32] = sc[B3_SC_WIDE..B3_SC_WIDE + 16]
    let h: [u32] = sc[B3_SC_H..B3_SC_H + 8]
    if n <= B3_CHUNK {
        let (blen, fl) = b3_chunk_open(cvs[..8], pad, p, n, 0, key, flags)
        b3_root_out(out, cvs[..8], pad, blen, fl, h, wide)
        return
    }
    let count: i64 = b3_chunks(cvs, p, n, 0, key, flags, sc)
    while count > 2 {
        mut count = b3_level(cvs, count, key, flags, sc, view([u8], 0, 0), 1)
    }
    b3_root_out(out, key, cvs[..16], 64, flags | B3_PARENT, h, wide)
}

// === The tree of a large input ===

// The number of groups of n bytes: at least 1.
fn blake3_groups(n: i64) (g: i64) {
    mut g = (n + B3_GROUP - 1) / B3_GROUP
    if g < 1 {
        mut g = 1
    }
}

// The bytes of the outboard of n bytes: one node of 64 bytes less than
// it has groups.
fn blake3_outboard_size(n: i64) (r: i64) {
    mut r = (blake3_groups(n) - 1) * 64
}

// The values of the groups of the n bytes at p (more than one group),
// 8 words each, into leaves, on every processor.
fn blake3_leaves(leaves: [u32], p: i64, n: i64, key: [u32], flags: i64) {
    let g: i64 = blake3_groups(n)
    let part = |start: i64, end: i64, ctx: i64| {
        let sc: [u32] = make([u32], B3_SC_WORDS)
        for i in start..end {
            let k: i64 = n - i * B3_GROUP
            if k > B3_GROUP {
                mut k = B3_GROUP
            }
            b3_group_cv(leaves[i * 8..i * 8 + 8], p + i * B3_GROUP, k, i * B3_GROUP_CHUNKS, key, flags, sc)
        }
        free(sc)
    }
    if g < 8 {
        part(0, g, 0)
    } else {
        par_for(g, part, 0)
    }
}

// The hash (32 bytes into id, or as many as it has) from the values of
// the g groups (more than one) in leaves, which are used up, and the
// outboard when it is not empty: the node that joins the groups before
// group s with those from it on is at (s - 1) * 64.
fn blake3_tree_root(id: [u8], outboard: [u8], leaves: [u32], g: i64, key: [u32], flags: i64) {
    let sc: [u32] = make([u32], B3_SC_WORDS)
    b3_room(sc)
    let count: i64 = g
    let span: i64 = 1
    while count > 2 {
        mut count = b3_level(leaves, count, key, flags, sc, outboard, span)
        mut span = span * 2
    }
    if outboard.len > 0 {
        let src: [u8] = view([u8], i64(leaves.ptr), 64)
        for k in 0..64 {
            mut outboard[(span - 1) * 64 + k] = src[k]
        }
    }
    b3_root_out(id, key, leaves[..16], 64, flags | B3_PARENT, sc[B3_SC_H..B3_SC_H + 8], sc[B3_SC_WIDE..B3_SC_WIDE + 16])
    free(sc)
}

// The hash of the n bytes at p into id (32 bytes, or as many as it has),
// and the outboard: blake3_outboard_size(n) bytes, or an empty slice for
// none.  Large inputs are hashed on every processor.
fn blake3_tree(id: [u8], outboard: [u8], p: i64, n: i64, key: [u32], flags: i64) {
    let g: i64 = blake3_groups(n)
    if g == 1 {
        let sc: [u32] = view([u32], __alloca(B3_SC_WORDS * 4), B3_SC_WORDS)
        b3_room(sc)
        b3_group_root(id, p, n, key, flags, sc)
        return
    }
    let leaves: [u32] = make([u32], g * 8)
    blake3_leaves(leaves, p, n, key, flags)
    blake3_tree_root(id, outboard, leaves, g, key, flags)
    free(leaves)
}

// The hash of the n bytes at p under a key and flags: out.len bytes.
fn b3_hash(out: [u8], p: i64, n: i64, key: [u32], flags: i64) {
    blake3_tree(out, view([u8], 0, 0), p, n, key, flags)
}

// The largest power of two below n (n from 2).
fn b3_split(n: i64) (r: i64) {
    mut r = 1
    while r * 2 < n {
        mut r = r * 2
    }
}

fn b3_proof_walk(to: [u8], at: i64, outboard: [u8], lo: i64, hi: i64, ga: i64, gb: i64) (n: i64) {
    mut n = at
    if hi - lo < 2 || gb <= lo || ga >= hi {
        return
    }
    let s: i64 = lo + b3_split(hi - lo)
    if to.len > 0 {
        for k in 0..64 {
            mut to[n + k] = outboard[(s - 1) * 64 + k]
        }
    }
    mut n = b3_proof_walk(to, n + 64, outboard, lo, s, ga, gb)
    mut n = b3_proof_walk(to, n, outboard, s, hi, ga, gb)
}

// The nodes of an outboard that prove the groups ga..gb of an input of g
// groups: every node on the way from the root to one of them, a node
// before the nodes of its two halves, the left half first.  They go into
// to; the result is their bytes.  With an empty to they are only counted.
fn blake3_proof(to: [u8], outboard: [u8], g: i64, ga: i64, gb: i64) (n: i64) {
    mut n = b3_proof_walk(to, 0, outboard, 0, g, ga, gb)
}

// What a check of a range is at.
struct B3Check {
    nodes: [u8],        // the proof
    at: i64,            // the bytes of it that are read
    data: i64,          // the bytes of the groups ga..gb
    len: i64,           // the bytes of the whole input
    ga: i64,
    gb: i64,
    key: [u32],
    flags: i64,
    sc: [u32],
    ok: bool
}

fn b3_same(a: [u32], b: [u32]) (r: bool) {
    let d: i64 = 0
    for i in 0..8 {
        mut d = d | (a[i] ^ b[i])
    }
    mut r = d == 0
}

// The groups lo..hi must have the value want (8 words); root says that
// they are the whole input.
fn b3_check_walk(c: *B3Check, lo: i64, hi: i64, want: [u32], root: bool) {
    if !c.ok || c.gb <= lo || c.ga >= hi {
        return
    }
    let h: [u32] = c.sc[B3_SC_H..B3_SC_H + 8]
    if hi - lo == 1 {
        // a group: its bytes
        let k: i64 = c.len - lo * B3_GROUP
        if k > B3_GROUP {
            mut k = B3_GROUP
        }
        let cv: [u32] = c.sc[B3_SC_CVT..B3_SC_CVT + 8]
        b3_group_cv(cv, c.data + (lo - c.ga) * B3_GROUP, k, lo * B3_GROUP_CHUNKS, c.key, c.flags, c.sc)
        if !b3_same(cv, want) {
            mut c.ok = false
        }
        return
    }
    if c.at + 64 > c.nodes.len {
        mut c.ok = false
        return
    }
    // the node: the values of the two halves (the bytes are copied, for
    // the proof may lie at any address)
    let node: [u32] = make([u32], 16)
    let nb: [u8] = view([u8], i64(node.ptr), 64)
    for k in 0..64 {
        mut nb[k] = c.nodes[c.at + k]
    }
    mut c.at = c.at + 64
    for i in 0..8 {
        mut h[i] = c.key[i]
    }
    let f: i64 = c.flags | B3_PARENT
    if root {
        mut f = f | B3_ROOT
    }
    blake3_k(h, node, 0, 64, f, 0, 0, node[..0])
    if !b3_same(h, want) {
        mut c.ok = false
    }
    let s: i64 = lo + b3_split(hi - lo)
    b3_check_walk(c, lo, s, node[..8], false)
    b3_check_walk(c, s, hi, node[8..], false)
    free(node)
}

// true when the bytes at data are the groups ga..gb (gb above ga) of the
// input of len bytes whose hash is id (32 bytes), by the nodes that
// blake3_proof gave for them.  Nothing but the id is trusted.  An input
// of one group has no nodes: its bytes are hashed.
fn blake3_range_ok(id: [u8], len: i64, ga: i64, gb: i64, nodes: [u8], data: i64, key: [u32], flags: i64) (ok: bool) {
    mut ok = false
    let g: i64 = blake3_groups(len)
    if id.len != 32 || ga < 0 || gb <= ga || gb > g {
        return
    }
    let sc: [u32] = make([u32], B3_SC_WORDS)
    b3_room(sc)
    let want: [u32] = make([u32], 8)
    for i in 0..8 {
        mut want[i] = id[i * 4] | (id[i * 4 + 1] << 8) | (id[i * 4 + 2] << 16) | (id[i * 4 + 3] << 24)
    }
    if g == 1 {
        let got: [u8] = make([u8], 32)
        b3_group_root(got, data, len, key, flags, sc)
        let d: i64 = 0
        for i in 0..32 {
            mut d = d | (got[i] ^ id[i])
        }
        mut ok = d == 0 && nodes.len == 0
        free(got)
    } else {
        let c = make(B3Check)
        mut c.nodes = nodes
        mut c.data = data
        mut c.len = len
        mut c.ga = ga
        mut c.gb = gb
        mut c.key = key
        mut c.flags = flags
        mut c.sc = sc
        mut c.ok = true
        b3_check_walk(c, 0, g, want, true)
        mut ok = c.ok && c.at == nodes.len
        free(c)
    }
    free(want)
    free(sc)
}

// === Bytes that come in pieces, with the outboard ===

// The tree of an input that comes in pieces: the value of every group as
// soon as it is whole.
struct Blake3Stream {
    key: [u32],         // 8 words, its own
    flags: i64,
    leaves: [u32],      // the values of the groups so far, 8 words each
    groups: i64,        // how many
    buf: [u8],          // the group being filled
    have: i64,          // the bytes in it
    total: i64,         // the bytes so far
    sc: [u32]
}

fn blake3_stream_new(key: [u32], flags: i64) (s: *Blake3Stream) {
    mut s = make(Blake3Stream)
    mut s.key = make([u32], 8)
    for i in 0..8 {
        mut s.key[i] = key[i]
    }
    mut s.flags = flags
    mut s.leaves = make([u32], 64)
    mut s.buf = make([u8], B3_GROUP)
    mut s.sc = make([u32], B3_SC_WORDS)
    b3_room(s.sc)
}

// The value of the group at p (n bytes) is the next leaf.
fn b3_stream_leaf(s: *Blake3Stream, p: i64, n: i64) {
    if (s.groups + 1) * 8 > s.leaves.len {
        let more: [u32] = make([u32], s.leaves.len * 2)
        for i in 0..s.groups * 8 {
            mut more[i] = s.leaves[i]
        }
        free(s.leaves)
        mut s.leaves = more
    }
    b3_group_cv(s.leaves[s.groups * 8..s.groups * 8 + 8], p, n, s.groups * B3_GROUP_CHUNKS, s.key, s.flags, s.sc)
    mut s.groups = s.groups + 1
}

// The n bytes at p, after those that came before.
fn blake3_stream_add(s: *Blake3Stream, p: i64, n: i64) {
    let at: i64 = 0
    mut s.total = s.total + n
    while at < n {
        // a group is hashed only when more bytes come behind it: the last
        // one may be the root
        if s.have == B3_GROUP {
            b3_stream_leaf(s, i64(s.buf.ptr), B3_GROUP)
            mut s.have = 0
        }
        if s.have == 0 && n - at > B3_GROUP {
            // whole groups from where they are
            b3_stream_leaf(s, p + at, B3_GROUP)
            mut at = at + B3_GROUP
        } else {
            let k: i64 = n - at
            if k > B3_GROUP - s.have {
                mut k = B3_GROUP - s.have
            }
            let src: [u8] = view([u8], p + at, k)
            for i in 0..k {
                mut s.buf[s.have + i] = src[i]
            }
            mut s.have = s.have + k
            mut at = at + k
        }
    }
}

// The bytes of the outboard of what came (blake3_stream_end needs room
// for them).
fn blake3_stream_outboard(s: *Blake3Stream) (r: i64) {
    mut r = blake3_outboard_size(s.total)
}

// The end of the input: its hash into id (32 bytes, or as many as it
// has) and its outboard (blake3_stream_outboard(s) bytes, or an empty
// slice for none).  The stream is given back.
fn blake3_stream_end(s: *Blake3Stream, id: [u8], outboard: [u8]) {
    if s.groups == 0 {
        b3_group_root(id, i64(s.buf.ptr), s.have, s.key, s.flags, s.sc)
    } else {
        b3_stream_leaf(s, i64(s.buf.ptr), s.have)
        blake3_tree_root(id, outboard, s.leaves, s.groups, s.key, s.flags)
    }
    blake3_stream_free(s)
}

// Gives a stream back without its end.
fn blake3_stream_free(s: *Blake3Stream) {
    free(s.key)
    free(s.leaves)
    free(s.buf)
    free(s.sc)
    free(s)
}

// === A state of fixed size ===

// A state at st with the 8 words of key and the flags of a mode.
fn b3_init(st: i64, key: [u32], flags: i64) {
    let k: [u32] = view([u32], st, 16)
    for i in 0..8 {
        mut k[i] = key[i]
        mut k[8 + i] = key[i]
    }
    __mem_store(st + B3_ST_HAVE, 0)
    __mem_store(st + B3_ST_BLOCKS, 0)
    __mem_store(st + B3_ST_CHUNKS, 0)
    __mem_store(st + B3_ST_FLAGS, flags)
    __mem_store(st + B3_ST_DEPTH, 0)
}

// A state for plain hashing.
fn blake3_init(st: i64) (r: i64) {
    let key: [u32] = view([u32], __alloca(32), 8)
    let flags: i64 = blake3_mode_plain(key)
    b3_init(st, key, flags)
    mut r = 0
}

// A state for hashing with the key of 32 bytes: 0, or -1 for a key of
// another length.
fn blake3_init_keyed(st: i64, key: [u8]) (r: i64) {
    mut r = -1
    if key.len != 32 {
        return
    }
    let k: [u32] = view([u32], __alloca(32), 8)
    let flags: i64 = blake3_mode_keyed(k, key)
    b3_init(st, k, flags)
    mut r = 0
}

// A state that derives a key for the context from the material it is
// given.
fn blake3_init_derive(st: i64, context: [u8]) (r: i64) {
    let k: [u32] = view([u32], __alloca(32), 8)
    let flags: i64 = blake3_mode_derive(k, context)
    b3_init(st, k, flags)
    mut r = 0
}

// The value cv of a whole chunk goes on the stack: with every pair of
// subtrees of the same size that it completes, the two become their
// parent.
fn b3_push(st: i64, cv: [u32]) {
    let key: [u32] = view([u32], st, 8)
    let flags: i64 = __mem_load(st + B3_ST_FLAGS)
    let depth: i64 = __mem_load(st + B3_ST_DEPTH)
    let total: i64 = __mem_load(st + B3_ST_CHUNKS) + 1
    let room: [u32] = view([u32], st + B3_ST_ROOM, 16)
    let h: [u32] = view([u32], __alloca(32), 8)
    let top: [u32] = view([u32], st + B3_ST_STACK + depth * 32, 8)
    for i in 0..8 {
        mut top[i] = cv[i]
    }
    while total % 2 == 0 {
        // the two on top are a pair
        mut depth = depth - 1
        let pair: [u32] = view([u32], st + B3_ST_STACK + depth * 32, 16)
        for i in 0..16 {
            mut room[i] = pair[i]
        }
        b3_parent_cv(pair[..8], room, key, flags, h)
        mut total = total / 2
    }
    __mem_store(st + B3_ST_DEPTH, depth + 1)
    __mem_store(st + B3_ST_CHUNKS, __mem_load(st + B3_ST_CHUNKS) + 1)
}

// The n bytes at p, after those that came before.
fn blake3_add(st: i64, p: i64, n: i64) (r: i64) {
    let key: [u32] = view([u32], st, 8)
    let cv: [u32] = view([u32], st + B3_ST_CV, 8)
    let block: [u8] = view([u8], st + B3_ST_BLOCK, 64)
    let flags: i64 = __mem_load(st + B3_ST_FLAGS)
    let have: i64 = __mem_load(st + B3_ST_HAVE)
    let blocks: i64 = __mem_load(st + B3_ST_BLOCKS)
    let none: [u32] = view([u32], st, 0)
    let sc: [u32] = none
    let at: i64 = 0
    mut r = 0
    while at < n {
        // more bytes come, so what is whole is not the end
        if have == 64 {
            let f: i64 = flags
            if blocks == 0 {
                mut f = f | B3_CHUNK_START
            }
            if blocks == 15 {
                // the chunk is whole: its value goes on the stack
                blake3_k(cv, view([u32], st + B3_ST_BLOCK, 16), __mem_load(st + B3_ST_CHUNKS), 64, f | B3_CHUNK_END, 0, 0, none)
                b3_push(st, cv)
                for i in 0..8 {
                    mut cv[i] = key[i]
                }
                mut blocks = 0
            } else {
                blake3_k(cv, view([u32], st + B3_ST_BLOCK, 16), __mem_load(st + B3_ST_CHUNKS), 64, f, 0, 0, none)
                mut blocks = blocks + 1
            }
            mut have = 0
        }
        if have == 0 && blocks == 0 && n - at > 8 * B3_CHUNK {
            // 8 whole chunks from where they are
            if sc.len == 0 {
                mut sc = view([u32], __alloca(B3_SC_WORDS * 4), B3_SC_WORDS)
                b3_room(sc)
            }
            let cvs: [u32] = sc[B3_SC_CVS..B3_SC_CVS + 64]
            let c: i64 = b3_chunks(cvs, p + at, 8 * B3_CHUNK, __mem_load(st + B3_ST_CHUNKS), key, flags, sc)
            for l in 0..8 {
                b3_push(st, cvs[l * 8..l * 8 + 8])
            }
            mut at = at + 8 * B3_CHUNK
        } else if have == 0 && blocks < 15 && n - at > 64 {
            // whole blocks from where they are, but not the last block
            // of the chunk, nor the last bytes
            let nb: i64 = (n - at - 1) / 64
            if nb > 15 - blocks {
                mut nb = 15 - blocks
            }
            let first: i64 = 0
            if blocks == 0 {
                mut first = B3_CHUNK_START
            }
            blake3_k(cv, view([u32], p + at, nb * 16), __mem_load(st + B3_ST_CHUNKS), 64, flags, first, 0, none)
            mut blocks = blocks + nb
            mut at = at + nb * 64
        } else {
            let k: i64 = n - at
            if k > 64 - have {
                mut k = 64 - have
            }
            let src: [u8] = view([u8], p + at, k)
            for i in 0..k {
                mut block[have + i] = src[i]
            }
            mut have = have + k
            mut at = at + k
        }
    }
    __mem_store(st + B3_ST_HAVE, have)
    __mem_store(st + B3_ST_BLOCKS, blocks)
}

// out.len bytes of the hash of what the state was given.  The state
// stays as it is: more bytes may follow, and another end.
fn blake3_end(st: i64, out: [u8]) (r: i64) {
    let key: [u32] = view([u32], st, 8)
    let flags: i64 = __mem_load(st + B3_ST_FLAGS)
    let have: i64 = __mem_load(st + B3_ST_HAVE)
    let blocks: i64 = __mem_load(st + B3_ST_BLOCKS)
    let depth: i64 = __mem_load(st + B3_ST_DEPTH)
    let room: [u32] = view([u32], __alloca(256), 64)
    let cv: [u32] = room[..8]
    let pad: [u32] = room[8..24]
    let wide: [u32] = room[24..40]
    let h: [u32] = room[40..48]
    let pair: [u32] = room[48..64]
    // the last block of the last chunk, filled with zeros
    let now: [u32] = view([u32], st + B3_ST_CV, 8)
    for i in 0..8 {
        mut cv[i] = now[i]
    }
    for i in 0..16 {
        mut pad[i] = 0
    }
    let pb: [u8] = view([u8], i64(pad.ptr), 64)
    let block: [u8] = view([u8], st + B3_ST_BLOCK, 64)
    for i in 0..have {
        mut pb[i] = block[i]
    }
    let f: i64 = flags | B3_CHUNK_END
    if blocks == 0 {
        mut f = f | B3_CHUNK_START
    }
    mut r = 0
    if depth == 0 {
        b3_root_out(out, cv, pad, have, f, h, wide)
        return
    }
    blake3_k(cv, pad, __mem_load(st + B3_ST_CHUNKS), have, f, 0, 0, pad[..0])
    // up the stack: each value on it with what is right of it
    while depth > 0 {
        mut depth = depth - 1
        let left: [u32] = view([u32], st + B3_ST_STACK + depth * 32, 8)
        for i in 0..8 {
            mut pair[i] = left[i]
            mut pair[8 + i] = cv[i]
        }
        if depth > 0 {
            b3_parent_cv(cv, pair, key, flags, h)
        }
    }
    b3_root_out(out, key, pair, 64, flags | B3_PARENT, h, wide)
}

// === A whole message ===

// out.len bytes of BLAKE3 of msg.
fn blake3(out: [u8], msg: [u8]) (r: i64) {
    let key: [u32] = view([u32], __alloca(32), 8)
    let flags: i64 = blake3_mode_plain(key)
    b3_hash(out, i64(msg.ptr), msg.len, key, flags)
    mut r = 0
}

// out.len bytes of BLAKE3 of msg with the key of 32 bytes: 0, or -1 for
// a key of another length.
fn blake3_keyed(out: [u8], key: [u8], msg: [u8]) (r: i64) {
    mut r = -1
    if key.len != 32 {
        return
    }
    let k: [u32] = view([u32], __alloca(32), 8)
    let flags: i64 = blake3_mode_keyed(k, key)
    b3_hash(out, i64(msg.ptr), msg.len, k, flags)
    mut r = 0
}

// out.len bytes of key for the context (a text that names the use, the
// same for everybody) from the material.
fn blake3_derive_key(out: [u8], context: string, material: [u8]) (r: i64) {
    let k: [u32] = view([u32], __alloca(32), 8)
    let flags: i64 = blake3_mode_derive(k, view([u8], context, __str_len(context)))
    b3_hash(out, i64(material.ptr), material.len, k, flags)
    mut r = 0
}
