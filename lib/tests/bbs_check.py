#!/usr/bin/env python3
"""Check lib/bbs.al against every vector of draft-irtf-cfrg-bbs-signatures-14
for the ciphersuite BLS12-381-SHA-256 (bbs_vectors.json: the key pair, the
scalars of the messages, signatures that hold and those that must fail,
proofs made with the mocked random scalars, byte for byte, and their
check) and against a second implementation in Python (bbs_ref.py) on other
messages; and that proofs are refused when the presentation header, a
shown message, an index or the signer's key is another, or the bytes are
broken; and the opening for proofs beside a BBS proof (a chosen m~ gives
the response m~ + m c).

    bbs_check.py PROGRAM [ARGUMENTS OF A RUNNER...]

BBS_TIMES=1 also prints the times of the operations for 5 and 10
messages."""
import json, os, random, subprocess, sys
here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
import bbs_ref as B
import bls12381_ref as R

cmd = sys.argv[1:]
fails = count = 0
h = lambda b: b.hex() if b else '-'


def check(name, ok, more=''):
    global fails, count
    count += 1
    if not ok:
        fails += 1
        print(f'FAIL bbs: {name} {more}')


def run(lines, timeout=1800):
    p = subprocess.run(cmd, input='\n'.join(lines) + '\n', capture_output=True, text=True, timeout=timeout)
    if p.returncode != 0:
        print(p.stderr[-2000:])
    return p.stdout.split('\n')[:-1]


vec = json.load(open(os.path.join(here, 'bbs_vectors.json')))
asks, want, names = [], [], []


def ask(line, w, name):
    asks.append(line)
    want.append(w)
    names.append(name)


def msgs_of(f):
    return [bytes.fromhex(f[f'm_{i}']) for i in range(1, 11) if f'm_{i}' in f]


k = vec['keypair']
ask(f"keygen {k['key_material']} {k['key_info']} {k['key_dst']}", k['SK'][2:], 'KeyGen of the draft')
ask(f"keygen {k['key_material']} {k['key_info']} -", k['SK'][2:], 'KeyGen with the default domain')
ask(f"keygen {k['key_material'][:62]} - -", '-1', 'KeyGen refuses material of 31 bytes')
ask(f"pk {k['SK'][2:]}", k['PK'], 'SkToPk of the draft')
for m, s in zip(vec['messages'], vec['msg_scalars']):
    ask(f'msg {h(bytes.fromhex(m))}', s[2:].rjust(64, '0'), 'the scalar of a message of the draft')
mock_dst = B.API_ID + b'MOCK_RANDOM_SCALARS_DST_'
seed = bytes.fromhex(vec['mock']['SEED'])
for f in vec['fixtures']:
    msgs = msgs_of(f)
    ml = ' '.join(h(m) for m in msgs)
    if 'proof' in f:
        shown = json.loads(f['revealed_indexes'])
        u = len(msgs) - len(shown)
        rand = R.expand_message_xmd(seed, mock_dst, 48 * (5 + u))
        sh = ','.join(str(i) for i in shown) or '-'
        ask(f"prove {f['public_key']} {f['signature']} {h(bytes.fromhex(f['header']))} {h(bytes.fromhex(f['presentation_header']))} {rand.hex()} {sh} {ml}",
            f['proof'], f['title'] + ': ProofGen')
        dl = ' '.join(h(msgs[i]) for i in shown)
        ask(f"pverify {f['public_key']} {f['proof']} {h(bytes.fromhex(f['header']))} {h(bytes.fromhex(f['presentation_header']))} {sh} {dl}",
            '1', f['title'] + ': ProofVerify')
        # refused: another ph, a shown message changed, an index moved, another key
        hd, ph = h(bytes.fromhex(f['header'])), h(bytes.fromhex(f['presentation_header']))
        ask(f"pverify {f['public_key']} {f['proof']} {hd} {h(b'another')} {sh} {dl}", '0', f['title'] + ': another presentation header')
        if shown:
            bad = list(msgs[i] for i in shown)
            bad[0] = bad[0] + b'!'
            ask(f"pverify {f['public_key']} {f['proof']} {hd} {ph} {sh} {' '.join(h(m) for m in bad)}", '0', f['title'] + ': a shown message changed')
            if u > 0:
                moved = [i for i in range(len(msgs)) if i not in shown][:1] + shown[1:]
                moved = sorted(moved)
                ask(f"pverify {f['public_key']} {f['proof']} {hd} {ph} {','.join(map(str, moved))} {' '.join(h(msgs[i]) for i in moved)}",
                    '0', f['title'] + ': an index moved')
        ask(f"pverify {B.sk_to_pk(12345).hex()} {f['proof']} {hd} {ph} {sh} {dl}", '0', f['title'] + ': the key of another signer')
        pr = bytearray(bytes.fromhex(f['proof']))
        pr[150] ^= 1
        ask(f"pverify {f['public_key']} {pr.hex()} {hd} {ph} {sh} {dl}", '0', f['title'] + ': a response changed')
        ask(f"pverify {f['public_key']} {f['proof'][:-2]} {hd} {ph} {sh} {dl}", '0', f['title'] + ': a byte short')
        big = bytes.fromhex(f['proof'][:288]) + (R.r).to_bytes(32, 'big') + bytes.fromhex(f['proof'][352:])
        ask(f"pverify {f['public_key']} {big.hex()} {hd} {ph} {sh} {dl}", '0', f['title'] + ': a scalar not below r')
    else:
        valid = f.get('valid', 'true') != 'false'
        hd = h(bytes.fromhex(f['header']))
        if valid:
            ask(f"sign {f['SK'][2:]} {f['PK']} {hd} {ml}", f['signature'], f['title'] + ': Sign')
        ask(f"verify {f['PK']} {f['signature']} {hd} {ml}", '1' if valid else '0', f['title'] + ': Verify')

# against the reference: other keys, messages, headers, proofs with random scalars
rnd = random.Random(14)
rb = lambda n: bytes(rnd.randrange(256) for _ in range(n))
cases = []
for L in (1, 3, 6):
    sk = B.keygen(rb(32), rb(rnd.randrange(20)))
    pk = B.sk_to_pk(sk)
    msgs = [rb(rnd.choice((0, 1, 7, 32, 100))) for _ in range(L)]
    hd, ph = rb(rnd.choice((0, 16))), rb(rnd.choice((0, 32)))
    sig = B.sign(sk, pk, hd, msgs)
    shown = sorted(rnd.sample(range(L), rnd.randrange(L + 1)))
    u = L - len(shown)
    rand = rb(48 * (5 + u))
    rs = [int.from_bytes(rand[48 * i:48 * i + 48], 'big') % R.r for i in range(5 + u)]
    trace = {}
    proof = B.proof_gen(pk, sig, hd, ph, msgs, shown, lambda n: rs, trace=trace)
    ml = ' '.join(h(m) for m in msgs)
    sh = ','.join(map(str, shown)) or '-'
    ask(f'sign {sk.to_bytes(32, "big").hex()} {pk.hex()} {h(hd)} {ml}', sig.hex(), f'Sign of {L} messages, as the reference')
    ask(f'verify {pk.hex()} {sig.hex()} {h(hd)} {ml}', '1', f'Verify of {L} messages')
    ask(f'verify {pk.hex()} {sig.hex()} {h(hd + b"x")} {ml}', '0', f'Verify with another header')
    ask(f'prove {pk.hex()} {sig.hex()} {h(hd)} {h(ph)} {rand.hex()} {sh} {ml}', proof.hex(), f'ProofGen of {L} messages, {len(shown)} shown, as the reference')
    ask(f'pverify {pk.hex()} {proof.hex()} {h(hd)} {h(ph)} {sh} {" ".join(h(msgs[i]) for i in shown)}', '1', f'ProofVerify of {L} messages')
    # the opening: the response of the first hidden message is m~ + m c
    if u:
        j = [i for i in range(L) if i not in shown][0]
        m = B.messages_to_scalars([msgs[j]])[0]
        resp = int.from_bytes(proof[240:272], 'big')
        c = int.from_bytes(proof[-32:], 'big')
        check(f'the response of a hidden message is m~ + m c ({L} messages)', resp == (rs[5] + m * c) % R.r and c == trace['c'])
# a proof without rand, from the system's random bytes, holds and differs each time
sk = 7 ** 50 % R.r
pk = B.sk_to_pk(sk)
msgs = [b'a', b'bb', b'ccc']
sig = B.sign(sk, pk, b'h', msgs)
for _ in range(2):
    ask(f'prove {pk.hex()} {sig.hex()} {h(b"h")} {h(b"p")} - 1 {" ".join(h(m) for m in msgs)}', None, 'ProofGen with random bytes of the system')
ask(f'prove {pk.hex()} {sig.hex()} {h(b"h")} {h(b"p")} - 3 {" ".join(h(m) for m in msgs)}', '-1', 'ProofGen refuses an index out of range')
ask(f'prove {pk.hex()} {sig.hex()} {h(b"h")} {h(b"p")} - 1,1 {" ".join(h(m) for m in msgs)}', '-1', 'ProofGen refuses an index twice')
ask(f'prove {pk.hex()} {sig.hex()} {h(b"h")} {h(b"p")} {h(bytes(47))} 1 {" ".join(h(m) for m in msgs)}', '-1', 'ProofGen refuses rand of the wrong length')
ask(f'verify {pk.hex()} {sig.hex()[:-2]} {h(b"h")} {" ".join(h(m) for m in msgs)}', '0', 'Verify refuses a short signature')

out = run(asks)
check('as many answers', len(out) == len(asks), f'{len(out)} {len(asks)}')
randp = []
for a, w, name in zip(out, want, names):
    if w is None:
        randp.append(a)
        continue
    check(name, a == w, f'\n  got  {a[:100]}\n  want {w[:100]}')
if len(randp) == 2:
    check('two proofs of random bytes differ', randp[0] != randp[1] and len(randp[0]) == 2 * (144 + 32 * 6))
    for p in randp:
        check('a proof of random bytes holds', B.proof_verify(pk, bytes.fromhex(p), b'h', b'p', [msgs[1]], [1]))
if os.environ.get('BBS_TIMES') == '1':
    for L in (5, 10):
        print(f'bbs, {L} messages:', run([f'time {L}'])[0])
if fails:
    print(f'{fails} of {count} checks of lib/bbs.al failed')
    sys.exit(1)
print(f'bbs: {count} checks passed')
