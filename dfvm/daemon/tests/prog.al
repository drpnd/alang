// The program that check.py runs on the daemon: the first argument says
// what it does.

import "lib/buf.al"
import "lib/net.al"
import "lib/proc.al"

fn is(a: string, w: string) (r: i64) {
    mut r = __str_eq(a, w)
}

fn out(s: string) (r: i64) {
    mut r = __os_write(1, s, buf_cstr_len(s))
}

fn num(s: string) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while __byte_load(s, i) != 0 {
        mut r = r * 10 + __byte_load(s, i) - '0'
        mut i = i + 1
    }
}

fn main(args: [string]) (r: i64) {
    let w: string = "args"
    let v: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    let e: i64 = 0
    let buf: i64 = __malloc(65536)
    mut r = 0
    if args.len > 1 {
        mut w = args[1]
    }
    if args.len > 2 {
        mut v = num(args[2])
    }
    if is(w, "args") == 1 {
        println(args.len)
        for a in args {
            println(a)
        }
    }
    if is(w, "cat") == 1 {
        mut n = __os_read(0, buf, 65536)
        while n > 0 {
            mut e = __os_write(1, buf, n)
            mut n = __os_read(0, buf, 65536)
        }
    }
    if is(w, "bytes") == 1 {
        while i < 256 {
            __byte_store(buf, i, i)
            mut i = i + 1
        }
        mut e = __os_write(1, buf, 256)
    }
    // the two halves of a character, and one that never ends
    if is(w, "halves") == 1 {
        mut e = __os_write(1, "\xE3\x81", 2)
        mut e = proc_sleep(150)
        mut e = __os_write(1, "\x82ok\xC3", 4)
    }
    if is(w, "err") == 1 {
        mut e = __os_write(2, "to stderr\n", 10)
        mut e = out("to stdout\n")
    }
    if is(w, "exit") == 1 {
        mut r = v
    }
    if is(w, "crash") == 1 {
        mut e = out("before\n")
        mut e = __mem_load(8)
        mut r = e
    }
    if is(w, "loop") == 1 {
        while 1 == 1 {
            mut i = i + 1
        }
    }
    // a line every v milliseconds
    if is(w, "ticks") == 1 {
        while i < 5 {
            println(i)
            mut e = proc_sleep(v)
            mut i = i + 1
        }
    }
    // v MiB
    if is(w, "flood") == 1 {
        while i < 65536 {
            __byte_store(buf, i, 97 + (i % 26))
            mut i = i + 1
        }
        mut i = 0
        while i < v * 16 {
            mut e = 0
            while e < 65536 {
                mut n = __os_write(1, buf + e, 65536 - e)
                if n <= 0 {
                    __os_exit(9)
                }
                mut e = e + n
            }
            mut i = i + 1
        }
    }
    // what the program gets from the daemon: its environment, its open
    // descriptors, its folder
    if is(w, "setting") == 1 {
        // the environment follows the vector of the arguments and its 0
        let p: i64 = args.ptr + (args.len + 1) * 8
        while __mem_load(p + i * 8) != 0 {
            mut i = i + 1
        }
        println(i)
        mut i = 0
        while i < 65536 {
            // F_GETFD
            if __syscall(proc_nr(92, 72, 25, 92), i, 1, 0) >= 0 {
                println(i)
            }
            mut i = i + 1
        }
        if proc_cwd(buf) == 1 {
            __print_str_ln(buf)
        }
    }
    // a second process that does not end
    if is(w, "child") == 1 {
        let me: i64 = proc_self()
        mut e = __syscall(proc_nr(2, 57, 220, 2), 17, 0, 0, 0, 0)
        if proc_self() != me {
            mut e = proc_sleep(100000)
        }
        println(e)
    }
}
