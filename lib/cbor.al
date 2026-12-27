// lib/cbor.al: CBOR (RFC 8949), read where it is and written into
// buffers (lib/buf.al), for WebAuthn (lib/passkey.al: attestation objects
// and COSE keys) and anything else that speaks it.
//
// Reading.  cbor_at(s, at) reads the item at the place at of s: its
// major type, its value, where its content starts and where the whole
// item ends, after everything in it has been read and checked.  Nothing
// is copied: a string is a view into s (cbor_bytes).  An item that is
// not right, or one that is not there, has the major type -1.
//
//   import "lib/cbor.al"
//
//   let top: Cbor = cbor_at(s, 0)
//   if top.major == CBOR_MAP && top.end == s.len {
//       let fmt: Cbor = cbor_get_text(s, top, "fmt")
//       if fmt.major == CBOR_TEXT {
//           let name: [u8] = cbor_bytes(s, fmt)
//       }
//       let alg: Cbor = cbor_get_int(s, top, 3)
//       if cbor_is_int(alg) {
//           println(alg.value)
//       }
//       for i in 0..top.value {
//           let k: Cbor = cbor_key(s, top, i)      // the key of pair i
//           let v: Cbor = cbor_at(s, k.end)        // and its value
//       }
//   }
//
// The value of an item: an integer (a negative one too: -1 - its
// argument), the bytes of a string, the items of an array, the pairs of
// a map, the number of a tag (its item starts at start), a simple value
// (false 20, true 21, null 22, undefined 23) or the bits of a float.
//
// What is refused: an item that goes beyond s, an argument of 2^63 or
// more (an i64 holds no such integer, and no string is that long),
// indefinite lengths (31: CTAP2 and COSE never use them), the reserved
// additional information 28 to 30, simple values below 32 in a byte of
// their own (RFC 8949, 3.3), and items nested deeper than 32.  An
// argument in more bytes than it needs is taken (RFC 8949 allows it).
// cbor_get_int and cbor_get_text find a key only when the map has it
// once: a key twice is no key (a map with a key twice is not valid CBOR,
// and two readers may take different values of it).
//
// Writing.  cbor_put_int(b, v), cbor_put_bytes(b, s), cbor_put_text(b, t),
// cbor_put_array(b, n) and cbor_put_map(b, n) (then the n items or the n
// pairs), cbor_put_simple(b, v) (cbor_put_bool, cbor_put_null): each in
// the shortest form, as CTAP2 wants it.  The keys of a map are written in
// the order they come.
//
// Import it as import "lib/cbor.al" (it imports lib/buf.al).

import "lib/buf.al"

// The major types.
const CBOR_UINT = 0
const CBOR_NEG = 1
const CBOR_BYTES = 2
const CBOR_TEXT = 3
const CBOR_ARRAY = 4
const CBOR_MAP = 5
const CBOR_TAG = 6
const CBOR_SIMPLE = 7

// The simple values.
const CBOR_FALSE = 20
const CBOR_TRUE = 21
const CBOR_NULL = 22

// How deep items may nest.
const CBOR_DEPTH = 32

// An item of CBOR in the bytes s.
struct Cbor {
    major: i64,     // CBOR_UINT ... CBOR_SIMPLE; -1 for no item
    value: i64,     // see above
    float: bool,    // a float (CBOR_SIMPLE): value is its bits
    at: i64,        // where the item starts in s
    start: i64,     // where its content starts: the bytes of a string,
                    // the first item of an array or a map, the item of a
                    // tag; behind the head for the others
    end: i64        // where it ends, behind everything in it
}

// === Reading ===

// The head of the item at at: its major type, its value and where its
// content starts (end is start, or behind the bytes of a string); major
// is -1 when the head is not right.
fn cbor_head(s: [u8], at: i64) (it: Cbor) {
    mut it.major = -1
    if at < 0 || at >= s.len { return }
    let b: i64 = s[at]
    let major: i64 = b >> 5
    let info: i64 = b & 31
    let arg: i64 = info
    let p: i64 = at + 1
    if info >= 28 { return }
    if info >= 24 {
        let n: i64 = 1 << (info - 24)
        if p + n > s.len { return }
        // eight bytes whose first is 128 or more: 2^63 or more
        if n == 8 && s[p] >= 128 { return }
        mut arg = 0
        for i in 0..n {
            mut arg = (arg << 8) | s[p + i]
        }
        mut p = p + n
        // a simple value in a byte of its own is 32 or more
        if major == CBOR_SIMPLE && info == 24 && arg < 32 { return }
    }
    if (major == CBOR_BYTES || major == CBOR_TEXT) && arg > s.len - p { return }
    mut it.value = arg
    if major == CBOR_NEG { mut it.value = -1 - arg }
    mut it.float = major == CBOR_SIMPLE && info >= 25
    mut it.at = at
    mut it.start = p
    mut it.end = p
    if major == CBOR_BYTES || major == CBOR_TEXT { mut it.end = p + arg }
    mut it.major = major
}

// Where the item at at ends, behind everything in it; -1 when it is not
// right or nests deeper than depth.
fn cbor_skip(s: [u8], at: i64, depth: i64) (end: i64) {
    mut end = -1
    if depth <= 0 { return }
    let it: Cbor = cbor_head(s, at)
    if it.major < 0 { return }
    let p: i64 = it.end
    if it.major == CBOR_ARRAY || it.major == CBOR_MAP {
        // at least a byte for each item: a count longer than what is left
        // is wrong at once, and the loop below stays short
        let items: i64 = it.value
        if it.major == CBOR_MAP {
            if items > (s.len - p) / 2 { return }
            mut items = items * 2
        }
        if items > s.len - p { return }
        let i: i64 = 0
        while i < items && p >= 0 {
            mut p = cbor_skip(s, p, depth - 1)
            mut i = i + 1
        }
    } else if it.major == CBOR_TAG {
        mut p = cbor_skip(s, p, depth - 1)
    }
    mut end = p
}

// The item at at of s, with all that is in it checked; its major is -1
// when it is not right (see above).
fn cbor_at(s: [u8], at: i64) (it: Cbor) {
    mut it = cbor_head(s, at)
    if it.major < 0 { return }
    let end: i64 = cbor_skip(s, at, CBOR_DEPTH)
    mut it.end = end
    if end < 0 { mut it.major = -1 }
}

// true for an integer, of either sign.
fn cbor_is_int(it: Cbor) (yes: bool) {
    mut yes = it.major == CBOR_UINT || it.major == CBOR_NEG
}

// The bytes of a string (of bytes or of text), as a view into s; empty
// for another item.
fn cbor_bytes(s: [u8], it: Cbor) (r: [u8]) {
    mut r = s[0..0]
    if it.major == CBOR_BYTES || it.major == CBOR_TEXT {
        mut r = s[it.start..it.end]
    }
}

// true when it is a text string of the bytes of w.
fn cbor_is_text(s: [u8], it: Cbor, w: string) (yes: bool) {
    mut yes = false
    if it.major != CBOR_TEXT || it.value != __str_len(w) { return }
    mut yes = true
    for i in 0..it.value {
        if s[it.start + i] != __byte_load(w, i) { mut yes = false }
    }
}

// Item i (from 0) of the array list; major -1 when there is none.  The
// items before it are passed over, so a loop over all of them reads the
// array once for every item: for long arrays go from item to item,
// cbor_at(s, item.end).
fn cbor_item(s: [u8], list: Cbor, i: i64) (it: Cbor) {
    mut it.major = -1
    if list.major != CBOR_ARRAY || i < 0 || i >= list.value { return }
    let p: i64 = list.start
    for k in 0..i {
        mut p = cbor_skip(s, p, CBOR_DEPTH)
    }
    mut it = cbor_at(s, p)
}

// The key of pair i (from 0) of the map m; its value is cbor_at(s,
// key.end).  major -1 when there is none.
fn cbor_key(s: [u8], m: Cbor, i: i64) (it: Cbor) {
    mut it.major = -1
    if m.major != CBOR_MAP || i < 0 || i >= m.value { return }
    let p: i64 = m.start
    for k in 0..2 * i {
        mut p = cbor_skip(s, p, CBOR_DEPTH)
    }
    mut it = cbor_at(s, p)
}

// The value of the key k (an integer) of the map m, when the map has the
// key once; major -1 when not at all or twice.
fn cbor_get_int(s: [u8], m: Cbor, k: i64) (it: Cbor) {
    mut it.major = -1
    if m.major != CBOR_MAP { return }
    let found: i64 = 0
    let got: Cbor = it
    let p: i64 = m.start
    for i in 0..m.value {
        let key: Cbor = cbor_at(s, p)
        let val: Cbor = cbor_at(s, key.end)
        if key.major < 0 || val.major < 0 { return }
        if cbor_is_int(key) && key.value == k {
            mut found = found + 1
            mut got = val
        }
        mut p = val.end
    }
    if found == 1 { mut it = got }
}

// The value of the key k (a text) of the map m, when the map has the key
// once; major -1 when not at all or twice.
fn cbor_get_text(s: [u8], m: Cbor, k: string) (it: Cbor) {
    mut it.major = -1
    if m.major != CBOR_MAP { return }
    let found: i64 = 0
    let got: Cbor = it
    let p: i64 = m.start
    for i in 0..m.value {
        let key: Cbor = cbor_at(s, p)
        let val: Cbor = cbor_at(s, key.end)
        if key.major < 0 || val.major < 0 { return }
        if cbor_is_text(s, key, k) {
            mut found = found + 1
            mut got = val
        }
        mut p = val.end
    }
    if found == 1 { mut it = got }
}

// === Writing ===

// The head of an item of the major type with the argument n (0 or more)
// at the end of b, in the fewest bytes: 1, or 0 without memory.
fn cbor_put_head(b: *Buf, major: i64, n: i64) (r: i64) {
    mut r = buf_room(b, 9)
    if r == 0 { return }
    let m: i64 = major << 5
    if n < 24 {
        buf_byte(b, m | n)
    } else if n < 256 {
        buf_byte(b, m | 24)
        buf_byte(b, n)
    } else if n < 65536 {
        buf_byte(b, m | 25)
        buf_byte(b, n >> 8)
        buf_byte(b, n & 255)
    } else if n < 4294967296 {
        buf_byte(b, m | 26)
        for i in 0..4 {
            buf_byte(b, (n >> (24 - 8 * i)) & 255)
        }
    } else {
        buf_byte(b, m | 27)
        for i in 0..8 {
            buf_byte(b, (n >> (56 - 8 * i)) & 255)
        }
    }
}

// An integer, of either sign.
fn cbor_put_int(b: *Buf, v: i64) (r: i64) {
    if v >= 0 {
        mut r = cbor_put_head(b, CBOR_UINT, v)
    } else {
        mut r = cbor_put_head(b, CBOR_NEG, -1 - v)
    }
}

// A string of bytes.
fn cbor_put_bytes(b: *Buf, s: [u8]) (r: i64) {
    mut r = cbor_put_head(b, CBOR_BYTES, s.len)
    if r == 1 { mut r = buf_room(b, s.len) }
    if r == 1 { buf_add(b, s) }
}

// A text string of the bytes of t (UTF-8).
fn cbor_put_text(b: *Buf, t: string) (r: i64) {
    let n: i64 = __str_len(t)
    mut r = cbor_put_head(b, CBOR_TEXT, n)
    if r == 1 { mut r = buf_room(b, n) }
    if r == 1 { buf_add(b, view([u8], t, n)) }
}

// The head of an array of n items, or of a map of n pairs: the items or
// the pairs follow.
fn cbor_put_array(b: *Buf, n: i64) (r: i64) { mut r = cbor_put_head(b, CBOR_ARRAY, n) }
fn cbor_put_map(b: *Buf, n: i64) (r: i64) { mut r = cbor_put_head(b, CBOR_MAP, n) }

// A tag: its item follows.
fn cbor_put_tag(b: *Buf, n: i64) (r: i64) { mut r = cbor_put_head(b, CBOR_TAG, n) }

// A simple value (0 to 23, or 32 to 255), false, true and null.
fn cbor_put_simple(b: *Buf, v: i64) (r: i64) { mut r = cbor_put_head(b, CBOR_SIMPLE, v) }

fn cbor_put_bool(b: *Buf, v: bool) (r: i64) {
    if v {
        mut r = cbor_put_simple(b, CBOR_TRUE)
    } else {
        mut r = cbor_put_simple(b, CBOR_FALSE)
    }
}

fn cbor_put_null(b: *Buf) (r: i64) { mut r = cbor_put_simple(b, CBOR_NULL) }
