// Graphs over daemons and pages, with web/graph.js in this process:
//
//   deno run -A graph_test.js FOLDER GRAPH.dfasm URL TOKEN URL TOKEN
//
// FOLDER has the files of web/ with parser.wasm and dfvm-as.wasm,
// GRAPH.dfasm is the DFVM assembly of graph.al; the two daemons run.

const [folder, graph, url, token, url2, token2] = Deno.args;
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
async function go(args, options) {
    const run = runGraph(program, args, { seconds: 20, ...options });
    const r = await run.result;
    r.parts = {};
    for (const [host, p] of Object.entries(run.parts)) {
        r.parts[host] = await p.result.catch((e) => ({ error: e.message }));
    }
    return r;
}
const page = { tools }, worker = { tools, worker: true };

const wrong = async (name, args, options, text, more = () => true) => {
    const t = performance.now();
    const r = await go(args, options);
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
// a daemon that has lost the program gets it again
await daemon.ask("DELETE", "/v1/programs/" + program.id).then((a) => a.body?.cancel());
check("program sent again", (await go([50], { join: { far: page } })).out === want(50));

const runs = await (await daemon.ask("GET", "/v1/runs")).json();
check("nothing left", runs.runs.length === 0, runs);
console.log(`graph.js: ${passed} checks passed, ${failed.length} failed`);
Deno.exit(failed.length ? 1 : 0);
