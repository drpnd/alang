#!/bin/bash
# examples/mailagent/demo.sh: the agent on a mailbox of example mails, to
# try it with a model and without a mailbox of one's own.
#
#   bash examples/mailagent/demo.sh [COMMAND ...]    sync when there is none:
#                                                    watch 60, brief, actions,
#                                                    ask 'What is due?', chat, ...
#   bash examples/mailagent/demo.sh mail-in          one more mail arrives
#   bash examples/mailagent/demo.sh stop             the IMAP server ends
#   bash examples/mailagent/demo.sh reset            and the mailbox and the
#                                                    agent's file go, too
#
# The first run builds mail_agent and the IMAP server of examples/mail
# into the folder MAILAGENT_DEMO (/tmp/mailagent-demo), fills a Maildir
# there with the mails of tests/mails.py, dated in the last three days,
# and starts the server on this machine (port MAILAGENT_PORT, 11143); it
# stays until "stop".  Then mail_agent runs with COMMAND as the user ann.
#
# The model is the one of the environment (LLM_URL, LLM_MODEL, ...), else
# the server of this machine at port 8080, where the --serve of lib/llm
# listens (README.md).  ALANG_COMPILER and DFVM_AS name the tools that
# build, as for the test scripts.  Needs python3.

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DEMO="${MAILAGENT_DEMO:-/tmp/mailagent-demo}"
PORT="${MAILAGENT_PORT:-11143}"

stop_server() {
    if [ -f "$DEMO/imap.pid" ]; then
        kill "$(cat "$DEMO/imap.pid")" 2> /dev/null
        rm -f "$DEMO/imap.pid"
    fi
}

case "$1" in
    stop)
        stop_server
        exit 0 ;;
    reset)
        stop_server
        rm -rf "$DEMO/mail" "$DEMO/state.json"
        exit 0 ;;
esac

mkdir -p "$DEMO" || exit 1
# built again when a source of the libraries or of the two programs is newer
if [ ! -x "$DEMO/mail_agent" ] || [ ! -x "$DEMO/imap_server" ] \
    || [ -n "$(find "$ROOT/lib" "$ROOT/examples/mailagent" "$ROOT/examples/mail" -name '*.al' -newer "$DEMO/mail_agent" 2> /dev/null | head -1)" ]; then
    . "$ROOT/selfhost/tests/common.sh"
    if ! use_compiler || ! use_dfvm_as "$DEMO"; then
        echo "demo.sh: could not build the tools (set ALANG_COMPILER and DFVM_AS)" >&2
        exit 1
    fi
    case "$COMPILER" in
        /*) ;;
        *) COMPILER="$PWD/$COMPILER" ;;
    esac
    for src in examples/mailagent/mail_agent examples/mail/imap_server; do
        name="$(basename "$src")"
        if ! (cd "$ROOT" && "$COMPILER" "$src.al" "$DEMO/$name.dfasm") || ! "$DFVM_AS" "$DEMO/$name.dfasm" "$DEMO/$name" --exec $TARGET_FLAGS; then
            echo "demo.sh: $src.al does not build" >&2
            exit 1
        fi
    done
fi
if [ ! -d "$DEMO/mail/ann" ]; then
    python3 "$ROOT/examples/mailagent/tests/mails.py" "$DEMO/mail/ann" today || exit 1
fi
if [ ! -f "$DEMO/imap.pid" ] || ! kill -0 "$(cat "$DEMO/imap.pid")" 2> /dev/null; then
    "$DEMO/imap_server" "$ROOT/examples/mail/users.ldif" "$DEMO/mail" "$PORT" > "$DEMO/imap.log" 2>&1 &
    echo $! > "$DEMO/imap.pid"
    sleep 1
    if ! kill -0 "$(cat "$DEMO/imap.pid")" 2> /dev/null; then
        echo "demo.sh: the IMAP server did not start on port $PORT (MAILAGENT_PORT names another)" >&2
        exit 1
    fi
fi
if [ "$1" = mail-in ]; then
    python3 - "$DEMO/mail/ann" << 'PY'
import datetime, mailbox, sys
from email.message import EmailMessage
from email.utils import format_datetime
now = datetime.datetime.now().astimezone()
m = EmailMessage()
m['From'] = 'Dee Planner <dee@example.org>'
m['To'] = 'Ann Example <ann@example.org>'
m['Subject'] = 'Re: Project kickoff'
m['Date'] = format_datetime(now)
m['Message-ID'] = f'<kickoff-{int(now.timestamp())}@example.org>'
m['References'] = '<kickoff@example.org>'
m.set_content('Hi all,\n\nthe kickoff is cancelled: we will find a new day in January. No need to answer.\n\nDee\n')
mailbox.Maildir(sys.argv[1]).add(m.as_bytes())
print('a mail of Dee is in the mailbox')
PY
    exit $?
fi
[ $# -gt 0 ] || set -- sync
MAIL_PASSWORD='ann password' exec "$DEMO/mail_agent" --imap "127.0.0.1:$PORT" --plain --user ann \
    --me 'Ann Example <ann@example.org>' --state "$DEMO/state.json" --zone "$(date +%z)" "$@"
