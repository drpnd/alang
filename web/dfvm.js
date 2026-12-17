// dfvm.js: load and run DFVM programs at run time, in this page or on
// another machine
//
//   import { Tools, local, connect } from "./dfvm.js";
//
//   const tools = new Tools();                  // compiler and assembler
//   const text = await tools.compile(source);   // alang to DFVM assembly
//
//   const host = local(tools);                  // here, as WebAssembly
//   const host = await connect(url, token);     // or on a dfvmd daemon,
//                                               // as its machine code
//   const program = await host.load(text);
//   const run = program.run(["an", "argument"], { print: (text, fd) => ... });
//   const { status, reason } = await run.result;
//
// A program is DFVM assembly, the text that the alang compiler writes.
// Both hosts translate it once, when it is loaded, and then run it as
// often as you like, every run apart from all others: here in a web
// worker, on the daemon in a process.  dfvm/daemon/DAEMON.md describes the
// daemon and what this file does.

import { load } from "./alang.js";

// The compiler or the assembler refused a program; `messages` is what it
// said, with the lines.
export class ProgramError extends Error {
    constructor(messages) {
        super(messages);
        this.name = "ProgramError";
        this.messages = messages;
    }
}

const encoder = new TextEncoder();

// One run of a program.  The options of run(args, options), all of which
// may be left out:
//
//   stdin      text or bytes for the standard input
//   print      print(text, fd) gets the output as it comes: fd 1, or 2 for
//              errors
//   write      write(bytes, fd) gets it as bytes, in place of print
//   seconds    how long the program may run
//   maxOutput  how many bytes it may write (64 MiB)
//   files      the files it finds, { "name": text or bytes } (only here)
//
// `result` is a promise of
//
//   status     what the program returned, 0 to 255, or null when it did
//              not end by itself
//   reason     "exit", "crash", "time", "output" or "stopped"
//   detail     more about a crash
//   ms         how long it ran
//   out, err   its output as text, when neither print nor write took it
export class Run {
    constructor(options) {
        this.options = options;
        this.collected = options.print || options.write ? null : ["", ""];
        this.decoders = [new TextDecoder(), new TextDecoder()];
        this.room = options.maxOutput ?? 64 * 1024 * 1024;
        this.begin = performance.now();
        this.why = null;            // the reason, once this side stops it
        this.ended = false;
        this.result = new Promise((resolve, reject) => {
            this.resolve = resolve;
            this.reject = reject;
        });
    }

    // Stop the program; result says "stopped".
    stop() { this.halt("stopped"); }
    halt(why) {
        if (this.ended || this.why !== null) return;
        this.why = why;
        this.kill();
    }

    // Output of the program: bytes, or text that is whole.
    put(fd, data) {
        if (this.ended || this.why === "output") return;
        this.room -= data.length;
        if (this.room < 0) return this.halt("output");
        if (this.options.write) {
            this.options.write(typeof data === "string" ? encoder.encode(data) : data, fd);
        } else if (typeof data === "string") {
            this.text(fd, this.decoders[fd - 1].decode() + data);
        } else {
            this.text(fd, this.decoders[fd - 1].decode(data, { stream: true }));
        }
    }
    text(fd, text) {
        if (text === "") return;
        if (this.collected) this.collected[fd - 1] += text;
        else this.options.print(text, fd);
    }

    end(result) {
        if (this.ended) return;
        // half a character at the end of the output
        if (!this.options.write) for (const fd of [1, 2]) this.text(fd, this.decoders[fd - 1].decode());
        this.ended = true;
        clearTimeout(this.timer);
        if (this.why !== null) result = { status: null, reason: this.why, ms: result.ms };
        result.ms ??= Math.round(performance.now() - this.begin);
        if (this.collected) [result.out, result.err] = this.collected;
        this.resolve(result);
    }
    fail(error) {
        if (this.ended) return;
        this.ended = true;
        clearTimeout(this.timer);
        this.reject(error);
    }
}

// --- here: WebAssembly in a web worker ---

// What to start the workers with: a page that has all its scripts in one
// file sets another function.  And for graph.js: a daemon that runs a graph
// with a standby says something every few seconds, and after so many without
// a word it is taken for lost.
export const settings = {
    worker: () => new Worker(new URL("./dfvm-worker.js", import.meta.url), { type: "module" }),
    silent: 20,
};

class WorkerRun extends Run {
    constructor(module, args, options) {
        super(options);
        this.worker = settings.worker();
        this.worker.onmessage = ({ data }) => {
            if (data.bytes) this.put(data.fd, data.bytes);
            else {
                this.files = data.files;
                this.worker.terminate();
                this.end(data.result);
            }
        };
        this.worker.onerror = (e) => {
            e.preventDefault?.();
            this.worker.terminate();
            this.fail(new Error("the web worker does not start: " + (e.message || "dfvm-worker.js")));
        };
        this.worker.postMessage({
            module, args: args.map(String), name: options.name || "program",
            stdin: options.stdin, files: options.files, want: options.want,
        });
        if (options.seconds) this.timer = setTimeout(() => this.halt("time"), options.seconds * 1000);
    }
    kill() {
        this.worker.onmessage = null;
        this.worker.terminate();
        this.end({});
    }
}

// The alang compiler and the DFVM assembler, as WebAssembly modules:
// parser.wasm and dfvm-as.wasm in the folder `base` (the folder of this
// file), or the option modules, { "parser.wasm": bytes, ... }.  They are
// loaded when they are needed first.
export class Tools {
    constructor({ base = new URL("./", import.meta.url), modules = {} } = {}) {
        this.base = base;
        this.modules = modules;
        this.ready = {};
    }
    module(name) {
        return this.ready[name] ??= (async () => {
            let bytes = this.modules[name];
            if (!bytes) {
                const answer = await fetch(new URL(name, this.base));
                if (!answer.ok) throw new Error("cannot load " + answer.url + ": " + answer.status);
                bytes = await answer.arrayBuffer();
            }
            return WebAssembly.compile(bytes);
        })().catch((e) => {
            delete this.ready[name];
            throw e;
        });
    }

    // Run a tool that makes the file out from files.
    async make(tool, args, files, out) {
        const run = new WorkerRun(await this.module(tool), args, { files, want: out, name: tool });
        const { status, reason, detail, err } = await run.result;
        if (reason !== "exit") throw new Error(tool + " did not finish: " + (detail || reason));
        if (status !== 0 || !run.files[out]) throw new ProgramError(err.trim() || tool + " ended with status " + status);
        return run.files[out];
    }

    // The DFVM assembly of the alang program source.  The options:
    //
    //   files    the files it imports: { "lib/json.al": text }
    //   imports  an async function from the name of a file that is not
    //            among them to its text
    async compile(source, { files = {}, imports } = {}) {
        const all = { ...files, "program.al": source };
        const todo = [source, ...Object.values(files)];
        while (imports && todo.length > 0) {
            for (const [, name] of String(todo.pop()).matchAll(/^\s*import\s+"([^"]+)"/gm)) {
                if (name in all) continue;
                all[name] = await imports(name);
                todo.push(all[name]);
            }
        }
        const bytes = await this.make("parser.wasm", ["program.al", "program.dfasm"], all, "program.dfasm");
        return new TextDecoder().decode(bytes);
    }

    // The WebAssembly module (bytes) of a program in DFVM assembly.
    assemble(text) {
        return this.make("dfvm-as.wasm", ["program", "program.wasm", "--exec", "--target=web"], { program: text }, "program.wasm");
    }
}

class LocalProgram {
    constructor(module) { this.module = module; }
    run(args = [], options = {}) { return new WorkerRun(this.module, args, options); }

    // Start the program in this page instead of a worker, for one that
    // calls functions of the page or is called by it: an App of alang.js,
    // and options as for load() there.
    app(options = {}) { return load(this.module, options); }
}

// This page as a host.
export function local(tools = new Tools()) {
    return {
        info: { name: "page", system: "web", processor: "wasm32" },
        load: async (text) => new LocalProgram(await WebAssembly.compile(await tools.assemble(text))),
    };
}

// --- there: the daemon dfvmd ---

class DaemonRun extends Run {
    constructor(program, args, options) {
        super(options);
        this.daemon = program.daemon;
        this.abort = new AbortController();
        this.follow(program, args, options).catch((e) => {
            if (this.why !== null) this.end({});
            else this.fail(e);
        });
    }
    async follow(program, args, options) {
        const query = new URLSearchParams(args.map((a) => ["arg", String(a)]));
        if (options.seconds) query.append("seconds", String(Math.ceil(options.seconds)));
        const start = () => this.daemon.ask("POST", "/v1/programs/" + program.id + "/run?" + query, options.stdin ?? "", this.abort.signal);
        let answer = await start();
        if (answer.status === 404) {
            // the daemon has lost it, or has another assembler now
            await program.send();
            answer = await start();
        }
        if (!answer.ok) await this.daemon.refused(answer);
        const reader = answer.body.pipeThrough(new TextDecoderStream()).getReader();
        let rest = "";
        for (;;) {
            const { value, done } = await reader.read();
            if (done) throw new Error("the daemon ended the connection before the program ended");
            const lines = (rest + value).split("\n");
            rest = lines.pop();
            for (const line of lines) if (this.message(JSON.parse(line))) return;
        }
    }

    // One line of the answer; true for the last.
    message(m) {
        for (const [name, fd] of [["out", 1], ["err", 2]]) {
            if (name in m) this.put(fd, m[name]);
            if (name + "64" in m) this.put(fd, Uint8Array.from(atob(m[name + "64"]), (c) => c.charCodeAt(0)));
        }
        if ("run" in m) {
            this.number = m.run;
            if (this.why !== null) this.kill();
        }
        if ("status" in m) this.end({ status: m.status, reason: "exit", ms: m.ms });
        if ("signal" in m) {
            this.end({ status: null, reason: m.reason || "crash", detail: "signal " + m.signal, ms: m.ms });
        }
        return "status" in m || "signal" in m;
    }

    // Its output until now still comes, then the end.  A browser has few
    // connections to one server, and other runs may hold them all, so
    // after two seconds this run just leaves: that stops the program, too.
    kill() {
        if (this.number === undefined) return;
        this.timer = setTimeout(() => this.abort.abort(), 2000);
        this.daemon.ask("DELETE", "/v1/runs/" + this.number).then((a) => a.body?.cancel(), () => this.abort.abort());
    }
}

class DaemonProgram {
    constructor(daemon, text) {
        this.daemon = daemon;
        this.text = text;
    }
    async send() {
        const answer = await this.daemon.ask("POST", "/v1/programs", this.text);
        if (!answer.ok) await this.daemon.refused(answer);
        this.id = (await answer.json()).id;
        return this;
    }
    run(args = [], options = {}) { return new DaemonRun(this, args, options); }
}

class Daemon {
    constructor(url, token) {
        this.url = url.replace(/\/+$/, "").replace(/\/v1$/, "");
        this.token = token;
    }
    ask(method, path, body, signal) {
        return fetch(this.url + path, {
            method, body, signal, cache: "no-store", credentials: "omit",
            headers: { Authorization: "Bearer " + this.token },
        });
    }
    async refused(answer) {
        let m = {};
        try { m = await answer.json(); } catch { /* not from a daemon */ }
        if (m.messages) throw new ProgramError(m.messages.trim());
        throw new Error(m.error || "the daemon answered with status " + answer.status);
    }
    load(text) { return new DaemonProgram(this, text).send(); }
}

// The daemon dfvmd at url, such as "http://127.0.0.1:3386", as a host.
export async function connect(url, token) {
    const daemon = new Daemon(url, token.trim());
    const answer = await daemon.ask("GET", "/v1");
    if (answer.status === 401) throw new Error("the daemon does not accept this token");
    if (!answer.ok) await daemon.refused(answer);
    daemon.info = await answer.json();
    if (daemon.info.name !== "dfvmd") throw new Error("there is no dfvmd at " + url);
    return daemon;
}
