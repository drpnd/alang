// The page of examples/passkey in Chrome, with the virtual authenticator
// of its DevTools (the WebAuthn domain of the protocol): an account made
// with a passkey, signing in with any passkey and with the passkeys of a
// name, a second passkey on the same authenticator refused, a second
// account, a request that another ends, all through web/page.js and
// lib/web.al against the server; first with the autofill of passkeys
// switched off in the page (the virtual authenticator answers a request
// of autofill at once, which would sign in before each click), then on:
// a new page signs in by itself.
//
//   deno run -A chrome_check.js WORK PORT
//
// WORK has passkey_server and site/ (build.sh).  Chrome is CHROME, or
// Google Chrome of macOS, or google-chrome, chromium or chromium-browser
// on the PATH; without one the check says so and passes.

const [work, portText] = Deno.args;
const port = Number(portText);
let fails = 0;
let count = 0;
const check = (name, ok, more = "") => {
    count++;
    if (!ok) {
        fails++;
        console.log(`FAIL examples/passkey (Chrome): ${name} ${more}`);
    }
};

async function findChrome() {
    const names = [Deno.env.get("CHROME"), "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        "google-chrome", "chromium", "chromium-browser"];
    for (const name of names) {
        if (!name) continue;
        try {
            const p = await new Deno.Command(name, { args: ["--version"], stdout: "null", stderr: "null" }).output();
            if (p.success) return name;
        } catch {
            // not there
        }
    }
    return null;
}

const chrome = await findChrome();
if (!chrome) {
    console.log("examples/passkey (Chrome): no Chrome or Chromium here (CHROME names one): the page was not run");
    Deno.exit(0);
}

const profile = await Deno.makeTempDir();
const server = new Deno.Command(`${work}/passkey_server`, {
    args: [String(port), "--site", `${work}/site`], stdout: "null", stderr: "inherit",
}).spawn();
// the sandbox of Chrome needs namespaces that a Linux of CI may not give
// a user; the page is this test's own
const sandbox = Deno.build.os === "linux" ? ["--no-sandbox"] : [];
const browser = new Deno.Command(chrome, {
    args: ["--headless=new", "--remote-debugging-port=0", `--user-data-dir=${profile}`, "--no-first-run",
        "--no-default-browser-check", "--disable-gpu", ...sandbox, "about:blank"],
    stdout: "null", stderr: "null",
}).spawn();
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function finish(code) {
    try { browser.kill("SIGTERM"); } catch { /* gone */ }
    try { server.kill("SIGTERM"); } catch { /* gone */ }
    await browser.status;
    await server.status;
    await Deno.remove(profile, { recursive: true }).catch(() => {});
    Deno.exit(code);
}

// the port of DevTools, which Chrome writes into the profile
let devtools = null;
for (let i = 0; i < 200 && !devtools; i++) {
    try {
        devtools = (await Deno.readTextFile(`${profile}/DevToolsActivePort`)).split("\n")[0];
    } catch {
        await sleep(50);
    }
}
if (!devtools) {
    console.log("FAIL examples/passkey (Chrome): Chrome did not start");
    await finish(1);
}
const version = await (await fetch(`http://127.0.0.1:${devtools}/json/version`)).json();
const ws = new WebSocket(version.webSocketDebuggerUrl);
await new Promise((r) => (ws.onopen = r));
let next = 1;
const waiting = new Map();
const console_errors = [];
ws.onmessage = (m) => {
    const msg = JSON.parse(m.data);
    if (msg.id && waiting.has(msg.id)) {
        const { resolve, reject } = waiting.get(msg.id);
        waiting.delete(msg.id);
        if (msg.error) reject(new Error(JSON.stringify(msg.error)));
        else resolve(msg.result);
    } else if (msg.method === "Runtime.exceptionThrown") {
        console_errors.push(msg.params.exceptionDetails.text);
    }
};
const send = (method, params = {}, sessionId = undefined) => new Promise((resolve, reject) => {
    const id = next++;
    waiting.set(id, { resolve, reject });
    ws.send(JSON.stringify({ id, method, params, sessionId }));
});

try {
    const { targetId } = await send("Target.createTarget", { url: "about:blank" });
    const { sessionId } = await send("Target.attachToTarget", { targetId, flatten: true });
    const on = (method, params) => send(method, params, sessionId);
    await on("Runtime.enable");
    await on("WebAuthn.enable");
    const { authenticatorId } = await on("WebAuthn.addVirtualAuthenticator", {
        options: {
            protocol: "ctap2", transport: "internal", hasResidentKey: true, hasUserVerification: true,
            isUserVerified: true, automaticPresenceSimulation: true,
        },
    });
    const run = async (js) => (await on("Runtime.evaluate", { expression: js, awaitPromise: true, returnByValue: true })).result.value;
    const text = (id) => run(`(document.getElementById(${JSON.stringify(id)}) || {}).textContent || ""`);
    const click = (id) => run(`document.getElementById(${JSON.stringify(id)}).click()`);
    const until = async (what, test) => {
        for (let i = 0; i < 100; i++) {
            const v = await what();
            if (test(v)) return v;
            await sleep(100);
        }
        return await what();
    };

    // no autofill in the first page
    await on("Page.enable");
    await on("Page.addScriptToEvaluateOnNewDocument", {
        source: "PublicKeyCredential.isConditionalMediationAvailable = () => Promise.resolve(false);",
    });
    await on("Page.navigate", { url: `http://localhost:${port}/` });
    const ready = await until(() => run(`!!document.getElementById("create")`), (v) => v === true);
    check("the page starts", ready === true);
    const off = await run(`PublicKeyCredential.isConditionalMediationAvailable().then((v) => v === false)`);
    check("the first page has no autofill", off === true);

    // ann makes an account
    await run(`document.getElementById("name").value = "ann"`);
    await click("create");
    let who = await until(() => text("who"), (t) => t.startsWith("Signed in"));
    check("an account with a passkey", who === "Signed in as ann, with passkeys: 1", `${who} / ${await text("state")}`);
    let creds = (await on("WebAuthn.getCredentials", { authenticatorId })).credentials;
    check("the passkey is on the authenticator", creds.length === 1 && creds[0].isResidentCredential
        && creds[0].rpId === "localhost", JSON.stringify(creds));

    // a second passkey of ann on the same authenticator: refused by it
    await click("add");
    let state = await until(() => text("state"), (t) => t.startsWith("No passkey"));
    check("no second passkey on the same authenticator", state.includes("InvalidStateError"), state);

    // signed out, then in with any passkey (the user handle says whose)
    await click("signout");
    await until(() => text("state"), (t) => t === "Signed out.");
    await click("signin");
    who = await until(() => text("who"), (t) => t.startsWith("Signed in"));
    check("signed in with any passkey", who === "Signed in as ann, with passkeys: 1", `${who} / ${await text("state")}`);

    // bob
    await click("signout");
    await until(() => text("state"), (t) => t === "Signed out.");
    await run(`document.getElementById("name").value = "bob"`);
    await click("create");
    who = await until(() => text("who"), (t) => t.startsWith("Signed in as bob"));
    check("a second account", who === "Signed in as bob, with passkeys: 1", `${who} / ${await text("state")}`);
    creds = (await on("WebAuthn.getCredentials", { authenticatorId })).credentials;
    check("two passkeys on the authenticator", creds.length === 2, JSON.stringify(creds.length));

    // the name ann is taken
    await click("signout");
    await until(() => text("state"), (t) => t === "Signed out.");
    await run(`document.getElementById("name").value = "ann"`);
    await click("create");
    state = await until(() => text("state"), (t) => t.startsWith("The server said no"));
    check("a name that is taken", state.includes("taken"), state);

    // signing in with the passkeys of a name
    await run(`document.getElementById("name").value = "bob"`);
    await click("signin");
    who = await until(() => text("who"), (t) => t.startsWith("Signed in"));
    check("signed in by name", who === "Signed in as bob, with passkeys: 1", `${who} / ${await text("state")}`);

    // the user says no: the authenticator does not answer
    await click("signout");
    await until(() => text("state"), (t) => t === "Signed out.");
    await on("WebAuthn.setAutomaticPresenceSimulation", { authenticatorId, enabled: false });
    await on("WebAuthn.setUserVerified", { authenticatorId, isUserVerified: false });
    await run(`document.getElementById("name").value = "carol"`);
    await click("create");
    await sleep(500);
    await run(`document.getElementById("signin").click()`);
    state = await until(() => text("state"), (t) => t.includes("Error"));
    check("a request that waits ends when another comes", state.length > 0, state);
    check("no errors of the program", console_errors.length === 0, console_errors.join(" | "));

    // a new page with autofill: the authenticator picks a passkey of the
    // site for the field, and the page is signed in without a click
    await on("WebAuthn.setAutomaticPresenceSimulation", { authenticatorId, enabled: true });
    await on("WebAuthn.setUserVerified", { authenticatorId, isUserVerified: true });
    const second = await send("Target.createTarget", { url: "about:blank" });
    const s2 = (await send("Target.attachToTarget", { targetId: second.targetId, flatten: true })).sessionId;
    const on2 = (method, params) => send(method, params, s2);
    await on2("Runtime.enable");
    await on2("WebAuthn.enable");
    const auth2 = (await on2("WebAuthn.addVirtualAuthenticator", {
        options: {
            protocol: "ctap2", transport: "internal", hasResidentKey: true, hasUserVerification: true,
            isUserVerified: true, automaticPresenceSimulation: true,
        },
    })).authenticatorId;
    // the passkey of ann, moved to the authenticator of this page
    const ann = (await on("WebAuthn.getCredentials", { authenticatorId })).credentials
        .find((c) => atob(c.userHandle.replace(/-/g, "+").replace(/_/g, "/")).length > 0);
    await on2("WebAuthn.addCredential", { authenticatorId: auth2, credential: ann });
    await on2("Page.navigate", { url: `http://localhost:${port}/` });
    const run2 = async (js) => (await on2("Runtime.evaluate", { expression: js, awaitPromise: true, returnByValue: true })).result.value;
    who = await until(() => run2(`(document.getElementById("who") || {}).textContent || ""`), (t) => t.startsWith("Signed in"));
    check("autofill signs in by itself", who.startsWith("Signed in as "), who);
} catch (e) {
    console.log(`FAIL examples/passkey (Chrome): ${e.message}`);
    fails++;
}
ws.close();
console.log(fails ? `examples/passkey (Chrome): ${count} checks, ${fails} failed` : `examples/passkey (Chrome): ${count} checks passed`);
await finish(fails ? 1 : 0);
