// Graphs over daemons and pages, with web/graph.js in this process:
//
//   deno run -A graph_test.js FOLDER GRAPH.dfasm GROUP_WEB.dfasm URL TOKEN URL TOKEN SPAWNS.dfasm
//
// FOLDER has the files of web/ with parser.wasm and dfvm-as.wasm, the next
// two are the DFVM assembly of graph.al and of lib/tests/group_test.al with
// group_web.al; the two daemons run.  SPAWNS.dfasm is that of
// dfvm/daemon/tests/spawns.al.

const [folder, graph, group, url, token, url2, token2, spawning] = Deno.args;
const web = "file://" + await Deno.realPath(folder);
const { Tools, connect } = await import(web + "/dfvm.js");
const { runGraph, joinGraph } = await import(web + "/graph.js");

let passed = 0;
const failed = [];
function check(name, ok, info) {
    if (ok) passed++;
    else {
        failed.push(name);
        console.log("FAIL", name, JSON.stringify(info)?.slice(0, 600));
    }
}

const tools = new Tools();
const daemon = await connect(url, token);
const program = await daemon.load(await Deno.readTextFile(graph));
const there = { url: url2, token: token2 };
const want = (n) => {
    let s = 0;
    for (let i = 0; i < n; i++) s += i * i;
    return n + "\n" + s + "\n";
};
async function go(args, options, what = program) {
    const run = runGraph(what, args, { seconds: 20, ...options });
    const r = await run.result;
    r.parts = {};
    for (const [host, p] of Object.entries(run.parts)) {
        const ends = await Promise.all([p].flat().map((p) => p.result.catch((e) => ({ error: e.message }))));
        r.parts[host] = Array.isArray(p) ? ends : ends[0];
    }
    return r;
}
const page = { tools }, worker = { tools, worker: true };

const wrong = async (name, args, options, text, more = () => true, what = program) => {
    const t = performance.now();
    const r = await go(args, options, what);
    check(name, r.status === null && r.detail?.includes(text) && performance.now() - t < 5000 && more(r), r);
};

// before this page has the module of the program
await wrong("no tools", [100], { join: { far: {} } }, "tools", (r) => r.host === "far" && r.reason === "failed");
await wrong("no worker", [100], { join: { far: { worker: true } } }, "tools", (r) => r.host === "far");

// the same result everywhere
for (const [name, options] of Object.entries({
    daemon: {},
    daemons: { hosts: { far: there, left: there } },
    page: { join: { far: page } },
    worker: { join: { far: worker } },
    sink: { join: { sink: page } },
    source: { join: { here: page }, hosts: { left: there } },
    mixed: { hosts: { left: there }, join: { far: worker, right: page, sink: page } },
    pages: { join: { here: page, left: worker, right: page, far: worker, sink: page } },
})) {
    for (const args of [[100], [0], [1, 1], [1000, 1, 2, 1, 3], [300, 64, 4, 2, 0, 0, 500]]) {
        const r = await go(args, options);
        check(`run ${name} ${args}`, r.status === 0 && r.reason === "exit" && r.out === want(args[0]) && r.err === ""
            && Object.values(r.parts).every((p) => p.sent > 0 && p.received > 0), r);
    }
}
{
    const seen = [], events = [];
    const r = await go([100], { join: { here: { tools, print: (t, fd) => seen.push([t, fd]) } },
        print: (t, fd, host) => seen.push([t, fd, host]), hosts: { far: there }, event: (m) => events.push(m) });
    check("print", r.out === undefined && JSON.stringify(seen.slice().sort()) ===
        JSON.stringify([["100\n", 1], ["100\n", 1, "here"], ["328350\n", 1], ["328350\n", 1, "here"]]), [r, seen]);
    check("events", events[0].join.here.length === 32 && events.some((m) => m.started) && events.at(-1).ms === r.ms, events);
    check("edges", r.edges.map((e) => [e.name, e.values]).join() === "work,100,done,100,sums,100", r.edges);
}
{
    let part;
    const r = await go([200], { hosts: { far: "join" }, key: (host, key) => {
        part = joinGraph(url + "/", key, { tools });
    } });
    const p = await part.result;
    check("key", r.out === want(200) && p.host === "far" && Object.keys(r.parts).length === 0, [r, p]);
}

// failures
const slow = [100, 1, 1, 1, 0];
await wrong("page exits", [...slow, 1], { join: { far: page } }, "ended with status 3", (r) => r.host === "far" && r.parts.far.error);
await wrong("worker exits", [...slow, 1], { join: { far: worker } }, "ended with status 3", (r) => r.host === "far" && r.parts.far.error);
await wrong("page gives up", [...slow, 4], { join: { far: page } }, "status 1", (r) => r.err.includes("not wanted"));
await wrong("worker hangs", [...slow, 3], { join: { far: worker }, seconds: 1 }, "time", (r) => r.reason === "time" && r.parts.far.error);
await wrong("daemon breaks", [...slow, 2], { hosts: { far: there }, join: { left: page, sink: worker } }, "signal",
    (r) => r.host === "far" && r.parts.left.error.includes("far") && r.parts.sink.error.includes("far"));
await wrong("time", [...slow, 3], { hosts: { far: there }, join: { sink: page }, seconds: 1 }, "time", (r) => r.reason === "time");
await wrong("no page", [100], { hosts: { far: "join" }, seconds: 1 }, "time", (r) => r.reason === "time");
{
    const run = runGraph(program, [...slow, 3], { hosts: { far: there }, join: { sink: page }, event: (m) => { if (m.started) run.stop(); } });
    const r = await run.result;
    check("stop", r.status === null && r.reason === "stopped", r);
    const early = runGraph(program, [...slow, 3], { hosts: { far: there } });
    early.stop();
    check("stop early", (await early.result).reason === "stopped");
    const left = runGraph(program, [...slow, 3], { hosts: { far: there }, join: { sink: page }, event: (m) => { if (m.started) left.parts.sink.stop(); } });
    const l = await left.result;
    check("page leaves", l.reason === "failed" && l.host === "sink", l);
    const much = await runGraph(program, [10, 4, 1, 1, 0, 6], { hosts: { far: there }, output: 1000 }).result;
    check("output", much.reason === "output" || much.status === 0, much);
}
for (const [name, at, key, text] of [["wrong key", url, "0".repeat(32), "no"], ["short key", url, "x", ""], ["no daemon", "http://127.0.0.1:1", "0".repeat(32), ""]]) {
    const e = await joinGraph(at, key, { tools }).result.then(() => null, (e) => e);
    check(name, e instanceof Error && e.message.includes(text), e?.message);
}
for (const [name, options, text] of [["unknown host", { hosts: { lefd: "here" } }, "lefd"], ["unknown place", { hosts: { left: "nowhere" } }, "left"]]) {
    const e = await runGraph(program, [], options).result.then(() => null, (e) => e);
    check(name, e instanceof Error && e.message.includes(text), e?.message);
}
// groups of hosts: pages among them
{
    const moving = await daemon.load(await Deno.readTextFile(group));
    const right = (n) => {
        let s = 0;
        for (let i = 0; i < n; i++) s += i % 4;
        return n + "\n" + s + "\n0\n0\n";
    };
    for (const [name, options] of Object.entries({
        "here": {},
        "a page": { join: { workers: page } },
        "two pages": { join: { workers: [page, worker], more: worker } },
        "all kinds": { hosts: { workers: ["here", there, "join", "join"], more: [there, "join"] }, join: { workers: [page, worker], more: page } },
    })) {
        for (const args of [[100], [0], [300, 2, 2, 1, 5]]) {
            const r = await go(args, options, moving);
            // with no values the graph may end before a page of a group
            // has joined it, which then finds no graph for its key
            const late = (p) => args[0] === 0 && (p.error || "").includes("no graph waits for a page with this key");
            check(`group ${name} ${args}`, r.status === 0 && r.out === right(args[0]) && Object.values(r.parts).flat().every((p) => p.sent > 0 || p.away || late(p)), r);
        }
    }
    // its connection is gone: it comes back and goes on
    const lose = async (kind, args, options) => {
        const events = [], lost = [];
        let drop = null;
        const run = runGraph(moving, args, { seconds: 30, event: (m) => {
            events.push(m);
            if (m.ready && m.host === "workers[0]") setTimeout(() => drop(), 300);
        }, ...options(() => lost.push(1)) });
        drop = () => { if (lost.length < 2) kind(run); };
        const r = await run.result;
        return { ...r, lost: lost.length, gone: events.filter((m) => m.lost), back: events.filter((m) => m.ready && m.host === "workers[0]").length };
    };
    const close = (run) => [run.parts.workers].flat()[0].socket.close(3001);
    for (const [name, options] of Object.entries({
        "with others": (lost) => ({ hosts: { workers: ["join", "here"] }, join: { workers: { ...page, lost } } }),
        "alone": (lost) => ({ join: { workers: { ...page, lost } } }),
    })) {
        const r = await lose(close, [1000, 4, 2, 5], options);
        check("a page comes back " + name, r.status === 0 && r.out === right(1000) && r.lost === 2 && r.back === 3
            && r.gone.length === 2 && r.gone[0].lost === "the page went away", r);
    }
    // it leaves for good
    const run = runGraph(moving, [400, 4, 2, 5], { seconds: 20, hosts: { workers: ["join", "here"] }, join: { workers: worker },
        event: (m) => { if (m.ready && m.host === "workers[0]") setTimeout(() => run.parts.workers[0].stop(), 200); } });
    const r = await run.result;
    check("a page leaves a group", r.status === 0 && r.out === right(400), r);
    await wrong("a page of a group fails", [100, 4, 2, 1, 0, 1, 20], { join: { workers: page } }, "ended with status 3", (r) => r.host === "workers[0]", moving);
    await wrong("a page of a group gives up", [100, 4, 2, 1, 0, 4, 20], { hosts: { workers: ["join", "here"], more: there }, join: { workers: worker } }, "", (r) => r.err.includes("not wanted"), moving);
}
// spawn on a group of hosts with pages among them: a page starts copies
// of a graph for its values, and sends their results when they have ended
{
    const spawns = await daemon.load(await Deno.readTextFile(spawning));
    const T = 10n ** 15n;
    const right = (n) => {
        let square = 0n, evens = 0n, odds = 0n, inner = 0n, fan = 0n;
        for (let v = 0n; v < n; v++) {
            for (let x = 0n; x <= v % 5n; x++) square += x * v;
            if (v % 2n === 0n) evens += v; else odds += v * v + v;
            for (let x = 0n; x <= v % 3n; x++) inner += x + 1n;
            for (let x = 0n; x < v % 4n; x++) fan += x + 1n;
        }
        return [T + square, 2n * T + square, 3n * T + evens, 4n * T + odds, 5n * T + inner, 6n * T + fan].map(String).sort().join("\n") + "\n";
    };
    const sorted = (out) => out.split("\n").filter((l) => l).sort().join("\n") + "\n";
    for (const [name, options] of Object.entries({
        "a page": { join: { workers: page } },
        "pages and daemons": { hosts: { workers: ["join", "here", there, "join"], left: there }, join: { workers: [page, worker] } },
    })) {
        for (const args of [[100], [1000, 4, 2], [300, 64, 0]]) {
            const r = await go(args, options, spawns);
            check(`spawn ${name} ${args}`, r.status === 0 && sorted(r.out) === right(BigInt(args[0])), r);
        }
    }
}
// a daemon that has lost the program gets it again
await daemon.ask("DELETE", "/v1/programs/" + program.id).then((a) => a.body?.cancel());
check("program sent again", (await go([50], { join: { far: page } })).out === want(50));

const runs = await (await daemon.ask("GET", "/v1/runs")).json();
check("nothing left", runs.runs.length === 0, runs);
console.log(`graph.js: ${passed} checks passed, ${failed.length} failed`);
Deno.exit(failed.length ? 1 : 0);
