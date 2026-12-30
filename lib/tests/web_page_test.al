// The page of the tests of lib/web.al in Chrome (web_page_check.js); the
// address says what it does (?mode=...), and it shows its results in
// elements that the test reads:
//
//   prf      makes a passkey with the extension prf, then signs in with it
//            twice with the same eval.first: #cred its id, #prf1 and #prf2
//            the bytes of web_passkey_prf in hex ("n=32 HEX"), #json1 and
//            #json2 "yes" when the JSON of the answer has them too; a click
//            on #again signs in twice more: #prf3 and #prf4
//   key      makes the key "k" (#made: what f got) and the code of "abc"
//            with it (#mac: "n=32 HEX")
//   zone     #zone: the minutes ahead of UTC and the time of the place
//            for the second before and after the changes of Berlin in
//            2026; #info: web_info of languages, region, hours, zone
//   life     #events: the events of web_on_app as they come ("active",
//            "background", "network 0", "back 1 photo", ...); #forward
//            makes two steps, "chat" and "photo"; "leave" is kept with
//            web_save and shown in #left by the next page
//   copy     a click on #copy copies "an invitation" (#copied: what f got)
//   address  #home: web_info of "standalone" and "evicts"; a step "chat",
//            then what stands behind the # of the address taken away
//            (#before and #after: web_url), then a step "photo"; #push:
//            web_info of "push", and with &push=1 #pushreg what f of
//            web_push_register got on this page without a service worker
//            ("OK REASON")
//   keys     #msg sends its text on return ([TEXT] in #sent), not while a
//            word of an input method is chosen; #held: web_held of the last
//            key; #above puts fifty lines above those of #lines and keeps
//            the place
//   files    #pickfile reads the file picked in pieces of 1 MiB and shows
//            "SIZE SHA256" in #filehash, and in #mem how many MiB the
//            memory of the program grew; #savefile saves 100 pieces of 1
//            MiB (#saved "-1 MIB")
//   position #pos "R LAT LON ERROR" of web_position
//   video    #pickvideo picks a video and makes it anew 160 lines high with
//            a red square in each frame: #made "OK FRAMES PLAIN ZERO
//            PROGRESS", played in #vid; #picksound picks a video and makes
//            it anew from 500 ms with its sound: #smade "ROUND OK BYTES
//            STATUS", played in #svid and put to made.mp4 of the server
//   feed     big.mp4 (or ?file=) played in #fvid from bytes that the program gives
//            (web_video_from), each answer 5 ms later and of at most 256
//            KiB, none past the first 1.5 MB until a click on #more:
//            #given "ASKS GIVEN HIGHEST" (bytes given, the end of the
//            farthest)
//   camera   the camera in #cam, read 64 by 48 every 100 ms for two
//            seconds: #camera "READS CHANGES"
//   pictures photo.jpg (turned, with the place in its Exif) opened
//            (#original: its markers; #upright "w h top bottom"), written
//            anew (#jpeg "plain MARKERS") and opened again (#again);
//            smaller (#small), huge.png refused (#huge), 300 pictures in
//            #list, and #pick picks files (#picked)

import "lib/web.al"
import "lib/str.al"
import "lib/time.al"
import "lib/sha256.al"
import "lib/sys.al"

let g_salt: string = "c2FsdHNhbHRzYWx0c2FsdHNhbHRzYWx0c2FsdHNhbHQ"
let g_cred: string = ""
let g_round: i64 = 0

fn show(id: string, text: string)
{
    web_set_text(web_find(id), text)
}

// The value of ?name= in the address of the page, or "".
fn param(name: string) (v: string)
{
    let url = web_url()
    let key = format("?{name}=")
    let at = str_find(url, key, 0)
    if at < 0 {
        mut key = format("&{name}=")
        mut at = str_find(url, key, 0)
    }
    mut v = ""
    if at >= 0 {
        let from = at + __str_len(key)
        let end = from
        let n = __str_len(url)
        while end < n && __byte_load(url, end) != '&' && __byte_load(url, end) != '#' { mut end = end + 1 }
        mut v = str_part(url, from, end)
    }
}

fn hex(bytes: [u8], n: i64) (s: string)
{
    let digits = "0123456789abcdef"
    let out: [u8] = make([u8], n * 2)
    for i in 0..n {
        mut out[2 * i] = __byte_load(digits, bytes[i] >> 4)
        mut out[2 * i + 1] = __byte_load(digits, bytes[i] & 15)
    }
    mut s = str_from(out)
    free(out)
}

// --- prf ---

fn got(ok: i64)
{
    mut g_round = g_round + 1
    let out: [u8] = make([u8], 64)
    let n = web_passkey_prf(out)
    let h = hex(out, n)
    let text = format("n={n} {h}")
    if ok != 1 {
        let why = web_answer()
        mut text = format("failed {why}")
    }
    free(out)
    show(format("#prf{g_round}"), text)
    // the JSON carries them too, as base64url
    let json = "no"
    if ok == 1 && str_find(web_answer(), "\"results\":{\"first\":\"", 0) >= 0 { mut json = "yes" }
    show(format("#json{g_round}"), json)
    if g_round == 1 || g_round == 3 { sign_in() }
}

fn sign_in()
{
    let options = format("{{\"challenge\":\"Y2hhbGxlbmdlY2hhbGxlbmdl\",\"rpId\":\"localhost\",\"userVerification\":\"preferred\",\"allowCredentials\":[{{\"type\":\"public-key\",\"id\":\"{g_cred}\"}}],\"extensions\":{{\"prf\":{{\"eval\":{{\"first\":\"{g_salt}\"}}}}}}}}")
    web_passkey_get(options, false, got)
}

fn made(ok: i64)
{
    let answer = web_answer()
    if ok != 1 {
        show("#cred", format("failed {answer}"))
        return
    }
    // "id":"..." of the answer
    let at = str_find(answer, "\"id\":\"", 0) + 6
    let end = str_find(answer, "\"", at)
    mut g_cred = str_part(answer, at, end)
    show("#cred", g_cred)
    sign_in()
}

fn prf()
{
    let options = "{\"rp\":{\"id\":\"localhost\",\"name\":\"test\"},\"user\":{\"id\":\"dXNlcjE\",\"name\":\"ann\",\"displayName\":\"Ann\"},\"challenge\":\"Y2hhbGxlbmdlY2hhbGxlbmdl\",\"pubKeyCredParams\":[{\"type\":\"public-key\",\"alg\":-7}],\"authenticatorSelection\":{\"residentKey\":\"required\",\"userVerification\":\"preferred\"},\"extensions\":{\"prf\":{}}}"
    web_passkey_create(options, made)
    let again = web_find("#again")
    web_on(again, "click", |e| sign_in())
}

// --- key ---

fn mac_done(n: i64)
{
    let text = format("n={n}")
    if n == 32 {
        let data: [u8] = web_data()
        let h = hex(data, 32)
        mut text = format("n={n} {h}")
        free(data)
    }
    show("#mac", text)
}

fn key()
{
    web_key_make("k", |r| {
        show("#made", str_of_int(r))
        web_key_mac("k", str_bytes("abc"), mac_done)
    })
}

// --- zone, life and copy ---

fn zone()
{
    let spring = time_days(2026, 3, 29) * 86400 + 3600
    let autumn = time_days(2026, 10, 25) * 86400 + 3600
    let text = ""
    let moments: [i64] = make([i64], 4)
    mut moments[0] = spring - 1
    mut moments[1] = spring
    mut moments[2] = autumn - 1
    mut moments[3] = autumn
    for i in 0..4 {
        let s = moments[i]
        let m = time_zone_minutes(s)
        let local = time_text(s + 60 * m)
        mut text = format("{text}{m} {local}; ")
    }
    show("#zone", text)
    let langs = web_info("languages")
    let region = web_info("region")
    let hours = web_info("hours")
    let z = web_info("zone")
    show("#info", format("{langs}|{region}|{hours}|{z}"))
}

let g_events: string = ""

fn event(text: string)
{
    mut g_events = format("{g_events}{text},")
    show("#events", g_events)
}

fn life()
{
    show("#left", web_load("left"))
    let ok = web_save("left", "")
    web_on_app("active", |x| event("active"))
    web_on_app("background", |x| event("background"))
    web_on_app("network", |kind| event(format("network {kind}")))
    web_on_app("back", |left| {
        let name = web_answer()
        event(format("back {left} {name}"))
    })
    web_on_app("leave", |kept| {
        let saved = web_save("left", format("left {kept}"))
    })
    web_on(web_find("#forward"), "click", |e| {
        web_forward("chat")
        web_forward("photo")
        event("forward")
    })
}

fn copy()
{
    web_on(web_find("#copy"), "click", |e| {
        web_copy("an invitation", |ok| show("#copied", str_of_int(ok)))
    })
    show("#state", "ready")
}

// --- pictures (request 40) ---

// The markers of the segments of a JPEG ("d8 db c0 c4 da d9"), or "".
fn jpeg_markers(b: [u8]) (s: string)
{
    mut s = ""
    if b.len < 4 || b[0] != 255 || b[1] != 216 { return }
    let i = 0
    let go = true
    while go && i + 1 < b.len {
        if b[i] != 255 {
            mut go = false
        } else {
            let m = b[i + 1]
            mut s = format("{s}{m:02x} ")
            if m == 216 {
                mut i = i + 2
            } else if m == 217 || m == 218 || i + 3 >= b.len {
                // the scan and what follows it are no segments
                mut go = false
            } else {
                mut i = i + 2 + (b[i + 2] << 8 | b[i + 3])
            }
        }
    }
}

// Whether a JPEG has nothing but what a picture needs: no APPn (Exif,
// JFIF, XMP, ICC) and no comment.
fn jpeg_plain(b: [u8]) (yes: bool)
{
    let s = jpeg_markers(b)
    mut yes = str_len(s) > 0
    let i = 0
    while i + 1 < str_len(s) {
        let a = __byte_load(s, i)
        let c = __byte_load(s, i + 1)
        if a == 'e' || (a == 'f' && c == 'e') { mut yes = false }
        mut i = i + 3
    }
}

// "w h top bottom" of the picture that is open: its size, and whether the
// point in the middle near the top is red and the one near the bottom
// blue (the test photograph, upright).
fn picture_check(w: i64, h: i64, rgba: [u8]) (s: string)
{
    let top = "?"
    let bottom = "?"
    if rgba.len == w * h * 4 && h > 4 {
        let t = ((2 * w) + w / 2) * 4
        let b = (((h - 3) * w) + w / 2) * 4
        if rgba[t] > 150 && rgba[t + 2] < 100 { mut top = "red" }
        if rgba[t + 2] > 150 && rgba[t] < 100 { mut top = "blue" }
        if rgba[b] > 150 && rgba[b + 2] < 100 { mut bottom = "red" }
        if rgba[b + 2] > 150 && rgba[b] < 100 { mut bottom = "blue" }
    }
    mut s = format("{w} {h} {top} {bottom}")
}

// --- the camera (request 39) ---

let g_cam: i64 = 0
let g_reads: i64 = 0
let g_changes: i64 = 0
let g_last_sum: i64 = -1

fn camera()
{
    mut g_cam = web_find("#cam")
    web_camera(g_cam, "", |ok| {
        if ok != 1 {
            let why = web_answer()
            show("#camera", format("failed {why}"))
            return
        }
        let rgba: [u8] = make([u8], 64 * 48 * 4)
        let t0 = time_clock_ns()
        let every = web_every(100, |t| {
            if web_camera_read(g_cam, 64, 48, rgba) {
                mut g_reads = g_reads + 1
                let sum = 0
                for i in 0..rgba.len { mut sum = sum + rgba[i] * (i % 7 + 1) }
                if sum != g_last_sum && g_last_sum >= 0 { mut g_changes = g_changes + 1 }
                mut g_last_sum = sum
            }
        })
        let later = web_after(2000, |t| {
            web_stop(every)
            web_camera_stop(g_cam)
            show("#camera", format("{g_reads} {g_changes}"))
        })
    })
}

// --- pictures (request 40) ---

let g_photo: [u8]

fn pictures()
{
    web_fetch("photo.jpg", |status| {
        let d: [u8] = web_answer_data()
        mut g_photo = d
        let before = jpeg_markers(d)
        show("#original", before)
        web_picture_read(d, 0, |ok| {
            if ok != 1 {
                show("#upright", "not opened")
                return
            }
            let (w, h) = web_picture_size()
            let rgba: [u8] = make([u8], w * h * 4)
            let got = web_picture_rgba(rgba)
            show("#upright", picture_check(w, h, rgba))
            web_jpeg(rgba, w, h, 80, |made| {
                let j: [u8] = web_data()
                let markers = jpeg_markers(j)
                let plain = "with notes"
                if jpeg_plain(j) { mut plain = "plain" }
                show("#jpeg", format("{plain} {markers}"))
                // the new JPEG opens again, upright as it is
                web_picture_read(j, 0, |again| {
                    let (w2, h2) = web_picture_size()
                    let rgba2: [u8] = make([u8], w2 * h2 * 4)
                    let got2 = web_picture_rgba(rgba2)
                    show("#again", picture_check(w2, h2, rgba2))
                    pictures_more()
                })
            })
        })
    })
}

fn pictures_more()
{
    // smaller, no side longer than 10
    web_picture_read(g_photo, 10, |ok| {
        let (w, h) = web_picture_size()
        show("#small", format("{ok} {w} {h}"))
        web_fetch("huge.png", |status| {
            let d: [u8] = web_answer_data()
            web_picture_read(d, 0, |ok2| {
                show("#huge", format("{ok2}"))
                // three hundred pictures in a list
                let list = web_find("#list")
                for i in 0..300 {
                    let img = web_new("img")
                    web_set(img, "alt", format("picture {i}"))
                    web_set_picture(img, g_photo)
                    web_add(list, img)
                }
                show("#state", "ready")
            })
        })
    })
    web_on(web_find("#pick"), "click", |e| {
        web_pick(1, 2, |n| {
            let p = make(WebPicked)
            let found = web_picked(0, p)
            show("#picked", format("{n} {p.kind} {p.width} {p.height} {p.bytes}"))
        })
    })
}

// --- keys and scrolling (request 52) ---

let g_sent: string = ""

fn keys()
{
    let field = web_find("#msg")
    web_on(field, "keydown", |e| {
        let held = web_held()
        show("#held", str_of_int(held))
        // return sends, but not the return that chooses a word
        if str_eq(web_key(), "Enter") && (held & WEB_COMPOSING) == 0 && (held & WEB_SHIFT) == 0 {
            let text = web_value(e)
            mut g_sent = format("{g_sent}[{text}]")
            show("#sent", g_sent)
            web_set_value(e, "")
            web_prevent()
        }
    })
    let list = web_find("#lines")
    for i in 0..200 {
        let p = web_new("p")
        web_set_text(p, format("line {i}"))
        web_add(list, p)
    }
    web_on(web_find("#above"), "click", |e| {
        let room = web_scroll_room(list)
        let first = 0
        for i in 0..50 {
            let p = web_new("p")
            web_set_text(p, format("older {i}"))
            if first == 0 {
                web_add_before(list, p, web_find("#lines p"))
            } else {
                web_add_before(list, p, first)
            }
            mut first = p
        }
        web_scroll_to(list, web_scroll_at(list) + web_scroll_room(list) - room)
        show("#scrolled", "1")
    })
    show("#state", "ready")
}

// --- files in and out (request 42b), the position (request 48) ---

let g_st: i64 = 0
let g_buf: [u8]
let g_at: i64 = 0
let g_mem0: i64 = 0

// The piece k of the file that is saved: 1 MiB of bytes from a counter,
// 100 of them; web_page_check.js makes the same.
fn piece(k: i64, out: [u8])
{
    let x = (k * 2654435761 + 12345) & 4294967295
    for i in 0..out.len {
        mut x = (x * 1103515245 + 12345) & 4294967295
        mut out[i] = x >> 24
    }
}

fn hex32(h: [u8]) (s: string)
{
    mut s = ""
    for i in 0..32 {
        let b = h[i]
        mut s = format("{s}{b:02x}")
    }
}

fn read_on(n: i64)
{
    if n > 0 {
        let e = sha256_add(g_st, g_buf.ptr, n)
        mut g_at = g_at + n
        web_file_read(0, g_at, g_buf, read_on)
        return
    }
    let out: [u8] = make([u8], 32)
    let e = sha256_end(g_st, out.ptr)
    let h = hex32(out)
    let grew = (sys_mem_peak() - g_mem0) / 1048576
    show("#filehash", format("{g_at} {h}"))
    show("#mem", str_of_int(grew))
}

fn files()
{
    mut g_mem0 = sys_mem_peak()
    mut g_buf = make([u8], 1048576)
    mut g_st = __malloc(sha256_size())
    web_on(web_find("#pickfile"), "click", |e| {
        web_file_pick("", 1, |n| {
            let name = web_file_name(0)
            let size = web_file_size(0)
            show("#file", format("{n} {name} {size}"))
            let e2 = sha256_init(g_st)
            mut g_at = 0
            web_file_read(0, 0, g_buf, read_on)
        })
    })
    web_on(web_find("#savefile"), "click", |e| {
        web_file_save("out.bin", "application/octet-stream", |k| {
            if k >= 0 && k < 100 {
                piece(k, g_buf)
                let given = web_file_piece(g_buf)
            } else if k < 0 {
                let grew = (sys_mem_peak() - g_mem0) / 1048576
                show("#saved", format("{k} {grew}"))
            }
        })
    })
    show("#state", "ready")
}

fn position()
{
    web_position(3000, |r| {
        let out: [f64] = make([f64], 5)
        let got = web_position_read(out)
        let lat = out[0]
        let lon = out[1]
        let err = out[2]
        show("#pos", format("{r} {lat:.5} {lon:.5} {err:.0}"))
    })
}

// --- video (request 41) ---

let g_vframe: [u8]
let g_vframes: i64 = 0
let g_vprogress: i64 = 0

// A red square in the middle of each frame.
fn vpaint(ms: i64)
{
    let w = web_frame_width()
    let h = web_frame_height()
    if g_vframe.len != w * h * 4 { mut g_vframe = make([u8], w * h * 4) }
    let got = web_frame_read(g_vframe)
    for y in h / 4..3 * h / 4 {
        for x in w / 4..3 * w / 4 {
            let p = (y * w + x) * 4
            mut g_vframe[p] = 230
            mut g_vframe[p + 1] = 20
            mut g_vframe[p + 2] = 20
        }
    }
    let put = web_frame_write(g_vframe)
    mut g_vframes = g_vframes + 1
}

fn find4w(b: [u8], kind: string) (at: i64)
{
    mut at = -1
    let i = 0
    while at < 0 && i + 4 <= b.len {
        if b[i] == __byte_load(kind, 0) && b[i + 1] == __byte_load(kind, 1) && b[i + 2] == __byte_load(kind, 2)
            && b[i + 3] == __byte_load(kind, 3) {
            mut at = i
        }
        mut i = i + 1
    }
}

fn video()
{
    web_video_ready(|ok| show("#vready", str_of_int(ok)))
    web_on(web_find("#pickvideo"), "click", |e| {
        web_pick(2, 1, |n| {
            let p = make(WebPicked)
            let got = web_picked(0, p)
            show("#vpicked", format("{n} {p.kind} {p.bytes}"))
            web_video_frames(vpaint)
            web_on_progress(|k| { mut g_vprogress = g_vprogress + 1 })
            web_video_make(0, 0, 0, 160, false, 0, |ok| {
                let v: [u8] = web_data()
                let plain = find4w(v, "+35.") < 0 && find4w(v, "2026") < 0 && find4w(v, "Alan") < 0
                    && find4w(v, "udta") < 0 && find4w(v, "meta") < 0
                let m = find4w(v, "mvhd")
                let zero = m > 0 && v[m + 8] == 0 && v[m + 9] == 0 && v[m + 10] == 0 && v[m + 11] == 0
                show("#made", format("{ok} {g_vframes} {plain} {zero} {g_vprogress}"))
                web_set_video(web_find("#vid"), v)
                free(v)
            })
        })
    })
    show("#state", "ready")
}

// --- the home screen, and the # of the address (request 53) ---

fn address()
{
    let standalone = web_info("standalone")
    let evicts = web_info("evicts")
    show("#home", format("{standalone} {evicts}"))
    // pushes (request 60 c, d): whether they can come, and a page with no
    // service worker, whose subscription ends after some seconds
    show("#push", web_info("push"))
    if str_eq(param("push"), "1") {
        web_push_register("BAAA", |ok| {
            let why = web_answer()
            show("#pushreg", format("{ok} {why}"))
        })
    }
    web_forward("chat")
    show("#before", web_url())
    web_hash_clear()
    show("#after", web_url())
    web_forward("photo")
}

// --- a video with its sound, and one from bytes given (request 54) ---

let g_sround: i64 = 0

fn sound()
{
    web_on(web_find("#picksound"), "click", |e| {
        web_pick(2, 1, |n| {
            web_video_frames(0)
            web_video_make(0, 500, 0, 0, true, 0, |ok| {
                let v: [u8] = web_data()
                mut g_sround = g_sround + 1
                let round = g_sround
                let size = v.len
                web_set_video(web_find("#svid"), v)
                // to the server too, where the test looks at it
                web_request("PUT", "made.mp4", "", v, |status| show("#smade", format("{round} {ok} {size} {status}")))
                free(v)
            })
        })
    })
}

let g_big: [u8]
let g_asks: i64 = 0
let g_given: i64 = 0
let g_highest: i64 = 0
let g_limit: i64 = 1500000
let g_held: [i64]
let g_nheld: i64 = 0
let g_feed: i64 = 0

fn feed_show()
{
    show("#given", format("{g_asks} {g_given} {g_highest}"))
}

// The bytes at at, 5 ms later, at most 256 KiB, and none past the limit
// yet: held until #more.
fn feed_give(at: i64)
{
    if at >= g_limit {
        if g_nheld < g_held.len {
            mut g_held[g_nheld] = at
            mut g_nheld = g_nheld + 1
        }
        return
    }
    let later = web_after(5, |t| {
        let end = at + 262144
        if end > g_big.len { mut end = g_big.len }
        if end > g_limit { mut end = g_limit }
        web_video_give(g_feed, at, g_big[at..end])
        mut g_given = g_given + end - at
        if end > g_highest { mut g_highest = end }
        feed_show()
    })
}

fn feed()
{
    mut g_feed = web_find("#fvid")
    mut g_held = make([i64], 64)
    let file = param("file")
    if str_eq(file, "") { mut file = "big.mp4" }
    web_request("GET", file, "", make([u8], 0), |status| {
        mut g_big = web_answer_data()
        mut g_limit = 1500000
        web_video_from(g_feed, g_big.len, |at| {
            mut g_asks = g_asks + 1
            feed_show()
            feed_give(at)
        })
        show("#state", format("ready {status} {g_big.len}"))
    })
    web_on(web_find("#more"), "click", |e| {
        mut g_limit = g_big.len
        let n = g_nheld
        mut g_nheld = 0
        for i in 0..n { feed_give(g_held[i]) }
    })
}

fn main() (r: i64)
{
    let mode = param("mode")
    if str_eq(mode, "prf") {
        prf()
    } else if str_eq(mode, "key") {
        key()
    } else if str_eq(mode, "zone") {
        zone()
    } else if str_eq(mode, "life") {
        life()
    } else if str_eq(mode, "copy") {
        copy()
    } else if str_eq(mode, "service") {
        // the page of the site of the service worker (web_service_check.js)
        show("#state", "ready")
    } else if str_eq(mode, "video") {
        video()
        sound()
    } else if str_eq(mode, "address") {
        address()
    } else if str_eq(mode, "feed") {
        feed()
    } else if str_eq(mode, "files") {
        files()
    } else if str_eq(mode, "position") {
        position()
    } else if str_eq(mode, "keys") {
        keys()
    } else if str_eq(mode, "camera") {
        camera()
    } else if str_eq(mode, "pictures") {
        pictures()
    } else {
        show("#state", format("no such mode: {mode}"))
    }
    mut r = 0
}
