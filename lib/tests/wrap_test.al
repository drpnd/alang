// The wrappers of builtins: lib/os.al, lib/str.al, lib/time.al,
// lib/sys.al and lib/perf.al, and the names without __ that the compiler
// has for the builtins of channels, coroutines and atomic memory.  run.sh runs it in
// a folder of its own and compares what it writes with wrap_test.out.
import "lib/os.al"
import "lib/str.al"
import "lib/time.al"
import "lib/sys.al"
import "lib/perf.al"

struct Point { x: i64, y: i64 }

coro producer(c: chan<Point>, n: i64) {
    for i in 0..n {
        let ok = chan_send(c, Point { x: i, y: i * i })
    }
    chan_close(c)
}

coro consumer(c: chan<Point>, total: *i64) {
    for p in c {
        mut *total = *total + p.y
    }
}

fn part(start: i64, end: i64, ctx: i64) {
    let s: i64 = 0
    for i in start..end { mut s = s + i }
    let old = atomic_add(ctx, s)
}

fn files() {
    let fd = os_create("wrap-a.txt")
    println(os_ok(fd))
    println(os_write_str(fd, "one\ntwo\n"))
    println(os_close(fd))
    let text = os_read_file("wrap-a.txt")
    println(text.len)
    println(os_write(os_stdout(), text))
    mut fd = os_open("wrap-a.txt")
    println(os_size(fd))
    println(os_seek_end(fd, -4))
    let buf = make([u8], 16)
    let n = os_read(fd, buf)
    println(os_write(os_stdout(), buf[0..n]))
    println(os_close(fd))
    println(os_write_file("wrap-b.txt", [104, 105, 10]))
    println(os_read_file("wrap-b.txt").len)
    println(os_remove("wrap-a.txt"))
    println(os_remove("wrap-b.txt"))
    println(os_open("wrap-a.txt"))
    println(os_ok(os_open("wrap-a.txt")))
    let none = os_read_file("no/such")
    println(none.len)
    println(g_os_err)
}

// Directories: made, read, a file moved, taken away (the order of the
// entries is that of the file system, so they are counted).
fn directories() {
    println(os_mkdirs("wrap-d/a/b"))
    println(os_mkdir("wrap-d/a"))
    let fd = os_create_new("wrap-d/a/one.txt")
    println(os_ok(fd))
    println(os_create_new("wrap-d/a/one.txt"))
    println(os_lock(fd, OS_LOCK_ALONE | OS_LOCK_NOWAIT))
    println(os_lock(fd, OS_UNLOCK))
    println(os_close(fd))
    println(os_rename("wrap-d/a/one.txt", "wrap-d/a/b/two.txt"))
    let d = os_dir_open("wrap-d/a")
    let dirs = 0
    let files = 0
    while os_dir_next(d) {
        if d.kind == OS_KIND_DIR && str_eq(str_from(d.name), "b") { mut dirs = dirs + 1 }
        if d.kind == OS_KIND_FILE { mut files = files + 1 }
    }
    println(dirs)
    println(files)
    println(d.err)
    os_dir_close(d)
    mut d = os_dir_open("wrap-d/a/b")
    while os_dir_next(d) { println(str_from(d.name)) }
    os_dir_close(d)
    println(os_rmdir("wrap-d/a/b") < 0)
    println(os_remove("wrap-d/a/b/two.txt"))
    println(os_rmdir("wrap-d/a/b"))
    println(os_rmdir("wrap-d/a"))
    println(os_rmdir("wrap-d"))
    println(os_dir_open("wrap-d") == 0)
    println(g_os_err)
}

fn strings() {
    let s = str_cat("count: ", str_of_int(42))
    println(s)
    println(str_len(s))
    println(str_starts(s, "count"))
    println(str_ends(s, "42"))
    println(str_ends(s, "43"))
    println(str_eq(s, "count: 42"))
    println(str_cmp("a", "b"))
    println(str_at(s, 0))
    println(str_find(s, "42", 0))
    println(str_find(s, "x", 0))
    let p = str_part(s, 7, 9)
    println(p)
    println(str_bytes(p).len)
    println(str_from([104, 105]))
    println(str_of_f64(1.5))
    println(str_len(0))
    str_free(p)
    str_free(s)
}

fn system() {
    match sys_os() {
        SysMacos => println("a system"),
        SysLinux => println("a system"),
        SysFreebsd => println("a system"),
        SysWeb => println("a page")
    }
    let key = make([u8], 32)
    println(sys_random(key))
    println(sys_cpus() > 0)
    println(sys_mem_peak() > 0)
    println(sys_random_u64() != sys_random_u64())
    let t0 = time_clock_ns()
    println(time_clock_ns() >= t0)
    println(time_now_s() > 1700000000)
}

// lib/perf.al: a stretch takes time; where the system counts
// instructions and cycles (macOS) a long stretch has more of both than a
// short one, and elsewhere both are 0.
fn cost() {
    let p = perf_new()
    let s: i64 = 0
    perf_start(p)
    for i in 0..1000 {
        mut s = s + (i ^ (i >> 3))
    }
    perf_stop(p)
    let short_i = p.instructions
    let short_c = p.cycles
    perf_start(p)
    for i in 0..3000000 {
        mut s = s + (i ^ (i >> 3))
    }
    perf_stop(p)
    println(p.ns > 0 && s != 0)
    if p.counters {
        println(p.instructions > short_i + 3000000 && p.cycles > short_c && short_i > 0)
    } else {
        println(p.instructions == 0 && p.cycles == 0 && short_i == 0)
    }
    println(__os_getpid() > 0)
    perf_free(p)
}

fn main() (r: i64) {
    files()
    directories()
    strings()
    system()
    cost()
    let c: chan<Point> = chan_new(4)
    let total = make(i64)
    let q = sched_new()
    let a = sched_spawn(q, coro_new(producer, c, 10))
    mut a = sched_spawn(q, coro_new(consumer, c, total))
    mut a = sched_run(q)
    println(*total)
    let d: chan<i64> = chan_new(2)
    println(chan_try_send(d, 5))
    println(chan_len(d))
    println(chan_try_recv(d))
    println(chan_free(d))
    let sum = make(i64)
    par_for(1000, part, i64(sum))
    println(atomic_load(sum))
    mut r = 0
}
