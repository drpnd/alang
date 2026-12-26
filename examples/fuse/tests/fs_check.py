#!/usr/bin/env python3
"""The file systems of examples/fuse, checked through the kernel.

    fs_check.py memfs MOUNT REFERENCE   the same operations in memfs and
                                        in a plain directory: the same
                                        results and errors
    fs_check.py hellofs MOUNT           what hellofs shows

Every operation goes through the system's own calls (open, read, write,
rename, ...), so the kernel's FUSE, and on macOS the relay, are in the
way, as for any program.  The exit status is the number of failures.
"""

import errno
import os
import random
import stat
import sys
import time

FAILS = 0
CHECKS = 0


def fail(what):
    global FAILS
    FAILS += 1
    print("FAIL " + what)


def check(what, ok):
    global CHECKS
    CHECKS += 1
    if not ok:
        fail(what)


def outcome(f, *args):
    """f(*args), or the name of the error it raised."""
    try:
        r = f(*args)
        return ("ok", r)
    except OSError as e:
        return ("error", errno.errorcode.get(e.errno, str(e.errno)))


def tree(root):
    """Every path below root with its type, size, permissions and bytes."""
    out = {}
    for dirpath, dirs, files in os.walk(root):
        for name in dirs + files:
            p = os.path.join(dirpath, name)
            rel = os.path.relpath(p, root)
            st = os.lstat(p)
            kind = "dir" if stat.S_ISDIR(st.st_mode) else (
                "link" if stat.S_ISLNK(st.st_mode) else "file")
            # the permissions of a link differ from system to system
            entry = [kind, stat.S_IMODE(st.st_mode) if kind != "link" else 0]
            if kind == "file":
                with open(p, "rb") as f:
                    entry.append(f.read())
            elif kind == "link":
                entry.append(os.readlink(p))
            out[rel] = entry
    return out


def write(path, data, mode="wb"):
    with open(path, mode) as f:
        f.write(data)


def read(path):
    with open(path, "rb") as f:
        return f.read()


def write_at(path, offset, data):
    fd = os.open(path, os.O_WRONLY)
    try:
        os.pwrite(fd, data, offset)
    finally:
        os.close(fd)


def steps(root, rnd):
    """The operations, in order: (name, function, arguments)."""
    j = lambda *parts: os.path.join(root, *parts)
    big = bytes(rnd.getrandbits(8) for _ in range(300000))
    s = [
        ("write a", write, j("a.txt"), b"hello\n"),
        ("read a", read, j("a.txt")),
        ("append a", write, j("a.txt"), b"more\n", "ab"),
        ("read a again", read, j("a.txt")),
        ("write at 20", write_at, j("a.txt"), 20, b"far"),
        ("read with a hole", read, j("a.txt")),
        ("truncate to 3", os.truncate, j("a.txt"), 3),
        ("read cut", read, j("a.txt")),
        ("truncate to 9", os.truncate, j("a.txt"), 9),
        ("read grown", read, j("a.txt")),
        ("mkdir d", os.mkdir, j("d")),
        ("mkdir d again", os.mkdir, j("d")),
        ("mkdir d/e", os.mkdir, j("d", "e")),
        ("mkdir in a file", os.mkdir, j("a.txt", "x")),
        ("mkdir in nothing", os.mkdir, j("none", "x")),
        ("write d/e/f", write, j("d", "e", "f"), b"deep\n"),
        ("listdir d", lambda p: sorted(os.listdir(p)), j("d")),
        ("rmdir d", os.rmdir, j("d")),
        ("rename d to d2", os.rename, j("d"), j("d2")),
        ("read d2/e/f", read, j("d2", "e", "f")),
        ("read d/e/f", read, j("d", "e", "f")),
        ("rename into itself", os.rename, j("d2"), j("d2", "e", "g")),
        ("write g", write, j("g.txt"), b"gee\n"),
        ("rename over a file", os.rename, j("g.txt"), j("a.txt")),
        ("read a after", read, j("a.txt")),
        ("read g after", read, j("g.txt")),
        ("rename a file over a dir", os.rename, j("a.txt"), j("d2")),
        ("unlink a dir", os.unlink, j("d2")),
        ("rmdir a file", os.rmdir, j("a.txt")),
        ("symlink", os.symlink, "a.txt", j("link")),
        ("readlink", os.readlink, j("link")),
        ("read through link", read, j("link")),
        ("chmod 600", os.chmod, j("a.txt"), 0o600),
        ("chmod dir 700", os.chmod, j("d2"), 0o700),
        ("write big", write, j("big.bin"), big),
        ("read big", lambda p: read(p) == big, j("big.bin")),
        ("unlink none", os.unlink, j("none")),
        ("unlink big", os.unlink, j("big.bin")),
        ("read big after", read, j("big.bin")),
        ("open excl a", lambda p: os.close(os.open(p, os.O_CREAT | os.O_EXCL | os.O_WRONLY)), j("a.txt")),
        ("open trunc a", lambda p: os.close(os.open(p, os.O_TRUNC | os.O_WRONLY)), j("a.txt")),
        ("size of a", lambda p: os.stat(p).st_size, j("a.txt")),
        ("many files", lambda p: [write(os.path.join(p, "n%03d" % i), b"%d" % i) for i in range(150)] and None, j("d2", "e")),
        ("listdir many", lambda p: sorted(os.listdir(p)), j("d2", "e")),
        ("read n123", read, j("d2", "e", "n123")),
        ("rename dir with many", os.rename, j("d2", "e"), j("e2")),
        ("read e2/n042", read, j("e2", "n042")),
        ("rmdir d2", os.rmdir, j("d2")),
    ]
    return s


def check_memfs(mount, ref):
    rnd = random.Random(7)
    a = steps(mount, rnd)
    rnd = random.Random(7)
    b = steps(ref, rnd)
    for (name, f, *args), (_, g, *bargs) in zip(a, b):
        got = outcome(f, *args)
        want = outcome(g, *bargs)
        check("%s: memfs %r, a directory %r" % (name, got, want), got == want)
    ta = tree(mount)
    tb = tree(ref)
    check("the trees differ: %s" % sorted(set(ta) ^ set(tb)), sorted(ta) == sorted(tb))
    for p in sorted(set(ta) & set(tb)):
        check("%s: %r and %r" % (p, ta[p][:2], tb[p][:2]), ta[p] == tb[p])
    # times: utime is kept, and writes move mtime on
    p = os.path.join(mount, "a.txt")
    os.utime(p, (1000000000, 1234567890))
    st = os.stat(p)
    check("utime: %r" % st.st_mtime, int(st.st_mtime) == 1234567890 and int(st.st_atime) == 1000000000)
    before = time.time() - 2
    write(p, b"new")
    check("mtime after a write", os.stat(p).st_mtime >= before)
    # the owner is the user who mounted
    check("owner", os.stat(p).st_uid == os.getuid())
    # a file system that the system counts
    sv = os.statvfs(mount)
    check("statvfs", sv.f_bsize > 0 and sv.f_namemax == 255)
    # a name that is too long
    got = outcome(write, os.path.join(mount, "x" * 300), b"")
    check("long name: %r" % (got,), got == ("error", "ENAMETOOLONG"))


def check_hellofs(mount):
    j = lambda *parts: os.path.join(mount, *parts)
    check("listing", sorted(os.listdir(mount)) == ["clock", "hello", "numbers"])
    check("hello", read(j("hello")) == b"Hello from alang, through FUSE!\n")
    clock = read(j("clock"))
    check("clock: %r" % clock, clock.endswith(b" seconds since 1970\n")
          and abs(int(clock.split()[0]) - time.time()) < 60)
    names = sorted(os.listdir(j("numbers")))
    check("numbers: %r" % names, names == sorted([str(k) for k in range(1, 21)] + ["last"]))
    want = b"".join(b"%d %d\n" % (k, k * k) for k in range(1, 8))
    check("numbers/7", read(j("numbers", "7")) == want)
    check("size of numbers/7", os.stat(j("numbers", "7")).st_size == len(want))
    check("readlink", os.readlink(j("numbers", "last")) == "20")
    check("read through the link", read(j("numbers", "last")).startswith(b"1 1\n"))
    check("no numbers/0", outcome(read, j("numbers", "0")) == ("error", "ENOENT"))
    check("no numbers/21", outcome(read, j("numbers", "21")) == ("error", "ENOENT"))
    got = outcome(write, j("new"), b"x")
    check("read-only: %r" % (got,), got == ("error", "EROFS"))
    check("a directory is no file", outcome(read, j("numbers"))[1] in ("EISDIR",))
    st = os.stat(j("hello"))
    check("mode of hello", stat.S_IMODE(st.st_mode) == 0o444 and st.st_uid == os.getuid())
    # reads at offsets
    with open(j("hello"), "rb") as f:
        f.seek(6)
        check("read at 6", f.read(4) == b"from")


def main():
    if len(sys.argv) == 4 and sys.argv[1] == "memfs":
        check_memfs(sys.argv[2], sys.argv[3])
    elif len(sys.argv) == 3 and sys.argv[1] == "hellofs":
        check_hellofs(sys.argv[2])
    else:
        print(__doc__)
        sys.exit(2)
    print("%s: %d checks, %d failed" % (sys.argv[1], CHECKS, FAILS))
    sys.exit(min(FAILS, 100))


main()
