// The test program of lib/quic.al, which lib/tests/quic_check.py drives.
//
//   quic_test server PORT CHAIN KEY COUNT [ADDRESS [keys|now]]
//       An echo server on 127.0.0.1 (or ADDRESS) for the protocol "echo":
//       every stream of both ways gets its bytes back, in capitals, when
//       it has ended.  Prints "listening", and "closed ERROR" for every
//       connection that ended; it ends when COUNT of them have, or when
//       nothing came on a stream for a minute.  With keys it takes new
//       keys for a connection whenever it can (quic_key_update) and
//       prints "closed ERROR keys N", how often it did.  With now the
//       bytes go back as they come, before the stream has ended.
//   quic_test client HOST PORT ROOTS STREAMS BYTES [TEXT [PROTOCOL [keys]]]
//       Connects (offering PROTOCOL, "echo" without it; a HOST of
//       NAME@ADDRESS connects to ADDRESS with quic_connect_to and checks
//       the certificate against NAME), opens STREAMS
//       streams as the server allows them, sends BYTES bytes on each (the
//       letters of TEXT in turn, "abc..." without it) and their end,
//       reads the answers and prints "ready PROTOCOL", for each stream
//       "stream ID BYTES SUM", the count and the sum of the bytes of the
//       answer, and "closed ERROR"; "error ..." when it does not get
//       that far.  With keys it takes new keys whenever it can and
//       prints "keys N" before "closed".

import "lib/quic.al"
import "lib/os.al"

fn number(s: string) (r: i64) {
    let p: [u8] = str_bytes(s)
    mut r = 0
    for i in 0..p.len {
        mut r = r * 10 + p[i] - '0'
    }
}

fn put(s: string) {
    let n: i64 = os_write_str(1, s)
}

fn put_num(v: i64) {
    let b = make(Buf)
    buf_init(b, 32)
    buf_num(b, v)
    let n: i64 = os_write_all(1, buf_view(b))
    buf_free(b)
    free(b)
}

// One stream of the server: what came so far, and how much went back.
struct Echo {
    c: *Quic,
    id: i64,
    data: Buf,
    ended: i64,
    sent: i64
}

fn server(args: [string]) (r: i64) {
    let cfg: *TlsConfig = tls_config()
    mut r = 1
    if tls_config_files(cfg, args[3], args[4]) != 1 {
        put("error the certificate\n")
        return
    }
    tls_config_protocols(cfg, "echo")
    let a: *NetIp = make(NetIp)
    if args.len > 6 {
        net_ip_parse(str_bytes(args[6]), a)
    } else {
        net_ip_parse(str_bytes("127.0.0.1"), a)
    }
    let srv: *QuicServer = quic_listen(cfg, a, number(args[2]))
    if srv == 0 {
        put("error listen\n")
        return
    }
    put("listening\n")
    let left: i64 = number(args[5])
    let conns: [i64] = make([i64], 64)
    let nc: i64 = 0
    let echoes: [i64] = make([i64], 1024)
    let ne: i64 = 0
    let buf: [u8] = make([u8], 65536)
    let idle: i64 = 0
    let updates: [i64] = make([i64], 64)
    let keys: bool = args.len > 7 && str_eq(args[7], "keys")
    let now: bool = args.len > 7 && str_eq(args[7], "now")
    while left > 0 && idle < 6000 {
        quic_server_wait(srv, 10)
        mut idle = idle + 1
        let c: *Quic = quic_accept(srv)
        while c != 0 {
            if nc < 64 {
                mut conns[nc] = i64(c)
                mut updates[nc] = 0
                mut nc = nc + 1
            }
            mut c = quic_accept(srv)
        }
        let i: i64 = 0
        while i < nc {
            let c2: *Quic = conns[i]
            if keys && quic_key_update(c2) { mut updates[i] = updates[i] + 1 }
            // what came on its streams
            let id: i64 = quic_readable(c2)
            while id >= 0 {
                mut idle = 0
                let e: *Echo = 0
                for k in 0..ne {
                    let x: *Echo = echoes[k]
                    if x.c == c2 && x.id == id { mut e = x }
                }
                if e == 0 && ne < 1024 {
                    mut e = make(Echo)
                    mut e.c = c2
                    mut e.id = id
                    buf_init(&e.data, 4096)
                    mut echoes[ne] = i64(e)
                    mut ne = ne + 1
                }
                let n: i64 = quic_recv(c2, id, buf)
                while n > 0 {
                    for k in 0..n {
                        let ch: i64 = buf[k]
                        if ch >= 'a' && ch <= 'z' { mut ch = ch - 32 }
                        buf_byte(&e.data, ch)
                    }
                    mut n = quic_recv(c2, id, buf)
                }
                if n == 0 - 1 { mut e.ended = 1 }
                mut id = quic_readable(c2)
            }
            // the answers, as far as the streams take them
            for k in 0..ne {
                let e: *Echo = echoes[k]
                if e.c == c2 && e.sent >= 0 && (e.ended == 1 || now) {
                    let all: [u8] = buf_view(&e.data)
                    if e.sent < all.len || e.ended == 1 {
                        let took: i64 = quic_send(c2, e.id, all[e.sent..all.len], e.ended == 1)
                        if took >= 0 { mut e.sent = e.sent + took }
                        if (e.sent == all.len && e.ended == 1) || took < 0 { mut e.sent = 0 - 1 }
                    }
                }
            }
            if quic_closed(c2) {
                put("closed ")
                put_num(quic_error(c2))
                if keys {
                    put(" keys ")
                    put_num(updates[i])
                }
                put("\n")
                for k in 0..ne {
                    let e: *Echo = echoes[k]
                    if e.c == c2 { mut e.c = 0 }
                }
                quic_free(c2)
                mut conns[i] = conns[nc - 1]
                mut updates[i] = updates[nc - 1]
                mut nc = nc - 1
                mut left = left - 1
            } else {
                mut i = i + 1
            }
        }
    }
    quic_server_close(srv)
    mut r = 0
}

fn client(args: [string]) (r: i64) {
    let cfg: *TlsConfig = tls_config()
    mut r = 1
    let n: i64 = tls_config_roots_file(cfg, args[4])
    if args.len > 8 {
        tls_config_protocols(cfg, args[8])
    } else {
        tls_config_protocols(cfg, "echo")
    }
    let c: *Quic = 0
    let at: i64 = str_find(args[2], "@", 0)
    if at > 0 {
        let addrs: [NetIp] = make([NetIp], 1)
        if net_ip_parse(str_bytes(str_part(args[2], at + 1, __str_len(args[2]))), &addrs[0]) >= 0 {
            mut c = quic_connect_to(cfg, str_part(args[2], 0, at), addrs, number(args[3]))
        }
        free(addrs)
    } else {
        mut c = quic_connect(cfg, args[2], number(args[3]))
    }
    if c == 0 {
        put("error ")
        put(g_quic_err)
        put("\n")
        return
    }
    let turns: i64 = 0
    while !quic_ready(c) && !quic_closed(c) && turns < 3000 {
        quic_wait(c, 10)
        mut turns = turns + 1
    }
    if !quic_ready(c) {
        put("error no handshake: ")
        put(g_quic_err)
        put(" ")
        put_num(quic_error(c))
        put("\n")
        return
    }
    put("ready ")
    put(quic_protocol(c))
    put("\n")
    let streams: i64 = number(args[5])
    let bytes: i64 = number(args[6])
    let text: [u8] = str_bytes("abcdefghijklmnopqrstuvwxyz")
    if args.len > 7 { mut text = str_bytes(args[7]) }
    let data: [u8] = make([u8], bytes + 1)
    for i in 0..bytes {
        mut data[i] = text[i % text.len]
    }
    let ids: [i64] = make([i64], streams + 1)
    let sent: [i64] = make([i64], streams + 1)
    let got: [i64] = make([i64], streams + 1)
    let sums: [i64] = make([i64], streams + 1)
    let done: [i64] = make([i64], streams + 1)
    for i in 0..streams {
        mut ids[i] = 0 - 1
        mut sent[i] = 0
        mut got[i] = 0
        mut sums[i] = 0
        mut done[i] = 0
    }
    let buf: [u8] = make([u8], 65536)
    let left: i64 = streams
    let updates: i64 = 0
    mut turns = 0
    while left > 0 && !quic_closed(c) && turns < 6000 {
        if args.len > 9 && quic_key_update(c) { mut updates = updates + 1 }
        for i in 0..streams {
            // a stream is opened when the server allows one more
            if ids[i] < 0 { mut ids[i] = quic_open(c, true) }
            if ids[i] < 0 {
                // not yet
            } else if sent[i] < bytes || (bytes == 0 && sent[i] == 0) {
                let took: i64 = quic_send(c, ids[i], data[sent[i]..bytes], true)
                if took > 0 { mut sent[i] = sent[i] + took }
                if bytes == 0 { mut sent[i] = 1 }
            }
            if done[i] == 0 && ids[i] >= 0 {
                let k: i64 = quic_recv(c, ids[i], buf)
                while k > 0 {
                    for j in 0..k {
                        mut sums[i] = sums[i] + buf[j]
                    }
                    mut got[i] = got[i] + k
                    mut turns = 0
                    mut k = quic_recv(c, ids[i], buf)
                }
                if k == 0 - 1 {
                    mut done[i] = 1
                    mut left = left - 1
                }
            }
        }
        if left > 0 { quic_wait(c, 10) }
        mut turns = turns + 1
    }
    for i in 0..streams {
        put("stream ")
        put_num(ids[i])
        put(" ")
        put_num(got[i])
        put(" ")
        put_num(sums[i])
        put("\n")
    }
    if args.len > 9 {
        put("keys ")
        put_num(updates)
        put("\n")
    }
    quic_close(c, 0)
    quic_step(c)
    put("closed ")
    put_num(quic_error(c))
    put("\n")
    if left == 0 { mut r = 0 }
    quic_free(c)
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len > 5 && str_eq(args[1], "server") { mut r = server(args) }
    if args.len > 6 && str_eq(args[1], "client") { mut r = client(args) }
}
