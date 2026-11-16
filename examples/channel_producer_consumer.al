// Producer-consumer pattern using channels
// Producer fills the channel, consumer drains it
fn main() (r: i32) {
    let ch = __chan_create(8)
    // Produce 5 values
    let i = 0
    while i < 5 {
        let val = i * i
        let s = __chan_send(ch, val)
        println(s)
        mut i = i + 1
    }
    // Consume 5 values
    let j = 0
    while j < 5 {
        let v = __chan_recv(ch)
        println(v)
        mut j = j + 1
    }
    mut r = 0
}
