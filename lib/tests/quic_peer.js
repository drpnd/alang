// The other side for the tests of lib/quic.al: QUIC of deno (quinn).
//
//   deno run -A --unstable-net quic_peer.js server PORT CHAIN KEY
//       An echo server for the protocol "echo": every stream of both ways
//       gets its bytes back, in capitals, when it has ended.  Prints
//       "listening", and runs until it is killed.
//   deno run -A --unstable-net quic_peer.js client PORT CA STREAMS BYTES
//       Connects to localhost, sends BYTES bytes on each of STREAMS
//       streams, reads the answers and prints "stream K BYTES SUM" for
//       each (the count and the sum of the bytes that came back).

const [mode, port, ...rest] = Deno.args;

async function readAll(readable) {
  const parts = [];
  let n = 0;
  for await (const chunk of readable) {
    parts.push(chunk);
    n += chunk.length;
  }
  const all = new Uint8Array(n);
  let at = 0;
  for (const p of parts) {
    all.set(p, at);
    at += p.length;
  }
  return all;
}

if (mode === "server") {
  const [chain, key] = rest;
  const endpoint = new Deno.QuicEndpoint({ hostname: "127.0.0.1", port: Number(port) });
  const listener = endpoint.listen({
    cert: Deno.readTextFileSync(chain),
    key: Deno.readTextFileSync(key),
    alpnProtocols: ["echo"],
  });
  console.log("listening");
  while (true) {
    // an incoming connection is accepted at once: its fields are not read
    // first (that makes deno 2.9 lose it)
    const incoming = await listener.incoming();
    (async () => {
      try {
        const conn = await incoming.accept();
        for await (const stream of conn.incomingBidirectionalStreams) {
          (async () => {
            const data = await readAll(stream.readable);
            for (let i = 0; i < data.length; i++) {
              if (data[i] >= 97 && data[i] <= 122) data[i] -= 32;
            }
            const w = stream.writable.getWriter();
            await w.write(data);
            await w.close();
          })().catch(() => {});
        }
      } catch (_) {
        // the connection ended
      }
    })();
  }
} else {
  const [ca, streams, bytes] = rest;
  const conn = await Deno.connectQuic({
    hostname: "127.0.0.1",
    serverName: "localhost",
    port: Number(port),
    alpnProtocols: ["echo"],
    caCerts: [Deno.readTextFileSync(ca)],
  });
  const text = new TextEncoder().encode("abcdefghijklmnopqrstuvwxyz");
  const data = new Uint8Array(Number(bytes));
  for (let i = 0; i < data.length; i++) data[i] = text[i % 26];
  const jobs = [];
  for (let k = 0; k < Number(streams); k++) {
    jobs.push((async () => {
      const s = await conn.createBidirectionalStream({ waitUntilAvailable: true });
      const w = s.writable.getWriter();
      await w.write(data);
      await w.close();
      const back = await readAll(s.readable);
      let sum = 0;
      for (const b of back) sum += b;
      return `stream ${k} ${back.length} ${sum}`;
    })());
  }
  for (const line of await Promise.all(jobs)) console.log(line);
  conn.close({ closeCode: 0, reason: "" });
  await conn.closed.catch(() => {});
  Deno.exit(0);
}
