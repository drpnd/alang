// Run a WebAssembly module made by dfvm-as --target=web from the command
// line, with the files of this machine, for the tests:
//
//   deno run -A selfhost/tests/web_run.js APP.wasm [ARGUMENT...]

import { dirents, load } from "../../web/alang.js";

const ERRORS = [["NotFound", -2], ["PermissionDenied", -13], ["IsADirectory", -21], ["AlreadyExists", -17],
    ["NotADirectory", -20]];
// the codes of the system that an error of deno carries
const CODES = { ENOENT: -2, EACCES: -13, EEXIST: -17, EXDEV: -18, ENOTDIR: -20, EISDIR: -21, ENOTEMPTY: -39 };

function attempt(f) {
    try {
        return f();
    } catch (e) {
        if (e && CODES[e.code]) return CODES[e.code];
        for (const [name, n] of ERRORS) if (Deno.errors[name] && e instanceof Deno.errors[name]) return n;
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
    create_new(name, mode) {
        return attempt(() => this.add(Deno.openSync(name, { write: true, createNew: true, mode })));
    }
    mkdir(name, mode) { return attempt(() => (Deno.mkdirSync(name, { mode }), 0)); }
    rmdir(name) {
        return attempt(() => {
            if (!Deno.statSync(name).isDirectory) return -20;
            Deno.removeSync(name);
            return 0;
        });
    }
    rename(from, to) { return attempt(() => (Deno.renameSync(from, to), 0)); }
    flock(fd, how) {
        const file = this.files.get(fd);
        if (!file) return -9;
        return attempt(() => {
            if (how & 8) {
                file.unlockSync();
                return 0;
            }
            // deno has no lock that does not wait: a second holder waits
            file.lockSync((how & 2) !== 0);
            return 0;
        });
    }
}

// A directory open to read its entries: the descriptors of RealFiles take
// it as a file with a list.
RealFiles.prototype.openFile = RealFiles.prototype.open;
RealFiles.prototype.open = function (name, access) {
    try {
        if (access === 0 && Deno.statSync(name).isDirectory) {
            const list = [...Deno.readDirSync(name)].map((e) => [e.name, e.isDirectory ? 4 : e.isSymlink ? 10 : 8])
                .sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
            return this.add({ list, at: 0, close() {} });
        }
    } catch {
        // as a file
    }
    return this.openFile(name, access);
};
RealFiles.prototype.readdir = function (fd, into) {
    const dir = this.files.get(fd);
    if (!dir) return -9;
    if (!dir.list) return -20;
    const [n, at] = dirents(dir.list, dir.at, into);
    if (n === 0 && at < dir.list.length) return -22;
    dir.at = at;
    return n;
};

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
