#!/usr/bin/env python3
"""single.py FOLDER OUT.html: the playground in FOLDER as one file

The scripts become one script, the modules and the programs data in it,
and the web worker starts from a copy of its script.  build.sh runs it.
"""
import base64, glob, json, os, re, sys

folder, out = sys.argv[1:3]

def read(name):
    with open(os.path.join(folder, name), encoding='utf-8') as f:
        return f.read()

def script(name):
    """a script without its imports and exports"""
    s = re.sub(r'^import .*?;\n', '', read(name), flags=re.M | re.S)
    return re.sub(r'^export ', '', s, flags=re.M)

def data(v):
    return json.dumps(v).replace('<', '\\u003c')

alang = script('alang.js')
modules = {}
for name in ('parser.wasm', 'dfvm-as.wasm'):
    with open(os.path.join(folder, name), 'rb') as f:
        modules[name] = base64.b64encode(f.read()).decode()
texts = {os.path.relpath(p, folder): read(os.path.relpath(p, folder))
         for d in ('programs', 'lib', 'lib/graph') for p in sorted(glob.glob(os.path.join(folder, d, '*.al')))}

dfvm = script('dfvm.js')
page = script('playground.js')
for s, old, new in (
        ('dfvm', 'new Worker(new URL("./dfvm-worker.js", import.meta.url), { type: "module" })', 'new Worker(WORKER_URL)'),
        ('dfvm', 'new URL("./", import.meta.url)', '""'),
        ('page', 'const tools = new Tools();', 'const tools = new Tools({ modules: MODULES });'),
        ('page', 'async function text(name) {\n', 'async function text(name) {\n    if (name in TEXTS) return TEXTS[name];\n')):
    if globals()[s].count(old) != 1:
        sys.exit(f'single.py: {s} has changed: {old}')
    globals()[s] = globals()[s].replace(old, new)

js = f'''const WORKER_URL = URL.createObjectURL(new Blob([{data(alang + script('dfvm-worker.js'))}], {{ type: "text/javascript" }}));
const bytes = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
const MODULES = Object.fromEntries(Object.entries({data(modules)}).map(([name, s]) => [name, bytes(s)]));
const TEXTS = {data(texts)};
{alang}
{dfvm}
{page}'''.replace('</script', '<\\/script')
html = read('index.html')
tag = '<script type="module" src="playground.js"></script>'
if html.count(tag) != 1:
    sys.exit('single.py: index.html has changed')
with open(out, 'w', encoding='utf-8') as f:
    f.write(html.replace(tag, '<script type="module">\n' + js + '\n</script>'))
