// Basic channel example: create, send, recv
fn main() (r: i32) {
    let ch = __chan_create(4)
    let s1 = __chan_send(ch, 10)
    let s2 = __chan_send(ch, 20)
    let s3 = __chan_send(ch, 30)
    let v1 = __chan_recv(ch)
    let v2 = __chan_recv(ch)
    let v3 = __chan_recv(ch)
    println(v1)
    println(v2)
    println(v3)
    mut r = 0
}
