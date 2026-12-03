// Simple firewall using route dispatch
// Demonstrates route dispatch for security policy enforcement

// Action codes
let ACTION_ALLOW: i64 = 1
let ACTION_DROP: i64 = 0
let ACTION_LOG: i64 = 2

// Port classification
fn allow_http(pkt: i64) (r: i64) { mut r = 1 }
fn allow_https(pkt: i64) (r: i64) { mut r = 1 }
fn allow_dns(pkt: i64) (r: i64) { mut r = 1 }
fn drop_packet(pkt: i64) (r: i64) { mut r = 0 }
fn log_and_drop(pkt: i64) (r: i64) { mut r = 2 }

// Route: classify by destination port
route Firewall {
    pkt if pkt == 80 => allow_http,
    pkt if pkt == 443 => allow_https,
    pkt if pkt == 53 => allow_dns,
    pkt if pkt == 22 => log_and_drop,
    _ => drop_packet
}

// Threat level classification
fn threat_low(pkt: i64) (r: i64) { mut r = 0 }
fn threat_medium(pkt: i64) (r: i64) { mut r = 1 }
fn threat_high(pkt: i64) (r: i64) { mut r = 2 }
fn threat_critical(pkt: i64) (r: i64) { mut r = 3 }

route ThreatLevel {
    pkt if pkt >= 900 => threat_critical,
    pkt if pkt >= 500 => threat_high,
    pkt if pkt >= 100 => threat_medium,
    _ => threat_low
}

fn main() (r: i32) {
    // Test firewall rules
    let ports = __malloc(48)
    mut ports[0] = 80
    mut ports[1] = 443
    mut ports[2] = 53
    mut ports[3] = 22
    mut ports[4] = 8080
    
    let i = 0
    while i < 5 {
        let port = ports[i]
        let action = Firewall(port)
        let label = "DROP"
        if action == 1 { mut label = "ALLOW" }
        if action == 2 { mut label = "LOG+DROP" }
        __print_str_ln(__str_cat("Port ", __str_cat(__str_fmt_int(port), __str_cat(": ", label))))
        mut i = i + 1
    }
    
    // Test threat levels
    __print_str_ln("---")
    let scores = __malloc(32)
    mut scores[0] = 50
    mut scores[1] = 150
    mut scores[2] = 550
    mut scores[3] = 950
    
    mut i = 0
    while i < 4 {
        let score = scores[i]
        let level = ThreatLevel(score)
        let label = "LOW"
        if level == 1 { mut label = "MEDIUM" }
        if level == 2 { mut label = "HIGH" }
        if level == 3 { mut label = "CRITICAL" }
        __print_str_ln(__str_cat("Score ", __str_cat(__str_fmt_int(score), __str_cat(": ", label))))
        mut i = i + 1
    }
    
    __print_str_ln("firewall test passed")
    mut r = 0
}
