// video.js: a video made anew in the browser with WebCodecs, for
// web/page.js (lib/web.al): read from an MP4 or QuickTime file (H.264),
// each frame upright through the program, written as H.264 in an MP4 with
// nothing else in it.  As on an iPhone, nothing of the camera's notes
// goes along: no metadata, and the times of creation in its boxes are 0.

// --- reading an MP4 ---

function boxes(b, start, end, into = []) {
    const v = new DataView(b.buffer, b.byteOffset, b.byteLength);
    let at = start;
    while (at + 8 <= end) {
        let size = v.getUint32(at);
        const kind = String.fromCharCode(b[at + 4], b[at + 5], b[at + 6], b[at + 7]);
        let body = at + 8;
        if (size === 1) {
            size = Number(v.getBigUint64(at + 8));
            body = at + 16;
        } else if (size === 0) {
            size = end - at;
        }
        if (size < 8 || at + size > end) break;
        into.push({ kind, at, body, end: at + size });
        at += size;
    }
    return into;
}

const child = (b, box, kind) => boxes(b, box.body, box.end).find((x) => x.kind === kind);

// The video track of the file: its samples (offset, size, time, key) in
// the order of decoding, the timescale, the configuration of H.264 and the
// turn of the track; null when there is none.
export function readMp4(b) {
    const v = new DataView(b.buffer, b.byteOffset, b.byteLength);
    const moov = boxes(b, 0, b.length).find((x) => x.kind === "moov");
    if (!moov) return null;
    for (const trak of boxes(b, moov.body, moov.end).filter((x) => x.kind === "trak")) {
        const mdia = child(b, trak, "mdia");
        const hdlr = mdia && child(b, mdia, "hdlr");
        if (!hdlr || String.fromCharCode(...b.subarray(hdlr.body + 8, hdlr.body + 12)) !== "vide") continue;
        const tkhd = child(b, trak, "tkhd");
        const mdhd = child(b, mdia, "mdhd");
        const minf = child(b, mdia, "minf");
        const stbl = minf && child(b, minf, "stbl");
        if (!tkhd || !mdhd || !stbl) return null;
        // the matrix of tkhd: a turn of 90 or 270 degrees
        const tv = b[tkhd.body] === 1 ? 52 : 40;
        const ma = v.getInt32(tkhd.body + tv), mb = v.getInt32(tkhd.body + tv + 4);
        const turn = ma === 0 && mb > 0 ? 90 : ma === 0 && mb < 0 ? 270 : ma < 0 ? 180 : 0;
        const timescale = b[mdhd.body] === 1 ? v.getUint32(mdhd.body + 20) : v.getUint32(mdhd.body + 12);
        const stsd = child(b, stbl, "stsd");
        const entry = boxes(b, stsd.body + 8, stsd.end)[0];
        if (!entry || (entry.kind !== "avc1" && entry.kind !== "avc3")) return null;
        const width = v.getUint16(entry.body + 24), height = v.getUint16(entry.body + 26);
        const avcC = boxes(b, entry.body + 78, entry.end).find((x) => x.kind === "avcC");
        if (!avcC) return null;
        const description = b.slice(avcC.body, avcC.end);
        const codec = "avc1." + [1, 2, 3].map((i) => description[i].toString(16).padStart(2, "0")).join("");
        const table = (kind) => child(b, stbl, kind);
        const sizes = [];
        const stsz = table("stsz");
        const fixed = v.getUint32(stsz.body + 4), count = v.getUint32(stsz.body + 8);
        for (let i = 0; i < count; i++) sizes.push(fixed || v.getUint32(stsz.body + 12 + 4 * i));
        const offsets = [];
        const stco = table("stco"), co64 = table("co64");
        if (stco) for (let i = 0, n = v.getUint32(stco.body + 4); i < n; i++) offsets.push(v.getUint32(stco.body + 8 + 4 * i));
        if (co64) for (let i = 0, n = v.getUint32(co64.body + 4); i < n; i++) offsets.push(Number(v.getBigUint64(co64.body + 8 + 8 * i)));
        const stsc = table("stsc");
        const runs = [];
        for (let i = 0, n = v.getUint32(stsc.body + 4); i < n; i++) {
            runs.push([v.getUint32(stsc.body + 8 + 12 * i), v.getUint32(stsc.body + 12 + 12 * i)]);
        }
        const deltas = [];
        const stts = table("stts");
        for (let i = 0, n = v.getUint32(stts.body + 4); i < n; i++) {
            const k = v.getUint32(stts.body + 8 + 8 * i), d = v.getUint32(stts.body + 12 + 8 * i);
            for (let j = 0; j < k; j++) deltas.push(d);
        }
        const shifts = [];
        const ctts = table("ctts");
        if (ctts) {
            for (let i = 0, n = v.getUint32(ctts.body + 4); i < n; i++) {
                const k = v.getUint32(ctts.body + 8 + 8 * i), d = v.getInt32(ctts.body + 12 + 8 * i);
                for (let j = 0; j < k; j++) shifts.push(d);
            }
        }
        const stss = table("stss");
        const keys = new Set();
        if (stss) for (let i = 0, n = v.getUint32(stss.body + 4); i < n; i++) keys.add(v.getUint32(stss.body + 8 + 4 * i) - 1);
        const samples = [];
        let s = 0, dts = 0;
        for (let c = 0; c < offsets.length; c++) {
            let per = 0;
            for (const [first, n] of runs) if (first - 1 <= c) per = n;
            let at = offsets[c];
            for (let j = 0; j < per && s < count; j++, s++) {
                samples.push({ offset: at, size: sizes[s], dts, cts: dts + (shifts[s] || 0), key: !stss || keys.has(s),
                    duration: deltas[s] || deltas[deltas.length - 1] || 1 });
                at += sizes[s];
                dts += deltas[s] || 0;
            }
        }
        return { samples, timescale, codec, description, width, height, turn };
    }
    return null;
}

// --- writing an MP4 ---

const u32 = (n) => [(n >>> 24) & 255, (n >>> 16) & 255, (n >>> 8) & 255, n & 255];
const u16 = (n) => [(n >>> 8) & 255, n & 255];
const text = (s) => [...s].map((c) => c.charCodeAt(0));
function box(kind, ...parts) {
    const body = parts.flat();
    return [...u32(8 + body.length), ...text(kind), ...body];
}
const full = (kind, version, flags, ...parts) => box(kind, [version, ...u32(flags).slice(1)], ...parts);
const MATRIX = [0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000].flatMap(u32);

// An MP4 of the chunks of H.264 (timestamps in microseconds), its box moov
// in front of its data, with no metadata and times of creation of 0.
export function writeMp4(chunks, description, width, height) {
    const scale = 90000;
    const times = chunks.map((c) => Math.round(c.timestamp * scale / 1e6));
    const deltas = times.map((t, i) => (i + 1 < times.length ? times[i + 1] - t : (times[i] - (times[i - 1] || 0)) || 3000));
    const total = deltas.reduce((a, d) => a + d, 0);
    const ms = Math.round(total * 1000 / scale);
    const stts = [];
    for (const d of deltas) {
        if (stts.length && stts[stts.length - 1][1] === d) stts[stts.length - 1][0]++;
        else stts.push([1, d]);
    }
    const keys = chunks.map((c, i) => (c.type === "key" ? i + 1 : 0)).filter((k) => k > 0);
    const moov = (offset) => box("moov",
        full("mvhd", 0, 0, u32(0), u32(0), u32(1000), u32(ms), u32(0x10000), u16(0x100), Array(10).fill(0), MATRIX,
            Array(24).fill(0), u32(2)),
        box("trak",
            full("tkhd", 0, 3, u32(0), u32(0), u32(1), u32(0), u32(ms), Array(8).fill(0), u16(0), u16(0), u16(0), u16(0),
                MATRIX, u32(width << 16), u32(height << 16)),
            box("mdia",
                full("mdhd", 0, 0, u32(0), u32(0), u32(scale), u32(total), u16(0x55c4), u16(0)),
                full("hdlr", 0, 0, u32(0), text("vide"), Array(12).fill(0), text("VideoHandler"), [0]),
                box("minf",
                    full("vmhd", 0, 1, Array(8).fill(0)),
                    box("dinf", full("dref", 0, 0, u32(1), full("url ", 0, 1))),
                    box("stbl",
                        full("stsd", 0, 0, u32(1),
                            box("avc1", Array(6).fill(0), u16(1), Array(16).fill(0), u16(width), u16(height),
                                u32(0x480000), u32(0x480000), u32(0), u16(1), Array(32).fill(0), u16(0x18), u16(0xffff),
                                box("avcC", [...description]))),
                        full("stts", 0, 0, u32(stts.length), stts.flatMap(([k, d]) => [...u32(k), ...u32(d)])),
                        full("stss", 0, 0, u32(keys.length), keys.flatMap(u32)),
                        full("stsc", 0, 0, u32(1), u32(1), u32(chunks.length), u32(1)),
                        full("stsz", 0, 0, u32(0), u32(chunks.length), chunks.flatMap((c) => u32(c.data.length))),
                        full("stco", 0, 0, u32(1), u32(offset)))))));
    const ftyp = box("ftyp", text("isom"), u32(0x200), text("isom"), text("iso2"), text("avc1"), text("mp41"));
    const size = chunks.reduce((a, c) => a + c.data.length, 0);
    const head = moov(0).length;
    const start = ftyp.length + head + 8;
    const out = new Uint8Array(start + size);
    out.set(ftyp, 0);
    out.set(moov(start), ftyp.length);
    out.set([...u32(8 + size), ...text("mdat")], ftyp.length + head);
    let at = start;
    for (const c of chunks) {
        out.set(c.data, at);
        at += c.data.length;
    }
    return out;
}

// --- making a video anew ---

// Whether this browser can: VideoDecoder and VideoEncoder for H.264.
export async function videoReady() {
    if (typeof VideoEncoder === "undefined" || typeof VideoDecoder === "undefined") return false;
    try {
        const e = await VideoEncoder.isConfigSupported({ codec: "avc1.42001f", width: 640, height: 360, bitrate: 1e6 });
        const d = await VideoDecoder.isConfigSupported({ codec: "avc1.42001f" });
        return e.supported === true && d.supported === true;
    } catch {
        return false;
    }
}

// The video of the bytes from fromMs to toMs (0: to its end), lines high
// (0: as it is), upright; frame(ms, rgba, width, height) may change each
// frame in place; progress(thousandths).  The bytes of the MP4, or null.
export async function makeVideo(bytes, fromMs, toMs, lines, mostBytes, frame, progress, stopped) {
    const track = readMp4(bytes);
    if (!track || track.samples.length === 0) return null;
    const turned = track.turn === 90 || track.turn === 270;
    const uw = turned ? track.height : track.width, uh = turned ? track.width : track.height;
    const even = (x) => Math.max(2, Math.round(x / 2) * 2);
    const h = even(lines > 0 ? Math.min(lines, uh) : uh), w = even(h * uw / uh);
    const scale = track.timescale;
    const from = fromMs * scale / 1000;
    const end = track.samples.reduce((a, s) => Math.max(a, s.cts + s.duration), 0);
    const to = toMs > 0 ? Math.min(toMs * scale / 1000, end) : end;
    if (to <= from) return null;
    const seconds = (to - from) / scale;
    let rate = 2.5e6 * w * h / (1280 * 720);
    if (mostBytes > 0) rate = Math.min(rate, Math.max(mostBytes * 8 * 0.94 / seconds, 1e5));
    const canvas = new OffscreenCanvas(w, h);
    const brush = canvas.getContext("2d", { willReadFrequently: true });
    const chunks = [];
    let description = null;
    let failed = null;
    const encoder = new VideoEncoder({
        output: (chunk, meta) => {
            if (meta && meta.decoderConfig && meta.decoderConfig.description) {
                description = new Uint8Array(meta.decoderConfig.description);
            }
            const data = new Uint8Array(chunk.byteLength);
            chunk.copyTo(data);
            chunks.push({ type: chunk.type, timestamp: chunk.timestamp, data });
        },
        error: (e) => { failed = e; },
    });
    encoder.configure({ codec: h * w > 1280 * 720 ? "avc1.640028" : "avc1.42001f", width: w, height: h,
        bitrate: Math.round(rate), framerate: 30, avc: { format: "avc" } });
    let made = 0;
    const decoder = new VideoDecoder({
        output: (vf) => {
            const t = vf.timestamp * scale / 1e6;
            if (t < from || t >= to || failed || stopped()) {
                vf.close();
                return;
            }
            brush.save();
            brush.translate(w / 2, h / 2);
            brush.rotate(track.turn * Math.PI / 180);
            const dw = turned ? h : w, dh = turned ? w : h;
            brush.drawImage(vf, -dw / 2, -dh / 2, dw, dh);
            brush.restore();
            const ms = Math.round((t - from) * 1000 / scale);
            const duration = vf.duration;
            vf.close();
            if (frame) {
                const image = brush.getImageData(0, 0, w, h);
                frame(ms, image.data, w, h);
                brush.putImageData(image, 0, 0);
            }
            const out = new VideoFrame(canvas, { timestamp: Math.round((t - from) * 1e6 / scale), duration });
            encoder.encode(out, { keyFrame: made % 60 === 0 });
            out.close();
            made++;
            progress(Math.min(1000, Math.round((t - from) * 1000 / (to - from))));
        },
        error: (e) => { failed = e; },
    });
    decoder.configure({ codec: track.codec, codedWidth: track.width, codedHeight: track.height, description: track.description });
    // from the last key frame at or before from
    let first = 0;
    track.samples.forEach((s, i) => { if (s.key && s.cts <= from) first = i; });
    for (let i = first; i < track.samples.length && !failed && !stopped(); i++) {
        const s = track.samples[i];
        if (s.dts > to + scale) break;
        decoder.decode(new EncodedVideoChunk({ type: s.key ? "key" : "delta", timestamp: Math.round(s.cts * 1e6 / scale),
            duration: Math.round(s.duration * 1e6 / scale), data: bytes.subarray(s.offset, s.offset + s.size) }));
        while (decoder.decodeQueueSize > 4) await new Promise((r) => setTimeout(r, 1));
    }
    await decoder.flush();
    decoder.close();
    await encoder.flush();
    encoder.close();
    if (failed || stopped() || !description || chunks.length === 0) return null;
    return writeMp4(chunks, description, w, h);
}
