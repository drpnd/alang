#!/bin/bash
# Tests of the libraries in lib/: lib/json.al against Python's json module
# (json_check.py), the addresses and access lists of lib/net.al against
# Python's ipaddress module (net_check.py), the time of a place of
# lib/time.al against Python's zoneinfo, in twelve zones and rules of
# POSIX, with files of zones that are damaged (time_check.py), the
# lengths that no buffer of lib/buf.al has (buf_test.al), the reader of
# GGUF files of lib/llm/gguf.al with files that are damaged, and the
# places of the tensors of a safetensors file (gguf_check.py),
# lib/sha256.al against hashlib
# and hmac (sha256_check.py), lib/sha512.al and lib/ed25519.al against
# hashlib, hmac, RFC 8032 and a second implementation (ed25519_check.py),
# lib/p256.al against RFC 6979 and a second implementation (p256_check.py),
# the keys and signatures of lib/p384.al against RFC 6979 and a second
# implementation (p384_check.py),
# lib/mldsa.al against the ML-DSA of OpenSSL (mldsa_check.py), what an
# Ed25519, an ML-DSA-65 and a P-384 signature leave on the stack
# (wipe_test.al),
# lib/cert.al
# (the certificates of an overlay network) with a second reader, the
# Ed25519 of ed25519_ref.py, OpenSSL and changed bytes (cert_check.py),
# lib/overlay.al with two nodes that show each other who they are and
# the ways that fails (overlay_check.py), lib/aes.al
# against FIPS 197, the vectors of GCM and a second implementation
# (aes_check.py), lib/bigint.al, lib/rsa.al and lib/p384.al against Python
# and signatures that openssl made (pubkey_check.py), lib/bls12381.al
# against a second implementation and RFC 9380 (bls12381_check.py),
# lib/bbs.al against the vectors of its draft and a second implementation
# (bbs_check.py), lib/ristretto255.al against RFC 9496 and a second
# implementation (ristretto255_check.py), lib/zkp.al against a second
# implementation on both groups (zkp_check.py), lib/blake2b.al
# against hashlib (blake2b_check.py), lib/blake3.al against the official
# test vectors and a second implementation with its trees and proofs of
# ranges (blake3_check.py, blake3_ref.py), lib/store.al and the tool
# dfvm-store against a second reader and writer of the store's folder
# (store_check.py), the store in a graph, lib/graph_store.al: sources and
# sinks of names, nodes that say memo, and the programs of examples/store
# (graph_store_check.py), lib/vec.al, lib/map.al and
# lib/set.al against Python's list and dict (collections_check.py; also in
# the interpreter of the compiler), lib/argon2.al against RFC 9106, a
# second implementation in Python (argon2_ref.py) and openssl
# (argon2_check.py), lib/totp.al (HOTP and TOTP, otpauth:// URIs) with
# lib/base32.al, lib/sha1.al and HMAC-SHA512 against RFC 4226, RFC 6238,
# Python's hmac, base64 and urllib (totp_check.py), lib/hpack.al against
# the encoder and decoder of Go (hpack_check.py), all also as
# WebAssembly with deno, lib/x509.al with chains that openssl makes
# (x509_check.py), lib/cbor.al and the base64url of lib/base64.al
# against a second reader and writer of CBOR and Python's base64
# (cbor_check.py, also as WebAssembly), lib/passkey.al against the test
# vectors of WebAuthn Level 3 and an authenticator in Python, with
# certificates of attestation it makes and answers that must be refused
# (passkey_check.py), lib/dns.al with name servers in Python (dns_check.py),
# lib/tls.al with clients of OpenSSL, Python and deno (tls_check.py, which
# also sends what is not right, and certificates of ECDSA and ML-DSA-65),
# its client side with openssl s_server, its own server, Python after
# STARTTLS and servers that are wrong (tls_client_check.py; TLS_WORLD=1
# also mail servers of the world), lib/httpc.al against the HTTP/2 and
# HTTP/1.1 server of deno (httpc_check.py), lib/smtp.al with the client of
# Python's smtplib and with a server in Python (smtp_check.py), the checks
# of a mail's sender (lib/base64.al, lib/mail.al, lib/spf.al, lib/dkim.al,
# lib/dmarc.al, lib/mailauth.al) against a second DKIM in Python, the
# records of RFC 7208 and name servers in Python (mailauth_check.py),
# lib/imap.al with a server of IMAP in Python (imap_check.py),
# lib/mailbox.al against Python's mailbox module (mailbox_check.py),
# lib/imapd.al with Python's imaplib, a client of raw lines and the
# client of lib/imap.al (imapd_check.py), lib/ldap.al against an encoder
# and an evaluator of filters, LDIF and passwords in Python, its server
# with a client of raw BER and the clients of OpenLDAP, its client with its
# server and with slapd of macOS (ldap_check.py),
# lib/charset.al
# against the decoders of deno (charset_check.js), lib/mime.al against
# Python's email package (mime_check.py), both also as WebAssembly,
# lib/mailtext.al (the dates, fields and texts of mails against Python's
# email package, pages of HTML, what a mail quotes; mailtext_check.py),
# what a service needs of its system: proc_signals of lib/proc.al with
# signals that Python sends, net_wait_any of lib/net.al, os_mode of
# lib/os.al against os.stat (service_check.py),
# lib/udp.al
# with Python's sockets (udp_check.py), lib/quic.al with itself over a
# line that loses datagrams, with the QUIC of deno both ways and with the
# client of OpenSSL (quic_check.py), lib/sse.al against a reader written
# after the text of HTML (sse_check.py), lib/lineedit.al and lib/term.al
# with keys that a script gives, on a terminal written in Python that
# checks what is drawn, and on a pseudo-terminal (lineedit_check.py,
# ptyterm.py; term_width.py for the columns of every character),
# lib/llmc.al, lib/agent.al and
# lib/bot.al with a server that plays a model in OpenAI's and in
# Anthropic's API (llm_mock.py; llmc_check.py, with deno also over HTTP/2
# and TLS; agent_check.py; bot_check.py, which is also a client of its
# server, its WebSocket and its page), lib/mailagent.al with that server
# as the model that reads mails (mailagent_check.py),
# what lib/ws.al makes of frames of WebSocket that are
# right and wrong (ws_test.al), lib/secure.al, lib/mlkem.al and lib/sha3.al
# against the published vectors and a second implementation in Python
# (secure_check.py, noise.py; with deno also as WebAssembly, and
# mlkem_check.js compares that with the one of WebCrypto), lib/graph.al and lib/msg.al as machine code and,
# with deno, as WebAssembly (graph_check.py; graph_nest_check.py for graphs
# in graphs; graph_parts_check.py for the parts of the library, their
# sources and sinks and routes as nodes; graph_types_check.py for structs,
# slices, strings, addresses and enums on edges; graph_yield_check.py for
# coroutines that yield as nodes, in a program without the import of
# lib/graph.al; graph_spawn_check.py for spawn, a new coroutine or graph
# for every value, and for the live view (--graph-live); graph_order_test.al
# for copies that keep the order of the values, on more workers than
# there are processors;
# graph_checkpoint_check.py for checkpoints of a whole graph, with the
# programs of graph_checkpoint/ killed at random times; group_check.py
# for a host of a group), lib/http.al with a server of its own
# (http_check.py), and with deno the WebSocket client and the requests of
# lib/web.al and web/page.js (web_ws_test.al, web_ws_check.js;
# web_request_test.al, web_request_check.js).  The rest of lib/web.al
# needs a browser: lib/tests/web_test.sh.
# wrap_test.al is lib/os.al, lib/str.al, lib/time.al, lib/sys.al and the
# names without __ of the builtins of channels and coroutines
# (wrap_test.out).  waits_test.al is about the runtime: coroutines on several workers that
# wait for descriptors; timeouts_test.al, waits that end at a time
# (io_wait_read_for and the rest); threads_test.al, lib/json.al and
# lib/sha256.al on every processor at once against one thread.  dfvm/daemon/tests/run.sh tests lib/proc.al,
# lib/spawn.al, lib/ws.al, and lib/graph.al over several hosts.
#
#   bash lib/tests/run.sh [PORT] [NAME...]
#
# NAME is a test of the list TESTS below (json, tls, graph_parts, ...) or
# web_ws or web_request; without names all of them run, in the order of
# the list.  What a test needs of another one (the program of another
# test, the tool dfvm-store) is built for it.
#
# PORT is the first of the ports that the tests listen on, 18480 when it
# is not given: PORT for the HTTP test; the one above it for
# lib/secure.al, the next two for the sources and sinks of graphs,
# PORT + 5 for lib/tls.al, PORT + 10 to 13 for its client, PORT + 14 for
# lib/dns.al, PORT + 15 and 16 for lib/httpc.al, PORT + 17 to 19 for
# lib/smtp.al, PORT + 20 and 21 for lib/udp.al, PORT + 22 to 25 for
# lib/quic.al, PORT + 26 and 27 for lib/llmc.al, PORT + 28 for
# lib/agent.al, PORT + 29 and 30 for lib/bot.al, PORT + 31 and 32 for the
# datagrams and connections of graph_joins_test.al, PORT + 33 for the
# checks of mail, PORT + 34 for lib/imap.al, PORT + 36 for
# lib/overlay.al, PORT + 40 to 42 for lib/imapd.al, PORT + 43 to 46 for
# lib/ldap.al, PORT + 47 for lib/mailagent.al.  Two runs at the same
# time need different ports.
#
# ALANG_COMPILER and DFVM_AS name the two tools, as for the other test
# scripts (selfhost/tests/common.sh); without them they are built with
# the seed (selfhost/seed.sh).  Needs python3.

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
T="$ROOT/lib/tests"
PORT=18480
case "${1:-}" in
    [0-9]*) PORT="$1"; shift ;;
esac
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

TESTS="collections buf json net time gguf sha256 ed25519 p256 p384 mldsa wipe cert aes pubkey bls12381 bbs ristretto255 zkp blake2b blake3 store argon2 totp hpack x509 cbor passkey dns secure overlay tls tls_client httpc smtp mailauth imap mailbox imapd ldap charset mime mailtext service udp quic sse lineedit llmc agent bot mailagent ws waits timeouts threads wrap graph graph_nest graph_io graph_parts graph_types graph_yield graph_spawn graph_order graph_joins graph_fail graph_state graph_checkpoint graph_record graph_store group http"
WEB_TESTS="web_ws web_request"
if [ $# -gt 0 ]; then
    for t in "$@"; do
        case " $TESTS $WEB_TESTS " in
            *" $t "*) ;;
            *) echo "run.sh: no test $t; the tests are: $TESTS $WEB_TESTS" >&2; exit 2 ;;
        esac
    done
    WANT=" $* "
else
    WANT=" $TESTS $WEB_TESTS "
fi

. "$ROOT/selfhost/tests/common.sh"
if ! use_compiler || ! use_dfvm_as "$WORK"; then
    echo "run.sh: could not build the tools (set ALANG_COMPILER and DFVM_AS)" >&2
    exit 1
fi
case "$COMPILER" in
    /*) ;;
    *) COMPILER="$PWD/$COMPILER" ;;
esac

fails=0
have_deno=0
if command -v deno > /dev/null; then have_deno=1; fi

# failed: the test $t failed.  Its name goes on a line that begins with
# FAIL, which the summary of a run of CI shows (.github/ci-step.sh): a
# check that ends with an exception prints no such line itself.
failed() {
    fails=$((fails + 1))
    echo "FAIL: the library test $t"
}

# build NAME: the program $WORK/NAME_test of lib/tests/NAME_test.al, once.
# It is compiled from the top of the repository, where the imports are.
build() {
    [ -x "$WORK/${1}_test" ] && return 0
    [ -e "$WORK/$1.nobuild" ] && return 1
    if (cd "$ROOT" && "$COMPILER" "lib/tests/${1}_test.al" "$WORK/$1.dfasm") > "$WORK/$1.log" 2>&1 \
        && "$DFVM_AS" "$WORK/$1.dfasm" "$WORK/${1}_test" --exec $TARGET_FLAGS >> "$WORK/$1.log" 2>&1; then
        return 0
    fi
    : > "$WORK/$1.nobuild"
    cat "$WORK/$1.log"
    echo "FAIL: lib/tests/${1}_test.al does not build"
    fails=$((fails + 1))
    return 1
}

# build_store: the tool $WORK/dfvm-store of dfvm/store/store.al, once.
build_store() {
    [ -x "$WORK/dfvm-store" ] && return 0
    [ -e "$WORK/dfvm-store.nobuild" ] && return 1
    if (cd "$ROOT" && "$COMPILER" dfvm/store/store.al "$WORK/dfvm-store.dfasm") > "$WORK/dfvm-store.log" 2>&1 \
        && "$DFVM_AS" "$WORK/dfvm-store.dfasm" "$WORK/dfvm-store" --exec $TARGET_FLAGS >> "$WORK/dfvm-store.log" 2>&1; then
        return 0
    fi
    : > "$WORK/dfvm-store.nobuild"
    cat "$WORK/dfvm-store.log"
    echo "FAIL: dfvm/store/store.al does not build"
    fails=$((fails + 1))
    return 1
}

# wasm NAME [OPTION]: the WebAssembly module $WORK/NAME.wasm of the test,
# true when deno is here to run it and it was built.
wasm() {
    [ "$have_deno" = 1 ] && "$DFVM_AS" "$WORK/$1.dfasm" "$WORK/$1.wasm" --exec --target=web $2 >> "$WORK/$1.log" 2>&1
}

# check NAME ARGUMENT...: lib/tests/NAME_check.py with these arguments.
check() {
    local name="$1"
    shift
    python3 "$T/${name}_check.py" "$@" || failed
}

# check_web NAME: the same check on the module under deno.
check_web() {
    python3 "$T/${1}_check.py" deno run -A "$ROOT/selfhost/tests/web_run.js" "$WORK/$1.wasm" || failed
}

# with_web NAME ARGUMENT...: the check of a graph test, which also runs
# the module itself when there is one: its arguments end with the module
# and the script that runs it.
with_web() {
    local name="$1"
    shift
    if wasm "$name" --host-stubs; then
        check "$name" "$@" "$WORK/$name.wasm" "$ROOT/selfhost/tests/web_run.js"
    else
        check "$name" "$@"
    fi
}

for t in $TESTS; do
    case "$WANT" in
        *" $t "*) ;;
        *) continue ;;
    esac
    build "$t" || continue
    case "$t" in
        json|net)
            check "$t" "$WORK/${t}_test" "$WORK" ;;
        collections)
            check "$t" "$WORK/collections_test"
            # in the interpreter of the compiler, and as WebAssembly
            if (cd "$ROOT" && "$COMPILER" lib/tests/collections_test.al "$WORK/collections.dfvm" --dfvm) >> "$WORK/$t.log" 2>&1; then
                check "$t" "$COMPILER" "$WORK/collections.dfvm" /dev/null --run-dfvm
            else
                cat "$WORK/$t.log"
                echo "FAIL: lib/tests/collections_test.al does not build as bytecode"
                fails=$((fails + 1))
            fi
            if wasm "$t"; then check_web "$t"; fi ;;
        time|sha256|ed25519|p256|p384|mldsa|cert|aes|pubkey|hpack|blake2b|blake3|argon2|totp|bls12381|bbs|ristretto255|zkp|cbor)
            check "$t" "$WORK/${t}_test"
            # and as WebAssembly
            if wasm "$t"; then check_web "$t"; fi ;;
        wipe)
            # what a signature leaves on the stack: nothing of its secrets
            "$WORK/wipe_test" || failed ;;
        buf)
            # the program checks itself; one that does not end has failed
            # (buf_room used to double the room without end)
            python3 -c 'import subprocess, sys; sys.exit(subprocess.run(sys.argv[1:], timeout=120).returncode)' "$WORK/buf_test" || failed ;;
        gguf)
            check "$t" "$WORK/gguf_test" "$WORK" ;;
        store)
            # with the tool dfvm-store (dfvm/store/store.al)
            if build_store; then check "$t" "$WORK/store_test" "$WORK/dfvm-store"; fi ;;
        x509|passkey|mailbox|mailtext|service|sse|group)
            check "$t" "$WORK/${t}_test" ;;
        dns)
            check "$t" "$WORK/dns_test" "$((PORT + 14))" ;;
        secure)
            if wasm secure; then
                check "$t" "$WORK/secure_test" "$((PORT + 1))" "$WORK/secure.wasm" "$ROOT/selfhost/tests/web_run.js"
            else
                check "$t" "$WORK/secure_test" "$((PORT + 1))"
            fi
            if [ "$have_deno" = 1 ]; then
                deno run --no-config -A "$T/mlkem_check.js" || failed
            fi ;;
        overlay)
            if build cert; then check "$t" "$WORK/overlay_test" "$WORK/cert_test" "$((PORT + 36))"; fi ;;
        tls)
            check "$t" "$WORK/tls_test" "$((PORT + 5))" ;;
        tls_client)
            if build tls; then check "$t" "$WORK/tls_client_test" "$WORK/tls_test" "$((PORT + 10))"; fi ;;
        httpc)
            check "$t" "$WORK/httpc_test" "$((PORT + 15))" ;;
        smtp)
            check "$t" "$WORK/smtp_test" "$((PORT + 17))" ;;
        mailauth)
            check "$t" "$WORK/mailauth_test" "$((PORT + 33))" ;;
        imap)
            check "$t" "$WORK/imap_test" "$((PORT + 34))" ;;
        imapd)
            if build imap; then check "$t" "$WORK/imapd_test" "$WORK/imap_test" "$((PORT + 40))"; fi ;;
        ldap)
            check "$t" "$WORK/ldap_test" "$((PORT + 43))" ;;
        charset)
            if [ "$have_deno" = 1 ]; then
                deno run --allow-read "$T/charset_gen.js" --check "$ROOT/lib/charset_tables.al" || failed
                deno run --allow-run --allow-read "$T/charset_check.js" "$WORK/charset_test" || failed
                if wasm "$t"; then
                    deno run --allow-run --allow-read "$T/charset_check.js" deno run -A "$ROOT/selfhost/tests/web_run.js" "$WORK/$t.wasm" || failed
                else
                    cat "$WORK/$t.log"
                    echo "FAIL: lib/tests/charset_test.al does not build for the web"
                    fails=$((fails + 1))
                fi
            else
                echo "charset: no deno, left out"
            fi ;;
        mime)
            check "$t" "$WORK/mime_test"
            if wasm "$t"; then check_web "$t"; fi ;;
        mailagent)
            check "$t" "$WORK/mailagent_test" "$((PORT + 47))" ;;
        udp)
            check "$t" "$WORK/udp_test" "$((PORT + 20))" ;;
        quic)
            check "$t" "$WORK/quic_test" "$((PORT + 22))" ;;
        lineedit)
            # the columns of every character, then the keys, a pipe and a
            # pseudo-terminal
            python3 "$T/term_width.py" --check "$WORK/lineedit_test" || failed
            check "$t" "$WORK/lineedit_test" ;;
        llmc)
            check "$t" "$WORK/llmc_test" "$((PORT + 26))" ;;
        agent)
            check "$t" "$WORK/agent_test" "$((PORT + 28))" ;;
        bot)
            bash "$ROOT/lib/bot_embed.sh" --check || failed
            check "$t" "$WORK/bot_test" "$((PORT + 29))" ;;
        ws)
            # frames of WebSocket that are right and wrong (lib/ws.al)
            "$WORK/ws_test" || failed ;;
        wrap)
            # the wrappers of builtins: what it writes, in a folder of its own
            mkdir -p "$WORK/wrap"
            if (cd "$WORK/wrap" && "$WORK/wrap_test") > "$WORK/wrap.out" 2>&1 \
                && cmp -s "$WORK/wrap.out" "$T/wrap_test.out"; then
                echo "wrap_test: ok"
            else
                diff "$T/wrap_test.out" "$WORK/wrap.out"
                echo "FAIL: wrap_test"
                fails=$((fails + 1))
            fi ;;
        waits)
            # it answers 1200 bytes, or stops for ever when a wait gets lost
            python3 -c 'import subprocess, sys
for k in range(3):
    if subprocess.run([sys.argv[1]], stdout=subprocess.PIPE, timeout=60).stdout != b"1200\n":
        sys.exit("FAIL: waits_test: the number of answers")
print("waits_test: ok")' "$WORK/waits_test" || failed ;;
        threads)
            # the same results on every processor as on one, within a minute
            if python3 -c 'import subprocess, sys
out = subprocess.run([sys.argv[1]], stdout=subprocess.PIPE, timeout=60).stdout.decode()
print(out.split(chr(10))[0])
sys.exit(0 if out.endswith(chr(10) + "0" + chr(10)) else 1)' "$WORK/threads_test"; then
                :
            else
                echo "FAIL: threads_test"
                fails=$((fails + 1))
            fi ;;
        timeouts)
            # every line "ok ...", and 0 checks that failed
            if "$WORK/timeouts_test" > "$WORK/timeouts.out" 2>&1 && [ "$(tail -1 "$WORK/timeouts.out")" = 0 ] \
                && ! grep -q "^FAIL" "$WORK/timeouts.out"; then
                echo "timeouts_test: $(grep -c "^ok" "$WORK/timeouts.out") checks passed"
            else
                cat "$WORK/timeouts.out"
                echo "FAIL: timeouts_test"
                fails=$((fails + 1))
            fi ;;
        graph|graph_nest|graph_yield)
            with_web "$t" "$WORK/${t}_test" ;;
        graph_io)
            : ;;    # graph_parts runs it
        graph_parts)
            if build graph_io; then
                mkdir -p "$WORK/files"
                if wasm graph_parts --host-stubs; then
                    web=("$WORK/graph_parts.wasm" "$ROOT/selfhost/tests/web_run.js")
                    if wasm graph_io --host-stubs; then
                        web+=("$WORK/graph_io.wasm")
                    fi
                    check "$t" "$WORK/graph_parts_test" "$WORK/graph_io_test" "$WORK/files" "$((PORT + 2))" "${web[@]}"
                else
                    check "$t" "$WORK/graph_parts_test" "$WORK/graph_io_test" "$WORK/files" "$((PORT + 2))"
                fi
            fi ;;
        graph_types)
            mkdir -p "$WORK/records"
            with_web "$t" "$WORK/graph_types_test" "$WORK/records" ;;
        graph_spawn)
            with_web "$t" "$WORK/graph_spawn_test" "$WORK" ;;
        graph_order)
            # three runs, each with the 100000 values in their order
            python3 -c 'import subprocess, sys
for k in range(3):
    out = subprocess.run([sys.argv[1]], stdout=subprocess.PIPE, timeout=120).stdout
    if out != b"100000" + bytes([10]):
        sys.exit("FAIL: graph_order_test printed %r, not 100000 (-1 - P: the value at the place P was not P)" % out.strip())
print("graph_order_test: 3 runs of 100000 values in order")' "$WORK/graph_order_test" || failed ;;
        graph_joins)
            check "$t" "$WORK/graph_joins_test" "$WORK" "$((PORT + 31))" ;;
        graph_fail|graph_state)
            (cd "$ROOT" && python3 "$T/${t}_check.py" "$WORK/${t}_test") || failed ;;
        graph_checkpoint)
            # with the programs of graph_checkpoint/, which the check builds
            check "$t" "$WORK/graph_checkpoint_test" "$COMPILER" "$DFVM_AS" "$WORK" $TARGET_FLAGS ;;
        graph_record)
            check "$t" "$WORK/graph_record_test" "$WORK" ;;
        graph_store)
            # with the tool dfvm-store and the programs of examples/store,
            # which the check builds
            if build_store; then
                check "$t" "$WORK/graph_store_test" "$WORK" "$WORK/dfvm-store" "$COMPILER" "$DFVM_AS" $TARGET_FLAGS
            fi ;;
        http)
            check "$t" "$WORK/http_test" "$PORT" ;;
    esac
done
# the WebSocket client and the requests of lib/web.al and web/page.js, in
# deno
if [ "$have_deno" = 1 ]; then
    for t in $WEB_TESTS; do
        case "$WANT" in
            *" $t "*) ;;
            *) continue ;;
        esac
        if (cd "$ROOT" && "$COMPILER" "lib/tests/${t}_test.al" "$WORK/$t.dfasm") > "$WORK/$t.log" 2>&1 \
            && "$DFVM_AS" "$WORK/$t.dfasm" "$WORK/$t.wasm" --exec --target=web >> "$WORK/$t.log" 2>&1; then
            deno run -A "$T/${t}_check.js" "$WORK/$t.wasm" || failed
        else
            cat "$WORK/$t.log"
            echo "FAIL: lib/tests/${t}_test.al does not build"
            fails=$((fails + 1))
        fi
    done
fi
if [ "$fails" = 0 ]; then
    echo "All library tests passed"
else
    echo "$fails library test(s) failed"
    exit 1
fi
