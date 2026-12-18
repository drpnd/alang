// page.js: start an alang program that uses lib/web.al in a web page
//
//   <script type="module">
//     import { start } from "./page.js";
//     start("app.wasm");
//   </script>
//
// The functions here are the `extern fn`s of lib/web.al.

import { load } from "./alang.js";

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
        this.answer = "";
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
            web_fetch: (url, f) => {
                fetch(url).then(async (r) => [r.status, await r.text()]).catch(() => [0, ""])
                    .then(([status, text]) => {
                        page.answer = text;
                        page.call(f, status);
                        page.answer = "";
                    });
            },
            web_answer: () => page.answer,
        };
    }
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
