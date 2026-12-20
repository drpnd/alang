// lib/time.al: clocks, without calls of builtins.
//
//   import "lib/time.al"
//
//   let t0 = time_clock_ns()
//   work()
//   println(time_clock_ns() - t0)        // nanoseconds it took
//   println(time_now_s())                // seconds since 1970, UTC
//
// time_clock_ns never goes back, and its zero is no date: measure with it.
// time_now_ns follows the clock of the system, which may be set back.

// Nanoseconds of a clock that never goes back.
fn time_clock_ns() (ns: i64) { mut ns = __clock_ns() }

// The time of day: nanoseconds since 1970-01-01 00:00 UTC (microseconds
// times 1000 on macOS and iOS).
fn time_now_ns() (ns: i64) { mut ns = __time_ns() }

// The time of day in whole seconds since 1970-01-01 00:00 UTC.
fn time_now_s() (s: i64) { mut s = __time_ns() / 1000000000 }
