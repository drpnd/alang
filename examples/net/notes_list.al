// examples/net/notes_list.al: the list of notes as examples/net/
// notes_server.al sends it, for the programs that show it: the web app
// examples/web/notes.al and the iOS app examples/ios/notes.al read it
// with the same code.
//
//   let n: i64 = notes_read(json)       // [{"id":1,"text":"Buy milk"}, ...]
//   for i in 0..n { g_list[i].id, g_list[i].text }
//
// Import it as import "examples/net/notes_list.al".

import "lib/json.al"
import "lib/str.al"

struct NoteItem {
    id: i64,
    text: string
}

let g_list: [NoteItem]      // the notes that notes_read found last,
let g_list_count: i64 = 0   //   the first g_list_count of them

// Read the list of the JSON text: how many notes it has, which are in
// g_list then, or -1 when the text is not such a list (g_list stays as
// it was).
fn notes_read(json: [u8]) (r: i64) {
    let tape: [i64] = make([i64], json_tape_words(json.len))
    mut r = -1
    if json_parse(json, tape) > 0 && json_kind(tape, 0) == JSON_ARRAY {
        // the texts of the list before are given back
        for i in 0..g_list_count {
            str_free(g_list[i].text)
        }
        let count: i64 = json_count(tape, 0)
        if count > g_list.len {
            if g_list.len > 0 { free(g_list) }
            mut g_list = make([NoteItem], count + 16)
        }
        for i in 0..count {
            let note: i64 = json_item(tape, 0, i)
            let text: i64 = json_member(json, tape, note, "text")
            let bytes: [u8] = make([u8], json_str_max(tape, text) + 1)
            let n: i64 = json_str(json, tape, text, bytes)
            if n < 0 { mut n = 0 }
            mut g_list[i].id = json_int(json, tape, json_member(json, tape, note, "id"))
            mut g_list[i].text = str_from(bytes[0..n])
            free(bytes)
        }
        mut g_list_count = count
        mut r = count
    }
    free(tape)
}
