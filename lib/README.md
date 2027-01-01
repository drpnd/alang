# The libraries: a map

Libraries written in alang. A program takes one in with its path from
the top of the repository, `import "lib/json.al"`, and a library imports
what it needs itself. How each is used is in the comment at the top of
its file and, with examples that are run, in
[`docs/guide/libraries.md`](../docs/guide/libraries.md).

A library is one file, `lib/NAME.al`, and its names begin with its own
(`json_parse`, `buf_add`, `TOTP_SHA1`). A long one keeps its parts in a
folder of its name, which the file imports (`lib/graph.al` and
`lib/graph/`); a program still imports the one file. Where a library has
a file that a script writes, the comment at the top of that file names
the script. `lib/llm/` is a library of many files with a map of its own
([`lib/llm/README.md`](llm/README.md)).

## The base

| File | |
|---|---|
| `os.al` | files, directories and the permissions of files, the standard streams, the environment, the end of the program |
| `str.al` | strings: compare, parts, find, to and from bytes |
| `buf.al` | `Buf`, a byte buffer that grows; numbers and text written into it |
| `vec.al`, `map.al`, `set.al` | `Vec<T>`, `Map<K, V>`, `Set<T>` |
| `time.al` | clocks |
| `sys.al` | the system and the processor the program runs on, random bytes |
| `target.al` | the numbers of the systems and processors by name (`TARGET_LINUX`), for libraries that differ between them |
| `host.al` | what this machine is and has, in the words of `needs(...)`: `host_has("mlx")`, `host_has("cuda")`, `host_words`, and whether needs hold (`host_lacks`); `lib/graph.al` and `dfvmd` check the needs of nodes with it |
| `proc.al` | start programs, wait for them, stop them; the signals that stop this program as bytes on a socket |
| `spawn.al` | coroutines whose memory goes back at their end |
| `msg.al` | messages, blocks of bytes that coroutines hand to each other |
| `perf.al` | what a stretch of a program costs: time, instructions, cycles |
| `term.al`, `term_width.al` | the terminal: raw keys, its size, the columns of a character (`term_width.al` is written by `tests/term_width.py`) |
| `lineedit.al` | a line editor with the keys of a shell, for the chats |
| `kernels.al` | the vector kernels of the assembler written as kernel functions |

## Text and encodings

| File | |
|---|---|
| `json.al` | JSON read into a tape of nodes, and written |
| `cbor.al` | CBOR read where it is, and written |
| `base64.al`, `base32.al` | base64 (also base64url) and base32 |
| `sse.al` | server-sent events (`text/event-stream`) |
| `charset.al`, `charset_tables.al` | the character sets of mail and the web to UTF-8 (the tables are written by `tests/charset_gen.js`) |

## Hashes, ciphers, keys and proofs

| File | |
|---|---|
| `sha1.al`, `sha256.al`, `sha512.al`, `sha3.al` | SHA-1, SHA-256, SHA-384 and SHA-512, SHA-3 and SHAKE, with HMAC and HKDF |
| `blake2b.al`, `blake3.al` | BLAKE2b; BLAKE3 with its tree and proofs of ranges |
| `argon2.al` | Argon2id, a password stretched into a key |
| `aes.al` | AES and AES-GCM |
| `ed25519.al`, `p256.al`, `p384.al`, `rsa.al`, `bigint.al` | signatures: Ed25519, ECDSA on P-256 and P-384, RSA; whole numbers of any size |
| `mlkem.al`, `mldsa.al` | ML-KEM-768 and ML-DSA-65, which a quantum computer does not break |
| `ristretto255.al`, `bls12381.al` | the groups ristretto255 and BLS12-381 with its pairing |
| `bbs.al`, `zkp.al` | BBS signatures and their proofs; zero-knowledge proofs (Pedersen, Schnorr, ranges) |
| `totp.al` | one-time passwords: HOTP, TOTP, `otpauth://` URIs |
| `passkey.al` | passkeys, the server's side of WebAuthn |

## The network

| File | |
|---|---|
| `net.al`, `udp.al` | TCP and UDP sockets for coroutines, a wait for several, addresses, access lists |
| `dns.al` | names to addresses, TXT, MX and PTR records |
| `tls.al`, `x509.al` | TLS 1.3, server and client; certificates checked against the roots of the Web PKI |
| `secure.al` | an encrypted connection between two programs that share a secret (Noise) |
| `http.al`, `ws.al` | the server side of HTTP/1.1 and of WebSocket |
| `httpc.al`, `hpack.al` | the client side of HTTP/2 and HTTP/1.1; HPACK |
| `quic.al` | QUIC version 1, client and server |
| `cert.al`, `overlay.al` | the certificates and the nodes of an overlay network of daemons |

## Mail and directories

| File | |
|---|---|
| `smtp.al` | SMTP, client and server, with a password or a token of OAuth 2.0 |
| `imap.al`, `imapd.al` | IMAP, the client and the server side, with a password or a token |
| `sasl.al` | the responses of SASL with a token of OAuth 2.0 (OAUTHBEARER, XOAUTH2) |
| `mailbox.al` | mail in files: mbox, Maildir, MH |
| `mail.al`, `mime.al`, `mailtext.al` | the header of a mail; MIME read and written; a mail as a person reads it |
| `spf.al`, `dkim.al`, `dmarc.al`, `mailauth.al` | the checks of a mail's sender, one by one and at once |
| `ldap.al` | LDAP: client, server side, filters, LDIF, a directory in memory |

## Graphs and the store

| File | |
|---|---|
| `graph.al`, `graph/` | runs the graph of a program, on one host or as a part of a graph over several (the compiler takes it in for a `graph` block); the comment at the top of `graph.al` says what is in which file of `graph/` |
| `store.al` | the store: objects named by the BLAKE3 hash of their bytes, names that change by compare-and-swap |
| `graph_store.al` | the store in a graph: `source("store:NAME")`, `sink("store:NAME")`, nodes that say `memo` |

## Language models

| File | |
|---|---|
| [`llm/`](llm/README.md) | language models run here: on the CPU, with `--backend mlx` on Apple's GPU, and with `--backend cuda` on an NVIDIA GPU |
| `llmc.al` | a client of models over HTTP (the APIs of OpenAI and Anthropic) |
| `agent.al` | agents: a model that calls the functions of the program |
| `bot.al`, `bot_page.al` | bots: agents that people talk to, on a terminal, over HTTP and WebSocket, with a chat page (`bot_page.al` is written by `bot_embed.sh` from `bot_page.html`) |
| `mailagent.al` | an agent that reads mail |

## Hosts

| File | |
|---|---|
| `web.al` | the page of a web app (`web/page.js`) |
| `web_worker.al` | a program in a worker of the page, which may wait: messages, connections, files that stay, locks, keys (`web/worker.js`) |
| `ios.al` | the screen of an iOS app (`ios/AlangKit`) |
| `mlx.al` | arrays on Apple's GPU with MLX (`tools/mlx`) |
| `cuda.al` | memory, modules of PTX and kernels on an NVIDIA GPU, through the relay of CUDA's driver (`tools/cuda`) |
| `fuse.al` | file systems in user space (on macOS with `tools/fuse`) |

## Tests

`lib/tests/run.sh [PORT]` runs them all (`selfhost/tests/run_all.sh lib`),
and `lib/tests/run.sh [PORT] json tls` the tests named.
The test of a library `NAME` is a program `tests/NAME_test.al`, which
reads commands from its standard input and prints one line for each, and
a check `tests/NAME_check.py` (or `.js`), which sends the commands and
compares the lines with a second implementation (`NAME_ref.py`, a module
of Python, OpenSSL, deno) or with published vectors (`NAME_vectors.json`).
The words, numbers and bytes of the commands are read with
`tests/input.al`, which every such program imports.
