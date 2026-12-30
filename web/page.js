// page.js: start an alang program that uses lib/web.al in a web page
//
//   <script type="module">
//     import { start } from "./page.js";
//     start("app.wasm");
//   </script>
//
// The functions here are the `extern fn`s of lib/web.al.

import { load } from "./alang.js";

// The parts that only some programs use are modules of their own, loaded
// at their first use (keys.js, media.js, video.js): the page of a program
// that makes no keys and takes no pictures, files or video needs only
// alang.js and page.js.  A part that did not come is asked for again at
// its next use.
const parts = new Map();
const part = (name) => {
    let p = parts.get(name);
    if (!p) {
        p = import(`./${name}.js`);
        p.catch(() => parts.delete(name));
        parts.set(name, p);
    }
    return p;
};
let mediaHere = null;           // media.js once it came, for the functions that do not wait
const media = () => part("media").then((m) => (mediaHere = m));

// A file of the person, as an item of web_picked_info: { kind: 1 picture,
// 2 video, 3 another file, width, height, bytes, ms, file }; the sizes of
// pictures and the lengths of videos come from media.js.
const plainItem = (file) => ({
    kind: file.type.startsWith("image/") ? 1 : file.type.startsWith("video/") ? 2 : 3,
    width: 0, height: 0, bytes: file.size, ms: 0, file,
});
const itemsOf = (files) => (files.length === 0 ? Promise.resolve([])
    : media().then((m) => Promise.all(files.map(m.describe)), () => files.map(plainItem)));

// The files that the person chooses in an element input of type file:
// accept is "image/*", "video/*", both, or what web_file_pick was given;
// capture asks for the camera.  The input is clicked now, in the click of
// the person that the browser wants for it.  Gives the items, [] when the
// person gave up.
function chooseFiles(doc, accept, most, capture) {
    return new Promise((done) => {
        const input = doc.createElement("input");
        input.type = "file";
        input.accept = accept;
        input.multiple = most !== 1;
        if (capture) input.setAttribute("capture", "environment");
        input.style.display = "none";
        doc.body.append(input);
        let over = false;
        const end = (files) => {
            if (over) return;
            over = true;
            input.remove();
            done(itemsOf([...files].slice(0, most > 0 ? most : undefined)));
        };
        input.addEventListener("change", () => end(input.files || []));
        input.addEventListener("cancel", () => end([]));
        input.click();
    });
}

// The video of an element no longer comes from the program
// (web_video_from).
function stopFeed(video) {
    video.alangFrom = null;
    if (video.alangFeed) video.alangFeed.close();
    video.alangFeed = null;
}

const acceptOf = (what) => (what === 1 ? "image/*" : what === 2 ? "video/*" : "image/*,video/*");

// The addresses of the scripts that the page starts (workers, the service
// worker), through the policy "alang" of Trusted Types where the browser
// has them: a page whose policy says require-trusted-types-for 'script'
// allows it with trusted-types alang.  It makes addresses only of scripts
// of the folder of page.js.
let policy;
export function scriptAddress(url) {
    if (policy === undefined) {
        policy = null;
        const types = globalThis.trustedTypes;
        if (types && types.createPolicy) {
            const folder = new URL("./", import.meta.url);
            try {
                policy = types.createPolicy("alang", {
                    createScriptURL: (text) => {
                        const u = new URL(text, folder);
                        if (u.origin !== folder.origin || !u.pathname.startsWith(folder.pathname) || !u.pathname.endsWith(".js")) {
                            throw new TypeError("not a script of alang: " + text);
                        }
                        return u.href;
                    },
                });
            } catch (e) {
                // a policy that does not allow the name: the address as it is
                console.error("page.js: the policy alang of Trusted Types:", e && e.message ? e.message : e);
            }
        }
    }
    return policy ? policy.createScriptURL(String(url)) : url;
}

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
        this.picked = [];               // what web_pick, web_take, web_file_pick and a drop gave
        this.saves = new Map();         // number -> a save of web_file_save
        this.nextSave = 1;
        this.piece = null;              // the bytes that web_file_piece gave
        this.position = null;           // the reading of web_position
        this.frameFn = 0;               // web_video_frames, web_on_progress
        this.progressFn = 0;
        this.frame = null;              // the frame being handled: { rgba, width, height }
        this.making = null;             // the video being made: { stopped }
        this.picture = null;            // the ImageBitmap that web_picture_open gave
        this.workers = new Map();       // number -> { worker, helper, status }
        this.nextWorker = 1;
        this.apps = new Map();          // name -> the handler of web_on_app
        this.watched = new Set();       // the events of the page that are watched
        this.steps = [];                // the names of web_forward, the last on top
    }

    // Call the handler of web_on_app(name, f) with x, when there is one.
    fireApp(name, x, answer = "") {
        const f = this.apps.get(name);
        if (!f) return;
        this.answer = answer;
        try {
            this.call(f, x);
        } finally {
            this.answer = "";
        }
    }

    // The kind of the way to the network: 0 none, 1 Wi-Fi, 2 cellular, 3
    // wired, 4 another (or one that the browser does not name), as
    // ios_network.
    networkKind() {
        if (globalThis.navigator && navigator.onLine === false) return 0;
        const type = globalThis.navigator && navigator.connection && navigator.connection.type;
        return { wifi: 1, cellular: 2, ethernet: 3 }[type] ?? 4;
    }

    // Start what makes the event name.
    watch(name) {
        if (this.watched.has(name)) return;
        this.watched.add(name);
        const doc = this.document;
        const win = globalThis;
        if (name === "active" || name === "background") {
            if (this.watched.has("active") && this.watched.has("background")) return;
            doc.addEventListener("visibilitychange", () => {
                this.fireApp(doc.visibilityState === "visible" ? "active" : "background", 0);
            });
            // one listener for both
            this.watched.add("active");
            this.watched.add("background");
        } else if (name === "leave") {
            win.addEventListener("pagehide", (e) => this.fireApp("leave", e.persisted ? 1 : 0));
        } else if (name === "network") {
            // once for each change, which a browser may tell twice
            // (offline, and a change of navigator.connection)
            let last = -1;
            const changed = () => {
                const kind = this.networkKind();
                if (kind === last) return;
                last = kind;
                this.fireApp("network", kind);
            };
            win.addEventListener("online", changed);
            win.addEventListener("offline", changed);
            if (globalThis.navigator && navigator.connection && navigator.connection.addEventListener) {
                navigator.connection.addEventListener("change", changed);
            }
            setTimeout(changed, 0);
        } else if (name === "back") {
            win.addEventListener("popstate", (e) => {
                const depth = e.state && e.state.alang ? e.state.alang : 0;
                // each step that back took away, the last first
                while (this.steps.length > depth) this.fireApp("back", this.steps.length - 1, this.steps.pop());
            });
        }
    }

    // What stands behind the # of the address, taken out of it without a
    // new step; back to a step that had it takes it out again.
    clearHash() {
        const win = this.document.defaultView || globalThis;
        const href = win.location ? String(win.location.href) : "";
        const at = href.indexOf("#");
        if (at < 0) return;
        const hash = href.slice(at);
        win.history.replaceState(win.history.state, "", href.slice(0, at));
        if (!this.hashes) {
            this.hashes = new Set();
            win.addEventListener("popstate", () => {
                const now = String(win.location.href);
                const i = now.indexOf("#");
                if (i >= 0 && this.hashes.has(now.slice(i))) win.history.replaceState(win.history.state, "", now.slice(0, i));
            });
        }
        this.hashes.add(hash);
    }

    // A step that back takes away (history.pushState).
    forward(name) {
        this.steps.push(name);
        globalThis.history.pushState({ alang: this.steps.length }, "");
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
                w.helper = new Worker(scriptAddress(new URL("./worker-host.js", import.meta.url)), { type: "module" });
                w.helper.postMessage({ start: true, sab, port: channel.port1 }, [channel.port1]);
                w.helper.onerror = (e) => {
                    console.error("the helper of a worker:", e.message);
                    end(-2);
                };
            }
            w.worker = new Worker(scriptAddress(new URL("./worker.js", import.meta.url)), { type: "module" });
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

    // A file saved: f(k) asks the program for the piece k of its bytes,
    // which it gives with web_file_piece in that call (none, or an empty
    // one: the end); then f(-1) when the file is saved, f(-2) when not.
    // Where the browser lets a page choose a place (showSaveFilePicker),
    // the pieces go to the disk one by one; elsewhere they are a download.
    save(name, type, f) {
        const ask = (k) => {
            this.piece = null;
            this.call(f, k);
            const piece = this.piece;
            this.piece = null;
            return piece && piece.length > 0 ? piece : null;
        };
        const end = (ok) => setTimeout(() => this.call(f, ok ? -1 : -2), 0);
        const picker = globalThis.showSaveFilePicker;
        if (picker) {
            picker({ suggestedName: name }).then(async (handle) => {
                const out = await handle.createWritable();
                for (let k = 0; ; k++) {
                    const piece = ask(k);
                    if (!piece) break;
                    await out.write(piece);
                }
                await out.close();
                end(true);
            }, () => end(false)).catch(() => end(false));
            return;
        }
        // a download of the pieces (the browser keeps them in a Blob,
        // outside the memory of the program)
        try {
            const pieces = [];
            for (let k = 0; ; k++) {
                const piece = ask(k);
                if (!piece) break;
                pieces.push(new Blob([piece]));
            }
            const a = this.document.createElement("a");
            a.href = URL.createObjectURL(new Blob(pieces, { type: type || "application/octet-stream" }));
            a.download = name;
            a.style.display = "none";
            this.document.body.append(a);
            a.click();
            a.remove();
            setTimeout(() => URL.revokeObjectURL(a.href), 60000);
            end(true);
        } catch {
            end(false);
        }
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
            web_add_before: (parent, e, next) => { el(parent).insertBefore(el(e), next ? el(next) : null); },
            web_scroll_at: (e) => el(e).scrollTop,
            web_scroll_room: (e) => Math.max(0, el(e).scrollHeight - el(e).clientHeight),
            web_scroll_to: (e, y) => { el(e).scrollTop = y; },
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
                    if (event.type === "drop" && event.dataTransfer) {
                        // the files that were dropped, as those of web_file_pick
                        page.picked = [...event.dataTransfer.files].map(plainItem);
                    }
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
            web_held: () => {
                const ev = page.event;
                if (!ev) return 0;
                // the return that ends a word of an input method comes with
                // keyCode 229 in Safari, after compositionend
                const composing = ev.isComposing === true || ev.keyCode === 229;
                return (ev.shiftKey ? 1 : 0) | (ev.ctrlKey ? 2 : 0) | (ev.altKey ? 4 : 0) | (ev.metaKey ? 8 : 0)
                    | (composing ? 16 : 0);
            },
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
                part("keys").then((k) => k.keyMake(name)).then((r) => r, () => -5).then((r) => page.call(f, r));
            },
            web_key_mac: (name, data, f) => {
                const bytes = data.slice();
                part("keys").then((k) => k.keyMac(name, bytes)).then((mac) => mac, () => undefined).then((mac) => {
                    page.data = mac || null;
                    try {
                        page.call(f, mac ? 32 : mac === null ? 0 : -5);
                    } finally {
                        page.data = null;
                    }
                });
            },
            web_key_drop: (name, f) => {
                part("keys").then((k) => k.keyDrop(name)).then((r) => r, () => -5).then((r) => page.call(f, r));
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
            web_on_app: (name, f) => {
                if (f === 0) {
                    page.apps.delete(name);
                    return;
                }
                page.apps.set(name, f);
                page.watch(name);
            },
            web_forward: (name) => page.forward(name),
            web_hash_clear: () => page.clearHash(),
            web_info: (name) => pageInfo(name),
            web_copy: (text, f) => {
                const clipboard = globalThis.navigator && navigator.clipboard;
                (clipboard && clipboard.writeText ? clipboard.writeText(text) : Promise.reject(new Error("no clipboard")))
                    .then(() => 1, () => 0)
                    .then((ok) => page.call(f, ok));
            },
            web_camera: (e, facing, f) => {
                const video = el(e);
                const devices = globalThis.navigator && navigator.mediaDevices;
                const fail = (error) => {
                    page.answer = (error && error.name ? error.name + ": " : "") + (error && error.message ? error.message : String(error));
                    try {
                        page.call(f, 0);
                    } finally {
                        page.answer = "";
                    }
                };
                if (!devices || !devices.getUserMedia) {
                    setTimeout(() => fail(new DOMException("this browser has no camera here (a page that is not https)", "NotSupportedError")), 0);
                    return;
                }
                // media.js reads the frames (web_camera_read)
                media()
                    .then(() => devices.getUserMedia({ video: facing ? { facingMode: facing } : true, audio: false }))
                    .then(async (stream) => {
                        video.muted = true;
                        video.playsInline = true;
                        video.srcObject = stream;
                        await video.play();
                    })
                    .then(() => page.call(f, 1), fail);
            },
            web_camera_read: (e, width, height, rgba) => {
                const video = el(e);
                if (!mediaHere || !video.srcObject || video.readyState < 2 || width <= 0 || height <= 0
                    || rgba.length !== width * height * 4) return false;
                rgba.set(mediaHere.pointsOf(video, width, height));
                return true;
            },
            web_camera_stop: (e) => {
                const video = el(e);
                if (video.srcObject) {
                    for (const track of video.srcObject.getTracks()) track.stop();
                    video.srcObject = null;
                }
            },
            web_pick: (what, most, f) => {
                chooseFiles(page.document, acceptOf(what), most, false).then((items) => {
                    page.picked = items;
                    page.call(f, items.length);
                });
            },
            web_take: (what, f) => {
                chooseFiles(page.document, acceptOf(what), 1, true).then((items) => {
                    page.picked = items;
                    page.call(f, items.length);
                });
            },
            web_picked_info: (i, out) => {
                const item = page.picked[i];
                if (!item || out.length < 5) return false;
                out.set([item.kind, item.width, item.height, item.bytes, item.ms].map(BigInt));
                return true;
            },
            web_picture_open: (i, most, f) => {
                const item = page.picked[i];
                (item ? Promise.all([item.file.arrayBuffer(), media()]).then(([b, m]) => m.openPicture(new Uint8Array(b), most))
                    : Promise.resolve(null))
                    .catch(() => null)
                    .then((bitmap) => {
                        if (page.picture) page.picture.close();
                        page.picture = bitmap;
                        page.call(f, bitmap ? 1 : 0);
                    });
            },
            web_picture_read: (data, most, f) => {
                const bytes = data.slice();
                media().then((m) => m.openPicture(bytes, most)).catch(() => null).then((bitmap) => {
                    if (page.picture) page.picture.close();
                    page.picture = bitmap;
                    page.call(f, bitmap ? 1 : 0);
                });
            },
            web_picture_width: () => (page.picture ? page.picture.width : 0),
            web_picture_height: () => (page.picture ? page.picture.height : 0),
            web_picture_rgba: (out) => {
                const p = page.picture;
                // a picture is there only through media.js
                if (!p || !mediaHere || out.length !== p.width * p.height * 4) return false;
                out.set(mediaHere.pointsOf(p, p.width, p.height));
                return true;
            },
            web_jpeg: (rgba, width, height, quality, f) => {
                const ok = width > 0 && height > 0 && rgba.length === width * height * 4;
                const points = ok ? rgba.slice() : null;
                (ok ? media().then((m) => m.jpegOf(points, width, height, quality)) : Promise.resolve(null))
                    .catch(() => null)
                    .then((bytes) => {
                        page.data = bytes;
                        try {
                            page.call(f, bytes ? 1 : 0);
                        } finally {
                            page.data = null;
                        }
                    });
            },
            web_set_picture: (e, data) => {
                const img = el(e);
                const bytes = data.slice();
                const shown = (img.alangShown || 0) + 1;
                img.alangShown = shown;
                const show = (head) => {
                    if (img.alangAddress) URL.revokeObjectURL(img.alangAddress);
                    img.alangAddress = URL.createObjectURL(new Blob([bytes], { type: head ? head.type : "image/jpeg" }));
                    img.src = img.alangAddress;
                };
                // media.js knows the kind of the picture: now when it is
                // here, else when it came, and then only the last picture
                // given to the element is shown
                const headOf = (m) => m.pictureHead(bytes.subarray(0, 1 << 16));
                if (mediaHere) show(headOf(mediaHere));
                else media().then(headOf, () => null).then((head) => { if (img.alangShown === shown) show(head); });
            },
            web_push_register: (key, f) => {
                const sw = globalThis.navigator && navigator.serviceWorker;
                let ended = false;
                const fail = (error) => {
                    if (ended) return;
                    ended = true;
                    page.answer = (error && error.name ? error.name + ": " : "") + (error && error.message ? error.message : String(error));
                    try {
                        page.call(f, 0);
                    } finally {
                        page.answer = "";
                    }
                };
                if (!sw) {
                    setTimeout(() => fail(new DOMException("no service worker here", "NotSupportedError")), 0);
                    return;
                }
                // serviceWorker.ready never comes for a page that registered
                // no service worker, or whose service worker could not be
                // installed: f(0) when there has been none for five seconds,
                // or none has started in thirty (one that is installed,
                // fetching the files of its release, may take that long)
                let ready = false, none = 0, tries = 0;
                const watch = setInterval(() => {
                    if (ready || ended) {
                        clearInterval(watch);
                        return;
                    }
                    tries++;
                    Promise.resolve(sw.getRegistration()).then((reg) => {
                        none = reg ? 0 : none + 1;
                        if (ready || ended) return;
                        if (none >= 5) {
                            clearInterval(watch);
                            fail(new DOMException("no service worker is registered for this page", "InvalidStateError"));
                        } else if (tries >= 30) {
                            clearInterval(watch);
                            fail(new DOMException("the service worker of this page did not start", "TimeoutError"));
                        }
                    }, () => {});
                }, 1000);
                sw.ready.then((reg) => {
                    ready = true;
                    clearInterval(watch);
                    if (ended) return null;
                    return reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: fromB64u(key) });
                }).then((sub) => {
                    if (ended || !sub) return;
                    ended = true;
                    page.answer = JSON.stringify(sub.toJSON());
                    try {
                        page.call(f, 1);
                    } finally {
                        page.answer = "";
                    }
                }, fail);
            },
            web_push_drop: (f) => {
                const sw = globalThis.navigator && navigator.serviceWorker;
                (sw ? sw.ready.then((reg) => reg.pushManager.getSubscription()) : Promise.resolve(null))
                    .then((sub) => (sub ? sub.unsubscribe() : true))
                    .then((ok) => (ok ? 1 : 0), () => 0)
                    .then((ok) => page.call(f, ok));
            },
            web_notify_allow: (f) => {
                const N = globalThis.Notification;
                (N ? Promise.resolve(N.requestPermission()) : Promise.resolve("denied"))
                    .then((p) => (p === "granted" ? 1 : 0), () => 0)
                    .then((ok) => page.call(f, ok));
            },
            web_notify: (id, title, text) => {
                const sw = globalThis.navigator && navigator.serviceWorker;
                const options = { body: text, tag: id || undefined };
                (sw ? sw.ready.then((reg) => reg.showNotification(title, options))
                    : Promise.resolve(new Notification(title, options))).catch(() => {});
            },
            web_notify_drop: (id) => {
                const sw = globalThis.navigator && navigator.serviceWorker;
                if (sw) {
                    sw.ready.then((reg) => reg.getNotifications(id ? { tag: id } : {}))
                        .then((list) => list.forEach((n) => n.close()), () => {});
                }
            },
            web_badge: (n) => {
                const nav = globalThis.navigator;
                if (n > 0 && nav && nav.setAppBadge) nav.setAppBadge(n).catch(() => {});
                else if (nav && nav.clearAppBadge) nav.clearAppBadge().catch(() => {});
            },
            web_file_pick: (accept, most, f) => {
                chooseFiles(page.document, accept, most, false).then((items) => {
                    page.picked = items;
                    page.call(f, items.length);
                });
            },
            web_file_name: (i) => (page.picked[i] ? page.picked[i].file.name : ""),
            web_file_size: (i) => (page.picked[i] ? page.picked[i].file.size : -1),
            web_file_read: (i, at, buf, f) => {
                const item = page.picked[i];
                // the place of buf in the memory of the program: it stays
                // there when the memory grows
                const p = buf.byteOffset, room = buf.length;
                (item && at >= 0 ? item.file.slice(at, at + room).arrayBuffer() : Promise.reject(new Error("no file")))
                    .then((b) => {
                        const bytes = new Uint8Array(b);
                        page.app.bytes(p, bytes.length).set(bytes);
                        page.call(f, bytes.length);
                    }, () => page.call(f, -1));
            },
            web_file_save: (name, type, f) => page.save(name, type, f),
            web_file_piece: (data) => {
                page.piece = data.slice();
                return true;
            },
            web_share: (text, f) => {
                const nav = globalThis.navigator;
                if (!nav || !nav.share) {
                    setTimeout(() => page.call(f, -1), 0);
                    return;
                }
                nav.share({ text }).then(() => 1, () => 0).then((r) => page.call(f, r));
            },
            web_open: (url) => {
                try {
                    const u = new URL(url, page.document.baseURI);
                    if (u.protocol !== "https:" && u.protocol !== "http:" && u.protocol !== "mailto:") return false;
                    globalThis.open(u.href, "_blank", "noopener,noreferrer");
                    return true;
                } catch {
                    return false;
                }
            },
            web_position: (ms, f) => {
                const geo = globalThis.navigator && navigator.geolocation;
                if (!geo) {
                    setTimeout(() => page.call(f, -1), 0);
                    return;
                }
                geo.getCurrentPosition((p) => {
                    page.position = [p.coords.latitude, p.coords.longitude, p.coords.accuracy,
                        Math.max(0, (Date.now() - p.timestamp) / 1000), 0];
                    page.call(f, 1);
                }, (e) => page.call(f, e && e.code === 1 ? -1 : 0),
                { timeout: Math.max(0, ms), maximumAge: 0, enableHighAccuracy: true });
            },
            web_position_read: (out) => {
                if (!page.position || out.length < 5) return false;
                out.set(page.position);
                return true;
            },
            web_worker_files: (n) => {
                const w = page.workers.get(n);
                if (!w || w.status !== -1 || !w.helper) return false;
                w.helper.postMessage({ files: page.picked.map((item) => item.file) });
                return true;
            },
            web_video_ready: (f) => {
                part("video").then((v) => v.videoReady(), () => 0).then((level) => page.call(f, level));
            },
            web_video_frames: (f) => { page.frameFn = f; },
            web_on_progress: (f) => { page.progressFn = f; },
            web_frame_width: () => (page.frame ? page.frame.width : 0),
            web_frame_height: () => (page.frame ? page.frame.height : 0),
            web_frame_read: (out) => {
                if (!page.frame || out.length !== page.frame.rgba.length) return false;
                out.set(page.frame.rgba);
                return true;
            },
            web_frame_write: (data) => {
                if (!page.frame || data.length !== page.frame.rgba.length) return false;
                page.frame.rgba.set(data);
                return true;
            },
            web_video_stop: () => { if (page.making) page.making.stopped = true; },
            web_video_make: (i, fromMs, toMs, lines, sound, mostBytes, f) => {
                const item = page.picked[i];
                if (!item || page.making) {
                    setTimeout(() => page.call(f, 0), 0);
                    return;
                }
                const making = { stopped: false };
                page.making = making;
                const frame = page.frameFn ? (ms, rgba, width, height) => {
                    page.frame = { rgba, width, height };
                    try {
                        page.call(page.frameFn, ms);
                    } finally {
                        page.frame = null;
                    }
                } : null;
                const progress = (k) => { if (page.progressFn) page.call(page.progressFn, k); };
                Promise.all([item.file.arrayBuffer(), part("video")])
                    .then(([b, v]) => v.makeVideo(new Uint8Array(b), fromMs, toMs, lines, sound, mostBytes, frame, progress,
                        () => making.stopped))
                    .catch((e) => {
                        console.error("web_video_make:", e);
                        return null;
                    })
                    .then((bytes) => {
                        page.making = null;
                        page.data = bytes;
                        try {
                            page.call(f, bytes ? 1 : 0);
                        } finally {
                            page.data = null;
                        }
                    });
            },
            web_set_video: (e, data) => {
                const video = el(e);
                stopFeed(video);
                if (video.alangAddress) URL.revokeObjectURL(video.alangAddress);
                video.alangAddress = URL.createObjectURL(new Blob([data.slice()], { type: "video/mp4" }));
                video.src = video.alangAddress;
            },
            web_video_from: (e, size, f) => {
                const video = el(e);
                stopFeed(video);
                if (video.alangAddress) URL.revokeObjectURL(video.alangAddress);
                video.alangAddress = null;
                const mine = {};
                video.alangFrom = mine;
                part("video").then((v) => {
                    if (video.alangFrom === mine) video.alangFeed = new v.VideoFeed(video, size, (at) => page.call(f, at));
                }, (error) => {
                    console.error("web_video_from:", error);
                    if (video.alangFrom === mine) page.call(f, -1);
                });
            },
            web_video_give: (e, at, data) => {
                const feed = el(e).alangFeed;
                if (feed) feed.give(at, data.slice());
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

// What the browser says of the person and the page (web_info): the
// languages in the person's order, the region, the hours of a clock, the
// time zone, whether the page has shared memory, runs from the home
// screen, has what it kept deleted after a week, and can have pushes.
export function pageInfo(name) {
    const nav = globalThis.navigator || {};
    try {
        switch (name) {
        case "languages":
            return (nav.languages && nav.languages.length ? nav.languages : [nav.language || ""]).join(" ");
        case "region": {
            const locale = new Intl.Locale(nav.language || "en");
            return (locale.maximize ? locale.maximize() : locale).region || "";
        }
        case "hours": {
            const cycle = new Intl.DateTimeFormat(nav.language || undefined, { hour: "numeric" }).resolvedOptions().hourCycle;
            return cycle === "h11" || cycle === "h12" ? "12" : "24";
        }
        case "zone": return Intl.DateTimeFormat().resolvedOptions().timeZone || "";
        case "isolated": return globalThis.crossOriginIsolated === true ? "1" : "";
        case "standalone": {
            // from the home screen, or as an app of its own; "" in a worker
            const media = globalThis.matchMedia;
            if (!media) return "";
            const own = ["standalone", "fullscreen", "minimal-ui", "window-controls-overlay"]
                .some((mode) => media(`(display-mode: ${mode})`).matches);
            return own || nav.standalone === true ? "1" : "0";
        }
        case "push": {
            // whether pushes can come: "1" where the browser has them and
            // the person allowed notifications, "ask" where they were not
            // asked yet, "0" where they refused or the browser has none
            // (Safari of an iPhone in a tab: only from the home screen)
            if (!globalThis.PushManager || !(nav.serviceWorker || globalThis.registration)) return "0";
            const permission = globalThis.Notification ? globalThis.Notification.permission : "default";
            return permission === "granted" ? "1" : permission === "denied" ? "0" : "ask";
        }
        case "evicts": {
            // Safari and the browsers of iOS (WebKit) delete what a site
            // kept after seven days of use without a visit, but for a page
            // from the home screen, which counts its own days
            const agent = nav.userAgent || "";
            return /AppleWebKit\//.test(agent) && !/Chrome\/|Chromium\/|Android/.test(agent) ? "1" : "0";
        }
        default: return "";
        }
    } catch {
        return "";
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
