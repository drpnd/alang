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

// === The time of the place ===
//
// The device's place is ahead of UTC by some minutes, which change with
// summer time.  time_zone_minutes(s) gives them for the moment s (seconds
// since 1970, UTC), as the system gives them to its programs:
//
//   let s = time_now_s()
//   println(time_text(s + 60 * time_zone_minutes(s)))   // "2026-12-29 22:53:36"
//
// On macOS, iOS, Linux and FreeBSD they come from the rules of the place
// (the file of the time zone database that /etc/localtime is, TZif of RFC
// 8536), or from the variable TZ of the environment when it is set: the
// name of a zone ("Europe/Berlin", also ":Europe/Berlin"), which is read
// from /usr/share/zoneinfo, or a rule of POSIX ("JST-9",
// "CET-1CEST,M3.5.0,M10.5.0/3").  In a browser they are the browser's
// (web/alang.js gives a program the file /etc/localtime, made from the
// rules of Date: a page cannot read the files of the system).  Without
// any of these the place is UTC: 0.

// The rules of the place, once read (tz_rules).
let g_tz_rules: i64 = 0

// A number of n bytes at p, big-endian, with its sign.
fn tz_be(p: i64, n: i64) (v: i64)
{
    mut v = 0
    for i in 0..n { mut v = (v << 8) | __byte_load(p, i) }
    if n == 4 && v >= 2147483648 { mut v = v - 4294967296 }
}

// Days from 1970-01-01 to the date (y, m, d) of the Gregorian calendar,
// also before 1970 (negative).
fn time_days(y: i64, m: i64, d: i64) (days: i64)
{
    let yy = y
    if m <= 2 { mut yy = y - 1 }
    let era = yy / 400
    if yy < 0 && yy % 400 != 0 { mut era = era - 1 }
    let yoe = yy - era * 400
    let mp = (m + 9) % 12
    let doy = (153 * mp + 2) / 5 + d - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    mut days = era * 146097 + doe - 719468
}

// The date of the day days after 1970-01-01: year, month (1 to 12), day
// (1 to 31).
fn time_civil(days: i64) (y: i64, m: i64, d: i64)
{
    let z = days + 719468
    let era = z / 146097
    if z < 0 && z % 146097 != 0 { mut era = era - 1 }
    let doe = z - era * 146097
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    mut d = doy - (153 * mp + 2) / 5 + 1
    mut m = mp + 3
    if m > 12 { mut m = m - 12 }
    mut y = yoe + era * 400
    if m <= 2 { mut y = y + 1 }
    return
}

// The day of the week of the day days after 1970-01-01: 0 Sunday to 6
// Saturday.
fn time_weekday(days: i64) (w: i64)
{
    mut w = (days + 4) % 7
    if w < 0 { mut w = w + 7 }
}

// The two digits of n (0 to 99) at p + i.
fn tz_two(p: i64, i: i64, n: i64)
{
    __byte_store(p, i, '0' + (n / 10) % 10)
    __byte_store(p, i + 1, '0' + n % 10)
}

// "YYYY-MM-DD hh:mm:ss" of s seconds since 1970 (of UTC, or of a place
// when s is s + 60 * time_zone_minutes(s)): a new string, one block of
// 40 bytes (the pieces it was put together from used to stay behind, ten
// of them for every call).
fn time_text(s: i64) (text: string)
{
    let days = s / 86400
    let rest = s % 86400
    if rest < 0 {
        mut days = days - 1
        mut rest = rest + 86400
    }
    let (y, m, d) = time_civil(days)
    let p = __malloc(40)
    let i = 0
    // the year: its digits, as many as it has
    let yy = y
    if yy < 0 {
        __byte_store(p, 0, '-')
        mut i = 1
        mut yy = -yy
    }
    let div = 1
    while yy / div >= 10 { mut div = div * 10 }
    while div > 0 {
        __byte_store(p, i, '0' + (yy / div) % 10)
        mut i = i + 1
        mut div = div / 10
    }
    __byte_store(p, i, '-')
    tz_two(p, i + 1, m)
    __byte_store(p, i + 3, '-')
    tz_two(p, i + 4, d)
    __byte_store(p, i + 6, ' ')
    tz_two(p, i + 7, rest / 3600)
    __byte_store(p, i + 9, ':')
    tz_two(p, i + 10, (rest / 60) % 60)
    __byte_store(p, i + 12, ':')
    tz_two(p, i + 13, rest % 60)
    __byte_store(p, i + 15, 0)
    mut text = p
}

// --- POSIX rules: "CET-1CEST,M3.5.0,M10.5.0/3" ---

// The end of a name of a rule at i: letters, or <...> (a name with signs
// and digits).  -1 when there is none.
fn tz_name_end(p: i64, n: i64, i: i64) (e: i64)
{
    mut e = -1
    if i < n && __byte_load(p, i) == '<' {
        let j = i + 1
        while j < n && __byte_load(p, j) != '>' { mut j = j + 1 }
        if j < n { mut e = j + 1 }
    } else {
        let j = i
        while j < n && ((__byte_load(p, j) | 32) >= 'a' && (__byte_load(p, j) | 32) <= 'z') { mut j = j + 1 }
        if j - i >= 3 { mut e = j }
    }
}

// A time of a rule at i, [+-]hh[:mm[:ss]], in seconds: (seconds, the end),
// the end -1 when there is none.
fn tz_time(p: i64, n: i64, i: i64) (secs: i64, e: i64)
{
    mut secs = 0
    mut e = -1
    let sign = 1
    let j = i
    if j < n && (__byte_load(p, j) == '+' || __byte_load(p, j) == '-') {
        if __byte_load(p, j) == '-' { mut sign = -1 }
        mut j = j + 1
    }
    let part = 0
    let unit = 3600
    let go = true
    while go && part < 3 {
        let v = 0
        let k = j
        while k < n && k - j < 3 && __byte_load(p, k) >= '0' && __byte_load(p, k) <= '9' {
            mut v = v * 10 + __byte_load(p, k) - '0'
            mut k = k + 1
        }
        if k == j {
            mut go = false
        } else {
            mut secs = secs + v * unit
            mut e = k
            mut j = k
            mut unit = unit / 60
            mut part = part + 1
            if part < 3 && j < n && __byte_load(p, j) == ':' { mut j = j + 1 } else { mut go = false }
        }
    }
    mut secs = secs * sign
    return
}

// The day of the year y (the days since 1970) that the date of a rule at
// i means: Jn, n or Mm.w.d; and the end of it (-1: none).
fn tz_day(p: i64, n: i64, i: i64, y: i64) (days: i64, e: i64)
{
    mut days = 0
    mut e = -1
    let jan1 = time_days(y, 1, 1)
    let leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
    if i < n && __byte_load(p, i) == 'M' {
        // month m, week w (5: the last), day d of the week (0 Sunday)
        let v: [i64] = make([i64], 3)
        let j = i + 1
        let ok = true
        for k in 0..3 {
            if ok {
                let x = 0
                let start = j
                while j < n && __byte_load(p, j) >= '0' && __byte_load(p, j) <= '9' && j - start < 2 {
                    mut x = x * 10 + __byte_load(p, j) - '0'
                    mut j = j + 1
                }
                if j == start { mut ok = false }
                mut v[k] = x
                if k < 2 {
                    if j < n && __byte_load(p, j) == '.' { mut j = j + 1 } else { mut ok = false }
                }
            }
        }
        if ok && v[0] >= 1 && v[0] <= 12 && v[1] >= 1 && v[1] <= 5 && v[2] <= 6 {
            let first = time_days(y, v[0], 1)
            let day = first + (v[2] - time_weekday(first) + 7) % 7 + (v[1] - 1) * 7
            let next = time_days(y, v[0] + 1, 1)
            if v[0] == 12 { mut next = time_days(y + 1, 1, 1) }
            while day >= next { mut day = day - 7 }
            mut days = day
            mut e = j
        }
        free(v)
    } else {
        let julian = i < n && __byte_load(p, i) == 'J'
        let j = i
        if julian { mut j = j + 1 }
        let x = 0
        let start = j
        while j < n && __byte_load(p, j) >= '0' && __byte_load(p, j) <= '9' && j - start < 3 {
            mut x = x * 10 + __byte_load(p, j) - '0'
            mut j = j + 1
        }
        if j > start && x <= 365 {
            if julian {
                // 1 to 365, February 29 never counted
                if x >= 1 {
                    mut days = jan1 + x - 1
                    if leap && x >= 60 { mut days = days + 1 }
                    mut e = j
                }
            } else {
                mut days = jan1 + x
                mut e = j
            }
        }
    }
    return
}

// The seconds that the place is ahead of UTC at s by the POSIX rule of
// the n bytes at p; ok false when it is not one.
fn tz_posix(p: i64, n: i64, s: i64) (off: i64, ok: bool)
{
    mut off = 0
    mut ok = false
    let i = tz_name_end(p, n, 0)
    if i < 0 { return }
    let (std, e1) = tz_time(p, n, i)
    if e1 < 0 { return }
    // POSIX counts west of Greenwich as positive
    let stdoff = -std
    mut off = stdoff
    mut ok = true
    let j = e1
    if j >= n { return }
    let d = tz_name_end(p, n, j)
    if d < 0 {
        mut ok = false
        return
    }
    let dstoff = stdoff + 3600
    mut j = d
    if j < n && __byte_load(p, j) != ',' {
        let (dt, e2) = tz_time(p, n, j)
        if e2 < 0 {
            mut ok = false
            return
        }
        mut dstoff = -dt
        mut j = e2
    }
    // without rules: those of the United States since 2007
    let rule = "M3.2.0,M11.1.0"
    let rp = rule + 0
    let rn = __str_len(rule)
    let at = 0
    if j < n && __byte_load(p, j) == ',' {
        mut rp = p + j + 1
        mut rn = n - j - 1
    }
    // the year of s at the place
    let (y, mo, dd) = time_civil((s + stdoff) / 86400)
    let ok2 = true
    let starts: [i64] = make([i64], 2)
    for k in 0..2 {
        if ok2 {
            let (day, e3) = tz_day(rp, rn, at, y)
            if e3 < 0 {
                mut ok2 = false
            } else {
                let t = 7200
                mut at = e3
                if at < rn && __byte_load(rp, at) == '/' {
                    let (tt, e4) = tz_time(rp, rn, at + 1)
                    if e4 < 0 { mut ok2 = false } else { mut t = tt }
                    mut at = e4
                }
                // the start counts in standard time, the end in summer time
                let before = stdoff
                if k == 1 { mut before = dstoff }
                mut starts[k] = day * 86400 + t - before
                if k == 0 {
                    if at < rn && __byte_load(rp, at) == ',' { mut at = at + 1 } else { mut ok2 = false }
                }
            }
        }
    }
    if ok2 {
        let summer = false
        if starts[0] < starts[1] {
            mut summer = s >= starts[0] && s < starts[1]
        } else {
            mut summer = s < starts[1] || s >= starts[0]
        }
        if summer { mut off = dstoff }
    } else {
        mut ok = false
    }
    free(starts)
}

// --- TZif files (RFC 8536) ---

// The seconds ahead of UTC at s by the TZif file of n bytes at p; ok false
// when it is not one.  Every count is checked against n.
fn tz_file(p: i64, n: i64, s: i64) (off: i64, ok: bool)
{
    mut off = 0
    mut ok = false
    if n < 44 || __byte_load(p, 0) != 'T' || __byte_load(p, 1) != 'Z' || __byte_load(p, 2) != 'i' || __byte_load(p, 3) != 'f' {
        return
    }
    let version = __byte_load(p, 4)
    let at = 0
    let size = 4
    // version 2 and later: the second header, with times of 8 bytes
    if version >= '2' {
        // the counts of the first header say where it is: none of them is
        // negative, which would put it in front of the file
        let skip = 44
        for k in 0..6 {
            let c = tz_be(p + 20 + k * 4, 4)
            if c < 0 || c > n { return }
            if k == 2 { mut c = c * 8 }
            if k == 3 { mut c = c * 5 }
            if k == 4 { mut c = c * 6 }
            mut skip = skip + c
        }
        if skip + 44 > n { return }
        mut at = skip
        mut size = 8
    }
    let h = p + at + 20
    let isut = tz_be(h, 4)
    let isstd = tz_be(h + 4, 4)
    let leaps = tz_be(h + 8, 4)
    let times = tz_be(h + 12, 4)
    let types = tz_be(h + 16, 4)
    let chars = tz_be(h + 20, 4)
    if isut < 0 || isstd < 0 || leaps < 0 || times < 0 || types < 1 || chars < 0 || types > 256 || times > 1000000 {
        return
    }
    let tp = p + at + 44
    let ip = tp + times * size
    let typ = ip + times
    let end = at + 44 + times * size + times + types * 6 + chars + leaps * (size + 4) + isstd + isut
    if end > n { return }
    mut ok = true
    // the last transition at or before s
    let lo = 0
    let hi = times
    while lo < hi {
        let mid = (lo + hi) / 2
        if tz_be(tp + mid * size, size) <= s { mut lo = mid + 1 } else { mut hi = mid }
    }
    let t = 0
    if lo > 0 {
        mut t = __byte_load(ip, lo - 1)
    } else {
        // before the first: the first type of standard time
        let k = 0
        while k < types && __byte_load(typ + k * 6, 4) != 0 { mut k = k + 1 }
        if k < types { mut t = k }
    }
    if t >= types { mut t = 0 }
    mut off = tz_be(typ + t * 6, 4)
    // after the last transition: the rule of the footer, when there is one
    if size == 8 && lo == times && end + 2 < n && __byte_load(p, end) == '\n' {
        let q = p + end + 1
        let k = 0
        while end + 1 + k < n && __byte_load(q, k) != '\n' { mut k = k + 1 }
        if k > 0 {
            let (o, rule) = tz_posix(q, k, s)
            if rule { mut off = o }
        }
    }
    return
}

// The bytes of the file at path in a new block whose first word is
// their number, or 0 (at most 1 MiB).
fn tz_read(path: string) (block: i64)
{
    mut block = 0
    let fd = __os_open(path, 0)
    if fd < 0 { return }
    let n = __os_seek(fd, 0, 2)
    let back = __os_seek(fd, 0, 0)
    if n > 0 && n <= 1048576 {
        mut block = __malloc(n + 8)
        let got = 0
        while got < n {
            let k = __os_read(fd, block + 8 + got, n - got)
            if k <= 0 { mut n = got } else { mut got = got + k }
        }
        __mem_store(block, got)
    }
    let e = __os_close(fd)
}

// The value of the variable TZ of the environment, or 0.
fn tz_env() (value: string)
{
    let args: [string] = os_args()
    let p = args.ptr + (args.len + 1) * 8
    mut value = 0
    if args.ptr == 0 { return }
    while __mem_load(p) != 0 && value == 0 {
        let s: string = __mem_load(p)
        if __byte_load(s, 0) == 'T' && __byte_load(s, 1) == 'Z' && __byte_load(s, 2) == '=' { mut value = s + 3 }
        mut p = p + 8
    }
}

// The rules of the place: a block of tz_read, or a block whose first
// word is -n with a POSIX rule of n bytes behind it (TZ), or 0.
fn tz_rules() (block: i64)
{
    mut block = g_tz_rules
    if block != 0 { return }
    let tz = tz_env()
    if tz != 0 && __byte_load(tz, 0) != 0 {
        let name = tz
        if __byte_load(name, 0) == ':' { mut name = name + 1 }
        if __byte_load(name, 0) == '/' {
            mut block = tz_read(name)
        } else {
            mut block = tz_read(__str_cat("/usr/share/zoneinfo/", name))
        }
        if block == 0 {
            // a rule of POSIX: kept as it is
            let n = __str_len(tz)
            mut block = __malloc(n + 8)
            __mem_store(block, -n)
            for i in 0..n { __byte_store(block + 8, i, __byte_load(tz, i)) }
        }
    } else {
        mut block = tz_read("/etc/localtime")
    }
    if block == 0 {
        // UTC: a rule of POSIX
        mut block = __malloc(16)
        __mem_store(block, -3)
        __byte_store(block + 8, 0, 'U')
        __byte_store(block + 8, 1, 'T')
        __byte_store(block + 8, 2, 'C')
    }
    // two threads that read at once each keep a block: one of them stays
    mut g_tz_rules = block
}

// The minutes that the device's place is ahead of UTC at the moment s
// (seconds since 1970, UTC): 540 in Tokyo, 60 or 120 in Berlin, -300 or
// -240 in New York.
fn time_zone_minutes(s: i64) (m: i64)
{
    mut m = 0
    let block = tz_rules()
    let n = __mem_load(block)
    let off = 0
    let ok = false
    if n > 0 {
        let (o, k) = tz_file(block + 8, n, s)
        mut off = o
        mut ok = k
    } else {
        let (o, k) = tz_posix(block + 8, -n, s)
        mut off = o
        mut ok = k
    }
    if ok { mut m = off / 60 }
}
