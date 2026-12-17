// The three functions of lib/proc.al that group_test.al uses, for a page,
// which has no processes (dfvm/daemon/tests/run.sh puts this file in the
// place of lib/proc.al).

fn proc_sleep(ms: i64) (r: i64) {
    let end: i64 = __clock_ns() + ms * 1000000
    while __clock_ns() < end { mut r = 0 }
    mut r = 0
}

fn proc_self() (r: i64) {
    mut r = 0
}

fn proc_stop(pid: i64) (r: i64) {
    mut r = 0
}
