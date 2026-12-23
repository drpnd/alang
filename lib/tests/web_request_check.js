// Run web_request_test.al, made with --target=web, in deno with
// web/page.js and the server of net_serve.js:
//
//   deno run -A lib/tests/web_request_check.js MODULE
//
// Passes when the program says that all its checks passed within 20 s.

import { start } from "../../web/page.js";
import { serve } from "./net_serve.js";

const [module] = Deno.args;
const server = serve(0);
let text = "";
const bytes = await Deno.readFile(module);
const done = new Promise((resolve) => {
    const print = (t) => {
        text += t;
        if (text.includes("checks of web_request passed")) resolve();
    };
    start(bytes, { document: {}, print, args: [`http://127.0.0.1:${server.addr.port}`] });
});
const timeout = new Promise((resolve) => setTimeout(resolve, 20000, "timeout"));
const result = await Promise.race([done, timeout]);
await server.shutdown();
const m = text.match(/(\d+) of (\d+) checks of web_request passed/);
if (result === "timeout" || !m || m[1] !== m[2]) {
    console.log(text + (result === "timeout" ? "FAIL: web_request: no end within 20 s\n" : ""));
    Deno.exit(1);
}
console.log(`web_request: ${m[1]} checks passed`);
Deno.exit(0);
