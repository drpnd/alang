// By hand: the file itself of a picture or a video that the person picks
// with the system's picker (request 57).  A button opens ios_pick; for
// each item the page shows and prints its name, its size and the SHA-256
// of its bytes as ios_file_read gives them, and whether what ios_jpeg
// makes of a picture still has Exif ("Exif" in its bytes):
//
//   xcrun simctl addmedia booted lib/tests/pictures/place.heic
//   ios/alang-app.sh lib/tests/ios_pick.al OUT
//   xcrun simctl install booted OUT/Ios_pick.app
//   xcrun simctl launch --console-pty booted org.alang.ios-pick
//   shasum -a 256 lib/tests/pictures/place.heic
//
// then press "Pick" and choose the photo: its line has the same SHA-256
// as the file, and "made anew: no Exif".

import "lib/ios.al"
import "lib/sha256.al"
import "lib/str.al"

let g_out: i64 = 0

fn show(line: string)
{
    println(line)
    let t: i64 = ios_new("text")
    ios_set_text(t, line)
    ios_style(t, "select", "1")
    ios_add(g_out, t)
}

// The bytes of file i, read in pieces of 64 KiB.
fn file_bytes(i: i64) (r: [u8])
{
    let size: i64 = ios_file_size(i)
    if size < 0 { mut size = 0 }
    mut r = make([u8], size)
    let piece: [u8] = make([u8], 65536)
    let at: i64 = 0
    while at < size {
        let n: i64 = ios_file_read(i, at, piece)
        if n <= 0 { break }
        for k in 0..n { mut r[at + k] = piece[k] }
        mut at = at + n
    }
    free(piece)
}

// Whether the bytes have "Exif" in them.
fn has_exif(b: [u8]) (yes: bool)
{
    mut yes = false
    let i: i64 = 0
    while i + 4 <= b.len {
        if b[i] == 'E' && b[i + 1] == 'x' && b[i + 2] == 'i' && b[i + 3] == 'f' {
            mut yes = true
            return
        }
        mut i = i + 1
    }
}

fn picked(n: i64)
{
    show(__str_cat("picked: ", str_of_int(n)))
    for i in 0..n {
        let b: [u8] = file_bytes(i)
        let hex: [u8] = make([u8], 64)
        let e: i64 = sha256_hex(b, hex)
        show(__str_cat(__str_cat(ios_file_name(i), __str_cat(" ", str_of_int(b.len))),
            __str_cat(" ", str_from(hex))))
        show(__str_cat("Exif in the file: ", str_of_int(i64(has_exif(b)))))
    }
    // what goes to others: item 0 made anew
    let p: *IosPicked = make(IosPicked)
    if n > 0 && ios_picked(0, p) && p.kind == 1 {
        ios_picture_open(0, 0, |ok| {
            let (w, h) = ios_picture_size()
            let rgba: [u8] = make([u8], w * h * 4)
            if ok == 1 && ios_picture_rgba(rgba) {
                ios_jpeg(rgba, w, h, 80, |made| {
                    let j: [u8] = ios_answer_data()
                    if has_exif(j) {
                        show("made anew: Exif")
                    } else {
                        show("made anew: no Exif")
                    }
                })
            }
        })
    }
}

fn main() (r: i64)
{
    mut r = 0
    mut g_out = ios_new("column")
    ios_style(g_out, "align", "leading")
    let pick: i64 = ios_new("button")
    ios_set_text(pick, "Pick")
    ios_on(pick, "tap", |v| ios_pick(3, 0, |n| picked(n)))
    ios_add(ios_root(), pick)
    ios_add(ios_root(), g_out)
}
