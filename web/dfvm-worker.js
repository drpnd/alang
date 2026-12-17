// dfvm-worker.js: one run of a program of dfvm.js, in a web worker
//
// The worker gets one message: the module, the arguments, the input and
// the files.  It answers with messages { fd, bytes } for the output and
// with { result, files } at the end, and is not used again.  With the
// member graph the message is a part of a graph (graph.js).

import { load, MemoryFiles } from "./alang.js";

// A worker that computes sends nothing later on its own, so output goes
// out at once; only a program that writes very often gets its output
// collected into larger messages.
const FEW = 200, WINDOW = 30, LARGE = 65536;
let pending = [], size = 0, sent = 0, since = 0;

function flush() {
    for (let i = 0; i < pending.length;) {
        const fd = pending[i].fd;
        let end = i, n = 0;
        while (end < pending.length && pending[end].fd === fd) n += pending[end++].bytes.length;
        const bytes = new Uint8Array(n);
        for (n = 0; i < end; i++) {
            bytes.set(pending[i].bytes, n);
            n += pending[i].bytes.length;
        }
        postMessage({ fd, bytes }, [bytes.buffer]);
    }
    pending = [];
    size = 0;
}

function write(bytes, fd) {
    const now = performance.now();
    if (now - since > WINDOW) {
        since = now;
        sent = 0;
    }
    pending.push({ fd, bytes });
    size += bytes.length;
    if (++sent <= FEW || size >= LARGE) flush();
}

onmessage = async ({ data }) => {
    if (data.places) return;        // for the part of a graph
    if (data.graph) {
        return import("./graph.js").then((m) => m.workerPart(data.graph),
            (e) => postMessage({ error: e.message, sent: 0, received: 0 }));
    }
    const files = new MemoryFiles(data.files);
    const result = { status: null, reason: "crash" };
    let begin = performance.now();
    try {
        const app = await load(data.module, { write, stdin: data.stdin, fs: files, name: data.name });
        begin = performance.now();
        result.status = app.run(...data.args) & 255;
        result.reason = "exit";
    } catch (e) {
        result.detail = e.message || String(e);
    }
    result.ms = Math.round(performance.now() - begin);
    flush();
    const want = {};
    if (data.want && files.get(data.want)) want[data.want] = files.get(data.want);
    postMessage({ result, files: want });
};
