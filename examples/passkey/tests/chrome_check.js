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
// Every step waits for a text that only its own click can bring: the
// page names nobody when it is signed out (signOut checks that), so
// "Signed in as ..." is the answer to the click before it and not the
// name of the account of the step before.  A wait that the page of
// before already fulfils goes on at once, while the request of the click
// is still on its way, and the next click then meets its answer.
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
// Chrome makes folders in the temp folder of the user at every start
// (the socket of its profile, its fetcher) and leaves them there when it
// is ended: it gets a temp folder of its own in the profile, which goes
// with the profile.  Chrome reads MAC_CHROMIUM_TMPDIR on macOS, TMPDIR
// elsewhere.
const scratch = `${profile}/tmp`;
await Deno.mkdir(scratch);
const server = new Deno.Command(`${work}/passkey_server`, {
    args: [String(port), "--site", `${work}/site`], stdout: "null", stderr: "inherit",
}).spawn();
// the sandbox of Chrome needs namespaces that a Linux of CI may not give
// a user; the page is this test's own
const sandbox = Deno.build.os === "linux" ? ["--no-sandbox"] : [];
const browser = new Deno.Command(chrome, {
    args: ["--headless=new", "--remote-debugging-port=0", `--user-data-dir=${profile}`, "--no-first-run",
        "--no-default-browser-check", "--disable-gpu", ...sandbox, "about:blank"],
    env: { TMPDIR: scratch, MAC_CHROMIUM_TMPDIR: scratch },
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
    const setName = (name) => run(`document.getElementById("name").value = ${JSON.stringify(name)}`);
    // Signed out: the page says so and names nobody.
    const signOut = async (after) => {
        await click("signout");
        const state = await until(() => text("state"), (t) => t === "Signed out.");
        const named = await text("who");
        check(`signed out after ${after}`, state === "Signed out." && named === "", `${state} / ${named}`);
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
    await setName("ann");
    await click("create");
    let who = await until(() => text("who"), (t) => t.startsWith("Signed in"));
    check("an account with a passkey", who === "Signed in as ann, with passkeys: 1", `${who} / ${await text("state")}`);
    let creds = (await on("WebAuthn.getCredentials", { authenticatorId })).credentials;
    check("the passkey is on the authenticator", creds.length === 1 && creds[0].isResidentCredential
        && creds[0].rpId === "localhost", JSON.stringify(creds.map((c) => [c.isResidentCredential, c.rpId])));
    const annId = creds[0]?.credentialId;

    // a second passkey of ann on the same authenticator: refused by it
    await click("add");
    let state = await until(() => text("state"), (t) => t.startsWith("No passkey"));
    check("no second passkey on the same authenticator", state.includes("InvalidStateError"), state);

    // signed out, then in with any passkey of the site: no name is
    // written, the user handle of the passkey says whose it is
    await signOut("the first account");
    await setName("");
    await click("signin");
    who = await until(() => text("who"), (t) => t.startsWith("Signed in"));
    check("signed in with any passkey", who === "Signed in as ann, with passkeys: 1", `${who} / ${await text("state")}`);

    // bob
    await signOut("any passkey");
    await setName("bob");
    await click("create");
    who = await until(() => text("who"), (t) => t.startsWith("Signed in"));
    check("a second account", who === "Signed in as bob, with passkeys: 1", `${who} / ${await text("state")}`);
    creds = (await on("WebAuthn.getCredentials", { authenticatorId })).credentials;
    check("two passkeys on the authenticator", creds.length === 2, JSON.stringify(creds.length));

    // the name ann is taken
    await signOut("the second account");
    await setName("ann");
    await click("create");
    state = await until(() => text("state"), (t) => t.startsWith("The server said no"));
    check("a name that is taken", state.includes("taken"), state);

    // signing in with the passkeys of a name: the authenticator has the
    // passkeys of both, the server names those of the one
    for (const name of ["bob", "ann"]) {
        await setName(name);
        await click("signin");
        who = await until(() => text("who"), (t) => t.startsWith("Signed in"));
        check(`signed in by the name ${name}`, who === `Signed in as ${name}, with passkeys: 1`, `${who} / ${await text("state")}`);
        await signOut(`the name ${name}`);
    }

    // a name that has no account
    await setName("carol");
    await click("signin");
    state = await until(() => text("state"), (t) => t.startsWith("The server said no"));
    check("no account of a name", state.includes("no account of that name") && (await text("who")) === "", state);

    // the user does not answer: the request of a passkey waits, and it
    // ends when the page asks for another (one at a time)
    await on("WebAuthn.setAutomaticPresenceSimulation", { authenticatorId, enabled: false });
    await on("WebAuthn.setUserVerified", { authenticatorId, isUserVerified: false });
    await click("create");
    state = await until(() => text("state"), (t) => t.startsWith("Your browser asks"));
    await sleep(500);
    check("a request waits for the user", state.startsWith("Your browser asks")
        && (await text("state")) === state && (await text("who")) === "", `${state} / ${await text("state")}`);
    await setName("");
    await click("signin");
    state = await until(() => text("state"), (t) => t.startsWith("No passkey"));
    check("a request that waits ends when another comes", state.startsWith("No passkey: AbortError"), state);
    creds = (await on("WebAuthn.getCredentials", { authenticatorId })).credentials;
    check("the request that ended made no passkey", creds.length === 2, JSON.stringify(creds.length));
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
    // the passkey of ann, copied to the authenticator of this page
    const ann = (await on("WebAuthn.getCredentials", { authenticatorId })).credentials
        .find((c) => c.credentialId === annId);
    await on2("WebAuthn.addCredential", { authenticatorId: auth2, credential: ann });
    await on2("Page.navigate", { url: `http://localhost:${port}/` });
    const run2 = async (js) => (await on2("Runtime.evaluate", { expression: js, awaitPromise: true, returnByValue: true })).result.value;
    who = await until(() => run2(`(document.getElementById("who") || {}).textContent || ""`), (t) => t.startsWith("Signed in"));
    check("autofill signs in by itself", who === "Signed in as ann, with passkeys: 1", who);
} catch (e) {
    console.log(`FAIL examples/passkey (Chrome): ${e.message}`);
    fails++;
}
ws.close();
console.log(fails ? `examples/passkey (Chrome): ${count} checks, ${fails} failed` : `examples/passkey (Chrome): ${count} checks passed`);
await finish(fails ? 1 : 0);
