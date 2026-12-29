// The tests of lib/web.al on a page in Chrome (web_page_test.al), under the
// policy of a strict site:
//
//   deno run -A lib/tests/web_page_check.js SITE
//
// SITE has web_page_test.html (as index.html), web_page_test.wasm and the
// files of web/ (web_chrome.sh).  It checks
//   - prf of passkeys (request 37): with the virtual authenticator of
//     Chrome, the same passkey and the same eval.first give the same 32
//     bytes in web_passkey_prf each time, with parseRequestOptionsFromJSON
//     and toJSON of the browser and with them taken away (page.js turns
//     the base64url into bytes and back itself);
//   - keys of WebCrypto: a key made before a reload gives the same code
//     after it, and cannot be exported.
//
// Without Chrome it says so and passes.

import { startChrome } from "./chrome.js";

const site = Deno.args[0];
let fails = 0;
let count = 0;
const check = (name, ok, more = "") => {
    count++;
    if (!ok) {
        fails++;
        console.log(`FAIL web page (Chrome): ${name} ${more}`);
    }
};

const TYPES = { html: "text/html", js: "text/javascript", wasm: "application/wasm", json: "application/json" };
const POLICY = "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'";

const server = Deno.serve({ hostname: "127.0.0.1", port: 0, onListen() {} }, async (request) => {
    const url = new URL(request.url);
    let path = decodeURIComponent(url.pathname);
    if (path.endsWith("/")) path += "index.html";
    const headers = { "content-security-policy": POLICY, "cache-control": "no-store",
        "cross-origin-opener-policy": "same-origin", "cross-origin-embedder-policy": "require-corp" };
    if (path.split("/").includes("..")) return new Response("no", { status: 403, headers });
    try {
        const body = await Deno.readFile(site + path);
        headers["content-type"] = TYPES[path.split(".").pop()] || "application/octet-stream";
        return new Response(body, { headers });
    } catch {
        return new Response("not found", { status: 404, headers });
    }
});

const chrome = await startChrome();
if (!chrome) {
    console.log("web page (Chrome): no Chrome or Chromium here (CHROME names one): the pages were not run");
    await server.shutdown();
    Deno.exit(0);
}
// passkeys want a name, not an address: localhost
const base = `http://localhost:${server.addr.port}/`;
const refused = (log) => log.filter((l) => /Content.Security.Policy|Refused to/i.test(l));

try {
    // --- prf ---
    let tab = await chrome.open("about:blank");
    await tab.on("WebAuthn.enable");
    await tab.on("WebAuthn.addVirtualAuthenticator", {
        options: {
            protocol: "ctap2", ctap2Version: "ctap2_1", transport: "internal", hasResidentKey: true,
            hasUserVerification: true, isUserVerified: true, automaticPresenceSimulation: true, hasPrf: true,
        },
    });
    await tab.on("Page.navigate", { url: base + "?mode=prf" });
    const p2 = await tab.until(() => tab.text("#prf2"), (t) => t !== "", 15000);
    const p1 = await tab.text("#prf1");
    const cred = await tab.text("#cred");
    check("a passkey with prf", cred.length > 10 && !cred.startsWith("failed"), cred);
    check("32 bytes of prf", /^n=32 [0-9a-f]{64}$/.test(p1) && !/^n=32 0+$/.test(p1), p1);
    check("the same bytes again", p2 === p1, `${p1} / ${p2}`);
    check("the JSON has them too", (await tab.text("#json1")) === "yes" && (await tab.text("#json2")) === "yes");
    // the browser's own reading and writing of the JSON taken away
    await tab.run(`delete PublicKeyCredential.parseRequestOptionsFromJSON;
        delete PublicKeyCredential.parseCreationOptionsFromJSON;
        delete PublicKeyCredential.prototype.toJSON;
        [typeof PublicKeyCredential.parseRequestOptionsFromJSON, typeof PublicKeyCredential.prototype.toJSON].join()`);
    const gone = await tab.run(`[typeof PublicKeyCredential.parseRequestOptionsFromJSON, typeof PublicKeyCredential.prototype.toJSON].join()`);
    check("parseRequestOptionsFromJSON and toJSON taken away", gone === "undefined,undefined", gone);
    await tab.run(`document.querySelector("#again").click()`);
    const p4 = await tab.until(() => tab.text("#prf4"), (t) => t !== "", 15000);
    const p3 = await tab.text("#prf3");
    check("the same bytes without the browser's JSON", p3 === p1 && p4 === p1, `${p1} / ${p3} / ${p4}`);
    check("the JSON of page.js has them too", (await tab.text("#json3")) === "yes" && (await tab.text("#json4")) === "yes");
    check("no refusal of the policy (prf)", refused(tab.log).length === 0, refused(tab.log).join("\n"));
    await tab.close();

    // --- keys of WebCrypto ---
    tab = await chrome.open(base + "?mode=key");
    const mac1 = await tab.until(() => tab.text("#mac"), (t) => t !== "");
    check("a key made", (await tab.text("#made")) === "1", await tab.text("#made"));
    check("a code of 32 bytes", /^n=32 [0-9a-f]{64}$/.test(mac1), mac1);
    await tab.on("Page.reload");
    await tab.until(() => tab.text("#made"), (t) => t === "");
    const mac2 = await tab.until(() => tab.text("#mac"), (t) => t !== "");
    check("after a reload the key is there", (await tab.text("#made")) === "0", await tab.text("#made"));
    check("and gives the same code", mac2 === mac1, `${mac1} / ${mac2}`);
    const exported = await tab.run(`new Promise((done) => {
        const open = indexedDB.open("alang-keys", 1);
        open.onsuccess = () => {
            const get = open.result.transaction("keys").objectStore("keys").get("k");
            get.onsuccess = async () => {
                const key = get.result;
                try {
                    await crypto.subtle.exportKey("raw", key);
                    done("exported");
                } catch (e) {
                    done(e.name + " " + key.extractable + " " + key.algorithm.name);
                }
            };
        };
    })`);
    check("the key cannot be exported", exported === "InvalidAccessError false HMAC", exported);
    await tab.close();
} catch (e) {
    check("the test ran", false, e.stack || String(e));
}

await chrome.stop();
await server.shutdown();
console.log(`web page (Chrome): ${count - fails} of ${count} checks passed`);
Deno.exit(fails === 0 ? 0 : 1);
