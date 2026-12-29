#!/usr/bin/env python3
"""The turns of a chat (lib/llm/turns.al) and the server on tiny models,
against the tokenizers library.

    python3 lib/llm/tests/chat_check.py PROGRAM [PORT]
    python3 lib/llm/tests/chat_check.py PROGRAM PORT --back [OPTIONS...]

For the families GLM, Qwen (ChatML), Qwen 3.5, Llama 3, Gemma 4 12B and
Muse Glimmer, PROGRAM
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
    Qwen 3.5 the same with <think>\\n at the start of an answer
    Llama 3  <|begin_of_text|><|start_header_id|>system<|end_header_id|>\\n\\n
             {system}<|eot_id|><|start_header_id|>user<|end_header_id|>\\n\\n
             {message}<|eot_id|><|start_header_id|>assistant<|end_header_id|>\\n\\n...
    Gemma 4 12B  <bos><|turn>system\\n{system}<turn|>\\n<|turn>user\\n{message}<turn|>\\n
             <|turn>model\\n<|channel>thought\\n<channel|>{answer}<turn|>\\n...
             (the empty channel of thoughts is the 12B's; test_chat.py has
             the turns of E2B and E4B)
    Muse Glimmer  <|begin_of_text|><|start|>system<|message|>{the template's
             system block, with {system} and the date of --date}<|eot|>
             <|start|>user<|message|>{message}<|eot|><|start|>assistant{answer}
             <|eot|>...  (the chat writes <|start|>, <|message|> and <|eom|>
             of an answer as their text)

/clear must start again, and the text written must be the library's text
of the answer's tokens.  Then PROGRAM --serve answers a request for chat
completions on each model: the answer must be the text of the tokens that
--chat gives for the same messages (both take the token with the largest
logit), whole and as a stream.  For Qwen 3.5, whose layers of linear
attention keep a state instead of the keys and values of every position,
and for Gemma 4 12B, whose local layers keep only the last positions of
their window of 8 (lib/llm/cache.al), one server answers requests that
share less and less of their start with the one before, and a
conversation that goes on (with an answer whose thoughts its template
leaves out), each as a server that starts afresh answers it alone: the
server goes back to where a request parts from the last one
(lib/llm/states.al).  With --back only that, with the options that
follow it given to every server (--backend mlx: the engine on the GPU);
a family that the engine refuses (--backend cuda has no linear
attention) is left out, with a line that says so.

Needs python3 with torch, transformers and tokenizers.
"""
import http.client
import atexit, shutil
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
    "Qwen 3.5": ("qwen35", "qwen3.5", "chatml"),
    "Llama 3": ("llama3", "llama3", "llama3"),
    "Gemma 4 12B": ("gemma", "gemma4-12b", "gemma4"),
    "Muse Glimmer": ("gpt4o", "muse-glimmer", "muse"),
}

# the options every run of a family gets
OPTIONS = {"Muse Glimmer": ["--date", "2026-12-29"]}

# the special tokens a family's answers write as their text
SHOWN = {"Muse Glimmer": ("<|start|>", "<|message|>", "<|eom|>")}

MUSE_SYSTEM = ("You are an open source large language model trained by Meta Superintelligence Labs\n\n"
               "Knowledge cutoff: 2026-02-28.\n\nCurrent date: 2026-12-29.")
MUSE_RECIPIENTS = (
    'Use the appropriate recipient for each message:\n\n- "self": private reasoning and tool planning.\n'
    '- "commentary": user-visible intermediate updates while the assistant will continue working, including '
    'messages sent to the user before or between tool calls.\n- "user": messages that end the assistant turn, '
    'such as a completed response or clarification question that waits for the user\'s reply; do not use for '
    'pre-tool updates or partial responses.\n\n# Valid recipients: "self", "commentary", "user".')


# what an answer starts with after the turn's head
THINK = {"Qwen 3.5": "<think>\n"}

# the families whose servers go back to a slot (lib/llm/states.al): linear
# attention, and windows whose caches keep only their last positions
BACK = ("Qwen 3.5", "Gemma 4 12B")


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


def decode(tok, family, ids):
    """The text of an answer's tokens as the library writes it."""
    shown = {tok.token_to_id(t) for t in SHOWN.get(family, ())}
    out, run = "", []
    for i in ids + [None]:
        if i is None or i in shown:
            out += tok.decode(run, skip_special_tokens=True)
            run = []
            if i is not None:
                out += tok.id_to_token(i)
        else:
            run.append(i)
    return out


def first_turn(family, system, text):
    if family == "Muse Glimmer":
        block = MUSE_SYSTEM + ("\n\n" + system if system else "") + "\n\nReasoning strength: 512.\n\n" + MUSE_RECIPIENTS
        return ("<|begin_of_text|><|start|>system<|message|>" + block + "<|eot|><|start|>user<|message|>" + text
                + "<|eot|><|start|>assistant")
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
    if family in ("Qwen", "Qwen 3.5"):
        head = ""
        if system:
            head = "<|im_start|>system\n" + system + "<|im_end|>\n"
        return head + "<|im_start|>user\n" + text + "<|im_end|>\n<|im_start|>assistant\n" + THINK.get(family, "")
    head = "<|begin_of_text|>"
    if system:
        head += "<|start_header_id|>system<|end_header_id|>\n\n" + system + "<|eot_id|>"
    return (head + "<|start_header_id|>user<|end_header_id|>\n\n" + text
            + "<|eot_id|><|start_header_id|>assistant<|end_header_id|>\n\n")


def next_turn(family, text):
    if family == "Muse Glimmer":
        return "<|eot|><|start|>user<|message|>" + text + "<|eot|><|start|>assistant"
    if family == "Gemma 4 12B":
        return "<turn|>\n<|turn>user\n" + text + "<turn|>\n<|turn>model\n<|channel>thought\n<channel|>"
    if family == "GLM":
        return "<|user|>" + text + "<|assistant|><think>"
    if family in ("Qwen", "Qwen 3.5"):
        return "<|im_end|>\n<|im_start|>user\n" + text + "<|im_end|>\n<|im_start|>assistant\n" + THINK.get(family, "")
    return ("<|eot_id|><|start_header_id|>user<|end_header_id|>\n\n" + text
            + "<|eot_id|><|start_header_id|>assistant<|end_header_id|>\n\n")


def chat_case(exe, model, tok, tok_path, family, messages, system, extra):
    reply_max = 6
    args = [exe, model, "--chat", "--tokenizer", tok_path, "--trace", "--reply", str(reply_max),
            "--workers", "2", "--bf16"] + OPTIONS.get(family, []) + extra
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
        want_out += decode(tok, family, reply).encode("utf-8") + b"\n"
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
            "--reply", "6"] + OPTIONS.get(family, []) + extra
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


def server_answers(exe, model, tok_path, port, extra, requests):
    """The answers (greedy, 6 tokens at most) of one server to the
    requests, one after the other; or a text that says what failed."""
    args = [exe, model, "--serve", "--port", str(port), "--tokenizer", tok_path, "--workers", "2", "--bf16",
            "--reply", "6"] + extra
    srv = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    try:
        for _ in range(100):
            try:
                c = http.client.HTTPConnection("127.0.0.1", port, timeout=60)
                c.request("GET", "/v1/models")
                c.getresponse().read()
                break
            except OSError:
                if srv.poll() is not None:
                    return "the server ended: " + srv.stderr.read().decode(errors="replace")[-300:]
                time.sleep(0.1)
        out = []
        for messages in requests:
            req = {"model": "x", "messages": messages, "max_tokens": 6, "temperature": 0}
            c = http.client.HTTPConnection("127.0.0.1", port, timeout=120)
            c.request("POST", "/v1/chat/completions", json.dumps(req), {"Content-Type": "application/json"})
            resp = c.getresponse()
            body = resp.read()
            if resp.status != 200:
                return "status %d: %s" % (resp.status, body[:200])
            out.append(json.loads(body.decode("utf-8"))["choices"][0]["message"]["content"])
        return out
    finally:
        srv.kill()
        srv.wait()


def back_case(exe, model, tok_path, port, extra):
    """Requests that share less and less with the one before, and a
    conversation that goes on: one server must answer each as a server
    that starts afresh answers it alone."""
    sys_m = {"role": "system", "content": "Be brief."}
    a = [sys_m, {"role": "user", "content": "Hello there, how are you today?"}]
    b = [sys_m, {"role": "user", "content": "Hello there, who are you?"}]
    c = [sys_m, {"role": "user", "content": "Tell me a story."}]
    reqs = [a, b, a, c, b]
    together = server_answers(exe, model, tok_path, port, extra, reqs)
    if isinstance(together, str):
        return False, together
    # a conversation that goes on from the last answer, which comes back
    # with thoughts before it
    d = b + [{"role": "assistant", "content": "I think so.\n</think>\n\n" + together[-1]},
             {"role": "user", "content": "And then?"}]
    more = server_answers(exe, model, tok_path, port, extra, reqs + [d])
    if isinstance(more, str):
        return False, more
    alone = []
    for r in reqs + [d]:
        one = server_answers(exe, model, tok_path, port, extra, [r])
        if isinstance(one, str):
            return False, one
        alone += one
    if more != alone:
        return False, "one server answered %r, each alone %r" % (more, alone)
    return True, "%d requests" % len(alone)


def main():
    from tokenizers import Tokenizer
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    exe = sys.argv[1]
    port = int(sys.argv[2]) if len(sys.argv) > 2 else 18471
    work = tempfile.mkdtemp()
    atexit.register(shutil.rmtree, work, ignore_errors=True)
    fails = 0
    if len(sys.argv) > 3 and sys.argv[3] == "--back":
        extra = sys.argv[4:]
        for family in BACK:
            style, preset, _ = FAMILIES[family]
            tok_path = os.path.join(work, style + ".json")
            if style == "gemma":
                make_gemma_tokenizer(tok_path)
            else:
                subprocess.run([sys.executable, os.path.join(HERE, "tokenizer_check.py"), "--make", style,
                                tok_path], check=True)
            model = os.path.join(work, preset)
            made = subprocess.run([sys.executable, os.path.join(HERE, "hf_model.py"), preset, model, "--f32",
                                   "--vocab", str(Tokenizer.from_file(tok_path).get_vocab_size()), "--tokens", "1"],
                                  capture_output=True)
            if made.returncode != 0:
                print("FAIL: %s: hf_model.py: %s" % (family, made.stderr.decode(errors="replace")[-300:]))
                fails += 1
                continue
            for more in ([], ["--batch", "4"]):
                ok, why = back_case(exe, model, tok_path, port, extra + more)
                if not ok and "--backend cpu" in why:
                    print("SKIP: %s server %s: %s" % (family, " ".join(extra + more), why))
                    break
                if ok:
                    print("PASS: %s server %s: requests that part from the one before at other places, "
                          "and a conversation, answered as alone (%s)" % (family, " ".join(extra + more), why))
                else:
                    print("FAIL: %s server %s: %s" % (family, " ".join(extra + more), why))
                    fails += 1
        return 1 if fails else 0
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
        want = decode(tok, family, replies[0]) if ok and replies else None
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
        if family in BACK:
            extras = [[], ["--batch", "4"]]
            if family == "Qwen 3.5":
                extras.append(["--think", "off"])
            for extra in extras:
                ok, why = back_case(exe, model, tok_path, port, extra)
                if ok:
                    print("PASS: %s server %s: requests that part from the one before at other places, "
                          "and a conversation, answered as alone (%s)" % (family, " ".join(extra), why))
                else:
                    print("FAIL: %s server %s: %s" % (family, " ".join(extra), why))
                    fails += 1
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
