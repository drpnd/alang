// Test route construct: content-based dispatch
// Routes are parsed and compiled — currently just skips the declaration
// but allows route syntax in programs

fn ipv4_handler(pkt: i64) (r: i64) {
    mut r = 1
}

fn ipv6_handler(pkt: i64) (r: i64) {
    mut r = 2
}

fn drop_handler(pkt: i64) (r: i64) {
    mut r = 0
}

route PacketClassifier {
    pkt if pkt.ethertype == 0x0800 => ipv4_handler,
    pkt if pkt.ethertype == 0x86DD => ipv6_handler,
    _ => drop_handler
}

fn main() (r: i32) {
    // Test that functions work
    let v1 = ipv4_handler(0)
    let v2 = ipv6_handler(0)
    let v3 = drop_handler(0)
    
    __print_str_ln(__str_cat("ipv4_handler: ", __str_fmt_int(v1)))
    __print_str_ln(__str_cat("ipv6_handler: ", __str_fmt_int(v2)))
    __print_str_ln(__str_cat("drop_handler: ", __str_fmt_int(v3)))
    
    __print_str_ln("route test passed")
    mut r = 0
}
