#!/bin/bash
# One graph over this machine and another one of another system (DAEMON.md,
# "Hosts that fit"): a hub here, a daemon there, reached through ssh.
#
#   bash dfvm/daemon/tests/mixed.sh SSH_HOST [PORT]     (PORT 18620)
#
# The other machine needs nothing but ssh and a folder for the run
# (~/.alang-mixed, removed at the end): the script builds dfvmd and dfvm-as
# for its system and processor (uname there), copies them, starts the
# daemon on 127.0.0.1:PORT there and a tunnel to it from PORT here, and a
# hub here on PORT + 1.  The graph is dfvm/daemon/tests/mixed.al: on_linux
# needs Linux, on_mac macOS, on_x86 x86-64 on a group of both machines.
# Run it on a Mac with a Linux machine x86-64 (on_mac and on_linux each
# where it fits, the Mac left out of the group), and the other way round
# the hub refuses what does not fit.  ALANG_COMPILER and DFVM_AS name the
# tools of this machine, as for the other tests.
set -uo pipefail

HOST="${1:?usage: mixed.sh SSH_HOST [PORT]}"
PORT="${2:-18620}"
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
WORK="$(mktemp -d)"
FAR=.alang-mixed
TUNNEL=
HUB=
fails=0

stop() {
    [ -z "$HUB" ] || kill "$HUB" 2> /dev/null
    [ -z "$TUNNEL" ] || kill "$TUNNEL" 2> /dev/null
    ssh -o BatchMode=yes "$HOST" "[ -f ~/$FAR/pid ] && kill \$(cat ~/$FAR/pid); rm -rf ~/$FAR" > /dev/null 2>&1
    rm -rf "$WORK"
}
trap stop EXIT

. "$ROOT/selfhost/tests/common.sh"
use_compiler && use_dfvm_as "$WORK" || { echo "mixed.sh: no tools (ALANG_COMPILER, DFVM_AS)"; exit 1; }
cd "$ROOT" || exit 1
export ALANG_COMPILER="$COMPILER" DFVM_AS

# the tools of both machines
read -r os cpu < <(ssh -o BatchMode=yes "$HOST" 'uname -s; uname -m' | tr '\n' ' ')
case "$os" in Linux) target=linux ;; FreeBSD) target=freebsd ;; Darwin) target=macos ;; *) echo "mixed.sh: $os?"; exit 1 ;; esac
case "$cpu" in x86_64|amd64) proc=--x86-64 ;; *) proc=--aarch64 ;; esac
bash dfvm/daemon/build.sh "$WORK/here" > "$WORK/log" 2>&1 || { cat "$WORK/log"; exit 1; }
bash dfvm/daemon/build.sh "$WORK/far" --target=$target $proc > "$WORK/log" 2>&1 || { cat "$WORK/log"; exit 1; }
compile_asm dfvm/daemon/tests/mixed.al "$WORK/mixed.dfasm" "$WORK/log" || { cat "$WORK/log"; exit 1; }

# the daemon there, and the tunnel to it
ssh -o BatchMode=yes "$HOST" "mkdir -p ~/$FAR" || exit 1
scp -q "$WORK/far/dfvmd" "$WORK/far/dfvm-as" "$HOST:$FAR/" || exit 1
# (ssh -f keeps its output open: none for it, or a pipe after the
# script would wait for it)
ssh -o BatchMode=yes -f "$HOST" "cd ~/$FAR || exit 1; ALANG_STORE=\$HOME/$FAR/store nohup ./dfvmd --dir \$HOME/$FAR/home --port $PORT --has far > log 2>&1 < /dev/null & echo \$! > ~/$FAR/pid" > /dev/null 2>&1
for _ in $(seq 50); do
    TOKEN="$(ssh -o BatchMode=yes "$HOST" "cat ~/$FAR/home/token 2> /dev/null")"
    [ -n "$TOKEN" ] && break
    sleep 0.2
done
ssh -o BatchMode=yes -N -L "$PORT:127.0.0.1:$PORT" "$HOST" > /dev/null 2>&1 &
TUNNEL=$!
ALANG_STORE="$WORK/store" "$WORK/here/dfvmd" --dir "$WORK/home" --port $((PORT + 1)) 2> "$WORK/hub.log" &
HUB=$!
for _ in $(seq 50); do
    [ -s "$WORK/home/token" ] && curl -s "http://127.0.0.1:$PORT/v1" > /dev/null && break
    sleep 0.2
done

python3 - "$WORK" "$PORT" "$TOKEN" "$os" "$cpu" << 'EOF' || fails=1
import json, sys, urllib.request
work, port, token, os_, cpu = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5]
hub_token = open(f'{work}/home/token').read().strip()
far = {'url': f'http://127.0.0.1:{port}', 'token': token}
fails = []

def ask(path, body=None, tok=hub_token, p=port + 1):
    r = urllib.request.Request(f'http://127.0.0.1:{p}{path}', data=body, headers={'Authorization': f'Bearer {tok}'})
    try:
        with urllib.request.urlopen(r, timeout=120) as f:
            return f.status, f.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()

def check(name, cond, info=''):
    print(('PASS' if cond else 'FAIL') + ': ' + name + ('' if cond else ' ' + str(info)[:600]))
    if not cond:
        fails.append(name)

def graph(hosts):
    st, d = ask(f'/v1/programs/{prog}/graph', json.dumps({'hosts': hosts, 'seconds': 60}).encode())
    return [json.loads(l) for l in d.decode().splitlines() if l]

about = json.loads(ask('/v1', tok=token, p=port)[1])
check('the other daemon says what it has', about['has'][:2] == [os_.lower().replace('darwin', 'macos'), cpu.replace('amd64', 'x86_64')] and 'far' in about['has'], about)
here = json.loads(ask('/v1')[1])
prog = json.loads(ask('/v1/programs', open(f'{work}/mixed.dfasm', 'rb').read())[1])['id']
lin, mac = ('far', 'here') if os_ == 'Linux' else ('here', 'far')
place = lambda w: far if w == 'far' else 'here'
want = sorted(str((2 * i + 1) * 3) for i in range(10))
x86_far = cpu in ('x86_64', 'amd64')

# each node where it fits; the group keeps the hosts with x86-64
if os_ == 'Linux' and here['system'] == 'macos':
    lines = graph({'lin': far, 'mac': 'here', 'both': ['here', far]})
    end = lines[-1]
    out = [l for l in lines if 'out' in l]
    said = {l['host'].split('+')[-1]: l['out'] for l in out if 'user' in l['out']}
    check('mixed: the graph ends well', end.get('status') == 0, end)
    check('mixed: the values', sorted(v for l in out for v in l['out'].split() if v.isdigit() and 'user' not in l['out']) == want, out)
    check('mixed: on_linux runs on Linux', said.get('lin', '').startswith(f'linux {cpu} user true folder true'), said)
    check('mixed: on_mac runs on macOS', said.get('mac', '').startswith('macos aarch64 user true folder true'), said)
    if here['processor'] != 'x86-64' and x86_far:
        lost = [l for l in lines if 'lost' in l]
        check('mixed: the Mac is left out of the group', [l['host'] for l in lost] == ['both[0]'] and 'on_x86 needs x86_64, which this daemon lacks' in lost[0]['lost'], lost)

# what does not fit is refused at the start, here and there
lines = graph({'lin': place(mac), 'mac': place(lin), 'both': [far]})
end = lines[-1]
check('refused: a node on the wrong system', 'error' in end and ' needs ' in end['error'] and 'lacks' in end['error'], end)
check('refused: no value moved', all(e['values'] == 0 for e in end.get('edges', [])), end)
sys.exit(1 if fails else 0)
EOF

[ "$fails" = 0 ] && echo "mixed.sh: all checks passed"
exit "$fails"
