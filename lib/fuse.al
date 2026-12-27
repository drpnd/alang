// lib/fuse.al: file systems in user space (FUSE), written in alang, on
// Linux, FreeBSD and macOS.
//
// A program serves a tree of files and directories: the system sends it
// every request on a file under the mount point (what is there, the bytes
// of a file, a new directory, ...), and the program answers from its own
// functions.  It names its files by their paths and gives the functions
// that it has; the library does the rest: the protocol of the kernel, the
// numbers of the files, the mount and its end.
//
//   import "lib/fuse.al"
//
//   fn hello_getattr(path: string, a: *FuseAttr) (r: i64) {
//       mut r = 0
//       if str_eq(path, "/") {
//           mut a.mode = FUSE_DIR | fuse_perm(7, 5, 5)
//       } else if str_eq(path, "/hello") {
//           mut a.mode = FUSE_FILE | fuse_perm(4, 4, 4)
//           mut a.size = 6
//       } else {
//           mut r = FUSE_ENOENT
//       }
//   }
//   fn hello_readdir(path: string, d: *FuseDir) (r: i64) {
//       d.add("hello", FUSE_FILE)
//       mut r = 0
//   }
//   fn hello_read(path: string, fh: i64, offset: i64, buf: [u8]) (r: i64) {
//       mut r = fuse_reply_text(buf, offset, "hello\n")
//   }
//   fn main(args: [string]) (r: i64) {
//       let fs = Fuse::new("hello")
//       mut fs.getattr = hello_getattr
//       mut fs.readdir = hello_readdir
//       mut fs.read = hello_read
//       mut r = fs.main(args)          // MOUNTPOINT [-d] [-r] [-o OPTIONS]
//   }
//
// Every function gives 0 (or a count, a handle) when it did what was
// asked, and an error of the system with a minus sign when not: FUSE_ENOENT
// (-2, no such file), FUSE_EEXIST, FUSE_ENOTDIR, FUSE_EISDIR, FUSE_EACCES,
// FUSE_EINVAL, FUSE_ENOSPC, FUSE_EROFS, and fuse_enotempty(), fuse_enosys()
// whose numbers differ from system to system.  What lib/os.al gives on a
// failure is such a number too, so a file system over other files passes
// it on.  A function that the program does not set is FUSE_ENOSYS for the
// system, but for open, release and the times of a file, which then always
// work.  The functions (fields of Fuse; path is the path under the mount
// point, "/" for its top, "/a/b" below it):
//
//   getattr(path, a)              what the file is: a.mode (FUSE_DIR,
//                                 FUSE_FILE or FUSE_LINK with the
//                                 permissions), a.size, ...; the others
//                                 come filled in (the user who mounted,
//                                 the time of the mount)
//   readdir(path, d)              the names in a directory: d.add(name, mode)
//                                 ("." and ".." come by themselves)
//   open(path, flags)             a handle (>= 0) for read, write, release
//   read(path, fh, offset, buf)   up to buf.len bytes from offset into buf:
//                                 how many (0 at the end)
//   write(path, fh, offset, data) the bytes at offset: how many
//   release(path, fh)             the file is closed
//   create(path, mode)            a new file, opened: its handle
//   mkdir(path, mode), unlink(path), rmdir(path), rename(from, to),
//   symlink(target, path), readlink(path, b) (the target into the Buf b),
//   truncate(path, size), chmod(path, mode),
//   utime(path, atime_ns, mtime_ns)  (-1 leaves a time as it is)
//
// The functions run one at a time, in the thread of fs.serve().
//
// How it reaches the kernel:
//
// - Linux: /dev/fuse, mounted by fusermount3 (fuse3), which every user
//   may run; it passes the open device back over a socket.
// - FreeBSD: /dev/fuse (kldload fusefs), mounted by mount_fusefs; users
//   who are not root need the sysctl vfs.usermount=1 and access to the
//   device.
//   On both a small process of the library (fuse_guard) unmounts when
//   the program ends, also when it is killed together with the program
//   (only SIGKILL ends it first), and leaves alone a mount that the
//   kernel ended before the program did.
// - macOS: macFUSE or FUSE-T, whose only interface is their C library
//   (libfuse).  A small relay of C (tools/fuse/alang-fuse-relay.c, built
//   by tools/fuse/build.sh and docs/guide/install.sh) mounts with it and
//   passes each request over a socket in the same form as the kernel of
//   Linux would, but with the path of the file in place of its number.
//   The library looks for it in ALANG_FUSE_RELAY, $ALANG_HOME/bin,
//   ~/.alang/bin and /usr/local/bin.
//
// Requests and answers are the protocol of FUSE 7.x as Linux's
// <linux/fuse.h> has it; fs.handle(req) answers one request without a
// mount, which the tests use (lib/tests/fuse_test.al).
//
// Import it as import "lib/fuse.al".

import "lib/target.al"
import "lib/buf.al"
import "lib/str.al"
import "lib/os.al"
import "lib/vec.al"
import "lib/map.al"
import "lib/proc.al"

// === The interface ===

// The type of a file, in FuseAttr.mode and FuseDir.add (S_IFDIR, S_IFREG,
// S_IFLNK; FUSE_TYPE is S_IFMT).
const FUSE_DIR = 16384
const FUSE_FILE = 32768
const FUSE_LINK = 40960
const FUSE_TYPE = 61440

// Errors that have the same number on every system.
const FUSE_EPERM = -1
const FUSE_ENOENT = -2
const FUSE_EIO = -5
const FUSE_EBADF = -9
const FUSE_EACCES = -13
const FUSE_EEXIST = -17
const FUSE_EXDEV = -18
const FUSE_ENOTDIR = -20
const FUSE_EISDIR = -21
const FUSE_EINVAL = -22
const FUSE_EFBIG = -27
const FUSE_ENOSPC = -28
const FUSE_EROFS = -30

// What a file is, as getattr gives it.
struct FuseAttr {
    mode: i64,      // FUSE_DIR, FUSE_FILE or FUSE_LINK | the permissions
    size: i64,      // bytes
    nlink: i64,     // names of the file; 0: 2 for a directory, else 1
    uid: i64,       // the owner; the user who mounted unless set
    gid: i64,
    atime_ns: i64,  // nanoseconds since 1970; the time of the mount unless set
    mtime_ns: i64,
    ctime_ns: i64,
    ino: i64,       // the number of the file; 0: the library's
    rdev: i64
}

// The names of a directory, which readdir adds.
struct FuseDir {
    names: *Vec<string>,
    modes: *Vec<i64>
}

impl FuseDir {
    fn new() (r: *FuseDir) {
        mut r = make(FuseDir)
        mut r.names = Vec::new()
        mut r.modes = Vec::new()
    }

    // One more name, with its type (FUSE_DIR, FUSE_FILE, FUSE_LINK; the
    // permissions do not matter).  The name is copied.
    fn add(self: *FuseDir, name: string, mode: i64) {
        self.names.push(str_from(str_bytes(name)))
        self.modes.push(mode)
    }

    fn len(self: *FuseDir) (r: i64) {
        mut r = self.names.len()
    }

    fn free(self: *FuseDir) {
        for s in self.names.items() {
            str_free(s)
        }
        self.names.free()
        self.modes.free()
        free(self)
    }
}

// A file or directory that the kernel knows by a number: its name in the
// directory of the number parent.
struct FuseNode {
    parent: i64,
    name: string,
    lookups: i64    // how often the kernel was told the number
}

// A file system and its mount.
struct Fuse {
    name: string,           // its name in the list of mounts

    getattr: fn(string, *FuseAttr) (i64),
    readdir: fn(string, *FuseDir) (i64),
    open: fn(string, i64) (i64),
    read: fn(string, i64, i64, [u8]) (i64),
    write: fn(string, i64, i64, [u8]) (i64),
    release: fn(string, i64) (i64),
    create: fn(string, i64) (i64),
    mkdir: fn(string, i64) (i64),
    unlink: fn(string) (i64),
    rmdir: fn(string) (i64),
    rename: fn(string, string) (i64),
    symlink: fn(string, string) (i64),
    readlink: fn(string, *Buf) (i64),
    truncate: fn(string, i64) (i64),
    chmod: fn(string, i64) (i64),
    utime: fn(string, i64, i64) (i64),

    debug: bool,            // a line on the standard error for every request
    read_only: bool,        // mounted read-only: the kernel refuses writes
    direct_io: bool,        // reads and writes go to the program every time,
                            // also beyond the size getattr gave (files
                            // whose bytes are made when they are read)
    cache_s: i64,           // seconds the kernel keeps names and attributes
    options: string,        // more options of the mount, "a,b=c"; "": none

    mountpoint: string,
    fd: i64,                // /dev/fuse, or the socket of the relay; -1: none
    keep: i64,              // what ends the mount when it closes; -1: none
    pid: i64,               // the relay, or mount_fusefs; 0: none
    guard: i64,             // the process that unmounts on FreeBSD; 0: none
    relay: bool,            // requests come from the relay (macOS)
    stopped: bool,
    gone: bool,             // the kernel ended the mount (DESTROY, ENODEV)
    minor: i64,             // the minor version of the protocol in use

    uid: i64,
    gid: i64,
    born_ns: i64,           // the time of the mount
    attr: *FuseAttr,        // the one that getattr fills
    nodes: *Vec<*FuseNode>, // by number; 1 is the top
    spare: *Vec<i64>,       // numbers that are free again
    names: *Map<string, i64>,   // "PARENT/NAME" to the number
    dirs: *Vec<*FuseDir>,   // the open directories, by handle - 1
    inb: [u8],              // a request
    out: [u8],              // an answer
    olen: i64               // its bytes; 0: no answer
}

// The permissions rwx of the owner, the group and the others as three
// digits of octal: fuse_perm(7, 5, 5) is 0755.
fn fuse_perm(owner: i64, group: i64, other: i64) (r: i64) {
    mut r = (owner << 6) | (group << 3) | other
}

// The errors whose number depends on the system.
fn fuse_enosys() (r: i64) {
    mut r = -78
    if __target_os() == TARGET_LINUX { mut r = -38 }
}

fn fuse_enotempty() (r: i64) {
    mut r = -66
    if __target_os() == TARGET_LINUX { mut r = -39 }
}

fn fuse_enametoolong() (r: i64) {
    mut r = -63
    if __target_os() == TARGET_LINUX { mut r = -36 }
}

// For read: the part of the bytes of text from offset on that fits in
// buf, copied there; how many.
fn fuse_reply_bytes(buf: [u8], offset: i64, text: [u8]) (r: i64) {
    mut r = 0
    if offset < text.len {
        mut r = text.len - offset
        if r > buf.len { mut r = buf.len }
        for i in 0..r {
            mut buf[i] = text[offset + i]
        }
    }
}

fn fuse_reply_text(buf: [u8], offset: i64, text: string) (r: i64) {
    mut r = fuse_reply_bytes(buf, offset, str_bytes(text))
}

// === The protocol ===

// The kinds of requests (opcode in <linux/fuse.h>).
const FUSE_OP_LOOKUP = 1
const FUSE_OP_FORGET = 2
const FUSE_OP_GETATTR = 3
const FUSE_OP_SETATTR = 4
const FUSE_OP_READLINK = 5
const FUSE_OP_SYMLINK = 6
const FUSE_OP_MKNOD = 8
const FUSE_OP_MKDIR = 9
const FUSE_OP_UNLINK = 10
const FUSE_OP_RMDIR = 11
const FUSE_OP_RENAME = 12
const FUSE_OP_LINK = 13
const FUSE_OP_OPEN = 14
const FUSE_OP_READ = 15
const FUSE_OP_WRITE = 16
const FUSE_OP_STATFS = 17
const FUSE_OP_RELEASE = 18
const FUSE_OP_FSYNC = 20
const FUSE_OP_FLUSH = 25
const FUSE_OP_INIT = 26
const FUSE_OP_OPENDIR = 27
const FUSE_OP_READDIR = 28
const FUSE_OP_RELEASEDIR = 29
const FUSE_OP_FSYNCDIR = 30
const FUSE_OP_ACCESS = 34
const FUSE_OP_CREATE = 35
const FUSE_OP_INTERRUPT = 36
const FUSE_OP_DESTROY = 38
const FUSE_OP_BATCH_FORGET = 42
const FUSE_OP_RENAME2 = 45

// Sizes: the header of a request and of an answer, the most bytes of a
// write, the room for a request and for an answer.
const FUSE_IN_HEADER = 40
const FUSE_OUT_HEADER = 16
const FUSE_MAX_WRITE = 131072
const FUSE_BUF = 139264
// The version of the protocol: 7, and at most this minor one.
const FUSE_MAJOR = 7
const FUSE_MINOR = 31
// Bits of fuse_init flags: reads in parallel, writes of more than a page.
const FUSE_ASYNC_READ = 1
const FUSE_BIG_WRITES = 32
// fuse_open_out open_flags: no page cache for the file.
const FUSE_FOPEN_DIRECT_IO = 1
// Bits of fuse_setattr_in valid.
const FUSE_SET_MODE = 1
const FUSE_SET_UID = 2
const FUSE_SET_GID = 4
const FUSE_SET_SIZE = 8
const FUSE_SET_ATIME = 16
const FUSE_SET_MTIME = 32
const FUSE_SET_ATIME_NOW = 128
const FUSE_SET_MTIME_NOW = 256
// The number of the top directory, and the number of a name that readdir
// does not know.
const FUSE_ROOT = 1
const FUSE_UNKNOWN_INO = 4294967295
// The longest name.
const FUSE_NAME_MAX = 255

fn fuse_get32(p: i64) (r: i64) {
    let s: [u32] = view([u32], p, 1)
    mut r = s[0]
}

fn fuse_put32(p: i64, v: i64) {
    let s: [u32] = view([u32], p, 1)
    mut s[0] = v
}

// The string at p, which ends with a zero byte before end: a copy of it,
// and the address after its zero byte.  "" and end when there is none.
fn fuse_cstr(p: i64, end: i64) (s: string, next: i64) {
    let n: i64 = 0
    while p + n < end && __byte_load(p, n) != 0 {
        mut n = n + 1
    }
    mut s = str_from(view([u8], p, n))
    mut next = p + n + 1
    if p + n >= end { mut next = end }
    return
}

// true when the last part of a name or a path is longer than a name may be.
fn fuse_too_long(name: string) (yes: bool) {
    let n = str_len(name)
    let i = n
    while i > 0 && __byte_load(name, i - 1) != '/' {
        mut i = i - 1
    }
    mut yes = n - i > FUSE_NAME_MAX
}

fn fuse_op_name(op: i64) (r: string) {
    mut r = "OP"
    match op {
        FUSE_OP_LOOKUP => { mut r = "LOOKUP" }
        FUSE_OP_FORGET => { mut r = "FORGET" }
        FUSE_OP_GETATTR => { mut r = "GETATTR" }
        FUSE_OP_SETATTR => { mut r = "SETATTR" }
        FUSE_OP_READLINK => { mut r = "READLINK" }
        FUSE_OP_SYMLINK => { mut r = "SYMLINK" }
        FUSE_OP_MKNOD => { mut r = "MKNOD" }
        FUSE_OP_MKDIR => { mut r = "MKDIR" }
        FUSE_OP_UNLINK => { mut r = "UNLINK" }
        FUSE_OP_RMDIR => { mut r = "RMDIR" }
        FUSE_OP_RENAME => { mut r = "RENAME" }
        FUSE_OP_LINK => { mut r = "LINK" }
        FUSE_OP_OPEN => { mut r = "OPEN" }
        FUSE_OP_READ => { mut r = "READ" }
        FUSE_OP_WRITE => { mut r = "WRITE" }
        FUSE_OP_STATFS => { mut r = "STATFS" }
        FUSE_OP_RELEASE => { mut r = "RELEASE" }
        FUSE_OP_FSYNC => { mut r = "FSYNC" }
        FUSE_OP_FLUSH => { mut r = "FLUSH" }
        FUSE_OP_INIT => { mut r = "INIT" }
        FUSE_OP_OPENDIR => { mut r = "OPENDIR" }
        FUSE_OP_READDIR => { mut r = "READDIR" }
        FUSE_OP_RELEASEDIR => { mut r = "RELEASEDIR" }
        FUSE_OP_FSYNCDIR => { mut r = "FSYNCDIR" }
        FUSE_OP_ACCESS => { mut r = "ACCESS" }
        FUSE_OP_CREATE => { mut r = "CREATE" }
        FUSE_OP_INTERRUPT => { mut r = "INTERRUPT" }
        FUSE_OP_DESTROY => { mut r = "DESTROY" }
        FUSE_OP_BATCH_FORGET => { mut r = "BATCH_FORGET" }
        FUSE_OP_RENAME2 => { mut r = "RENAME2" }
        _ => {}
    }
}

impl Fuse {
    // A file system named name, with no functions yet.
    fn new(name: string) (r: *Fuse) {
        mut r = make(Fuse)
        mut r.name = name
        mut r.cache_s = 1
        mut r.options = ""
        mut r.mountpoint = ""
        mut r.fd = -1
        mut r.keep = -1
        mut r.minor = FUSE_MINOR
        mut r.uid = __syscall(proc_nr(24, 102, 174, 24))
        mut r.gid = __syscall(proc_nr(47, 104, 176, 47))
        mut r.born_ns = __time_ns()
        mut r.attr = make(FuseAttr)
        mut r.nodes = Vec::new()
        mut r.spare = Vec::new()
        mut r.names = Map::new()
        mut r.dirs = Vec::new()
        mut r.inb = make([u8], FUSE_BUF)
        mut r.out = make([u8], FUSE_BUF)
        let none: *FuseNode = 0
        r.nodes.push(none)
        let top = make(FuseNode)
        mut top.name = ""
        mut top.lookups = 1
        r.nodes.push(top)
    }

    // === Numbers and paths ===

    fn key(self: *Fuse, parent: i64, name: string) (r: string) {
        let b = make(Buf)
        buf_num(b, parent)
        buf_byte(b, '/')
        buf_str(b, name)
        mut r = str_from(buf_view(b))
        buf_free(b)
        free(b)
    }

    // The number of the name in the directory parent, which the kernel
    // will know: a new one, or the one it has, told once more.
    fn lookup(self: *Fuse, parent: i64, name: string) (id: i64) {
        let k = self.key(parent, name)
        let had: Option<i64> = self.names.get(k)
        if let Some(n) = had {
            mut id = n
            let node = self.nodes.get(id)
            mut node.lookups = node.lookups + 1
            str_free(k)
            return
        }
        let node = make(FuseNode)
        mut node.parent = parent
        mut node.name = str_from(str_bytes(name))
        mut node.lookups = 1
        let spare: Option<i64> = self.spare.pop()
        if let Some(n) = spare {
            mut id = n
            self.nodes.set(id, node)
        } else {
            mut id = self.nodes.len()
            self.nodes.push(node)
        }
        let old = self.names.put(k, id)
    }

    // The kernel forgets the number n times.
    fn forget(self: *Fuse, id: i64, n: i64) {
        if id <= FUSE_ROOT || id >= self.nodes.len() { return }
        let node = self.nodes.get(id)
        if i64(node) == 0 { return }
        mut node.lookups = node.lookups - n
        if node.lookups > 0 { return }
        self.drop_name(node.parent, node.name, id)
        str_free(node.name)
        free(node)
        let none: *FuseNode = 0
        self.nodes.set(id, none)
        self.spare.push(id)
    }

    // The name in parent no longer leads to the number id (-1: to any).
    fn drop_name(self: *Fuse, parent: i64, name: string, id: i64) {
        let k = self.key(parent, name)
        let had: Option<i64> = self.names.get(k)
        if let Some(n) = had {
            if id < 0 || n == id {
                let gone = self.names.remove(k)
            }
        }
        str_free(k)
    }

    // The path of the number id, a new string: "/" for the top.
    fn path(self: *Fuse, id: i64) (r: string) {
        if id <= FUSE_ROOT || id >= self.nodes.len() {
            mut r = str_from(str_bytes("/"))
            return
        }
        let chain: *Vec<i64> = Vec::new()
        let at = id
        while at > FUSE_ROOT && at < self.nodes.len() {
            let node = self.nodes.get(at)
            if i64(node) == 0 { break }
            chain.push(at)
            mut at = node.parent
        }
        let b = make(Buf)
        let i = chain.len() - 1
        while i >= 0 {
            let node = self.nodes.get(chain.get(i))
            buf_byte(b, '/')
            buf_str(b, node.name)
            mut i = i - 1
        }
        if b.len == 0 { buf_byte(b, '/') }
        mut r = str_from(buf_view(b))
        buf_free(b)
        free(b)
        chain.free()
    }

    // The path of the name in the directory parent, a new string; from
    // the relay (parent 0) the name is the whole path.
    fn entry_path(self: *Fuse, parent: i64, name: string) (r: string) {
        if parent == 0 {
            mut r = str_from(str_bytes(name))
            return
        }
        let dir = self.path(parent)
        let b = make(Buf)
        buf_str(b, dir)
        if parent != FUSE_ROOT { buf_byte(b, '/') }
        buf_str(b, name)
        mut r = str_from(buf_view(b))
        buf_free(b)
        free(b)
        str_free(dir)
    }

    // The path of the file of a request whose fixed part ends at p: the
    // number's, or the one that the relay put there.
    fn node_path(self: *Fuse, id: i64, p: i64, end: i64) (r: string) {
        if id == 0 {
            let (s, next) = fuse_cstr(p, end)
            mut r = s
        } else {
            mut r = self.path(id)
        }
    }

    // The name in parent now leads to the number of from's name.
    fn moved(self: *Fuse, parent: i64, name: string, to_parent: i64, to_name: string) {
        if parent == 0 { return }
        self.drop_name(to_parent, to_name, -1)
        let k = self.key(parent, name)
        let had: Option<i64> = self.names.get(k)
        str_free(k)
        if let Some(id) = had {
            self.drop_name(parent, name, id)
            let node = self.nodes.get(id)
            str_free(node.name)
            mut node.parent = to_parent
            mut node.name = str_from(str_bytes(to_name))
            let k2 = self.key(to_parent, to_name)
            let old = self.names.put(k2, id)
        }
    }

    // === Answers ===

    fn put32(self: *Fuse, at: i64, v: i64) {
        fuse_put32(self.out.ptr + at, v)
    }

    fn put64(self: *Fuse, at: i64, v: i64) {
        __mem_store(self.out.ptr + at, v)
    }

    // An answer with n bytes after the header, which the caller wrote
    // from FUSE_OUT_HEADER on; error 0 or negative.
    fn answer(self: *Fuse, unique: i64, error: i64, n: i64) {
        let len = FUSE_OUT_HEADER + n
        if error != 0 { mut len = FUSE_OUT_HEADER }
        self.put32(0, len)
        self.put32(4, error)
        self.put64(8, unique)
        mut self.olen = len
    }

    // Zero bytes for an answer of n bytes.
    fn clear(self: *Fuse, n: i64) {
        let i = 0
        while i < n {
            __mem_store(self.out.ptr + FUSE_OUT_HEADER + i, 0)
            mut i = i + 8
        }
    }

    // getattr of path into self.attr, with what the program left unset
    // filled in.
    fn stat(self: *Fuse, path: string) (r: i64) {
        let a = self.attr
        mut *a = FuseAttr { uid: self.uid, gid: self.gid, atime_ns: self.born_ns,
                            mtime_ns: self.born_ns, ctime_ns: self.born_ns }
        if self.getattr == 0 {
            mut r = fuse_enosys()
            if str_eq(path, "/") {
                mut a.mode = FUSE_DIR | fuse_perm(7, 5, 5)
                mut r = 0
            }
            return
        }
        let f = self.getattr
        mut r = f(path, a)
        if a.nlink == 0 {
            mut a.nlink = 1
            if (a.mode & FUSE_TYPE) == FUSE_DIR { mut a.nlink = 2 }
        }
    }

    // struct fuse_attr (88 bytes) at the offset of the answer.
    fn put_attr(self: *Fuse, at: i64, id: i64) {
        let a = self.attr
        let ino = a.ino
        if ino == 0 { mut ino = id }
        if ino == 0 { mut ino = FUSE_UNKNOWN_INO }
        self.put64(at, ino)
        self.put64(at + 8, a.size)
        self.put64(at + 16, (a.size + 511) / 512)
        self.put64(at + 24, a.atime_ns / 1000000000)
        self.put64(at + 32, a.mtime_ns / 1000000000)
        self.put64(at + 40, a.ctime_ns / 1000000000)
        self.put32(at + 48, a.atime_ns % 1000000000)
        self.put32(at + 52, a.mtime_ns % 1000000000)
        self.put32(at + 56, a.ctime_ns % 1000000000)
        self.put32(at + 60, a.mode)
        self.put32(at + 64, a.nlink)
        self.put32(at + 68, a.uid)
        self.put32(at + 72, a.gid)
        self.put32(at + 76, a.rdev)
        self.put32(at + 80, 4096)
        self.put32(at + 84, 0)
    }

    // struct fuse_entry_out (128 bytes) for the name in parent, whose
    // attributes are in self.attr: the kernel learns its number.
    fn put_entry(self: *Fuse, parent: i64, name: string) {
        let id: i64 = 0
        if parent != 0 { mut id = self.lookup(parent, name) }
        let at = FUSE_OUT_HEADER
        self.put64(at, id)
        self.put64(at + 8, 0)
        self.put64(at + 16, self.cache_s)
        self.put64(at + 24, self.cache_s)
        self.put32(at + 32, 0)
        self.put32(at + 36, 0)
        self.put_attr(at + 40, id)
    }

    // The answer to a request that names a new file: its attributes,
    // after the function that made it gave e.
    fn answer_entry(self: *Fuse, unique: i64, e: i64, parent: i64, name: string, path: string) {
        if e < 0 {
            self.answer(unique, e, 0)
            return
        }
        let s = self.stat(path)
        if s < 0 {
            self.answer(unique, s, 0)
            return
        }
        self.clear(128)
        self.put_entry(parent, name)
        self.answer(unique, 0, 128)
    }

    // === Requests ===

    // Answer the request req (one whole message): the bytes of the
    // answer, a view of self.out, empty when the request takes none.
    fn handle(self: *Fuse, req: [u8]) (reply: [u8]) {
        mut self.olen = 0
        if req.len < FUSE_IN_HEADER {
            mut reply = self.out[0..0]
            return
        }
        let p = req.ptr
        let end = req.ptr + req.len
        let op = fuse_get32(p + 4)
        let unique = __mem_load(p + 8)
        let id = __mem_load(p + 16)
        let body = p + FUSE_IN_HEADER
        if self.debug {
            let line = make(Buf)
            buf_str(line, "fuse: ")
            buf_str(line, fuse_op_name(op))
            buf_byte(line, ' ')
            buf_num(line, op)
            buf_str(line, " node ")
            buf_num(line, id)
            buf_byte(line, '\n')
            let w = __os_write(2, line.ptr, line.len)
            buf_free(line)
            free(line)
        }
        match op {
            FUSE_OP_INIT => { self.on_init(unique, body) }
            FUSE_OP_LOOKUP => { self.on_lookup(unique, id, body, end) }
            FUSE_OP_FORGET => { self.forget(id, __mem_load(body)) }
            FUSE_OP_BATCH_FORGET => {
                let n = fuse_get32(body)
                for i in 0..n {
                    let at = body + 8 + i * 16
                    if at + 16 <= end { self.forget(__mem_load(at), __mem_load(at + 8)) }
                }
            }
            FUSE_OP_GETATTR => { self.on_getattr(unique, id, body + 16, end) }
            FUSE_OP_SETATTR => { self.on_setattr(unique, id, body, end) }
            FUSE_OP_READLINK => { self.on_readlink(unique, id, body, end) }
            FUSE_OP_SYMLINK => { self.on_symlink(unique, id, body, end) }
            FUSE_OP_MKNOD => { self.on_make(unique, id, body, 16, end, 0) }
            FUSE_OP_MKDIR => { self.on_make(unique, id, body, 8, end, 1) }
            FUSE_OP_CREATE => { self.on_create(unique, id, body, end) }
            FUSE_OP_UNLINK => { self.on_remove(unique, id, body, end, 0) }
            FUSE_OP_RMDIR => { self.on_remove(unique, id, body, end, 1) }
            FUSE_OP_RENAME => { self.on_rename(unique, id, body, 8, end) }
            FUSE_OP_RENAME2 => {
                if fuse_get32(body + 8) != 0 {
                    self.answer(unique, fuse_enosys(), 0)
                } else {
                    self.on_rename(unique, id, body, 16, end)
                }
            }
            FUSE_OP_OPEN => { self.on_open(unique, id, body, end) }
            FUSE_OP_READ => { self.on_read(unique, id, body, end) }
            FUSE_OP_WRITE => { self.on_write(unique, id, body, end) }
            FUSE_OP_RELEASE => { self.on_release(unique, id, body, end) }
            FUSE_OP_STATFS => { self.on_statfs(unique) }
            FUSE_OP_FLUSH => { self.answer(unique, 0, 0) }
            FUSE_OP_FSYNC => { self.answer(unique, 0, 0) }
            FUSE_OP_FSYNCDIR => { self.answer(unique, 0, 0) }
            FUSE_OP_OPENDIR => { self.on_opendir(unique, id, body, end) }
            FUSE_OP_READDIR => { self.on_readdir(unique, body) }
            FUSE_OP_RELEASEDIR => { self.on_releasedir(unique, body) }
            FUSE_OP_INTERRUPT => {}
            FUSE_OP_DESTROY => {
                mut self.stopped = true
                mut self.gone = true
                self.answer(unique, 0, 0)
            }
            _ => { self.answer(unique, fuse_enosys(), 0) }
        }
        mut reply = self.out[0..self.olen]
    }

    fn on_init(self: *Fuse, unique: i64, body: i64) {
        let major = fuse_get32(body)
        let minor = fuse_get32(body + 4)
        let readahead = fuse_get32(body + 8)
        let flags = fuse_get32(body + 12)
        self.clear(64)
        if major < FUSE_MAJOR {
            self.answer(unique, FUSE_EIO, 0)
            return
        }
        if major > FUSE_MAJOR {
            // the kernel asks again with the version of this side
            self.put32(FUSE_OUT_HEADER, FUSE_MAJOR)
            self.answer(unique, 0, 8)
            return
        }
        mut self.minor = minor
        if self.minor > FUSE_MINOR { mut self.minor = FUSE_MINOR }
        let at = FUSE_OUT_HEADER
        self.put32(at, FUSE_MAJOR)
        self.put32(at + 4, self.minor)
        self.put32(at + 8, readahead)
        self.put32(at + 12, flags & (FUSE_ASYNC_READ | FUSE_BIG_WRITES))
        // max_background and congestion_threshold (two u16)
        self.put32(at + 16, 16 | (12 << 16))
        self.put32(at + 20, FUSE_MAX_WRITE)
        // time_gran: nanoseconds
        self.put32(at + 24, 1)
        self.answer(unique, 0, 64)
    }

    fn on_lookup(self: *Fuse, unique: i64, parent: i64, body: i64, end: i64) {
        let (name, next) = fuse_cstr(body, end)
        if fuse_too_long(name) {
            self.answer(unique, fuse_enametoolong(), 0)
        } else {
            let path = self.entry_path(parent, name)
            self.answer_entry(unique, 0, parent, name, path)
            str_free(path)
        }
        str_free(name)
    }

    fn on_getattr(self: *Fuse, unique: i64, id: i64, p: i64, end: i64) {
        let path = self.node_path(id, p, end)
        let e = self.stat(path)
        if e < 0 {
            self.answer(unique, e, 0)
        } else {
            self.clear(104)
            self.put64(FUSE_OUT_HEADER, self.cache_s)
            self.put_attr(FUSE_OUT_HEADER + 16, id)
            self.answer(unique, 0, 104)
        }
        str_free(path)
    }

    fn on_setattr(self: *Fuse, unique: i64, id: i64, body: i64, end: i64) {
        let path = self.node_path(id, body + 88, end)
        let valid = fuse_get32(body)
        let e: i64 = 0
        if (valid & FUSE_SET_SIZE) != 0 {
            if self.truncate == 0 {
                mut e = fuse_enosys()
            } else {
                let f = self.truncate
                mut e = f(path, __mem_load(body + 16))
            }
        }
        if e >= 0 && (valid & FUSE_SET_MODE) != 0 {
            if self.chmod == 0 {
                mut e = fuse_enosys()
            } else {
                let f = self.chmod
                mut e = f(path, fuse_get32(body + 68) & 4095)
            }
        }
        if e >= 0 && (valid & (FUSE_SET_UID | FUSE_SET_GID)) != 0 {
            let s = self.stat(path)
            if (valid & FUSE_SET_UID) != 0 && fuse_get32(body + 76) != self.attr.uid { mut e = FUSE_EPERM }
            if (valid & FUSE_SET_GID) != 0 && fuse_get32(body + 80) != self.attr.gid { mut e = FUSE_EPERM }
        }
        if e >= 0 && (valid & (FUSE_SET_ATIME | FUSE_SET_MTIME)) != 0 && self.utime != 0 {
            let now = __time_ns()
            let at: i64 = -1
            let mt: i64 = -1
            if (valid & FUSE_SET_ATIME) != 0 {
                mut at = __mem_load(body + 32) * 1000000000 + fuse_get32(body + 56)
                if (valid & FUSE_SET_ATIME_NOW) != 0 { mut at = now }
            }
            if (valid & FUSE_SET_MTIME) != 0 {
                mut mt = __mem_load(body + 40) * 1000000000 + fuse_get32(body + 60)
                if (valid & FUSE_SET_MTIME_NOW) != 0 { mut mt = now }
            }
            let f = self.utime
            mut e = f(path, at, mt)
        }
        if e >= 0 {
            mut e = self.stat(path)
        }
        if e < 0 {
            self.answer(unique, e, 0)
        } else {
            self.clear(104)
            self.put64(FUSE_OUT_HEADER, self.cache_s)
            self.put_attr(FUSE_OUT_HEADER + 16, id)
            self.answer(unique, 0, 104)
        }
        str_free(path)
    }

    fn on_readlink(self: *Fuse, unique: i64, id: i64, body: i64, end: i64) {
        let path = self.node_path(id, body, end)
        if self.readlink == 0 {
            self.answer(unique, fuse_enosys(), 0)
        } else {
            let b = make(Buf)
            let f = self.readlink
            let e = f(path, b)
            let n = b.len
            if n > FUSE_BUF - FUSE_OUT_HEADER { mut n = FUSE_BUF - FUSE_OUT_HEADER }
            if e < 0 {
                self.answer(unique, e, 0)
            } else {
                for i in 0..n {
                    mut self.out[FUSE_OUT_HEADER + i] = __byte_load(b.ptr, i)
                }
                self.answer(unique, 0, n)
            }
            buf_free(b)
            free(b)
        }
        str_free(path)
    }

    fn on_symlink(self: *Fuse, unique: i64, parent: i64, body: i64, end: i64) {
        let (name, next) = fuse_cstr(body, end)
        let (target, after) = fuse_cstr(next, end)
        let path = self.entry_path(parent, name)
        let e = fuse_enosys()
        if fuse_too_long(name) {
            mut e = fuse_enametoolong()
        } else if self.symlink != 0 {
            let f = self.symlink
            mut e = f(target, path)
        }
        self.answer_entry(unique, e, parent, name, path)
        str_free(path)
        str_free(target)
        str_free(name)
    }

    // MKNOD (fixed 16 bytes) and MKDIR (8): a file or a directory.
    fn on_make(self: *Fuse, unique: i64, parent: i64, body: i64, fixed: i64, end: i64, dir: i64) {
        let mode = fuse_get32(body)
        let (name, next) = fuse_cstr(body + fixed, end)
        let path = self.entry_path(parent, name)
        let e = fuse_enosys()
        if fuse_too_long(name) {
            mut e = fuse_enametoolong()
        } else if dir == 1 {
            if self.mkdir != 0 {
                let f = self.mkdir
                mut e = f(path, mode & 4095)
            }
        } else if (mode & FUSE_TYPE) == FUSE_FILE && self.create != 0 {
            let f = self.create
            mut e = f(path, mode & 4095)
            if e >= 0 && self.release != 0 {
                let g = self.release
                let k = g(path, e)
            }
        }
        if e > 0 { mut e = 0 }
        self.answer_entry(unique, e, parent, name, path)
        str_free(path)
        str_free(name)
    }

    fn on_create(self: *Fuse, unique: i64, parent: i64, body: i64, end: i64) {
        let mode = fuse_get32(body + 4)
        let (name, next) = fuse_cstr(body + 16, end)
        let path = self.entry_path(parent, name)
        let fh = fuse_enosys()
        if fuse_too_long(name) {
            mut fh = fuse_enametoolong()
        } else if self.create != 0 {
            let f = self.create
            mut fh = f(path, mode & 4095)
        }
        if fh < 0 {
            self.answer(unique, fh, 0)
        } else {
            let e = self.stat(path)
            if e < 0 {
                self.answer(unique, e, 0)
            } else {
                self.clear(144)
                self.put_entry(parent, name)
                self.put64(FUSE_OUT_HEADER + 128, fh)
                if self.direct_io { self.put32(FUSE_OUT_HEADER + 136, FUSE_FOPEN_DIRECT_IO) }
                self.answer(unique, 0, 144)
            }
        }
        str_free(path)
        str_free(name)
    }

    fn on_remove(self: *Fuse, unique: i64, parent: i64, body: i64, end: i64, dir: i64) {
        let (name, next) = fuse_cstr(body, end)
        let path = self.entry_path(parent, name)
        let e = fuse_enosys()
        if dir == 1 && self.rmdir != 0 {
            let f = self.rmdir
            mut e = f(path)
        }
        if dir == 0 && self.unlink != 0 {
            let f = self.unlink
            mut e = f(path)
        }
        if e >= 0 {
            mut e = 0
            if parent != 0 { self.drop_name(parent, name, -1) }
        }
        self.answer(unique, e, 0)
        str_free(path)
        str_free(name)
    }

    fn on_rename(self: *Fuse, unique: i64, parent: i64, body: i64, fixed: i64, end: i64) {
        let to_parent = __mem_load(body)
        let (name, next) = fuse_cstr(body + fixed, end)
        let (to_name, after) = fuse_cstr(next, end)
        let from = self.entry_path(parent, name)
        let to = self.entry_path(to_parent, to_name)
        let e = fuse_enosys()
        if fuse_too_long(to_name) {
            mut e = fuse_enametoolong()
        } else if self.rename != 0 {
            let f = self.rename
            mut e = f(from, to)
        }
        if e >= 0 {
            mut e = 0
            self.moved(parent, name, to_parent, to_name)
        }
        self.answer(unique, e, 0)
        str_free(from)
        str_free(to)
        str_free(name)
        str_free(to_name)
    }

    fn on_open(self: *Fuse, unique: i64, id: i64, body: i64, end: i64) {
        let path = self.node_path(id, body + 8, end)
        let fh: i64 = 0
        if self.open != 0 {
            let f = self.open
            mut fh = f(path, fuse_get32(body))
        }
        if fh < 0 {
            self.answer(unique, fh, 0)
        } else {
            self.clear(16)
            self.put64(FUSE_OUT_HEADER, fh)
            if self.direct_io { self.put32(FUSE_OUT_HEADER + 8, FUSE_FOPEN_DIRECT_IO) }
            self.answer(unique, 0, 16)
        }
        str_free(path)
    }

    fn on_read(self: *Fuse, unique: i64, id: i64, body: i64, end: i64) {
        let path = self.node_path(id, body + 40, end)
        let fh = __mem_load(body)
        let offset = __mem_load(body + 8)
        let size = fuse_get32(body + 16)
        if size > FUSE_BUF - FUSE_OUT_HEADER { mut size = FUSE_BUF - FUSE_OUT_HEADER }
        let n = fuse_enosys()
        if self.read != 0 {
            let f = self.read
            mut n = f(path, fh, offset, self.out[FUSE_OUT_HEADER..FUSE_OUT_HEADER + size])
            if n > size { mut n = size }
        }
        if n < 0 {
            self.answer(unique, n, 0)
        } else {
            self.answer(unique, 0, n)
        }
        str_free(path)
    }

    fn on_write(self: *Fuse, unique: i64, id: i64, body: i64, end: i64) {
        let fh = __mem_load(body)
        let offset = __mem_load(body + 8)
        let size = fuse_get32(body + 16)
        let data = body + 40
        if data + size > end { mut size = end - data }
        let path = self.node_path(id, data + size, end)
        let n = fuse_enosys()
        if self.write != 0 {
            let f = self.write
            mut n = f(path, fh, offset, view([u8], data, size))
        }
        if n < 0 {
            self.answer(unique, n, 0)
        } else {
            self.clear(8)
            self.put32(FUSE_OUT_HEADER, n)
            self.answer(unique, 0, 8)
        }
        str_free(path)
    }

    fn on_release(self: *Fuse, unique: i64, id: i64, body: i64, end: i64) {
        let path = self.node_path(id, body + 24, end)
        if self.release != 0 {
            let f = self.release
            let e = f(path, __mem_load(body))
        }
        self.answer(unique, 0, 0)
        str_free(path)
    }

    fn on_statfs(self: *Fuse, unique: i64) {
        self.clear(80)
        let at = FUSE_OUT_HEADER
        // blocks, free, available (of 4096 bytes), files, free files
        self.put64(at, 262144)
        self.put64(at + 8, 262144)
        self.put64(at + 16, 262144)
        self.put64(at + 24, 1000000)
        self.put64(at + 32, 1000000)
        self.put32(at + 40, 4096)
        self.put32(at + 44, FUSE_NAME_MAX)
        self.put32(at + 48, 4096)
        self.answer(unique, 0, 80)
    }

    fn on_opendir(self: *Fuse, unique: i64, id: i64, body: i64, end: i64) {
        let path = self.node_path(id, body + 8, end)
        if self.readdir == 0 {
            self.answer(unique, fuse_enosys(), 0)
        } else {
            let d = FuseDir::new()
            d.add(".", FUSE_DIR)
            d.add("..", FUSE_DIR)
            let f = self.readdir
            let e = f(path, d)
            if e < 0 {
                d.free()
                self.answer(unique, e, 0)
            } else {
                // the first free handle
                let fh: i64 = 0
                let i = 0
                while i < self.dirs.len() && fh == 0 {
                    if i64(self.dirs.get(i)) == 0 { mut fh = i + 1 }
                    mut i = i + 1
                }
                if fh == 0 {
                    self.dirs.push(d)
                    mut fh = self.dirs.len()
                } else {
                    self.dirs.set(fh - 1, d)
                }
                self.clear(16)
                self.put64(FUSE_OUT_HEADER, fh)
                self.answer(unique, 0, 16)
            }
        }
        str_free(path)
    }

    fn dir_of(self: *Fuse, fh: i64) (d: *FuseDir) {
        mut d = 0
        if fh >= 1 && fh <= self.dirs.len() { mut d = self.dirs.get(fh - 1) }
    }

    // struct fuse_dirent for each name from offset on, as many as fit in
    // size bytes; the offset of each is the one of the next.
    fn on_readdir(self: *Fuse, unique: i64, body: i64) {
        let d = self.dir_of(__mem_load(body))
        let offset = __mem_load(body + 8)
        let size = fuse_get32(body + 16)
        if size > FUSE_BUF - FUSE_OUT_HEADER { mut size = FUSE_BUF - FUSE_OUT_HEADER }
        if i64(d) == 0 {
            self.answer(unique, FUSE_EBADF, 0)
            return
        }
        let n: i64 = 0
        let i = offset
        let full = false
        while i < d.len() && !full {
            let name = d.names.get(i)
            let len = str_len(name)
            let rec = (24 + len + 7) & -8
            if n + rec > size {
                mut full = true
            } else {
                let at = FUSE_OUT_HEADER + n
                self.put64(at, FUSE_UNKNOWN_INO)
                self.put64(at + 8, i + 1)
                self.put32(at + 16, len)
                self.put32(at + 20, (d.modes.get(i) & FUSE_TYPE) >> 12)
                for k in 0..len {
                    mut self.out[at + 24 + k] = __byte_load(name, k)
                }
                for k in 24 + len..rec {
                    mut self.out[at + k] = 0
                }
                mut n = n + rec
                mut i = i + 1
            }
        }
        self.answer(unique, 0, n)
    }

    fn on_releasedir(self: *Fuse, unique: i64, body: i64) {
        let fh = __mem_load(body)
        let d = self.dir_of(fh)
        if i64(d) != 0 {
            d.free()
            let none: *FuseDir = 0
            self.dirs.set(fh - 1, none)
        }
        self.answer(unique, 0, 0)
    }

    // === The mount ===

    // Mount the file system at the directory mountpoint: 0, or a
    // negative error number (with a line on the standard error).
    fn mount(self: *Fuse, mountpoint: string) (r: i64) {
        // a path from the top: fusermount3 unmounts from another folder
        mut self.mountpoint = fuse_absolute(mountpoint)
        mut self.stopped = false
        mut self.gone = false
        if __target_os() == TARGET_LINUX {
            mut r = self.mount_linux()
        } else if __target_os() == TARGET_FREEBSD {
            mut r = self.mount_freebsd()
        } else if __target_os() == TARGET_MACOS {
            mut r = self.mount_relay()
        } else {
            mut r = fuse_enosys()
        }
    }

    // The options of the mount, "a,b,c" in a new string.
    fn mount_options(self: *Fuse, more: string) (r: string) {
        let b = make(Buf)
        buf_str(b, more)
        if self.read_only {
            if b.len > 0 { buf_byte(b, ',') }
            buf_str(b, "ro")
        }
        if str_len(self.options) > 0 {
            if b.len > 0 { buf_byte(b, ',') }
            buf_str(b, self.options)
        }
        mut r = str_from(buf_view(b))
        buf_free(b)
        free(b)
    }

    fn mount_linux(self: *Fuse) (r: i64) {
        let prog = fuse_find(["/usr/bin/fusermount3", "/bin/fusermount3", "/usr/local/bin/fusermount3",
                              "/usr/bin/fusermount", "/bin/fusermount"])
        if prog == 0 {
            os_eprintln("fuse: no fusermount3 (the package fuse3)")
            mut r = FUSE_ENOENT
            return
        }
        let pair = __malloc(16)
        mut r = __socket_pair(1, 1, 0, pair)
        if r < 0 {
            __release(pair, 16)
            return
        }
        let mine = __mem_load(pair) & 4294967295
        let its = (__mem_load(pair) >> 32) & 4294967295
        __release(pair, 16)
        let first = make(Buf)
        buf_str(first, "fsname=")
        buf_str(first, self.name)
        buf_str(first, ",subtype=")
        buf_str(first, self.name)
        buf_str(first, ",default_permissions")
        let opts = self.mount_options(str_from(buf_view(first)))
        buf_free(first)
        free(first)
        let pid = fuse_spawn(prog, [prog, "-o", opts, "--", self.mountpoint], ["_FUSE_COMMFD=3"], its)
        let e = __os_close(its)
        str_free(opts)
        if pid < 0 {
            mut e = __os_close(mine)
            mut r = pid
            return
        }
        let fd = fuse_recv_fd(mine)
        if fd < 0 {
            // fusermount3 said why on the standard error
            let st = __malloc(16)
            let w = __os_wait(pid, st)
            __release(st, 16)
            mut e = __os_close(mine)
            mut r = fd
            if r == 0 { mut r = FUSE_EIO }
            return
        }
        let st = __malloc(16)
        let w = __os_wait(pid, st)
        __release(st, 16)
        mut e = __os_close(mine)
        mut self.fd = fd
        // fusermount3's own auto_unmount checks the mount in a way that
        // AppArmor refuses on Ubuntu: a process of the library unmounts
        let (guard, keep) = fuse_guard(self.mountpoint, prog)
        mut self.guard = guard
        mut self.keep = keep
        mut r = 0
    }

    fn mount_freebsd(self: *Fuse) (r: i64) {
        let fd = __os_open("/dev/fuse", 2)
        if fd < 0 {
            os_eprintln("fuse: cannot open /dev/fuse (kldload fusefs)")
            mut r = fd
            return
        }
        let opts = self.mount_options("default_permissions")
        let pid = fuse_spawn("/sbin/mount_fusefs", ["mount_fusefs", "-o", opts, "3", self.mountpoint],
                             ["MOUNT_FUSEFS_CALL_BY_LIB=1"], fd)
        str_free(opts)
        if pid < 0 {
            let e = __os_close(fd)
            mut r = pid
            return
        }
        // mount_fusefs waits for nothing that this side must answer, but
        // the kernel's INIT comes when the mount is there: wait for
        // either
        let pfd: i64 = __alloca(16)
        let st: i64 = __alloca(16)
        mut r = 1
        while r == 1 {
            __mem_store(pfd, fd | (1 << 32))
            let k = __poll(pfd, 1, 100)
            if k > 0 {
                mut r = 0
            } else {
                // wait4(pid, st, WNOHANG)
                __mem_store(st, 0)
                let w = __syscall(7, pid, st, 1, 0)
                if w == pid {
                    let s = __mem_load(st) & 65535
                    if (s & 127) != 0 || ((s >> 8) & 255) != 0 {
                        mut r = FUSE_EIO
                    }
                    if r == 1 {
                        // mounted: the INIT is on its way
                        mut r = 0
                    }
                    mut pid = 0
                }
            }
        }
        if r == 0 && pid > 0 {
            // The INIT is the last step of the mount in the kernel
            // (fuse_vfsop_mount): mount_fusefs ends at once.  Waited for
            // here, it is no zombie while the file system is mounted.
            __mem_store(st, 0)
            let w = __syscall(7, pid, st, 0, 0)
            while w == -4 {
                mut w = __syscall(7, pid, st, 0, 0)
            }
            if w == pid {
                let s = __mem_load(st) & 65535
                if (s & 127) != 0 || ((s >> 8) & 255) != 0 {
                    mut r = FUSE_EIO
                }
            }
            mut pid = 0
        }
        if r < 0 {
            let e = __os_close(fd)
            return
        }
        mut self.pid = pid
        mut self.fd = fd
        let (guard, keep) = fuse_guard(self.mountpoint, "")
        mut self.guard = guard
        mut self.keep = keep
    }

    fn mount_relay(self: *Fuse) (r: i64) {
        let prog = fuse_relay_path()
        if prog == 0 {
            os_eprintln("fuse: no alang-fuse-relay (tools/fuse/build.sh builds it; macFUSE or FUSE-T must be there)")
            mut r = FUSE_ENOENT
            return
        }
        let pair = __malloc(16)
        mut r = __socket_pair(1, 1, 0, pair)
        if r < 0 {
            __release(pair, 16)
            return
        }
        let mine = __mem_load(pair) & 4294967295
        let its = (__mem_load(pair) >> 32) & 4294967295
        __release(pair, 16)
        // the relay adds the name and the options that macFUSE wants
        let opts = self.mount_options("")
        let argv: *Vec<string> = Vec::new()
        argv.push(prog)
        if self.debug { argv.push("-d") }
        if str_len(opts) > 0 {
            argv.push("-o")
            argv.push(opts)
        }
        argv.push(self.mountpoint)
        let args = make([string], argv.len())
        for i in 0..argv.len() { mut args[i] = argv.get(i) }
        argv.free()
        let env = make(Buf)
        buf_str(env, "ALANG_FUSE_NAME=")
        buf_str(env, self.name)
        let pid = fuse_spawn(prog, args, ["ALANG_FUSE_FD=3", str_from(buf_view(env))], its)
        buf_free(env)
        free(env)
        let e = __os_close(its)
        str_free(opts)
        if pid < 0 {
            mut e = __os_close(mine)
            mut r = pid
            return
        }
        mut self.relay = true
        mut self.pid = pid
        mut self.fd = mine
        mut r = 0
    }

    // One request into self.inb: its bytes, 0 when the other side has
    // ended, or a negative error number.
    fn next(self: *Fuse) (n: i64) {
        mut n = __os_read(self.fd, self.inb.ptr, self.inb.len)
        if !self.relay || n <= 0 { return }
        // the relay's socket is a stream: the rest of the message
        while n > 0 && (n < 4 || n < fuse_get32(self.inb.ptr)) {
            let want = self.inb.len - n
            if n >= 4 && fuse_get32(self.inb.ptr) <= self.inb.len { mut want = fuse_get32(self.inb.ptr) - n }
            if want <= 0 {
                mut n = FUSE_EIO
                return
            }
            let k = __os_read(self.fd, self.inb.ptr + n, want)
            if k <= 0 {
                mut n = k
                if k == 0 { mut n = FUSE_EIO }
                return
            }
            mut n = n + k
        }
    }

    // Answer requests until the file system is unmounted: 0, or the
    // error that ended it.
    fn serve(self: *Fuse) (r: i64) {
        mut r = 0
        while !self.stopped {
            let n = self.next()
            if n == 0 {
                mut self.stopped = true
                mut self.gone = true
            } else if n < 0 {
                // EINTR, EAGAIN, and ENOENT for a request that was taken
                // back, are no end; ENODEV is the unmount
                if n == -19 {
                    mut self.stopped = true
                    mut self.gone = true
                } else if n != -4 && n != -11 && n != -35 && n != FUSE_ENOENT {
                    mut r = n
                    mut self.stopped = true
                }
            } else {
                let reply = self.handle(self.inb[0..n])
                if reply.len > 0 {
                    let w = os_write_all(self.fd, reply)
                }
            }
        }
    }

    // Unmount: 0, or a negative error number.  serve() then returns.
    fn unmount(self: *Fuse) (r: i64) {
        mut r = 0
        if __target_os() == TARGET_LINUX && self.fd >= 0 {
            let prog = fuse_find(["/usr/bin/fusermount3", "/bin/fusermount3", "/usr/local/bin/fusermount3",
                                  "/usr/bin/fusermount", "/bin/fusermount"])
            if prog != 0 {
                let pid = fuse_spawn(prog, [prog, "-u", "-q", "-z", self.mountpoint], make([string], 0), -1)
                if pid > 0 {
                    let st = __malloc(16)
                    let w = __os_wait(pid, st)
                    mut r = -((__mem_load(st) >> 8) & 255)
                    __release(st, 16)
                }
            }
        } else if __target_os() == TARGET_FREEBSD && self.fd >= 0 {
            // unmount(2)
            mut r = __syscall(22, self.mountpoint, 0)
        } else if self.relay && self.fd >= 0 {
            // the relay unmounts when its socket ends
            mut r = proc_shutdown(self.fd)
        }
    }

    // After serve(): the descriptors and processes of the mount.
    fn close(self: *Fuse) {
        let one: i64 = __alloca(16)
        if self.fd >= 0 {
            let e = __os_close(self.fd)
            mut self.fd = -1
        }
        if self.keep >= 0 {
            // the guard unmounts (when nothing else did) and ends; a
            // byte first when the mount is gone: the path may already
            // be another mount's (one mounted over it, or a new one)
            if self.gone {
                __mem_store(one, 1)
                let w = __os_write(self.keep, one, 1)
            }
            let e = __os_close(self.keep)
            mut self.keep = -1
        }
        if self.guard > 0 {
            let st = __malloc(16)
            let w = __os_wait(self.guard, st)
            __release(st, 16)
            mut self.guard = 0
        }
        if self.relay && self.pid > 0 {
            let st = __malloc(16)
            let w = __os_wait(self.pid, st)
            __release(st, 16)
            mut self.pid = 0
        }
    }

    // The whole program: mount at the first argument and serve until
    // the file system is unmounted (fusermount3 -u, umount, or the end
    // of the program).  Options: -d a line for every request, -r
    // read-only, -o more options of the mount.  The exit status.
    fn main(self: *Fuse, args: [string]) (r: i64) {
        let mountpoint: string = 0
        let i = 1
        mut r = 0
        while i < args.len {
            let a = args[i]
            if str_eq(a, "-d") {
                mut self.debug = true
            } else if str_eq(a, "-r") {
                mut self.read_only = true
            } else if str_eq(a, "-f") {
                // always in the foreground
            } else if str_eq(a, "-o") && i + 1 < args.len {
                mut i = i + 1
                mut self.options = args[i]
            } else if mountpoint == 0 && str_len(a) > 0 && __byte_load(a, 0) != '-' {
                mut mountpoint = a
            } else {
                mut r = 2
            }
            mut i = i + 1
        }
        if mountpoint == 0 || r != 0 {
            let b = make(Buf)
            buf_str(b, "usage: ")
            if args.len > 0 { buf_str(b, args[0]) }
            buf_str(b, " MOUNTPOINT [-d] [-r] [-o OPTIONS]\n")
            let w = __os_write(2, b.ptr, b.len)
            buf_free(b)
            free(b)
            mut r = 2
            return
        }
        let e = self.mount(mountpoint)
        if e < 0 {
            let b = make(Buf)
            buf_str(b, "fuse: cannot mount ")
            buf_str(b, mountpoint)
            buf_str(b, ": error ")
            buf_num(b, -e)
            buf_byte(b, '\n')
            let w = __os_write(2, b.ptr, b.len)
            buf_free(b)
            free(b)
            mut r = 1
            return
        }
        let s = self.serve()
        self.close()
        if s < 0 { mut r = 1 }
    }
}

// === Processes ===

// The path from the top of the folder path (one that begins with "/" as
// it is, another after the working folder), a new string.
fn fuse_absolute(path: string) (r: string) {
    if str_len(path) > 0 && __byte_load(path, 0) == '/' {
        mut r = str_from(str_bytes(path))
        return
    }
    let cwd = __malloc(1024)
    if proc_cwd(cwd) == 0 {
        __release(cwd, 1024)
        mut r = str_from(str_bytes(path))
        return
    }
    let b = make(Buf)
    buf_str(b, cwd)
    if b.len > 1 { buf_byte(b, '/') }
    let p = path
    // "./x" is "x"
    while __byte_load(p, 0) == '.' && __byte_load(p, 1) == '/' { mut p = p + 2 }
    if !str_eq(p, ".") { buf_str(b, p) }
    while b.len > 1 && __byte_load(b.ptr, b.len - 1) == '/' { mut b.len = b.len - 1 }
    mut r = str_from(buf_view(b))
    buf_free(b)
    free(b)
    __release(cwd, 1024)
}

// The first of the paths that is a file there, or 0.
fn fuse_find(paths: [string]) (r: string) {
    mut r = 0
    for p in paths {
        if r == 0 {
            let fd = __os_open(p, 0)
            if fd >= 0 {
                let e = __os_close(fd)
                mut r = p
            }
        }
    }
    free(paths)
}

// Where the relay of macOS is, or 0.
fn fuse_relay_path() (r: string) {
    mut r = 0
    let named = os_env("ALANG_FUSE_RELAY")
    if named != 0 {
        mut r = fuse_find([named])
        if r != 0 { return }
    }
    let home = os_env("ALANG_HOME")
    if home != 0 {
        mut r = fuse_find([str_cat(home, "/bin/alang-fuse-relay")])
        if r != 0 { return }
    }
    let me = os_env("HOME")
    if me != 0 {
        mut r = fuse_find([str_cat(me, "/.alang/bin/alang-fuse-relay")])
        if r != 0 { return }
    }
    mut r = fuse_find(["/usr/local/bin/alang-fuse-relay"])
}

// The vector of the addresses of the strings, 0 at the end, in new
// memory.
fn fuse_vector(xs: [string]) (r: i64) {
    mut r = __malloc((xs.len + 1) * 8)
    for i in 0..xs.len {
        __mem_store(r + i * 8, i64(xs[i]))
    }
}

// Start the program at path with the arguments args (its name first) and
// the environment env, the descriptors 0 to 2 of this process and fd3 as
// its descriptor 3 (-1: none), all others closed.  Its number, or a
// negative error number.
fn fuse_spawn(path: string, args: [string], env: [string], fd3: i64) (pid: i64) {
    let av = fuse_vector(args)
    let ev = fuse_vector(env)
    mut pid = __os_fork()
    if pid == 0 {
        if fd3 >= 0 {
            if fd3 != 3 {
                let e = __os_dup2(fd3, 3)
            }
            let e = proc_close_from(4, -1)
        } else {
            let e = proc_close_from(3, -1)
        }
        let e = __os_exec(path, av, ev)
        __os_exit(127)
    }
    __release(av, (args.len + 1) * 8)
    __release(ev, (env.len + 1) * 8)
    free(args)
    free(env)
}

// The descriptor that fusermount3 sends over the socket fd (SCM_RIGHTS),
// 0 when it sent none, or a negative error number.  Linux only.
fn fuse_recv_fd(fd: i64) (r: i64) {
    let msg: i64 = __alloca(64)
    let iov: i64 = __alloca(16)
    let byte: i64 = __alloca(16)
    let ctl: i64 = __alloca(32)
    for i in 0..8 { __mem_store(msg + i * 8, 0) }
    for i in 0..4 { __mem_store(ctl + i * 8, 0) }
    __mem_store(iov, byte)
    __mem_store(iov + 8, 1)
    // struct msghdr: name, namelen, iov, iovlen, control, controllen, flags
    __mem_store(msg + 16, iov)
    __mem_store(msg + 24, 1)
    __mem_store(msg + 32, ctl)
    __mem_store(msg + 40, 24)
    // recvmsg
    let nr = 47
    if __target_cpu() == TARGET_AARCH64 { mut nr = 212 }
    mut r = __syscall(nr, fd, msg, 0)
    while r == -4 {
        mut r = __syscall(nr, fd, msg, 0)
    }
    if r <= 0 { return }
    // struct cmsghdr: len (8 bytes), level SOL_SOCKET 1, type SCM_RIGHTS 1
    mut r = 0
    if __mem_load(ctl) >= 20 && fuse_get32(ctl + 8) == 1 && fuse_get32(ctl + 12) == 1 {
        mut r = fuse_get32(ctl + 16)
    }
}

// A process that unmounts mountpoint when this one ends: it waits for the
// end of a socket whose other side, keep, only this process holds, and
// then runs prog -u -q -z (fusermount3, Linux) or unmounts itself
// (FreeBSD), unless a byte came first (close: the kernel already ended
// the mount).  Its number and keep, or 0 and -1.
fn fuse_guard(mountpoint: string, prog: string) (r: i64, keep: i64) {
    let b: i64 = __alloca(16)
    let all: i64 = __alloca(16)
    let pair = __malloc(16)
    mut keep = -1
    let e = __socket_pair(1, 1, 0, pair)
    if e < 0 {
        __release(pair, 16)
        mut r = 0
        return
    }
    let mine = __mem_load(pair) & 4294967295
    let its = (__mem_load(pair) >> 32) & 4294967295
    __release(pair, 16)
    let av = fuse_vector([prog, "-u", "-q", "-z", mountpoint])
    let ev = fuse_vector(make([string], 0))
    mut r = __os_fork()
    if r == 0 {
        // Every signal blocked, as in the process of fusermount3's
        // auto_unmount: only SIGKILL ends it before the unmount.  On
        // FreeBSD it has the program's name, so pkill NAME reaches it
        // too, as do kills of every process of a program (timeout(1),
        // a service manager): the file system's process ends, and this
        // one still unmounts.  sigprocmask(SIG_BLOCK), rt_sigprocmask on
        // Linux, whose SIG_BLOCK is 0.
        __mem_store(all, -1)
        __mem_store(all + 8, -1)
        if __target_os() == TARGET_LINUX {
            mut e = __syscall(proc_nr(48, 14, 135, 340), 0, all, 0, 8)
        } else {
            mut e = __syscall(proc_nr(48, 14, 135, 340), 1, all, 0)
        }
        // a session of its own, which Ctrl-C at the terminal does not
        // reach, and on Linux a name of its own (PR_SET_NAME)
        mut e = __syscall(proc_nr(147, 112, 157, 147))
        if __target_os() == TARGET_LINUX {
            mut e = __syscall(proc_nr(0, 157, 167, 0), 15, "fuse-guard", 0, 0, 0)
        }
        // the device is the file system's process's only, or the kernel
        // would not see that it ended
        mut e = __os_dup2(its, 3)
        mut e = proc_close_from(4, -1)
        mut e = __os_close(0)
        mut e = __os_close(1)
        // a byte before the end: the file system was unmounted, and
        // whatever is at mountpoint now is not this one's
        let told = false
        let n = __os_read(3, b, 8)
        while n != 0 {
            if n > 0 { mut told = true }
            mut n = __os_read(3, b, 8)
        }
        if told {
            mut e = 0
        } else if str_len(prog) > 0 {
            mut e = __os_exec(prog, av, ev)
        } else if __syscall(22, mountpoint, 0) < 0 {
            // unmount, then by force (MNT_FORCE)
            mut e = __syscall(22, mountpoint, 524288)
        }
        __os_exit(0)
    }
    __release(av, 48)
    __release(ev, 8)
    mut e = __os_close(its)
    mut keep = mine
    if r < 0 {
        mut r = 0
        mut e = __os_close(mine)
        mut keep = -1
    }
}
