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
    let hdr_n: i64 = sys_read(fd, header, hlen)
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
fn st_str_eq_at(header: i64, pos: i64, pat: i64, len: i64) (r: i64) {
    let i: i64 = 0
    while i < len {
        if __byte_load(header, pos + i) != __byte_load(pat, i) {
            mut r = 0
            return r
        }
        mut i = i + 1
    }
    mut r = 1
}

fn st_find_tensor(header: i64, key: i64, data_offset: i64) (r: i64) {
    let keylen: i64 = 0
    while __byte_load(key, keylen) != 0 {
        mut keylen = keylen + 1
    }
    let hpos: i64 = 0
    let found: i64 = 0
    while __byte_load(header, hpos) != 0 {
        if found == 0 {
            if __byte_load(header, hpos) == 34 {
                let match_result: i64 = st_str_eq_at(header, hpos + 1, key, keylen)
                if match_result == 1 {
                    if __byte_load(header, hpos + 1 + keylen) == 34 {
                        if __byte_load(header, hpos + 2 + keylen) == 58 {
                            mut found = hpos + 3 + keylen
                        }
                    }
                }
            }
        }
        mut hpos = hpos + 1
    }
    if found == 0 {
        mut r = -1
        return
    }
    let doff_pat: i64 = __malloc(13)
    __byte_store(doff_pat, 0, 100)
    __byte_store(doff_pat, 1, 97)
    __byte_store(doff_pat, 2, 116)
    __byte_store(doff_pat, 3, 97)
    __byte_store(doff_pat, 4, 95)
    __byte_store(doff_pat, 5, 111)
    __byte_store(doff_pat, 6, 102)
    __byte_store(doff_pat, 7, 102)
    __byte_store(doff_pat, 8, 115)
    __byte_store(doff_pat, 9, 101)
    __byte_store(doff_pat, 10, 116)
    __byte_store(doff_pat, 11, 115)
    __byte_store(doff_pat, 12, 0)
    let search_start: i64 = found
    let dbase: i64 = 0
    while __byte_load(header, search_start) != 0 {
        if dbase == 0 {
            let dm: i64 = st_str_eq_at(header, search_start, doff_pat, 12)
            if dm == 1 {
                mut dbase = search_start
            }
        }
        mut search_start = search_start + 1
    }
    if dbase == 0 {
        mut r = -1
        return
    }
    let bpos: i64 = dbase + 12
    let bracket: i64 = 0
    while __byte_load(header, bpos) != 0 {
        if bracket == 0 {
            if __byte_load(header, bpos) == 91 {
                mut bracket = bpos + 1
            }
        }
        if bracket != 0 {
            let num_ptr: i64 = __malloc(8)
            __mem_store(num_ptr, 0)
            let npos: i64 = bracket
            let parsing: i64 = 1
            while parsing == 1 {
                let ch: i64 = __byte_load(header, npos)
                if ch >= 48 {
                    if ch <= 57 {
                        let cur_num: i64 = __mem_load(num_ptr)
                        __mem_store(num_ptr, cur_num * 10 + (ch - 48))
                        mut npos = npos + 1
                    }
                    else {
                        mut parsing = 0
                    }
                }
                else {
                    mut parsing = 0
                }
            }
            mut r = data_offset + __mem_load(num_ptr)
            return
        }
        mut bpos = bpos + 1
    }
    mut r = -1
}

// Load a bf16 tensor from safetensors file
// fp: file pointer from st_open
// offset: byte offset from st_find_tensor
// count: number of bf16 elements to load
// dst: destination buffer (f32 array, count * 4 bytes)
fn st_load_bf16_to_f32(fd: i64, offset: i64, count: i64, dst: i64) {
    // Chunked loading to avoid overflowing g_st_buf (65536 bytes = 32768 bf16 elements)
    let chunk_size: i64 = 32768
    let loaded: i64 = 0
    while loaded < count {
        let remaining: i64 = count - loaded
        let this_chunk: i64 = chunk_size
        if remaining < chunk_size {
            mut this_chunk = remaining
        }
        sys_lseek(fd, offset + loaded * 2, 0)
        let target: i64 = this_chunk * 2
        let load_n: i64 = sys_read(fd, g_st_buf, target)
        convert_bf16_to_f32(g_st_buf, dst + loaded * 4, this_chunk)
        mut loaded = loaded + this_chunk
    }
}

// Load a row of bf16 tensor data on demand (for large tensors)
// fp: file pointer
// offset: byte offset of the tensor in the file
// row_idx: which row to load
// row_size: number of bf16 elements per row
// dst: destination f32 buffer (row_size * 4 bytes)
// Reusable buffer for safetensors loading (avoids memory leak from repeated malloc)
// Pre-allocated to max needed size: max(hidden*2, nl*ple_dim*2) = 2560*2=5120 or 42*256*2=21504
let g_st_buf: i64 = 0

fn st_alloc_buf() {
    mut g_st_buf = __malloc(65536)
}

fn convert_bf16_to_f32(buf: i64, dst: i64, count: i64) {
    let i: i64 = 0
    while i < count {
        let off: i64 = i * 2
        let doff: i64 = i * 4
        let lo: i64 = __byte_load(buf + off)
        let hi: i64 = __byte_load(buf + off + 1)
        __byte_store(dst + doff, 0, 0)
        __byte_store(dst + doff, 1, 0)
        __byte_store(dst + doff, 2, lo)
        __byte_store(dst + doff, 3, hi)
        mut i = i + 1
    }
}

fn st_load_bf16_row(fd: i64, offset: i64, row_idx: i64, row_size: i64, dst: i64) {
    let ro: i64 = offset + row_idx * row_size * 2
    // Use chunked loading if row is too large for g_st_buf
    if row_size * 2 > 65536 {
        st_load_bf16_to_f32(fd, ro, row_size, dst)
    } else {
        sys_lseek(fd, ro, 0)
        let target: i64 = row_size * 2
        let n: i64 = sys_read(fd, g_st_buf, target)
        convert_bf16_to_f32(g_st_buf, dst, row_size)
    }
}
