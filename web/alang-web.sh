#!/bin/bash
# alang-web.sh: build a web app of alang into a folder that a server serves.
#
#   web/alang-web.sh SOURCE.al OUT [--worker SOURCE.al]...
#                    [--service SOURCE.al] [--site DIR] [--page FILE]
#
# OUT gets
#   NAME.wasm       SOURCE.al as a WebAssembly module (NAME is the name of
#                   the file without .al), and one for every --worker:
#                   a program in a worker of the page (lib/web_worker.al),
#                   and the program of --service: that of the service
#                   worker (web/service.js, which it copies), which keeps
#                   the release and gets pushes (data-service of start.js)
#   alang.js, page.js, start.js, keys.js, media.js, video.js
#                   the files of web/ that start a program in a page; with
#                   --worker also worker.js and worker-host.js
#   what is in DIR  (--site): the page, style sheet, manifest and icons of
#                   the app, as they are; --page FILE copies one file as
#                   index.html
#   files.json      every file of OUT with its size and SHA-256, by path:
#                   { "files": [ { "path": ..., "size": ..., "sha256": ... } ] }
#                   (two builds of the same sources give the same list)
#
# The page starts its program with a script of the site alone, so it works
# under a strict policy (Content-Security-Policy: default-src 'self';
# script-src 'self' 'wasm-unsafe-eval'; require-trusted-types-for 'script';
# trusted-types alang):
#
#   <script type="module" src="start.js" data-program="NAME.wasm"
#           data-failed="#failed"></script>
#
# web/serve.py serves OUT with that policy and the two headers that a
# program in a worker needs to wait (docs/guide/hosts.md, "A page without
# a script").
#
# The tools are ALANG_COMPILER and DFVM_AS (~/.alang/env.sh sets them),
# else parser and dfvm-as on the PATH; the libraries come from ALANG_HOME,
# else from the repository that holds this script.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
export ALANG_HOME="${ALANG_HOME:-$(dirname "$HERE")}"

usage() {
    echo "usage: alang-web.sh SOURCE.al OUT [--worker SOURCE.al]... [--service SOURCE.al] [--site DIR] [--page FILE]" >&2
    exit 2
}
fail() {
    echo "alang-web.sh: $*" >&2
    exit 1
}

[ $# -ge 2 ] || usage
SOURCE="$1"
OUT="$2"
shift 2
WORKERS=()
SERVICES=()
SITE=""
PAGE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --worker) [ $# -ge 2 ] || usage; WORKERS+=("$2"); shift 2 ;;
        --service) [ $# -ge 2 ] || usage; SERVICES+=("$2"); shift 2 ;;
        --site) [ $# -ge 2 ] || usage; SITE="$2"; shift 2 ;;
        --page) [ $# -ge 2 ] || usage; PAGE="$2"; shift 2 ;;
        *) usage ;;
    esac
done

COMPILER="${ALANG_COMPILER:-$(command -v parser || true)}"
ASSEMBLER="${DFVM_AS:-$(command -v dfvm-as || true)}"
[ -n "$COMPILER" ] && [ -x "$COMPILER" ] || fail "no compiler: set ALANG_COMPILER (. ~/.alang/env.sh), or put parser on the PATH"
[ -n "$ASSEMBLER" ] && [ -x "$ASSEMBLER" ] || fail "no assembler: set DFVM_AS (. ~/.alang/env.sh), or put dfvm-as on the PATH"
command -v python3 > /dev/null || fail "files.json needs python3"

mkdir -p "$OUT" || fail "cannot make $OUT"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# build SOURCE.al: OUT/NAME.wasm
build() {
    local name
    name="$(basename "$1" .al)"
    "$COMPILER" "$1" "$WORK/$name.dfasm" > "$WORK/$name.log" 2>&1 \
        || { cat "$WORK/$name.log" >&2; fail "$1 did not compile"; }
    "$ASSEMBLER" "$WORK/$name.dfasm" "$OUT/$name.wasm" --exec --target=web \
        || fail "the assembler failed on $1"
}

build "$SOURCE"
JS=(alang.js page.js start.js keys.js media.js video.js)
for w in ${WORKERS[@]+"${WORKERS[@]}"}; do
    build "$w"
done
if [ ${#WORKERS[@]} -gt 0 ]; then
    JS+=(worker.js worker-host.js)
fi
for s in ${SERVICES[@]+"${SERVICES[@]}"}; do
    build "$s"
done
if [ ${#SERVICES[@]} -gt 0 ]; then
    JS+=(service.js)
fi
for f in "${JS[@]}"; do
    cp "$HERE/$f" "$OUT/$f" || fail "cannot copy $f"
done
if [ -n "$SITE" ]; then
    [ -d "$SITE" ] || fail "--site $SITE is no folder"
    cp -R "$SITE/." "$OUT/" || fail "cannot copy $SITE"
fi
if [ -n "$PAGE" ]; then
    cp "$PAGE" "$OUT/index.html" || fail "cannot copy $PAGE"
fi

# files.json: every file but itself and the hidden ones, by path
python3 - "$OUT" <<'EOF' || fail "cannot write files.json"
import hashlib, json, os, sys
top = sys.argv[1]
files = []
for folder, dirs, names in os.walk(top):
    dirs[:] = sorted(d for d in dirs if not d.startswith("."))
    for name in names:
        path = os.path.relpath(os.path.join(folder, name), top).replace(os.sep, "/")
        if name.startswith(".") or path == "files.json":
            continue
        with open(os.path.join(folder, name), "rb") as f:
            data = f.read()
        files.append({"path": path, "size": len(data), "sha256": hashlib.sha256(data).hexdigest()})
files.sort(key=lambda f: f["path"])
with open(os.path.join(top, "files.json"), "w") as f:
    json.dump({"files": files}, f, indent=1)
    f.write("\n")
EOF
echo "$OUT: $(cd "$OUT" && ls | tr '\n' ' ')"
