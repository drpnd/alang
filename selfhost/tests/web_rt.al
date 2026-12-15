// The runtime of a WebAssembly module under load (run_web_tests.sh): the
// memory allocator, printing, files.  It prints the same as machine code
// on every system.

let g_seed: i64 = 1

fn next(n: i64) (r: i64)
{
    mut g_seed = (g_seed * 1103515245 + 12345) & 2147483647
    mut r = (g_seed >> 8) % n
}

// Sizes around the borders of the classes of sizes and of pages.
fn some_size() (r: i64)
{
    let k: i64 = next(10)
    mut r = 1 + next(200)
    if k == 1 { mut r = 1 + next(5000) }
    if k == 2 { mut r = (16 << next(12)) + next(3) }
    if k == 3 { mut r = 32768 + next(3) }
    if k == 4 { mut r = 65536 * (1 + next(4)) + next(3) }
    if k == 5 { mut r = 1 + next(300000) }
}

// Pieces of memory that live for a random time: each is all zeros when it
// comes, starts at a multiple of 16 and keeps what was written into it.
fn memory() (r: i64)
{
    let SLOTS: i64 = 200
    let at: [i64] = make([i64], 200)
    let len: [i64] = make([i64], 200)
    let mark: [i64] = make([i64], 200)
    let bad: i64 = 0
    for round in 0..20000 {
        let i: i64 = next(SLOTS)
        if at[i] != 0 {
            let words: i64 = len[i] / 8
            if words > 0 {
                if __mem_load(at[i]) != mark[i] { mut bad = bad + 1 }
                if __mem_load(at[i] + (words - 1) * 8) != mark[i] { mut bad = bad + 1 }
                if __mem_load(at[i] + (words / 2) * 8) != mark[i] { mut bad = bad + 1 }
            }
            if __release(at[i], len[i]) != 0 { mut bad = bad + 1 }
            mut at[i] = 0
        } else {
            let n: i64 = some_size()
            let p: i64 = __malloc(n)
            if p <= 0 || (p & 15) != 0 { mut bad = bad + 1 }
            // look at every byte of some pieces, at some words of all
            let k: i64 = 0
            if next(8) == 0 {
                while k < n {
                    if __byte_load(p, k) != 0 { mut bad = bad + 1 }
                    mut k = k + 1
                }
            }
            mut k = 0
            while k + 8 <= n {
                if __mem_load(p + k) != 0 { mut bad = bad + 1 }
                mut k = k + 64
            }
            mut mark[i] = round * 7919 + 1
            mut k = 0
            while k + 8 <= n {
                __mem_store(p + k, mark[i])
                mut k = k + 8
            }
            mut at[i] = p
            mut len[i] = n
        }
    }
    mut r = bad
}

fn files(path: i64) (r: i64)
{
    let buf: i64 = __malloc(64)
    let fd: i64 = __os_create(path, 420)
    println(fd >= 3)
    println(__os_write(fd, "0123456789", 10))
    println(__os_close(fd))
    mut fd = __os_open(path, 2)
    println(__os_read(fd, buf, 4))
    println(__os_seek(fd, 0 - 3, 2))
    println(__os_read(fd, buf + 4, 60))
    println(__os_read(fd, buf + 7, 57))
    __print_str_ln(buf)
    println(__os_seek(fd, 1, 0))
    println(__os_write(fd, "ab", 2))
    println(__os_close(fd))
    mut fd = __os_open(path, 0)
    let map: i64 = __os_map_file(fd, 10)
    for i in 0..10 {
        print(__byte_load(map, i))
        print(" ")
    }
    println("")
    println(__os_close(fd))
    println(__os_unlink(path))
    println(__os_open(path, 0) < 0)
    mut r = 0
}

fn main(argc: i32, argv: i64) (r: i32)
{
    println(0)
    println(0 - 1)
    println(9223372036854775807)
    println(0 - 9223372036854775807 - 1)
    print("")
    println("")
    println(__str_eq("abc", "abc") * 100 + __str_eq("abc", "abcd") * 10 + __str_eq("", "") + __str_eq("b", "a"))
    println(memory())
    files(__mem_load(argv + 8))
    let a: i64 = __clock_ns()
    println(a > 0 && __clock_ns() >= a)
    mut r = argc
}
