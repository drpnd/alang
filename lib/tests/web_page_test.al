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

import "lib/web.al"
import "lib/str.al"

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

fn main() (r: i64)
{
    let mode = param("mode")
    if str_eq(mode, "prf") {
        prf()
    } else if str_eq(mode, "key") {
        key()
    } else {
        show("#state", format("no such mode: {mode}"))
    }
    mut r = 0
}
