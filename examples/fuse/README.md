# File systems in user space

Two file systems written with [`lib/fuse.al`](../../lib/fuse.al): each
is a program that, while it runs, answers for every file under its mount
point. They run on Linux (`/dev/fuse` and `fusermount3`, the package
`fuse3`), on macOS (macFUSE or FUSE-T, and the relay that
`docs/guide/install.sh` or `tools/fuse/build.sh` builds) and on FreeBSD
(`kldload fusefs`, and `sysctl vfs.usermount=1` for a user who is not
root).
[The guide](../../docs/guide/libraries.md#file-systems-in-user-space-fuse)
explains the library.

| File | What |
|---|---|
| `hellofs.al` | only reads: `/hello`, `/clock` (the time, made when the file is read), `/numbers/1` to `/numbers/20` (the squares up to the number) and the link `/numbers/last` |
| `memfs.al` | a file system in memory: files that are written, read, cut and grown, directories, new names (also of directories with everything in them), symbolic links, permissions and times; `--max-mib N` is the most its files may take (256) |
| `tests/run.sh` | the tests: `lib/tests/fuse_test.al` without a mount, then, where FUSE is there, both mounted |
| `tests/fs_check.py` | the same operations in `memfs` and in a plain directory, with their results and errors compared; what `hellofs` shows |

## Build and run

```bash
parser examples/fuse/memfs.al memfs.dfasm      # from the top of the repository
dfvm-as memfs.dfasm memfs --exec
mkdir -p /tmp/m
./memfs /tmp/m &                               # -d: a line for every request
echo hello > /tmp/m/a.txt; mkdir /tmp/m/d; mv /tmp/m/a.txt /tmp/m/d/; ls -lR /tmp/m
fusermount3 -u /tmp/m                          # Linux; umount /tmp/m on macOS and FreeBSD
```

The program ends when its file system is unmounted, and the file system
is unmounted when the program ends (Ctrl-C, `kill`). On macOS the relay
must be there first (`bash tools/fuse/build.sh` puts it into
`~/.alang/bin`); with macFUSE, its kernel extension must be allowed in
System Settings (Privacy & Security), or its FSKit module turned on
(General › Login Items & Extensions › File System Extensions).

## How memfs keeps its files

One `Map` from the whole path of each file to its `MemFile` (the type
and the permissions, the bytes in a `Buf`, three times). A directory's
names are the paths that are its own and one more `/NAME`; a rename of a
directory moves every path below it. The checks that a disk's file system
makes are there too: a name in a directory that is not there, a directory
that is not empty, a file renamed over a directory and the other way,
a directory moved into itself.
A file removed while it is open is gone at once: reads and writes of
the open file give ENOENT, where a disk's file system keeps it until it
is closed (the same on every system).

## Tests

```bash
bash examples/fuse/tests/run.sh
```

`lib/tests/fuse_test.al` sends requests as the kernel of Linux and the
relay of macOS send them and reads the answers field by field (66 checks;
no mount, so it runs everywhere). Where a mount is possible, `memfs` and
a plain directory get the same 48 operations through the kernel and give
the same results and errors, the same tree, sizes, bytes and permissions
(208 checks); `hellofs` is read (14); a `memfs` that is killed leaves
no mount behind, also when the process of the library that unmounts is
killed with it; and a program whose file system was unmounted before it
ended leaves alone the next one at the same place (on Linux one mounted
while the old program is stopped, on FreeBSD one mounted over it). Run
on macOS 27 with macFUSE 5.5.0, on Ubuntu 26.04 (x86-64) with fuse3
3.18.2, and on FreeBSD 15.1 (amd64 and arm64, in QEMU), as root and as a
user (`vfs.usermount=1`).
