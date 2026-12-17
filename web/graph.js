// graph.js: one dataflow graph over daemons and pages
//
//   import { Tools, connect } from "./dfvm.js";
//   import { runGraph, joinGraph } from "./graph.js";
//
//   const daemon = await connect(url, token);
//   const program = await daemon.load(await tools.compile(source));
//   const run = runGraph(program, ["480"], {
//       hosts: { left: "here", right: { url, token }, page: "join" },
//       join: { page: { tools, host: functionsOfThisPage } },
//       print: (text, fd, host) => ...,
//   });
//   const { status, detail, host } = await run.result;
//
// A program with a graph of coroutines (lib/graph.al) says with @NAME on
// which host a node runs.  The option hosts says what the names are: a
// process of the daemon that gets the program ("here", also for names that
// are left out), another daemon (its name in the file hosts of the first
// one, or { url, token }, as the first one reaches it), or a page
// ("join").  A group of hosts, @NAME[], has a list of such places, and any
// of them may go away and come back while the graph runs.
// dfvm/daemon/DAEMON.md, "Graphs", has the rules.
//
// The option join has the pages that this page is itself: for a host name
// the options of joinGraph (or a list of them, for several places of a
// group).  For any other host that is "join", the page that is to take part
// needs the key, which comes with the option key(host, key), and calls
//
//   const part = joinGraph(url, key, { tools });
//   await part.result;

import { load } from "./alang.js";
import { Run, settings } from "./dfvm.js";

// How long, in seconds, a page tries to get back into a graph.
const AGAIN = 600;

const encoder = new TextEncoder(), decoder = new TextDecoder();

// A frame with a payload (lib/graph.al): kind is a letter.
function frame(kind, count, payload) {
    const bytes = new Uint8Array(16 + payload.length);
    const head = new DataView(bytes.buffer);
    head.setUint32(0, payload.length, true);
    bytes[4] = kind.charCodeAt(0);
    head.setUint32(8, count, true);
    bytes.set(payload, 16);
    return bytes;
}

// The WebAssembly modules of programs, by their ids.
const modules = new Map();

function assemble(about, options, daemon, key) {
    let module = modules.get(about.program);
    if (!module) {
        module = (async () => {
            if (!options.tools) throw new Error("joinGraph needs the option tools, with the assembler");
            const answer = await fetch(daemon + "/v1/graphs/" + key + "/program", { cache: "no-store", credentials: "omit" });
            if (!answer.ok) throw new Error("the daemon does not give the program: " + answer.status);
            return WebAssembly.compile(await options.tools.assemble(await answer.text()));
        })();
        modules.set(about.program, module);
        module.catch(() => modules.delete(about.program));
    }
    return module;
}

// The part of a graph that this page or worker runs.
class Part {
    constructor(daemon, key, options) {
        this.options = options;
        this.sent = 0;
        this.received = 0;
        this.why = null;
        this.joined = false;    // it was connected
        this.result = new Promise((resolve, reject) => {
            this.resolve = resolve;
            this.reject = reject;
        });
        this.daemon = daemon.replace(/\/+$/, "").replace(/\/v1$/, "");
        this.key = key;
        this.begin(options.about).catch((e) => this.fail(e));
    }

    // What the daemon says about this part: an error when it has none.
    async about() {
        const answer = await fetch(this.daemon + "/v1/graphs/" + this.key, { cache: "no-store", credentials: "omit" });
        const about = await answer.json().catch(() => ({}));
        if (answer.ok) return about;
        throw Object.assign(new Error(about.error || "the daemon answered with status " + answer.status), { status: answer.status });
    }

    async begin(about) {
        const { daemon, key } = this;
        about ??= await this.about();
        this.host = about.host;
        const module = this.options.module || await assemble(about, this.options, daemon, key);
        if (this.over) return;
        if (this.options.worker) return this.inWorker(about, module);
        this.app = await load(module, {
            host: this.options.host || {}, stubs: true, files: this.options.files, name: "part:" + about.host,
            link: (bytes) => this.send(bytes),
            write: (bytes, fd) => {
                this.options.print?.(decoder.decode(bytes), fd);
                this.send(frame(fd === 2 ? "X" : "O", 0, bytes));
            },
        });
        this.options.ready?.(this.app);
        const socket = this.socket = new WebSocket(daemon.replace(/^http/, "ws") + "/v1/graphs/" + key);
        socket.binaryType = "arraybuffer";
        socket.onopen = () => {
            this.join();
            this.step(() => this.app.run(...about.args));
        };
        socket.onmessage = ({ data }) => {
            this.received += data.byteLength;
            this.step(() => this.app.exports.graph_page_in(new Uint8Array(data)));
        };
        socket.onclose = ({ code, reason }) => {
            if (code === 1000) return this.finish();
            const error = new Error(reason || "the connection to the daemon is gone");
            // 4000: the graph is over.  The place of a host of a group
            // waits for it.
            if (code !== 4000 && about.group && this.why === null && !this.over) this.again(error);
            else this.fail(error);
        };
    }

    join() {
        this.joined = true;
        this.options.joined?.();
    }

    // The connection is gone, but the graph may go on: come back, with a new
    // start of the program.
    async again(error) {
        this.options.lost?.(error);
        const end = performance.now() + AGAIN * 1000;
        for (let wait = 500; performance.now() < end; wait = Math.min(wait * 2, 30000)) {
            await new Promise((f) => setTimeout(f, wait));
            if (this.over) return;
            let about = null;
            try {
                about = await this.about();
            } catch (e) {
                // 409: the daemon does not know yet that this page is gone
                if (e.status === 404) return this.finish(true);
            }
            if (about) return this.begin(about).catch((e) => this.fail(e));
        }
        this.fail(error);
    }

    // Run f, a call into the program; say when that ends the program.
    step(f) {
        if (this.why !== null) return;
        let why = null;
        try {
            f();
            if (this.app.status) why = "ended with status " + this.app.status + " before the graph was done";
        } catch (e) {
            why = e.message || String(e);
        }
        if (why !== null) {
            this.why = why;
            this.send(frame("Q", this.app.status || 1, encoder.encode(why)));
        }
    }

    send(bytes) {
        this.sent += bytes.length;
        if (this.socket?.readyState === 1) this.socket.send(bytes);
        return bytes.length;
    }

    // The same in a web worker of its own, for nodes that compute.
    inWorker(about, module) {
        const { daemon, key } = this;
        const { tools, host, ready, print, lost, worker, ...options } = this.options;
        this.worker = settings.worker();
        this.worker.onmessage = ({ data }) => {
            if ("text" in data) return print?.(data.text, data.fd);
            if ("lost" in data) return lost?.(new Error(data.lost));
            if (data.joined) return this.join();
            this.sent = data.sent;
            this.received = data.received;
            this.host = data.host;
            if (data.error) this.fail(new Error(data.error));
            else this.finish(data.away);
        };
        this.worker.onerror = (e) => {
            e.preventDefault?.();
            this.fail(new Error("the web worker does not start: " + (e.message || "dfvm-worker.js")));
        };
        this.worker.postMessage({ graph: { daemon, key, options: { ...options, module, about } } });
    }

    finish(away = false) {
        if (this.over) return;
        this.over = true;
        this.worker?.terminate();
        this.resolve({ host: this.host, sent: this.sent, received: this.received, away });
    }
    fail(error) {
        if (this.over) return;
        this.over = true;
        this.worker?.terminate();
        this.socket?.close();
        this.reject(error);
    }

    // Leave: that ends the whole graph, or, when this is a host of a group,
    // leaves the work to the others.
    stop() {
        this.left = true;
        this.fail(new Error("stopped"));
    }
}

// Take part in a graph of the daemon at the address url with the key that
// the daemon gave for it.  The options, all but one of which may be left
// out:
//
//   tools    the Tools of dfvm.js, which translate the program
//   host     the functions of JavaScript for the `extern fn`s of the
//            program, by name, as for load() of alang.js
//   ready    ready(app) gets the App before the nodes run, to call the
//            `export fn`s of the program later
//   worker   true: run in a web worker, so that the page goes on while the
//            nodes compute; they cannot call functions of the page then
//   print    print(text, fd) gets the output of this part; the client that
//            started the graph gets it in any case
//   files    the files that the program finds
//   lost     lost(error): the connection is gone, and this part, a host of
//            a group, will come back when it can; until then others do its
//            work.  ready comes again then.
//
// `result` of what it gives is a promise: { host, sent, received, away }
// with the bytes over the connection when the graph has ended well, an error
// otherwise.  away is true for a host of a group that was not connected when
// the graph ended or had no more work for it: how it ended is not known
// then.  stop() leaves the graph, and that ends it for all, if this is not a
// host of a group.
export function joinGraph(url, key, options = {}) {
    return new Part(url, key, options);
}

// For dfvm-worker.js.
export function workerPart({ daemon, key, options }) {
    const part = new Part(daemon, key, { ...options,
        print: (text, fd) => postMessage({ text, fd }), joined: () => postMessage({ joined: true }),
        lost: (e) => postMessage({ lost: e.message }) });
    const end = (error, away) => postMessage({ error, away, host: part.host, sent: part.sent, received: part.received });
    part.result.then(({ away }) => end(null, away), (e) => end(e.message || String(e)));
}

// One run of a graph.  `result` is a promise of
//
//   status     0, or null when the graph failed
//   reason     "exit", "failed", "time", "stopped" or "output"
//   detail     why it failed, and host: the hosts of the part that did
//   ms         how long it ran
//   edges      for every edge between hosts { edge, name, values, bytes }
//   out, err   the output of all hosts as text, when print did not take it
class GraphRun extends Run {
    constructor(program, args, options) {
        super(options);
        this.daemon = program.daemon;
        this.abort = new AbortController();
        this.parts = {};        // by the names of their hosts; of a group: a list
        this.follow(program, args, options).catch((e) => {
            this.leave();
            if (this.why !== null) this.end({});
            else this.fail(e);
        });
    }

    async follow(program, args, options) {
        const body = { hosts: options.hosts || {}, args: args.map(String) };
        if (options.seconds) body.seconds = Math.ceil(options.seconds);
        for (const [name, mine] of Object.entries(options.join || {})) {
            body.hosts = { [name]: Array.isArray(mine) ? mine.map(() => "join") : "join", ...body.hosts };
        }
        const start = () => this.daemon.ask("POST", "/v1/programs/" + program.id + "/graph", JSON.stringify(body), this.abort.signal);
        let answer = await start();
        if (answer.status === 404) {
            await program.send();
            answer = await start();
        }
        if (!answer.ok) await this.daemon.refused(answer);
        const reader = answer.body.pipeThrough(new TextDecoderStream()).getReader();
        let rest = "";
        for (;;) {
            const { value, done } = await reader.read();
            if (done) throw new Error("the daemon ended the connection before the graph ended");
            const lines = (rest + value).split("\n");
            rest = lines.pop();
            for (const line of lines) if (this.message(JSON.parse(line))) return;
        }
    }

    message(m) {
        this.options.event?.(m);
        if ("run" in m) {
            this.number = m.run;
            this.graph = m.graph;
            if (this.why !== null) this.kill();
            for (const [host, keys] of Object.entries(m.join || {})) {
                const mine = [this.options.join?.[host] ?? []].flat();
                const parts = [keys].flat().map((key, i) => {
                    if (mine[i]) return this.take(host, key, mine[i], Array.isArray(keys));
                    this.options.key?.(host, key);
                }).filter((part) => part);
                if (parts.length) this.parts[host] = Array.isArray(keys) ? parts : parts[0];
            }
        }
        for (const [name, fd] of [["out", 1], ["err", 2]]) {
            if (name in m) this.put(fd, m[name], m.host);
            if (name + "64" in m) {
                this.put(fd, decoder.decode(Uint8Array.from(atob(m[name + "64"]), (c) => c.charCodeAt(0))), m.host);
            }
        }
        if (!("ms" in m)) return false;
        this.leave();
        this.end("error" in m
            ? { status: null, reason: m.reason || "failed", detail: m.error, host: m.host, ms: m.ms, edges: m.edges }
            : { status: 0, reason: "exit", ms: m.ms, edges: m.edges });
        return true;
    }

    // This page is the host, or one of a group.
    take(host, key, options, group) {
        const part = joinGraph(this.daemon.url, key, options);
        // the daemon says why the graph ended; but a part that never began
        // is not known there
        part.result.catch((e) => {
            if (this.why !== null || this.ended) return;
            this.trouble ??= { detail: e.message || String(e), host };
            if (!part.joined && !(group && part.left)) this.halt("failed");
        });
        return part;
    }

    put(fd, text, host) {
        if (this.ended || this.why === "output") return;
        this.room -= text.length;
        if (this.room < 0) return this.halt("output");
        if (this.collected) this.collected[fd - 1] += text;
        else if (this.options.write) this.options.write(encoder.encode(text), fd, host);
        else this.options.print(text, fd, host);
    }

    // The graph is over: the parts on this page hear it from the daemon,
    // but not one that has not come that far.
    leave() {
        const all = Object.values(this.parts).flat();
        for (const part of all) if (!part.socket && !part.worker) part.stop();
        setTimeout(() => { for (const part of all) part.stop(); }, 1000);
    }

    end(result) {
        if (this.why === "failed") {
            this.why = null;
            // the daemon may know better
            if (!result.reason || result.reason === "stopped") {
                result = { status: null, reason: "failed", ...this.trouble, ms: result.ms, edges: result.edges };
            }
        }
        super.end(result);
    }

    kill() {
        if (this.number === undefined) return;
        this.timer = setTimeout(() => this.abort.abort(), 2000);
        this.daemon.ask("DELETE", "/v1/runs/" + this.number).then((a) => a.body?.cancel(), () => this.abort.abort());
    }
}

// Run the graph of program, which a daemon of dfvm.js has loaded.  The
// options, all of which may be left out, are those of the programs of
// dfvm.js and
//
//   hosts    where the hosts are: { NAME: "here", "join", the name of a
//            daemon or { url, token }, or a list of these for a group }
//   join     the hosts that are this page: { NAME: options of joinGraph, or
//            a list of them for a group }; they take the first places that
//            are "join"
//   key      key(host, key) gets the keys for other pages
//   print    print(text, fd, host) gets the output of all hosts
//   event    event(message) gets every line of the answer of the daemon:
//            { host, lost: why, moved: how many values go to other hosts }
//            and { host, ready: 1 } when it is back
export function runGraph(program, args = [], options = {}) {
    return new GraphRun(program, args, options);
}
