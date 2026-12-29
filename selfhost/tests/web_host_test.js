// The values between alang and JavaScript (web/alang.js), with the module
// made from web_host.al:
//
//   deno run -A selfhost/tests/web_host_test.js web_host.wasm

import { App, Exit, load, MemoryFiles } from "../../web/alang.js";

let checks = 0, failed = 0;
const show = (v) => JSON.stringify(v, (_, x) => typeof x === "bigint" ? x + "n" : ArrayBuffer.isView(x) ? [x.constructor.name, ...x] : x);
function same(name, got, want) {
    checks++;
    if (show(got) !== show(want)) {
        failed++;
        console.log(`FAIL: ${name}: got ${show(got)}, expected ${show(want)}`);
    }
}
function throws(name, f, text) {
    checks++;
    try {
        f();
        console.log(`FAIL: ${name}: no exception`);
    } catch (e) {
        if (String(e).includes(text)) return;
        console.log(`FAIL: ${name}: ${e}`);
    }
    failed++;
}

const module = await WebAssembly.compile(Deno.readFileSync(Deno.args[0]));
let seen = null;
let text = "", errors = "";
const host = {
    h_ints: (...all) => show(all),
    h_floats: (a, b) => a + b,
    h_f32: (a) => a,
    h_bool: (a) => { seen = a; return a; },
    h_upper: (s) => s.toUpperCase(),
    h_i8: (v) => v, h_u8: (v) => v, h_i32: (v) => v, h_u32: (v) => v, h_i64: (v) => v,
    h_sum(xs, ys, zs) {
        seen = [xs.constructor.name, ys.constructor.name, zs.constructor.name, xs.length, ys.length, zs.length, String(ys[ys.length - 1])];
        return [...xs, ...zs].reduce((a, b) => a + b, 0);
    },
    h_double: (xs) => { xs.forEach((x, i) => { xs[i] = x * 2; }); },
    h_range: (n) => Array.from({ length: n }, (_, i) => i - 1),
    h_call(f, x) { return this.exports.call(f, x) + 1; },
    h_nothing: () => 5,
};
const options = { host, name: "test", print: (t, fd) => { fd === 2 ? errors += t : text += t; } };
const app = await load(module, options);
const x = app.exports;

same("whole numbers to JavaScript", x.ints(), '[-5,250,-300,65000,-70000,4000000000,"9007199254740993n","18446744073709551615n"]');
same("floats", x.floats(0.1, 2), 0.10000000149011612 + 2 + 0.10000000149011612);
same("true", [x.truth(true), seen], [false, true]);
same("false", [x.truth(0), seen], [true, false]);
same("strings", x.shout("grüße \u{1f600}"), "GRÜSSE \u{1f600}!");
same("an empty string", x.shout(""), "!");
same("results are cut", x.narrow(-200), -200);
same("as", text, "56\n56\n-200\n4294967096\n");
text = "";
same("arguments are cut", x.e_small(200, 300, 40000, 70000, 2 ** 31, -1), -56 + 44 - 25536 + 4464 - 2 ** 31 + 2 ** 32 - 1);
text = "";
same("u64", x.e_u64(2n ** 64n - 1n), 2n ** 64n - 1n);
same("i64 from a BigInt", x.narrow(-(2n ** 63n)), -(2n ** 63n));
same("i64 from a fraction", x.narrow(3.9), 3);
text = "";
same("slices", x.slices(), 0.5 + 1.25 + 2 + 255);
same("a slice of JavaScript is the memory of the program", text, "2\n-4\n6\n");
same("slice types", seen, ["Float32Array", "BigInt64Array", "Uint8Array", 0, 1, 0, "10"]);
const data = new Float64Array([1, 2, 3]);
same("a slice result", x.scale(data, 2), new Float64Array([4, 6]));
same("the argument has the changes", data, new Float64Array([2, 4, 6]));
same("a plain array", x.scale([1, 2], 3), new Float64Array([6]));
same("a slice from JavaScript", x.total(5), -1 + 0 + 1 + 2 + 3);
same("an empty slice from JavaScript", x.total(0), 0);
same("globals stay", [x.count(), x.count()], [1, 2]);
same("a closure through JavaScript", x.back(21), 143);
same("a coroutine", x.slow_coro(), 123);

// lent slices are given back: the memory does not grow
const before = app.memory.buffer.byteLength;
const large = new Float64Array(100000);
for (let i = 0; i < 2000; i++) x.scale(large, 1);
checks++;
if (app.memory.buffer.byteLength > before + 4 * large.byteLength) {
    failed++;
    console.log(`FAIL: the memory grew from ${before} to ${app.memory.buffer.byteLength}`);
}

text = "";
same("main", app.run("one", "zwölf"), 7);
same("its output", text, "test\none\nzwölf\ngrüße\n");

const second = await load(module, options);
text = "";
same("exit in a call", second.exports.leave(300), undefined);
same("the status", [second.status, text], [44, "leaving"]);
same("nothing runs after it", second.exports.count(), undefined);
const third = await load(module, options);
same("an index outside", [third.exports.out_of_range(4), third.status], [undefined, 101]);
same("its message", errors.replace(/^.*web_host\.al:\d+/, "web_host.al"), "web_host.al: index 4 out of range for length 4\n");

checks++;
try {
    await load(module, { host: { ...host, h_upper: undefined } });
    failed++;
    console.log("FAIL: a missing function of the host is not noticed");
} catch (e) {
    same("a missing function of the host", e.message, "the program calls functions that the option host does not have: h_upper");
}

// files in memory
const files = new MemoryFiles({ "a.txt": "hello" });
const buffer = new Uint8Array(8);
same("no such file", files.open("b.txt", 0), -2);
let fd = files.open("a.txt", 2);
same("read", [files.read(fd, buffer), new TextDecoder().decode(buffer.subarray(0, 5)), files.read(fd, buffer)], [5, "hello", 0]);
same("seek", [files.seek(fd, -2, 2), files.read(fd, buffer), files.seek(fd, 0, 1), files.seek(fd, -9, 0)], [3, 2, 5, -22]);
same("write", [files.seek(fd, 1, 0), files.write(fd, new TextEncoder().encode("EL")), files.text("a.txt")], [1, 2, "hELlo"]);
same("write behind the end", [files.seek(fd, 7, 0), files.write(fd, new Uint8Array([33])), [...files.get("a.txt")]],
    [7, 1, [104, 69, 76, 108, 111, 0, 0, 33]]);
same("close", [files.close(fd), files.close(fd), files.read(fd, buffer), files.write(fd, buffer)], [0, -9, -9, -9]);
fd = files.create("c", 420);
same("create", [files.write(fd, new Uint8Array(100000)), files.get("c").length, files.names()], [100000, 100000, ["a.txt", "c"]]);
same("unlink", [files.unlink("c"), files.unlink("c")], [0, -2]);
same("a path is plain", [files.open("/a.txt", 0) > 0, files.open("./x/../a.txt", 0) > 0], [true, true]);

// directories, renames, new files and locks of MemoryFiles
const dirs = new MemoryFiles({ "d/x": "1", "d/y": "22" });
same("mkdir", [dirs.mkdir("e", 493), dirs.mkdir("e", 493), dirs.mkdir("d", 493), dirs.mkdir("f/g", 493)], [0, -17, -17, -2]);
same("create_new", [dirs.create_new("d/x", 420), dirs.create_new("e", 420), dirs.create_new("d/z", 420) > 0], [-17, -17, true]);
same("rename over a file", [dirs.rename("d/y", "d/x"), dirs.text("d/x"), dirs.get("d/y")], [0, "22", undefined]);
same("rename of nothing", [dirs.rename("d/none", "d/q"), dirs.rename("d/x", "e")], [-2, -21]);
same("rename of a folder", [dirs.rename("d", "e"), dirs.text("e/x"), dirs.isDir("d"), dirs.rename("e", "e/in")],
    [0, "22", false, -22]);
same("rmdir", [dirs.rmdir("e"), dirs.unlink("e"), dirs.rmdir("e/x"), dirs.mkdir("h", 493), dirs.rmdir("h"), dirs.rmdir("h")],
    [-39, -21, -20, 0, 0, -2]);
const room = new Uint8Array(64);
fd = dirs.open("e", 0);
const listed = [];
for (let n = dirs.readdir(fd, room); n > 0; n = dirs.readdir(fd, room)) {
    for (let at = 0; at < n; at += room[at + 16] | (room[at + 17] << 8)) {
        let end = at + 19;
        while (room[end] !== 0) end++;
        listed.push(new TextDecoder().decode(room.subarray(at + 19, end)) + "/" + room[at + 18]);
    }
}
same("readdir", [listed.join(" "), dirs.open("e", 1), dirs.readdir(fd, new Uint8Array(8))], ["x/8 z/8", -21, 0]);
const l1 = dirs.open("e/x", 0), l2 = dirs.open("e/x", 0);
same("flock", [dirs.flock(l1, 6), dirs.flock(l2, 6), dirs.flock(l2, 5), dirs.flock(l1, 8), dirs.flock(l2, 6)],
    [0, -11, -11, 0, 0]);
same("a lock ends with close", [dirs.close(l2), dirs.flock(l1, 6)], [0, 0]);
same("the classes", [typeof App, new Exit(3).status], ["function", 3]);

console.log(`${checks - failed} of ${checks} checks passed`);
Deno.exit(failed === 0 ? 0 : 1);
