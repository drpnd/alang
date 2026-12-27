#!/bin/bash
# Tests of the libraries in lib/: lib/json.al against Python's json module
# (json_check.py), the addresses and access lists of lib/net.al against
# Python's ipaddress module (net_check.py), lib/sha256.al against hashlib
# and hmac (sha256_check.py), lib/sha512.al and lib/ed25519.al against
# hashlib, hmac, RFC 8032 and a second implementation (ed25519_check.py),
# lib/p256.al against RFC 6979 and a second implementation (p256_check.py),
# lib/mldsa.al against the ML-DSA of OpenSSL (mldsa_check.py), lib/cert.al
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
# for every value, and for the live view (--graph-live); group_check.py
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
#   bash lib/tests/run.sh [PORT]        (PORT: 18480, for the HTTP test; the
#                                        one above it for lib/secure.al,
#                                        the next two for the sources and
#                                        sinks of graphs, PORT + 5 for
#                                        lib/tls.al, PORT + 10 to 13 for
#                                        its client, PORT + 14 for
#                                        lib/dns.al, PORT + 15 and 16 for
#                                        lib/httpc.al, PORT + 17 to 19 for
#                                        lib/smtp.al, PORT + 20 and 21
#                                        for lib/udp.al, PORT + 22 to 25
#                                        for lib/quic.al, PORT + 26 and 27
#                                        for lib/llmc.al, PORT + 28 for
#                                        lib/agent.al, PORT + 29 and 30
#                                        for lib/bot.al, PORT + 31 and 32
#                                        for the datagrams and connections
#                                        of graph_joins_test.al, PORT + 33
#                                        for the checks of mail, PORT + 34
#                                        for lib/imap.al, PORT + 36 for
#                                        lib/overlay.al, PORT + 40 to 42
#                                        for lib/imapd.al, PORT + 43 to 46
#                                        for lib/ldap.al, PORT + 47 for
#                                        lib/mailagent.al)
#
# ALANG_COMPILER and DFVM_AS name the two tools, as for the other test
# scripts (selfhost/tests/common.sh); without them they are built with
# the seed (selfhost/seed.sh).  Needs python3.

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PORT="${1:-18480}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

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

# failed: the test $t failed.  Its name goes on a line that begins with
# FAIL, which the summary of a run of CI shows (.github/ci-step.sh): a
# check that ends with an exception prints no such line itself.
failed() {
    fails=$((fails + 1))
    echo "FAIL: the library test $t"
}

for t in collections json net sha256 ed25519 p256 mldsa cert aes pubkey bls12381 bbs ristretto255 zkp blake2b blake3 store argon2 totp hpack x509 cbor passkey dns secure overlay tls tls_client httpc smtp mailauth imap mailbox imapd ldap charset mime mailtext udp quic sse lineedit llmc agent bot mailagent ws waits timeouts threads wrap graph graph_nest graph_io graph_parts graph_types graph_yield graph_spawn graph_joins graph_fail graph_state graph_record graph_store group http; do
    # from the top of the repository, where the imports are
    if ! (cd "$ROOT" && "$COMPILER" "lib/tests/${t}_test.al" "$WORK/$t.dfasm") > "$WORK/$t.log" 2>&1 \
        || ! "$DFVM_AS" "$WORK/$t.dfasm" "$WORK/${t}_test" --exec $TARGET_FLAGS >> "$WORK/$t.log" 2>&1; then
        cat "$WORK/$t.log"
        echo "FAIL: lib/tests/${t}_test.al does not build"
        fails=$((fails + 1))
        continue
    fi
    if [ "$t" = json ]; then
        python3 "$ROOT/lib/tests/json_check.py" "$WORK/json_test" "$WORK" || failed
    elif [ "$t" = net ]; then
        python3 "$ROOT/lib/tests/net_check.py" "$WORK/net_test" "$WORK" || failed
    elif [ "$t" = tls ]; then
        python3 "$ROOT/lib/tests/tls_check.py" "$WORK/tls_test" "$((PORT + 5))" || failed
    elif [ "$t" = tls_client ]; then
        python3 "$ROOT/lib/tests/tls_client_check.py" "$WORK/tls_client_test" "$WORK/tls_test" "$((PORT + 10))" || failed
    elif [ "$t" = httpc ]; then
        python3 "$ROOT/lib/tests/httpc_check.py" "$WORK/httpc_test" "$((PORT + 15))" || failed
    elif [ "$t" = smtp ]; then
        python3 "$ROOT/lib/tests/smtp_check.py" "$WORK/smtp_test" "$((PORT + 17))" || failed
    elif [ "$t" = mailauth ]; then
        python3 "$ROOT/lib/tests/mailauth_check.py" "$WORK/mailauth_test" "$((PORT + 33))" || failed
    elif [ "$t" = overlay ]; then
        python3 "$ROOT/lib/tests/overlay_check.py" "$WORK/overlay_test" "$WORK/cert_test" "$((PORT + 36))" || failed
    elif [ "$t" = imap ]; then
        python3 "$ROOT/lib/tests/imap_check.py" "$WORK/imap_test" "$((PORT + 34))" || failed
    elif [ "$t" = mailbox ]; then
        python3 "$ROOT/lib/tests/mailbox_check.py" "$WORK/mailbox_test" || failed
    elif [ "$t" = imapd ]; then
        python3 "$ROOT/lib/tests/imapd_check.py" "$WORK/imapd_test" "$WORK/imap_test" "$((PORT + 40))" || failed
    elif [ "$t" = ldap ]; then
        python3 "$ROOT/lib/tests/ldap_check.py" "$WORK/ldap_test" "$((PORT + 43))" || failed
    elif [ "$t" = charset ]; then
        if command -v deno > /dev/null; then
            deno run --allow-read "$ROOT/lib/tests/charset_gen.js" --check "$ROOT/lib/charset_tables.al" || failed
            deno run --allow-run --allow-read "$ROOT/lib/tests/charset_check.js" "$WORK/charset_test" || failed
            if "$DFVM_AS" "$WORK/$t.dfasm" "$WORK/$t.wasm" --exec --target=web >> "$WORK/$t.log" 2>&1; then
                deno run --allow-run --allow-read "$ROOT/lib/tests/charset_check.js" deno run -A "$ROOT/selfhost/tests/web_run.js" "$WORK/$t.wasm" || failed
            else
                cat "$WORK/$t.log"
                echo "FAIL: lib/tests/charset_test.al does not build for the web"
                fails=$((fails + 1))
            fi
        else
            echo "charset: no deno, left out"
        fi
    elif [ "$t" = mime ]; then
        python3 "$ROOT/lib/tests/mime_check.py" "$WORK/mime_test" || failed
        if command -v deno > /dev/null && "$DFVM_AS" "$WORK/$t.dfasm" "$WORK/$t.wasm" --exec --target=web >> "$WORK/$t.log" 2>&1; then
            python3 "$ROOT/lib/tests/mime_check.py" deno run -A "$ROOT/selfhost/tests/web_run.js" "$WORK/$t.wasm" || failed
        fi
    elif [ "$t" = mailtext ]; then
        python3 "$ROOT/lib/tests/mailtext_check.py" "$WORK/mailtext_test" || failed
    elif [ "$t" = mailagent ]; then
        python3 "$ROOT/lib/tests/mailagent_check.py" "$WORK/mailagent_test" "$((PORT + 47))" || failed
    elif [ "$t" = udp ]; then
        python3 "$ROOT/lib/tests/udp_check.py" "$WORK/udp_test" "$((PORT + 20))" || failed
    elif [ "$t" = quic ]; then
        python3 "$ROOT/lib/tests/quic_check.py" "$WORK/quic_test" "$((PORT + 22))" || failed
    elif [ "$t" = sse ]; then
        python3 "$ROOT/lib/tests/sse_check.py" "$WORK/sse_test" || failed
    elif [ "$t" = lineedit ]; then
        # the columns of every character, then the keys, a pipe and a
        # pseudo-terminal
        python3 "$ROOT/lib/tests/term_width.py" --check "$WORK/lineedit_test" || failed
        python3 "$ROOT/lib/tests/lineedit_check.py" "$WORK/lineedit_test" || failed
    elif [ "$t" = llmc ]; then
        python3 "$ROOT/lib/tests/llmc_check.py" "$WORK/llmc_test" "$((PORT + 26))" || failed
    elif [ "$t" = agent ]; then
        python3 "$ROOT/lib/tests/agent_check.py" "$WORK/agent_test" "$((PORT + 28))" || failed
    elif [ "$t" = bot ]; then
        bash "$ROOT/lib/bot_embed.sh" --check || failed
        python3 "$ROOT/lib/tests/bot_check.py" "$WORK/bot_test" "$((PORT + 29))" || failed
    elif [ "$t" = x509 ]; then
        python3 "$ROOT/lib/tests/x509_check.py" "$WORK/x509_test" || failed
    elif [ "$t" = passkey ]; then
        python3 "$ROOT/lib/tests/passkey_check.py" "$WORK/passkey_test" || failed
    elif [ "$t" = dns ]; then
        python3 "$ROOT/lib/tests/dns_check.py" "$WORK/dns_test" "$((PORT + 14))" || failed
    elif [ "$t" = collections ]; then
        python3 "$ROOT/lib/tests/collections_check.py" "$WORK/collections_test" || failed
        if (cd "$ROOT" && "$COMPILER" lib/tests/collections_test.al "$WORK/collections.dfvm" --dfvm) >> "$WORK/$t.log" 2>&1; then
            python3 "$ROOT/lib/tests/collections_check.py" "$COMPILER" "$WORK/collections.dfvm" /dev/null --run-dfvm || failed
        else
            cat "$WORK/$t.log"
            echo "FAIL: lib/tests/collections_test.al does not build as bytecode"
            fails=$((fails + 1))
        fi
        if command -v deno > /dev/null && "$DFVM_AS" "$WORK/$t.dfasm" "$WORK/$t.wasm" --exec --target=web; then
            python3 "$ROOT/lib/tests/collections_check.py" deno run -A "$ROOT/selfhost/tests/web_run.js" "$WORK/$t.wasm" || failed
        fi
    elif [ "$t" = sha256 ] || [ "$t" = ed25519 ] || [ "$t" = p256 ] || [ "$t" = mldsa ] || [ "$t" = cert ] || [ "$t" = aes ] || [ "$t" = pubkey ] || [ "$t" = hpack ] || [ "$t" = blake2b ] || [ "$t" = blake3 ] || [ "$t" = argon2 ] || [ "$t" = totp ] || [ "$t" = bls12381 ] || [ "$t" = bbs ] || [ "$t" = ristretto255 ] || [ "$t" = zkp ] || [ "$t" = cbor ]; then
        python3 "$ROOT/lib/tests/${t}_check.py" "$WORK/${t}_test" || failed
        # and as WebAssembly
        if command -v deno > /dev/null && "$DFVM_AS" "$WORK/$t.dfasm" "$WORK/$t.wasm" --exec --target=web; then
            python3 "$ROOT/lib/tests/${t}_check.py" deno run -A "$ROOT/selfhost/tests/web_run.js" "$WORK/$t.wasm" || failed
        fi
    elif [ "$t" = store ]; then
        # with the tool dfvm-store (dfvm/store/store.al)
        if (cd "$ROOT" && "$COMPILER" dfvm/store/store.al "$WORK/dfvm-store.dfasm") > "$WORK/dfvm-store.log" 2>&1 \
            && "$DFVM_AS" "$WORK/dfvm-store.dfasm" "$WORK/dfvm-store" --exec $TARGET_FLAGS >> "$WORK/dfvm-store.log" 2>&1; then
            python3 "$ROOT/lib/tests/store_check.py" "$WORK/store_test" "$WORK/dfvm-store" || failed
        else
            cat "$WORK/dfvm-store.log"
            echo "FAIL: dfvm/store/store.al does not build"
            fails=$((fails + 1))
        fi
    elif [ "$t" = secure ]; then
        web=()
        if command -v deno > /dev/null && "$DFVM_AS" "$WORK/secure.dfasm" "$WORK/secure.wasm" --exec --target=web; then
            web=("$WORK/secure.wasm" "$ROOT/selfhost/tests/web_run.js")
        fi
        python3 "$ROOT/lib/tests/secure_check.py" "$WORK/secure_test" "$((PORT + 1))" ${web[@]+"${web[@]}"} || failed
        if command -v deno > /dev/null; then
            deno run --no-config -A "$ROOT/lib/tests/mlkem_check.js" || failed
        fi
    elif [ "$t" = ws ]; then
        # frames of WebSocket that are right and wrong (lib/ws.al)
        "$WORK/ws_test" || failed
    elif [ "$t" = wrap ]; then
        # the wrappers of builtins: what it writes, in a folder of its own
        mkdir -p "$WORK/wrap"
        if (cd "$WORK/wrap" && "$WORK/wrap_test") > "$WORK/wrap.out" 2>&1 \
            && cmp -s "$WORK/wrap.out" "$ROOT/lib/tests/wrap_test.out"; then
            echo "wrap_test: ok"
        else
            diff "$ROOT/lib/tests/wrap_test.out" "$WORK/wrap.out"
            echo "FAIL: wrap_test"
            fails=$((fails + 1))
        fi
    elif [ "$t" = waits ]; then
        # it answers 1200 bytes, or stops for ever when a wait gets lost
        python3 -c 'import subprocess, sys
for k in range(3):
    if subprocess.run([sys.argv[1]], stdout=subprocess.PIPE, timeout=60).stdout != b"1200\n":
        sys.exit("FAIL: waits_test: the number of answers")
print("waits_test: ok")' "$WORK/waits_test" || failed
    elif [ "$t" = threads ]; then
        # the same results on every processor as on one, within a minute
        if python3 -c 'import subprocess, sys
out = subprocess.run([sys.argv[1]], stdout=subprocess.PIPE, timeout=60).stdout.decode()
print(out.split(chr(10))[0])
sys.exit(0 if out.endswith(chr(10) + "0" + chr(10)) else 1)' "$WORK/threads_test"; then
            :
        else
            echo "FAIL: threads_test"
            fails=$((fails + 1))
        fi
    elif [ "$t" = timeouts ]; then
        # every line "ok ...", and 0 checks that failed
        if "$WORK/timeouts_test" > "$WORK/timeouts.out" 2>&1 && [ "$(tail -1 "$WORK/timeouts.out")" = 0 ] \
            && ! grep -q "^FAIL" "$WORK/timeouts.out"; then
            echo "timeouts_test: $(grep -c "^ok" "$WORK/timeouts.out") checks passed"
        else
            cat "$WORK/timeouts.out"
            echo "FAIL: timeouts_test"
            fails=$((fails + 1))
        fi
    elif [ "$t" = graph ]; then
        web=()
        if command -v deno > /dev/null && "$DFVM_AS" "$WORK/graph.dfasm" "$WORK/graph.wasm" --exec --target=web --host-stubs; then
            web=("$WORK/graph.wasm" "$ROOT/selfhost/tests/web_run.js")
        fi
        python3 "$ROOT/lib/tests/graph_check.py" "$WORK/graph_test" ${web[@]+"${web[@]}"} || failed
    elif [ "$t" = graph_nest ]; then
        web=()
        if command -v deno > /dev/null && "$DFVM_AS" "$WORK/graph_nest.dfasm" "$WORK/graph_nest.wasm" --exec --target=web --host-stubs; then
            web=("$WORK/graph_nest.wasm" "$ROOT/selfhost/tests/web_run.js")
        fi
        python3 "$ROOT/lib/tests/graph_nest_check.py" "$WORK/graph_nest_test" ${web[@]+"${web[@]}"} || failed
    elif [ "$t" = graph_io ]; then
        :       # graph_parts_check.py runs it
    elif [ "$t" = graph_parts ]; then
        web=()
        if command -v deno > /dev/null && "$DFVM_AS" "$WORK/graph_parts.dfasm" "$WORK/graph_parts.wasm" --exec --target=web --host-stubs; then
            web=("$WORK/graph_parts.wasm" "$ROOT/selfhost/tests/web_run.js")
            if "$DFVM_AS" "$WORK/graph_io.dfasm" "$WORK/graph_io.wasm" --exec --target=web --host-stubs; then
                web+=("$WORK/graph_io.wasm")
            fi
        fi
        mkdir -p "$WORK/files"
        python3 "$ROOT/lib/tests/graph_parts_check.py" "$WORK/graph_parts_test" "$WORK/graph_io_test" "$WORK/files" \
            "$((PORT + 2))" ${web[@]+"${web[@]}"} || failed
    elif [ "$t" = graph_types ]; then
        web=()
        if command -v deno > /dev/null && "$DFVM_AS" "$WORK/graph_types.dfasm" "$WORK/graph_types.wasm" --exec --target=web --host-stubs; then
            web=("$WORK/graph_types.wasm" "$ROOT/selfhost/tests/web_run.js")
        fi
        mkdir -p "$WORK/records"
        python3 "$ROOT/lib/tests/graph_types_check.py" "$WORK/graph_types_test" "$WORK/records" ${web[@]+"${web[@]}"} || failed
    elif [ "$t" = graph_yield ]; then
        web=()
        if command -v deno > /dev/null && "$DFVM_AS" "$WORK/graph_yield.dfasm" "$WORK/graph_yield.wasm" --exec --target=web --host-stubs; then
            web=("$WORK/graph_yield.wasm" "$ROOT/selfhost/tests/web_run.js")
        fi
        python3 "$ROOT/lib/tests/graph_yield_check.py" "$WORK/graph_yield_test" ${web[@]+"${web[@]}"} || failed
    elif [ "$t" = graph_spawn ]; then
        web=()
        if command -v deno > /dev/null && "$DFVM_AS" "$WORK/graph_spawn.dfasm" "$WORK/graph_spawn.wasm" --exec --target=web --host-stubs; then
            web=("$WORK/graph_spawn.wasm" "$ROOT/selfhost/tests/web_run.js")
        fi
        python3 "$ROOT/lib/tests/graph_spawn_check.py" "$WORK/graph_spawn_test" "$WORK" ${web[@]+"${web[@]}"} || failed
    elif [ "$t" = graph_joins ]; then
        python3 "$ROOT/lib/tests/graph_joins_check.py" "$WORK/graph_joins_test" "$WORK" "$((PORT + 31))" || failed
    elif [ "$t" = graph_fail ]; then
        (cd "$ROOT" && python3 "$ROOT/lib/tests/graph_fail_check.py" "$WORK/graph_fail_test") || failed
    elif [ "$t" = graph_state ]; then
        (cd "$ROOT" && python3 "$ROOT/lib/tests/graph_state_check.py" "$WORK/graph_state_test") || failed
    elif [ "$t" = graph_record ]; then
        python3 "$ROOT/lib/tests/graph_record_check.py" "$WORK/graph_record_test" "$WORK" || failed
    elif [ "$t" = graph_store ]; then
        # with the tool dfvm-store, which the test store built, and the
        # programs of examples/store, which the check builds
        python3 "$ROOT/lib/tests/graph_store_check.py" "$WORK/graph_store_test" "$WORK" "$WORK/dfvm-store" "$COMPILER" "$DFVM_AS" $TARGET_FLAGS || failed
    elif [ "$t" = group ]; then
        python3 "$ROOT/lib/tests/group_check.py" "$WORK/group_test" || failed
    else
        python3 "$ROOT/lib/tests/http_check.py" "$WORK/http_test" "$PORT" || failed
    fi
done
# the WebSocket client and the requests of lib/web.al and web/page.js, in
# deno
if command -v deno > /dev/null; then
    for t in web_ws web_request; do
        if (cd "$ROOT" && "$COMPILER" "lib/tests/${t}_test.al" "$WORK/$t.dfasm") > "$WORK/$t.log" 2>&1 \
            && "$DFVM_AS" "$WORK/$t.dfasm" "$WORK/$t.wasm" --exec --target=web >> "$WORK/$t.log" 2>&1; then
            deno run -A "$ROOT/lib/tests/${t}_check.js" "$WORK/$t.wasm" || failed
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
