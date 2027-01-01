// lib/os.al: files, the standard streams and the end of the program,
// without calls of builtins.
//
// The functions wrap the builtins __os_open, __os_read, __os_write, ... so
// that a program names what it wants: os_open(path) reads, os_create(path)
// writes a new file, os_seek_end(fd, 0) goes to the end.  Bytes are slices
// ([u8]) or strings, never an address and a length.  A call that fails
// gives a negative number, the error number of the system with a minus
// sign (-2: no such file, -13: no permission); os_ok(n) says whether a
// result is no error.
//
//   import "lib/os.al"
//
//   let fd = os_create("notes.txt")
//   os_write_str(fd, "one\ntwo\n")
//   os_close(fd)
//   let text = os_read_file("notes.txt")     // the bytes, a [u8]
//   os_write(os_stdout(), text)
//
// The descriptors 0, 1 and 2 are os_stdin(), os_stdout() and os_stderr();
// os_env(name) is a variable of the environment.
//
// Directories:
//
//   os_mkdirs("mail/ann/new")                // every directory on the way
//   let d = os_dir_open("mail/ann/new")      // 0 when it cannot be read
//   while os_dir_next(d) {                   // "." and ".." are left out
//       println(str_from(d.name))            // d.kind: OS_KIND_FILE, ...
//   }
//   os_dir_close(d)
//   os_rename("mail/ann/new/1", "mail/ann/cur/1")   // in one step
//
// os_create_new(path) makes a file only when there is none (the way to a
// name that is one's own, or a lock), os_lock(fd, OS_LOCK_ALONE) waits
// for the lock of a whole file (flock), os_mode(path) and os_fmode(fd)
// give the nine bits of its permissions (384 for 0600).

// The standard input, output and error.
import "lib/target.al"

fn os_stdin() (r: i64) { mut r = 0 }
fn os_stdout() (r: i64) { mut r = 1 }
fn os_stderr() (r: i64) { mut r = 2 }

// true when r, the result of a function of this file or of a system call,
// is no error.
fn os_ok(r: i64) (ok: bool) { mut ok = r >= 0 }

// true when r says that a descriptor without waiting has nothing for now
// (EAGAIN: 35 on macOS and FreeBSD, 11 on Linux); the coroutine waits
// with io_wait and tries again.
fn os_again(r: i64) (yes: bool) { mut yes = r == -35 || r == -11 }

// The file at path, open to read from its start.
fn os_open(path: string) (fd: i64) { mut fd = __os_open(path, 0) }

// The file at path, open to write over its bytes from its start; it must
// be there (os_create makes one).
fn os_open_write(path: string) (fd: i64) { mut fd = __os_open(path, 1) }

// The file at path, open to read and to write.
fn os_open_rw(path: string) (fd: i64) { mut fd = __os_open(path, 2) }

// A new empty file at path, open to write, that its owner may read and
// write and others read (0644); a file that is there is emptied.
fn os_create(path: string) (fd: i64) { mut fd = __os_create(path, 420) }

// As os_create, with the permissions mode (0o755 is 493).
fn os_create_mode(path: string, mode: i64) (fd: i64) { mut fd = __os_create(path, mode) }

// Up to buf.len bytes into buf: how many came, 0 at the end of the file.
fn os_read(fd: i64, buf: [u8]) (n: i64) { mut n = __os_read(fd, buf.ptr, buf.len) }

// The bytes: how many went out (a pipe or a socket may take fewer).
fn os_write(fd: i64, bytes: [u8]) (n: i64) { mut n = __os_write(fd, bytes.ptr, bytes.len) }

// The bytes of the string s, without its zero byte.
fn os_write_str(fd: i64, s: string) (n: i64) { mut n = __os_write(fd, s, __str_len(s)) }

// Every byte, also when the descriptor takes them in parts: bytes.len, or
// the error that stopped it.
fn os_write_all(fd: i64, bytes: [u8]) (n: i64) {
    mut n = 0
    while n < bytes.len {
        let k = __os_write(fd, bytes.ptr + n, bytes.len - n)
        if k < 0 { return k }
        mut n = n + k
    }
}

// The text on the standard error, with a line end.
fn os_eprintln(s: string) {
    let n = os_write_str(2, s)
    mut n = os_write_str(2, "\n")
}

// 0, or the error of the system.
fn os_close(fd: i64) (r: i64) { mut r = __os_close(fd) }

// The place to read or write next, from the start of the file, from where
// it is, from the end of the file; the new place from the start.
fn os_seek_to(fd: i64, off: i64) (r: i64) { mut r = __os_seek(fd, off, 0) }
fn os_seek_by(fd: i64, off: i64) (r: i64) { mut r = __os_seek(fd, off, 1) }
fn os_seek_end(fd: i64, off: i64) (r: i64) { mut r = __os_seek(fd, off, 2) }

// The size of the open file in bytes; the place to read stays.
fn os_size(fd: i64) (n: i64) {
    let here = __os_seek(fd, 0, 1)
    mut n = __os_seek(fd, 0, 2)
    let back = __os_seek(fd, here, 0)
}

// What was written to fd is on the disk.
fn os_sync(fd: i64) (r: i64) { mut r = __os_sync(fd) }

// The file is n bytes long; bytes added read as 0.
fn os_truncate(fd: i64, n: i64) (r: i64) { mut r = __os_truncate(fd, n) }

// The file at path is gone (its name; the bytes stay while it is open).
fn os_remove(path: string) (r: i64) { mut r = __os_unlink(path) }

// The whole file at path as a new slice (free(bytes) gives it back); an
// empty slice when it cannot be read, and the error in g_os_err.
let g_os_err: i64 = 0
fn os_read_file(path: string) (bytes: [u8]) {
    mut g_os_err = 0
    let fd = __os_open(path, 0)
    if fd < 0 {
        mut g_os_err = fd
        return
    }
    let size = os_size(fd)
    if size < 0 {
        mut g_os_err = size
        let e = __os_close(fd)
        return
    }
    mut bytes = make([u8], size)
    let got = 0
    while got < size {
        let k = __os_read(fd, bytes.ptr + got, size - got)
        if k < 0 {
            mut g_os_err = k
            free(bytes)
            mut bytes = make([u8], 0)
            mut size = 0
        } else {
            // a file that got shorter while it was read: the rest is 0
            if k == 0 { mut size = got } else { mut got = got + k }
        }
    }
    let e = __os_close(fd)
}

// The bytes as the file at path, new or emptied: bytes.len, or the error.
fn os_write_file(path: string, bytes: [u8]) (n: i64) {
    let fd = __os_create(path, 420)
    if fd < 0 { return fd }
    mut n = os_write_all(fd, bytes)
    let e = __os_close(fd)
    if n >= 0 && e < 0 { mut n = e }
}

// A new file at path, open to write, 0644, only when there is no file
// there: the descriptor, or -17 (EEXIST) when there is one.  Two
// programs that try the same name at once never both get it.
fn os_create_new(path: string) (fd: i64) { mut fd = __os_create_new(path, 420) }

// As os_create_new, with the permissions mode.
fn os_create_new_mode(path: string, mode: i64) (fd: i64) { mut fd = __os_create_new(path, mode) }

// The permissions of the file or directory at path, its nine bits (0600,
// that only its owner may read and write, is 384), or a negative error
// number (-2: there is none).  A link is followed.  The way to see that
// nobody widened those of a file with a key or a password.
fn os_mode(path: string) (r: i64) {
    let st: i64 = __alloca(256)
    mut r = -38
    if __target_os() == TARGET_MACOS {
        // stat64
        mut r = __syscall(338, path, st)
    } else if __target_os() == TARGET_LINUX {
        // newfstatat(AT_FDCWD, path, st, 0)
        if __target_cpu() == TARGET_X86_64 {
            mut r = __syscall(262, -100, path, st, 0)
        } else {
            mut r = __syscall(79, -100, path, st, 0)
        }
    } else if __target_os() == TARGET_FREEBSD {
        // fstatat(AT_FDCWD, path, st, 0)
        mut r = __syscall(552, -100, path, st, 0)
    }
    if r >= 0 { mut r = os_stat_mode(st) }
}

// The same for the open file fd.
fn os_fmode(fd: i64) (r: i64) {
    let st: i64 = __alloca(256)
    mut r = -38
    if __target_os() != TARGET_WEB { mut r = __os_fstat(fd, st) }
    if r >= 0 { mut r = os_stat_mode(st) }
}

// The nine bits of st_mode in the struct stat of the system at st: at +4
// on macOS (stat64), +24 on Linux x86-64 and FreeBSD, +16 on Linux
// aarch64.
fn os_stat_mode(st: i64) (r: i64) {
    let off: i64 = 4
    if __target_os() == TARGET_FREEBSD {
        mut off = 24
    } else if __target_os() == TARGET_LINUX {
        mut off = 16
        if __target_cpu() == TARGET_X86_64 { mut off = 24 }
    }
    mut r = __byte_load(st, off) | (__byte_load(st, off + 1) << 8)
    mut r = r & 511
}

// The file or directory at from is at to now, in one step (on the same
// disk): a file at to is replaced, as is an empty directory when from is
// one.  0, or the error (-18: another disk).
fn os_rename(from: string, to: string) (r: i64) { mut r = __os_rename(from, to) }

// Locks on a whole open file (flock): shared, for one program alone, or
// none, with OS_LOCK_NOWAIT added for "do not wait" (then -35 or -11,
// os_again, when another program holds it).  A lock ends with
// OS_UNLOCK, os_close, or the end of the program.
const OS_LOCK_SHARED = 1
const OS_LOCK_ALONE = 2
const OS_LOCK_NOWAIT = 4
const OS_UNLOCK = 8
fn os_lock(fd: i64, how: i64) (r: i64) { mut r = __os_flock(fd, how) }

// === Directories ===

// A new directory at path that its owner may read, write and enter and
// others read and enter (0755): 0, or the error (-17: there is one).
fn os_mkdir(path: string) (r: i64) { mut r = __os_mkdir(path, 493) }

// As os_mkdir, with the permissions mode (0o700 is 448).
fn os_mkdir_mode(path: string, mode: i64) (r: i64) { mut r = __os_mkdir(path, mode) }

// The directory at path and every one on the way to it that is not there
// (0755): 0, or the error of the first one that could not be made.
fn os_mkdirs(path: string) (r: i64) {
    mut r = 0
    let n = __str_len(path)
    let p = __malloc(n + 1)
    let i = 0
    while i <= n && r >= 0 {
        let c = 0
        if i < n { mut c = __byte_load(path, i) }
        if (c == '/' || i == n) && i > 0 {
            __byte_store(p, i, 0)
            let e = __os_mkdir(p, 493)
            // -17: it is there (a file there fails at the next step or
            // at the end)
            if e < 0 && e != -17 { mut r = e }
        }
        __byte_store(p, i, c)
        mut i = i + 1
    }
    __release(p, n + 1)
}

// The empty directory at path is gone: 0, or the error (-66 on macOS and
// FreeBSD, -39 on Linux: there is something in it).
fn os_rmdir(path: string) (r: i64) { mut r = __os_rmdir(path) }

// The kinds of the entries of a directory (the d_type of the system,
// the same numbers on every one).
const OS_KIND_UNKNOWN = 0   // the file system does not say
const OS_KIND_DIR = 4
const OS_KIND_FILE = 8
const OS_KIND_LINK = 10

// A directory, read one entry after another.
struct OsDir {
    fd: i64,
    buf: [u8],      // what the system gave
    len: i64,       // how many bytes of it
    at: i64,        // where the next entry starts
    place: i64,     // where the system got to (macOS, FreeBSD)
    err: i64,       // 0, or the error that ended the reading
    name: [u8],     // the name of the entry that os_dir_next gave, a view
                    // that holds until the next call
    kind: i64       // its kind: OS_KIND_...
}

// The directory at path, open to read its entries, or 0 when it cannot
// be (the error in g_os_err).
fn os_dir_open(path: string) (d: *OsDir) {
    mut d = 0
    mut g_os_err = 0
    let fd = __os_open(path, 0)
    if fd < 0 {
        mut g_os_err = fd
        return
    }
    mut d = make(OsDir)
    mut d.fd = fd
    // macOS wants room for an entry with the longest name (1048 bytes)
    mut d.buf = make([u8], 8192)
}

// The next entry: true and its name and kind in d.name and d.kind, or
// false at the end (d.err: 0, or the error, -20 when it is no directory).
// The entries come in the order of the system; "." and ".." are left out.
fn os_dir_next(d: *OsDir) (ok: bool) {
    mut ok = false
    let go = true
    while go {
        if d.at >= d.len {
            let n = __os_readdir(d.fd, d.buf.ptr, d.buf.len, i64(&d.place))
            mut d.at = 0
            mut d.len = 0
            if n < 0 { mut d.err = n }
            if n > 0 { mut d.len = n }
        }
        if d.at >= d.len {
            mut go = false
        } else {
            // struct dirent of each system: the length of the entry at 16;
            // macOS: the length of the name at 18, the kind at 20, the
            // name at 21; Linux: the kind at 18, the name at 19, ended by a
            // zero byte; FreeBSD: the kind at 18, the length of the name
            // at 20, the name at 24
            let p = d.buf.ptr + d.at
            let size = __byte_load(p, 16) | (__byte_load(p, 17) << 8)
            let os = __target_os()
            let at = 19
            let kind = __byte_load(p, 18)
            let n = 0
            if os == TARGET_MACOS {
                mut at = 21
                mut kind = __byte_load(p, 20)
                mut n = __byte_load(p, 18) | (__byte_load(p, 19) << 8)
            } else if os == TARGET_FREEBSD {
                mut at = 24
                mut n = __byte_load(p, 20) | (__byte_load(p, 21) << 8)
            } else {
                while at + n < size && __byte_load(p, at + n) != 0 { mut n = n + 1 }
            }
            if size < at || d.at + size > d.len || at + n > size {
                // not an entry of this system: the end
                mut d.err = -5
                mut d.at = d.len
                mut go = false
            } else {
                mut d.at = d.at + size
                mut d.name = view([u8], p + at, n)
                mut d.kind = kind
                let dot = n > 0 && __byte_load(p, at) == '.'
                let dots = dot && (n == 1 || (n == 2 && __byte_load(p, at + 1) == '.'))
                if !dots {
                    mut ok = true
                    mut go = false
                }
            }
        }
    }
}

// Close the directory and give its memory back.
fn os_dir_close(d: *OsDir) {
    if d != 0 {
        let e = __os_close(d.fd)
        free(d.buf)
        free(d)
    }
}

// The value of the variable name of the environment, or 0 when there is
// none.  The environment lies behind the vector of the arguments (os_args).
fn os_env(name: string) (value: string) {
    let args: [string] = os_args()
    let n = __str_len(name)
    let p = args.ptr + (args.len + 1) * 8
    mut value = 0
    // a host that gives main no arguments gives no environment either
    if args.ptr == 0 { return }
    while __mem_load(p) != 0 && value == 0 {
        let s: string = __mem_load(p)
        let same = true
        let i = 0
        while same && i < n {
            if __byte_load(s, i) != __byte_load(name, i) { mut same = false }
            mut i = i + 1
        }
        if same && __byte_load(s, n) == '=' { mut value = s + n + 1 }
        mut p = p + 8
    }
}

// Ends the program, and every thread of it, with the exit status.
fn os_exit(status: i64) { __os_exit(status) }
