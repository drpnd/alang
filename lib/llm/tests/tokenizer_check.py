#!/usr/bin/env python3
"""The byte-level tokenizer of the LLM library (lib/llm/tokenizer.al,
bytelevel.al) against the tokenizers library.

    python3 lib/llm/tests/tokenizer_check.py PROGRAM [TOKENIZER_JSON ...]
    python3 lib/llm/tests/tokenizer_check.py PROGRAM --gguf MODEL.gguf TOKENIZER_JSON
    python3 lib/llm/tests/tokenizer_check.py --make STYLE OUT.json

PROGRAM is a program of the library (examples/llm, gemma4_fast): its
--tokenizer FILE --encode TEXTS must give the ids of the tokenizers
library for some hundreds of texts, and --decode the library's text for
lists of ids, also where a character's bytes come in two tokens or are no
UTF-8 at all.

Without TOKENIZER_JSON the script makes five small tokenizers from the
repository's text, in the forms the library has: GLM's and Llama 3's
(the regular expression of cl100k, ignore_merges; styles glm and
llama3, which differ in their special tokens), Qwen's (one number a
piece; style qwen), Qwen 3.5's (Qwen's with marks in words; style
qwen35), GPT-2's (ByteLevel with its own expression; style gpt2) and
GPT-4o's (o200k: words by their capitals with the endings of English;
style gpt4o, as Muse Glimmer has it).  With files (the tokenizer.json of zai-org/GLM-5.3,
Qwen/Qwen3-8B, ...) it checks those; with --gguf the tokenizer that a
GGUF file has in its settings against the tokenizer.json of its model.  --make writes one of the small
tokenizers (for chat_check.py).  Needs python3 with tokenizers.

Qwen's tokenizer first brings the text into the form NFC (a letter and
the accent behind it become one character).  The library takes the text
as it is, so the texts of the check for that style are in NFC already.
"""
import json
import atexit, shutil
import os
import random
import subprocess
import sys
import tempfile
import unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))

CL100K = (r"(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\r\n\p{L}\p{N}]?\p{L}+|\p{N}{1,3}|"
          r" ?[^\s\p{L}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+")
QWEN = (r"(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\r\n\p{L}\p{N}]?\p{L}+|\p{N}|"
        r" ?[^\s\p{L}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+")
QWEN35 = (r"(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\r\n\p{L}\p{N}]?[\p{L}\p{M}]+|\p{N}|"
          r" ?[^\s\p{L}\p{M}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+")
O200K = (r"[^\r\n\p{L}\p{N}]?[\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]*[\p{Ll}\p{Lm}\p{Lo}\p{M}]+"
         r"(?i:'s|'t|'re|'ve|'m|'ll|'d)?|[^\r\n\p{L}\p{N}]?[\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]+"
         r"[\p{Ll}\p{Lm}\p{Lo}\p{M}]*(?i:'s|'t|'re|'ve|'m|'ll|'d)?|\p{N}{1,3}| ?[^\s\p{L}\p{N}]+[\r\n/]*|"
         r"\s*[\r\n]+|\s+(?!\S)|\s+")

SAMPLES = [
    "Hello", "The capital of France is", " leading space", "two  spaces", "line1\nline2",
    "tabs\tand\n\nblank", "日本の首都は東京です。", "こんにちは、元気ですか？", "絵文字😀と記号①②③",
    "naïve café", "x = f(a, b) * 3.14159;", "   ", "a", "user\nHi there", "model\n", "\n", "",
    "don't I'LL it's we'Re you'VE he'd I'm 'tis 'quoted' o'clock", "12345 1234567 12 3 ٣٤٥ ⅷ⅛",
    "!!!\n\n??\r\n...", "a,\r\nb", "  \n  x", "\t\tx", " \n", "x  ", "x \n \n  y", "a \u3000b",
    "\u00a0x\u2028y\u2029z\u0085w", "(hello) [world] {x}", "-dash --double", "\thello\n\tworld",
    "Ελληνικά العربية עברית हिन्दी 한국어 ไทย", "e\u0301 combining ñ", "a\u200bb\ufeffc",
    "price: $1,234.56 (≈¥185,000)", "https://example.com/a?b=c&d=1#frag", "snake_case camelCase kebab-case",
    "    indented code\n        more", "trailing spaces   \n   next", " ", "  ", "\r\n", "'", "''s", " 's", "'S",
    "😀😃😄 👍🏽 🇯🇵", "x²+y³=z⁴", "１２３ ｆｕｌｌ ｗｉｄｔｈ", "\x01\x02 control \x7f", "tab\tend\t",
    "q\u0301 x\u0308y \u0301alone .\u0301. (\u20dd) 1\u0301", "مَرْحَبًا بِكُمْ", "नमस्ते दुनिया", "ক্ষমা",
    "HTTPServer XMLHttpRequest McDonald's DON'T HELLO'S x'S iPhone ABCdef aBC A", "ǅemal ǈubljana ǅ",
    "ʰʲello ʰ ǂǃ 日本Tokyo Tokyo日本 ÉCOLE École", "a/b//c\n/ x!/\n !!/ /", "A\u0301B\u0301c Ä\u0308",
    "x\u0301Y y\u0301 \u0301A",
]
ALPHABET = list("abcXYZ  \n\r\t'.,!?-_()[]0123456789") + ["é", "日", "本", "語", "😀", "\u3000", "\u00a0", "'s", "'ll",
                                                           " the", "ing", "٣", "ⅷ", "\u2028", "α", "β",
                                                           "\u0301", "\u093f", "\u0651", "\u20dd", "A", "Q",
                                                           "ǅ", "ʰ", "/", "É"]


def make_tokenizer(path, style):
    from tokenizers import Regex, Tokenizer, decoders, models, normalizers, pre_tokenizers, trainers
    text = ""
    for name in ("README.md", "SYNTAX.md"):
        try:
            text += open(os.path.join(ROOT, name), encoding="utf-8").read()
        except OSError:
            pass
    corpus = text.split("\n") + SAMPLES * 5
    regex = {"qwen": QWEN, "qwen35": QWEN35, "gpt4o": O200K}.get(style, CL100K)
    tok = Tokenizer(models.BPE(ignore_merges=style != "gpt2"))
    if style == "gpt2":
        tok.pre_tokenizer = pre_tokenizers.ByteLevel(add_prefix_space=False, use_regex=True)
    else:
        if style in ("qwen", "qwen35"):
            tok.normalizer = normalizers.NFC()
        tok.pre_tokenizer = pre_tokenizers.Sequence([
            pre_tokenizers.Split(Regex(regex), behavior="isolated"),
            pre_tokenizers.ByteLevel(add_prefix_space=False, use_regex=False)])
    tok.decoder = decoders.ByteLevel()
    tok.train_from_iterator(corpus, trainers.BpeTrainer(
        vocab_size=2500, special_tokens=[], initial_alphabet=pre_tokenizers.ByteLevel.alphabet()))
    j = json.loads(tok.to_str())
    # the special tokens behind the vocabulary, only in added_tokens, as
    # GLM's and Qwen's files have them
    n = max(j["model"]["vocab"].values()) + 1
    added = []
    specials = {
        "glm": (("<|endoftext|>", True), ("[MASK]", True), ("[gMASK]", True), ("[sMASK]", True), ("<sop>", True),
                ("<eop>", True), ("<|system|>", True), ("<|user|>", True), ("<|assistant|>", True),
                ("<|observation|>", True), ("<think>", False), ("</think>", False)),
        "llama3": (("<|begin_of_text|>", True), ("<|end_of_text|>", True), ("<|start_header_id|>", True),
                   ("<|end_header_id|>", True), ("<|eom_id|>", True), ("<|eot_id|>", True)),
        "qwen": (("<|endoftext|>", True), ("<|im_start|>", True), ("<|im_end|>", True),
                 ("<think>", False), ("</think>", False)),
        "qwen35": (("<|endoftext|>", True), ("<|im_start|>", True), ("<|im_end|>", True),
                   ("<tool_call>", False), ("</tool_call>", False), ("<think>", False), ("</think>", False)),
        "gpt2": (("<|endoftext|>", True), ("<|im_start|>", True), ("<|im_end|>", True)),
        "gpt4o": (("<|begin_of_text|>", True), ("<|end_of_text|>", True), ("<|start|>", True),
                  ("<|message|>", True), ("<|eom|>", True), ("<|eot|>", True)),
    }[style]
    for k, (t, special) in enumerate(specials):
        added.append({"id": n + k, "content": t, "single_word": False, "lstrip": False,
                      "rstrip": False, "normalized": False, "special": special})
    j["added_tokens"] = added
    if style == "glm":
        # merges as "a b" strings, as older files have them
        j["model"]["merges"] = [a + " " + b for a, b in j["model"]["merges"]]
    open(path, "w", encoding="utf-8").write(json.dumps(j, ensure_ascii=style in ("qwen", "qwen35")))


def texts():
    words = open(os.path.join(ROOT, "SYNTAX.md"), encoding="utf-8").read().split()
    out = list(SAMPLES)
    rnd = random.Random(1)
    for i in range(200):
        s = " ".join(rnd.choice(words) for _ in range(rnd.randint(1, 40)))
        if i % 7 == 0:
            s += " 東京😀"
        if i % 5 == 0:
            s = s.replace(" ", "  ", 2)
        if i % 3 == 0:
            s = s.replace(" ", "\n", 1)
        out.append(s)
    for i in range(400):
        out.append("".join(rnd.choice(ALPHABET) for _ in range(rnd.randint(1, 30))))
    out.append(open(os.path.join(ROOT, "README.md"), encoding="utf-8").read()[:20000])
    # (a zero byte separates the texts, and tokenizers' own tokens of
    # added_tokens are not made from text here)
    return [t for t in out if "\0" not in t]


def check(exe, tok_path, label, program_tok=None):
    """PROGRAM with the tokenizer program_tok (tok_path unless given: a
    GGUF file) against the tokenizers library with tok_path."""
    from tokenizers import Tokenizer
    tok = Tokenizer.from_file(tok_path)
    program_tok = program_tok or tok_path
    work = tempfile.mkdtemp()
    atexit.register(shutil.rmtree, work, ignore_errors=True)
    ts = texts()
    if json.load(open(tok_path, encoding="utf-8")).get("normalizer"):
        ts = [t for t in ts if unicodedata.normalize("NFC", t) == t]
    inp = os.path.join(work, "texts.bin")
    open(inp, "wb").write(b"\0".join(t.encode("utf-8") for t in ts))
    out = subprocess.run([exe, "--tokenizer", program_tok, "--encode", inp], capture_output=True, timeout=600)
    if out.returncode != 0:
        print("FAIL: %s: --encode ended with %d: %s" % (label, out.returncode, out.stderr.decode(errors="replace")[-300:]))
        return 1
    lines = out.stdout.decode().split("\n")
    bad = 0
    for i, t in enumerate(ts):
        want = tok.encode(t, add_special_tokens=False).ids
        got = [int(x) for x in lines[i].split()] if i < len(lines) and lines[i].strip() else []
        if want != got:
            bad += 1
            if bad <= 3:
                print("  encode differs:", json.dumps(t[:60], ensure_ascii=False), want[:14], got[:14])
    # decoding: the ids of the texts, and random ids, where characters are
    # cut and bytes are no UTF-8
    ids = [tok.encode(t, add_special_tokens=False).ids for t in ts[:80]]
    rnd = random.Random(2)
    size = tok.get_vocab_size()
    for i in range(120):
        ids.append([rnd.randrange(size) for _ in range(rnd.randint(1, 24))])
    # (the program ends every text with a zero byte: none in a text)
    ids = [x for x in ids if x and "\0" not in tok.decode(x, skip_special_tokens=True)]
    dec = subprocess.run([exe, "--tokenizer", program_tok, "--decode"],
                         input=("\n".join(" ".join(map(str, x)) for x in ids) + "\n").encode(),
                         capture_output=True, timeout=600).stdout.split(b"\0")
    dbad = 0
    for i, x in enumerate(ids):
        want = tok.decode(x, skip_special_tokens=True).encode("utf-8")
        if i >= len(dec) or dec[i] != want:
            dbad += 1
            if dbad <= 3:
                print("  decode differs:", x[:10], want[:40], dec[i][:40] if i < len(dec) else None)
    if bad or dbad:
        print("FAIL: %s: %d of %d texts encode differently, %d of %d decode differently"
              % (label, bad, len(ts), dbad, len(ids)))
        return 1
    print("PASS: %s: %d texts encode and %d decode as the tokenizers library does" % (label, len(ts), len(ids)))
    return 0


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    if sys.argv[1] == "--make":
        make_tokenizer(sys.argv[3], sys.argv[2])
        return 0
    exe = sys.argv[1]
    fails = 0
    if len(sys.argv) > 3 and sys.argv[2] == "--gguf":
        # the tokenizer in a GGUF file against the tokenizer.json of its model
        return check(exe, sys.argv[4], sys.argv[3] + " (its own tokenizer)", sys.argv[3])
    if len(sys.argv) > 2:
        for path in sys.argv[2:]:
            fails += check(exe, path, path)
    else:
        work = tempfile.mkdtemp()
        atexit.register(shutil.rmtree, work, ignore_errors=True)
        for style in ("glm", "llama3", "qwen", "qwen35", "gpt2", "gpt4o"):
            path = os.path.join(work, style + ".json")
            make_tokenizer(path, style)
            fails += check(exe, path, "a tokenizer in the form of " + {"glm": "GLM", "llama3": "Llama 3", "qwen": "Qwen",
                                                                       "qwen35": "Qwen 3.5", "gpt2": "GPT-2",
                                                                       "gpt4o": "GPT-4o (Muse Glimmer)"}[style])
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
