// Run web_ws_test.al, made with --target=web, in deno with web/page.js and
// an echo server of WebSocket of its own:
//
//   deno run -A lib/tests/web_ws_check.js MODULE
//
// Passes when the program says that all its checks passed within 20 s.

import { start } from "../../web/page.js";

const [module] = Deno.args;
const server = Deno.serve({ hostname: "127.0.0.1", port: 0, onListen() {} }, (request) => {
    const { socket, response } = Deno.upgradeWebSocket(request);
    socket.binaryType = "arraybuffer";
    socket.onmessage = (event) => socket.send(event.data);
    return response;
});
let text = "";
const bytes = await Deno.readFile(module);
const done = new Promise((resolve) => {
    const print = (t) => {
        text += t;
        if (text.includes("checks of web_ws passed")) resolve();
    };
    start(bytes, { document: {}, print, args: [`ws://127.0.0.1:${server.addr.port}/echo`] });
});
const timeout = new Promise((resolve) => setTimeout(resolve, 20000, "timeout"));
const result = await Promise.race([done, timeout]);
await server.shutdown();
const m = text.match(/(\d+) of (\d+) checks of web_ws passed/);
if (result === "timeout" || !m || m[1] !== m[2]) {
    console.log(text + (result === "timeout" ? "FAIL: web_ws: no end within 20 s\n" : ""));
    Deno.exit(1);
}
console.log(`web_ws: ${m[1]} checks passed`);
Deno.exit(0);
