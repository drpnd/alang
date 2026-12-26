// A route calls one of several functions, its handlers, by what a value is.
// The value has the type of the parameter that the handlers take.

struct Packet { ethertype: i64, len: i64 }

fn ipv4_handler(pkt: Packet) (r: i64) {
    println(__str_cat("ipv4, length ", __str_fmt_int(pkt.len)))
    mut r = 1
}

fn ipv6_handler(pkt: Packet) (r: i64) {
    println(__str_cat("ipv6, length ", __str_fmt_int(pkt.len)))
    mut r = 2
}

fn drop_handler(pkt: Packet) (r: i64) {
    println("dropped")
    mut r = 0
}

route PacketClassifier {
    pkt if pkt.ethertype == 0x0800 => ipv4_handler,
    pkt if pkt.ethertype == 0x86DD => ipv6_handler,
    _ => drop_handler
}

fn main() (r: i64) {
    let v1 = PacketClassifier(Packet { ethertype: 0x0800, len: 60 })
    let v2 = PacketClassifier(Packet { ethertype: 0x86DD, len: 1280 })
    let v3 = PacketClassifier(Packet { ethertype: 1, len: 5 })
    println(v1 * 100 + v2 * 10 + v3)
    mut r = 0
}
