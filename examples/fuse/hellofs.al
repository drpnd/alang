// hellofs: a small file system that only reads, with lib/fuse.al.
//
//   hellofs MOUNTPOINT [-d] [-o OPTIONS]
//
//   /hello          a greeting
//   /clock          the time of day, made when the file is read
//   /numbers/       the files 1 to 20, each with the squares up to it
//   /numbers/last   a symbolic link to 20
//
// The program answers until the file system is unmounted (fusermount3 -u
// MOUNTPOINT on Linux, umount MOUNTPOINT on FreeBSD and macOS) or it is
// stopped with Ctrl-C, which unmounts too.

import "lib/fuse.al"
import "lib/time.al"

const GREETING = "Hello from alang, through FUSE!\n"
const NUMBERS = 20

// The number of a path /numbers/N, or 0.
fn number_of(path: string) (n: i64) {
    mut n = 0
    if !str_starts(path, "/numbers/") { return }
    let len = str_len(path)
    if len == 9 || len > 12 { return }
    for i in 9..len {
        let c = str_at(path, i)
        if c < '0' || c > '9' {
            mut n = 0
            return
        }
        mut n = n * 10 + (c - '0')
    }
    if n > NUMBERS || str_at(path, 9) == '0' { mut n = 0 }
}

// The text of /numbers/N: "1 1\n2 4\n..." up to N.
fn squares(n: i64) (r: *Buf) {
    mut r = make(Buf)
    for k in 1..n + 1 {
        buf_num(r, k)
        buf_byte(r, ' ')
        buf_num(r, k * k)
        buf_byte(r, '\n')
    }
}

fn clock_text() (r: *Buf) {
    mut r = make(Buf)
    let t = time_now_s()
    let ok = buf_format(r, "{t} seconds since 1970\n")
}

fn hello_getattr(path: string, a: *FuseAttr) (r: i64) {
    mut r = 0
    let n = number_of(path)
    if str_eq(path, "/") || str_eq(path, "/numbers") {
        mut a.mode = FUSE_DIR | fuse_perm(5, 5, 5)
    } else if str_eq(path, "/hello") {
        mut a.mode = FUSE_FILE | fuse_perm(4, 4, 4)
        mut a.size = str_len(GREETING)
    } else if str_eq(path, "/clock") {
        // made when read: hellofs mounts with direct_io, so the size
        // does not limit the reads
        mut a.mode = FUSE_FILE | fuse_perm(4, 4, 4)
        mut a.size = 0
        mut a.mtime_ns = time_now_ns()
    } else if str_eq(path, "/numbers/last") {
        mut a.mode = FUSE_LINK | fuse_perm(7, 7, 7)
        mut a.size = 2
    } else if n > 0 {
        let b = squares(n)
        mut a.mode = FUSE_FILE | fuse_perm(4, 4, 4)
        mut a.size = b.len
        buf_free(b)
        free(b)
    } else {
        mut r = FUSE_ENOENT
    }
}

fn hello_readdir(path: string, d: *FuseDir) (r: i64) {
    mut r = 0
    if str_eq(path, "/") {
        d.add("hello", FUSE_FILE)
        d.add("clock", FUSE_FILE)
        d.add("numbers", FUSE_DIR)
    } else if str_eq(path, "/numbers") {
        for k in 1..NUMBERS + 1 {
            let name = str_of_int(k)
            d.add(name, FUSE_FILE)
            str_free(name)
        }
        d.add("last", FUSE_LINK)
    } else {
        mut r = FUSE_ENOTDIR
    }
}

fn hello_read(path: string, fh: i64, offset: i64, buf: [u8]) (r: i64) {
    let n = number_of(path)
    if str_eq(path, "/hello") {
        mut r = fuse_reply_text(buf, offset, GREETING)
    } else if str_eq(path, "/clock") {
        let b = clock_text()
        mut r = fuse_reply_bytes(buf, offset, buf_view(b))
        buf_free(b)
        free(b)
    } else if n > 0 {
        let b = squares(n)
        mut r = fuse_reply_bytes(buf, offset, buf_view(b))
        buf_free(b)
        free(b)
    } else {
        mut r = FUSE_EISDIR
    }
}

fn hello_readlink(path: string, b: *Buf) (r: i64) {
    mut r = FUSE_EINVAL
    if str_eq(path, "/numbers/last") {
        buf_num(b, NUMBERS)
        mut r = 0
    }
}

fn main(args: [string]) (r: i64) {
    let fs = Fuse::new("hellofs")
    mut fs.getattr = hello_getattr
    mut fs.readdir = hello_readdir
    mut fs.read = hello_read
    mut fs.readlink = hello_readlink
    mut fs.read_only = true
    mut fs.direct_io = true
    mut r = fs.main(args)
}
