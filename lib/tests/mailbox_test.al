// The test program of lib/mailbox.al, which lib/tests/mailbox_check.py
// drives: the lines of the standard input are steps, each prints one
// line.  Texts that may hold anything are in hex ("-" for none).
//
//   asctime T                    mb_asctime of T
//   parsetime TEXT               mb_parse_asctime: the seconds, or -1
//   mbox_append PATH KIND SENDER T MSG     KIND rd, o, cl or mmdf: the result
//   mbox_read PATH KIND          count, then for each: sender(hex) time msg(hex)
//   mbox_save PATH KIND MASK     MASK "101": which messages stay
//   md_make PATH                 maildir_make: the result
//   md_deliver PATH MSG FLAGS    maildir_deliver: the unique name, or 0
//   md_scan PATH                 count, then name(hex)/flags(hex)/new/size/time ...
//   md_sync PATH                 uidvalidity uidnext count, then uid/name(hex)/flags(hex) ...
//   md_flags PATH NAME FLAGS     maildir_set_flags of the message NAME (hex)
//   md_addflag PATH NAME C, md_delflag PATH NAME C
//   md_read PATH NAME            the bytes (hex)
//   md_remove PATH NAME          maildir_remove
//   md_copy PATH NAME TO         maildir_copy: 1 or 0
//   md_clean PATH                maildir_clean: how many
//   md_folder ROOT NAME          maildir_folder: the path
//   md_mkfolder ROOT NAME, md_rmfolder ROOT NAME, md_mvfolder ROOT A B
//   md_folders ROOT              the names, in order (hex)
//   mh_add PATH MSG              the number
//   mh_list PATH                 the numbers
//   mh_read PATH N               the bytes (hex)
//   mh_remove PATH N, mh_seqadd PATH NAME N, mh_seqdel PATH NAME N
//   mh_seq PATH NAME             the numbers
//   mh_folders PATH              the names, in order
//   host NAME                    maildir_host

import "lib/mailbox.al"

let g_in: [u8]
let g_at: i64 = 0

fn word() (r: [u8]) {
    while g_at < g_in.len && g_in[g_at] == ' ' {
        mut g_at = g_at + 1
    }
    let start = g_at
    while g_at < g_in.len && g_in[g_at] != ' ' && g_in[g_at] != '\n' {
        mut g_at = g_at + 1
    }
    mut r = g_in[start..g_at]
}

fn digit(c: i64) (r: i64) {
    mut r = c - '0'
    if c >= 'a' { mut r = c - 'a' + 10 }
}

// The bytes of a word in hex ("-" for none): a new slice.
fn unhex() (r: [u8]) {
    let w = word()
    let n = w.len / 2
    if w.len == 1 && w[0] == '-' { mut n = 0 }
    mut r = make([u8], n)
    for i in 0..n {
        mut r[i] = digit(w[2 * i]) * 16 + digit(w[2 * i + 1])
    }
}

fn unhex_str() (r: string) {
    let b = unhex()
    mut r = str_from(b)
    free(b)
}

fn text() (r: string) {
    mut r = str_from(word())
}

fn num() (r: i64) {
    let w = word()
    mut r = 0
    let neg = w.len > 0 && w[0] == '-'
    for i in 0..w.len {
        if w[i] != '-' { mut r = r * 10 + w[i] - '0' }
    }
    if neg { mut r = 0 - r }
}

fn hex(p: [u8]) {
    if p.len == 0 {
        print("-")
        return
    }
    let b = make(Buf)
    buf_init(b, p.len * 2 + 1)
    for i in 0..p.len {
        buf_hex(b, p[i], 2)
    }
    print(str_from(buf_view(b)))
    buf_free(b)
    free(b)
}

fn is(w: [u8], s: string) (r: bool) {
    mut r = w.len == str_len(s)
    for i in 0..w.len {
        if r && w[i] != str_at(s, i) { mut r = false }
    }
}

fn kind() (r: i64) {
    let w = word()
    mut r = MBOX_RD
    if is(w, "o") { mut r = MBOX_O }
    if is(w, "cl") { mut r = MBOX_CL }
    if is(w, "mmdf") { mut r = MBOX_MMDF }
}

// The place of the message with the unique name in md, or -1.
fn find(md: *Maildir, name: [u8]) (r: i64) {
    mut r = -1
    for i in 0..maildir_count(md) {
        if mb_same(maildir_name(md, i), name) { mut r = i }
    }
}

fn nums(v: [i64]) {
    print(v.len)
    for x in v {
        print(" ")
        print(x)
    }
    println("")
}

fn names(v: *Vec<string>) {
    v.sort(|a: string, b: string| str_cmp(a, b) < 0)
    print(v.len())
    for s in v.items() {
        print(" ")
        hex(str_bytes(s))
    }
    println("")
}

fn step(w: [u8]) {
    if is(w, "asctime") {
        let b = make(Buf)
        buf_init(b, 32)
        mb_asctime(b, num())
        println(str_from(buf_view(b)))
    } else if is(w, "parsetime") {
        let t = unhex()
        println(mb_parse_asctime(t, 0))
    } else if is(w, "mbox_append") {
        let p = text()
        let k = kind()
        let s = unhex()
        let t = num()
        let m = unhex()
        println(mbox_append(p, k, s, t, m))
    } else if is(w, "mbox_read") {
        let p = text()
        let m = mbox_load(p, kind())
        if m == 0 {
            println("none")
            return
        }
        print(mbox_count(m))
        for i in 0..mbox_count(m) {
            print(" ")
            hex(mbox_sender(m, i))
            print(" ")
            print(mbox_time(m, i))
            print(" ")
            let b = make(Buf)
            buf_init(b, 256)
            mbox_message(m, i, b)
            hex(buf_view(b))
            buf_free(b)
            free(b)
        }
        println("")
        mbox_free(m)
    } else if is(w, "mbox_save") {
        let p = text()
        let m = mbox_load(p, kind())
        let mask = word()
        let keep = make([bool], mask.len)
        for i in 0..mask.len {
            mut keep[i] = mask[i] == '1'
        }
        println(mbox_save(p, m, keep))
        mbox_free(m)
    } else if is(w, "md_make") {
        println(maildir_make(text()))
    } else if is(w, "md_deliver") {
        let p = text()
        let m = unhex()
        let f = unhex_str()
        let name = maildir_deliver(p, m, f)
        if name == 0 { println("0") } else { println(name) }
    } else if is(w, "md_scan") {
        let md = maildir_scan(text())
        if md == 0 {
            println("none")
            return
        }
        print(maildir_count(md))
        for i in 0..maildir_count(md) {
            print(" ")
            hex(maildir_name(md, i))
            print("/")
            hex(maildir_flags(md, i))
            print("/")
            print(maildir_is_new(md, i))
            print("/")
            print(maildir_size(md, i))
            print("/")
            print(maildir_time(md, i))
        }
        println("")
        maildir_free(md)
    } else if is(w, "md_sync") {
        let md = maildir_sync(text())
        if md == 0 {
            println("none")
            return
        }
        print(md.uidvalidity)
        print(" ")
        print(md.uidnext)
        print(" ")
        print(maildir_count(md))
        for i in 0..maildir_count(md) {
            print(" ")
            print(maildir_uid(md, i))
            print("/")
            hex(maildir_name(md, i))
            print("/")
            hex(maildir_flags(md, i))
        }
        println("")
        maildir_free(md)
    } else if is(w, "md_flags") || is(w, "md_addflag") || is(w, "md_delflag") || is(w, "md_read") || is(w, "md_remove") || is(w, "md_copy") {
        let p = text()
        let md = maildir_scan(p)
        let name = unhex()
        let i = find(md, name)
        if i < 0 {
            println("nothing")
        } else if is(w, "md_flags") {
            println(maildir_set_flags(md, i, unhex()))
        } else if is(w, "md_addflag") {
            println(maildir_add_flag(md, i, word()[0]))
        } else if is(w, "md_delflag") {
            println(maildir_remove_flag(md, i, word()[0]))
        } else if is(w, "md_read") {
            let t = maildir_read(md, i)
            hex(t)
            println("")
            free(t)
        } else if is(w, "md_remove") {
            println(maildir_remove(md, i))
        } else {
            let n = maildir_copy(md, i, text())
            if n == 0 { println("0") } else { println("1") }
        }
        if md != 0 { maildir_free(md) }
    } else if is(w, "md_clean") {
        println(maildir_clean(text()))
    } else if is(w, "md_folder") {
        let root = text()
        println(maildir_folder(root, unhex_str()))
    } else if is(w, "md_mkfolder") {
        let root = text()
        println(maildir_make_folder(root, unhex_str()))
    } else if is(w, "md_rmfolder") {
        let root = text()
        println(maildir_remove_folder(root, unhex_str()))
    } else if is(w, "md_mvfolder") {
        let root = text()
        let a = unhex_str()
        println(maildir_rename_folder(root, a, unhex_str()))
    } else if is(w, "md_folders") {
        names(maildir_folders(text()))
    } else if is(w, "mh_add") {
        let p = text()
        println(mh_add(p, unhex()))
    } else if is(w, "mh_list") {
        nums(mh_list(text()))
    } else if is(w, "mh_read") {
        let p = text()
        hex(mh_read(p, num()))
        println("")
    } else if is(w, "mh_remove") {
        let p = text()
        println(mh_remove(p, num()))
    } else if is(w, "mh_seqadd") {
        let p = text()
        let n = text()
        println(mh_seq_add(p, n, num()))
    } else if is(w, "mh_seqdel") {
        let p = text()
        let n = text()
        println(mh_seq_remove(p, n, num()))
    } else if is(w, "mh_seq") {
        let p = text()
        nums(mh_seq(p, text()))
    } else if is(w, "mh_folders") {
        names(mh_folders(text()))
    } else if is(w, "host") {
        maildir_host(unhex_str())
        println("ok")
    } else if is(w, "error") {
        println(g_mailbox_err)
    } else {
        println("what?")
    }
}

fn main() (r: i64) {
    let cap = 1 << 24
    mut g_in = make([u8], cap)
    let n = 0
    let k = 1
    while k > 0 && n < cap {
        mut k = __os_read(0, g_in.ptr + n, cap - n)
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
    while g_at < g_in.len {
        let w = word()
        if w.len > 0 { step(w) }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
