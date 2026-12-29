// page.js: start an alang program that uses lib/web.al in a web page
//
//   <script type="module">
//     import { start } from "./page.js";
//     start("app.wasm");
//   </script>
//
// The functions here are the `extern fn`s of lib/web.al.

import { load } from "./alang.js";
import { keyDrop, keyMac, keyMake } from "./keys.js";

// The shared memory between a program in a worker and its helper: the
// bytes of one answer, in pieces of this size.
const WORKER_ROOM = 64 + (1 << 20);

export class Page {
    constructor(document) {
        this.document = document;
        this.elements = new Map();      // number -> element
        this.numbers = new Map();       // element -> number
        this.next = 1;
        this.event = null;              // the event being handled
        this.target = null;             // and the element of its handler
        this.timers = new Map();        // number -> how to stop it
        this.nextTimer = 1;
        this.answer = "";               // the text of the answer being handled,
        this.answerBytes = null;        //   its bytes
        this.answerHeaders = null;      //   and its headers
        this.sockets = new Map();       // number -> WebSocket
        this.nextSocket = 1;
        this.message = null;            // the bytes of the message being handled
        this.data = null;               // the bytes that web_kept found
        this.database = null;           // a promise of the IndexedDB "alang"
        this.passkey = null;            // the AbortController of the passkey request that waits
        this.prf = null;                // the bytes of prf of the passkey being handled
        this.workers = new Map();       // number -> { worker, helper, status }
        this.nextWorker = 1;
    }

    number(element) {
        if (!element) return 0;
        let n = this.numbers.get(element);
        if (n === undefined) {
            n = this.next++;
            this.numbers.set(element, n);
            this.elements.set(n, element);
        }
        return n;
    }
    element(n) {
        const element = this.elements.get(n);
        if (!element) throw new Error("the program used " + n + " as an element, which it is not (any more)");
        return element;
    }
    forget(element) {
        for (const e of [element, ...element.querySelectorAll("*")]) {
            this.elements.delete(this.numbers.get(e));
            this.numbers.delete(e);
        }
    }

    // Call the handler f of the program.
    call(f, x) { this.app.exports.web_call(f, x); }

    // Ask for url (init as for fetch) and call f(status) with the answer:
    // 0 when there is none.
    request(url, init, f) {
        let asked;
        try {
            asked = fetch(url, init);
        } catch (error) {
            asked = Promise.reject(error);
        }
        asked.then(async (r) => [r.status, new Uint8Array(await r.arrayBuffer()), r.headers])
            .catch(() => [0, new Uint8Array(0), null])
            .then(([status, bytes, headers]) => {
                this.answer = new TextDecoder().decode(bytes);
                this.answerBytes = bytes;
                this.answerHeaders = headers;
                try {
                    this.call(f, status);
                } finally {
                    this.answer = "";
                    this.answerBytes = null;
                    this.answerHeaders = null;
                }
            });
    }

    // A request to the object store "bytes" of the IndexedDB "alang":
    // work(store) makes it; the promise gives its result once the
    // transaction is done.
    store(mode, work) {
        if (!this.database) {
            this.database = new Promise((resolve, reject) => {
                const open = indexedDB.open("alang", 1);
                open.onupgradeneeded = () => open.result.createObjectStore("bytes");
                open.onsuccess = () => resolve(open.result);
                open.onerror = () => reject(open.error);
            });
            this.database.catch(() => { this.database = null; });
        }
        return this.database.then((db) => new Promise((resolve, reject) => {
            const tx = db.transaction("bytes", mode);
            const request = work(tx.objectStore("bytes"));
            tx.oncomplete = () => resolve(request.result);
            tx.onerror = tx.onabort = () => reject(tx.error);
        }));
    }

    // A request of a passkey (navigator.credentials.create or get, with
    // the options of lib/passkey.al as JSON): f(1) with the answer as JSON
    // in web_answer, or f(0) with what went wrong ("NotAllowedError: ...").
    // A new request ends the one that waits (one at a time, as browsers
    // want it), whose f gets 0 and "AbortError: ...".
    passkeyRequest(create, options, autofill, f) {
        if (this.passkey) this.passkey.abort();
        const abort = new AbortController();
        this.passkey = abort;
        const done = (ok, text, prf = null) => {
            if (this.passkey === abort) this.passkey = null;
            this.answer = text;
            this.prf = prf;
            try {
                this.call(f, ok);
            } finally {
                this.answer = "";
                this.prf = null;
            }
        };
        Promise.resolve().then(() => {
            const PKC = globalThis.PublicKeyCredential;
            if (!PKC || !navigator.credentials) throw new DOMException("this browser has no passkeys (WebAuthn), or the page is not https", "NotSupportedError");
            const o = JSON.parse(options);
            const publicKey = create
                ? (PKC.parseCreationOptionsFromJSON ? PKC.parseCreationOptionsFromJSON(o) : passkeyCreation(o))
                : (PKC.parseRequestOptionsFromJSON ? PKC.parseRequestOptionsFromJSON(o) : passkeyRequestOptions(o));
            const request = { publicKey, signal: abort.signal };
            if (autofill) request.mediation = "conditional";
            return create ? navigator.credentials.create(request) : navigator.credentials.get(request);
        }).then((credential) => {
            if (!credential) throw new DOMException("no passkey", "NotAllowedError");
            done(1, JSON.stringify(passkeyJSON(credential)), passkeyPrf(credential));
        }, (error) => {
            done(0, (error && error.name ? error.name + ": " : "") + (error && error.message ? error.message : String(error)));
        });
    }

    // A program in a worker that may wait (web/worker.js), with its helper
    // (web/worker-host.js) and the shared memory between them, when the page
    // may have it.  f(w) is called for every message that it posts, and
    // once when it ends.
    startWorker(name, f) {
        let url;
        try {
            url = new URL(name, this.document.baseURI);
        } catch {
            return 0;
        }
        if (globalThis.location && url.origin !== globalThis.location.origin) return 0;
        const n = this.nextWorker++;
        const isolated = globalThis.crossOriginIsolated === true && typeof SharedArrayBuffer === "function";
        const sab = isolated ? new SharedArrayBuffer(WORKER_ROOM) : null;
        const w = { worker: null, helper: null, status: -1 };
        const end = (status) => {
            if (w.status !== -1) return;
            w.status = status;
            if (w.helper) w.helper.terminate();
            w.worker.terminate();
            this.call(f, n);
        };
        try {
            const channel = new MessageChannel();
            if (sab) {
                w.helper = new Worker(new URL("./worker-host.js", import.meta.url), { type: "module" });
                w.helper.postMessage({ start: true, sab, port: channel.port1 }, [channel.port1]);
                w.helper.onerror = (e) => {
                    console.error("the helper of a worker:", e.message);
                    end(-2);
                };
            }
            w.worker = new Worker(new URL("./worker.js", import.meta.url), { type: "module" });
            w.worker.postMessage({ start: true, sab, port: channel.port2, program: url.href,
                page: globalThis.location ? String(globalThis.location.href) : "" }, [channel.port2]);
        } catch (e) {
            console.error("web_worker:", e.message);
            if (w.helper) w.helper.terminate();
            return 0;
        }
        w.worker.onmessage = ({ data }) => {
            if (data.message) {
                this.message = data.message;
                try {
                    this.call(f, n);
                } finally {
                    this.message = null;
                }
            } else if ("end" in data) {
                end(Number(data.end));
            }
        };
        w.worker.onerror = (e) => {
            console.error("a worker:", e.message);
            end(-2);
        };
        this.workers.set(n, w);
        return n;
    }

    time() { return Math.round(performance.now()); }
    timer(begin) {
        const n = this.nextTimer++;
        this.timers.set(n, begin(n));
        return n;
    }

    // The place of the pointer in the element of the handler, 0 to 1 on
    // each side, times its size.
    place(side) {
        if (!this.event || this.event.clientX === undefined) return 0;
        const box = this.target.getBoundingClientRect();
        const across = side === "width";
        const at = across ? this.event.clientX - box.left : this.event.clientY - box.top;
        if (this.target.tagName !== "CANVAS" || box[side] === 0) return at;
        return at / box[side] * this.target[side];
    }

    functions() {
        const page = this;
        const el = (n) => page.element(n);
        const brush = (n) => el(n).getContext("2d");
        const check = (e) => e.type === "checkbox" || e.type === "radio";
        return {
            web_find: (selector) => page.number(page.document.querySelector(selector)),
            web_new: (tag) => page.number(page.document.createElement(tag)),
            web_add: (parent, e) => { el(parent).append(el(e)); },
            web_remove: (e) => {
                const element = el(e);
                element.remove();
                page.forget(element);
            },
            web_clear: (e) => {
                for (const child of el(e).children) page.forget(child);
                el(e).replaceChildren();
            },
            web_set_text: (e, text) => {
                for (const child of el(e).children) page.forget(child);
                el(e).textContent = text;
            },
            web_text: (e) => el(e).textContent,
            web_set_value: (e, value) => {
                if (check(el(e))) el(e).checked = value !== "";
                else el(e).value = value;
            },
            web_value: (e) => (check(el(e)) ? (el(e).checked ? "1" : "") : el(e).value ?? ""),
            web_set: (e, name, value) => el(e).setAttribute(name, value),
            web_get: (e, name) => el(e).getAttribute(name) ?? "",
            web_unset: (e, name) => el(e).removeAttribute(name),
            web_style: (e, name, value) => el(e).style.setProperty(name, value),
            web_class: (e, name, on) => { el(e).classList.toggle(name, on); },
            web_focus: (e) => el(e).focus(),

            web_on: (e, name, f) => {
                const element = el(e);
                element.addEventListener(name, (event) => {
                    const before = [page.event, page.target];
                    [page.event, page.target] = [event, element];
                    try {
                        page.call(f, page.number(element));
                    } finally {
                        [page.event, page.target] = before;
                    }
                });
            },
            web_key: () => (page.event && page.event.key) || "",
            web_x: () => page.place("width"),
            web_y: () => page.place("height"),
            web_buttons: () => (page.event && page.event.buttons) || 0,
            web_prevent: () => { if (page.event) page.event.preventDefault(); },

            web_after: (ms, f) => page.timer((n) => {
                const id = setTimeout(() => {
                    page.timers.delete(n);
                    page.call(f, page.time());
                }, ms);
                return () => clearTimeout(id);
            }),
            web_every: (ms, f) => page.timer(() => {
                const id = setInterval(() => page.call(f, page.time()), ms);
                return () => clearInterval(id);
            }),
            web_frame: (f) => page.timer((n) => {
                const id = requestAnimationFrame(() => {
                    page.timers.delete(n);
                    page.call(f, page.time());
                });
                return () => cancelAnimationFrame(id);
            }),
            web_stop: (timer) => {
                const stop = page.timers.get(timer);
                page.timers.delete(timer);
                if (stop) stop();
            },

            web_canvas: (e, width, height) => {
                el(e).width = width;
                el(e).height = height;
            },
            web_fill_rect: (e, x, y, w, h, color) => {
                const b = brush(e);
                b.fillStyle = color;
                b.fillRect(x, y, w, h);
            },
            web_fill_circle: (e, x, y, radius, color) => {
                const b = brush(e);
                b.fillStyle = color;
                b.beginPath();
                b.arc(x, y, radius, 0, 2 * Math.PI);
                b.fill();
            },
            web_line: (e, x1, y1, x2, y2, width, color) => {
                const b = brush(e);
                b.strokeStyle = color;
                b.lineWidth = width;
                b.lineCap = "round";
                b.beginPath();
                b.moveTo(x1, y1);
                b.lineTo(x2, y2);
                b.stroke();
            },
            web_draw_text: (e, text, x, y, font, color) => {
                const b = brush(e);
                b.font = font;
                b.fillStyle = color;
                b.fillText(text, x, y);
            },
            web_pixels: (e, rgba) => {
                const { width, height } = el(e);
                if (rgba.length !== width * height * 4) {
                    throw new Error(`web_pixels: ${rgba.length} bytes for a picture of ${width} times ${height} pixels`);
                }
                brush(e).putImageData(new ImageData(new Uint8ClampedArray(rgba), width, height), 0, 0);
            },

            web_load: (name) => {
                try { return localStorage.getItem(name) ?? ""; } catch { return ""; }
            },
            web_save: (name, text) => {
                try {
                    localStorage.setItem(name, text);
                    return true;
                } catch {
                    return false;
                }
            },
            web_url: () => (globalThis.location ? String(globalThis.location.href) : ""),
            web_fetch: (url, f) => page.request(url, {}, f),
            web_request: (method, url, headers, body, f) => {
                const init = { method, headers: {} };
                for (const line of headers.split("\n")) {
                    const colon = line.indexOf(":");
                    if (colon > 0) init.headers[line.slice(0, colon).trim()] = line.slice(colon + 1).trim();
                }
                // GET and HEAD carry no body (fetch refuses one)
                if (body.length > 0 && method !== "GET" && method !== "HEAD") init.body = body.slice();
                page.request(url, init, f);
            },
            web_answer: () => page.answer,
            web_answer_data: () => page.answerBytes ?? new Uint8Array(0),
            web_answer_header: (name) => (page.answerHeaders && page.answerHeaders.get(name)) ?? "",

            web_ws: (url, opened, got, closed) => {
                const n = page.nextSocket++;
                let ws;
                try {
                    ws = new WebSocket(url);
                } catch {
                    setTimeout(() => page.call(closed, n), 0);
                    return n;
                }
                ws.binaryType = "arraybuffer";
                page.sockets.set(n, ws);
                ws.onopen = () => page.call(opened, n);
                ws.onmessage = (event) => {
                    page.message = typeof event.data === "string"
                        ? new TextEncoder().encode(event.data) : new Uint8Array(event.data);
                    try {
                        page.call(got, n);
                    } finally {
                        page.message = null;
                    }
                };
                ws.onclose = () => {
                    page.sockets.delete(n);
                    page.call(closed, n);
                };
                return n;
            },
            web_ws_send: (n, data) => {
                const ws = page.sockets.get(n);
                if (!ws || ws.readyState !== WebSocket.OPEN) return false;
                ws.send(data.slice());
                return true;
            },
            web_ws_waiting: (n) => (page.sockets.get(n) || { bufferedAmount: 0 }).bufferedAmount,
            web_ws_close: (n) => {
                const ws = page.sockets.get(n);
                if (ws) ws.close();
            },
            web_message: () => page.message,

            web_keep: (name, data, f) => {
                const bytes = data.slice();
                page.store("readwrite", (s) => s.put(bytes, name)).then(() => 1, () => 0)
                    .then((ok) => page.call(f, ok));
            },
            web_kept: (name, f) => {
                page.store("readonly", (s) => s.get(name))
                    .then((v) => (v === undefined ? null : new Uint8Array(v)), () => null)
                    .then((bytes) => {
                        page.data = bytes;
                        try {
                            page.call(f, bytes ? bytes.length : -1);
                        } finally {
                            page.data = null;
                        }
                    });
            },
            web_data: () => page.data,
            web_drop: (name, f) => {
                page.store("readwrite", (s) => s.delete(name)).then(() => 1, () => 0)
                    .then((ok) => page.call(f, ok));
            },
            web_passkey_create: (options, f) => page.passkeyRequest(true, options, false, f),
            web_passkey_get: (options, autofill, f) => page.passkeyRequest(false, options, autofill, f),
            web_passkey_cancel: () => { if (page.passkey) page.passkey.abort(); },
            web_passkey_prf: (out) => {
                const prf = page.prf;
                if (!prf || out.length < prf.first.length) return 0;
                out.set(prf.first);
                if (prf.second && out.length >= prf.first.length + prf.second.length) {
                    out.set(prf.second, prf.first.length);
                    return prf.first.length + prf.second.length;
                }
                return prf.first.length;
            },
            web_key_make: (name, f) => {
                keyMake(name).then((r) => r, () => -5).then((r) => page.call(f, r));
            },
            web_key_mac: (name, data, f) => {
                keyMac(name, data.slice()).then((mac) => mac, () => undefined).then((mac) => {
                    page.data = mac || null;
                    try {
                        page.call(f, mac ? 32 : mac === null ? 0 : -5);
                    } finally {
                        page.data = null;
                    }
                });
            },
            web_key_drop: (name, f) => {
                keyDrop(name).then((r) => r, () => -5).then((r) => page.call(f, r));
            },
            web_passkey_ready: (f) => {
                const PKC = globalThis.PublicKeyCredential;
                const ask = (fn) => (PKC && PKC[fn] ? PKC[fn]().then((yes) => yes, () => false) : Promise.resolve(false));
                Promise.all([ask("isUserVerifyingPlatformAuthenticatorAvailable"), ask("isConditionalMediationAvailable")])
                    .then(([platform, autofill]) => {
                        const there = PKC && globalThis.navigator && navigator.credentials ? 1 : 0;
                        page.call(f, there ? 1 | (platform ? 2 : 0) | (autofill ? 4 : 0) : 0);
                    });
            },
            web_worker: (name, f) => page.startWorker(name, f),
            web_post: (n, data) => {
                const w = page.workers.get(n);
                if (!w || w.status !== -1) return false;
                if (w.helper) w.helper.postMessage({ message: data.slice() });
                return w.helper !== null;
            },
            web_worker_status: (n) => {
                const w = page.workers.get(n);
                return w ? w.status : -3;
            },
            web_worker_stop: (n) => {
                const w = page.workers.get(n);
                if (!w || w.status !== -1) return;
                w.status = 137;
                if (w.helper) w.helper.terminate();
                w.worker.terminate();
            },
            web_isolated: () => globalThis.crossOriginIsolated === true,
            web_persist: (f) => {
                const storage = globalThis.navigator && navigator.storage;
                (storage && storage.persist ? storage.persist() : Promise.resolve(false))
                    .then((yes) => yes, () => false)
                    .then((yes) => page.call(f, yes ? 1 : 0));
            },
        };
    }
}

// --- passkeys: the JSON of WebAuthn Level 3, for browsers that do not
// read and write it themselves (parseCreationOptionsFromJSON, toJSON) ---

function fromB64u(text) {
    const b64 = text.replace(/-/g, "+").replace(/_/g, "/");
    const bin = atob(b64 + "=".repeat((4 - (b64.length % 4)) % 4));
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return bytes.buffer;
}

function toB64u(buffer) {
    const bytes = new Uint8Array(buffer);
    let bin = "";
    for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
    return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

const passkeyList = (list) => (list || []).map((c) => ({ ...c, id: fromB64u(c.id) }));

// The values of the extension prf (WebAuthn Level 3, "prf"): eval.first,
// eval.second and those of evalByCredential, from base64url to bytes.
function prfValues(values) {
    const out = { first: fromB64u(values.first) };
    if (values.second !== undefined) out.second = fromB64u(values.second);
    return out;
}

function passkeyExtensions(extensions) {
    if (!extensions || !extensions.prf) return extensions;
    const prf = { ...extensions.prf };
    if (prf.eval) prf.eval = prfValues(prf.eval);
    if (prf.evalByCredential) {
        prf.evalByCredential = Object.fromEntries(Object.entries(prf.evalByCredential).map(([id, v]) => [id, prfValues(v)]));
    }
    return { ...extensions, prf };
}

function passkeyCreation(o) {
    const out = {
        ...o,
        challenge: fromB64u(o.challenge),
        user: { ...o.user, id: fromB64u(o.user.id) },
        excludeCredentials: passkeyList(o.excludeCredentials),
    };
    if (o.extensions) out.extensions = passkeyExtensions(o.extensions);
    return out;
}

function passkeyRequestOptions(o) {
    const out = { ...o, challenge: fromB64u(o.challenge), allowCredentials: passkeyList(o.allowCredentials) };
    if (o.extensions) out.extensions = passkeyExtensions(o.extensions);
    return out;
}

// The bytes of prf that a credential gives: { first, second } or null.
function passkeyPrf(c) {
    let results;
    try {
        results = c.getClientExtensionResults().prf;
    } catch {
        return null;
    }
    const r = results && results.results;
    if (!r || !r.first) return null;
    return { first: new Uint8Array(r.first), second: r.second ? new Uint8Array(r.second) : null };
}

// The results of the extensions as JSON: the bytes of prf as base64url.
function extensionsJSON(results) {
    const out = { ...results };
    if (results.prf) {
        out.prf = { ...results.prf };
        if (results.prf.results) {
            out.prf.results = { first: toB64u(results.prf.results.first) };
            if (results.prf.results.second) out.prf.results.second = toB64u(results.prf.results.second);
        }
    }
    return out;
}

// RegistrationResponseJSON or AuthenticationResponseJSON of a credential.
function passkeyJSON(c) {
    if (typeof c.toJSON === "function") {
        try {
            return c.toJSON();
        } catch {
            // as below
        }
    }
    const r = c.response;
    const response = { clientDataJSON: toB64u(r.clientDataJSON) };
    if (r.attestationObject) {
        response.attestationObject = toB64u(r.attestationObject);
        if (typeof r.getTransports === "function") response.transports = r.getTransports();
    } else {
        response.authenticatorData = toB64u(r.authenticatorData);
        response.signature = toB64u(r.signature);
        if (r.userHandle) response.userHandle = toB64u(r.userHandle);
    }
    return {
        id: c.id,
        rawId: toB64u(c.rawId),
        type: c.type,
        authenticatorAttachment: c.authenticatorAttachment ?? undefined,
        response,
        clientExtensionResults: typeof c.getClientExtensionResults === "function" ? extensionsJSON(c.getClientExtensionResults()) : {},
    };
}

// The functions of lib/web.al for a program that another file starts:
// { host, ready }, two of the options of joinGraph in graph.js.  host may
// have functions for `extern fn`s of the program's own.
export function pageOptions(host = {}, doc = document) {
    const page = new Page(doc);
    return {
        host: { ...page.functions(), ...host },
        ready: (app) => {
            page.app = app;
            app.page = page;
        },
    };
}

// Load the program at source, run its main and return its App (see
// alang.js).  The options are those of load(); host may have functions for
// `extern fn`s of the program's own.
export async function start(source, options = {}) {
    const page = new Page(options.document || document);
    const app = await load(source, { ...options, host: { ...page.functions(), ...options.host } });
    page.app = app;
    app.page = page;
    app.run(...(options.args || []));
    return app;
}
