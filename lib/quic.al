// lib/quic.al: QUIC version 1 (RFC 9000, RFC 9001, RFC 9002): connections
// over UDP with the handshake of TLS 1.3 (lib/tls.al), many streams of
// bytes in both directions, each with its own order and flow control, the
// client side and the server side.
//
// A client:
//
//   let cfg: *TlsConfig = tls_config()
//   let n: i64 = tls_config_system_roots(cfg)
//   let e: i64 = tls_config_protocols(cfg, "echo")       // ALPN
//   let c: *Quic = quic_connect(cfg, "example.com", 4433)
//   while !quic_ready(c) && !quic_closed(c) { let w: bool = quic_wait(c, 1000) }
//   let s: i64 = quic_open(c, true)                      // a stream both ways
//   let k: i64 = quic_send(c, s, data, true)             // its bytes, and its end
//   ... quic_wait(c, ms), then:
//   let got: i64 = quic_recv(c, s, buf)                  // bytes, 0 none yet, -1 its end
//   quic_close(c, 0)
//   quic_free(c)
//
// A server:
//
//   let cfg: *TlsConfig = tls_config()
//   let ok: i64 = tls_config_add(cfg, chain_pem, key_pem)
//   let e: i64 = tls_config_protocols(cfg, "echo")
//   let srv: *QuicServer = quic_listen(cfg, address, 4433)
//   ... in a loop: quic_server_wait(srv, ms), then
//   let c: *Quic = quic_accept(srv)                      // 0: none is new
//   ... and for every connection c:
//   let s: i64 = quic_readable(c)                        // a stream with bytes, -1 none
//   quic_recv(c, s, buf), quic_send(c, s, data, fin), quic_closed(c), quic_free(c)
//
// Nothing here blocks.  quic_step (quic_server_step) takes the datagrams
// that came, answers them and sends what waits; QUIC also has timers (a
// packet that was lost is sent again), so it must be called again after
// quic_timeout milliseconds even when nothing came.  quic_wait and
// quic_server_wait do both with poll, which holds the thread; a program
// with coroutines waits for quic_fd itself for at most quic_timeout.
//
// Streams have numbers: 0, 4, 8, ... are opened by the client for both
// directions, 1, 5, 9, ... by the server, 2, 6, ... and 3, 7, ... are
// streams of one direction.  quic_open opens the next one of this side;
// those of the other side appear through quic_readable.  quic_send takes
// as many bytes as fit in the memory of the stream (1 MiB) and gives how
// many; the other side's flow control decides when they go out.
//
// What it does: Initial, Handshake and 1-RTT packets with AES-128-GCM
// (TLS_AES_128_GCM_SHA256, which every implementation has), acknowledgments,
// detection of loss and new sending of what was lost, a congestion window
// (NewReno), flow control for streams and the connection, the limits on
// streams, PING, RESET_STREAM and STOP_SENDING from the other side,
// PATH_CHALLENGE answered, new keys during a connection (key updates,
// its own and the other side's), new connection ids of the other side, an
// idle timeout of 30 seconds, CONNECTION_CLOSE both ways, version
// negotiation by the server, the next address of a name when the first
// does not answer.  Datagrams are 1200 bytes at most.
//
// Not here: 0-RTT and resumption, Retry, migration to another address,
// connection ids of its own beyond the first, ECN, and datagrams larger
// than 1200 bytes.  Without migration a connection does not outlive a
// change of the network (Wi-Fi to cellular): it ends when the idle
// timeout passes, and the client connects again.
//
// On iOS it runs as elsewhere (lib/udp.al); an app looks names up with
// ios_resolve of lib/ios.al, the system's resolver, and connects with
// quic_connect_to.
//
// Import it as import "lib/quic.al" (it imports lib/udp.al, lib/tls.al,
// lib/dns.al and the libraries they import).

import "lib/buf.al"
import "lib/net.al"
import "lib/udp.al"
import "lib/dns.al"
import "lib/tls.al"
import "lib/str.al"

// === Numbers ===

const QUIC_VERSION = 1
const QUIC_DATAGRAM = 1200      // the most bytes of a datagram it sends
const QUIC_CID = 8              // the bytes of its own connection ids
const QUIC_TAG = 16             // the bytes of the tag of a packet

// The three kinds of packets with keys of their own, each with its own
// packet numbers and its own CRYPTO stream.
const QUIC_INITIAL = 0
const QUIC_HANDSHAKE = 1
const QUIC_APP = 2

// The types of packets with a long header.
const QUIC_LONG_INITIAL = 0
const QUIC_LONG_0RTT = 1
const QUIC_LONG_HANDSHAKE = 2
const QUIC_LONG_RETRY = 3

// The frames (RFC 9000, 19).
const QF_PADDING = 0
const QF_PING = 1
const QF_ACK = 2
const QF_ACK_ECN = 3
const QF_RESET_STREAM = 4
const QF_STOP_SENDING = 5
const QF_CRYPTO = 6
const QF_NEW_TOKEN = 7
const QF_STREAM = 8             // to 15: with the bits OFF 4, LEN 2, FIN 1
const QF_MAX_DATA = 16
const QF_MAX_STREAM_DATA = 17
const QF_MAX_STREAMS_BIDI = 18
const QF_MAX_STREAMS_UNI = 19
const QF_DATA_BLOCKED = 20
const QF_STREAM_DATA_BLOCKED = 21
const QF_STREAMS_BLOCKED_BIDI = 22
const QF_STREAMS_BLOCKED_UNI = 23
const QF_NEW_CONNECTION_ID = 24
const QF_RETIRE_CONNECTION_ID = 25
const QF_PATH_CHALLENGE = 26
const QF_PATH_RESPONSE = 27
const QF_CLOSE = 28             // CONNECTION_CLOSE of the transport
const QF_CLOSE_APP = 29         // ... of the application
const QF_HANDSHAKE_DONE = 30

// The errors of the transport (RFC 9000, 20.1).
const QUIC_NO_ERROR = 0
const QUIC_INTERNAL_ERROR = 1
const QUIC_FLOW_CONTROL_ERROR = 3
const QUIC_STREAM_LIMIT_ERROR = 4
const QUIC_STREAM_STATE_ERROR = 5
const QUIC_FINAL_SIZE_ERROR = 6
const QUIC_FRAME_ENCODING_ERROR = 7
const QUIC_TRANSPORT_PARAMETER_ERROR = 8
const QUIC_CONNECTION_ID_LIMIT_ERROR = 9
const QUIC_PROTOCOL_VIOLATION = 10
const QUIC_CRYPTO_ERROR = 256   // plus the alert of TLS

// The transport parameters (RFC 9000, 18.2).
const QTP_ORIGINAL_DCID = 0
const QTP_IDLE_TIMEOUT = 1
const QTP_MAX_UDP = 3
const QTP_MAX_DATA = 4
const QTP_STREAM_DATA_BIDI_LOCAL = 5
const QTP_STREAM_DATA_BIDI_REMOTE = 6
const QTP_STREAM_DATA_UNI = 7
const QTP_STREAMS_BIDI = 8
const QTP_STREAMS_UNI = 9
const QTP_ACK_DELAY_EXPONENT = 10
const QTP_MAX_ACK_DELAY = 11
const QTP_NO_MIGRATION = 12
const QTP_CID_LIMIT = 14
const QTP_INITIAL_SCID = 15

// What this side allows the other one.
const QUIC_WINDOW = 1048576         // the bytes of a stream it holds unread
const QUIC_CONN_WINDOW = 4194304    // ... and of all streams together
const QUIC_STREAMS = 100            // the streams of each kind
const QUIC_IDLE_MS = 30000          // the idle timeout
const QUIC_SEND_BUFFER = 1048576    // the bytes of a stream that wait to go
const QUIC_ROOM = 200               // bytes kept free for each packet that
                                    //   follows in the same datagram
const QUIC_PENDING = 256            // connections of a server whose handshake
                                    //   is not done: more are not begun
const QUIC_KEY_PACKETS = 4194304    // packets with the same keys: then this
                                    //   side takes new ones (the limit of
                                    //   AES-GCM is twice as many)

// What a packet that was sent carries, to send again when it is lost.
const QC_CRYPTO = 1
const QC_STREAM = 2
const QC_STREAM_FIN = 3             // bytes of a stream and its end
const QC_MAX_DATA = 4
const QC_MAX_STREAM_DATA = 5
const QC_HANDSHAKE_DONE = 6
const QC_MAX_STREAMS = 7
const QC_PING = 8
const QC_RESET = 9
const QC_RETIRE = 10                // RETIRE_CONNECTION_ID

// A packet that was sent is 21 words: its number, when (microseconds),
// its bytes, 1 when it asks for an acknowledgment, how many pieces it
// carries, and 4 pieces of 4 words (what, the stream, the offset, the
// length).
const QS_WORDS = 21
const QS_BYTES = 168
const QS_PIECES = 4

// The states of a connection.
const QUIC_AT_HANDSHAKE = 0
const QUIC_AT_READY = 1
const QUIC_AT_CLOSING = 2       // its CONNECTION_CLOSE is still to send
const QUIC_AT_CLOSED = 3

let g_quic_err: string = ""     // why the last connection failed

// === Sets of ranges ===
//
// A set of numbers as ranges [lo, hi), in order, none touching another:
// pairs of words in a Buf.  For the packet numbers that came, and for the
// bytes of a stream that came, were acknowledged or were lost.

fn qr_count(b: *Buf) (r: i64) {
    mut r = b.len / 16
}

fn qr_lo(b: *Buf, i: i64) (r: i64) {
    mut r = __mem_load(b.ptr + i * 16)
}

fn qr_hi(b: *Buf, i: i64) (r: i64) {
    mut r = __mem_load(b.ptr + i * 16 + 8)
}

// The set with the ranges of t (k of them) in place of its own.
fn qr_set(b: *Buf, t: i64, k: i64, size: i64) (r: i64) {
    buf_clear(b)
    mut r = buf_bytes(b, t, k * 16)
    __release(t, size)
}

// Add the numbers from lo to hi (not hi itself).
fn qr_add(b: *Buf, lo: i64, hi: i64) (r: i64) {
    mut r = 0
    if hi <= lo { return }
    let n: i64 = b.len / 16
    let size: i64 = (n + 1) * 16
    let t: i64 = __malloc(size)
    let k: i64 = 0
    let nlo: i64 = lo
    let nhi: i64 = hi
    let placed: bool = false
    for i in 0..n {
        let a: i64 = qr_lo(b, i)
        let z: i64 = qr_hi(b, i)
        if z < nlo {
            __mem_store(t + k * 16, a)
            __mem_store(t + k * 16 + 8, z)
            mut k = k + 1
        } else if a > nhi {
            if !placed {
                __mem_store(t + k * 16, nlo)
                __mem_store(t + k * 16 + 8, nhi)
                mut k = k + 1
                mut placed = true
            }
            __mem_store(t + k * 16, a)
            __mem_store(t + k * 16 + 8, z)
            mut k = k + 1
        } else {
            // they touch: one range
            if a < nlo { mut nlo = a }
            if z > nhi { mut nhi = z }
        }
    }
    if !placed {
        __mem_store(t + k * 16, nlo)
        __mem_store(t + k * 16 + 8, nhi)
        mut k = k + 1
    }
    mut r = qr_set(b, t, k, size)
}

// Take the numbers from lo to hi (not hi itself) out.
fn qr_remove(b: *Buf, lo: i64, hi: i64) (r: i64) {
    mut r = 0
    if hi <= lo || b.len == 0 { return }
    let n: i64 = b.len / 16
    let size: i64 = (n + 1) * 16
    let t: i64 = __malloc(size)
    let k: i64 = 0
    for i in 0..n {
        let a: i64 = qr_lo(b, i)
        let z: i64 = qr_hi(b, i)
        if z <= lo || a >= hi {
            __mem_store(t + k * 16, a)
            __mem_store(t + k * 16 + 8, z)
            mut k = k + 1
        } else {
            if a < lo {
                __mem_store(t + k * 16, a)
                __mem_store(t + k * 16 + 8, lo)
                mut k = k + 1
            }
            if z > hi {
                __mem_store(t + k * 16, hi)
                __mem_store(t + k * 16 + 8, z)
                mut k = k + 1
            }
        }
    }
    mut r = qr_set(b, t, k, size)
}

fn qr_has(b: *Buf, v: i64) (r: bool) {
    mut r = false
    for i in 0..b.len / 16 {
        if v >= qr_lo(b, i) && v < qr_hi(b, i) { mut r = true }
    }
}

// Where the numbers that are all there from v on end: v when v is not in
// the set.
fn qr_end(b: *Buf, v: i64) (r: i64) {
    mut r = v
    for i in 0..b.len / 16 {
        if v >= qr_lo(b, i) && v < qr_hi(b, i) { mut r = qr_hi(b, i) }
    }
}

// === Numbers of variable length, readers and writers ===

fn qw_var(b: *Buf, v: i64) (r: i64) {
    if v < 64 {
        buf_byte(b, v)
    } else if v < 16384 {
        buf_byte(b, 64 | (v >> 8))
        buf_byte(b, v & 255)
    } else if v < 1073741824 {
        buf_byte(b, 128 | (v >> 24))
        buf_byte(b, (v >> 16) & 255)
        buf_byte(b, (v >> 8) & 255)
        buf_byte(b, v & 255)
    } else {
        buf_byte(b, 192 | ((v >> 56) & 63))
        for i in 1..8 {
            buf_byte(b, (v >> (56 - 8 * i)) & 255)
        }
    }
    mut r = 0
}

// How many bytes qw_var writes for v.
fn qw_var_len(v: i64) (r: i64) {
    mut r = 8
    if v < 1073741824 { mut r = 4 }
    if v < 16384 { mut r = 2 }
    if v < 64 { mut r = 1 }
}

fn qw_u32(b: *Buf, v: i64) (r: i64) {
    buf_byte(b, (v >> 24) & 255)
    buf_byte(b, (v >> 16) & 255)
    buf_byte(b, (v >> 8) & 255)
    buf_byte(b, v & 255)
    mut r = 0
}

// A reader of the n bytes at p: at is where it stands, bad is 1 once it
// was asked for more than there is.
struct QuicRd {
    p: i64,
    n: i64,
    at: i64,
    bad: i64
}

fn qd_u8(d: *QuicRd) (r: i64) {
    mut r = 0
    if d.at < d.n {
        mut r = __byte_load(d.p, d.at)
        mut d.at = d.at + 1
    } else {
        mut d.bad = 1
    }
}

fn qd_var(d: *QuicRd) (r: i64) {
    let first: i64 = qd_u8(d)
    let more: i64 = (1 << (first >> 6)) - 1
    mut r = first & 63
    for i in 0..more {
        mut r = (r << 8) | qd_u8(d)
    }
}

// The address of the next n bytes, which are passed over; 0 when they are
// not there.
fn qd_take(d: *QuicRd, n: i64) (r: i64) {
    mut r = 0
    if n >= 0 && d.at + n <= d.n {
        mut r = d.p + d.at
        mut d.at = d.at + n
    } else {
        mut d.bad = 1
    }
}

// === Keys ===

// The keys of one direction of one kind of packet.
struct QuicKey {
    on: i64,            // 1 once they are there
    aes: i64,           // the context of lib/aes.al for the packets
    hp: i64,            // ... and for the protection of headers
    iv: i64             // 12 bytes
}

// The key and the iv of packets of the traffic secret (32 bytes at
// secret): "quic key" and "quic iv" (RFC 9001, 5.1).
fn quic_key_data(k: *QuicKey, secret: i64) (r: i64) {
    let tmp: i64 = __alloca(32)
    if k.aes == 0 {
        mut k.aes = __malloc(aes_size())
        mut k.iv = __malloc(16)
    }
    tls_label(32, secret, "quic key", 0, 0, tmp, 16)
    aes_key(k.aes, view([u8], tmp, 16))
    tls_label(32, secret, "quic iv", 0, 0, k.iv, 12)
    __mem_store(tmp, 0)
    __mem_store(tmp + 8, 0)
    mut k.on = 1
    mut r = 0
}

// All keys of the traffic secret: those of quic_key_data and "quic hp",
// the key that protects headers.
fn quic_key_set(k: *QuicKey, secret: i64) (r: i64) {
    let tmp: i64 = __alloca(32)
    if k.hp == 0 { mut k.hp = __malloc(aes_size()) }
    tls_label(32, secret, "quic hp", 0, 0, tmp, 16)
    aes_key(k.hp, view([u8], tmp, 16))
    __mem_store(tmp, 0)
    __mem_store(tmp + 8, 0)
    mut r = quic_key_data(k, secret)
}

// The traffic secret that follows the one at secret (32 bytes), in its
// place: "quic ku" (RFC 9001, 6.1).
fn quic_secret_next(secret: i64) (r: i64) {
    let tmp: i64 = __alloca(32)
    tls_label(32, secret, "quic ku", 0, 0, tmp, 32)
    buf_copy(secret, tmp, 32)
    for i in 0..4 {
        __mem_store(tmp + i * 8, 0)
    }
    mut r = 0
}

// The key and the iv of the secret that follows the one at secret.
fn quic_key_next(k: *QuicKey, secret: i64) (r: i64) {
    let tmp: i64 = __alloca(32)
    buf_copy(tmp, secret, 32)
    quic_secret_next(tmp)
    quic_key_data(k, tmp)
    for i in 0..4 {
        __mem_store(tmp + i * 8, 0)
    }
    mut r = 0
}

// The key and the iv of from, also in to.
fn quic_key_copy(to: *QuicKey, from: *QuicKey) (r: i64) {
    if to.aes == 0 {
        mut to.aes = __malloc(aes_size())
        mut to.iv = __malloc(16)
    }
    buf_copy(to.aes, from.aes, aes_size())
    buf_copy(to.iv, from.iv, 12)
    mut to.on = 1
    mut r = 0
}

fn quic_key_free(k: *QuicKey) {
    if k.aes != 0 {
        aes_wipe(k.aes)
        __release(k.aes, aes_size())
        __release(k.iv, 16)
        mut k.aes = 0
    }
    if k.hp != 0 {
        aes_wipe(k.hp)
        __release(k.hp, aes_size())
        mut k.hp = 0
    }
    mut k.on = 0
}

// The keys of Initial packets, which both sides work out of the
// connection id that the client's first packet is sent to (RFC 9001,
// 5.2): mine to send, theirs to open.
fn quic_initial_keys(mine: *QuicKey, theirs: *QuicKey, dcid: i64, n: i64, server: i64) (r: i64) {
    let st: i64 = __alloca(2976)
    let initial: i64 = __alloca(32)
    let cl: i64 = __alloca(32)
    let sv: i64 = __alloca(32)
    // the salt of version 1
    tls_hmac_init(32, st, i64("\x38\x76\x2c\xf7\xf5\x59\x34\xb3\x4d\x17\x9a\xe6\xa4\xc8\x0c\xad\xcc\xbb\x7f\x0a"), 20)
    tls_hmac_add(32, st, dcid, n)
    tls_hmac_end(32, st, initial)
    tls_label(32, initial, "client in", 0, 0, cl, 32)
    tls_label(32, initial, "server in", 0, 0, sv, 32)
    if server == 1 {
        quic_key_set(mine, sv)
        quic_key_set(theirs, cl)
    } else {
        quic_key_set(mine, cl)
        quic_key_set(theirs, sv)
    }
    mut r = 0
}

// The nonce of the packet number pn: the iv with pn added (xor) at its
// end, to out (12 bytes).
fn quic_nonce(k: *QuicKey, pn: i64, out: i64) (r: i64) {
    buf_copy(out, k.iv, 12)
    for i in 0..8 {
        __byte_store(out, 4 + i, __byte_load(out, 4 + i) ^ ((pn >> (56 - 8 * i)) & 255))
    }
    mut r = 0
}

// === Streams ===

// The bytes of a stream that this side sends (also of a CRYPTO stream).
struct QuicOut {
    data: Buf,          // the bytes from the offset base on
    base: i64,          // what lies below it was acknowledged and is gone
    next: i64,          // the offset of the first byte that never went out
    lost: Buf,          // ranges that were lost and go out again
    acked: Buf,         // ranges that were acknowledged
    limit: i64,         // the other side's flow control: bytes below it go
    fin: i64,           // 1: the stream ends behind its bytes
    fin_sent: i64,      // 1 once the end went out
    fin_acked: i64
}

// The bytes of a stream that came.
struct QuicIn {
    data: Buf,          // the bytes from the offset base on
    base: i64,          // the offset of the next byte the program reads
    got: Buf,           // the ranges that came (from base on)
    high: i64,          // the highest offset that came
    size: i64,          // the final size of the stream, -1 not known yet
    limit: i64          // what this side allowed: bytes below it may come
}

struct QuicStream {
    id: i64,
    tx: *QuicOut,       // 0: a stream that only comes
    rx: *QuicIn,        // 0: a stream that only goes
    more: i64,          // 1: a new MAX_STREAM_DATA is to send
    reset: i64,         // 1: the other side gave the stream up (RESET_STREAM)
    stopped: i64,       // 1: the other side reads no more (STOP_SENDING)
    reset_due: i64,     // 1: a RESET_STREAM is to send for that
    reset_acked: i64,   // 1 once it was acknowledged
    seen: i64           // 1 once the program has read it to its end
}

fn quic_out_new(limit: i64) (r: *QuicOut) {
    let o = make(QuicOut)
    buf_init(&o.data, 1024)
    buf_init(&o.lost, 64)
    buf_init(&o.acked, 64)
    mut o.limit = limit
    mut r = o
}

fn quic_out_free(o: *QuicOut) {
    if o != 0 {
        buf_free(&o.data)
        buf_free(&o.lost)
        buf_free(&o.acked)
        free(o)
    }
}

fn quic_in_new(limit: i64) (r: *QuicIn) {
    let q = make(QuicIn)
    buf_init(&q.data, 1024)
    buf_init(&q.got, 64)
    mut q.size = 0 - 1
    mut q.limit = limit
    mut r = q
}

fn quic_in_free(q: *QuicIn) {
    if q != 0 {
        buf_free(&q.data)
        buf_free(&q.got)
        free(q)
    }
}

// 1 when the stream has something to send now: lost bytes, new bytes
// within the limit, or its end.
fn quic_out_wants(o: *QuicOut) (r: bool) {
    mut r = false
    if o.lost.len > 0 { mut r = true }
    let end: i64 = o.base + o.data.len
    if o.next < end && o.next < o.limit { mut r = true }
    if o.fin == 1 && o.fin_sent == 0 && o.next >= end { mut r = true }
}

// true when the end of the stream and all its bytes were acknowledged
// (the end may be acknowledged before bytes in front of it).
fn quic_out_done(o: *QuicOut) (r: bool) {
    mut r = o.fin_acked == 1 && o.data.len == 0
}

// The bytes [off, off + n) of the stream came, with its end when fin is 1.
// 0, or an error of the transport.
fn quic_in_put(q: *QuicIn, off: i64, p: i64, n: i64, fin: i64) (r: i64) {
    mut r = 0
    let end: i64 = off + n
    if end > q.limit {
        mut r = QUIC_FLOW_CONTROL_ERROR
        return
    }
    if fin == 1 {
        if (q.size >= 0 && q.size != end) || end < q.high { mut r = QUIC_FINAL_SIZE_ERROR }
        mut q.size = end
    }
    if q.size >= 0 && end > q.size { mut r = QUIC_FINAL_SIZE_ERROR }
    if r != 0 { return }
    // what the program has read already is not kept again
    let a: i64 = off
    if a < q.base { mut a = q.base }
    if end > a {
        let need: i64 = end - q.base
        if need > q.data.len {
            buf_room(&q.data, need - q.data.len)
            // the gap in front of the new bytes is no data: zeros
            for i in q.data.len..need {
                __byte_store(q.data.ptr, i, 0)
            }
            mut q.data.len = need
        }
        buf_copy(q.data.ptr + (a - q.base), p + (a - off), end - a)
        qr_add(&q.got, a, end)
    }
}

// How many bytes the program can read now.
fn quic_in_ready(q: *QuicIn) (r: i64) {
    mut r = qr_end(&q.got, q.base) - q.base
}

// 1 when the stream has ended and all its bytes were read.
fn quic_in_done(q: *QuicIn) (r: bool) {
    mut r = q.size >= 0 && q.base >= q.size
}

// Up to n bytes to the address p: how many.
fn quic_in_take(q: *QuicIn, p: i64, n: i64) (r: i64) {
    mut r = quic_in_ready(q)
    if r > n { mut r = n }
    if r > 0 {
        buf_copy(p, q.data.ptr, r)
        buf_drop(&q.data, r)
        mut q.base = q.base + r
        qr_remove(&q.got, 0, q.base)
    }
}

// === A connection ===

// One of the three kinds of packets: its numbers, what came, what was
// sent and waits for its acknowledgment, its CRYPTO stream and its keys.
struct QuicSpace {
    next_pn: i64,       // the number of the next packet to send
    largest_acked: i64, // the largest number the other side acknowledged, -1
    got: Buf,           // the numbers of the packets that came (ranges)
    floor: i64,         // packets below it came or are too old to count
    largest_got: i64,   // the largest of them, -1
    largest_at: i64,    // when it came (microseconds)
    ack_due: i64,       // 1: an acknowledgment is to send
    sent: Buf,          // the packets sent and not yet acknowledged
    loss_at: i64,       // when the next of them counts as lost, 0 none
    cs: *QuicOut,       // the bytes of the handshake to send
    cr: *QuicIn,        // ... that came
    rx: QuicKey,        // the keys of packets that come
    tx: QuicKey,        // ... and to send
    gone: i64           // 1 once the keys are thrown away
}

struct Quic {
    fd: i64,
    server: i64,        // 1 for the server side
    owner: *QuicServer, // its server, or 0
    addr: NetIp,        // the other side
    port: i64,
    addrs: [NetIp],     // the client: the addresses of the server's name,
    addr_n: i64,        //   how many they are,
    addr_i: i64,        //   and which one it tries now
    t: *Tls,
    scid: i64,          // its own connection id (QUIC_CID bytes)
    dcid: i64,          // the other side's (up to 20 bytes)
    dcid_n: i64,
    dcid_seq: i64,      // its sequence number there
    spare: i64,         // one more id of the other side, for when it takes
    spare_n: i64,       //   the one in use back (up to 20 bytes),
    spare_seq: i64,     //   and its sequence number, -1 for none
    retire_to: i64,     // the ids below this number are given back:
    retire_sent: i64,   //   those below this one have been
    secrets: i64,       // the traffic secrets of 1-RTT packets now: 32
                        //   bytes for those that come, 32 for those to send
    rx_phase: i64,      // the key phase (0 or 1) of the packets that come
    rx_first: i64,      // the lowest number of a packet of that phase
    rx_next: QuicKey,   // the keys of the phase after it, made ahead
    rx_old: QuicKey,    // ... and of the phase before, for late packets
    tx_phase: i64,      // the key phase of the packets to send
    tx_first: i64,      // the number of the first packet of that phase
    tx_count: i64,      // how many packets went with these keys
    odcid: i64,         // the id the client's first packet went to
    odcid_n: i64,
    peer_known: i64,    // the client: 1 once the server's id is known
    sp0: *QuicSpace,    // Initial
    sp1: *QuicSpace,    // Handshake
    sp2: *QuicSpace,    // 1-RTT
    state: i64,         // QUIC_AT_...
    confirmed: i64,     // 1 once the handshake is confirmed
    done_due: i64,      // the server: HANDSHAKE_DONE is to send
    drop_hs: i64,       // 1: the Handshake keys go after the next send
    streams: [i64],     // the streams (addresses of QuicStream)
    nstreams: i64,
    turn: i64,          // the stream that sends first next time
    next_bidi: i64,     // how many streams this side has opened
    next_uni: i64,
    peer_bidi: i64,     // how many the other side has opened
    peer_uni: i64,
    p_params: i64,      // 1 once the other side's parameters are read
    p_max_data: i64,    // what the other side allows: all streams together
    p_sd_bidi_local: i64,   // a stream that it opened
    p_sd_bidi_remote: i64,  // a stream that this side opened
    p_sd_uni: i64,
    p_streams_bidi: i64,
    p_streams_uni: i64,
    p_idle_ms: i64,
    p_ack_exp: i64,
    p_ack_delay: i64,   // its max_ack_delay, microseconds
    data_sent: i64,     // the bytes of streams sent (not those sent again)
    data_got: i64,      // the bytes of streams that came (highest offsets)
    data_read: i64,     // ... that the program has read
    max_data: i64,      // what this side allows for all streams together
    more_data: i64,     // 1: a new MAX_DATA is to send
    max_bidi: i64,      // how many streams the other side may open
    max_uni: i64,
    more_streams: i64,  // 1: new MAX_STREAMS are to send
    srtt: i64,          // the round trip time (microseconds), 0 not known
    rttvar: i64,
    min_rtt: i64,
    pto_count: i64,     // probes in a row without an answer
    probe: i64,         // packets to send whatever the window says
    ping: i64,          // 1: a PING is to send, in packets of the
    ping_lvl: i64,      //   kind ping_lvl
    rec: i64,           // the record of the packet being made (QS_BYTES)
    asks: i64,          // 1: the packet just made asks for an acknowledgment
    cwnd: i64,          // the congestion window, bytes
    ssthresh: i64,
    in_flight: i64,     // bytes sent and not acknowledged
    recovery_at: i64,   // when the window was last cut
    last_got_at: i64,   // when the last packet came
    last_sent_at: i64,  // when the last packet that asks for an answer went
    err: i64,           // the error that ends the connection
    err_app: i64,       // 1: it is the program's code (quic_close)
    their_err: i64,     // 1: the other side closed, err is its code
    validated: i64,     // the server: the client's address is proven
    got_bytes: i64,     // the server: bytes that came and went before that
    sent_bytes: i64,
    path: i64,          // the 8 bytes of a PATH_CHALLENGE to answer
    path_due: i64,
    accepted: i64,      // the server: quic_accept has given it
    dg: Buf,            // the datagram being made
    rb: Buf             // the datagram that came
}

fn quic_now() (r: i64) {
    mut r = __time_ns() / 1000
}

fn quic_space(c: *Quic, lvl: i64) (r: *QuicSpace) {
    mut r = c.sp0
    if lvl == QUIC_HANDSHAKE { mut r = c.sp1 }
    if lvl == QUIC_APP { mut r = c.sp2 }
}

fn quic_space_new() (r: *QuicSpace) {
    let sp = make(QuicSpace)
    buf_init(&sp.got, 64)
    buf_init(&sp.sent, 1024)
    mut sp.largest_acked = 0 - 1
    mut sp.largest_got = 0 - 1
    // the handshake has no flow control: what TLS allows is the limit
    mut sp.cs = quic_out_new(1 << 40)
    mut sp.cr = quic_in_new(1 << 20)
    mut r = sp
}

fn quic_space_free(sp: *QuicSpace) {
    buf_free(&sp.got)
    buf_free(&sp.sent)
    quic_out_free(sp.cs)
    quic_in_free(sp.cr)
    quic_key_free(&sp.rx)
    quic_key_free(&sp.tx)
    free(sp)
}

// The keys of a kind of packet are thrown away: what was sent with them
// and not acknowledged counts no longer.
fn quic_space_drop(c: *Quic, sp: *QuicSpace) (r: i64) {
    if sp.gone == 0 {
        let p: i64 = sp.sent.ptr
        for i in 0..sp.sent.len / QS_BYTES {
            mut c.in_flight = c.in_flight - __mem_load(p + i * QS_BYTES + 16)
        }
        buf_clear(&sp.sent)
        quic_key_free(&sp.rx)
        quic_key_free(&sp.tx)
        mut sp.loss_at = 0
        mut sp.ack_due = 0
        mut sp.gone = 1
    }
    mut r = 0
}

// A connection in memory: its spaces, its windows, nothing sent yet.
fn quic_new(fd: i64, server: i64) (r: *Quic) {
    let c = make(Quic)
    mut c.fd = fd
    mut c.server = server
    mut c.scid = __malloc(QUIC_CID)
    mut c.dcid = __malloc(24)
    mut c.odcid = __malloc(24)
    mut c.path = __malloc(8)
    mut c.rec = __malloc(QS_BYTES)
    mut c.spare = __malloc(24)
    mut c.spare_seq = 0 - 1
    mut c.secrets = __malloc(64)
    __random(c.scid, QUIC_CID)
    mut c.sp0 = quic_space_new()
    mut c.sp1 = quic_space_new()
    mut c.sp2 = quic_space_new()
    mut c.streams = make([i64], 16)
    mut c.max_data = QUIC_CONN_WINDOW
    mut c.max_bidi = QUIC_STREAMS
    mut c.max_uni = QUIC_STREAMS
    mut c.p_ack_exp = 3
    mut c.p_ack_delay = 25000
    mut c.cwnd = 10 * QUIC_DATAGRAM
    mut c.ssthresh = 1 << 40
    mut c.last_got_at = quic_now()
    buf_init(&c.dg, 4096)
    buf_init(&c.rb, 4096)
    mut r = c
}

// --- transport parameters ---

fn quic_tp(b: *Buf, id: i64, v: i64) (r: i64) {
    qw_var(b, id)
    qw_var(b, qw_var_len(v))
    mut r = qw_var(b, v)
}

// The parameters of this side for the handshake of TLS.
fn quic_params_out(c: *Quic, b: *Buf) (r: i64) {
    if c.server == 1 {
        qw_var(b, QTP_ORIGINAL_DCID)
        qw_var(b, c.odcid_n)
        buf_bytes(b, c.odcid, c.odcid_n)
    }
    quic_tp(b, QTP_IDLE_TIMEOUT, QUIC_IDLE_MS)
    quic_tp(b, QTP_MAX_UDP, 1452)
    quic_tp(b, QTP_MAX_DATA, QUIC_CONN_WINDOW)
    quic_tp(b, QTP_STREAM_DATA_BIDI_LOCAL, QUIC_WINDOW)
    quic_tp(b, QTP_STREAM_DATA_BIDI_REMOTE, QUIC_WINDOW)
    quic_tp(b, QTP_STREAM_DATA_UNI, QUIC_WINDOW)
    quic_tp(b, QTP_STREAMS_BIDI, QUIC_STREAMS)
    quic_tp(b, QTP_STREAMS_UNI, QUIC_STREAMS)
    qw_var(b, QTP_NO_MIGRATION)
    qw_var(b, 0)
    qw_var(b, QTP_INITIAL_SCID)
    qw_var(b, QUIC_CID)
    mut r = buf_bytes(b, c.scid, QUIC_CID)
}

// The parameters of the other side: 0, or an error of the transport.
fn quic_params_in(c: *Quic, p: [u8]) (r: i64) {
    let d = make(QuicRd)
    mut d.p = p.ptr
    mut d.n = p.len
    mut r = 0
    let scid_ok: bool = false
    while d.at < d.n && d.bad == 0 {
        let id: i64 = qd_var(d)
        let n: i64 = qd_var(d)
        let at: i64 = d.at
        let q: i64 = qd_take(d, n)
        if q != 0 {
            // most of them are one number
            let x = make(QuicRd)
            mut x.p = q
            mut x.n = n
            let v: i64 = 0
            if n > 0 && id != QTP_ORIGINAL_DCID && id != QTP_INITIAL_SCID { mut v = qd_var(x) }
            free(x)
            if id == QTP_IDLE_TIMEOUT { mut c.p_idle_ms = v }
            if id == QTP_MAX_UDP && v < 1200 { mut r = QUIC_TRANSPORT_PARAMETER_ERROR }
            if id == QTP_MAX_DATA { mut c.p_max_data = v }
            if id == QTP_STREAM_DATA_BIDI_LOCAL { mut c.p_sd_bidi_local = v }
            if id == QTP_STREAM_DATA_BIDI_REMOTE { mut c.p_sd_bidi_remote = v }
            if id == QTP_STREAM_DATA_UNI { mut c.p_sd_uni = v }
            if id == QTP_STREAMS_BIDI { mut c.p_streams_bidi = v }
            if id == QTP_STREAMS_UNI { mut c.p_streams_uni = v }
            if id == QTP_ACK_DELAY_EXPONENT {
                mut c.p_ack_exp = v
                if v > 20 { mut r = QUIC_TRANSPORT_PARAMETER_ERROR }
            }
            if id == QTP_MAX_ACK_DELAY { mut c.p_ack_delay = v * 1000 }
            if id == QTP_INITIAL_SCID {
                // the id that its packets come from
                mut scid_ok = n == c.dcid_n
                for i in 0..n {
                    if scid_ok && __byte_load(q, i) != __byte_load(c.dcid, i) { mut scid_ok = false }
                }
            }
            if id == QTP_ORIGINAL_DCID && c.server == 0 {
                let same: bool = n == c.odcid_n
                for i in 0..n {
                    if same && __byte_load(q, i) != __byte_load(c.odcid, i) { mut same = false }
                }
                if !same { mut r = QUIC_TRANSPORT_PARAMETER_ERROR }
            }
        }
    }
    if d.bad == 1 || !scid_ok { mut r = QUIC_TRANSPORT_PARAMETER_ERROR }
    free(d)
    mut c.p_params = 1
    // the streams that are open already get their limits
    for i in 0..c.nstreams {
        let s: *QuicStream = c.streams[i]
        if s.tx != 0 {
            mut s.tx.limit = c.p_sd_bidi_remote
            if (s.id & 1) != c.server { mut s.tx.limit = c.p_sd_bidi_local }
            if s.id & 2 != 0 { mut s.tx.limit = c.p_sd_uni }
        }
    }
}

// --- errors and the end ---

// The connection ends with an error of the transport: a CONNECTION_CLOSE
// goes out, then nothing more.
fn quic_fail(c: *Quic, code: i64, why: string) (r: i64) {
    if c.state < QUIC_AT_CLOSING {
        mut c.err = code
        mut c.err_app = 0
        mut c.state = QUIC_AT_CLOSING
        mut g_quic_err = why
    }
    mut r = 0 - 1
}

// End the connection with the program's code: the other side learns it,
// and all streams end there.
fn quic_close(c: *Quic, code: i64) {
    if c.state < QUIC_AT_CLOSING {
        mut c.err = code
        mut c.err_app = 1
        mut c.state = QUIC_AT_CLOSING
    }
}

fn quic_ready(c: *Quic) (r: bool) {
    mut r = c.state == QUIC_AT_READY
}

fn quic_closed(c: *Quic) (r: bool) {
    mut r = c.state == QUIC_AT_CLOSED
}

// The error that ended the connection: 0 for none (an idle timeout, or a
// close without an error), else the code of the transport (QUIC_...; 256
// and more: 256 plus an alert of TLS) or of the program on the other side.
fn quic_error(c: *Quic) (r: i64) {
    mut r = c.err
}

fn quic_fd(c: *Quic) (r: i64) {
    mut r = c.fd
}

// The protocol that the two sides agreed on (ALPN), "" before that.
fn quic_protocol(c: *Quic) (r: string) {
    mut r = tls_protocol(c.t)
}

// --- streams ---

fn quic_stream(c: *Quic, id: i64) (r: *QuicStream) {
    mut r = 0
    for i in 0..c.nstreams {
        let s: *QuicStream = c.streams[i]
        if s.id == id { mut r = s }
    }
}

fn quic_stream_add(c: *Quic, id: i64, tx_limit: i64, rx_limit: i64) (r: *QuicStream) {
    let s = make(QuicStream)
    mut s.id = id
    if tx_limit >= 0 { mut s.tx = quic_out_new(tx_limit) }
    if rx_limit >= 0 { mut s.rx = quic_in_new(rx_limit) }
    if c.nstreams == c.streams.len {
        let bigger: [i64] = make([i64], c.streams.len * 2)
        for i in 0..c.nstreams {
            mut bigger[i] = c.streams[i]
        }
        free(c.streams)
        mut c.streams = bigger
    }
    mut c.streams[c.nstreams] = i64(s)
    mut c.nstreams = c.nstreams + 1
    mut r = s
}

// Open the next stream of this side: both ways, or only from here to
// there.  Its number, or -1 when the other side allows no more streams
// yet (or the handshake is not done).
fn quic_open(c: *Quic, both: bool) (r: i64) {
    mut r = 0 - 1
    if c.state != QUIC_AT_READY { return }
    if both {
        if c.next_bidi < c.p_streams_bidi {
            mut r = c.next_bidi * 4 + c.server
            mut c.next_bidi = c.next_bidi + 1
            let s: *QuicStream = quic_stream_add(c, r, c.p_sd_bidi_remote, QUIC_WINDOW)
        }
    } else {
        if c.next_uni < c.p_streams_uni {
            mut r = c.next_uni * 4 + c.server + 2
            mut c.next_uni = c.next_uni + 1
            let s: *QuicStream = quic_stream_add(c, r, c.p_sd_uni, 0 - 1)
        }
    }
}

// The stream id of the other side, made when its first frame comes.  0
// when there is no such stream (and c.err says why when that is an error).
fn quic_stream_of(c: *Quic, id: i64, receiving: bool) (r: *QuicStream) {
    mut r = quic_stream(c, id)
    if r != 0 { return }
    let mine: bool = (id & 1) == c.server
    let uni: bool = id & 2 != 0
    let index: i64 = id >> 2
    if mine {
        // one of this side's that it never opened, or one that is gone
        let opened: i64 = c.next_bidi
        if uni { mut opened = c.next_uni }
        if index >= opened { quic_fail(c, QUIC_STREAM_STATE_ERROR, "a frame for a stream that was never opened") }
        return
    }
    if uni && !receiving {
        quic_fail(c, QUIC_STREAM_STATE_ERROR, "a frame about sending on a stream that only comes")
        return
    }
    let limit: i64 = c.max_bidi
    if uni { mut limit = c.max_uni }
    if index >= limit {
        quic_fail(c, QUIC_STREAM_LIMIT_ERROR, "more streams than allowed")
        return
    }
    // the streams below it are open with it
    if uni {
        while c.peer_uni <= index {
            mut r = quic_stream_add(c, c.peer_uni * 4 + 2 + (1 - c.server), 0 - 1, QUIC_WINDOW)
            mut c.peer_uni = c.peer_uni + 1
        }
    } else {
        while c.peer_bidi <= index {
            mut r = quic_stream_add(c, c.peer_bidi * 4 + (1 - c.server), c.p_sd_bidi_local, QUIC_WINDOW)
            mut c.peer_bidi = c.peer_bidi + 1
        }
    }
}

// Bytes for the stream, and its end with fin: how many it took (all of
// them unless the memory of the stream is full; the rest is for a later
// call), or -1 when the stream is not one to send on, has ended, or the
// connection is closed.
fn quic_send(c: *Quic, id: i64, data: [u8], fin: bool) (r: i64) {
    let s: *QuicStream = quic_stream(c, id)
    mut r = 0 - 1
    if s == 0 || c.state >= QUIC_AT_CLOSING { return }
    let o: *QuicOut = s.tx
    if o == 0 || o.fin == 1 || s.stopped == 1 { return }
    mut r = QUIC_SEND_BUFFER - o.data.len
    if r > data.len { mut r = data.len }
    if r < 0 { mut r = 0 }
    buf_bytes(&o.data, data.ptr, r)
    if fin && r == data.len { mut o.fin = 1 }
}

// Read from the stream into buf: how many bytes; 0 when none are there
// now; -1 at its end (all bytes were read, or the other side gave it up);
// -2 when there is no such stream.
fn quic_recv(c: *Quic, id: i64, buf: [u8]) (r: i64) {
    let s: *QuicStream = quic_stream(c, id)
    mut r = 0 - 2
    if s == 0 || s.rx == 0 { return }
    let q: *QuicIn = s.rx
    mut r = quic_in_take(q, buf.ptr, buf.len)
    if r > 0 {
        // room for more: the limits move when half of a window is used
        mut c.data_read = c.data_read + r
        if c.max_data - c.data_read < QUIC_CONN_WINDOW / 2 {
            mut c.max_data = c.data_read + QUIC_CONN_WINDOW
            mut c.more_data = 1
        }
        if q.size < 0 && q.limit - q.base < QUIC_WINDOW / 2 {
            mut q.limit = q.base + QUIC_WINDOW
            mut s.more = 1
        }
    } else if quic_in_done(q) || s.reset == 1 {
        mut r = 0 - 1
        mut s.seen = 1
    }
}

// A stream that has bytes to read, or has ended and was not read to its
// end yet: its number, or -1.
fn quic_readable(c: *Quic) (r: i64) {
    mut r = 0 - 1
    for i in 0..c.nstreams {
        let s: *QuicStream = c.streams[i]
        if r < 0 && s.rx != 0 {
            if quic_in_ready(s.rx) > 0 { mut r = s.id }
            if s.seen == 0 && (quic_in_done(s.rx) || s.reset == 1) { mut r = s.id }
        }
    }
}

// true when the stream id was open once: it is still, or it is done and
// forgotten.
fn quic_stream_was(c: *Quic, id: i64) (r: bool) {
    let index: i64 = id >> 2
    let opened: i64 = c.peer_bidi
    if (id & 1) == c.server {
        mut opened = c.next_bidi
        if id & 2 != 0 { mut opened = c.next_uni }
    } else if id & 2 != 0 {
        mut opened = c.peer_uni
    }
    mut r = id >= 0 && index < opened
}

// true when all bytes of the stream and its end were acknowledged.
fn quic_sent(c: *Quic, id: i64) (r: bool) {
    let s: *QuicStream = quic_stream(c, id)
    mut r = false
    if s != 0 && s.tx != 0 { mut r = quic_out_done(s.tx) }
    // a stream that is done in both directions is forgotten
    if s == 0 && quic_stream_was(c, id) { mut r = true }
}

// The streams that are done are forgotten: all of what went was
// acknowledged, and the program has read what came to its end.  The other
// side may then open one more.
fn quic_streams_done(c: *Quic) (r: i64) {
    let k: i64 = 0
    mut r = 0
    for i in 0..c.nstreams {
        let s: *QuicStream = c.streams[i]
        let done: bool = true
        if s.rx != 0 && s.seen == 0 { mut done = false }
        if s.tx != 0 && !quic_out_done(s.tx) && s.reset_acked == 0 { mut done = false }
        if done {
            if (s.id & 1) != c.server {
                if s.id & 2 != 0 {
                    mut c.max_uni = c.max_uni + 1
                } else {
                    mut c.max_bidi = c.max_bidi + 1
                }
                // the news goes out when half of the streams are used up
                if c.max_bidi - c.peer_bidi <= QUIC_STREAMS / 2 { mut c.more_streams = 1 }
                if c.max_uni - c.peer_uni <= QUIC_STREAMS / 2 { mut c.more_streams = 1 }
            }
            quic_out_free(s.tx)
            quic_in_free(s.rx)
            free(s)
            mut r = r + 1
        } else {
            mut c.streams[k] = c.streams[i]
            mut k = k + 1
        }
    }
    mut c.nstreams = k
    if k > 0 { mut c.turn = c.turn % k } else { mut c.turn = 0 }
}

// How many bytes of the stream still wait to go out or to be
// acknowledged.
fn quic_unsent(c: *Quic, id: i64) (r: i64) {
    let s: *QuicStream = quic_stream(c, id)
    mut r = 0
    if s != 0 && s.tx != 0 { mut r = s.tx.data.len }
}

// === Sending ===

// How many pieces the packet being made carries.
fn quic_pieces(c: *Quic) (r: i64) {
    mut r = __mem_load(c.rec + 32)
}

// One more piece of the packet being made, for its record.
fn quic_piece(c: *Quic, what: i64, id: i64, off: i64, n: i64) (r: i64) {
    let k: i64 = __mem_load(c.rec + 32)
    if k < QS_PIECES {
        let at: i64 = c.rec + 40 + k * 32
        __mem_store(at, what)
        __mem_store(at + 8, id)
        __mem_store(at + 16, off)
        __mem_store(at + 24, n)
        __mem_store(c.rec + 32, k + 1)
    }
    mut r = 0
}

// The next bytes of the stream o to go out, at most room: where they
// start, how many, and 1 when the end of the stream goes with them.
// counted: they are bytes of a stream, which the limit of the connection
// counts (not the handshake).
fn quic_out_next(c: *Quic, o: *QuicOut, room: i64, counted: bool) (off: i64, n: i64, fin: i64) {
    let end: i64 = o.base + o.data.len
    mut fin = 0
    if o.lost.len > 0 {
        mut off = qr_lo(&o.lost, 0)
        mut n = qr_hi(&o.lost, 0) - off
        if n > room { mut n = room }
        qr_remove(&o.lost, off, off + n)
    } else {
        mut off = o.next
        mut n = end - off
        if n > o.limit - off { mut n = o.limit - off }
        if counted && n > c.p_max_data - c.data_sent { mut n = c.p_max_data - c.data_sent }
        if n > room { mut n = room }
        if n < 0 { mut n = 0 }
        mut o.next = off + n
        if counted { mut c.data_sent = c.data_sent + n }
    }
    if o.fin == 1 && off + n == end && o.next == end {
        mut fin = 1
        mut o.fin_sent = 1
    }
    return
}

// An ACK frame for the packets that came in the space sp, in at most
// room bytes.
fn quic_ack_out(c: *Quic, sp: *QuicSpace, b: *Buf, now: i64, lvl: i64, room: i64) (r: i64) {
    let g: *Buf = &sp.got
    let n: i64 = qr_count(g)
    // the 32 newest ranges are enough: what lies below them counts as
    // come, so that it is not taken twice
    if n > 32 {
        mut sp.floor = qr_lo(g, n - 32)
        qr_remove(g, 0, sp.floor)
        mut n = qr_count(g)
    }
    // a range takes 16 bytes at most; the newest ones go first
    let most: i64 = (room - 40) / 16
    if most < 1 { mut most = 1 }
    let m: i64 = n
    if m > most { mut m = most }
    let largest: i64 = qr_hi(g, n - 1) - 1
    let delay: i64 = 0
    if lvl == QUIC_APP { mut delay = (now - sp.largest_at) >> 3 }
    if delay < 0 { mut delay = 0 }
    buf_byte(b, QF_ACK)
    qw_var(b, largest)
    qw_var(b, delay)
    qw_var(b, m - 1)
    qw_var(b, largest - qr_lo(g, n - 1))
    let below: i64 = qr_lo(g, n - 1)
    let i: i64 = n - 2
    while i >= n - m {
        qw_var(b, below - qr_hi(g, i) - 1)
        qw_var(b, qr_hi(g, i) - qr_lo(g, i) - 1)
        mut below = qr_lo(g, i)
        mut i = i - 1
    }
    mut r = 0
}

// The CONNECTION_CLOSE frame of this side.
fn quic_close_out(c: *Quic, b: *Buf, lvl: i64) (r: i64) {
    if c.err_app == 1 && lvl == QUIC_APP {
        buf_byte(b, QF_CLOSE_APP)
        qw_var(b, c.err)
        qw_var(b, 0)
    } else {
        // the program's code is for 1-RTT packets only: APPLICATION_ERROR
        let code: i64 = c.err
        if c.err_app == 1 { mut code = 12 }
        buf_byte(b, QF_CLOSE)
        qw_var(b, code)
        qw_var(b, 0)
        qw_var(b, 0)
    }
    mut r = 0
}

// The frames of 1-RTT packets: 1 when one of them asks for an answer.
// room: the window has room for bytes of streams.
fn quic_app_frames(c: *Quic, b: *Buf, limit: i64, room: bool) (r: i64) {
    mut r = 0
    if c.done_due == 1 {
        buf_byte(b, QF_HANDSHAKE_DONE)
        quic_piece(c, QC_HANDSHAKE_DONE, 0, 0, 0)
        mut c.done_due = 0
        mut r = 1
    }
    if c.path_due == 1 {
        buf_byte(b, QF_PATH_RESPONSE)
        buf_bytes(b, c.path, 8)
        mut c.path_due = 0
        mut r = 1
    }
    while c.retire_sent < c.retire_to && quic_pieces(c) < QS_PIECES && limit - b.len > 12 {
        buf_byte(b, QF_RETIRE_CONNECTION_ID)
        qw_var(b, c.retire_sent)
        quic_piece(c, QC_RETIRE, c.retire_sent, 0, 0)
        mut c.retire_sent = c.retire_sent + 1
        mut r = 1
    }
    if c.more_data == 1 && quic_pieces(c) < QS_PIECES {
        buf_byte(b, QF_MAX_DATA)
        qw_var(b, c.max_data)
        quic_piece(c, QC_MAX_DATA, 0, 0, 0)
        mut c.more_data = 0
        mut r = 1
    }
    if c.more_streams == 1 && quic_pieces(c) < QS_PIECES {
        buf_byte(b, QF_MAX_STREAMS_BIDI)
        qw_var(b, c.max_bidi)
        buf_byte(b, QF_MAX_STREAMS_UNI)
        qw_var(b, c.max_uni)
        quic_piece(c, QC_MAX_STREAMS, 0, 0, 0)
        mut c.more_streams = 0
        mut r = 1
    }
    // the streams, each time from the one behind the first of last time
    for k in 0..c.nstreams {
        let s: *QuicStream = c.streams[(c.turn + k) % c.nstreams]
        if s.more == 1 && s.rx != 0 && quic_pieces(c) < QS_PIECES && limit - b.len > 20 {
            buf_byte(b, QF_MAX_STREAM_DATA)
            qw_var(b, s.id)
            qw_var(b, s.rx.limit)
            quic_piece(c, QC_MAX_STREAM_DATA, s.id, 0, 0)
            mut s.more = 0
            mut r = 1
        }
        let o: *QuicOut = s.tx
        if s.reset_due == 1 && o != 0 && quic_pieces(c) < QS_PIECES && limit - b.len > 24 {
            buf_byte(b, QF_RESET_STREAM)
            qw_var(b, s.id)
            qw_var(b, 0)
            qw_var(b, o.next)
            quic_piece(c, QC_RESET, s.id, 0, 0)
            mut s.reset_due = 0
            mut r = 1
        }
        if o != 0 && s.stopped == 0 && room {
            let go: bool = true
            while go && limit - b.len > 24 && quic_pieces(c) < QS_PIECES && quic_out_wants(o) {
                let (off, n, fin) = quic_out_next(c, o, limit - b.len - 20, true)
                if n == 0 && fin == 0 {
                    // the limit of the connection is reached
                    mut go = false
                } else {
                    // a STREAM frame with its offset and its length
                    buf_byte(b, QF_STREAM | 6 | fin)
                    qw_var(b, s.id)
                    qw_var(b, off)
                    qw_var(b, n)
                    buf_bytes(b, o.data.ptr + (off - o.base), n)
                    if fin == 1 {
                        quic_piece(c, QC_STREAM_FIN, s.id, off, n)
                    } else {
                        quic_piece(c, QC_STREAM, s.id, off, n)
                    }
                    mut r = 1
                }
            }
        }
    }
    if c.nstreams > 0 { mut c.turn = (c.turn + 1) % c.nstreams }
}

// true when packets of the kind lvl have something to say now.
fn quic_wants(c: *Quic, lvl: i64) (r: bool) {
    let sp: *QuicSpace = quic_space(c, lvl)
    mut r = false
    if sp.tx.on == 0 || sp.gone == 1 { return }
    if c.state == QUIC_AT_CLOSING {
        mut r = true
        return
    }
    if sp.ack_due == 1 { mut r = true }
    if c.ping == 1 && c.ping_lvl == lvl { mut r = true }
    // what asks for an answer needs room in the window, or a probe
    let room: bool = c.in_flight < c.cwnd || c.probe > 0
    if room && quic_out_wants(sp.cs) { mut r = true }
    if lvl == QUIC_APP {
        if c.done_due == 1 || c.path_due == 1 || c.more_data == 1 || c.more_streams == 1 { mut r = true }
        if c.retire_sent < c.retire_to { mut r = true }
        for i in 0..c.nstreams {
            let s: *QuicStream = c.streams[i]
            if s.more == 1 || s.reset_due == 1 { mut r = true }
            if room && s.tx != 0 && s.stopped == 0 && quic_out_wants(s.tx) {
                let o: *QuicOut = s.tx
                // new bytes need room in the limit of the connection
                if o.lost.len > 0 || c.data_sent < c.p_max_data || o.next >= o.base + o.data.len { mut r = true }
            }
        }
    }
}

// One packet of the kind lvl at the end of the datagram c.dg: its bytes,
// 0 when it had nothing to say.  pad_to: the size that the datagram is
// to have with it, 0 for any.  reserve: bytes of the datagram to leave
// free for the packets that follow.  c.asks says whether it asks for an
// acknowledgment.
fn quic_packet(c: *Quic, lvl: i64, pad_to: i64, reserve: i64, now: i64) (r: i64) {
    let sp: *QuicSpace = quic_space(c, lvl)
    let b: *Buf = &c.dg
    let start: i64 = b.len
    let len_at: i64 = 0
    mut r = 0
    if lvl == QUIC_APP {
        if c.tx_count >= QUIC_KEY_PACKETS { quic_key_update(c) }
        // a short header: the fixed bit, the key phase, a packet number
        // of 4 bytes
        buf_byte(b, 0x43 | (c.tx_phase << 2))
        buf_bytes(b, c.dcid, c.dcid_n)
    } else {
        let kind: i64 = QUIC_LONG_INITIAL
        if lvl == QUIC_HANDSHAKE { mut kind = QUIC_LONG_HANDSHAKE }
        buf_byte(b, 0xc3 | (kind << 4))
        qw_u32(b, QUIC_VERSION)
        buf_byte(b, c.dcid_n)
        buf_bytes(b, c.dcid, c.dcid_n)
        buf_byte(b, QUIC_CID)
        buf_bytes(b, c.scid, QUIC_CID)
        // no token
        if lvl == QUIC_INITIAL { buf_byte(b, 0) }
        mut len_at = b.len
        buf_byte(b, 0)
        buf_byte(b, 0)
    }
    let pn_at: i64 = b.len
    qw_u32(b, sp.next_pn)
    let body: i64 = b.len
    let limit: i64 = QUIC_DATAGRAM - QUIC_TAG - reserve
    let eliciting: i64 = 0
    mut c.asks = 0
    __mem_store(c.rec + 32, 0)
    if sp.ack_due == 1 && sp.got.len > 0 {
        quic_ack_out(c, sp, b, now, lvl, limit - b.len)
        mut sp.ack_due = 0
    }
    if c.state == QUIC_AT_CLOSING {
        quic_close_out(c, b, lvl)
    } else {
        let room: bool = c.in_flight < c.cwnd || c.probe > 0
        while room && quic_out_wants(sp.cs) && limit - b.len > 32 && quic_pieces(c) < QS_PIECES {
            let (off, n, fin) = quic_out_next(c, sp.cs, limit - b.len - 12, false)
            buf_byte(b, QF_CRYPTO)
            qw_var(b, off)
            qw_var(b, n)
            buf_bytes(b, sp.cs.data.ptr + (off - sp.cs.base), n)
            quic_piece(c, QC_CRYPTO, 0, off, n)
            mut eliciting = 1
        }
        if lvl == QUIC_APP {
            // what is not bytes of streams goes whatever the window says
            // (quic_app_frames looks at it for those)
            if quic_app_frames(c, b, limit, room) == 1 { mut eliciting = 1 }
        }
        if c.ping == 1 && c.ping_lvl == lvl {
            if eliciting == 0 {
                buf_byte(b, QF_PING)
                quic_piece(c, QC_PING, 0, 0, 0)
                mut eliciting = 1
            }
            mut c.ping = 0
        }
    }
    if b.len == body {
        // nothing to say
        mut b.len = start
        return
    }
    // PADDING frames up to the size asked for; a server does not pad for
    // an Initial packet that only acknowledges
    let pad: i64 = pad_to
    if lvl == QUIC_INITIAL && c.server == 1 && eliciting == 0 { mut pad = 0 }
    while b.len < pad - QUIC_TAG {
        buf_byte(b, 0)
    }
    mut c.asks = eliciting
    let n: i64 = b.len - body
    if lvl != QUIC_APP {
        // the length: the packet number, the frames and the tag
        let v: i64 = 4 + n + QUIC_TAG
        __byte_store(b.ptr, len_at, 64 | (v >> 8))
        __byte_store(b.ptr, len_at + 1, v & 255)
    }
    let nonce: i64 = __alloca(16)
    quic_nonce(&sp.tx, sp.next_pn, nonce)
    aes_gcm_seal(sp.tx.aes, view([u8], nonce, 12), view([u8], b.ptr + start, body - start), b.ptr + body, n, b.ptr + body, b.ptr + body + n)
    mut b.len = b.len + QUIC_TAG
    // the protection of the header: the low bits of the first byte and
    // the packet number, with a block of AES of 16 bytes of the packet
    let mask: i64 = __alloca(16)
    aes_block(sp.tx.hp, b.ptr + pn_at + 4, mask)
    let bits: i64 = 15
    if lvl == QUIC_APP { mut bits = 31 }
    __byte_store(b.ptr, start, __byte_load(b.ptr, start) ^ (__byte_load(mask, 0) & bits))
    for i in 0..4 {
        __byte_store(b.ptr, pn_at + i, __byte_load(b.ptr, pn_at + i) ^ __byte_load(mask, 1 + i))
    }
    mut r = b.len - start
    if lvl == QUIC_APP { mut c.tx_count = c.tx_count + 1 }
    if eliciting == 1 {
        __mem_store(c.rec, sp.next_pn)
        __mem_store(c.rec + 8, now)
        __mem_store(c.rec + 16, r)
        __mem_store(c.rec + 24, 1)
        buf_bytes(&sp.sent, c.rec, QS_BYTES)
        mut c.in_flight = c.in_flight + r
        mut c.last_sent_at = now
    }
    mut sp.next_pn = sp.next_pn + 1
}

// Send the datagram c.dg.
fn quic_put(c: *Quic) (r: i64) {
    if c.owner != 0 {
        mut r = udp_send(c.fd, &c.addr, c.port, buf_view(&c.dg))
    } else {
        mut r = net_send(c.fd, c.dg.ptr, c.dg.len)
    }
    mut c.sent_bytes = c.sent_bytes + c.dg.len
}

// Send what waits, as datagrams of packets of the three kinds.
fn quic_flush(c: *Quic, now: i64) (r: i64) {
    mut r = 0
    let rounds: i64 = 0
    let go: bool = c.state != QUIC_AT_CLOSED
    while go && rounds < 64 {
        mut go = false
        buf_clear(&c.dg)
        // a server sends at most three times what came from an address
        // that is not proven yet
        let allowed: bool = true
        if c.server == 1 && c.validated == 0 && c.sent_bytes + QUIC_DATAGRAM > 3 * c.got_bytes { mut allowed = false }
        if allowed {
            let last: i64 = 0 - 1
            for lvl in 0..3 {
                if quic_wants(c, lvl) { mut last = lvl }
            }
            let initial: bool = false
            let handshake: bool = false
            for lvl in 0..3 {
                if lvl <= last && quic_wants(c, lvl) {
                    // room is kept for the packets that follow in the
                    // datagram, so that each of them has something to say
                    let reserve: i64 = 0
                    for later in lvl + 1..3 {
                        if later <= last && quic_wants(c, later) { mut reserve = reserve + QUIC_ROOM }
                    }
                    // a datagram with an Initial packet has 1200 bytes (a
                    // server's: one that asks for an acknowledgment): its
                    // last packet is padded
                    let pad: i64 = 0
                    if lvl == last && (initial || lvl == QUIC_INITIAL) { mut pad = QUIC_DATAGRAM }
                    let k: i64 = quic_packet(c, lvl, pad, reserve, now)
                    if k > 0 && lvl == QUIC_INITIAL && (c.server == 0 || c.asks == 1) { mut initial = true }
                    if k > 0 && lvl == QUIC_HANDSHAKE { mut handshake = true }
                }
            }
            if c.dg.len > 0 {
                quic_put(c)
                mut go = true
                if c.probe > 0 { mut c.probe = c.probe - 1 }
                // a client that sends Handshake packets is done with
                // Initial ones
                if handshake && c.server == 0 { quic_space_drop(c, c.sp0) }
            }
        }
        if c.state == QUIC_AT_CLOSING { mut go = false }
        mut rounds = rounds + 1
    }
    // the CONNECTION_CLOSE went out: nothing follows it
    if c.state == QUIC_AT_CLOSING { mut c.state = QUIC_AT_CLOSED }
    if c.drop_hs == 1 {
        quic_space_drop(c, c.sp1)
        mut c.drop_hs = 0
    }
}

// === Acknowledgments and loss ===

// The pieces of a packet that was acknowledged (acked) or lost.
fn quic_pieces_end(c: *Quic, sp: *QuicSpace, rec: i64, acked: bool) (r: i64) {
    mut r = 0
    for k in 0..__mem_load(rec + 32) {
        let at: i64 = rec + 40 + k * 32
        let what: i64 = __mem_load(at)
        let id: i64 = __mem_load(at + 8)
        let off: i64 = __mem_load(at + 16)
        let n: i64 = __mem_load(at + 24)
        let o: *QuicOut = 0
        let s: *QuicStream = 0
        if what == QC_CRYPTO { mut o = sp.cs }
        if what != QC_CRYPTO && what != QC_PING && what != QC_RETIRE { mut s = quic_stream(c, id) }
        if (what == QC_STREAM || what == QC_STREAM_FIN) && s != 0 { mut o = s.tx }
        if o != 0 {
            if acked {
                qr_add(&o.acked, off, off + n)
                qr_remove(&o.lost, off, off + n)
                if what == QC_STREAM_FIN { mut o.fin_acked = 1 }
                // what was acknowledged from the start on is given back
                let done: i64 = qr_end(&o.acked, o.base)
                if done - o.base >= 65536 || (done == o.base + o.data.len && done > o.base) {
                    buf_drop(&o.data, done - o.base)
                    mut o.base = done
                    qr_remove(&o.acked, 0, done)
                }
            } else {
                // it goes out again, but for what was acknowledged since
                qr_add(&o.lost, off, off + n)
                for i in 0..qr_count(&o.acked) {
                    qr_remove(&o.lost, qr_lo(&o.acked, i), qr_hi(&o.acked, i))
                }
                if o.base > 0 { qr_remove(&o.lost, 0, o.base) }
                if what == QC_STREAM_FIN && o.fin_acked == 0 { mut o.fin_sent = 0 }
            }
        }
        if acked && what == QC_RESET && s != 0 { mut s.reset_acked = 1 }
        if !acked {
            if what == QC_RETIRE && id < c.retire_sent { mut c.retire_sent = id }
            if what == QC_MAX_DATA { mut c.more_data = 1 }
            if what == QC_MAX_STREAMS { mut c.more_streams = 1 }
            if what == QC_HANDSHAKE_DONE { mut c.done_due = 1 }
            if what == QC_MAX_STREAM_DATA && s != 0 { mut s.more = 1 }
            if what == QC_RESET && s != 0 { mut s.reset_due = 1 }
        }
    }
}

// How long a packet may be missing before it counts as lost, and how long
// this side waits for an acknowledgment before it probes (microseconds).
fn quic_loss_delay(c: *Quic) (r: i64) {
    mut r = c.srtt + c.srtt / 8
    if r < 1000 { mut r = 1000 }
    // before the first measurement: a third of a second
    if c.srtt == 0 { mut r = 375000 }
}

fn quic_pto(c: *Quic) (r: i64) {
    let v: i64 = 4 * c.rttvar
    if v < 1000 { mut v = 1000 }
    mut r = c.srtt + v + c.p_ack_delay
    if c.srtt == 0 { mut r = 999000 }
    let k: i64 = c.pto_count
    if k > 6 { mut k = 6 }
    mut r = r << k
}

// The packets of sp that count as lost now go out again; the time when the
// next one will count as lost is noted.
fn quic_detect_loss(c: *Quic, sp: *QuicSpace, now: i64) (r: i64) {
    let delay: i64 = quic_loss_delay(c)
    let n: i64 = sp.sent.len / QS_BYTES
    let keep: i64 = 0
    let lost_bytes: i64 = 0
    let newest: i64 = 0
    mut r = 0
    mut sp.loss_at = 0
    for i in 0..n {
        let rec: i64 = sp.sent.ptr + i * QS_BYTES
        let pn: i64 = __mem_load(rec)
        let at: i64 = __mem_load(rec + 8)
        let lost: bool = false
        if pn < sp.largest_acked {
            if sp.largest_acked - pn >= 3 || at + delay <= now {
                mut lost = true
            } else if sp.loss_at == 0 || at + delay < sp.loss_at {
                mut sp.loss_at = at + delay
            }
        }
        if lost {
            quic_pieces_end(c, sp, rec, false)
            mut c.in_flight = c.in_flight - __mem_load(rec + 16)
            mut lost_bytes = lost_bytes + __mem_load(rec + 16)
            if at > newest { mut newest = at }
        } else {
            if keep != i { buf_copy(sp.sent.ptr + keep * QS_BYTES, rec, QS_BYTES) }
            mut keep = keep + 1
        }
    }
    mut sp.sent.len = keep * QS_BYTES
    if lost_bytes > 0 && newest > c.recovery_at {
        // one cut of the window for all that was lost at once
        mut c.recovery_at = now
        mut c.ssthresh = c.cwnd / 2
        if c.ssthresh < 2 * QUIC_DATAGRAM { mut c.ssthresh = 2 * QUIC_DATAGRAM }
        mut c.cwnd = c.ssthresh
    }
}

// A measurement of the round trip time: latest microseconds, of which the
// other side says it waited delay.
fn quic_rtt(c: *Quic, latest: i64, delay: i64) (r: i64) {
    mut r = 0
    if latest <= 0 { return }
    if c.srtt == 0 {
        mut c.srtt = latest
        mut c.rttvar = latest / 2
        mut c.min_rtt = latest
        return
    }
    if latest < c.min_rtt { mut c.min_rtt = latest }
    let d: i64 = delay
    if d > c.p_ack_delay { mut d = c.p_ack_delay }
    let adjusted: i64 = latest
    if latest >= c.min_rtt + d { mut adjusted = latest - d }
    let diff: i64 = c.srtt - adjusted
    if diff < 0 { mut diff = 0 - diff }
    mut c.rttvar = (3 * c.rttvar + diff) / 4
    mut c.srtt = (7 * c.srtt + adjusted) / 8
}

// An ACK frame (its type is read): the packets it names are done.
fn quic_ack_in(c: *Quic, lvl: i64, d: *QuicRd, ecn: bool, now: i64) (r: i64) {
    let sp: *QuicSpace = quic_space(c, lvl)
    let largest: i64 = qd_var(d)
    let delay: i64 = qd_var(d) << c.p_ack_exp
    let count: i64 = qd_var(d)
    let first: i64 = qd_var(d)
    mut r = 0
    if d.bad == 1 { return }
    if largest >= sp.next_pn || first > largest {
        mut r = quic_fail(c, QUIC_PROTOCOL_VIOLATION, "an acknowledgment of a packet that was never sent")
        return
    }
    if lvl != QUIC_APP { mut delay = 0 }
    let hi: i64 = largest
    let lo: i64 = largest - first
    let newly: bool = false
    let i: i64 = 0
    let go: bool = true
    while go {
        // the packets from lo to hi
        let n: i64 = sp.sent.len / QS_BYTES
        let keep: i64 = 0
        for k in 0..n {
            let rec: i64 = sp.sent.ptr + k * QS_BYTES
            let pn: i64 = __mem_load(rec)
            if pn >= lo && pn <= hi {
                let size: i64 = __mem_load(rec + 16)
                if pn == largest { quic_rtt(c, now - __mem_load(rec + 8), delay) }
                quic_pieces_end(c, sp, rec, true)
                mut c.in_flight = c.in_flight - size
                // the window grows, unless it was just cut
                if __mem_load(rec + 8) > c.recovery_at {
                    if c.cwnd < c.ssthresh {
                        mut c.cwnd = c.cwnd + size
                    } else {
                        mut c.cwnd = c.cwnd + QUIC_DATAGRAM * size / c.cwnd
                    }
                }
                mut newly = true
            } else {
                if keep != k { buf_copy(sp.sent.ptr + keep * QS_BYTES, rec, QS_BYTES) }
                mut keep = keep + 1
            }
        }
        mut sp.sent.len = keep * QS_BYTES
        if i >= count {
            mut go = false
        } else {
            let gap: i64 = qd_var(d)
            let len: i64 = qd_var(d)
            mut hi = lo - gap - 2
            mut lo = hi - len
            if d.bad == 1 || lo < 0 {
                mut go = false
                mut d.bad = 1
            }
            mut i = i + 1
        }
    }
    if ecn {
        // the three counts of ECN are not used
        qd_var(d)
        qd_var(d)
        qd_var(d)
    }
    if largest > sp.largest_acked { mut sp.largest_acked = largest }
    if newly {
        mut c.pto_count = 0
        quic_detect_loss(c, sp, now)
    }
}

// === New keys (the key update) ===

// This side sends with the keys that follow from now on.
fn quic_keys_new(c: *Quic) (r: i64) {
    quic_secret_next(c.secrets + 32)
    quic_key_data(&c.sp2.tx, c.secrets + 32)
    mut c.tx_phase = 1 - c.tx_phase
    mut c.tx_first = c.sp2.next_pn
    mut c.tx_count = 0
    mut r = 0
}

// The other side sends with its next keys: they count from now on, those
// before stay for packets that are late, and the ones after them are made
// ahead.  This side takes new keys too, unless the other side answers
// its own.
fn quic_keys_turn(c: *Quic) (r: i64) {
    quic_key_copy(&c.rx_old, &c.sp2.rx)
    quic_key_copy(&c.sp2.rx, &c.rx_next)
    mut c.rx_phase = 1 - c.rx_phase
    quic_secret_next(c.secrets)
    quic_key_next(&c.rx_next, c.secrets)
    if c.tx_phase != c.rx_phase { quic_keys_new(c) }
    mut r = 0
}

// New keys for the packets of this side from now on; the other side
// follows with its own.  The library does it by itself after
// QUIC_KEY_PACKETS packets.  false when it cannot be done now: the
// handshake is not confirmed yet, or the keys before are not in use on
// both sides.
fn quic_key_update(c: *Quic) (r: bool) {
    mut r = false
    if c.state != QUIC_AT_READY || c.confirmed == 0 { return }
    if c.tx_phase != c.rx_phase || c.sp2.largest_acked < c.tx_first { return }
    quic_keys_new(c)
    mut r = true
}

// === What comes ===

// Bytes of the handshake came in packets of the kind lvl: TLS gets those
// that are in order.
fn quic_crypto_in(c: *Quic, lvl: i64, off: i64, p: i64, n: i64) (r: i64) {
    let sp: *QuicSpace = quic_space(c, lvl)
    let q: *QuicIn = sp.cr
    mut r = 0
    // the limit moves with what TLS has taken
    mut q.limit = q.base + 65536
    let e: i64 = quic_in_put(q, off, p, n, 0)
    if e != 0 {
        mut r = quic_fail(c, QUIC_PROTOCOL_VIOLATION, "the handshake does not fit")
        return
    }
    let k: i64 = quic_in_ready(q)
    if k > 0 {
        mut e = tls_quic_in(c.t, lvl, q.data.ptr, k)
        buf_drop(&q.data, k)
        mut q.base = q.base + k
        qr_remove(&q.got, 0, q.base)
        if e < 0 { mut r = quic_fail(c, QUIC_CRYPTO_ERROR + tls_alert(c.t), g_tls_err) }
        // the keys that TLS has made are for the packets that follow in
        // the same datagram already
        if c.state < QUIC_AT_CLOSING { quic_tls(c) }
    }
}

// Bytes of a stream came.
fn quic_stream_in(c: *Quic, id: i64, off: i64, p: i64, n: i64, fin: i64) (r: i64) {
    mut r = 0
    let s: *QuicStream = quic_stream_of(c, id, true)
    if s == 0 { return }
    let q: *QuicIn = s.rx
    if q == 0 {
        mut r = quic_fail(c, QUIC_STREAM_STATE_ERROR, "bytes for a stream that only goes")
        return
    }
    let e: i64 = quic_in_put(q, off, p, n, fin)
    if e != 0 {
        mut r = quic_fail(c, e, "a stream beyond its limit or its end")
        return
    }
    if off + n > q.high {
        // the limit of all streams together
        mut c.data_got = c.data_got + off + n - q.high
        mut q.high = off + n
        if c.data_got > c.max_data { mut r = quic_fail(c, QUIC_FLOW_CONTROL_ERROR, "more bytes than the connection allows") }
    }
}

// The other side gives one more of its connection ids (NEW_CONNECTION_ID):
// it is kept as a spare, and when the other side takes the ids below
// retire back, the spare is the one to send to from now on.
fn quic_new_id(c: *Quic, seq: i64, retire: i64, id: i64, n: i64) (r: i64) {
    mut r = 0
    if c.dcid_n == 0 {
        mut r = quic_fail(c, QUIC_PROTOCOL_VIOLATION, "a new connection id from a side that has none")
        return
    }
    if retire > c.retire_to {
        mut c.retire_to = retire
        if c.spare_seq < retire { mut c.spare_seq = 0 - 1 }
    }
    if seq < c.retire_to {
        // it is given back at once
        if seq < c.retire_sent { mut c.retire_sent = seq }
    } else if seq != c.dcid_seq && seq != c.spare_seq {
        if c.spare_seq >= 0 {
            // more than the two ids that this side said it keeps
            mut r = quic_fail(c, QUIC_CONNECTION_ID_LIMIT_ERROR, "more connection ids than this side keeps")
            return
        }
        buf_copy(c.spare, id, n)
        mut c.spare_n = n
        mut c.spare_seq = seq
    }
    if c.dcid_seq < c.retire_to {
        if c.spare_seq < 0 {
            mut r = quic_fail(c, QUIC_PROTOCOL_VIOLATION, "the other side takes its connection id back and gives no other")
            return
        }
        buf_copy(c.dcid, c.spare, c.spare_n)
        mut c.dcid_n = c.spare_n
        mut c.dcid_seq = c.spare_seq
        mut c.spare_seq = 0 - 1
    }
}

// The frames of a packet of the kind lvl: 1 when one of them asks for an
// acknowledgment.
fn quic_frames(c: *Quic, lvl: i64, p: i64, n: i64, now: i64) (r: i64) {
    let d = make(QuicRd)
    mut d.p = p
    mut d.n = n
    mut r = 0
    while d.at < d.n && d.bad == 0 && c.state < QUIC_AT_CLOSING {
        let t: i64 = qd_var(d)
        if t != QF_PADDING && t != QF_ACK && t != QF_ACK_ECN && t != QF_CLOSE && t != QF_CLOSE_APP { mut r = 1 }
        if lvl != QUIC_APP && t != QF_PADDING && t != QF_PING && t != QF_ACK && t != QF_ACK_ECN && t != QF_CRYPTO && t != QF_CLOSE {
            quic_fail(c, QUIC_PROTOCOL_VIOLATION, "a frame that packets of the handshake do not carry")
        } else if t == QF_PADDING || t == QF_PING {
            // nothing to do
        } else if t == QF_ACK || t == QF_ACK_ECN {
            quic_ack_in(c, lvl, d, t == QF_ACK_ECN, now)
        } else if t == QF_CRYPTO {
            let off: i64 = qd_var(d)
            let len: i64 = qd_var(d)
            let q: i64 = qd_take(d, len)
            if q != 0 { quic_crypto_in(c, lvl, off, q, len) }
        } else if t >= QF_STREAM && t <= QF_STREAM + 7 {
            let id: i64 = qd_var(d)
            let off: i64 = 0
            if t & 4 != 0 { mut off = qd_var(d) }
            let len: i64 = d.n - d.at
            if t & 2 != 0 { mut len = qd_var(d) }
            let q: i64 = qd_take(d, len)
            if q != 0 { quic_stream_in(c, id, off, q, len, t & 1) }
        } else if t == QF_MAX_DATA {
            let v: i64 = qd_var(d)
            if v > c.p_max_data { mut c.p_max_data = v }
        } else if t == QF_MAX_STREAM_DATA {
            let id: i64 = qd_var(d)
            let v: i64 = qd_var(d)
            let s: *QuicStream = quic_stream_of(c, id, false)
            if s != 0 && s.tx != 0 && v > s.tx.limit { mut s.tx.limit = v }
        } else if t == QF_MAX_STREAMS_BIDI {
            let v: i64 = qd_var(d)
            if v > c.p_streams_bidi { mut c.p_streams_bidi = v }
        } else if t == QF_MAX_STREAMS_UNI {
            let v: i64 = qd_var(d)
            if v > c.p_streams_uni { mut c.p_streams_uni = v }
        } else if t == QF_RESET_STREAM {
            let id: i64 = qd_var(d)
            let code: i64 = qd_var(d)
            let size: i64 = qd_var(d)
            let s: *QuicStream = quic_stream_of(c, id, true)
            if s != 0 && s.rx != 0 { mut s.reset = 1 }
        } else if t == QF_STOP_SENDING {
            let id: i64 = qd_var(d)
            let code: i64 = qd_var(d)
            let s: *QuicStream = quic_stream_of(c, id, false)
            if s != 0 && s.tx != 0 && s.stopped == 0 {
                // nothing more goes on it: the other side is told where
                // it ended
                mut s.stopped = 1
                mut s.reset_due = 1
            }
        } else if t == QF_NEW_TOKEN {
            let len: i64 = qd_var(d)
            qd_take(d, len)
        } else if t == QF_DATA_BLOCKED || t == QF_STREAMS_BLOCKED_BIDI || t == QF_STREAMS_BLOCKED_UNI || t == QF_RETIRE_CONNECTION_ID {
            qd_var(d)
        } else if t == QF_STREAM_DATA_BLOCKED {
            qd_var(d)
            qd_var(d)
        } else if t == QF_NEW_CONNECTION_ID {
            let seq: i64 = qd_var(d)
            let retire: i64 = qd_var(d)
            let len: i64 = qd_u8(d)
            let q: i64 = qd_take(d, len)
            // the token of a stateless reset is not used
            qd_take(d, 16)
            if d.bad == 0 {
                if len < 1 || len > 20 || retire > seq {
                    mut d.bad = 1
                } else {
                    quic_new_id(c, seq, retire, q, len)
                }
            }
        } else if t == QF_PATH_CHALLENGE {
            let q: i64 = qd_take(d, 8)
            if q != 0 {
                buf_copy(c.path, q, 8)
                mut c.path_due = 1
            }
        } else if t == QF_PATH_RESPONSE {
            qd_take(d, 8)
        } else if t == QF_HANDSHAKE_DONE {
            if c.server == 1 {
                quic_fail(c, QUIC_PROTOCOL_VIOLATION, "HANDSHAKE_DONE from a client")
            } else if c.confirmed == 0 {
                mut c.confirmed = 1
                mut c.drop_hs = 1
            }
        } else if t == QF_CLOSE || t == QF_CLOSE_APP {
            // the other side ends the connection: nothing is answered
            mut c.err = qd_var(d)
            if t == QF_CLOSE { qd_var(d) }
            let len: i64 = qd_var(d)
            qd_take(d, len)
            mut c.their_err = 1
            mut c.err_app = 0
            if t == QF_CLOSE_APP { mut c.err_app = 1 }
            mut c.state = QUIC_AT_CLOSED
            mut g_quic_err = "the other side closed the connection"
        } else {
            mut d.bad = 1
        }
    }
    if d.bad == 1 { quic_fail(c, QUIC_FRAME_ENCODING_ERROR, "a frame that cannot be read") }
    free(d)
}

// The packet number that the n bytes of trunc stand for, near the one
// expected next (RFC 9000, A.3).
fn quic_pn(expected: i64, trunc: i64, n: i64) (r: i64) {
    let win: i64 = 1 << (n * 8)
    let half: i64 = win / 2
    mut r = (expected & !(win - 1)) | trunc
    if r <= expected - half && r < (1 << 62) - win {
        mut r = r + win
    } else if r > expected + half && r >= win {
        mut r = r - win
    }
}

// A datagram of n bytes at p came for the connection.
fn quic_input(c: *Quic, p: i64, n: i64, now: i64) (r: i64) {
    let at: i64 = 0
    let mask: i64 = __alloca(16)
    let nonce: i64 = __alloca(16)
    mut r = 0
    mut c.got_bytes = c.got_bytes + n
    while at < n && c.state < QUIC_AT_CLOSING {
        let first: i64 = __byte_load(p, at)
        let lvl: i64 = QUIC_APP
        let pn_at: i64 = at + 1 + QUIC_CID
        let end: i64 = n
        let bits: i64 = 31
        let scid: i64 = 0
        let scid_n: i64 = 0
        if first & 128 != 0 {
            // a long header: the version, the two ids, the length
            mut bits = 15
            if at + 7 > n {
                mut at = n
            } else {
                let version: i64 = (__byte_load(p, at + 1) << 24) | (__byte_load(p, at + 2) << 16) | (__byte_load(p, at + 3) << 8) | __byte_load(p, at + 4)
                let d = make(QuicRd)
                mut d.p = p
                mut d.n = n
                mut d.at = at + 5
                let dn: i64 = qd_u8(d)
                qd_take(d, dn)
                mut scid_n = qd_u8(d)
                mut scid = qd_take(d, scid_n)
                let kind: i64 = (first >> 4) & 3
                if version != QUIC_VERSION {
                    if version == 0 && c.server == 0 && c.peer_known == 0 && d.bad == 0 {
                        // a Version Negotiation packet: the versions of the
                        // server; one that names version 1 is not meant
                        let other: bool = d.at + 4 <= n
                        let v: i64 = d.at
                        while v + 4 <= n {
                            if __byte_load(p, v) == 0 && __byte_load(p, v + 1) == 0 && __byte_load(p, v + 2) == 0 && __byte_load(p, v + 3) == QUIC_VERSION { mut other = false }
                            mut v = v + 4
                        }
                        if other {
                            quic_fail(c, QUIC_PROTOCOL_VIOLATION, "the server does not speak version 1 of QUIC")
                            mut c.state = QUIC_AT_CLOSED
                        }
                    }
                    mut d.bad = 1
                }
                if kind == QUIC_LONG_INITIAL {
                    let tn: i64 = qd_var(d)
                    qd_take(d, tn)
                    mut lvl = QUIC_INITIAL
                } else if kind == QUIC_LONG_HANDSHAKE {
                    mut lvl = QUIC_HANDSHAKE
                } else {
                    // 0-RTT and Retry are not for this side
                    mut d.bad = 1
                }
                let len: i64 = qd_var(d)
                mut pn_at = d.at
                mut end = d.at + len
                if d.bad == 1 || end > n { mut at = n }
                free(d)
            }
        }
        if at < n {
            let sp: *QuicSpace = quic_space(c, lvl)
            // a server reads no 1-RTT packet before the client's Finished
            let early: bool = lvl == QUIC_APP && c.server == 1 && tls_ready(c.t) != 1
            if sp.rx.on == 1 && sp.gone == 0 && !early && pn_at + 4 + 16 <= end {
                aes_block(sp.rx.hp, p + pn_at + 4, mask)
                mut first = first ^ (__byte_load(mask, 0) & bits)
                __byte_store(p, at, first)
                let pn_len: i64 = (first & 3) + 1
                let trunc: i64 = 0
                for i in 0..pn_len {
                    let x: i64 = __byte_load(p, pn_at + i) ^ __byte_load(mask, 1 + i)
                    __byte_store(p, pn_at + i, x)
                    mut trunc = (trunc << 8) | x
                }
                let pn: i64 = quic_pn(sp.largest_got + 1, trunc, pn_len)
                let body: i64 = pn_at + pn_len
                let len: i64 = end - body - QUIC_TAG
                // the keys: of another key phase when the packet says so,
                // the one before (a late packet) or the one after (the
                // other side has taken new keys)
                let keys: *QuicKey = &sp.rx
                let turn: bool = false
                if lvl == QUIC_APP && ((first >> 2) & 1) != c.rx_phase {
                    if pn < c.rx_first && c.rx_old.on == 1 {
                        mut keys = &c.rx_old
                    } else {
                        mut keys = &c.rx_next
                        mut turn = true
                    }
                }
                quic_nonce(keys, pn, nonce)
                if len >= 0 && keys.on == 1 && aes_gcm_open(keys.aes, view([u8], nonce, 12), view([u8], p + at, body - at), p + body, len, p + body, p + end - QUIC_TAG) == 1 {
                    if turn {
                        quic_keys_turn(c)
                        mut c.rx_first = pn
                    } else if lvl == QUIC_APP && ((first >> 2) & 1) == c.rx_phase && pn < c.rx_first {
                        mut c.rx_first = pn
                    }
                    if pn >= sp.floor && !qr_has(&sp.got, pn) {
                        // the first packet of a server names its id
                        if c.server == 0 && c.peer_known == 0 && scid != 0 && scid_n <= 20 {
                            buf_copy(c.dcid, scid, scid_n)
                            mut c.dcid_n = scid_n
                            mut c.peer_known = 1
                        }
                        // a Handshake packet proves the client's address
                        if c.server == 1 && lvl == QUIC_HANDSHAKE {
                            mut c.validated = 1
                            quic_space_drop(c, c.sp0)
                        }
                        if len == 0 {
                            quic_fail(c, QUIC_PROTOCOL_VIOLATION, "a packet without a frame")
                        } else if quic_frames(c, lvl, p + body, len, now) == 1 {
                            mut sp.ack_due = 1
                        }
                        qr_add(&sp.got, pn, pn + 1)
                        if pn > sp.largest_got {
                            mut sp.largest_got = pn
                            mut sp.largest_at = now
                        }
                        mut c.last_got_at = now
                        mut r = 1
                    }
                }
            }
            mut at = end
        }
    }
}

// === TLS ===

// What TLS has to say goes into the CRYPTO streams, the keys it has made
// are taken, and so are the other side's parameters and the end of the
// handshake.
fn quic_tls(c: *Quic) (r: i64) {
    mut r = 0
    for lvl in 0..3 {
        let out: [u8] = tls_quic_out(c.t, lvl)
        if out.len > 0 {
            let sp: *QuicSpace = quic_space(c, lvl)
            buf_add(&sp.cs.data, out)
            tls_quic_took(c.t, lvl)
        }
    }
    for lvl in 1..3 {
        let sp: *QuicSpace = quic_space(c, lvl)
        if sp.gone == 0 {
            if sp.rx.on == 0 {
                let s: i64 = tls_quic_secret(c.t, lvl, 0)
                if s != 0 {
                    quic_key_set(&sp.rx, s)
                    if lvl == QUIC_APP {
                        // the secret stays: the keys that follow come of it
                        buf_copy(c.secrets, s, 32)
                        quic_key_next(&c.rx_next, c.secrets)
                    }
                }
            }
            if sp.tx.on == 0 {
                let s: i64 = tls_quic_secret(c.t, lvl, 1)
                if s != 0 {
                    quic_key_set(&sp.tx, s)
                    if lvl == QUIC_APP { buf_copy(c.secrets + 32, s, 32) }
                }
            }
        }
    }
    if c.p_params == 0 {
        let pp: [u8] = tls_quic_peer(c.t)
        if pp.len > 0 {
            let e: i64 = quic_params_in(c, pp)
            if e != 0 { quic_fail(c, e, "the transport parameters of the other side") }
        }
    }
    if tls_alert(c.t) >= 0 && c.state < QUIC_AT_CLOSING {
        quic_fail(c, QUIC_CRYPTO_ERROR + tls_alert(c.t), g_tls_err)
    }
    if c.state == QUIC_AT_HANDSHAKE && tls_ready(c.t) == 1 {
        if c.p_params == 0 {
            quic_fail(c, QUIC_TRANSPORT_PARAMETER_ERROR, "the other side sent no transport parameters")
        } else {
            mut c.state = QUIC_AT_READY
            if c.server == 1 {
                // the server confirms the handshake to the client
                mut c.confirmed = 1
                mut c.done_due = 1
                mut c.drop_hs = 1
            }
        }
    }
}

// === Time ===

// When the connection has to be looked at again even if nothing comes
// (microseconds, as quic_now): a packet counts as lost, a probe is due,
// or the connection was idle for too long.
fn quic_deadline(c: *Quic) (r: i64) {
    let idle: i64 = QUIC_IDLE_MS
    if c.p_idle_ms > 0 && c.p_idle_ms < idle { mut idle = c.p_idle_ms }
    mut r = c.last_got_at + idle * 1000
    for lvl in 0..3 {
        let sp: *QuicSpace = quic_space(c, lvl)
        if sp.loss_at != 0 && sp.loss_at < r { mut r = sp.loss_at }
    }
    // a probe: while packets wait for an acknowledgment, and for a client
    // until the handshake is confirmed (the server may wait for it)
    let waiting: bool = c.sp0.sent.len + c.sp1.sent.len + c.sp2.sent.len > 0
    if c.server == 0 && c.confirmed == 0 { mut waiting = true }
    if waiting && c.state < QUIC_AT_CLOSING {
        let pto: i64 = c.last_sent_at + quic_pto(c)
        if pto < r { mut r = pto }
    }
}

// How many milliseconds from now quic_step has to be called again at the
// latest.
fn quic_timeout(c: *Quic) (r: i64) {
    mut r = (quic_deadline(c) - quic_now()) / 1000 + 1
    if r < 0 { mut r = 0 }
    if c.state == QUIC_AT_CLOSED { mut r = 1000 }
}

// What is due at the time now.
fn quic_timers(c: *Quic, now: i64) (r: i64) {
    mut r = 0
    let idle: i64 = QUIC_IDLE_MS
    if c.p_idle_ms > 0 && c.p_idle_ms < idle { mut idle = c.p_idle_ms }
    if now >= c.last_got_at + idle * 1000 {
        // nothing came for too long: the connection is gone, silently
        mut c.state = QUIC_AT_CLOSED
        mut g_quic_err = "nothing came for too long"
        return
    }
    let lost: bool = false
    for lvl in 0..3 {
        let sp: *QuicSpace = quic_space(c, lvl)
        if sp.loss_at != 0 && now >= sp.loss_at {
            quic_detect_loss(c, sp, now)
            mut lost = true
        }
    }
    let waiting: bool = c.sp0.sent.len + c.sp1.sent.len + c.sp2.sent.len > 0
    if c.server == 0 && c.confirmed == 0 { mut waiting = true }
    if !lost && waiting && now >= c.last_sent_at + quic_pto(c) {
        // no answer: what waits longest goes out again, in two packets
        // that the window does not hold back
        mut c.pto_count = c.pto_count + 1
        if c.server == 0 && c.peer_known == 0 && c.pto_count >= 2 {
            // the server has never answered: its next address, if it has one
            if quic_next_address(c) == 0 { return }
        }
        mut c.probe = 2
        let done: bool = false
        for lvl in 0..3 {
            let sp: *QuicSpace = quic_space(c, lvl)
            if !done && sp.gone == 0 && sp.sent.len > 0 {
                quic_pieces_end(c, sp, sp.sent.ptr, false)
                mut c.in_flight = c.in_flight - __mem_load(sp.sent.ptr + 16)
                buf_drop(&sp.sent, QS_BYTES)
                mut c.ping = 1
                mut c.ping_lvl = lvl
                mut done = true
            }
        }
        if !done {
            // nothing waits: a PING with the newest keys
            mut c.ping = 1
            mut c.ping_lvl = QUIC_INITIAL
            if c.sp1.tx.on == 1 && c.sp1.gone == 0 { mut c.ping_lvl = QUIC_HANDSHAKE }
            if c.sp2.tx.on == 1 { mut c.ping_lvl = QUIC_APP }
        }
        mut c.last_sent_at = now
    }
}

// Go on as far as it can without waiting: the datagrams that came, the
// handshake, what is due by the clock, and what there is to send.  0, or
// -1 once the connection is closed.
fn quic_step(c: *Quic) (r: i64) {
    let now: i64 = quic_now()
    mut r = 0
    if c.state == QUIC_AT_CLOSED {
        mut r = 0 - 1
        return
    }
    if c.owner == 0 {
        // a client reads its own socket
        let go: bool = true
        while go {
            let k: i64 = net_recv(c.fd, c.rb.ptr, 2048)
            if k > 0 {
                quic_input(c, c.rb.ptr, k, now)
            } else {
                mut go = false
                if k < 0 && net_again(k) == 0 && c.peer_known == 0 {
                    // the system says that nobody is there
                    if quic_next_address(c) < 0 {
                        mut c.state = QUIC_AT_CLOSED
                        mut g_quic_err = "nothing listens at the address"
                    }
                }
            }
        }
    }
    if c.state < QUIC_AT_CLOSING { quic_tls(c) }
    if c.state < QUIC_AT_CLOSING { quic_timers(c, now) }
    quic_streams_done(c)
    quic_flush(c, now)
    if c.state == QUIC_AT_CLOSED { mut r = 0 - 1 }
}

// Wait up to ms milliseconds for the connection (poll; it holds the
// thread) and go on.  false once the connection is closed.
fn quic_wait(c: *Quic, ms: i64) (r: bool) {
    quic_step(c)
    if c.state != QUIC_AT_CLOSED {
        let t: i64 = quic_timeout(c)
        if t > ms { mut t = ms }
        let w: bool = net_wait(c.fd, 1, t)
        quic_step(c)
    }
    mut r = c.state != QUIC_AT_CLOSED
}

fn quic_free(c: *Quic) {
    if c.owner != 0 {
        quic_server_forget(c.owner, c)
    } else if c.fd >= 0 {
        net_close(c.fd)
    }
    for i in 0..c.nstreams {
        let s: *QuicStream = c.streams[i]
        quic_out_free(s.tx)
        quic_in_free(s.rx)
        free(s)
    }
    free(c.streams)
    if c.addr_n > 0 { free(c.addrs) }
    quic_space_free(c.sp0)
    quic_space_free(c.sp1)
    quic_space_free(c.sp2)
    if c.t != 0 { tls_free(c.t) }
    __release(c.scid, QUIC_CID)
    __release(c.dcid, 24)
    __release(c.odcid, 24)
    __release(c.path, 8)
    __release(c.rec, QS_BYTES)
    __release(c.spare, 24)
    quic_key_free(&c.rx_next)
    quic_key_free(&c.rx_old)
    for i in 0..8 {
        __mem_store(c.secrets + i * 8, 0)
    }
    __release(c.secrets, 64)
    buf_free(&c.dg)
    buf_free(&c.rb)
    free(c)
}

// === The client ===

// The client's socket to the address it tries now: 0, or -1 without one.
fn quic_socket(c: *Quic) (r: i64) {
    let any: *NetIp = make(NetIp)
    let a: *NetIp = &c.addrs[c.addr_i]
    if net_ip_is4(a) == 1 {
        net_ip_parse(str_bytes("0.0.0.0"), any)
    } else {
        net_ip_parse(str_bytes("::"), any)
    }
    let fd: i64 = udp_open(any, 0)
    free(any)
    mut r = 0 - 1
    if fd >= 0 {
        if udp_connect(fd, a, c.port) < 0 {
            net_close(fd)
        } else {
            mut c.fd = fd
            mut c.addr = c.addrs[c.addr_i]
            mut r = 0
        }
    }
}

// The next address of the server's name, when the one before gave no
// answer: a new socket, and what was sent goes out once more.  -1 when
// there is no other address.
fn quic_next_address(c: *Quic) (r: i64) {
    let found: bool = false
    while !found && c.addr_i + 1 < c.addr_n {
        let old: i64 = c.fd
        mut c.addr_i = c.addr_i + 1
        if quic_socket(c) == 0 {
            if old >= 0 { net_close(old) }
            mut found = true
        }
    }
    if found {
        let sp: *QuicSpace = c.sp0
        for i in 0..sp.sent.len / QS_BYTES {
            let rec: i64 = sp.sent.ptr + i * QS_BYTES
            quic_pieces_end(c, sp, rec, false)
            mut c.in_flight = c.in_flight - __mem_load(rec + 16)
        }
        buf_clear(&sp.sent)
        mut sp.loss_at = 0
        mut c.pto_count = 0
        mut c.last_sent_at = quic_now()
        mut c.last_got_at = c.last_sent_at
    }
    mut r = 0 - 1
    if found { mut r = 0 }
}

// A connection to the server host at port: the handshake starts (the
// first packet goes out with the first quic_step or quic_wait), and
// quic_ready says when streams can be opened.  cfg has the roots that the
// server's certificate is checked against and the protocols it offers
// (tls_config_protocols; a server takes none without one).  0 when the
// name has no address or there is no socket (g_quic_err).  The name is
// looked up with lib/dns.al; on iOS, whose resolver is the system's, an
// app looks it up with ios_resolve of lib/ios.al and calls quic_connect_to.
fn quic_connect(cfg: *TlsConfig, host: string, port: i64) (r: *Quic) {
    mut r = 0
    let addrs: [NetIp] = make([NetIp], 8)
    let n: i64 = dns_lookup(host, 0, addrs)
    if n <= 0 {
        mut g_quic_err = g_dns_err
        free(addrs)
        return
    }
    mut r = quic_connect_to(cfg, host, addrs[0..n], port)
    free(addrs)
}

// quic_connect to the addresses addrs of the server host (at most 8,
// tried in their order, as those of a name), which the caller found: host
// is the name that the server's certificate is checked against.  addrs
// stays the caller's.
fn quic_connect_to(cfg: *TlsConfig, host: string, addrs: [NetIp], port: i64) (r: *Quic) {
    mut r = 0
    let n: i64 = addrs.len
    if n > 8 { mut n = 8 }
    if n <= 0 {
        mut g_quic_err = "no address"
        return
    }
    let c: *Quic = quic_new(0 - 1, 0)
    mut c.addrs = make([NetIp], 8)
    for i in 0..n {
        mut c.addrs[i] = addrs[i]
    }
    mut c.addr_n = n
    mut c.addr_i = 0 - 1
    mut c.port = port
    if quic_next_address(c) < 0 {
        mut g_quic_err = "no socket for datagrams"
        quic_free(c)
        return
    }
    // the first packet goes to an id that the client makes up
    __random(c.dcid, QUIC_CID)
    mut c.dcid_n = QUIC_CID
    buf_copy(c.odcid, c.dcid, QUIC_CID)
    mut c.odcid_n = QUIC_CID
    quic_initial_keys(&c.sp0.tx, &c.sp0.rx, c.dcid, QUIC_CID, 0)
    let pb = make(Buf)
    buf_init(pb, 256)
    quic_params_out(c, pb)
    mut c.t = tls_quic_client(cfg, host, buf_view(pb))
    buf_free(pb)
    free(pb)
    if c.t == 0 {
        mut g_quic_err = g_tls_err
        quic_free(c)
        return
    }
    mut c.last_sent_at = quic_now()
    quic_tls(c)
    mut r = c
}

// === The server ===

struct QuicServer {
    fd: i64,
    cfg: *TlsConfig,
    conns: [i64],       // its connections (addresses of Quic)
    count: i64,
    rb: Buf,            // the datagram that came
    from: *NetIp
}

// A server for QUIC at the address a and the port.  cfg has its
// certificate (tls_config_add) and the protocols it speaks
// (tls_config_protocols), of which a client must offer one.  0 when the
// port is taken.
fn quic_listen(cfg: *TlsConfig, a: *NetIp, port: i64) (r: *QuicServer) {
    mut r = 0
    let fd: i64 = udp_open(a, port)
    if fd < 0 {
        mut g_quic_err = "no socket for datagrams at this address and port"
        return
    }
    let s = make(QuicServer)
    mut s.fd = fd
    mut s.cfg = cfg
    mut s.conns = make([i64], 16)
    mut s.from = make(NetIp)
    buf_init(&s.rb, 4096)
    mut r = s
}

fn quic_server_fd(s: *QuicServer) (r: i64) {
    mut r = s.fd
}

// The connection c is given back (quic_free): the server knows it no more.
fn quic_server_forget(s: *QuicServer, c: *Quic) (r: i64) {
    let k: i64 = 0
    for i in 0..s.count {
        if s.conns[i] != i64(c) {
            mut s.conns[k] = s.conns[i]
            mut k = k + 1
        }
    }
    mut s.count = k
    mut r = 0
}

// The connection that a datagram is for: the one whose id it names, or
// the id that its client's first packets go to.  0 for none.
fn quic_server_find(s: *QuicServer, id: i64, n: i64) (r: *Quic) {
    mut r = 0
    for i in 0..s.count {
        let c: *Quic = s.conns[i]
        let same: bool = n == QUIC_CID
        for k in 0..QUIC_CID {
            if same && __byte_load(c.scid, k) != __byte_load(id, k) { mut same = false }
        }
        if !same && n == c.odcid_n {
            mut same = true
            for k in 0..n {
                if same && __byte_load(c.odcid, k) != __byte_load(id, k) { mut same = false }
            }
        }
        if same { mut r = c }
    }
}

// How many connections of the server are still in their handshake.
fn quic_server_pending(s: *QuicServer) (r: i64) {
    mut r = 0
    for i in 0..s.count {
        let c: *Quic = s.conns[i]
        if c.state == QUIC_AT_HANDSHAKE { mut r = r + 1 }
    }
}

// A Version Negotiation packet to a client of another version: this
// server speaks version 1.
fn quic_server_versions(s: *QuicServer, p: i64, n: i64, port: i64) (r: i64) {
    let dn: i64 = __byte_load(p, 5)
    mut r = 0
    if 6 + dn + 1 > n { return }
    let sn: i64 = __byte_load(p, 6 + dn)
    if 7 + dn + sn > n { return }
    let b = make(Buf)
    buf_init(b, 64)
    buf_byte(b, 128)
    qw_u32(b, 0)
    // the ids the other way round
    buf_byte(b, sn)
    buf_bytes(b, p + 7 + dn, sn)
    buf_byte(b, dn)
    buf_bytes(b, p + 6, dn)
    qw_u32(b, QUIC_VERSION)
    mut r = udp_send(s.fd, s.from, port, buf_view(b))
    buf_free(b)
    free(b)
}

// A new connection for the first packet of a client (n bytes at p).
fn quic_server_new(s: *QuicServer, p: i64, n: i64, port: i64) (r: *Quic) {
    mut r = 0
    let dn: i64 = __byte_load(p, 5)
    if dn < 8 || dn > 20 || 6 + dn + 1 > n { return }
    let sn: i64 = __byte_load(p, 6 + dn)
    if sn > 20 || 7 + dn + sn > n { return }
    let c: *Quic = quic_new(s.fd, 1)
    mut c.owner = s
    mut c.addr = *s.from
    mut c.port = port
    buf_copy(c.odcid, p + 6, dn)
    mut c.odcid_n = dn
    buf_copy(c.dcid, p + 7 + dn, sn)
    mut c.dcid_n = sn
    quic_initial_keys(&c.sp0.tx, &c.sp0.rx, c.odcid, dn, 1)
    let pb = make(Buf)
    buf_init(pb, 256)
    quic_params_out(c, pb)
    mut c.t = tls_quic_server(s.cfg, buf_view(pb))
    buf_free(pb)
    free(pb)
    if c.t == 0 {
        mut c.owner = 0
        mut c.fd = 0 - 1
        quic_free(c)
        return
    }
    if s.count == s.conns.len {
        let bigger: [i64] = make([i64], s.count * 2)
        for i in 0..s.count {
            mut bigger[i] = s.conns[i]
        }
        free(s.conns)
        mut s.conns = bigger
    }
    mut s.conns[s.count] = i64(c)
    mut s.count = s.count + 1
    mut r = c
}

// Go on as far as it can without waiting: the datagrams that came go to
// their connections (a new one for the first packet of a client), and
// every connection does what is due.
fn quic_server_step(s: *QuicServer) (r: i64) {
    let now: i64 = quic_now()
    let go: bool = true
    mut r = 0
    while go {
        let (n, port) = udp_recv(s.fd, view([u8], s.rb.ptr, 2048), s.from)
        if n < 0 {
            mut go = false
        } else if n >= 21 {
            let p: i64 = s.rb.ptr
            let first: i64 = __byte_load(p, 0)
            let c: *Quic = 0
            let fresh: bool = false
            if first & 128 != 0 {
                let version: i64 = (__byte_load(p, 1) << 24) | (__byte_load(p, 2) << 16) | (__byte_load(p, 3) << 8) | __byte_load(p, 4)
                let dn: i64 = __byte_load(p, 5)
                if 6 + dn <= n { mut c = quic_server_find(s, p + 6, dn) }
                if c == 0 && n >= QUIC_DATAGRAM {
                    if version != QUIC_VERSION {
                        if version != 0 { quic_server_versions(s, p, n, port) }
                    } else if (first >> 4) & 3 == QUIC_LONG_INITIAL && quic_server_pending(s) < QUIC_PENDING {
                        mut c = quic_server_new(s, p, n, port)
                        mut fresh = c != 0
                    }
                }
            } else {
                mut c = quic_server_find(s, p + 1, QUIC_CID)
            }
            if c != 0 {
                let took: i64 = quic_input(c, p, n, now)
                // a first datagram that is no packet of QUIC begins nothing
                if fresh && took == 0 { quic_free(c) }
            }
        }
    }
    for i in 0..s.count {
        let c: *Quic = s.conns[i]
        quic_step(c)
    }
}

// A connection whose handshake is done and that quic_accept has not given
// yet; 0 when there is none.
fn quic_accept(s: *QuicServer) (r: *Quic) {
    mut r = 0
    for i in 0..s.count {
        let c: *Quic = s.conns[i]
        if r == 0 && c.accepted == 0 && c.state == QUIC_AT_READY {
            mut c.accepted = 1
            mut r = c
        }
    }
    // those that failed before their handshake was done are given back
    let i: i64 = 0
    while i < s.count {
        let c: *Quic = s.conns[i]
        if c.accepted == 0 && c.state == QUIC_AT_CLOSED {
            quic_free(c)
        } else {
            mut i = i + 1
        }
    }
}

// How many milliseconds from now quic_server_step has to be called again
// at the latest.
fn quic_server_timeout(s: *QuicServer) (r: i64) {
    mut r = 1000
    for i in 0..s.count {
        let c: *Quic = s.conns[i]
        let t: i64 = quic_timeout(c)
        if t < r { mut r = t }
    }
}

// Wait up to ms milliseconds for datagrams (poll; it holds the thread)
// and go on.
fn quic_server_wait(s: *QuicServer, ms: i64) (r: i64) {
    quic_server_step(s)
    let t: i64 = quic_server_timeout(s)
    if t > ms { mut t = ms }
    let w: bool = net_wait(s.fd, 1, t)
    mut r = quic_server_step(s)
}

// Close the socket of the server; its connections are given back first.
fn quic_server_close(s: *QuicServer) (r: i64) {
    while s.count > 0 {
        let c: *Quic = s.conns[0]
        quic_free(c)
    }
    mut r = net_close(s.fd)
    free(s.conns)
    free(s.from)
    buf_free(&s.rb)
    free(s)
}
