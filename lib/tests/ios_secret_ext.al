// The extension's half of the test of the secrets of lib/ios.al: a
// program without a screen, linked with AlangCore alone as an extension
// is, with the keychain group that the test app ios_test.al shares
// (ios_secret_ext.entitlements).  run_ios_tests.sh runs it in the
// simulator (xcrun simctl spawn) after the app kept a secret in the group:
// it prints what it reads, drops the secret, and says whether it is gone.

import "lib/ios.al"
import "lib/str.al"

fn main() (r: i64)
{
    let group = "ALANGTEST1.org.alang.shared"
    let out: [u8] = make([u8], 64)
    let n = ios_secret("alang.shared", group, out)
    if n >= 0 && n <= 64 {
        println(__str_cat("extension read: ", str_from(view([u8], out.ptr, n))))
    } else {
        println(__str_cat("extension read nothing: ", __str_fmt_int(n)))
    }
    let dropped = ios_secret_drop("alang.shared", group)
    println(__str_cat("extension dropped it: ", __str_fmt_int(i64(dropped && ios_secret("alang.shared", group, out) == IOS_NONE))))
    __os_exit(0)
    mut r = 0
}
