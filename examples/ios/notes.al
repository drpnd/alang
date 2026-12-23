// Notes: an iOS app that shows and changes the list of notes of the server
// examples/net/notes_server.al, as the web app examples/web/notes.al does.
//
//   notes_server 8080                           (on the Mac)
//   bash examples/ios/build.sh --app notes      (in the simulator)
//
// In the simulator 127.0.0.1 is the Mac.  On an iPhone, start the server
// for the network (notes_server 8080 0.0.0.0) and write the address of the
// Mac into the field at the bottom (http://192.168.1.5:8080); the app
// keeps it.  The app is built with --local, since the server speaks no
// TLS (ios/alang-app.sh).
//
// The list comes over a WebSocket, at once and after every change of any
// app or page (ios_ws); a new note is a POST and a row that is swiped away
// a DELETE (ios_request).  The list is read by the code that the web app
// uses too (examples/net/notes_list.al).

import "lib/ios.al"
import "examples/net/notes_list.al"

let g_new: i64 = 0          // views: the field for a new note,
let g_rows: i64 = 0         //   the list,
let g_state: i64 = 0        //   the line that says how it stands,
let g_server: i64 = 0       //   and the field with the address of the server
let g_ws: i64 = 0           // the WebSocket to the server, 0 for none
let g_row_view: [i64]       // the rows of the list
let g_row_id: [i64]         //   and the note of each

// A new view of a kind in parent.
fn add(parent: i64, kind: string) (r: i64) {
    mut r = ios_new(kind)
    ios_add(parent, r)
}

// The address of the server with path behind it.
fn at(path: string) (r: string) {
    mut r = str_cat(ios_text(g_server), path)
}

// The list as the server sent it, as rows.
fn show() {
    ios_clear(g_rows)
    if g_list_count > g_row_view.len {
        mut g_row_view = make([i64], g_list_count + 16)
        mut g_row_id = make([i64], g_list_count + 16)
    }
    for i in 0..g_list_count {
        let row: i64 = add(g_rows, "text")
        ios_set_text(row, g_list[i].text)
        mut g_row_view[i] = row
        mut g_row_id[i] = g_list[i].id
    }
    if g_list_count == 0 {
        ios_set_text(g_state, "No notes yet.")
    } else {
        ios_set_text(g_state, "Swipe a note to the left to delete it.")
    }
}

// What is in the field becomes a note; the new list comes over the
// WebSocket.
fn add_note() {
    let text: string = ios_text(g_new)
    if str_len(text) == 0 { return }
    ios_request("POST", at("/notes"), "Content-Type: text/plain; charset=utf-8", str_bytes(text), |status| {
        if status == 201 {
            ios_set_text(g_new, "")
        } else if status == 0 {
            ios_set_text(g_state, "No answer from the server.")
        } else {
            ios_set_text(g_state, "The server did not take the note (at most 500 bytes).")
        }
    })
}

// A row was swiped away: its note goes at the server too.
fn remove_row(row: i64) {
    let none: [u8] = make([u8], 1)
    for i in 0..g_list_count {
        if g_row_view[i] == row {
            ios_request("DELETE", at(str_cat("/notes/", str_of_int(g_row_id[i]))), "", none[0..0], |status| {
                if status == 0 { ios_set_text(g_state, "No answer from the server.") }
            })
        }
    }
    ios_remove(row)
}

// Listen to the server at the address of the field, which the app keeps;
// when the connection ends, try again in a while.
fn listen() {
    let base: string = ios_text(g_server)
    ios_save("server", base)
    if g_ws != 0 { ios_ws_close(g_ws) }
    ios_set_text(g_state, "Connecting ...")
    // "http://host:8080" becomes "ws://host:8080/live"
    mut g_ws = ios_ws(str_cat(str_cat("ws", str_part(base, 4, str_len(base))), "/live"), |w| {
        ios_set_text(g_state, "Connected.")
    }, |w| {
        // the bytes are the host's for this call: notes_read copies the
        // texts
        if w == g_ws && notes_read(ios_message()) >= 0 { show() }
    }, |w| {
        // (not the end of a connection that listen itself has closed)
        if w == g_ws {
            mut g_ws = 0
            ios_set_text(g_state, "No connection to the server. Trying again ...")
            ios_after(3000, |t| {
                if g_ws == 0 { listen() }
            })
        }
    })
}

fn main() (r: i64) {
    ios_set_title("Notes")
    let screen: i64 = ios_root()
    ios_style(screen, "padding", "0")

    let top: i64 = add(screen, "row")
    ios_style(top, "padding", "16")
    mut g_new = add(top, "field")
    ios_set_label(g_new, "A new note")
    ios_on(g_new, "submit", |v| add_note())
    let button: i64 = add(top, "button")
    ios_set_text(button, "Add")
    ios_on(button, "tap", |v| add_note())

    mut g_rows = add(screen, "list")
    ios_style(g_rows, "list", "plain")
    ios_on(g_rows, "delete", remove_row)

    let bottom: i64 = add(screen, "column")
    ios_style(bottom, "padding", "16")
    mut g_state = add(bottom, "text")
    ios_style(g_state, "font", "caption")
    ios_style(g_state, "color", "gray")
    let where: i64 = add(bottom, "row")
    mut g_server = add(where, "field")
    ios_set_label(g_server, "The address of the server")
    let saved: string = ios_load("server")
    if str_len(saved) > 0 {
        ios_set_text(g_server, saved)
    } else {
        ios_set_text(g_server, "http://127.0.0.1:8080")
    }
    ios_on(g_server, "submit", |v| listen())
    let connect: i64 = add(where, "button")
    ios_set_text(connect, "Connect")
    ios_on(connect, "tap", |v| listen())

    mut g_row_view = make([i64], 16)
    mut g_row_id = make([i64], 16)
    listen()
    mut r = 0
}
