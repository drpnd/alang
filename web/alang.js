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

const EBADF = -9, EINVAL = -22, ENOENT = -2, ENOSYS = -38;

// Files in memory, for a page, which has no others.  Another object with
// the same functions can take its place (the option fs).  Each function
// returns what the system call of that name returns: a negative error
// number when it fails.
export class MemoryFiles {
    constructor(files = {}) {
        this.files = new Map();
        this.open_ = new Map();
        this.next = 3;
        for (const [name, data] of Object.entries(files)) this.set(name, data);
    }
    // The contents of a file: text or bytes to set, bytes to get.
    set(name, data) {
        const bytes = typeof data === "string" ? new TextEncoder().encode(data) : new Uint8Array(data);
        this.files.set(name, { bytes, size: bytes.length });
    }
    get(name) {
        const file = this.files.get(name);
        return file && file.bytes.slice(0, file.size);
    }
    text(name) {
        const bytes = this.get(name);
        return bytes && new TextDecoder().decode(bytes);
    }
    names() { return [...this.files.keys()]; }

    add(file) {
        const fd = this.next++;
        this.open_.set(fd, { file, at: 0 });
        return fd;
    }
    open(name, access) {
        const file = this.files.get(name);
        return file ? this.add(file) : ENOENT;
    }
    create(name, mode) {
        const file = { bytes: new Uint8Array(0), size: 0 };
        this.files.set(name, file);
        return this.add(file);
    }
    close(fd) { return this.open_.delete(fd) ? 0 : EBADF; }
    unlink(name) { return this.files.delete(name) ? 0 : ENOENT; }
    read(fd, into) {
        const f = this.open_.get(fd);
        if (!f) return EBADF;
        const n = Math.max(0, Math.min(into.length, f.file.size - f.at));
        into.set(f.file.bytes.subarray(f.at, f.at + n));
        f.at += n;
        return n;
    }
    write(fd, from) {
        const f = this.open_.get(fd);
        if (!f) return EBADF;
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
            argv = this.alloc((words.length + 1) * 8);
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

    system() {
        const files = this.files;
        return {
            os_read: (fd, p, n) => {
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
            os_open: (path, access) => files.open(this.string(path), access),
            os_create: (path, mode) => files.create(this.string(path), mode),
            os_close: (fd) => files.close(fd),
            os_unlink: (path) => files.unlink(this.string(path)),
            os_seek: (fd, offset, from) => BigInt(files.seek(fd, Number(offset), from)),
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
