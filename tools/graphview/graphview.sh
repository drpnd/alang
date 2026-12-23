#!/bin/sh
# graphview.sh [--verify] PROG.al [OUT.html]
# graphview.sh --edit PROG.al [--port N] [--open] [--verify]
# Writes one HTML page that draws the graph of an alang program: the
# compiler writes the graph (--emit-graph), and the page gets it, the
# source files it names and the layout of PROG.layout.json beside the
# source (when there is one). The page works from disk, with no server
# and nothing from the network. OUT.html is PROG.html in the current
# directory when it is left out.
#
# With --edit it serves the page on 127.0.0.1 instead (graphedit.py), and
# the edits of the graph in the page are written to the source.
#
# With --verify the compiler proves the contracts (parser --verify, which
# needs Z3), and the page shows what the prover says of each of them.
#
# Environment:
#   ALANG_COMPILER   the compiler (selfhost/parser.al built); else
#                    `parser` on the PATH
#   GRAPHVIEW_JSON   also keep the graph in this file
#
# Needs python3 to put the page together.

set -e
here=$(cd "$(dirname "$0")" && pwd)
if [ "${1:-}" = "--edit" ]; then
    shift
    exec python3 "$here/graphedit.py" "$@"
fi
verify=""
if [ "${1:-}" = "--verify" ]; then
    verify="--verify"
    shift
fi
if [ $# -lt 1 ] || [ $# -gt 2 ]; then
    echo "usage: graphview.sh [--verify] PROG.al [OUT.html] | --edit PROG.al [--port N] [--open] [--verify]" >&2
    exit 2
fi
prog=$1
out=${2:-$(basename "$prog" .al).html}
compiler=${ALANG_COMPILER:-parser}
if ! command -v "$compiler" > /dev/null 2>&1; then
    echo "graphview.sh: no compiler: set ALANG_COMPILER to selfhost/parser.al built" >&2
    exit 1
fi
if ! command -v python3 > /dev/null 2>&1; then
    echo "graphview.sh: python3 not found" >&2
    exit 1
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if ! "$compiler" --emit-graph $verify "$prog" "$work/graph.json" > "$work/log" 2>&1 \
    || [ ! -s "$work/graph.json" ]; then
    cat "$work/log" >&2
    echo "graphview.sh: the compiler wrote no graph" >&2
    exit 1
fi
[ -n "${GRAPHVIEW_JSON:-}" ] && cp "$work/graph.json" "$GRAPHVIEW_JSON"
layout=${prog%.al}.layout.json
python3 -I - "$here" "$work/graph.json" "$layout" "$out" << 'EOF'
import json, os, sys

here, graph, layout, out = sys.argv[1:5]
with open(graph, encoding='utf-8') as f:
    g = json.load(f)
# the prelude is a text of the compiler, not a file (FORMAT.md, "texts")
sources = dict(g.get('texts', {}))
for path in g.get('files', []):
    if path in sources:
        continue
    try:
        with open(path, encoding='utf-8', errors='replace') as f:
            sources[path] = f.read()
    except OSError:
        pass
lay = None
if os.path.exists(layout):
    with open(layout, encoding='utf-8') as f:
        lay = json.load(f)
data = json.dumps({'graph': g, 'sources': sources, 'layout': lay},
                  ensure_ascii=False, separators=(',', ':'))
data = data.replace('<', '\\u003c')
with open(os.path.join(here, 'graphview.html'), encoding='utf-8') as f:
    page = f.read()
with open(os.path.join(here, 'graphview.js'), encoding='utf-8') as f:
    js = f.read()
if '</script' in js:
    sys.exit('graphview.sh: graphview.js may not hold </script')
slot = '<script id="gv-data" type="application/json">null</script>'
tag = '<script src="graphview.js"></script>'
assert slot in page and tag in page
page = page.replace(slot, '<script id="gv-data" type="application/json">'
                    + data + '</script>')
page = page.replace(tag, '<script>\n' + js + '</script>')
with open(out, 'w', encoding='utf-8') as f:
    f.write(page)
print('graph page written: ' + out)
EOF
