// service.js: the service worker of a web app of alang, which the browser
// keeps when the page is closed.
//
// web/start.js registers it when its element says data-service="NAME.wasm":
// it reads files.json of the site (web/alang-web.sh), and registers
// service.js?program=NAME.wasm&release=HASH, HASH being the SHA-256 of that
// list.  So a new list is a new release, which the browser installs:
//
//   - The release is kept in a cache of its own ("alang-HASH"): every file
//     of the list is fetched and kept only when its size and its SHA-256
//     are those of the list, and the list's own hash is HASH.  When one is
//     not, the release is not taken and the one before stays.
//   - The pages and workers of the site are served from that cache, with
//     no network, and what is not in it from the network.
//   - The program NAME.wasm (lib/web.al) runs here for what comes while no
//     page is open: web_on_app("push", f) gets f(n) for a push of the
//     server, with its bytes in web_message(); web_on_app("open", f) gets
//     f(n) when the person pressed a notification, its id in
//     web_message().  The program ends each with web_done(n, result);
//     web_notify, web_notify_drop and web_badge work here as on a page,
//     and so do requests, the bytes that the browser keeps and keys.

import { load } from "./alang.js";
import { Page } from "./page.js";

const address = new URL(self.location.href);
const programName = address.searchParams.get("program") || "";
const release = address.searchParams.get("release") || "";
const CACHE = "alang-" + release;

const hex = (bytes) => [...new Uint8Array(bytes)].map((b) => b.toString(16).padStart(2, "0")).join("");
const sha256 = async (bytes) => hex(await crypto.subtle.digest("SHA-256", bytes));

// --- the release ---

async function install() {
    const list = await fetch("files.json", { cache: "no-store" });
    if (!list.ok) throw new Error("no files.json");
    const text = new Uint8Array(await list.arrayBuffer());
    if ((await sha256(text)) !== release) throw new Error("files.json is not the release " + release);
    const files = JSON.parse(new TextDecoder().decode(text)).files;
    const cache = await caches.open(CACHE);
    try {
        await cache.put("files.json", new Response(text, { headers: { "content-type": "application/json" } }));
        for (const f of files) {
            const answer = await fetch(f.path, { cache: "no-store" });
            const bytes = new Uint8Array(await answer.arrayBuffer());
            if (!answer.ok || bytes.length !== f.size || (await sha256(bytes)) !== f.sha256) {
                throw new Error(f.path + " is not the file of the list");
            }
            const kept = () => new Response(bytes, { headers: answer.headers });
            await cache.put(f.path, kept());
            if (f.path === "index.html") await cache.put("./", kept());
        }
    } catch (e) {
        await caches.delete(CACHE);
        throw e;
    }
}

self.addEventListener("install", (event) => {
    event.waitUntil(install().then(() => self.skipWaiting()));
});

self.addEventListener("activate", (event) => {
    event.waitUntil((async () => {
        for (const name of await caches.keys()) {
            if (name.startsWith("alang-") && name !== CACHE) await caches.delete(name);
        }
        await self.clients.claim();
    })());
});

self.addEventListener("fetch", (event) => {
    const url = new URL(event.request.url);
    if (event.request.method !== "GET" || url.origin !== self.location.origin) return;
    event.respondWith((async () => {
        const cache = await caches.open(CACHE);
        const here = new URL(self.registration.scope);
        let path = url.pathname.startsWith(here.pathname) ? url.pathname.slice(here.pathname.length) : null;
        if (path === "") path = "index.html";
        // the list goes to the server first: start.js reads it to find a
        // new release
        if (path === "files.json") {
            try {
                return await fetch(event.request);
            } catch {
                return (await cache.match(path)) || Response.error();
            }
        }
        const kept = path !== null ? await cache.match(path) : undefined;
        return kept || fetch(event.request);
    })());
});

// --- the program ---

let app = null;
let starting = null;
const apps = new Map();         // name -> the handler of web_on_app
const works = new Map();        // n -> the end of the work n
let nextWork = 1;
let message = null;

function notifications(id) {
    return self.registration.getNotifications(id ? { tag: id } : {});
}

function hostFunctions(page) {
    const all = page.functions();
    const mine = {};
    // what needs no page: requests, kept bytes, keys, timers, information
    for (const name of ["web_fetch", "web_request", "web_answer", "web_answer_data", "web_answer_header", "web_keep",
        "web_kept", "web_data", "web_drop", "web_after", "web_every", "web_stop", "web_key_make", "web_key_mac",
        "web_key_drop", "web_info", "web_url", "web_isolated"]) {
        mine[name] = all[name];
    }
    return {
        ...mine,
        web_url: () => self.location.href,
        web_on_app: (name, f) => {
            if (f === 0) apps.delete(name);
            else apps.set(name, f);
        },
        web_message: () => message || new Uint8Array(0),
        web_done: (n, result) => {
            const end = works.get(n);
            if (!end) return false;
            works.delete(n);
            end(result);
            return true;
        },
        web_notify: (id, title, text) => {
            self.registration.showNotification(title, { body: text, tag: id || undefined }).catch(() => {});
        },
        web_notify_drop: (id) => {
            notifications(id).then((list) => list.forEach((n) => n.close()), () => {});
        },
        web_badge: (n) => {
            const nav = self.navigator;
            if (n > 0 && nav.setAppBadge) nav.setAppBadge(n).catch(() => {});
            else if (nav.clearAppBadge) nav.clearAppBadge().catch(() => {});
        },
    };
}

function start() {
    if (!starting) {
        starting = (async () => {
            const page = new Page(null);
            // the program of the release, also without a network
            const cache = await caches.open(CACHE);
            const answer = (await cache.match(programName)) || (await fetch(programName));
            const bytes = await answer.arrayBuffer();
            app = await load(bytes, { host: hostFunctions(page), stubs: true, name: programName });
            page.app = app;
            app.run();
        })();
        starting.catch((e) => console.error("service.js: the program did not start:", e));
    }
    return starting;
}

// The work of the event name for the program: a promise of its result,
// -1 when it has no handler; 2 (failed) after 25 seconds.
async function work(name, bytes) {
    await start();
    const f = apps.get(name);
    if (!f) return -1;
    const n = nextWork++;
    const done = new Promise((resolve) => {
        works.set(n, resolve);
        setTimeout(() => {
            if (works.delete(n)) resolve(2);
        }, 25000);
    });
    message = bytes;
    try {
        app.exports.web_call(f, n);
    } finally {
        message = null;
    }
    return done;
}

self.addEventListener("push", (event) => {
    const bytes = event.data ? new Uint8Array(event.data.arrayBuffer()) : new Uint8Array(0);
    event.waitUntil(work("push", bytes));
});

self.addEventListener("notificationclick", (event) => {
    event.notification.close();
    const tag = new TextEncoder().encode(event.notification.tag || "");
    event.waitUntil((async () => {
        await work("open", tag);
        const pages = await self.clients.matchAll({ type: "window" });
        if (pages.length > 0) await pages[0].focus();
        else await self.clients.openWindow(self.registration.scope);
    })());
});
