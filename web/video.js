// video.js: videos in the browser, for web/page.js (lib/web.al).
//
// A video made anew with WebCodecs: read from an MP4 or QuickTime file
// (H.264), each frame upright through the program, written as H.264 in
// an MP4 with its sound (AAC taken over as it is, or other sound made
// anew as AAC) and nothing else.  As on an iPhone, nothing of the
// camera's notes goes along: no metadata, and the times of creation in
// its boxes are 0.
//
// A video played from bytes that the program gives (web_video_from):
// the MP4 is read in the pieces that the program gives, and its samples
// go to MediaSource (ManagedMediaSource in Safari on an iPhone) as
// fragments, so that it plays before all of it is there.

// --- reading an MP4 ---

// The most of what a file may claim: samples of a track, and the bytes of
// its box moov when it comes in pieces (web_video_from).
const MOST_SAMPLES = 1 << 24;
export const MOST_MOOV = 64 << 20;

function boxes(b, start, end, into = []) {
    const v = new DataView(b.buffer, b.byteOffset, b.byteLength);
    let at = start;
    while (at + 8 <= end) {
        let size = v.getUint32(at);
        const kind = String.fromCharCode(b[at + 4], b[at + 5], b[at + 6], b[at + 7]);
        let body = at + 8;
        if (size === 1) {
            if (at + 16 > end) break;
            size = Number(v.getBigUint64(at + 8));
            body = at + 16;
        } else if (size === 0) {
            size = end - at;
        }
        if (size < body - at || at + size > end) break;
        into.push({ kind, at, body, end: at + size });
        at += size;
    }
    return into;
}

const child = (b, box, kind) => (box ? boxes(b, box.body, box.end).find((x) => x.kind === kind) : undefined);

// The length of a descriptor of MPEG-4 (esds): [length, place after it].
function descriptorLength(b, at, end) {
    let n = 0;
    for (let i = 0; i < 4 && at < end; i++) {
        const c = b[at++];
        n = (n << 7) | (c & 127);
        if ((c & 128) === 0) return [n, at];
    }
    return [-1, at];
}

// The object type and the AudioSpecificConfig of a box esds: null when it
// has none.
function readEsds(b, esds) {
    let at = esds.body + 4;
    const end = esds.end;
    if (b[at] !== 3) return null;
    let [n, after] = descriptorLength(b, at + 1, end);
    if (n < 0) return null;
    at = after;
    const flags = b[at + 2];
    at += 3;
    if (flags & 0x80) at += 2;
    if (flags & 0x40) at += 1 + b[at];
    if (flags & 0x20) at += 2;
    if (at >= end || b[at] !== 4) return null;
    [n, after] = descriptorLength(b, at + 1, end);
    if (n < 13) return null;
    const objectType = b[after];
    at = after + 13;
    if (at >= end || b[at] !== 5) return { objectType, config: null };
    [n, after] = descriptorLength(b, at + 1, end);
    if (n < 0 || after + n > end) return null;
    return { objectType, config: b.slice(after, after + n) };
}

// Which sound, for WebCodecs: the codec and its description, from the
// entry of the box stsd; null when this reader does not know it.
function soundOf(b, v, entry) {
    // an entry of QuickTime of version 1 or 2 has more fields before its boxes
    const version = v.getUint16(entry.body + 8);
    const inner = entry.body + 28 + (version === 1 ? 16 : version === 2 ? 36 : 0);
    if (inner > entry.end) return null;
    const found = boxes(b, inner, entry.end);
    const wave = found.find((x) => x.kind === "wave");
    if (wave) boxes(b, wave.body, wave.end, found);
    if (entry.kind === "mp4a") {
        const esds = found.find((x) => x.kind === "esds");
        const es = esds && readEsds(b, esds);
        if (!es) return null;
        if (es.objectType === 0x40 && es.config && es.config.length >= 2) {
            let aot = es.config[0] >> 3;
            if (aot === 31) aot = 32 + (((es.config[0] & 7) << 3) | (es.config[1] >> 5));
            return { codec: "mp4a.40." + aot, description: es.config, aac: true };
        }
        if (es.objectType === 0x6b || es.objectType === 0x69) return { codec: "mp3", description: null, aac: false };
        return null;
    }
    if (entry.kind === "Opus") {
        // dOps as the head of Ogg Opus, which WebCodecs takes
        const d = found.find((x) => x.kind === "dOps");
        if (!d || d.end - d.body < 11) return null;
        const o = new DataView(b.buffer, b.byteOffset + d.body, d.end - d.body);
        const family = o.getUint8(10), channels = o.getUint8(1);
        if (family && d.end - d.body < 13 + channels) return null;
        const head = new Uint8Array(19 + (family ? 2 + channels : 0));
        const h = new DataView(head.buffer);
        head.set([79, 112, 117, 115, 72, 101, 97, 100, 1, channels]);
        h.setUint16(10, o.getUint16(2), true);
        h.setUint32(12, o.getUint32(4), true);
        h.setInt16(16, o.getInt16(8), true);
        head[18] = family;
        if (family) head.set(b.subarray(d.body + 11, d.body + 13 + channels), 19);
        return { codec: "opus", description: head, aac: false };
    }
    if (entry.kind === "fLaC") {
        const d = found.find((x) => x.kind === "dfLa");
        if (!d) return null;
        const blocks = b.subarray(d.body + 4, d.end);
        const description = new Uint8Array(4 + blocks.length);
        description.set([102, 76, 97, 67]);
        description.set(blocks, 4);
        return { codec: "flac", description, aac: false };
    }
    return null;
}

// The tracks of the movie in b (a whole file, or its box moov alone: the
// places of the samples are those of the file): for each track of
// pictures or sound its samples in the order of decoding ({ offset, size,
// dts, cts, duration, key }, in the units of timescale), what WebCodecs
// needs (codec, description), and shift, the seconds to add to
// cts / timescale for the time at which a sample is shown (the edit list
// of the track).  null when there is no box moov.
export function readMovie(b) {
    const v = new DataView(b.buffer, b.byteOffset, b.byteLength);
    const moov = boxes(b, 0, b.length).find((x) => x.kind === "moov");
    const mvhd = child(b, moov, "mvhd");
    if (!mvhd) return null;
    const movieScale = (b[mvhd.body] === 1 ? v.getUint32(mvhd.body + 20) : v.getUint32(mvhd.body + 12)) || 1000;
    const tracks = [];
    for (const trak of boxes(b, moov.body, moov.end).filter((x) => x.kind === "trak")) {
        const track = readTrack(b, v, trak, movieScale);
        if (track) tracks.push(track);
    }
    return { tracks, video: tracks.find((t) => t.kind === "video") || null,
        audio: tracks.find((t) => t.kind === "audio") || null };
}

function readTrack(b, v, trak, movieScale) {
    const mdia = child(b, trak, "mdia");
    const hdlr = child(b, mdia, "hdlr");
    if (!hdlr || hdlr.body + 12 > hdlr.end) return null;
    const handler = String.fromCharCode(...b.subarray(hdlr.body + 8, hdlr.body + 12));
    if (handler !== "vide" && handler !== "soun") return null;
    const tkhd = child(b, trak, "tkhd");
    const mdhd = child(b, mdia, "mdhd");
    const stbl = child(b, child(b, mdia, "minf"), "stbl");
    const stsd = child(b, stbl, "stsd");
    if (!tkhd || !mdhd || !stbl || !stsd) return null;
    const timescale = b[mdhd.body] === 1 ? v.getUint32(mdhd.body + 20) : v.getUint32(mdhd.body + 12);
    const entry = boxes(b, stsd.body + 8, stsd.end)[0];
    if (timescale === 0 || !entry) return null;
    const track = { kind: handler === "vide" ? "video" : "audio", timescale, samples: [], shift: 0,
        codec: null, description: null, aac: false, entry: null, width: 0, height: 0, turn: 0, matrix: null,
        size: null, channels: 0, rate: 0 };
    if (track.kind === "video") {
        if ((entry.kind !== "avc1" && entry.kind !== "avc3") || entry.body + 78 > entry.end) return null;
        // the matrix of tkhd: a turn of 90, 180 or 270 degrees
        const tv = b[tkhd.body] === 1 ? 52 : 40;
        if (tkhd.body + tv + 44 > tkhd.end) return null;
        const ma = v.getInt32(tkhd.body + tv), mb = v.getInt32(tkhd.body + tv + 4);
        track.turn = ma === 0 && mb > 0 ? 90 : ma === 0 && mb < 0 ? 270 : ma < 0 ? 180 : 0;
        track.matrix = b.slice(tkhd.body + tv, tkhd.body + tv + 36);
        track.size = b.slice(tkhd.body + tv + 36, tkhd.body + tv + 44);
        track.width = v.getUint16(entry.body + 24);
        track.height = v.getUint16(entry.body + 26);
        const avcC = boxes(b, entry.body + 78, entry.end).find((x) => x.kind === "avcC");
        if (!avcC || avcC.end - avcC.body < 4) return null;
        track.description = b.slice(avcC.body, avcC.end);
        track.codec = "avc1." + [1, 2, 3].map((i) => track.description[i].toString(16).padStart(2, "0")).join("");
        track.entry = b.slice(entry.at, entry.end);
    } else {
        if (entry.body + 28 > entry.end) return null;
        track.channels = v.getUint16(entry.body + 16);
        track.rate = (v.getUint32(entry.body + 24) >>> 16) || timescale;
        const sound = soundOf(b, v, entry);
        if (sound) Object.assign(track, sound);
        track.entry = b.slice(entry.at, entry.end);
    }
    // the edit list: empty edits first (the track begins later), then the
    // time of the media where it begins
    const elst = child(b, child(b, trak, "edts"), "elst");
    if (elst) {
        const wide = b[elst.body] === 1;
        const step = wide ? 20 : 12;
        let empty = 0;
        for (let i = 0, n = v.getUint32(elst.body + 4), at = elst.body + 8; i < n && at + step <= elst.end; i++, at += step) {
            const length = wide ? Number(v.getBigUint64(at)) : v.getUint32(at);
            const media = wide ? Number(v.getBigInt64(at + 8)) : v.getInt32(at + 4);
            if (media === -1) {
                empty += length / movieScale;
                continue;
            }
            track.shift = empty - media / timescale;
            break;
        }
    }
    return readSamples(b, v, stbl, track) ? track : null;
}

// The samples of the box stbl: their sizes, places, times and which are
// key frames, as far as the boxes hold them (a count that a box cannot
// hold is not believed).
function readSamples(b, v, stbl, track) {
    const table = (kind) => child(b, stbl, kind);
    const stsz = table("stsz"), stsc = table("stsc"), stts = table("stts");
    const co = table("stco") || table("co64");
    if (!stsz || !stsc || !stts || !co) return false;
    const wide = co.kind === "co64";
    const fixed = v.getUint32(stsz.body + 4);
    const count = Math.min(v.getUint32(stsz.body + 8), MOST_SAMPLES);
    if (!fixed && stsz.body + 12 + 4 * count > stsz.end) return false;
    const size = (i) => fixed || v.getUint32(stsz.body + 12 + 4 * i);
    const offsets = [];
    const chunks = Math.min(v.getUint32(co.body + 4), Math.floor((co.end - co.body - 8) / (wide ? 8 : 4)));
    for (let i = 0; i < chunks; i++) {
        offsets.push(wide ? Number(v.getBigUint64(co.body + 8 + 8 * i)) : v.getUint32(co.body + 8 + 4 * i));
    }
    const runs = [];
    for (let i = 0, n = v.getUint32(stsc.body + 4); i < n && stsc.body + 20 + 12 * i <= stsc.end; i++) {
        runs.push([v.getUint32(stsc.body + 8 + 12 * i), v.getUint32(stsc.body + 12 + 12 * i)]);
    }
    // the times: a run of stts may claim more samples than there are
    const deltas = new Uint32Array(count);
    let s = 0;
    for (let i = 0, n = v.getUint32(stts.body + 4); i < n && s < count && stts.body + 16 + 8 * i <= stts.end; i++) {
        const k = v.getUint32(stts.body + 8 + 8 * i), d = v.getUint32(stts.body + 12 + 8 * i);
        for (let j = 0; j < k && s < count; j++) deltas[s++] = d;
    }
    for (; s < count; s++) deltas[s] = s > 0 ? deltas[s - 1] : 1;
    const shifts = new Int32Array(count);
    const ctts = table("ctts");
    if (ctts) {
        s = 0;
        for (let i = 0, n = v.getUint32(ctts.body + 4); i < n && s < count && ctts.body + 16 + 8 * i <= ctts.end; i++) {
            const k = v.getUint32(ctts.body + 8 + 8 * i), d = v.getInt32(ctts.body + 12 + 8 * i);
            for (let j = 0; j < k && s < count; j++) shifts[s++] = d;
        }
    }
    const stss = table("stss");
    const keys = new Set();
    if (stss) {
        for (let i = 0, n = v.getUint32(stss.body + 4); i < n && stss.body + 12 + 4 * i <= stss.end; i++) {
            keys.add(v.getUint32(stss.body + 8 + 4 * i) - 1);
        }
    }
    s = 0;
    let dts = 0, run = 0;
    for (let c = 0; c < offsets.length && s < count; c++) {
        while (run + 1 < runs.length && runs[run + 1][0] - 1 <= c) run++;
        const per = runs.length && runs[run][0] - 1 <= c ? runs[run][1] : 0;
        let at = offsets[c];
        for (let j = 0; j < per && s < count; j++, s++) {
            track.samples.push({ offset: at, size: size(s), dts, cts: dts + shifts[s], key: !stss || keys.has(s),
                duration: deltas[s] || 1 });
            at += size(s);
            dts += deltas[s];
        }
    }
    return true;
}

// --- writing an MP4 ---

const u32 = (n) => [(n >>> 24) & 255, (n >>> 16) & 255, (n >>> 8) & 255, n & 255];
const u64 = (n) => [...u32(Math.floor(n / 2 ** 32)), ...u32(n % 2 ** 32)];
const u16 = (n) => [(n >>> 8) & 255, n & 255];
const text = (s) => [...s].map((c) => c.charCodeAt(0));
function box(kind, ...parts) {
    const body = parts.flat();
    return [...u32(8 + body.length), ...text(kind), ...body];
}
const full = (kind, version, flags, ...parts) => box(kind, [version, ...u32(flags).slice(1)], ...parts);
const MATRIX = [0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000].flatMap(u32);

// A descriptor of MPEG-4 (for esds), its length in four bytes.
const descriptor = (tag, body) => [tag, 0x80 | ((body.length >> 21) & 127), 0x80 | ((body.length >> 14) & 127),
    0x80 | ((body.length >> 7) & 127), body.length & 127, ...body];

// The entry mp4a of AAC with its AudioSpecificConfig, nothing else.
export function aacEntry(config, channels, rate) {
    const esds = full("esds", 0, 0, descriptor(3, [...u16(1), 0,
        ...descriptor(4, [0x40, 0x15, 0, 0, 0, ...u32(0), ...u32(0), ...descriptor(5, [...config])]),
        ...descriptor(6, [2])]));
    return box("mp4a", Array(6).fill(0), u16(1), Array(8).fill(0), u16(channels), u16(16), u16(0), u16(0),
        u32(rate < 65536 ? rate * 65536 : 0), esds);
}

// The boxes of a track, for an MP4 (chunks: its samples in chunks, each
// with its place in the file) or for the head of fragments (chunks null:
// no samples).
function trackBox(id, t, chunks, ms) {
    const sound = t.kind === "audio";
    const samples = chunks ? chunks.flat() : [];
    const runs = [];
    (chunks || []).forEach((c, i) => {
        if (!runs.length || runs[runs.length - 1][1] !== c.length) runs.push([i + 1, c.length]);
    });
    const stts = [];
    for (const s of samples) {
        if (stts.length && stts[stts.length - 1][1] === s.duration) stts[stts.length - 1][0]++;
        else stts.push([1, s.duration]);
    }
    const total = samples.reduce((a, s) => a + s.duration, 0);
    const places = (chunks || []).map((c) => c.place);
    const wide = places.some((p) => p >= 2 ** 32);
    // an empty edit for a track that begins later, and the units of its
    // media that it leaves out at its start
    const edits = [];
    if (t.delay > 0) edits.push([...u32(Math.round(t.delay * 1000)), ...u32(0xffffffff), ...u16(1), ...u16(0)]);
    if (t.delay > 0 || t.skip > 0 || t.length != null) edits.push([...u32(Math.round(ms - (t.delay || 0) * 1000)), ...u32(t.skip || 0), ...u16(1), ...u16(0)]);
    return box("trak",
        full("tkhd", 0, 3, u32(0), u32(0), u32(id), u32(0), u32(Math.round(ms)), Array(8).fill(0), u16(0), u16(0),
            u16(sound ? 0x100 : 0), u16(0), t.matrix ? [...t.matrix] : MATRIX,
            t.size ? [...t.size] : [...u32((sound ? 0 : t.width) * 65536), ...u32((sound ? 0 : t.height) * 65536)]),
        edits.length ? box("edts", full("elst", 0, 0, u32(edits.length), edits.flat())) : [],
        box("mdia",
            full("mdhd", 0, 0, u32(0), u32(0), u32(t.timescale), u32(total), u16(0x55c4), u16(0)),
            full("hdlr", 0, 0, u32(0), text(sound ? "soun" : "vide"), Array(12).fill(0),
                text(sound ? "SoundHandler" : "VideoHandler"), [0]),
            box("minf",
                sound ? full("smhd", 0, 0, u32(0)) : full("vmhd", 0, 1, Array(8).fill(0)),
                box("dinf", full("dref", 0, 0, u32(1), full("url ", 0, 1))),
                box("stbl",
                    full("stsd", 0, 0, u32(1), [...t.entry]),
                    full("stts", 0, 0, u32(stts.length), stts.flatMap(([k, d]) => [...u32(k), ...u32(d)])),
                    sound || !chunks ? [] : full("stss", 0, 0, u32(samples.filter((s) => s.key).length),
                        samples.flatMap((s, i) => (s.key ? u32(i + 1) : []))),
                    full("stsc", 0, 0, u32(runs.length), runs.flatMap(([first, n]) => [...u32(first), ...u32(n), ...u32(1)])),
                    full("stsz", 0, 0, u32(0), u32(samples.length), samples.flatMap((s) => u32(s.data.length))),
                    wide ? full("co64", 0, 0, u32(places.length), places.flatMap(u64))
                        : full("stco", 0, 0, u32(places.length), places.flatMap(u32))))));
}

// An MP4 of tracks, its box moov in front of its data, with no metadata
// and times of creation of 0.  A track is { kind, timescale, entry (the
// box of stsd), samples: [{ data, duration, key }], width, height, delay
// (seconds before it begins), skip (units of its timescale that it leaves
// out at its start), length (seconds that it sounds, when it ends before
// its samples do) }.  The samples of the tracks are written in turns of
// a second, so that a video that is played while it comes has both.
export function writeMovie(tracks) {
    const lengths = tracks.map((t) => {
        const total = t.samples.reduce((a, s) => a + s.duration, 0);
        const length = t.length != null ? t.length : (total - (t.skip || 0)) / t.timescale;
        return 1000 * (length + (t.delay || 0));
    });
    const ms = Math.round(Math.max(...lengths));
    const chunks = tracks.map(() => []);
    const order = [];
    const next = tracks.map(() => 0), time = tracks.map(() => 0);
    for (let second = 1; next.some((n, i) => n < tracks[i].samples.length); second++) {
        tracks.forEach((t, i) => {
            const chunk = [];
            while (next[i] < t.samples.length && time[i] / t.timescale < second) {
                const s = t.samples[next[i]++];
                chunk.push(s);
                time[i] += s.duration;
            }
            if (chunk.length) {
                chunks[i].push(chunk);
                order.push(chunk);
            }
        });
    }
    const size = order.reduce((a, c) => a + c.reduce((n, s) => n + s.data.length, 0), 0);
    const big = size + 16 > 2 ** 32;
    const ftyp = box("ftyp", text("isom"), u32(0x200), text("isom"), text("iso2"), text("avc1"), text("mp41"));
    const moov = () => box("moov",
        full("mvhd", 0, 0, u32(0), u32(0), u32(1000), u32(ms), u32(0x10000), u16(0x100), Array(10).fill(0), MATRIX,
            Array(24).fill(0), u32(tracks.length + 1)),
        ...tracks.map((t, i) => trackBox(i + 1, t, chunks[i], lengths[i])));
    // the places of the chunks: moov is as long with any of them, but for
    // stco turning into co64
    let start = 0, head = [];
    for (let round = 0; round < 3; round++) {
        let at = start;
        for (const c of order) {
            c.place = at;
            at += c.reduce((n, s) => n + s.data.length, 0);
        }
        head = moov();
        const next2 = ftyp.length + head.length + (big ? 16 : 8);
        if (next2 === start) break;
        start = next2;
    }
    const out = new Uint8Array(start + size);
    out.set(ftyp, 0);
    out.set(head, ftyp.length);
    out.set(big ? [...u32(1), ...text("mdat"), ...u64(16 + size)] : [...u32(8 + size), ...text("mdat")], ftyp.length + head.length);
    let at = start;
    for (const c of order) {
        for (const s of c) {
            out.set(s.data, at);
            at += s.data.length;
        }
    }
    return out;
}

// The track of pictures of chunks of VideoEncoder (timestamps in
// microseconds, from 0): in units of 90000 a second, each as long as
// until the next.
export function videoTrack(chunks, description, width, height) {
    const scale = 90000;
    const times = chunks.map((c) => Math.round(c.timestamp * scale / 1e6));
    const samples = chunks.map((c, i) => ({ data: c.data, key: c.type === "key",
        duration: Math.max(1, i + 1 < times.length ? times[i + 1] - times[i] : (times[i] - (times[i - 1] || 0)) || 3000) }));
    return { kind: "video", timescale: scale, entry: avcEntry(description, width, height), samples, width, height,
        delay: 0, skip: 0 };
}

// The entry avc1 of H.264 with its avcC, nothing else (a file of
// QuickTime has fiel, chrm, ... there, which MediaSource refuses).
export function avcEntry(description, width, height) {
    return box("avc1", Array(6).fill(0), u16(1), Array(16).fill(0), u16(width), u16(height),
        u32(0x480000), u32(0x480000), u32(0), u16(1), Array(32).fill(0), u16(0x18), u16(0xffff),
        box("avcC", [...description]));
}

// --- making a video anew ---

// What this browser can: 0 no video is made here; 1 videos are made
// (VideoDecoder and VideoEncoder of H.264), and their sound stays when it
// is AAC (what phones record), taken over as it is; 2 sound of other kinds
// that this browser reads stays too, made anew as AAC (AudioDecoder and
// AudioEncoder).
export async function videoReady() {
    if (typeof VideoEncoder === "undefined" || typeof VideoDecoder === "undefined") return 0;
    try {
        const e = await VideoEncoder.isConfigSupported({ codec: "avc1.42001f", width: 640, height: 360, bitrate: 1e6 });
        const d = await VideoDecoder.isConfigSupported({ codec: "avc1.42001f" });
        if (e.supported !== true || d.supported !== true) return 0;
    } catch {
        return 0;
    }
    if (typeof AudioEncoder === "undefined" || typeof AudioDecoder === "undefined") return 1;
    try {
        const a = await AudioEncoder.isConfigSupported({ codec: "mp4a.40.2", sampleRate: 48000, numberOfChannels: 2, bitrate: 128000 });
        return a.supported === true ? 2 : 1;
    } catch {
        return 1;
    }
}

// The sound of the track a (AAC) from origin to to (seconds of the
// source), taken over as it is: the frames that sound then, and the one
// before them, without which the first one does not decode, left out by
// the edit list of the new track.
function soundCopied(bytes, a, origin, to) {
    const shown = (s) => s.cts / a.timescale + a.shift;
    let first = -1, last = -1;
    a.samples.forEach((s, i) => {
        const t = shown(s);
        if (t + s.duration / a.timescale > origin && t < to) {
            if (first < 0) first = i;
            last = i;
        }
    });
    if (first < 0) return null;
    if (first > 0) first--;
    const start = shown(a.samples[first]);
    const samples = a.samples.slice(first, last + 1).map((s) => ({
        data: bytes.slice(s.offset, s.offset + s.size), duration: s.duration }));
    const delay = Math.max(0, start - origin);
    const end = shown(a.samples[last]) + a.samples[last].duration / a.timescale;
    return { kind: "audio", timescale: a.timescale, entry: aacEntry(a.description, a.channels || 2, a.rate || a.timescale),
        samples, delay, skip: start < origin ? Math.round((origin - start) * a.timescale) : 0,
        length: Math.min(end, to) - Math.max(start, origin) };
}

// The samples of its own start that the AAC encoder of this browser puts
// in front of the sound (2112 with the AudioToolbox of macOS): found once
// for each rate and number of channels, by a pulse encoded and decoded.
const primings = new Map();
async function aacPriming(config) {
    const name = config.sampleRate + "/" + config.numberOfChannels;
    if (primings.has(name)) return primings.get(name);
    const rate = config.sampleRate, channels = config.numberOfChannels;
    const frames = 8192, at = 3000;
    const pcm = new Float32Array(frames * channels);
    for (let c = 0; c < channels; c++) {
        for (let i = 0; i < 16; i++) pcm[c * frames + at + i] = 0.9 * Math.sin(Math.PI * (i + 0.5) / 16);
    }
    const chunks = [];
    let description = null;
    const encoder = new AudioEncoder({
        output: (chunk, meta) => {
            if (meta && meta.decoderConfig && meta.decoderConfig.description) description = meta.decoderConfig.description;
            chunks.push(chunk);
        },
        error: () => {},
    });
    encoder.configure(config);
    encoder.encode(new AudioData({ format: "f32-planar", sampleRate: rate, numberOfFrames: frames, numberOfChannels: channels,
        timestamp: 0, data: pcm }));
    await encoder.flush();
    encoder.close();
    let best = -1, peak = 0;
    const decoder = new AudioDecoder({
        output: (d) => {
            const x = new Float32Array(d.numberOfFrames);
            d.copyTo(x, { planeIndex: 0, format: "f32-planar" });
            const t0 = Math.round(d.timestamp * rate / 1e6);
            for (let i = 0; i < x.length; i++) {
                if (Math.abs(x[i]) > peak) {
                    peak = Math.abs(x[i]);
                    best = t0 + i;
                }
            }
            d.close();
        },
        error: () => {},
    });
    decoder.configure({ codec: "mp4a.40.2", sampleRate: rate, numberOfChannels: channels,
        description: description || undefined });
    for (const c of chunks) decoder.decode(c);
    await decoder.flush();
    decoder.close();
    // the pulse is highest in its middle, 8 samples in
    const priming = best < 0 || peak < 0.3 ? 0 : Math.max(0, best - at - 8);
    primings.set(name, priming);
    return priming;
}

// The sound of the track a (not AAC) from origin to to, made anew as AAC:
// decoded where this browser reads it, at most two channels; null when it
// cannot.
async function soundAnew(bytes, a, origin, to, stopped) {
    if (!a.codec || typeof AudioDecoder === "undefined" || typeof AudioEncoder === "undefined") return null;
    const rate = a.rate || a.timescale, channels = Math.min(a.channels || 2, 2);
    const input = { codec: a.codec, sampleRate: rate, numberOfChannels: a.channels || 2,
        description: a.description || undefined };
    const config = { codec: "mp4a.40.2", sampleRate: rate, numberOfChannels: channels, bitrate: 64000 * channels };
    try {
        if (!(await AudioDecoder.isConfigSupported(input)).supported) return null;
        if (!(await AudioEncoder.isConfigSupported(config)).supported) return null;
    } catch {
        return null;
    }
    const priming = await aacPriming(config);
    const shown = (s) => s.cts / a.timescale + a.shift;
    let last = -1;
    a.samples.forEach((s, i) => { if (shown(s) < to) last = i; });
    if (last < 0) return null;
    const chunks = [];
    let description = null, failed = null, begun = -1, kept = 0;
    const encoder = new AudioEncoder({
        output: (chunk, meta) => {
            if (meta && meta.decoderConfig && meta.decoderConfig.description) {
                description = new Uint8Array(meta.decoderConfig.description);
            }
            const data = new Uint8Array(chunk.byteLength);
            chunk.copyTo(data);
            chunks.push({ data, duration: 1024 });
        },
        error: (e) => { failed = e; },
    });
    encoder.configure(config);
    const decoder = new AudioDecoder({
        output: (d) => {
            const t = d.timestamp / 1e6, n = d.numberOfFrames;
            const from = Math.max(0, Math.round((origin - t) * d.sampleRate));
            const until = Math.min(n, Math.round((to - t) * d.sampleRate));
            if (until > from && !failed && d.sampleRate === rate) {
                const pcm = new Float32Array((until - from) * channels);
                for (let c = 0; c < channels; c++) {
                    const plane = new Float32Array(n);
                    d.copyTo(plane, { planeIndex: Math.min(c, d.numberOfChannels - 1), format: "f32-planar" });
                    pcm.set(plane.subarray(from, until), c * (until - from));
                }
                if (begun < 0) begun = t + from / rate;
                encoder.encode(new AudioData({ format: "f32-planar", sampleRate: rate, numberOfFrames: until - from,
                    numberOfChannels: channels, timestamp: Math.round((begun + kept / rate - origin) * 1e6), data: pcm }));
                kept += until - from;
            }
            d.close();
        },
        error: (e) => { failed = e; },
    });
    // from the start of the sound: a decoder leaves out what its codec
    // puts in front only there (Opus: its pre-skip), and drops as many
    // samples of the sound when it begins later
    decoder.configure(input);
    for (let i = 0; i <= last && !failed && !stopped(); i++) {
        const s = a.samples[i];
        decoder.decode(new EncodedAudioChunk({ type: "key", timestamp: Math.round(shown(s) * 1e6),
            duration: Math.round(s.duration / a.timescale * 1e6), data: bytes.subarray(s.offset, s.offset + s.size) }));
        while (decoder.decodeQueueSize > 16 || encoder.encodeQueueSize > 16) await new Promise((r) => setTimeout(r, 1));
    }
    await decoder.flush();
    decoder.close();
    await encoder.flush();
    encoder.close();
    if (failed || stopped() || !description || chunks.length === 0 || kept === 0) return null;
    return { kind: "audio", timescale: rate, entry: aacEntry(description, channels, rate), samples: chunks,
        delay: Math.max(0, begun - origin), skip: priming, length: kept / rate };
}

// The video of the bytes from fromMs to toMs (0: to its end), lines high
// (0: as it is), upright, with its sound when sound and this browser can
// (videoReady); frame(ms, rgba, width, height) may change each frame in
// place; progress(thousandths).  The bytes of the MP4, or null.
export async function makeVideo(bytes, fromMs, toMs, lines, sound, mostBytes, frame, progress, stopped) {
    const movie = readMovie(bytes);
    const track = movie && movie.video;
    if (!track || track.samples.length === 0) return null;
    const scale = track.timescale;
    // times in microseconds, when the frames are shown
    const shown = (s) => Math.round((s.cts / scale + track.shift) * 1e6);
    const end = track.samples.reduce((a, s) => Math.max(a, shown(s) + Math.round(s.duration * 1e6 / scale)), 0);
    const from = Math.round(fromMs * 1000);
    const to = toMs > 0 ? Math.min(Math.round(toMs * 1000), end) : end;
    // the first frame of the part is the time 0 of the new video
    let origin = Infinity;
    for (const s of track.samples) {
        const t = shown(s);
        if (t >= from && t < to && t < origin) origin = t;
    }
    if (to <= from || origin === Infinity) return null;
    const seconds = (to - origin) / 1e6;
    let audio = null;
    if (sound && movie.audio && movie.audio.samples.length > 0) {
        audio = movie.audio.aac ? soundCopied(bytes, movie.audio, origin / 1e6, to / 1e6)
            : await soundAnew(bytes, movie.audio, origin / 1e6, to / 1e6, stopped);
    }
    const audioBytes = audio ? audio.samples.reduce((n, s) => n + s.data.length, 0) : 0;
    const turned = track.turn === 90 || track.turn === 270;
    const uw = turned ? track.height : track.width, uh = turned ? track.width : track.height;
    const even = (x) => Math.max(2, Math.round(x / 2) * 2);
    const h = even(lines > 0 ? Math.min(lines, uh) : uh), w = even(h * uw / uh);
    let rate = 2.5e6 * w * h / (1280 * 720);
    if (mostBytes > 0) rate = Math.min(rate, Math.max((mostBytes - audioBytes) * 8 * 0.94 / seconds, 1e5));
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
            const t = vf.timestamp;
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
            const duration = vf.duration;
            vf.close();
            if (frame) {
                const image = brush.getImageData(0, 0, w, h);
                frame(Math.round((t - origin) / 1000), image.data, w, h);
                brush.putImageData(image, 0, 0);
            }
            const out = new VideoFrame(canvas, { timestamp: t - origin, duration });
            encoder.encode(out, { keyFrame: made % 60 === 0 });
            out.close();
            made++;
            progress(Math.min(1000, Math.round((t - origin) * 1000 / (to - origin))));
        },
        error: (e) => { failed = e; },
    });
    decoder.configure({ codec: track.codec, codedWidth: track.width, codedHeight: track.height, description: track.description });
    // from the last key frame shown at or before from
    let first = 0;
    track.samples.forEach((s, i) => { if (s.key && shown(s) <= from) first = i; });
    for (let i = first; i < track.samples.length && !failed && !stopped(); i++) {
        const s = track.samples[i];
        if (shown(s) > to + 1e6) break;
        decoder.decode(new EncodedVideoChunk({ type: s.key ? "key" : "delta", timestamp: shown(s),
            duration: Math.round(s.duration * 1e6 / scale), data: bytes.subarray(s.offset, s.offset + s.size) }));
        while (decoder.decodeQueueSize > 4) await new Promise((r) => setTimeout(r, 1));
    }
    await decoder.flush();
    decoder.close();
    await encoder.flush();
    encoder.close();
    if (failed || stopped() || !description || chunks.length === 0) return null;
    const picture = videoTrack(chunks, description, w, h);
    if (audio) {
        const length = picture.samples.reduce((n, s) => n + s.duration, 0) / picture.timescale;
        audio.length = Math.min(audio.length, length - audio.delay);
    }
    return writeMovie(audio && audio.length > 0 ? [picture, audio] : [picture]);
}

// --- a video that plays while it comes ---

// The pieces of a file that came, in the order of their places, none over
// another.
class Pieces {
    constructor() {
        this.list = [];             // [{ at, data }]
        this.bytes = 0;
    }

    // the index of the first piece that ends after at
    find(at) {
        let lo = 0, hi = this.list.length;
        while (lo < hi) {
            const mid = (lo + hi) >> 1;
            const p = this.list[mid];
            if (p.at + p.data.length <= at) lo = mid + 1;
            else hi = mid;
        }
        return lo;
    }

    // the bytes of data at the place at that no piece has yet
    add(at, data) {
        const end = at + data.length;
        let i = this.find(at), p = at;
        while (p < end) {
            const q = this.list[i];
            if (q && q.at <= p) {
                p = q.at + q.data.length;
                i++;
                continue;
            }
            const stop = q ? Math.min(end, q.at) : end;
            this.list.splice(i, 0, { at: p, data: data.slice(p - at, stop - at) });
            this.bytes += stop - p;
            i++;
            p = stop;
        }
    }

    // the first place of [at, at + n) that no piece has, or -1
    missing(at, n) {
        let i = this.find(at), p = at;
        while (p < at + n) {
            const q = this.list[i++];
            if (!q || q.at > p) return p;
            p = q.at + q.data.length;
        }
        return -1;
    }

    // the bytes [at, at + n), or null when some have not come
    read(at, n) {
        if (this.missing(at, n) >= 0) return null;
        let i = this.find(at);
        const first = this.list[i];
        if (first.at <= at && at + n <= first.at + first.data.length) return first.data.subarray(at - first.at, at - first.at + n);
        const out = new Uint8Array(n);
        for (let p = at; p < at + n;) {
            const q = this.list[i++];
            const k = Math.min(q.data.length - (p - q.at), at + n - p);
            out.set(q.data.subarray(p - q.at, p - q.at + k), p - at);
            p += k;
        }
        return out;
    }

    // keep what may be needed from the places on (where each track goes
    // on), and at most most bytes: what lies farthest ahead of all of them
    // goes first
    trim(places, most) {
        const low = Math.min(...places);
        let drop = 0;
        while (drop < this.list.length && this.list[drop].at + this.list[drop].data.length <= low) {
            this.bytes -= this.list[drop++].data.length;
        }
        if (drop) this.list.splice(0, drop);
        const far = (q) => Math.min(...places.map((p) => (q.at >= p ? q.at - p : q.at + q.data.length > p ? 0 : Infinity)));
        while (this.bytes > most && this.list.length > 0) {
            let worst = 0;
            for (let i = 1; i < this.list.length; i++) if (far(this.list[i]) >= far(this.list[worst])) worst = i;
            this.bytes -= this.list.splice(worst, 1)[0].data.length;
        }
    }
}

const AHEAD = 30;               // seconds made ready ahead of the place that plays
const BEHIND = 20;              // and kept behind it
const MOST_KEPT = 32 << 20;     // bytes that came and wait for their turn
const MOST_FRAGMENT = 1 << 20;  // bytes of samples in one fragment
const MOST_SAMPLE = 16 << 20;   // bytes of one sample (less than MOST_KEPT)
const MOST_BOXES = 4096;        // boxes of the file passed over to find moov

// The head of the fragments of one track: ftyp and moov with the track
// alone, no samples, and mvex.
function fragmentHead(t) {
    const ftyp = box("ftyp", text("isom"), u32(0x200), text("isom"), text("iso6"), text("mp41"));
    const moov = box("moov",
        full("mvhd", 0, 0, u32(0), u32(0), u32(1000), u32(0), u32(0x10000), u16(0x100), Array(10).fill(0), MATRIX,
            Array(24).fill(0), u32(2)),
        trackBox(1, { ...t, delay: 0, skip: 0, length: null }, null, 0),
        box("mvex", full("trex", 0, 0, u32(1), u32(1), u32(0), u32(0), u32(0))));
    return Uint8Array.from([...ftyp, ...moov]);
}

// A fragment of the samples of one track: moof, and mdat with their bytes.
function fragment(sequence, samples, data, video) {
    const negative = samples.some((s) => s.cts < s.dts);
    const flags = 0x1 | 0x100 | 0x200 | 0x400 | (video ? 0x800 : 0);
    const entries = samples.flatMap((s) => [...u32(s.duration), ...u32(s.size),
        ...u32(!video || s.key ? 0x02000000 : 0x01010000), ...(video ? u32(s.cts - s.dts) : [])]);
    const moof = (offset) => box("moof", full("mfhd", 0, 0, u32(sequence)),
        box("traf", full("tfhd", 0, 0x020000, u32(1)), full("tfdt", 1, 0, u64(samples[0].dts)),
            full("trun", negative ? 1 : 0, flags, u32(samples.length), u32(offset), entries)));
    const head = moof(moof(0).length + 8);
    const out = new Uint8Array(head.length + 8 + data.length);
    out.set(head, 0);
    out.set([...u32(8 + data.length), ...text("mdat")], head.length);
    out.set(data, head.length + 8);
    return out;
}

// The video element plays an MP4 of size bytes that come from ask(at),
// which asks for the bytes at at, and give(at, data), which gives as many
// as there are from there, now or later.  Its box moov is read first,
// wherever it is; then the samples of the time that plays and of the next
// AHEAD seconds go to MediaSource as fragments, a source buffer for each
// track, also after a jump.  ask(-1) once when it cannot play the file so
// (no MediaSource in this browser, a file that it cannot read).
export class VideoFeed {
    constructor(video, size, ask) {
        this.video = video;
        this.size = size;
        this.ask = ask;
        this.pieces = new Pieces();
        this.asked = new Map();     // place -> when it was asked for
        this.empty = -1;            // a place that had nothing, asked again later
        this.at = 0;                // the place of the next box of the file that is read for moov
        this.tracks = null;
        this.failed = false;
        this.closed = false;
        this.busy = false;
        this.again = false;
        this.sequence = 1;
        this.ended = false;
        this.boxes = 0;
        this.on = [];
        const Source = globalThis.ManagedMediaSource || globalThis.MediaSource;
        if (!Source) {
            this.fail("this browser has no MediaSource");
            return;
        }
        this.managed = Source === globalThis.ManagedMediaSource;
        this.source = new Source();
        if (this.managed) video.disableRemotePlayback = true;
        this.address = URL.createObjectURL(this.source);
        const listen = (target, name, f) => {
            target.addEventListener(name, f);
            this.on.push([target, name, f]);
        };
        this.listen = listen;
        listen(this.source, "sourceopen", () => this.pump());
        if (this.managed) {
            listen(this.source, "startstreaming", () => this.pump());
            listen(this.source, "endstreaming", () => this.pump());
        }
        listen(video, "seeking", () => this.seek());
        listen(video, "timeupdate", () => this.pump());
        listen(video, "waiting", () => this.pump());
        video.src = this.address;
    }

    // the bytes at at from the program
    give(at, data) {
        if (this.closed) return;
        this.asked.delete(at);
        if (at < 0 || at >= this.size) return;
        const n = Math.min(data.length, this.size - at);
        if (n === 0) {
            // nothing there now: asked again in a second
            this.empty = at;
            setTimeout(() => {
                if (this.empty === at) this.empty = -1;
                this.pump();
            }, 1000);
            return;
        }
        this.pieces.add(at, data.subarray(0, n));
        this.pieces.trim(this.places(), this.tracks ? MOST_KEPT : MOST_MOOV + MOST_KEPT);
        this.pump();
    }

    close() {
        this.closed = true;
        for (const [target, name, f] of this.on) target.removeEventListener(name, f);
        if (this.address) URL.revokeObjectURL(this.address);
    }

    request(at) {
        if (this.asked.has(at) || at === this.empty) return;
        this.asked.set(at, Date.now());
        // a place asked for long ago that had no answer is forgotten
        if (this.asked.size > 16) this.asked.delete(this.asked.keys().next().value);
        this.ask(at);
    }

    fail(why) {
        if (this.failed || this.closed) return;
        console.error("web_video_from:", why);
        this.failed = true;
        this.ask(-1);
    }

    async pump() {
        if (this.busy) {
            this.again = true;
            return;
        }
        this.busy = true;
        try {
            do {
                this.again = false;
                if (!this.closed && !this.failed) this.step();
            } while (this.again);
        } catch (e) {
            this.fail(e);
        }
        this.busy = false;
    }

    step() {
        if (!this.tracks) {
            this.head();
            return;
        }
        if (this.source.readyState === "closed") return;
        if (!this.tracks[0].buffer) this.open();
        if (this.tracks.some((t) => t.buffer.updating)) return;
        this.feed();
    }

    // the box moov, from the boxes of the file in turn
    head() {
        while (this.at < this.size && this.boxes++ < MOST_BOXES) {
            const n = Math.min(16, this.size - this.at);
            const head = this.pieces.read(this.at, n);
            if (!head) {
                this.request(this.pieces.missing(this.at, n));
                return;
            }
            const v = new DataView(head.buffer, head.byteOffset, head.byteLength);
            if (n < 8) break;
            let size = v.getUint32(0);
            if (size === 1 && n >= 16) size = Number(v.getBigUint64(8));
            const kind = String.fromCharCode(...head.subarray(4, 8));
            if (size < 8 || this.at + size > this.size) {
                if (size === 0 && kind !== "moov") break;
                size = this.size - this.at;
            }
            if (kind === "moov") {
                if (size > MOST_MOOV) break;
                const moov = this.pieces.read(this.at, size);
                if (!moov) {
                    this.request(this.pieces.missing(this.at, size));
                    return;
                }
                this.start(readMovie(moov));
                return;
            }
            this.at += size;
        }
        this.fail("the file has no box moov that can be read");
    }

    // the tracks that MediaSource takes
    start(movie) {
        const tracks = [];
        for (const t of movie ? movie.tracks : []) {
            const type = (t.kind === "video" ? "video" : "audio") + `/mp4; codecs="${t.codec}"`;
            if (!t.codec || !this.source.constructor.isTypeSupported(type)) continue;
            // entries of their own, with nothing but what the decoder needs
            if (t.kind === "video") t.entry = Uint8Array.from(avcEntry(t.description, t.width, t.height));
            else if (t.aac) t.entry = Uint8Array.from(aacEntry(t.description, t.channels || 2, t.rate || t.timescale));
            if (!t.entry || t.samples.length === 0) continue;
            const times = t.samples.map((s) => s.cts / t.timescale + t.shift);
            tracks.push(Object.assign(t, { type, times, next: 0, buffer: null }));
            if (tracks.filter((x) => x.kind === t.kind).length > 1) tracks.pop();
        }
        if (tracks.length === 0) {
            this.fail("no track that this browser plays");
            return;
        }
        this.tracks = tracks;
        this.duration = Math.max(...tracks.map((t) => {
            const last = t.samples.length - 1;
            return t.times.reduce((a, x) => Math.max(a, x), 0) + t.samples[last].duration / t.timescale;
        }));
        this.pieces.trim(this.places(), MOST_KEPT);
        this.again = true;
    }

    open() {
        if (this.source.readyState !== "open") return;
        this.source.duration = this.duration;
        for (const t of this.tracks) {
            t.buffer = this.source.addSourceBuffer(t.type);
            // the edit list of the track: its samples shown earlier or later
            t.buffer.timestampOffset = t.shift;
            this.listen(t.buffer, "updateend", () => this.pump());
            this.listen(t.buffer, "error", () => this.fail("the source buffer failed"));
            t.buffer.appendBuffer(fragmentHead(t));
        }
    }

    // the places in the file where the tracks go on (before moov: where it
    // is looked for)
    places() {
        if (!this.tracks) return [this.at];
        const places = this.tracks.filter((t) => t.next < t.samples.length).map((t) => t.samples[t.next].offset);
        return places.length ? places : [this.size];
    }

    // whether the time x is in a range that the buffer of t has
    has(t, x) {
        const r = t.buffer.buffered;
        for (let i = 0; i < r.length; i++) if (r.start(i) <= x && x < r.end(i)) return true;
        return false;
    }

    // after a jump: each track from the time of the jump, the video from
    // its key frame before it, where the buffer does not have it
    seek() {
        if (!this.tracks) return;
        const x = this.video.currentTime;
        for (const t of this.tracks) {
            if (t.buffer && this.has(t, x)) continue;
            let i = 0;
            t.samples.forEach((s, k) => {
                if (t.times[k] <= x && (s.key || t.kind === "audio")) i = k;
            });
            t.next = i;
        }
        this.ended = false;
        this.empty = -1;
        this.pump();
    }

    // the samples [i, j) of the next fragment of t
    fragmentOf(t) {
        const i = t.next;
        let j = i + 1, bytes = t.samples[i].size;
        while (j < t.samples.length && bytes + t.samples[j].size <= MOST_FRAGMENT) {
            if (t.kind === "video" ? t.samples[j].key || j - i >= 300 : t.times[j] - t.times[i] >= 1) break;
            bytes += t.samples[j++].size;
        }
        return j;
    }

    feed() {
        const now = this.video.currentTime;
        // behind: taken away
        for (const t of this.tracks) {
            const r = t.buffer.buffered;
            if (r.length > 0 && r.start(0) < now - BEHIND - 5) {
                t.buffer.remove(0, now - BEHIND);
                return;
            }
        }
        if (this.managed && this.source.streaming === false) return;
        // ahead: the track that is the farthest behind
        let t = null;
        for (const x of this.tracks) {
            // what its buffer has already is passed over, from fragment to
            // fragment (a fragment of video begins with a key frame)
            while (x.next < x.samples.length) {
                const j = this.fragmentOf(x);
                const endTime = x.times[j - 1] + x.samples[j - 1].duration / x.timescale;
                if (!this.has(x, Math.max(x.times[x.next], 0)) || !this.has(x, endTime - 0.001)) break;
                x.next = j;
            }
            if (x.next < x.samples.length && (!t || x.times[x.next] < t.times[t.next])) t = x;
        }
        if (!t) {
            if (!this.ended && this.source.readyState === "open") {
                this.ended = true;
                this.source.endOfStream();
            }
            return;
        }
        if (t.times[t.next] > now + AHEAD) return;
        const j = this.fragmentOf(t);
        const samples = t.samples.slice(t.next, j);
        if (samples.some((s) => s.size > MOST_SAMPLE || s.offset + s.size > this.size)) {
            this.fail("a sample that is not in the file");
            return;
        }
        // the bytes of the samples, which may lie in chunks apart
        for (const s of samples) {
            const missing = this.pieces.missing(s.offset, s.size);
            if (missing >= 0) {
                this.request(missing);
                return;
            }
        }
        const data = new Uint8Array(samples.reduce((n, s) => n + s.size, 0));
        let at = 0;
        for (const s of samples) {
            data.set(this.pieces.read(s.offset, s.size), at);
            at += s.size;
        }
        try {
            t.buffer.appendBuffer(fragment(this.sequence++, samples, data, t.kind === "video"));
        } catch (e) {
            if (e.name !== "QuotaExceededError") throw e;
            // full: what lies farthest from the place that plays goes
            for (const x of this.tracks) {
                const r = x.buffer.buffered;
                if (r.length > 0 && r.end(r.length - 1) > now + AHEAD + 5) {
                    x.buffer.remove(now + AHEAD, Infinity);
                    return;
                }
                if (r.length > 0 && r.start(0) < now - 2) {
                    x.buffer.remove(0, now - 1);
                    return;
                }
            }
            return;
        }
        t.next = j;
        this.ended = false;
        this.pieces.trim(this.places(), MOST_KEPT);
    }
}
