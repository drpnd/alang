// The alang playground: compile a program in the page and run it here or
// on a dfvmd daemon (web/dfvm.js does the work).

import { Tools, ProgramError, local, connect } from "./dfvm.js";

// The example programs; build.sh copies them and the libraries of lib/.
const PROGRAMS = {
    "primes.al": { title: "Prime numbers", args: "100" },
    "mandelbrot.al": { title: "Mandelbrot set" },
    "pipeline.al": { title: "Pipeline of coroutines" },
    "graph.al": { title: "Dataflow graph", args: "10" },
    "words.al": { title: "Count words", stdin: "the quick brown fox\njumps over\nthe lazy dog\n" },
    "json.al": { title: "Use a library" },
    "endless.al": { title: "Run until stopped" },
};

const $ = (id) => document.getElementById(id);
const source = $("source"), lines = $("lines"), output = $("output"), state = $("state");

async function text(name) {
    const answer = await fetch(name);
    if (!answer.ok) throw new Error("cannot load " + name + ": " + answer.status);
    return answer.text();
}

// --- the editor ---

let bad = new Set();        // the lines that the compiler complained about

function number() {
    const n = source.value.split("\n").length;
    lines.replaceChildren();
    for (let i = 1; i <= n; i++) {
        const line = document.createElement("span");
        line.textContent = i + "\n";
        if (bad.has(i)) line.className = "bad";
        lines.append(line);
    }
    lines.scrollTop = source.scrollTop;
}

source.addEventListener("input", () => {
    bad = new Set();
    number();
});
source.addEventListener("scroll", () => { lines.scrollTop = source.scrollTop; });
source.addEventListener("keydown", (e) => {
    // Tab indents; after Escape it leaves the editor as everywhere else
    if (e.key === "Escape") source.leave = true;
    else if (e.key === "Tab" && !e.shiftKey && !source.leave) {
        e.preventDefault();
        source.setRangeText("    ", source.selectionStart, source.selectionEnd, "end");
        source.dispatchEvent(new Event("input"));
    } else source.leave = false;
});

async function open(name) {
    const { args = "", stdin = "" } = PROGRAMS[name];
    source.value = await text("programs/" + name);
    source.scrollTop = 0;
    $("args").value = args;
    $("stdin").value = stdin;
    bad = new Set();
    number();
    if (!busy) {
        clear();
        say("");
    }
}

// --- the result ---

function say(message, isBad = false) {
    state.textContent = message;
    state.className = isBad ? "bad" : "";
}

let written = [], frame = 0;

// Output comes in many small pieces: put them into the page once a frame.
function print(piece, fd) {
    written.push([piece, fd]);
    frame ||= requestAnimationFrame(draw);
}
function draw() {
    frame = 0;
    const atEnd = output.scrollHeight - output.scrollTop - output.clientHeight < 40;
    const all = document.createDocumentFragment();
    for (let i = 0; i < written.length;) {
        const fd = written[i][1];
        let piece = "";
        while (i < written.length && written[i][1] === fd) piece += written[i++][0];
        const part = document.createElement("span");
        part.textContent = piece;
        if (fd === 2) part.className = "err";
        all.append(part);
    }
    written = [];
    output.append(all);
    if (atEnd) output.scrollTop = output.scrollHeight;
}

function clear() {
    cancelAnimationFrame(frame);
    written = [];
    frame = 0;
    output.replaceChildren();
    $("assembly").textContent = "";
}

function show(tab) {
    for (const name of ["output", "assembly"]) {
        $(name).hidden = name !== tab;
        $("tab-" + name).setAttribute("aria-selected", String(name === tab));
    }
}
$("tab-output").addEventListener("click", () => show("output"));
$("tab-assembly").addEventListener("click", () => show("assembly"));

// --- the host ---

const tools = new Tools();
const page = local(tools);
let daemon = null;

$("where").addEventListener("change", () => {
    $("daemon").hidden = $("where").value === "page" || daemon !== null;
    say($("where").value === "daemon" && !daemon ? "Enter the token from ~/.dfvmd/token" : "");
});
$("daemon").addEventListener("submit", async (e) => {
    e.preventDefault();
    say("Connecting…");
    try {
        daemon = await connect($("url").value, $("token").value);
        $("daemon").hidden = true;
        say("Connected: " + describe(daemon));
    } catch (error) {
        daemon = null;
        say(error instanceof TypeError ? "No answer from " + $("url").value : error.message, true);
    }
});

function describe(host) {
    const { system, processor } = host.info;
    return host === page ? "WebAssembly" : "daemon, " + system + " " + processor;
}

// --- run ---

let run = null, busy = false;

const ENDS = {
    crash: (r) => "Crashed: " + r.detail,
    time: () => "Stopped: out of time",
    output: () => "Stopped: more than 4 MB of output",
    stopped: () => "Stopped",
};

async function start() {
    if (busy) return run?.stop();
    const host = $("where").value === "page" ? page : daemon;
    if (!host) return say("Connect to a daemon first", true);
    busy = true;
    $("run").textContent = "Stop";
    $("run").classList.add("stop");
    clear();
    bad = new Set();
    show("output");
    say("Compiling…");
    try {
        const begin = performance.now();
        const assembly = await tools.compile(source.value, { imports: text });
        $("assembly").textContent = assembly;
        const program = await host.load(assembly);
        const ready = Math.round(performance.now() - begin);
        say("Running…");
        const args = $("args").value.split(/\s+/).filter((a) => a !== "");
        run = program.run(args, { stdin: $("stdin").value, print, maxOutput: 4e6 });
        const r = await run.result;
        say((r.reason === "exit" ? "Status " + r.status : ENDS[r.reason](r))
            + " · " + r.ms + " ms · compiled in " + ready + " ms · " + describe(host), r.reason === "crash");
    } catch (e) {
        if (e instanceof ProgramError) {
            for (const [, n] of e.messages.matchAll(/line (\d+)/g)) bad.add(Number(n));
            print(e.messages + "\n", 2);
            say("The program does not compile", true);
        } else if (e instanceof TypeError && host !== page) {
            say("The daemon does not answer", true);
        } else say(e.message, true);
    }
    cancelAnimationFrame(frame);
    draw();
    number();
    run = null;
    busy = false;
    $("run").textContent = "Run";
    $("run").classList.remove("stop");
}

$("run").addEventListener("click", start);
document.addEventListener("keydown", (e) => {
    if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) {
        e.preventDefault();
        if (!busy) start();
    }
});

for (const [name, { title }] of Object.entries(PROGRAMS)) $("programs").add(new Option(title, name));
$("programs").addEventListener("change", () => open($("programs").value).catch((e) => say(e.message, true)));
open("primes.al").catch((e) => say(e.message, true));
