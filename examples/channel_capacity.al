// Channel capacity test: verify full/empty behavior
fn main() (r: i32) {
    let ch = __chan_create(3)
    // Fill to capacity
    let s1 = __chan_send(ch, 1)
    let s2 = __chan_send(ch, 2)
    let s3 = __chan_send(ch, 3)
    let s4 = __chan_send(ch, 4)
    // s1-s3 should be 1 (success), s4 should be 0 (full)
    println(s1)
    println(s2)
    println(s3)
    println(s4)
    // Drain
    let v1 = __chan_recv(ch)
    let v2 = __chan_recv(ch)
    let v3 = __chan_recv(ch)
    let v4 = __chan_recv(ch)
    // v1-v3 should be values, v4 should be 0 (empty)
    println(v1)
    println(v2)
    println(v3)
    println(v4)
    mut r = 0
}
