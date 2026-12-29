// An app that hands an address to another one, for the test of the event
// "url" of lib/tests/ios_wake.al: when it is in front it opens the
// address of its first argument with ios_open_app, prints "open N" with
// what f got and ends (status 0; 1 when f did not come within 10
// seconds).  selfhost/tests/run_ios_tests.sh starts it with
//
//   xcrun simctl launch --console-pty DEVICE org.alang.opentest ADDRESS
//   xcrun simctl launch --console-pty DEVICE org.alang.opentest --long N
//
// An address that xcrun simctl openurl opens is first shown to the person
// ("Open in ...?"); one that an app hands to another is not.
//
// With --long N it hands alangwake://long/# and N characters of base64url
// behind it, character i being the one at (7 i + i / 64) mod 64 of
// A-Z a-z 0-9 - _ (as a request of a wallet that is 3/4 N bytes long).

import "lib/ios.al"
import "lib/str.al"

const LONG_HEAD = "alangwake://long/#"

// The address of --long n.
fn long_address(n: i64) (r: string)
{
    let digits: [u8] = str_bytes("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
    let start: [u8] = str_bytes(LONG_HEAD)
    let head: i64 = start.len
    let b: [u8] = make([u8], head + n)
    for i in 0..head { mut b[i] = start[i] }
    for i in 0..n { mut b[head + i] = digits[(i * 7 + i / 64) & 63] }
    mut r = str_from(b)
    free(b)
}

let g_asked: bool = false

fn main(args: [string]) (r: i64)
{
    mut r = 0
    if args.len < 2 {
        println("usage: ios_open ADDRESS")
        mut r = 2
        return
    }
    let address: string = args[1]
    if str_eq(address, "--long") && args.len > 2 {
        let n: i64 = 0
        let t: [u8] = str_bytes(args[2])
        for i in 0..t.len { mut n = n * 10 + t[i] - '0' }
        mut address = long_address(n)
    }
    // iOS opens another app for one that is in front
    ios_on_app("active", |x| {
        if g_asked { return }
        mut g_asked = true
        ios_open_app(address, |ok| {
            println(__str_cat("open ", str_of_int(ok)))
            __os_exit(0)
        })
    })
    ios_after(10000, |t| {
        println("open: no answer")
        __os_exit(1)
    })
    let text: i64 = ios_new("text")
    ios_set_text(text, "Open")
    ios_add(ios_root(), text)
}
