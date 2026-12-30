#!/usr/bin/env python3
"""graphedit.py: edit the graph of an alang program in the browser.

    tools/graphview/graphedit.py PROG.al [--port N] [--open]

Serves the page of graphview (graphview.html) on 127.0.0.1 with the graph
of the program, its sources and its layout, and takes the edits that the
page makes. An edit is a list of changes of the text (graphview.js,
"Editing"): this server applies them to copies of the files, compiles the
program with them (`parser --emit-graph`), and writes the files only when
the program compiles; else the page gets the errors of the compiler and
nothing changes. The page also saves its layout here, as PROG.layout.json
beside the program, and it asks every two seconds whether a file changed
on disk, so that an edit in a text editor shows in the graph.

The compiler is ALANG_COMPILER, else `parser` on the PATH; it runs in the
directory where this server was started, as the paths of imports are
relative to it. Only this computer can reach the server, and only the page
it serves: the address carries a key that every request needs.

Run in the page builds the program (the compiler, then the assembler,
DFVM_AS or `dfvm-as` beside the compiler or on the PATH, with --exec) and
runs it in the directory of the server with --graph-live, so that it says
what its graph does about every 100 ms (lib/graph.al, "The live view");
the page shows it on the graph, with the last lines of the output. One
run at a time; Stop ends it, and so does the end of the server.
"""

import argparse
import atexit
import collections
import hashlib
import http.server
import json
import os
import re
import secrets
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import urllib.parse
import webbrowser

HERE = os.path.dirname(os.path.abspath(__file__))


def fail(msg):
    sys.stderr.write('graphedit: ' + msg + '\n')
    sys.exit(1)


class Program:
    """The program: its graph, its files, the edits done and undone."""

    def __init__(self, prog, compiler, verify=False):
        self.prog = prog
        self.compiler = compiler
        # --verify: the compiler proves the contracts at each build of the
        # graph, which then has what the prover says (FORMAT.md, "Checks")
        self.verify = ['--verify'] if verify else []
        self.layout_path = (prog[:-3] if prog.endswith('.al') else prog) + '.layout.json'
        self.graph = None       # the last graph that compiled
        self.sources = {}       # the files it was made from
        self.error = None       # the errors of the files as they are, if any
        self.files = [prog]
        self.texts = {}         # the files that are texts of the compiler (the prelude)
        self.version = None     # of the files when the graph was made
        self.undo = []          # [{path: (before, after)}]
        self.redo = []
        self.lock = threading.Lock()

    # --- files ---

    def stamp(self):
        h = hashlib.sha256()
        for p in self.files + [self.layout_path]:
            if p in self.texts:
                continue
            try:
                st = os.stat(p)
                h.update(('%s %d %d\n' % (p, st.st_size, st.st_mtime_ns)).encode())
            except OSError:
                h.update(('%s -\n' % p).encode())
        return h.hexdigest()[:16]

    @staticmethod
    def read(path):
        with open(path, 'rb') as f:
            return f.read()

    @staticmethod
    def write(path, data):
        mode = os.stat(path).st_mode & 0o7777 if os.path.exists(path) else 0o644
        d = os.path.dirname(os.path.abspath(path))
        fd, tmp = tempfile.mkstemp(dir=d, prefix='.graphedit-')
        with os.fdopen(fd, 'wb') as f:
            f.write(data)
        os.chmod(tmp, mode)
        os.replace(tmp, path)

    # --- the compiler ---

    def compile(self, texts=None):
        """Compiles the program, with the files of texts in place of those
        on disk: in a copy of all its files, at the same places relative to
        the directory the compiler runs in (an absolute path under abs/).
        Returns (graph, None) or (None, errors)."""
        with tempfile.TemporaryDirectory(prefix='graphedit-') as tmp:
            out = os.path.join(tmp, 'graph.json')
            prog, cwd = self.prog, None
            if texts:
                up = max([p.replace('\\', '/').count('../') for p in self.files] + [0])
                cwd = os.path.join(tmp, 'src', *(['d'] * up))
                os.makedirs(cwd)

                def place(p):
                    if os.path.isabs(p):
                        return os.path.join(tmp, 'abs') + os.path.abspath(p)
                    return os.path.normpath(os.path.join(cwd, p))
                for p in self.files:
                    if p in self.texts:
                        continue    # the compiler has it in itself
                    if os.path.isabs(p) and p != self.prog and p in texts:
                        return None, 'cannot edit a file imported by an absolute path: ' + p
                    q = place(p)
                    if not q.startswith(tmp + os.sep):
                        return None, 'a file outside the copy: ' + p
                    os.makedirs(os.path.dirname(q), exist_ok=True)
                    with open(q, 'wb') as f:
                        f.write(texts[p] if p in texts else self.read(p))
                prog = place(self.prog)
            try:
                # the system stops a compiler that does not end, also when
                # this server is gone by then
                r = subprocess.run(['/bin/sh', '-c', 'ulimit -t 30; exec "$@"', 'sh',
                                    self.compiler, '--emit-graph'] + self.verify + [prog, out], cwd=cwd,
                                   capture_output=True, timeout=45)
            except (OSError, subprocess.TimeoutExpired) as e:
                return None, 'the compiler did not run: %s' % e
            if r.returncode < 0 or r.returncode > 128:
                return None, 'the compiler was stopped (status %d)' % r.returncode
            text = (r.stdout + r.stderr).decode('utf-8', 'replace')
            if r.returncode != 0 or not os.path.exists(out):
                text = re.sub(r'[A-Z][A-Z ]* DONE', '\n', text)   # the steps the compiler reports
                lines = [l for l in text.splitlines() if 'error' in l.lower()]
                return None, '\n'.join(lines) or text.strip() or 'the compiler failed'
            with open(out, encoding='utf-8') as f:
                return json.load(f), None

    def refresh(self):
        """Makes the graph again when a file changed on disk."""
        v = self.stamp()
        if v == self.version:
            return
        before = self.snapshot()
        g, err = self.compile()
        if g:
            self.took(g, before)
        else:
            self.error = err
        # a change while it compiled is seen at the next look
        self.version = v

    def snapshot(self):
        out = {}
        for p in self.files:
            if p in self.texts:
                continue
            try:
                out[p] = self.read(p)
            except OSError:
                pass
        return out

    def took(self, g, texts):
        """The graph g, made from the files texts."""
        self.graph, self.error = g, None
        self.files = g.get('files') or [self.prog]
        self.texts = g.get('texts') or {}
        self.sources = dict(self.texts)
        for p in self.files:
            if p in self.texts:
                continue
            b = texts.get(p)
            if b is None:
                try:
                    b = self.read(p)
                except OSError:
                    continue
            self.sources[p] = b.decode('utf-8', 'replace')

    def bundle(self, token):
        # the sources the graph was made from: its places are in them
        sources = dict(self.sources)
        layout = None
        try:
            with open(self.layout_path, encoding='utf-8') as f:
                layout = json.load(f)
        except (OSError, ValueError):
            pass
        return {'graph': self.graph, 'sources': sources, 'layout': layout,
                'edit': {'token': token, 'version': self.version, 'error': self.error,
                         'undo': len(self.undo), 'redo': len(self.redo)}}

    # --- edits ---

    def apply(self, edits, version):
        """Applies the changes of the text; returns an error or None."""
        if version != self.version or self.stamp() != self.version:
            return 'the files changed since the page read them: it reads them again'
        if self.error:
            return 'the program does not compile as it is: fix it in the text first'
        by = {}
        for x in edits:
            p = x.get('file')
            if p in self.texts:
                return 'the %s is in the compiler, not a file to edit' % p
            if p not in self.files:
                return 'not a file of the program: %s' % p
            by.setdefault(p, []).append(x)
        texts = {}
        for p, l in by.items():
            b = self.read(p)
            l.sort(key=lambda x: (x['start'], x['end']))
            for a, c in zip(l, l[1:]):
                if c['start'] < a['end']:
                    return 'two changes of %s overlap' % p
            for x in reversed(l):
                s, e = x['start'], x['end']
                if not (0 <= s <= e <= len(b)) or b[s:e] != x['old'].encode('utf-8'):
                    return 'the text of %s is not what the page has: it reads it again' % p
                b = b[:s] + x['text'].encode('utf-8') + b[e:]
            texts[p] = b
        g, err = self.compile(texts)
        if not g:
            return 'the program would not compile:\n' + err
        step = {}
        for p, b in texts.items():
            step[p] = (self.read(p), b)
            self.write(p, b)
        self.undo.append(step)
        self.redo = []
        # the graph of the files where they are (the copy has other paths)
        self.version = None
        self.refresh()
        return None

    def back(self, undo):
        """Undoes the last edit (or does it again)."""
        src, dst = (self.undo, self.redo) if undo else (self.redo, self.undo)
        if not src:
            return 'nothing to ' + ('undo' if undo else 'redo')
        step = src[-1]
        for p, (before, after) in step.items():
            if self.read(p) != (after if undo else before):
                return '%s changed since: it is left as it is' % p
        for p, (before, after) in step.items():
            self.write(p, before if undo else after)
        src.pop()
        dst.append(step)
        self.version = None
        self.refresh()
        return None

    def save_layout(self, views):
        out = {'alang_layout': 1, 'program': self.prog, 'views': views}
        self.write(self.layout_path, (json.dumps(out, indent=1) + '\n').encode())
        self.version = self.stamp()


class Runner:
    """The program as it runs with --graph-live: the last line of the
    live view, the last lines of its output, and its status."""

    def __init__(self, prog, compiler, assembler):
        self.prog = prog
        self.compiler = compiler
        self.assembler = assembler
        self.lock = threading.Lock()
        self.run = 0            # the number of the run, 0 before the first
        self.proc = None
        self.live = None
        self.out = collections.deque(maxlen=200)
        self.err = collections.deque(maxlen=200)
        self.status = None
        self.error = None
        self.tmp = None
        atexit.register(self.stop)

    def state(self):
        with self.lock:
            return {'run': self.run, 'running': self.proc is not None and self.status is None,
                    'status': self.status, 'error': self.error, 'live': self.live,
                    'out': list(self.out)[-60:], 'err': list(self.err)[-60:]}

    def build(self):
        """The program as an executable, or an error."""
        if self.tmp is None:
            self.tmp = tempfile.mkdtemp(prefix='graphedit-run-')
            atexit.register(shutil.rmtree, self.tmp, True)
        asm, exe = os.path.join(self.tmp, 'prog.dfasm'), os.path.join(self.tmp, 'prog')
        for cmd in ([self.compiler, self.prog, asm], [self.assembler, asm, exe, '--exec']):
            try:
                r = subprocess.run(['/bin/sh', '-c', 'ulimit -t 60; exec "$@"', 'sh'] + cmd,
                                   capture_output=True, timeout=90)
            except (OSError, subprocess.TimeoutExpired) as e:
                return None, '%s did not run: %s' % (os.path.basename(cmd[0]), e)
            if r.returncode != 0:
                text = (r.stdout + r.stderr).decode('utf-8', 'replace').strip()
                return None, text or '%s failed (status %d)' % (os.path.basename(cmd[0]), r.returncode)
        return exe, None

    def start(self, args):
        self.stop()
        exe, err = self.build()
        with self.lock:
            self.run += 1
            self.live, self.status, self.error = None, None, err
            self.out.clear()
            self.err.clear()
            if not exe:
                return
            rd, wr = os.pipe()
            try:
                # --graph-tap: the last values of the edges of numbers,
                # which the view writes on them
                self.proc = subprocess.Popen([exe, '--graph-live=%d' % wr, '--graph-tap'] + [str(a) for a in args],
                                             pass_fds=(wr,), stdin=subprocess.DEVNULL,
                                             stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            except OSError as e:
                os.close(rd)
                self.error = 'the program did not start: %s' % e
                return
            finally:
                os.close(wr)
            run, proc = self.run, self.proc
        threading.Thread(target=self.lines, args=(run, os.fdopen(rd, 'rb'), 'live'), daemon=True).start()
        threading.Thread(target=self.lines, args=(run, proc.stdout, 'out'), daemon=True).start()
        threading.Thread(target=self.lines, args=(run, proc.stderr, 'err'), daemon=True).start()
        threading.Thread(target=self.wait, args=(run, proc), daemon=True).start()

    def lines(self, run, f, kind):
        with f:
            for line in f:
                text = line.decode('utf-8', 'replace').rstrip('\n')
                with self.lock:
                    if run != self.run:
                        return
                    if kind == 'live':
                        try:
                            self.live = json.loads(text)
                        except ValueError:
                            pass
                    else:
                        (self.out if kind == 'out' else self.err).append(text[:2000])

    def wait(self, run, proc):
        code = proc.wait()
        with self.lock:
            if run == self.run:
                self.status = code

    def stop(self):
        with self.lock:
            proc = self.proc
        if proc is not None and proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(2)
            except subprocess.TimeoutExpired:
                proc.kill()


def page(token):
    with open(os.path.join(HERE, 'graphview.html'), encoding='utf-8') as f:
        html = f.read()
    with open(os.path.join(HERE, 'graphview.js'), encoding='utf-8') as f:
        js = f.read()
    if '</script' in js:
        fail('graphview.js holds </script')
    slot = '<script id="gv-data" type="application/json">null</script>'
    data = json.dumps({'edit': {'token': token, 'load': True}})
    return html.replace(slot, '<script id="gv-data" type="application/json">%s</script>' % data) \
               .replace('<script src="graphview.js"></script>', '<script>\n' + js + '</script>')


def serve(prog, port, compiler, assembler, open_page, verify=False):
    P = Program(prog, compiler, verify)
    run = Runner(prog, compiler, assembler)
    P.refresh()
    if not P.graph:
        fail('%s does not compile:\n%s' % (prog, P.error))
    token = secrets.token_urlsafe(18)

    def key_is(given):
        # compared in the same time wherever the first difference is
        return secrets.compare_digest((given or '').encode(), token.encode())

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            pass

        def allowed(self):
            host = (self.headers.get('Host') or '').split(':')[0]
            return host in ('127.0.0.1', 'localhost')

        def send(self, code, body, kind='application/json; charset=utf-8'):
            if not isinstance(body, bytes):
                body = json.dumps(body).encode()
            self.send_response(code)
            self.send_header('Content-Type', kind)
            self.send_header('Content-Length', str(len(body)))
            self.send_header('Cache-Control', 'no-store')
            self.send_header('X-Content-Type-Options', 'nosniff')
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            u = urllib.parse.urlparse(self.path)
            q = urllib.parse.parse_qs(u.query)
            if not self.allowed():
                return self.send(403, {'error': 'not this host'})
            if u.path == '/':
                if not key_is(q.get('k', [''])[0]):
                    return self.send(403, b'the address needs its key: see the output of graphedit.py\n',
                                     'text/plain; charset=utf-8')
                return self.send(200, page(token).encode(), 'text/html; charset=utf-8')
            if not key_is(self.headers.get('X-Graphview-Key')):
                return self.send(403, {'error': 'no key'})
            if u.path == '/live':
                return self.send(200, run.state())
            with P.lock:
                if u.path == '/version':
                    P.refresh()
                    return self.send(200, {'version': P.version, 'error': P.error})
                if u.path == '/bundle':
                    P.refresh()
                    return self.send(200, P.bundle(token))
            self.send(404, {'error': 'no such thing'})

        def do_POST(self):
            u = urllib.parse.urlparse(self.path)
            if not self.allowed() or not key_is(self.headers.get('X-Graphview-Key')):
                return self.send(403, {'error': 'no key'})
            try:
                n = int(self.headers.get('Content-Length') or 0)
                body = json.loads(self.rfile.read(n) or b'{}')
            except ValueError:
                return self.send(400, {'error': 'not JSON'})
            if u.path == '/run':
                args = body.get('args') or []
                if not isinstance(args, list) or len(args) > 64:
                    return self.send(400, {'error': 'the arguments are a list'})
                with P.lock:
                    run.start(args)
                return self.send(200, run.state())
            if u.path == '/stop':
                run.stop()
                return self.send(200, run.state())
            with P.lock:
                if u.path == '/edit':
                    err = P.apply(body.get('edits') or [], body.get('version'))
                elif u.path in ('/undo', '/redo'):
                    err = P.back(u.path == '/undo')
                elif u.path == '/layout':
                    P.save_layout(body.get('views') or {})
                    return self.send(200, {'ok': True, 'version': P.version})
                else:
                    return self.send(404, {'error': 'no such thing'})
                if err:
                    P.refresh()
                    return self.send(200, {'ok': False, 'error': err, 'bundle': P.bundle(token)})
                return self.send(200, {'ok': True, 'bundle': P.bundle(token)})

    httpd = http.server.ThreadingHTTPServer(('127.0.0.1', port), Handler)
    url = 'http://127.0.0.1:%d/?k=%s' % (httpd.server_address[1], token)
    print('graphedit: %s, open %s' % (prog, url), flush=True)
    if open_page:
        webbrowser.open(url)
    # kill ends the server as Ctrl-C does, by an exception, so that the
    # program of the last run is stopped and its folder removed (atexit;
    # a signal that ends Python at once runs none of that)
    signal.signal(signal.SIGTERM, lambda *a: sys.exit(0))
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass


def main():
    ap = argparse.ArgumentParser(description='Edit the graph of an alang program in the browser.')
    ap.add_argument('prog', help='the program, PROG.al')
    ap.add_argument('--port', type=int, default=0, help='the port (any free one when left out)')
    ap.add_argument('--open', action='store_true', help='open the page in the browser')
    ap.add_argument('--verify', action='store_true', help='prove the contracts at every build (Z3: ALANG_SMT, or z3 on the PATH)')
    a = ap.parse_args()
    if not os.path.exists(a.prog):
        fail('no such file: ' + a.prog)
    compiler = os.environ.get('ALANG_COMPILER') or shutil.which('parser')
    if not compiler:
        fail('no compiler: set ALANG_COMPILER, or put parser on the PATH')
    compiler = os.path.abspath(compiler) if os.path.exists(compiler) else compiler
    # the assembler, for Run: DFVM_AS, the one beside the compiler, or the
    # one on the PATH
    assembler = os.environ.get('DFVM_AS') or ''
    if not assembler:
        near = os.path.join(os.path.dirname(shutil.which(compiler) or compiler), 'dfvm-as')
        assembler = near if os.path.exists(near) else (shutil.which('dfvm-as') or 'dfvm-as')
    serve(a.prog, a.port, compiler, assembler, a.open, a.verify)


if __name__ == '__main__':
    main()
