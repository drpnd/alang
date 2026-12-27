// lib/perf.al: what a stretch of a program costs.
//
// The time of a stretch of code and, where the system tells, the
// instructions that the processor ran for it and the cycles that it
// took.  With how often the stretch did its work (lookups, elements,
// requests) that is the cost of one: "14 ns, 96 instructions and 61
// cycles each".  Time alone says that code is slow; the instructions say
// whether it does too much, and the instructions a cycle whether the
// processor waits (for memory, or for a branch that it guessed wrong).
//
//   import "lib/perf.al"
//
//   let p = perf_new()
//   perf_start(p)
//   let e = lookups(table, keys, out)
//   perf_stop(p)
//   perf_print(p, "lookups", keys.len)
//   // lookups: 14.3 ns, 96.1 instructions and 61.0 cycles each (1.58 instructions a cycle)
//
// The counters are those that the kernel of macOS keeps for the program,
// all its threads together (so a stretch on one thread is measured while
// the others rest).  On Linux, FreeBSD and the web there are none here:
// p.counters is false, the instructions and the cycles are 0, and
// perf_print gives the time only.  (Linux has such counters behind
// perf_event_open, which most machines, and every virtual one that was
// tried, keep from a program without special rights.)
//
// To see where in a program the time goes, build it with
// `dfvm-as --profile` (dfvm/ASSEMBLY.md, "Profiles").

import "lib/target.al"
import "lib/time.al"

struct Perf {
    counters: bool,     // the system tells instructions and cycles
    ns: i64,            // the last stretch: its time,
    instructions: i64,  //   the instructions of the processor
    cycles: i64,        //   and its cycles
    t0: i64,            // where the stretch started
    i0: i64,
    c0: i64,
    buf: [u8]           // for what the kernel writes
}

// The instructions and the cycles of the program so far.
fn perf_counts(p: *Perf) (instructions: i64, cycles: i64) {
    mut instructions = 0
    mut cycles = 0
    if p.counters {
        // rusage_info_v4 of the kernel: ri_instructions at 248 and
        // ri_cycles at 256 of its 296 bytes
        if __os_proc_usage(__os_getpid(), p.buf.ptr) == 0 {
            mut instructions = __mem_load(p.buf.ptr + 248)
            mut cycles = __mem_load(p.buf.ptr + 256)
        }
    }
    return
}

fn perf_new() (p: *Perf) {
    mut p = make(Perf)
    mut p.buf = make([u8], 320)
    // macOS, and a kernel that answers with counters that run
    mut p.counters = __target_os() == TARGET_MACOS
    let (i, c) = perf_counts(p)
    if i <= 0 || c <= 0 {
        mut p.counters = false
    }
}

fn perf_free(p: *Perf) {
    free(p.buf)
    free(p)
}

// A stretch starts here.
fn perf_start(p: *Perf) {
    let (i, c) = perf_counts(p)
    mut p.i0 = i
    mut p.c0 = c
    mut p.t0 = time_clock_ns()
}

// The stretch ends: p.ns, p.instructions and p.cycles are what it took.
fn perf_stop(p: *Perf) {
    mut p.ns = time_clock_ns() - p.t0
    let (i, c) = perf_counts(p)
    mut p.instructions = i - p.i0
    mut p.cycles = c - p.c0
}

// A line about the last stretch, which did its work n times:
// "NAME: 14.3 ns, 96.1 instructions and 61.0 cycles each (1.58
// instructions a cycle)", or "NAME: 14.3 ns each" without counters.
fn perf_print(p: *Perf, name: string, n: i64) {
    let m: f64 = f64(n)
    if n < 1 {
        mut m = 1.0
    }
    let ns: f64 = f64(p.ns) / m
    if p.counters && p.cycles > 0 {
        let ins: f64 = f64(p.instructions) / m
        let cyc: f64 = f64(p.cycles) / m
        let ipc: f64 = f64(p.instructions) / f64(p.cycles)
        println(format("{name}: {ns:.1} ns, {ins:.1} instructions and {cyc:.1} cycles each ({ipc:.2} instructions a cycle)"))
    } else {
        println(format("{name}: {ns:.1} ns each"))
    }
}
