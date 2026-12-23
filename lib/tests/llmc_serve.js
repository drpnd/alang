// lib/tests/llmc_serve.js PORT CERT KEY: an HTTPS server of deno (hyper:
// HTTP/2 and HTTP/1.1 by ALPN) that plays a model for lib/tests/
// llmc_check.py, in OpenAI's chat completions (/v1/chat/completions) and
// in Anthropic's Messages API (/v1/messages), always as a stream of
// server-sent events in small pieces:
//   a request with tools whose last message is the user's
//       the text "Looking." and a call get_weather {"city":"Paris"}
//   a request whose last message is the result of a tool
//       "the result was RESULT"
//   any other
//       "answer TEXT" with the text of the last message
const [port, certFile, keyFile] = Deno.args;
const cert = Deno.readTextFileSync(certFile);
const key = Deno.readTextFileSync(keyFile);
const enc = new TextEncoder();

function pieces(s, n) {
    const out = [];
    for (let i = 0; i < s.length; i += n) out.push(s.slice(i, i + n));
    return out.length ? out : [""];
}

// The events of an answer: text, and a call when call is set.
function openai(text, call) {
    const ev = [];
    const chunk = (delta, fin = null) => ev.push([null, { id: "c1", object: "chat.completion.chunk", model: "deno", choices: [{ index: 0, delta, finish_reason: fin }] }]);
    chunk({ role: "assistant", content: "" });
    for (const p of pieces(text, 3)) chunk({ content: p });
    if (call) {
        chunk({ tool_calls: [{ index: 0, id: "call_h2", type: "function", function: { name: call.name, arguments: "" } }] });
        for (const p of pieces(JSON.stringify(call.args), 4)) chunk({ tool_calls: [{ index: 0, function: { arguments: p } }] });
    }
    chunk({}, call ? "tool_calls" : "stop");
    ev.push([null, { id: "c1", object: "chat.completion.chunk", model: "deno", choices: [], usage: { prompt_tokens: 5, completion_tokens: 3, total_tokens: 8 } }]);
    ev.push([null, "[DONE]"]);
    return ev;
}

function anthropic(text, call) {
    const ev = [];
    ev.push(["message_start", { type: "message_start", message: { id: "msg_h2", type: "message", role: "assistant", content: [], model: "deno", stop_reason: null, stop_sequence: null, usage: { input_tokens: 5, output_tokens: 1 } } }]);
    ev.push(["content_block_start", { type: "content_block_start", index: 0, content_block: { type: "text", text: "" } }]);
    ev.push(["ping", { type: "ping" }]);
    for (const p of pieces(text, 3)) ev.push(["content_block_delta", { type: "content_block_delta", index: 0, delta: { type: "text_delta", text: p } }]);
    ev.push(["content_block_stop", { type: "content_block_stop", index: 0 }]);
    if (call) {
        ev.push(["content_block_start", { type: "content_block_start", index: 1, content_block: { type: "tool_use", id: "toolu_h2", name: call.name, input: {} } }]);
        for (const p of pieces(JSON.stringify(call.args), 4)) ev.push(["content_block_delta", { type: "content_block_delta", index: 1, delta: { type: "input_json_delta", partial_json: p } }]);
        ev.push(["content_block_stop", { type: "content_block_stop", index: 1 }]);
    }
    ev.push(["message_delta", { type: "message_delta", delta: { stop_reason: call ? "tool_use" : "end_turn", stop_sequence: null }, usage: { output_tokens: 3 } }]);
    ev.push(["message_stop", { type: "message_stop" }]);
    return ev;
}

// What the last message of a request says: {text} or {result}.
function last(body, isOpenAi) {
    const m = body.messages[body.messages.length - 1];
    if (isOpenAi) {
        if (m.role === "tool") return { result: m.content };
        return { text: m.content };
    }
    const b = m.content[m.content.length - 1];
    if (b.type === "tool_result") return { result: b.content };
    return { text: b.text };
}

const handler = async (req, info) => {
    const url = new URL(req.url);
    const isOpenAi = url.pathname === "/v1/chat/completions";
    if (req.method !== "POST" || (!isOpenAi && url.pathname !== "/v1/messages")) return new Response("not found", { status: 404 });
    const body = await req.json();
    const said = last(body, isOpenAi);
    let text, call = null;
    if (said.result !== undefined) {
        text = "the result was " + said.result;
    } else if (body.tools && body.tools.length > 0 && !/^[0-9]+$/.test(said.text)) {
        text = "Looking.";
        call = { name: body.tools[0].name ?? body.tools[0].function.name, args: { city: "Paris" } };
    } else {
        text = "answer " + said.text;
    }
    const events = isOpenAi ? openai(text, call) : anthropic(text, call);
    let i = 0;
    const stream = new ReadableStream({
        async pull(c) {
            if (i === events.length) { c.close(); return; }
            const [name, data] = events[i++];
            let s = "";
            if (name) s += "event: " + name + "\n";
            s += "data: " + (typeof data === "string" ? data : JSON.stringify(data)) + "\n\n";
            c.enqueue(enc.encode(s));
            if (i % 4 === 0) await new Promise((r) => setTimeout(r, 2));
        },
    });
    return new Response(stream, { headers: { "content-type": "text/event-stream", "cache-control": "no-cache" } });
};
const server = Deno.serve({ port: Number(port), hostname: "127.0.0.1", cert, key, onListen: () => console.log("listening") }, handler);
await server.finished;
