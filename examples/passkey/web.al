// examples/passkey/web.al: a page that makes an account with a passkey
// and signs in with it, on the server examples/passkey/server.al, which
// also serves the page.
//
//   bash examples/passkey/build.sh OUT
//   OUT/passkey_server 8080 --site OUT/site     (then open http://localhost:8080)
//
// The server makes the options of each step (lib/passkey.al), the
// browser asks the user (web_passkey_create, web_passkey_get of
// lib/web.al), and the server checks the answer.  When the browser
// offers passkeys in autofill, the field of the name offers them as soon
// as the page is there.

import "lib/web.al"
import "lib/json.al"
import "lib/str.al"

let g_name: i64 = 0         // elements: the field of the name,
let g_state: i64 = 0        //   the line that says how it stands,
let g_out: i64 = 0          //   the part for those signed out,
let g_in: i64 = 0           //   and the part for those signed in
let g_who: i64 = 0
let g_token: string = ""    // the session, "" when signed out
let g_autofill: bool = false

fn say(text: string) {
    web_set_text(g_state, text)
}

// The member name of the JSON of the answer, as a string ("" when it has
// none).
fn member(name: string) (r: string) {
    mut r = ""
    let s: [u8] = str_bytes(web_answer())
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

fn none() (r: [u8]) {
    mut r = view([u8], 0, 0)
}

fn bearer() (r: string) {
    mut r = ""
    if str_len(g_token) > 0 { mut r = str_cat("Authorization: Bearer ", g_token) }
}

// The answer of the server to POST /register or /login: signed in, or why
// not.
fn finished(status: i64) {
    if status != 200 {
        say(str_cat("The server said no: ", member("error")))
        listen(0)
        return
    }
    mut g_token = member("token")
    let n: string = member("passkeys")
    web_set_text(g_who, str_cat(str_cat(str_cat("Signed in as ", member("user")), ", with passkeys: "), n))
    web_style(g_out, "display", "none")
    web_style(g_in, "display", "block")
    say("")
}

// The answer of the browser goes to the server at path.
fn send(path: string) (r: i64) {
    web_request("POST", path, "Content-Type: application/json", str_bytes(web_answer()), finished)
    mut r = 0
}

// A new account with a passkey, or a passkey more when signed in.
fn create(e: i64) {
    let name: string = web_value(g_name)
    if str_len(g_token) == 0 && str_len(name) == 0 {
        say("Write a name first.")
        return
    }
    say("Asking the server ...")
    web_request("POST", "/register/options", bearer(), str_bytes(name), |status| {
        if status != 200 {
            say(str_cat("The server said no: ", member("error")))
            return
        }
        say("Your browser asks you now ...")
        web_passkey_create(web_answer(), |ok| {
            if ok == 1 {
                say("Checking the new passkey ...")
                send("/register")
            } else {
                say(str_cat("No passkey: ", web_answer()))
            }
        })
    })
}

// Sign in: with the passkey of the name when one is written, else any
// passkey of the site.
fn sign_in(e: i64) {
    say("Asking the server ...")
    web_request("POST", "/login/options", "", str_bytes(web_value(g_name)), |status| {
        if status != 200 {
            say(str_cat("The server said no: ", member("error")))
            return
        }
        say("Your browser asks you now ...")
        web_passkey_get(web_answer(), false, |ok| {
            if ok == 1 {
                say("Checking ...")
                send("/login")
            } else {
                say(str_cat("Not signed in: ", web_answer()))
                listen(0)
            }
        })
    })
}

// The passkeys of the site in the autofill of the field of the name, for
// as long as the page is there and nobody is signed in.
fn listen(t: i64) {
    if !g_autofill || str_len(g_token) > 0 { return }
    web_request("POST", "/login/options", "", none(), |status| {
        if status == 200 {
            web_passkey_get(web_answer(), true, |ok| {
                if ok == 1 {
                    say("Checking ...")
                    send("/login")
                }
                // AbortError: a button of the page asked instead
            })
        }
    })
}

fn sign_out(e: i64) {
    mut g_token = ""
    // nobody is named any more, in the part of the page that is hidden too
    web_set_text(g_who, "")
    web_style(g_in, "display", "none")
    web_style(g_out, "display", "block")
    say("Signed out.")
    listen(0)
}

fn button(parent: i64, text: string, f: i64) (r: i64) {
    mut r = web_new("button")
    web_set_text(r, text)
    web_on(r, "click", f)
    web_add(parent, r)
}

fn main() (r: i64) {
    let page: i64 = web_find("main")
    let title: i64 = web_new("h1")
    web_set_text(title, "Passkeys")
    web_add(page, title)

    mut g_out = web_new("div")
    let label: i64 = web_new("label")
    web_set_text(label, "Name")
    web_set(label, "for", "name")
    web_add(g_out, label)
    mut g_name = web_new("input")
    web_set(g_name, "id", "name")
    web_set(g_name, "autocomplete", "username webauthn")
    web_set(g_name, "maxlength", "64")
    web_add(g_out, g_name)
    let row: i64 = web_new("div")
    web_class(row, "buttons", true)
    let b1: i64 = button(row, "Create a passkey", create)
    web_set(b1, "id", "create")
    let b2: i64 = button(row, "Sign in with a passkey", sign_in)
    web_set(b2, "id", "signin")
    web_add(g_out, row)
    web_add(page, g_out)

    mut g_in = web_new("div")
    web_style(g_in, "display", "none")
    mut g_who = web_new("p")
    web_set(g_who, "id", "who")
    web_add(g_in, g_who)
    let row2: i64 = web_new("div")
    web_class(row2, "buttons", true)
    let b3: i64 = button(row2, "Add a passkey on this device", create)
    web_set(b3, "id", "add")
    let b4: i64 = button(row2, "Sign out", sign_out)
    web_set(b4, "id", "signout")
    web_add(g_in, row2)
    web_add(page, g_in)

    mut g_state = web_new("p")
    web_set(g_state, "id", "state")
    web_set(g_state, "role", "status")
    web_add(page, g_state)

    web_passkey_ready(|bits| {
        if bits == 0 {
            say("This browser has no passkeys, or the page is not https (or localhost).")
        } else {
            mut g_autofill = (bits & 4) != 0
            listen(0)
        }
    })
    mut r = 0
}
