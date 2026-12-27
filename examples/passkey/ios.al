// examples/passkey/ios.al: the iOS app of examples/passkey/server.al, the
// page examples/passkey/web.al for iOS: an account with a passkey, and
// signing in with it (ios_passkey_create, ios_passkey_get of lib/ios.al).
//
// iOS gives the passkeys of a domain only to an app that the domain
// names, so the server is at a domain of the world over HTTPS, and:
//
//   - the app has the entitlement webcredentials:DOMAIN
//     (bash examples/passkey/build.sh --ios --domain DOMAIN), and is
//     signed by a team (Xcode, for a device);
//   - the server says so: passkey_server PORT --rp DOMAIN --origin
//     https://DOMAIN --app TEAMID.org.alang.passkey, behind HTTPS.
//
// The address of the server is written in the app, which keeps it.

import "lib/ios.al"
import "lib/json.al"
import "lib/str.al"

let g_body: i64 = 0         // views: what changes when one signs in,
let g_server: i64 = 0       //   the address of the server,
let g_name: i64 = 0         //   the name,
let g_state: i64 = 0        //   and the line that says how it stands
let g_token: string = ""    // the session, "" when signed out
let g_autofill: bool = false

fn say(text: string) {
    ios_set_text(g_state, text)
}

// The member name of the JSON of the answer as a string ("" for none).
fn member(name: string) (r: string) {
    mut r = ""
    let s: [u8] = str_bytes(ios_answer())
    let tape: [i64] = make([i64], json_tape_words(s.len))
    if json_parse(s, tape) > 0 {
        let n: i64 = json_member(s, tape, 0, name)
        if json_kind(tape, n) == JSON_STRING {
            let out: [u8] = make([u8], json_str_max(tape, n) + 1)
            let k: i64 = json_str(s, tape, n, out)
            if k > 0 { mut r = str_from(out[0..k]) }
            free(out)
        } else if json_kind(tape, n) == JSON_NUMBER {
            mut r = str_of_int(json_int(s, tape, n))
        }
    }
    free(tape)
}

// The address of a path of the server: "https://example.org" and
// "/login" give "https://example.org/login".
fn url(path: string) (r: string) {
    let base: string = ios_load("server")
    while str_ends(base, "/") {
        mut base = str_part(base, 0, str_len(base) - 1)
    }
    mut r = str_cat(base, path)
}

// The address in its field, kept for the next start (and for url).
fn keep_server() {
    if str_len(ios_text(g_server)) > 0 { ios_save("server", ios_text(g_server)) }
}

fn headers() (r: string) {
    mut r = "Content-Type: application/json"
    if str_len(g_token) > 0 { mut r = str_cat("Content-Type: application/json\nAuthorization: Bearer ", g_token) }
}

fn finished(status: i64) {
    if status != 200 {
        say(str_cat("The server said no: ", member("error")))
        listen(0)
        return
    }
    mut g_token = member("token")
    show_in(str_cat(str_cat(str_cat("Signed in as ", member("user")), ", with passkeys: "), member("passkeys")))
    say("")
}

fn send(path: string) (r: i64) {
    ios_request("POST", url(path), headers(), str_bytes(ios_answer()), finished)
    mut r = 0
}

fn create(v: i64) {
    let name: string = ""
    if str_len(g_token) == 0 {
        mut name = ios_text(g_name)
        keep_server()
    }
    if str_len(g_token) == 0 && str_len(name) == 0 {
        say("Write a name first.")
        return
    }
    say("Asking the server ...")
    ios_request("POST", url("/register/options"), headers(), str_bytes(name), |status| {
        if status != 200 {
            say(str_cat("The server said no: ", member("error")))
            return
        }
        ios_passkey_create(ios_answer(), |ok| {
            if ok == 1 {
                say("Checking the new passkey ...")
                send("/register")
            } else {
                say(str_cat("No passkey: ", ios_answer()))
            }
        })
    })
}

fn sign_in(v: i64) {
    keep_server()
    ios_passkey_cancel()
    say("Asking the server ...")
    ios_request("POST", url("/login/options"), "", str_bytes(ios_text(g_name)), |status| {
        if status != 200 {
            say(str_cat("The server said no: ", member("error")))
            return
        }
        ios_passkey_get(ios_answer(), false, |ok| {
            if ok == 1 {
                say("Checking ...")
                send("/login")
            } else {
                say(str_cat("Not signed in: ", ios_answer()))
            }
        })
    })
}

// The passkeys of the site above the keyboard of the field of the name.
fn listen(t: i64) {
    if !g_autofill || str_len(g_token) > 0 { return }
    keep_server()
    if str_len(ios_load("server")) == 0 { return }
    ios_request("POST", url("/login/options"), "", view([u8], 0, 0), |status| {
        if status == 200 {
            ios_passkey_get(ios_answer(), true, |ok| {
                if ok == 1 {
                    say("Checking ...")
                    send("/login")
                }
            })
        }
    })
}

fn sign_out(v: i64) {
    mut g_token = ""
    show_out()
    say("Signed out.")
    listen(0)
}

fn button(parent: i64, text: string, f: i64) (r: i64) {
    mut r = ios_new("button")
    ios_set_text(r, text)
    ios_on(r, "tap", f)
    ios_add(parent, r)
}

// The views for those signed out: the server, the name, two buttons.
fn show_out() {
    ios_clear(g_body)
    mut g_server = ios_new("field")
    ios_set_label(g_server, "https://example.org")
    ios_style(g_server, "content", "url")
    ios_set_text(g_server, ios_load("server"))
    ios_on(g_server, "submit", listen)
    ios_add(g_body, g_server)
    mut g_name = ios_new("field")
    ios_set_label(g_name, "Name")
    ios_style(g_name, "content", "username")
    ios_add(g_body, g_name)
    button(g_body, "Create a passkey", create)
    button(g_body, "Sign in with a passkey", sign_in)
}

// The views for those signed in.
fn show_in(who: string) {
    ios_clear(g_body)
    let text: i64 = ios_new("text")
    ios_set_text(text, who)
    ios_add(g_body, text)
    button(g_body, "Add a passkey", create)
    button(g_body, "Sign out", sign_out)
}

fn main() (r: i64) {
    ios_set_title("Passkeys")
    mut g_body = ios_new("column")
    ios_add(ios_root(), g_body)
    show_out()
    mut g_state = ios_new("text")
    ios_style(g_state, "color", "gray")
    ios_add(ios_root(), g_state)
    ios_passkey_ready(|bits| {
        mut g_autofill = (bits & 4) != 0
        if (bits & 2) == 0 { say("This device has no code: iOS makes passkeys only with one.") }
        listen(0)
    })
    mut r = 0
}
