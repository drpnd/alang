// alang.js: run an alang program in a web page
//
//   import { load } from "./alang.js";
//   const app = await load("app.wasm");
//   app.run();
//
// The program is a WebAssembly module made by
//
//   parser app.al app.dfasm
//   dfvm-as app.dfasm app.wasm --exec --target=web
//
// This file gives it what the system gives a program elsewhere (output,
// files, the clock) and passes values between alang and JavaScript: the
// module carries the declarations of its `extern fn`s and `export fn`s, so
// a string is a string and a slice a typed array on both sides.
// dfvm/ASSEMBLY.md, "The web", describes the module.

// The program called __os_exit, or halted.
export class Exit extends Error {
    constructor(status) {
        super("the program ended with status " + status);
        this.name = "Exit";
        this.status = status;
    }
}

// The error numbers of Linux, which the web uses too: what a system call
// that fails gives, negative.
export const Errors = {
    ENOENT: -2, EBADF: -9, EAGAIN: -11, EACCES: -13, EBUSY: -16, EEXIST: -17, ENOTDIR: -20,
    EISDIR: -21, EINVAL: -22, ENOSPC: -28, EPIPE: -32, ENOSYS: -38, ENOTEMPTY: -39,
    ETIMEDOUT: -110, ECONNREFUSED: -111, EIO: -5,
};
const { EBADF, EINVAL, ENOENT, ENOSYS, EEXIST, EISDIR, ENOTDIR, ENOTEMPTY, EAGAIN } = Errors;

// A path as the files of the web name it: its names between the slashes,
// without "." and with ".." taken back ("/a/./b/../c" is "a/c"); "" is
// the top.
export function plainPath(name) {
    const parts = [];
    for (const part of String(name).split("/")) {
        if (part === "" || part === ".") continue;
        if (part === "..") parts.pop();
        else parts.push(part);
    }
    return parts.join("/");
}

// The entries of a directory as getdents64 of Linux writes them (struct
// linux_dirent64, which os_dir_next of lib/os.al reads on the web): the
// number of the file, where the next one starts, the length of the entry
// at +16, its kind at +18 (4 a directory, 8 a file), its name at +19 ended
// by a zero byte, each entry rounded up to 8 bytes.  list is [[name,
// kind]], from index at on; returns [bytes written, the next index].
export function dirents(list, at, into) {
    const encoder = new TextEncoder();
    const view = new DataView(into.buffer, into.byteOffset, into.byteLength);
    let n = 0;
    while (at < list.length) {
        const [name, kind] = list[at];
        const bytes = encoder.encode(name);
        const size = (19 + bytes.length + 1 + 7) & ~7;
        if (n + size > into.length) break;
        into.fill(0, n, n + size);
        view.setBigUint64(n, BigInt(at + 1), true);
        view.setBigInt64(n + 8, BigInt(at + 1), true);
        view.setUint16(n + 16, size, true);
        into[n + 18] = kind;
        into.set(bytes, n + 19);
        n += size;
        at++;
    }
    return [n, at];
}

// Files in memory, for a page, which has no others.  Another object with
// the same functions can take its place (the option fs).  Each function
// returns what the system call of that name returns: a negative error
// number when it fails.  Directories are there when a file is in them, or
// when mkdir made them.
export class MemoryFiles {
    constructor(files = {}) {
        this.files = new Map();
        this.dirs = new Set();
        this.locks = new Map();     // name -> { alone: fd or 0, shared: Set of fds }
        this.open_ = new Map();
        this.next = 3;
        for (const [name, data] of Object.entries(files)) this.set(name, data);
    }
    // The contents of a file: text or bytes to set, bytes to get.
    set(name, data) {
        const bytes = typeof data === "string" ? new TextEncoder().encode(data) : new Uint8Array(data);
        this.files.set(plainPath(name), { bytes, size: bytes.length });
    }
    get(name) {
        const file = this.files.get(plainPath(name));
        return file && file.bytes.slice(0, file.size);
    }
    text(name) {
        const bytes = this.get(name);
        return bytes && new TextDecoder().decode(bytes);
    }
    names() { return [...this.files.keys()]; }

    // A directory: the top, one that mkdir made, or one with a file in it.
    isDir(path) {
        if (path === "" || this.dirs.has(path)) return true;
        const prefix = path + "/";
        for (const name of this.files.keys()) if (name.startsWith(prefix)) return true;
        for (const name of this.dirs) if (name.startsWith(prefix)) return true;
        return false;
    }
    // The names and kinds of what is in the directory path.
    entries(path) {
        const prefix = path === "" ? "" : path + "/";
        const found = new Map();
        const look = (name, kind) => {
            if (!name.startsWith(prefix) || name === path) return;
            const rest = name.slice(prefix.length);
            const slash = rest.indexOf("/");
            if (slash < 0) found.set(rest, kind);
            else found.set(rest.slice(0, slash), 4);
        };
        for (const name of this.files.keys()) look(name, 8);
        for (const name of this.dirs) look(name, 4);
        return [...found.entries()].sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
    }

    add(file, path) {
        const fd = this.next++;
        this.open_.set(fd, { file, path, at: 0 });
        return fd;
    }
    open(name, access) {
        const path = plainPath(name);
        const file = this.files.get(path);
        if (file) return this.add(file, path);
        if (this.isDir(path)) return access === 0 ? this.add(null, path) : EISDIR;
        return ENOENT;
    }
    create(name, mode) {
        const path = plainPath(name);
        if (this.isDir(path)) return EISDIR;
        const file = { bytes: new Uint8Array(0), size: 0 };
        this.files.set(path, file);
        return this.add(file, path);
    }
    // A new file, or EEXIST when there is one (or a directory) of the name.
    create_new(name, mode) {
        const path = plainPath(name);
        if (this.files.has(path) || this.isDir(path)) return EEXIST;
        return this.create(path, mode);
    }
    close(fd) {
        if (!this.open_.has(fd)) return EBADF;
        this.flock(fd, 8);
        this.open_.delete(fd);
        return 0;
    }
    unlink(name) {
        const path = plainPath(name);
        if (!this.files.has(path) && this.isDir(path)) return EISDIR;
        return this.files.delete(path) ? 0 : ENOENT;
    }
    mkdir(name, mode) {
        const path = plainPath(name);
        if (this.files.has(path) || this.isDir(path)) return EEXIST;
        const slash = path.lastIndexOf("/");
        if (slash > 0 && !this.isDir(path.slice(0, slash))) return ENOENT;
        this.dirs.add(path);
        return 0;
    }
    rmdir(name) {
        const path = plainPath(name);
        if (this.files.has(path)) return ENOTDIR;
        if (!this.isDir(path) || path === "") return ENOENT;
        if (this.entries(path).length > 0) return ENOTEMPTY;
        this.dirs.delete(path);
        return 0;
    }
    // The file or directory from is at to now; a file at to is replaced.
    rename(from, to) {
        const a = plainPath(from), b = plainPath(to);
        if (this.files.has(a)) {
            if (this.isDir(b) && !this.files.has(b)) return EISDIR;
            if (a !== b) {
                this.files.set(b, this.files.get(a));
                this.files.delete(a);
            }
            return 0;
        }
        if (!this.isDir(a) || a === "") return ENOENT;
        if (this.files.has(b)) return ENOTDIR;
        if (b === a || b.startsWith(a + "/")) return a === b ? 0 : EINVAL;
        if (this.isDir(b) && this.entries(b).length > 0) return ENOTEMPTY;
        this.dirs.delete(b);
        const move = (name) => b + name.slice(a.length);
        for (const name of [...this.files.keys()]) {
            if (name.startsWith(a + "/")) {
                this.files.set(move(name), this.files.get(name));
                this.files.delete(name);
            }
        }
        for (const name of [...this.dirs]) {
            if (name === a || name.startsWith(a + "/")) {
                this.dirs.delete(name);
                this.dirs.add(move(name));
            }
        }
        return 0;
    }
    // The next entries of the open directory fd, as getdents64 gives them.
    readdir(fd, into) {
        const f = this.open_.get(fd);
        if (!f) return EBADF;
        if (f.file) return ENOTDIR;
        if (!f.list) f.list = this.entries(f.path);
        const [n, at] = dirents(f.list, f.at, into);
        if (n === 0 && at < f.list.length) return EINVAL;
        f.at = at;
        return n;
    }
    // flock: 1 shared, 2 alone, 8 none, with 4 for "do not wait".  A page
    // cannot wait, so a lock that another descriptor holds is EAGAIN.
    flock(fd, how) {
        const f = this.open_.get(fd);
        if (!f) return EBADF;
        let lock = this.locks.get(f.path);
        if (!lock) {
            lock = { alone: 0, shared: new Set() };
            this.locks.set(f.path, lock);
        }
        if (lock.alone === fd) lock.alone = 0;
        lock.shared.delete(fd);
        if (how & 8) return 0;
        if (how & 2) {
            if (lock.alone !== 0 || lock.shared.size > 0) return EAGAIN;
            lock.alone = fd;
        } else {
            if (lock.alone !== 0) return EAGAIN;
            lock.shared.add(fd);
        }
        return 0;
    }
    read(fd, into) {
        const f = this.open_.get(fd);
        if (!f) return EBADF;
        if (!f.file) return EISDIR;
        const n = Math.max(0, Math.min(into.length, f.file.size - f.at));
        into.set(f.file.bytes.subarray(f.at, f.at + n));
        f.at += n;
        return n;
    }
    write(fd, from) {
        const f = this.open_.get(fd);
        if (!f) return EBADF;
        if (!f.file) return EISDIR;
        const end = f.at + from.length;
        if (end > f.file.bytes.length) {
            const bytes = new Uint8Array(Math.max(end, f.file.bytes.length * 2));
            bytes.set(f.file.bytes.subarray(0, f.file.size));
            f.file.bytes = bytes;
        }
        f.file.bytes.set(from, f.at);
        f.at = end;
        f.file.size = Math.max(f.file.size, end);
        return from.length;
    }
    seek(fd, offset, from) {
        const f = this.open_.get(fd);
        if (!f) return EBADF;
        if (!f.file) return EISDIR;
        const at = offset + (from === 1 ? f.at : from === 2 ? f.file.size : 0);
        if (at < 0) return EINVAL;
        f.at = at;
        return at;
    }
    // Nothing to write out: the files are in memory.
    sync(fd) { return this.open_.has(fd) ? 0 : EBADF; }
    // The file is size bytes long; bytes added are 0.
    truncate(fd, size) {
        const f = this.open_.get(fd);
        if (!f) return EBADF;
        if (!f.file) return EISDIR;
        if (size < 0) return EINVAL;
        if (size > f.file.bytes.length) {
            const bytes = new Uint8Array(size);
            bytes.set(f.file.bytes.subarray(0, f.file.size));
            f.file.bytes = bytes;
        } else if (size > f.file.size) {
            f.file.bytes.fill(0, f.file.size, size);
        }
        f.file.size = size;
        return 0;
    }
}

// The rules of the browser's time zone as a TZif file (RFC 8536, version
// 2, times of 8 bytes, no rule behind them): the program reads it as
// /etc/localtime (time_zone_minutes of lib/time.al), as it reads the file
// of the system elsewhere.  The changes are found from Date, week by week
// from 1970 to 2100 and then to the second.
let zoneFile = null;
export function zoneRules() {
    if (zoneFile) return zoneFile;
    const ahead = (s) => -new Date(s * 1000).getTimezoneOffset() * 60;
    const changes = [];
    const WEEK = 7 * 86400;
    let at = 0;
    let off = ahead(0);
    const first = off;
    for (const end = 4102444800; at < end; at += WEEK) {
        const next = ahead(at + WEEK);
        if (next === off) continue;
        let lo = at, hi = at + WEEK;
        while (hi - lo > 1) {
            const mid = Math.floor((lo + hi) / 2);
            if (ahead(mid) === off) lo = mid;
            else hi = mid;
        }
        changes.push([hi, next]);
        off = next;
    }
    const offsets = [first];
    for (const [, o] of changes) if (!offsets.includes(o)) offsets.push(o);
    const n = changes.length, types = offsets.length;
    // version 1 without data but one type (as the format wants), then
    // version 2 with the changes
    const v1 = 44 + 6 + 4;
    const all = new Uint8Array(v1 + 44 + n * 9 + types * 6 + 4 + 2);
    const v = new DataView(all.buffer);
    const header = (p, times, typeCount) => {
        all.set([84, 90, 105, 102, 50], p);         // "TZif2"
        v.setUint32(p + 32, times);
        v.setUint32(p + 36, typeCount);
        v.setUint32(p + 40, 4);
    };
    header(0, 0, 1);
    header(v1, n, types);
    let p = v1 + 44;
    for (const [t] of changes) {
        v.setBigInt64(p, BigInt(t));
        p += 8;
    }
    for (const [, o] of changes) all[p++] = offsets.indexOf(o);
    for (const o of offsets) {
        v.setInt32(p, o);
        all[p + 4] = o === first ? 0 : 1;
        p += 6;
    }
    all.set([76, 84, 0, 0], p);         // "LT": the one name of the types
    p += 4;
    all.set([10, 10], p);               // an empty rule behind them
    zoneFile = all;
    return zoneFile;
}

const ARRAYS = {
    i8: Int8Array, u8: Uint8Array, i16: Int16Array, u16: Uint16Array, bf16: Uint16Array,
    i32: Int32Array, u32: Uint32Array, i64: BigInt64Array, u64: BigUint64Array,
    f32: Float32Array, f64: Float64Array,
};

// An i64 is a number in JavaScript while a number can hold it, else a
// BigInt.
function fromI64(v) {
    const n = Number(v);
    return Number.isSafeInteger(n) ? n : v;
}

function toI64(v) {
    return typeof v === "bigint" ? v : BigInt(Math.trunc(Number(v) || 0));
}

// "NAME TYPE ... : TYPE", one line of the section "alang" of the module.
function declaration(line) {
    const [left, result] = line.split(":");
    const [kind, name, ...params] = left.trim().split(/\s+/);
    return { kind, name, params, result: result ? result.trim() : "" };
}

export class App {
    constructor(module, options) {
        this.module = module;
        this.options = options;
        this.files = options.fs || new MemoryFiles(options.files);
        this.status = null;         // the status after __os_exit
        this.exports = {};          // the export fns of the program
        this.depth = 0;
        this.encoder = new TextEncoder();
        this.decoder = new TextDecoder();
        this.out = [null, { text: "", decoder: new TextDecoder() }, { text: "", decoder: new TextDecoder() }];
        this.input = typeof options.stdin === "string" ? this.encoder.encode(options.stdin) : options.stdin;
        this.inputAt = 0;
        this.zones = new Map();
        this.nextZone = 1 << 30;
        this.declarations = WebAssembly.Module.customSections(module, "alang")
            .flatMap((s) => this.decoder.decode(s).split("\n"))
            .filter((l) => l !== "").map(declaration);
    }

    // --- the memory of the program ---

    get memory() { return this.instance.exports.memory; }

    // The n bytes at address p.  They stay valid until the memory of the
    // program grows, so copy what is to be kept.
    bytes(p, n) { return new Uint8Array(this.memory.buffer, p >>> 0, n >>> 0); }

    // n new bytes, which are zero.
    alloc(n) {
        const alloc = this.instance.exports["alang.alloc"];
        if (!alloc) throw new Error("the program declares no function with a string or a slice, so it has no alloc for JavaScript");
        const p = Number(alloc(BigInt(n)));
        if (p <= 0) throw new RangeError("the program is out of memory");
        return p;
    }
    release(p, n) { this.instance.exports["alang.release"](BigInt(p), BigInt(n)); }

    // The string at address p, and a new string of the program.
    string(p) {
        p >>>= 0;
        if (p === 0) return null;
        const all = new Uint8Array(this.memory.buffer);
        return this.decoder.decode(all.subarray(p, all.indexOf(0, p)));
    }
    newString(text) {
        if (text === null || text === undefined) return 0;
        const bytes = this.encoder.encode(String(text));
        const p = this.alloc(bytes.length + 1);
        this.bytes(p, bytes.length).set(bytes);
        return p;
    }

    // The n elements of type "f32", ... at address p, as a typed array on
    // the memory of the program; and a new slice with the elements of data.
    slice(type, p, n) { return new ARRAYS[type](this.memory.buffer, p >>> 0, n >>> 0); }
    newSlice(type, data) {
        const A = ARRAYS[type];
        if (data === null || data === undefined || data.length === 0) return [0, 0];
        if (data.buffer === this.memory.buffer && data.BYTES_PER_ELEMENT === A.BYTES_PER_ELEMENT) {
            return [data.byteOffset, data.length];
        }
        const p = this.alloc(data.length * A.BYTES_PER_ELEMENT);
        this.slice(type, p, data.length).set(A === BigInt64Array || A === BigUint64Array ? Array.from(data, toI64) : data);
        return [p, data.length];
    }

    // --- values between alang and JavaScript ---

    // The values of WebAssembly in args as the JavaScript values of types.
    fromProgram(types, args) {
        const values = [];
        let i = 0;
        for (const type of types) {
            const v = args[i++];
            if (type[0] === "[") values.push(this.slice(type.slice(1, -1), v, args[i++]));
            else if (type === "string") values.push(this.string(v));
            else if (type === "bool") values.push(v !== 0);
            else if (type === "u32") values.push(v >>> 0);
            else if (type === "i64") values.push(fromI64(v));
            else if (type === "u64") values.push(fromI64(BigInt.asUintN(64, v)));
            else values.push(v);
        }
        return values;
    }

    // One JavaScript value as values of WebAssembly (a slice is two).
    toProgram(type, v) {
        if (type[0] === "[") return this.newSlice(type.slice(1, -1), v);
        if (type === "string") return [this.newString(v)];
        if (type === "bool") return [v ? 1 : 0];
        if (type === "i64" || type === "u64") return [toI64(v)];
        if (type === "f32" || type === "f64") return [Number(v)];
        return [typeof v === "bigint" ? Number(BigInt.asIntN(32, v)) : v];
    }

    // The import for an extern fn: the function f of JavaScript.
    hostFunction({ name, params, result }, f) {
        return (...args) => {
            const v = f.apply(this, this.fromProgram(params, args));
            if (result === "") return undefined;
            const values = this.toProgram(result, v);
            return result[0] === "[" ? values : values[0];
        };
    }

    // The function of JavaScript for an export fn.  A string that it gets
    // belongs to the program from then on, like every string in alang.  A
    // slice is lent: it is a copy of the array for the time of the call,
    // and what the program writes into it is written back to a typed
    // array.
    programFunction({ name, params, result }, f) {
        return (...args) => {
            if (this.status !== null) return undefined;
            const values = [];
            const lent = [];
            params.forEach((type, i) => {
                const v = this.toProgram(type, args[i]);
                if (type[0] === "[" && v[0] !== 0 && args[i].buffer !== this.memory.buffer) {
                    lent.push({ type: type.slice(1, -1), p: v[0], n: v[1], data: args[i] });
                }
                values.push(...v);
            });
            let r = this.enter(() => f(...values));
            if (this.status !== null) return undefined;
            if (result !== "") {
                r = this.fromProgram([result], result[0] === "[" ? r : [r])[0];
                if (result[0] === "[") r = r.slice();
            }
            for (const { type, p, n, data } of lent) {
                const now = this.slice(type, p, n);
                if (ArrayBuffer.isView(data)) data.set(now);
                this.release(p, n * now.BYTES_PER_ELEMENT);
            }
            return r;
        };
    }

    // Run f, a call into the program.  Its end by __os_exit comes as an
    // exception through the functions of the program.
    enter(f) {
        this.depth++;
        try {
            return f();
        } catch (e) {
            if (!(e instanceof Exit) || this.depth > 1) throw e;
            this.status = e.status;
            return undefined;
        } finally {
            this.depth--;
            if (this.depth === 0) this.flush();
        }
    }

    // Run main of the program with the arguments args behind its name.
    // Returns its status.  The program stays in memory, so the functions
    // that it has given to JavaScript can be called later.
    run(...args) {
        const main = this.instance.exports.main;
        if (!main) throw new Error("the program has no function main");
        const all = [this.options.name || "app.wasm", ...args];
        let argv = 0;
        if (this.instance.exports["alang.alloc"]) {
            const words = all.map((a) => BigInt(this.newString(a)));
            // the arguments, 0, and an empty environment (os_env)
            argv = this.alloc((words.length + 2) * 8);
            new BigInt64Array(this.memory.buffer, argv, words.length).set(words);
        }
        const status = this.enter(() => main(all.length, argv));
        return this.status !== null ? this.status : status;
    }

    // --- what a system does elsewhere ---

    // Text goes to the option print(text, fd) as it comes, or line by line
    // to the console.
    output(fd, bytes) {
        if (this.options.write) {
            this.options.write(bytes.slice(), fd);
            return bytes.length;
        }
        const out = this.out[fd];
        // decode() needs a copy when the memory is shared
        out.text += out.decoder.decode(bytes, { stream: true });
        if (this.options.print) {
            this.options.print(out.text, fd);
            out.text = "";
        } else {
            const end = out.text.lastIndexOf("\n");
            if (end >= 0) {
                (fd === 2 ? console.error : console.log)(out.text.slice(0, end));
                out.text = out.text.slice(end + 1);
            }
        }
        return bytes.length;
    }
    flush() {
        for (const fd of [1, 2]) {
            const out = this.out[fd];
            if (out.text !== "") (fd === 2 ? console.error : console.log)(out.text);
            out.text = "";
        }
    }

    // /etc/localtime: the rules of the browser's time zone, open at fd
    // (from 1 << 30 on, apart from the files).
    zone() {
        const fd = this.nextZone++;
        this.zones.set(fd, { bytes: zoneRules(), at: 0 });
        return fd;
    }
    zoneRead(fd, into) {
        const z = this.zones.get(fd);
        const n = Math.max(0, Math.min(into.length, z.bytes.length - z.at));
        into.set(z.bytes.subarray(z.at, z.at + n));
        z.at += n;
        return n;
    }
    zoneSeek(fd, offset, from) {
        const z = this.zones.get(fd);
        const at = offset + (from === 1 ? z.at : from === 2 ? z.bytes.length : 0);
        if (at < 0) return EINVAL;
        z.at = at;
        return at;
    }

    system() {
        const files = this.files;
        return {
            os_read: (fd, p, n) => {
                if (this.zones.has(fd)) return this.zoneRead(fd, this.bytes(p, n));
                if (fd !== 0) return files.read(fd, this.bytes(p, n));
                const bytes = (this.input || new Uint8Array(0)).subarray(this.inputAt, this.inputAt + (n >>> 0));
                this.bytes(p, bytes.length).set(bytes);
                this.inputAt += bytes.length;
                return bytes.length;
            },
            os_write: (fd, p, n) => {
                if (fd === 1 || fd === 2) return this.output(fd, this.bytes(p, n));
                if (fd === 0 && this.options.link) return this.options.link(this.bytes(p, n).slice());
                return files.write(fd, this.bytes(p, n));
            },
            os_open: (path, access) => {
                const name = this.string(path);
                if (name === "/etc/localtime" && access === 0) return this.zone();
                return files.open(name, access);
            },
            os_create: (path, mode) => files.create(this.string(path), mode),
            os_close: (fd) => (this.zones.delete(fd) ? 0 : files.close(fd)),
            os_unlink: (path) => files.unlink(this.string(path)),
            os_seek: (fd, offset, from) => BigInt(this.zones.has(fd) ? this.zoneSeek(fd, Number(offset), from)
                : files.seek(fd, Number(offset), from)),
            os_exit: (status) => { throw new Exit(status & 255); },
            clock_ns: () => BigInt(Math.round(performance.now() * 1e6)),
            // the time of day: seconds since 1970 at p, nanoseconds at p + 8
            os_time: (p) => {
                const ms = performance.timeOrigin + performance.now();
                const s = Math.floor(ms / 1000);
                const view = new DataView(this.memory.buffer);
                view.setBigInt64(p >>> 0, BigInt(s), true);
                view.setBigInt64((p >>> 0) + 8, BigInt(Math.min(999999999, Math.round((ms - s * 1000) * 1e6))), true);
                return 0;
            },
            // n random bytes (at most 256) of crypto.getRandomValues, which
            // takes no view of a shared memory
            os_entropy: (p, n) => {
                const bytes = new Uint8Array(n >>> 0);
                crypto.getRandomValues(bytes);
                this.bytes(p, bytes.length).set(bytes);
                return bytes.length;
            },
            os_sync: (fd) => (files.sync ? files.sync(fd) : 0),
            os_truncate: (fd, size) => (files.truncate ? files.truncate(fd, Number(size)) : ENOSYS),
            // what the program has used: only the most memory it has held,
            // the size of the memory of the module, at p + 32
            os_create_new: (path, mode) => (files.create_new ? files.create_new(this.string(path), mode) : ENOSYS),
            os_mkdir: (path, mode) => (files.mkdir ? files.mkdir(this.string(path), mode) : ENOSYS),
            os_rmdir: (path) => (files.rmdir ? files.rmdir(this.string(path)) : ENOSYS),
            os_rename: (from, to) => (files.rename ? files.rename(this.string(from), this.string(to)) : ENOSYS),
            os_flock: (fd, how) => (files.flock ? files.flock(fd, how) : ENOSYS),
            // the entries as getdents64 of Linux writes them (dirents)
            os_readdir: (fd, p, n, place) => (files.readdir ? files.readdir(fd, this.bytes(p, n)) : ENOSYS),
            os_rusage: (p) => {
                this.bytes(p, 144).fill(0);
                new DataView(this.memory.buffer).setBigInt64((p >>> 0) + 32, BigInt(this.memory.buffer.byteLength), true);
                return 0;
            },
        };
    }

    async start() {
        const host = {};
        const missing = [];
        for (const d of this.declarations.filter((d) => d.kind === "extern")) {
            const f = this.options.host && this.options.host[d.name];
            if (typeof f === "function") host[d.name] = this.hostFunction(d, f);
            else if (this.options.stubs) host[d.name] = () => { throw new Error("this host has no function " + d.name); };
            else missing.push(d.name);
        }
        if (missing.length > 0) {
            throw new Error("the program calls functions that the option host does not have: " + missing.join(", "));
        }
        this.instance = await WebAssembly.instantiate(this.module, { alang: this.system(), host });
        for (const d of this.declarations.filter((d) => d.kind === "export")) {
            this.exports[d.name] = this.programFunction(d, this.instance.exports[d.name]);
        }
        return this;
    }
}

// Load a program: source is the address of the module, its bytes, or a
// WebAssembly.Module.  The options, all of which may be left out:
//
//   host    the functions of JavaScript for the `extern fn`s of the
//           program, by name; `this` is the App in each of them
//   print   print(text, fd) gets the output: fd 1, or 2 for errors
//   write   write(bytes, fd) gets it as it is, in place of print
//   stdin   text or bytes for the standard input
//   files   the files the program finds: { "name": text or bytes }
//   fs      another object like MemoryFiles
//   name    the first argument of main
//   stubs   true: a function that host does not have ends the program when
//           it is called, not before (a program for several hosts)
//   link    link(bytes) gets what the program writes to descriptor 0, and
//           gives how many bytes it took (for graph.js)
//
// Returns the App, whose run(...) runs main and whose exports are the
// `export fn`s.
export async function load(source, options = {}) {
    let module = source;
    if (!(source instanceof WebAssembly.Module)) {
        if (typeof source === "string" || source instanceof URL) {
            const answer = await fetch(source);
            if (!answer.ok) throw new Error("cannot load " + source + ": " + answer.status);
            source = await answer.arrayBuffer();
        }
        module = await WebAssembly.compile(source);
    }
    return await new App(module, options).start();
}
