// Test route dispatch with various comparison operators
// Arms are evaluated in order (first match wins)

fn small_handler(pkt: i64) (r: i64) {
    mut r = 1
}

fn medium_handler(pkt: i64) (r: i64) {
    mut r = 2
}

fn large_handler(pkt: i64) (r: i64) {
    mut r = 3
}

fn other_handler(pkt: i64) (r: i64) {
    mut r = 0
}

// Route with multiple operators (most specific first)
route PacketSize {
    pkt if pkt > 100 => large_handler,
    pkt if pkt >= 10 => medium_handler,
    pkt if pkt < 10 => small_handler,
    _ => other_handler
}

fn main() (r: i32) {
    let v1 = PacketSize(5)
    __print_str_ln(__str_cat("PacketSize(5) = ", __str_fmt_int(v1)))

    let v2 = PacketSize(50)
    __print_str_ln(__str_cat("PacketSize(50) = ", __str_fmt_int(v2)))

    let v3 = PacketSize(200)
    __print_str_ln(__str_cat("PacketSize(200) = ", __str_fmt_int(v3)))

    __print_str_ln("route ops test passed")
    mut r = 0
}
