#!/usr/bin/env python3
"""BBS signatures (draft-irtf-cfrg-bbs-signatures-14, the ciphersuite
BLS12-381-SHA-256) in plain Python on bls12381_ref.py: a second
implementation for the tests of lib/bbs.al.  It follows the text of the
draft step by step and is slow (a check of a signature or a proof takes
a few seconds).

    keygen(key_material, key_info, key_dst), sk_to_pk(sk)
    sign(sk, pk, header, messages) -> signature (80 bytes)
    verify(pk, signature, header, messages) -> bool
    proof_gen(pk, signature, header, ph, messages, disclosed, rand)
    proof_verify(pk, proof, header, ph, disclosed_messages, disclosed)
    seeded_random_scalars(seed, dst, count), the mock of the vectors

As a program it checks itself against the vectors of the draft
(bbs_vectors.json)."""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bls12381_ref as R

r = R.r
CIPHERSUITE_ID = b'BBS_BLS12381G1_XMD:SHA-256_SSWU_RO_'
API_ID = CIPHERSUITE_ID + b'H2G_HM2S_'
EXPAND_LEN = 48
P1 = R.g1_decompress(bytes.fromhex('a8ce256102840821a3e94ea9025e4662b205762f9776b3a766c872b948f1fd225e7c59698588e70d11406d161b4e28c9'))
BP2 = R.G2


def i2osp(n, k): return n.to_bytes(k, 'big')


def hash_to_scalar(msg, dst):
    return int.from_bytes(R.expand_message_xmd(msg, dst, EXPAND_LEN), 'big') % r


def keygen(key_material, key_info=b'', key_dst=None):
    if key_dst is None: key_dst = API_ID + b'KEYGEN_DST_'
    if len(key_material) < 32 or len(key_info) > 65535: return None
    return hash_to_scalar(key_material + i2osp(len(key_info), 2) + key_info, key_dst)


def sk_to_pk(sk): return R.g2_compress(R.g2_mul(sk, BP2))


def create_generators(count, api_id=API_ID):
    seed_dst = api_id + b'SIG_GENERATOR_SEED_'
    gen_dst = api_id + b'SIG_GENERATOR_DST_'
    v = R.expand_message_xmd(api_id + b'MESSAGE_GENERATOR_SEED', seed_dst, EXPAND_LEN)
    out = []
    for i in range(1, count + 1):
        v = R.expand_message_xmd(v + i2osp(i, 8), seed_dst, EXPAND_LEN)
        out.append(R.hash_to_g1(v, gen_dst))
    return out


def messages_to_scalars(messages, api_id=API_ID):
    return [hash_to_scalar(m, api_id + b'MAP_MSG_TO_SCALAR_AS_HASH_') for m in messages]


def serialize(items):
    """('g1', P), ('g2', Q), ('s', scalar) or ('i', a number of 8 bytes)"""
    out = b''
    for kind, v in items:
        out += {'g1': lambda: R.g1_compress(v), 'g2': lambda: R.g2_compress(v),
                's': lambda: i2osp(v, 32), 'i': lambda: i2osp(v, 8)}[kind]()
    return out


def calculate_domain(pk, generators, header, api_id=API_ID):
    dom = serialize([('i', len(generators) - 1)] + [('g1', g) for g in generators]) + api_id
    return hash_to_scalar(pk + dom + i2osp(len(header), 8) + header, api_id + b'H2S_')


def msm(points, scalars):
    acc = None
    for P, s in zip(points, scalars):
        acc = R.g1_add(acc, R.g1_mul(s % r, P))
    return acc


def core_sign(sk, pk, generators, header, msgs, api_id=API_ID):
    domain = calculate_domain(pk, generators, header, api_id)
    e = hash_to_scalar(serialize([('s', sk)] + [('s', m) for m in msgs] + [('s', domain)]), api_id + b'H2S_')
    B = msm([P1] + generators, [1, domain] + msgs)
    A = R.g1_mul(pow(sk + e, r - 2, r), B)
    return serialize([('g1', A), ('s', e)])


def octets_to_signature(s):
    if len(s) != 80: return None
    try:
        A = R.g1_decompress(s[:48])
    except ValueError:
        return None
    e = int.from_bytes(s[48:], 'big')
    if A is None or e == 0 or e >= r: return None
    return A, e


def octets_to_pubkey(pk):
    try:
        W = R.g2_decompress(pk)
    except ValueError:
        return None
    return W


def core_verify(pk, signature, generators, header, msgs, api_id=API_ID):
    sig = octets_to_signature(signature)
    W = octets_to_pubkey(pk)
    if sig is None or W is None: return False
    A, e = sig
    domain = calculate_domain(pk, generators, header, api_id)
    B = msm([P1] + generators, [1, domain] + msgs)
    return R.pairing_product([(A, W), (R.g1_add(R.g1_mul(e, A), R.g1_neg(B)), BP2)]) == R.GT_ONE


def sign(sk, pk, header, messages, api_id=API_ID):
    return core_sign(sk, pk, create_generators(len(messages) + 1, api_id), header, messages_to_scalars(messages, api_id), api_id)


def verify(pk, signature, header, messages, api_id=API_ID):
    return core_verify(pk, signature, create_generators(len(messages) + 1, api_id), header, messages_to_scalars(messages, api_id), api_id)


def seeded_random_scalars(seed, dst, count):
    v = R.expand_message_xmd(seed, dst, EXPAND_LEN * count)
    return [int.from_bytes(v[i * EXPAND_LEN:(i + 1) * EXPAND_LEN], 'big') % r for i in range(count)]


def challenge(Abar, Bbar, D, T1, T2, domain, disclosed, dmsgs, ph, api_id=API_ID):
    items = [('i', len(disclosed))]
    for i, m in zip(disclosed, dmsgs):
        items += [('i', i), ('s', m)]
    items += [('g1', Abar), ('g1', Bbar), ('g1', D), ('g1', T1), ('g1', T2), ('s', domain)]
    return hash_to_scalar(serialize(items) + i2osp(len(ph), 8) + ph, api_id + b'H2S_')


def core_proof_gen(pk, signature, generators, header, ph, msgs, disclosed, random_scalars, api_id=API_ID, trace=None):
    sig = octets_to_signature(signature)
    if sig is None: return None
    A, e = sig
    L = len(msgs)
    if len(disclosed) > L or any(i < 0 or i >= L for i in disclosed): return None
    undisclosed = [j for j in range(L) if j not in disclosed]
    U = len(undisclosed)
    rs = random_scalars(5 + U)
    r1, r2, et, r1t, r3t = rs[:5]
    mt = rs[5:]
    domain = calculate_domain(pk, generators, header, api_id)
    B = msm([P1] + generators, [1, domain] + msgs)
    D = R.g1_mul(r2, B)
    Abar = R.g1_mul(r1 * r2 % r, A)
    Bbar = msm([D, Abar], [r1, -e % r])
    T1 = msm([Abar, D], [et, r1t])
    T2 = msm([D] + [generators[j + 1] for j in undisclosed], [r3t] + mt)
    c = challenge(Abar, Bbar, D, T1, T2, domain, disclosed, [msgs[i] for i in disclosed], ph, api_id)
    if trace is not None: trace.update(T1=T1, T2=T2, domain=domain, c=c)
    r3 = pow(r2, r - 2, r)
    eh = (et + e * c) % r
    r1h = (r1t - r1 * c) % r
    r3h = (r3t - r3 * c) % r
    mh = [(m + msgs[j] * c) % r for m, j in zip(mt, undisclosed)]
    return serialize([('g1', Abar), ('g1', Bbar), ('g1', D), ('s', eh), ('s', r1h), ('s', r3h)] + [('s', m) for m in mh] + [('s', c)])


def octets_to_proof(proof):
    floor = 3 * 48 + 4 * 32
    if len(proof) < floor or (len(proof) - 3 * 48) % 32: return None
    pts = []
    for i in range(3):
        try:
            P = R.g1_decompress(proof[48 * i:48 * i + 48])
        except ValueError:
            return None
        if P is None: return None
        pts.append(P)
    ss = []
    for k in range(144, len(proof), 32):
        s = int.from_bytes(proof[k:k + 32], 'big')
        if s == 0 or s >= r: return None
        ss.append(s)
    return pts, ss


def core_proof_verify(pk, proof, generators, header, ph, dmsgs, disclosed, api_id=API_ID):
    p = octets_to_proof(proof)
    W = octets_to_pubkey(pk)
    if p is None or W is None: return False
    (Abar, Bbar, D), ss = p
    eh, r1h, r3h = ss[:3]
    commitments, c = ss[3:-1], ss[-1]
    U, Rn = len(commitments), len(disclosed)
    L = U + Rn
    if len(dmsgs) != Rn or any(i < 0 or i >= L for i in disclosed) or list(disclosed) != sorted(set(disclosed)): return False
    if len(generators) != L + 1: return False
    undisclosed = [j for j in range(L) if j not in disclosed]
    domain = calculate_domain(pk, generators, header, api_id)
    T1 = msm([Bbar, Abar, D], [c, eh, r1h])
    Bv = msm([P1, generators[0]] + [generators[i + 1] for i in disclosed], [1, domain] + dmsgs)
    T2 = msm([Bv, D] + [generators[j + 1] for j in undisclosed], [c, r3h] + commitments)
    if challenge(Abar, Bbar, D, T1, T2, domain, disclosed, dmsgs, ph, api_id) != c: return False
    return R.pairing_product([(Abar, W), (Bbar, R.g2_neg(BP2))]) == R.GT_ONE


def proof_gen(pk, signature, header, ph, messages, disclosed, random_scalars, api_id=API_ID, trace=None):
    return core_proof_gen(pk, signature, create_generators(len(messages) + 1, api_id), header, ph,
                          messages_to_scalars(messages, api_id), disclosed, random_scalars, api_id, trace)


def proof_verify(pk, proof, header, ph, disclosed_messages, disclosed, api_id=API_ID):
    if len(proof) < 3 * 48 + 4 * 32: return False
    U = (len(proof) - (3 * 48 + 4 * 32)) // 32
    gens = create_generators(U + len(disclosed) + 1, api_id)
    return core_proof_verify(pk, proof, gens, header, ph, messages_to_scalars(disclosed_messages, api_id), disclosed, api_id)


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    vec = json.load(open(os.path.join(here, 'bbs_vectors.json')))
    fails = 0

    def check(name, ok):
        nonlocal fails
        if not ok:
            fails += 1
            print('FAIL bbs_ref:', name)
    k = vec['keypair']
    sk = keygen(bytes.fromhex(k['key_material']), bytes.fromhex(k['key_info']), bytes.fromhex(k['key_dst']))
    check('KeyGen', sk == int(k['SK'], 16))
    check('SkToPk', sk_to_pk(sk).hex() == k['PK'])
    check('messages to scalars', [hex(x) for x in messages_to_scalars([bytes.fromhex(m) for m in vec['messages']])] == [hex(int(x, 16)) for x in vec['msg_scalars']])
    gens = create_generators(11)
    check('generators', [R.g1_compress(g).hex() for g in gens] == vec['generators'])
    check('hash to scalar', hash_to_scalar(bytes.fromhex(vec['h2s']['msg']), bytes.fromhex(vec['h2s']['dst'])) == int(vec['h2s']['scalar'], 16))
    dst = API_ID + b'MOCK_RANDOM_SCALARS_DST_'
    seed = bytes.fromhex(vec['mock']['SEED'])
    check('mocked random scalars', [hex(x) for x in seeded_random_scalars(seed, dst, 10)] == [hex(int(x, 16)) for x in vec['mock']['scalars']])
    for f in vec['fixtures']:
        msgs = [bytes.fromhex(f[f'm_{i}']) for i in range(1, 11) if f'm_{i}' in f]
        if 'proof' in f:
            disclosed = json.loads(f['revealed_indexes'])
            pk = bytes.fromhex(f['public_key'])
            sig = bytes.fromhex(f['signature'])
            hd, ph = bytes.fromhex(f['header']), bytes.fromhex(f['presentation_header'])
            pr = proof_gen(pk, sig, hd, ph, msgs, disclosed, lambda n: seeded_random_scalars(seed, dst, n))
            check(f['title'] + ': ProofGen', pr is not None and pr.hex() == f['proof'])
            check(f['title'] + ': ProofVerify', proof_verify(pk, bytes.fromhex(f['proof']), hd, ph, [msgs[i] for i in disclosed], disclosed))
        else:
            sk = int(f['SK'], 16)
            pk = bytes.fromhex(f['PK'])
            hd = bytes.fromhex(f['header'])
            valid = f.get('valid', 'true') != 'false'
            if valid:
                check(f['title'] + ': Sign', sign(sk, pk, hd, msgs).hex() == f['signature'])
            check(f['title'] + ': Verify', verify(pk, bytes.fromhex(f['signature']), hd, msgs) == valid)
    if fails: sys.exit(1)
    print('bbs_ref: ok')


if __name__ == '__main__':
    main()
