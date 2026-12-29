// media.js: the camera, pictures that the person picks or takes, and
// pictures made anew, for web/page.js (lib/web.al).
//
// A picture leaves the device only after it was opened and written anew
// (web_jpeg), so that none of the camera's notes on place, time and device
// go along.  Its size is read from its first bytes before its points are
// unpacked, and refused when it is too large.

// The most points of a picture that is opened, and the most on a side.
export const MOST_POINTS = 100000000;
export const MOST_SIDE = 32768;

// --- the size of a picture from its first bytes ---

// { type, width, height } of a JPEG, PNG, GIF or WebP, or null.
export function pictureHead(b) {
    const u16 = (i) => (b[i] << 8) | b[i + 1];
    const le16 = (i) => b[i] | (b[i + 1] << 8);
    const u32 = (i) => ((b[i] << 24) >>> 0) + (b[i + 1] << 16) + (b[i + 2] << 8) + b[i + 3];
    if (b.length >= 24 && b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47) {
        return { type: "image/png", width: u32(16), height: u32(20) };
    }
    if (b.length >= 10 && b[0] === 0x47 && b[1] === 0x49 && b[2] === 0x46) {
        return { type: "image/gif", width: le16(6), height: le16(8) };
    }
    if (b.length >= 30 && b[0] === 0x52 && b[1] === 0x49 && b[2] === 0x46 && b[3] === 0x46
        && b[8] === 0x57 && b[9] === 0x45 && b[10] === 0x42 && b[11] === 0x50) {
        const kind = String.fromCharCode(b[12], b[13], b[14], b[15]);
        if (kind === "VP8 ") return { type: "image/webp", width: le16(26) & 0x3fff, height: le16(28) & 0x3fff };
        if (kind === "VP8L") {
            const bits = b[21] | (b[22] << 8) | (b[23] << 16) | (b[24] << 24);
            return { type: "image/webp", width: (bits & 0x3fff) + 1, height: ((bits >>> 14) & 0x3fff) + 1 };
        }
        if (kind === "VP8X") {
            return { type: "image/webp", width: 1 + (b[24] | (b[25] << 8) | (b[26] << 16)),
                height: 1 + (b[27] | (b[28] << 8) | (b[29] << 16)) };
        }
        return null;
    }
    if (b.length >= 4 && b[0] === 0xff && b[1] === 0xd8) {
        let i = 2;
        while (i + 9 < b.length) {
            if (b[i] !== 0xff) return null;
            const m = b[i + 1];
            if (m === 0xff) {
                i++;
                continue;
            }
            const len = u16(i + 2);
            // a frame: SOF0 to SOF15 but DHT (C4), JPG (C8) and DAC (CC)
            if (m >= 0xc0 && m <= 0xcf && m !== 0xc4 && m !== 0xc8 && m !== 0xcc) {
                return { type: "image/jpeg", width: u16(i + 7), height: u16(i + 5) };
            }
            if (m === 0xd9 || m === 0xda) return null;
            i += 2 + len;
        }
    }
    return null;
}

// Whether a picture of this size may be opened.
export function sizeAllowed(head) {
    return head && head.width > 0 && head.height > 0 && head.width <= MOST_SIDE && head.height <= MOST_SIDE
        && head.width * head.height <= MOST_POINTS;
}

// --- a JPEG with nothing in it but the picture ---

// The segments of a JPEG that a picture needs: every APPn (JFIF, Exif with
// the place, the time and the device, XMP, ICC, MPF) and every comment
// left out; null when it is no JPEG.
export function jpegClean(b) {
    if (b.length < 4 || b[0] !== 0xff || b[1] !== 0xd8) return null;
    const out = [b.subarray(0, 2)];
    let i = 2;
    while (i + 4 <= b.length) {
        if (b[i] !== 0xff) return null;
        const m = b[i + 1];
        if (m === 0xff) {
            i++;
            continue;
        }
        if (m === 0xd9) {
            out.push(b.subarray(i, i + 2));
            break;
        }
        const len = (b[i + 2] << 8) | b[i + 3];
        if (len < 2 || i + 2 + len > b.length) return null;
        if (m === 0xda) {
            // the scan and what follows it, to the end
            out.push(b.subarray(i));
            break;
        }
        if (!((m >= 0xe0 && m <= 0xef) || m === 0xfe)) out.push(b.subarray(i, i + 2 + len));
        i += 2 + len;
    }
    let n = 0;
    for (const p of out) n += p.length;
    const clean = new Uint8Array(n);
    n = 0;
    for (const p of out) {
        clean.set(p, n);
        n += p.length;
    }
    return clean;
}

// --- the length of a video, from its box mvhd (MP4, QuickTime) ---

export function videoMilliseconds(b) {
    for (let i = 4; i + 32 < b.length; i++) {
        if (b[i] === 0x6d && b[i + 1] === 0x76 && b[i + 2] === 0x68 && b[i + 3] === 0x64) {
            const v = new DataView(b.buffer, b.byteOffset + i + 4);
            const version = v.getUint8(0);
            const scale = version === 1 ? v.getUint32(20) : v.getUint32(12);
            const length = version === 1 ? Number(v.getBigUint64(24)) : v.getUint32(16);
            return scale > 0 ? Math.round(length * 1000 / scale) : 0;
        }
    }
    return 0;
}

// --- what the person picked or took ---

// { kind: 1 picture, 2 video, 3 another file, width, height, bytes, ms, file }
async function describe(file) {
    const kind = file.type.startsWith("image/") ? 1 : file.type.startsWith("video/") ? 2 : 3;
    const item = { kind, width: 0, height: 0, bytes: file.size, ms: 0, file };
    try {
        if (kind === 1) {
            const head = pictureHead(new Uint8Array(await file.slice(0, 1 << 16).arrayBuffer()));
            if (head) {
                item.width = head.width;
                item.height = head.height;
            }
        } else if (kind === 2) {
            const start = new Uint8Array(await file.slice(0, 1 << 22).arrayBuffer());
            item.ms = videoMilliseconds(start);
            if (item.ms === 0 && file.size > (1 << 22)) {
                item.ms = videoMilliseconds(new Uint8Array(await file.slice(file.size - (1 << 22)).arrayBuffer()));
            }
        }
    } catch {
        // as it is
    }
    return item;
}

// The files of an element input of type file, which the person chooses:
// what is "image/*", "video/*" or both; capture asks for the camera.
// Gives the items, [] when the person gave up.
export function chooseFiles(doc, accept, most, capture) {
    return new Promise((done) => {
        const input = doc.createElement("input");
        input.type = "file";
        input.accept = accept;
        input.multiple = most !== 1;
        if (capture) input.setAttribute("capture", "environment");
        input.style.display = "none";
        doc.body.append(input);
        let over = false;
        const end = async (files) => {
            if (over) return;
            over = true;
            input.remove();
            const list = [...files].slice(0, most > 0 ? most : undefined);
            done(await Promise.all(list.map(describe)));
        };
        input.addEventListener("change", () => end(input.files || []));
        input.addEventListener("cancel", () => end([]));
        input.click();
    });
}

export const acceptOf = (what) => (what === 1 ? "image/*" : what === 2 ? "video/*" : "image/*,video/*");

// --- a picture opened: its points ---

// An ImageBitmap of the bytes, upright, no side longer than most (0: as it
// is); null when it is not a picture this browser opens, or too large.
export async function openPicture(bytes, most) {
    const head = pictureHead(bytes.subarray(0, 1 << 16));
    if (head && !sizeAllowed(head)) return null;
    const blob = new Blob([bytes], head ? { type: head.type } : {});
    let probe;
    try {
        probe = await createImageBitmap(blob, { imageOrientation: "from-image" });
    } catch {
        return null;
    }
    if (!head && !sizeAllowed(probe)) {
        probe.close();
        return null;
    }
    const scale = most > 0 ? Math.min(1, most / Math.max(probe.width, probe.height)) : 1;
    if (scale >= 1) return probe;
    const width = Math.max(1, Math.round(probe.width * scale));
    const height = Math.max(1, Math.round(probe.height * scale));
    const smaller = await createImageBitmap(probe, { resizeWidth: width, resizeHeight: height, resizeQuality: "high" });
    probe.close();
    return smaller;
}

// The points of a picture (an ImageBitmap, or a video element now) at
// width by height, as RGBA.
export function pointsOf(source, width, height) {
    const canvas = new OffscreenCanvas(width, height);
    const brush = canvas.getContext("2d", { willReadFrequently: true });
    brush.drawImage(source, 0, 0, width, height);
    return brush.getImageData(0, 0, width, height).data;
}

// A JPEG of the points, with nothing else in it.
export async function jpegOf(rgba, width, height, quality) {
    const canvas = new OffscreenCanvas(width, height);
    canvas.getContext("2d").putImageData(new ImageData(new Uint8ClampedArray(rgba), width, height), 0, 0);
    const blob = await canvas.convertToBlob({ type: "image/jpeg", quality: Math.min(Math.max(quality, 1), 100) / 100 });
    return jpegClean(new Uint8Array(await blob.arrayBuffer()));
}
