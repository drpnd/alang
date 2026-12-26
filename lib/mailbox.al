// lib/mailbox.al: mail kept in files on the disk: mbox (and MMDF), Maildir
// with the folders of Maildir++, and MH; read, written and changed the way
// other programs on the same files do it (mutt, Dovecot, procmail, nmh,
// Python's mailbox), so that they can go on with them.
//
//   import "lib/mailbox.al"
//
//   // mbox: one file, a line "From " in front of each message
//   mbox_append("ann.mbox", MBOX_RD, "bob@example.net", time_now_s(), msg)
//   let m = mbox_load("ann.mbox", MBOX_RD)       // 0 when it cannot be read
//   for i in 0..mbox_count(m) {
//       let b = make(Buf)
//       mbox_message(m, i, b)                     // the message, unquoted
//       mbox_sender(m, i)                         // "bob@example.net"
//   }
//   mbox_free(m)
//
//   // Maildir: a directory, a file for each message
//   maildir_make("Maildir")
//   let name = maildir_deliver("Maildir", msg, "")     // into new/
//   let md = maildir_scan("Maildir")              // or maildir_sync: with UIDs
//   for i in 0..maildir_count(md) {
//       let text = maildir_read(md, i)            // the bytes, free(text)
//       maildir_flags(md, i)                      // "RS": replied, seen
//       maildir_set_flags(md, i, str_bytes("S"))  // moves it to cur/
//   }
//   maildir_free(md)
//   maildir_make(maildir_folder("Maildir", "Sent"))   // Maildir/.Sent
//
//   // MH: a directory, a file for each message, named by its number
//   let n = mh_add("Mail/inbox", msg)
//   let nums = mh_list("Mail/inbox")              // [i64], in order
//   mh_seq_add("Mail/inbox", "unseen", n)         // .mh_sequences
//
// mbox.  The messages follow each other in one file, each behind a line
// "From SENDER DATE" (the date as asctime writes it, in UTC), each ended
// by an empty line.  A line of a message that starts with "From " would
// start a new one, so a writer puts a ">" in front.  There are ways of
// doing that, and the reader must know which one wrote the file:
//
//   MBOX_RD    mboxrd: a line that starts with ">" any number of times and
//              "From " gets one more ">", which a reader takes away again,
//              so every message comes back as it was (mutt, Dovecot)
//   MBOX_O     mboxo: only "From " gets a ">", and a reader takes nothing
//              away (Python's mailbox, older programs): ">From " in a
//              message comes back as it is, but a "From " too as ">From "
//   MBOX_CL    mboxcl2: a field Content-Length says how long the body is,
//              and nothing is quoted (System V); a reader that finds no
//              right Content-Length goes by the lines "From "
//   MBOX_MMDF  MMDF: each message between two lines of four bytes 1, with
//              a line "From " after the first and an empty line before
//              the second, as Python writes them, and nothing quoted
//
// A message is any line "From " at the start of the file or of a line (as
// Python reads them; RD and O); its lines end in LF in the file (CR LF of
// a message is written as LF).  mbox_append takes the locks of procmail
// and mutt first: a file PATH.lock made with O_EXCL (one older than five
// minutes is taken for one that was left behind) and flock on the file;
// mbox_save writes a whole file again under the same locks, for messages
// taken away or changed (a file beside it, then a rename).
//
// Maildir.  A directory with tmp/, new/ and cur/ (D. J. Bernstein's
// format): a message is written into tmp/ under a name of its own, and
// moved into new/ in one step, so no reader ever sees half of one.  The
// name is SECONDS.MMICROSECONDSPPROCESSQCOUNT.HOST,S=SIZE,W=CRLFSIZE (the
// time of delivery, the size, and the size with CR LF at the end of every
// line, as Dovecot writes it: a server of IMAP need not read the file for
// them).  A message that has been seen goes to cur/, with its flags behind
// the name: NAME:2,FLAGS, the flags letters in ASCII order: D draft, F
// flagged, P passed, R replied, S seen, T trashed, and the lower case
// letters of keywords.  Folders are Maildir++: the directory .NAME in the
// one of the box (INBOX), with dots between the names of folders in
// folders (.Lists.alang), each a Maildir with a file maildirfolder.
//
// maildir_sync gives each message a UID, a number that never changes and
// grows with each new message, as a server of IMAP needs them: the list
// of names and their UIDs is the file alang-uidlist in the directory, and
// a change of it is made under flock of alang-uidlist.lock, so that
// several programs may sync at once.  UIDVALIDITY is the time of the
// first sync.
//
// MH.  A directory with a file for each message, named by its number,
// with folders as directories in it; the file .mh_sequences names lists
// of numbers (unseen, flagged, ...), each a line "NAME: 1 3-5 9".
//
// Every function that fails says why in g_mailbox_err.  Every path is a
// string; what a function gives as a string or a slice is new memory of
// the caller's (str_free, free), unless it says it is a view.
//
// Import it as import "lib/mailbox.al" (it imports lib/os.al, lib/buf.al,
// lib/str.al, lib/time.al and lib/vec.al).

import "lib/os.al"
import "lib/buf.al"
import "lib/str.al"
import "lib/time.al"
import "lib/vec.al"

// The kinds of mbox files.
const MBOX_RD = 0
const MBOX_O = 1
const MBOX_CL = 2
const MBOX_MMDF = 3

let g_mailbox_err: string = ""      // why the last failure happened
let g_maildir_host: string = "localhost"   // the HOST of new names
let g_maildir_count: i64 = 0        // the Q of new names

// === Small things ===

// A new string: dir, "/", name.
fn mb_join(dir: string, name: [u8]) (r: string) {
    let n = __str_len(dir)
    let p = __malloc(n + name.len + 2)
    buf_copy(p, dir, n)
    __byte_store(p, n, '/')
    for i in 0..name.len {
        __byte_store(p, n + 1 + i, name[i])
    }
    __byte_store(p, n + 1 + name.len, 0)
    mut r = p
}

// A new string: dir, "/", name.
fn mb_join_str(dir: string, name: string) (r: string) {
    mut r = mb_join(dir, str_bytes(name))
}

// A new slice with the bytes of v.
fn mb_copy(v: [u8]) (r: [u8]) {
    mut r = make([u8], v.len)
    for i in 0..v.len {
        mut r[i] = v[i]
    }
}

// true when the bytes of p from at on begin with the text w.
fn mb_has(p: [u8], at: i64, w: string) (r: bool) {
    let n = __str_len(w)
    mut r = at >= 0 && at + n <= p.len
    let i = 0
    while r && i < n {
        if p[at + i] != __byte_load(w, i) { mut r = false }
        mut i = i + 1
    }
}

// The same in any case (ASCII).
fn mb_has_nocase(p: [u8], at: i64, w: string) (r: bool) {
    let n = __str_len(w)
    mut r = at >= 0 && at + n <= p.len
    let i = 0
    while r && i < n {
        let a = p[at + i]
        let b = __byte_load(w, i)
        if a >= 'A' && a <= 'Z' { mut a = a + 32 }
        if b >= 'A' && b <= 'Z' { mut b = b + 32 }
        if a != b { mut r = false }
        mut i = i + 1
    }
}

// The number written in decimal at p from at on, and in g_mb_next where
// it ends; -1 when there is no digit there.
let g_mb_next: i64 = 0
fn mb_number(p: [u8], at: i64) (r: i64) {
    mut r = -1
    let i = at
    while i < p.len && p[i] >= '0' && p[i] <= '9' && r < 100000000000000 {
        if r < 0 { mut r = 0 }
        mut r = r * 10 + p[i] - '0'
        mut i = i + 1
    }
    mut g_mb_next = i
}

// Where the line that starts at i ends in p: the place of its LF, or p.len.
fn mb_line_end(p: [u8], i: i64) (r: i64) {
    mut r = i
    while r < p.len && p[r] != '\n' {
        mut r = r + 1
    }
}

// The days since 1970-01-01 as the year, month (1 to 12) and day
// (Howard Hinnant's days_from_civil, backwards).
fn mb_civil(days: i64) (y: i64, m: i64, d: i64) {
    let z = days + 719468
    let era = z / 146097
    if z < 0 { mut era = (z - 146096) / 146097 }
    let doe = z - era * 146097
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    mut y = yoe + era * 400
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    mut d = doy - (153 * mp + 2) / 5 + 1
    mut m = mp + 3
    if mp >= 10 { mut m = mp - 9 }
    if m <= 2 { mut y = y + 1 }
    return
}

// The days since 1970-01-01 of a date.
fn mb_days(y: i64, m: i64, d: i64) (r: i64) {
    let yy = y
    if m <= 2 { mut yy = y - 1 }
    let era = yy / 400
    if yy < 0 { mut era = (yy - 399) / 400 }
    let yoe = yy - era * 400
    let mm = m - 3
    if m <= 2 { mut mm = m + 9 }
    let doy = (153 * mm + 2) / 5 + d - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    mut r = era * 146097 + doe - 719468
}

fn mb_two(b: *Buf, v: i64, pad: i64) {
    if v < 10 { buf_byte(b, pad) }
    buf_num(b, v)
}

// The time t (seconds since 1970, UTC) as asctime writes it, at the end
// of b: "Thu Jan  1 00:00:00 1970".
fn mb_asctime(b: *Buf, t: i64) {
    let days = t / 86400
    let secs = t - days * 86400
    if secs < 0 {
        mut days = days - 1
        mut secs = secs + 86400
    }
    let (y, m, d) = mb_civil(days)
    let wd = (days + 4) % 7
    if wd < 0 { mut wd = wd + 7 }
    buf_add(b, str_bytes("SunMonTueWedThuFriSat")[wd * 3..wd * 3 + 3])
    buf_byte(b, ' ')
    buf_add(b, str_bytes("JanFebMarAprMayJunJulAugSepOctNovDec")[(m - 1) * 3..m * 3])
    buf_byte(b, ' ')
    mb_two(b, d, ' ')
    buf_byte(b, ' ')
    mb_two(b, secs / 3600, '0')
    buf_byte(b, ':')
    mb_two(b, (secs / 60) % 60, '0')
    buf_byte(b, ':')
    mb_two(b, secs % 60, '0')
    buf_byte(b, ' ')
    buf_num(b, y)
}

// The time in a date of asctime ("Thu Jan  1 00:00:00 1970", from at on in
// p, with or without the name of the day), in seconds since 1970 UTC, or
// -1 when it is none.
fn mb_parse_asctime(p: [u8], at: i64) (r: i64) {
    mut r = -1
    let i = at
    while i < p.len && p[i] == ' ' { mut i = i + 1 }
    // the day of the week, if it is there
    if i + 4 <= p.len && p[i + 3] == ' ' {
        let names = str_bytes("SunMonTueWedThuFriSat")
        for k in 0..7 {
            if p[i] == names[k * 3] && p[i + 1] == names[k * 3 + 1] && p[i + 2] == names[k * 3 + 2] { mut i = i + 4 }
        }
    }
    while i < p.len && p[i] == ' ' { mut i = i + 1 }
    let month = 0
    if i + 3 <= p.len {
        let names = str_bytes("JanFebMarAprMayJunJulAugSepOctNovDec")
        for k in 0..12 {
            if p[i] == names[k * 3] && p[i + 1] == names[k * 3 + 1] && p[i + 2] == names[k * 3 + 2] { mut month = k + 1 }
        }
    }
    if month == 0 { return }
    mut i = i + 3
    while i < p.len && p[i] == ' ' { mut i = i + 1 }
    let d = mb_number(p, i)
    mut i = g_mb_next
    while i < p.len && p[i] == ' ' { mut i = i + 1 }
    let hh = mb_number(p, i)
    mut i = g_mb_next
    if i >= p.len || p[i] != ':' { return }
    let mi = mb_number(p, i + 1)
    mut i = g_mb_next
    let ss = 0
    if i < p.len && p[i] == ':' {
        mut ss = mb_number(p, i + 1)
        mut i = g_mb_next
    }
    while i < p.len && p[i] == ' ' { mut i = i + 1 }
    let y = mb_number(p, i)
    if d < 1 || d > 31 || hh < 0 || hh > 23 || mi < 0 || mi > 59 || ss < 0 || ss > 60 || y < 1970 { return }
    mut r = mb_days(y, month, d) * 86400 + hh * 3600 + mi * 60 + ss
}

// === Locks ===

// The lock file of path, PATH.lock, made with O_EXCL and holding the
// number of the process and the time: 0, or the error once it has tried
// for ms milliseconds.  A lock file older than five minutes is taken for
// one that a program left behind, and taken away.
fn mb_dotlock(path: string, ms: i64) (r: i64) {
    let lock = str_cat(path, ".lock")
    let until = time_now_ns() + ms * 1000000
    mut r = -1
    while r != 0 {
        let fd = os_create_new_mode(lock, 384)
        if fd >= 0 {
            let b = make(Buf)
            buf_init(b, 64)
            buf_num(b, __os_getpid())
            buf_byte(b, ' ')
            buf_num(b, time_now_s())
            buf_byte(b, '\n')
            os_write_all(fd, buf_view(b))
            os_close(fd)
            buf_free(b)
            free(b)
            mut r = 0
        } else if fd != -17 {
            mut g_mailbox_err = "the lock file cannot be made"
            mut r = fd
        } else {
            // a lock of another program: older than five minutes?
            let old = os_read_file(lock)
            let i = 0
            while i < old.len && old[i] != ' ' { mut i = i + 1 }
            let t = mb_number(old, i + 1)
            free(old)
            if t > 0 && time_now_s() - t > 300 {
                os_remove(lock)
            } else if time_now_ns() > until {
                mut g_mailbox_err = "the mailbox is locked by another program"
                mut r = -35
            } else {
                // a short wait: poll with no descriptor
                let w = __poll(0, 0, 20)
            }
        }
        if r < 0 && r != -1 { break }
    }
    str_free(lock)
}

fn mb_dotunlock(path: string) {
    let lock = str_cat(path, ".lock")
    os_remove(lock)
    str_free(lock)
}

// === mbox and MMDF ===

struct MboxMsg {
    from: i64,      // where its line "From " starts in the data, -1 for none
    start: i64,     // where the message starts (behind that line)
    end: i64        // where it ends (before the empty line or the line of 1s)
}

struct Mbox {
    data: [u8],     // the whole file
    own: bool,      // data is the Mbox's own memory
    kind: i64,
    msgs: *Vec<MboxMsg>
}

// true when line i of p is the line of MMDF: four bytes 1 and its end.
fn mb_mmdf_line(p: [u8], i: i64) (r: bool) {
    mut r = i + 4 <= p.len && p[i] == 1 && p[i + 1] == 1 && p[i + 2] == 1 && p[i + 3] == 1
    if r && i + 4 < p.len && p[i + 4] != '\n' && p[i + 4] != '\r' { mut r = false }
}

// The number of Content-Length in the header that starts at a in p, or
// -1 when it has none.
fn mb_content_length(p: [u8], a: i64) (r: i64) {
    mut r = -1
    let i = a
    let go = true
    while go && i < p.len {
        let e = mb_line_end(p, i)
        if e == i || (e == i + 1 && p[i] == '\r') {
            mut go = false
        } else if mb_has_nocase(p, i, "content-length:") {
            let k = i + 15
            while k < e && (p[k] == ' ' || p[k] == '\t') { mut k = k + 1 }
            mut r = mb_number(p, k)
        }
        mut i = e + 1
    }
}

// Where the body starts in the message that starts at a (behind its
// empty line), or e when it has no body.
fn mb_body_at(p: [u8], a: i64, e: i64) (r: i64) {
    mut r = e
    let i = a
    while i < e {
        let k = mb_line_end(p, i)
        if k == i || (k == i + 1 && p[i] == '\r') {
            mut r = k + 1
            if r > e { mut r = e }
            return
        }
        mut i = k + 1
    }
}

// The messages of the bytes of an mbox file of the kind.  The data stays
// the caller's: it must live as long as the Mbox.
fn mbox_parse(data: [u8], kind: i64) (r: *Mbox) {
    mut r = make(Mbox)
    mut r.data = data
    mut r.kind = kind
    let msgs: *Vec<MboxMsg> = Vec::new()
    mut r.msgs = msgs
    let p = data
    if kind == MBOX_MMDF {
        // between two lines of 1s; the first line after the first one is
        // the line "From " when it starts so
        let i = 0
        while i < p.len {
            let e = mb_line_end(p, i)
            if mb_mmdf_line(p, i) {
                let a = e + 1
                let from = -1
                if mb_has(p, a, "From ") {
                    mut from = a
                    mut a = mb_line_end(p, a) + 1
                }
                if a > p.len { mut a = p.len }
                // the closing line
                let k = a
                let z = -1
                while k < p.len && z < 0 {
                    if mb_mmdf_line(p, k) { mut z = k }
                    mut k = mb_line_end(p, k) + 1
                }
                if z < 0 { mut z = p.len }
                // the end of line before the closing line is its own
                let y = z
                if y > a && p[y - 1] == '\n' { mut y = y - 1 }
                msgs.push(MboxMsg { from: from, start: a, end: y })
                mut e = mb_line_end(p, z)
            }
            mut i = e + 1
        }
        return
    }
    // RD, O and CL: a message at every line "From "
    let i = 0
    let empty = false       // the line before was empty
    let cur = -1            // the message that is open
    while i < p.len {
        let e = mb_line_end(p, i)
        if mb_has(p, i, "From ") && (cur < 0 || kind != MBOX_CL || msgs.get(cur).end < 0 || i >= msgs.get(cur).end) {
            if cur >= 0 {
                let m = msgs.get(cur)
                if m.end < 0 || m.end > i {
                    mut m.end = i
                    if empty { mut m.end = i - 1 }
                    msgs.set(cur, m)
                }
            }
            let a = e + 1
            if a > p.len { mut a = p.len }
            let z = -1
            if kind == MBOX_CL {
                // the body is Content-Length bytes long, when what comes
                // behind it is the end or an empty line and "From "
                let n = mb_content_length(p, a)
                if n >= 0 {
                    let b = mb_body_at(p, a, p.len)
                    let stop = b + n
                    if stop == p.len || (stop + 1 == p.len && p[stop] == '\n') || (stop < p.len && p[stop] == '\n' && mb_has(p, stop + 1, "From ")) || (stop + 1 < p.len && p[stop] == '\n' && p[stop + 1] == '\n') {
                        mut z = stop
                    }
                }
            }
            msgs.push(MboxMsg { from: i, start: a, end: z })
            mut cur = msgs.len() - 1
            if z >= 0 {
                // the next line to look at is behind the body
                mut e = z
                if z < p.len { mut e = z }
                mut empty = false
                mut i = z
                if i < p.len && p[i] == '\n' { mut i = i + 1 }
                continue
            }
            mut empty = false
        } else {
            mut empty = e == i
        }
        mut i = e + 1
    }
    if cur >= 0 {
        let m = msgs.get(cur)
        if m.end < 0 {
            mut m.end = p.len
            // the empty line at the end of the file belongs to no message
            if p.len > m.start && p[p.len - 1] == '\n' && p.len >= 2 && p[p.len - 2] == '\n' { mut m.end = p.len - 1 }
            msgs.set(cur, m)
        }
    }
}

// The messages of the mbox file at path, or 0 when it cannot be read (a
// file that is not there is an empty mbox).
fn mbox_load(path: string, kind: i64) (r: *Mbox) {
    mut r = 0
    let data = os_read_file(path)
    if g_os_err == -2 {
        mut r = mbox_parse(data, kind)
        mut r.own = true
    } else if g_os_err < 0 {
        mut g_mailbox_err = "the mbox file cannot be read"
    } else {
        mut r = mbox_parse(data, kind)
        mut r.own = true
    }
}

fn mbox_count(m: *Mbox) (r: i64) {
    mut r = m.msgs.len()
}

// The line "From " of message i without "From " and its end: the sender
// and the date, as written (a view; empty when there is none).
fn mbox_from_line(m: *Mbox, i: i64) (r: [u8]) {
    let x = m.msgs.get(i)
    mut r = m.data[0..0]
    if x.from >= 0 {
        let e = mb_line_end(m.data, x.from)
        if e > x.from && m.data[e - 1] == '\r' { mut e = e - 1 }
        mut r = m.data[x.from + 5..e]
    }
}

// The sender of the line "From " of message i (a view; empty for none).
fn mbox_sender(m: *Mbox, i: i64) (r: [u8]) {
    let l = mbox_from_line(m, i)
    let e = 0
    while e < l.len && l[e] != ' ' { mut e = e + 1 }
    mut r = l[0..e]
}

// The time of the line "From " of message i, in seconds since 1970, or
// -1 when it has none that can be read.
fn mbox_time(m: *Mbox, i: i64) (r: i64) {
    let l = mbox_from_line(m, i)
    let e = 0
    while e < l.len && l[e] != ' ' { mut e = e + 1 }
    mut r = mb_parse_asctime(l, e)
}

// Message i as it is in the file, quoted lines and all (a view).
fn mbox_raw(m: *Mbox, i: i64) (r: [u8]) {
    let x = m.msgs.get(i)
    mut r = m.data[x.start..x.end]
}

// Message i at the end of b, with the ">" that MBOX_RD added taken away:
// how many bytes.
fn mbox_message(m: *Mbox, i: i64, b: *Buf) (r: i64) {
    let raw = mbox_raw(m, i)
    let before = buf_len(b)
    if m.kind != MBOX_RD {
        buf_add(b, raw)
    } else {
        let k = 0
        while k < raw.len {
            let e = mb_line_end(raw, k)
            let a = k
            if raw[k] == '>' {
                let q = k
                while q < e && raw[q] == '>' { mut q = q + 1 }
                if mb_has(raw, q, "From ") { mut a = k + 1 }
            }
            let z = e + 1
            if z > raw.len { mut z = raw.len }
            buf_add(b, raw[a..z])
            mut k = z
        }
    }
    mut r = buf_len(b) - before
}

fn mbox_free(m: *Mbox) {
    if m.own { free(m.data) }
    m.msgs.free()
    free(m)
}

// The message msg as it goes into an mbox file of the kind, at the end of
// b: its line "From SENDER DATE" (t: seconds since 1970; an empty sender
// is MAILER-DAEMON), its lines with LF at their ends and quoted as the
// kind says, and the empty line (RD, O, CL) or the line of 1s (MMDF) that
// ends it.  A line "From " at the start of msg (of an mbox it came from)
// is left out.
fn mbox_put(b: *Buf, kind: i64, sender: [u8], t: i64, msg: [u8]) {
    let body = msg
    if mb_has(body, 0, "From ") {
        let e = mb_line_end(body, 0)
        if e < body.len { mut body = body[e + 1..body.len] } else { mut body = body[0..0] }
    }
    if kind == MBOX_MMDF { buf_bytes(b, "\x01\x01\x01\x01\n", 5) }
    buf_str(b, "From ")
    if sender.len == 0 {
        buf_str(b, "MAILER-DAEMON")
    } else {
        // no blank in the sender: the line would not be read back
        for i in 0..sender.len {
            let c = sender[i]
            if c == ' ' || c == '\t' || c == '\r' || c == '\n' { mut c = '_' }
            buf_byte(b, c)
        }
    }
    buf_byte(b, ' ')
    mb_asctime(b, t)
    buf_byte(b, '\n')
    // the text with LF at the ends of lines
    let text = make(Buf)
    buf_init(text, body.len + 64)
    let k = 0
    while k < body.len {
        let e = mb_line_end(body, k)
        let z = e
        if z > k && body[z - 1] == '\r' { mut z = z - 1 }
        if kind == MBOX_RD {
            let q = k
            while q < z && body[q] == '>' { mut q = q + 1 }
            if mb_has(body, q, "From ") { buf_byte(text, '>') }
        } else if kind == MBOX_O {
            if mb_has(body, k, "From ") { buf_byte(text, '>') }
        }
        buf_add(text, body[k..z])
        buf_byte(text, '\n')
        mut k = e + 1
    }
    let t2 = buf_view(text)
    if kind == MBOX_CL {
        // a field Content-Length of the length of the body, in place of
        // one that is there
        let hb = mb_body_at(t2, 0, t2.len)
        let i = 0
        while i < hb {
            let e = mb_line_end(t2, i)
            let skip = mb_has_nocase(t2, i, "content-length:")
            if e == i { mut skip = true }
            if !skip { buf_add(b, t2[i..e + 1]) }
            mut i = e + 1
        }
        buf_str(b, "Content-Length: ")
        buf_num(b, t2.len - hb)
        buf_str(b, "\n\n")
        buf_add(b, t2[hb..t2.len])
    } else {
        buf_add(b, t2)
    }
    // an empty line, and the line of 1s for MMDF
    buf_byte(b, '\n')
    if kind == MBOX_MMDF { buf_bytes(b, "\x01\x01\x01\x01\n", 5) }
    buf_free(text)
    free(text)
}

// The locks of the mbox file at path: PATH.lock and flock of the file,
// which is opened (made, 0600, when it is not there).  The descriptor of
// the file, open to read and write, or the error; mbox_unlock gives both
// locks back.
fn mbox_lock(path: string) (fd: i64) {
    mut fd = mb_dotlock(path, 10000)
    if fd < 0 { return }
    mut fd = os_open_rw(path)
    if fd == -2 {
        mut fd = os_create_new_mode(path, 384)
        if fd >= 0 {
            os_close(fd)
            mut fd = os_open_rw(path)
        } else if fd == -17 {
            mut fd = os_open_rw(path)
        }
    }
    if fd < 0 {
        mut g_mailbox_err = "the mbox file cannot be opened"
        mb_dotunlock(path)
        return
    }
    let e = os_lock(fd, OS_LOCK_ALONE)
    if e < 0 {
        mut g_mailbox_err = "flock of the mbox file failed"
        os_close(fd)
        mb_dotunlock(path)
        mut fd = e
    }
}

fn mbox_unlock(path: string, fd: i64) {
    os_lock(fd, OS_UNLOCK)
    os_close(fd)
    mb_dotunlock(path)
}

// Write the bytes at the end of the open file, after an empty line when
// the file does not end with one (RD, O, CL): 0, or the error.
fn mb_append_fd(fd: i64, kind: i64, bytes: [u8]) (r: i64) {
    let size = os_size(fd)
    mut r = 0
    if size < 0 {
        mut r = size
        return
    }
    let pre = make(Buf)
    buf_init(pre, 8)
    if size > 0 && kind != MBOX_MMDF {
        let last = make([u8], 2)
        let at = size - 2
        if at < 0 { mut at = 0 }
        os_seek_to(fd, at)
        let n = os_read(fd, last)
        let one = n > 0 && last[n - 1] == '\n'
        let two = one && n == 2 && last[0] == '\n'
        if !one { buf_str(pre, "\n\n") } else if !two { buf_byte(pre, '\n') }
        free(last)
    }
    os_seek_end(fd, 0)
    let k = os_write_all(fd, buf_view(pre))
    if k >= 0 { mut k = os_write_all(fd, bytes) }
    if k < 0 {
        // what was written in part is cut off again
        os_truncate(fd, size)
        mut g_mailbox_err = "the mbox file cannot be written"
        mut r = k
    } else {
        mut r = os_sync(fd)
    }
    buf_free(pre)
    free(pre)
}

// One message more at the end of the mbox file at path (made when it is
// not there), under the locks: 0, or the error.
fn mbox_append(path: string, kind: i64, sender: [u8], t: i64, msg: [u8]) (r: i64) {
    let b = make(Buf)
    buf_init(b, msg.len + msg.len / 32 + 128)
    mbox_put(b, kind, sender, t, msg)
    let fd = mbox_lock(path)
    if fd < 0 {
        mut r = fd
    } else {
        mut r = mb_append_fd(fd, kind, buf_view(b))
        mbox_unlock(path, fd)
    }
    buf_free(b)
    free(b)
}

// The mbox file at path written again with those messages of m for which
// keep[i] is true, under the locks: PATH.new, then a rename over path, so
// that a reader sees the old file or the new one.  0, or the error.
fn mbox_save(path: string, m: *Mbox, keep: [bool]) (r: i64) {
    let b = make(Buf)
    buf_init(b, m.data.len + 64)
    for i in 0..mbox_count(m) {
        if i >= keep.len || keep[i] {
            let x = m.msgs.get(i)
            if m.kind == MBOX_MMDF {
                buf_bytes(b, "\x01\x01\x01\x01\n", 5)
                if x.from >= 0 { buf_add(b, m.data[x.from..x.start]) }
                buf_add(b, m.data[x.start..x.end])
                buf_byte(b, '\n')
                buf_bytes(b, "\x01\x01\x01\x01\n", 5)
            } else {
                if x.from >= 0 { buf_add(b, m.data[x.from..x.start]) } else { buf_str(b, "From MAILER-DAEMON Thu Jan  1 00:00:00 1970\n") }
                buf_add(b, m.data[x.start..x.end])
                let v = buf_view(b)
                if v.len > 0 && v[v.len - 1] != '\n' { buf_byte(b, '\n') }
                buf_byte(b, '\n')
            }
        }
    }
    let fd = mbox_lock(path)
    mut r = fd
    if fd >= 0 {
        let tmp = str_cat(path, ".new")
        mut r = os_write_file(tmp, buf_view(b))
        if r >= 0 {
            let t = os_open_rw(tmp)
            if t >= 0 {
                os_sync(t)
                os_close(t)
            }
            mut r = os_rename(tmp, path)
        }
        if r < 0 {
            mut g_mailbox_err = "the mbox file cannot be written again"
            os_remove(tmp)
        }
        str_free(tmp)
        mbox_unlock(path, fd)
    }
    buf_free(b)
    free(b)
}

// === Maildir ===

struct MdMsg {
    name: [u8],     // the name of the file without its info (":2,..."): the unique name
    cur: bool,      // in cur/ (else in new/)
    info: [u8],     // what follows the ":" ("2,RS"), empty for none
    size: i64,      // from ",S=" in the name, or -1
    vsize: i64,     // from ",W=" in the name (the size in CR LF), or -1
    time: i64,      // the seconds at the front of the name (the delivery), or 0
    uid: i64,       // with maildir_sync: its UID; else 0
    gone: bool      // maildir_remove took it away
}

struct Maildir {
    path: string,       // the directory, a string of its own
    msgs: *Vec<MdMsg>,
    uidvalidity: i64,   // with maildir_sync
    uidnext: i64,
    err: i64            // 0, or the error that a read of a directory met
}

// The directory path as a Maildir: path, path/tmp, path/new and path/cur,
// 0700, those that are not there.  0, or the error.
fn maildir_make(path: string) (r: i64) {
    mut r = os_mkdirs(path)
    for sub in ["tmp", "new", "cur"] {
        if r >= 0 {
            let p = mb_join_str(path, sub)
            let e = os_mkdir_mode(p, 448)
            if e < 0 && e != -17 { mut r = e }
            str_free(p)
        }
    }
    if r < 0 { mut g_mailbox_err = "the directories of the Maildir cannot be made" }
}

// true when path is a Maildir: it has new/ and cur/.
fn maildir_is(path: string) (r: bool) {
    mut r = true
    for sub in ["new", "cur"] {
        let p = mb_join_str(path, sub)
        let d = os_dir_open(p)
        if d == 0 { mut r = false } else { os_dir_close(d) }
        str_free(p)
    }
}

// The name of the host in new names (with "/" and ":" written as \057 and
// \072, as the format asks).
fn maildir_host(name: string) {
    let b = make(Buf)
    buf_init(b, 64)
    for c in str_bytes(name) {
        if c == '/' {
            buf_str(b, "\\057")
        } else if c == ':' {
            buf_str(b, "\\072")
        } else {
            buf_byte(b, c)
        }
    }
    mut g_maildir_host = str_from(buf_view(b))
    buf_free(b)
    free(b)
}

// The size of msg with CR LF at the end of every line.
fn mb_crlf_size(msg: [u8]) (r: i64) {
    mut r = msg.len
    for i in 0..msg.len {
        if msg[i] == '\n' && (i == 0 || msg[i - 1] != '\r') { mut r = r + 1 }
    }
}

// A new unique name for the message msg, delivered at the time t (seconds
// since 1970; 0: now), at the end of b.
fn maildir_new_name(b: *Buf, msg: [u8], t: i64) {
    let ns = time_now_ns()
    mut g_maildir_count = g_maildir_count + 1
    let secs = ns / 1000000000
    if t > 0 { mut secs = t }
    buf_num(b, secs)
    buf_str(b, ".M")
    buf_num(b, (ns / 1000) % 1000000)
    buf_byte(b, 'P')
    buf_num(b, __os_getpid())
    buf_byte(b, 'Q')
    buf_num(b, g_maildir_count)
    buf_byte(b, '.')
    buf_str(b, g_maildir_host)
    buf_str(b, ",S=")
    buf_num(b, msg.len)
    buf_str(b, ",W=")
    buf_num(b, mb_crlf_size(msg))
}

// The flags f in the order of the format, each once, at the end of b.
fn mb_flags_put(b: *Buf, f: [u8]) {
    for c in 33..127 {
        let has = false
        for x in f {
            if x == c { mut has = true }
        }
        if has && c != ',' { buf_byte(b, c) }
    }
}

// The message msg into the Maildir at path: written into tmp/ under a new
// name, to the disk, then moved into new/ (no flags) or into cur/ with
// the flags (say "S" for one that has been read).  The unique name (a
// new string), or 0 when it failed (g_mailbox_err).
fn maildir_deliver(path: string, msg: [u8], flags: string) (name: string) {
    mut name = maildir_deliver_at(path, msg, flags, 0)
}

// As maildir_deliver, with the time of delivery t (seconds since 1970) in
// the name, which a server of IMAP gives as the INTERNALDATE (APPEND).
fn maildir_deliver_at(path: string, msg: [u8], flags: string, t: i64) (name: string) {
    mut name = 0
    let b = make(Buf)
    buf_init(b, 128)
    let fd = -17
    let tmp: string = ""
    let tries = 0
    while fd == -17 && tries < 10 {
        buf_clear(b)
        buf_str(b, "tmp/")
        maildir_new_name(b, msg, t)
        if tries > 0 { str_free(tmp) }
        mut tmp = mb_join(path, buf_view(b))
        mut fd = os_create_new_mode(tmp, 384)
        mut tries = tries + 1
    }
    if fd < 0 {
        mut g_mailbox_err = "a file in tmp/ cannot be made"
        buf_free(b)
        free(b)
        if tries > 0 { str_free(tmp) }
        return
    }
    let unique = str_from(buf_view(b)[4..buf_len(b)])
    let k = os_write_all(fd, msg)
    let s = os_sync(fd)
    os_close(fd)
    if k < 0 || s < 0 {
        mut g_mailbox_err = "the message cannot be written"
        os_remove(tmp)
        str_free(tmp)
        str_free(unique)
        buf_free(b)
        free(b)
        return
    }
    buf_clear(b)
    let f = str_bytes(flags)
    if f.len == 0 {
        buf_str(b, "new/")
        buf_str(b, unique)
    } else {
        buf_str(b, "cur/")
        buf_str(b, unique)
        buf_str(b, ":2,")
        mb_flags_put(b, f)
    }
    let dest = mb_join(path, buf_view(b))
    if os_rename(tmp, dest) < 0 {
        mut g_mailbox_err = "the message cannot be moved out of tmp/"
        os_remove(tmp)
        str_free(unique)
    } else {
        mut name = unique
    }
    str_free(dest)
    str_free(tmp)
    buf_free(b)
    free(b)
}

// The parts of a file name of new/ or cur/ into an MdMsg.
fn md_entry(fname: [u8], cur: bool) (m: MdMsg) {
    let c = 0
    while c < fname.len && fname[c] != ':' { mut c = c + 1 }
    mut m.name = mb_copy(fname[0..c])
    mut m.cur = cur
    if c < fname.len { mut m.info = mb_copy(fname[c + 1..fname.len]) } else { mut m.info = make([u8], 0) }
    mut m.time = mb_number(fname, 0)
    if m.time < 0 { mut m.time = 0 }
    mut m.size = -1
    mut m.vsize = -1
    // ",S=" and ",W=" in the unique name
    for i in 0..c {
        if mb_has(fname, i, ",S=") { mut m.size = mb_number(fname, i + 3) }
        if mb_has(fname, i, ",W=") { mut m.vsize = mb_number(fname, i + 3) }
    }
    mut m.uid = 0
    mut m.gone = false
}

// The entries of new/ and cur/ of the Maildir at path, in the order of
// their names.
fn md_read_dirs(md: *Maildir) {
    for sub in ["new", "cur"] {
        let p = mb_join_str(md.path, sub)
        let d = os_dir_open(p)
        if d == 0 {
            mut md.err = g_os_err
        } else {
            while os_dir_next(d) {
                // files only: no dot files (tmp names of other programs)
                if d.name.len > 0 && d.name[0] != '.' && d.kind != OS_KIND_DIR {
                    md.msgs.push(md_entry(d.name, str_eq(sub, "cur")))
                }
            }
            if d.err < 0 { mut md.err = d.err }
            os_dir_close(d)
        }
        str_free(p)
    }
}

// The microseconds of a unique name (SECONDS.MMICROS...), or -1.
fn md_micros(name: [u8]) (r: i64) {
    mut r = -1
    let i = 0
    while i < name.len && name[i] != '.' { mut i = i + 1 }
    if i + 2 < name.len && name[i + 1] == 'M' { mut r = mb_number(name, i + 2) }
}

// true when a comes before b: by the time, then by the microseconds of
// the name (written without zeros in front, so not by its text), then by
// the name.
fn md_before(a: MdMsg, b: MdMsg) (r: bool) {
    if a.time != b.time {
        mut r = a.time < b.time
        return
    }
    let ua = md_micros(a.name)
    let ub = md_micros(b.name)
    if ua != ub {
        mut r = ua < ub
        return
    }
    let n = a.name.len
    if b.name.len < n { mut n = b.name.len }
    for i in 0..n {
        if a.name[i] != b.name[i] {
            mut r = a.name[i] < b.name[i]
            return
        }
    }
    mut r = a.name.len < b.name.len
}

// The messages of the Maildir at path, in the order of their delivery,
// without UIDs; 0 when path has no new/ or cur/.
fn maildir_scan(path: string) (r: *Maildir) {
    mut r = 0
    if !maildir_is(path) {
        mut g_mailbox_err = "this is no Maildir"
        return
    }
    mut r = make(Maildir)
    mut r.path = str_from(str_bytes(path))
    let v: *Vec<MdMsg> = Vec::new()
    mut r.msgs = v
    md_read_dirs(r)
    v.sort(md_before)
}

fn maildir_count(md: *Maildir) (r: i64) {
    mut r = md.msgs.len()
}

// The unique name of message i (a view).
fn maildir_name(md: *Maildir, i: i64) (r: [u8]) {
    mut r = md.msgs.items()[i].name
}

// The flags of message i: the letters behind ":2," (a view; empty when it
// has none, or is still in new/).
fn maildir_flags(md: *Maildir, i: i64) (r: [u8]) {
    let info = md.msgs.items()[i].info
    mut r = info[0..0]
    if info.len >= 2 && info[0] == '2' && info[1] == ',' { mut r = info[2..info.len] }
}

// true when message i has the flag c.
fn maildir_has_flag(md: *Maildir, i: i64, c: i64) (r: bool) {
    mut r = false
    for x in maildir_flags(md, i) {
        if x == c { mut r = true }
    }
}

// true when message i is still in new/: nobody has looked at it (in IMAP,
// \Recent).
fn maildir_is_new(md: *Maildir, i: i64) (r: bool) {
    mut r = !md.msgs.items()[i].cur
}

fn maildir_uid(md: *Maildir, i: i64) (r: i64) {
    mut r = md.msgs.items()[i].uid
}

// The time of delivery of message i, from its name (seconds since 1970).
fn maildir_time(md: *Maildir, i: i64) (r: i64) {
    mut r = md.msgs.items()[i].time
}

// The path of the file of message i: a new string.
fn maildir_file(md: *Maildir, i: i64) (r: string) {
    let m = md.msgs.items()[i]
    let b = make(Buf)
    buf_init(b, 128)
    buf_str(b, md.path)
    if m.cur { buf_str(b, "/cur/") } else { buf_str(b, "/new/") }
    buf_add(b, m.name)
    if m.info.len > 0 {
        buf_byte(b, ':')
        buf_add(b, m.info)
    }
    mut r = str_from(buf_view(b))
    buf_free(b)
    free(b)
}

// The bytes of message i: a new slice (free), empty when it cannot be
// read (g_os_err; -2: another program took it away or moved it).
fn maildir_read(md: *Maildir, i: i64) (r: [u8]) {
    let f = maildir_file(md, i)
    mut r = os_read_file(f)
    str_free(f)
}

// The size of message i: from its name, or from its file.
fn maildir_size(md: *Maildir, i: i64) (r: i64) {
    mut r = md.msgs.items()[i].size
    if r < 0 {
        let f = maildir_file(md, i)
        let fd = os_open(f)
        if fd >= 0 {
            mut r = os_size(fd)
            os_close(fd)
        }
        str_free(f)
        if r >= 0 {
            let m = md.msgs.get(i)
            mut m.size = r
            md.msgs.set(i, m)
        }
    }
}

// The size of message i with CR LF at the end of every line (as a server
// of IMAP gives it): from its name, or from its file.
fn maildir_vsize(md: *Maildir, i: i64) (r: i64) {
    mut r = md.msgs.items()[i].vsize
    if r < 0 {
        let t = maildir_read(md, i)
        if g_os_err >= 0 {
            mut r = mb_crlf_size(t)
            let m = md.msgs.get(i)
            mut m.vsize = r
            md.msgs.set(i, m)
        }
        free(t)
    }
}

// Message i gets exactly the flags (letters, in any order): it moves to
// cur/ with them.  0, or the error.
fn maildir_set_flags(md: *Maildir, i: i64, flags: [u8]) (r: i64) {
    let m = md.msgs.get(i)
    let old = maildir_file(md, i)
    let b = make(Buf)
    buf_init(b, 16)
    buf_str(b, "2,")
    mb_flags_put(b, flags)
    let info = mb_copy(buf_view(b))
    buf_free(b)
    free(b)
    let n = m
    mut n.cur = true
    mut n.info = info
    md.msgs.set(i, n)
    let fresh = maildir_file(md, i)
    mut r = 0
    if !str_eq(old, fresh) { mut r = os_rename(old, fresh) }
    if r < 0 {
        mut g_mailbox_err = "the message cannot be renamed"
        md.msgs.set(i, m)
        free(info)
    } else {
        free(m.info)
    }
    str_free(old)
    str_free(fresh)
}

// Message i gets the flag c, or loses it.
fn maildir_add_flag(md: *Maildir, i: i64, c: i64) (r: i64) {
    let b = make(Buf)
    buf_init(b, 16)
    buf_add(b, maildir_flags(md, i))
    buf_byte(b, c)
    mut r = maildir_set_flags(md, i, buf_view(b))
    buf_free(b)
    free(b)
}

fn maildir_remove_flag(md: *Maildir, i: i64, c: i64) (r: i64) {
    let b = make(Buf)
    buf_init(b, 16)
    for x in maildir_flags(md, i) {
        if x != c { buf_byte(b, x) }
    }
    mut r = maildir_set_flags(md, i, buf_view(b))
    buf_free(b)
    free(b)
}

// Message i moves from new/ to cur/ with no flags: it has been seen by a
// program, not read.  0, or the error.
fn maildir_keep(md: *Maildir, i: i64) (r: i64) {
    mut r = 0
    if !md.msgs.items()[i].cur { mut r = maildir_set_flags(md, i, maildir_flags(md, i)) }
}

// Message i is taken away (its file).  0, or the error; it stays in md,
// marked as gone.
fn maildir_remove(md: *Maildir, i: i64) (r: i64) {
    let f = maildir_file(md, i)
    mut r = os_remove(f)
    if r == -2 { mut r = 0 }
    str_free(f)
    let m = md.msgs.get(i)
    mut m.gone = true
    md.msgs.set(i, m)
}

// true when message i was taken away by maildir_remove.
fn maildir_gone(md: *Maildir, i: i64) (r: bool) {
    mut r = md.msgs.items()[i].gone
}

// Message i of md is copied into the Maildir at path (a new name, the
// same flags): the new unique name, or 0.
fn maildir_copy(md: *Maildir, i: i64, path: string) (name: string) {
    mut name = 0
    let text = maildir_read(md, i)
    if g_os_err < 0 {
        mut g_mailbox_err = "the message cannot be read"
        return
    }
    let f = str_from(maildir_flags(md, i))
    mut name = maildir_deliver(path, text, f)
    str_free(f)
    free(text)
}

// Files of tmp/ older than 36 hours (by the time in their names) are
// taken away, as the format asks of a reader: how many.
fn maildir_clean(path: string) (r: i64) {
    mut r = 0
    let p = mb_join_str(path, "tmp")
    let d = os_dir_open(p)
    if d != 0 {
        let now = time_now_s()
        while os_dir_next(d) {
            let t = mb_number(d.name, 0)
            if t > 0 && now - t > 129600 {
                let f = mb_join(p, d.name)
                if os_remove(f) == 0 { mut r = r + 1 }
                str_free(f)
            }
        }
        os_dir_close(d)
    }
    str_free(p)
}

fn maildir_free(md: *Maildir) {
    for m in md.msgs.items() {
        free(m.name)
        free(m.info)
    }
    md.msgs.free()
    str_free(md.path)
    free(md)
}

// --- UIDs ---

// Read the list of UIDs into the messages of md: their names are keys.
// The list is the file alang-uidlist: "V<uidvalidity> N<uidnext>", then
// a line "UID NAME" for each message.
fn md_read_uids(md: *Maildir, list: [u8]) {
    let e = mb_line_end(list, 0)
    let i = 0
    while i < e {
        if list[i] == 'V' { mut md.uidvalidity = mb_number(list, i + 1) }
        if list[i] == 'N' { mut md.uidnext = mb_number(list, i + 1) }
        mut i = i + 1
    }
    if md.uidvalidity <= 0 || md.uidnext <= 0 {
        mut md.uidvalidity = 0
        mut md.uidnext = 0
        return
    }
    // the names of the list, in the order of the messages: both are in
    // order of time and name, so most come one after the other; a map is
    // not needed
    let msgs = md.msgs.items()
    let k = 0
    mut i = e + 1
    while i < list.len {
        let z = mb_line_end(list, i)
        let uid = mb_number(list, i)
        let a = g_mb_next + 1
        if uid > 0 && a <= z {
            let name = list[a..z]
            // from k on first, then from the start
            let found = -1
            let j = k
            while j < msgs.len && found < 0 {
                if mb_same(msgs[j].name, name) { mut found = j }
                mut j = j + 1
            }
            mut j = 0
            while j < k && found < 0 {
                if mb_same(msgs[j].name, name) { mut found = j }
                mut j = j + 1
            }
            if found >= 0 {
                let m = md.msgs.get(found)
                mut m.uid = uid
                md.msgs.set(found, m)
                mut k = found + 1
            }
        }
        mut i = z + 1
    }
}

fn mb_same(a: [u8], b: [u8]) (r: bool) {
    mut r = a.len == b.len
    let i = 0
    while r && i < a.len {
        if a[i] != b[i] { mut r = false }
        mut i = i + 1
    }
}

// true when message a comes before b: by the UID, then those without one
// in the order of delivery.
fn md_uid_before(a: MdMsg, b: MdMsg) (r: bool) {
    if a.uid > 0 && b.uid > 0 {
        mut r = a.uid < b.uid
    } else if a.uid > 0 || b.uid > 0 {
        mut r = a.uid > 0
    } else {
        mut r = md_before(a, b)
    }
}

// The messages of the Maildir at path, each with its UID, in the order of
// the UIDs: the messages that are new since the last sync get the next
// UIDs, and the list file is written again.  0 when path is no Maildir or
// the list cannot be written.
fn maildir_sync(path: string) (r: *Maildir) {
    mut r = 0
    if !maildir_is(path) {
        mut g_mailbox_err = "this is no Maildir"
        return
    }
    let lockp = mb_join_str(path, "alang-uidlist.lock")
    let lk = os_open_rw(lockp)
    if lk == -2 {
        mut lk = os_create_new_mode(lockp, 384)
        if lk == -17 { mut lk = os_open_rw(lockp) }
    }
    str_free(lockp)
    if lk < 0 {
        mut g_mailbox_err = "the lock of the list of UIDs cannot be opened"
        return
    }
    os_lock(lk, OS_LOCK_ALONE)
    let md = make(Maildir)
    mut md.path = str_from(str_bytes(path))
    let v: *Vec<MdMsg> = Vec::new()
    mut md.msgs = v
    md_read_dirs(md)
    v.sort(md_before)
    let listp = mb_join_str(path, "alang-uidlist")
    let list = os_read_file(listp)
    md_read_uids(md, list)
    free(list)
    if md.uidvalidity <= 0 {
        mut md.uidvalidity = time_now_s()
        mut md.uidnext = 1
    }
    // the new messages get UIDs in the order of their delivery
    let changed = false
    v.sort(md_uid_before)
    for i in 0..v.len() {
        let m = v.get(i)
        if m.uid == 0 {
            mut m.uid = md.uidnext
            mut md.uidnext = md.uidnext + 1
            v.set(i, m)
            mut changed = true
        }
    }
    // the list is written again when it changed (new messages, or names
    // that are gone; its lines are fewer then)
    let b = make(Buf)
    buf_init(b, 64 + v.len() * 64)
    buf_byte(b, 'V')
    buf_num(b, md.uidvalidity)
    buf_str(b, " N")
    buf_num(b, md.uidnext)
    buf_byte(b, '\n')
    for m in v.items() {
        buf_num(b, m.uid)
        buf_byte(b, ' ')
        buf_add(b, m.name)
        buf_byte(b, '\n')
    }
    let now = os_read_file(listp)
    if !mb_same(now, buf_view(b)) { mut changed = true }
    free(now)
    mut r = md
    if changed {
        let tmp = mb_join_str(path, "alang-uidlist.new")
        let e = os_write_file(tmp, buf_view(b))
        if e >= 0 { mut e = os_rename(tmp, listp) }
        if e < 0 {
            mut g_mailbox_err = "the list of UIDs cannot be written"
            os_remove(tmp)
            maildir_free(md)
            mut r = 0
        }
        str_free(tmp)
    }
    str_free(listp)
    buf_free(b)
    free(b)
    os_lock(lk, OS_UNLOCK)
    os_close(lk)
}

// The place of the message with the UID in md, or -1.
fn maildir_find_uid(md: *Maildir, uid: i64) (r: i64) {
    let msgs = md.msgs.items()
    // in order of UIDs: a binary search
    let lo = 0
    let hi = msgs.len
    while lo < hi {
        let mid = (lo + hi) / 2
        if msgs[mid].uid < uid { mut lo = mid + 1 } else { mut hi = mid }
    }
    mut r = -1
    if lo < msgs.len && msgs[lo].uid == uid { mut r = lo }
}

// --- Folders (Maildir++) ---

// The path of the folder name of the Maildir root: root itself for
// "INBOX" (in any case) and "", else root/.NAME; "/" in a name is
// written as ".".  A new string.
fn maildir_folder(root: string, name: string) (r: string) {
    let n = str_bytes(name)
    if n.len == 0 || (n.len == 5 && mb_has_nocase(n, 0, "inbox")) {
        mut r = str_from(str_bytes(root))
        return
    }
    let b = make(Buf)
    buf_init(b, 64)
    buf_byte(b, '.')
    for c in n {
        if c == '/' { buf_byte(b, '.') } else { buf_byte(b, c) }
    }
    mut r = mb_join(root, buf_view(b))
    buf_free(b)
    free(b)
}

// The folder name of the Maildir root as a Maildir with its file
// maildirfolder: 0, or the error.
fn maildir_make_folder(root: string, name: string) (r: i64) {
    let p = maildir_folder(root, name)
    mut r = maildir_make(p)
    if r >= 0 && !str_eq(p, root) {
        let f = mb_join_str(p, "maildirfolder")
        let fd = os_create_new_mode(f, 384)
        if fd >= 0 { os_close(fd) }
        str_free(f)
    }
    str_free(p)
}

// The names of the folders of the Maildir root (Maildir++), with "." in
// them between the names of folders in folders, in no order: new strings.
fn maildir_folders(root: string) (r: *Vec<string>) {
    let v: *Vec<string> = Vec::new()
    mut r = v
    let d = os_dir_open(root)
    if d == 0 { return }
    while os_dir_next(d) {
        let n = d.name
        if n.len > 1 && n[0] == '.' && n[1] != '.' && d.kind != OS_KIND_FILE {
            let p = mb_join(root, n)
            if maildir_is(p) { v.push(str_from(n[1..n.len])) }
            str_free(p)
        }
    }
    os_dir_close(d)
}

// The folder name and its files are taken away (not the folders in it):
// 0, or the error.
fn maildir_remove_folder(root: string, name: string) (r: i64) {
    let p = maildir_folder(root, name)
    mut r = 0
    if str_eq(p, root) {
        mut g_mailbox_err = "INBOX cannot be taken away"
        mut r = -1
        str_free(p)
        return
    }
    for sub in ["tmp", "new", "cur"] {
        let s = mb_join_str(p, sub)
        let d = os_dir_open(s)
        if d != 0 {
            while os_dir_next(d) {
                let f = mb_join(s, d.name)
                os_remove(f)
                str_free(f)
            }
            os_dir_close(d)
        }
        os_rmdir(s)
        str_free(s)
    }
    // the files of this library and of Maildir++ in the folder
    for f in ["maildirfolder", "alang-uidlist", "alang-uidlist.lock", "alang-uidlist.new"] {
        let x = mb_join_str(p, f)
        os_remove(x)
        str_free(x)
    }
    mut r = os_rmdir(p)
    if r < 0 { mut g_mailbox_err = "the folder cannot be taken away (is there more in it?)" }
    str_free(p)
}

// The folder from gets the name to (with the folders in it, whose names
// start with "from."): 0, or the error.
fn maildir_rename_folder(root: string, from: string, to: string) (r: i64) {
    let a = maildir_folder(root, from)
    let b = maildir_folder(root, to)
    mut r = os_rename(a, b)
    if r < 0 {
        mut g_mailbox_err = "the folder cannot be renamed"
    } else {
        // the folders in it: .from.x to .to.x
        let names = maildir_folders(root)
        let fb = str_bytes(from)
        for n in names.items() {
            let nb = str_bytes(n)
            if nb.len > fb.len + 1 && mb_has(nb, 0, from) && nb[fb.len] == '.' {
                let rest = str_from(nb[fb.len..nb.len])
                let nn = str_cat(to, rest)
                let x = maildir_folder(root, n)
                let y = maildir_folder(root, nn)
                os_rename(x, y)
                str_free(x)
                str_free(y)
                str_free(nn)
                str_free(rest)
            }
            str_free(n)
        }
        names.free()
    }
    str_free(a)
    str_free(b)
}

// === MH ===

// The numbers of the messages of the MH folder at path, in order: a new
// slice (free).
fn mh_list(path: string) (r: [i64]) {
    let v: *Vec<i64> = Vec::new()
    let d = os_dir_open(path)
    if d != 0 {
        while os_dir_next(d) {
            let n = mb_number(d.name, 0)
            if n > 0 && g_mb_next == d.name.len && d.kind != OS_KIND_DIR { v.push(n) }
        }
        os_dir_close(d)
    } else {
        mut g_mailbox_err = "the MH folder cannot be read"
    }
    v.sort(|a: i64, b: i64| a < b)
    mut r = make([i64], v.len())
    for i in 0..v.len() {
        mut r[i] = v.get(i)
    }
    v.free()
}

// The MH folder at path, and every directory on the way, with an empty
// file .mh_sequences (which Python's mailbox wants): 0, or the error.
fn mh_make(path: string) (r: i64) {
    mut r = os_mkdirs(path)
    if r < 0 {
        mut g_mailbox_err = "the MH folder cannot be made"
        return
    }
    let f = mb_join_str(path, ".mh_sequences")
    let fd = os_create_new_mode(f, 384)
    if fd >= 0 { os_close(fd) }
    str_free(f)
}

// The path of message n of the MH folder: a new string.
fn mh_file(path: string, n: i64) (r: string) {
    let b = make(Buf)
    buf_init(b, 24)
    buf_num(b, n)
    mut r = mb_join(path, buf_view(b))
    buf_free(b)
    free(b)
}

// The message msg into the MH folder at path (made when it is not there)
// under the next number, one more than the highest: the number, or the
// error.
fn mh_add(path: string, msg: [u8]) (n: i64) {
    mut n = mh_make(path)
    if n < 0 { return }
    let nums = mh_list(path)
    mut n = 1
    if nums.len > 0 { mut n = nums[nums.len - 1] + 1 }
    free(nums)
    let fd = -17
    while fd == -17 {
        let f = mh_file(path, n)
        mut fd = os_create_new_mode(f, 384)
        if fd >= 0 {
            let k = os_write_all(fd, msg)
            if k >= 0 { mut k = os_sync(fd) }
            os_close(fd)
            if k < 0 {
                os_remove(f)
                mut g_mailbox_err = "the message cannot be written"
                mut fd = k
            }
        } else if fd == -17 {
            // another program took the number
            mut n = n + 1
        } else {
            mut g_mailbox_err = "the file of the message cannot be made"
        }
        str_free(f)
    }
    if fd < 0 { mut n = fd }
}

// The bytes of message n: a new slice, empty when it cannot be read
// (g_os_err).
fn mh_read(path: string, n: i64) (r: [u8]) {
    let f = mh_file(path, n)
    mut r = os_read_file(f)
    str_free(f)
}

// Message n is taken away: 0, or the error.  It leaves the sequences too.
fn mh_remove(path: string, n: i64) (r: i64) {
    let f = mh_file(path, n)
    mut r = os_remove(f)
    str_free(f)
    if r >= 0 { mut r = mh_seq_change(path, "", n, false) }
}

// The folders in the MH folder at path: new strings.
fn mh_folders(path: string) (r: *Vec<string>) {
    let v: *Vec<string> = Vec::new()
    mut r = v
    let d = os_dir_open(path)
    if d == 0 { return }
    while os_dir_next(d) {
        if d.kind == OS_KIND_DIR && d.name[0] != '.' { v.push(str_from(d.name)) }
    }
    os_dir_close(d)
}

// The numbers of the sequence name in the file .mh_sequences of the
// folder: a new slice, in order (empty when there is no such sequence).
fn mh_seq(path: string, name: string) (r: [i64]) {
    let f = mb_join_str(path, ".mh_sequences")
    let t = os_read_file(f)
    str_free(f)
    let v: *Vec<i64> = Vec::new()
    let i = 0
    let nb = str_bytes(name)
    while i < t.len {
        let e = mb_line_end(t, i)
        let c = i
        while c < e && t[c] != ':' { mut c = c + 1 }
        if c < e && mb_same(t[i..c], nb) {
            mh_seq_numbers(t[c + 1..e], v)
        }
        mut i = e + 1
    }
    free(t)
    v.sort(|a: i64, b: i64| a < b)
    mut r = make([i64], v.len())
    for k in 0..v.len() {
        mut r[k] = v.get(k)
    }
    v.free()
}

// The numbers and ranges ("1 3-5") of a sequence into v.
fn mh_seq_numbers(t: [u8], v: *Vec<i64>) {
    let i = 0
    while i < t.len {
        while i < t.len && (t[i] == ' ' || t[i] == '\t' || t[i] == '\r') { mut i = i + 1 }
        let a = mb_number(t, i)
        if a <= 0 {
            // not a number: the rest of the word is passed over
            while i < t.len && t[i] != ' ' { mut i = i + 1 }
        } else {
            mut i = g_mb_next
            let z = a
            if i < t.len && t[i] == '-' {
                mut z = mb_number(t, i + 1)
                mut i = g_mb_next
            }
            if z >= a && z - a < 1000000 {
                for k in a..z + 1 {
                    v.push(k)
                }
            }
        }
    }
}

// The numbers in order as ranges at the end of b: "1 3-5 9".
fn mh_seq_put(b: *Buf, nums: [i64]) {
    let i = 0
    while i < nums.len {
        let j = i
        while j + 1 < nums.len && nums[j + 1] == nums[j] + 1 { mut j = j + 1 }
        if i > 0 { buf_byte(b, ' ') }
        buf_num(b, nums[i])
        if j > i {
            buf_byte(b, '-')
            buf_num(b, nums[j])
        }
        mut i = j + 1
    }
}

// Message n joins the sequence name (add) or leaves it; with name "" it
// leaves every sequence.  The file .mh_sequences is written again, under
// its dot lock: 0, or the error.
fn mh_seq_change(path: string, name: string, n: i64, add: bool) (r: i64) {
    let f = mb_join_str(path, ".mh_sequences")
    mut r = mb_dotlock(f, 10000)
    if r < 0 {
        str_free(f)
        return
    }
    let t = os_read_file(f)
    let b = make(Buf)
    buf_init(b, t.len + 64)
    let nb = str_bytes(name)
    let found = false
    let i = 0
    while i < t.len {
        let e = mb_line_end(t, i)
        let c = i
        while c < e && t[c] != ':' { mut c = c + 1 }
        if c < e {
            let v: *Vec<i64> = Vec::new()
            mh_seq_numbers(t[c + 1..e], v)
            let mine = mb_same(t[i..c], nb)
            if mine || nb.len == 0 {
                // without n, and with it when it joins
                let w: *Vec<i64> = Vec::new()
                for x in v.items() {
                    if x != n { w.push(x) }
                }
                if mine && add { w.push(n) }
                w.sort(|a: i64, b: i64| a < b)
                v.free()
                mut v = w
                if mine { mut found = true }
            }
            if v.len() > 0 {
                buf_add(b, t[i..c])
                buf_str(b, ": ")
                mh_seq_put(b, v.items())
                buf_byte(b, '\n')
            }
            v.free()
        }
        mut i = e + 1
    }
    if !found && add && nb.len > 0 {
        buf_add(b, nb)
        buf_str(b, ": ")
        buf_num(b, n)
        buf_byte(b, '\n')
    }
    let tmp = str_cat(f, ".new")
    mut r = os_write_file(tmp, buf_view(b))
    if r >= 0 { mut r = os_rename(tmp, f) }
    if r < 0 {
        mut g_mailbox_err = "the file .mh_sequences cannot be written"
        os_remove(tmp)
    }
    str_free(tmp)
    free(t)
    buf_free(b)
    free(b)
    mb_dotunlock(f)
    str_free(f)
}

// Message n joins the sequence name.
fn mh_seq_add(path: string, name: string, n: i64) (r: i64) {
    mut r = mh_seq_change(path, name, n, true)
}

// Message n leaves the sequence name.
fn mh_seq_remove(path: string, name: string, n: i64) (r: i64) {
    mut r = mh_seq_change(path, name, n, false)
}
