// Packet classifier using route dispatch
// Demonstrates practical use of route dispatch for network packet processing

// Packet type constants
let PKT_IPV4: i64 = 4
let PKT_IPV6: i64 = 6
let PKT_ARP: i64 = 1
let PKT_MPLS: i64 = 3

// Handler functions for each packet type
fn handle_ipv4(pkt: i64) (r: i64) {
    // In a real implementation, this would parse IPv4 headers
    // and route to appropriate sub-handlers
    mut r = 100
}

fn handle_ipv6(pkt: i64) (r: i64) {
    mut r = 200
}

fn handle_arp(pkt: i64) (r: i64) {
    mut r = 300
}

fn handle_mpls(pkt: i64) (r: i64) {
    mut r = 400
}

fn handle_unknown(pkt: i64) (r: i64) {
    mut r = 0
}

// Route dispatch: classifies packets by version field
route PacketClassifier {
    pkt if pkt == 4 => handle_ipv4,
    pkt if pkt == 6 => handle_ipv6,
    pkt if pkt == 1 => handle_arp,
    pkt if pkt == 3 => handle_mpls,
    _ => handle_unknown
}

// QoS classifier using multiple comparison operators
fn qos_low(pkt: i64) (r: i64) { mut r = 1 }
fn qos_medium(pkt: i64) (r: i64) { mut r = 2 }
fn qos_high(pkt: i64) (r: i64) { mut r = 3 }
fn qos_drop(pkt: i64) (r: i64) { mut r = 0 }

route QoSClassifier {
    pkt if pkt > 200 => qos_high,
    pkt if pkt >= 50 => qos_medium,
    pkt if pkt < 50 => qos_low,
    _ => qos_drop
}

fn main() (r: i32) {
    // Test packet classification
    let v1 = PacketClassifier(4)
    __print_str_ln(__str_cat("IPv4 packet -> class ", __str_fmt_int(v1)))

    let v2 = PacketClassifier(6)
    __print_str_ln(__str_cat("IPv6 packet -> class ", __str_fmt_int(v2)))

    let v3 = PacketClassifier(1)
    __print_str_ln(__str_cat("ARP packet -> class ", __str_fmt_int(v3)))

    let v4 = PacketClassifier(99)
    __print_str_ln(__str_cat("Unknown packet -> class ", __str_fmt_int(v4)))

    // Test QoS classification
    let q1 = QoSClassifier(250)
    __print_str_ln(__str_cat("QoS(250) = priority ", __str_fmt_int(q1)))

    let q2 = QoSClassifier(75)
    __print_str_ln(__str_cat("QoS(75) = priority ", __str_fmt_int(q2)))

    let q3 = QoSClassifier(10)
    __print_str_ln(__str_cat("QoS(10) = priority ", __str_fmt_int(q3)))

    __print_str_ln("packet classifier test passed")
    mut r = 0
}
