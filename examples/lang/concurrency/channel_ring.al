// Ring buffer wraparound: cap=2, send 5 values with recv in between
fn main() (r: i32) {
    let ch = chan_new(2)
    let i = 0
    while i < 5 {
        let s = chan_try_send(ch, i * 10 + 100)
        if s == 1 {
            let v = chan_try_recv(ch)
            println(v)
        } else {
            let v = chan_try_recv(ch)
            let s2 = chan_try_send(ch, i * 10 + 100)
            let v2 = chan_try_recv(ch)
            println(v2)
        }
        mut i = i + 1
    }
    mut r = 0
}
