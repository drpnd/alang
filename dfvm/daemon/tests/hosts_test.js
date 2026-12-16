// The same programs on both hosts of web/dfvm.js, in this process as
// WebAssembly and on a daemon as machine code:
//
//   deno run -A hosts_test.js FOLDER [URL TOKEN]
//
// FOLDER has the files of web/ with parser.wasm and dfvm-as.wasm.

const [folder, url, token] = Deno.args;
const { Tools, ProgramError, local, connect } = await import("file://" + await Deno.realPath(folder) + "/dfvm.js");

let passed = 0;
const failed = [];
function check(name, ok, info) {
    if (ok) passed++;
    else {
        failed.push(name);
        console.log("FAIL", name, JSON.stringify(info)?.slice(0, 400));
    }
}
async function error(f) {
    try { await f(); } catch (e) { return e; }
    return null;
}

const tools = new Tools();
const read = (name) => Deno.readTextFile(new URL("../../../" + name, import.meta.url));
const PROGRAMS = {
    hello: `fn main() (r: i32) { __print_str_ln("hello") mut r = 7 }`,
    args: `fn main(argc: i32, argv: i64) (r: i32) {
    let i: i64 = 0
    while i < argc { __print_str_ln(__mem_load(argv + i * 8)) mut i = i + 1 }
    mut r = 0
}`,
    cat: `fn main() (r: i32) {
    let p: i64 = __malloc(65536)
    let n: i64 = __os_read(0, p, 65536)
    let e: i64 = 0
    while n > 0 { mut e = __os_write(1, p, n) mut n = __os_read(0, p, 65536) }
    mut r = 0
}`,
    both: `fn main() (r: i32) {
    let e: i64 = __os_write(1, "out\\n", 4)
    mut e = __os_write(2, "err\\n", 4)
    mut r = 300
}`,
    bytes: `fn main() (r: i32) {
    let e: i64 = __os_write(1, "a\\xFF\\xC3\\xA4\\xC3", 5)
    mut r = 0
}`,
    sum: `fn main() (r: i32) {
    let s: i64 = 0
    for i in 0..1000000 { mut s = s + i * i }
    println(s)
    println(1.5 * 2.25)
    mut r = 0
}`,
    coroutine: `coro count(n: i64) (r: stream<i32>) {
    let i: i64 = 0
    while i < n { yield i mut i = i + 1 }
}
fn main() (r: i32) {
    let c: i64 = __coro_create(count, 3)
    let k: i64 = 0
    while k < 3 { println(__coro_resume(c)) mut k = k + 1 }
    mut r = 0
}`,
    json: `import "lib/buf.al"
import "lib/json.al"
fn main() (r: i32) {
    let b: i64 = __malloc(32)
    let e: i64 = buf_init(b, 64)
    mut e = json_put_cstr(b, "a \\"b\\"")
    mut e = buf_byte(b, 10)
    mut e = __os_write(1, buf_ptr(b), buf_len(b))
    mut r = 0
}`,
    crash: `fn main() (r: i32) { __print_str_ln("before") let a: [i64] = make([i64], 2) let i: i64 = 5 println(a[i]) mut r = 0 }`,
    loop: `fn main() (r: i32) { __print_str_ln("begin") let i: i64 = 0 while 1 == 1 { mut i = i + 1 } mut r = 0 }`,
    flood: `fn main() (r: i32) { while 1 == 1 { __print_str_ln("0123456789") } mut r = 0 }`,
};

const texts = {};
for (const [name, source] of Object.entries(PROGRAMS)) texts[name] = await tools.compile(source, { imports: read });

// what the tools say about programs that are wrong
let e = await error(() => tools.compile("fn main() (r: i32) {\n    let g: i64 = h(1)\n    break\n}\n"));
check("compile_error", e instanceof ProgramError && /break outside of a loop/.test(e.messages), e?.messages);
e = await error(() => tools.compile(PROGRAMS.json));
check("import_error", e instanceof ProgramError, String(e));

const hosts = [["page", local(tools)]];
if (url) hosts.push(["daemon", await connect(url, token)]);
const results = {};
for (const [h, host] of hosts) {
    const is = (name, ok, info) => check(h + "_" + name, ok, info);
    const programs = {};
    for (const name of Object.keys(texts)) programs[name] = await host.load(texts[name]);
    const run = (name, args, options) => programs[name].run(args, options).result;

    e = await error(() => host.load(".func main\n    push_i64 1\n    nonsense 3\n.end\n"));
    is("load_error", e instanceof ProgramError && /program:3/.test(e.messages.replaceAll(" ", "")), e?.messages);
    results[h] = [e?.messages];

    let r = await run("hello");
    is("hello", r.status === 7 && r.reason === "exit" && r.out === "hello\n" && r.err === "" && r.ms >= 0, r);
    r = await run("args", ["", "a b", "ä&+%41", "日本 😀", 5]);
    is("args", r.out === "program\n\na b\nä&+%41\n日本 😀\n5\n" && r.status === 0, r);
    const big = "ÄÖ 日本語 😀\n".repeat(20000);
    r = await run("cat", [], { stdin: big });
    is("stdin_text", r.out === big, r.out.length);
    const bytes = new Uint8Array(200000).map((_, i) => i * 7 + (i >> 8));
    const parts = [];
    r = await run("cat", [], { stdin: bytes, write: (b, fd) => parts.push(...b) });
    is("stdin_bytes", parts.length === bytes.length && bytes.every((b, i) => b === parts[i]) && r.out === undefined, parts.length);
    const seen = [];
    r = await run("both", [], { print: (text, fd) => seen.push(fd + text) });
    is("print", seen.sort().join() === "1out\n,2err\n" && r.status === 300 % 256, [seen, r]);
    r = await run("bytes");
    is("bytes", r.out === "a�ä�", r);
    for (const name of ["sum", "coroutine", "json"]) {
        r = await run(name);
        is(name, r.status === 0 && r.out !== "", r);
        results[h].push(r.out);
    }
    r = await run("crash");
    is("crash", r.status !== 0 && r.out.startsWith("before\n"), r);
    const begun = Promise.withResolvers();
    const loop = programs.loop.run([], { print: begun.resolve });
    await begun.promise;
    const from = Date.now();
    loop.stop();
    loop.stop();
    r = await loop.result;
    is("stop", r.reason === "stopped" && r.status === null && Date.now() - from < 2000, r);
    // behind the first start of the program, which may take macOS longer
    // than this limit
    r = await run("loop", [], { seconds: 1 });
    is("time", r.reason === "time" && r.status === null && r.out === "begin\n" && r.ms > 900 && r.ms < 3000, r);
    const early = programs.loop.run();
    early.stop();
    is("stop_early", (await early.result).reason === "stopped");
    r = await run("flood", [], { maxOutput: 1 << 20 });
    is("output", r.reason === "output" && r.out.length > 900000 && r.out.length <= 1 << 20 && r.out.startsWith("0123456789\n0123"), [r.reason, r.out.length]);
    const many = await Promise.all(Array.from({ length: 6 }, (_, i) => run("cat", [], { stdin: "n" + i })));
    is("many", many.every((r, i) => r.out === "n" + i), many);
}
if (url) {
    check("same", JSON.stringify(results.page) === JSON.stringify(results.daemon), results);
    e = await error(() => connect(url, "wrong"));
    check("wrong_token", /token/.test(e?.message), String(e));
    // a program that the daemon has lost is sent again
    const daemon = await connect(url + "/v1/", token + "\n");
    const p = await daemon.load(texts.hello);
    await (await daemon.ask("DELETE", "/v1/programs/" + p.id)).body.cancel();
    check("lost", (await p.run().result).status === 7);
}

// a program that the page calls, and that calls the page
const text = await tools.compile(`extern fn show(s: string, n: i64)
export fn twice(n: i64) (r: i64) { show("twice", n) mut r = n * 2 }
fn main() (r: i32) { show("main", 1) mut r = 0 }`);
const calls = [];
const app = await (await local(tools).load(text)).app({ host: { show: (s, n) => { calls.push(s + n); } } });
app.run();
check("app", app.exports.twice(21) === 42 && calls.join() === "main1,twice21", calls);

console.log(`dfvm.js: ${passed} checks passed, ${failed.length} failed`);
Deno.exit(failed.length ? 1 : 0);
