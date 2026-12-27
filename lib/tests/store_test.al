// lib/tests/store_test.al: lib/store.al by commands on the standard
// input, one per line, for lib/tests/store_check.py.  The store is the
// folder of the variable ALANG_STORE.  Each command prints its lines; one
// that fails prints "error: MESSAGE".  An object is written KIND:ID:LEN
// or KIND:ID:LEN:TYPE (KIND b or t, ID in hex, TYPE a text without
// blanks).
//
//   put N SEED           N bytes made from SEED as a blob: its id
//   putf32 N             the floats 0, 1, ... N - 1: id and bytes
//   writer N SEED        the same bytes as put through a writer, in
//                        pieces: its id
//   view OBJ A B         the bytes A..B of a blob as a range of [u8]:
//                        their BLAKE3; with A and B 0 0 the whole view
//   f32 OBJ I            element I of a blob of floats, through range
//   has OBJ              true or false
//   expect OBJ TYPE      "fine" or the error
//   tree NAME=OBJ ...    a tree of these entries ("-" for an empty name):
//                        its id and entries
//   wide N OBJ           a tree of N entries e0, e1, ... of that object
//   read OBJ             the entries of a tree: "NAME KIND ID LEN TYPE"
//   at OBJ I, find OBJ NAME
//                        one entry of a tree
//   name NAME            what the name holds: "VERSION KIND ID LEN TYPE"
//   swap NAME VERSION OBJ   (OBJ "none" takes the name away)
//                        true or false
//   log NAME             the versions: "VERSION KIND ID LEN"
//   names                the names, in byte order
//   pin OBJ, unpin OBJ, pins
//   link PATH OFF LEN    a range of a file as a linked object: its id
//   replace PATH N SEED  another file at PATH, N bytes made from SEED,
//                        put there by a rename
//   piece OBJ GA GB FILE the piece of the groups GA..GB of an object, into
//                        FILE: its bytes
//   take OBJ FILE        the piece in FILE for an object: true (the object
//                        is whole now), false, or the error
//   groups OBJ GA GB     whether those groups are here: true or false
//   gc DAYS GRACE DRY    "kept removed bytes versions"
//   check OBJ            true or false
//   resolve TEXT         the object that store_find gives: KIND ID LEN
//   threads N            N threads that put, view and give back the same
//                        blobs at once: "fine"

import "lib/store.al"
import "lib/vec.al"

let g_in: [u8]
let g_at: i64 = 0

fn word() (r: [u8]) {
    while g_at < g_in.len && g_in[g_at] == ' ' {
        mut g_at = g_at + 1
    }
    let start: i64 = g_at
    while g_at < g_in.len && g_in[g_at] != ' ' && g_in[g_at] != '\n' {
        mut g_at = g_at + 1
    }
    mut r = g_in[start..g_at]
}

fn more() (r: bool) {
    while g_at < g_in.len && g_in[g_at] == ' ' {
        mut g_at = g_at + 1
    }
    mut r = g_at < g_in.len && g_in[g_at] != '\n'
}

fn text() (s: string) {
    mut s = str_from(word())
}

fn num() (r: i64) {
    mut r = store_num(word())
}

fn is(w: [u8], s: string) (r: bool) {
    mut r = w.len == str_len(s)
    for i in 0..w.len {
        if r && w[i] != str_at(s, i) { mut r = false }
    }
}

// n bytes made from the seed, as lib/tests/blake3_test.al makes them.
fn made(n: i64, seed: i64) (r: [u8]) {
    mut r = make([u8], n)
    let x: u64 = u64(seed) * 2 + 1
    for i in 0..n {
        mut x = x ^ (x << 13)
        mut x = x ^ (x >> 7)
        mut x = x ^ (x << 17)
        mut r[i] = u8(x & 255)
    }
}

// An object written KIND:ID:LEN[:TYPE].
fn obj_of(w: [u8]) (r: Result<StoreObj, string>) {
    if is(w, "none") {
        return Ok(store_nothing())
    }
    if w.len < 68 || w[1] != ':' || w[66] != ':' {
        return Err("not an object")
    }
    let id: [u8] = make([u8], 32)
    if !store_unhex(id, w[2..66]) {
        return Err("not an id")
    }
    let end: i64 = 67
    while end < w.len && w[end] != ':' {
        mut end = end + 1
    }
    let kind: i64 = STORE_BLOB
    if w[0] == 't' {
        mut kind = STORE_TREE
    }
    let o: StoreObj = store_obj(id, kind, store_num(w[67..end]))
    if end < w.len {
        let t: string = str_from(w[end + 1..])
        mut o = store_type(o, t)
    }
    mut r = Ok(o)
}

fn obj() (r: Result<StoreObj, string>) {
    mut r = obj_of(word())
}

fn kind_of(o: StoreObj) (s: string) {
    mut s = "b"
    if o.kind == STORE_TREE {
        mut s = "t"
    } else if o.kind == STORE_NONE {
        mut s = "n"
    }
}

fn type_of(o: StoreObj) (s: string) {
    mut s = "-"
    if store_typed(o) {
        mut s = store_hex4(o.t0, o.t1, o.t2, o.t3)
    }
}

fn show_entry(e: TreeEntry) {
    let name: string = e.name
    if str_len(name) == 0 {
        mut name = "-"
    }
    let kind: string = kind_of(e.obj)
    let hex: string = store_hex(e.obj)
    let ty: string = type_of(e.obj)
    println(format("{name} {kind} {hex} {e.obj.len} {ty}"))
}

fn hash_hex(p: i64, n: i64) (s: string) {
    let d: [u8] = make([u8], 32)
    blake3(d, view([u8], p, n))
    let o: StoreObj = store_obj(d, STORE_BLOB, 0)
    mut s = store_hex(o)
}

fn threads(n: i64) (r: Result<i64, string>) {
    let bad = make(i64)
    let part = |start: i64, end: i64, ctx: i64| {
        for i in start..end {
            for turn in 0..20 {
                let data: [u8] = made(70000 + (i % 3) * 1000, i % 3)
                match store_put(data) {
                    Ok(a) => {
                        match a.view() {
                            Ok(v) => {
                                if v.len != data.len || v[data.len - 1] != data[data.len - 1] {
                                    atomic_add(bad, 1)
                                }
                                match a.range(100, 200) {
                                    Ok(p) => {
                                        if p[7] != data[107] { atomic_add(bad, 1) }
                                        a.done()
                                    },
                                    Err(e) => { atomic_add(bad, 1) }
                                }
                                a.done()
                            },
                            Err(e) => { atomic_add(bad, 1) }
                        }
                    },
                    Err(e) => { atomic_add(bad, 1) }
                }
                free(data)
            }
        }
    }
    par_set_workers(n)
    par_for(n, part, 0)
    if atomic_load(bad) != 0 {
        return Err("threads saw other bytes")
    }
    println("fine")
    mut r = Ok(0)
}

fn command(w: [u8]) (r: Result<i64, string>) {
    mut r = Ok(0)
    if is(w, "put") {
        let n: i64 = num()
        let data: [u8] = made(n, num())
        let a: Ref<u8> = store_put(data)?
        println(a.hex())
    } else if is(w, "putf32") {
        let n: i64 = num()
        let xs: [f32] = make([f32], n)
        for i in 0..n {
            mut xs[i] = i
        }
        let a: Ref<f32> = store_put(xs)?
        let hex: string = a.hex()
        println(format("{hex} {a.len}"))
    } else if is(w, "writer") {
        let n: i64 = num()
        let data: [u8] = made(n, num())
        let wr = store_writer()?
        let sizes: [i64] = [1, 70000, 65536, 0, 5, 131072, 100]
        let at: i64 = 0
        let k: i64 = 0
        while at < n {
            let m: i64 = sizes[k % sizes.len]
            if m > n - at {
                mut m = n - at
            }
            wr.write(data[at..at + m])?
            mut at = at + m
            mut k = k + 1
        }
        let a: Ref<u8> = wr.finish()?
        println(a.hex())
    } else if is(w, "view") {
        let o: StoreObj = obj()?
        let a: i64 = num()
        let b: i64 = num()
        let ref: Ref<u8> = o.blob()
        if a == 0 && b == 0 {
            let v: [u8] = ref.view()?
            println(hash_hex(i64(v.ptr), v.len))
        } else {
            let v: [u8] = ref.range(a, b)?
            println(hash_hex(i64(v.ptr), v.len))
        }
        ref.done()
    } else if is(w, "f32") {
        let o: StoreObj = obj()?
        let i: i64 = num()
        let ref: Ref<f32> = o.blob()
        let v: [f32] = ref.range(i, i + 1)?
        println(v[0])
        ref.done()
    } else if is(w, "has") {
        println(store_has(obj()?))
    } else if is(w, "expect") {
        let o: StoreObj = obj()?
        let fine: StoreObj = o.expect(text())?
        println("fine")
    } else if is(w, "tree") {
        let t = tree_new()
        while more() {
            let e: [u8] = word()
            let eq: i64 = 0
            while eq < e.len && e[eq] != '=' {
                mut eq = eq + 1
            }
            let name: string = str_from(e[..eq])
            if str_eq(name, "-") {
                mut name = ""
            }
            t.add(name, obj_of(e[eq + 1..])?)
        }
        let d: Ref<Tree> = t.finish()?
        let hex: string = d.hex()
        println(format("{hex} {d.len}"))
    } else if is(w, "wide") {
        let n: i64 = num()
        let o: StoreObj = obj()?
        let t = tree_new()
        for i in 0..n {
            let name: string = format("e{i}")
            t.add(name, o)
            str_free(name)
        }
        let d: Ref<Tree> = t.finish()?
        let hex: string = d.hex()
        println(format("{hex} {d.len}"))
    } else if is(w, "read") {
        let t: *Tree = store_tree_read(obj()?)?
        for i in 0..t.count() {
            show_entry(t.at(i)?)
        }
        t.free()
    } else if is(w, "at") {
        let t: *Tree = store_tree_read(obj()?)?
        show_entry(t.at(num())?)
        t.free()
    } else if is(w, "find") {
        let t: *Tree = store_tree_read(obj()?)?
        let name: string = text()
        show_entry(t.get(name)?)
        t.free()
    } else if is(w, "name") {
        let got: StoreName = name_get(text())?
        let kind: string = kind_of(got.obj)
        let hex: string = store_hex(got.obj)
        let ty: string = type_of(got.obj)
        println(format("{got.version} {kind} {hex} {got.obj.len} {ty}"))
    } else if is(w, "swap") {
        let name: string = text()
        let old: StoreName
        mut old.version = num()
        println(name_swap(name, old, obj()?)?)
    } else if is(w, "log") {
        let log: [StoreName] = name_log(text())?
        for v in log {
            let kind: string = kind_of(v.obj)
            let hex: string = store_hex(v.obj)
            println(format("{v.version} {kind} {hex} {v.obj.len}"))
        }
    } else if is(w, "names") {
        let names: [string] = name_list()?
        let v: *Vec<string> = Vec::from(names)
        v.sort(|a: string, b: string| str_cmp(a, b) < 0)
        for name in v.items() {
            println(name)
        }
    } else if is(w, "pin") {
        println(store_pin(obj()?)?)
    } else if is(w, "unpin") {
        println(store_unpin(obj()?)?)
    } else if is(w, "pins") {
        let pins: [StoreObj] = store_pins()?
        let v: *Vec<string> = Vec::new()
        for p in pins {
            let kind: string = kind_of(p)
            let hex: string = store_hex(p)
            v.push(format("{kind} {hex} {p.len}"))
        }
        v.sort(|a: string, b: string| str_cmp(a, b) < 0)
        for line in v.items() {
            println(line)
        }
    } else if is(w, "link") {
        let path: string = text()
        let off: i64 = num()
        let len: i64 = num()
        let lk = store_linker(path)?
        let o: StoreObj = lk.link(off, len)?
        lk.close()
        println(store_hex(o))
    } else if is(w, "replace") {
        let path: string = text()
        let n: i64 = num()
        let data: [u8] = made(n, num())
        let tmp: string = str_cat(path, ".new")
        os_write_file(tmp, data)
        println(os_rename(tmp, path))
    } else if is(w, "piece") {
        let o: StoreObj = obj()?
        let ga: i64 = num()
        let gb: i64 = num()
        let piece: [u8] = store_piece(o, ga, gb)?
        println(os_write_file(text(), piece))
    } else if is(w, "take") {
        let o: StoreObj = obj()?
        let piece: [u8] = os_read_file(text())
        println(store_take_piece(o, piece)?)
    } else if is(w, "groups") {
        let o: StoreObj = obj()?
        let ga: i64 = num()
        println(store_has_groups(o, ga, num()))
    } else if is(w, "gc") {
        let days: i64 = num()
        let grace: i64 = num()
        let g: StoreGc = store_gc(days, grace, num() == 1)?
        println(format("{g.kept} {g.removed} {g.bytes} {g.versions}"))
    } else if is(w, "check") {
        println(store_check(obj()?)?)
    } else if is(w, "resolve") {
        let o: StoreObj = store_find(text())?
        let kind: string = kind_of(o)
        let hex: string = store_hex(o)
        println(format("{kind} {hex} {o.len}"))
    } else if is(w, "threads") {
        threads(num())?
    } else if w.len > 0 {
        return Err("no such command")
    }
}

fn main() (r: i64) {
    let room: i64 = 1 << 22
    mut g_in = make([u8], room)
    let got: i64 = 0
    let k: i64 = __os_read(0, g_in.ptr, room)
    while k > 0 {
        mut got = got + k
        mut k = __os_read(0, g_in.ptr + got, room - got)
    }
    mut g_in = g_in[..got]
    match store_open("") {
        Ok(d) => {},
        Err(e) => {
            println(e)
            return 1
        }
    }
    while g_at < g_in.len {
        match command(word()) {
            Ok(v) => {},
            Err(e) => {
                print("error: ")
                println(e)
            }
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
