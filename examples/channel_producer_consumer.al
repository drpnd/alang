// Producer-consumer pattern using channels
// Producer fills the channel, consumer drains it
fn main() (r: i32) {
    let ch = chan_new(8)
    // Produce 5 values
    let i = 0
    while i < 5 {
        let val = i * i
        let s = chan_try_send(ch, val)
        println(s)
        mut i = i + 1
    }
    // Consume 5 values
    let j = 0
    while j < 5 {
        let v = chan_try_recv(ch)
        println(v)
        mut j = j + 1
    }
    mut r = 0
}
