// Serve the browser test of lib/web.al that web_test.sh writes into a
// folder: its files, and at /echo a WebSocket that sends every message
// back as it came.  Only on 127.0.0.1.
//
//   deno run -A lib/tests/web_serve.js FOLDER [PORT]     (PORT: 8000)

const [folder, port = "8000"] = Deno.args;
if (!folder) {
    console.error("usage: deno run -A lib/tests/web_serve.js FOLDER [PORT]");
    Deno.exit(2);
}
const TYPES = { html: "text/html", js: "text/javascript", wasm: "application/wasm", txt: "text/plain" };

Deno.serve({ hostname: "127.0.0.1", port: Number(port) }, async (request) => {
    const url = new URL(request.url);
    if (url.pathname === "/echo") {
        const { socket, response } = Deno.upgradeWebSocket(request);
        socket.binaryType = "arraybuffer";
        socket.onmessage = (event) => socket.send(event.data);
        return response;
    }
    let path = decodeURIComponent(url.pathname);
    if (path.endsWith("/")) path += "index.html";
    if (path.split("/").includes("..")) return new Response("no", { status: 403 });
    try {
        const body = await Deno.readFile(folder + path);
        const type = TYPES[path.split(".").pop()] || "application/octet-stream";
        return new Response(body, { headers: { "content-type": type } });
    } catch {
        return new Response("not found", { status: 404 });
    }
});
