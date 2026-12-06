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
    mut r = __syscall(5, path, flags, 0)
}
fn sys_read(fd: i64, buf: i64, count: i64) (r: i64) {
    mut r = __syscall(3, fd, buf, count)
}
fn sys_lseek(fd: i64, offset: i64, whence: i64) (r: i64) {
    mut r = __syscall(199, fd, offset, whence)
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
    let total: i64 = 0
    mut total = 0
    while total < hlen {
        let n: i64 = 0
        mut n = sys_read(fd, header + total, hlen - total)
        if n <= 0 {
            // Error reading
        }
        mut total = total + n
    }
    // Null-terminate
    __byte_store(header, total, 0)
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
    mut keylen = 0
    while __byte_load(key, keylen) != 0 {
        mut keylen = keylen + 1
    }
    // Search for "key": pattern
    let hpos: i64 = 0
    mut hpos = 0
    let found: i64 = 0
    mut found = 0
    while __byte_load(header, hpos) != 0 {
        // Check for quote
        if __byte_load(header, hpos) == 34 {
            // Check if key matches
            let kpos: i64 = 0
            mut kpos = 0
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
    mut dlit = 0
    // Search for "data_offsets" (literal string)
    let search_start: i64 = 0
    mut search_start = found
    let dbase: i64 = 0
    mut dbase = 0
    while __byte_load(header, search_start) != 0 {
        // Check for "data_offsets"
        let da: i64 = 0
        mut da = 1
        let dpat: i64 = 0
        mut dpat = 0
        // Pattern: data_offsets
        let chars: i64 = 0
        mut chars = 0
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
            mut bracket = 0
            while __byte_load(header, bpos) != 0 {
                if __byte_load(header, bpos) == 91 {
                    mut bracket = bpos + 1
                }
                if bracket != 0 {
                    // Parse the first number (start offset)
                    let num: i64 = 0
                    mut num = 0
                    let npos: i64 = 0
                    mut npos = bracket
                    while __byte_load(header, npos) >= 48 {
                        if __byte_load(header, npos) <= 57 {
                            mut num = num * 10 + (__byte_load(header, npos) - 48)
                        }
                        mut npos = npos + 1
                    }
                    mut r = data_offset + num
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
    let chunk_size: i64 = 65536
    let buf: i64 = 0
    mut buf = __malloc(chunk_size * 2)
    let loaded: i64 = 0
    mut loaded = 0
    while loaded < count {
        let remaining: i64 = 0
        mut remaining = count - loaded
        let this_chunk: i64 = 0
        mut this_chunk = chunk_size
        if remaining < this_chunk {
            mut this_chunk = remaining
        }
        // Read bf16 data for this chunk
        let total: i64 = 0
        mut total = 0
        let target: i64 = 0
        mut target = this_chunk * 2
        while total < target {
            let n: i64 = 0
            mut n = sys_read(fd, buf + total, target - total)
            if n <= 0 {
                mut total = target
            }
            mut total = total + n
        }
        // Convert bf16 to f32
        let i: i64 = 0
        mut i = 0
        while i < this_chunk {
            let val: f32 = 0.0
            mut val = __mem_load_bf16(buf + i * 2)
            __mem_store_f32(dst + (loaded + i) * 4, val)
            mut i = i + 1
        }
        mut loaded = loaded + this_chunk

    }
}

// Load a row of bf16 tensor data on demand (for large tensors)
// fp: file pointer
// offset: byte offset of the tensor in the file
// row_idx: which row to load
// row_size: number of bf16 elements per row
// dst: destination f32 buffer (row_size * 4 bytes)
fn st_load_bf16_row(fd: i64, offset: i64, row_idx: i64, row_size: i64, dst: i64) {
    let row_offset: i64 = 0
    mut row_offset = offset + row_idx * row_size * 2
    sys_lseek(fd, row_offset, 0)
    let buf: i64 = 0
    mut buf = __malloc(row_size * 2)
    let total: i64 = 0
    mut total = 0
    while total < row_size * 2 {
        let n: i64 = 0
        mut n = sys_read(fd, buf + total, row_size * 2 - total)
        if n <= 0 {
            // Error
        }
        mut total = total + n
    }
    let i: i64 = 0
    mut i = 0
    while i < row_size {
        let val: f32 = 0.0
        mut val = __mem_load_bf16(buf + i * 2)
        __mem_store_f32(dst + i * 4, val)
        mut i = i + 1
    }
}
