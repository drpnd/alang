// Network packet parser: parses IP header fields from raw bytes
fn main() (r: i64) {
    let pkt: i64 = 0
    mut pkt = __malloc(64)
    __byte_store(pkt, 0, 0x45)
    __byte_store(pkt, 9, 64)
    __byte_store(pkt, 10, 6)
    
    let version = (__byte_load(pkt, 0) >> 4) & 15
    let ihl = __byte_load(pkt, 0) & 15
    let ttl = __byte_load(pkt, 9)
    let protocol = __byte_load(pkt, 10)
    
    let valid = 1
    if version != 4 { mut valid = 0 }
    if ihl != 5 { mut valid = 0 }
    if ttl != 64 { mut valid = 0 }
    if protocol != 6 { mut valid = 0 }
    
    // Return: protocol * 10 + valid = 6*10+1 = 61
    mut r = protocol * 10 + valid
}
