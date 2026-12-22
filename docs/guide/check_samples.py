#!/usr/bin/env python3
"""Check the alang samples of the guide: every one compiles and runs.

    python3 docs/guide/check_samples.py [FILE.md ...] [-k WORD] [-v]

Without files it checks every .md file of docs/guide, builds and
tests the project template (template/tests/run.sh) in a copy outside the
repository, and writes the HTML pages of the guide (make_html.py --check:
every link goes to a page, a heading or a file that is there).  The compiler and the assembler are ALANG_COMPILER and
DFVM_AS (as for the tests in selfhost/tests), else `parser` and
`dfvm-as` on the PATH.  A program is compiled in a folder of its own by
its name alone (file=), so that a report of a crash names it as the text
shows it, with ALANG_HOME set to the top folder of the repository, where
`import "lib/..."` finds the libraries; it runs in the top folder.

A sample is a fenced block whose info string is `alang`.  What is checked
is said by an HTML comment on the line before the block, which Markdown
does not show:

    <!-- check: MODE [args="A B"] [stdin="TEXT"] [env="K=V K2=V2"]
                     [exit=N] [file=NAME] [port=N] [get="/a /b"] [timeout=S] -->

MODE is one of
    run      (the default, also without a comment) compile, assemble with
             --exec, run; the exit status must be N (0), 128 + the
             signal for a program that a signal ended, as a shell says
    compile  compile and assemble with --exec, do not run
    lib      a part of a program: compiled with an empty main
    error    the compiler or the assembler must refuse it
    web      assemble with --exec --target=web; run it with deno when it
             has an output block and does not use lib/web.al
    ios      assemble with --object --target=ios-simulator
    libc     assemble with --object --libc and link it with cc and the
             next ```c block (macOS)
    serve    run it with args, then GET each path of get="/a /b" from
             port=N, and compare the bodies with the output block
    skip     not checked (say why in the text)

The first ```output block after the sample, before the next sample, is
what the program writes (standard output and standard error together),
or for `error` lines that the messages must contain.  The path of the
sample in a message is written as NAME (file=, default sample.al).
"""

import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
MAIN_STUB = "\nfn main() (r: i64) { mut r = 0 }\n"


def tool(env, name):
    path = os.environ.get(env) or shutil.which(name)
    if not path:
        sys.exit(f"check_samples: set {env} or put {name} on the PATH")
    return os.path.abspath(path)


PARSER = tool("ALANG_COMPILER", "parser")
DFVM_AS = tool("DFVM_AS", "dfvm-as")


class Sample:
    def __init__(self, md, line, code, opts):
        self.md, self.line, self.code, self.opts = md, line, code, opts
        self.output = None
        self.c_code = None

    def where(self):
        return f"{os.path.relpath(self.md, ROOT)}:{self.line}"


def parse_opts(text):
    words = re.findall(r'(\w+)(?:="([^"]*)"|=(\S+))?', text)
    opts = {"mode": "run"}
    first = True
    for key, quoted, bare in words:
        if first and not quoted and not bare:
            opts["mode"] = key
        else:
            opts[key] = quoted if quoted else bare
        first = False
    return opts


def read_samples(md):
    lines = open(md, encoding="utf-8").read().split("\n")
    samples = []
    i = 0
    pending = None          # the options of the comment on the line before
    last = None             # the last sample, for its output and c blocks
    while i < len(lines):
        line = lines[i]
        m = re.match(r"\s*<!--\s*check:\s*(.*?)\s*-->\s*$", line)
        if m:
            pending = parse_opts(m.group(1))
            i += 1
            continue
        fence = re.match(r"(\s*)(```+)(\S*)\s*$", line)
        if fence:
            indent, ticks, info = fence.groups()
            body = []
            start = i + 1
            i += 1
            while i < len(lines) and not re.match(r"\s*" + ticks + r"\s*$", lines[i]):
                body.append(lines[i][len(indent):] if lines[i].startswith(indent) else lines[i])
                i += 1
            text = "\n".join(body) + "\n"
            if info == "alang":
                last = Sample(md, start, text, pending or {"mode": "run"})
                samples.append(last)
            elif info == "output" and last is not None and last.output is None:
                last.output = text
            elif info == "c" and last is not None and last.c_code is None:
                last.c_code = text
            pending = None
            i += 1
            continue
        if line.strip():
            pending = None if not line.strip().startswith("<!--") else pending
        i += 1
    return samples


def clean(text, work):
    return text.replace(work + "/", "")


def run(cmd, work, stdin=None, timeout=60, env=None, cwd=ROOT):
    p = subprocess.run(cmd, cwd=cwd, input=stdin, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, timeout=timeout, env=env)
    st = p.returncode if p.returncode >= 0 else 128 - p.returncode
    return st, clean(p.stdout.decode("utf-8", "replace"), work)


def same_output(want, got):
    norm = lambda t: "\n".join(l.rstrip() for l in t.rstrip("\n").split("\n"))
    return norm(want) == norm(got)


def free_port_ready(port, deadline):
    while time.time() < deadline:
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.2):
                return True
        except OSError:
            time.sleep(0.05)
    return False


def check(s, work):
    mode = s.opts.get("mode", "run")
    if mode == "skip":
        return None
    name = s.opts.get("file", "sample.al")
    src = os.path.join(work, name)
    code = s.code + (MAIN_STUB if mode == "lib" else "")
    with open(src, "w", encoding="utf-8") as f:
        f.write(code)
    asm = os.path.join(work, "sample.dfasm")
    exe = os.path.join(work, "sample")
    st, msg = run([PARSER, name, asm], work, cwd=work,
                  env=dict(os.environ, ALANG_HOME=ROOT))
    if mode == "error":
        if st == 0:
            st, msg2 = run([DFVM_AS, asm, exe, "--exec"], work)
            msg += msg2
            if st == 0:
                return "compiled and assembled, but should have been refused"
        for want in (s.output or "").strip().split("\n"):
            if want.strip() and want.strip() not in msg:
                return f"the messages do not say {want.strip()!r}:\n{msg}"
        return None
    if st != 0:
        return f"the compiler refused it:\n{msg}"
    if mode == "web":
        wasm = exe + ".wasm"
        st, msg = run([DFVM_AS, asm, wasm, "--exec", "--target=web"], work)
        if st != 0:
            return f"the assembler refused it:\n{msg}"
        deno = shutil.which("deno")
        if s.output is not None and deno and "lib/web.al" not in s.code:
            st, out = run([deno, "run", "-A", "selfhost/tests/web_run.js", wasm], work, stdin=b"")
            if not same_output(s.output, out):
                return f"the module wrote\n{out}\ninstead of\n{s.output}"
        return None
    if mode == "ios":
        st, msg = run([DFVM_AS, asm, exe + ".o", "--object", "--target=ios-simulator"], work)
        return None if st == 0 else f"the assembler refused it:\n{msg}"
    if mode == "libc":
        if sys.platform != "darwin":
            return None
        st, msg = run([DFVM_AS, asm, exe + ".o", "--object", "--libc"], work)
        if st != 0:
            return f"the assembler refused it:\n{msg}"
        csrc = os.path.join(work, "host.c")
        with open(csrc, "w", encoding="utf-8") as f:
            f.write(s.c_code or "")
        st, msg = run(["cc", exe + ".o", csrc, "-o", exe], work)
        if st != 0:
            return f"cc failed:\n{msg}"
    else:
        st, msg = run([DFVM_AS, asm, exe, "--exec"], work)
        if st != 0:
            return f"the assembler refused it:\n{msg}"
    if mode == "compile":
        return None
    args = s.opts.get("args", "").split()
    if mode == "serve":
        port = int(s.opts["port"])
        if free_port_ready(port, time.time() + 0.3):
            return f"something listens on port {port} already"
        p = subprocess.Popen([exe] + args, cwd=ROOT, stdout=subprocess.PIPE,
                             stderr=subprocess.STDOUT)
        try:
            if not free_port_ready(port, time.time() + 10):
                return "the server did not listen"
            got = ""
            for path in s.opts.get("get", "/").split():
                try:
                    with urllib.request.urlopen(f"http://127.0.0.1:{port}{path}", timeout=10) as r:
                        got += r.read().decode("utf-8", "replace")
                except urllib.error.HTTPError as e:
                    got += e.read().decode("utf-8", "replace")
        finally:
            p.send_signal(signal.SIGTERM)
            p.wait(timeout=10)
        if s.output is not None and not same_output(s.output, got):
            return f"the server answered\n{got}\ninstead of\n{s.output}"
        return None
    stdin = s.opts.get("stdin", "").replace("\\n", "\n").encode()
    timeout = int(s.opts.get("timeout", "60"))
    env = dict(os.environ)
    for kv in s.opts.get("env", "").split():
        k, _, v = kv.partition("=")
        env[k] = v
    st, out = run([exe] + args, work, stdin=stdin, timeout=timeout, env=env)
    want_exit = int(s.opts.get("exit", "0"))
    if st != want_exit:
        return f"exit status {st}, not {want_exit}; it wrote\n{out}"
    if s.output is not None and not same_output(s.output, out):
        return f"it wrote\n{out}\ninstead of\n{s.output}"
    return None


def check_template():
    """The project template, as a new project gets it: a copy outside the
    repository, with ALANG_HOME for its link to lib/, builds and passes
    its own tests (tests/run.sh)."""
    work = tempfile.mkdtemp(prefix="alang-template-")
    try:
        proj = os.path.join(work, "app")
        shutil.copytree(os.path.join(HERE, "template"), proj, symlinks=True,
                        ignore=shutil.ignore_patterns("build", "lib"))
        env = dict(os.environ, ALANG_HOME=ROOT, ALANG_COMPILER=PARSER, DFVM_AS=DFVM_AS)
        p = subprocess.run(["bash", "tests/run.sh"], cwd=proj, stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, timeout=300, env=env)
        out = clean(p.stdout.decode("utf-8", "replace"), proj)
        if p.returncode != 0:
            return f"exit status {p.returncode}; it wrote\n{out}"
        return None
    finally:
        shutil.rmtree(work, ignore_errors=True)


def check_html():
    """The HTML pages of the guide and the manual (make_html.py): they are
    written, and every link in them goes to a page, a heading or a file
    that is there."""
    p = subprocess.run([sys.executable, os.path.join(HERE, "make_html.py"), "--check"],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
    if p.returncode != 0:
        return p.stdout.decode("utf-8", "replace")
    return None


def main():
    argv = sys.argv[1:]
    verbose = "-v" in argv
    word = None
    if "-k" in argv:
        word = argv[argv.index("-k") + 1]
        argv = [a for a in argv if a != word]
    files = [a for a in argv if not a.startswith("-")]
    whole = not files and word is None
    if not files:
        files = sorted(os.path.join(HERE, f) for f in os.listdir(HERE) if f.endswith(".md"))
        tpl = os.path.join(HERE, "template")
        for dirpath, _, names in os.walk(tpl):
            files += sorted(os.path.join(dirpath, n) for n in names if n.endswith(".md"))
    samples = [s for f in files for s in read_samples(os.path.abspath(f))]
    if word:
        samples = [s for s in samples if word in s.code or word in s.where()]
    failed = 0
    counts = {}
    if whole:
        err = check_template()
        counts["template"] = 1
        if err:
            failed += 1
            print(f"FAIL docs/guide/template (tests/run.sh): {err}")
        elif verbose:
            print("ok   docs/guide/template (tests/run.sh)")
        err = check_html()
        counts["html"] = 1
        if err:
            failed += 1
            print(f"FAIL docs/guide/make_html.py --check: {err}")
        elif verbose:
            print("ok   docs/guide/make_html.py --check")
    for s in samples:
        work = tempfile.mkdtemp(prefix="alang-guide-")
        try:
            err = check(s, work)
        except subprocess.TimeoutExpired:
            err = "it did not end in time"
        finally:
            shutil.rmtree(work, ignore_errors=True)
        mode = s.opts.get("mode", "run")
        counts[mode] = counts.get(mode, 0) + 1
        if err:
            failed += 1
            print(f"FAIL {s.where()} ({mode}): {err}")
        elif verbose:
            print(f"ok   {s.where()} ({mode})")
    kinds = ", ".join(f"{n} {m}" for m, n in sorted(counts.items()))
    total = sum(counts.values())
    print(f"{total - failed} of {total} samples pass ({kinds})")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
