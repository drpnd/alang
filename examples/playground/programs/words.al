// Counts the lines, words and bytes of the input (open "Input" below).

fn say(name: string, n: i64) (r: i64) {
    __print_str(name)
    println(n)
    mut r = n
}

fn main() (r: i32) {
    let buf: [u8] = make([u8], 4096)
    let lines: i64 = 0
    let words: i64 = 0
    let bytes: i64 = 0
    let inside: i64 = 0
    let e: i64 = 0
    let n: i64 = __os_read(0, buf.ptr, buf.len)
    while n > 0 {
        for i in 0..n {
            if buf[i] == '\n' {
                mut lines = lines + 1
            }
            if buf[i] <= ' ' {
                mut inside = 0
            } else {
                if inside == 0 {
                    mut words = words + 1
                }
                mut inside = 1
            }
        }
        mut bytes = bytes + n
        mut n = __os_read(0, buf.ptr, buf.len)
    }
    mut e = say("lines ", lines)
    mut e = say("words ", words)
    mut e = say("bytes ", bytes)
    mut r = 0
}
