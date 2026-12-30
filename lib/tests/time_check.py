#!/usr/bin/env python3
"""The time of a place (lib/time.al) against Python's zoneinfo and datetime.

    python3 lib/tests/time_check.py COMMAND...

COMMAND runs lib/tests/time_test.al (the program, or deno with
web_run.js and the module); it is run once for each zone with TZ set in
its environment.  Each run gets moments from 1900 to 2100: random ones,
and each change of the zone from 1970 to 2037 with the second before it.
The minutes ahead of UTC and the time of the place must be those of
zoneinfo, which reads the same files of the time zone database.  Rules of
POSIX in TZ are checked against a second reading of them here, and dates
against datetime.  A module under deno reads the rules of Date, which
deno takes from TZ as well (web/alang.js makes the file /etc/localtime of
them), from 1970 on; it is checked against what Date of deno says, whose
database may be of another version than the files.
"""

import datetime
import os
import random
import subprocess
import sys
import zoneinfo

ZONES = ["Asia/Tokyo", "Europe/Berlin", "America/New_York", "Australia/Sydney", "Asia/Kolkata",
         "Pacific/Chatham", "Australia/Lord_Howe", "Europe/Dublin", "Africa/Casablanca",
         "America/Sao_Paulo", "Pacific/Apia", "UTC"]
UTC = datetime.timezone.utc


def run(command, zone, lines):
    env = dict(os.environ, TZ=zone)
    out = subprocess.run(command, input="\n".join(lines) + "\n", capture_output=True, text=True, env=env,
                         timeout=300)
    if out.returncode != 0:
        print(out.stderr)
    return out.stdout.split("\n")


def want(zone, s):
    if isinstance(zone, str):
        z = zoneinfo.ZoneInfo(zone)
    else:
        z = zone
    t = datetime.datetime.fromtimestamp(s, UTC).astimezone(z)
    # an offset with seconds (local mean time, before about 1920) is cut
    # to whole minutes, towards 0
    m = int(t.utcoffset().total_seconds() / 60)
    local = datetime.datetime.fromtimestamp(s + 60 * m, UTC)
    return f"{m} {local.strftime('%Y-%m-%d %H:%M:%S')}"


def browser_want(zone, moments):
    """What Date of deno says, with TZ: a browser's rules may be of another
    version of the database than the files of the system."""
    script = ("const lines = new TextDecoder().decode(await new Response(Deno.stdin.readable).arrayBuffer()).trim().split('\\n');"
              "const two = (n) => String(n).padStart(2, '0');"
              "console.log(lines.map((l) => { const s = Number(l); const m = -new Date(s * 1000).getTimezoneOffset();"
              " const t = new Date((s + 60 * m) * 1000);"
              " return `${m} ${t.getUTCFullYear()}-${two(t.getUTCMonth() + 1)}-${two(t.getUTCDate())} `"
              " + `${two(t.getUTCHours())}:${two(t.getUTCMinutes())}:${two(t.getUTCSeconds())}`; }).join('\\n'));")
    env = dict(os.environ, TZ=zone)
    out = subprocess.run(["deno", "eval", script], input="\n".join(str(s) for s in moments) + "\n",
                         capture_output=True, text=True, env=env, timeout=120)
    return out.stdout.split("\n")


def changes(zone, start, end):
    """The moments when the offset of the zone changes, start <= s < end."""
    z = zoneinfo.ZoneInfo(zone)
    off = lambda s: datetime.datetime.fromtimestamp(s, UTC).astimezone(z).utcoffset()
    found = []
    step = 6 * 3600
    s = start
    o = off(s)
    while s < end:
        n = off(s + step)
        if n != o:
            lo, hi = s, s + step
            while hi - lo > 1:
                mid = (lo + hi) // 2
                if off(mid) == o:
                    lo = mid
                else:
                    hi = mid
            found.append(hi)
            o = n
        s += step
    return found


def main():
    command = sys.argv[1:]
    web = any(c.endswith(".wasm") for c in command)
    rng = random.Random(29)
    checks = fails = 0
    first = -2208988800 if not web else 0          # 1900, or 1970 in a browser
    last = 4102444800 if not web else 2145916800    # 2100, or 2038
    for zone in ZONES:
        moments = [rng.randrange(first, last) for _ in range(300)]
        for c in changes(zone, 0, 2145916800):
            moments += [c - 1, c]
        got = run(command, zone, [str(s) for s in moments])
        wants = browser_want(zone, moments) if web else [want(zone, s) for s in moments]
        bad = 0
        for i, s in enumerate(moments):
            w = wants[i] if i < len(wants) else "(none)"
            checks += 1
            if i >= len(got) or got[i] != w:
                fails += 1
                bad += 1
                if bad <= 3:
                    print(f"FAIL time {zone} at {s}: {got[i] if i < len(got) else '(nothing)'}, want {w}")
    # rules of POSIX (not for a browser, which knows only names)
    if not web:
        rules = {
            "JST-9": zoneinfo.ZoneInfo("Asia/Tokyo"),
            "CET-1CEST,M3.5.0,M10.5.0/3": None,
            "EST5EDT,M3.2.0,M11.1.0": None,
            "<+1245>-12:45<+1345>,M9.5.0/2:45,M4.1.0/3:45": None,
            "AEST-10AEDT,M10.1.0,M4.1.0/3": None,
            "XXX3": datetime.timezone(datetime.timedelta(hours=-3)),
        }
        for rule, zone in rules.items():
            moments = [rng.randrange(946684800, 2145916800) for _ in range(200)]
            got = run(command, rule, [str(s) for s in moments])
            bad = 0
            for i, s in enumerate(moments):
                w = want(zone, s) if zone is not None else posix_want(rule, s)
                checks += 1
                if i >= len(got) or got[i] != w:
                    fails += 1
                    bad += 1
                    if bad <= 3:
                        print(f"FAIL time {rule} at {s}: {got[i] if i < len(got) else '(nothing)'}, want {w}")
    # the text of a time in a year of other than four digits
    far = {-62198755200: "0 -1-01-01 00:00:00", -62135596801: "0 0-12-31 23:59:59", -30610224000: "0 1000-01-01 00:00:00",
           -30610224001: "0 999-12-31 23:59:59", 253402300800: "0 10000-01-01 00:00:00",
           1767189296: "0 2025-12-31 13:54:56"}
    got = run(command, "UTC", [str(s) for s in far])
    for i, (s, w) in enumerate(far.items()):
        checks += 1
        if i >= len(got) or got[i] != w:
            fails += 1
            print(f"FAIL time text at {s}: {got[i] if i < len(got) else '(nothing)'}, want {w}")
    # files of a zone that are damaged (TZ=/PATH): the place is UTC then,
    # and nothing in front of the file or behind it is read.  The counts of
    # the first header were added up as they stood: negative ones put the
    # second header in front of the file.
    if not web:
        import struct, tempfile
        good = open("/usr/share/zoneinfo/Europe/Berlin", "rb").read() if os.path.exists("/usr/share/zoneinfo/Europe/Berlin") else b""
        cases = []
        if good[:4] == b"TZif" and good[4:5] >= b"2":
            for k in range(6):
                for v in (-1, -2147483648, -100000, 2147483647):
                    cases.append(good[:20 + 4 * k] + struct.pack(">i", v) + good[24 + 4 * k:])
            v1 = 44 + sum(c * m for c, m in zip(struct.unpack(">6i", good[20:44]), (1, 1, 8, 5, 6, 1)))
            for k in range(6):
                for v in (-1, -2147483648, 2147483647, 1000000):
                    cases.append(good[:v1 + 20 + 4 * k] + struct.pack(">i", v) + good[v1 + 24 + 4 * k:])
            cases += [good[:n] for n in (0, 4, 43, 44, 45, v1, v1 + 43, v1 + 44, v1 + 60, len(good) - 1)]
            for _ in range(200):
                d = bytearray(good)
                for _ in range(rng.randrange(1, 4)):
                    d[rng.randrange(4, min(len(d), v1 + 44 + 64))] = rng.randrange(256)
                cases.append(bytes(d))
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "zone")
            for i, d in enumerate(cases):
                open(path, "wb").write(d)
                out = subprocess.run(command, input="1750000000\n", capture_output=True, text=True,
                                     env=dict(os.environ, TZ=path), timeout=60)
                line = out.stdout.split("\n")[0].split(" ")
                checks += 1
                # an offset of whole minutes within a day and a time, or UTC
                if out.returncode != 0 or len(line) != 3 or not line[0].lstrip("-").isdigit() or abs(int(line[0])) > 1560:
                    fails += 1
                    print(f"FAIL time: a damaged file of a zone ({i}): status {out.returncode}, {out.stdout[:80]!r} {out.stderr[-200:]!r}")
    # dates
    days = [rng.randrange(-800000, 800000) for _ in range(500)] + [-1, 0, 59, 60, -719468, 10957, 11016]
    got = run(command, "UTC", [f"civil {d}" for d in days])
    for i, d in enumerate(days):
        t = datetime.date(1970, 1, 1) + datetime.timedelta(days=d) if -719162 <= d <= 2932896 else None
        checks += 1
        if t is None:
            continue
        w = f"{t.year} {t.month} {t.day} {d} {(t.weekday() + 1) % 7}"
        if i >= len(got) or got[i] != w:
            fails += 1
            print(f"FAIL time civil {d}: {got[i] if i < len(got) else '(nothing)'}, want {w}")
    print(f"lib/time.al{' (WebAssembly)' if web else ''}: {checks - fails} of {checks} checks passed")
    sys.exit(1 if fails else 0)


# --- a second reading of the rules of POSIX ---

def posix_parts(rule):
    import re
    m = re.fullmatch(r"(<[^>]+>|[A-Za-z]{3,})([+-]?[\d:]+)(<[^>]+>|[A-Za-z]{3,})?([+-]?[\d:]+)?(?:,([^,]+),([^,]+))?", rule)
    return m.groups()


def hms(text):
    sign = -1 if text.startswith("-") else 1
    text = text.lstrip("+-")
    parts = [int(p) for p in text.split(":")] + [0, 0]
    return sign * (parts[0] * 3600 + parts[1] * 60 + parts[2])


def rule_day(text, year):
    # Mm.w.d only, as the rules above have
    date, _, at = text.partition("/")
    m, w, d = (int(x) for x in date[1:].split("."))
    first = datetime.date(year, m, 1)
    day = first + datetime.timedelta(days=(d - (first.weekday() + 1) % 7) % 7 + (w - 1) * 7)
    while day.month != m:
        day -= datetime.timedelta(days=7)
    secs = hms(at) if at else 7200
    return (day - datetime.date(1970, 1, 1)).days * 86400 + secs


def posix_want(rule, s):
    std_name, std, dst_name, dst, start, end = posix_parts(rule)
    stdoff = -hms(std)
    off = stdoff
    if dst_name:
        dstoff = -hms(dst) if dst else stdoff + 3600
        year = datetime.datetime.fromtimestamp(s + stdoff, UTC).year
        a = rule_day(start, year) - stdoff
        b = rule_day(end, year) - dstoff
        summer = a <= s < b if a < b else (s < b or s >= a)
        if summer:
            off = dstoff
    t = datetime.datetime.fromtimestamp(s + off, UTC)
    return f"{off // 60} {t.strftime('%Y-%m-%d %H:%M:%S')}"


if __name__ == "__main__":
    main()
