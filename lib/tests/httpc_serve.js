// lib/tests/httpc_serve.js PORT CERT KEY [PLAIN]: an HTTPS server of deno
// (hyper: HTTP/2 and HTTP/1.1 by ALPN) for lib/tests/httpc_check.py, and
// with PLAIN the same in plain HTTP/1.1 at that port.
//   GET  /hello             "hello"
//   POST /echo              the body back; x-echo: the request's x-echo,
//                           x-protocol: the version of HTTP
//   GET  /big?n=N           N bytes (i * 7 + (i >> 8)) & 255
//   GET  /slow?ms=M&id=I    after M ms: "slow I"
//   GET  /many-headers?n=N  N headers x-h-K of 100 bytes each
//   GET  /status?code=C     an empty answer of status C
//   GET  /stream?n=N        N pieces of 1000 bytes, as a stream (chunks in
//                           HTTP/1.1)
//   GET  /reset             a body that breaks: RST_STREAM in HTTP/2
//   GET  /quit              ends the server after the answer
const [port, certFile, keyFile, plain] = Deno.args;
const cert = Deno.readTextFileSync(certFile);
const key = Deno.readTextFileSync(keyFile);
const ac = new AbortController();
const handler = async (req) => {
    const url = new URL(req.url);
    const q = url.searchParams;
    const proto = req.headers.get("x-protocol-check") ?? "";
    if (url.pathname === "/hello") return new Response("hello");
    if (url.pathname === "/echo") {
        const body = new Uint8Array(await req.arrayBuffer());
        return new Response(body, { headers: { "x-echo": req.headers.get("x-echo") ?? "", "x-length": String(body.length) } });
    }
    if (url.pathname === "/big") {
        const n = Number(q.get("n"));
        const b = new Uint8Array(n);
        for (let i = 0; i < n; i++) b[i] = (i * 7 + (i >> 8)) & 255;
        return new Response(b);
    }
    if (url.pathname === "/slow") {
        await new Promise((r) => setTimeout(r, Number(q.get("ms"))));
        return new Response("slow " + q.get("id"));
    }
    if (url.pathname === "/many-headers") {
        const h = new Headers();
        for (let i = 0; i < Number(q.get("n")); i++) h.set("x-h-" + i, String(i).padStart(100, "v"));
        return new Response("headers", { headers: h });
    }
    if (url.pathname === "/status") return new Response(null, { status: Number(q.get("code")) });
    if (url.pathname === "/stream") {
        const n = Number(q.get("n"));
        let i = 0;
        const s = new ReadableStream({
            pull(c) {
                if (i === n) { c.close(); return; }
                c.enqueue(new Uint8Array(1000).fill(65 + (i % 26)));
                i++;
            },
        });
        return new Response(s);
    }
    if (url.pathname === "/reset") {
        const s = new ReadableStream({
            start(c) { c.enqueue(new TextEncoder().encode("part")); },
            pull(c) { return new Promise((_, no) => setTimeout(() => no(new Error("broken")), 100)); },
        });
        return new Response(s);
    }
    if (url.pathname === "/quit") {
        setTimeout(() => ac.abort(), 100);
        return new Response("bye");
    }
    return new Response("not found", { status: 404 });
};
const server = Deno.serve({ port: Number(port), hostname: "127.0.0.1", cert, key, signal: ac.signal, onListen: () => console.log("listening") }, handler);
if (plain) Deno.serve({ port: Number(plain), hostname: "127.0.0.1", signal: ac.signal, onListen: () => console.log("plain") }, handler);
await server.finished;
