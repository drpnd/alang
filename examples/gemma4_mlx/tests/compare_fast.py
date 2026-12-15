#!/usr/bin/env python3
"""Compare the MLX bridge with gemma4_fast, the CPU engine, token by token.

    python3 examples/gemma4_mlx/tests/compare_fast.py MODEL GEMMA4_FAST [--lib LIB]

MODEL is a model.safetensors (or its folder, or a Hugging Face id in the
cache), GEMMA4_FAST the program that examples/gemma4_cpu/fast/build.sh
makes.  Both engines read a prompt of about 800 tokens, longer than the
sliding window of 512, and give the greedy token after each position
(gemma4_fast --bf16 --trace).  gemma4_fast computes in f32 and has been
checked against transformers; the bridge multiplies bf16 vectors, so a
few positions where the two best tokens are nearly tied may differ.
A wrong rotation or window would change many positions past the first
few hundred.

Prints the share of positions that agree and passes when at least 98%
do and every difference is a near tie (the bridge's best logit within
0.5 of gemma4_fast's best).
"""
import argparse
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
from bridge import DEFAULT_LIB, Bridge  # noqa: E402

TEXT = """<bos><|turn>user
Read this and answer the questions after it.

The history of computing is longer than the history of computing hardware and
modern computing technology and includes the history of methods intended for
pen and paper or for chalk and slate, with or without the aid of tables.
Digital computing is intimately tied to the representation of numbers. But long
before abstractions like the number arose, there were mathematical concepts to
serve the purposes of civilization. These concepts are implicit in concrete
practices such as one-to-one correspondence, the basis of counting, and
comparison to a standard, used for measurement.

The earliest known tool for use in computation was the abacus, and it was
thought to have been invented in Babylon circa between 2700 and 2300 BC. Its
original style of usage was by lines drawn in sand with pebbles. Abaci of a
more modern design are still used as calculation tools today. Several analog
computers were constructed in ancient and medieval times to perform
astronomical calculations. These include the astrolabe and Antikythera
mechanism from the Hellenistic world. In Roman Egypt, Hero of Alexandria made
mechanical devices including automata and a programmable cart.

計算の歴史は、計算機のハードウェアの歴史よりも長い。数を表すことと計算とは深く結び
ついている。そろばんは古くから使われてきた計算の道具で、今でも学校で教えられて
いる。日本では江戸時代に和算が発展し、関孝和は行列式に相当する考え方を示した。

In 1642, while still a teenager, Blaise Pascal started some pioneering work on
calculating machines and after three years of effort and 50 prototypes he
invented a mechanical calculator. He built twenty of these machines in the
following ten years. Gottfried Wilhelm von Leibniz invented the stepped
reckoner and his famous stepped drum mechanism around 1672. He attempted to
create a machine that could be used not only for addition and subtraction but
would utilise a moveable carriage to enable long multiplication and division.
Leibniz once said "It is unworthy of excellent men to lose hours like slaves in
the labour of calculation which could safely be relegated to anyone else if
machines were used." However, Leibniz did not incorporate a fully successful
carry mechanism. Leibniz also described the binary numeral system, a central
ingredient of all modern computers.

Charles Babbage, an English mechanical engineer and polymath, originated the
concept of a programmable computer. Considered the "father of the computer", he
conceptualized and invented the first mechanical computer in the early 19th
century. After working on his revolutionary difference engine, designed to aid
in navigational calculations, in 1833 he realized that a much more general
design, an Analytical Engine, was possible. The input of programs and data was
to be provided to the machine via punched cards, a method being used at the
time to direct mechanical looms such as the Jacquard loom. For output, the
machine would have a printer, a curve plotter and a bell. The machine would
also be able to punch numbers onto cards to be read in later. It employed
ordinary base-10 fixed-point arithmetic.

Ada Lovelace translated and expanded a description of the Analytical Engine by
Luigi Federico Menabrea. Her notes include what is often called the first
computer program: a method for computing Bernoulli numbers with the engine.

1. Who invented the stepped reckoner?
2. What did Babbage want to read programs from?
3. Which number system did Leibniz describe?
4. そろばんについて一文で説明してください。
5. Summarize the text in three sentences.<turn|>
<|turn>model
"""


def run_fast(fast, model, ids):
    cmd = [fast, model, "--bf16", "--trace", "--tokens", "1", "--max-pos",
           str(len(ids) + 64), "--prompt", ",".join(map(str, ids))]
    res = subprocess.run(cmd, capture_output=True, text=True, check=True)
    out, top = {}, {}
    for line in res.stdout.splitlines():
        w = line.split()
        if len(w) == 8 and w[0] == "pos":
            p = int(w[1])
            out[p], top[p] = int(w[5]), int(w[7])
    return [out[p] for p in range(len(ids))], [top[p] for p in range(len(ids))]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("model")
    ap.add_argument("fast")
    ap.add_argument("--lib", default=DEFAULT_LIB)
    args = ap.parse_args()

    b = Bridge(args.lib)
    b.load(args.model, 2048)
    ids = b.tokenize(TEXT)
    print(f"{len(ids)} tokens")
    mine, mine_top = b.forward_all(ids, 0)
    b.unload()  # gemma4_fast needs the memory
    path = args.model
    if os.path.isdir(path):
        path = os.path.join(path, "model.safetensors")
    elif not os.path.exists(path):
        hub = os.environ.get("HF_HUB_CACHE") or os.path.join(
            os.environ.get("HF_HOME", os.path.expanduser("~/.cache/huggingface")), "hub")
        snaps = os.path.join(hub, "models--" + path.replace("/", "--"), "snapshots")
        path = os.path.join(snaps, sorted(os.listdir(snaps))[0], "model.safetensors")
    ref, ref_top = run_fast(args.fast, path, ids)

    diff = [p for p in range(len(ids)) if mine[p] != ref[p]]
    agree = 1 - len(diff) / len(ids)
    print(f"{len(ids) - len(diff)} of {len(ids)} positions agree ({agree:.1%})")
    worst = 0.0
    for p in diff:
        gap = abs(mine_top[p] - ref_top[p]) / 1e6
        worst = max(worst, gap)
        print(f"  pos {p}: bridge {mine[p]} ({mine_top[p] / 1e6:.3f}),"
              f" gemma4_fast {ref[p]} ({ref_top[p] / 1e6:.3f})")
    same = [abs(mine_top[p] - ref_top[p]) / 1e6 for p in range(len(ids)) if p not in diff]
    print(f"best logits where they agree: mean |difference| {sum(same) / len(same):.4f},"
          f" largest {max(same):.4f}")
    ok = agree >= 0.98 and worst < 0.5
    print("PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
