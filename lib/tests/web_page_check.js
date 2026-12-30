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
//     list; a file picked through the browser's dialog;
//   - the address (request 53): web_info of "standalone" and "evicts" in
//     a tab of Chrome and as Safari from the home screen, and
//     web_hash_clear: the address without its # part, also after back to a
//     step that had it and after a reload;
//   - pushes (request 60): web_info of "push" before the person was asked,
//     when allowed and when refused, and web_push_register on a page
//     without a service worker, which ends with f(0) and its reason;
//   - video (requests 41 and 54): a video of a phone made anew, each
//     frame through the program, with nothing of its notes; a video with
//     its sound (AAC taken over, Opus made anew, a file of QuickTime of
//     AVFoundation) from 500 ms: the click of
//     its sound and the white frame of its picture together, as the
//     browser itself plays them; a video of 50 MB that the program gives
//     in pieces (web_video_from) plays after its first 1.5 MB and goes on
//     after a jump to three quarters of it, and so do the file of
//     QuickTime and one with its box moov at its end.
//
// The videos of lib/tests/pictures with sound: three seconds, black with
// a white frame at 1 and 2 seconds and a click of 10 ms then, AAC of
// ffmpeg (sound.mp4), the same with Opus (opus.mp4), with moov at its end
// (late.mp4), and as QuickTime of AVFoundation (sound.mov):
//
//   ffmpeg -f lavfi -i "color=c=black:s=320x240:r=30:d=3,drawbox=x=0:y=0:w=320:h=240:color=white:t=fill:enable='between(t,1,1.03)+between(t,2,2.03)'" \
//       -f lavfi -i "aevalsrc='if(between(t,1,1.01)+between(t,2,2.01),0.8*sin(2*PI*1000*(t-1)),0)':s=48000:d=3" \
//       -c:v libx264 -profile:v baseline -pix_fmt yuv420p -g 30 -c:a aac -b:a 32k -ac 1 -movflags +faststart -shortest sound.mp4
//   ffmpeg -i sound.mp4 -c:v copy -c:a libopus -b:a 24k opus.mp4
//   ffmpeg -i sound.mp4 -c copy -map 0 late.mp4
//   avconvert -s sound.mp4 -o sound.mov -p PresetHighestQuality
//
// Without Chrome it says so and passes.

import { sleep, startChrome } from "./chrome.js";
import { aacEntry, readMovie, writeMovie } from "../../web/video.js";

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
    jpg: "image/jpeg", png: "image/png", css: "text/css", mov: "video/quicktime", mp4: "video/mp4" };

// A video of 60 seconds and about 50 MB from sound.mp4 (3 seconds, a key
// frame each second): its samples twenty times over, each frame made
// larger by filler data of H.264, which a decoder passes over.
function bigVideo(src) {
    const m = readMovie(src);
    const v = m.video, a = m.audio;
    const times = 20;
    const pad = Math.floor(50e6 / (v.samples.length * times));
    const filler = new Uint8Array(pad);
    new DataView(filler.buffer).setUint32(0, pad - 4);
    filler.fill(0xff, 4);
    filler[4] = 0x0c;
    filler[pad - 1] = 0x80;
    const pictures = [], sounds = [];
    for (let r = 0; r < times; r++) {
        for (const s of v.samples) {
            const data = new Uint8Array(s.size + pad);
            data.set(src.subarray(s.offset, s.offset + s.size));
            data.set(filler, s.size);
            pictures.push({ data, duration: s.duration, key: s.key });
        }
        for (const s of a.samples) sounds.push({ data: src.subarray(s.offset, s.offset + s.size), duration: s.duration });
    }
    return writeMovie([
        { kind: "video", timescale: v.timescale, entry: v.entry, samples: pictures, width: v.width, height: v.height },
        { kind: "audio", timescale: a.timescale, entry: aacEntry(a.description, a.channels, a.rate), samples: sounds,
            skip: Math.round(-a.shift * a.timescale), delay: 0 },
    ]);
}
const big = bigVideo(await Deno.readFile(site + "/sound.mp4"));
let made = new Uint8Array(0);
// the strict policy, and pictures from bytes (web_set_picture: blob:)
const POLICY = "default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; img-src 'self' blob:; media-src 'self' blob:"
    + "; require-trusted-types-for 'script'; trusted-types alang";

const server = Deno.serve({ hostname: "127.0.0.1", port: 0, onListen() {} }, async (request) => {
    const url = new URL(request.url);
    let path = decodeURIComponent(url.pathname);
    if (path.endsWith("/")) path += "index.html";
    const headers = { "content-security-policy": POLICY, "cache-control": "no-store",
        "cross-origin-opener-policy": "same-origin", "cross-origin-embedder-policy": "require-corp" };
    if (path.split("/").includes("..")) return new Response("no", { status: 403, headers });
    if (path === "/big.mp4") return new Response(big, { headers: { ...headers, "content-type": "video/mp4" } });
    // a video made by the page, and a page with no policy that looks at it
    if (path === "/made.mp4" && request.method === "PUT") {
        made = new Uint8Array(await request.arrayBuffer());
        return new Response("", { headers });
    }
    if (path === "/made.mp4") return new Response(made, { headers: { "content-type": "video/mp4", "cache-control": "no-store" } });
    if (path === "/look.html") return new Response("<!DOCTYPE html><title>look</title>", { headers: { "content-type": "text/html" } });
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
const hex = (b) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");

// A click of a person on the element of the selector.
async function click(tab, selector) {
    const box = await tab.run(`(() => { const b = document.querySelector(${JSON.stringify(selector)});
        b.scrollIntoView({ block: "center" });
        const r = b.getBoundingClientRect();
        return [r.x + r.width / 2, r.y + r.height / 2]; })()`);
    for (const type of ["mousePressed", "mouseReleased"]) {
        await tab.on("Input.dispatchMouseEvent", { type, x: box[0], y: box[1], button: "left", clickCount: 1 });
    }
}

// A click that opens the browser's dialog of files, which the test
// answers: the dialog, or null.
async function chooseFile(tab, selector) {
    await tab.on("Page.setInterceptFileChooserDialog", { enabled: true });
    const opened = new Promise((resolve) => {
        const listen = (msg) => {
            if (msg.method === "Page.fileChooserOpened" && msg.sessionId === tab.sessionId) {
                chrome.listeners.delete(listen);
                resolve(msg.params);
            }
        };
        chrome.listeners.add(listen);
    });
    await click(tab, selector);
    return Promise.race([opened, sleep(5000).then(() => null)]);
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

    // --- keys that are held, a word of an input method, scrolling (request 52) ---
    tab = await chrome.open(base + "?mode=keys");
    await tab.until(() => tab.text("#state"), (t) => t === "ready");
    await tab.run(`document.querySelector("#msg").focus()`);
    const key = async (type, extra = {}) => tab.on("Input.dispatchKeyEvent",
        { type, key: "Enter", code: "Enter", windowsVirtualKeyCode: 13, nativeVirtualKeyCode: 13, ...extra });
    // a Japanese word being chosen: return chooses it and sends nothing
    await tab.on("Input.imeSetComposition", { text: "にほんご", selectionStart: 4, selectionEnd: 4 });
    await key("rawKeyDown", { windowsVirtualKeyCode: 229 });
    await key("keyUp");
    let sent = await tab.text("#sent");
    check("return while a word is chosen sends nothing", sent === "" && (await tab.text("#held")) === "16",
        `${sent} held ${await tab.text("#held")}`);
    // the word chosen (DevTools adds what it inserts to what was composed:
    // the field is set to the sentence)
    await tab.on("Input.insertText", { text: "" });
    await tab.run(`document.querySelector("#msg").value = "日本語"`);
    await key("rawKeyDown");
    await key("char", { text: "\r" });
    await key("keyUp");
    sent = await tab.until(() => tab.text("#sent"), (t) => t !== "");
    check("return after it sends the whole sentence", sent === "[日本語]", sent);
    await tab.on("Input.insertText", { text: "two" });
    await key("rawKeyDown", { modifiers: 2 | 4 });
    await key("keyUp", { modifiers: 2 | 4 });
    const held = await tab.text("#held");
    check("web_held: Ctrl and command", held === String(2 | 8), held);
    // fifty lines above what is read: the place stays
    await tab.run(`document.querySelector("#lines").scrollTop = 1000`);
    const before = await tab.run(`(() => { const l = document.querySelector("#lines"); const r = l.getBoundingClientRect();
        return document.elementFromPoint(r.x + 5, r.y + 5).textContent; })()`);
    await tab.run(`document.querySelector("#lines").style.overflowAnchor = "none"; document.querySelector("#above").click()`);
    await tab.until(() => tab.text("#scrolled"), (t) => t === "1");
    const after = await tab.run(`(() => { const l = document.querySelector("#lines"); const r = l.getBoundingClientRect();
        return document.elementFromPoint(r.x + 5, r.y + 5).textContent + " " + l.children[0].textContent; })()`);
    check("fifty lines above: the same line at the top", after === `${before} older 49` || after === `${before} older 0`,
        `${before} / ${after}`);
    await tab.close();

    // --- 100 MB in and out (request 42b) ---
    const work = await Deno.makeTempDir();
    try {
        const MB = 1 << 20;
        const big = new Uint8Array(100 * MB);
        for (let at = 0; at < big.length; at += 65536) crypto.getRandomValues(big.subarray(at, at + 65536));
        await Deno.writeFile(`${work}/in.bin`, big);
        const want = hex(await crypto.subtle.digest("SHA-256", big));
        tab = await chrome.open(base + "?mode=files");
        await tab.until(() => tab.text("#state"), (t) => t === "ready");
        const chooser = await chooseFile(tab, "#pickfile");
        check("web_file_pick opens the browser's dialog", chooser !== null);
        if (chooser) {
            await tab.on("DOM.setFileInputFiles", { files: [`${work}/in.bin`], backendNodeId: chooser.backendNodeId });
            const hash = await tab.until(() => tab.text("#filehash"), (t) => t !== "", 120000);
            check("100 MB in, read in pieces: the same SHA-256", hash === `${100 * MB} ${want}`, hash);
            const mem = Number(await tab.text("#mem"));
            check("with less than 20 MB of the program's memory", mem < 20, String(mem));
        }
        // out, as a download (where the browser has no showSaveFilePicker)
        await tab.run(`delete window.showSaveFilePicker; 1`);
        await chrome.send("Browser.setDownloadBehavior", { behavior: "allow", downloadPath: work });
        await click(tab, "#savefile");
        const saved = await tab.until(() => tab.text("#saved"), (t) => t !== "", 120000);
        const [end, grew] = saved.split(" ").map(Number);
        check("100 MB out: saved", end === -1, saved);
        check("with less than 20 MB of the program's memory (out)", grew < 20, saved);
        let size = 0;
        for (let i = 0; i < 600 && size !== 100 * MB; i++) {
            await sleep(100);
            size = await Deno.stat(`${work}/out.bin`).then((s) => s.size, () => 0);
        }
        const out = size === 100 * MB ? await Deno.readFile(`${work}/out.bin`) : new Uint8Array(0);
        const expect = new Uint8Array(100 * MB);
        for (let k = 0; k < 100; k++) {
            let x = (Math.imul(k, 2654435761) + 12345) >>> 0;
            const p = expect.subarray(k * MB, (k + 1) * MB);
            for (let i = 0; i < MB; i++) {
                x = (Math.imul(x, 1103515245) + 12345) >>> 0;
                p[i] = x >>> 24;
            }
        }
        check("the file saved is the one the program gave", size === 100 * MB
            && hex(await crypto.subtle.digest("SHA-256", out)) === hex(await crypto.subtle.digest("SHA-256", expect)), String(size));
        await tab.close();
    } finally {
        await Deno.remove(work, { recursive: true }).catch(() => {});
    }

    // --- the home screen, and the # of the address (request 53) ---
    tab = await chrome.open(base + "?mode=address#invite=abc");
    let home = await tab.until(() => tab.text("#home"), (t) => t !== "");
    check("web_info: standalone and evicts in a tab of Chrome", home === "0 0", home);
    const withHash = await tab.text("#before"), without = await tab.text("#after");
    check("web_hash_clear: the address without its #", withHash.endsWith("?mode=address#invite=abc")
        && without === withHash.slice(0, withHash.indexOf("#")), `${withHash} / ${without}`);
    const where = () => tab.run("location.href");
    check("and the address of the tab", (await where()) === without, await where());
    // back to "chat", whose step was made with the #, and to the first
    await tab.run("history.back()");
    let back = await tab.until(where, (u) => !u.endsWith("#invite=abc") && u === without, 3000);
    await sleep(300);
    back = await where();
    check("after back, without the #", back === without, back);
    await tab.run("history.back()");
    await sleep(300);
    back = await where();
    check("after back to the first step, without the #", back === without, back);
    await tab.on("Page.reload");
    await tab.until(() => tab.text("#before"), (t) => t !== "");
    const again = await tab.text("#before");
    check("a page loaded anew has no # again", !again.includes("#"), again);
    await tab.close();
    // as Safari on an iPhone from the home screen: navigator.standalone,
    // the agent of Safari
    tab = await chrome.open("about:blank");
    await tab.on("Emulation.setUserAgentOverride", { userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 26_2 like Mac OS X) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.2 Mobile/15E148 Safari/604.1" });
    await tab.on("Page.addScriptToEvaluateOnNewDocument", {
        source: "Object.defineProperty(Navigator.prototype, 'standalone', { get: () => true });" });
    await tab.on("Page.navigate", { url: base + "?mode=address" });
    home = await tab.until(() => tab.text("#home"), (t) => t !== "");
    check("web_info: standalone and evicts in Safari from the home screen", home === "1 1", home);
    await tab.close();

    // --- pushes (request 60 c, d): whether they can come, before the
    // person was asked, allowed and refused; a page without a service
    // worker hears that its subscription failed ---
    const pushOrigin = base.slice(0, -1);
    // headless Chrome refuses notifications unless told otherwise
    await chrome.send("Browser.setPermission", { permission: { name: "notifications" }, setting: "prompt", origin: pushOrigin });
    tab = await chrome.open(base + "?mode=address&push=1");
    const asked = await tab.until(() => tab.text("#push"), (t) => t !== "");
    check("web_info push before the person was asked", asked === "ask", asked);
    const t0 = Date.now();
    const reg = await tab.until(() => tab.text("#pushreg"), (t) => t !== "", 15000);
    const took = (Date.now() - t0) / 1000;
    check("web_push_register without a service worker: f(0) with the reason after some seconds",
        reg === "0 InvalidStateError: no service worker is registered for this page" && took > 3 && took < 10,
        `${reg} (${took.toFixed(1)} s)`);
    await tab.close();
    await chrome.send("Browser.grantPermissions", { permissions: ["notifications"], origin: pushOrigin });
    tab = await chrome.open(base + "?mode=address");
    let allowed = await tab.until(() => tab.text("#push"), (t) => t !== "");
    check("web_info push when the person allowed notifications", allowed === "1", allowed);
    await tab.close();
    await chrome.send("Browser.setPermission", { permission: { name: "notifications" }, setting: "denied", origin: pushOrigin });
    tab = await chrome.open(base + "?mode=address");
    allowed = await tab.until(() => tab.text("#push"), (t) => t !== "");
    check("web_info push when the person refused", allowed === "0", allowed);
    await tab.close();
    await chrome.send("Browser.setPermission", { permission: { name: "notifications" }, setting: "prompt", origin: pushOrigin });

    // --- a video made anew (request 41) ---
    tab = await chrome.open(base + "?mode=video");
    await tab.until(() => tab.text("#state"), (t) => t === "ready");
    const vready = await tab.until(() => tab.text("#vready"), (t) => t !== "");
    // 2 where the browser has an encoder of AAC (Chrome on macOS), 1 where
    // it has none (Chromium on Linux), which the test asks itself too
    const aac = await tab.run(`AudioEncoder.isConfigSupported({ codec: "mp4a.40.2", sampleRate: 48000, numberOfChannels: 2,
        bitrate: 128000 }).then((c) => c.supported === true, () => false)`).catch(() => false);
    check("web_video_ready: videos, and any sound where the browser makes AAC", vready === (aac ? "2" : "1"),
        `${vready}, AAC encoder ${aac}`);
    const vchooser = await chooseFile(tab, "#pickvideo");
    if (vchooser) {
        await tab.on("DOM.setFileInputFiles", { files: [`${site}/clip.mov`], backendNodeId: vchooser.backendNodeId });
        const made = await tab.until(() => tab.text("#made"), (t) => t !== "", 30000);
        const [ok, frames, plain, zero, steps] = made.split(" ");
        check("a video made anew", ok === "1", made);
        check("each frame through the program", Number(frames) === 45, made);
        check("nothing of the camera's notes in it", plain === "true" && zero === "true", made);
        check("its progress", Number(steps) > 5, made);
        // a frame in the middle, after the seek to it: at loadeddata a
        // browser without a GPU (the machines of CI) may have no picture
        // to draw yet
        const look = await tab.until(() => tab.run(`new Promise((done) => {
            const v = document.querySelector("#vid");
            const draw = () => {
                const c = document.createElement("canvas");
                c.width = v.videoWidth; c.height = v.videoHeight;
                const b = c.getContext("2d");
                b.drawImage(v, 0, 0);
                const at = (x, y) => [...b.getImageData(x, y, 1, 1).data].slice(0, 3).join(",");
                done(v.videoWidth + " " + v.videoHeight + " " + Math.round(v.duration * 10) + " " + at(v.videoWidth / 2, v.videoHeight / 2)
                    + " " + at(4, 4) + " " + at(4, v.videoHeight - 4));
            };
            const look = () => {
                v.addEventListener("seeked", draw, { once: true });
                v.currentTime = 0.75;
            };
            if (v.readyState >= 2) look(); else v.addEventListener("loadeddata", look, { once: true });
            v.addEventListener("error", () => done("error " + (v.error ? v.error.code + " " + v.error.message : "")));
            setTimeout(() => done("no picture " + v.readyState), 8000);
        })`), (t) => t !== "", 10000);
        // 160 lines, upright (the stored picture was turned): the darker half
        // at the top, the brighter at the bottom, red in the middle
        const [vw, vh, tenths, mid, top, bottom] = look.split(" ");
        const g = (rgb) => Number(rgb.split(",")[1]);
        const r = (rgb) => Number(rgb.split(",")[0]);
        check("upright, 120 by 160, 1.5 seconds", vw === "120" && vh === "160" && tenths === "15", look);
        check("red in the middle of the frames", r(mid) > 150 && g(mid) < 100, look);
        check("the picture turned upright", g(top) < 170 && g(bottom) > 170, look);
    } else {
        check("web_pick of a video opens the dialog", false);
    }

    // --- with its sound (request 54) ---
    // the click of the sound (decodeAudioData of the browser) and the
    // white frame (the browser's own player, which seeks) at 0.5 and 1.5
    // seconds: they were at 1 and 2 in the source, which begins at 500 ms
    const inStep = `(async () => {
        const bytes = await (await fetch("made.mp4")).arrayBuffer();
        const v = document.createElement("video");
        v.muted = true;
        v.src = URL.createObjectURL(new Blob([bytes], { type: "video/mp4" }));
        // no sound: "none"
        const sound = await new OfflineAudioContext(1, 48000, 48000).decodeAudioData(bytes.slice(0)).catch(() => null);
        const d = sound ? sound.getChannelData(0) : new Float32Array(0);
        const clicks = [];
        let last = -1e9;
        for (let i = 0; i < d.length; i++) {
            if (Math.abs(d[i]) > 0.09 && i - last > 4800) clicks.push((i / 48000).toFixed(3));
            if (Math.abs(d[i]) > 0.09) last = i;
        }
        if (v.readyState < 2) await new Promise((r) => v.addEventListener("loadeddata", r, { once: true }));
        const c = new OffscreenCanvas(8, 8), g = c.getContext("2d", { willReadFrequently: true });
        const white = [];
        for (const t of [0.46, 0.52, 0.58, 1.46, 1.52]) {
            v.currentTime = t;
            await new Promise((r) => v.addEventListener("seeked", r, { once: true }));
            g.drawImage(v, 0, 0, 8, 8);
            white.push(g.getImageData(4, 4, 1, 1).data[0] > 128 ? 1 : 0);
        }
        return (sound ? clicks.join(",") : "none") + " " + white.join("") + " " + v.duration.toFixed(2) + " "
            + (sound ? sound.duration.toFixed(2) : "none");
    })()`;
    for (const [round, file, how] of [[1, "sound.mp4", "AAC taken over"], [2, "opus.mp4", "Opus made anew as AAC"],
        [3, "sound.mov", "QuickTime of AVFoundation"]]) {
        const chooser = await chooseFile(tab, "#picksound");
        if (!chooser) {
            check("web_pick of a video with sound opens the dialog", false);
            break;
        }
        await tab.on("DOM.setFileInputFiles", { files: [`${site}/${file}`], backendNodeId: chooser.backendNodeId });
        const done = await tab.until(() => tab.text("#smade"), (t) => t.startsWith(round + " "), 30000);
        check(`a video with its sound (${how})`, done.startsWith(round + " 1 ") && done.endsWith(" 200"), done);
        const look = await chrome.open(base + "look.html");
        await look.until(() => look.run("document.readyState"), (t) => t === "complete");
        const step = await look.run(inStep).catch((e) => "error " + e.message);
        await look.close();
        const [clicks, white, vlen, slen] = step.split(" ");
        if (round === 2 && !aac) {
            // no encoder of AAC: the sound of Opus is left out
            check(`its picture, without its sound (${how})`, clicks === "none" && white === "01001" && vlen === "2.50", step);
            continue;
        }
        check(`its sound in step with its picture (${how})`, clicks === "0.500,1.500" && white === "01001", step);
        check(`from 500 ms to its end (${how})`, vlen === "2.50" && slen === "2.50", step);
    }
    await tab.close();

    // --- a video given in pieces (request 54) ---
    tab = await chrome.open(base + "?mode=feed");
    const fed = await tab.until(() => tab.text("#state"), (t) => t.startsWith("ready"), 20000);
    check("the video of 50 MB came to the program", fed === `ready 200 ${big.length}`, fed);
    const playing = (beyond) => tab.until(() => tab.run(`(() => {
        const v = document.querySelector("#fvid");
        if (v.paused) v.play().catch(() => {});
        return v.currentTime;
    })()`), (t) => t > beyond, 20000);
    const given = async () => (await tab.text("#given")).split(" ").map(Number);
    let at = await playing(0.5);
    let [asks, gave, highest] = await given();
    check("it plays after its first 1.5 MB", at > 0.5 && highest <= 1500000 && asks > 1, `${at} s, ${asks} asks, ${gave} bytes given up to ${highest}`);
    await click(tab, "#more");
    const jump = 45;
    await tab.run(`document.querySelector("#fvid").currentTime = ${jump}`);
    at = await playing(jump + 1.5);
    [asks, gave, highest] = await given();
    check("it goes on after a jump to three quarters", at > jump + 1.5 && at < jump + 10, `${at} s`);
    check("from bytes of the place of the jump, not all of them", highest >= big.length * 0.75 && gave < big.length / 2,
        `${gave} bytes given up to ${highest} of ${big.length}`);
    // the bytes of sound that Chrome decoded
    const sound = await tab.run(`(() => { const v = document.querySelector("#fvid");
        return v.error ? "error " + v.error.message : String(v.webkitAudioDecodedByteCount); })()`);
    check("with its sound", Number(sound) > 0, sound);
    await tab.close();

    // a file of QuickTime of AVFoundation, which has more in its boxes,
    // and one with its box moov at its end
    for (const [file, what] of [["sound.mov", "a file of QuickTime"], ["late.mp4", "a file with moov at its end"]]) {
        tab = await chrome.open(base + "?mode=feed&file=" + file);
        await tab.until(() => tab.text("#state"), (t) => t.startsWith("ready"), 20000);
        await click(tab, "#more");
        at = await playing(2);
        check(`${what} given in pieces plays`, at > 2, `${at} s`);
        await tab.close();
    }

    // --- the position (request 48) ---
    const origin = base.slice(0, -1);
    await chrome.send("Browser.grantPermissions", { permissions: ["geolocation"], origin });
    tab = await chrome.open("about:blank");
    await tab.on("Emulation.setGeolocationOverride", { latitude: 35.68123, longitude: 139.76712, accuracy: 15 });
    await tab.on("Page.navigate", { url: base + "?mode=position" });
    let pos = await tab.until(() => tab.text("#pos"), (t) => t !== "");
    check("a position", pos === "1 35.68123 139.76712 15", pos);
    await tab.close();
    tab = await chrome.open("about:blank");
    await tab.on("Emulation.setGeolocationOverride", {});
    await tab.on("Page.navigate", { url: base + "?mode=position" });
    pos = await tab.until(() => tab.text("#pos"), (t) => t !== "");
    check("no position within the time", pos.startsWith("0 "), pos);
    await tab.close();
    await chrome.send("Browser.setPermission", { permission: { name: "geolocation" }, setting: "denied", origin });
    tab = await chrome.open(base + "?mode=position");
    pos = await tab.until(() => tab.text("#pos"), (t) => t !== "");
    check("the person said no", pos.startsWith("-1 "), pos);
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
