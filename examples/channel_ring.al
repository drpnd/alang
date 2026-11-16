// Ring buffer wraparound: cap=2, send 5 values with recv in between
fn main() (r: i32) {
    let ch = __chan_create(2)
    let i = 0
    while i < 5 {
        let s = __chan_send(ch, i * 10 + 100)
        if s == 1 {
            let v = __chan_recv(ch)
            println(v)
        } else {
            let v = __chan_recv(ch)
            let s2 = __chan_send(ch, i * 10 + 100)
            let v2 = __chan_recv(ch)
            println(v2)
        }
        mut i = i + 1
    }
    mut r = 0
}
