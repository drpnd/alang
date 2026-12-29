// worker-host.js: the helper of a program in a worker (web/worker.js).
//
// A program of alang in a worker may wait, and what it waits for comes to
// this second worker: messages of the page, files of the browser (the
// origin private file system), locks, connections of WebSocket and keys.
// Each of them needs the event loop of a worker, which the program's own
// worker does not run while the program waits.
//
// The program's worker asks by a message on the port: { op, args, bytes }.
// It then waits (Atomics.wait) on the shared memory, where the answer
// comes: at 0 the state (0 asked, 1 answered), at 8 the result (64 bits),
// at 16 how many bytes the answer has (32 bits), from 64 on the first of
// them.  A longer answer is taken in pieces, with the op "rest".  One
// question at a time: the program's worker asks the next one only after
// the answer.
//
// page.js starts this worker with { start, sab, port }, and gives it the
// messages of the page for the program as { message: bytes }.

import { keyDrop, keyMac, keyMake } from "./keys.js";
import { Errors, dirents, plainPath } from "./alang.js";

const { ENOENT, EBADF, EAGAIN, EACCES, EBUSY, EEXIST, ENOTDIR, EISDIR, EINVAL, ENOSPC, EPIPE, ENOSYS, ENOTEMPTY,
    ECONNREFUSED, ETIMEDOUT, EIO } = Errors;

const AT = 64;                  // where the bytes of an answer begin
let sab = null, state = null, view = null, room = 0;
let rest = null;                // the bytes of the last answer
let asked = Promise.resolve();  // the question being answered

// --- answers ---

function answer(r, bytes = null) {
    const n = bytes ? bytes.length : 0;
    const first = Math.min(n, room);
    if (first > 0) new Uint8Array(sab, AT, first).set(bytes.subarray(0, first));
    rest = n > room ? bytes : null;
    view.setBigInt64(8, BigInt(r), true);
    view.setInt32(16, n, true);
    Atomics.store(state, 0, 1);
    Atomics.notify(state, 0);
}

// The error number of an exception of the browser.
function errno(e) {
    switch (e && e.name) {
    case "NotFoundError": return ENOENT;
    case "TypeMismatchError": return ENOTDIR;
    case "NoModificationAllowedError": return EBUSY;
    case "InvalidModificationError": return ENOTEMPTY;
    case "QuotaExceededError": return ENOSPC;
    case "SecurityError": case "NotAllowedError": return EACCES;
    case "InvalidStateError": return EBADF;
    default: return EIO;
    }
}

// --- the page's messages, and waiting for them or for a connection ---

const messages = [];            // from the page, not yet taken
let waiter = null;              // the program waits: { check, timer }

// Answer the program that waits, when what it waits for is there.
function wake() {
    if (waiter && waiter.check()) {
        clearTimeout(waiter.timer);
        waiter = null;
    }
}

// Wait until check() answers (true), or answer timeout after ms
// (ms < 0: no end).
function waitFor(check, ms, timeout) {
    if (check()) return;
    if (ms === 0) {
        answer(timeout);
        return;
    }
    waiter = { check, timer: ms > 0 ? setTimeout(() => { waiter = null; answer(timeout); }, ms) : 0 };
}

// --- connections ---

const connections = new Map();  // number -> { ws, queue: [bytes], at, open, ended, told, dialing, stood, news }
let nextConnection = 2;         // 1 is a message of the page in web_wait
const QUEUED = 1 << 22;         // web_send waits while more than this waits to go out

// The connection that has something to read, that ended and was not read
// to its end yet, or that was dialed and now stands or did not come about
// (web_dialed was not asked yet).
function readyConnection() {
    for (const [c, conn] of connections) {
        if (conn.queue.length > 0 || (conn.ended && !conn.told) || conn.news) return c;
    }
    return 0;
}

function dial(url, ms) {
    let ws;
    try {
        const u = new URL(url);
        if (u.protocol !== "ws:" && u.protocol !== "wss:") return answer(EINVAL);
        ws = new WebSocket(u.href);
    } catch {
        return answer(EINVAL);
    }
    ws.binaryType = "arraybuffer";
    const c = nextConnection++;
    const conn = { ws, queue: [], at: 0, open: false, ended: false, told: false };
    let pending = true;
    const settle = (r) => {
        if (!pending) return;
        pending = false;
        clearTimeout(timer);
        answer(r);
    };
    const timer = ms >= 0 ? setTimeout(() => {
        if (pending) {
            ws.onclose = null;
            ws.close();
            settle(ETIMEDOUT);
        }
    }, ms) : 0;
    ws.onopen = () => {
        conn.open = true;
        connections.set(c, conn);
        settle(c);
    };
    ws.onmessage = (event) => {
        conn.queue.push(typeof event.data === "string" ? new TextEncoder().encode(event.data) : new Uint8Array(event.data));
        wake();
    };
    ws.onclose = () => {
        conn.open = false;
        conn.ended = true;
        settle(ECONNREFUSED);
        wake();
    };
}

// A connection dialed while the program goes on (web_dial_begin): its
// number at once; it dials until it stands or ends, and web_wait says it
// then, until web_dialed is asked.  web_close gives it up at any time.
function dialBegin(url) {
    let ws;
    try {
        const u = new URL(url);
        if (u.protocol !== "ws:" && u.protocol !== "wss:") return answer(EINVAL);
        ws = new WebSocket(u.href);
    } catch {
        return answer(EINVAL);
    }
    ws.binaryType = "arraybuffer";
    const c = nextConnection++;
    const conn = { ws, queue: [], at: 0, open: false, ended: false, told: false, dialing: true, stood: false, news: false };
    connections.set(c, conn);
    ws.onopen = () => {
        conn.open = conn.stood = true;
        conn.dialing = false;
        conn.news = true;
        wake();
    };
    ws.onmessage = (event) => {
        conn.queue.push(typeof event.data === "string" ? new TextEncoder().encode(event.data) : new Uint8Array(event.data));
        wake();
    };
    ws.onclose = () => {
        conn.open = false;
        conn.ended = true;
        if (conn.dialing) {
            conn.dialing = false;
            conn.news = true;
        }
        wake();
    };
    answer(c);
}

// Of a connection of web_dial_begin: 1 it stands (or stood), 0 it is
// dialed yet, -1 it did not come about.
function dialed(c) {
    const conn = connections.get(c);
    if (!conn) return answer(EBADF);
    if (conn.dialing) return answer(0);
    conn.news = false;
    if (conn.stood) return answer(1);
    // nothing more to say of it: web_recv would only give its end
    conn.told = true;
    return answer(-1);
}

function send(c, bytes) {
    const conn = connections.get(c);
    if (!conn) return answer(EBADF);
    if (!conn.open) return answer(EPIPE);
    conn.ws.send(bytes);
    // a slow connection: the program waits until it has taken the most of it
    const drained = () => {
        if (!conn.open || conn.ws.bufferedAmount <= QUEUED) answer(conn.open ? bytes.length : EPIPE);
        else setTimeout(drained, 10);
    };
    drained();
}

function recv(c, most, ms) {
    const conn = connections.get(c);
    if (!conn) return answer(EBADF);
    waitFor(() => {
        if (conn.queue.length > 0) {
            const first = conn.queue[0];
            const n = Math.min(most, first.length - conn.at);
            const bytes = first.subarray(conn.at, conn.at + n);
            conn.at += n;
            if (conn.at >= first.length) {
                conn.queue.shift();
                conn.at = 0;
            }
            answer(n, bytes);
            return true;
        }
        if (conn.ended) {
            conn.told = true;
            answer(0);
            return true;
        }
        return false;
    }, ms, EAGAIN);
}

// --- files: the origin private file system ---
//
// A file is opened on the first read or write (createSyncAccessHandle,
// whose read, write, truncate and flush are calls that do not wait), and
// once for all descriptors of its path; open alone only looks whether it
// is there, so that a file that another tab uses can still be opened to
// take a lock on it.  What changes directories is done while this worker
// alone does so on the site, also against other tabs (the lock
// "alang-files" of the Web Locks API).
//
// A rename notes first what it does in the file ".alang-rename" at the
// top, which is gone when it is done; the first question to a new worker
// finishes a rename that a closed page left noted.  So after a page that
// was closed or ended in the middle of a rename, the file at the new path
// is the old one or the new one, whole, whatever the browser does in the
// middle of a move.

const JOURNAL = ".alang-rename";
let top = null;                 // the directory handle of the top
const nodes = new Map();        // path -> { path, handle, sync, refs, gone }
const fds = new Map();          // number -> { node, at } or { dir, path, list, at }
let nextFd = 3;

function locked(work) {
    const locks = navigator.locks;
    return locks ? locks.request("alang-files", work) : work();
}

// The directory that holds path and the last name of it:
// { dir, name, path }, or an error number.
async function place(name, create = false) {
    const path = plainPath(name);
    const parts = path === "" ? [] : path.split("/");
    let dir = top;
    for (let i = 0; i < parts.length - 1; i++) {
        try {
            dir = await dir.getDirectoryHandle(parts[i], { create });
        } catch (e) {
            return errno(e);
        }
    }
    return { dir, name: parts.length > 0 ? parts[parts.length - 1] : "", path };
}

// What is at the place: "file", "directory", or null.
async function kindAt(p) {
    if (p.name === "") return "directory";
    try {
        await p.dir.getFileHandle(p.name);
        return "file";
    } catch (e) {
        if (e.name !== "TypeMismatchError") return null;
    }
    try {
        await p.dir.getDirectoryHandle(p.name);
        return "directory";
    } catch {
        return null;
    }
}

// The node of an open file, opened to read and write when sync is asked.
async function nodeOf(fd, sync) {
    const f = fds.get(fd);
    if (!f) return EBADF;
    if (!f.node) return EISDIR;
    const node = f.node;
    if (node.gone) return EBADF;
    if (sync && !node.sync) {
        try {
            if (!node.handle) {
                const p = await place(node.path);
                if (typeof p === "number") return p;
                node.handle = await p.dir.getFileHandle(p.name);
            }
            node.sync = await node.handle.createSyncAccessHandle();
        } catch (e) {
            return errno(e);
        }
    }
    return node;
}

function addFd(f) {
    const fd = nextFd++;
    fds.set(fd, f);
    return fd;
}

function nodeFor(path, handle) {
    let node = nodes.get(path);
    if (!node) {
        node = { path, handle, sync: null, refs: 0, gone: false };
        nodes.set(path, node);
    }
    node.refs++;
    return node;
}

// Close the file of the path, which is then opened again when it is used:
// a file that is open cannot be moved or removed.
function letGo(path) {
    const node = nodes.get(path);
    if (node && node.sync) {
        node.sync.close();
        node.sync = null;
    }
    if (node) node.handle = null;
    return node;
}

async function openFile(name, access) {
    const p = await place(name);
    if (typeof p === "number") return p;
    if (p.name === "") return access === 0 ? addFd({ dir: top, path: "", list: null, at: 0 }) : EISDIR;
    try {
        const handle = await p.dir.getFileHandle(p.name);
        return addFd({ node: nodeFor(p.path, handle), at: 0 });
    } catch (e) {
        if (e.name !== "TypeMismatchError") return errno(e);
    }
    if (access !== 0) return EISDIR;
    try {
        return addFd({ dir: await p.dir.getDirectoryHandle(p.name), path: p.path, list: null, at: 0 });
    } catch (e) {
        return errno(e);
    }
}

async function createFile(name, only) {
    const p = await place(name);
    if (typeof p === "number") return p;
    if (p.name === "") return EISDIR;
    const make = async () => {
        if (only && (await kindAt(p)) !== null) return EEXIST;
        let handle;
        try {
            handle = await p.dir.getFileHandle(p.name, { create: true });
        } catch (e) {
            return e.name === "TypeMismatchError" ? (only ? EEXIST : EISDIR) : errno(e);
        }
        const fd = addFd({ node: nodeFor(p.path, handle), at: 0 });
        const node = await nodeOf(fd, true);
        if (typeof node === "number") {
            await closeFd(fd);
            return node;
        }
        node.sync.truncate(0);
        return fd;
    };
    return only ? locked(make) : make();
}

async function closeFd(fd) {
    const f = fds.get(fd);
    if (!f) return EBADF;
    fds.delete(fd);
    if (f.lock) f.lock();
    if (f.node && --f.node.refs === 0) {
        if (f.node.sync) f.node.sync.close();
        if (nodes.get(f.node.path) === f.node) nodes.delete(f.node.path);
    }
    return 0;
}

async function size(node) {
    if (node.sync) return node.sync.getSize();
    if (!node.handle) {
        const p = await place(node.path);
        if (typeof p === "number") return p;
        node.handle = await p.dir.getFileHandle(p.name);
    }
    return (await node.handle.getFile()).size;
}

async function unlink(name) {
    const p = await place(name);
    if (typeof p === "number") return p;
    return locked(async () => {
        const kind = await kindAt(p);
        if (kind === null) return ENOENT;
        if (kind === "directory") return EISDIR;
        const node = letGo(p.path);
        try {
            await p.dir.removeEntry(p.name);
        } catch (e) {
            return errno(e);
        }
        if (node) {
            node.gone = true;
            nodes.delete(p.path);
        }
        return 0;
    });
}

async function mkdir(name) {
    const p = await place(name);
    if (typeof p === "number") return p;
    if (p.name === "") return EEXIST;
    return locked(async () => {
        if ((await kindAt(p)) !== null) return EEXIST;
        try {
            await p.dir.getDirectoryHandle(p.name, { create: true });
            return 0;
        } catch (e) {
            return errno(e);
        }
    });
}

async function rmdir(name) {
    const p = await place(name);
    if (typeof p === "number") return p;
    if (p.name === "") return EBUSY;
    return locked(async () => {
        const kind = await kindAt(p);
        if (kind === null) return ENOENT;
        if (kind === "file") return ENOTDIR;
        try {
            await p.dir.removeEntry(p.name);
            return 0;
        } catch (e) {
            return errno(e);
        }
    });
}

async function writeJournal(text) {
    const handle = await top.getFileHandle(JOURNAL, { create: true });
    const sync = await handle.createSyncAccessHandle();
    try {
        const bytes = new TextEncoder().encode(text);
        sync.truncate(0);
        sync.write(bytes, { at: 0 });
        sync.flush();
    } finally {
        sync.close();
    }
}

// The move itself: from (a file or a directory) to the place b, where a
// file is replaced (and an empty directory when from is one).
async function move(a, b, kind) {
    const handle = kind === "file" ? await a.dir.getFileHandle(a.name) : await a.dir.getDirectoryHandle(a.name);
    if (typeof handle.move !== "function") return ENOSYS;
    const there = await kindAt(b);
    if (there !== null) {
        // some browsers replace what is there, some do not
        try {
            await handle.move(b.dir, b.name);
            return 0;
        } catch {
            await b.dir.removeEntry(b.name);
        }
    }
    await handle.move(b.dir, b.name);
    return 0;
}

async function renameNow(from, to) {
    const a = await place(from), b = await place(to);
    if (typeof a === "number") return a;
    if (typeof b === "number") return b;
    if (a.name === "" || b.name === "") return EBUSY;
    if (a.path === b.path) return (await kindAt(a)) === null ? ENOENT : 0;
    const kind = await kindAt(a);
    if (kind === null) return ENOENT;
    const there = await kindAt(b);
    if (kind === "file" && there === "directory") return EISDIR;
    if (kind === "directory") {
        if (there === "file") return ENOTDIR;
        if (b.path.startsWith(a.path + "/")) return EINVAL;
        if (there === "directory") {
            for await (const _ of (await b.dir.getDirectoryHandle(b.name)).keys()) return ENOTEMPTY;
        }
        for (const path of nodes.keys()) if (path.startsWith(a.path + "/")) return EBUSY;
    }
    const moved = letGo(a.path);
    const replaced = letGo(b.path);
    try {
        await writeJournal(a.path + "\n" + b.path + "\n");
        const r = await move(a, b, kind);
        if (r < 0) return r;
        await top.removeEntry(JOURNAL);
    } catch (e) {
        return errno(e);
    }
    if (replaced && replaced !== moved) {
        replaced.gone = true;
        nodes.delete(b.path);
    }
    if (moved) {
        nodes.delete(a.path);
        moved.path = b.path;
        nodes.set(b.path, moved);
    }
    return 0;
}

const rename = (from, to) => locked(() => renameNow(from, to));

// A rename that a page left noted: done now.
async function finishRename() {
    let text;
    try {
        const file = await (await top.getFileHandle(JOURNAL)).getFile();
        text = await file.text();
    } catch {
        return;
    }
    const [from, to] = text.split("\n");
    if (from !== undefined && to !== undefined && text.endsWith("\n")) {
        const a = await place(from), b = await place(to);
        if (typeof a !== "number" && typeof b !== "number") {
            const kind = await kindAt(a);
            // gone from its old place: the move was done
            if (kind !== null) await move(a, b, kind);
        }
    }
    await top.removeEntry(JOURNAL);
}

async function readdir(fd, most) {
    const f = fds.get(fd);
    if (!f) return [EBADF];
    if (!f.dir) return [ENOTDIR];
    if (!f.list) {
        f.list = [];
        try {
            for await (const [name, handle] of f.dir.entries()) {
                if (f.path === "" && name === JOURNAL) continue;
                f.list.push([name, handle.kind === "directory" ? 4 : 8]);
            }
        } catch (e) {
            f.list = null;
            return [errno(e)];
        }
        f.list.sort((x, y) => (x[0] < y[0] ? -1 : x[0] > y[0] ? 1 : 0));
    }
    const into = new Uint8Array(Math.min(most, room));
    const [n, at] = dirents(f.list, f.at, into);
    if (n === 0 && at < f.list.length) return [EINVAL];
    f.at = at;
    return [n, into.subarray(0, n)];
}

// flock: 1 shared, 2 alone, 8 none, with 4 for "do not wait": a lock of
// the Web Locks API named by the path, which holds against other tabs too
// and ends with the page.
function flock(fd, how) {
    const f = fds.get(fd);
    if (!f) return answer(EBADF);
    if (f.lock) {
        f.lock();
        f.lock = null;
    }
    if (how & 8) return answer(0);
    if (!navigator.locks) return answer(ENOSYS);
    const path = f.node ? f.node.path : f.path;
    navigator.locks.request("alang-lock:" + path, { mode: how & 2 ? "exclusive" : "shared", ifAvailable: (how & 4) !== 0 },
        (lock) => {
            if (!lock) {
                answer(EAGAIN);
                return undefined;
            }
            return new Promise((release) => {
                f.lock = release;
                answer(0);
            });
        }).catch((e) => answer(errno(e)));
}

// --- the files that the page gave (web_worker_files) ---

let pageFiles = [];

// --- the questions ---

const ops = {
    // the bytes of the last answer from at on, as many as there is room for
    rest: (at) => {
        const n = rest ? Math.max(0, Math.min(rest.length - at, room)) : 0;
        if (n > 0) new Uint8Array(sab, AT, n).set(rest.subarray(at, at + n));
        view.setBigInt64(8, 0n, true);
        view.setInt32(16, n, true);
        Atomics.store(state, 0, 1);
        Atomics.notify(state, 0);
    },

    wait: (ms) => waitFor(() => {
        if (messages.length > 0) {
            answer(1, messages.shift());
            return true;
        }
        const c = readyConnection();
        if (c) {
            answer(c);
            return true;
        }
        return false;
    }, ms, 0),

    dial: (url, ms) => dial(url, ms),
    dial_begin: (url) => dialBegin(url),
    dialed: (c) => dialed(c),
    send: (c, bytes) => send(c, bytes),
    recv: (c, most, ms) => recv(c, most, ms),
    close: (c) => {
        const conn = connections.get(c);
        if (!conn) return answer(EBADF);
        connections.delete(c);
        conn.ws.onclose = null;
        conn.ws.close();
        answer(0);
    },

    file_count: () => answer(pageFiles.length),
    file_name: (i) => answer(pageFiles[i] ? 1 : -1, pageFiles[i] ? new TextEncoder().encode(pageFiles[i].name) : null),
    file_size: (i) => answer(pageFiles[i] ? pageFiles[i].size : -1),
    file_read: (i, at, most) => {
        const file = pageFiles[i];
        if (!file || at < 0) return answer(EBADF);
        return file.slice(at, at + Math.min(most, room)).arrayBuffer()
            .then((b) => answer(b.byteLength, new Uint8Array(b)), (e) => answer(errno(e)));
    },

    key_make: (name) => keyMake(name).then(answer, () => answer(EIO)),
    key_mac: (name, bytes) => keyMac(name, bytes).then((mac) => (mac ? answer(32, mac) : answer(0)), () => answer(EIO)),
    key_drop: (name) => keyDrop(name).then(answer, () => answer(EIO)),

    open: (name, access) => openFile(name, access).then(answer),
    create: (name) => createFile(name, false).then(answer),
    create_new: (name) => createFile(name, true).then(answer),
    close_fd: (fd) => closeFd(fd).then(answer),
    unlink: (name) => unlink(name).then(answer),
    mkdir: (name) => mkdir(name).then(answer),
    rmdir: (name) => rmdir(name).then(answer),
    rename: (from, to) => rename(from, to).then(answer),
    readdir: (fd, most) => readdir(fd, most).then(([r, bytes]) => answer(r, bytes)),
    flock: (fd, how) => flock(fd, how),

    read: async (fd, most) => {
        const node = await nodeOf(fd, true);
        if (typeof node === "number") return answer(node);
        const f = fds.get(fd);
        const into = new Uint8Array(Math.min(most, room));
        const n = node.sync.read(into, { at: f.at });
        f.at += n;
        answer(n, into.subarray(0, n));
    },
    write: async (fd, bytes) => {
        const node = await nodeOf(fd, true);
        if (typeof node === "number") return answer(node);
        const f = fds.get(fd);
        try {
            const n = node.sync.write(bytes, { at: f.at });
            f.at += n;
            answer(n);
        } catch (e) {
            answer(errno(e));
        }
    },
    seek: async (fd, offset, from) => {
        const f = fds.get(fd);
        if (!f) return answer(EBADF);
        if (!f.node) return answer(EISDIR);
        let base = 0;
        if (from === 1) base = f.at;
        if (from === 2) {
            const node = await nodeOf(fd, false);
            if (typeof node === "number") return answer(node);
            try {
                base = await size(node);
            } catch (e) {
                return answer(errno(e));
            }
        }
        if (base + offset < 0) return answer(EINVAL);
        f.at = base + offset;
        answer(f.at);
    },
    truncate: async (fd, n) => {
        const node = await nodeOf(fd, true);
        if (typeof node === "number") return answer(node);
        try {
            node.sync.truncate(n);
            answer(0);
        } catch (e) {
            answer(errno(e));
        }
    },
    sync: async (fd) => {
        const node = await nodeOf(fd, false);
        if (typeof node === "number") return answer(node);
        try {
            if (node.sync) node.sync.flush();
            answer(0);
        } catch (e) {
            answer(errno(e));
        }
    },
};

let ready = null;               // the files are there and a noted rename is done

onmessage = ({ data }) => {
    if (data.start) {
        sab = data.sab;
        state = new Int32Array(sab, 0, 1);
        view = new DataView(sab);
        room = sab.byteLength - AT;
        ready = (async () => {
            try {
                top = await navigator.storage.getDirectory();
            } catch {
                return;
            }
            await locked(finishRename).catch(() => {});
        })();
        data.port.onmessage = ({ data: q }) => {
            asked = asked.then(async () => {
                if (q.op !== "rest" && q.op !== "wait" && !q.op.startsWith("key") && !q.op.startsWith("file_")
                    && q.op !== "dial" && q.op !== "dial_begin" && q.op !== "dialed" && q.op !== "send" && q.op !== "recv"
                    && q.op !== "close") {
                    await ready;
                    if (!top) return answer(ENOSYS);
                }
                const op = ops[q.op];
                if (!op) return answer(ENOSYS);
                try {
                    await (q.bytes ? op(...q.args, q.bytes) : op(...q.args));
                } catch (e) {
                    answer(errno(e));
                }
            });
        };
    } else if (data.message) {
        messages.push(data.message);
        wake();
    } else if (data.files) {
        pageFiles = data.files;
    }
};
