// A small server for the tests of requests and WebSocket (lib/web.al in
// deno, lib/ios.al in the simulator):
//
//   POST /echo       201, the body in capitals, and a header x-got with
//                    the method and the request's x-token and content-type
//   GET /bytes       1000 bytes, 0 to 255 again and again
//   DELETE /item/N   204 without a body, x-got with the method and the path
//   /ws              a WebSocket that sends every message back
//   anything else    404, "no"
//
//   deno run -A lib/tests/net_serve.js PORT     prints "listening PORT"
//
// or serve(port) from another module (port 0: any free one).

export function serve(port) {
    return Deno.serve({ hostname: "127.0.0.1", port, onListen() {} }, async (request) => {
        const url = new URL(request.url);
        if (url.pathname === "/ws" && request.headers.get("upgrade")) {
            const { socket, response } = Deno.upgradeWebSocket(request);
            socket.binaryType = "arraybuffer";
            socket.onmessage = (event) => socket.send(event.data);
            return response;
        }
        if (url.pathname === "/echo" && request.method === "POST") {
            const text = await request.text();
            return new Response(text.toUpperCase(), {
                status: 201,
                headers: { "x-got": `POST ${request.headers.get("x-token")} ${request.headers.get("content-type")}` },
            });
        }
        if (url.pathname === "/bytes" && request.method === "GET") {
            const bytes = new Uint8Array(1000);
            for (let i = 0; i < 1000; i++) bytes[i] = i % 256;
            return new Response(bytes, { headers: { "content-type": "application/octet-stream" } });
        }
        if (url.pathname.startsWith("/item/") && request.method === "DELETE") {
            return new Response(null, { status: 204, headers: { "x-got": `DELETE ${url.pathname}` } });
        }
        return new Response("no", { status: 404 });
    });
}

if (import.meta.main) {
    const server = serve(Number(Deno.args[0] || 0));
    console.log(`listening ${server.addr.port}`);
}
