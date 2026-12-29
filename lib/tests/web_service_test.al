// The program of the service worker of the test of pages
// (web_page_check.js): a push shows a notification with its text, and the
// number 1 on the icon; a press on a notification is noted.

import "lib/web.al"
import "lib/str.al"

fn main() (r: i64)
{
    web_on_app("push", |n| {
        let m: [u8] = web_message()
        web_notify("message", "New message", str_from(m))
        free(m)
        web_badge(1)
        let ended = web_done(n, 0)
    })
    web_on_app("open", |n| {
        let ended = web_done(n, 0)
    })
    mut r = 0
}
