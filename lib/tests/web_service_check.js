// The service worker of a web app (web/service.js, request 46) in Chrome:
//
//   deno run -A lib/tests/web_service_check.js SITE
//
// SITE is a site of web/alang-web.sh with web_service_test.html as its
// index.html and web_service_test.al as its --service (web_chrome.sh).
// It checks that
//   - the page opens with the network off, from the release that the
//     service worker keeps;
//   - a new release whose files.json names a file that came changed on the
//     way is not taken, and the release before stays; the same release
//     with the right file is taken (once the browser has installed it,
//     which takes a while on a slow machine);
//   - a push to the service worker shows a notification while no page of
//     the site is open (the program of the service worker, lib/web.al).
// Without Chrome it says so and passes.

import { sleep, startChrome } from "./chrome.js";

const site = Deno.args[0];
let fails = 0;
let count = 0;
const check = (name, ok, more = "") => {
    count++;
    if (!ok) {
        fails++;
        console.log(`FAIL web service (Chrome): ${name} ${more}`);
    }
};

const TYPES = { html: "text/html", js: "text/javascript", wasm: "application/wasm", json: "application/json" };
const POLICY = "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; require-trusted-types-for 'script'; trusted-types alang";
const server = Deno.serve({ hostname: "127.0.0.1", port: 0, onListen() {} }, async (request) => {
    const url = new URL(request.url);
    let path = decodeURIComponent(url.pathname);
    if (path.endsWith("/")) path += "index.html";
    const headers = { "content-security-policy": POLICY, "cache-control": "no-store" };
    if (path.split("/").includes("..")) return new Response("no", { status: 403, headers });
    try {
        const body = await Deno.readFile(site + path);
        headers["content-type"] = TYPES[path.split(".").pop()] || "application/octet-stream";
        return new Response(body, { headers });
    } catch {
        return new Response("not found", { status: 404, headers });
    }
});

const hex = (b) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
// files.json for what the site has now, as web/alang-web.sh writes it
async function writeList(skip = null) {
    const list = JSON.parse(await Deno.readTextFile(`${site}/files.json`));
    for (const f of list.files) {
        if (f.path === skip) continue;
        const data = await Deno.readFile(`${site}/${f.path}`);
        f.size = data.length;
        f.sha256 = hex(await crypto.subtle.digest("SHA-256", data));
    }
    await Deno.writeTextFile(`${site}/files.json`, JSON.stringify(list, null, 1) + "\n");
}

const chrome = await startChrome();
if (!chrome) {
    console.log("web service (Chrome): no Chrome or Chromium here (CHROME names one): the pages were not run");
    await server.shutdown();
    Deno.exit(0);
}
const base = `http://127.0.0.1:${server.addr.port}/`;
const controlled = (tab) => tab.run(`!!navigator.serviceWorker.controller`).catch(() => false);
const ready = async (tab) => tab.until(() => tab.text("#state"), (t) => t === "ready", 15000);

try {
    // --- the release, and the page without a network ---
    let tab = await chrome.open(base + "?mode=service");
    await ready(tab);
    let ok = await tab.until(() => controlled(tab), (v) => v === true, 15000);
    check("the service worker takes the page", ok === true, tab.log.join("\n"));
    await tab.on("Network.emulateNetworkConditions", { offline: true, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
    await tab.on("Page.reload");
    await tab.until(() => tab.text("#state"), (t) => t === "running" || t === "", 3000);
    const state = await ready(tab);
    check("the page opens without a network", state === "ready" && (await tab.text("#release")) === "release 1",
        `${state} ${await tab.text("#release")}`);
    await tab.on("Network.emulateNetworkConditions", { offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });

    // --- a release with a file changed on the way ---
    const page1 = await Deno.readTextFile(`${site}/index.html`);
    const page2 = page1.replace("release 1", "release 2");
    await Deno.writeTextFile(`${site}/index.html`, page2);
    await writeList();
    await Deno.writeTextFile(`${site}/index.html`, page2.replace("release 2", "release 2, changed on the way"));
    await tab.on("Page.reload");
    await ready(tab);
    await sleep(2000);
    await tab.on("Page.reload");
    await ready(tab);
    let release = await tab.text("#release");
    check("a release with a file changed on the way is not taken", release === "release 1", release);
    // the file as its list says: the page registers the release again, and
    // the browser installs it, its files fetched and checked, which takes
    // its time on a slow machine; the page is reloaded once it is active
    await Deno.writeTextFile(`${site}/index.html`, page2);
    const release2 = hex(await crypto.subtle.digest("SHA-256", await Deno.readFile(`${site}/files.json`)));
    let active = "";
    for (let i = 0; i < 120 && !active.includes(release2); i++) {
        if (i % 40 === 0) {
            await tab.on("Page.reload");
            await ready(tab);
        }
        await sleep(500);
        active = String(await tab.run(`navigator.serviceWorker.getRegistration()
            .then((r) => r && r.active ? r.active.scriptURL : "")`).catch(() => ""));
    }
    check("the release whose files are right is installed", active.includes(release2), active);
    await tab.on("Page.reload");
    await ready(tab);
    release = await tab.until(() => tab.text("#release"), (t) => t === "release 2", 5000);
    check("the release whose files are right is taken", release === "release 2", release);

    // --- a push while no page is open ---
    await chrome.send("Browser.grantPermissions", { permissions: ["notifications"], origin: base.slice(0, -1) });
    await tab.on("ServiceWorker.enable");
    let registration = null;
    const found = new Promise((resolve) => {
        const listen = (msg) => {
            if (msg.method === "ServiceWorker.workerRegistrationUpdated") {
                for (const r of msg.params.registrations) {
                    if (r.scopeURL === base && !r.isDeleted) {
                        chrome.listeners.delete(listen);
                        resolve(r.registrationId);
                    }
                }
            }
        };
        chrome.listeners.add(listen);
    });
    registration = await Promise.race([found, sleep(5000).then(() => null)]);
    check("the registration of the service worker", registration !== null);
    await tab.close();
    const other = await chrome.open("about:blank");
    await other.on("ServiceWorker.enable");
    await other.on("ServiceWorker.deliverPushMessage", { origin: base.slice(0, -1), registrationId: registration, data: "hello from the server" });
    await sleep(2000);
    await other.close();
    tab = await chrome.open(base + "?mode=service");
    await ready(tab);
    const shown = await tab.until(() => tab.run(`navigator.serviceWorker.ready.then((r) => r.getNotifications())
        .then((list) => list.map((n) => n.title + ": " + n.body + " (" + n.tag + ")").join("; "))`), (t) => t !== "", 10000);
    check("a push shows a notification while no page is open", shown === "New message: hello from the server (message)", shown);
    await tab.close();
} catch (e) {
    check("the test ran", false, e.stack || String(e));
}

await chrome.stop();
await server.shutdown();
console.log(`web service (Chrome): ${count - fails} of ${count} checks passed`);
Deno.exit(fails === 0 ? 0 : 1);
