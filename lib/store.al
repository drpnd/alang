// lib/store.al: the store, objects that never change and are named by
// the hash of their bytes, and names that change only by compare-and-swap.
//
// An object is a blob (any bytes: the elements of a slice, a file) or a
// tree (a list of named references to blobs and trees).  Its id is the
// BLAKE3 hash of its bytes, 32 bytes long, so the same bytes are one
// object wherever they are put, and whoever has the id can check the
// bytes.  A reference, Ref<T>, is the id and the length: five numbers,
// which go where numbers go, also over an edge between hosts.
//
//   import "lib/store.al"
//
//   let xs: [f32] = make([f32], 4096)
//   let r: Ref<f32> = store_put(xs)?        // hashed and written once
//   let ys: [f32] = r.view()?               // the object, mapped read-only
//   let part: [f32] = r.range(16, 32)?      // elements 16 to 31 only
//   r.done()                                // gives the maps back
//
//   let w = store_writer()?                 // bytes that come in pieces
//   w.write(bytes)?
//   let f: Ref<u8> = w.finish()?
//
//   let t = tree_new()                      // a tree: names and references
//   t.add("weights", r.obj_as("[f32]"))
//   t.add("notes", f.obj())
//   let dir: Ref<Tree> = t.finish()?
//   let back = tree_read(dir)?
//   let e = back.get("weights")?            // e.obj: the object; e.name
//   let again: Ref<f32> = e.obj.expect("[f32]")?.blob()
//   back.free()
//
//   let old = name_get("runs/last")?        // old.version: 0 when new
//   let ok = name_swap("runs/last", old, tree_obj(dir))?   // false: it moved
//
//   store_pin(r.obj())?                     // kept by the collector
//   let g = store_gc(7, 3600, false)?       // what no name or pin reaches
//
// Ref<T> is a blob of values of the type T: view() gives a [T].  T is a
// number, a bool or a struct of those, as on an edge between hosts; the
// bytes of a string are a Ref<u8>.  A tree is a Ref<Tree>.  The type of
// a blob is not in its bytes: a tree entry and a name may hold a type id
// beside the reference, the hash of a text that spells the type
// (obj_as("[f32]")), and expect("[f32]") refuses an object of another
// type.
//
// The folder.  A machine has one store for its user: ~/.alang/store, or
// the folder that the variable ALANG_STORE of the environment or
// store_open(dir) names.  It holds
//
//   objects/ab/cdef...        a blob: its bytes, a plain file (the name is
//                             the id in hex, its first two digits the folder)
//   objects/ab/cdef....tree   a tree: its bytes (below)
//   objects/ab/cdef....link   a linked object: where its bytes are, in a
//                             file outside the store (store_link)
//   objects/ab/cdef....part   a blob that is being fetched, with
//   objects/ab/cdef....have   one byte for each of its groups that is there
//   outboard/ab/cdef...       the hash tree of a blob of more than 64 KiB:
//                             the node that joins the groups before group s
//                             with those from it on at (s - 1) * 64
//                             (lib/blake3.al), by which a part of the blob
//                             is checked against its id
//   names/NAME/VERSION        the versions of a name (below)
//   pins/ID.blob, ID.tree     the pins
//   memo/ab/cdef...           the memo table: a record for each call that
//                             was done (below)
//   tmp/                      files that are being written
//
// Every program of the user reads and writes this folder, so they share
// objects without a request.  A file gets its place by a rename, so no
// reader sees half an object.
//
// A tree.  The bytes of a tree are the 8 bytes "alangtr" and 1, the
// number of its entries (8 bytes; every number little-endian), then for
// each entry: the kind (1 byte: 0 blob, 1 tree), flags (1 byte; bit 0: the
// entry is a part of this list, see below), the length of its name (2
// bytes), 4 bytes of 0, the length of the object (8 bytes: the bytes of a
// blob, the entries of a tree), the type id (32 bytes, all 0 for none),
// the id (32 bytes) and the name.  The id of a tree is the BLAKE3 key
// derivation of these bytes for the context "alang store 2026-12 tree",
// so no blob has the id of a tree.  A list of more than 4096 entries is
// stored as a tree whose entries are its parts, trees of up to 4096
// entries each (parts of parts for more than 4096 * 4096): at(i) and
// get(name) read through them, and a list that grows at its end shares
// every part but the last ones.
//
// A name.  names/NAME holds one file for each version of the name, 1, 2,
// 3 ...; the highest is what the name holds, the others are its history.
// A swap makes version N + 1 as a file of its own first and gives it its
// name by a link, which the file system does for one writer only and in
// one step: name_swap is true for that one.  A version is
// a text of lines: "alang-name 1", "id HEX", "kind blob" (tree, none),
// "len N", "type HEX" (or "-"), "time NANOSECONDS", "by USER", "end".  A
// version without its last line is one that is being written, or was
// never finished; it is passed over.  In NAME, "/" is written "%2F" and
// every byte but letters, digits, ".", "_" and "-" as "%XX".  A name that
// begins with "net:" is not in this folder: it is one of the overlay
// network of the daemon of this machine, kept by the control plane of
// that network ("Names of a network" below).
//
// The memo table.  A call is a piece of code and the value it got; its id
// is the hash of the two (memo_key).  memo/ holds a record for each call
// that was done, a text of lines like a version of a name: "alang-memo 1",
// "result HEX" and "len N" (the blob of what the call gave), "data HEX"
// (the bytes of that blob themselves when they are at most 1024: then the
// blob is not in objects/), "ref HEX KIND N" for each object that the
// result names, "code TEXT" (the program and the node), "by WHO", "time
// NANOSECONDS" (when), "took NANOSECONDS" (how long), "used NANOSECONDS"
// (when a call last took it, to the day) and "end".  memo_get gives the
// record of a call whose result, and the objects that it names, are in
// this store; one whose objects are gone is no record.  A graph keeps and reads them for its nodes that say memo
// (lib/graph_store.al).  memo_text and memo_take carry a record from one
// store to another, as its text.
//
// The collector, store_gc, keeps what a name holds or held in the last
// keep_days days, what is pinned and what the memo records of calls that
// were used in those days name, with everything those trees reach, and
// takes away the other objects that are older than the grace time, which
// protects what was just put and has no name yet, and the memo records
// that nobody used in those days.  Linked objects take no room and stay
// while their file is as it was.
//
// A linked object is a range of a file outside the store: store_link
// hashes the range and writes down the path, the range and the size and
// the time of the file.  view() maps that file.  When the file has
// changed, the object is not in this store any more.
//
// Other machines.  In a graph over daemons (dfvm/daemon/DAEMON.md, "The
// store") a reference crosses hosts as its five numbers.  view(), range()
// and tree_read of an object that is not in this store ask the daemon
// that runs the program (store_far), which fetches the groups of 64 KiB
// that hold the bytes from the daemon that has them, checks them against
// the id and writes them into this store: the files .part and .have above
// are an object of which some groups are here.  "Objects between
// machines" below has the form in which they travel, the piece.  A
// program that no daemon runs has the objects of its machine only.
//
// Several threads may use the store at once; a program that does so
// calls store_open("") once before it starts them.
//
// The functions that put, read and view objects and trees say repeatable
// after their results: an object never changes, so they give the same
// result for the same arguments whatever file they read, and a node of a
// graph that says memo may call them (SYNTAX.md, "The store in a graph").
// The names, the pins, has() and the collector do not: what they give
// changes.

import "lib/target.al"
import "lib/blake3.al"
import "lib/os.al"
import "lib/str.al"
import "lib/buf.al"
import "lib/set.al"
import "lib/net.al"

const STORE_BLOB = 0
const STORE_TREE = 1
const STORE_NONE = 2        // what a name holds that was taken away

const STORE_TREE_MAX = 4096 // the entries of one tree object
const STORE_PIECE_HEAD = 40  // the bytes of a piece before its nodes
const STORE_PIECE_GROUPS = 64   // the most groups of a piece that is asked
                                // for: 4 MiB
const STORE_ENTRY = 80      // the bytes of an entry before its name
const MEMO_INLINE = 1024    // the most bytes of a result that a memo record
                            // holds itself

// A reference to a blob of values of the type T.
struct Ref<T> {
    h0: u64, h1: u64, h2: u64, h3: u64,     // the id: 32 bytes of BLAKE3
    len: i64                                // the bytes of the blob (of a
                                            // tree: its entries)
}

// An object of any kind, as a name and an entry of a tree hold it.
struct StoreObj {
    h0: u64, h1: u64, h2: u64, h3: u64,     // the id
    len: i64,                               // bytes of a blob, entries of a tree
    kind: i64,                              // STORE_BLOB, STORE_TREE
    t0: u64, t1: u64, t2: u64, t3: u64      // the type id; all 0: none
}

// What a name holds.
struct StoreName {
    obj: StoreObj,      // kind STORE_NONE: nothing
    version: i64,       // 0: the name was never set
    time: i64,          // when it was set, nanoseconds since 1970
    by: string          // who set it (a new string, or 0)
}

// An entry of a tree.
struct TreeEntry {
    name: string,       // the tree's own memory: good until its free
    obj: StoreObj,
    part: bool          // a part of the list (inside the library)
}

// A tree in memory: one that is being made (tree_new) or one that was
// read (tree_read).
struct Tree {
    entries: [TreeEntry],
    n: i64,             // how many of them are used
    total: i64,         // the entries of the whole list
    wide: bool,         // read: the entries are parts of the list
    sub: *Tree,         // read: the part that was read last
    sub_at: i64,        // the place of its first entry in this list
    sub_i: i64          // which entry of this node it is; -1: none
}

// Bytes that become a blob.
struct StoreWriter {
    fd: i64,
    tmp: string,                // the file they go to
    hash: *Blake3Stream,
    len: i64
}

// A file outside the store whose ranges become linked objects.
struct StoreLinker {
    path: string,
    addr: i64,          // where it is mapped
    size: i64,
    time: i64           // when it was last changed, nanoseconds
}

// What the collector did.
struct StoreGc {
    kept: i64,          // objects that stay
    removed: i64,       // objects taken away (with dry: that would be)
    bytes: i64,         // their bytes
    versions: i64,      // old versions of names taken away
    records: i64        // memo records taken away
}

// A record of the memo table: a call that was done.
struct Memo {
    key: StoreObj,      // the call (its id; memo_key)
    result: StoreObj,   // the blob of what the call gave
    data: [u8],         // its bytes when the record holds them itself (a
                        // new slice); no elements: the blob is in the store
    refs: [StoreObj],   // the objects that the result names (a new slice,
                        // or one of no elements)
    code: string,       // the code: the program and the node (a new string)
    by: string,         // who computed it (a new string)
    time: i64,          // when, nanoseconds since 1970
    took: i64,          // how long it took, nanoseconds
    used: i64           // when a call last took it
}

// Where the bytes of an object are on this machine.
struct StoreAt {
    path: string,       // the file (a new string)
    off: i64,           // the first byte of the object in it
    whole: bool         // false: a blob that is being fetched
}

// A file that is mapped, and an object that a program has a view of.
struct StoreMap {
    path: string,       // 0: a free place
    addr: i64,
    size: i64,
    time: i64,          // the time and the number of the file when it was
    ino: i64,           // mapped: another file at the path is another map
    uses: i64,          // the views of it; 0: it waits for the next one
    idle: i64           // when its last view went (a count)
}

struct StoreUse {
    h0: u64, h1: u64, h2: u64, h3: u64,
    map: i64,           // its file among the maps
    uses: i64
}

struct StoreTab {
    maps: [StoreMap],
    nmaps: i64,
    uses: [StoreUse],
    nuses: i64,
    clock: i64          // counts the views that went
}

const STORE_IDLE_MAPS = 8   // files that stay mapped without a view

let g_store_dir: string = 0     // the folder
let g_store_lockw: i64 = 0      // a word: 1 while a thread changes g_store_tab
let g_store_tab: i64 = 0        // the *StoreTab
let g_store_seq: i64 = 0        // the address of a counter for names in tmp/
let g_store_cpu: string = 0     // store_processor, once it is asked for

// === The folder ===

// The store is the folder dir from now on ("": the one of the
// environment, see above), and its folders are there.  Gives the folder.
fn store_open(dir: string) (r: Result<string, string>) {
    let d: string = dir
    if d == 0 || str_len(d) == 0 {
        mut d = os_env("ALANG_STORE")
        if d == 0 || str_len(d) == 0 {
            let home: string = os_env("HOME")
            if home == 0 || str_len(home) == 0 {
                return Err("the store has no folder: neither ALANG_STORE nor HOME is set")
            }
            mut d = format("{home}/.alang/store")
        }
    }
    // a copy that stays, without a "/" at its end
    let n: i64 = str_len(d)
    while n > 1 && str_at(d, n - 1) == '/' {
        mut n = n - 1
    }
    let keep: string = str_part(d, 0, n)
    for sub in ["", "/objects", "/outboard", "/names", "/pins", "/memo", "/tmp"] {
        let p: string = str_cat(keep, sub)
        let e: i64 = os_mkdirs(p)
        // the folder is there when it can be opened
        let fd: i64 = os_open(p)
        if fd < 0 {
            return Err(format("the store cannot make its folder {p} (error {e})"))
        }
        os_close(fd)
        str_free(p)
    }
    if g_store_lockw == 0 {
        let w: i64 = __malloc(64)
        __mem_store(w, 0)
        __mem_store(w + 8, 0)
        mut g_store_seq = w + 8
        mut g_store_tab = i64(make(StoreTab))
        mut g_store_lockw = w
    }
    mut g_store_dir = keep
    mut r = Ok(keep)
}

// The folder of the store; store_open("") at the first use.
fn store_dir() (r: Result<string, string>) {
    if g_store_dir != 0 {
        return Ok(g_store_dir)
    }
    mut r = store_open("")
}

// Only one thread at a time between store_lock and store_unlock.
fn store_lock() {
    let go: bool = true
    while go {
        let w: i64 = g_store_lockw
        while __atomic_swap(w, 1) != 0 {
            while __atomic_load(w) != 0 { }
        }
        if g_store_lockw == w {
            mut go = false
        } else {
            __atomic_store(w, 0)
        }
    }
}

fn store_unlock() {
    __atomic_store(g_store_lockw, 0)
}

// === Ids ===

// The 32 bytes of an id.
fn store_id_bytes(out: [u8], o: StoreObj) {
    for i in 0..8 {
        mut out[i] = u8((o.h0 >> (8 * i)) & 255)
        mut out[8 + i] = u8((o.h1 >> (8 * i)) & 255)
        mut out[16 + i] = u8((o.h2 >> (8 * i)) & 255)
        mut out[24 + i] = u8((o.h3 >> (8 * i)) & 255)
    }
}

// The 8 bytes at p as a number.
fn store_word(p: [u8]) (w: u64) {
    mut w = 0
    for i in 0..8 {
        mut w = w | (u64(p[i]) << (8 * i))
    }
}

// The object with the id of 32 bytes, of a kind and a length, with no
// type.
fn store_obj(id: [u8], kind: i64, len: i64) (o: StoreObj) {
    mut o.h0 = store_word(id[0..8])
    mut o.h1 = store_word(id[8..16])
    mut o.h2 = store_word(id[16..24])
    mut o.h3 = store_word(id[24..32])
    mut o.kind = kind
    mut o.len = len
}

fn store_hex_digit(v: i64) (c: u8) {
    mut c = u8(v + '0')
    if v > 9 {
        mut c = u8(v - 10 + 'a')
    }
}

// The 64 digits of 4 words (a new string).
fn store_hex4(a: u64, b: u64, c: u64, d: u64) (s: string) {
    let out: [u8] = make([u8], 64)
    let w: [u64] = [a, b, c, d]
    for k in 0..4 {
        for i in 0..8 {
            let v: i64 = i64((w[k] >> (8 * i)) & 255)
            mut out[k * 16 + i * 2] = store_hex_digit(v >> 4)
            mut out[k * 16 + i * 2 + 1] = store_hex_digit(v & 15)
        }
    }
    mut s = str_from(out)
    free(out)
    free(w)
}

// The id of an object in hex (a new string of 64 digits).
fn store_hex(o: StoreObj) (s: string) {
    mut s = store_hex4(o.h0, o.h1, o.h2, o.h3)
}

// The value of a hex digit, or -1.
fn store_unhex_digit(c: i64) (v: i64) {
    mut v = -1
    if c >= '0' && c <= '9' {
        mut v = c - '0'
    } else if c >= 'a' && c <= 'f' {
        mut v = c - 'a' + 10
    } else if c >= 'A' && c <= 'F' {
        mut v = c - 'A' + 10
    }
}

// The 32 bytes that 64 hex digits spell, into out: false when the text is
// not such digits.
fn store_unhex(out: [u8], text: [u8]) (ok: bool) {
    mut ok = text.len == 64
    if !ok {
        return
    }
    for i in 0..32 {
        let a: i64 = store_unhex_digit(text[i * 2])
        let b: i64 = store_unhex_digit(text[i * 2 + 1])
        if a < 0 || b < 0 {
            mut ok = false
        } else {
            mut out[i] = u8(a * 16 + b)
        }
    }
}

// The id of a type: the hash of the text that spells it, such as
// "[f32]", "[f32; 262144 x 1536]" or "struct{id:i64,price:f64}".  The
// words go into the type of o.
fn store_type(o: StoreObj, text: string) (r: StoreObj) {
    let id: [u8] = make([u8], 32)
    blake3_derive_key(id, "alang store 2026-12 type", str_bytes(text))
    mut r = o
    mut r.t0 = store_word(id[0..8])
    mut r.t1 = store_word(id[8..16])
    mut r.t2 = store_word(id[16..24])
    mut r.t3 = store_word(id[24..32])
    free(id)
}

// true when o has a type id.
fn store_typed(o: StoreObj) (r: bool) {
    mut r = (o.t0 | o.t1 | o.t2 | o.t3) != 0
}

// true when a and b are the same object (the id and the kind).
fn store_same(a: StoreObj, b: StoreObj) (r: bool) {
    mut r = a.h0 == b.h0 && a.h1 == b.h1 && a.h2 == b.h2 && a.h3 == b.h3 && a.kind == b.kind
}

// The key and the flags of BLAKE3 for the ids of a kind: plain for a
// blob, a key derivation of its own for a tree.
fn store_mode(key: [u32], kind: i64) (flags: i64) {
    if kind == STORE_TREE {
        mut flags = blake3_mode_derive(key, str_bytes("alang store 2026-12 tree"))
    } else {
        mut flags = blake3_mode_plain(key)
    }
}

// === Files of the folder ===

// The path of the file of an object under the folder top ("objects",
// "outboard"), with a suffix (a new string).
fn store_path(dir: string, top: string, o: StoreObj, suffix: string) (p: string) {
    let hex: string = store_hex(o)
    let a: string = str_part(hex, 0, 2)
    let b: string = str_part(hex, 2, 64)
    mut p = format("{dir}/{top}/{a}/{b}{suffix}")
    str_free(hex)
    str_free(a)
    str_free(b)
}

// The folder of the path of an object is there.
fn store_path_dir(p: string) {
    let n: i64 = str_len(p)
    while n > 0 && str_at(p, n - 1) != '/' {
        mut n = n - 1
    }
    if n > 1 {
        let d: string = str_part(p, 0, n - 1)
        os_mkdir(d)
        str_free(d)
    }
}

// The suffix of the file of an object of a kind.
fn store_suffix(kind: i64) (s: string) {
    mut s = ""
    if kind == STORE_TREE {
        mut s = ".tree"
    }
}

// The path of a new file in tmp/ (a new string).
fn store_tmp(dir: string) (p: string) {
    let pid: i64 = __os_getpid()
    let k: i64 = __atomic_add(g_store_seq, 1)
    let t: i64 = __time_ns()
    mut p = format("{dir}/tmp/{pid}.{k}.{t}")
}

// true when a file is at path.
fn store_exists(path: string) (r: bool) {
    let fd: i64 = os_open(path)
    mut r = fd >= 0
    if r {
        os_close(fd)
    }
}

// When the open file was last changed, in nanoseconds since 1970 (-1
// when the system does not say), and the number of the file on its disk.
// (fstat of each system: the time is at +48 of struct stat on macOS, +88
// on Linux, +64 on FreeBSD; the number at +8 on all.)
fn store_fstat(fd: i64) (ns: i64, ino: i64) {
    let st: i64 = __alloca(256)
    let os: i64 = __target_os()
    let nr: i64 = 339
    let off: i64 = 48
    if os == TARGET_LINUX {
        mut off = 88
        mut nr = 80
        if __target_cpu() == TARGET_X86_64 {
            mut nr = 5
        }
    } else if os == TARGET_FREEBSD {
        mut nr = 551
        mut off = 64
    }
    mut ns = -1
    mut ino = 0
    if __syscall(nr, fd, st) >= 0 {
        mut ns = __mem_load(st + off) * 1000000000 + __mem_load(st + off + 8)
        mut ino = __mem_load(st + 8)
    }
    return
}

// When the open file was last changed, in nanoseconds since 1970, or -1.
fn store_file_time(fd: i64) (ns: i64) {
    let (t, ino) = store_fstat(fd)
    mut ns = t
}

// The n bytes at p as the file path, by a file in tmp/ and a rename, with
// the permissions mode.
fn store_write_file(dir: string, path: string, p: i64, n: i64, mode: i64) (r: Result<i64, string>) {
    let tmp: string = store_tmp(dir)
    let fd: i64 = os_create_mode(tmp, mode)
    if fd < 0 {
        return Err(format("the store cannot write {tmp} (error {fd})"))
    }
    let w: i64 = os_write_all(fd, view([u8], p, n))
    os_close(fd)
    if w < 0 {
        os_remove(tmp)
        return Err(format("the store cannot write {tmp} (error {w})"))
    }
    store_path_dir(path)
    let e: i64 = os_rename(tmp, path)
    if e < 0 {
        os_remove(tmp)
        return Err(format("the store cannot make {path} (error {e})"))
    }
    str_free(tmp)
    mut r = Ok(n)
}

// The value of the line "KEY VALUE" of a text of lines, or an empty
// slice.
fn store_field(text: [u8], key: string) (v: [u8]) {
    let k: [u8] = str_bytes(key)
    let at: i64 = 0
    mut v = text[0..0]
    while at < text.len {
        let end: i64 = at
        while end < text.len && text[end] != '\n' {
            mut end = end + 1
        }
        if end - at > k.len && text[at + k.len] == ' ' {
            let same: bool = true
            for i in 0..k.len {
                if text[at + i] != k[i] {
                    mut same = false
                }
            }
            if same {
                return text[at + k.len + 1..end]
            }
        }
        mut at = end + 1
    }
}

// The number that the digits spell, or -1.
fn store_num(text: [u8]) (n: i64) {
    mut n = 0
    if text.len == 0 || text.len > 19 {
        return -1
    }
    for c in text {
        if c < '0' || c > '9' {
            return -1
        }
        mut n = n * 10 + (c - '0')
    }
    // 19 digits may be more than a whole number holds
    if n < 0 {
        mut n = -1
    }
}

// true when the text of lines ends with the line "end".
fn store_ended(text: [u8]) (r: bool) {
    let n: i64 = text.len
    mut r = n >= 5 && text[n - 5] == '\n' && text[n - 4] == 'e' && text[n - 3] == 'n' && text[n - 2] == 'd'
        && text[n - 1] == '\n'
}

// === Where an object is ===

// Where the bytes of o are on this machine; an Err when they are not
// here.  With part, a blob that is being fetched counts too.
fn store_locate(o: StoreObj, part: bool) (r: Result<StoreAt, string>) {
    let dir: string = store_dir()?
    let p: string = store_path(dir, "objects", o, store_suffix(o.kind))
    if store_exists(p) {
        return Ok(StoreAt { path: p, off: 0, whole: true })
    }
    str_free(p)
    if o.kind == STORE_BLOB {
        let lp: string = store_path(dir, "objects", o, ".link")
        let text: [u8] = os_read_file(lp)
        str_free(lp)
        if text.len > 0 && store_ended(text) {
            let path: string = str_from(store_field(text, "path"))
            let off: i64 = store_num(store_field(text, "offset"))
            let len: i64 = store_num(store_field(text, "len"))
            let size: i64 = store_num(store_field(text, "size"))
            let time: i64 = store_num(store_field(text, "time"))
            free(text)
            let fd: i64 = os_open(path)
            let fine: bool = fd >= 0 && off >= 0 && len == o.len
            if fine {
                mut fine = os_size(fd) == size && store_file_time(fd) == time && off + len <= size
            }
            if fd >= 0 {
                os_close(fd)
            }
            if fine {
                return Ok(StoreAt { path: path, off: off, whole: true })
            }
            let hex: string = store_hex(o)
            return Err(format("the file of the linked object {hex} has changed or is gone: {path}"))
        }
        if text.len > 0 {
            free(text)
        }
        if part {
            let pp: string = store_path(dir, "objects", o, ".part")
            if store_exists(pp) {
                return Ok(StoreAt { path: pp, off: 0, whole: false })
            }
            str_free(pp)
        }
    }
    let hex: string = store_hex(o)
    mut r = Err(format("the object {hex} is not in this store"))
}

// true when the whole object is on this machine.
fn store_has(o: StoreObj) (r: bool) {
    mut r = false
    if let Ok(at) = store_locate(o, false) {
        str_free(at.path)
        mut r = true
    }
}

// === Views ===

// The address of the first byte of the object o, whose file is mapped
// read-only; the view counts until store_unmap(o).  0 for an object of
// no bytes.  A file stays mapped while it has views, and a few files
// without one stay too, for the next view of them.
fn store_map(o: StoreObj, at: StoreAt) (r: Result<i64, string>) {
    if o.len == 0 {
        return Ok(0)
    }
    let fd: i64 = os_open(at.path)
    if fd < 0 {
        return Err(format("the store cannot open {at.path} (error {fd})"))
    }
    let size: i64 = os_size(fd)
    let (time, ino) = store_fstat(fd)
    if size < at.off + o.len {
        os_close(fd)
        return Err(format("the store cannot map {at.path}: the file is too short"))
    }
    store_lock()
    let t: *StoreTab = g_store_tab
    // the file among the maps: the same path, and the same file there
    let m: i64 = -1
    for i in 0..t.nmaps {
        if t.maps[i].path != 0 && t.maps[i].ino == ino && t.maps[i].size == size && t.maps[i].time == time
            && str_eq(t.maps[i].path, at.path) {
            mut m = i
        }
    }
    if m < 0 {
        let addr: i64 = __os_map_file(fd, size)
        if addr <= 0 {
            os_close(fd)
            store_unlock()
            return Err(format("the store cannot map {at.path}"))
        }
        // a free place, or a new one
        for i in 0..t.nmaps {
            if m < 0 && t.maps[i].path == 0 {
                mut m = i
            }
        }
        if m < 0 {
            if t.nmaps == t.maps.len {
                let more: [StoreMap] = make([StoreMap], t.nmaps * 2 + 8)
                for i in 0..t.nmaps {
                    mut more[i] = t.maps[i]
                }
                if t.maps.len > 0 {
                    free(t.maps)
                }
                mut t.maps = more
            }
            mut m = t.nmaps
            mut t.nmaps = t.nmaps + 1
        }
        mut t.maps[m] = StoreMap { path: str_cat(at.path, ""), addr: addr, size: size, time: time, ino: ino, uses: 0, idle: 0 }
    }
    os_close(fd)
    mut t.maps[m].uses = t.maps[m].uses + 1
    // the object among the views
    let u: i64 = -1
    let free_at: i64 = -1
    for i in 0..t.nuses {
        if t.uses[i].uses == 0 {
            mut free_at = i
        } else if t.uses[i].map == m && t.uses[i].h0 == o.h0 && t.uses[i].h1 == o.h1 && t.uses[i].h2 == o.h2
            && t.uses[i].h3 == o.h3 {
            mut u = i
        }
    }
    if u < 0 {
        mut u = free_at
        if u < 0 {
            if t.nuses == t.uses.len {
                let more: [StoreUse] = make([StoreUse], t.nuses * 2 + 16)
                for i in 0..t.nuses {
                    mut more[i] = t.uses[i]
                }
                if t.uses.len > 0 {
                    free(t.uses)
                }
                mut t.uses = more
            }
            mut u = t.nuses
            mut t.nuses = t.nuses + 1
        }
        mut t.uses[u] = StoreUse { h0: o.h0, h1: o.h1, h2: o.h2, h3: o.h3, map: m, uses: 0 }
    }
    mut t.uses[u].uses = t.uses[u].uses + 1
    let addr: i64 = t.maps[m].addr + at.off
    store_unlock()
    mut r = Ok(addr)
}

// One view of the object o less.  A file without a view stays mapped
// until more than STORE_IDLE_MAPS files wait so: then the one that has
// waited longest is unmapped.
fn store_unmap(o: StoreObj) repeatable {
    if o.len == 0 || g_store_tab == 0 {
        return
    }
    store_lock()
    let t: *StoreTab = g_store_tab
    let go: bool = true
    for i in 0..t.nuses {
        if go && t.uses[i].uses > 0 && t.uses[i].h0 == o.h0 && t.uses[i].h1 == o.h1 && t.uses[i].h2 == o.h2
            && t.uses[i].h3 == o.h3 {
            mut go = false
            mut t.uses[i].uses = t.uses[i].uses - 1
            let m: i64 = t.uses[i].map
            mut t.maps[m].uses = t.maps[m].uses - 1
            if t.maps[m].uses == 0 {
                mut t.clock = t.clock + 1
                mut t.maps[m].idle = t.clock
            }
        }
    }
    let idle: i64 = 0
    let oldest: i64 = -1
    for i in 0..t.nmaps {
        if t.maps[i].path != 0 && t.maps[i].uses == 0 {
            mut idle = idle + 1
            if oldest < 0 || t.maps[i].idle < t.maps[oldest].idle {
                mut oldest = i
            }
        }
    }
    if idle > STORE_IDLE_MAPS {
        __os_release(t.maps[oldest].addr, t.maps[oldest].size)
        str_free(t.maps[oldest].path)
        mut t.maps[oldest].path = 0
    }
    store_unlock()
}

// === Blobs ===

// The n bytes at p are a blob of the store: hashed, and written when they
// were not there.
fn store_put_bytes(p: i64, n: i64) (r: Result<StoreObj, string>) repeatable {
    let dir: string = store_dir()?
    let key: [u32] = make([u32], 8)
    let flags: i64 = blake3_mode_plain(key)
    let id: [u8] = make([u8], 32)
    let ob: [u8] = make([u8], blake3_outboard_size(n))
    blake3_tree(id, ob, p, n, key, flags)
    let o: StoreObj = store_obj(id, STORE_BLOB, n)
    free(key)
    free(id)
    let path: string = store_path(dir, "objects", o, "")
    if !store_exists(path) {
        if ob.len > 0 {
            let op: string = store_path(dir, "outboard", o, "")
            store_write_file(dir, op, i64(ob.ptr), ob.len, 292)?
            str_free(op)
        }
        store_write_file(dir, path, p, n, 292)?
    }
    if ob.len > 0 {
        free(ob)
    }
    str_free(path)
    mut r = Ok(o)
}

// The object that the n bytes at p would be as a blob: its id and its
// length.  Nothing is written.
fn store_blob_id(p: i64, n: i64) (o: StoreObj) {
    let key: [u32] = make([u32], 8)
    let flags: i64 = blake3_mode_plain(key)
    let id: [u8] = make([u8], 32)
    blake3_tree(id, view([u8], 0, 0), p, n, key, flags)
    mut o = store_obj(id, STORE_BLOB, n)
    free(key)
    free(id)
}

// The elements of xs are a blob of the store: its reference.  When the
// object is there already, nothing is written.
fn store_put<T>(xs: [T]) (r: Result<Ref<T>, string>) repeatable {
    let o: StoreObj = store_put_bytes(i64(xs.ptr), xs.len * __size_of(T))?
    mut r = Ok(Ref { h0: o.h0, h1: o.h1, h2: o.h2, h3: o.h3, len: o.len })
}

// The address of the bytes from..to of the blob o; a view that counts
// until store_unmap(o).  When the object is not on this machine, the
// daemon that runs the program is asked for the groups that hold those
// bytes (store_far), and the file of the object that is being fetched is
// mapped.
fn store_view_bytes(o: StoreObj, from: i64, to: i64) (r: Result<i64, string>) repeatable {
    if from < 0 || to < from || to > o.len {
        let hex: string = store_hex(o)
        return Err(format("the bytes {from} to {to} are not in the object {hex} of {o.len} bytes"))
    }
    if to == from {
        return Ok(0)
    }
    let got = store_locate(o, false)
    if let Ok(here) = got {
        let p: i64 = store_map(o, here)?
        str_free(here.path)
        return Ok(p + from)
    }
    let ga: i64 = from / B3_GROUP
    let gb: i64 = (to + B3_GROUP - 1) / B3_GROUP
    if !store_has_groups(o, ga, gb) {
        if os_env("ALANG_STORE_DAEMON") == 0 {
            // no daemon to ask: why the object is not here
            let nowhere: StoreAt = got?
        }
        store_far(o, from, to)?
    }
    let at: StoreAt = store_locate(o, true)?
    let p: i64 = store_map(o, at)?
    str_free(at.path)
    mut r = Ok(p + from)
}

impl<T> Ref<T> {
    // The object as an object of any kind: a blob, with no type.
    fn obj(self) (o: StoreObj) {
        mut o.h0 = self.h0
        mut o.h1 = self.h1
        mut o.h2 = self.h2
        mut o.h3 = self.h3
        mut o.len = self.len
        mut o.kind = STORE_BLOB
    }

    // The same with the id of the type that the text spells.
    fn obj_as(self, type_text: string) (o: StoreObj) {
        mut o = store_type(self.obj(), type_text)
    }

    // The whole blob as a slice, mapped read-only: a write through it
    // stops the program.  It is good until done().
    fn view(self) (r: Result<[T], string>) repeatable {
        let p: i64 = store_view_bytes(self.obj(), 0, self.len)?
        mut r = Ok(view([T], p, self.len / __size_of(T)))
    }

    // The elements a..b of the blob only.
    fn range(self, a: i64, b: i64) (r: Result<[T], string>) repeatable {
        let size: i64 = __size_of(T)
        let p: i64 = store_view_bytes(self.obj(), a * size, b * size)?
        mut r = Ok(view([T], p, b - a))
    }

    // true when the whole blob is on this machine.
    fn has(self) (r: bool) {
        mut r = store_has(self.obj())
    }

    // Gives back one view or range of the blob: what they gave is not to
    // be used after the last one is given back.
    fn done(self) repeatable {
        store_unmap(self.obj())
    }

    // The id in hex (a new string).
    fn hex(self) (s: string) {
        mut s = store_hex4(self.h0, self.h1, self.h2, self.h3)
    }
}

impl StoreObj {
    // The object itself when it has the type that the text spells; an
    // object of another type, or of none, is refused before a byte of it
    // is read:  let r: Ref<f32> = e.obj.expect("[f32]")?.blob()
    fn expect(self, type_text: string) (r: Result<StoreObj, string>) {
        let want: StoreObj = store_type(self, type_text)
        if want.t0 != self.t0 || want.t1 != self.t1 || want.t2 != self.t2 || want.t3 != self.t3 {
            let hex: string = store_hex(self)
            return Err(format("the object {hex} is not of the type {type_text}"))
        }
        mut r = Ok(self)
    }

    // The blob as a reference to values of the type T, which the place
    // of the result names.
    fn blob<T>(self) (r: Ref<T>) {
        mut r = Ref { h0: self.h0, h1: self.h1, h2: self.h2, h3: self.h3, len: self.len }
    }

    // The tree as a reference.
    fn tree(self) (r: Ref<Tree>) {
        mut r = Ref { h0: self.h0, h1: self.h1, h2: self.h2, h3: self.h3, len: self.len }
    }
}

// A reference to a tree as an object of any kind.
fn tree_obj(t: Ref<Tree>) (o: StoreObj) {
    mut o.h0 = t.h0
    mut o.h1 = t.h1
    mut o.h2 = t.h2
    mut o.h3 = t.h3
    mut o.len = t.len
    mut o.kind = STORE_TREE
}

// A writer: bytes that come in pieces and become one blob, hashed while
// they are written.
fn store_writer() (r: Result<*StoreWriter, string>) repeatable {
    let dir: string = store_dir()?
    let tmp: string = store_tmp(dir)
    let fd: i64 = os_create_mode(tmp, 292)
    if fd < 0 {
        return Err(format("the store cannot write {tmp} (error {fd})"))
    }
    let w = make(StoreWriter)
    mut w.fd = fd
    mut w.tmp = tmp
    let key: [u32] = make([u32], 8)
    let flags: i64 = blake3_mode_plain(key)
    mut w.hash = blake3_stream_new(key, flags)
    free(key)
    mut r = Ok(w)
}

impl StoreWriter {
    // The bytes, after those that came before.
    fn write(self: *Self, bytes: [u8]) (r: Result<i64, string>) repeatable {
        let n: i64 = os_write_all(self.fd, bytes)
        if n < 0 {
            return Err(format("the store cannot write {self.tmp} (error {n})"))
        }
        blake3_stream_add(self.hash, i64(bytes.ptr), bytes.len)
        mut self.len = self.len + bytes.len
        mut r = Ok(bytes.len)
    }

    // The end: the blob of all the bytes.  The writer is given back.
    fn finish(self: *Self) (r: Result<Ref<u8>, string>) repeatable {
        let dir: string = store_dir()?
        os_close(self.fd)
        let id: [u8] = make([u8], 32)
        let ob: [u8] = make([u8], blake3_stream_outboard(self.hash))
        blake3_stream_end(self.hash, id, ob)
        let o: StoreObj = store_obj(id, STORE_BLOB, self.len)
        free(id)
        let path: string = store_path(dir, "objects", o, "")
        let e: i64 = 0
        if store_exists(path) {
            os_remove(self.tmp)
        } else {
            if ob.len > 0 {
                let op: string = store_path(dir, "outboard", o, "")
                store_write_file(dir, op, i64(ob.ptr), ob.len, 292)?
                str_free(op)
            }
            store_path_dir(path)
            mut e = os_rename(self.tmp, path)
        }
        if ob.len > 0 {
            free(ob)
        }
        str_free(self.tmp)
        free(self)
        if e < 0 {
            return Err(format("the store cannot make {path} (error {e})"))
        }
        str_free(path)
        mut r = Ok(Ref { h0: o.h0, h1: o.h1, h2: o.h2, h3: o.h3, len: o.len })
    }

    // Gives the writer back without a blob.
    fn cancel(self: *Self) repeatable {
        os_close(self.fd)
        os_remove(self.tmp)
        blake3_stream_free(self.hash)
        str_free(self.tmp)
        free(self)
    }
}

// === Linked objects ===

// The file at path, open for linking ranges of it: it is mapped, and its
// size and time are noted.
fn store_linker(path: string) (r: Result<*StoreLinker, string>) {
    let fd: i64 = os_open(path)
    if fd < 0 {
        return Err(format("the store cannot open {path} (error {fd})"))
    }
    for c in str_bytes(path) {
        if c == '\n' {
            os_close(fd)
            return Err("a file with a line end in its path cannot be linked")
        }
    }
    let lk = make(StoreLinker)
    mut lk.path = str_cat(path, "")
    mut lk.size = os_size(fd)
    mut lk.time = store_file_time(fd)
    if lk.size > 0 {
        mut lk.addr = __os_map_file(fd, lk.size)
    }
    os_close(fd)
    if lk.time < 0 || (lk.size > 0 && lk.addr <= 0) {
        return Err(format("the store cannot map {path}"))
    }
    mut r = Ok(lk)
}

impl StoreLinker {
    // The len bytes from off of the file are a blob of the store, whose
    // bytes stay in the file: they are hashed, and the store notes where
    // they are.  path must be the whole path from "/", for the note is
    // read from any folder.
    fn link(self: *Self, off: i64, len: i64) (r: Result<StoreObj, string>) {
        let dir: string = store_dir()?
        if off < 0 || len < 0 || off + len > self.size {
            return Err(format("the bytes {off} and the {len} after it are not in {self.path}"))
        }
        let key: [u32] = make([u32], 8)
        let flags: i64 = blake3_mode_plain(key)
        let id: [u8] = make([u8], 32)
        let ob: [u8] = make([u8], blake3_outboard_size(len))
        blake3_tree(id, ob, self.addr + off, len, key, flags)
        let o: StoreObj = store_obj(id, STORE_BLOB, len)
        free(key)
        free(id)
        if ob.len > 0 {
            let op: string = store_path(dir, "outboard", o, "")
            if !store_exists(op) {
                store_write_file(dir, op, i64(ob.ptr), ob.len, 292)?
            }
            str_free(op)
            free(ob)
        }
        let b = make(Buf)
        buf_init(b, 256)
        buf_format(b, "alang-link 1\npath {self.path}\noffset {off}\nlen {len}\nsize {self.size}\ntime {self.time}\nend\n")
        let lp: string = store_path(dir, "objects", o, ".link")
        store_write_file(dir, lp, buf_ptr(b), buf_len(b), 420)?
        str_free(lp)
        buf_free(b)
        free(b)
        mut r = Ok(o)
    }

    // Gives the linker back, and the map of its file.
    fn close(self: *Self) {
        if self.size > 0 {
            __os_release(self.addr, self.size)
        }
        str_free(self.path)
        free(self)
    }
}

// The whole file at path as one linked blob.
fn store_link(path: string) (r: Result<StoreObj, string>) {
    let lk = store_linker(path)?
    mut r = lk.link(0, lk.size)
    lk.close()
}

// === Trees ===

// A new, empty tree to add entries to.
fn tree_new() (t: *Tree) {
    mut t = make(Tree)
    mut t.entries = make([TreeEntry], 16)
    mut t.sub_i = -1
}

// The bytes of the entries a..b of t as a tree object, in new memory.
fn store_tree_bytes(t: *Tree, a: i64, b: i64) (out: [u8]) {
    let size: i64 = 16
    for i in a..b {
        mut size = size + STORE_ENTRY + str_len(t.entries[i].name)
    }
    mut out = make([u8], size)
    let magic: [u8] = str_bytes("alangtr")
    for i in 0..7 {
        mut out[i] = magic[i]
    }
    mut out[7] = 1
    let n: i64 = b - a
    for i in 0..8 {
        mut out[8 + i] = u8((n >> (8 * i)) & 255)
    }
    let at: i64 = 16
    for i in a..b {
        let e: TreeEntry = t.entries[i]
        let name: [u8] = str_bytes(e.name)
        mut out[at] = u8(e.obj.kind)
        if e.part {
            mut out[at + 1] = 1
        }
        mut out[at + 2] = u8(name.len & 255)
        mut out[at + 3] = u8((name.len >> 8) & 255)
        for k in 0..8 {
            mut out[at + 8 + k] = u8((e.obj.len >> (8 * k)) & 255)
            mut out[at + 16 + k] = u8((e.obj.t0 >> (8 * k)) & 255)
            mut out[at + 24 + k] = u8((e.obj.t1 >> (8 * k)) & 255)
            mut out[at + 32 + k] = u8((e.obj.t2 >> (8 * k)) & 255)
            mut out[at + 40 + k] = u8((e.obj.t3 >> (8 * k)) & 255)
        }
        store_id_bytes(out[at + 48..at + 80], e.obj)
        for k in 0..name.len {
            mut out[at + STORE_ENTRY + k] = name[k]
        }
        mut at = at + STORE_ENTRY + name.len
    }
}

// The bytes are a tree object of the store with n entries of the list:
// hashed under the context of trees, and written when they were not
// there.
fn store_put_tree(bytes: [u8], n: i64) (r: Result<StoreObj, string>) {
    let dir: string = store_dir()?
    let key: [u32] = make([u32], 8)
    let flags: i64 = store_mode(key, STORE_TREE)
    let id: [u8] = make([u8], 32)
    blake3_tree(id, view([u8], 0, 0), i64(bytes.ptr), bytes.len, key, flags)
    let o: StoreObj = store_obj(id, STORE_TREE, n)
    free(key)
    free(id)
    let path: string = store_path(dir, "objects", o, ".tree")
    if !store_exists(path) {
        store_write_file(dir, path, i64(bytes.ptr), bytes.len, 292)?
    }
    str_free(path)
    mut r = Ok(o)
}

impl Tree {
    // One more entry at the end: the name (a text without a zero byte, at
    // most 65535 bytes; names need not differ) and the object.
    fn add(self: *Self, name: string, o: StoreObj) {
        if self.n == self.entries.len {
            let more: [TreeEntry] = make([TreeEntry], self.n * 2)
            for i in 0..self.n {
                mut more[i] = self.entries[i]
            }
            free(self.entries)
            mut self.entries = more
        }
        mut self.entries[self.n] = TreeEntry { name: str_cat(name, ""), obj: o, part: false }
        mut self.n = self.n + 1
        mut self.total = self.total + 1
    }

    // The number of entries of the list.
    fn count(self: *Self) (r: i64) {
        mut r = self.total
    }

    // The tree is an object of the store: its reference.  The tree in
    // memory is given back.
    fn finish(self: *Self) (r: Result<Ref<Tree>, string>) repeatable {
        let total: i64 = self.total
        let cur: *Tree = self
        // more entries than one object holds: the list in parts, and the
        // parts in parts, until one object holds them
        while cur.n > STORE_TREE_MAX {
            let up = tree_new()
            let a: i64 = 0
            while a < cur.n {
                let b: i64 = a + STORE_TREE_MAX
                if b > cur.n {
                    mut b = cur.n
                }
                let bytes: [u8] = store_tree_bytes(cur, a, b)
                let below: i64 = 0
                for i in a..b {
                    if cur.entries[i].part {
                        mut below = below + cur.entries[i].obj.len
                    } else {
                        mut below = below + 1
                    }
                }
                let o: StoreObj = store_put_tree(bytes, below)?
                free(bytes)
                up.add("", o)
                mut up.entries[up.n - 1].part = true
                mut a = b
            }
            cur.free()
            mut cur = up
        }
        let bytes: [u8] = store_tree_bytes(cur, 0, cur.n)
        let o: StoreObj = store_put_tree(bytes, total)?
        free(bytes)
        cur.free()
        mut r = Ok(Ref { h0: o.h0, h1: o.h1, h2: o.h2, h3: o.h3, len: total })
    }

    // The part of the list that holds entry i: the tree of entry k of
    // this node, read when it is not the one read last.
    fn open_part(self: *Self, k: i64, first: i64) (r: Result<*Tree, string>) {
        if self.sub_i != k {
            if self.sub != 0 {
                self.sub.free()
                mut self.sub = 0
                mut self.sub_i = -1
            }
            let o: StoreObj = self.entries[k].obj
            mut self.sub = store_tree_read(o)?
            mut self.sub_i = k
            mut self.sub_at = first
        }
        mut r = Ok(self.sub)
    }

    // Entry number i of the list, from 0.
    fn at(self: *Self, i: i64) (r: Result<TreeEntry, string>) repeatable {
        if i < 0 || i >= self.total {
            return Err(format("a tree of {self.total} entries has no entry {i}"))
        }
        if !self.wide {
            return Ok(self.entries[i])
        }
        let first: i64 = 0
        for k in 0..self.n {
            let below: i64 = self.entries[k].obj.len
            if i < first + below {
                let sub: *Tree = self.open_part(k, first)?
                return sub.at(i - first)
            }
            mut first = first + below
        }
        mut r = Err("a tree whose parts do not add up")
    }

    // The first entry with the name, or an Err when there is none.
    fn get(self: *Self, name: string) (r: Result<TreeEntry, string>) repeatable {
        if !self.wide {
            for i in 0..self.n {
                if str_eq(self.entries[i].name, name) {
                    return Ok(self.entries[i])
                }
            }
        } else {
            let first: i64 = 0
            for k in 0..self.n {
                let sub: *Tree = self.open_part(k, first)?
                if let Ok(e) = sub.get(name) {
                    return Ok(e)
                }
                mut first = first + self.entries[k].obj.len
            }
        }
        mut r = Err(format("the tree has no entry {name}"))
    }

    // Gives the tree in memory back, with the names of its entries.
    fn free(self: *Self) {
        for i in 0..self.n {
            str_free(self.entries[i].name)
        }
        if self.sub != 0 {
            self.sub.free()
        }
        free(self.entries)
        free(self)
    }
}

// The tree object o, read from the store.
fn store_tree_read(o: StoreObj) (r: Result<*Tree, string>) repeatable {
    if !store_has(o) {
        // from the machine that has it, when a daemon runs this program
        store_far(o, 0, 0)?
    }
    let at: StoreAt = store_locate(o, false)?
    let bytes: [u8] = os_read_file(at.path)
    str_free(at.path)
    let bad: string = "a tree object of the store is damaged"
    if bytes.len < 16 {
        return Err(bad)
    }
    let magic: [u8] = str_bytes("alangtr")
    for i in 0..7 {
        if bytes[i] != magic[i] {
            return Err(bad)
        }
    }
    if bytes[7] != 1 {
        return Err("a tree object of a newer form than this library reads")
    }
    let n: i64 = i64(store_word(bytes[8..16]))
    if n < 0 || n > STORE_TREE_MAX {
        return Err(bad)
    }
    let t = make(Tree)
    mut t.entries = make([TreeEntry], n + 1)
    mut t.sub_i = -1
    let pos: i64 = 16
    for i in 0..n {
        if pos + STORE_ENTRY > bytes.len {
            t.free()
            return Err(bad)
        }
        let nl: i64 = bytes[pos + 2] | (bytes[pos + 3] << 8)
        if pos + STORE_ENTRY + nl > bytes.len || bytes[pos] > 1 {
            t.free()
            return Err(bad)
        }
        let eo: StoreObj = store_obj(bytes[pos + 48..pos + 80], bytes[pos], i64(store_word(bytes[pos + 8..pos + 16])))
        mut eo.t0 = store_word(bytes[pos + 16..pos + 24])
        mut eo.t1 = store_word(bytes[pos + 24..pos + 32])
        mut eo.t2 = store_word(bytes[pos + 32..pos + 40])
        mut eo.t3 = store_word(bytes[pos + 40..pos + 48])
        let part: bool = (bytes[pos + 1] & 1) != 0
        mut t.entries[i] = TreeEntry { name: str_from(bytes[pos + STORE_ENTRY..pos + STORE_ENTRY + nl]), obj: eo, part: part }
        mut t.n = t.n + 1
        if part {
            mut t.wide = true
            mut t.total = t.total + eo.len
        } else {
            mut t.total = t.total + 1
        }
        mut pos = pos + STORE_ENTRY + nl
    }
    free(bytes)
    mut r = Ok(t)
}

// The tree of a reference, read into memory: count(), at(i), get(name).
// Give it back with free().
fn tree_read(t: Ref<Tree>) (r: Result<*Tree, string>) repeatable {
    mut r = store_tree_read(tree_obj(t))
}

// === Names ===

// The folder of a name (a new string): "/" as %2F, and every byte but
// letters, digits, ".", "_" and "-" as %XX.  The names "." and ".." are
// %2E and %2E%2E: as they are they would be the folder names/ itself and
// the folder of the store, and the versions of such a name files among
// the folders there.
fn store_name_dir(dir: string, name: string) (p: string) {
    let b = make(Buf)
    buf_init(b, 256)
    buf_str(b, dir)
    buf_str(b, "/names/")
    let dots: bool = str_eq(name, ".") || str_eq(name, "..")
    for c in str_bytes(name) {
        let plain: bool = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || (c == '.' && !dots)
            || c == '_' || c == '-'
        if plain {
            buf_byte(b, c)
        } else {
            buf_byte(b, '%')
            let hi: i64 = c >> 4
            let lo: i64 = c & 15
            buf_byte(b, hi + '0' + (hi / 10) * 7)
            buf_byte(b, lo + '0' + (lo / 10) * 7)
        }
    }
    mut p = str_from(buf_view(b))
    buf_free(b)
    free(b)
}

// The name that a folder of names/ spells (a new string).
fn store_name_of(folder: [u8]) (name: string) {
    let out: [u8] = make([u8], folder.len + 1)
    let n: i64 = 0
    let i: i64 = 0
    while i < folder.len {
        if folder[i] == '%' && i + 2 < folder.len + 0 && store_unhex_digit(folder[i + 1]) >= 0
            && store_unhex_digit(folder[i + 2]) >= 0 {
            mut out[n] = u8(store_unhex_digit(folder[i + 1]) * 16 + store_unhex_digit(folder[i + 2]))
            mut i = i + 3
        } else {
            mut out[n] = folder[i]
            mut i = i + 1
        }
        mut n = n + 1
    }
    mut name = str_from(out[..n])
    free(out)
}

// The versions of the name whose folder is nd, in a new slice, the
// lowest first; an empty slice when there is none.
fn store_versions(nd: string) (vs: [i64]) {
    mut vs = make([i64], 0)
    let d = os_dir_open(nd)
    if d == 0 {
        return
    }
    let n: i64 = 0
    let room: [i64] = make([i64], 64)
    while os_dir_next(d) {
        let v: i64 = store_num(d.name)
        if v > 0 {
            if n == room.len {
                let more: [i64] = make([i64], n * 2)
                for i in 0..n {
                    mut more[i] = room[i]
                }
                free(room)
                mut room = more
            }
            mut room[n] = v
            mut n = n + 1
        }
    }
    os_dir_close(d)
    // in order (few: an insertion sort)
    for i in 1..n {
        let v: i64 = room[i]
        let k: i64 = i
        while k > 0 && room[k - 1] > v {
            mut room[k] = room[k - 1]
            mut k = k - 1
        }
        mut room[k] = v
    }
    mut vs = make([i64], n)
    for i in 0..n {
        mut vs[i] = room[i]
    }
    free(room)
}

// Version v of the name whose folder is nd: what it holds, with the
// version 0 when the file is not whole.
fn store_version_read(nd: string, v: i64) (r: StoreName) {
    let p: string = format("{nd}/{v}")
    let text: [u8] = os_read_file(p)
    str_free(p)
    mut r.version = 0
    if text.len == 0 {
        return
    }
    mut r = store_name_fields(text, v)
    free(text)
}

// What the text of a version says, as the version v: the version 0 when
// the text is not whole.
fn store_name_fields(text: [u8], v: i64) (r: StoreName) {
    mut r.version = 0
    let kind: [u8] = store_field(text, "kind")
    let id: [u8] = make([u8], 32)
    if store_ended(text) && kind.len > 0 {
        mut r.obj.kind = STORE_NONE
        let fine: bool = true
        if kind[0] != 'n' {
            mut fine = store_unhex(id, store_field(text, "id"))
            mut r.obj = store_obj(id, STORE_BLOB, store_num(store_field(text, "len")))
            if kind[0] == 't' {
                mut r.obj.kind = STORE_TREE
            }
            if fine && r.obj.len < 0 {
                mut fine = false
            }
            if fine && store_unhex(id, store_field(text, "type")) {
                mut r.obj.t0 = store_word(id[0..8])
                mut r.obj.t1 = store_word(id[8..16])
                mut r.obj.t2 = store_word(id[16..24])
                mut r.obj.t3 = store_word(id[24..32])
            }
        }
        if fine {
            mut r.version = v
            mut r.time = store_num(store_field(text, "time"))
            mut r.by = str_from(store_field(text, "by"))
        }
    }
    free(id)
}

// The lines of a version that say what it holds: "id", "kind", "len" and
// "type", to the end of b.
fn store_name_lines(b: *Buf, new: StoreObj) {
    if new.kind == STORE_NONE {
        buf_str(b, "id -\nkind none\nlen 0\ntype -\n")
    } else {
        let hex: string = store_hex(new)
        let kind: string = "blob"
        if new.kind == STORE_TREE {
            mut kind = "tree"
        }
        buf_format(b, "id {hex}\nkind {kind}\nlen {new.len}\n")
        str_free(hex)
        if store_typed(new) {
            let th: string = store_hex4(new.t0, new.t1, new.t2, new.t3)
            buf_format(b, "type {th}\n")
            str_free(th)
        } else {
            buf_str(b, "type -\n")
        }
    }
}

// What a name holds as a text: the lines of a version, with "version N"
// as the second one.  The control plane of an overlay network says so
// what a name of the network holds (store_name_parse reads it).
fn store_name_text(v: StoreName) (b: *Buf) {
    mut b = make(Buf)
    buf_init(b, 512)
    buf_format(b, "alang-name 1\nversion {v.version}\n")
    store_name_lines(b, v.obj)
    let who: string = v.by
    if who == 0 {
        mut who = "?"
    }
    buf_format(b, "time {v.time}\nby {who}\nend\n")
}

// What a text of store_name_text says: the version 0 when it is not
// whole.
fn store_name_parse(text: [u8]) (r: StoreName) {
    let v: i64 = store_num(store_field(text, "version"))
    mut r.version = 0
    mut r.obj.kind = STORE_NONE
    if v > 0 {
        mut r = store_name_fields(text, v)
    }
}

// What the name holds now.  A name that was never set has the version 0;
// one that was taken away holds an object of the kind STORE_NONE.
fn name_get(name: string) (r: Result<StoreName, string>) {
    if store_net_name(name) {
        return store_net_get(name)
    }
    let dir: string = store_dir()?
    if str_len(name) == 0 {
        return Err("a name of the store is not empty")
    }
    let nd: string = store_name_dir(dir, name)
    let vs: [i64] = store_versions(nd)
    let got: StoreName
    mut got.obj.kind = STORE_NONE
    let i: i64 = vs.len - 1
    while i >= 0 && got.version == 0 {
        mut got = store_version_read(nd, vs[i])
        mut i = i - 1
    }
    if got.version == 0 {
        mut got.obj.kind = STORE_NONE
    }
    if vs.len > 0 {
        free(vs)
    }
    str_free(nd)
    mut r = Ok(got)
}

// The history of the name: every version that is whole, the oldest
// first, in a new slice.
fn name_log(name: string) (r: Result<[StoreName], string>) {
    if store_net_name(name) {
        return Err("the versions of a name of the network are with its control plane (dfvm-control names)")
    }
    let dir: string = store_dir()?
    let nd: string = store_name_dir(dir, name)
    let vs: [i64] = store_versions(nd)
    let all: [StoreName] = make([StoreName], vs.len)
    let n: i64 = 0
    for v in vs {
        let one: StoreName = store_version_read(nd, v)
        if one.version > 0 {
            mut all[n] = one
            mut n = n + 1
        }
    }
    str_free(nd)
    mut r = Ok(all[..n])
}

// The name holds the object new from now on, when it still held what old
// says (a result of name_get): true.  false when another writer changed
// the name since: read it again and decide.  To take a name away, swap in
// an object of the kind STORE_NONE (store_nothing()).
fn name_swap(name: string, old: StoreName, new: StoreObj) (r: Result<bool, string>) {
    if store_net_name(name) {
        return store_net_swap(name, old, new)
    }
    let who: string = os_env("USER")
    if who == 0 {
        mut who = "?"
    }
    mut r = name_swap_by(name, old, new, who)
}

// name_swap of a name of this store, with who as the one that set it.
fn name_swap_by(name: string, old: StoreName, new: StoreObj, who: string) (r: Result<bool, string>) {
    let dir: string = store_dir()?
    let now: StoreName = name_get(name)?
    if now.version != old.version {
        return Ok(false)
    }
    let nd: string = store_name_dir(dir, name)
    // above every file that is there, also one that is not whole
    let vs: [i64] = store_versions(nd)
    let v: i64 = 1
    if vs.len > 0 {
        mut v = vs[vs.len - 1] + 1
        free(vs)
    }
    os_mkdirs(nd)
    let b = make(Buf)
    buf_init(b, 512)
    buf_str(b, "alang-name 1\n")
    store_name_lines(b, new)
    let t: i64 = __time_ns()
    buf_format(b, "time {t}\nby {who}\nend\n")
    let p: string = format("{nd}/{v}")
    str_free(nd)
    // the version as a file in tmp/, then under its name by a link, which
    // the file system makes for one writer only: no reader sees half of
    // it
    let tmp: string = store_tmp(dir)
    let tfd: i64 = os_create(tmp)
    if tfd < 0 {
        return Err(format("the store cannot write {tmp} (error {tfd})"))
    }
    let w: i64 = os_write_all(tfd, buf_view(b))
    os_sync(tfd)
    os_close(tfd)
    let e: i64 = w
    if w >= 0 {
        mut e = store_hard_link(tmp, p)
    }
    os_remove(tmp)
    str_free(tmp)
    if e < 0 && e != -17 && w >= 0 {
        // a file system without links: the file made new, then written (a
        // reader passes over it until its last line is there)
        let fd: i64 = os_create_new(p)
        mut e = fd
        if fd >= 0 {
            mut e = os_write_all(fd, buf_view(b))
            os_sync(fd)
            os_close(fd)
        }
    }
    buf_free(b)
    free(b)
    if e == -17 {
        // another writer has this version
        str_free(p)
        return Ok(false)
    }
    if e < 0 {
        return Err(format("the store cannot write {p} (error {e})"))
    }
    str_free(p)
    mut r = Ok(true)
}

// A second name, to, for the file at from, only when there is no file at
// to (link): 0, -17 when there is one, or another error.
fn store_hard_link(from: string, to: string) (r: i64) {
    let os: i64 = __target_os()
    if os == TARGET_LINUX && __target_cpu() != TARGET_X86_64 {
        // Linux on aarch64 has linkat only: -100 is the working folder
        mut r = __syscall(37, -100, from, -100, to, 0)
    } else if os == TARGET_LINUX {
        mut r = __syscall(86, from, to)
    } else {
        mut r = __syscall(9, from, to)
    }
}

// An object of the kind STORE_NONE: what a name holds that was taken
// away.
fn store_nothing() (o: StoreObj) {
    mut o.kind = STORE_NONE
}

// The names of the store, in a new slice of new strings, in the order of
// the folder.
fn name_list() (r: Result<[string], string>) {
    let dir: string = store_dir()?
    let nd: string = str_cat(dir, "/names")
    let d = os_dir_open(nd)
    str_free(nd)
    let names: [string] = make([string], 16)
    let n: i64 = 0
    if d != 0 {
        while os_dir_next(d) {
            if n == names.len {
                let more: [string] = make([string], n * 2)
                for i in 0..n {
                    mut more[i] = names[i]
                }
                free(names)
                mut names = more
            }
            mut names[n] = store_name_of(d.name)
            mut n = n + 1
        }
        os_dir_close(d)
    }
    mut r = Ok(names[..n])
}

// === Names of a network ===
//
// A name that begins with "net:" is one of the overlay network of the
// daemon of this machine (dfvm/daemon/DAEMON.md, "The overlay network"):
// the control plane of the network keeps it, decides its swaps one after
// the other and writes each into its audit log.  name_get and name_swap
// ask the daemon for such a name (GET and PUT /v1/names/net:NAME), and the
// daemon asks the control plane.  A program that the daemon runs for a
// graph has the address and its key in the environment (store_far); any
// other program says where its daemon is: ALANG_STORE_DAEMON (as
// 127.0.0.1:3386) and ALANG_STORE_KEY (the token of the daemon).  While
// the control plane is away, name_get gives what the daemon knew last,
// and name_swap waits, an hour at most.

// true when name is a name of the network.
fn store_net_name(name: string) (r: bool) {
    let b: [u8] = str_bytes(name)
    mut r = b.len > 4 && b[0] == 'n' && b[1] == 'e' && b[2] == 't' && b[3] == ':'
}

// The address of the name of the network with the daemon (a new string):
// every byte but letters, digits, ".", "_", "-" and "/" as %XX.
fn store_net_path(name: string) (p: string) {
    let b = make(Buf)
    buf_init(b, 256)
    buf_str(b, "/v1/names/net:")
    let s: [u8] = str_bytes(name)
    for i in 4..s.len {
        let c: u8 = s[i]
        let plain: bool = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.'
            || c == '_' || c == '-' || c == '/'
        if plain {
            buf_byte(b, c)
        } else {
            buf_byte(b, '%')
            let hi: i64 = c >> 4
            let lo: i64 = c & 15
            buf_byte(b, hi + '0' + (hi / 10) * 7)
            buf_byte(b, lo + '0' + (lo / 10) * 7)
        }
    }
    mut p = str_from(buf_view(b))
    buf_free(b)
    free(b)
}

// A request to the daemon of this program: line is its first line without
// the version ("GET /v1/names/net:x").  The whole answer, in a new slice,
// once the daemon has closed the connection.
fn store_ask(line: string) (r: Result<[u8], string>) {
    let daemon: string = os_env("ALANG_STORE_DAEMON")
    let key: string = os_env("ALANG_STORE_KEY")
    if daemon == 0 || key == 0 {
        return Err("this program knows no daemon to ask: ALANG_STORE_DAEMON (ADDRESS:PORT) and ALANG_STORE_KEY (its token) say where it is")
    }
    // ADDRESS:PORT, an IPv6 address in brackets
    let d: [u8] = str_bytes(daemon)
    let colon: i64 = d.len
    while colon > 0 && d[colon - 1] != ':' {
        mut colon = colon - 1
    }
    let port: i64 = store_num(d[colon..])
    let host: [u8] = d[..0]
    if colon > 1 {
        mut host = d[..colon - 1]
        if host.len > 2 && host[0] == '[' {
            mut host = host[1..host.len - 1]
        }
    }
    let ip = make(NetIp)
    if port <= 0 || net_ip_parse(host, ip) < 0 {
        free(ip)
        return Err(format("ALANG_STORE_DAEMON is no address of a daemon: {daemon}"))
    }
    let fd: i64 = net_connect(ip, port)
    free(ip)
    let fine: bool = fd >= 0
    if fine {
        mut fine = net_wait(fd, 4, 10000) && net_connected(fd) == 0
    }
    if !fine {
        if fd >= 0 {
            net_close(fd)
        }
        return Err(format("the daemon at {daemon} does not answer"))
    }
    let q: string = format("{line} HTTP/1.1\r\nHost: dfvmd\r\nAuthorization: Bearer {key}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
    let qb: [u8] = str_bytes(q)
    let sent: i64 = 0
    while fine && sent < qb.len {
        let k: i64 = net_send(fd, i64(qb.ptr) + sent, qb.len - sent)
        if k > 0 {
            mut sent = sent + k
        } else if net_again(k) == 1 {
            mut fine = net_wait(fd, 4, 10000)
        } else {
            mut fine = false
        }
    }
    str_free(q)
    let b = make(Buf)
    buf_init(b, 1024)
    let go: bool = fine
    while go {
        if !net_wait(fd, 1, 60000) {
            mut go = false
            mut fine = false
        } else if buf_need(b, 1024) == 0 {
            mut go = false
            mut fine = false
        } else {
            let k: i64 = net_recv(fd, buf_ptr(b) + buf_len(b), 1024)
            if k > 0 {
                mut b.len = b.len + k
                if b.len > 1048576 {
                    mut go = false
                    mut fine = false
                }
            } else if net_again(k) == 0 {
                mut go = false
            }
        }
    }
    net_close(fd)
    if !fine || b.len < 12 {
        buf_free(b)
        free(b)
        return Err(format("the daemon at {daemon} gave no answer"))
    }
    let ans: [u8] = make([u8], b.len)
    for i in 0..b.len {
        mut ans[i] = buf_view(b)[i]
    }
    buf_free(b)
    free(b)
    mut r = Ok(ans)
}

// The status of an answer of store_ask, and its body.
fn store_ans_status(ans: [u8]) (s: i64) {
    mut s = 0
    if ans.len >= 12 {
        mut s = store_num(ans[9..12])
    }
}

fn store_ans_body(ans: [u8]) (body: [u8]) {
    mut body = ans[..0]
    let i: i64 = 0
    while i + 4 <= ans.len && body.len == 0 {
        if ans[i] == '\r' && ans[i + 1] == '\n' && ans[i + 2] == '\r' && ans[i + 3] == '\n' {
            mut body = ans[i + 4..]
            mut i = ans.len
        }
        mut i = i + 1
    }
}

// The value of the member key of the JSON object body, when it is a text
// without a "\\" or a number: its bytes, none when it is not there.
fn store_json_text(body: [u8], key: string) (v: [u8]) {
    let k: [u8] = str_bytes(key)
    mut v = body[..0]
    let i: i64 = 0
    let found: bool = false
    while i + k.len + 3 < body.len && !found {
        if body[i] == '"' && body[i + k.len + 1] == '"' && body[i + k.len + 2] == ':' {
            let same: bool = true
            for j in 0..k.len {
                if body[i + 1 + j] != k[j] {
                    mut same = false
                }
            }
            if same {
                mut found = true
                let from: i64 = i + k.len + 3
                let end: i64 = from
                if body[from] == '"' {
                    mut from = from + 1
                    mut end = from
                    while end < body.len && body[end] != '"' {
                        mut end = end + 1
                    }
                } else {
                    while end < body.len && body[end] != ',' && body[end] != '}' {
                        mut end = end + 1
                    }
                }
                mut v = body[from..end]
            }
        }
        mut i = i + 1
    }
}

// What the daemon said that a name holds: the JSON of GET /v1/names/NAME.
fn store_net_parse(body: [u8]) (r: StoreName) {
    mut r.version = store_num(store_json_text(body, "version"))
    mut r.obj.kind = STORE_NONE
    let kind: [u8] = store_json_text(body, "kind")
    let id: [u8] = make([u8], 32)
    if r.version < 0 {
        mut r.version = 0
    }
    if kind.len > 0 && kind[0] != 'n' {
        if store_unhex(id, store_json_text(body, "id")) {
            mut r.obj = store_obj(id, STORE_BLOB, store_num(store_json_text(body, "len")))
            if kind[0] == 't' {
                mut r.obj.kind = STORE_TREE
            }
            if store_unhex(id, store_json_text(body, "type")) {
                mut r.obj.t0 = store_word(id[0..8])
                mut r.obj.t1 = store_word(id[8..16])
                mut r.obj.t2 = store_word(id[16..24])
                mut r.obj.t3 = store_word(id[24..32])
            }
        } else {
            mut r.version = 0
        }
    }
    mut r.time = store_num(store_json_text(body, "time"))
    mut r.by = str_from(store_json_text(body, "by"))
    free(id)
}

// name_get of a name of the network.
fn store_net_get(name: string) (r: Result<StoreName, string>) {
    let path: string = store_net_path(name)
    let line: string = format("GET {path}")
    str_free(path)
    let ans: [u8] = store_ask(line)?
    str_free(line)
    let st: i64 = store_ans_status(ans)
    let got: StoreName
    mut got.obj.kind = STORE_NONE
    if st == 200 {
        mut got = store_net_parse(store_ans_body(ans))
    } else if st != 404 {
        let why: string = str_from(store_json_text(store_ans_body(ans), "error"))
        free(ans)
        return Err(format("the name {name}: {why}"))
    }
    free(ans)
    mut r = Ok(got)
}

// name_swap of a name of the network: the control plane decides.  While
// it is away the swap waits and is asked again every second, an hour at
// most.
fn store_net_swap(name: string, old: StoreName, new: StoreObj) (r: Result<bool, string>) {
    let path: string = store_net_path(name)
    let b = make(Buf)
    buf_init(b, 512)
    buf_format(b, "PUT {path}?version={old.version}")
    str_free(path)
    if new.kind == STORE_NONE {
        buf_str(b, "&id=none")
    } else {
        let hex: string = store_hex(new)
        let kind: string = "blob"
        if new.kind == STORE_TREE {
            mut kind = "tree"
        }
        buf_format(b, "&id={hex}&kind={kind}&len={new.len}")
        str_free(hex)
        if store_typed(new) {
            let th: string = store_hex4(new.t0, new.t1, new.t2, new.t3)
            buf_format(b, "&type={th}")
            str_free(th)
        }
    }
    let line: string = str_from(buf_view(b))
    buf_free(b)
    free(b)
    let began: i64 = __time_ns()
    let done: bool = false
    let moved: bool = false
    let why: string = 0
    while !done {
        match store_ask(line) {
            Err(e) => {
                mut why = e
                mut done = true
            },
            Ok(ans) => {
                let st: i64 = store_ans_status(ans)
                if st == 200 {
                    mut moved = true
                    mut done = true
                } else if st == 412 {
                    mut done = true
                } else if st == 503 && __time_ns() - began < 3600 * 1000000000 {
                    // the control plane is away: the swap waits
                    __poll(0, 0, 1000)
                } else {
                    let text: string = str_from(store_json_text(store_ans_body(ans), "error"))
                    mut why = format("the name {name}: {text}")
                    str_free(text)
                    mut done = true
                }
                free(ans)
            },
        }
    }
    str_free(line)
    if why != 0 {
        return Err(why)
    }
    mut r = Ok(moved)
}

// === Pins ===

// The file of the pin of an object (a new string).
fn store_pin_path(dir: string, o: StoreObj) (p: string) {
    let hex: string = store_hex(o)
    let kind: string = "blob"
    if o.kind == STORE_TREE {
        mut kind = "tree"
    }
    mut p = format("{dir}/pins/{hex}.{kind}")
    str_free(hex)
}

// The object, and what it reaches when it is a tree, stays when the
// collector runs.
fn store_pin(o: StoreObj) (r: Result<bool, string>) {
    let dir: string = store_dir()?
    let p: string = store_pin_path(dir, o)
    let text: string = format("len {o.len}\n")
    let fd: i64 = os_create(p)
    if fd < 0 {
        return Err(format("the store cannot write {p} (error {fd})"))
    }
    os_write_str(fd, text)
    os_close(fd)
    str_free(text)
    str_free(p)
    mut r = Ok(true)
}

// The pin of the object is gone: true when it had one.
fn store_unpin(o: StoreObj) (r: Result<bool, string>) {
    let dir: string = store_dir()?
    let p: string = store_pin_path(dir, o)
    let e: i64 = os_remove(p)
    str_free(p)
    mut r = Ok(e >= 0)
}

// The pinned objects, in a new slice.
fn store_pins() (r: Result<[StoreObj], string>) {
    let dir: string = store_dir()?
    let pd: string = str_cat(dir, "/pins")
    let d = os_dir_open(pd)
    let pins: [StoreObj] = make([StoreObj], 16)
    let n: i64 = 0
    let id: [u8] = make([u8], 32)
    if d != 0 {
        while os_dir_next(d) {
            if d.name.len == 69 && d.name[64] == '.' && store_unhex(id, d.name[0..64]) {
                let kind: i64 = STORE_BLOB
                if d.name[65] == 't' {
                    mut kind = STORE_TREE
                }
                let fname: string = str_from(d.name)
                let p: string = format("{pd}/{fname}")
                let text: [u8] = os_read_file(p)
                let len: i64 = store_num(store_field(text, "len"))
                if text.len > 0 {
                    free(text)
                }
                str_free(p)
                str_free(fname)
                if n == pins.len {
                    let more: [StoreObj] = make([StoreObj], n * 2)
                    for i in 0..n {
                        mut more[i] = pins[i]
                    }
                    free(pins)
                    mut pins = more
                }
                mut pins[n] = store_obj(id, kind, len)
                mut n = n + 1
            }
        }
        os_dir_close(d)
    }
    free(id)
    str_free(pd)
    mut r = Ok(pins[..n])
}

// === The memo table ===

// The id of a call: the hash of the code (the program and the node), of
// where it ran when that counts (the processor, for code that computes
// with floats; "" otherwise), of the type of the value and of the n bytes
// of the value at p.  A key derivation of BLAKE3 of its own, so no object
// has the id of a call.
fn memo_key(code: string, at: string, type_text: string, p: i64, n: i64) (k: StoreObj) {
    let b = make(Buf)
    buf_init(b, 256 + n)
    buf_str(b, code)
    buf_byte(b, 0)
    buf_str(b, at)
    buf_byte(b, 0)
    buf_str(b, type_text)
    buf_byte(b, 0)
    if n > 0 {
        buf_add(b, view([u8], p, n))
    }
    let id: [u8] = make([u8], 32)
    blake3_derive_key(id, "alang store 2026-12 call", buf_view(b))
    mut k = store_obj(id, STORE_BLOB, 0)
    free(id)
    buf_free(b)
    free(b)
}

// The text of a record.
fn store_memo_text(m: Memo) (b: *Buf) {
    mut b = make(Buf)
    buf_init(b, 512)
    let hex: string = store_hex(m.result)
    buf_format(b, "alang-memo 1\nresult {hex}\nlen {m.result.len}\n")
    str_free(hex)
    if m.data.len > 0 {
        buf_str(b, "data ")
        for c in m.data {
            buf_byte(b, store_hex_digit(c >> 4))
            buf_byte(b, store_hex_digit(c & 15))
        }
        buf_byte(b, '\n')
    }
    for o in m.refs {
        let oh: string = store_hex(o)
        let kind: string = "blob"
        if o.kind == STORE_TREE {
            mut kind = "tree"
        }
        buf_format(b, "ref {oh} {kind} {o.len}\n")
        str_free(oh)
    }
    buf_format(b, "code {m.code}\nby {m.by}\ntime {m.time}\ntook {m.took}\nused {m.used}\nend\n")
}

// The record of the call key as its file has it; an Err when there is
// none, or one that is not whole.
fn memo_read(key: StoreObj) (r: Result<Memo, string>) {
    let dir: string = store_dir()?
    let p: string = store_path(dir, "memo", key, "")
    let text: [u8] = os_read_file(p)
    str_free(p)
    if text.len == 0 {
        return Err("no record of this call")
    }
    let id: [u8] = make([u8], 32)
    let m: Memo
    let fine: bool = store_ended(text) && store_unhex(id, store_field(text, "result"))
    if fine {
        mut m.key = key
        mut m.result = store_obj(id, STORE_BLOB, store_num(store_field(text, "len")))
        mut m.time = store_num(store_field(text, "time"))
        mut m.took = store_num(store_field(text, "took"))
        mut m.used = store_num(store_field(text, "used"))
        mut fine = m.result.len >= 0
    }
    if fine {
        // the bytes of the result, when the record holds them
        let hex: [u8] = store_field(text, "data")
        if hex.len > 0 {
            mut fine = hex.len == m.result.len * 2
            if fine {
                mut m.data = make([u8], m.result.len)
                for i in 0..m.data.len {
                    let hi: i64 = store_unhex_digit(hex[i * 2])
                    let lo: i64 = store_unhex_digit(hex[i * 2 + 1])
                    if hi < 0 || lo < 0 {
                        mut fine = false
                    } else {
                        mut m.data[i] = u8(hi * 16 + lo)
                    }
                }
                if !fine {
                    free(m.data)
                    mut m.data = hex[0..0]
                }
            }
        }
    }
    if fine {
        // the lines "ref HEX KIND N"
        let n: i64 = 0
        let at: i64 = 0
        while at < text.len {
            if at + 4 <= text.len && text[at] == 'r' && text[at + 1] == 'e' && text[at + 2] == 'f' && text[at + 3] == ' ' {
                mut n = n + 1
            }
            while at < text.len && text[at] != '\n' {
                mut at = at + 1
            }
            mut at = at + 1
        }
        mut m.refs = make([StoreObj], n)
        mut n = 0
        mut at = 0
        while at < text.len {
            let end: i64 = at
            while end < text.len && text[end] != '\n' {
                mut end = end + 1
            }
            if end - at >= 4 + 64 + 6 && text[at] == 'r' && text[at + 1] == 'e' && text[at + 2] == 'f' && text[at + 3] == ' ' {
                let kind: i64 = STORE_BLOB
                if text[at + 69] == 't' {
                    mut kind = STORE_TREE
                }
                if store_unhex(id, text[at + 4..at + 68]) && text[at + 68] == ' ' && text[at + 73] == ' ' {
                    mut m.refs[n] = store_obj(id, kind, store_num(text[at + 74..end]))
                    mut n = n + 1
                } else {
                    mut fine = false
                }
            }
            mut at = end + 1
        }
        if n != m.refs.len {
            mut fine = false
        }
        if !fine && m.refs.len > 0 {
            free(m.refs)
        }
        if !fine && m.data.len > 0 {
            free(m.data)
        }
    }
    if fine {
        mut m.code = str_from(store_field(text, "code"))
        mut m.by = str_from(store_field(text, "by"))
    }
    free(id)
    free(text)
    if !fine {
        return Err("the record of this call is not whole")
    }
    mut r = Ok(m)
}

// Gives back what a record holds.
fn memo_free(m: Memo) {
    if m.refs.len > 0 {
        free(m.refs)
    }
    if m.data.len > 0 {
        free(m.data)
    }
    if m.code != 0 {
        str_free(m.code)
    }
    if m.by != 0 {
        str_free(m.by)
    }
}

// The record m as the file of its call.
fn store_memo_write(m: Memo) (r: Result<bool, string>) {
    let dir: string = store_dir()?
    let p: string = store_path(dir, "memo", m.key, "")
    let b = store_memo_text(m)
    let w = store_write_file(dir, p, buf_ptr(b), buf_len(b), 420)
    buf_free(b)
    free(b)
    str_free(p)
    w?
    mut r = Ok(true)
}

// The record of the call key, when the call was done and what it gave is
// still here: its result, and every object that the result names.  An Err
// otherwise: the call is to be done.  A record that is taken notes the
// day, so that the collector keeps what is used.
fn memo_get(key: StoreObj) (r: Result<Memo, string>) {
    let m: Memo = memo_read(key)?
    let here: bool = m.data.len > 0 || store_has(m.result)
    for o in m.refs {
        if !store_has(o) {
            mut here = false
        }
    }
    if !here {
        memo_free(m)
        return Err("what this call gave is not in the store any more")
    }
    let now: i64 = __time_ns()
    if now - m.used > 86400 * 1000000000 {
        mut m.used = now
        // a record that cannot be written again is still a record
        if let Err(e) = store_memo_write(m) {
            str_free(e)
        }
    }
    mut r = Ok(m)
}

// The call key was done: it gave the blob result, which names the objects
// refs, the code is code, by did it and it took took nanoseconds.  data
// are the bytes of the result when the record is to hold them itself (at
// most MEMO_INLINE; store_blob_id gives their id), a slice of no elements
// when the blob is in the store.
fn memo_put(key: StoreObj, result: StoreObj, data: [u8], refs: [StoreObj], code: string, by: string, took: i64) (r: Result<bool, string>) {
    let m: Memo
    mut m.key = key
    mut m.result = result
    mut m.data = data
    mut m.refs = refs
    mut m.code = code
    mut m.by = by
    mut m.time = __time_ns()
    mut m.took = took
    mut m.used = m.time
    mut r = store_memo_write(m)
}

// The text of the record of the call key, as its file has it (a new
// slice): what another store can take with memo_take.  An Err when there
// is no whole record.
fn memo_text(key: StoreObj) (r: Result<[u8], string>) {
    let dir: string = store_dir()?
    let p: string = store_path(dir, "memo", key, "")
    let text: [u8] = os_read_file(p)
    str_free(p)
    if text.len == 0 {
        return Err("no record of this call")
    }
    if !store_ended(text) {
        free(text)
        return Err("no record of this call")
    }
    mut r = Ok(text)
}

// A record of the call key that another store had, as the text that
// memo_text gave there: it is the record of the call in this store from
// now on, when it is a record.  Whoever takes one trusts the store that
// it came from: a record says what a call gave, and nothing here can
// check that.
fn memo_take(key: StoreObj, text: [u8]) (r: Result<bool, string>) {
    let dir: string = store_dir()?
    let head: [u8] = str_bytes("alang-memo 1\n")
    let fine: bool = text.len > head.len && text.len <= 16777216 && store_ended(text)
    if fine {
        for i in 0..head.len {
            if text[i] != head[i] {
                mut fine = false
            }
        }
    }
    if !fine {
        return Err("not a record of the memo table")
    }
    let p: string = store_path(dir, "memo", key, "")
    store_write_file(dir, p, i64(text.ptr), text.len, 420)?
    match memo_read(key) {
        Ok(m) => { memo_free(m) },
        Err(e) => {
            os_remove(p)
            str_free(p)
            return Err(e)
        },
    }
    str_free(p)
    mut r = Ok(true)
}

// The record of the call key is taken away: true when there was one.
fn memo_drop(key: StoreObj) (r: bool) {
    mut r = false
    if let Ok(dir) = store_dir() {
        let p: string = store_path(dir, "memo", key, "")
        mut r = os_remove(p) >= 0
        str_free(p)
    }
}

// The records of the table, in a new slice (memo_free gives each back,
// and free the slice when it has elements), in the order of the folder.
fn memo_list() (r: Result<[Memo], string>) {
    let dir: string = store_dir()?
    let md: string = str_cat(dir, "/memo")
    let all: [Memo] = make([Memo], 64)
    let n: i64 = 0
    let id: [u8] = make([u8], 32)
    let top = os_dir_open(md)
    if top != 0 {
        while os_dir_next(top) {
            if top.name.len == 2 {
                let a: string = str_from(top.name)
                let sd: string = format("{md}/{a}")
                let d = os_dir_open(sd)
                if d != 0 {
                    while os_dir_next(d) {
                        let fname: string = str_from(d.name)
                        let hex: string = format("{a}{fname}")
                        if store_unhex(id, str_bytes(hex)) {
                            if let Ok(m) = memo_read(store_obj(id, STORE_BLOB, 0)) {
                                if n == all.len {
                                    let more: [Memo] = make([Memo], n * 2)
                                    for i in 0..n {
                                        mut more[i] = all[i]
                                    }
                                    free(all)
                                    mut all = more
                                }
                                mut all[n] = m
                                mut n = n + 1
                            }
                        }
                        str_free(hex)
                        str_free(fname)
                    }
                    os_dir_close(d)
                }
                str_free(sd)
                str_free(a)
            }
        }
        os_dir_close(top)
    }
    free(id)
    str_free(md)
    // a slice of its own size, which free gives back
    let out: [Memo] = make([Memo], n)
    for i in 0..n {
        mut out[i] = all[i]
    }
    free(all)
    mut r = Ok(out)
}

// The processor of this machine as a text, "aarch64 Apple M5 Max": a part
// of the key of a call whose code computes with floats, since the vector
// instructions of two processors may differ in the last bits of a float.
// On a Mac the name of the chip also names its GPU.  The same string at
// every call.
fn store_processor() (s: string) {
    if g_store_cpu != 0 {
        return g_store_cpu
    }
    let os: i64 = __target_os()
    let arch: string = "aarch64"
    if __target_cpu() == TARGET_X86_64 {
        mut arch = "x86-64"
    } else if __target_cpu() == TARGET_WASM {
        mut arch = "wasm"
    }
    let name: string = 0
    if os == TARGET_MACOS || os == TARGET_FREEBSD {
        // sysctlbyname: 274 on macOS, 570 on FreeBSD
        let key: string = "machdep.cpu.brand_string"
        let nr: i64 = 274
        if os == TARGET_FREEBSD {
            mut key = "hw.model"
            mut nr = 570
        }
        let buf: [u8] = make([u8], 256)
        let len: i64 = __alloca(8)
        __mem_store(len, 255)
        if __syscall(nr, key, str_len(key), buf.ptr, len, 0, 0) >= 0 {
            let n: i64 = __mem_load(len)
            while n > 0 && buf[n - 1] == 0 {
                mut n = n - 1
            }
            if n > 0 && n < 256 {
                mut name = str_from(buf[..n])
            }
        }
        free(buf)
    } else if os == TARGET_LINUX {
        // the first "model name" of /proc/cpuinfo, or the implementer and
        // the part of an Arm processor (the file says no size: its first
        // 16 KiB are read as they come)
        let room: [u8] = make([u8], 16384)
        let got: i64 = 0
        let fd: i64 = os_open("/proc/cpuinfo")
        if fd >= 0 {
            let k: i64 = 1
            while k > 0 && got < room.len {
                mut k = os_read(fd, room[got..])
                if k > 0 {
                    mut got = got + k
                }
            }
            os_close(fd)
        }
        let text: [u8] = room[..got]
        for want in ["model name", "CPU implementer", "CPU part"] {
            let w: [u8] = str_bytes(want)
            let at: i64 = 0
            let found: bool = false
            while at < text.len && !found {
                let end: i64 = at
                while end < text.len && text[end] != '\n' {
                    mut end = end + 1
                }
                let same: bool = end - at > w.len
                if same {
                    for i in 0..w.len {
                        if text[at + i] != w[i] {
                            mut same = false
                        }
                    }
                }
                if same {
                    let from: i64 = at + w.len
                    while from < end && (text[from] == ' ' || text[from] == '\t' || text[from] == ':') {
                        mut from = from + 1
                    }
                    if from < end && (name == 0 || w[0] == 'C') {
                        let part: string = str_from(text[from..end])
                        if name == 0 {
                            mut name = part
                        } else {
                            let both: string = format("{name} {part}")
                            str_free(name)
                            str_free(part)
                            mut name = both
                        }
                    }
                    mut found = true
                }
                mut at = end + 1
            }
        }
        free(room)
    }
    if name == 0 {
        mut g_store_cpu = str_cat(arch, "")
    } else {
        mut g_store_cpu = format("{arch} {name}")
        str_free(name)
    }
    mut s = g_store_cpu
}

// === The collector ===

// The key of an object among the marks: its id and its kind (a new
// string).
fn store_mark_key(o: StoreObj) (k: string) {
    let hex: string = store_hex(o)
    mut k = str_cat(hex, store_suffix(o.kind))
    str_free(hex)
}

// o is marked, and when it is a tree that is here, everything it
// reaches.
fn store_mark(marks: *Set<string>, o: StoreObj) {
    if o.kind == STORE_NONE {
        return
    }
    let k: string = store_mark_key(o)
    if !marks.add(k) {
        str_free(k)
        return
    }
    if o.kind == STORE_TREE {
        if let Ok(t) = store_tree_read(o) {
            for i in 0..t.n {
                store_mark(marks, t.entries[i].obj)
            }
            t.free()
        }
    }
}

// The collector: every object that no name holds, or held in the last
// keep_days days, no pin holds and no memo record of a call that was used
// in those days names, directly or through trees, is taken away when it
// is older than grace_s seconds.  Old versions of names go too, the memo
// records that nobody used in those days or whose objects are gone, and
// what was left in tmp/.  With dry nothing is taken away: the result says
// what would be.
fn store_gc(keep_days: i64, grace_s: i64, dry: bool) (r: Result<StoreGc, string>) {
    let dir: string = store_dir()?
    let now: i64 = __time_ns()
    let keep_from: i64 = now - keep_days * 86400 * 1000000000
    let old: i64 = now - grace_s * 1000000000
    let g: StoreGc
    let marks: *Set<string> = Set::new()
    // the roots: names and their history, pins
    let names: [string] = name_list()?
    for name in names {
        let nd: string = store_name_dir(dir, name)
        let log: [StoreName] = name_log(name)?
        for i in 0..log.len {
            // a version counts until the next one is older than the days
            // to keep: until then it was what the name held
            let until: i64 = now
            if i + 1 < log.len {
                mut until = log[i + 1].time
            }
            if until >= keep_from {
                store_mark(marks, log[i].obj)
            } else {
                mut g.versions = g.versions + 1
                if !dry {
                    let v: i64 = log[i].version
                    let vp: string = format("{nd}/{v}")
                    os_remove(vp)
                    str_free(vp)
                }
            }
        }
        str_free(nd)
    }
    let pins: [StoreObj] = store_pins()?
    for p in pins {
        store_mark(marks, p)
    }
    // the memo records of calls that were used in those days, whose
    // objects are here; the others go
    let records: [Memo] = memo_list()?
    for m in records {
        let stays: bool = m.used >= keep_from && (m.data.len > 0 || store_has(m.result))
        for o in m.refs {
            if !store_has(o) {
                mut stays = false
            }
        }
        if stays {
            if m.data.len == 0 {
                store_mark(marks, m.result)
            }
            for o in m.refs {
                store_mark(marks, o)
            }
        } else {
            mut g.records = g.records + 1
            if !dry {
                memo_drop(m.key)
            }
        }
        memo_free(m)
    }
    if records.len > 0 {
        free(records)
    }
    // the objects
    let od: string = str_cat(dir, "/objects")
    let top = os_dir_open(od)
    let id: [u8] = make([u8], 32)
    if top != 0 {
        while os_dir_next(top) {
            if top.name.len == 2 {
                let a: string = str_from(top.name)
                let sd: string = format("{od}/{a}")
                let d = os_dir_open(sd)
                if d != 0 {
                    while os_dir_next(d) {
                        let fname: string = str_from(d.name)
                        let hex: string = format("{a}{fname}")
                        let hb: [u8] = str_bytes(hex)
                        if hb.len >= 64 && store_unhex(id, hb[0..64]) {
                            let suffix: [u8] = hb[64..]
                            let kind: i64 = STORE_BLOB
                            if suffix.len == 5 && suffix[1] == 't' {
                                mut kind = STORE_TREE
                            }
                            let o: StoreObj = store_obj(id, kind, 0)
                            let k: string = store_mark_key(o)
                            let fp: string = format("{sd}/{fname}")
                            let fd: i64 = os_open(fp)
                            let size: i64 = 0
                            let time: i64 = now
                            if fd >= 0 {
                                mut size = os_size(fd)
                                mut time = store_file_time(fd)
                                os_close(fd)
                            }
                            let stays: bool = marks.has(k) || time > old
                            let link: bool = suffix.len == 5 && suffix[1] == 'l'
                            if link && !marks.has(k) {
                                // a link stays while its file is as it was
                                mut size = 0
                                mut stays = false
                                let text: [u8] = os_read_file(fp)
                                let lo: StoreObj = store_obj(id, STORE_BLOB, store_num(store_field(text, "len")))
                                if text.len > 0 {
                                    free(text)
                                }
                                mut stays = store_has(lo)
                            }
                            if stays {
                                if suffix.len == 0 || kind == STORE_TREE || link {
                                    mut g.kept = g.kept + 1
                                }
                            } else {
                                if suffix.len == 0 || kind == STORE_TREE || link {
                                    mut g.removed = g.removed + 1
                                }
                                mut g.bytes = g.bytes + size
                                if !dry {
                                    os_remove(fp)
                                }
                                if suffix.len == 0 || link {
                                    // its outboard, unless a blob of the
                                    // same id stays
                                    let other: string = ".link"
                                    if link {
                                        mut other = ""
                                    }
                                    let op: string = store_path(dir, "objects", o, other)
                                    if !store_exists(op) {
                                        let bp: string = store_path(dir, "outboard", o, "")
                                        let bfd: i64 = os_open(bp)
                                        if bfd >= 0 {
                                            mut g.bytes = g.bytes + os_size(bfd)
                                            os_close(bfd)
                                            if !dry {
                                                os_remove(bp)
                                            }
                                        }
                                        str_free(bp)
                                    }
                                    str_free(op)
                                }
                            }
                            str_free(k)
                            str_free(fp)
                        }
                        str_free(hex)
                        str_free(fname)
                    }
                    os_dir_close(d)
                }
                str_free(sd)
                str_free(a)
            }
        }
        os_dir_close(top)
    }
    // what was left in tmp/
    let td: string = str_cat(dir, "/tmp")
    let tmp = os_dir_open(td)
    if tmp != 0 {
        while os_dir_next(tmp) {
            let fname: string = str_from(tmp.name)
            let fp: string = format("{td}/{fname}")
            let fd: i64 = os_open(fp)
            if fd >= 0 {
                let time: i64 = store_file_time(fd)
                let size: i64 = os_size(fd)
                os_close(fd)
                if time <= old {
                    mut g.bytes = g.bytes + size
                    if !dry {
                        os_remove(fp)
                    }
                }
            }
            str_free(fp)
            str_free(fname)
        }
        os_dir_close(tmp)
    }
    free(id)
    str_free(od)
    str_free(td)
    marks.free()
    mut r = Ok(g)
}

// === Objects between machines ===
//
// A piece is how the bytes of an object travel: 8 bytes "alpiece1", the
// bytes of the whole object (8 bytes), the first group of the piece and
// one more than its last (8 each; a group is 64 KiB), the bytes of its
// nodes (8), then the nodes (blake3_proof: what proves these groups
// against the id) and the bytes of the groups.  A piece that is the whole
// object needs no nodes: its bytes are hashed.  Whoever gets a piece
// checks it against the id and trusts nothing else.

// n bytes from src to dst.
fn store_copy(dst: i64, src: i64, n: i64) {
    let i: i64 = 0
    while i + 8 <= n {
        __mem_store(dst + i, __mem_load(src + i))
        mut i = i + 8
    }
    while i < n {
        __byte_store(dst, i, __byte_load(src, i))
        mut i = i + 1
    }
}

// The 8 bytes of v at p.
fn store_put_word(p: [u8], v: i64) {
    for i in 0..8 {
        mut p[i] = u8((v >> (8 * i)) & 255)
    }
}

// The piece with the groups ga..gb of the object o, which is whole on
// this machine, in new memory; gb above the last group means up to it.
// The length of a blob is read from the store when o.len is -1.
fn store_piece(o: StoreObj, ga: i64, gb: i64) (r: Result<[u8], string>) {
    let dir: string = store_dir()?
    let at: StoreAt = store_locate(o, false)?
    let hex: string = store_hex(o)
    let size: i64 = o.len
    let base: i64 = 0
    let text: [u8] = make([u8], 0)
    if o.kind == STORE_TREE {
        mut text = os_read_file(at.path)
        mut size = text.len
        mut base = i64(text.ptr)
    } else {
        mut base = store_map(o, at)?
    }
    str_free(at.path)
    let g: i64 = blake3_groups(size)
    let last: i64 = gb
    if last > g {
        mut last = g
    }
    if ga < 0 || ga >= last {
        return Err(format("the object {hex} has no groups {ga} to {gb}"))
    }
    let from: i64 = ga * B3_GROUP
    let to: i64 = last * B3_GROUP
    if to > size {
        mut to = size
    }
    // the nodes, unless the piece is the whole object
    let nn: i64 = 0
    let ob: [u8] = make([u8], 0)
    let ob_size: i64 = 0
    if g > 1 && (ga != 0 || last != g) {
        let op: string = store_path(dir, "outboard", o, "")
        let fd: i64 = os_open(op)
        str_free(op)
        if fd >= 0 {
            mut ob_size = os_size(fd)
            if ob_size == (g - 1) * 64 {
                mut ob = view([u8], __os_map_file(fd, ob_size), ob_size)
            }
            os_close(fd)
        }
        if ob.len == 0 {
            return Err(format("the object {hex} has no hash tree on this machine"))
        }
        mut nn = blake3_proof(make([u8], 0), ob, g, ga, last)
    }
    let piece: [u8] = make([u8], STORE_PIECE_HEAD + nn + to - from)
    let magic: [u8] = str_bytes("alpiece1")
    for i in 0..8 {
        mut piece[i] = magic[i]
    }
    store_put_word(piece[8..16], size)
    store_put_word(piece[16..24], ga)
    store_put_word(piece[24..32], last)
    store_put_word(piece[32..40], nn)
    if nn > 0 {
        let wrote: i64 = blake3_proof(piece[STORE_PIECE_HEAD..STORE_PIECE_HEAD + nn], ob, g, ga, last)
        __os_release(i64(ob.ptr), ob_size)
    }
    store_copy(i64(piece.ptr) + STORE_PIECE_HEAD + nn, base + from, to - from)
    if o.kind == STORE_TREE {
        if text.len > 0 {
            free(text)
        }
    } else {
        store_unmap(o)
    }
    str_free(hex)
    mut r = Ok(piece)
}

// The file of the groups that an object being fetched has: one byte for
// each group, 1 when it is there (a new string).
fn store_have_path(dir: string, o: StoreObj) (p: string) {
    mut p = store_path(dir, "objects", o, ".have")
}

// Which groups of the blob o, which is being fetched, are on this
// machine: one byte for each group, 1 when it is there, in a new slice;
// an empty slice when nothing of it is here (or all of it).
fn store_have(o: StoreObj) (have: [u8]) {
    mut have = make([u8], 0)
    let got = store_dir()
    if let Ok(dir) = got {
        let hp: string = store_have_path(dir, o)
        mut have = os_read_file(hp)
        str_free(hp)
    }
}

// true when the groups ga..gb of the blob o are on this machine: the
// whole object, or those groups of one that is being fetched.
fn store_has_groups(o: StoreObj, ga: i64, gb: i64) (r: bool) {
    mut r = store_has(o)
    if r || o.kind != STORE_BLOB {
        return
    }
    let got = store_dir()
    if let Ok(dir) = got {
        let hp: string = store_have_path(dir, o)
        let have: [u8] = os_read_file(hp)
        str_free(hp)
        if have.len >= gb && ga >= 0 && ga < gb {
            mut r = true
            for i in ga..gb {
                if have[i] != 1 {
                    mut r = false
                }
            }
        }
        if have.len > 0 {
            free(have)
        }
    }
}

// A piece that came from another machine for the object o: checked
// against the id of o, and when it holds, its groups are in the store.
// true when the object is whole here after it, false when groups are
// still missing.  The length of a blob may be -1 for "what the piece
// says" (the id fixes it); of a tree it is the entries.
fn store_take_piece(o: StoreObj, piece: [u8]) (r: Result<bool, string>) {
    let dir: string = store_dir()?
    let hex: string = store_hex(o)
    let bad: string = format("a piece of the object {hex} is not in the form of one")
    if piece.len < STORE_PIECE_HEAD {
        return Err(bad)
    }
    let magic: [u8] = str_bytes("alpiece1")
    for i in 0..8 {
        if piece[i] != magic[i] {
            return Err(bad)
        }
    }
    let size: i64 = i64(store_word(piece[8..16]))
    let ga: i64 = i64(store_word(piece[16..24]))
    let gb: i64 = i64(store_word(piece[24..32]))
    let nn: i64 = i64(store_word(piece[32..40]))
    if size < 0 || size > (1 << 46) || nn < 0 || nn % 64 != 0 || nn > piece.len - STORE_PIECE_HEAD {
        return Err(bad)
    }
    let g: i64 = blake3_groups(size)
    if ga < 0 || ga >= gb || gb > g {
        return Err(bad)
    }
    let from: i64 = ga * B3_GROUP
    let to: i64 = gb * B3_GROUP
    if to > size {
        mut to = size
    }
    let data: [u8] = piece[STORE_PIECE_HEAD + nn..]
    if data.len != to - from {
        return Err(bad)
    }
    let want: StoreObj = o
    if o.kind == STORE_BLOB {
        if o.len >= 0 && o.len != size {
            return Err(format("the object {hex} has {o.len} bytes, and the piece is of one of {size}"))
        }
        mut want.len = size
    }
    // the check: nothing but the id is trusted
    let key: [u32] = make([u32], 8)
    let flags: i64 = store_mode(key, o.kind)
    let id: [u8] = make([u8], 32)
    store_id_bytes(id, o)
    let fine: bool = false
    let whole: bool = ga == 0 && gb == g
    if whole && nn == 0 {
        let got: [u8] = make([u8], 32)
        blake3_tree(got, view([u8], 0, 0), i64(data.ptr), data.len, key, flags)
        mut fine = true
        for i in 0..32 {
            if got[i] != id[i] {
                mut fine = false
            }
        }
        free(got)
    } else {
        mut fine = blake3_range_ok(id, size, ga, gb, piece[STORE_PIECE_HEAD..STORE_PIECE_HEAD + nn], i64(data.ptr), key, flags)
    }
    free(key)
    free(id)
    if !fine {
        return Err(format("the bytes do not have the id {hex}: a piece of it is refused"))
    }
    str_free(bad)
    if store_has(want) {
        return Ok(true)
    }
    if whole {
        if o.kind == STORE_TREE {
            let t: StoreObj = store_put_tree(data, o.len)?
        } else {
            let b: StoreObj = store_put_bytes(i64(data.ptr), data.len)?
        }
        return Ok(true)
    }
    if o.kind != STORE_BLOB {
        return Err(format("the tree {hex} comes whole or not at all"))
    }
    // a part of a blob: into the file of the object that is being fetched
    let pp: string = store_path(dir, "objects", want, ".part")
    store_path_dir(pp)
    let fd: i64 = os_open_rw(pp)
    if fd < 0 {
        mut fd = os_create_new(pp)
        if fd == -17 {
            mut fd = os_open_rw(pp)
        }
    }
    if fd < 0 {
        return Err(format("the store cannot write {pp} (error {fd})"))
    }
    let e: i64 = 0
    if os_size(fd) != size {
        mut e = os_truncate(fd, size)
    }
    if e >= 0 {
        mut e = os_seek_to(fd, from)
    }
    if e >= 0 {
        mut e = os_write_all(fd, data)
    }
    os_close(fd)
    if e < 0 {
        return Err(format("the store cannot write {pp} (error {e})"))
    }
    // which groups are there now
    let hp: string = store_have_path(dir, want)
    let have: [u8] = os_read_file(hp)
    if have.len != g {
        if have.len > 0 {
            free(have)
        }
        mut have = make([u8], g)
    }
    let missing: i64 = 0
    for i in 0..g {
        if i >= ga && i < gb {
            mut have[i] = 1
        }
        if have[i] != 1 {
            mut missing = missing + 1
        }
    }
    if missing > 0 {
        let w: i64 = os_write_file(hp, have)
        free(have)
        str_free(hp)
        str_free(pp)
        if w < 0 {
            return Err(format("the store cannot note the groups of {hex} (error {w})"))
        }
        return Ok(false)
    }
    free(have)
    // every group is there: the whole file once more against the id, with
    // its hash tree, and then it is an object like any other
    let mfd: i64 = os_open(pp)
    let addr: i64 = __os_map_file(mfd, size)
    os_close(mfd)
    let key2: [u32] = make([u32], 8)
    let flags2: i64 = blake3_mode_plain(key2)
    let id2: [u8] = make([u8], 32)
    let ob: [u8] = make([u8], blake3_outboard_size(size))
    blake3_tree(id2, ob, addr, size, key2, flags2)
    __os_release(addr, size)
    let got2: StoreObj = store_obj(id2, STORE_BLOB, size)
    free(key2)
    free(id2)
    if !store_same(got2, want) {
        os_remove(pp)
        os_remove(hp)
        return Err(format("the bytes do not have the id {hex}: the object that was fetched is dropped"))
    }
    let op: string = store_path(dir, "outboard", want, "")
    store_write_file(dir, op, i64(ob.ptr), ob.len, 292)?
    str_free(op)
    free(ob)
    let final: string = store_path(dir, "objects", want, "")
    let re: i64 = os_rename(pp, final)
    os_remove(hp)
    str_free(hp)
    str_free(pp)
    if re < 0 {
        return Err(format("the store cannot make {final} (error {re})"))
    }
    str_free(final)
    mut r = Ok(true)
}

// The object o is not on this machine: the daemon that runs this program
// is asked to fetch the groups that hold its bytes from..to (the whole
// object when to is 0) from the machine that has it.  The daemon gives a
// program that it runs for a graph its address and a key in the
// environment (ALANG_STORE_DAEMON, ALANG_STORE_KEY); a program without
// them has the objects of this machine only.  The call waits for the
// answer, and with it the thread: Ok(0) when the bytes are in the store.
fn store_far(o: StoreObj, from: i64, to: i64) (r: Result<i64, string>) {
    let hex: string = store_hex(o)
    let daemon: string = os_env("ALANG_STORE_DAEMON")
    let key: string = os_env("ALANG_STORE_KEY")
    if daemon == 0 || key == 0 {
        return Err(format("the object {hex} is not in this store"))
    }
    // ADDRESS:PORT, an IPv6 address in brackets
    let d: [u8] = str_bytes(daemon)
    let colon: i64 = d.len
    while colon > 0 && d[colon - 1] != ':' {
        mut colon = colon - 1
    }
    let port: i64 = store_num(d[colon..])
    let host: [u8] = d[..0]
    if colon > 1 {
        mut host = d[..colon - 1]
        if host.len > 2 && host[0] == '[' {
            mut host = host[1..host.len - 1]
        }
    }
    let ip = make(NetIp)
    if port <= 0 || net_ip_parse(host, ip) < 0 {
        return Err(format("ALANG_STORE_DAEMON is no address of a daemon: {daemon}"))
    }
    let fd: i64 = net_connect(ip, port)
    free(ip)
    let fine: bool = fd >= 0
    if fine {
        mut fine = net_wait(fd, 4, 10000) && net_connected(fd) == 0
    }
    if !fine {
        if fd >= 0 {
            net_close(fd)
        }
        return Err(format("the object {hex} is not in this store, and the daemon at {daemon} does not answer"))
    }
    let kind: string = "b"
    if o.kind == STORE_TREE {
        mut kind = "t"
    }
    let q: string = format("POST /v1/store/fetch?id={hex}&kind={kind}&len={o.len}&from={from}&to={to} HTTP/1.1\r\nHost: dfvmd\r\nAuthorization: Bearer {key}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
    let qb: [u8] = str_bytes(q)
    let sent: i64 = 0
    while fine && sent < qb.len {
        let k: i64 = net_send(fd, i64(qb.ptr) + sent, qb.len - sent)
        if k > 0 {
            mut sent = sent + k
        } else if net_again(k) == 1 {
            mut fine = net_wait(fd, 4, 10000)
        } else {
            mut fine = false
        }
    }
    str_free(q)
    // the answer: a status line, and a text when it is no 200
    let b = make(Buf)
    buf_init(b, 1024)
    let go: bool = fine
    while go {
        // a large object from a far machine takes its time
        if !net_wait(fd, 1, 3600000) {
            mut go = false
            mut fine = false
        } else {
            buf_need(b, 1024)
            let k: i64 = net_recv(fd, buf_ptr(b) + buf_len(b), 1024)
            if k > 0 {
                mut b.len = b.len + k
            } else if net_again(k) == 0 {
                mut go = false
            }
        }
    }
    net_close(fd)
    let ans: [u8] = buf_view(b)
    if !fine || ans.len < 12 {
        buf_free(b)
        return Err(format("the object {hex} is not in this store, and the daemon at {daemon} gave no answer"))
    }
    if ans[9] == '2' && ans[10] == '0' && ans[11] == '0' {
        buf_free(b)
        free(b)
        str_free(hex)
        return Ok(0)
    }
    // {"error":"TEXT"}
    let at: i64 = 0
    let text: [u8] = ans[..0]
    while at + 9 < ans.len && text.len == 0 {
        if ans[at] == '"' && ans[at + 1] == 'e' && ans[at + 6] == '"' && ans[at + 7] == ':' && ans[at + 8] == '"' {
            let end: i64 = at + 9
            while end < ans.len && ans[end] != '"' {
                mut end = end + 1
            }
            mut text = ans[at + 9..end]
        }
        mut at = at + 1
    }
    let why: string = str_from(text)
    mut r = Err(format("the object {hex} is not in this store, and its daemon says: {why}"))
    buf_free(b)
    free(b)
}

// The object o goes from this store at once: its file, and the hash tree
// of a blob; true when it was here.  This is for an object that nobody
// but its maker can name, whose bytes no other program would write (a
// part of the record of a daemon, with the daemon's own mark in front).
// For every other object the collector is the way: a name, a tree or a
// pin of somebody else may hold the same bytes.
fn store_remove(o: StoreObj) (r: bool) {
    mut r = false
    if let Ok(dir) = store_dir() {
        let p: string = store_path(dir, "objects", o, store_suffix(o.kind))
        mut r = os_remove(p) >= 0
        str_free(p)
        if o.kind == STORE_BLOB {
            let bp: string = store_path(dir, "outboard", o, "")
            os_remove(bp)
            str_free(bp)
        }
    }
}

// === Finding an object by a text ===

// The object of the id (32 bytes) that is in this store, of either kind;
// its length is read from the store.
fn store_by_id(id: [u8]) (r: Result<StoreObj, string>) {
    let dir: string = store_dir()?
    let o: StoreObj = store_obj(id, STORE_BLOB, 0)
    let p: string = store_path(dir, "objects", o, "")
    let fd: i64 = os_open(p)
    str_free(p)
    if fd >= 0 {
        mut o.len = os_size(fd)
        os_close(fd)
        return Ok(o)
    }
    let lp: string = store_path(dir, "objects", o, ".link")
    let text: [u8] = os_read_file(lp)
    str_free(lp)
    if text.len > 0 {
        mut o.len = store_num(store_field(text, "len"))
        free(text)
        if o.len >= 0 {
            return Ok(o)
        }
    }
    mut o.kind = STORE_TREE
    if let Ok(t) = store_tree_read(o) {
        mut o.len = t.total
        t.free()
        return Ok(o)
    }
    let hex: string = store_hex(o)
    mut r = Err(format("the object {hex} is not in this store"))
}

// The object that a text names: an id in hex (64 digits), a name of the
// store, or a name and the way from its tree to an entry below it, with
// "/" between ("models/demo/config.json": the entry config.json of the
// tree that the name models/demo holds).
fn store_find(what: string) (r: Result<StoreObj, string>) {
    let w: [u8] = str_bytes(what)
    let id: [u8] = make([u8], 32)
    if store_unhex(id, w) {
        mut r = store_by_id(id)
        free(id)
        return
    }
    free(id)
    // the longest start of the text that is a name
    let n: i64 = w.len
    while n > 0 {
        if n == w.len || w[n] == '/' {
            let name: string = str_part(what, 0, n)
            let got: StoreName = name_get(name)?
            str_free(name)
            if got.version > 0 && got.obj.kind != STORE_NONE {
                // the rest: entries, one below the other
                let o: StoreObj = got.obj
                let at: i64 = n + 1
                while at < w.len {
                    let end: i64 = at
                    while end < w.len && w[end] != '/' {
                        mut end = end + 1
                    }
                    if o.kind != STORE_TREE {
                        return Err(format("{what}: no tree on the way"))
                    }
                    let t: *Tree = store_tree_read(o)?
                    let part: string = str_part(what, at, end)
                    let e: TreeEntry = t.get(part)?
                    mut o = e.obj
                    str_free(part)
                    t.free()
                    mut at = end + 1
                }
                return Ok(o)
            }
        }
        mut n = n - 1
    }
    mut r = Err(format("the store has no name {what}"))
}

// true when the path is a folder (also through a link).
fn store_is_dir(path: string) (r: bool) {
    mut r = false
    let fd: i64 = os_open(path)
    if fd < 0 {
        return
    }
    // the kind of the file in st_mode: at +4 of struct stat on macOS (2
    // bytes), +24 on Linux x86-64 and FreeBSD, +16 on Linux aarch64
    let st: i64 = __alloca(256)
    let os: i64 = __target_os()
    let nr: i64 = 339
    let off: i64 = 4
    if os == TARGET_LINUX {
        mut off = 16
        mut nr = 80
        if __target_cpu() == TARGET_X86_64 {
            mut nr = 5
            mut off = 24
        }
    } else if os == TARGET_FREEBSD {
        mut nr = 551
        mut off = 24
    }
    if __syscall(nr, fd, st) >= 0 {
        let mode: i64 = __byte_load(st, off) | (__byte_load(st, off + 1) << 8)
        mut r = (mode & 61440) == 16384
    }
    os_close(fd)
}

// === Checks ===

// true when the bytes of the object o on this machine have its id: they
// are read and hashed.
fn store_check(o: StoreObj) (r: Result<bool, string>) {
    let at: StoreAt = store_locate(o, false)?
    let key: [u32] = make([u32], 8)
    let flags: i64 = store_mode(key, o.kind)
    let id: [u8] = make([u8], 32)
    if o.kind == STORE_TREE {
        // the length of a tree is its entries: its bytes are the file
        let bytes: [u8] = os_read_file(at.path)
        blake3_tree(id, view([u8], 0, 0), i64(bytes.ptr), bytes.len, key, flags)
        if bytes.len > 0 {
            free(bytes)
        }
    } else {
        let p: i64 = store_map(o, at)?
        blake3_tree(id, view([u8], 0, 0), p, o.len, key, flags)
        store_unmap(o)
    }
    str_free(at.path)
    let got: StoreObj = store_obj(id, o.kind, o.len)
    free(key)
    free(id)
    mut r = Ok(store_same(got, o))
}
