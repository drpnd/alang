#!/usr/bin/env python3
"""The chat of gemma4_fast against the tokenizers library.

    python3 examples/gemma4_cpu/fast/test_chat.py GEMMA4_FAST [TOKENIZER_JSON]

Part 1 (tokenizer): gemma4_fast --encode must give the ids of the
tokenizers library for a few hundred texts (English, Japanese, emoji,
runs of spaces and newlines, a long text), and --decode must give the
library's text back.

Part 2 (chat): a mock model with the tokenizer's vocabulary answers a
few messages with --chat --trace.  Every token the chat runs must be
the library's tokens of Gemma 4's turn format around the messages
(<bos><|turn>user\\n...<turn|>\\n<|turn>model\\n, the answer, then
<turn|>\\n before the next turn), /clear must start again with <bos>,
and the text written must be the library's text of the answer's tokens.

Without TOKENIZER_JSON the script makes a small Gemma-style tokenizer
(BPE with byte fallback, spaces as U+2581) from the repository's text;
with it (Gemma's own tokenizer.json) the mock model gets its 262,144
ids.  Needs python3 with numpy and tokenizers.
"""
import json
import os
import random
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))


def make_tokenizer(path):
    from tokenizers import Tokenizer, models, normalizers, pre_tokenizers, decoders, trainers
    text = ""
    for name in ("README.md", "DesignDoc.md", "SYNTAX.md"):
        try:
            text += open(os.path.join(ROOT, name), encoding="utf-8").read()
        except OSError:
            pass
    corpus = text.split("\n") + ["日本の首都は東京です。", "こんにちは、元気ですか？"] * 20
    tok = Tokenizer(models.BPE(unk_token="<unk>", byte_fallback=True, fuse_unk=True))
    tok.normalizer = normalizers.Replace(" ", "▁")
    tok.pre_tokenizer = pre_tokenizers.Split(pattern=" ", behavior="merged_with_previous", invert=False)
    tok.decoder = decoders.Sequence([decoders.Replace("▁", " "), decoders.ByteFallback(), decoders.Fuse()])
    specials = ["<pad>", "<eos>", "<bos>", "<unk>", "<mask>"]
    tok.train_from_iterator(corpus, trainers.BpeTrainer(vocab_size=3000, special_tokens=specials, limit_alphabet=300))
    j = json.loads(tok.to_str())
    vocab = j["model"]["vocab"]
    n = max(vocab.values()) + 1
    for b in range(256):
        vocab["<0x%02X>" % b] = n
        n += 1
    added = []
    for t in specials + ["<|turn>", "<turn|>"]:
        if t not in vocab:
            vocab[t] = n
            n += 1
        added.append({"id": vocab[t], "content": t, "single_word": False, "lstrip": False,
                      "rstrip": False, "normalized": False, "special": True})
    j["added_tokens"] = added
    # merges as "a b" strings and every text as \u escapes: the other way
    # tokenizer.json files are written
    j["model"]["merges"] = [a + " " + b for a, b in j["model"]["merges"]]
    open(path, "w", encoding="utf-8").write(json.dumps(j, ensure_ascii=True))


def texts():
    words = open(os.path.join(ROOT, "SYNTAX.md"), encoding="utf-8").read().split()
    out = ["Hello", "The capital of France is", " leading space", "two  spaces", "line1\nline2",
           "tabs\tand\n\nblank", "日本の首都は東京です。", "こんにちは、元気ですか？", "絵文字😀と記号①",
           "naïve café", "x = f(a, b) * 3.14159;", "   ", "a", "user\nHi there", "model\n", "\n"]
    rnd = random.Random(1)
    for i in range(300):
        s = " ".join(rnd.choice(words) for _ in range(rnd.randint(1, 40)))
        if i % 7 == 0:
            s += " 東京😀"
        if i % 5 == 0:
            s = s.replace(" ", "  ", 2)
        out.append(s)
    out.append(open(os.path.join(ROOT, "README.md"), encoding="utf-8").read()[:20000])
    return out


def chat_case(exe, model, tok, tok_path, messages, system):
    reply_max = 6
    args = [exe, model, "--chat", "--tokenizer", tok_path, "--trace", "--reply", str(reply_max), "--shared", "2",
            "--workers", "2"]
    if system:
        args += ["--system", system]
    run = subprocess.run(args, input=("\n".join(messages) + "\n").encode(), capture_output=True, timeout=600)
    fed = [int(l[3:]) for l in run.stderr.decode(errors="replace").split("\n") if l.startswith("in ")]
    v = tok.get_vocab()
    bos = v["<bos>"]
    head = ""
    if system:
        head = "<|turn>system\n" + system + "<turn|>\n"
    # the tokens of each turn, then the answer up to the next turn
    turns = []
    first = True
    for m in messages:
        if m == "/clear":
            first = True
            turns.append(None)
            continue
        text = m.strip()
        if first:
            exp = [bos] + tok.encode(head + "<|turn>user\n" + text + "<turn|>\n<|turn>model\n", add_special_tokens=False).ids
        else:
            exp = tok.encode("<turn|>\n<|turn>user\n" + text + "<turn|>\n<|turn>model\n", add_special_tokens=False).ids
        first = False
        turns.append(exp)
    pos = 0
    want_out = b""
    ok = run.returncode == 0
    why = "exit %d" % run.returncode
    for k, exp in enumerate(turns):
        want_out += b"> "
        if exp is None:
            continue
        if fed[pos:pos + len(exp)] != exp:
            ok = False
            why = "turn %d: ran %s, want %s" % (k, fed[pos:pos + len(exp)], exp)
            break
        pos += len(exp)
        nxt = next((t for t in turns[k + 1:] if t is not None), None)
        stop = len(fed)
        if nxt is not None:
            stop = next((i for i in range(pos, len(fed)) if fed[i:i + len(nxt)] == nxt), len(fed))
        reply = fed[pos:stop]
        pos = stop
        if len(reply) > reply_max:
            ok = False
            why = "an answer of %d tokens with --reply %d" % (len(reply), reply_max)
        want_out += tok.decode(reply, skip_special_tokens=True).encode("utf-8") + b"\n"
    want_out += b"> \n"
    if ok and pos != len(fed):
        ok = False
        why = "%d tokens ran after the last answer" % (len(fed) - pos)
    if ok and run.stdout != want_out:
        ok = False
        why = "the text written differs:\n  got  %r\n  want %r" % (run.stdout[:200], want_out[:200])
    return ok, why, len(fed)


def main():
    from tokenizers import Tokenizer
    exe = sys.argv[1]
    work = tempfile.mkdtemp()
    tok_path = sys.argv[2] if len(sys.argv) > 2 else os.path.join(work, "tokenizer.json")
    if len(sys.argv) <= 2:
        make_tokenizer(tok_path)
    tok = Tokenizer.from_file(tok_path)
    fails = 0

    # Part 1: the tokenizer
    ts = texts()
    inp = os.path.join(work, "texts.bin")
    open(inp, "wb").write(b"\0".join(t.encode("utf-8") for t in ts))
    out = subprocess.run([exe, "--tokenizer", tok_path, "--encode", inp], capture_output=True, timeout=600)
    lines = out.stdout.decode().split("\n")
    bad = 0
    for i, t in enumerate(ts):
        want = tok.encode(t, add_special_tokens=False).ids
        got = [int(x) for x in lines[i].split()] if i < len(lines) and lines[i].strip() else []
        if want != got:
            bad += 1
            if bad <= 3:
                print("  encode differs:", json.dumps(t[:60], ensure_ascii=False), want[:12], got[:12])
    ids = [tok.encode(t, add_special_tokens=False).ids for t in ts[:60]]
    # and random ids, many of them byte tokens: runs of bytes that are not
    # UTF-8 become U+FFFD
    vv = tok.get_vocab()
    byte_ids = [vv["<0x%02X>" % b] for b in range(1, 256)]  # (0 separates the texts)
    rnd = random.Random(2)
    for i in range(60):
        ids.append([rnd.choice(byte_ids) if rnd.random() < 0.6 else rnd.randrange(tok.get_vocab_size())
                    for _ in range(rnd.randint(1, 20))])
    dec = subprocess.run([exe, "--tokenizer", tok_path, "--decode"],
                         input=("\n".join(" ".join(map(str, x)) for x in ids) + "\n").encode(),
                         capture_output=True, timeout=600).stdout.split(b"\0")
    dbad = sum(1 for i, x in enumerate(ids) if dec[i] != tok.decode(x, skip_special_tokens=True).encode("utf-8"))
    if bad or dbad:
        print("FAIL: tokenizer: %d of %d texts encode differently, %d of %d decode differently"
              % (bad, len(ts), dbad, len(ids)))
        fails += 1
    else:
        print("PASS: tokenizer: %d texts encode and %d decode as the tokenizers library does" % (len(ts), len(ids)))

    # Part 2: the chat on a mock model with the tokenizer's ids
    vocab = tok.get_vocab_size()
    model = os.path.join(work, "mock.safetensors")
    subprocess.run([sys.executable, os.path.join(HERE, "mock_model.py"), model, "--vocab", str(vocab)],
                   check=True, capture_output=True)
    for messages, system in ((["Hello", "  How are you?  ", "/clear", "日本の首都は？", "two  spaces\tand a tab"], None),
                             (["Hi", "/clear", "Again"], "You answer in one word.")):
        ok, why, n = chat_case(exe, model, tok, tok_path, messages, system)
        if ok:
            print("PASS: chat%s: %d tokens ran in the turn format, the answers' text as the library writes it"
                  % (" with a system turn" if system else "", n))
        else:
            print("FAIL: chat: " + why)
            fails += 1
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
