// lib/tests/argon2_test.al: lib/argon2.al by commands on the standard
// input, one per line, the bytes in hex ("-" for none), for
// lib/tests/argon2_check.py.  Each prints one line:
//
//   argon2 TAGLEN M T P PASS SALT SECRET AD [SHORT]
//                           the tag of Argon2id, or the negative result;
//                           "not wiped" when work is not all zeros
//                           afterwards.  SHORT: work is that many bytes
//                           shorter than argon2_work says
//   work M P                argon2_work(M, P)
//   time M T P              the milliseconds of one argon2id (the best of
//                           three)

import "lib/argon2.al"
import "lib/tests/input.al"

fn main() (r: i64) {
    input_read(1 << 22)
    let e: i64 = 0
    while g_at < g_in.len {
        let c: [u8] = word()
        if is(c, "argon2") {
            let taglen: i64 = num()
            let m: i64 = num()
            let t: i64 = num()
            let p: i64 = num()
            let pass: [u8] = bytes()
            let salt: [u8] = bytes()
            let secret: [u8] = bytes()
            let ad: [u8] = bytes()
            let short: i64 = num()
            let size: i64 = argon2_work(m, p) - short
            if size < 0 { mut size = 0 }
            // 8 bytes more, to see that nothing is written behind work
            let mem: [u8] = make([u8], size + 8)
            for i in 0..size + 8 {
                mut mem[i] = 0x5a
            }
            let tag: [u8] = make([u8], taglen)
            // the tests print the tag: it may be known
            mut e = argon2id(public(tag), pass, salt, secret, ad, m, t, p, public(mem[0..size]))
            if e != 0 {
                println(e)
            } else {
                let clean: bool = true
                for i in 0..size {
                    if mem[i] != 0 { mut clean = false }
                }
                for i in size..size + 8 {
                    if mem[i] != 0x5a { mut clean = false }
                }
                if clean { mut e = line(tag) } else { println("not wiped") }
            }
            free(mem)
        }
        if is(c, "work") {
            let m: i64 = num()
            println(argon2_work(m, num()))
        }
        if is(c, "time") {
            let m: i64 = num()
            let t: i64 = num()
            let p: i64 = num()
            let pass: [u8] = make([u8], 16)
            let salt: [u8] = make([u8], 16)
            let tag: [u8] = make([u8], 32)
            let mem: [u8] = make([u8], argon2_work(m, p))
            let best: i64 = 0
            for i in 0..3 {
                let t0: i64 = __clock_ns()
                mut e = argon2id(public(tag), pass, salt, salt[0..0], salt[0..0], m, t, p, public(mem))
                let ms: i64 = (__clock_ns() - t0) / 1000000
                if i == 0 || ms < best { mut best = ms }
            }
            println(best)
            free(mem)
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
