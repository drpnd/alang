// Notes: a web app that shows and changes the list of notes of the server
// examples/net/notes_server.al, which also serves this page.
//
//   bash examples/web/build.sh --app notes OUT
//   notes_server 8080 127.0.0.1 OUT      (then open http://127.0.0.1:8080)
//
// The list comes over a WebSocket, at once and after every change, also
// a change of another page or of the iOS app examples/ios/notes.al, so
// every window shows the same.  A new note is a POST, a note that goes a
// DELETE (web_request).

import "lib/web.al"
import "examples/net/notes_list.al"

let g_field: i64 = 0        // elements: where a note is written,
let g_rows: i64 = 0         //   the list,
let g_state: i64 = 0        //   and the line that says how it stands

// The list as the server sent it, as rows of the page.
fn show() {
    web_clear(g_rows)
    for i in 0..g_list_count {
        let row: i64 = web_new("li")
        let text: i64 = web_new("span")
        web_set_text(text, g_list[i].text)
        web_add(row, text)
        let gone: i64 = web_new("button")
        web_set_text(gone, "Delete")
        // the button knows its note by an attribute
        web_set(gone, "data-id", str_of_int(g_list[i].id))
        web_on(gone, "click", remove)
        web_add(row, gone)
        web_add(g_rows, row)
    }
    if g_list_count == 0 {
        web_set_text(g_state, "No notes yet.")
    } else if g_list_count == 1 {
        web_set_text(g_state, "1 note, live from the server.")
    } else {
        web_set_text(g_state, str_cat(str_of_int(g_list_count), " notes, live from the server."))
    }
}

// The button of a note was pressed: the server takes the note out, and
// the new list comes over the WebSocket.
fn remove(button: i64) {
    let none: [u8] = make([u8], 1)
    web_request("DELETE", str_cat("/notes/", web_get(button, "data-id")), "", none[0..0], |status| {
        if status != 204 && status != 404 { web_set_text(g_state, "The server did not take the note out.") }
    })
}

// What is in the field becomes a note.
fn add(e: i64) {
    let text: string = web_value(g_field)
    if str_len(text) == 0 { return }
    web_request("POST", "/notes", "Content-Type: text/plain; charset=utf-8", str_bytes(text), |status| {
        if status == 201 {
            web_set_value(g_field, "")
        } else {
            web_set_text(g_state, "The server did not take the note (at most 500 bytes).")
        }
    })
}

// The address of the WebSocket of the server that the page came from:
// "http://host:8080/index.html" gives "ws://host:8080/live".
fn live_url() (r: string) {
    let page: string = web_url()
    let end: i64 = str_find(page, "/", str_find(page, "://", 0) + 3)
    if end < 0 { mut end = str_len(page) }
    mut r = str_cat(str_cat("ws", str_part(page, 4, end)), "/live")
}

// Listen to the server; when the connection ends, try again in a while.
fn listen(t: i64) {
    let ws: i64 = web_ws(live_url(), |w| web_set_text(g_state, "Connected."), |w| {
        let json: [u8] = web_message()
        if notes_read(json) >= 0 { show() }
        free(json)
    }, |w| {
        web_set_text(g_state, "No connection to the server. Trying again ...")
        let timer: i64 = web_after(2000, listen)
    })
}

fn main() (r: i64) {
    let page: i64 = web_find("main")
    let title: i64 = web_new("h1")
    web_set_text(title, "Notes")
    web_add(page, title)

    let line: i64 = web_new("div")
    web_class(line, "new", true)
    mut g_field = web_new("input")
    web_set(g_field, "placeholder", "A new note")
    web_set(g_field, "maxlength", "200")
    web_add(line, g_field)
    let button: i64 = web_new("button")
    web_set_text(button, "Add")
    web_on(button, "click", add)
    web_add(line, button)
    web_add(page, line)
    web_on(g_field, "keydown", |e| {
        if str_eq(web_key(), "Enter") { add(e) }
    })

    mut g_rows = web_new("ul")
    web_add(page, g_rows)
    mut g_state = web_new("p")
    web_set_text(g_state, "Connecting ...")
    web_add(page, g_state)
    web_focus(g_field)
    listen(0)
    mut r = 0
}
