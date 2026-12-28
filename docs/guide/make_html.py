#!/usr/bin/env python3
"""Write the developer guide and the manual as HTML pages for people.

    python3 docs/guide/make_html.py [OUT] [--source-url URL]
    python3 docs/guide/make_html.py --check

OUT is the folder for the pages (docs/guide/html, which git ignores, when
it is left out); open OUT/index.html in a browser.  The pages need no
server and nothing from the network: a menu of every page, the headings
of each page beside it, a search through all of them, and a button that
copies a sample.  install.sh writes them into PREFIX/doc.

The pages are the chapters of docs/guide (README.md is index.html), the
map of the libraries (lib/README.md), the README of the project
template, of examples/llm, examples/net,
examples/mail, examples/agent and examples/mailagent, and the manual: SYNTAX.md,
dfvm/ASSEMBLY.md, dfvm/daemon/DAEMON.md and tools/ (the graph viewer and
alang-verify); examples/README.md, the map of the examples, is a page of
the guide too.  A link
from one of them to another goes to its page; a link to another file of
the repository goes to that file, relative to OUT, or under URL with
--source-url (https://github.com/OWNER/alang/blob/master/, for pages
that are read elsewhere).

--check writes the pages into a folder of its own and fails when a link
goes to a page or a heading that is not there, or to a file that is not
in the repository, and when a chapter of docs/guide is not in PAGES.  check_samples.py runs it with the samples.

It reads the Markdown that these files use, with nothing outside
Python: headings, paragraphs, lists in lists, fenced code (also in a
list), tables, quotes, rules, links, code, emphasis.  An HTML comment
(the check lines of check_samples.py) is left out; other HTML is shown
as text.
"""

import html
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))

# (section, source relative to ROOT, page, title in the menu)
PAGES = [
    ("Start", "docs/guide/README.md", "index.html", "Overview"),
    ("Start", "docs/guide/quickstart.md", "quickstart.html", "Quick start"),
    ("Start", "docs/guide/quickref.md", "quickref.html", "Quick reference"),
    ("Guide", "docs/guide/install.md", "install.html", "Install and configure"),
    ("Guide", "docs/guide/build-and-run.md", "build-and-run.html", "Build and run"),
    ("Guide", "docs/guide/language.md", "language.html", "The language"),
    ("Guide", "docs/guide/pitfalls.md", "pitfalls.html", "Pitfalls"),
    ("Guide", "docs/guide/concurrency.md", "concurrency.html", "Concurrency"),
    ("Guide", "docs/guide/builtins.md", "builtins.html", "Builtins"),
    ("Guide", "docs/guide/libraries.md", "libraries.html", "Libraries"),
    ("Guide", "lib/README.md", "lib-map.html", "The map of lib/"),
    ("Guide", "docs/guide/kernels.md", "kernels.html", "Kernels"),
    ("Guide", "docs/guide/hosts.md", "hosts.html", "Web, iOS and C"),
    ("Guide", "docs/guide/distributed.md", "distributed.html", "Distributed graphs"),
    ("Guide", "docs/guide/debugging.md", "debugging.html", "Debugging and testing"),
    ("Guide", "docs/guide/template/README.md", "template.html", "Project template"),
    ("Guide", "examples/README.md", "examples.html", "Examples"),
    ("Guide", "examples/llm/README.md", "llm-examples.html", "Language models"),
    ("Guide", "examples/net/README.md", "net-examples.html", "Network examples"),
    ("Guide", "examples/mail/README.md", "mail-examples.html", "Mail examples"),
    ("Guide", "examples/agent/README.md", "agent-examples.html", "Agents and bots"),
    ("Guide", "examples/mailagent/README.md", "mailagent-example.html", "A mail agent"),
    ("Guide", "examples/store/README.md", "store-example.html", "The store in a graph"),
    ("Manual", "SYNTAX.md", "syntax.html", "Syntax"),
    ("Manual", "dfvm/ASSEMBLY.md", "assembly.html", "DFVM assembly"),
    ("Manual", "dfvm/daemon/DAEMON.md", "daemon.html", "The daemon and the page"),
    ("Manual", "tools/README.md", "tools.html", "Tools"),
    ("Manual", "tools/graphview/README.md", "graphview.html", "Graph viewer"),
    ("Manual", "tools/graphview/FORMAT.md", "graph-format.html", "Graph format"),
]

SITE = "alang developer guide"

# the language of code without a name, where it is mostly alang
DEFAULT_LANG = {"SYNTAX.md": "alang"}


def guess_lang(code, default):
    """default, unless the code is a part of the grammar."""
    if default == "alang" and (re.search(r"^\s*[a-z_ ]+ =\s*$", code, re.M) or "(*" in code):
        return ""
    return default


# ---------------------------------------------------------------- inline

PUNCT = "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~"


def slug(text, used):
    """The id of a heading, as GitHub makes it, so that links such as
    debugging.md#crashes keep working."""
    s = text.strip().lower()
    s = re.sub(r"[^\w\- ]", "", s)
    s = s.replace(" ", "-")
    base, n = s, 1
    while s in used:
        s = f"{base}-{n}"
        n += 1
    used.add(s)
    return s


def plain(text):
    """The text of inline Markdown, without its marks."""
    text = re.sub(r"<!--.*?-->", "", text)
    text = re.sub(r"(`+)(.+?)\1", lambda m: m.group(2).strip(), text)
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", text)
    text = re.sub(r"\*\*(.+?)\*\*", r"\1", text)
    text = re.sub(r"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])", r"\1", text)
    text = re.sub(r"\\([" + re.escape(PUNCT) + "])", r"\1", text)
    return text


class Inline:
    """Inline Markdown to HTML; link(url) rewrites the targets of links."""

    def __init__(self, link):
        self.link = link

    def render(self, s):
        out = []
        i, n = 0, len(s)
        while i < n:
            c = s[i]
            if c == "\\" and i + 1 < n and s[i + 1] in PUNCT:
                out.append(html.escape(s[i + 1]))
                i += 2
            elif c == "`":
                j = i
                while j < n and s[j] == "`":
                    j += 1
                ticks = s[i:j]
                k = s.find(ticks, j)
                while k != -1 and k + len(ticks) < n and s[k + len(ticks)] == "`":
                    k = s.find(ticks, k + len(ticks) + 1)
                if k == -1:
                    out.append(html.escape(ticks))
                    i = j
                else:
                    code = s[j:k]
                    if code.startswith(" ") and code.endswith(" ") and code.strip():
                        code = code[1:-1]
                    nw = ' class="nw"' if len(code) <= 32 and "\n" not in code else ""
                    out.append(f"<code{nw}>" + html.escape(code) + "</code>")
                    i = k + len(ticks)
            elif s.startswith("<!--", i):
                k = s.find("-->", i)
                i = n if k == -1 else k + 3
            elif c == "[":
                m = self.link_at(s, i)
                if m:
                    text, url, i = m
                    out.append(f'<a href="{html.escape(self.link(url))}">{self.render(text)}</a>')
                else:
                    out.append("[")
                    i += 1
            elif s.startswith("**", i):
                k = s.find("**", i + 2)
                if k > i + 2 and not s[i + 2].isspace():
                    out.append("<strong>" + self.render(s[i + 2:k]) + "</strong>")
                    i = k + 2
                else:
                    out.append("**")
                    i += 2
            elif c in "*_" and self.opens(s, i):
                k = self.closer(s, i)
                if k != -1:
                    out.append("<em>" + self.render(s[i + 1:k]) + "</em>")
                    i = k + 1
                else:
                    out.append(html.escape(c))
                    i += 1
            elif c == "<" and re.match(r"<https?://[^>\s]+>", s[i:]):
                k = s.find(">", i)
                url = s[i + 1:k]
                out.append(f'<a href="{html.escape(url)}">{html.escape(url)}</a>')
                i = k + 1
            else:
                out.append(html.escape(c))
                i += 1
        return "".join(out)

    @staticmethod
    def opens(s, i):
        before = s[i - 1] if i > 0 else " "
        after = s[i + 1] if i + 1 < len(s) else " "
        if after.isspace() or after == s[i]:
            return False
        return not (before.isalnum() or before == s[i] or before == "_")

    @staticmethod
    def closer(s, i):
        c = s[i]
        k = i + 1
        while True:
            k = s.find(c, k)
            if k == -1:
                return -1
            after = s[k + 1] if k + 1 < len(s) else " "
            if not s[k - 1].isspace() and not (after.isalnum() or after == "_" or after == c):
                return k
            k += 1

    @staticmethod
    def link_at(s, i):
        depth, j = 0, i
        while j < len(s):
            if s[j] == "\\":
                j += 2
                continue
            if s[j] == "`":
                k = s.find("`", j + 1)
                j = len(s) if k == -1 else k + 1
                continue
            if s[j] == "[":
                depth += 1
            elif s[j] == "]":
                depth -= 1
                if depth == 0:
                    break
            j += 1
        if j >= len(s) or j + 1 >= len(s) or s[j + 1] != "(":
            return None
        depth, k = 0, j + 1
        while k < len(s):
            if s[k] == "(":
                depth += 1
            elif s[k] == ")":
                depth -= 1
                if depth == 0:
                    break
            k += 1
        if k >= len(s):
            return None
        url = s[j + 2:k].strip()
        if " " in url:
            url = url.split(" ", 1)[0]
        return s[i + 1:j], url.strip("<>"), k + 1


# ---------------------------------------------------------------- code

ALANG_WORDS = set("""fn coro let mut const if else while for in loop break continue return
match struct enum graph import kernel extern export yield region spawn route
true false make free view use package await pub mod extend pipeline
requires ensures invariant decreases assert old secret public
impl self select""".split())
ALANG_TYPES = set("""i8 i16 i32 i64 u8 u16 u32 u64 f32 f64 bool string chan stream msg
f32x8 i32x8 i8x32 Result Ok Err Option Some None
Numeric Comparable Hashable Display Self Vec Map Set""".split())
C_WORDS = set("""int long char void double float const static return if else while for
struct unsigned include define let const function import export from await async
new var class func import true false null nil""".split())

TOKEN = re.compile(r"""
    (?P<c>//[^\n]*)
  | (?P<bc>/\*)
  | (?P<s>"(?:\\.|[^"\\\n])*")
  | (?P<ch>'(?:\\.|[^'\\\n])')
  | (?P<n>\b(?:0x[0-9a-fA-F]+|0b[01]+|\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)\b)
  | (?P<w>[A-Za-z_][A-Za-z0-9_]*)
  | (?P<o>\|>|=>|<-)
""", re.X)


def span(cls, text):
    return f'<span class="{cls}">{html.escape(text)}</span>'


def comment_end(code, i, nest):
    """The end of the block comment that begins at i: behind its */, or the
    end of the code.  In alang (and Swift) block comments nest."""
    depth, i = 1, i + 2
    while i < len(code) and depth > 0:
        if code.startswith("*/", i):
            depth, i = depth - 1, i + 2
        elif nest and code.startswith("/*", i):
            depth, i = depth + 1, i + 2
        else:
            i += 1
    return i


def highlight(code, lang):
    if lang == "alang":
        words, types = ALANG_WORDS, ALANG_TYPES
    elif lang in ("c", "js", "javascript", "swift", "json"):
        words, types = C_WORDS, set()
    elif lang in ("bash", "sh", "ini", "nginx"):
        out = []
        for line in code.split("\n"):
            m = re.match(r"^(.*?)((?:^|\s)#.*)?$", line)
            body, comment = m.group(1), m.group(2) or ""
            if comment.startswith(" ") or comment.startswith("\t"):
                body += comment[0]
                comment = comment[1:]
            out.append(html.escape(body) + (span("c", comment) if comment else ""))
        return "\n".join(out)
    else:
        return html.escape(code)
    out = []
    pos = 0
    while True:
        m = TOKEN.search(code, pos)
        if not m:
            break
        out.append(html.escape(code[pos:m.start()]))
        kind, text = m.lastgroup, m.group(0)
        if kind == "bc":
            end = comment_end(code, m.start(), lang in ("alang", "swift"))
            out.append(span("c", code[m.start():end]))
            pos = end
            continue
        if kind == "w":
            if text in words:
                out.append(span("k", text))
            elif text in types:
                out.append(span("t", text))
            elif text.startswith("__"):
                out.append(span("b", text))
            else:
                out.append(html.escape(text))
        elif kind == "ch":
            out.append(span("s", text))
        else:
            out.append(span(kind, text))
        pos = m.end()
    out.append(html.escape(code[pos:]))
    return "".join(out)


# ---------------------------------------------------------------- blocks

FENCE = re.compile(r"^( *)(`{3,}|~{3,})\s*([^`\s]*)[^`]*$")
HEADING = re.compile(r"^ {0,3}(#{1,6})\s+(.*?)\s*#*\s*$")
RULE = re.compile(r"^ {0,3}([-*_])(\s*\1){2,}\s*$")
ITEM = re.compile(r"^( {0,3})([-*+]|\d{1,9}[.)])( +|$)(.*)$")
TABLE_SEP = re.compile(r"^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$")


def indent_of(line):
    return len(line) - len(line.lstrip(" "))


def split_row(line):
    line = line.strip()
    if line.startswith("|"):
        line = line[1:]
    if line.endswith("|") and not line.endswith("\\|"):
        line = line[:-1]
    cells, cur, i = [], "", 0
    while i < len(line):
        if line[i] == "\\" and i + 1 < len(line) and line[i + 1] == "|":
            cur += "|"
            i += 2
            continue
        if line[i] == "|":
            cells.append(cur.strip())
            cur = ""
        else:
            cur += line[i]
        i += 1
    cells.append(cur.strip())
    return cells


class Page:
    """One Markdown file: its HTML, its headings and its text for the
    search."""

    def __init__(self, source, inline, default_lang=""):
        self.inline = inline
        self.default_lang = default_lang
        self.used = set()
        self.headings = []          # (level, id, text)
        self.sections = []          # [id, heading, words]
        self.title = None
        lines = open(source, encoding="utf-8").read().replace("\t", "    ").split("\n")
        self.body = self.blocks(lines, tight=False)

    def text(self, words):
        if self.sections:
            self.sections[-1][2].append(words)

    def blocks(self, lines, tight):
        out = []
        i, n = 0, len(lines)
        while i < n:
            line = lines[i]
            if not line.strip():
                i += 1
                continue
            if line.lstrip().startswith("<!--"):
                while i < n and "-->" not in lines[i]:
                    i += 1
                i += 1
                continue
            m = FENCE.match(line)
            if m:
                pad, ticks, lang = m.group(1), m.group(2), m.group(3).lower()
                body = []
                i += 1
                while i < n and not re.match(r"^ *" + re.escape(ticks[0]) + "{" + str(len(ticks)) + r",}\s*$", lines[i]):
                    body.append(lines[i][len(pad):] if lines[i].startswith(pad) else lines[i].lstrip(" "))
                    i += 1
                i += 1
                code = "\n".join(body)
                self.text(code)
                lang = lang or guess_lang(code, self.default_lang)
                cls = f' class="lang-{html.escape(lang)}"' if lang else ""
                label = {"output": "Output", "alang": "alang"}.get(lang, lang)
                head = f'<div class="code-label">{html.escape(label)}</div>' if label else ""
                kind = "output" if lang == "output" else "code"
                out.append(f'<div class="{kind}">{head}<pre{cls}><code>{highlight(code, lang)}</code></pre></div>')
                continue
            m = HEADING.match(line)
            if m:
                level = len(m.group(1))
                raw = m.group(2)
                hid = slug(plain(raw), self.used)
                if level == 1 and self.title is None:
                    self.title = plain(raw)
                self.headings.append((level, hid, plain(raw)))
                self.sections.append([hid, plain(raw), []])
                anchor = f'<a class="anchor" href="#{hid}" aria-hidden="true" tabindex="-1">#</a>'
                out.append(f'<h{level} id="{hid}">{self.inline.render(raw)}{anchor}</h{level}>')
                i += 1
                continue
            if RULE.match(line):
                out.append("<hr>")
                i += 1
                continue
            if "|" in line and i + 1 < n and TABLE_SEP.match(lines[i + 1]) and "-" in lines[i + 1]:
                i = self.table(lines, i, out)
                continue
            if line.lstrip().startswith(">"):
                quote = []
                while i < n and lines[i].strip() and lines[i].lstrip().startswith(">"):
                    quote.append(re.sub(r"^\s*> ?", "", lines[i]))
                    i += 1
                out.append("<blockquote>" + self.blocks(quote, False) + "</blockquote>")
                continue
            if ITEM.match(line):
                i = self.list(lines, i, out)
                continue
            if indent_of(line) >= 4:
                body = []
                while i < n and (not lines[i].strip() or indent_of(lines[i]) >= 4):
                    body.append(lines[i][4:])
                    i += 1
                while body and not body[-1].strip():
                    body.pop()
                code = "\n".join(body)
                self.text(code)
                lang = guess_lang(code, self.default_lang)
                out.append(f'<div class="code"><pre><code>{highlight(code, lang)}</code></pre></div>')
                continue
            para = [line.strip()]
            i += 1
            while i < n and lines[i].strip() and not self.interrupts(lines, i):
                para.append(lines[i].strip())
                i += 1
            text = "\n".join(para)
            self.text(plain(text))
            rendered = self.inline.render(text)
            out.append(rendered if tight else f"<p>{rendered}</p>")
        return "\n".join(out)

    @staticmethod
    def interrupts(lines, i):
        line = lines[i]
        if FENCE.match(line) or HEADING.match(line) or line.lstrip().startswith("<!--"):
            return True
        if line.lstrip().startswith(">") or RULE.match(line):
            return True
        m = ITEM.match(line)
        if m and m.group(4).strip():
            return not m.group(2)[0].isdigit() or m.group(2)[:-1] == "1"
        if "|" in line and i + 1 < len(lines) and TABLE_SEP.match(lines[i + 1]) and "-" in lines[i + 1]:
            return True
        return False

    def table(self, lines, i, out):
        head = split_row(lines[i])
        aligns = []
        for cell in split_row(lines[i + 1]):
            cell = cell.strip()
            if cell.startswith(":") and cell.endswith(":"):
                aligns.append("center")
            elif cell.endswith(":"):
                aligns.append("right")
            elif cell.startswith(":"):
                aligns.append("left")
            else:
                aligns.append(None)
        i += 2
        rows = []
        while i < len(lines) and lines[i].strip() and "|" in lines[i]:
            rows.append(split_row(lines[i]))
            i += 1

        def cell(tag, text, k):
            a = aligns[k] if k < len(aligns) else None
            style = f' style="text-align:{a}"' if a else ""
            self.text(plain(text))
            return f"<{tag}{style}>{self.inline.render(text)}</{tag}>"

        h = "".join(cell("th", c, k) for k, c in enumerate(head))
        body = []
        for r in rows:
            r = (r + [""] * len(head))[:max(len(head), len(r))]
            body.append("<tr>" + "".join(cell("td", c, k) for k, c in enumerate(r)) + "</tr>")
        empty = " empty-head" if not any(c.strip() for c in head) else ""
        out.append(f'<div class="table{empty}"><table><thead><tr>{h}</tr></thead>'
                   f'<tbody>{"".join(body)}</tbody></table></div>')
        return i

    def list(self, lines, i, out):
        first = ITEM.match(lines[i])
        ordered = first.group(2)[0].isdigit()
        start = int(first.group(2)[:-1]) if ordered else 1
        items = []
        loose = False
        n = len(lines)
        while i < n:
            m = ITEM.match(lines[i])
            if not m or m.group(2)[0].isdigit() != ordered:
                break
            width = len(m.group(1)) + len(m.group(2)) + (len(m.group(3)) if m.group(4) else 1)
            if len(m.group(3)) > 4 and m.group(4):
                width = len(m.group(1)) + len(m.group(2)) + 1
            body = [lines[i][width:] if len(lines[i]) > width else m.group(4)]
            i += 1
            blank = False
            while i < n:
                line = lines[i]
                if not line.strip():
                    body.append("")
                    blank = True
                    i += 1
                    continue
                if indent_of(line) >= width:
                    if blank:
                        loose = True
                    body.append(line[width:])
                    blank = False
                    i += 1
                    continue
                if blank or ITEM.match(line) or self.interrupts(lines, i):
                    break
                body.append(line.strip())        # a lazy line of the paragraph
                i += 1
            while body and not body[-1].strip():
                body.pop()
                if i < n and ITEM.match(lines[i]):
                    loose = True
            items.append(body)
            if i < n and not lines[i].strip():
                break
        html_items = "".join(f"<li>{self.blocks(b, not loose)}</li>" for b in items)
        if ordered:
            attr = f' start="{start}"' if start != 1 else ""
            out.append(f"<ol{attr}>{html_items}</ol>")
        else:
            out.append(f"<ul>{html_items}</ul>")
        return i


# ---------------------------------------------------------------- site

def git_version():
    try:
        out = subprocess.run(["git", "-C", ROOT, "log", "-1", "--format=%h %cd", "--date=short"],
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=10)
        return out.stdout.decode().strip() or None
    except (OSError, subprocess.SubprocessError):
        return None


def build(out_dir, source_url=None):
    """Write every page into out_dir.  Gives the list of broken links."""
    out_dir = os.path.abspath(out_dir)
    os.makedirs(out_dir, exist_ok=True)
    by_source = {os.path.normpath(src): page for _, src, page, _ in PAGES}
    links = []                      # (page, target page, anchor) or (page, None, file)
    pages = []
    for section, src, page, menu in PAGES:
        here = os.path.dirname(src)

        def link(url, here=here, page=page):
            if re.match(r"^[a-z]+:", url) or url.startswith("//"):
                return url
            if url.startswith("#"):
                links.append((page, page, url[1:]))
                return url
            path, _, frag = url.partition("#")
            target = os.path.normpath(os.path.join(here, path))
            if target in by_source:
                links.append((page, by_source[target], frag))
                return by_source[target] + ("#" + frag if frag else "")
            links.append((page, None, target))
            if source_url:
                return source_url + target + ("#" + frag if frag else "")
            rel = os.path.relpath(os.path.join(ROOT, target), out_dir)
            return rel + ("#" + frag if frag else "")

        p = Page(os.path.join(ROOT, src), Inline(link), DEFAULT_LANG.get(src, ""))
        pages.append((section, src, page, menu, p))

    version = git_version()
    index = []
    for k, (section, src, page, menu, p) in enumerate(pages):
        prev = pages[k - 1] if k > 0 else None
        nxt = pages[k + 1] if k + 1 < len(pages) else None
        doc = render_page(pages, k, prev, nxt, version, source_url)
        with open(os.path.join(out_dir, page), "w", encoding="utf-8") as f:
            f.write(doc)
        for hid, heading, words in p.sections:
            text = re.sub(r"\s+", " ", " ".join(words)).strip()
            index.append({"p": page, "t": p.title or menu, "h": heading, "a": hid, "x": text[:6000]})
    with open(os.path.join(out_dir, "search.js"), "w", encoding="utf-8") as f:
        f.write("window.ALANG_SEARCH = " + json.dumps(index, ensure_ascii=False, separators=(",", ":")) + ";\n")
    with open(os.path.join(out_dir, "style.css"), "w", encoding="utf-8") as f:
        f.write(CSS)
    with open(os.path.join(out_dir, "guide.js"), "w", encoding="utf-8") as f:
        f.write(JS)

    ids = {page: {h[1] for h in p.headings} for _, _, page, _, p in pages}
    broken = []
    for name in sorted(os.listdir(HERE)):
        src = os.path.join("docs/guide", name)
        if name.endswith(".md") and src not in by_source:
            broken.append(f"{src} is no page: add it to PAGES in make_html.py")
    for page, target, what in links:
        if target is None:
            if not os.path.exists(os.path.join(ROOT, what)):
                broken.append(f"{page}: a link to {what}, which is not in the repository")
        elif what and what not in ids[target]:
            broken.append(f"{page}: a link to {target}#{what}, a heading that is not there")
    return broken


def render_page(pages, k, prev, nxt, version, source_url):
    section, src, page, menu, p = pages[k]
    nav = []
    last = None
    for s, _, pg, m, _ in pages:
        if s != last:
            if last is not None:
                nav.append("</ul>")
            nav.append(f'<div class="nav-section">{html.escape(s)}</div><ul>')
            last = s
        cur = ' class="current" aria-current="page"' if pg == page else ""
        nav.append(f'<li><a href="{pg}"{cur}>{html.escape(m)}</a></li>')
    nav.append("</ul>")
    toc = []
    for level, hid, text in p.headings:
        if level in (2, 3):
            toc.append(f'<li class="toc-{level}"><a href="#{hid}">{html.escape(text)}</a></li>')
    toc_html = (f'<nav class="toc" aria-label="On this page"><div class="toc-title">On this page</div>'
                f'<ul>{"".join(toc)}</ul></nav>') if len(toc) > 1 else ""
    pager = []
    if prev:
        pager.append(f'<a class="prev" href="{prev[2]}"><span>Previous</span>{html.escape(prev[3])}</a>')
    else:
        pager.append("<span></span>")
    if nxt:
        pager.append(f'<a class="next" href="{nxt[2]}"><span>Next</span>{html.escape(nxt[3])}</a>')
    where = html.escape(src)
    if source_url:
        where = f'<a href="{html.escape(source_url + src)}">{where}</a>'
    made = f" at commit {html.escape(version)}" if version else ""
    title = p.title or menu
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html.escape(title)} · {SITE}</title>
<link rel="stylesheet" href="style.css">
</head>
<body>
<header class="topbar">
  <button class="menu-button" type="button" aria-label="Menu" aria-expanded="false">&#9776;</button>
  <a class="topbar-title" href="index.html">alang</a>
  <span class="topbar-page">{html.escape(menu)}</span>
</header>
<aside class="sidebar">
  <a class="brand" href="index.html"><span class="brand-mark">alang</span><span class="brand-sub">developer guide</span></a>
  <div class="search">
    <input type="search" id="search" placeholder="Search  ( / )" autocomplete="off" spellcheck="false" aria-label="Search the guide">
  </div>
  <nav class="nav" aria-label="Pages">{"".join(nav)}</nav>
</aside>
<div class="results" id="results" hidden></div>
<main class="content">
<article class="doc">
{p.body}
</article>
<nav class="pager" aria-label="Pages">{"".join(pager)}</nav>
<footer class="footer">Written from <code>{where}</code>{made} by <code>docs/guide/make_html.py</code>.</footer>
</main>
{toc_html}
<script src="search.js"></script>
<script src="guide.js"></script>
</body>
</html>
"""


CSS = r""":root {
  --bg: #fbfbfa; --panel: #f3f2ef; --text: #1f2328; --muted: #5d6470;
  --line: #e2e0db; --accent: #0f6e6e; --accent-soft: #e2f0ef;
  --code-bg: #f5f4f1; --code-line: #e6e3dd; --out-bg: #f1f5f4;
  --k: #8a3ffc; --t: #0b6bcb; --s: #a3501a; --n: #b0306a; --c: #6e7781; --b: #0f6e6e; --o: #c2410c;
  --mark: #fff1a8;
  --sans: -apple-system, BlinkMacSystemFont, "Segoe UI", "Helvetica Neue", Arial, sans-serif;
  --mono: ui-monospace, "SF Mono", Menlo, Consolas, "Liberation Mono", monospace;
  --side: 268px;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #15171a; --panel: #1b1e22; --text: #e3e5e8; --muted: #9aa1ab;
    --line: #2c3036; --accent: #5cc8c0; --accent-soft: #1d3434;
    --code-bg: #1d2024; --code-line: #2c3036; --out-bg: #192323;
    --k: #c4a1ff; --t: #79b8ff; --s: #f0a36b; --n: #f38bbd; --c: #8b949e; --b: #5cc8c0; --o: #fb923c;
    --mark: #5c4d00;
  }
}
* { box-sizing: border-box; }
html { scroll-padding-top: 16px; }
body { margin: 0; background: var(--bg); color: var(--text); font: 16px/1.65 var(--sans);
  -webkit-text-size-adjust: 100%; }
a { color: var(--accent); text-decoration: none; }
a:hover { text-decoration: underline; }

.sidebar { position: fixed; top: 0; bottom: 0; left: 0; width: var(--side); overflow-y: auto;
  background: var(--panel); border-right: 1px solid var(--line); padding: 20px 14px 40px; }
.brand { display: flex; align-items: baseline; gap: 8px; padding: 0 8px 14px; color: var(--text); }
.brand:hover { text-decoration: none; }
.brand-mark { font: 700 22px/1 var(--mono); letter-spacing: -0.5px; color: var(--accent); }
.brand-sub { font-size: 14px; color: var(--muted); }
.search input { width: 100%; font: 14px var(--sans); padding: 7px 10px; border-radius: 7px;
  border: 1px solid var(--line); background: var(--bg); color: var(--text); outline: none; }
.search input:focus { border-color: var(--accent); box-shadow: 0 0 0 3px var(--accent-soft); }
.nav-section { margin: 20px 8px 4px; font-size: 12px; font-weight: 600; letter-spacing: .06em;
  text-transform: uppercase; color: var(--muted); }
.nav ul { list-style: none; margin: 0; padding: 0; }
.nav a { display: block; padding: 4px 10px; border-radius: 6px; color: var(--text); font-size: 14.5px; }
.nav a:hover { background: var(--accent-soft); text-decoration: none; }
.nav a.current { background: var(--accent-soft); color: var(--accent); font-weight: 600; }

.content { margin-left: var(--side); padding: 36px 48px 48px; max-width: calc(var(--side) + 900px); }
.doc { max-width: 820px; }
.doc h1 { font-size: 34px; line-height: 1.2; margin: 0 0 20px; letter-spacing: -0.5px; }
.doc h2 { font-size: 24px; line-height: 1.3; margin: 44px 0 12px; padding-top: 8px;
  border-top: 1px solid var(--line); }
.doc h3 { font-size: 19px; margin: 32px 0 8px; }
.doc h4 { font-size: 16px; margin: 24px 0 6px; }
.doc h1 + h2, .doc h1 + p + h2 { border-top: 0; }
.anchor { margin-left: 8px; color: var(--muted); opacity: 0; font-weight: 400; }
h1:hover .anchor, h2:hover .anchor, h3:hover .anchor, h4:hover .anchor { opacity: .7; }
.doc p, .doc ul, .doc ol { margin: 0 0 14px; }
.doc li { margin: 3px 0; }
.doc li > p { margin: 0 0 8px; }
.doc li > ul, .doc li > ol { margin: 4px 0; }
.doc hr { border: 0; border-top: 1px solid var(--line); margin: 28px 0; }
.doc blockquote { margin: 0 0 14px; padding: 2px 16px; border-left: 3px solid var(--accent);
  color: var(--muted); }
.doc code { font: 0.88em var(--mono); background: var(--code-bg); border: 1px solid var(--code-line);
  border-radius: 4px; padding: 0.08em 0.3em; overflow-wrap: break-word; }
.doc code.nw { white-space: nowrap; }
.doc a code { color: var(--accent); }

.code, .output { position: relative; margin: 0 0 16px; border: 1px solid var(--code-line);
  border-radius: 8px; background: var(--code-bg); }
.output { background: var(--out-bg); }
.code + .output, .output + .output { margin-top: -8px; }
.code-label { padding: 7px 16px 0; font: 11px/16px var(--sans); color: var(--muted);
  text-transform: uppercase; letter-spacing: .05em; user-select: none; }
.code pre, .output pre { margin: 0; padding: 14px 16px; overflow-x: auto; font: 13.5px/1.5 var(--mono); }
.code-label + pre { padding-top: 6px; }
.code pre code, .output pre code { font: inherit; background: none; border: 0;
  padding: 0; overflow-wrap: normal; white-space: pre; }
.copy { position: absolute; top: 5px; right: 8px; font: 12px var(--sans); padding: 2px 9px;
  border-radius: 6px; border: 1px solid var(--code-line); background: var(--bg); color: var(--muted);
  cursor: pointer; opacity: 0; transition: opacity .15s; }
.code:hover .copy, .copy:focus { opacity: 1; }
@media (hover: none) { .copy { opacity: 1; } }
.k { color: var(--k); } .t { color: var(--t); } .s { color: var(--s); } .n { color: var(--n); }
.c { color: var(--c); font-style: italic; } .b { color: var(--b); } .o { color: var(--o); }

.table { overflow-x: auto; margin: 0 0 18px; }
.table table { border-collapse: collapse; font-size: 14.5px; min-width: 50%; }
.table th, .table td { border: 1px solid var(--line); padding: 6px 10px; text-align: left;
  vertical-align: top; }
.table th { background: var(--panel); font-weight: 600; }
.table.empty-head thead { display: none; }
.table td code { white-space: nowrap; overflow-wrap: normal; }
.table td:last-child code { white-space: normal; overflow-wrap: anywhere; }

.pager { display: flex; justify-content: space-between; gap: 16px; max-width: 820px;
  margin: 48px 0 16px; padding-top: 20px; border-top: 1px solid var(--line); }
.pager a { display: flex; flex-direction: column; padding: 10px 14px; border: 1px solid var(--line);
  border-radius: 8px; min-width: 40%; }
.pager a:hover { border-color: var(--accent); text-decoration: none; }
.pager .next { text-align: right; margin-left: auto; }
.pager span { font-size: 12px; color: var(--muted); }
.footer { max-width: 820px; font-size: 13px; color: var(--muted); }
.footer code { font: 12px var(--mono); }

.toc { position: fixed; top: 36px; right: 24px; width: 230px; max-height: calc(100vh - 72px);
  overflow-y: auto; font-size: 13.5px; display: none; }
.toc-title { font-size: 12px; font-weight: 600; letter-spacing: .06em; text-transform: uppercase;
  color: var(--muted); margin-bottom: 6px; }
.toc ul { list-style: none; margin: 0; padding: 0; border-left: 1px solid var(--line); }
.toc a { display: block; padding: 2px 10px; color: var(--muted); }
.toc a:hover { color: var(--accent); text-decoration: none; }
.toc a.active { color: var(--accent); border-left: 2px solid var(--accent); margin-left: -1px; }
.toc .toc-3 a { padding-left: 22px; font-size: 13px; }
@media (min-width: 1400px) { .toc { display: block; } }

.results { position: fixed; top: 64px; left: calc(var(--side) + 24px); width: min(720px, calc(100vw - var(--side) - 48px));
  max-height: calc(100vh - 96px); overflow-y: auto; z-index: 20; background: var(--bg);
  border: 1px solid var(--line); border-radius: 10px; box-shadow: 0 12px 40px rgba(0,0,0,.18); padding: 6px; }
.results a { display: block; padding: 9px 12px; border-radius: 7px; color: var(--text); }
.results a:hover, .results a.sel { background: var(--accent-soft); text-decoration: none; }
.results .r-where { font-size: 12px; color: var(--muted); }
.results .r-head { font-weight: 600; }
.results .r-text { font-size: 13.5px; color: var(--muted); }
.results mark { background: var(--mark); color: inherit; border-radius: 2px; }
.results .none { padding: 12px; color: var(--muted); }

.topbar { display: none; }
@media (max-width: 900px) {
  .topbar { display: flex; align-items: center; gap: 12px; position: sticky; top: 0; z-index: 30;
    height: 52px; padding: 0 14px; background: var(--panel); border-bottom: 1px solid var(--line); }
  .menu-button { font-size: 20px; background: none; border: 0; color: var(--text); cursor: pointer; padding: 4px 6px; }
  .topbar-title { font: 700 18px var(--mono); color: var(--accent); }
  .topbar-page { color: var(--muted); font-size: 14px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .sidebar { top: 52px; transform: translateX(-100%); transition: transform .2s; z-index: 25; }
  body.menu-open .sidebar { transform: none; box-shadow: 0 0 30px rgba(0,0,0,.2); }
  .content { margin-left: 0; padding: 20px 18px 40px; }
  .doc h1 { font-size: 28px; }
  .results { left: 12px; width: calc(100vw - 24px); top: 64px; }
  html { scroll-padding-top: 64px; }
}
@media print {
  .sidebar, .topbar, .toc, .pager, .copy, .results { display: none !important; }
  .content { margin: 0; padding: 0; max-width: none; }
  .code pre, .output pre { white-space: pre-wrap; }
}
"""

JS = r"""(function () {
  "use strict";
  // the menu on small screens
  var button = document.querySelector(".menu-button");
  if (button) {
    button.addEventListener("click", function () {
      var open = document.body.classList.toggle("menu-open");
      button.setAttribute("aria-expanded", open ? "true" : "false");
    });
  }
  document.addEventListener("click", function (ev) {
    if (document.body.classList.contains("menu-open") && !ev.target.closest(".sidebar, .menu-button, .results")) {
      document.body.classList.remove("menu-open");
      if (button) button.setAttribute("aria-expanded", "false");
    }
  });
  var current = document.querySelector(".nav a.current");
  if (current) current.scrollIntoView({ block: "center" });

  // a button that copies each sample
  document.querySelectorAll(".code").forEach(function (box) {
    var pre = box.querySelector("pre");
    var copy = document.createElement("button");
    copy.className = "copy";
    copy.type = "button";
    copy.textContent = "Copy";
    copy.addEventListener("click", function () {
      var text = pre.innerText;
      var done = function () {
        copy.textContent = "Copied";
        setTimeout(function () { copy.textContent = "Copy"; }, 1200);
      };
      if (navigator.clipboard && window.isSecureContext) {
        navigator.clipboard.writeText(text).then(done, function () { fallback(text); done(); });
      } else { fallback(text); done(); }
    });
    box.appendChild(copy);
  });
  function fallback(text) {
    var t = document.createElement("textarea");
    t.value = text;
    t.style.position = "fixed";
    t.style.opacity = "0";
    document.body.appendChild(t);
    t.select();
    try { document.execCommand("copy"); } catch (e) {}
    document.body.removeChild(t);
  }

  // the heading of the part of the page that is read now
  var links = {};
  document.querySelectorAll(".toc a").forEach(function (a) { links[a.getAttribute("href").slice(1)] = a; });
  var heads = Array.prototype.filter.call(document.querySelectorAll(".doc h2, .doc h3"),
                                          function (h) { return links[h.id]; });
  function mark() {
    var top = null;
    for (var i = 0; i < heads.length; i++) {
      if (heads[i].getBoundingClientRect().top < 120) top = heads[i]; else break;
    }
    Object.keys(links).forEach(function (k) { links[k].classList.remove("active"); });
    if (top) links[top.id].classList.add("active");
  }
  if (heads.length) { window.addEventListener("scroll", mark, { passive: true }); mark(); }

  // the search
  var input = document.getElementById("search");
  var box = document.getElementById("results");
  var data = window.ALANG_SEARCH || [];
  var sel = -1;
  function esc(s) {
    return s.replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; });
  }
  function hl(s, words) {
    var re = new RegExp(words.slice().sort(function (a, b) { return b.length - a.length; })
      .map(function (w) { return w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"); }).join("|"), "gi");
    var out = "", last = 0, m;
    while ((m = re.exec(s)) && m[0].length) {
      out += esc(s.slice(last, m.index)) + "<mark>" + esc(m[0]) + "</mark>";
      last = m.index + m[0].length;
    }
    return out + esc(s.slice(last));
  }
  function snippet(text, words) {
    var low = text.toLowerCase(), at = -1;
    for (var i = 0; i < words.length && at < 0; i++) at = low.indexOf(words[i]);
    if (at < 0) return text.slice(0, 160);
    var from = Math.max(0, at - 60);
    return (from > 0 ? "… " : "") + text.slice(from, from + 180) + (from + 180 < text.length ? " …" : "");
  }
  var STOP = { a: 1, an: 1, the: 1, of: 1, to: 1, and: 1, or: 1, is: 1, how: 1, "do": 1, does: 1, i: 1, my: 1 };
  function search(q) {
    var all = q.toLowerCase().split(/\s+/).filter(Boolean);
    var words = all.filter(function (w) { return !STOP[w]; });
    if (!words.length) words = all;
    if (!words.length) { box.hidden = true; return; }
    var phrase = words.join(" ");
    var starts = words.map(function (w) {
      return new RegExp("(^|[^a-z0-9])" + w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
    });
    var hits = [];
    data.forEach(function (e) {
      var head = e.h.toLowerCase(), text = e.x.toLowerCase(), score = 0;
      for (var i = 0; i < words.length; i++) {
        var w = words[i], inHead = head.indexOf(w) >= 0, inText = text.indexOf(w) >= 0;
        if (!inHead && !inText) return;
        if (inHead) score += starts[i].test(head) ? 12 : 5;
        if (inText) score += starts[i].test(text) ? 2 + Math.min(5, text.split(w).length - 1) * 0.3 : 0.5;
      }
      if (head === q.toLowerCase().trim()) score += 20;
      if (words.length > 1 && (head + " " + text).indexOf(phrase) >= 0) score += 8;
      hits.push({ e: e, s: score });
    });
    hits.sort(function (a, b) { return b.s - a.s; });
    hits = hits.slice(0, 40);
    sel = hits.length ? 0 : -1;
    if (!hits.length) {
      box.innerHTML = '<div class="none">Nothing found for “' + esc(q) + '”.</div>';
    } else {
      box.innerHTML = hits.map(function (h, i) {
        var e = h.e;
        var where = e.t === e.h ? e.t : e.t + " › " + e.h;
        return '<a href="' + e.p + "#" + e.a + '"' + (i === 0 ? ' class="sel"' : "") + ">" +
          '<div class="r-where">' + esc(e.t) + '</div><div class="r-head">' + hl(e.h, words) + "</div>" +
          '<div class="r-text">' + hl(snippet(e.x, words), words) + "</div></a>";
      }).join("");
    }
    box.hidden = false;
  }
  function move(d) {
    var items = box.querySelectorAll("a");
    if (!items.length) return;
    if (sel >= 0) items[sel].classList.remove("sel");
    sel = (sel + d + items.length) % items.length;
    items[sel].classList.add("sel");
    items[sel].scrollIntoView({ block: "nearest" });
  }
  if (input) {
    input.addEventListener("input", function () { search(input.value); });
    input.addEventListener("keydown", function (ev) {
      if (ev.key === "ArrowDown") { move(1); ev.preventDefault(); }
      else if (ev.key === "ArrowUp") { move(-1); ev.preventDefault(); }
      else if (ev.key === "Enter") {
        var items = box.querySelectorAll("a");
        if (sel >= 0 && items[sel]) { window.location.href = items[sel].getAttribute("href"); box.hidden = true; }
      } else if (ev.key === "Escape") { input.value = ""; box.hidden = true; input.blur(); }
    });
    input.addEventListener("focus", function () { if (input.value) search(input.value); });
    document.addEventListener("keydown", function (ev) {
      if (ev.key === "/" && document.activeElement !== input &&
          !/INPUT|TEXTAREA/.test(document.activeElement.tagName)) {
        ev.preventDefault();
        document.body.classList.add("menu-open");
        input.focus();
      }
    });
    document.addEventListener("click", function (ev) {
      if (!box.contains(ev.target) && ev.target !== input) box.hidden = true;
      if (ev.target.closest && ev.target.closest(".results a")) {
        box.hidden = true;
        document.body.classList.remove("menu-open");
      }
    });
  }
})();
"""


def main():
    argv = sys.argv[1:]
    source_url = None
    if "--source-url" in argv:
        k = argv.index("--source-url")
        source_url = argv[k + 1]
        if not source_url.endswith("/"):
            source_url += "/"
        del argv[k:k + 2]
    if "--check" in argv:
        work = tempfile.mkdtemp(prefix="alang-html-")
        try:
            broken = build(work, source_url)
        finally:
            shutil.rmtree(work, ignore_errors=True)
        for b in broken:
            print(b)
        print(f"{len(PAGES)} pages, {len(broken)} faults")
        sys.exit(1 if broken else 0)
    bad = [a for a in argv if a.startswith("-")]
    if bad or len(argv) > 1:
        sys.exit("usage: make_html.py [OUT] [--source-url URL] | --check")
    out = argv[0] if argv else os.path.join(HERE, "html")
    broken = build(out, source_url)
    for b in broken:
        print(b, file=sys.stderr)
    print(os.path.join(os.path.abspath(out), "index.html"))


if __name__ == "__main__":
    main()
