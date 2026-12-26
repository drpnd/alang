// Basic channel example: create, send, recv
fn main() (r: i32) {
    let ch = chan_new(4)
    let s1 = chan_try_send(ch, 10)
    let s2 = chan_try_send(ch, 20)
    let s3 = chan_try_send(ch, 30)
    let v1 = chan_try_recv(ch)
    let v2 = chan_try_recv(ch)
    let v3 = chan_try_recv(ch)
    println(v1)
    println(v2)
    println(v3)
    mut r = 0
}
