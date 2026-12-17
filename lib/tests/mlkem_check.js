// Check the ML-KEM-768 of noise.py, with which secure_check.py checks
// lib/mlkem.al, against the one of WebCrypto:
//
//   deno run --no-config -A lib/tests/mlkem_check.js
const here = new URL(".", import.meta.url).pathname;
const start = `import sys; sys.path.insert(0, ${JSON.stringify(here)}); import noise
a = [bytes.fromhex(x) for x in sys.argv[1:]]
`;

async function python(code, ...args) {
  const p = await new Deno.Command("python3", { args: ["-c", start + code, ...args.map(hex)] }).output();
  if (!p.success) throw new Error(new TextDecoder().decode(p.stderr));
  return new TextDecoder().decode(p.stdout).trim().split(" ");
}

const hex = (b) => Array.from(new Uint8Array(b), (x) => x.toString(16).padStart(2, "0")).join("");
const bytes = (s) => Uint8Array.from(s.match(/../g), (x) => parseInt(x, 16));
const name = "ML-KEM-768";
const web = crypto.subtle;
let passed = 0, failed = 0;

function check(what, ok) {
  if (ok) passed++;
  else {
    failed++;
    console.log(`FAIL ML-KEM: ${what}`);
  }
}

try {
  await web.generateKey({ name }, false, ["encapsulateBits", "decapsulateBits"]);
} catch {
  console.log("SKIP: mlkem_check.js (this deno has no ML-KEM)");
  Deno.exit(0);
}
for (let i = 0; i < 8; i++) {
  const seed = crypto.getRandomValues(new Uint8Array(64));
  const [ek, dk] = await python("print(*[x.hex() for x in noise.kem_keys(a[0])])", seed);
  const secret = await web.importKey("raw-seed", seed, name, true, ["decapsulateBits"]);
  const open = await web.importKey("raw-public", bytes(ek), name, true, ["encapsulateBits"]);
  const theirs = await web.encapsulateBits(name, open);
  const [k1] = await python("print(noise.kem_unwrap(*a).hex())", bytes(dk), theirs.ciphertext);
  check("their wrapped secret", k1 === hex(theirs.sharedKey));
  const [c, k2] = await python("print(*[x.hex() for x in noise.kem_wrap(*a)])", bytes(ek), seed.slice(0, 32));
  check("ours", hex(await web.decapsulateBits(name, secret, bytes(c))) === k2);
  const bad = bytes(c);
  bad[i * 150] ^= 4;
  const [k3] = await python("print(noise.kem_unwrap(*a).hex())", bytes(dk), bad);
  check("a changed one", hex(await web.decapsulateBits(name, secret, bad)) === k3 && k3 !== k2);
}
console.log(`ML-KEM: ${passed} tests passed, ${failed} failed`);
Deno.exit(failed ? 1 : 0);
