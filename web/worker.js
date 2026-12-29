// worker.js: a program of alang in a worker of the page, which may wait.
//
// page.js starts it (web_worker of lib/web.al) with { start, sab, port,
// program, page }.  The program uses lib/web_worker.al and lib/os.al: it
// waits for messages of the page and of connections (web_wait), for
// connections (web_dial, web_recv) and for files of the browser that stay
// (the origin private file system).  What it waits for comes to a second
// worker, web/worker-host.js, which answers through the shared memory sab
// while this one waits there (Atomics.wait).  Without shared memory (a page
// whose server does not send the two headers of cross-origin isolation),
// all of these answer ENOSYS (-38) at once; web_post still works.
//
// The worker posts to the page { message: bytes } for web_post, and
// { end: status } when the program has ended: its status, or -2 when it
// crashed (the reason is on the console).

import { Errors, load } from "./alang.js";
import { pageInfo } from "./page.js";

const { ENOSYS } = Errors;
const AT = 64;
let sab = null, state = null, view = null, room = 0, port = null;

// Ask the helper and wait for its answer: { r, bytes } (bytes: null
// when the answer has none).
function ask(op, args, bytes = null) {
    if (!sab) return { r: ENOSYS, bytes: null };
    Atomics.store(state, 0, 0);
    port.postMessage(bytes ? { op, args, bytes } : { op, args });
    while (Atomics.load(state, 0) === 0) Atomics.wait(state, 0, 0);
    const r = Number(view.getBigInt64(8, true));
    const n = view.getInt32(16, true);
    if (n <= 0) return { r, bytes: null };
    const out = new Uint8Array(n);
    let got = Math.min(n, room);
    out.set(new Uint8Array(sab, AT, got));
    while (got < n) {
        Atomics.store(state, 0, 0);
        port.postMessage({ op: "rest", args: [got] });
        while (Atomics.load(state, 0) === 0) Atomics.wait(state, 0, 0);
        const k = Math.min(n - got, view.getInt32(16, true));
        out.set(new Uint8Array(sab, AT, k), got);
        got += k;
    }
    return { r, bytes: out };
}

const r = (op, ...args) => ask(op, args).r;

// The files of the browser, through the helper: the functions of
// MemoryFiles in alang.js, each a system call that may wait.
class WorkerFiles {
    open(name, access) { return r("open", name, access); }
    create(name, mode) { return r("create", name); }
    create_new(name, mode) { return r("create_new", name); }
    close(fd) { return r("close_fd", fd); }
    unlink(name) { return r("unlink", name); }
    mkdir(name, mode) { return r("mkdir", name); }
    rmdir(name) { return r("rmdir", name); }
    rename(from, to) { return r("rename", from, to); }
    flock(fd, how) { return r("flock", fd, how); }
    seek(fd, offset, from) { return r("seek", fd, offset, from); }
    truncate(fd, size) { return r("truncate", fd, size); }
    sync(fd) { return r("sync", fd); }
    readdir(fd, into) {
        const a = ask("readdir", [fd, into.length]);
        if (a.r > 0) into.set(a.bytes.subarray(0, a.r));
        return a.r;
    }
    // as much as there is, in pieces of the room of the shared memory
    read(fd, into) {
        let n = 0;
        while (n < into.length) {
            const a = ask("read", [fd, into.length - n]);
            if (a.r < 0) return n > 0 ? n : a.r;
            if (a.r === 0) break;
            into.set(a.bytes.subarray(0, a.r), n);
            n += a.r;
        }
        return n;
    }
    write(fd, from) {
        // a copy: the memory of the program cannot go to another worker
        return ask("write", [fd], from.slice()).r;
    }
}

let message = null;             // the bytes of the message that web_wait gave
let pageAddress = "";

// The functions of lib/web_worker.al.
const host = {
    web_post: (w, data) => {
        postMessage({ message: data.slice() });
        return true;
    },
    web_wait: (ms) => {
        const a = ask("wait", [ms]);
        if (a.r === 1) message = a.bytes || new Uint8Array(0);
        return a.r;
    },
    web_message: () => message || new Uint8Array(0),
    web_url: () => pageAddress,
    web_info: (name) => pageInfo(name),
    web_isolated: () => sab !== null,

    web_dial: (url, ms) => r("dial", url, ms),
    web_dial_begin: (url) => r("dial_begin", url),
    web_dialed: (c) => r("dialed", c),
    web_send: (c, data) => ask("send", [c], data.slice()).r,
    web_recv: (c, buf, ms) => {
        const a = ask("recv", [c, buf.length, ms]);
        if (a.r > 0) buf.set(a.bytes.subarray(0, a.r));
        return a.r;
    },
    web_close: (c) => { r("close", c); },

    web_file_count: () => r("file_count"),
    web_file_name: (i) => {
        const a = ask("file_name", [i]);
        return a.r > 0 && a.bytes ? new TextDecoder().decode(a.bytes) : "";
    },
    web_file_size: (i) => r("file_size", i),
    // as much as fits into buf, in pieces of the room of the shared memory
    web_file_read: (i, at, buf) => {
        let n = 0;
        while (n < buf.length) {
            const a = ask("file_read", [i, at + n, buf.length - n]);
            if (a.r < 0) return n > 0 ? n : a.r;
            if (a.r === 0) break;
            buf.set(a.bytes.subarray(0, a.r), n);
            n += a.r;
        }
        return n;
    },

    web_key_make: (name) => r("key_make", name),
    web_key_mac: (name, data, out) => {
        const a = ask("key_mac", [name], data.slice());
        if (a.r === 32) {
            if (out.length < 32) return Errors.EINVAL;
            out.set(a.bytes.subarray(0, 32));
        }
        return a.r;
    },
    web_key_drop: (name) => r("key_drop", name),
};

onmessage = async ({ data }) => {
    if (!data.start) return;
    if (data.sab) {
        sab = data.sab;
        state = new Int32Array(sab, 0, 1);
        view = new DataView(sab);
        room = sab.byteLength - AT;
    }
    port = data.port;
    pageAddress = data.page || "";
    let status = -2;
    try {
        const app = await load(data.program, { host, fs: new WorkerFiles(), name: data.program.split("/").pop() });
        status = Number(app.run()) & 255;
    } catch (e) {
        console.error("the program of the worker crashed:", e);
    }
    postMessage({ end: status });
};
