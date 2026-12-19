// Graphs with a standby, with web/graph.js in this process as the client
// and as some of the hosts, while the daemons are killed:
//
//   deno run -A standby_test.js FOLDER KEEP_WEB.dfasm GROUP_WEB.dfasm DFVMD DFVM_AS PORT
//
// FOLDER has the files of web/ with parser.wasm and dfvm-as.wasm, the next
// two are the DFVM assembly of keep.al and of lib/tests/group_test.al with
// group_web.al.  This script starts the daemons, on PORT to PORT + 2.  The
// environment variable CHANCE is how long the random part takes (20).

const [folder, keep, group, dfvmd, dfvmAs, port] = Deno.args;
const web = "file://" + await Deno.realPath(folder);
const { Tools, connect, settings } = await import(web + "/dfvm.js");
const { runGraph, joinGraph } = await import(web + "/graph.js");
settings.silent = 6;

let passed = 0;
const failed = [];
function check(name, ok, info) {
    if (ok) passed++;
    else {
        failed.push(name);
        // of long texts the end
        const short = (k, v) => typeof v === "string" && v.length > 150 ? "..." + v.slice(-80) : v;
        console.log("FAIL", name, JSON.stringify(info, short)?.slice(0, 2500));
    }
}
const pause = (ms) => new Promise((f) => setTimeout(f, ms));
const within = async (seconds, f) => {
    for (let i = 0; i < seconds * 20; i++) {
        if (await f()) return true;
        await pause(50);
    }
    return false;
};

const work = await Deno.makeTempDir();
class Daemon {
    constructor(name, port) {
        this.url = "http://127.0.0.1:" + port;
        this.port = port;
        this.dir = work + "/" + name;
    }
    async start() {
        this.p = new Deno.Command(dfvmd, { args: ["--dir", this.dir, "--port", String(this.port), "--dfvm-as", dfvmAs, "--silence", "3", "--wait", "15", "--runs", "64"],
            stdin: "null", stdout: "null", stderr: "null" }).spawn();
        await within(10, () => fetch(this.url + "/v1").then((a) => a.body.cancel().then(() => true), () => false));
        this.token = (await Deno.readTextFile(this.dir + "/token")).trim();
        this.place = { url: this.url, token: this.token };
        this.host = await connect(this.url, this.token);
    }
    async kill() {
        this.p.kill("SIGKILL");
        await this.p.status;
    }
    async again() {
        await this.kill();
        await this.start();
    }
    async runs() { return (await (await this.host.ask("GET", "/v1/runs")).json()).runs; }
}
const all = ["a", "b", "c"].map((name, i) => new Daemon(name, Number(port) + i));
const [a, b, c] = all;
for (const d of all) await d.start();

const tools = new Tools(), page = { tools }, worker = { tools, worker: true };
const texts = { keep: await Deno.readTextFile(keep), group: await Deno.readTextFile(group) };

// What keep.al and group_test.al print.
function want(n, most) {
    let s = "", sum = 0;
    for (let i = 0; i < (most || n) && i < n; i++) s += i * 3 + "\n";
    for (let i = 0; i < n; i++) sum += i * i;
    return s + n + "\n" + sum + "\n0\n";
}
function near(n) {
    let s = "";
    for (let i = 0; i < n; i += 8) s += -1 - i + "\n";
    return s;
}
function moved(n) {
    let s = 0;
    for (let i = 0; i < n; i++) s += i % 4;
    return n + "\n" + s + "\n0\n0\n";
}

// Run one; do is called with the run and each line of the answer.
async function go(args, options, act = () => {}, text = texts.keep, at = a) {
    const program = await at.host.load(text);
    const out = {}, lines = [];
    const run = runGraph(program, args, { seconds: 60, standby: [a, b, c].map((d) => d.place), ...options,
        print: (t, fd, host) => out[host] = (out[host] ?? "") + t,
        event: (m) => { lines.push(m); act(run, m, lines); } });
    const r = await run.result.catch((e) => ({ error: e.message }));
    r.parts = [];
    for (const p of Object.values(run.parts).flat()) r.parts.push(await p.result.catch((e) => ({ error: e.message })));
    // near may be in the same process as here
    const all = Object.entries(out).sort().flatMap(([, t]) => t.split("\n").slice(0, -1));
    r.here = all.filter((l) => l[0] !== "-").map((l) => l + "\n").join("");
    r.near = all.filter((l) => l[0] === "-").map((l) => l + "\n").join("");
    r.lines = lines.slice(1).filter((m) => !("out" in m));
    r.url = run.url;
    return r;
}
const right = (r, n, most) => r.status === 0 && r.here === want(n, most) && r.near === near(n);

// nothing is lost
for (const [name, join] of Object.entries({
    "nothing": {}, "near": { near: page }, "all": { here: page, near: worker, far: page, workers: [page, worker] }, "far and here": { far: worker, here: worker },
})) {
    for (const args of [[100], [0], [300, 1, 0, 2, 0, 0, 3, 7]]) {
        const r = await go(args, { join });
        check(`with a standby: ${name} ${args}`, right(r, args[0], args[7]) && r.parts.every((p) => p.sent > 0 || p.away), r);
    }
}

// the first daemon is killed when the standby follows
const onStandby = (act) => {
    let n = 0;
    return (run, m) => { if (m.standby) act(run, m, ++n); };
};
for (const [name, options] of Object.entries({
    "only the client here": { hosts: { near: b.place, far: c.place, workers: [c.place, "here"] } },
    "near": { join: { near: page }, hosts: { far: c.place, workers: [c.place, "here"] } },
    "near in a worker": { join: { near: worker }, hosts: { workers: [c.place, "here"] } },
    "a group": { join: { workers: [page, worker] }, hosts: { near: c.place } },
    "all": { join: { here: worker, near: worker, far: page, workers: [worker, page, worker] } },
})) {
    for (const ms of [0, 400]) {
        let ready = 0, lost = 0;
        const count = (o) => ({ ...o, ready: () => ready++, lost: () => lost++ });
        const join = options.join && Object.fromEntries(Object.entries(options.join).map(([k, v]) => [k, Array.isArray(v) ? v.map(count) : count(v)]));
        const r = await go([400, 4, 2, 1], { ...options, join }, onStandby((run, m, n) => { if (n === 1) setTimeout(() => a.kill(), ms); }));
        check(`the first daemon is killed: ${name}`, right(r, 400) && r.url === b.url && r.lines.filter((m) => m.takeover).length === 1, r);
        // a page outside groups goes on, it does not start again
        if (name === "near") check("the page keeps its state", ready === 1 && lost === 1 && !r.lines.some((m) => m.lost && m.host === "near" && !m.away), [ready, lost, r]);
        await a.start();
    }
}

// one daemon after the other, all nodes but here on this page
{
    let kills = 0;
    const r = await go([8000, 8, 1, 0], { join: { near: worker, far: worker, workers: [worker, worker] } }, onStandby((run) => {
        if (kills >= 4) return;
        kills++;
        const d = all.find((d) => d.url === run.url);
        setTimeout(() => d.again(), 300);
    }));
    check("four daemons one after the other", right(r, 8000) && r.lines.filter((m) => m.takeover).length === 4, r);
}

// the connection of a page is lost
{
    let part, drops = 0;
    const r = await go([600, 4, 2], { join: { near: page } }, (run, m) => {
        part = run.parts.near;
        if (m.out && drops < 5 && part.socket?.readyState === 1 && Math.random() < 0.3) {
            drops++;
            part.socket.close(4002);
        }
    });
    check("a page comes back", right(r, 600) && drops === 5 && r.url === a.url, [drops, r]);
    const left = await go([600, 4, 2], { join: { near: page } }, onStandby((run) => setTimeout(() => run.parts.near.stop(), 200)));
    check("a page leaves", left.status === null && left.detail === "the page went away" && left.host === "near", left);
}

// a daemon that does not answer
{
    const r = await go([3000, 4, 3], { join: { near: worker }, hosts: { workers: [b.place, c.place] } }, onStandby((run, m, n) => { if (n === 1) a.p.kill("SIGSTOP"); }));
    check("a silent daemon", right(r, 3000) && r.url === b.url, r);
    a.p.kill("SIGCONT");
    check("it stops", await within(10, async () => !(await a.runs()).length), await a.runs());
}

// the same before the page has its first answer: the first question of the
// part waits until the daemon is silent (on a busy machine it may come that
// late), and the part finds the graph on the standby
{
    const plain = globalThis.fetch, about = a.url + "/v1/graphs/";
    let go_on;
    const silent = new Promise((f) => go_on = f);
    globalThis.fetch = async (url, options) => {
        const s = String(url);
        if (s.startsWith(about) && !s.slice(about.length).includes("/") && !options?.method) await silent;
        return plain(url, options);
    };
    const r = await go([3000, 4, 3], { join: { near: worker }, hosts: { workers: [b.place, c.place] } }, onStandby((run, m, n) => {
        if (n === 1) {
            a.p.kill("SIGSTOP");
            go_on();
        }
    }));
    globalThis.fetch = plain;
    check("a silent daemon before the first answer", right(r, 3000) && r.url === b.url, r);
    a.p.kill("SIGCONT");
    check("it stops too", await within(10, async () => !(await a.runs()).length), await a.runs());
}

// the page stops the graph, wherever it runs
{
    const stopped = async (name, act) => {
        const t = performance.now();
        const r = await go([100000, 4, 2], { join: { near: page } }, act);
        check(name, r.status === null && r.reason === "stopped" && performance.now() - t < 8000, r);
    };
    await stopped("stop", onStandby((run) => setTimeout(() => run.stop(), 200)));
    await stopped("stop on the standby", (run, m) => {
        if (m.standby && run.url === a.url) a.kill();
        if (m.takeover) setTimeout(() => run.stop(), 200);
    });
    await a.start();
    await stopped("stop while the daemon is lost", onStandby((run) => {
        a.kill();
        b.kill();
        setTimeout(() => run.stop(), 1000);
    }));
    await a.start();
    await b.start();
}

// another page has the key
{
    let part;
    const r = await go([400, 4, 2], { hosts: { near: "join" }, key: (host, key) => part = joinGraph(a.url, key, worker) },
        onStandby((run, m, n) => { if (n === 1) setTimeout(() => a.kill(), 300); }));
    const p = await part.result;
    check("another page", right(r, 400) && p.host === "near" && p.received > 0, [r, p]);
    await a.start();
}

// groups with two ways through them
for (const join of [{ workers: [worker, page] }, { workers: worker, more: [page, worker] }]) {
    const r = await go([600, 2, 2, 2], { join }, onStandby((run, m, n) => { if (n === 1) setTimeout(() => a.kill(), 200); }), texts.group);
    check("two groups", r.status === 0 && r.here === moved(600), r);
    await a.start();
}

// by chance
{
    const end = performance.now() + Number(Deno.env.get("CHANCE") ?? 20) * 1000;
    const any = (list) => list[Math.floor(Math.random() * list.length)];
    let done = 0, takeovers = 0, drops = 0;
    for (const d of all) await d.host.load(texts.keep);
    while (performance.now() < end && failed.length < 5) {
        const n = any([300, 800, 2000]), most = any([0, 0, 1, 40]);
        const args = [n, any([1, 3, 20, 100]), any([0, 1, 2]), any([0, 2, 300]), 0, 0, any([1, 2]), most];
        const at = any(all), hosts = {}, join = {};
        for (const name of ["here", "near", "far"]) {
            if (Math.random() < 0.5) join[name] = any([page, worker, worker]);
            else hosts[name] = any(["here", ...all.map((d) => d.place)]);
        }
        hosts.workers = [any(all).place, "join", "here", "join"].slice(0, any([1, 2, 4]));
        join.workers = [worker, page].slice(0, hosts.workers.filter((h) => h === "join").length);
        let over = false, known = null, kills = 0;
        const did = [];
        const harm = async (run) => {
            while (!over) {
                await pause(Math.random() * 700);
                if (over) break;
                if (Math.random() < 0.4) {
                    const p = any(Object.values(run.parts).flat());
                    if (p?.socket?.readyState === 1) {
                        did.push("drop " + p.host);
                        p.socket.close(4002);
                        drops++;
                    }
                } else if (run.standby && run.standby === known && kills++ < 8) {
                    const d = all.find((d) => d.url === run.url);
                    did.push("kill " + d.url);
                    known = null;
                    await d.kill();
                    await pause(Math.random() * 1500);
                    await d.start();
                }
            }
        };
        let harming;
        const r = await go(args, { hosts, join, standby: all.filter((d) => d !== at).concat(at).map((d) => d.place) }, (run, m) => {
            if ("run" in m && !m.takeover) harming = harm(run);
            if ("standby" in m) known = m.standby;
            if (m.takeover) known = null;
        }, texts.keep, at);
        over = true;
        await harming;
        if (right(r, n, most)) done++;
        else check("by chance", false, [at.url, args, hosts, Object.keys(join), did, r.here?.slice(-100), r.near?.slice(-100), { ...r, here: 0, near: 0, lines: r.lines.slice(-15) }]);
        takeovers += r.lines.filter((m) => m.takeover).length;
    }
    console.log(`by chance: ${done} graphs were done, ${takeovers} times the standby took over, ${drops} times a page lost its connection`);
    check("by chance: graphs were done", done > 0 && takeovers > 0);
}
for (const d of all) check("nothing left", await within(20, async () => !(await d.runs()).length), await d.runs());
for (const d of all) await d.kill();
await Deno.remove(work, { recursive: true });
console.log(`graph.js with a standby: ${passed} checks passed, ${failed.length} failed`);
Deno.exit(failed.length ? 1 : 0);
