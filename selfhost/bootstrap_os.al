// The system calls by name, for the C bootstrap on macOS.
//
// selfhost/parser.al and selfhost/dfvm_as.al make their system calls by
// name (__os_read, __os_write, ...).  The DFVM assembler turns each name
// into the call of the system a program is for, so the two sources hold
// no system call number.  The C bootstrap compiler does not know these
// names.  The test scripts (selfhost/tests/common.sh: ensure_l1 and
// ensure_a1) add this file to the copy of each source that the bootstrap
// compiles: there the names are ordinary functions, written with the
// bootstrap's own __syscall and the numbers of macOS, the system the
// bootstrap step runs on.
//
// Only the first compiler (L1) and the first assembler (A1) are built
// this way.  Everything they build gets the builtins of the assembler.

fn __os_read(fd: i64, buf: i64, len: i64) (r: i64)
{
    mut r = __syscall(3, fd, buf, len)
}

fn __os_write(fd: i64, buf: i64, len: i64) (r: i64)
{
    mut r = __syscall(4, fd, buf, len)
}

// open(path, access, 0): access 0 reads, 1 writes, 2 does both
fn __os_open(path: i64, access: i64) (r: i64)
{
    mut r = __syscall(5, path, access, 0)
}

// open(path, O_WRONLY | O_CREAT | O_TRUNC, mode)
fn __os_create(path: i64, mode: i64) (r: i64)
{
    mut r = __syscall(5, path, 1537, mode)
}

fn __os_close(fd: i64) (r: i64)
{
    mut r = __syscall(6, fd)
}

fn __os_unlink(path: i64) (r: i64)
{
    mut r = __syscall(10, path)
}

fn __os_exit(code: i64) (r: i64)
{
    mut r = __syscall(1, code)
}

fn __os_mprotect(addr: i64, size: i64, prot: i64) (r: i64)
{
    mut r = __syscall(74, addr, size, prot)
}

// mmap(0, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0)
fn __os_alloc(size: i64) (r: i64)
{
    mut r = __syscall(197, 0, size, 3, 4098, 0 - 1, 0)
}

// macOS
fn __target_os() (r: i64)
{
    mut r = 0
}

// aarch64
fn __target_cpu() (r: i64)
{
    mut r = 0
}
