// dfvm-store: the store of this machine from the shell (lib/store.al)
//
//   dfvm-store [--store DIR] COMMAND ...
//
//   put PATH [--name NAME] [--link]
//                    a file becomes a blob, a folder a tree of its files
//                    and folders, by their names in byte order.  Prints
//                    "blob ID BYTES" or "tree ID ENTRIES".  With --name
//                    the name holds the object afterwards.  With --link
//                    the bytes of the files are not copied: the store
//                    notes where they are (a linked object), and a
//                    safetensors file becomes a tree with one linked
//                    object for each tensor
//   get WHAT OUT     a blob as the file OUT, a tree as the folder OUT (the
//                    tree of a safetensors file as a file again)
//   ls [WHAT]        the names and what they hold; or the entries of a
//                    tree: kind, bytes or entries, id, name
//   name NAME [WHAT] what the name holds; with WHAT, the name holds that
//                    object from now on
//   name --log NAME  the versions of the name
//   name --remove NAME
//                    the name holds nothing any more
//   pin WHAT, unpin WHAT, pins
//                    keep an object and what it reaches from the collector
//   memo [TEXT]      the records of the memo table, a line each: the
//                    call, its code (the program and the node), when it
//                    was done (nanoseconds since 1970), how long it took
//                    (nanoseconds), the blob of its result and its bytes,
//                    how many objects the result names, and who did it.
//                    With TEXT only the records whose code has that text
//                    in it, such as the name of a node
//   memo --drop CALL, memo --drop TEXT, memo --drop --all
//                    take records away: the one of a call (64 hex digits),
//                    those whose code has the text in it, or all.  The
//                    calls run again; the collector takes their results
//   gc [--keep-days N] [--grace SECONDS] [--dry-run]
//                    take away what no name (or one of its versions of
//                    the last N days, 7), no pin and no memo record of a
//                    call that was used in those days reaches, when it is
//                    older than SECONDS (3600); and the memo records that
//                    nobody used in those days
//   check [WHAT]     read the object, and what it reaches, and compare
//                    with its id; without WHAT every object of the names
//                    and the pins
//   hash PATH        the id that the file would get as a blob, and how
//                    fast it was hashed; nothing is stored
//
// WHAT is an id (64 hex digits), a name, or a name and the way to an
// entry below its tree (models/demo/config.json).  The store is the folder
// ~/.alang/store, the one in the variable ALANG_STORE, or DIR.  The status
// is 0, or 1 with a line on the standard error.

import "lib/target.al"
import "lib/store.al"
import "lib/json.al"
import "lib/vec.al"

let g_link: bool = false

fn fail(msg: string) (r: i64) {
    os_write_str(2, "dfvm-store: ")
    os_write_str(2, msg)
    os_write_str(2, "\n")
    os_exit(1)
    mut r = 1
}

fn kind_text(o: StoreObj) (s: string) {
    mut s = "blob"
    if o.kind == STORE_TREE {
        mut s = "tree"
    } else if o.kind == STORE_NONE {
        mut s = "none"
    }
}

fn show(o: StoreObj) {
    let hex: string = store_hex(o)
    let kind: string = kind_text(o)
    println(format("{kind} {hex} {o.len}"))
    str_free(hex)
}

// The path from "/": path itself, or the working folder in front of it.
fn whole_path(path: string) (r: string) {
    if str_at(path, 0) == '/' {
        return str_cat(path, "")
    }
    let p: i64 = __malloc(1024)
    let k: i64 = -1
    if __target_os() == TARGET_MACOS {
        // macOS: fcntl(F_GETPATH) of the open folder
        let fd: i64 = os_open(".")
        if fd >= 0 {
            mut k = __syscall(92, fd, 50, p)
            os_close(fd)
        }
    } else {
        // getcwd (Linux x86-64 and aarch64), __getcwd (FreeBSD)
        let nr: i64 = 17
        if __target_os() == TARGET_FREEBSD {
            mut nr = 326
        } else if __target_cpu() == TARGET_X86_64 {
            mut nr = 79
        }
        mut k = __syscall(nr, p, 1024)
    }
    if k < 0 {
        fail("the working folder has no name: give the whole path of the file")
    }
    let cwd: string = p
    mut r = format("{cwd}/{path}")
}

// The type of a tensor as a text: "[bf16; 4 x 8]".
fn tensor_type(h: [u8], tape: [i64], v: i64) (r: string) {
    let b = make(Buf)
    buf_init(b, 64)
    buf_byte(b, '[')
    let dt: i64 = json_member(h, tape, v, "dtype")
    if dt >= 0 {
        let name: [u8] = make([u8], json_str_max(tape, dt) + 1)
        let n: i64 = json_str(h, tape, dt, name)
        for i in 0..n {
            let c: i64 = name[i]
            if c >= 'A' && c <= 'Z' {
                mut c = c + 32
            }
            buf_byte(b, c)
        }
        free(name)
    }
    let sh: i64 = json_member(h, tape, v, "shape")
    if sh >= 0 {
        for i in 0..json_count(tape, sh) {
            if i == 0 {
                buf_str(b, "; ")
            } else {
                buf_str(b, " x ")
            }
            buf_num(b, json_int(h, tape, json_item(tape, sh, i)))
        }
    }
    buf_byte(b, ']')
    mut r = str_from(buf_view(b))
    buf_free(b)
    free(b)
}

// A tensor of a safetensors file: its name, where its bytes are behind
// the header, and its type.
struct Tensor {
    name: string,
    from: i64,
    to: i64,
    kind: string
}

// The safetensors file at path as a tree: the entry ".header" is its
// first bytes (the length of the header and the header), the others its
// tensors in the order of the file, each a linked object with its type.
// A file whose tensors do not follow each other without a gap is one
// linked blob.
fn link_safetensors(path: string) (r: Result<StoreObj, string>) {
    let lk = store_linker(path)?
    let hlen: i64 = 0
    if lk.size >= 8 {
        mut hlen = __mem_load(lk.addr)
    }
    if hlen <= 0 || hlen > lk.size - 8 {
        mut r = lk.link(0, lk.size)
        lk.close()
        return
    }
    let h: [u8] = view([u8], lk.addr + 8, hlen)
    let tape: [i64] = make([i64], json_tape_words(hlen))
    let nodes: i64 = json_parse(h, tape)
    let ts: *Vec<Tensor> = Vec::new()
    let fine: bool = nodes > 0 && json_kind(tape, 0) == JSON_OBJECT
    if fine {
        let m: i64 = 1
        while m < nodes {
            let v: i64 = m + 1
            let off: i64 = json_member(h, tape, v, "data_offsets")
            if json_kind(tape, v) == JSON_OBJECT && off >= 0 && json_count(tape, off) == 2 {
                let name: [u8] = make([u8], json_str_max(tape, m) + 1)
                let n: i64 = json_str(h, tape, m, name)
                ts.push(Tensor {
                    name: str_from(name[..n]),
                    from: json_int(h, tape, json_item(tape, off, 0)),
                    to: json_int(h, tape, json_item(tape, off, 1)),
                    kind: tensor_type(h, tape, v)
                })
                free(name)
            }
            mut m = json_next(tape, v)
        }
        ts.sort(|a: Tensor, b: Tensor| a.from < b.from || (a.from == b.from && a.to < b.to))
        let at: i64 = 0
        for t in ts.items() {
            if t.from != at || t.to < t.from {
                mut fine = false
            }
            mut at = t.to
        }
        if at != lk.size - 8 - hlen {
            mut fine = false
        }
    }
    if !fine {
        mut r = lk.link(0, lk.size)
        lk.close()
        return
    }
    let tree = tree_new()
    tree.add(".header", lk.link(0, 8 + hlen)?)
    for t in ts.items() {
        let o: StoreObj = lk.link(8 + hlen + t.from, t.to - t.from)?
        tree.add(t.name, store_type(o, t.kind))
    }
    lk.close()
    free(tape)
    let d: Ref<Tree> = tree.finish()?
    mut r = Ok(store_type(tree_obj(d), "safetensors"))
}

fn put_file(path: string) (r: Result<StoreObj, string>) {
    if g_link {
        let full: string = whole_path(path)
        if str_ends(full, ".safetensors") {
            mut r = link_safetensors(full)
        } else {
            mut r = store_link(full)
        }
        str_free(full)
        return
    }
    let fd: i64 = os_open(path)
    if fd < 0 {
        return Err(format("cannot open {path} (error {fd})"))
    }
    let size: i64 = os_size(fd)
    let addr: i64 = 0
    if size > 0 {
        mut addr = __os_map_file(fd, size)
    }
    os_close(fd)
    if size > 0 && addr <= 0 {
        return Err(format("cannot map {path}"))
    }
    mut r = store_put_bytes(addr, size)
    if size > 0 {
        __os_release(addr, size)
    }
}

fn put_path(path: string) (r: Result<StoreObj, string>) {
    if !store_is_dir(path) {
        mut r = put_file(path)
        return
    }
    let names: *Vec<string> = Vec::new()
    let d = os_dir_open(path)
    if d == 0 {
        return Err(format("cannot read the folder {path}"))
    }
    while os_dir_next(d) {
        names.push(str_from(d.name))
    }
    os_dir_close(d)
    names.sort(|a: string, b: string| str_cmp(a, b) < 0)
    let tree = tree_new()
    for name in names.items() {
        let child: string = format("{path}/{name}")
        let o: StoreObj = put_path(child)?
        tree.add(name, o)
        str_free(child)
        str_free(name)
    }
    names.free()
    let t: Ref<Tree> = tree.finish()?
    mut r = Ok(tree_obj(t))
}

// true when o has the type of the tree of a safetensors file.
fn is_safetensors(o: StoreObj) (r: bool) {
    let want: StoreObj = store_type(o, "safetensors")
    mut r = o.kind == STORE_TREE && want.t0 == o.t0 && want.t1 == o.t1 && want.t2 == o.t2 && want.t3 == o.t3
}

// The bytes of the blob o at the end of the open file.
fn write_blob(fd: i64, o: StoreObj) (r: Result<i64, string>) {
    let at: StoreAt = store_locate(o, false)?
    let p: i64 = store_map(o, at)?
    str_free(at.path)
    let n: i64 = os_write_all(fd, view([u8], p, o.len))
    store_unmap(o)
    if n < 0 {
        return Err(format("cannot write (error {n})"))
    }
    mut r = Ok(n)
}

fn get_path(o: StoreObj, out: string) (r: Result<i64, string>) {
    if o.kind == STORE_BLOB || is_safetensors(o) {
        let fd: i64 = os_create(out)
        if fd < 0 {
            return Err(format("cannot write {out} (error {fd})"))
        }
        if o.kind == STORE_BLOB {
            write_blob(fd, o)?
        } else {
            // the header and the tensors, as they followed each other
            let t: *Tree = store_tree_read(o)?
            for i in 0..t.count() {
                let e: TreeEntry = t.at(i)?
                write_blob(fd, e.obj)?
            }
            t.free()
        }
        os_close(fd)
        return Ok(0)
    }
    let e0: i64 = os_mkdirs(out)
    let t: *Tree = store_tree_read(o)?
    for i in 0..t.count() {
        let e: TreeEntry = t.at(i)?
        for c in str_bytes(e.name) {
            if c == '/' {
                return Err(format("the entry {e.name} has a / in its name: it is no file name"))
            }
        }
        if str_eq(e.name, "") || str_eq(e.name, ".") || str_eq(e.name, "..") {
            return Err("an entry whose name is no file name")
        }
        let child: string = format("{out}/{e.name}")
        get_path(e.obj, child)?
        str_free(child)
    }
    t.free()
    mut r = Ok(0)
}

fn list(args: [string]) (r: Result<i64, string>) {
    if args.len == 0 {
        let names: [string] = name_list()?
        let v: *Vec<string> = Vec::from(names)
        v.sort(|a: string, b: string| str_cmp(a, b) < 0)
        for name in v.items() {
            let got: StoreName = name_get(name)?
            if got.version > 0 && got.obj.kind != STORE_NONE {
                let hex: string = store_hex(got.obj)
                let kind: string = kind_text(got.obj)
                println(format("{kind} {got.obj.len} {hex} {name}"))
                str_free(hex)
            }
        }
        return Ok(0)
    }
    let o: StoreObj = store_find(args[0])?
    if o.kind != STORE_TREE {
        show(o)
        return Ok(0)
    }
    let t: *Tree = store_tree_read(o)?
    for i in 0..t.count() {
        let e: TreeEntry = t.at(i)?
        let hex: string = store_hex(e.obj)
        let kind: string = kind_text(e.obj)
        println(format("{kind} {e.obj.len} {hex} {e.name}"))
        str_free(hex)
    }
    t.free()
    mut r = Ok(0)
}

// The name holds o: the swap again while other writers win.
fn set_name(name: string, o: StoreObj) (r: Result<i64, string>) {
    for turn in 0..100 {
        let old: StoreName = name_get(name)?
        if name_swap(name, old, o)? {
            return Ok(old.version + 1)
        }
    }
    mut r = Err(format("the name {name} changes all the time"))
}

fn name_cmd(args: [string]) (r: Result<i64, string>) {
    if args.len == 2 && str_eq(args[0], "--log") {
        let log: [StoreName] = name_log(args[1])?
        for v in log {
            let hex: string = "-"
            if v.obj.kind != STORE_NONE {
                mut hex = store_hex(v.obj)
            }
            let kind: string = kind_text(v.obj)
            println(format("{v.version} {v.time} {v.by} {kind} {v.obj.len} {hex}"))
        }
        return Ok(0)
    }
    if args.len == 2 && str_eq(args[0], "--remove") {
        set_name(args[1], store_nothing())?
        return Ok(0)
    }
    if args.len == 2 {
        let o: StoreObj = store_find(args[1])?
        set_name(args[0], o)?
        return Ok(0)
    }
    if args.len != 1 {
        return Err("name takes NAME, NAME WHAT, --log NAME or --remove NAME")
    }
    let got: StoreName = name_get(args[0])?
    if got.version == 0 || got.obj.kind == STORE_NONE {
        let which: string = args[0]
        return Err(format("the store has no name {which}"))
    }
    show(got.obj)
    mut r = Ok(0)
}

// Checks o and what it reaches: the number of objects that are not what
// their id says, or are not here.
fn check_obj(o: StoreObj, seen: *Set<string>) (bad: i64) {
    mut bad = 0
    let k: string = store_mark_key(o)
    if !seen.add(k) {
        return
    }
    let hex: string = store_hex(o)
    match store_check(o) {
        Ok(fine) => {
            if !fine {
                println(format("{hex}: the bytes do not have this id"))
                mut bad = 1
            }
        },
        Err(e) => {
            println(e)
            mut bad = 1
        }
    }
    if o.kind == STORE_TREE && bad == 0 {
        if let Ok(t) = store_tree_read(o) {
            for i in 0..t.n {
                mut bad = bad + check_obj(t.entries[i].obj, seen)
            }
            t.free()
        }
    }
}

fn check_cmd(args: [string]) (r: Result<i64, string>) {
    let seen: *Set<string> = Set::new()
    let bad: i64 = 0
    if args.len > 0 {
        mut bad = check_obj(store_find(args[0])?, seen)
    } else {
        let names: [string] = name_list()?
        for name in names {
            let got: StoreName = name_get(name)?
            if got.version > 0 && got.obj.kind != STORE_NONE {
                mut bad = bad + check_obj(got.obj, seen)
            }
        }
        let pins: [StoreObj] = store_pins()?
        for p in pins {
            mut bad = bad + check_obj(p, seen)
        }
    }
    let n: i64 = seen.len()
    println(format("{n} objects checked, {bad} wrong"))
    if bad > 0 {
        return Err("objects of the store are damaged or missing")
    }
    mut r = Ok(0)
}

fn hash_cmd(path: string) (r: Result<i64, string>) {
    let fd: i64 = os_open(path)
    if fd < 0 {
        return Err(format("cannot open {path} (error {fd})"))
    }
    let size: i64 = os_size(fd)
    let addr: i64 = 0
    if size > 0 {
        mut addr = __os_map_file(fd, size)
    }
    os_close(fd)
    let key: [u32] = make([u32], 8)
    let flags: i64 = blake3_mode_plain(key)
    let id: [u8] = make([u8], 32)
    let t0: i64 = __clock_ns()
    blake3_tree(id, view([u8], 0, 0), addr, size, key, flags)
    let dt: i64 = __clock_ns() - t0
    let o: StoreObj = store_obj(id, STORE_BLOB, size)
    let hex: string = store_hex(o)
    let ms: i64 = dt / 1000000
    let rate: i64 = 0
    if dt > 0 {
        mut rate = size * 1000 / dt
    }
    println(format("{hex} {size} bytes, {ms} ms, {rate} MB/s"))
    mut r = Ok(0)
}

// The records of the memo table, or with drop their end: all of them,
// the one of a call, or those whose code has the text in it.
fn memo_cmd(args: [string]) (r: Result<i64, string>) {
    let drop: bool = false
    let all: bool = false
    let text: string = 0
    for a in args {
        if str_eq(a, "--drop") {
            mut drop = true
        } else if str_eq(a, "--all") {
            mut all = true
        } else if text == 0 {
            mut text = a
        } else {
            return Err("memo takes one TEXT, --drop CALL, --drop TEXT or --drop --all")
        }
    }
    if (all && (!drop || text != 0)) || (drop && !all && text == 0) {
        return Err("memo takes one TEXT, --drop CALL, --drop TEXT or --drop --all")
    }
    let id: [u8] = make([u8], 32)
    let one: bool = drop && text != 0 && store_unhex(id, str_bytes(text))
    if one {
        if !memo_drop(store_obj(id, STORE_BLOB, 0)) {
            return Err("the memo table has no record of this call")
        }
        println("1 records taken away")
        return Ok(0)
    }
    let records: [Memo] = memo_list()?
    let v: *Vec<Memo> = Vec::from(records)
    v.sort(|a: Memo, b: Memo| a.time < b.time || (a.time == b.time && str_cmp(a.code, b.code) < 0))
    let n: i64 = 0
    for m in v.items() {
        if text == 0 || str_find(m.code, text, 0) >= 0 {
            if drop {
                if memo_drop(m.key) {
                    mut n = n + 1
                }
            } else {
                let key: string = store_hex(m.key)
                let res: string = store_hex(m.result)
                println(format("{key} {m.code} {m.time} {m.took} {res} {m.result.len} {m.refs.len} {m.by}"))
                str_free(key)
                str_free(res)
            }
        }
    }
    if drop {
        println(format("{n} records taken away"))
    }
    mut r = Ok(0)
}

fn number(s: string) (n: i64) {
    mut n = store_num(str_bytes(s))
    if n < 0 {
        fail(format("{s} is not a number"))
    }
}

fn run(args: [string]) (r: Result<i64, string>) {
    // the options, anywhere; the other words in their order
    let words: [string] = make([string], args.len)
    let nw: i64 = 0
    let name: string = 0
    let log: bool = false
    let remove: bool = false
    let keep_days: i64 = 7
    let grace: i64 = 3600
    let dry: bool = false
    let i: i64 = 1
    while i < args.len {
        let a: string = args[i]
        let has: bool = i + 1 < args.len
        if str_eq(a, "--store") && has {
            store_open(args[i + 1])?
            mut i = i + 1
        } else if str_eq(a, "--name") && has {
            mut name = args[i + 1]
            mut i = i + 1
        } else if str_eq(a, "--link") {
            mut g_link = true
        } else if str_eq(a, "--log") || str_eq(a, "--remove") || str_eq(a, "--drop") || str_eq(a, "--all") {
            mut words[nw] = a
            mut nw = nw + 1
        } else if str_eq(a, "--keep-days") && has {
            mut keep_days = number(args[i + 1])
            mut i = i + 1
        } else if str_eq(a, "--grace") && has {
            mut grace = number(args[i + 1])
            mut i = i + 1
        } else if str_eq(a, "--dry-run") {
            mut dry = true
        } else if str_starts(a, "--") {
            return Err(format("unknown option {a}"))
        } else {
            mut words[nw] = a
            mut nw = nw + 1
        }
        mut i = i + 1
    }
    if nw == 0 {
        return Err("usage: dfvm-store [--store DIR] put|get|ls|name|pin|unpin|pins|memo|gc|check|hash ... (see dfvm/store/store.al)")
    }
    let cmd: string = words[0]
    let rest: [string] = words[1..nw]
    store_dir()?
    if str_eq(cmd, "put") && rest.len == 1 {
        let o: StoreObj = put_path(rest[0])?
        if name != 0 {
            set_name(name, o)?
        }
        show(o)
    } else if str_eq(cmd, "get") && rest.len == 2 {
        get_path(store_find(rest[0])?, rest[1])?
    } else if str_eq(cmd, "ls") && rest.len <= 1 {
        list(rest)?
    } else if str_eq(cmd, "name") {
        name_cmd(rest)?
    } else if str_eq(cmd, "pin") && rest.len == 1 {
        store_pin(store_find(rest[0])?)?
    } else if str_eq(cmd, "unpin") && rest.len == 1 {
        if !store_unpin(store_find(rest[0])?)? {
            return Err("the object had no pin")
        }
    } else if str_eq(cmd, "pins") && rest.len == 0 {
        let pins: [StoreObj] = store_pins()?
        for p in pins {
            show(p)
        }
    } else if str_eq(cmd, "gc") && rest.len == 0 {
        let g: StoreGc = store_gc(keep_days, grace, dry)?
        let verb: string = "taken away"
        if dry {
            mut verb = "would be taken away"
        }
        println(format("{g.kept} objects stay, {g.removed} {verb} ({g.bytes} bytes), {g.versions} old versions of names, {g.records} memo records"))
    } else if str_eq(cmd, "memo") {
        memo_cmd(rest)?
    } else if str_eq(cmd, "check") && rest.len <= 1 {
        check_cmd(rest)?
    } else if str_eq(cmd, "hash") && rest.len == 1 {
        hash_cmd(rest[0])?
    } else {
        return Err(format("{cmd}: not a command with these words (see dfvm/store/store.al)"))
    }
    mut r = Ok(0)
}

fn main(args: [string]) (r: i64) {
    mut r = 0
    match run(args) {
        Ok(v) => mut r = 0,
        Err(e) => mut r = fail(e)
    }
}
