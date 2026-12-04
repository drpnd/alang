// TCP Echo Server: accepts connections and echoes data back
// Uses direct syscalls for socket operations (no libc)
fn main() (r: i64) {
    // Create socket: socket(AF_INET=2, SOCK_STREAM=1, 0)
    let sockfd = __syscall(97, 2, 1, 0)
    if sockfd < 0 {
        mut r = 0 - 1
    } else {
        // Bind to 127.0.0.1:8080
        let addr = __region_alloc(16)
        __byte_store(addr, 0, 2)   // AF_INET
        __byte_store(addr, 1, 8)   // port high byte (8080 = 0x1F90)
        __byte_store(addr, 2, 31)  // port low byte
        __byte_store(addr, 3, 144) // port low byte
        __byte_store(addr, 4, 127) // 127.0.0.1
        __byte_store(addr, 5, 0)
        __byte_store(addr, 6, 0)
        __byte_store(addr, 7, 1)
        let bound = __syscall(104, sockfd, addr, 16)
        if bound < 0 {
            mut r = 0 - 2
        } else {
            // Listen with backlog of 5
            let listening = __syscall(106, sockfd, 5)
            if listening < 0 {
                mut r = 0 - 3
            } else {
                // Accept connections
                let client_addr = __region_alloc(16)
                let addr_len = __region_alloc(4)
                __mem_store(addr_len, 0, 16)
                let clientfd = __syscall(30, sockfd, client_addr, addr_len)
                if clientfd < 0 {
                    mut r = 0 - 4
                } else {
                    // Echo loop
                    let buf = __region_alloc(4096)
                    let done = 0
                    while done == 0 {
                        let n = __syscall(3, clientfd, buf, 4096)
                        if n <= 0 {
                            mut done = 1
                        } else {
                            let written = __syscall(4, clientfd, buf, n)
                        }
                    }
                    // Close client socket
                    let closed = __syscall(3, clientfd)
                    mut r = 0
                }
            }
        }
        // Close server socket
        let sclosed = __syscall(3, sockfd)
    }
    mut r = 0
}
