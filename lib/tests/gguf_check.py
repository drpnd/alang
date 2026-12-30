#!/usr/bin/env python3
"""Check the reader of GGUF files (lib/llm/gguf.al), and the places of the
tensors of a safetensors file (lib/llm/safetensors.al), with files that are
damaged: a model file comes from somewhere else, and whatever is in it
the program must end with a message and status 1, never with a signal,
and never go on for ever.

  python3 gguf_check.py PROGRAM WORK

PROGRAM is lib/tests/gguf_test.al built.  The files are the header of a
tiny model (its settings, its vocabulary, four tensors) with a part cut
off, counts and lengths set to numbers at the edges of 32 and 64 bits,
and bytes changed.  GGUF_ROUNDS (600) says how many, SEED which.
"""
import os, random, struct, subprocess, sys, time

prog, work = os.path.abspath(sys.argv[1]), sys.argv[2]
rounds = int(os.environ.get('GGUF_ROUNDS', '600'))
seed = int(os.environ.get('SEED', str(int(time.time() * 1000) % 1000000)))
rnd = random.Random(seed)
U8, I8, U16, I16, U32, I32, F32, BOOL, STR, ARR, U64, I64, F64 = range(13)
PACK = {U32: '<I', I32: '<i', F32: '<f', U8: '<B', BOOL: '<B', U64: '<Q'}
fails, count = [], 0

def check(name, cond, info=''):
    global count
    count += 1
    if not cond:
        fails.append(name)
        print('FAIL', name, str(info)[:600])

def text(t):
    b = t.encode()
    return struct.pack('<Q', len(b)) + b

def kv(key, t, val):
    out = text(key) + struct.pack('<I', t)
    if t == STR:
        return out + text(val)
    if t == ARR:
        it, items = val
        out += struct.pack('<IQ', it, len(items))
        return out + b''.join(text(x) if it == STR else struct.pack(PACK[it], x) for x in items)
    return out + struct.pack(PACK[t], val)

# The file of a model of the family arch: version 3, its settings, the
# tensors (name, dimensions, type f32, offset) and their bytes.
def model(arch, layers=2):
    kvs = [
        kv('general.architecture', STR, arch),
        kv('general.alignment', U32, 32),
        kv(arch + '.block_count', U32, layers),
        kv(arch + '.embedding_length', U32, 8),
        kv(arch + '.context_length', U32, 64),
        kv(arch + '.feed_forward_length', ARR, (U32, [16, 16])),
        kv(arch + '.attention.head_count', U32, 2),
        kv(arch + '.attention.head_count_kv', ARR, (U32, [1, 1])),
        kv(arch + '.attention.key_length', U32, 4),
        kv(arch + '.attention.sliding_window', U32, 16),
        kv(arch + '.attention.sliding_window_pattern', ARR, (BOOL, [1, 0])),
        kv(arch + '.attention.layer_norm_rms_epsilon', F32, 1e-6),
        kv('tokenizer.ggml.model', STR, 'gpt2'),
        kv('tokenizer.ggml.tokens', ARR, (STR, ['<pad>', 'a', 'b', 'ab', ' ', '<eos>'])),
        kv('tokenizer.ggml.token_type', ARR, (I32, [3, 1, 1, 1, 1, 3])),
        kv('tokenizer.ggml.merges', ARR, (STR, ['a b'])),
        kv('tokenizer.ggml.scores', ARR, (F32, [0.0, -1.0, -2.0, -3.0, -4.0, 0.0])),
        kv('tokenizer.ggml.eos_token_id', U32, 5),
        kv('tokenizer.ggml.bos_token_id', U32, 0),
    ]
    names = ['token_embd.weight', 'blk.0.attn_q.weight', 'blk.0.attn_norm.weight', 'output_norm.weight']
    tensors, off = b'', 0
    for n in names:
        tensors += text(n) + struct.pack('<IQQIQ', 2, 8, 4, 0, off)
        off += 8 * 4 * 4
    head = b'GGUF' + struct.pack('<IQQ', 3, len(names), len(kvs)) + b''.join(kvs) + tensors
    head += b'\0' * (-len(head) % 32)
    return head, head + bytes(rnd.randrange(256) for _ in range(off))

EDGES = [0, 1, 0xff, 0x7f, 0x80, 0xffff, 0x7fffffff, 0x80000000, 0xffffffff, 0x7fffffffffffffff,
         0x8000000000000000, 0xffffffffffffffff, 0xfffffffffffffff8, 1 << 40, 1 << 48]

def damaged(head, d):
    d = bytearray(d)
    k = rnd.randrange(6)
    if k == 0:
        return bytes(d[:rnd.randrange(0, len(d))])
    for _ in range(rnd.randrange(1, 4)):
        at = rnd.randrange(4, len(head))
        if k <= 2:
            w = rnd.choice([4, 8])
            d[at:at + w] = struct.pack('<Q', rnd.choice(EDGES))[:w]
        elif k == 3:
            d[at] = rnd.randrange(256)
        elif k == 4:
            d[at] ^= 1 << rnd.randrange(8)
        else:
            d[at:at + 1] = bytes(rnd.randrange(256) for _ in range(rnd.randrange(0, 9)))
    return bytes(d)

def run(d):
    p = os.path.join(work, 'gguf_check.gguf')
    open(p, 'wb').write(d)
    try:
        r = subprocess.run([prog, p, '--tokens', '1', '--prompt', '1,2'], capture_output=True, timeout=60)
        return r.returncode, r.stderr.decode('latin-1')
    except subprocess.TimeoutExpired:
        return 'no end', ''

os.makedirs(work, exist_ok=True)
# a list that counts more than 2^63 items took the reader backward, out of
# the file; a number of layers with no end filled the memory
for arch in ('gemma4', 'muse-glimmer'):
    head, d = model(arch)
    one = kv(arch + '.feed_forward_length', ARR, (U32, [16, 16]))
    at = d.find(one) + len(one) - 16
    s, err = run(d[:at] + struct.pack('<Q', 0xfffffffffffffff8) + d[at + 8:])
    check(arch + ': a list of -8 numbers', s == 1 and 'the GGUF file ends inside its header' in err, (s, err))
    one = kv('tokenizer.ggml.merges', ARR, (STR, ['a b']))
    at = d.find(one) + len(one) - 19
    s, err = run(d[:at] + struct.pack('<Q', 0x8000000000000000) + d[at + 8:])
    check(arch + ': a list of -2^63 texts', s == 1 and 'the GGUF file ends inside its header' in err, (s, err))
    head, d = model(arch, layers=0xffffffff)
    s, err = run(d)
    check(arch + ': four thousand million layers', s == 1 and 'a number of layers that no model has' in err, (s, err))

worst = {}
for i in range(rounds):
    head, d = model(rnd.choice(['gemma4', 'muse-glimmer']))
    bad = damaged(head, d)
    s, err = run(bad)
    worst[s] = worst.get(s, 0) + 1
    if s != 1:
        keep = os.path.join(work, 'gguf_check_%d.gguf' % i)
        open(keep, 'wb').write(bad)
        check('damaged file %d (kept as %s)' % (i, keep), False, (s, err[-400:]))
    else:
        check('damaged file', err.startswith('gguf_test: '), err[:200])

# A safetensors file says in its header where the bytes of each tensor
# are: a place outside the file is refused when the file is opened (the
# engine used to read there).
def safetensors(first, last, size=8):
    head = ('{"x":{"dtype":"F32","shape":[2],"data_offsets":[%d,%d]}}' % (first, last)).encode()
    folder = os.path.join(work, 'gguf_check_st')
    os.makedirs(folder, exist_ok=True)
    p = os.path.join(folder, 'model.safetensors')
    open(p, 'wb').write(struct.pack('<Q', len(head)) + head + bytes(size))
    r = subprocess.run([prog, p, '--tokens', '1', '--prompt', '1,2'], capture_output=True, timeout=60)
    os.remove(p)
    return r.returncode, r.stderr.decode('latin-1')

s, err = safetensors(0, 8)
check('safetensors: a tensor in the file', s == 1 and err.startswith('gguf_test: ') and 'outside the safetensors file' not in err, (s, err))
for first, last in ((0, 16), (8, 16), (4096, 4104), (1 << 40, (1 << 40) + 8), (8, 0), (1 << 62, (1 << 62) + 8),
                    (0, 1 << 63), ((1 << 64) - 8, 1 << 64), (99999999999999999999, 99999999999999999999 + 8)):
    s, err = safetensors(first, last)
    check('safetensors: a tensor at %d to %d' % (first, last), s == 1 and 'gguf_test: x: a tensor lies outside the safetensors file' in err, (s, err))
if os.path.isdir(os.path.join(work, 'gguf_check_st')):
    os.rmdir(os.path.join(work, 'gguf_check_st'))

print('gguf: %d checks, %d failed (SEED=%d)' % (count, len(fails), seed))
if not fails and os.path.exists(os.path.join(work, 'gguf_check.gguf')):
    os.remove(os.path.join(work, 'gguf_check.gguf'))
sys.exit(1 if fails else 0)
