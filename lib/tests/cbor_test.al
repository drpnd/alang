// lib/tests/cbor_test.al: lib/cbor.al and the base64url of lib/base64.al
// by commands on the standard input, one per line, bytes in hex ("-" for
// none), for lib/tests/cbor_check.py.  Each prints one line:
//
//   read HEX            the item at the start of HEX as a tree (below),
//                       then " +N" for N bytes behind it; "bad" when it is
//                       not right
//   int HEX KEY         the value of the integer key KEY (decimal) of the
//                       map at the start of HEX, as a tree, or "none"
//   text HEX KEY        the value of the text key KEY (in hex), or "none"
//   item HEX I          item I of the array, or "none"
//   put INTS...         cbor_put_int of every number, in hex
//   puts HEX            cbor_put_bytes, cbor_put_text and a map of one
//                       pair (1: bytes) with the head of an array of 3
//   enc HEX             the bytes in base64url, then in base64
//   dec TEXT            the bytes of the base64url TEXT (as characters),
//                       or "bad"
//
// A tree: an unsigned integer u5, a negative one n-6, bytes b<hex>, text
// t<hex>, an array a(x,y), a map m(k:v,k:v), a tag g24(x), a simple value
// s20, a float f<argument in decimal>.

import "lib/cbor.al"
import "lib/base64.al"

let g_in: [u8]
let g_at: i64 = 0

fn word() (r: [u8]) {
    while g_at < g_in.len && g_in[g_at] == ' ' {
        mut g_at = g_at + 1
    }
    let start: i64 = g_at
    while g_at < g_in.len && g_in[g_at] != ' ' && g_in[g_at] != '\n' {
        mut g_at = g_at + 1
    }
    mut r = g_in[start..g_at]
}

fn digit(c: i64) (r: i64) {
    mut r = c - '0'
    if c >= 'a' { mut r = c - 'a' + 10 }
}

fn bytes() (r: [u8]) {
    let w: [u8] = word()
    if w.len == 1 && w[0] == '-' { mut w = w[0..0] }
    mut r = make([u8], w.len / 2)
    for i in 0..r.len {
        mut r[i] = u8(digit(w[2 * i]) * 16 + digit(w[2 * i + 1]))
    }
}

fn is(w: [u8], s: string) (r: bool) {
    mut r = w.len == __str_len(s)
    for i in 0..w.len {
        if r && w[i] != __str_at(s, i) { mut r = false }
    }
}

fn num(w: [u8]) (r: i64) {
    mut r = 0
    let neg: bool = w.len > 0 && w[0] == '-'
    let i: i64 = 0
    if neg { mut i = 1 }
    while i < w.len {
        mut r = r * 10 + w[i] - '0'
        mut i = i + 1
    }
    if neg { mut r = -r }
}

fn hex(b: *Buf, p: [u8]) {
    for i in 0..p.len {
        buf_hex(b, p[i], 2)
    }
}

// The tree of the item it into b.
fn tree(b: *Buf, s: [u8], it: Cbor) {
    if it.major == CBOR_UINT {
        buf_byte(b, 'u')
        buf_num(b, it.value)
    } else if it.major == CBOR_NEG {
        buf_byte(b, 'n')
        buf_num(b, it.value)
    } else if it.major == CBOR_BYTES {
        buf_byte(b, 'b')
        hex(b, cbor_bytes(s, it))
    } else if it.major == CBOR_TEXT {
        buf_byte(b, 't')
        hex(b, cbor_bytes(s, it))
    } else if it.major == CBOR_ARRAY {
        buf_str(b, "a(")
        let p: i64 = it.start
        for i in 0..it.value {
            if i > 0 { buf_byte(b, ',') }
            let x: Cbor = cbor_at(s, p)
            tree(b, s, x)
            mut p = x.end
        }
        buf_byte(b, ')')
    } else if it.major == CBOR_MAP {
        buf_str(b, "m(")
        for i in 0..it.value {
            if i > 0 { buf_byte(b, ',') }
            let k: Cbor = cbor_key(s, it, i)
            tree(b, s, k)
            buf_byte(b, ':')
            tree(b, s, cbor_at(s, k.end))
        }
        buf_byte(b, ')')
    } else if it.major == CBOR_TAG {
        buf_byte(b, 'g')
        buf_num(b, it.value)
        buf_byte(b, '(')
        tree(b, s, cbor_at(s, it.start))
        buf_byte(b, ')')
    } else if it.float {
        buf_byte(b, 'f')
        buf_num(b, it.value)
    } else {
        buf_byte(b, 's')
        buf_num(b, it.value)
    }
}

fn show(b: *Buf, s: [u8], it: Cbor) {
    buf_clear(b)
    if it.major < 0 {
        buf_str(b, "none")
    } else {
        tree(b, s, it)
    }
    println(str_of(b))
}

fn str_of(b: *Buf) (r: string) {
    buf_byte(b, 0)
    mut r = b.ptr
}

fn main() (r: i64) {
    let cap: i64 = 1 << 23
    mut g_in = make([u8], cap)
    let n: i64 = 0
    let k: i64 = 1
    while k > 0 && n < cap {
        mut k = __os_read(0, g_in.ptr + n, cap - n)
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
    let b = make(Buf)
    buf_init(b, 4096)
    while g_at < g_in.len {
        let c: [u8] = word()
        if is(c, "read") {
            let s: [u8] = bytes()
            let it: Cbor = cbor_at(s, 0)
            buf_clear(b)
            if it.major < 0 {
                buf_str(b, "bad")
            } else {
                tree(b, s, it)
                buf_str(b, " +")
                buf_num(b, s.len - it.end)
            }
            println(str_of(b))
            free(s)
        } else if is(c, "int") {
            let s: [u8] = bytes()
            let key: i64 = num(word())
            show(b, s, cbor_get_int(s, cbor_at(s, 0), key))
            free(s)
        } else if is(c, "text") {
            let s: [u8] = bytes()
            let key: [u8] = bytes()
            let name: string = __malloc(key.len + 1)
            for i in 0..key.len {
                __byte_store(name, i, key[i])
            }
            __byte_store(name, key.len, 0)
            show(b, s, cbor_get_text(s, cbor_at(s, 0), name))
            free(s)
            free(key)
        } else if is(c, "item") {
            let s: [u8] = bytes()
            let i: i64 = num(word())
            show(b, s, cbor_item(s, cbor_at(s, 0), i))
            free(s)
        } else if is(c, "put") {
            buf_clear(b)
            let w: [u8] = word()
            while w.len > 0 {
                cbor_put_int(b, num(w))
                mut w = word()
            }
            let out = make(Buf)
            buf_init(out, 64)
            hex(out, buf_view(b))
            println(str_of(out))
            buf_free(out)
            free(out)
        } else if is(c, "puts") {
            let s: [u8] = bytes()
            buf_clear(b)
            cbor_put_bytes(b, s)
            let name: string = __malloc(s.len + 1)
            for i in 0..s.len {
                __byte_store(name, i, s[i])
            }
            __byte_store(name, s.len, 0)
            cbor_put_text(b, name)
            cbor_put_map(b, 1)
            cbor_put_int(b, 1)
            cbor_put_bytes(b, s)
            cbor_put_array(b, 3)
            cbor_put_bool(b, true)
            cbor_put_bool(b, false)
            cbor_put_null(b)
            let out = make(Buf)
            buf_init(out, 64)
            hex(out, buf_view(b))
            println(str_of(out))
            buf_free(out)
            free(out)
            free(s)
        } else if is(c, "enc") {
            let s: [u8] = bytes()
            buf_clear(b)
            b64url_put(b, s)
            buf_byte(b, ' ')
            b64_put(b, s)
            println(str_of(b))
            free(s)
        } else if is(c, "dec") {
            let w: [u8] = word()
            if w.len == 1 && w[0] == '.' { mut w = w[0..0] }
            buf_clear(b)
            let got: i64 = b64url_get(b, w)
            if got < 0 {
                println("bad")
            } else {
                let out = make(Buf)
                buf_init(out, 64)
                hex(out, buf_view(b))
                if got == 0 { buf_byte(out, '-') }
                println(str_of(out))
                buf_free(out)
                free(out)
            }
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
