// start.js: start the program of a page without a script in the page.
//
//   <script type="module" src="start.js" data-program="app.wasm"
//           data-failed="#failed"></script>
//   <p id="failed" hidden>This page needs a newer browser.</p>
//
// It reads from its own element what to start: data-program, the address
// of the module (made with dfvm-as --target=web), and data-args, the
// arguments of main, separated by spaces; data-service names a program
// for the service worker of the site (web/service.js), which keeps the
// release for the time without a network and gets pushes.  When the program cannot be
// started, it shows the element that data-failed selects (it takes away
// its attribute hidden) and says why on the console.  So the page holds no
// script of its own and works under a policy that allows only the scripts
// of the site (Content-Security-Policy: script-src 'self'
// 'wasm-unsafe-eval').

import { scriptAddress, start } from "./page.js";

// The script element of this file: the one whose src is this module.
function me() {
    for (const script of document.querySelectorAll("script[src]")) {
        if (new URL(script.src, document.baseURI).href === import.meta.url) return script;
    }
    return document.querySelector("script[data-program]");
}

const script = me();
const program = script && script.dataset.program;

function failed(why) {
    console.error("start.js:", why);
    const selector = script && script.dataset.failed;
    const shown = selector ? document.querySelector(selector) : null;
    if (shown) shown.hidden = false;
}

// The service worker of the release (web/service.js), when the element
// names a program for it (data-service): registered with the SHA-256 of
// files.json, so that a new list is a new release.  Without a network, or
// without files.json, the one that is there stays.
async function service(name) {
    if (!globalThis.navigator || !navigator.serviceWorker) return;
    try {
        const list = await fetch(new URL("files.json", document.baseURI), { cache: "no-cache" });
        if (!list.ok) return;
        const hash = await crypto.subtle.digest("SHA-256", await list.arrayBuffer());
        const release = [...new Uint8Array(hash)].map((b) => b.toString(16).padStart(2, "0")).join("");
        const url = new URL("service.js", import.meta.url);
        url.searchParams.set("program", name);
        url.searchParams.set("release", release);
        await navigator.serviceWorker.register(scriptAddress(url), { type: "module",
            scope: new URL("./", document.baseURI).pathname });
    } catch (e) {
        console.error("start.js: the service worker:", e && e.message ? e.message : e);
    }
}

if (script && script.dataset.service) service(script.dataset.service);

if (!program) {
    failed("the script element has no data-program");
} else if (typeof WebAssembly !== "object") {
    failed("this browser has no WebAssembly");
} else {
    const args = (script.dataset.args || "").split(" ").filter((a) => a !== "");
    start(new URL(program, document.baseURI), { args }).catch((e) => failed(e && e.message ? e.message : String(e)));
}
