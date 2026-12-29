// An app that hands an address to another one, for the test of the event
// "url" of lib/tests/ios_wake.al: when it is in front it opens the
// address of its first argument with ios_open_app, prints "open N" with
// what f got and ends (status 0; 1 when f did not come within 10
// seconds).  selfhost/tests/run_ios_tests.sh starts it with
//
//   xcrun simctl launch --console-pty DEVICE org.alang.opentest ADDRESS
//
// An address that xcrun simctl openurl opens is first shown to the person
// ("Open in ...?"); one that an app hands to another is not.

import "lib/ios.al"
import "lib/str.al"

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
