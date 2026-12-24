// lib/tests/charset_gen.js: writes lib/charset_tables.al, the indexes of
// the Encoding Standard of WHATWG (https://encoding.spec.whatwg.org/) that
// lib/charset.al decodes with, from the decoders of deno (TextDecoder,
// which follows that standard).
//
//   deno run --allow-write lib/tests/charset_gen.js lib/charset_tables.al
//   deno run --allow-read lib/tests/charset_gen.js --check lib/charset_tables.al
//
// Each index is a string of three digits of base64 for each pointer: the
// code point it stands for (18 bits, every code point of these indexes is
// below U+40000), 0 for a pointer without one.  The four pointers of Big5
// that stand for two code points are in lib/charset.al itself; the ranges
// of gb18030 are pairs: the first pointer of a range and its first code
// point.

const B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

function enc(values) {
  let s = "";
  for (const v of values) {
    if (v < 0 || v >= 1 << 18) throw new Error("code point too large: " + v);
    s += B64[(v >> 12) & 63] + B64[(v >> 6) & 63] + B64[v & 63];
  }
  return s;
}

// The one code point that the bytes decode to, or 0 (U+FFFD is 0 too,
// unless fffd: the four bytes of gb18030 for it).
function one(dec, bytes, fffd = false) {
  const s = dec.decode(new Uint8Array(bytes));
  const cps = [...s].map((c) => c.codePointAt(0));
  if (cps.length !== 1 || (cps[0] === 0xfffd && !fffd)) return 0;
  return cps[0];
}

const SINGLE = [
  "ibm866", "iso-8859-2", "iso-8859-3", "iso-8859-4", "iso-8859-5", "iso-8859-6", "iso-8859-7",
  "iso-8859-8", "iso-8859-10", "iso-8859-13", "iso-8859-14", "iso-8859-15", "iso-8859-16",
  "koi8-r", "koi8-u", "macintosh", "windows-874", "windows-1250", "windows-1251", "windows-1252",
  "windows-1253", "windows-1254", "windows-1255", "windows-1256", "windows-1257", "windows-1258",
  "x-mac-cyrillic",
];

function tables() {
  const out = {};
  for (const name of SINGLE) {
    const d = new TextDecoder(name);
    const v = [];
    for (let b = 0x80; b < 0x100; b++) v.push(one(d, [b]));
    out[name] = v;
  }
  // jis0208, from Shift_JIS: every pointer of its two bytes
  {
    const d = new TextDecoder("shift_jis");
    const v = new Array(11104).fill(0);
    for (let lead = 0x81; lead <= 0xfc; lead++) {
      if (lead > 0x9f && lead < 0xe0) continue;
      for (let t = 0x40; t <= 0xfc; t++) {
        if (t === 0x7f) continue;
        const p = (lead - (lead < 0xa0 ? 0x81 : 0xc1)) * 188 + t - (t < 0x7f ? 0x40 : 0x41);
        if (p >= 8836 && p <= 10715) continue; // the private use area, by a rule
        if (p < v.length) v[p] = one(d, [lead, t]);
      }
    }
    // and from EUC-JP, which reaches the same pointers below 8836
    const e = new TextDecoder("euc-jp");
    for (let l = 0xa1; l <= 0xfe; l++) {
      for (let t = 0xa1; t <= 0xfe; t++) {
        const p = (l - 0xa1) * 94 + t - 0xa1;
        const c = one(e, [l, t]);
        if (c && v[p] && v[p] !== c) throw new Error("jis0208 differs at " + p);
        if (c) v[p] = c;
      }
    }
    out["jis0208"] = v;
  }
  {
    const e = new TextDecoder("euc-jp");
    const v = [];
    for (let l = 0xa1; l <= 0xfe; l++) for (let t = 0xa1; t <= 0xfe; t++) v.push(one(e, [0x8f, l, t]));
    out["jis0212"] = v;
  }
  {
    const d = new TextDecoder("gb18030");
    const v = [];
    for (let l = 0x81; l <= 0xfe; l++) {
      for (let t = 0x40; t <= 0xfe; t++) {
        if (t === 0x7f) continue;
        v.push(one(d, [l, t]));
      }
    }
    out["gb18030"] = v;
    // the ranges of four bytes: where code point - pointer changes
    const ranges = [];
    let last = null;
    for (let p = 0; p <= 39419; p++) {
      const b1 = 0x81 + Math.floor(p / 12600), b2 = 0x30 + Math.floor(p / 1260) % 10;
      const b3 = 0x81 + Math.floor(p / 10) % 126, b4 = 0x30 + p % 10;
      const c = one(d, [b1, b2, b3, b4], true);
      if (c === 0) throw new Error("gb18030 pointer without a code point: " + p);
      if (last === null || c - p !== last) {
        ranges.push(p, c);
        last = c - p;
      }
    }
    out["gb18030ranges"] = ranges;
  }
  {
    const d = new TextDecoder("big5");
    const v = [];
    for (let l = 0x81; l <= 0xfe; l++) {
      for (let t = 0x40; t <= 0xfe; t++) {
        if (t > 0x7e && t < 0xa1) continue;
        v.push(one(d, [l, t]));
      }
    }
    out["big5"] = v;
  }
  {
    const d = new TextDecoder("euc-kr");
    const v = [];
    for (let l = 0x81; l <= 0xfe; l++) for (let t = 0x41; t <= 0xfe; t++) v.push(one(d, [l, t]));
    out["euckr"] = v;
  }
  return out;
}

function write() {
  const t = tables();
  let s = "// lib/charset_tables.al: the indexes of the Encoding Standard of WHATWG\n" +
    "// for lib/charset.al.  lib/tests/charset_gen.js wrote this file from the\n" +
    "// decoders of deno; run it again rather than change it.\n" +
    "//\n" +
    "// Three digits of base64 for each pointer: its code point, 0 for none.\n\n";
  const names = Object.keys(t);
  for (const name of names) {
    const c = "CS_T_" + name.toUpperCase().replace(/[^A-Z0-9]/g, "_");
    s += `const ${c} = "${enc(t[name])}"\n`;
  }
  s += "\n// The table of the single-byte encoding k (CS_IBM866 ...).\n";
  s += "fn charset_single_table(k: i64) (r: string) {\n    mut r = \"\"\n";
  SINGLE.forEach((name, i) => {
    const c = "CS_T_" + name.toUpperCase().replace(/[^A-Z0-9]/g, "_");
    s += `    ${i === 0 ? "if" : "} else if"} k == ${100 + i} {\n        mut r = ${c}\n`;
  });
  s += "    }\n}\n";
  return s;
}

const args = Deno.args;
if (args[0] === "--check") {
  const have = Deno.readTextFileSync(args[1]);
  if (have !== write()) {
    console.log(`FAIL: ${args[1]} is not what lib/tests/charset_gen.js writes now`);
    Deno.exit(1);
  }
  console.log("charset tables: up to date");
} else {
  Deno.writeTextFileSync(args[0], write());
}
