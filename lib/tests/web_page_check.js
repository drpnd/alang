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
//     after it, and cannot be exported;
//   - the time of the place (request 44): lib/time.al in Berlin and in
//     Tokyo on both sides of the changes of 2026 (the time zone of the
//     tab set through DevTools), web_info, and web_on_app: network,
//     background, active, back over the steps of web_forward, leave;
//   - copying (request 42a): web_copy after a click puts the text on the
//     clipboard;
//   - the camera (request 39): Chrome's own camera, whose picture
//     web_camera_read gives ten times a second;
//   - pictures (request 40): a photograph that lies on its side with the
//     place in its Exif opens upright and is written anew as a JPEG with
//     no segment but those a picture needs; a PNG that says it has
//     100,000 by 100,000 points is refused; 300 pictures from bytes in a
//     list; a file picked through the browser's dialog.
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

const TYPES = { html: "text/html", js: "text/javascript", wasm: "application/wasm", json: "application/json",
    jpg: "image/jpeg", png: "image/png" };
// the strict policy, and pictures from bytes (web_set_picture: blob:)
const POLICY = "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; img-src 'self' blob:";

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

// a camera of Chrome's own, which the page may use without a question
const chrome = await startChrome(["--use-fake-device-for-media-stream", "--use-fake-ui-for-media-stream"]);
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

    // --- the time of the place, in Berlin and in Tokyo ---
    const zones = {
        "Europe/Berlin": "60 2026-03-29 01:59:59; 120 2026-03-29 03:00:00; 120 2026-10-25 02:59:59; 60 2026-10-25 02:00:00; ",
        "Asia/Tokyo": "540 2026-03-29 09:59:59; 540 2026-03-29 10:00:00; 540 2026-10-25 09:59:59; 540 2026-10-25 10:00:00; ",
    };
    const agent = (await chrome.send("Browser.getVersion")).userAgent;
    for (const [zone, want] of Object.entries(zones)) {
        tab = await chrome.open("about:blank");
        const lang = zone === "Asia/Tokyo" ? "ja-JP" : "de-DE";
        await tab.on("Emulation.setTimezoneOverride", { timezoneId: zone });
        await tab.on("Emulation.setLocaleOverride", { locale: lang });
        await tab.on("Emulation.setUserAgentOverride", { userAgent: agent, acceptLanguage: `${lang},en` });
        await tab.on("Page.navigate", { url: base + "?mode=zone" });
        const got = await tab.until(() => tab.text("#zone"), (t) => t !== "");
        check(`the time of the place in ${zone}`, got === want, got);
        const info = await tab.text("#info");
        const wantInfo = zone === "Asia/Tokyo" ? /^ja-JP[^|]*\|JP\|24\|Asia\/Tokyo$/ : /^de-DE[^|]*\|DE\|24\|Europe\/Berlin$/;
        check(`web_info in ${zone}`, wantInfo.test(info), info);
        await tab.close();
    }
    tab = await chrome.open("about:blank");
    await tab.on("Emulation.setLocaleOverride", { locale: "en-US" });
    await tab.on("Emulation.setUserAgentOverride", { userAgent: agent, acceptLanguage: "en-US" });
    await tab.on("Page.navigate", { url: base + "?mode=zone" });
    await tab.until(() => tab.text("#info"), (t) => t !== "");
    check("a clock of 12 hours in en-US", (await tab.text("#info")).split("|")[2] === "12", await tab.text("#info"));
    await tab.close();

    // --- the life of a page ---
    tab = await chrome.open(base + "?mode=life");
    let events = await tab.until(() => tab.text("#events"), (t) => t.includes("network"));
    check("network at once", events === "network 4,", events);
    // the page hidden and seen again, as a browser says it
    await tab.run(`Object.defineProperty(document, "visibilityState", { configurable: true, get: () => "hidden" });
        document.dispatchEvent(new Event("visibilitychange"));
        Object.defineProperty(document, "visibilityState", { configurable: true, get: () => "visible" });
        document.dispatchEvent(new Event("visibilitychange")); 1`);
    events = await tab.until(() => tab.text("#events"), (t) => t.includes("active"));
    check("background and active", events === "network 4,background,active,", events);
    await tab.on("Network.emulateNetworkConditions", { offline: true, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
    events = await tab.until(() => tab.text("#events"), (t) => t.includes("network 0"));
    await tab.on("Network.emulateNetworkConditions", { offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
    events = await tab.until(() => tab.text("#events"), (t) => t.endsWith("network 4,"));
    check("offline and back", events === "network 4,background,active,network 0,network 4,", events);
    await tab.run(`document.querySelector("#forward").click()`);
    await tab.until(() => tab.text("#events"), (t) => t.includes("forward"));
    await tab.run(`history.back()`);
    events = await tab.until(() => tab.text("#events"), (t) => t.includes("back 1"));
    await tab.run(`history.back()`);
    events = await tab.until(() => tab.text("#events"), (t) => t.includes("back 0"));
    check("back takes the steps away, the last first, once each", events.endsWith("forward,back 1 photo,back 0 chat,"), events);
    // leaving: what the page kept in "leave" is there for the next one
    await tab.on("Page.reload");
    const left = await tab.until(() => tab.text("#left"), (t) => t !== "");
    check("leave comes when the page is left", left === "left 0" || left === "left 1", left);
    await tab.close();

    // --- copying ---
    await chrome.send("Browser.grantPermissions", { permissions: ["clipboardReadWrite", "clipboardSanitizedWrite"],
        origin: base.slice(0, -1) });
    tab = await chrome.open("about:blank");
    // the clipboard is for the page that has the focus
    await tab.on("Emulation.setFocusEmulationEnabled", { enabled: true });
    await tab.on("Page.navigate", { url: base + "?mode=copy" });
    await tab.until(() => tab.text("#state"), (t) => t === "ready");
    // a click of a person, which a browser wants for the clipboard
    const box = await tab.run(`(() => { const r = document.querySelector("#copy").getBoundingClientRect();
        return [r.x + r.width / 2, r.y + r.height / 2]; })()`);
    for (const type of ["mousePressed", "mouseReleased"]) {
        await tab.on("Input.dispatchMouseEvent", { type, x: box[0], y: box[1], button: "left", clickCount: 1 });
    }
    const copied = await tab.until(() => tab.text("#copied"), (t) => t !== "");
    check("web_copy", copied === "1", `${copied} ${JSON.stringify(box)} ${tab.log.join("\n")}`);
    const clip = await tab.run(`navigator.clipboard.readText()`);
    check("the text is on the clipboard", clip === "an invitation", clip);
    await tab.close();

    // --- the camera (request 39) ---
    tab = await chrome.open(base + "?mode=camera");
    const cam = await tab.until(() => tab.text("#camera"), (t) => t !== "", 15000);
    const [reads, changes] = cam.split(" ").map(Number);
    check("the camera's picture ten times a second", reads >= 15 && changes >= 10, cam);
    check("no refusal of the policy (camera)", refused(tab.log).length === 0, refused(tab.log).join("\n"));
    await tab.close();

    // --- pictures (request 40) ---
    tab = await chrome.open(base + "?mode=pictures");
    await tab.until(() => tab.text("#state"), (t) => t === "ready", 20000);
    const original = await tab.text("#original");
    check("the photograph has Exif and a comment", original.includes("e1 ") && original.includes("fe "), original);
    check("opened upright: 20 by 40, red at the top", (await tab.text("#upright")) === "20 40 red blue", await tab.text("#upright"));
    const jpeg = await tab.text("#jpeg");
    check("written anew with nothing but the picture", /^plain d8 (db )+c0 (c4 )+da $/.test(jpeg), jpeg);
    check("and it opens again, upright", (await tab.text("#again")) === "20 40 red blue", await tab.text("#again"));
    check("smaller: no side above 10", (await tab.text("#small")) === "1 5 10", await tab.text("#small"));
    check("a PNG that says 100,000 by 100,000 points is refused", (await tab.text("#huge")) === "0", await tab.text("#huge"));
    const shown = await tab.until(() => tab.run(`[...document.querySelectorAll("#list img")].filter((i) => i.complete && i.naturalWidth === 20).length`),
        (n) => n === 300);
    check("300 pictures from bytes in a list", shown === 300, String(shown));
    check("no refusal of the policy (pictures)", refused(tab.log).length === 0, refused(tab.log).join("\n"));
    // picking: the dialog of the browser, answered by the test
    await tab.on("Page.setInterceptFileChooserDialog", { enabled: true });
    let chooser = null;
    const opened = new Promise((resolve) => {
        const listen = (msg) => {
            if (msg.method === "Page.fileChooserOpened" && msg.sessionId === tab.sessionId) {
                chrome.listeners.delete(listen);
                resolve(msg.params);
            }
        };
        chrome.listeners.add(listen);
    });
    const pickBox = await tab.run(`(() => { const b = document.querySelector("#pick");
        b.scrollIntoView({ block: "center" });
        const r = b.getBoundingClientRect();
        return [r.x + r.width / 2, r.y + r.height / 2]; })()`);
    for (const type of ["mousePressed", "mouseReleased"]) {
        await tab.on("Input.dispatchMouseEvent", { type, x: pickBox[0], y: pickBox[1], button: "left", clickCount: 1 });
    }
    chooser = await Promise.race([opened, new Promise((r) => setTimeout(() => r(null), 5000))]);
    check("web_pick opens the browser's dialog", chooser !== null);
    if (chooser) {
        await tab.on("DOM.setFileInputFiles", { files: [`${site}/photo.jpg`], backendNodeId: chooser.backendNodeId });
        const picked = await tab.until(() => tab.text("#picked"), (t) => t !== "");
        const size = (await Deno.stat(`${site}/photo.jpg`)).size;
        check("what was picked: one picture, its size and bytes", picked === `1 1 40 20 ${size}`, picked);
    }
    await tab.close();
} catch (e) {
    check("the test ran", false, e.stack || String(e));
}

await chrome.stop();
await server.shutdown();
console.log(`web page (Chrome): ${count - fails} of ${count} checks passed`);
Deno.exit(fails === 0 ? 0 : 1);
