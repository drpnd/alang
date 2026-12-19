// Run a WebAssembly module made by dfvm-as --target=web from the command
// line, with the files of this machine, for the tests:
//
//   deno run -A selfhost/tests/web_run.js APP.wasm [ARGUMENT...]

import { load } from "../../web/alang.js";

const ERRORS = [["NotFound", -2], ["PermissionDenied", -13], ["IsADirectory", -21]];

function attempt(f) {
    try {
        return f();
    } catch (e) {
        for (const [name, n] of ERRORS) if (e instanceof Deno.errors[name]) return n;
        return -5;
    }
}

class RealFiles {
    constructor() {
        this.files = new Map();
        this.next = 3;
    }
    add(file) {
        this.files.set(this.next, file);
        return this.next++;
    }
    open(name, access) {
        return attempt(() => this.add(Deno.openSync(name, { read: access !== 1, write: access !== 0 })));
    }
    create(name, mode) {
        return attempt(() => this.add(Deno.openSync(name, { write: true, create: true, truncate: true, mode })));
    }
    close(fd) {
        const file = this.files.get(fd);
        if (!file) return -9;
        file.close();
        this.files.delete(fd);
        return 0;
    }
    unlink(name) { return attempt(() => (Deno.removeSync(name), 0)); }
    read(fd, into) {
        const file = this.files.get(fd);
        return file ? attempt(() => (into.length === 0 ? 0 : file.readSync(into) ?? 0)) : -9;
    }
    write(fd, from) {
        const file = this.files.get(fd);
        if (!file) return -9;
        return attempt(() => {
            let n = 0;
            while (n < from.length) n += file.writeSync(from.subarray(n));
            return n;
        });
    }
    seek(fd, offset, from) {
        const file = this.files.get(fd);
        return file ? attempt(() => file.seekSync(offset, from)) : -9;
    }
    sync(fd) {
        const file = this.files.get(fd);
        return file ? attempt(() => (file.syncSync(), 0)) : -9;
    }
    truncate(fd, size) {
        const file = this.files.get(fd);
        return file ? attempt(() => (file.truncateSync(size), 0)) : -9;
    }
}

const encoder = new TextEncoder();
function print(text, fd) {
    const out = fd === 2 ? Deno.stderr : Deno.stdout;
    const bytes = encoder.encode(text);
    let n = 0;
    while (n < bytes.length) n += out.writeSync(bytes.subarray(n));
}

const [path, ...args] = Deno.args;
const options = { print, fs: new RealFiles(), name: path };
if (!Deno.stdin.isTerminal()) {
    options.stdin = new Uint8Array(await new Response(Deno.stdin.readable).arrayBuffer());
}
let status;
try {
    const app = await load(Deno.readFileSync(path), options);
    status = app.run(...args);
} catch (e) {
    console.error("web_run: " + (e.stack || e));
    status = 134;
}
Deno.exit(status & 255);
