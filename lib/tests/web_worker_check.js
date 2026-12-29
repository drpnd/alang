// The test of a program in a worker (lib/web_worker.al, web/worker.js,
// web/worker-host.js) in Chrome, under the policy of a strict site:
//
//   Content-Security-Policy: default-src 'self'; script-src 'self' 'wasm-unsafe-eval';
//     require-trusted-types-for 'script'; trusted-types alang
//   Cross-Origin-Opener-Policy: same-origin
//   Cross-Origin-Embedder-Policy: require-corp
//
//   deno run -A lib/tests/web_worker_check.js SITE
//
// SITE has web_worker_test.html (as index.html), the two programs and the
// files of web/ (web_chrome.sh).  It checks
//   - the files, locks, connections, keys and messages of the worker
//     (web_worker_test.al, mode checks);
//   - a worker that writes, syncs and renames a file again and again,
//     whose page is killed (its process crashed) or closed at random
//     moments, until it has renamed it WEB_SPINS times (1000) and been
//     killed at least WEB_KILLS times (20): after each, the file is one of
//     the versions, whole;
//   - a rename noted but not done, as a page leaves it that is closed in
//     the middle of it: the next worker finishes it;
//   - two tabs that ask for the same lock: one gets it, and the other one
//     when the first tab is closed;
//   - a worker that waits in web_recv for WEB_WAIT_MS (3000; a minute is
//     60000) while the page's timer goes on and a field takes what is typed;
//   - a worker that dials an address that never answers (web_dial_begin,
//     request 55) hears ten messages of its page each within 100 ms,
//     gives the line up, dials again a line that stands and one that does
//     not come about;
//   - the policy asks for Trusted Types (request 53), and the workers are
//     started through the policy alang;
//   - no refusal of the policy, and a page without the two headers of
//     isolation, where nothing waits (-38);
//   - a page without a script of its own (web/start.js): files.json of
//     web/alang-web.sh names every file that the browser loads, with its
//     size and SHA-256; a page whose program is not there shows its
//     element of data-failed; web/serve.py sends the policy and the
//     headers.
//
// Without Chrome it says so and passes.

import { sleep, startChrome } from "./chrome.js";

const site = Deno.args[0];
const SPINS = Number(Deno.env.get("WEB_SPINS") || 1000);
const KILLS = Number(Deno.env.get("WEB_KILLS") || 20);
const WAIT_MS = Number(Deno.env.get("WEB_WAIT_MS") || 3000);
let fails = 0;
let count = 0;
const check = (name, ok, more = "") => {
    count++;
    if (!ok) {
        fails++;
        console.log(`FAIL web worker (Chrome): ${name} ${more}`);
    }
};

const TYPES = { html: "text/html", js: "text/javascript", wasm: "application/wasm", json: "application/json" };
const POLICY = "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; require-trusted-types-for 'script'; trusted-types alang";

// the requests of /never, which are answered only when the test ends
const hanging = new Set();

function serve(isolated) {
    return Deno.serve({ hostname: "127.0.0.1", port: 0, onListen() {} }, async (request) => {
        const url = new URL(request.url);
        if (url.pathname === "/never") {
            await new Promise((done) => hanging.add(done));
            return new Response("", { status: 503 });
        }
        if (url.pathname === "/echo" || url.pathname === "/silent") {
            const { socket, response } = Deno.upgradeWebSocket(request);
            socket.binaryType = "arraybuffer";
            if (url.pathname === "/echo") socket.onmessage = (event) => socket.send(event.data);
            return response;
        }
        let path = decodeURIComponent(url.pathname);
        if (path.endsWith("/")) path += "index.html";
        const headers = { "content-security-policy": POLICY, "cache-control": "no-store" };
        if (isolated) {
            headers["cross-origin-opener-policy"] = "same-origin";
            headers["cross-origin-embedder-policy"] = "require-corp";
        }
        if (path.split("/").includes("..")) return new Response("no", { status: 403, headers });
        try {
            const body = await Deno.readFile(site + path);
            headers["content-type"] = TYPES[path.split(".").pop()] || "application/octet-stream";
            return new Response(body, { headers });
        } catch {
            return new Response("not found", { status: 404, headers });
        }
    });
}

const chrome = await startChrome();
if (!chrome) {
    console.log("web worker (Chrome): no Chrome or Chromium here (CHROME names one): the pages were not run");
    Deno.exit(0);
}
const strict = serve(true);
const plain = serve(false);
const base = `http://127.0.0.1:${strict.addr.port}/`;
const refused = (log) => log.filter((l) => /Content.Security.Policy|Refused to/i.test(l));
const last = (tab) => tab.text("#last");
const ms = (from) => Date.now() - from;

try {
    // --- the checks of the worker ---
    let tab = await chrome.open(base + "?mode=checks");
    let said = await tab.until(() => last(tab), (t) => t.endsWith("checks passed"), 30000);
    const m = /^(\d+) of (\d+) checks passed$/.exec(said);
    check("the checks of the worker", m && m[1] === m[2] && Number(m[2]) > 50, said);
    if (!m || m[1] !== m[2]) console.log((await tab.text("#said")) + "\n" + tab.log.join("\n"));
    check("the page has shared memory", (await tab.text("#isolated")) === "yes");
    check("no refusal of the policy", refused(tab.log).length === 0, refused(tab.log).join("\n"));
    // the policy asks for Trusted Types (request 53): text does not become
    // a script, and the workers above were started through the policy alang
    const trusted = await tab.run(`(() => {
        try {
            new Worker("worker.js", { type: "module" });
            return "a worker from text";
        } catch (e) {
            return e.name;
        }
    })()`);
    check("under Trusted Types, workers through the policy alang", trusted.startsWith("TypeError"), trusted);
    // every file that the page and its workers loaded is in files.json,
    // with its size and hash
    const list = JSON.parse(await Deno.readTextFile(`${site}/files.json`)).files;
    const listed = new Map(list.map((f) => [f.path, f]));
    const loaded = new Set(tab.requests.filter((u) => u.startsWith(base)).map((u) => new URL(u).pathname.slice(1) || "index.html"));
    // the browser asks for favicon.ico by itself, for a page that names no
    // icon; an app with one has it in its list
    const missing = [...loaded].filter((p) => !listed.has(p) && p !== "favicon.ico");
    check("files.json names every file that the browser loads", missing.length === 0 && loaded.size >= 9,
        `missing ${missing.join(" ")}; loaded ${[...loaded].join(" ")}`);
    let wrong = [];
    for (const f of list) {
        const data = await Deno.readFile(`${site}/${f.path}`);
        const hash = [...new Uint8Array(await crypto.subtle.digest("SHA-256", data))].map((b) => b.toString(16).padStart(2, "0")).join("");
        if (data.length !== f.size || hash !== f.sha256) wrong.push(f.path);
    }
    check("the sizes and hashes of files.json", wrong.length === 0 && list.length >= 9, wrong.join(" "));
    await tab.close();

    // a program that is not there: the page shows its element of failure
    tab = await chrome.open(base + "failed.html");
    const shown = await tab.until(() => tab.run(`document.querySelector("#failed")?.hidden === false`), (v) => v === true);
    check("start.js shows data-failed when the program cannot start", shown === true);
    await tab.close();

    // --- killed while it writes ---
    let spins = 0, kills = 0, lastVersion = 0;
    const seen = [];
    while ((spins < SPINS || kills < KILLS) && kills < KILLS * 5) {
        tab = await chrome.open(base + "?mode=spin");
        said = await tab.until(() => last(tab), (t) => t.startsWith("spin") || t.startsWith("FAIL"), 15000);
        // a random moment, 50 ms to 600 ms after the first rename
        await sleep(50 + Math.floor(Math.random() * 550));
        said = await last(tab);
        const before = Number((/^spin (\d+)$/.exec(said) || [0, 0])[1]);
        if (kills % 2 === 0) await tab.crash();
        else await tab.close();
        kills++;
        spins += before;
        tab = await chrome.open(base + "?mode=verify");
        said = await tab.until(() => last(tab), (t) => t !== "", 15000);
        seen.push(said);
        const v = /^whole (\d+)$/.exec(said);
        if (!v || Number(v[1]) < before) {
            check(`whole after ${kills} kills`, false, `${said} (the page had said spin ${before})`);
            console.log(tab.log.join("\n"));
            break;
        }
        lastVersion = Number(v[1]);
        await tab.close();
    }
    check(`the file whole after ${kills} kills and ${spins} renames`, spins >= SPINS && kills >= KILLS,
        `${seen.slice(-3).join(", ")}`);
    console.log(`web worker (Chrome): ${kills} kills (half crashed, half closed), ${spins} renames, the last version ${lastVersion}`);

    // --- a rename left in the middle ---
    tab = await chrome.open(base + "?mode=journal");
    said = await tab.until(() => last(tab), (t) => t !== "");
    await tab.crash();
    tab = await chrome.open(base + "?mode=journaled");
    said = await tab.until(() => last(tab), (t) => t !== "");
    check("a rename left in the middle is finished", said === "new (none) 1", said);
    await tab.close();

    // --- two tabs, one lock ---
    const a = await chrome.open(base + "?mode=lock");
    said = await a.until(() => last(a), (t) => t !== "");
    check("the first tab gets the lock", said === "got", said);
    const b = await chrome.open(base + "?mode=lock");
    said = await b.until(() => last(b), (t) => t !== "");
    check("the second tab does not", said === "busy", `${said} ${b.log.join("\n")}`);
    await sleep(300);
    said = await last(b);
    check("not while the first holds it", said === "busy", said);
    await a.close();
    said = await b.until(() => last(b), (t) => t === "got later");
    check("the second tab gets it when the first is closed", said === "got later", said);
    await b.close();

    // --- the page goes on while the worker waits ---
    tab = await chrome.open(`${base}?mode=wait&ms=${WAIT_MS}`);
    await tab.until(() => tab.text("#ticks"), (t) => Number(t) > 2, 30000);
    const t0 = Date.now();
    const ticks0 = Number(await tab.text("#ticks"));
    const focused = await tab.until(() => tab.run(`(() => { const f = document.querySelector("#field");
        if (f) f.focus(); return document.activeElement === f && f !== null; })()`), (v) => v === true);
    check("the field of the page", focused === true, `${await tab.text("#state")} ${tab.log.join("\n")}`);
    for (const word of ["while ", "the ", "worker ", "waits"]) {
        await tab.on("Input.insertText", { text: word });
        await sleep(Math.min(500, WAIT_MS / 8));
    }
    said = await tab.until(() => last(tab), (t) => t.startsWith("waited"), WAIT_MS + 10000);
    const ticks1 = Number(await tab.text("#ticks"));
    const took = ms(t0);
    const w = /^waited (\d+) r=(-?\d+)$/.exec(said);
    check("the worker waits as long as it was told", w && Number(w[1]) >= WAIT_MS - 50 && Number(w[1]) < WAIT_MS + 2000
        && w[2] === "-11", said);
    // a tick every 50 ms: at least half of them came while the worker waited
    check("the page's timer goes on", ticks1 - ticks0 >= took / 100, `${ticks1 - ticks0} ticks in ${took} ms`);
    const typed = await tab.run(`document.querySelector("#field")?.value ?? ""`);
    check("typing goes on", typed === "while the worker waits", typed);
    await tab.close();

    // --- a worker that hears its page while it dials (request 55) ---
    tab = await chrome.open(base + "?mode=dialing");
    said = await tab.until(() => last(tab), (t) => t.startsWith("dialing"), 30000);
    check("web_dial_begin: a line at once, which is dialed", /^dialing \d+ 0$/.test(said) && Number(said.split(" ")[1]) >= 2,
        said);
    let slowest = 0;
    for (let i = 1; i <= 10; i++) {
        await tab.run(`document.querySelector("#ping").click()`);
        const took = await tab.until(() => tab.text("#took"), (t) => t.startsWith(i + " "), 5000);
        slowest = Math.max(slowest, took.startsWith(i + " ") ? Number(took.split(" ")[1]) : 1e9);
        await sleep(100);
    }
    check("the page is heard within 100 ms while a line is dialed", slowest <= 100, `the slowest of ten: ${slowest} ms`);
    await tab.run(`document.querySelector("#stop").click()`);
    said = await tab.until(() => last(tab), (t) => t.startsWith("dialed"), 20000);
    const [, still, gone, up, echo, down, told, after, end] = said.split(" ");
    check("dialed yet when it was given up", still === "0", said);
    check("given up: no such line", gone === "-9", said);
    check("dialed again: it stands and carries", up === "1" && echo === "1", said);
    check("a line that does not come about", down === "-1", said);
    check("web_wait says nothing of a line while it is dialed", told === "0", said);
    check("and no more once web_dialed said it", after === "0" && end === "0", said);
    await tab.close();

    // --- a page without isolation ---
    tab = await chrome.open(`http://127.0.0.1:${plain.addr.port}/?mode=plain`);
    said = await tab.until(() => last(tab), (t) => t !== "");
    check("without the headers: no shared memory", (await tab.text("#isolated")) === "no");
    check("without the headers nothing waits", said === "plain -38 -38 -38", said);
    await tab.close();
} catch (e) {
    check("the test ran", false, e.stack || String(e));
}

// web/serve.py: the policy and the two headers
const py = new Deno.Command("python3", { args: [new URL("../../web/serve.py", import.meta.url).pathname, site, "0"],
    stdout: "piped", stderr: "null" }).spawn();
try {
    const reader = py.stdout.pipeThrough(new TextDecoderStream()).getReader();
    let line = "";
    while (!line.includes("\n")) {
        const { value, done } = await reader.read();
        if (done) break;
        line += value;
    }
    const address = /http:\/\/[^ \n]+\//.exec(line)[0];
    const answer = await fetch(address);
    await answer.arrayBuffer();
    const wasm = await fetch(address + "web_worker_page.wasm");
    await wasm.arrayBuffer();
    check("serve.py: the policy and the headers of isolation", answer.status === 200
        && answer.headers.get("content-security-policy") === POLICY
        && answer.headers.get("cross-origin-opener-policy") === "same-origin"
        && answer.headers.get("cross-origin-embedder-policy") === "require-corp"
        && wasm.headers.get("content-type") === "application/wasm", line);
    reader.cancel();
} catch (e) {
    check("serve.py", false, e.message);
}
try { py.kill("SIGTERM"); } catch { /* gone */ }
await py.status;

await chrome.stop();
for (const done of hanging) done();
await strict.shutdown();
await plain.shutdown();
console.log(`web worker (Chrome): ${count - fails} of ${count} checks passed`);
Deno.exit(fails === 0 ? 0 : 1);
