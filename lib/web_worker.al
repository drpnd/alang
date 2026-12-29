// lib/web_worker.al: a program in a worker of a page, which may wait.
//
// The page starts it with web_worker of lib/web.al; web/worker.js runs it.
// Unlike a program on the page it may wait: for a message of the page,
// for a connection, for files of the browser that stay.  Its main is an
// ordinary program that runs as long as it wants:
//
//   import "lib/web_worker.al"
//
//   fn main() (r: i64)
//   {
//       let go = true
//       while go {
//           let got = web_wait(-1)
//           if got == WEB_PAGE {
//               let m: [u8] = web_message()
//               web_post(0, m)                  // back to the page
//               free(m)
//           } else if got < 0 {
//               mut go = false
//           }
//       }
//       mut r = 0
//   }
//
// Files: lib/os.al, as on every other system.  They are those of the
// browser for this site (the origin private file system), and stay when
// the page is closed: os_open, os_create, os_create_new, os_read,
// os_write, the os_seek_ functions, os_truncate, os_sync, os_rename (over
// a file that is there), os_remove, os_mkdir, os_rmdir, os_dir_open and
// os_dir_next, and os_lock, which holds against the programs of the other
// tabs of the site as well.  A rename that a closed page left in the
// middle is finished when the next worker starts: the file at the new
// path is the old one or the new one, whole.  The names ".alang-..." at
// the top are the worker's own.
//
// Waiting needs shared memory, which a page has only when its server sends
// the two headers of cross-origin isolation (docs/guide/hosts.md).  Without
// it every function here that waits, and every file, answers -38 (ENOSYS)
// at once; web_post still works.
//
// Import it as import "lib/web_worker.al", in place of lib/web.al (a
// program in a worker has no page of its own).

// What web_wait says.
const WEB_TIME_OVER = 0         // nothing came within the time
const WEB_PAGE = 1              // a message of the page: web_message

// The errors of the functions here (those of Linux, negative).
const WEB_AGAIN = -11           // the time is over (os_again is true)
const WEB_NOT_HERE = -38        // no shared memory: nothing here can wait
const WEB_REFUSED = -111        // no connection
const WEB_TIMED_OUT = -110      // no connection within the time

// Send the bytes to the page, whose handler of web_worker gets them; w is
// 0.  Always true.
extern fn web_post(w: i64, data: [u8]) (r: bool) needs(web)

// Wait for a message of the page or of a connection, at most ms
// milliseconds (-1: as long as it takes; 0: only look).  WEB_PAGE (1)
// when a message of the page came, whose bytes web_message gives; the
// number of a connection (2 and more) that has bytes to read or has ended,
// which web_recv gives then without waiting, or that web_dial_begin dialed
// and now stands or did not come about (web_dialed); WEB_TIME_OVER (0) when the
// time is over; WEB_NOT_HERE (-38) when the worker cannot wait.
extern fn web_wait(ms: i64) (r: i64) needs(web)

// The bytes of the message that web_wait gave, as a new slice that free
// gives back.
extern fn web_message() (r: [u8]) needs(web)

// The address of the page that started the worker.
extern fn web_url() (r: string) needs(web)

// What the browser says of the person: "languages", "region", "hours",
// "zone", "isolated", as web_info of lib/web.al.
extern fn web_info(name: string) (r: string) needs(web)

// Whether the worker has shared memory, and so can wait.
extern fn web_isolated() (r: bool) needs(web)

// --- files that the page gave ---

// The files that the page gave with web_worker_files: how many, the name
// and the size of file i, and its bytes from at on into buf: as many as
// fit, 0 at its end, -9 for no such file.  Read so, a file of any size
// takes no more memory than buf.
extern fn web_file_count() (n: i64) needs(web)
extern fn web_file_name(i: i64) (r: string) needs(web)
extern fn web_file_size(i: i64) (r: i64) needs(web)
extern fn web_file_read(i: i64, at: i64, buf: [u8]) (n: i64) needs(web)

// --- connections ---
//
// A connection is a WebSocket ("wss://example.org/path", or ws: on the
// machine itself) whose messages the worker reads as bytes.

// A connection to url, waiting at most ms milliseconds (-1: as long as
// the browser tries): its number (2 or more), WEB_REFUSED when it could
// not be opened, WEB_TIMED_OUT when it was not open within the time, -22
// for an address that is not ws: or wss:.
extern fn web_dial(url: string, ms: i64) (c: i64) needs(web)

// A connection to url that is dialed while the program goes on, so that
// it hears its page meanwhile: its number (2 or more) at once, -22 for an
// address that is not ws: or wss:.  web_wait gives the number when the
// connection stands or did not come about, as it gives one that has bytes,
// and web_dialed says which.  web_close gives it up at any time, also
// while it is dialed.
extern fn web_dial_begin(url: string) (c: i64) needs(web)

// What web_dialed says of a connection of web_dial_begin.
const WEB_LINE_UP = 1           // it stands (or stood: web_recv gives its end)
const WEB_LINE_DIALED = 0       // it is dialed yet
const WEB_LINE_DOWN = -1        // it did not come about

// WEB_LINE_UP, WEB_LINE_DIALED or WEB_LINE_DOWN; -9 when there is no such
// connection.  Once it has said up or down, web_wait no longer gives the
// number for it (only for bytes, or the end).
extern fn web_dialed(c: i64) (r: i64) needs(web)

// Send the bytes as one message: their number, or -32 when the connection
// has ended or does not stand yet, -9 when there is no such connection.  It waits while more
// than 4 MiB wait to go out.
extern fn web_send(c: i64, data: [u8]) (r: i64) needs(web)

// The bytes of the next message that came on the connection, as many as
// fit into buf (the rest comes with the next call), waiting at most ms
// milliseconds for one (-1: as long as it takes).  How many bytes; 0 when
// the connection has ended and all was read; WEB_AGAIN when the time is
// over; -9 when there is no such connection.
extern fn web_recv(c: i64, buf: [u8], ms: i64) (n: i64) needs(web)

// Close the connection, or stop dialing it; its number is not used again.
extern fn web_close(c: i64) needs(web)

// --- keys that the browser keeps ---
//
// A key of HMAC-SHA-256 that the browser makes and keeps for the site
// (WebCrypto, kept in its IndexedDB "alang-keys"), which no script can
// read; codes made with it come only to the program here, never through
// the page.  The page has the same functions as handlers (lib/web.al).

// Make the key of the name: 1, 0 when there is one of that name (it is
// never replaced), negative when the browser cannot.
extern fn web_key_make(name: string) (r: i64) needs(web)

// The 32 bytes of HMAC-SHA-256 with the key over data, into out: 32, 0
// when there is no key of the name, negative when the browser cannot.
extern fn web_key_mac(name: string, data: [u8], out: [u8]) (n: i64) needs(web)

// The key of the name is gone: 1, 0 when there was none.
extern fn web_key_drop(name: string) (r: i64) needs(web)
