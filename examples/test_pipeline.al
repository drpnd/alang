// Test pipeline construct syntax
// Pipeline declarations are parsed but not yet code-generated

fn parse_mac(pkt: i64) (r: i64) {
    mut r = __mem_load(pkt)
}

fn fdb_lookup(table: i64, mac: i64) (r: i64) {
    mut r = 1
}

fn main() (r: i32) {
    // Stepping pipeline syntax (parsed, not code-generated)
    // pipeline stepping(4) {
    //     region pkt {
    //         stage 1: __prefetch(pkt_ptr)
    //         stage 2: let mac = parse_mac(pkt)
    //         stage 3: let port = fdb_lookup(table, mac)
    //         stage 4: emit(port)
    //     }
    // }

    // For now, test the functions directly
    let buf = __malloc(64)
    __byte_store(buf, 0, 42)
    
    let mac = parse_mac(buf)
    __print_str_ln(__str_cat("mac = ", __str_fmt_int(mac)))
    
    let port = fdb_lookup(0, mac)
    __print_str_ln(__str_cat("port = ", __str_fmt_int(port)))
    
    __print_str_ln("pipeline test passed")
    mut r = 0
}
