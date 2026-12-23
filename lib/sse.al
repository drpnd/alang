// lib/sse.al: server-sent events (the text/event-stream of HTML), read
// and written.
//
// A stream of events is text: lines `field: value`, and an empty line
// ends an event.  An event has a name (the field `event`; "message" when
// there is none) and data (the lines of the field `data`, joined with a
// line feed).  An answer of a model that comes as it is written is such
// a stream (lib/llmc.al), and so is what a page reads with EventSource.
//
// Reading.  An Sse takes the bytes of the stream as they come, in pieces
// of any size, and gives the events that are whole:
//
//   let s = Sse::new()
//   ...
//   s.feed(bytes)                        // what came from the connection
//   while s.next() {
//       if s.is("message") { ... s.data() ... }
//   }
//   s.free()
//
// s.name() and s.data() are the event that next found; they are good
// until the next call of next.  A line may end with LF, CR LF or CR, a
// line that starts with ":" is a comment, the fields `id` and `retry`
// are kept (s.id(), s.retry), other fields are left out, and an event
// that has no data line is none (HTML, "Server-sent events").  What
// stands behind the last empty line when the stream ends is not an
// event.
//
// Writing.  sse_put(b, name, data) adds an event to the buffer b, a
// `data:` line for every line of the data:
//
//   sse_put(http_scratch(c), "delta", str_bytes("{\"text\":\"Hi\"}"))
//
// Import it as import "lib/sse.al" (it imports lib/buf.al).

import "lib/buf.al"

const SSE_MAX_LINE = 16777216       // a line of more bytes ends the stream: sse.broken

struct Sse {
    inb: Buf,           // the bytes fed that are not read yet
    at: i64,            // how far inb is read
    cr: bool,           // the last line ended with CR: an LF that follows is its end too
    first: bool,        // nothing was read yet (a byte order mark may come)
    ev_name: Buf,       // the event that is being read: its name
    ev_data: Buf,       //   its data
    ev_has: bool,       //   it has a data line
    out_name: Buf,      // the event that next gave
    out_data: Buf,
    last_id: Buf,       // the last id that a stream gave
    retry: i64,         // the last `retry` (milliseconds), or -1
    broken: bool        // a line was too long: nothing more is read
}

impl Sse {
    fn new() (r: *Sse) {
        mut r = make(Sse)
        mut r.first = true
        mut r.retry = -1
    }

    // More bytes of the stream.
    fn feed(self: *Sse, bytes: [u8]) {
        if !self.broken {
            buf_add(&self.inb, bytes)
        }
    }

    // The field of one line: its name is s[0..colon], its value s[v..].
    fn field(self: *Sse, s: [u8]) {
        let colon: i64 = 0
        while colon < s.len && s[colon] != ':' {
            mut colon = colon + 1
        }
        if colon == 0 && s.len > 0 { return }           // a comment
        let v: i64 = colon + 1
        if v < s.len && s[v] == ' ' { mut v = v + 1 }
        if v > s.len { mut v = s.len }
        let name: [u8] = s[0..colon]
        let value: [u8] = s[v..]
        if sse_is(name, "data") {
            if self.ev_has { buf_byte(&self.ev_data, '\n') }
            buf_add(&self.ev_data, value)
            mut self.ev_has = true
        } else if sse_is(name, "event") {
            buf_clear(&self.ev_name)
            buf_add(&self.ev_name, value)
        } else if sse_is(name, "id") {
            // an id with a zero byte is left out
            let zero: bool = false
            for c in value {
                if c == 0 { mut zero = true }
            }
            if !zero {
                buf_clear(&self.last_id)
                buf_add(&self.last_id, value)
            }
        } else if sse_is(name, "retry") {
            let n: i64 = 0
            let digits: bool = value.len > 0 && value.len < 12
            for c in value {
                if c < '0' || c > '9' { mut digits = false }
                mut n = n * 10 + c - '0'
            }
            if digits { mut self.retry = n }
        }
    }

    // The next whole event: true when there is one (name, data).
    fn next(self: *Sse) (r: bool) {
        mut r = false
        while !r && !self.broken {
            let s: [u8] = buf_view(&self.inb)
            let i: i64 = self.at
            if self.first && s.len - i >= 3 {
                // a byte order mark at the start is no part of the first line
                if s[i] == 239 && s[i + 1] == 187 && s[i + 2] == 191 {
                    mut i = i + 3
                    mut self.at = i
                }
            }
            if self.cr && i < s.len {
                if s[i] == '\n' {
                    mut i = i + 1
                    mut self.at = i
                }
                mut self.cr = false
            }
            let end: i64 = i
            while end < s.len && s[end] != '\n' && s[end] != '\r' {
                mut end = end + 1
            }
            if end == s.len {
                // no whole line: wait for more (what is read goes)
                if self.first && s.len - i < 3 && s.len > i && s[i] == 239 {
                    return                      // it may be the mark
                }
                if s.len - self.at > SSE_MAX_LINE { mut self.broken = true }
                if self.at > 0 {
                    buf_drop(&self.inb, self.at)
                    mut self.at = 0
                }
                return
            }
            mut self.first = false
            if s[end] == '\r' { mut self.cr = true }
            mut self.at = end + 1
            if end == i {
                // an empty line: the event is whole
                if self.ev_has {
                    buf_clear(&self.out_name)
                    buf_add(&self.out_name, buf_view(&self.ev_name))
                    buf_clear(&self.out_data)
                    buf_add(&self.out_data, buf_view(&self.ev_data))
                    mut r = true
                }
                buf_clear(&self.ev_name)
                buf_clear(&self.ev_data)
                mut self.ev_has = false
            } else {
                self.field(s[i..end])
            }
        }
    }

    // The name of the event that next gave: "message" when the stream
    // named none.
    fn name(self: *Sse) (r: [u8]) {
        mut r = buf_view(&self.out_name)
        if r.len == 0 { mut r = view([u8], "message", 7) }
    }

    // true when that name is w.
    fn is(self: *Sse, w: string) (r: bool) {
        mut r = sse_is(self.name(), w)
    }

    // Its data: the data lines, with a line feed between two of them.
    fn data(self: *Sse) (r: [u8]) {
        mut r = buf_view(&self.out_data)
    }

    // The last id that the stream gave (empty when it gave none).
    fn id(self: *Sse) (r: [u8]) {
        mut r = buf_view(&self.last_id)
    }

    // As new, for another stream; the room stays.
    fn reset(self: *Sse) {
        buf_clear(&self.inb)
        buf_clear(&self.ev_name)
        buf_clear(&self.ev_data)
        buf_clear(&self.out_name)
        buf_clear(&self.out_data)
        buf_clear(&self.last_id)
        mut self.at = 0
        mut self.cr = false
        mut self.first = true
        mut self.ev_has = false
        mut self.retry = -1
        mut self.broken = false
    }

    // Gives the memory back; self must not be used afterwards.
    fn free(self: *Sse) {
        buf_free(&self.inb)
        buf_free(&self.ev_name)
        buf_free(&self.ev_data)
        buf_free(&self.out_name)
        buf_free(&self.out_data)
        buf_free(&self.last_id)
        free(self)
    }
}

// true when the bytes t are the string w.
fn sse_is(t: [u8], w: string) (r: bool) {
    mut r = str_len(w) == t.len
    let i: i64 = 0
    while r && i < t.len {
        if t[i] != str_at(w, i) { mut r = false }
        mut i = i + 1
    }
}

// An event at the end of the buffer b: its name (none for "": the event
// is a "message" then) and its data, a `data:` line for every line of it.
// 1, or 0 without memory.
fn sse_put(b: *Buf, name: string, data: [u8]) (r: i64) {
    mut r = 1
    if str_len(name) > 0 {
        mut r = buf_str(b, "event: ")
        mut r = buf_str(b, name)
        mut r = buf_byte(b, '\n')
    }
    let i: i64 = 0
    let go: bool = true
    while go {
        let end: i64 = i
        while end < data.len && data[end] != '\n' && data[end] != '\r' {
            mut end = end + 1
        }
        mut r = buf_str(b, "data: ")
        mut r = buf_add(b, data[i..end])
        mut r = buf_byte(b, '\n')
        if end < data.len && data[end] == '\r' && end + 1 < data.len && data[end + 1] == '\n' {
            mut end = end + 1
        }
        mut i = end + 1
        if i > data.len { mut go = false }
    }
    mut r = buf_byte(b, '\n')
}

// A comment line (": text"), which a server sends so that a connection
// that says nothing for long stays open.
fn sse_comment(b: *Buf, text: string) (r: i64) {
    mut r = buf_str(b, ": ")
    mut r = buf_str(b, text)
    mut r = buf_str(b, "\n\n")
}
