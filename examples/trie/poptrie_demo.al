// examples/trie/poptrie_demo.al: a routing table, by hand and from a
// file.
//
//   parser examples/trie/poptrie_demo.al demo.dfasm      (in the top folder)
//   dfvm-as demo.dfasm poptrie_demo --exec
//
//   ./poptrie_demo                      a table of seven routes, step by step
//   ./poptrie_demo ROUTES ADDRESS...    the next hop of every ADDRESS
//   ./poptrie_demo ROUTES -             the same for the addresses of the
//                                       standard input, one a line
//
// ROUTES is a file with a route a line, "PREFIX/LENGTH NEXTHOP": IPv4 or
// IPv6, and the next hop a number from 1 to 65535.  A line that starts
// with # is a comment.  With a file the program prints a line "ADDRESS
// NEXTHOP" for every address, with 0 for an address that has no route.
// IPv4 and IPv6 are two tables.

import "examples/trie/poptrie.al"
import "examples/trie/addr.al"

// The next hop of the address at `at` of text in its table (-1 when it
// is no address) and the place behind it.
fn next_hop(t4: *Poptrie, t6: *Poptrie, text: [u8], at: i64) (hop: i64, next: i64) {
    let (hi, lo, bits, n) = read_addr(text, at)
    mut next = n
    mut hop = -1
    if bits == 32 {
        mut hop = poptrie_lookup4(t4, u32(hi >> 32))
    } else if bits == 128 {
        mut hop = poptrie_lookup(t6, hi, lo)
    }
    return
}

// The routes of the text go into the routes of the two tables (not yet
// into the tries).  Gives how many there are, or minus the number of
// the first line that is no route.
fn read_routes(t4: *Poptrie, t6: *Poptrie, text: [u8]) (r: i64) {
    let at: i64 = 0
    let line: i64 = 0
    mut r = 0
    while at < text.len && r >= 0 {
        mut line = line + 1
        let a: i64 = word_start(text, at)
        if a < text.len && text[a] != '#' && text[a] != '\n' && text[a] != '\r' {
            let (hi, lo, len, bits, n) = read_prefix(text, a)
            let (hop, m) = read_number(text, word_start(text, n))
            if bits == 0 || hop < 1 || hop > 65535 {
                mut r = -line
            } else {
                if bits == 32 {
                    let e = rib_add(t4.rib, hi, lo, len, hop)
                } else {
                    let e = rib_add(t6.rib, hi, lo, len, hop)
                }
                mut r = r + 1
            }
        }
        mut at = line_end(text, at)
    }
}

// A line for every address of the text (they stand one a line, or one
// is the whole text).  Gives the number of words that are no address.
fn answer(t4: *Poptrie, t6: *Poptrie, text: [u8]) (bad: i64) {
    let at: i64 = 0
    mut bad = 0
    while at < text.len {
        let a: i64 = word_start(text, at)
        let b: i64 = word_end(text, a)
        if b > a {
            let (hop, n) = next_hop(t4, t6, text, a)
            let word = str_from(text[a..b])
            if hop < 0 || n != b {
                println(format("{word} is no address"))
                mut bad = bad + 1
            } else {
                println(format("{word} {hop}"))
            }
            str_free(word)
        }
        mut at = line_end(text, at)
    }
}

fn from_file(args: [string]) (r: i64) {
    let t4 = poptrie_new(18, 20, 22)
    let t6 = poptrie_new(18, 20, 22)
    let path = args[1]
    let text = os_read_file(path)
    if g_os_err != 0 {
        os_eprintln(format("poptrie_demo: cannot read {path}"))
        return 2
    }
    let n = read_routes(t4, t6, text)
    if n < 0 {
        let line = -n
        os_eprintln(format("poptrie_demo: {path}: line {line} is no route"))
        return 2
    }
    if poptrie_build(t4) != 0 || poptrie_build(t6) != 0 {
        os_eprintln("poptrie_demo: the table has no room for that many routes")
        return 2
    }
    let bad: i64 = 0
    for i in 2..args.len {
        if str_eq(args[i], "-") {
            mut bad = bad + answer(t4, t6, read_stdin())
        } else {
            mut bad = bad + answer(t4, t6, str_bytes(args[i]))
        }
    }
    mut r = 0
    if bad > 0 {
        mut r = 1
    }
}

// One route more (hop is its next hop) or less (hop is 0) in its table.
fn change(t4: *Poptrie, t6: *Poptrie, prefix: string, hop: i64) {
    let (hi, lo, len, bits, n) = read_prefix(str_bytes(prefix), 0)
    let t = t4
    if bits == 128 {
        mut t = t6
    }
    if hop == 0 {
        let e = poptrie_route_del(t, hi, lo, len)
        println(format("  {prefix} is taken away"))
    } else {
        let e = poptrie_route_add(t, hi, lo, len, hop)
        println(format("  {prefix} goes to next hop {hop}"))
    }
}

fn show(t4: *Poptrie, t6: *Poptrie, address: string) {
    let (hop, n) = next_hop(t4, t6, str_bytes(address), 0)
    if hop == 0 {
        println(format("  {address}: no route"))
    } else {
        println(format("  {address}: next hop {hop}"))
    }
}

fn size(t: *Poptrie, name: string) {
    let nodes = t.nb.used
    let leaves = t.lb.used
    let s = t.s
    println(format("  {name}: {nodes} nodes and {leaves} leaves behind a direct array of 2^{s} entries"))
}

fn main(args: [string]) (r: i64) {
    if args.len > 1 {
        mut r = from_file(args)
        return
    }
    // (small tables: room for 2^10 nodes and 2^12 leaves each)
    let t4 = poptrie_new(16, 10, 12)
    let t6 = poptrie_new(16, 10, 12)
    println("Routes, one after the other:")
    change(t4, t6, "0.0.0.0/0", 1)
    change(t4, t6, "10.0.0.0/8", 2)
    change(t4, t6, "10.1.0.0/16", 3)
    change(t4, t6, "10.1.2.0/24", 4)
    change(t4, t6, "10.1.2.128/25", 5)
    change(t4, t6, "2001:db8::/32", 6)
    change(t4, t6, "2001:db8:0:1::/64", 7)
    println("The route with the longest prefix that an address starts with is its route:")
    show(t4, t6, "10.1.2.3")
    show(t4, t6, "10.1.2.200")
    show(t4, t6, "10.1.9.9")
    show(t4, t6, "10.200.0.1")
    show(t4, t6, "192.0.2.1")
    show(t4, t6, "2001:db8:0:1::25")
    show(t4, t6, "2001:db8:ffff::1")
    show(t4, t6, "2001:db9::1")
    println("What the tries take:")
    size(t4, "IPv4")
    size(t6, "IPv6")
    println("A route less:")
    change(t4, t6, "10.1.2.0/24", 0)
    show(t4, t6, "10.1.2.3")
    show(t4, t6, "10.1.2.200")
    size(t4, "IPv4")
    println("Many addresses with one call (poptrie_lookup4_n):")
    let keys: [u32] = [0x0a010203, 0x0a0102c8, 0x0a010909, 0x0ac80001, 0xc0000201]
    let out: [u16] = make([u16], keys.len)
    let e = poptrie_lookup4_n(t4.dir, t4.nodes, t4.leaves, t4.s, keys, out)
    for i in 0..keys.len {
        let hop: i64 = out[i]
        print(format(" {hop}"))
    }
    println("")
    mut r = 0
}
