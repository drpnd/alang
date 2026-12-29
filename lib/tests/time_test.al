// The test program of the time of a place (lib/time.al), which
// time_check.py runs with TZ set to zones and rules: each line of its
// input is a number of seconds since 1970, UTC, and it prints the minutes
// that the place is ahead then and the time there, "540 2026-12-29
// 22:53:36"; a line "civil N" prints the date of the day N after
// 1970-01-01 and back ("1969 12 31 -1").

import "lib/time.al"
import "lib/tests/input.al"

fn main() (r: i64)
{
    input_read(1 << 22)
    while g_at < g_in.len {
        let w: [u8] = word()
        if is(w, "civil") {
            let n = num()
            let (y, m, d) = time_civil(n)
            let back = time_days(y, m, d)
            let wd = time_weekday(n)
            println(format("{y} {m} {d} {back} {wd}"))
        } else if w.len > 0 {
            let s = num_of(w)
            let m = time_zone_minutes(s)
            let text = time_text(s + 60 * m)
            println(format("{m} {text}"))
        }
        while g_at < g_in.len && g_in[g_at] != '\n' { mut g_at = g_at + 1 }
        mut g_at = g_at + 1
    }
    mut r = 0
}
