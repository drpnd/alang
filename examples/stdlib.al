// alang Standard Library
// Common utility functions that can be imported via: import "stdlib.al"
// or: mod stdlib;

// === Memory allocation ===

// __malloc(size): allocate memory via mmap (region-based allocation)
// This is a no-op free allocator - the OS reclaims memory on process exit
// str_hash(s): djb2 hash function for strings
fn str_hash(s: i64) (r: i64) {
    let h: i64 = 0
    let c: i64 = 0
    let i: i64 = 0
    mut h = 5381
    mut i = 0
    mut c = __byte_load(s, 0)
    while c != 0 {
        mut h = h * 33 + c
        mut i = i + 1
        mut c = __byte_load(s + i, 0)
    }
    mut r = h
}

// SC_MMAP was never defined here or in the programs that import this file,
// so the old __syscall(SC_MMAP, ...) used a code address as the system call
// number.  __malloc maps memory with the right number for every target.
fn malloc(size: i64) (r: i64) {
    mut r = __malloc(size)
}

// === Builtin aliases (without __ prefix) ===

// byte_load(ptr, idx): load 1 byte from ptr+idx
fn byte_load(ptr: i64, idx: i64) (r: i64) {
    mut r = __byte_load(ptr, idx)
}

// byte_store(ptr, idx, val): store 1 byte val at ptr+idx
fn byte_store(ptr: i64, idx: i64, val: i64) (r: i64) {
    mut r = __byte_store(ptr, idx, val)
}

// mem_load(addr): load 8 bytes from addr
fn mem_load(addr: i64) (r: i64) {
    mut r = __mem_load(addr)
}

// mem_store(addr, val): store 8 bytes val at addr
fn mem_store(addr: i64, val: i64) (r: i64) {
    mut r = __mem_store(addr, val)
}

// str_len(s): compute string length
fn str_len(s: i64) (r: i64) {
    mut r = __str_len(s)
}

// === String utilities ===

// strlen(s): returns length of null-terminated string
fn strlen(s: i64) (r: i64) {
    mut r = 0
    let c = __byte_load(s, r)
    while c != 0 {
        mut r = r + 1
        let c = __byte_load(s, r)
    }
}

// str_eq(s1, s2): returns 1 if strings are equal, 0 otherwise
fn str_eq(s1: i64, s2: i64) (r: i64) {
    let i = 0
    let eq = 1
    let c1 = __byte_load(s1, i)
    let c2 = __byte_load(s2, i)
    while c1 != 0 {
        if c1 != c2 { mut eq = 0 }
        mut i = i + 1
        let c1 = __byte_load(s1, i)
        let c2 = __byte_load(s2, i)
    }
    if c2 != 0 { mut eq = 0 }
    mut r = eq
}

// str_cpy(dst, src): copy null-terminated string from src to dst
fn str_cpy(dst: i64, src: i64) (r: i64) {
    let i = 0
    let c = __byte_load(src, i)
    while c != 0 {
        mut r = __byte_store(dst, i, c)
        mut i = i + 1
        let c = __byte_load(src, i)
    }
    mut r = __byte_store(dst, i, 0)
}

// === Math utilities ===

// abs(n): absolute value
fn abs(n: i64) (r: i64) {
    if n < 0 { mut r = 0 - n } else { mut r = n }
}

// max(a, b): maximum of two values
fn max(a: i64, b: i64) (r: i64) {
    if a > b { mut r = a } else { mut r = b }
}

// min(a, b): minimum of two values
fn min(a: i64, b: i64) (r: i64) {
    if a < b { mut r = a } else { mut r = b }
}

// pow(base, exp): integer power (base^exp)
fn pow(base: i64, exp: i64) (r: i64) {
    mut r = 1
    let i = 0
    while i < exp {
        mut r = r * base
        mut i = i + 1
    }
}

// gcd(a, b): greatest common divisor (Euclidean algorithm)
fn gcd(a: i64, b: i64) (r: i64) {
    let x = abs(a)
    let y = abs(b)
    while y != 0 {
        let t = x % y
        mut x = y
        mut y = t
    }
    mut r = x
}

// === Array utilities ===

// arr_sum(arr, n): sum of n elements in array
fn arr_sum(arr: i64, n: i64) (r: i64) {
    mut r = 0
    let i = 0
    while i < n {
        let v = arr[i]
        mut r = r + v
        mut i = i + 1
    }
}

// arr_max(arr, n): maximum element in array
fn arr_max(arr: i64, n: i64) (r: i64) {
    mut r = arr[0]
    let i = 1
    while i < n {
        let v = arr[i]
        if v > r { mut r = v }
        mut i = i + 1
    }
}

// arr_fill(arr, n, val): fill array with val
fn arr_fill(arr: i64, n: i64, val: i64) (r: i64) {
    let i = 0
    while i < n {
        mut arr[i] = val
        mut i = i + 1
    }
    mut r = 0
}

// arr_print(arr, n): print array elements one per line
fn arr_print(arr: i64, n: i64) (r: i64) {
    let i = 0
    while i < n {
        let v = arr[i]
        __print_str_ln(__str_fmt_int(v))
        mut i = i + 1
    }
    mut r = 0
}

// === I/O utilities ===

// println_str(s): print string with newline
fn println_str(s: i64) (r: i64) {
    mut r = __print_str_ln(s)
}

// print_int(n): print integer without newline
fn print_int(n: i64) (r: i64) {
    mut r = __print_str(__str_fmt_int(n))
}

// println_int(n): print integer with newline
fn println_int(n: i64) (r: i64) {
    mut r = __print_str_ln(__str_fmt_int(n))
}

// println_concat(s1, s2): concatenate and print with newline
fn println_concat(s1: i64, s2: i64) (r: i64) {
    mut r = __print_str_ln(__str_cat(s1, s2))
}


// === Extended Array Utilities ===

// arr_min(arr, n): minimum element in array
fn arr_min(arr: i64, n: i64) (r: i64) {
    mut r = arr[0]
    let i = 1
    while i < n {
        let v = arr[i]
        if v < r { mut r = v }
        mut i = i + 1
    }
}

// arr_swap(arr, i, j): swap elements at indices i and j
fn arr_swap(arr: i64, i: i64, j: i64) (r: i64) {
    let tmp = arr[i]
    mut arr[i] = arr[j]
    mut arr[j] = tmp
    mut r = 0
}

// arr_reverse(arr, n): reverse array in place
fn arr_reverse(arr: i64, n: i64) (r: i64) {
    let i = 0
    let j = n - 1
    while i < j {
        let tmp = arr[i]
        mut arr[i] = arr[j]
        mut arr[j] = tmp
        mut i = i + 1
        mut j = j - 1
    }
    mut r = 0
}

// arr_contains(arr, n, val): check if val is in array
fn arr_contains(arr: i64, n: i64, val: i64) (r: i64) {
    mut r = 0
    let i = 0
    while i < n {
        if arr[i] == val { mut r = 1 }
        mut i = i + 1
    }
}

// arr_index(arr, n, val): find index of val, -1 if not found
fn arr_index(arr: i64, n: i64, val: i64) (r: i64) {
    mut r = 0 - 1
    let i = 0
    while i < n {
        if arr[i] == val { mut r = i }
        mut i = i + 1
    }
}

// bubble_sort(arr, n): sort array in ascending order
fn bubble_sort(arr: i64, n: i64) (r: i64) {
    let i = 0
    while i < n - 1 {
        let j = 0
        while j < n - 1 - i {
            if arr[j] > arr[j + 1] {
                let tmp = arr[j]
                mut arr[j] = arr[j + 1]
                mut arr[j + 1] = tmp
            }
            mut j = j + 1
        }
        mut i = i + 1
    }
    mut r = 0
}

// binary_search(arr, n, val): binary search, returns index or -1
fn binary_search(arr: i64, n: i64, val: i64) (r: i64) {
    let lo = 0
    let hi = n - 1
    mut r = 0 - 1
    while lo <= hi {
        let mid = (lo + hi) / 2
        if arr[mid] == val {
            mut r = mid
            mut lo = hi + 1
        } else {
            if arr[mid] < val {
                mut lo = mid + 1
            } else {
                mut hi = mid - 1
            }
        }
    }
}

// === Extended String Utilities ===

// str_contains(haystack, needle): check if needle is in haystack
fn str_contains(haystack: i64, needle: i64) (r: i64) {
    let hl = strlen(haystack)
    let nl = strlen(needle)
    mut r = 0
    if nl == 0 { mut r = 1 } else {
        if nl > hl { mut r = 0 } else {
            let i = 0
            let found = 0
            while i <= hl - nl {
                if found == 0 {
                    let j = 0
                    let match_ok = 1
                    while j < nl {
                        if __byte_load(haystack, i + j) != __byte_load(needle, j) {
                            mut match_ok = 0
                        }
                        mut j = j + 1
                    }
                    if match_ok == 1 {
                        mut found = 1
                        mut r = 1
                    }
                }
                mut i = i + 1
            }
        }
    }
}

// str_starts_with(s, prefix): check if s starts with prefix
fn str_starts_with(s: i64, prefix: i64) (r: i64) {
    let sl = strlen(s)
    let pl = strlen(prefix)
    mut r = 1
    if pl > sl { mut r = 0 } else {
        let i = 0
        while i < pl {
            if __byte_load(s, i) != __byte_load(prefix, i) { mut r = 0 }
            mut i = i + 1
        }
    }
}

// str_ends_with(s, suffix): check if s ends with suffix
fn str_ends_with(s: i64, suffix: i64) (r: i64) {
    let sl = strlen(s)
    let fl = strlen(suffix)
    mut r = 1
    if fl > sl { mut r = 0 } else {
        let i = 0
        while i < fl {
            if __byte_load(s, sl - fl + i) != __byte_load(suffix, i) { mut r = 0 }
            mut i = i + 1
        }
    }
}

// === Math Utilities ===

// clamp(val, lo, hi): clamp value to range [lo, hi]
fn clamp(val: i64, lo: i64, hi: i64) (r: i64) {
    if val < lo { mut r = lo } else {
        if val > hi { mut r = hi } else { mut r = val }
    }
}

// lerp(a, b, t): linear interpolation (integer)
fn lerp(a: i64, b: i64, t: i64) (r: i64) {
    mut r = a + (b - a) * t / 100
}

// factorial(n): n! (iterative)
fn factorial(n: i64) (r: i64) {
    mut r = 1
    let i = 2
    while i <= n {
        mut r = r * i
        mut i = i + 1
    }
}

// isqrt(n): integer square root (Newton's method)
fn isqrt(n: i64) (r: i64) {
    if n < 2 { mut r = n } else {
        let x = n
        let y = (x + 1) / 2
        while y < x {
            mut x = y
            mut y = (x + n / x) / 2
        }
        mut r = x
    }
}

// === Additional String utilities ===

// str_cmp(s1, s2): returns -1, 0, or 1
fn str_cmp(s1: i64, s2: i64) (r: i64) {
    let i = 0
    let c1 = __byte_load(s1, i)
    let c2 = __byte_load(s2, i)
    while c1 != 0 {
        if c2 == 0 { mut r = 1 }
        if c1 < c2 { mut r = 0 - 1 }
        if c1 > c2 { mut r = 1 }
        if c1 != c2 { mut c1 = 0 } else {
            mut i = i + 1
            let c1 = __byte_load(s1, i)
            let c2 = __byte_load(s2, i)
        }
    }
    if c2 != 0 { mut r = 0 - 1 }
    mut r = 0
}

// str_cat(dst, src): concatenate src to dst (null-terminated)
fn str_cat(dst: i64, src: i64) (r: i64) {
    let dlen = strlen(dst)
    let i = 0
    let c = __byte_load(src, i)
    while c != 0 {
        __byte_store(dst, dlen + i, c)
        mut i = i + 1
        let c = __byte_load(src, i)
    }
    __byte_store(dst, dlen + i, 0)
    mut r = dst
}

// itoa(n, buf): convert integer to string, returns length
fn itoa(n: i64, buf: i64) (r: i64) {
    let neg = 0
    let val = n
    let i = 0
    if n < 0 {
        mut neg = 1
        mut val = 0 - n
    }
    if val == 0 {
        __byte_store(buf, 0, 48)
        __byte_store(buf, 1, 0)
        mut r = 1
    } else {
        let tmp = val
        while tmp > 0 {
            mut i = i + 1
            mut tmp = tmp / 10
        }
        let len = i
        if neg == 1 {
            __byte_store(buf, 0, 45)
            mut len = len + 1
        }
        mut i = i + neg
        while val > 0 {
            mut i = i - 1
            __byte_store(buf, i, 48 + (val % 10))
            mut val = val / 10
        }
        __byte_store(buf, len, 0)
        mut r = len
    }
}

// === Memory utilities ===

// memcpy(dst, src, n): copy n bytes from src to dst
fn memcpy(dst: i64, src: i64, n: i64) (r: i64) {
    let i = 0
    while i < n {
        __byte_store(dst, i, __byte_load(src, i))
        mut i = i + 1
    }
    mut r = dst
}

// memset(ptr, val, n): set n bytes to val
fn memset(ptr: i64, val: i64, n: i64) (r: i64) {
    let i = 0
    while i < n {
        __byte_store(ptr, i, val)
        mut i = i + 1
    }
    mut r = ptr
}

// memcmp(a, b, n): compare n bytes, returns 0 if equal
fn memcmp(a: i64, b: i64, n: i64) (r: i64) {
    let i = 0
    mut r = 0
    while i < n {
        let ca = __byte_load(a, i)
        let cb = __byte_load(b, i)
        if ca < cb { mut r = 0 - 1 }
        if ca > cb { mut r = 1 }
        if ca != cb { mut i = n } else {
            mut i = i + 1
        }
    }
}

// === Array utilities (extended) ===

// arr_copy(dst, src, n): copy n elements (8 bytes each)
fn arr_copy(dst: i64, src: i64, n: i64) (r: i64) {
    let i = 0
    while i < n {
        __mem_store(dst + i * 8, __mem_load(src + i * 8))
        mut i = i + 1
    }
    mut r = dst
}

// arr_count(arr, n, val): count occurrences of val in array
fn arr_count(arr: i64, n: i64, val: i64) (r: i64) {
    let i = 0
    let count = 0
    while i < n {
        if __mem_load(arr + i * 8) == val {
            mut count = count + 1
        }
        mut i = i + 1
    }
    mut r = count
}

// arr_find_max_index(arr, n): return index of max element
fn arr_find_max_index(arr: i64, n: i64) (r: i64) {
    let i = 1
    let max_idx = 0
    let max_val = __mem_load(arr + 0)
    while i < n {
        let v = __mem_load(arr + i * 8)
        if v > max_val {
            mut max_val = v
            mut max_idx = i
        }
        mut i = i + 1
    }
    mut r = max_idx
}

// === Math utilities ===

// log2(n): integer log base 2 (floor)
fn log2(n: i64) (r: i64) {
    mut r = 0
    let val = n
    while val > 1 {
        mut r = r + 1
        mut val = val / 2
    }
}

// ceil_div(a, b): ceiling division
fn ceil_div(a: i64, b: i64) (r: i64) {
    mut r = (a + b - 1) / b
}

// gcd_extended(a, b): returns gcd, also computes x, y via pointers
// gcd(a, b) where ax + by = gcd
fn sign(n: i64) (r: i64) {
    if n > 0 { mut r = 1 }
    if n < 0 { mut r = 0 - 1 }
    mut r = 0
}

// === Bit utilities ===

fn popcount(n: i64) (r: i64) {
    let v = n
    let count = 0
    while v != 0 {
        mut count = count + (v & 1)
        mut v = v >> 1
    }
    mut r = count
}

fn is_power_of_2(n: i64) (r: i64) {
    mut r = 0
    if n > 0 {
        if (n & (n - 1)) == 0 {
            mut r = 1
        }
    }
}

fn next_power_of_2(n: i64) (r: i64) {
    let v = n
    mut r = 1
    while r < v {
        mut r = r * 2
    }
}

// === File I/O (system calls by name, no libc) ===
//
// __os_open, __os_close, __os_read, __os_write and __os_seek are the
// system calls of whatever system the program is assembled for.

// file_open(path, flags): open file, return fd
// flags: 0=read-only, 1=write-only, 2=read-write
fn file_open(path: i64, flags: i64) (r: i64) {
    let fd: i64 = 0
    mut fd = __os_open(path, flags)
    mut r = fd
}

// file_close(fd): close file descriptor
fn file_close(fd: i64) (r: i64) {
    mut r = __os_close(fd)
}

// file_read(fd, buf, count): read from fd into buf, return bytes read
fn file_read(fd: i64, buf: i64, count: i64) (r: i64) {
    mut r = __os_read(fd, buf, count)
}

// file_write(fd, buf, count): write from buf to fd, return bytes written
fn file_write(fd: i64, buf: i64, count: i64) (r: i64) {
    mut r = __os_write(fd, buf, count)
}

// file_lseek(fd, offset, whence): seek in file
fn file_lseek(fd: i64, offset: i64, whence: i64) (r: i64) {
    mut r = __os_seek(fd, offset, whence)
}

// file_size(fd): get file size by seeking to end and back
fn file_size(fd: i64) (r: i64) {
    let saved: i64 = 0
    mut saved = file_lseek(fd, 0, 1)
    let sz: i64 = 0
    mut sz = file_lseek(fd, 0, 2)
    mut r = file_lseek(fd, saved, 0)
    mut r = sz
}

// === Linked List (basic) ===

// ll_node layout: [value:8, next:8]
fn ll_new(val: i64) (r: i64) {
    let node: i64 = 0
    mut node = __malloc(16)
    __mem_store(node + 0, val)
    __mem_store(node + 8, 0)
    mut r = node
}

fn ll_push(head: i64, val: i64) (r: i64) {
    let node: i64 = 0
    mut node = ll_new(val)
    __mem_store(node + 8, head)
    mut r = node
}

fn ll_len(head: i64) (r: i64) {
    let count: i64 = 0
    let cur: i64 = 0
    mut cur = head
    while cur != 0 {
        mut count = count + 1
        mut cur = __mem_load(cur + 8)
    }
    mut r = count
}

fn ll_get(head: i64, idx: i64) (r: i64) {
    let cur: i64 = 0
    let i: i64 = 0
    mut cur = head
    while i < idx {
        if cur == 0 { mut r = 0 }
        mut cur = __mem_load(cur + 8)
        mut i = i + 1
    }
    if cur != 0 {
        mut r = __mem_load(cur + 0)
    }
}

// === Stack (array-based) ===

// stack layout: [arr:8, top:8, cap:8]
fn stack_new(cap: i64) (r: i64) {
    let s: i64 = 0
    mut s = __malloc(24)
    __mem_store(s + 0, __malloc(cap * 8))
    __mem_store(s + 8, 0)
    __mem_store(s + 16, cap)
    mut r = s
}

fn stack_push(s: i64, val: i64) (r: i64) {
    let arr: i64 = 0
    let top: i64 = 0
    mut arr = __mem_load(s + 0)
    mut top = __mem_load(s + 8)
    __mem_store(arr + top * 8, val)
    __mem_store(s + 8, top + 1)
    mut r = 0
}

fn stack_pop(s: i64) (r: i64) {
    let arr: i64 = 0
    let top: i64 = 0
    mut arr = __mem_load(s + 0)
    mut top = __mem_load(s + 8)
    if top == 0 {
        mut r = 0
    } else {
        mut top = top - 1
        __mem_store(s + 8, top)
        mut r = __mem_load(arr + top * 8)
    }
}

fn stack_size(s: i64) (r: i64) {
    mut r = __mem_load(s + 8)
}

fn stack_is_empty(s: i64) (r: i64) {
    mut r = 0
    if __mem_load(s + 8) == 0 {
        mut r = 1
    }
}

// === Vec (dynamic array) ===
// Layout: [data_ptr:8, len:8, cap:8]

fn vec_new() (r: i64) {
    let v: i64 = 0
    mut v = __malloc(24)
    __mem_store(v + 0, __malloc(64))
    __mem_store(v + 8, 0)
    __mem_store(v + 16, 8)
    mut r = v
}

fn vec_len(v: i64) (r: i64) {
    mut r = __mem_load(v + 8)
}

fn vec_cap(v: i64) (r: i64) {
    mut r = __mem_load(v + 16)
}

fn vec_push(v: i64, val: i64) (r: i64) {
    let data: i64 = 0
    let len: i64 = 0
    let cap: i64 = 0
    mut data = __mem_load(v + 0)
    mut len = __mem_load(v + 8)
    mut cap = __mem_load(v + 16)
    if len >= cap {
        mut cap = cap * 2
        let new_data: i64 = 0
        mut new_data = __malloc(cap * 8)
        let i: i64 = 0
        while i < len {
            __mem_store(new_data + i * 8, __mem_load(data + i * 8))
            mut i = i + 1
        }
        __mem_store(v + 0, new_data)
        mut data = new_data
    }
    __mem_store(data + len * 8, val)
    __mem_store(v + 8, len + 1)
    mut r = 0
}

fn vec_get(v: i64, idx: i64) (r: i64) {
    let data: i64 = 0
    mut data = __mem_load(v + 0)
    mut r = __mem_load(data + idx * 8)
}

fn vec_set(v: i64, idx: i64, val: i64) (r: i64) {
    let data: i64 = 0
    mut data = __mem_load(v + 0)
    __mem_store(data + idx * 8, val)
    mut r = 0
}

fn vec_pop(v: i64) (r: i64) {
    let len: i64 = 0
    mut len = __mem_load(v + 8)
    if len == 0 {
        mut r = 0
    } else {
        mut len = len - 1
        __mem_store(v + 8, len)
        let data: i64 = 0
        mut data = __mem_load(v + 0)
        mut r = __mem_load(data + len * 8)
    }
}

fn vec_is_empty(v: i64) (r: i64) {
    mut r = 0
    if __mem_load(v + 8) == 0 {
        mut r = 1
    }
}

fn vec_clear(v: i64) (r: i64) {
    __mem_store(v + 8, 0)
    mut r = 0
}

// === Queue (ring buffer) ===
// Layout: [data_ptr:8, head:8, tail:8, count:8, cap:8]

fn queue_new(cap: i64) (r: i64) {
    let q: i64 = 0
    mut q = __malloc(40)
    __mem_store(q + 0, __malloc(cap * 8))
    __mem_store(q + 8, 0)
    __mem_store(q + 16, 0)
    __mem_store(q + 24, 0)
    __mem_store(q + 32, cap)
    mut r = q
}

fn queue_enqueue(q: i64, val: i64) (r: i64) {
    let data: i64 = 0
    let tail: i64 = 0
    let count: i64 = 0
    let cap: i64 = 0
    mut data = __mem_load(q + 0)
    mut tail = __mem_load(q + 16)
    mut count = __mem_load(q + 24)
    mut cap = __mem_load(q + 32)
    if count < cap {
        __mem_store(data + tail * 8, val)
        mut tail = tail + 1
        if tail >= cap {
            mut tail = 0
        }
        __mem_store(q + 16, tail)
        __mem_store(q + 24, count + 1)
    }
    mut r = 0
}

fn queue_dequeue(q: i64) (r: i64) {
    let data: i64 = 0
    let head: i64 = 0
    let count: i64 = 0
    let cap: i64 = 0
    mut data = __mem_load(q + 0)
    mut head = __mem_load(q + 8)
    mut count = __mem_load(q + 24)
    mut cap = __mem_load(q + 32)
    if count == 0 {
        mut r = 0
    } else {
        mut r = __mem_load(data + head * 8)
        mut head = head + 1
        if head >= cap {
            mut head = 0
        }
        __mem_store(q + 8, head)
        __mem_store(q + 24, count - 1)
    }
}

fn queue_size(q: i64) (r: i64) {
    mut r = __mem_load(q + 24)
}

fn queue_is_empty(q: i64) (r: i64) {
    mut r = 0
    if __mem_load(q + 24) == 0 {
        mut r = 1
    }
}

// === HashMap (open addressing, linear probe) ===
// Layout: [keys_ptr:8, vals_ptr:8, used_ptr:8, cap:8, count:8]
// Keys/vals are i64 arrays. used is a byte array (0=empty, 1=used).

fn hash_i64(key: i64) (r: i64) {
    let h: i64 = 0
    mut h = key
    mut h = h * 2654435761
    mut r = h
}

fn hashmap_new(cap: i64) (r: i64) {
    let m: i64 = 0
    mut m = __malloc(40)
    __mem_store(m + 0, __malloc(cap * 8))
    __mem_store(m + 8, __malloc(cap * 8))
    __mem_store(m + 16, __malloc(cap))
    __mem_store(m + 24, cap)
    __mem_store(m + 32, 0)
    mut r = m
}

fn hashmap_insert(m: i64, key: i64, val: i64) (r: i64) {
    let keys: i64 = 0
    let vals: i64 = 0
    let used: i64 = 0
    let cap: i64 = 0
    let h: i64 = 0
    let i: i64 = 0
    let idx: i64 = 0
    mut keys = __mem_load(m + 0)
    mut vals = __mem_load(m + 8)
    mut used = __mem_load(m + 16)
    mut cap = __mem_load(m + 24)
    mut h = hash_i64(key)
    if h < 0 { mut h = 0 - h }
    mut idx = h % cap
    mut i = 0
    while i < cap {
        if __byte_load(used, idx) == 0 {
            __byte_store(used, idx, 1)
            __mem_store(keys + idx * 8, key)
            __mem_store(vals + idx * 8, val)
            __mem_store(m + 32, __mem_load(m + 32) + 1)
            mut r = 0
            mut i = cap
        } else {
            if __mem_load(keys + idx * 8) == key {
                __mem_store(vals + idx * 8, val)
                mut r = 0
                mut i = cap
            } else {
                mut idx = idx + 1
                if idx >= cap {
                    mut idx = 0
                }
                mut i = i + 1
            }
        }
    }
    mut r = 0
}

fn hashmap_get(m: i64, key: i64) (r: i64) {
    let keys: i64 = 0
    let vals: i64 = 0
    let used: i64 = 0
    let cap: i64 = 0
    let h: i64 = 0
    let i: i64 = 0
    let idx: i64 = 0
    mut keys = __mem_load(m + 0)
    mut vals = __mem_load(m + 8)
    mut used = __mem_load(m + 16)
    mut cap = __mem_load(m + 24)
    mut h = hash_i64(key)
    if h < 0 { mut h = 0 - h }
    mut idx = h % cap
    mut i = 0
    mut r = 0
    while i < cap {
        if __byte_load(used, idx) == 0 {
            mut i = cap
        } else {
            if __mem_load(keys + idx * 8) == key {
                mut r = __mem_load(vals + idx * 8)
                mut i = cap
            } else {
                mut idx = idx + 1
                if idx >= cap {
                    mut idx = 0
                }
                mut i = i + 1
            }
        }
    }
}

fn hashmap_contains(m: i64, key: i64) (r: i64) {
    let keys: i64 = 0
    let used: i64 = 0
    let cap: i64 = 0
    let h: i64 = 0
    let i: i64 = 0
    let idx: i64 = 0
    mut keys = __mem_load(m + 0)
    mut used = __mem_load(m + 16)
    mut cap = __mem_load(m + 24)
    mut h = hash_i64(key)
    if h < 0 { mut h = 0 - h }
    mut idx = h % cap
    mut i = 0
    mut r = 0
    while i < cap {
        if __byte_load(used, idx) == 0 {
            mut i = cap
        } else {
            if __mem_load(keys + idx * 8) == key {
                mut r = 1
                mut i = cap
            } else {
                mut idx = idx + 1
                if idx >= cap {
                    mut idx = 0
                }
                mut i = i + 1
            }
        }
    }
}

fn hashmap_size(m: i64) (r: i64) {
    mut r = __mem_load(m + 32)
}

fn hashmap_remove(m: i64, key: i64) (r: i64) {
    let keys: i64 = 0
    let used: i64 = 0
    let cap: i64 = 0
    let h: i64 = 0
    let i: i64 = 0
    let idx: i64 = 0
    let found: i64 = 0
    mut keys = __mem_load(m + 0)
    mut used = __mem_load(m + 16)
    mut cap = __mem_load(m + 24)
    mut h = hash_i64(key)
    if h < 0 { mut h = 0 - h }
    mut idx = h % cap
    mut i = 0
    while i < cap {
        if __byte_load(used, idx) == 0 {
            mut i = cap
        } else {
            if __mem_load(keys + idx * 8) == key {
                __byte_store(used, idx, 0)
                __mem_store(m + 32, __mem_load(m + 32) - 1)
                mut found = 1
                mut i = cap
            } else {
                mut idx = idx + 1
                if idx >= cap {
                    mut idx = 0
                }
                mut i = i + 1
            }
        }
    }
    mut r = found
}

// === Tuple utilities ===

fn tuple2(a: i64, b: i64) (r: i64) {
    let t: i64 = 0
    mut t = __malloc(16)
    __mem_store(t + 0, a)
    __mem_store(t + 8, b)
    mut r = t
}

fn tuple3(a: i64, b: i64, c: i64) (r: i64) {
    let t: i64 = 0
    mut t = __malloc(24)
    __mem_store(t + 0, a)
    __mem_store(t + 8, b)
    __mem_store(t + 16, c)
    mut r = t
}

fn tuple_get(t: i64, idx: i64) (r: i64) {
    mut r = __mem_load(t + idx * 8)
}

fn tuple_set(t: i64, idx: i64, val: i64) (r: i64) {
    __mem_store(t + idx * 8, val)
    mut r = 0
}

// === Extended String utilities ===

// str_len_null(s): length of null-terminated string (alias for strlen)
fn str_len_null(s: i64) (r: i64) {
    mut r = strlen(s)
}

// str_dup(src): duplicate string into new region memory
fn str_dup(src: i64) (r: i64) {
    let len: i64 = 0
    mut len = strlen(src)
    let dst: i64 = 0
    mut dst = __malloc(len + 1)
    mut r = memcpy(dst, src, len + 1)
}

// str_sub(dst, src, start, len): copy substring
fn str_sub(dst: i64, src: i64, start: i64, len: i64) (r: i64) {
    let i: i64 = 0
    while i < len {
        __byte_store(dst, i, __byte_load(src, start + i))
        mut i = i + 1
    }
    __byte_store(dst, len, 0)
    mut r = dst
}

// str_chr(s, c): find first occurrence of char c in s, returns index or -1
fn str_chr(s: i64, c: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0 - 1
    let ch: i64 = 0
    mut ch = __byte_load(s, 0)
    while ch != 0 {
        if ch == c {
            mut r = i
            let ch: i64 = 0
        } else {
            mut i = i + 1
            let ch: i64 = __byte_load(s, i)
        }
    }
}

// str_rchr(s, c): find last occurrence of char c, returns index or -1
fn str_rchr(s: i64, c: i64) (r: i64) {
    let i: i64 = 0
    let last: i64 = 0
    mut last = 0 - 1
    let ch: i64 = 0
    mut ch = __byte_load(s, 0)
    while ch != 0 {
        if ch == c {
            mut last = i
        }
        mut i = i + 1
        let ch: i64 = __byte_load(s, i)
    }
    mut r = last
}

// str_to_int(s): parse decimal integer from string
fn str_to_int(s: i64) (r: i64) {
    let result: i64 = 0
    let i: i64 = 0
    let neg: i64 = 0
    let c: i64 = 0
    mut c = __byte_load(s, 0)
    if c == 45 {
        mut neg = 1
        mut i = 1
        mut c = __byte_load(s, 1)
    }
    while c >= 48 {
        if c <= 57 {
            mut result = result * 10 + (c - 48)
            mut i = i + 1
            let c: i64 = __byte_load(s, i)
        } else {
            mut c = 0
        }
    }
    if neg == 1 {
        mut result = 0 - result
    }
    mut r = result
}

// str_split(dst_arr, src, delim): split string by delimiter char
// Returns number of segments. dst_arr is array of string pointers.
fn str_split(dst_arr: i64, src: i64, delim: i64) (r: i64) {
    let count: i64 = 0
    let start: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    mut c = __byte_load(src, 0)
    while c != 0 {
        if c == delim {
            let len: i64 = 0
            mut len = i - start
            let seg: i64 = 0
            mut seg = __malloc(len + 1)
            mut r = str_sub(seg, src, start, len)
            __mem_store(dst_arr + count * 8, seg)
            mut count = count + 1
            mut start = i + 1
        }
        mut i = i + 1
        let c: i64 = __byte_load(src, i)
    }
    let len2: i64 = 0
    mut len2 = i - start
    let seg2: i64 = 0
    mut seg2 = __malloc(len2 + 1)
    mut r = str_sub(seg2, src, start, len2)
    __mem_store(dst_arr + count * 8, seg2)
    mut count = count + 1
    mut r = count
}

// str_upper(s): convert string to uppercase in-place
fn str_upper(s: i64) (r: i64) {
    let i: i64 = 0
    let c: i64 = 0
    mut c = __byte_load(s, 0)
    while c != 0 {
        if c >= 97 {
            if c <= 122 {
                __byte_store(s, i, c - 32)
            }
        }
        mut i = i + 1
        let c: i64 = __byte_load(s, i)
    }
    mut r = s
}

// str_lower(s): convert string to lowercase in-place
fn str_lower(s: i64) (r: i64) {
    let i: i64 = 0
    let c: i64 = 0
    mut c = __byte_load(s, 0)
    while c != 0 {
        if c >= 65 {
            if c <= 90 {
                __byte_store(s, i, c + 32)
            }
        }
        mut i = i + 1
        let c: i64 = __byte_load(s, i)
    }
    mut r = s
}

// str_trim(s): trim leading and trailing whitespace in-place
fn str_trim(s: i64) (r: i64) {
    let start: i64 = 0
    let len: i64 = 0
    mut len = strlen(s)
    let c: i64 = 0
    mut c = __byte_load(s, start)
    while c == 32 {
        if c == 9 {
            mut c = 32
        }
        if c == 10 {
            mut c = 32
        }
        if c == 32 {
            mut start = start + 1
            let c: i64 = __byte_load(s, start)
        }
    }
    let end: i64 = 0
    mut end = len - 1
    if end >= start {
        let ec: i64 = 0
        mut ec = __byte_load(s, end)
        while end > start {
            if ec == 32 {
                mut end = end - 1
                let ec: i64 = __byte_load(s, end)
            } else {
                if ec == 10 {
                    mut end = end - 1
                    let ec: i64 = __byte_load(s, end)
                } else {
                    if ec == 9 {
                        mut end = end - 1
                        let ec: i64 = __byte_load(s, end)
                    } else {
                        mut end = 0 - 1
                    }
                }
            }
        }
    }
    let newlen: i64 = 0
    mut newlen = len - start
    if newlen > 0 {
        mut r = memcpy(s, s + start, newlen)
    }
    __byte_store(s, newlen, 0)
    mut r = s
}

// === Math utilities (extended) ===

fn floor_div(a: i64, b: i64) (r: i64) {
    let q: i64 = 0
    mut q = a / b
    let rem: i64 = 0
    mut rem = a % b
    if rem != 0 {
        if (a < 0) != (b < 0) {
            mut q = q - 1
        }
    }
    mut r = q
}

fn round_div(a: i64, b: i64) (r: i64) {
    let q: i64 = 0
    mut q = a / b
    let rem: i64 = 0
    let abs_rem: i64 = 0
    let abs_b: i64 = 0
    mut rem = a % b
    mut abs_rem = rem
    if rem < 0 { mut abs_rem = 0 - rem }
    mut abs_b = b
    if b < 0 { mut abs_b = 0 - b }
    let half: i64 = 0
    mut half = abs_b / 2
    if abs_rem >= half {
        if (a < 0) == (b < 0) {
            mut q = q + 1
        } else {
            mut q = q - 1
        }
    }
    mut r = q
}

fn i64_max() (r: i64) {
    mut r = 9223372036854775807
}

fn i64_min() (r: i64) {
    mut r = 0 - 9223372036854775808
}

fn swap(a: i64, b: i64) (r: i64) {
    // Returns packed (b << 32) | (a & 0xFFFFFFFF) for i32 pairs
    // Use arr_swap for array-based swap
    mut r = (b << 32) | (a & 4294967295)
}

fn constrain(val: i64, min_val: i64, max_val: i64) (r: i64) {
    mut r = val
    if val < min_val {
        mut r = min_val
    } else {
        if val > max_val {
            mut r = max_val
        }
    }
}

fn map_range(val: i64, in_min: i64, in_max: i64, out_min: i64, out_max: i64) (r: i64) {
    let in_range: i64 = 0
    let out_range: i64 = 0
    mut in_range = in_max - in_min
    mut out_range = out_max - out_min
    mut r = out_min + (val - in_min) * out_range / in_range
}

// === Bit utilities (extended) ===

fn bit_set(n: i64, pos: i64) (r: i64) {
    mut r = n | (1 << pos)
}

fn bit_clear(n: i64, pos: i64) (r: i64) {
    mut r = n & !(1 << pos)
}

fn bit_toggle(n: i64, pos: i64) (r: i64) {
    mut r = n ^ (1 << pos)
}

fn bit_get(n: i64, pos: i64) (r: i64) {
    mut r = (n >> pos) & 1
}

fn bit_count_set(n: i64) (r: i64) {
    // Alias for popcount
    mut r = popcount(n)
}

fn leading_zeros(n: i64) (r: i64) {
    let count: i64 = 0
    let v: i64 = 0
    mut v = n
    mut r = 64
    while v != 0 {
        mut r = r - 1
        mut v = v >> 1
    }
}

fn trailing_zeros(n: i64) (r: i64) {
    let count: i64 = 0
    let v: i64 = 0
    mut v = n
    mut r = 0
    if v == 0 {
        mut r = 64
    } else {
        while (v & 1) == 0 {
            mut r = r + 1
            mut v = v >> 1
        }
    }
}

// === Conversion utilities ===

fn bool_to_int(b: i64) (r: i64) {
    mut r = 0
    if b != 0 {
        mut r = 1
    }
}

fn int_to_bool(i: i64) (r: i64) {
    mut r = 0
    if i != 0 {
        mut r = 1
    }
}

fn ctoi(c: i64) (r: i64) {
    // Char to integer (digit)
    mut r = c - 48
}

fn itoc(i: i64) (r: i64) {
    // Integer to char (single digit)
    mut r = i + 48
}

fn is_digit(c: i64) (r: i64) {
    mut r = 0
    if c >= 48 {
        if c <= 57 {
            mut r = 1
        }
    }
}

fn is_alpha(c: i64) (r: i64) {
    mut r = 0
    if c >= 65 {
        if c <= 90 {
            mut r = 1
        }
    }
    if c >= 97 {
        if c <= 122 {
            mut r = 1
        }
    }
}

fn is_alnum(c: i64) (r: i64) {
    let d: i64 = 0
    mut d = is_digit(c)
    if d == 0 {
        mut d = is_alpha(c)
    }
    mut r = d
}

fn is_space(c: i64) (r: i64) {
    mut r = 0
    if c == 32 { mut r = 1 }
    if c == 9 { mut r = 1 }
    if c == 10 { mut r = 1 }
    if c == 13 { mut r = 1 }
}

// === Sorting algorithms ===

// insertion_sort(arr, n): sort array of n elements in-place (ascending)
fn insertion_sort(arr: i64, n: i64) (r: i64) {
    let i: i64 = 1
    while i < n {
        let key: i64 = 0
        mut key = __mem_load(arr + i * 8)
        let j: i64 = 0
        mut j = i - 1
        let moving: i64 = 0
        mut moving = 1
        while moving == 1 {
            mut moving = 0
            if j >= 0 {
                if __mem_load(arr + j * 8) > key {
                    __mem_store(arr + (j + 1) * 8, __mem_load(arr + j * 8))
                    mut j = j - 1
                    mut moving = 1
                }
            }
        }
        __mem_store(arr + (j + 1) * 8, key)
        mut i = i + 1
    }
    mut r = 0
}

// selection_sort(arr, n): sort array of n elements in-place (ascending)
fn selection_sort(arr: i64, n: i64) (r: i64) {
    let i: i64 = 0
    while i < n - 1 {
        let min_idx: i64 = 0
        mut min_idx = i
        let j: i64 = 0
        mut j = i + 1
        while j < n {
            if __mem_load(arr + j * 8) < __mem_load(arr + min_idx * 8) {
                mut min_idx = j
            }
            mut j = j + 1
        }
        let tmp: i64 = 0
        mut tmp = __mem_load(arr + i * 8)
        __mem_store(arr + i * 8, __mem_load(arr + min_idx * 8))
        __mem_store(arr + min_idx * 8, tmp)
        mut i = i + 1
    }
    mut r = 0
}

// quicksort_partition(arr, lo, hi): partition helper for quicksort
fn quicksort_partition(arr: i64, lo: i64, hi: i64) (r: i64) {
    let pivot: i64 = 0
    mut pivot = __mem_load(arr + hi * 8)
    let i: i64 = 0
    mut i = lo - 1
    let j: i64 = 0
    mut j = lo
    while j < hi {
        if __mem_load(arr + j * 8) <= pivot {
            mut i = i + 1
            let tmp: i64 = 0
            mut tmp = __mem_load(arr + i * 8)
            __mem_store(arr + i * 8, __mem_load(arr + j * 8))
            __mem_store(arr + j * 8, tmp)
        }
        mut j = j + 1
    }
    let tmp2: i64 = 0
    mut tmp2 = __mem_load(arr + (i + 1) * 8)
    __mem_store(arr + (i + 1) * 8, __mem_load(arr + hi * 8))
    __mem_store(arr + hi * 8, tmp2)
    mut r = i + 1
}

// quicksort_helper(arr, lo, hi): recursive quicksort
fn quicksort_helper(arr: i64, lo: i64, hi: i64) (r: i64) {
    if lo < hi {
        let p: i64 = 0
        mut p = quicksort_partition(arr, lo, hi)
        mut r = quicksort_helper(arr, lo, p - 1)
        mut r = quicksort_helper(arr, p + 1, hi)
    }
    mut r = 0
}

// quicksort(arr, n): sort array of n elements using quicksort
fn quicksort(arr: i64, n: i64) (r: i64) {
    if n > 1 {
        mut r = quicksort_helper(arr, 0, n - 1)
    }
    mut r = 0
}

// arr_sorted(arr, n): check if array is sorted (ascending)
fn arr_sorted(arr: i64, n: i64) (r: i64) {
    let i: i64 = 1
    mut r = 1
    while i < n {
        if __mem_load(arr + (i - 1) * 8) > __mem_load(arr + i * 8) {
            mut r = 0
        }
        mut i = i + 1
    }
}

// arr_sum_range(arr, start, end): sum elements from start to end-1
fn arr_sum_range(arr: i64, start: i64, end: i64) (r: i64) {
    let s: i64 = 0
    let i: i64 = 0
    mut i = start
    while i < end {
        mut s = s + __mem_load(arr + i * 8)
        mut i = i + 1
    }
    mut r = s
}

// arr_avg(arr, n): average of array elements
fn arr_avg(arr: i64, n: i64) (r: i64) {
    if n == 0 {
        mut r = 0
    } else {
        mut r = arr_sum(arr, n) / n
    }
}

// arr_median(arr, n): median of array (modifies array by sorting)
fn arr_median(arr: i64, n: i64) (r: i64) {
    mut r = quicksort(arr, n)
    if n == 0 {
        mut r = 0
    } else {
        if (n & 1) == 1 {
            mut r = __mem_load(arr + (n / 2) * 8)
        } else {
            let a: i64 = 0
            let b: i64 = 0
            mut a = __mem_load(arr + (n / 2 - 1) * 8)
            mut b = __mem_load(arr + (n / 2) * 8)
            mut r = (a + b) / 2
        }
    }
}

// === Length-prefixed strings (fat string: ptr + len) ===
// Layout: [ptr:8, len:8] — 16 bytes

// lstr_new(ptr): create a fat string from a null-terminated string
fn lstr_new(ptr: i64) (r: i64) {
    let s: i64 = 0
    mut s = __malloc(16)
    __mem_store(s + 0, ptr)
    __mem_store(s + 8, strlen(ptr))
    mut r = s
}

// lstr_from_parts(ptr, len): create a fat string from ptr and length
fn lstr_from_parts(ptr: i64, len: i64) (r: i64) {
    let s: i64 = 0
    mut s = __malloc(16)
    __mem_store(s + 0, ptr)
    __mem_store(s + 8, len)
    mut r = s
}

// lstr_ptr(s): get the data pointer
fn lstr_ptr(s: i64) (r: i64) {
    mut r = __mem_load(s + 0)
}

// lstr_len(s): get the string length
fn lstr_len(s: i64) (r: i64) {
    mut r = __mem_load(s + 8)
}

// lstr_get(s, i): get byte at index i
fn lstr_get(s: i64, i: i64) (r: i64) {
    let ptr: i64 = 0
    mut ptr = __mem_load(s + 0)
    mut r = __byte_load(ptr, i)
}

// lstr_set(s, i, c): set byte at index i
fn lstr_set(s: i64, i: i64, c: i64) (r: i64) {
    let ptr: i64 = 0
    mut ptr = __mem_load(s + 0)
    __byte_store(ptr, i, c)
    mut r = 0
}

// lstr_eq(a, b): compare two fat strings
fn lstr_eq(a: i64, b: i64) (r: i64) {
    let alen: i64 = 0
    let blen: i64 = 0
    mut alen = __mem_load(a + 8)
    mut blen = __mem_load(b + 8)
    if alen != blen {
        mut r = 0
    } else {
        let aptr: i64 = 0
        let bptr: i64 = 0
        mut aptr = __mem_load(a + 0)
        mut bptr = __mem_load(b + 0)
        mut r = 1
        let i: i64 = 0
        while i < alen {
            if __byte_load(aptr, i) != __byte_load(bptr, i) {
                mut r = 0
            }
            mut i = i + 1
        }
    }
}

// lstr_copy(src): copy a fat string
fn lstr_copy(src: i64) (r: i64) {
    let ptr: i64 = 0
    let len: i64 = 0
    mut ptr = __mem_load(src + 0)
    mut len = __mem_load(src + 8)
    let dst: i64 = 0
    mut dst = __malloc(len + 1)
    mut r = memcpy(dst, ptr, len)
    __byte_store(dst, len, 0)
    mut r = lstr_from_parts(dst, len)
}

// lstr_cat(a, b): concatenate two fat strings
fn lstr_cat(a: i64, b: i64) (r: i64) {
    let aptr: i64 = 0
    let bptr: i64 = 0
    let alen: i64 = 0
    let blen: i64 = 0
    mut aptr = __mem_load(a + 0)
    mut alen = __mem_load(a + 8)
    mut bptr = __mem_load(b + 0)
    mut blen = __mem_load(b + 8)
    let dst: i64 = 0
    mut dst = __malloc(alen + blen + 1)
    mut r = memcpy(dst, aptr, alen)
    mut r = memcpy(dst + alen, bptr, blen)
    __byte_store(dst, alen + blen, 0)
    mut r = lstr_from_parts(dst, alen + blen)
}

// lstr_sub(src, start, len): create a substring fat string
fn lstr_sub(src: i64, start: i64, len: i64) (r: i64) {
    let ptr: i64 = 0
    mut ptr = __mem_load(src + 0)
    let dst: i64 = 0
    mut dst = __malloc(len + 1)
    mut r = str_sub(dst, ptr, start, len)
    mut r = lstr_from_parts(dst, len)
}

// lstr_contains(haystack, needle): check if haystack contains needle
fn lstr_contains(haystack: i64, needle: i64) (r: i64) {
    let hptr: i64 = 0
    let hlen: i64 = 0
    let nptr: i64 = 0
    let nlen: i64 = 0
    mut hptr = __mem_load(haystack + 0)
    mut hlen = __mem_load(haystack + 8)
    mut nptr = __mem_load(needle + 0)
    mut nlen = __mem_load(needle + 8)
    if nlen > hlen {
        mut r = 0
    } else {
        let i: i64 = 0
        mut r = 0
        while i <= hlen - nlen {
            let is_match: i64 = 1
            let j: i64 = 0
            while j < nlen {
                if __byte_load(hptr, i + j) != __byte_load(nptr, j) {
                    mut is_match = 0
                }
                mut j = j + 1
            }
            if is_match == 1 {
                mut r = 1
            }
            mut i = i + 1
        }
    }
}

// === JSON parser (minimal) ===
// Parses JSON values into a tagged union:
// Tag 0=null, 1=bool, 2=int, 3=string(ptr), 4=array(ptr), 5=object(ptr)

fn json_parse(s: i64, pos: i64) (r: i64) {
    let p: i64 = 0
    mut p = pos
    mut r = json_skip_ws(s, p)
    mut p = r
    let c: i64 = 0
    mut c = __byte_load(s, p)
    if c == 123 {
        mut r = json_parse_object(s, p)
    } else {
        if c == 91 {
            mut r = json_parse_array(s, p)
        } else {
            if c == 34 {
                mut r = json_parse_string(s, p)
            } else {
                if c == 116 {
                    mut r = json_parse_true(s, p)
                } else {
                    if c == 102 {
                        mut r = json_parse_false(s, p)
                    } else {
                        if c == 110 {
                            mut r = json_parse_null(s, p)
                        } else {
                            mut r = json_parse_number(s, p)
                        }
                    }
                }
            }
        }
    }
}

fn json_skip_ws(s: i64, pos: i64) (r: i64) {
    let p: i64 = 0
    mut p = pos
    let c: i64 = 0
    mut c = __byte_load(s, p)
    while c == 32 {
        mut p = p + 1
        let c: i64 = __byte_load(s, p)
    }
    mut r = p
}

fn json_parse_null(s: i64, pos: i64) (r: i64) {
    // Returns packed (tag=0, new_pos)
    mut r = (pos + 4) << 8
}

fn json_parse_true(s: i64, pos: i64) (r: i64) {
    // Returns packed (tag=1, val=1, new_pos)
    mut r = ((pos + 4) << 16) | (1 << 8) | 1
}

fn json_parse_false(s: i64, pos: i64) (r: i64) {
    // Returns packed (tag=1, val=0, new_pos)
    mut r = ((pos + 5) << 16) | (0 << 8) | 1
}

fn json_parse_number(s: i64, pos: i64) (r: i64) {
    let p: i64 = 0
    let val: i64 = 0
    let neg: i64 = 0
    mut p = pos
    mut c = __byte_load(s, p)
    if c == 45 {
        mut neg = 1
        mut p = p + 1
        let c: i64 = __byte_load(s, p)
    }
    while c >= 48 {
        if c <= 57 {
            mut val = val * 10 + (c - 48)
            mut p = p + 1
            let c: i64 = __byte_load(s, p)
        } else {
            mut c = 0
        }
    }
    if neg == 1 {
        mut val = 0 - val
    }
    // Returns packed (tag=2, val, new_pos) - simplified
    mut r = val
}

fn json_parse_string(s: i64, pos: i64) (r: i64) {
    let p: i64 = 0
    mut p = pos + 1
    let start: i64 = 0
    mut start = p
    let c: i64 = 0
    mut c = __byte_load(s, p)
    while c != 34 {
        if c == 0 {
            mut c = 34
        } else {
            mut p = p + 1
            let c: i64 = __byte_load(s, p)
        }
    }
    let len: i64 = 0
    mut len = p - start
    let dst: i64 = 0
    mut dst = __malloc(len + 1)
    let i: i64 = 0
    while i < len {
        __byte_store(dst, i, __byte_load(s, start + i))
        mut i = i + 1
    }
    __byte_store(dst, len, 0)
    mut r = dst
}

fn json_parse_array(s: i64, pos: i64) (r: i64) {
    // Simplified: returns position after ]
    let p: i64 = 0
    mut p = pos + 1
    mut r = json_skip_ws(s, p)
    mut p = r
    let c: i64 = 0
    mut c = __byte_load(s, p)
    if c == 93 {
        mut r = p + 1
    } else {
        let done: i64 = 0
        while done == 0 {
            mut r = json_parse(s, p)
            mut p = r
            let c2: i64 = 0
            mut c2 = __byte_load(s, p)
            if c2 == 44 {
                mut p = p + 1
                mut r = json_skip_ws(s, p)
                mut p = r
            } else {
                if c2 == 93 {
                    mut p = p + 1
                    mut done = 1
                } else {
                    mut done = 1
                }
            }
        }
        mut r = p
    }
}

fn json_parse_object(s: i64, pos: i64) (r: i64) {
    // Simplified: returns position after }
    let p: i64 = 0
    mut p = pos + 1
    mut r = json_skip_ws(s, p)
    mut p = r
    let c: i64 = 0
    mut c = __byte_load(s, p)
    if c == 125 {
        mut r = p + 1
    } else {
        let done: i64 = 0
        while done == 0 {
            mut r = json_parse_string(s, p)
            mut p = r
            mut r = json_skip_ws(s, p)
            mut p = r
            let c2: i64 = 0
            mut c2 = __byte_load(s, p)
            if c2 == 58 {
                mut p = p + 1
                mut r = json_parse(s, p)
                mut p = r
                let c3: i64 = 0
                mut c3 = __byte_load(s, p)
                if c3 == 44 {
                    mut p = p + 1
                    mut r = json_skip_ws(s, p)
                    mut p = r
                } else {
                    if c3 == 125 {
                        mut p = p + 1
                        mut done = 1
                    } else {
                        mut done = 1
                    }
                }
            } else {
                mut done = 1
            }
        }
        mut r = p
    }
}

// === LSP Server stub (basic) ===
// Implements JSON-RPC 2.0 message reading/writing over stdio

// lsp_read_message(): read one JSON-RPC message from stdin
// Returns pointer to JSON content, or 0 on EOF
fn lsp_read_message() (r: i64) {
    let buf: i64 = 0
    let pos: i64 = 0
    let content_len: i64 = 0
    mut buf = __malloc(65536)
    // Read Content-Length header
    let line: i64 = 0
    mut line = __malloc(256)
    let done: i64 = 0
    while done == 0 {
        let i: i64 = 0
        let c: i64 = 0
        mut c = __os_read(0, line + i, 1)
        while c > 0 {
            let ch: i64 = 0
            mut ch = __byte_load(line, i)
            if ch == 10 {
                mut c = 0
            } else {
                mut i = i + 1
                mut c = __os_read(0, line + i, 1)
            }
        }
        // Check for Content-Length
        if __byte_load(line, 0) == 67 {
            if __byte_load(line, 1) == 111 {
                if __byte_load(line, 2) == 110 {
                    // "Content-Length: NNNN"
                    let nstart: i64 = 0
                    mut nstart = 16
                    let val: i64 = 0
                    let nc: i64 = 0
                    mut nc = __byte_load(line, nstart)
                    while nc >= 48 {
                        if nc <= 57 {
                            mut val = val * 10 + (nc - 48)
                            mut nstart = nstart + 1
                            let nc: i64 = __byte_load(line, nstart)
                        } else {
                            mut nc = 0
                        }
                    }
                    mut content_len = val
                }
            }
        }
        // Empty line = end of headers
        if i == 0 {
            mut done = 1
        }
        if i == 1 {
            if __byte_load(line, 0) == 13 {
                mut done = 1
            }
        }
    }
    // Read content
    if content_len > 0 {
        if content_len < 65536 {
            let nread: i64 = 0
            mut nread = __os_read(0, buf, content_len)
            __byte_store(buf, content_len, 0)
            mut r = buf
        }
    }
}

// lsp_write_message(json): write a JSON-RPC response to stdout
fn lsp_write_message(json: i64) (r: i64) {
    let len: i64 = 0
    mut len = strlen(json)
    let header: i64 = 0
    mut header = __malloc(64)
    // "Content-Length: NNNN\r\n\r\n"
    __byte_store(header, 0, 67)
    __byte_store(header, 1, 111)
    __byte_store(header, 2, 110)
    __byte_store(header, 3, 116)
    __byte_store(header, 4, 101)
    __byte_store(header, 5, 110)
    __byte_store(header, 6, 116)
    __byte_store(header, 7, 45)
    __byte_store(header, 8, 76)
    __byte_store(header, 9, 101)
    __byte_store(header, 10, 110)
    __byte_store(header, 11, 103)
    __byte_store(header, 12, 116)
    __byte_store(header, 13, 104)
    __byte_store(header, 14, 58)
    __byte_store(header, 15, 32)
    let hpos: i64 = 0
    mut hpos = 16
    let tmp: i64 = 0
    mut tmp = len
    let digits: i64 = 0
    mut digits = 0
    if tmp == 0 {
        __byte_store(header, hpos, 48)
        mut hpos = hpos + 1
    } else {
        while tmp > 0 {
            mut digits = digits + 1
            mut tmp = tmp / 10
        }
        let hpos2: i64 = 0
        mut hpos2 = hpos + digits - 1
        mut tmp = len
        while tmp > 0 {
            __byte_store(header, hpos2, 48 + (tmp % 10))
            mut hpos2 = hpos2 - 1
            mut tmp = tmp / 10
        }
        mut hpos = hpos + digits
    }
    __byte_store(header, hpos, 13)
    mut hpos = hpos + 1
    __byte_store(header, hpos, 10)
    mut hpos = hpos + 1
    __byte_store(header, hpos, 13)
    mut hpos = hpos + 1
    __byte_store(header, hpos, 10)
    mut hpos = hpos + 1
    mut r = __os_write(1, header, hpos)
    mut r = __os_write(1, json, len)
    mut r = 0
}

// lsp_initialize_response(id): create JSON-RPC initialize response
fn lsp_initialize_response(id: i64) (r: i64) {
    let resp: i64 = 0
    mut resp = __malloc(1024)
    // Simplified JSON response
    __byte_store(resp, 0, 123)  // {
    // "jsonrpc":"2.0","id":ID,"result":{"capabilities":{"textDocumentSync":1}}}
    mut r = resp
}

// lsp_main(): main LSP server loop
fn lsp_main() (r: i64) {
    let running: i64 = 0
    mut running = 1
    while running == 1 {
        let msg: i64 = 0
        mut msg = lsp_read_message()
        if msg == 0 {
            mut running = 0
        } else {
            // Parse and handle message
            // For now, just respond to initialize
            let resp: i64 = 0
            mut resp = lsp_initialize_response(1)
            if resp > 0 {
                mut r = lsp_write_message(resp)
            }
        }
    }
    mut r = 0
}

// === Package Manager stub (alpm) ===

// alpm_init(): create a basic alang.toml manifest
fn alpm_init() (r: i64) {
    let manifest: i64 = 0
    mut manifest = __malloc(256)
    // Write basic alang.toml content
    __byte_store(manifest, 0, 91)   // [
    __byte_store(manifest, 1, 112)  // p
    __byte_store(manifest, 2, 97)   // a
    __byte_store(manifest, 3, 99)   // c
    __byte_store(manifest, 4, 107)  // k
    __byte_store(manifest, 5, 97)   // a
    __byte_store(manifest, 6, 103)  // g
    __byte_store(manifest, 7, 101)  // e
    __byte_store(manifest, 8, 93)   // ]
    __byte_store(manifest, 9, 10)   // \n
    __byte_store(manifest, 10, 0)
    let fd: i64 = 0
    let name: i64 = 0
    mut name = __malloc(16)
    __byte_store(name, 0, 97)   // a
    __byte_store(name, 1, 108)  // l
    __byte_store(name, 2, 97)   // a
    __byte_store(name, 3, 110)  // n
    __byte_store(name, 4, 103)  // g
    __byte_store(name, 5, 46)   // .
    __byte_store(name, 6, 116)  // t
    __byte_store(name, 7, 111)  // o
    __byte_store(name, 8, 109)  // m
    __byte_store(name, 9, 108)  // l
    __byte_store(name, 10, 0)
    mut fd = file_open(name, 1)
    if fd >= 0 {
        mut r = file_write(fd, manifest, 10)
        mut r = file_close(fd)
        println("alpm: created alang.toml")
    }
    mut r = 0
}

// alpm_add(dep_name): add a dependency to manifest
fn alpm_add(dep_name: i64) (r: i64) {
    // Read existing alang.toml, append dependency
    let name: i64 = 0
    mut name = __malloc(16)
    __byte_store(name, 0, 97)
    __byte_store(name, 1, 108)
    __byte_store(name, 2, 97)
    __byte_store(name, 3, 110)
    __byte_store(name, 4, 103)
    __byte_store(name, 5, 46)
    __byte_store(name, 6, 116)
    __byte_store(name, 7, 111)
    __byte_store(name, 8, 109)
    __byte_store(name, 9, 108)
    __byte_store(name, 10, 0)
    let fd: i64 = 0
    mut fd = file_open(name, 2)
    if fd >= 0 {
        mut r = file_lseek(fd, 0, 2)
        // Write dependency line
        mut r = file_write(fd, dep_name, strlen(dep_name))
        mut r = file_close(fd)
        println("alpm: added dependency")
    }
    mut r = 0
}

// alpm_build(): compile all .al files in the package
fn alpm_build() (r: i64) {
    // Find and compile main.al
    let main_name: i64 = 0
    mut main_name = __malloc(16)
    __byte_store(main_name, 0, 109)  // m
    __byte_store(main_name, 1, 97)   // a
    __byte_store(main_name, 2, 105)  // i
    __byte_store(main_name, 3, 110)  // n
    __byte_store(main_name, 4, 46)   // .
    __byte_store(main_name, 5, 97)   // a
    __byte_store(main_name, 6, 108)  // l
    __byte_store(main_name, 7, 0)
    let fd: i64 = 0
    mut fd = file_open(main_name, 0)
    if fd >= 0 {
        mut r = file_close(fd)
        println("alpm: building main.al")
        // Would invoke compiler here
    } else {
        println("alpm: main.al not found")
    }
    mut r = 0
}

// alpm_test(): run test suite
fn alpm_test() (r: i64) {
    println("alpm: running tests")
    // Would invoke test runner here
    mut r = 0
}

// === Time and Date utilities ===
//
// The time and the process functions below have no system call by name
// yet: they use __syscall with the numbers of macOS and work there only.

// time_now(): get current time in seconds (Unix epoch)
fn time_now() (r: i64) {
    let ts = __malloc(16)
    mut r = __syscall(116, ts, 0)
    mut r = __mem_load(ts + 0)
}

// time_nano(): get current time in nanoseconds
fn time_nano() (r: i64) {
    let ts = __malloc(16)
    mut r = __syscall(116, ts, 0)
    let sec = __mem_load(ts + 0)
    let nsec = __mem_load(ts + 8)
    mut r = sec * 1000000000 + nsec
}

// sleep_ms(ms): sleep for milliseconds
fn sleep_ms(ms: i64) (r: i64) {
    let ts = __malloc(16)
    let sec = ms / 1000
    let nsec = (ms % 1000) * 1000000
    __mem_store(ts + 0, sec)
    __mem_store(ts + 8, nsec)
    mut r = __syscall(204, ts, 0)
}

// === Process utilities ===

// proc_exit(code): exit process immediately
fn proc_exit(code: i64) (r: i64) {
    mut r = __os_exit(code)
}

// proc_getpid(): get current process ID
fn proc_getpid() (r: i64) {
    mut r = __syscall(20)
}

// proc_getppid(): get parent process ID
fn proc_getppid() (r: i64) {
    mut r = __syscall(39)
}

// proc_fork(): fork the process
fn proc_fork() (r: i64) {
    mut r = __syscall(2)
}

// proc_wait(pid): wait for child process
fn proc_wait(pid: i64) (r: i64) {
    let status = __malloc(4)
    mut r = __syscall(7, pid, status, 0)
}

// proc_exec(path, argv): execute a program
fn proc_exec(path: i64, argv: i64) (r: i64) {
    mut r = __syscall(59, path, argv, 0)
}

// === Environment utilities ===

// env_get(name): get environment variable (via getenv syscall)
fn env_get(name: i64) (r: i64) {
    // macOS: __syscall for getenv is not direct; use sysctl or read /proc
    // Simplified: return 0 (not supported via syscall)
    mut r = 0
}

// === Random number generation ===

// random_seed: global seed for LCG
let g_random_seed: i64 = 12345

// random_next(): linear congruential generator (LCG)
fn random_next() (r: i64) {
    mut g_random_seed = g_random_seed * 6364136223846793005 + 1442695040888963407
    mut r = g_random_seed
}

// random_range(min, max): random integer in [min, max)
fn random_range(min_val: i64, max_val: i64) (r: i64) {
    let val = random_next()
    let range = max_val - min_val
    if range <= 0 {
        mut r = min_val
    } else {
        let v = val % range
        if v < 0 {
            mut r = min_val + (0 - v)
        } else {
            mut r = min_val + v
        }
    }
}

// random_seed(seed): set the random seed
fn random_seed(seed: i64) (r: i64) {
    mut g_random_seed = seed
    mut r = 0
}

// === String formatting ===

// sprintf_int(buf, n): format integer as string, returns length
fn sprintf_int(buf: i64, n: i64) (r: i64) {
    mut r = itoa(n, buf)
}

// sprintf_str(buf, s): copy string to buffer, returns length
fn sprintf_str(buf: i64, s: i64) (r: i64) {
    mut r = str_cpy(buf, s)
    mut r = strlen(buf)
}

// println_str_int(s, n): print string followed by integer and newline
fn println_str_int(s: i64, n: i64) (r: i64) {
    let buf = __malloc(256)
    mut r = str_cpy(buf, s)
    let slen = strlen(buf)
    let nbuf = __malloc(32)
    let nlen = itoa(n, nbuf)
    mut r = memcpy(buf + slen, nbuf, nlen)
    __byte_store(buf, slen + nlen, 10)
    mut r = __os_write(1, buf, slen + nlen + 1)
    mut r = 0
}

// println_int_str(n, s): print integer followed by string and newline
fn println_int_str(n: i64, s: i64) (r: i64) {
    let buf = __malloc(256)
    let nlen = itoa(n, buf)
    let slen = strlen(s)
    mut r = memcpy(buf + nlen, s, slen)
    __byte_store(buf, nlen + slen, 10)
    mut r = __os_write(1, buf, nlen + slen + 1)
    mut r = 0
}

// println_str_str(s1, s2): print two strings followed by newline
fn println_str_str(s1: i64, s2: i64) (r: i64) {
    let buf = __malloc(512)
    let len1 = strlen(s1)
    let len2 = strlen(s2)
    mut r = memcpy(buf, s1, len1)
    mut r = memcpy(buf + len1, s2, len2)
    __byte_store(buf, len1 + len2, 10)
    mut r = __os_write(1, buf, len1 + len2 + 1)
    mut r = 0
}

// === Buffer utilities ===

// buf_write_u8(buf, offset, val): write u8 to buffer at offset
fn buf_write_u8(buf: i64, offset: i64, val: i64) (r: i64) {
    __byte_store(buf, offset, val & 255)
    mut r = offset + 1
}

// buf_write_u16_le(buf, offset, val): write u16 little-endian
fn buf_write_u16_le(buf: i64, offset: i64, val: i64) (r: i64) {
    __byte_store(buf, offset, val & 255)
    __byte_store(buf, offset + 1, (val >> 8) & 255)
    mut r = offset + 2
}

// buf_write_u32_le(buf, offset, val): write u32 little-endian
fn buf_write_u32_le(buf: i64, offset: i64, val: i64) (r: i64) {
    __byte_store(buf, offset, val & 255)
    __byte_store(buf, offset + 1, (val >> 8) & 255)
    __byte_store(buf, offset + 2, (val >> 16) & 255)
    __byte_store(buf, offset + 3, (val >> 24) & 255)
    mut r = offset + 4
}

// buf_write_u64_le(buf, offset, val): write u64 little-endian
fn buf_write_u64_le(buf: i64, offset: i64, val: i64) (r: i64) {
    __byte_store(buf, offset, val & 255)
    __byte_store(buf, offset + 1, (val >> 8) & 255)
    __byte_store(buf, offset + 2, (val >> 16) & 255)
    __byte_store(buf, offset + 3, (val >> 24) & 255)
    __byte_store(buf, offset + 4, (val >> 32) & 255)
    __byte_store(buf, offset + 5, (val >> 40) & 255)
    __byte_store(buf, offset + 6, (val >> 48) & 255)
    __byte_store(buf, offset + 7, (val >> 56) & 255)
    mut r = offset + 8
}

// buf_read_u8(buf, offset): read u8 from buffer
fn buf_read_u8(buf: i64, offset: i64) (r: i64) {
    mut r = __byte_load(buf, offset)
}

// buf_read_u16_le(buf, offset): read u16 little-endian
fn buf_read_u16_le(buf: i64, offset: i64) (r: i64) {
    mut r = __byte_load(buf, offset)
    mut r = r | (__byte_load(buf, offset + 1) << 8)
}

// buf_read_u32_le(buf, offset): read u32 little-endian
fn buf_read_u32_le(buf: i64, offset: i64) (r: i64) {
    mut r = __byte_load(buf, offset)
    mut r = r | (__byte_load(buf, offset + 1) << 8)
    mut r = r | (__byte_load(buf, offset + 2) << 16)
    mut r = r | (__byte_load(buf, offset + 3) << 24)
}

// buf_read_u64_le(buf, offset): read u64 little-endian
fn buf_read_u64_le(buf: i64, offset: i64) (r: i64) {
    mut r = __byte_load(buf, offset)
    mut r = r | (__byte_load(buf, offset + 1) << 8)
    mut r = r | (__byte_load(buf, offset + 2) << 16)
    mut r = r | (__byte_load(buf, offset + 3) << 24)
    mut r = r | (__byte_load(buf, offset + 4) << 32)
    mut r = r | (__byte_load(buf, offset + 5) << 40)
    mut r = r | (__byte_load(buf, offset + 6) << 48)
    mut r = r | (__byte_load(buf, offset + 7) << 56)
}

// === CRC32 checksum ===

// crc32_table: pre-computed lookup table (generated at runtime)
fn crc32_init_table() (r: i64) {
    let table = __malloc(2048)
    let i = 0
    while i < 256 {
        let crc = i
        let j = 0
        while j < 8 {
            if (crc & 1) == 1 {
                mut crc = (crc >> 1) ^ 3988292384
            } else {
                mut crc = crc >> 1
            }
            mut j = j + 1
        }
        __mem_store(table + i * 8, crc)
        mut i = i + 1
    }
    mut r = table
}

// crc32(data, len): compute CRC32 of data
fn crc32(data: i64, len: i64) (r: i64) {
    let table = crc32_init_table()
    let crc = 4294967295
    let i = 0
    while i < len {
        let byte = __byte_load(data, i)
        let idx = (crc ^ byte) & 255
        let entry = __mem_load(table + idx * 8)
        mut crc = (crc >> 8) ^ entry
        mut i = i + 1
    }
    mut r = crc ^ 4294967295
}

// === Base64 encoding (minimal) ===

// base64_encode_char(val): encode a 6-bit value to base64 char
fn base64_encode_char(val: i64) (r: i64) {
    if val < 26 {
        mut r = val + 65
    } else {
        if val < 52 {
            mut r = val + 71
        } else {
            if val < 62 {
                mut r = val - 4
            } else {
                if val == 62 {
                    mut r = 43
                } else {
                    mut r = 47
                }
            }
        }
    }
}

// base64_encode(data, len, out): encode data as base64
fn base64_encode(data: i64, len: i64, out: i64) (r: i64) {
    let opos = 0
    let i = 0
    while i < len {
        let b0 = __byte_load(data, i)
        let b1 = 0
        let b2 = 0
        if i + 1 < len {
            mut b1 = __byte_load(data, i + 1)
        }
        if i + 2 < len {
            mut b2 = __byte_load(data, i + 2)
        }
        let triple = (b0 << 16) | (b1 << 8) | b2
        __byte_store(out, opos, base64_encode_char((triple >> 18) & 63))
        __byte_store(out, opos + 1, base64_encode_char((triple >> 12) & 63))
        if i + 1 < len {
            __byte_store(out, opos + 2, base64_encode_char((triple >> 6) & 63))
        } else {
            __byte_store(out, opos + 2, 61)
        }
        if i + 2 < len {
            __byte_store(out, opos + 3, base64_encode_char(triple & 63))
        } else {
            __byte_store(out, opos + 3, 61)
        }
        mut opos = opos + 4
        mut i = i + 3
    }
    __byte_store(out, opos, 0)
    mut r = opos
}

// === Hex encoding ===

// hex_encode_byte(val): encode a byte as two hex chars
fn hex_encode_byte(val: i64, out: i64) (r: i64) {
    let hi = (val >> 4) & 15
    let lo = val & 15
    if hi < 10 {
        __byte_store(out, 0, hi + 48)
    } else {
        __byte_store(out, 0, hi + 87)
    }
    if lo < 10 {
        __byte_store(out, 1, lo + 48)
    } else {
        __byte_store(out, 1, lo + 87)
    }
    mut r = 0
}

// hex_encode(data, len, out): encode data as hex string
fn hex_encode(data: i64, len: i64, out: i64) (r: i64) {
    let i = 0
    while i < len {
        mut r = hex_encode_byte(__byte_load(data, i), out + i * 2)
        mut i = i + 1
    }
    __byte_store(out, len * 2, 0)
    mut r = len * 2
}

// hex_decode_char(c): decode a hex char to its value
fn hex_decode_char(c: i64) (r: i64) {
    if c >= 48 {
        if c <= 57 {
            mut r = c - 48
        }
    }
    if c >= 97 {
        if c <= 102 {
            mut r = c - 87
        }
    }
    if c >= 65 {
        if c <= 70 {
            mut r = c - 55
        }
    }
    mut r = 0
}

// hex_decode(hex, out, len): decode hex string to bytes
fn hex_decode(hex: i64, out: i64, len: i64) (r: i64) {
    let i = 0
    while i < len {
        let hi = hex_decode_char(__byte_load(hex, i * 2))
        let lo = hex_decode_char(__byte_load(hex, i * 2 + 1))
        __byte_store(out, i, (hi << 4) | lo)
        mut i = i + 1
    }
    mut r = len
}

// === String-keyed HashMap ===
// Uses string hashing for keys, stores i64 values
// Layout: [keys_ptr:8, vals_ptr:8, used_ptr:8, cap:8, count:8]

fn strhashmap_new(cap: i64) (r: i64) {
    let m: i64 = 0
    mut m = __malloc(40)
    __mem_store(m + 0, __malloc(cap * 8))
    __mem_store(m + 8, __malloc(cap * 8))
    __mem_store(m + 16, __malloc(cap))
    __mem_store(m + 24, cap)
    __mem_store(m + 32, 0)
    mut r = m
}

fn strhashmap_insert(m: i64, key: i64, val: i64) (r: i64) {
    let keys: i64 = 0
    let vals: i64 = 0
    let used: i64 = 0
    let cap: i64 = 0
    let h: i64 = 0
    let i: i64 = 0
    let idx: i64 = 0
    mut keys = __mem_load(m + 0)
    mut vals = __mem_load(m + 8)
    mut used = __mem_load(m + 16)
    mut cap = __mem_load(m + 24)
    mut h = str_hash(key)
    if h < 0 { mut h = 0 - h }
    mut idx = h % cap
    mut i = 0
    while i < cap {
        if __byte_load(used, idx) == 0 {
            __byte_store(used, idx, 1)
            __mem_store(keys + idx * 8, key)
            __mem_store(vals + idx * 8, val)
            __mem_store(m + 32, __mem_load(m + 32) + 1)
            mut i = cap
        } else {
            if str_eq(__mem_load(keys + idx * 8), key) == 1 {
                __mem_store(vals + idx * 8, val)
                mut i = cap
            } else {
                mut idx = idx + 1
                if idx >= cap { mut idx = 0 }
                mut i = i + 1
            }
        }
    }
    mut r = 0
}

fn strhashmap_get(m: i64, key: i64) (r: i64) {
    let keys: i64 = 0
    let vals: i64 = 0
    let used: i64 = 0
    let cap: i64 = 0
    let h: i64 = 0
    let i: i64 = 0
    let idx: i64 = 0
    mut keys = __mem_load(m + 0)
    mut vals = __mem_load(m + 8)
    mut used = __mem_load(m + 16)
    mut cap = __mem_load(m + 24)
    mut h = str_hash(key)
    if h < 0 { mut h = 0 - h }
    mut idx = h % cap
    mut i = 0
    mut r = 0
    while i < cap {
        if __byte_load(used, idx) == 0 {
            mut i = cap
        } else {
            if str_eq(__mem_load(keys + idx * 8), key) == 1 {
                mut r = __mem_load(vals + idx * 8)
                mut i = cap
            } else {
                mut idx = idx + 1
                if idx >= cap { mut idx = 0 }
                mut i = i + 1
            }
        }
    }
}

fn strhashmap_contains(m: i64, key: i64) (r: i64) {
    let keys: i64 = 0
    let used: i64 = 0
    let cap: i64 = 0
    let h: i64 = 0
    let i: i64 = 0
    let idx: i64 = 0
    mut keys = __mem_load(m + 0)
    mut used = __mem_load(m + 16)
    mut cap = __mem_load(m + 24)
    mut h = str_hash(key)
    if h < 0 { mut h = 0 - h }
    mut idx = h % cap
    mut i = 0
    mut r = 0
    while i < cap {
        if __byte_load(used, idx) == 0 {
            mut i = cap
        } else {
            if str_eq(__mem_load(keys + idx * 8), key) == 1 {
                mut r = 1
                mut i = cap
            } else {
                mut idx = idx + 1
                if idx >= cap { mut idx = 0 }
                mut i = i + 1
            }
        }
    }
}

fn strhashmap_size(m: i64) (r: i64) {
    mut r = __mem_load(m + 32)
}

// === Logger ===

let g_log_level: i64 = 2  // 0=ERROR, 1=WARN, 2=INFO, 3=DEBUG

fn log_set_level(level: i64) (r: i64) {
    mut g_log_level = level
    mut r = 0
}

fn log_error(msg: i64) (r: i64) {
    let buf = __malloc(1024)
    __byte_store(buf, 0, 91)   // [
    __byte_store(buf, 1, 69)   // E
    __byte_store(buf, 2, 82)   // R
    __byte_store(buf, 3, 82)   // R
    __byte_store(buf, 4, 93)   // ]
    __byte_store(buf, 5, 32)   // space
    let mlen = strlen(msg)
    mut r = memcpy(buf + 6, msg, mlen)
    __byte_store(buf, 6 + mlen, 10)
    mut r = __os_write(2, buf, 7 + mlen)
    mut r = 0
}

fn log_info(msg: i64) (r: i64) {
    if g_log_level >= 2 {
        let buf = __malloc(1024)
        __byte_store(buf, 0, 91)
        __byte_store(buf, 1, 73)
        __byte_store(buf, 2, 78)
        __byte_store(buf, 3, 70)
        __byte_store(buf, 4, 79)
        __byte_store(buf, 5, 93)
        __byte_store(buf, 6, 32)
        let mlen = strlen(msg)
        mut r = memcpy(buf + 7, msg, mlen)
        __byte_store(buf, 7 + mlen, 10)
        mut r = __os_write(2, buf, 8 + mlen)
    }
    mut r = 0
}

fn log_debug(msg: i64) (r: i64) {
    if g_log_level >= 3 {
        let buf = __malloc(1024)
        __byte_store(buf, 0, 91)
        __byte_store(buf, 1, 68)
        __byte_store(buf, 2, 66)
        __byte_store(buf, 3, 71)
        __byte_store(buf, 4, 93)
        __byte_store(buf, 5, 32)
        let mlen = strlen(msg)
        mut r = memcpy(buf + 6, msg, mlen)
        __byte_store(buf, 6 + mlen, 10)
        mut r = __os_write(2, buf, 7 + mlen)
    }
    mut r = 0
}

// === HTTP utilities ===

// http_status_line(code, buf): write HTTP status line to buf
fn http_status_line(code: i64, buf: i64) (r: i64) {
    // "HTTP/1.1 XXX Reason\r\n"
    __byte_store(buf, 0, 72)   // H
    __byte_store(buf, 1, 84)   // T
    __byte_store(buf, 2, 84)   // T
    __byte_store(buf, 3, 80)   // P
    __byte_store(buf, 4, 47)   // /
    __byte_store(buf, 5, 49)   // 1
    __byte_store(buf, 6, 46)   // .
    __byte_store(buf, 7, 49)   // 1
    __byte_store(buf, 8, 32)   // space
    // Write 3-digit status code
    __byte_store(buf, 9, 48 + (code / 100) % 10)
    __byte_store(buf, 10, 48 + (code / 10) % 10)
    __byte_store(buf, 11, 48 + code % 10)
    __byte_store(buf, 12, 32)   // space
    // Write reason phrase (simplified)
    let rpos = 13
    if code == 200 {
        __byte_store(buf, rpos, 79)
        __byte_store(buf, rpos + 1, 75)
        mut rpos = rpos + 2
    } else {
        if code == 404 {
            __byte_store(buf, rpos, 78)
            __byte_store(buf, rpos + 1, 70)
            mut rpos = rpos + 2
        } else {
            __byte_store(buf, rpos, 69)
            mut rpos = rpos + 1
        }
    }
    __byte_store(buf, rpos, 13)
    __byte_store(buf, rpos + 1, 10)
    mut r = rpos + 2
}

// http_header(name, value, buf): write "name: value\r\n" to buf
fn http_header(name: i64, value: i64, buf: i64) (r: i64) {
    let nlen = strlen(name)
    let vlen = strlen(value)
    let pos = 0
    mut r = memcpy(buf, name, nlen)
    mut pos = nlen
    __byte_store(buf, pos, 58)   // :
    __byte_store(buf, pos + 1, 32) // space
    mut pos = pos + 2
    mut r = memcpy(buf + pos, value, vlen)
    mut pos = pos + vlen
    __byte_store(buf, pos, 13)
    __byte_store(buf, pos + 1, 10)
    mut r = pos + 2
}

// http_response(code, content_type, body, body_len, buf): build complete HTTP response
fn http_response(code: i64, content_type: i64, body: i64, body_len: i64, buf: i64) (r: i64) {
    let pos = 0
    mut pos = http_status_line(code, buf)
    mut pos = pos + http_header(content_type, body, buf + pos)
    __byte_store(buf, pos, 13)
    __byte_store(buf, pos + 1, 10)
    mut pos = pos + 2
    mut r = memcpy(buf + pos, body, body_len)
    mut r = pos + body_len
}

// === URL parser (minimal) ===

// url_parse_scheme(url, buf): extract scheme (http, https, etc.)
fn url_parse_scheme(url: i64, buf: i64) (r: i64) {
    let i = 0
    let c = __byte_load(url, 0)
    while c != 58 {
        if c == 0 {
            mut c = 58
        } else {
            __byte_store(buf, i, c)
            mut i = i + 1
            let c = __byte_load(url, i)
        }
    }
    __byte_store(buf, i, 0)
    mut r = i + 3  // skip "://"
}

// url_parse_host(url, start, buf): extract hostname
fn url_parse_host(url: i64, start: i64, buf: i64) (r: i64) {
    let i = start
    let c = __byte_load(url, i)
    let pos = 0
    while c != 47 {
        if c == 58 {
            mut c = 47
        } else {
            if c == 0 {
                mut c = 47
            } else {
                __byte_store(buf, pos, c)
                mut pos = pos + 1
                mut i = i + 1
                let c = __byte_load(url, i)
            }
        }
    }
    __byte_store(buf, pos, 0)
    mut r = i
}

// url_parse_port(url, start): extract port number, returns (new_pos << 16) | port
fn url_parse_port(url: i64, start: i64) (r: i64) {
    let i = start
    let c = __byte_load(url, i)
    if c != 58 {
        mut r = start << 16
    } else {
        mut i = i + 1
        let port = 0
        let c2 = __byte_load(url, i)
        while c2 >= 48 {
            if c2 <= 57 {
                mut port = port * 10 + (c2 - 48)
                mut i = i + 1
                let c2 = __byte_load(url, i)
            } else {
                mut c2 = 0
            }
        }
        mut r = (i << 16) | port
    }
}

// url_parse_path(url, start, buf): extract path
fn url_parse_path(url: i64, start: i64, buf: i64) (r: i64) {
    let i = start
    let c = __byte_load(url, i)
    let pos = 0
    while c != 0 {
        __byte_store(buf, pos, c)
        mut pos = pos + 1
        mut i = i + 1
        let c = __byte_load(url, i)
    }
    __byte_store(buf, pos, 0)
    mut r = pos
}

// === Error handling utilities ===

// Result type: 0 = success, negative = error code
fn result_ok(val: i64) (r: i64) {
    mut r = val
}

fn result_err(code: i64) (r: i64) {
    mut r = 0 - code
}

fn result_is_ok(val: i64) (r: i64) {
    mut r = 0
    if val >= 0 {
        mut r = 1
    }
}

fn result_is_err(val: i64) (r: i64) {
    mut r = 0
    if val < 0 {
        mut r = 1
    }
}

fn result_unwrap(val: i64) (r: i64) {
    if val < 0 {
        mut r = 0
    } else {
        mut r = val
    }
}

fn result_unwrap_or(val: i64, default: i64) (r: i64) {
    if val < 0 {
        mut r = default
    } else {
        mut r = val
    }
}

// === Assertion utilities ===

fn assert_eq(actual: i64, expected: i64) (r: i64) {
    if actual != expected {
        println("ASSERT FAIL: values not equal")
        mut r = 1
    } else {
        mut r = 0
    }
}

fn assert_ne(actual: i64, expected: i64) (r: i64) {
    if actual == expected {
        println("ASSERT FAIL: values equal")
        mut r = 1
    } else {
        mut r = 0
    }
}

fn assert_gt(a: i64, b: i64) (r: i64) {
    if a <= b {
        println("ASSERT FAIL: a <= b")
        mut r = 1
    } else {
        mut r = 0
    }
}

fn assert_lt(a: i64, b: i64) (r: i64) {
    if a >= b {
        println("ASSERT FAIL: a >= b")
        mut r = 1
    } else {
        mut r = 0
    }
}

fn assert_true(val: i64) (r: i64) {
    if val == 0 {
        println("ASSERT FAIL: expected true")
        mut r = 1
    } else {
        mut r = 0
    }
}

fn assert_false(val: i64) (r: i64) {
    if val != 0 {
        println("ASSERT FAIL: expected false")
        mut r = 1
    } else {
        mut r = 0
    }
}
