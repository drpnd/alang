// lib/fuse.al without a mount: requests in the layout of the kernel of
// Linux (with the numbers of the nodes, as Linux and FreeBSD send them)
// and in the layout of the relay of macOS (with paths), answered by
// fs.handle(), and the answers read back field by field.  It prints a line
// for each failure and the count; the exit status is the number of
// failures.  examples/fuse/tests/run.sh mounts real file systems.

import "lib/fuse.al"

let g_fails: i64 = 0
let g_checks: i64 = 0
let g_last: string = ""            // the path of the last call of the file system
let g_data: *Buf = 0               // the bytes of /hello
let g_new: *Buf = 0                // the bytes of the file that CREATE makes
let g_new_path: string = ""
let g_dirs: *Vec<string> = 0       // directories that MKDIR made

fn check(what: string, ok: bool) {
    mut g_checks = g_checks + 1
    if !ok {
        mut g_fails = g_fails + 1
        println(str_cat("FAIL ", what))
    }
}

fn remember(path: string) {
    mut g_last = str_from(str_bytes(path))
}

// The file system: /, /hello, /d, /d/f, and what CREATE and MKDIR add.
fn t_getattr(path: string, a: *FuseAttr) (r: i64) {
    remember(path)
    mut r = 0
    let made = false
    for d in g_dirs.items() {
        if str_eq(d, path) { mut made = true }
    }
    if str_eq(path, "/") || str_eq(path, "/d") || made {
        mut a.mode = FUSE_DIR | fuse_perm(7, 5, 5)
    } else if str_eq(path, "/hello") {
        mut a.mode = FUSE_FILE | fuse_perm(6, 4, 4)
        mut a.size = g_data.len
        mut a.mtime_ns = 1234567890123456789
    } else if str_eq(path, "/d/f") {
        mut a.mode = FUSE_FILE | fuse_perm(4, 4, 4)
        mut a.size = 3
    } else if str_len(g_new_path) > 0 && str_eq(path, g_new_path) {
        mut a.mode = FUSE_FILE | fuse_perm(6, 4, 4)
        mut a.size = g_new.len
    } else {
        mut r = FUSE_ENOENT
    }
}

fn t_readdir(path: string, d: *FuseDir) (r: i64) {
    remember(path)
    mut r = 0
    if str_eq(path, "/") {
        d.add("hello", FUSE_FILE)
        d.add("d", FUSE_DIR)
        for k in 0..40 {
            let name = str_cat("many-name-", str_of_int(k))
            d.add(name, FUSE_FILE)
        }
    } else if str_eq(path, "/d") {
        d.add("f", FUSE_FILE)
    } else {
        mut r = FUSE_ENOTDIR
    }
}

fn t_open(path: string, flags: i64) (fh: i64) {
    remember(path)
    mut fh = 77
}

fn t_read(path: string, fh: i64, offset: i64, buf: [u8]) (r: i64) {
    remember(path)
    if str_eq(path, "/hello") {
        mut r = fuse_reply_bytes(buf, offset, buf_view(g_data))
    } else if str_eq(path, g_new_path) {
        mut r = fuse_reply_bytes(buf, offset, buf_view(g_new))
    } else {
        mut r = fuse_reply_text(buf, offset, "f!\n")
    }
}

fn t_write(path: string, fh: i64, offset: i64, data: [u8]) (r: i64) {
    remember(path)
    if !str_eq(path, g_new_path) {
        mut r = FUSE_EACCES
        return
    }
    while g_new.len < offset { buf_byte(g_new, 0) }
    for i in 0..data.len {
        if offset + i < g_new.len {
            __byte_store(g_new.ptr, offset + i, data[i])
        } else {
            buf_byte(g_new, data[i])
        }
    }
    mut r = data.len
}

fn t_create(path: string, mode: i64) (fh: i64) {
    remember(path)
    mut g_new_path = str_from(str_bytes(path))
    buf_clear(g_new)
    mut fh = 5
}

fn t_mkdir(path: string, mode: i64) (r: i64) {
    remember(path)
    g_dirs.push(str_from(str_bytes(path)))
    mut r = 0
}

fn t_rename(from: string, to: string) (r: i64) {
    let b = make(Buf)
    buf_str(b, from)
    buf_str(b, " -> ")
    buf_str(b, to)
    remember(str_from(buf_view(b)))
    if str_eq(from, g_new_path) { mut g_new_path = str_from(str_bytes(to)) }
    mut r = 0
}

fn t_truncate(path: string, size: i64) (r: i64) {
    remember(path)
    mut g_new.len = size
    mut r = 0
}

fn t_unlink(path: string) (r: i64) {
    remember(path)
    mut r = 0
}

// === Requests ===

fn put32(b: *Buf, v: i64) {
    for i in 0..4 { buf_byte(b, (v >> (i * 8)) & 255) }
}

fn put64(b: *Buf, v: i64) {
    for i in 0..8 { buf_byte(b, (v >> (i * 8)) & 255) }
}

let g_unique: i64 = 100

// A request of the kind op for the node, its body built in body: the
// whole message, with its length in front.
fn request(op: i64, node: i64, body: *Buf) (r: [u8]) {
    let b = make(Buf)
    mut g_unique = g_unique + 1
    put32(b, FUSE_IN_HEADER + body.len)
    put32(b, op)
    put64(b, g_unique)
    put64(b, node)
    put32(b, 1000)
    put32(b, 1000)
    put32(b, 4242)
    put32(b, 0)
    buf_add(b, buf_view(body))
    mut r = buf_view(b)
    buf_clear(body)
}

fn cstr(b: *Buf, s: string) {
    buf_str(b, s)
    buf_byte(b, 0)
}

fn zeros(b: *Buf, n: i64) {
    for i in 0..n { buf_byte(b, 0) }
}

fn get32(r: [u8], at: i64) (v: i64) {
    mut v = 0
    if at + 4 <= r.len { mut v = fuse_get32(r.ptr + at) }
}

fn get64(r: [u8], at: i64) (v: i64) {
    mut v = 0
    if at + 8 <= r.len { mut v = __mem_load(r.ptr + at) }
}

// The error of an answer: 0 or negative; 1 when there was no answer.
fn error_of(r: [u8]) (e: i64) {
    mut e = 1
    if r.len >= 16 {
        mut e = get32(r, 4)
        if e >= 2147483648 { mut e = e - 4294967296 }
    }
}

fn same(r: [u8], at: i64, text: string) (yes: bool) {
    let n = str_len(text)
    mut yes = at + n <= r.len
    if yes {
        for i in 0..n {
            if r[at + i] != str_at(text, i) { mut yes = false }
        }
    }
}

// LOOKUP of name in parent: the number of the node, or the error.
fn lookup(fs: *Fuse, b: *Buf, parent: i64, name: string) (id: i64) {
    cstr(b, name)
    let r = fs.handle(request(FUSE_OP_LOOKUP, parent, b))
    mut id = error_of(r)
    if id == 0 { mut id = get64(r, 16) }
}

fn main() (r: i64) {
    mut g_data = make(Buf)
    buf_str(g_data, "Hello, alang!\n")
    mut g_new = make(Buf)
    mut g_dirs = Vec::new()
    let fs = Fuse::new("test")
    mut fs.getattr = t_getattr
    mut fs.readdir = t_readdir
    mut fs.open = t_open
    mut fs.read = t_read
    mut fs.write = t_write
    mut fs.create = t_create
    mut fs.mkdir = t_mkdir
    mut fs.rename = t_rename
    mut fs.truncate = t_truncate
    mut fs.unlink = t_unlink
    let b = make(Buf)

    // INIT: the version of this side when the kernel's is newer
    put32(b, 7)
    put32(b, 45)
    put32(b, 131072)
    put32(b, FUSE_ASYNC_READ | 4096)
    zeros(b, 48)
    let rep = fs.handle(request(FUSE_OP_INIT, 0, b))
    check("INIT answers", error_of(rep) == 0 && rep.len == 16 + 64)
    check("INIT 7.31", get32(rep, 16) == 7 && get32(rep, 20) == 31)
    check("INIT flags", get32(rep, 28) == FUSE_ASYNC_READ)
    check("INIT max_write", get32(rep, 36) == 131072)
    // an older kernel: its minor version
    put32(b, 7)
    put32(b, 23)
    zeros(b, 56)
    mut rep = fs.handle(request(FUSE_OP_INIT, 0, b))
    check("INIT 7.23", get32(rep, 20) == 23 && fs.minor == 23)

    // LOOKUP and GETATTR by number
    let hello = lookup(fs, b, FUSE_ROOT, "hello")
    check("LOOKUP hello", hello == 2 && str_eq(g_last, "/hello"))
    check("LOOKUP of nothing", lookup(fs, b, FUSE_ROOT, "none") == FUSE_ENOENT)
    let d = lookup(fs, b, FUSE_ROOT, "d")
    let f = lookup(fs, b, d, "f")
    check("LOOKUP d/f", d == 3 && f == 4 && str_eq(g_last, "/d/f"))
    check("LOOKUP again", lookup(fs, b, FUSE_ROOT, "hello") == hello)
    zeros(b, 16)
    mut rep = fs.handle(request(FUSE_OP_GETATTR, hello, b))
    check("GETATTR answers", error_of(rep) == 0 && rep.len == 16 + 104 && str_eq(g_last, "/hello"))
    let attr = 16 + 16
    check("GETATTR ino", get64(rep, attr) == hello)
    check("GETATTR size", get64(rep, attr + 8) == 14)
    check("GETATTR mtime", get64(rep, attr + 32) == 1234567890 && get32(rep, attr + 52) == 123456789)
    check("GETATTR mode", get32(rep, attr + 60) == (FUSE_FILE | 420))
    check("GETATTR nlink", get32(rep, attr + 64) == 1)
    check("GETATTR owner", get32(rep, attr + 68) == fs.uid && get32(rep, attr + 72) == fs.gid)
    zeros(b, 16)
    mut rep = fs.handle(request(FUSE_OP_GETATTR, d, b))
    check("GETATTR dir nlink", get32(rep, attr + 64) == 2)
    zeros(b, 16)
    mut rep = fs.handle(request(FUSE_OP_GETATTR, f, b))
    check("GETATTR path of a number", str_eq(g_last, "/d/f"))

    // OPEN and READ
    zeros(b, 8)
    mut rep = fs.handle(request(FUSE_OP_OPEN, hello, b))
    check("OPEN", error_of(rep) == 0 && get64(rep, 16) == 77 && get32(rep, 24) == 0)
    put64(b, 77)
    put64(b, 7)
    put32(b, 5)
    zeros(b, 20)
    mut rep = fs.handle(request(FUSE_OP_READ, hello, b))
    check("READ at 7", error_of(rep) == 0 && rep.len == 21 && same(rep, 16, "alang"))
    put64(b, 77)
    put64(b, 100)
    put32(b, 5)
    zeros(b, 20)
    mut rep = fs.handle(request(FUSE_OP_READ, hello, b))
    check("READ at the end", error_of(rep) == 0 && rep.len == 16)
    mut fs.direct_io = true
    zeros(b, 8)
    mut rep = fs.handle(request(FUSE_OP_OPEN, hello, b))
    check("OPEN direct_io", get32(rep, 24) == 1)
    mut fs.direct_io = false

    // OPENDIR, READDIR in parts, RELEASEDIR
    zeros(b, 8)
    mut rep = fs.handle(request(FUSE_OP_OPENDIR, FUSE_ROOT, b))
    let dh = get64(rep, 16)
    check("OPENDIR", error_of(rep) == 0 && dh == 1)
    let names: *Vec<string> = Vec::new()
    let offset: i64 = 0
    let parts: i64 = 0
    let done = false
    while !done && parts < 100 {
        put64(b, dh)
        put64(b, offset)
        put32(b, 256)
        zeros(b, 20)
        mut rep = fs.handle(request(FUSE_OP_READDIR, FUSE_ROOT, b))
        mut parts = parts + 1
        if error_of(rep) != 0 || rep.len == 16 {
            mut done = true
        } else {
            check("READDIR fits", rep.len <= 16 + 256)
            let at = 16
            while at + 24 <= rep.len {
                let len = get32(rep, at + 16)
                let name = str_from(rep[at + 24..at + 24 + len])
                names.push(name)
                if str_eq(name, "d") { check("READDIR type of d", get32(rep, at + 20) == 4) }
                if str_eq(name, "hello") { check("READDIR type of hello", get32(rep, at + 20) == 8) }
                mut offset = get64(rep, at + 8)
                mut at = at + ((24 + len + 7) & -8)
            }
        }
    }
    check("READDIR all names", names.len() == 44 && str_eq(names.get(0), ".") && str_eq(names.get(1), "..")
          && str_eq(names.get(2), "hello") && str_eq(names.get(43), "many-name-39"))
    check("READDIR in parts", parts > 3)
    put64(b, dh)
    zeros(b, 16)
    mut rep = fs.handle(request(FUSE_OP_RELEASEDIR, FUSE_ROOT, b))
    check("RELEASEDIR", error_of(rep) == 0 && i64(fs.dir_of(dh)) == 0)
    put64(b, dh)
    put64(b, 0)
    put32(b, 256)
    zeros(b, 20)
    mut rep = fs.handle(request(FUSE_OP_READDIR, FUSE_ROOT, b))
    check("READDIR of a closed handle", error_of(rep) == FUSE_EBADF)

    // CREATE, WRITE, READ, SETATTR
    put32(b, 577)
    put32(b, FUSE_FILE | 420)
    put32(b, 18)
    put32(b, 0)
    cstr(b, "new")
    mut rep = fs.handle(request(FUSE_OP_CREATE, d, b))
    let nid = get64(rep, 16)
    check("CREATE", error_of(rep) == 0 && rep.len == 16 + 144 && str_eq(g_last, "/d/new") && nid > 4)
    check("CREATE handle", get64(rep, 16 + 128) == 5)
    put64(b, 5)
    put64(b, 2)
    put32(b, 6)
    zeros(b, 20)
    buf_str(b, "abcdef")
    mut rep = fs.handle(request(FUSE_OP_WRITE, nid, b))
    check("WRITE", error_of(rep) == 0 && get32(rep, 16) == 6 && g_new.len == 8)
    put64(b, 5)
    put64(b, 0)
    put32(b, 100)
    zeros(b, 20)
    mut rep = fs.handle(request(FUSE_OP_READ, nid, b))
    check("READ what was written", rep.len == 24 && rep[16] == 0 && same(rep, 18, "abcdef"))
    // SETATTR: the size
    put32(b, 8)
    put32(b, 0)
    put64(b, 0)
    put64(b, 3)
    zeros(b, 64)
    mut rep = fs.handle(request(FUSE_OP_SETATTR, nid, b))
    check("SETATTR size", error_of(rep) == 0 && g_new.len == 3 && get64(rep, attr + 8) == 3)
    // the mode, with no chmod: not built
    put32(b, 1)
    zeros(b, 64)
    put32(b, 448)
    zeros(b, 16)
    mut rep = fs.handle(request(FUSE_OP_SETATTR, nid, b))
    check("SETATTR mode without chmod", error_of(rep) == fuse_enosys())
    // the times, with no utime: nothing to do
    put32(b, 48)
    zeros(b, 84)
    mut rep = fs.handle(request(FUSE_OP_SETATTR, nid, b))
    check("SETATTR times without utime", error_of(rep) == 0)

    // RENAME: the number goes with the name
    put64(b, FUSE_ROOT)
    cstr(b, "new")
    cstr(b, "moved")
    mut rep = fs.handle(request(FUSE_OP_RENAME, d, b))
    check("RENAME", error_of(rep) == 0 && str_eq(g_last, "/d/new -> /moved"))
    zeros(b, 16)
    mut rep = fs.handle(request(FUSE_OP_GETATTR, nid, b))
    check("the number after RENAME", error_of(rep) == 0 && str_eq(g_last, "/moved"))
    check("LOOKUP after RENAME", lookup(fs, b, FUSE_ROOT, "moved") == nid)
    // RENAME2 with flags is not built, without them it is RENAME
    put64(b, FUSE_ROOT)
    put32(b, 1)
    put32(b, 0)
    cstr(b, "moved")
    cstr(b, "x")
    mut rep = fs.handle(request(FUSE_OP_RENAME2, FUSE_ROOT, b))
    check("RENAME2 with flags", error_of(rep) == fuse_enosys())

    // UNLINK takes the name from the numbers
    cstr(b, "moved")
    mut rep = fs.handle(request(FUSE_OP_UNLINK, FUSE_ROOT, b))
    check("UNLINK", error_of(rep) == 0 && str_eq(g_last, "/moved"))
    // FORGET: the number is free again, and the next name gets it
    put64(b, 2)
    mut rep = fs.handle(request(FUSE_OP_FORGET, nid, b))
    check("FORGET has no answer", rep.len == 0)
    put32(b, 1)
    put32(b, 0)
    put64(b, f)
    put64(b, 1)
    mut rep = fs.handle(request(FUSE_OP_BATCH_FORGET, 0, b))
    check("BATCH_FORGET has no answer", rep.len == 0)
    let again = lookup(fs, b, d, "f")
    check("a number used again", again == f || again == nid)
    // a name that is too long
    let long = make(Buf)
    for i in 0..300 { buf_byte(long, 'x') }
    check("LOOKUP of a long name", lookup(fs, b, FUSE_ROOT, str_from(buf_view(long))) == fuse_enametoolong())

    // the relay of macOS: node 0, the path after the fixed part
    zeros(b, 16)
    cstr(b, "/hello")
    mut rep = fs.handle(request(FUSE_OP_GETATTR, 0, b))
    check("GETATTR by path", error_of(rep) == 0 && str_eq(g_last, "/hello") && get64(rep, attr + 8) == 14)
    put64(b, 0)
    put64(b, 0)
    put32(b, 5)
    zeros(b, 20)
    cstr(b, "/hello")
    mut rep = fs.handle(request(FUSE_OP_READ, 0, b))
    check("READ by path", rep.len == 21 && same(rep, 16, "Hello"))
    put32(b, 493)
    put32(b, 18)
    cstr(b, "/d/sub")
    mut rep = fs.handle(request(FUSE_OP_MKDIR, 0, b))
    check("MKDIR by path", error_of(rep) == 0 && str_eq(g_last, "/d/sub") && get64(rep, 16) == 0)
    put32(b, 1)
    put32(b, FUSE_FILE | 420)
    zeros(b, 8)
    cstr(b, "/d/sub/file")
    mut rep = fs.handle(request(FUSE_OP_CREATE, 0, b))
    check("CREATE by path", error_of(rep) == 0 && str_eq(g_new_path, "/d/sub/file"))
    put64(b, 5)
    put64(b, 0)
    put32(b, 3)
    zeros(b, 20)
    buf_str(b, "xyz")
    cstr(b, "/d/sub/file")
    mut rep = fs.handle(request(FUSE_OP_WRITE, 0, b))
    check("WRITE by path", error_of(rep) == 0 && get32(rep, 16) == 3 && str_eq(g_last, "/d/sub/file"))
    put64(b, 0)
    cstr(b, "/d/sub/file")
    cstr(b, "/d/sub/other")
    mut rep = fs.handle(request(FUSE_OP_RENAME, 0, b))
    check("RENAME by path", error_of(rep) == 0 && str_eq(g_last, "/d/sub/file -> /d/sub/other"))
    zeros(b, 8)
    cstr(b, "/d")
    mut rep = fs.handle(request(FUSE_OP_OPENDIR, 0, b))
    check("OPENDIR by path", error_of(rep) == 0 && str_eq(g_last, "/d"))

    // what is not built, what has no answer, and the end
    mut rep = fs.handle(request(FUSE_OP_LINK, hello, b))
    check("LINK", error_of(rep) == fuse_enosys())
    mut rep = fs.handle(request(99, 0, b))
    check("an unknown request", error_of(rep) == fuse_enosys())
    put64(b, 1)
    mut rep = fs.handle(request(FUSE_OP_INTERRUPT, 0, b))
    check("INTERRUPT has no answer", rep.len == 0)
    mut rep = fs.handle(request(FUSE_OP_STATFS, FUSE_ROOT, b))
    check("STATFS", error_of(rep) == 0 && rep.len == 16 + 80 && get32(rep, 16 + 44) == 255)
    mut rep = fs.handle(view([u8], b.ptr, 10))
    check("a short request", rep.len == 0)
    mut rep = fs.handle(request(FUSE_OP_DESTROY, 0, b))
    check("DESTROY", error_of(rep) == 0 && fs.stopped)

    println(format("fuse_test: {g_checks} checks, {g_fails} failed"))
    mut r = g_fails
}
