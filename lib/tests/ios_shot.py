#!/usr/bin/env python3
"""Look at a picture of the simulator's screen for lib/tests/ios_ground.al.

    python3 ios_shot.py SHOT.png POINTS ROOT CHECK ARGS...

POINTS is the width of the screen in points, ROOT the color of the page
(#rrggbb, of light or dark as the simulator shows it).  The checks:

    band UP COVER   the band of the bar at the bottom of the screen, 6
                 points in from either side: from the lower edge of the
                 screen upwards (or from the top of the keyboard, UP = 1,
                 which covers COVER tenths of a point from below), the color
                 of the page and nothing else for 80 points (45 above the
                 keyboard): its ground is the page's, without an edge; and
                 none of the strong colors of the rows that scroll behind it
                 anywhere from there down, seen through it, beside the
                 keyboard or between the bar and the keys
    px X Y WANT ...   points in tenths of a point: WANT is "root" (the
                 page), "picture" (anything far from the page), or a color
                 #rrggbb
    darker X1 Y1 X2 Y2   the point 1 is darker than the point 2

It prints what it saw and ends with 0 when all held, 1 when not.  The
PNG is read with Python alone.
"""

import struct
import sys
import zlib


def read_png(path):
    with open(path, "rb") as f:
        data = f.read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG")
    at = 8
    idat = []
    width = height = depth = kind = 0
    while at < len(data):
        (n,) = struct.unpack(">I", data[at:at + 4])
        name = data[at + 4:at + 8]
        body = data[at + 8:at + 8 + n]
        at += 12 + n
        if name == b"IHDR":
            width, height, depth, kind, _, _, interlace = struct.unpack(">IIBBBBB", body)
            if depth != 8 or kind not in (2, 6) or interlace != 0:
                raise ValueError("a PNG of 8 bits of RGB or RGBA without interlace is read only")
        elif name == b"IDAT":
            idat.append(body)
        elif name == b"IEND":
            break
    raw = zlib.decompress(b"".join(idat))
    bpp = 3 if kind == 2 else 4
    stride = width * bpp
    rows = []
    prev = bytearray(stride)
    p = 0
    for _ in range(height):
        f = raw[p]
        line = bytearray(raw[p + 1:p + 1 + stride])
        p += 1 + stride
        if f == 1:
            for i in range(bpp, stride):
                line[i] = (line[i] + line[i - bpp]) & 255
        elif f == 2:
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 255
        elif f == 3:
            for i in range(stride):
                left = line[i - bpp] if i >= bpp else 0
                line[i] = (line[i] + ((left + prev[i]) >> 1)) & 255
        elif f == 4:
            for i in range(stride):
                a = line[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                q = a + b - c
                pa, pb, pc = abs(q - a), abs(q - b), abs(q - c)
                pred = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                line[i] = (line[i] + pred) & 255
        rows.append(line)
        prev = line
    return width, height, bpp, rows


def color(text):
    t = text.lstrip("#")
    return tuple(int(t[i:i + 2], 16) for i in (0, 2, 4))


def main():
    path, points, root = sys.argv[1], float(sys.argv[2]), color(sys.argv[3])
    check, args = sys.argv[4], sys.argv[5:]
    width, height, bpp, rows = read_png(path)
    scale = width / points

    def at(x, y):
        x = min(max(int(x), 0), width - 1)
        y = min(max(int(y), 0), height - 1)
        r = rows[y]
        return tuple(r[x * bpp:x * bpp + 3])

    def near(c, d, most):
        return all(abs(a - b) <= most for a, b in zip(c, d))

    ok = True
    said = []
    if check == "band":
        up = args[0] == "1"
        bottom = height - 1 - (float(args[1]) / 10 * scale if up else 0)
        need = (45 if up else 80) * scale
        for x in (6 * scale, width - 1 - 6 * scale):
            y = int(bottom)
            run = 0
            while y >= 0 and near(at(x, y), root, 4):
                y -= 1
                run += 1
            said.append("x %d: %d px of the page up from %d (%d needed), then #%02x%02x%02x"
                        % (x / scale, run, bottom, need, *at(x, y)))
            ok = ok and run >= need
        strong = [color(c) for c in ("#e02020", "#20c040", "#2040e0", "#e0c000")]
        seen = 0
        for y in range(int(height - 1 - (80 if not up else float(args[1]) / 10 + 45) * scale), height, 2):
            for x in range(0, width, 2):
                c = at(x, y)
                if any(near(c, r, 30) for r in strong):
                    seen += 1
        said.append("%d points of the rows seen below" % seen)
        ok = ok and seen == 0
    elif check == "px":
        for i in range(0, len(args) - 2, 3):
            x, y, want = float(args[i]) / 10 * scale, float(args[i + 1]) / 10 * scale, args[i + 2]
            c = at(x, y)
            if want == "root":
                held = near(c, root, 6)
            elif want == "picture":
                held = not near(c, root, 40)
            else:
                held = near(c, color(want), 14)
            said.append("(%s, %s) #%02x%02x%02x %s%s" % (args[i], args[i + 1], *c, want, "" if held else " NO"))
            ok = ok and held
    elif check == "darker":
        a = at(float(args[0]) / 10 * scale, float(args[1]) / 10 * scale)
        b = at(float(args[2]) / 10 * scale, float(args[3]) / 10 * scale)
        ok = sum(a) + 60 < sum(b)
        said.append("#%02x%02x%02x is darker than #%02x%02x%02x" % (*a, *b) + ("" if ok else ": NO"))
    else:
        said.append("no check " + check)
        ok = False
    print("; ".join(said))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
