// memfs: a file system in memory, with lib/fuse.al.  Everything a
// directory of a disk does: files that are written, read, cut and grown,
// directories, new names, symbolic links, permissions and times; it is all
// gone when the program ends.
//
//   memfs MOUNTPOINT [-d] [-o OPTIONS] [--max-mib N]
//
// The files are kept by their whole path in one map; a directory's names
// are the paths that begin with its own and one more "/NAME".  --max-mib
// is the most memory the files may take together (default 256): a write
// beyond it fails with "no space left on device".

import "lib/fuse.al"
import "lib/time.al"

struct MemFile {
    mode: i64,          // the type and the permissions
    data: *Buf,         // the bytes of a file, the target of a link
    atime_ns: i64,
    mtime_ns: i64,
    ctime_ns: i64
}

let g_files: *Map<string, *MemFile> = 0
let g_used: i64 = 0                 // the bytes of all files
let g_max: i64 = 268435456

fn mem_get(path: string) (f: *MemFile) {
    mut f = g_files.get_or(path, 0)
}

fn mem_new(path: string, mode: i64) (f: *MemFile) {
    let now = time_now_ns()
    mut f = make(MemFile)
    mut f.mode = mode
    mut f.data = make(Buf)
    mut f.atime_ns = now
    mut f.mtime_ns = now
    mut f.ctime_ns = now
    let old = g_files.put(str_from(str_bytes(path)), f)
}

fn mem_free(f: *MemFile) {
    mut g_used = g_used - f.data.len
    buf_free(f.data)
    free(f.data)
    free(f)
}

// The directory of path: "/a" of "/a/b", "/" of "/a".
fn parent_of(path: string) (r: string) {
    let i = str_len(path) - 1
    while i > 0 && str_at(path, i) != '/' {
        mut i = i - 1
    }
    if i == 0 {
        mut r = str_from(str_bytes("/"))
    } else {
        mut r = str_part(path, 0, i)
    }
}

// true when path is a name right inside the directory dir.
fn is_child(dir: string, path: string) (yes: bool) {
    mut yes = false
    let n = str_len(dir)
    if str_eq(path, dir) { return }
    if n == 1 {
        mut yes = str_find(path, "/", 1) < 0
    } else if str_starts(path, dir) && str_at(path, n) == '/' {
        mut yes = str_find(path, "/", n + 1) < 0
    }
}

// The directory of a new name must be there and be a directory.
fn check_parent(path: string) (r: i64) {
    let dir = parent_of(path)
    let d = mem_get(dir)
    mut r = 0
    if i64(d) == 0 {
        mut r = FUSE_ENOENT
    } else if (d.mode & FUSE_TYPE) != FUSE_DIR {
        mut r = FUSE_ENOTDIR
    } else {
        mut d.mtime_ns = time_now_ns()
        mut d.ctime_ns = d.mtime_ns
    }
    str_free(dir)
}

fn mem_getattr(path: string, a: *FuseAttr) (r: i64) {
    let f = mem_get(path)
    mut r = 0
    if i64(f) == 0 {
        mut r = FUSE_ENOENT
        return
    }
    mut a.mode = f.mode
    mut a.size = f.data.len
    mut a.atime_ns = f.atime_ns
    mut a.mtime_ns = f.mtime_ns
    mut a.ctime_ns = f.ctime_ns
}

fn mem_readdir(path: string, d: *FuseDir) (r: i64) {
    let f = mem_get(path)
    mut r = 0
    if i64(f) == 0 {
        mut r = FUSE_ENOENT
        return
    }
    if (f.mode & FUSE_TYPE) != FUSE_DIR {
        mut r = FUSE_ENOTDIR
        return
    }
    let keys = g_files.keys()
    let vals = g_files.values()
    for i in 0..g_files.len() {
        if is_child(path, keys[i]) {
            let at = str_len(keys[i]) - 1
            while str_at(keys[i], at) != '/' { mut at = at - 1 }
            d.add(keys[i] + at + 1, vals[i].mode)
        }
    }
}

fn mem_open(path: string, flags: i64) (fh: i64) {
    let f = mem_get(path)
    mut fh = 0
    if i64(f) == 0 { mut fh = FUSE_ENOENT }
}

fn mem_read(path: string, fh: i64, offset: i64, buf: [u8]) (r: i64) {
    let f = mem_get(path)
    if i64(f) == 0 {
        mut r = FUSE_ENOENT
        return
    }
    if (f.mode & FUSE_TYPE) == FUSE_DIR {
        mut r = FUSE_EISDIR
        return
    }
    mut f.atime_ns = time_now_ns()
    mut r = fuse_reply_bytes(buf, offset, buf_view(f.data))
}

// The bytes of f are n long: cut, or grown with zero bytes.  0, or no
// space.
fn mem_resize(f: *MemFile, n: i64) (r: i64) {
    mut r = 0
    let b = f.data
    if n > b.len {
        if g_used + n - b.len > g_max {
            mut r = FUSE_ENOSPC
            return
        }
        if buf_room(b, n - b.len) == 0 {
            mut r = FUSE_ENOSPC
            return
        }
        let fresh: [u8] = view([u8], b.ptr + b.len, n - b.len)
        for i in 0..fresh.len {
            mut fresh[i] = 0
        }
    }
    mut g_used = g_used + n - b.len
    mut b.len = n
}

fn mem_write(path: string, fh: i64, offset: i64, data: [u8]) (r: i64) {
    let f = mem_get(path)
    if i64(f) == 0 {
        mut r = FUSE_ENOENT
        return
    }
    if offset + data.len > f.data.len {
        mut r = mem_resize(f, offset + data.len)
        if r < 0 { return }
    }
    let dst: [u8] = view([u8], f.data.ptr + offset, data.len)
    for i in 0..data.len {
        mut dst[i] = data[i]
    }
    mut f.mtime_ns = time_now_ns()
    mut f.ctime_ns = f.mtime_ns
    mut r = data.len
}

fn mem_create(path: string, mode: i64) (fh: i64) {
    mut fh = check_parent(path)
    if fh < 0 { return }
    let f = mem_get(path)
    if i64(f) != 0 {
        // open(O_CREAT) of a file that is there: itself
        mut fh = 0
        return
    }
    let made = mem_new(path, FUSE_FILE | mode)
    mut fh = 0
}

fn mem_mkdir(path: string, mode: i64) (r: i64) {
    mut r = check_parent(path)
    if r < 0 { return }
    if i64(mem_get(path)) != 0 {
        mut r = FUSE_EEXIST
        return
    }
    let made = mem_new(path, FUSE_DIR | mode)
}

fn mem_symlink(target: string, path: string) (r: i64) {
    mut r = check_parent(path)
    if r < 0 { return }
    if i64(mem_get(path)) != 0 {
        mut r = FUSE_EEXIST
        return
    }
    let f = mem_new(path, FUSE_LINK | fuse_perm(7, 7, 7))
    buf_str(f.data, target)
    mut g_used = g_used + f.data.len
}

fn mem_readlink(path: string, b: *Buf) (r: i64) {
    let f = mem_get(path)
    mut r = 0
    if i64(f) == 0 {
        mut r = FUSE_ENOENT
    } else if (f.mode & FUSE_TYPE) != FUSE_LINK {
        mut r = FUSE_EINVAL
    } else {
        buf_add(b, buf_view(f.data))
    }
}

fn mem_remove(path: string) {
    let k = g_files.index(path)
    let key: string = g_files.keys()[k]
    let gone = g_files.remove(path)
    if let Some(f) = gone { mem_free(f) }
    str_free(key)
    let e = check_parent(path)
}

fn mem_unlink(path: string) (r: i64) {
    let f = mem_get(path)
    mut r = 0
    if i64(f) == 0 {
        mut r = FUSE_ENOENT
    } else if (f.mode & FUSE_TYPE) == FUSE_DIR {
        mut r = FUSE_EISDIR
    } else {
        mem_remove(path)
    }
}

fn mem_rmdir(path: string) (r: i64) {
    let f = mem_get(path)
    mut r = 0
    if i64(f) == 0 {
        mut r = FUSE_ENOENT
        return
    }
    if (f.mode & FUSE_TYPE) != FUSE_DIR {
        mut r = FUSE_ENOTDIR
        return
    }
    if str_eq(path, "/") {
        mut r = FUSE_EINVAL
        return
    }
    for k in g_files.keys() {
        if is_child(path, k) {
            mut r = fuse_enotempty()
            return
        }
    }
    mem_remove(path)
}

// rename: the file, and for a directory everything below it, under the
// new path; what was at the new path goes.
fn mem_rename(from: string, to: string) (r: i64) {
    let f = mem_get(from)
    mut r = 0
    if i64(f) == 0 {
        mut r = FUSE_ENOENT
        return
    }
    if str_eq(from, to) { return }
    let n = str_len(from)
    if str_starts(to, from) && str_at(to, n) == '/' {
        // into itself
        mut r = FUSE_EINVAL
        return
    }
    mut r = check_parent(to)
    if r < 0 { return }
    let dir = (f.mode & FUSE_TYPE) == FUSE_DIR
    let old = mem_get(to)
    if i64(old) != 0 {
        let old_dir = (old.mode & FUSE_TYPE) == FUSE_DIR
        if dir && !old_dir {
            mut r = FUSE_ENOTDIR
            return
        }
        if !dir && old_dir {
            mut r = FUSE_EISDIR
            return
        }
        if old_dir {
            for k in g_files.keys() {
                if is_child(to, k) {
                    mut r = fuse_enotempty()
                    return
                }
            }
        }
        mem_remove(to)
    }
    // the paths that move: from itself and, for a directory, all below
    let moving: *Vec<string> = Vec::new()
    for k in g_files.keys() {
        if str_eq(k, from) || (dir && str_starts(k, from) && str_at(k, n) == '/') {
            moving.push(k)
        }
    }
    for k in moving.items() {
        let gone = g_files.remove(k)
        if let Some(m) = gone {
            let b = make(Buf)
            buf_str(b, to)
            buf_str(b, k + n)
            let put = g_files.put(str_from(buf_view(b)), m)
            buf_free(b)
            free(b)
        }
        str_free(k)
    }
    moving.free()
    let e = check_parent(from)
    mut f.ctime_ns = time_now_ns()
}

fn mem_truncate(path: string, size: i64) (r: i64) {
    let f = mem_get(path)
    if i64(f) == 0 {
        mut r = FUSE_ENOENT
        return
    }
    if (f.mode & FUSE_TYPE) == FUSE_DIR {
        mut r = FUSE_EISDIR
        return
    }
    mut r = mem_resize(f, size)
    if r == 0 {
        mut f.mtime_ns = time_now_ns()
        mut f.ctime_ns = f.mtime_ns
    }
}

fn mem_chmod(path: string, mode: i64) (r: i64) {
    let f = mem_get(path)
    mut r = 0
    if i64(f) == 0 {
        mut r = FUSE_ENOENT
    } else {
        mut f.mode = (f.mode & FUSE_TYPE) | (mode & 4095)
        mut f.ctime_ns = time_now_ns()
    }
}

fn mem_utime(path: string, atime_ns: i64, mtime_ns: i64) (r: i64) {
    let f = mem_get(path)
    mut r = 0
    if i64(f) == 0 {
        mut r = FUSE_ENOENT
        return
    }
    if atime_ns >= 0 { mut f.atime_ns = atime_ns }
    if mtime_ns >= 0 { mut f.mtime_ns = mtime_ns }
    mut f.ctime_ns = time_now_ns()
}

// The whole number of the digits of s.
fn number(s: string) (n: i64) {
    mut n = 0
    for c in str_bytes(s) {
        if c >= '0' && c <= '9' { mut n = n * 10 + (c - '0') }
    }
}

fn main(args: [string]) (r: i64) {
    mut g_files = Map::new()
    let top = mem_new("/", FUSE_DIR | fuse_perm(7, 5, 5))
    // --max-mib N is this program's; the rest is the library's
    let rest: *Vec<string> = Vec::new()
    let i = 0
    while i < args.len {
        if str_eq(args[i], "--max-mib") && i + 1 < args.len {
            mut g_max = number(args[i + 1]) * 1048576
            mut i = i + 1
        } else {
            rest.push(args[i])
        }
        mut i = i + 1
    }
    let fs = Fuse::new("memfs")
    mut fs.getattr = mem_getattr
    mut fs.readdir = mem_readdir
    mut fs.open = mem_open
    mut fs.read = mem_read
    mut fs.write = mem_write
    mut fs.create = mem_create
    mut fs.mkdir = mem_mkdir
    mut fs.unlink = mem_unlink
    mut fs.rmdir = mem_rmdir
    mut fs.rename = mem_rename
    mut fs.symlink = mem_symlink
    mut fs.readlink = mem_readlink
    mut fs.truncate = mem_truncate
    mut fs.chmod = mem_chmod
    mut fs.utime = mem_utime
    mut r = fs.main(rest.items())
}
