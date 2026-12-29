// chrome.js: Chrome or Chromium headless, driven through its DevTools
// protocol from deno, for the tests of pages (web_worker_check.js and
// others).
//
//   import { startChrome } from "./chrome.js";
//   const chrome = await startChrome();          // null: no Chrome here
//   const tab = await chrome.open("http://127.0.0.1:8000/");
//   await tab.until(() => tab.text("#end"), (t) => t !== "running");
//   await tab.close();
//   await chrome.stop();
//
// Chrome is CHROME, or Google Chrome of macOS, or google-chrome, chromium
// or chromium-browser on the PATH.  Each start has a profile of its own in
// a temp folder, which stop() removes, with the temp folder that Chrome
// makes at every start (MAC_CHROMIUM_TMPDIR on macOS, TMPDIR elsewhere).

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function findChrome() {
    const names = [Deno.env.get("CHROME"), "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        "google-chrome", "chromium", "chromium-browser"];
    for (const name of names) {
        if (!name) continue;
        try {
            const p = await new Deno.Command(name, { args: ["--version"], stdout: "null", stderr: "null" }).output();
            if (p.success) return name;
        } catch {
            // not there
        }
    }
    return null;
}

// Chrome started, or null when there is none.  args: more switches.
export async function startChrome(args = []) {
    const chrome = await findChrome();
    if (!chrome) return null;
    const profile = await Deno.makeTempDir();
    const scratch = `${profile}/tmp`;
    await Deno.mkdir(scratch);
    // the sandbox of Chrome needs namespaces that a Linux of CI may not give
    const sandbox = Deno.build.os === "linux" ? ["--no-sandbox"] : [];
    const process = new Deno.Command(chrome, {
        args: ["--headless=new", "--remote-debugging-port=0", `--user-data-dir=${profile}`, "--no-first-run",
            "--no-default-browser-check", "--disable-gpu", ...sandbox, ...args, "about:blank"],
        env: { TMPDIR: scratch, MAC_CHROMIUM_TMPDIR: scratch },
        stdout: "null", stderr: "null",
    }).spawn();

    let devtools = null;
    for (let i = 0; i < 200 && !devtools; i++) {
        try {
            devtools = (await Deno.readTextFile(`${profile}/DevToolsActivePort`)).split("\n")[0];
        } catch {
            await sleep(50);
        }
    }
    const stop = async () => {
        try { process.kill("SIGTERM"); } catch { /* gone */ }
        await process.status;
        await Deno.remove(profile, { recursive: true }).catch(() => {});
    };
    if (!devtools) {
        await stop();
        throw new Error("Chrome did not start");
    }
    const version = await (await fetch(`http://127.0.0.1:${devtools}/json/version`)).json();
    const ws = new WebSocket(version.webSocketDebuggerUrl);
    await new Promise((r) => (ws.onopen = r));
    let next = 1;
    const waiting = new Map();
    const listeners = new Set();
    ws.onmessage = (m) => {
        const msg = JSON.parse(m.data);
        if (msg.id && waiting.has(msg.id)) {
            const { resolve, reject } = waiting.get(msg.id);
            waiting.delete(msg.id);
            if (msg.error) reject(new Error(JSON.stringify(msg.error)));
            else resolve(msg.result);
        } else if (msg.method) {
            for (const f of listeners) f(msg);
        }
    };
    const send = (method, params = {}, sessionId = undefined) => new Promise((resolve, reject) => {
        const id = next++;
        waiting.set(id, { resolve, reject });
        ws.send(JSON.stringify({ id, method, params, sessionId }));
    });

    // A new tab at url: what the tests do with it.  log has the lines of
    // the console of the tab and of its workers, and the messages of the
    // browser (a refused policy among them); requests the addresses that
    // the tab and its workers asked for.
    async function open(url, { before = null } = {}) {
        const { targetId } = await send("Target.createTarget", { url: "about:blank" });
        const { sessionId } = await send("Target.attachToTarget", { targetId, flatten: true });
        const on = (method, params) => send(method, params, sessionId);
        const log = [];
        const requests = [];
        const sessions = new Set([sessionId]);
        const listen = (msg) => {
            if (!sessions.has(msg.sessionId)) return;
            if (msg.method === "Runtime.consoleAPICalled") {
                log.push(msg.params.type + ": " + msg.params.args.map((a) => a.value ?? a.description ?? "").join(" "));
            } else if (msg.method === "Runtime.exceptionThrown") {
                const d = msg.params.exceptionDetails;
                log.push("exception: " + (d.exception && d.exception.description ? d.exception.description : d.text));
            } else if (msg.method === "Network.requestWillBeSent") {
                requests.push(msg.params.request.url);
            } else if (msg.method === "Log.entryAdded") {
                log.push(msg.params.entry.source + ": " + msg.params.entry.text);
            } else if (msg.method === "Target.attachedToTarget") {
                // a worker of the tab: its console too
                const child = msg.params.sessionId;
                sessions.add(child);
                send("Runtime.enable", {}, child).catch(() => {});
                send("Log.enable", {}, child).catch(() => {});
                send("Network.enable", {}, child).catch(() => {});
                send("Runtime.runIfWaitingForDebugger", {}, child).catch(() => {});
            }
        };
        listeners.add(listen);
        await on("Runtime.enable");
        await on("Log.enable");
        await on("Network.enable");
        await on("Page.enable");
        await on("Target.setAutoAttach", { autoAttach: true, waitForDebuggerOnStart: true, flatten: true });
        if (before) await on("Page.addScriptToEvaluateOnNewDocument", { source: before });
        await on("Page.navigate", { url });
        const run = async (js) => {
            const r = await on("Runtime.evaluate", { expression: js, awaitPromise: true, returnByValue: true });
            if (r.exceptionDetails) {
                const d = r.exceptionDetails;
                throw new Error(`${d.text} ${d.exception && d.exception.description ? d.exception.description : ""} in: ${js.slice(0, 80)}`);
            }
            return r.result.value;
        };
        const tab = {
            targetId, sessionId, log, requests, on, run,
            text: (selector) => run(`(document.querySelector(${JSON.stringify(selector)}) || {}).textContent ?? ""`)
                .catch(() => ""),
            // wait for test(value of what()) at most ms; what() that throws
            // (a page that is not there yet) is no value yet, and is thrown
            // again only when the time is over
            until: async (what, test, ms = 10000) => {
                const end = Date.now() + ms;
                for (;;) {
                    let v, error = null;
                    try {
                        v = await what();
                    } catch (e) {
                        error = e;
                    }
                    if (!error && test(v)) return v;
                    if (Date.now() > end) {
                        if (error) throw error;
                        return v;
                    }
                    await sleep(50);
                }
            },
            close: async () => {
                listeners.delete(listen);
                await send("Target.closeTarget", { targetId }).catch(() => {});
            },
            // the process of the tab ends at once, as when it is killed
            crash: async () => {
                listeners.delete(listen);
                await Promise.race([on("Page.crash").catch(() => {}), sleep(1000)]);
                await send("Target.closeTarget", { targetId }).catch(() => {});
            },
        };
        return tab;
    }

    return {
        send, open, listeners,
        stop: async () => {
            try { ws.close(); } catch { /* gone */ }
            await stop();
        },
    };
}
