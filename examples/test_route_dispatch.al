// Test route dispatch: route generates a dispatch function

fn ipv4_handler(pkt: i64) (r: i64) {
    mut r = 4
}

fn ipv6_handler(pkt: i64) (r: i64) {
    mut r = 6
}

fn drop_handler(pkt: i64) (r: i64) {
    mut r = 0
}

// Route declaration generates: fn PacketClassifier(pkt: i64) (r: i64) { ... }
route PacketClassifier {
    pkt if pkt == 4 => ipv4_handler,
    pkt if pkt == 6 => ipv6_handler,
    _ => drop_handler
}

fn main() (r: i32) {
    // Call the route dispatch function
    let v1 = PacketClassifier(4)
    __print_str_ln(__str_cat("dispatch(4) = ", __str_fmt_int(v1)))

    let v2 = PacketClassifier(6)
    __print_str_ln(__str_cat("dispatch(6) = ", __str_fmt_int(v2)))

    let v3 = PacketClassifier(99)
    __print_str_ln(__str_cat("dispatch(99) = ", __str_fmt_int(v3)))

    __print_str_ln("route dispatch test passed")
    mut r = 0
}
