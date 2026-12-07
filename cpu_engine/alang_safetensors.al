// ============================================================
// alang_safetensors.al — Pure alang safetensors file parser
// No C/C++ dependencies. Uses __fopen, __fread, __fseek, __ftell.
//
// Safetensors format:
//   [8 bytes: header_length (u64 LE)]
//   [header_length bytes: JSON metadata]
//   [data: raw tensor bytes]
// ============================================================

// Maximum header size (100MB should be enough for most models)
let ST_MAX_HEADER: i64 = 0

// Open a safetensors file and read the header
// Returns a pointer to the header buffer (null-terminated), or 0 on failure
// Also stores data_offset and file pointer via out_ptr
// Direct OS syscalls (macOS aarch64: open=5, read=4, lseek=199, close=6)
fn sys_open(path: i64, flags: i64) (r: i64) {
    if g_sys_open == 56 {
        // Linux: openat(AT_FDCWD, path, flags, mode)
        mut r = __syscall(g_sys_open, 0 - 100, path, flags, 0)
    } else {
        // macOS: open(path, flags, mode)
        mut r = __syscall(g_sys_open, path, flags, 0)
    }
}
fn sys_read(fd: i64, buf: i64, count: i64) (r: i64) {
    mut r = __syscall(g_sys_read, fd, buf, count)
}
fn sys_lseek(fd: i64, offset: i64, whence: i64) (r: i64) {
    mut r = __syscall(g_sys_lseek, fd, offset, whence)
}

fn st_open(path: i64, out_data_offset: i64) (r: i64) {
    // Open file using syscall (O_RDONLY = 0)
    let fd: i64 = 0
    mut fd = sys_open(path, 0)
    if fd < 0 {
        mut r = 0
        return
    }
    // Read 8-byte header length
    let hlen_buf: i64 = 0
    mut hlen_buf = __malloc(8)
    let nread: i64 = 0
    mut nread = sys_read(fd, hlen_buf, 8)
    if nread != 8 {
        mut r = 0
        return
    }
    // Parse as little-endian u64
    let hlen: i64 = 0
    mut hlen = __mem_load(hlen_buf)
    if hlen > 100000000 {
        mut r = 0
        return
    }
    // Allocate and read header
    let header: i64 = 0
    mut header = __malloc(hlen + 1)
    let total_ptr2: i64 = __malloc(8)
    __mem_store(total_ptr2, 0)
    while __mem_load(total_ptr2) < hlen {
        let cur_total2: i64 = __mem_load(total_ptr2)
        let n: i64 = sys_read(fd, header + cur_total2, hlen - cur_total2)
        if n <= 0 {
            __mem_store(total_ptr2, hlen)
        }
        else {
            let prev2: i64 = __mem_load(total_ptr2)
            __mem_store(total_ptr2, prev2 + n)
        }
    }
    // Null-terminate
    __byte_store(header, hlen, 0)
    // Store data_offset
    __mem_store(out_data_offset, 8 + hlen)
    // Store file pointer in out_data_offset + 8
    __mem_store(out_data_offset + 8, fd)
    mut r = header
}

// Find a tensor's data offset in the safetensors file
// header: null-terminated JSON header string
// key: null-terminated tensor name string
// data_offset: the data offset from st_open
// Returns the byte offset of the tensor data, or -1 if not found
fn st_find_tensor(header: i64, key: i64, data_offset: i64) (r: i64) {
    // Search for "key": in the header
    // Build search pattern: "key"
    let keylen: i64 = 0
    while __byte_load(key, keylen) != 0 {
        mut keylen = keylen + 1
    }
    // Search for "key": pattern
    let hpos: i64 = 0
    let found: i64 = 0
    while __byte_load(header, hpos) != 0 {
        // Check for quote
        if __byte_load(header, hpos) == 34 {
            // Check if key matches
            let kpos: i64 = 0
            let is_match: i64 = 0
            mut is_match = 1
            while kpos < keylen {
                if __byte_load(header, hpos + 1 + kpos) != __byte_load(key, kpos) {
                    mut is_match = 0
                }
                mut kpos = kpos + 1
            }
            if is_match == 1 {
                // Check closing quote and colon
                if __byte_load(header, hpos + 1 + keylen) == 34 {
                    if __byte_load(header, hpos + 2 + keylen) == 58 {
                        mut found = hpos + 3 + keylen
                    }
                }
            }
        }
        if found != 0 {
            // Skip the outer check
        }
        mut hpos = hpos + 1
    }
    if found == 0 {
        mut r = -1
        return
    }
    // Now search for "data_offsets" from found position
    let dpos: i64 = 0
    mut dpos = found
    let dlit: i64 = 0
    // Search for "data_offsets" (literal string)
    let search_start: i64 = 0
    mut search_start = found
    let dbase: i64 = 0
    while __byte_load(header, search_start) != 0 {
        // Check for "data_offsets"
        let da: i64 = 0
        mut da = 1
        let dpat: i64 = 0
        // Pattern: data_offsets
        let chars: i64 = 0
        // d=100,a=97,t=116,a=97,_=95,o=111,f=102,f=102,s=115,e=101,t=116,s=115
        // We'll just check character by character
        let c0: i64 = __byte_load(header, search_start)
        if c0 == 100 {
            if __byte_load(header, search_start + 1) == 97 {
                if __byte_load(header, search_start + 2) == 116 {
                    if __byte_load(header, search_start + 3) == 97 {
                        if __byte_load(header, search_start + 4) == 95 {
                            if __byte_load(header, search_start + 5) == 111 {
                                if __byte_load(header, search_start + 6) == 102 {
                                    if __byte_load(header, search_start + 7) == 102 {
                                        if __byte_load(header, search_start + 8) == 115 {
                                            if __byte_load(header, search_start + 9) == 101 {
                                                if __byte_load(header, search_start + 10) == 116 {
                                                    if __byte_load(header, search_start + 11) == 115 {
                                                        mut dbase = search_start
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        if dbase != 0 {
            // Found "data_offsets", now find the [ bracket
            let bpos: i64 = 0
            mut bpos = dbase + 12
            let bracket: i64 = 0
            while __byte_load(header, bpos) != 0 {
                if __byte_load(header, bpos) == 91 {
                    mut bracket = bpos + 1
                }
                if bracket != 0 {
                    // Parse the first number (start offset)
                    let num_ptr: i64 = __malloc(8)
                    __mem_store(num_ptr, 0)
                    let npos: i64 = 0
                    mut npos = bracket
                    while __byte_load(header, npos) >= 48 {
                        if __byte_load(header, npos) <= 57 {
                            let cur_num: i64 = __mem_load(num_ptr)
                            __mem_store(num_ptr, cur_num * 10 + (__byte_load(header, npos) - 48))
                        }
                        mut npos = npos + 1
                    }
                    mut r = data_offset + __mem_load(num_ptr)
                    return
                }
                mut bpos = bpos + 1
            }
        }
        mut search_start = search_start + 1
    }
    mut r = -1
}

// Load a bf16 tensor from safetensors file
// fp: file pointer from st_open
// offset: byte offset from st_find_tensor
// count: number of bf16 elements to load
// dst: destination buffer (f32 array, count * 4 bytes)
fn st_load_bf16_to_f32(fd: i64, offset: i64, count: i64, dst: i64) {
    sys_lseek(fd, offset, 0)
    let buf: i64 = __malloc(count * 2)
    let total_ptr: i64 = __malloc(8)
    __mem_store(total_ptr, 0)
    let target: i64 = count * 2
    while __mem_load(total_ptr) < target {
        let cur_total: i64 = __mem_load(total_ptr)
        let n: i64 = sys_read(fd, buf + cur_total, target - cur_total)
        if n <= 0 { __mem_store(total_ptr, target) }
        else {
            let prev: i64 = __mem_load(total_ptr)
            __mem_store(total_ptr, prev + n)
        }
    }
    convert_bf16_to_f32(buf, dst, count)
}

// Load a row of bf16 tensor data on demand (for large tensors)
// fp: file pointer
// offset: byte offset of the tensor in the file
// row_idx: which row to load
// row_size: number of bf16 elements per row
// dst: destination f32 buffer (row_size * 4 bytes)
fn convert_bf16_to_f32(buf: i64, dst: i64, count: i64) {
    let i_ptr: i64 = __malloc(8)
    __mem_store(i_ptr, 0)
    while __mem_load(i_ptr) < count {
        let i: i64 = __mem_load(i_ptr)
        let val: f32 = __mem_load_bf16(buf + i * 2)
        __mem_store_f32(dst + i * 4, val)
        let p: i64 = __mem_load(i_ptr)
        __mem_store(i_ptr, p + 1)
    }
}

fn st_load_bf16_row(fd: i64, offset: i64, row_idx: i64, row_size: i64, dst: i64) {
    let ro: i64 = 0
    mut ro = offset + row_idx * row_size * 2
    sys_lseek(fd, ro, 0)
    let buf: i64 = 0
    mut buf = __malloc(row_size * 2)
    let row_total_ptr: i64 = __malloc(8)
    __mem_store(row_total_ptr, 0)
    let target: i64 = row_size * 2
    while __mem_load(row_total_ptr) < target {
        let cur_total4: i64 = __mem_load(row_total_ptr)
        let n: i64 = sys_read(fd, buf + cur_total4, target - cur_total4)
        if n <= 0 { __mem_store(row_total_ptr, target) }
        else {
            let prev4: i64 = __mem_load(row_total_ptr)
            __mem_store(row_total_ptr, prev4 + n)
        }
    }
    convert_bf16_to_f32(buf, dst, row_size)
}
