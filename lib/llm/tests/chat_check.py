#!/usr/bin/env python3
"""The turns of a chat (lib/llm/turns.al) and the server on tiny models,
against the tokenizers library.

    python3 lib/llm/tests/chat_check.py PROGRAM [PORT]

For the families GLM, Qwen (ChatML), Llama 3 and Gemma 4 12B, PROGRAM
(examples/llm) answers a few messages with --chat --trace on a tiny model
of the family (hf_model.py) whose vocabulary is that of a small tokenizer
(tokenizer_check.py --make; for Gemma the one of
examples/llm/gemma4/cpu/test_chat.py).  Every token the chat runs must be the
tokenizers library's tokens of the family's chat template around the
messages:

    GLM      [gMASK]<sop><|system|>Reasoning Effort: Max<|system|>{system}
             <|user|>{message}<|assistant|><think>{answer}<|user|>...
    Qwen     <|im_start|>system\\n{system}<|im_end|>\\n<|im_start|>user\\n
             {message}<|im_end|>\\n<|im_start|>assistant\\n{answer}<|im_end|>\\n...
    Llama 3  <|begin_of_text|><|start_header_id|>system<|end_header_id|>\\n\\n
             {system}<|eot_id|><|start_header_id|>user<|end_header_id|>\\n\\n
             {message}<|eot_id|><|start_header_id|>assistant<|end_header_id|>\\n\\n...
    Gemma 4 12B  <bos><|turn>system\\n{system}<turn|>\\n<|turn>user\\n{message}<turn|>\\n
             <|turn>model\\n<|channel>thought\\n<channel|>{answer}<turn|>\\n...
             (the empty channel of thoughts is the 12B's; test_chat.py has
             the turns of E2B and E4B)

/clear must start again, and the text written must be the library's text
of the answer's tokens.  Then PROGRAM --serve answers a request for chat
completions on each model: the answer must be the text of the tokens that
--chat gives for the same messages (both take the token with the largest
logit), whole and as a stream.

Needs python3 with torch, transformers and tokenizers.
"""
import http.client
import json
import os
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))

FAMILIES = {
    # name: (tokenizer style, preset of hf_model.py, the template's name)
    "GLM": ("glm", "glm5", "glm"),
    "Qwen": ("qwen", "qwen3", "chatml"),
    "Llama 3": ("llama3", "llama3", "llama3"),
    "Gemma 4 12B": ("gemma", "gemma4-12b", "gemma4"),
}


def make_gemma_tokenizer(path):
    """The small tokenizer in Gemma's form of test_chat.py, with the two
    tokens of a channel."""
    sys.path.insert(0, os.path.join(ROOT, "examples", "llm", "gemma4", "cpu"))
    import test_chat
    test_chat.make_tokenizer(path)
    j = json.load(open(path, encoding="utf-8"))
    n = max(j["model"]["vocab"].values()) + 1
    for k, t in enumerate(("<|channel>", "<channel|>")):
        j["model"]["vocab"][t] = n + k
        j["added_tokens"].append({"id": n + k, "content": t, "single_word": False, "lstrip": False,
                                  "rstrip": False, "normalized": False, "special": True})
    open(path, "w", encoding="utf-8").write(json.dumps(j, ensure_ascii=True))


def first_turn(family, system, text):
    if family == "Gemma 4 12B":
        head = "<bos>"
        if system:
            head += "<|turn>system\n" + system + "<turn|>\n"
        return head + "<|turn>user\n" + text + "<turn|>\n<|turn>model\n<|channel>thought\n<channel|>"
    if family == "GLM":
        head = "[gMASK]<sop><|system|>Reasoning Effort: Max"
        if system:
            head += "<|system|>" + system
        return head + "<|user|>" + text + "<|assistant|><think>"
    if family == "Qwen":
        head = ""
        if system:
            head = "<|im_start|>system\n" + system + "<|im_end|>\n"
        return head + "<|im_start|>user\n" + text + "<|im_end|>\n<|im_start|>assistant\n"
    head = "<|begin_of_text|>"
    if system:
        head += "<|start_header_id|>system<|end_header_id|>\n\n" + system + "<|eot_id|>"
    return (head + "<|start_header_id|>user<|end_header_id|>\n\n" + text
            + "<|eot_id|><|start_header_id|>assistant<|end_header_id|>\n\n")


def next_turn(family, text):
    if family == "Gemma 4 12B":
        return "<turn|>\n<|turn>user\n" + text + "<turn|>\n<|turn>model\n<|channel>thought\n<channel|>"
    if family == "GLM":
        return "<|user|>" + text + "<|assistant|><think>"
    if family == "Qwen":
        return "<|im_end|>\n<|im_start|>user\n" + text + "<|im_end|>\n<|im_start|>assistant\n"
    return ("<|eot_id|><|start_header_id|>user<|end_header_id|>\n\n" + text
            + "<|eot_id|><|start_header_id|>assistant<|end_header_id|>\n\n")


def chat_case(exe, model, tok, tok_path, family, messages, system, extra):
    reply_max = 6
    args = [exe, model, "--chat", "--tokenizer", tok_path, "--trace", "--reply", str(reply_max),
            "--workers", "2", "--bf16"] + extra
    if system:
        args += ["--system", system]
    run = subprocess.run(args, input=("\n".join(messages) + "\n").encode(), capture_output=True, timeout=600)
    err = run.stderr.decode(errors="replace")
    fed = [int(l[3:]) for l in err.split("\n") if l.startswith("in ")]
    turns = []
    first = True
    for m in messages:
        if m == "/clear":
            first = True
            turns.append(None)
            continue
        text = m.strip()
        if first:
            exp = tok.encode(first_turn(family, system, text), add_special_tokens=False).ids
        else:
            exp = tok.encode(next_turn(family, text), add_special_tokens=False).ids
        first = False
        turns.append(exp)
    pos = 0
    want_out = b""
    ok = run.returncode == 0
    why = "exit %d: %s" % (run.returncode, err[-300:])
    replies = []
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
        replies.append(reply)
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
    return ok, why, len(fed), replies


def serve_case(exe, model, tok, tok_path, family, port, extra, want):
    """One request, whole and as a stream: the text must be want."""
    args = [exe, model, "--serve", "--port", str(port), "--tokenizer", tok_path, "--workers", "2", "--bf16",
            "--reply", "6"] + extra
    srv = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    try:
        body = None
        for _ in range(100):
            try:
                c = http.client.HTTPConnection("127.0.0.1", port, timeout=60)
                c.request("GET", "/v1/models")
                c.getresponse().read()
                break
            except OSError:
                if srv.poll() is not None:
                    return False, "the server ended: " + srv.stderr.read().decode(errors="replace")[-300:]
                time.sleep(0.1)
        req = {"model": "x", "messages": [{"role": "system", "content": "Be brief."},
                                          {"role": "user", "content": "Hello there"}],
               "max_tokens": 6, "temperature": 0}
        c = http.client.HTTPConnection("127.0.0.1", port, timeout=120)
        c.request("POST", "/v1/chat/completions", json.dumps(req), {"Content-Type": "application/json"})
        resp = c.getresponse()
        body = resp.read()
        if resp.status != 200:
            return False, "status %d: %s" % (resp.status, body[:200])
        got = json.loads(body.decode("utf-8"))["choices"][0]["message"]["content"]
        if got != want:
            return False, "the answer is %r, --chat gave %r" % (got, want)
        req["stream"] = True
        c = http.client.HTTPConnection("127.0.0.1", port, timeout=120)
        c.request("POST", "/v1/chat/completions", json.dumps(req), {"Content-Type": "application/json"})
        resp = c.getresponse()
        text = ""
        for line in resp.read().decode("utf-8").split("\n"):
            if line.startswith("data: ") and line != "data: [DONE]":
                d = json.loads(line[6:])
                if d.get("choices"):
                    text += d["choices"][0].get("delta", {}).get("content") or ""
        if text != want:
            return False, "the stream is %r, --chat gave %r" % (text, want)
        return True, ""
    finally:
        srv.kill()
        srv.wait()


def main():
    from tokenizers import Tokenizer
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    exe = sys.argv[1]
    port = int(sys.argv[2]) if len(sys.argv) > 2 else 18471
    work = tempfile.mkdtemp()
    fails = 0
    for family, (style, preset, template) in FAMILIES.items():
        tok_path = os.path.join(work, style + ".json")
        if style == "gemma":
            make_gemma_tokenizer(tok_path)
        else:
            subprocess.run([sys.executable, os.path.join(HERE, "tokenizer_check.py"), "--make", style, tok_path],
                           check=True)
        tok = Tokenizer.from_file(tok_path)
        model = os.path.join(work, preset)
        made = subprocess.run([sys.executable, os.path.join(HERE, "hf_model.py"), preset, model,
                               "--vocab", str(tok.get_vocab_size()), "--tokens", "1"], capture_output=True)
        if made.returncode != 0:
            print("FAIL: %s: hf_model.py: %s" % (family, made.stderr.decode(errors="replace")[-300:]))
            fails += 1
            continue
        for messages, system, extra, how in (
                (["Hello", "  How are you?  ", "/clear", "日本の首都は？", "two  spaces\tand a tab"], None, [],
                 "the turns found by the tokenizer's tokens"),
                (["Hi", "/clear", "Again, don't stop"], "You answer in one word.", ["--template", template],
                 "with a system turn and --template " + template)):
            ok, why, n, _ = chat_case(exe, model, tok, tok_path, family, messages, system, extra)
            if ok:
                print("PASS: %s chat, %s: %d tokens ran in the turn format, the text as the library writes it"
                      % (family, how, n))
            else:
                print("FAIL: %s chat, %s: %s" % (family, how, why))
                fails += 1
        # the server gives the answer of the chat
        ok, why, n, replies = chat_case(exe, model, tok, tok_path, family, ["Hello there"], "Be brief.", [])
        want = tok.decode(replies[0], skip_special_tokens=True) if ok and replies else None
        if want is None:
            print("FAIL: %s server: no answer of the chat to compare with (%s)" % (family, why))
            fails += 1
            continue
        ok, why = serve_case(exe, model, tok, tok_path, family, port, [], want)
        if ok:
            print("PASS: %s server: the answer of --chat, whole and as a stream" % family)
        else:
            print("FAIL: %s server: %s" % (family, why))
            fails += 1
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
