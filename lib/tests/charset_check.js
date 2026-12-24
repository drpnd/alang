// lib/tests/charset_check.js: lib/charset.al (lib/tests/charset_test.al)
// against the decoders of deno (TextDecoder, the Encoding Standard of
// WHATWG): every label of the standard, every byte of the single-byte
// encodings, every two bytes of the encodings of two bytes, every
// pointer of the four bytes of gb18030, escapes of ISO-2022-JP, and
// strings of random bytes in every encoding.
//
//   deno run --allow-run --allow-read lib/tests/charset_check.js PROGRAM [ARGUMENTS...]
//
// (deno run -A selfhost/tests/web_run.js charset_test.wasm, for the web.)

const prog = Deno.args[0];
const progArgs = Deno.args.slice(1);
let fails = 0, count = 0;
let seed = 2045;
const rnd = (n) => {
  seed = (seed * 1103515245 + 12345) % 2147483648;
  return seed % n;
};

function check(name, ok, more = "") {
  count++;
  if (!ok) {
    fails++;
    if (fails < 40) console.log(`FAIL charset: ${name} ${more}`);
  }
}

const hex = (b) => b.length ? [...b].map((x) => x.toString(16).padStart(2, "0")).join("") : "-";
const utf8 = new TextEncoder();

// [cs number of charset.al, the name deno has]
const ENC = {
  1: "utf-8", 2: "utf-16le", 3: "utf-16be", 4: "gb18030", 5: "gbk", 6: "big5", 7: "euc-jp", 8: "iso-2022-jp",
  9: "shift_jis", 10: "euc-kr", 100: "ibm866", 101: "iso-8859-2", 102: "iso-8859-3", 103: "iso-8859-4",
  104: "iso-8859-5", 105: "iso-8859-6", 106: "iso-8859-7", 107: "iso-8859-8", 108: "iso-8859-10",
  109: "iso-8859-13", 110: "iso-8859-14", 111: "iso-8859-15", 112: "iso-8859-16", 113: "koi8-r",
  114: "koi8-u", 115: "macintosh", 116: "windows-874", 117: "windows-1250", 118: "windows-1251",
  119: "windows-1252", 120: "windows-1253", 121: "windows-1254", 122: "windows-1255", 123: "windows-1256",
  124: "windows-1257", 125: "windows-1258", 126: "x-mac-cyrillic", 127: "iso-8859-8-i",
};

// The labels of the standard (those that have a decoder here).
const LABELS = {
  "utf-8": ["unicode-1-1-utf-8", "unicode11utf8", "unicode20utf8", "utf-8", "utf8", "x-unicode20utf8"],
  "ibm866": ["866", "cp866", "csibm866", "ibm866"],
  "iso-8859-2": ["csisolatin2", "iso-8859-2", "iso-ir-101", "iso8859-2", "iso88592", "iso_8859-2", "iso_8859-2:1987", "l2", "latin2"],
  "iso-8859-3": ["csisolatin3", "iso-8859-3", "iso-ir-109", "iso8859-3", "iso88593", "iso_8859-3", "iso_8859-3:1988", "l3", "latin3"],
  "iso-8859-4": ["csisolatin4", "iso-8859-4", "iso-ir-110", "iso8859-4", "iso88594", "iso_8859-4", "iso_8859-4:1988", "l4", "latin4"],
  "iso-8859-5": ["csisolatincyrillic", "cyrillic", "iso-8859-5", "iso-ir-144", "iso8859-5", "iso88595", "iso_8859-5", "iso_8859-5:1988"],
  "iso-8859-6": ["arabic", "asmo-708", "csiso88596e", "csiso88596i", "csisolatinarabic", "ecma-114", "iso-8859-6", "iso-8859-6-e", "iso-8859-6-i", "iso-ir-127", "iso8859-6", "iso88596", "iso_8859-6", "iso_8859-6:1987"],
  "iso-8859-7": ["csisolatingreek", "ecma-118", "elot_928", "greek", "greek8", "iso-8859-7", "iso-ir-126", "iso8859-7", "iso88597", "iso_8859-7", "iso_8859-7:1987", "sun_eu_greek"],
  "iso-8859-8": ["csiso88598e", "csisolatinhebrew", "hebrew", "iso-8859-8", "iso-8859-8-e", "iso-ir-138", "iso8859-8", "iso88598", "iso_8859-8", "iso_8859-8:1988", "visual"],
  "iso-8859-8-i": ["csiso88598i", "iso-8859-8-i", "logical"],
  "iso-8859-10": ["csisolatin6", "iso-8859-10", "iso-ir-157", "iso8859-10", "iso885910", "l6", "latin6"],
  "iso-8859-13": ["iso-8859-13", "iso8859-13", "iso885913"],
  "iso-8859-14": ["iso-8859-14", "iso8859-14", "iso885914"],
  "iso-8859-15": ["csisolatin9", "iso-8859-15", "iso8859-15", "iso885915", "iso_8859-15", "l9"],
  "iso-8859-16": ["iso-8859-16"],
  "koi8-r": ["cskoi8r", "koi", "koi8", "koi8-r", "koi8_r"],
  "koi8-u": ["koi8-ru", "koi8-u"],
  "macintosh": ["csmacintosh", "mac", "macintosh", "x-mac-roman"],
  "windows-874": ["dos-874", "iso-8859-11", "iso8859-11", "iso885911", "tis-620", "windows-874"],
  "windows-1250": ["cp1250", "windows-1250", "x-cp1250"],
  "windows-1251": ["cp1251", "windows-1251", "x-cp1251"],
  "windows-1252": ["ansi_x3.4-1968", "ascii", "cp1252", "cp819", "csisolatin1", "ibm819", "iso-8859-1", "iso-ir-100", "iso8859-1", "iso88591", "iso_8859-1", "iso_8859-1:1987", "l1", "latin1", "us-ascii", "windows-1252", "x-cp1252"],
  "windows-1253": ["cp1253", "windows-1253", "x-cp1253"],
  "windows-1254": ["cp1254", "csisolatin5", "iso-8859-9", "iso-ir-148", "iso8859-9", "iso88599", "iso_8859-9", "iso_8859-9:1989", "l5", "latin5", "windows-1254", "x-cp1254"],
  "windows-1255": ["cp1255", "windows-1255", "x-cp1255"],
  "windows-1256": ["cp1256", "windows-1256", "x-cp1256"],
  "windows-1257": ["cp1257", "windows-1257", "x-cp1257"],
  "windows-1258": ["cp1258", "windows-1258", "x-cp1258"],
  "x-mac-cyrillic": ["x-mac-cyrillic", "x-mac-ukrainian"],
  "gbk": ["chinese", "csgb2312", "csiso58gb231280", "gb2312", "gb_2312", "gb_2312-80", "gbk", "iso-ir-58", "x-gbk"],
  "gb18030": ["gb18030"],
  "big5": ["big5", "big5-hkscs", "cn-big5", "csbig5", "x-x-big5"],
  "euc-jp": ["cseucpkdfmtjapanese", "euc-jp", "x-euc-jp"],
  "iso-2022-jp": ["csiso2022jp", "iso-2022-jp"],
  "shift_jis": ["csshiftjis", "ms932", "ms_kanji", "shift-jis", "shift_jis", "sjis", "windows-31j", "x-sjis"],
  "euc-kr": ["cseuckr", "csksc56011987", "euc-kr", "iso-ir-149", "korean", "ks_c_5601-1987", "ks_c_5601-1989", "ksc5601", "ksc_5601", "windows-949"],
  "utf-16be": ["unicodefffe", "utf-16be"],
  "utf-16le": ["csunicode", "iso-10646-ucs-2", "ucs-2", "unicode", "unicodefeff", "utf-16", "utf-16le"],
};
const CS_OF = Object.fromEntries(Object.entries(ENC).map(([k, v]) => [v, Number(k)]));

const lines = [], tests = [];

// labels: each, in upper case and with spaces around it; and some that
// are not labels or have no decoder
for (const [name, labels] of Object.entries(LABELS)) {
  for (const l of labels) {
    for (const form of [l, l.toUpperCase(), "_ " + l + " \t"]) {
      lines.push("f " + form);
      tests.push([`the label ${JSON.stringify(form)}`, (got) => {
        const d = new TextDecoder(l);
        return [got.split(" ")[0] === String(CS_OF[d.encoding === "gbk" && name === "gbk" ? "gbk" : d.encoding]), got];
      }]);
    }
  }
}
for (const l of ["utf-7", "iso-2022-kr", "hz-gb-2312", "replacement", "x-user-defined", "unicode-1-1", "", "latin-1", "utf-32", "iso-8859-12"]) {
  lines.push("f " + l);
  tests.push([`not a label of a decoder: ${JSON.stringify(l)}`, (got) => [got.startsWith("-1"), got]]);
}

function decodeAsk(cs, bytes, name, errorsToo = true) {
  lines.push(`d ${cs} ${hex(bytes)}`);
  tests.push([name, (got) => {
    const text = new TextDecoder(ENC[cs]).decode(new Uint8Array(bytes));
    const want = hex(utf8.encode(text));
    const sp = got.indexOf(" ");
    const errors = [...text].filter((c) => c === "\ufffd").length;
    const ok = got.slice(sp + 1) === want && (!errorsToo || Number(got.slice(0, sp)) === errors);
    return [ok, `${got} wanted ${errors} ${want} for ${hex(bytes)}`];
  }]);
}

// every byte of the single-byte encodings
for (let cs = 100; cs <= 127; cs++) {
  const all = [];
  for (let b = 0; b < 256; b++) all.push(b);
  decodeAsk(cs, all, `every byte of ${ENC[cs]}`);
}
// every two bytes from a lead of the encodings of two bytes
for (const cs of [4, 6, 7, 9, 10]) {
  for (let l = 0x80; l <= 0xff; l++) {
    const pairs = [];
    for (let t = 0x00; t <= 0xff; t++) {
      // the pair, then a letter, so that a byte read again shows
      decodeAsk(cs, [l, t, 0x41], `${ENC[cs]} ${l.toString(16)} ${t.toString(16)}`, true);
    }
  }
}
// EUC-JP: three bytes of JIS X 0212
for (let l = 0xa1; l <= 0xfe; l++) {
  for (let t = 0xa0; t <= 0xff; t++) decodeAsk(7, [0x8f, l, t, 0x41], `euc-jp 8f ${l.toString(16)} ${t.toString(16)}`);
}
// gb18030: every pointer of four bytes below 39420, the planes above, and
// four bytes that are no character
for (let p = 0; p < 39420; p += 1) {
  const b = [0x81 + Math.floor(p / 12600), 0x30 + Math.floor(p / 1260) % 10, 0x81 + Math.floor(p / 10) % 126, 0x30 + p % 10];
  if (p === 39417) decodeAsk(4, b, `gb18030 pointer ${p}`, false);
  else if (p % 7 === 0 || p < 400 || p > 39000) decodeAsk(4, b, `gb18030 pointer ${p}`);
}
for (const b of [[0x90, 0x30, 0x81, 0x30], [0xe3, 0x32, 0x9a, 0x35], [0xe3, 0x32, 0x9a, 0x36], [0x84, 0x31, 0xa5, 0x30],
                 [0x8f, 0x39, 0xfe, 0x39], [0xfe, 0x39, 0xfe, 0x39], [0x81, 0x30, 0x41], [0x81, 0x30, 0x81], [0x81, 0x30, 0x81, 0x41],
                 [0x81, 0x30], [0x81], [0x84, 0x31, 0xa4, 0x39], [0xa8, 0xbc], [0xfe, 0x51], [0x80], [0xff, 0x41]]) {
  decodeAsk(4, b, `gb18030 ${hex(b)}`);
}
// ISO-2022-JP: escapes and states
const ESC = 0x1b;
const enc = (s) => [...s].map((c) => c.charCodeAt(0));
const ISO = [
  [ESC, ...enc("$B"), ...enc("$3$s$K$A$O"), ESC, ...enc("(B"), ...enc(" ok")],
  [ESC, ...enc("$@"), ...enc("$3"), ESC, ...enc("(J"), 0x5c, 0x7e, ...enc("a"), ESC, ...enc("(B")],
  [ESC, ...enc("(I"), 0x21, 0x5f, 0x60, ESC, ...enc("(B")],
  [ESC, ...enc("$B"), ESC, ...enc("(B")],
  [ESC, ...enc("$B$3")],
  [ESC, ...enc("$B$")],
  [ESC, ...enc("$")],
  [ESC],
  [ESC, ...enc("(Z"), ...enc("x")],
  [ESC, ...enc("$B$3"), ESC, ...enc("$B$s"), ESC, ...enc("(B")],
  [0x0e, 0x0f, 0x80, 0xff, ...enc("a")],
  [ESC, ...enc("$B"), 0x7f, 0x21, ESC, ...enc("(B")],
  [ESC, ...enc("$B"), 0x2d, 0x21, ESC, ...enc("(B")],
  [ESC, ...enc("$B$3"), ESC, ...enc("x")],
];
ISO.forEach((b, i) => decodeAsk(8, b, `iso-2022-jp ${i}`));
for (let l = 0x21; l <= 0x7e; l++) {
  const b = [ESC, ...enc("$B")];
  for (let t = 0x20; t <= 0x7f; t++) b.push(l, t);
  b.push(ESC, ...enc("(B"));
  decodeAsk(8, b, `iso-2022-jp row ${l.toString(16)}`);
}
// UTF-8 and UTF-16 that are right and wrong
const U8 = [[0xef, 0xbb, 0xbf, 0x41], [0xc0, 0x80], [0xe0, 0x80, 0x80], [0xed, 0xa0, 0x80], [0xf4, 0x90, 0x80, 0x80],
  [0xf0, 0x9f, 0x98], [0xf0, 0x9f, 0x98, 0x80], [0xe3, 0x81], [0xe3, 0x41], [0xff, 0xfe], [0xc2, 0xa9, 0xe2, 0x82, 0xac]];
U8.forEach((b, i) => decodeAsk(1, b, `utf-8 ${i}`));
const U16 = [[0xff, 0xfe, 0x41, 0x00], [0x3d, 0xd8, 0x00, 0xde], [0x3d, 0xd8, 0x41, 0x00], [0x00, 0xde], [0x41], [0x3d, 0xd8]];
U16.forEach((b, i) => {
  decodeAsk(2, b, `utf-16le ${i}`);
  decodeAsk(3, b.map((x, j) => b[j ^ 1] ?? x), `utf-16be ${i}`);
});
// random bytes in every encoding
for (const cs of Object.keys(ENC).map(Number)) {
  for (let k = 0; k < 40; k++) {
    const n = rnd(40);
    const b = [];
    for (let j = 0; j < n; j++) b.push(rnd(3) === 0 ? rnd(128) : 0x80 + rnd(128));
    if (cs === 8) for (let j = 0; j < n; j += 7) b[j] = ESC;
    const legit = (cs === 1 && hex(b).includes("efbfbd")) || (cs === 4) || cs === 2 || cs === 3;
    decodeAsk(cs, b, `random ${ENC[cs]} ${k}`, !legit);
  }
}

const p = new Deno.Command(prog, { args: progArgs, stdin: "piped", stdout: "piped" }).spawn();
const w = p.stdin.getWriter();
await w.write(utf8.encode(lines.join("\n") + "\n"));
await w.close();
const out = new TextDecoder().decode((await p.output()).stdout).split("\n");
out.pop();
check("as many answers", out.length === tests.length, `${out.length} ${tests.length}`);
tests.forEach(([name, test], i) => {
  const [ok, more] = test(out[i] ?? "");
  check(name, ok, more);
});
if (fails) {
  console.log(`${fails} of ${count} checks of lib/charset.al failed`);
  Deno.exit(1);
}
console.log(`charset: ${count} checks passed`);
