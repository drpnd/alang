# Servers and clients

Programs that talk over the network, each a file to read and to copy
from. They use the libraries of `lib/`
([the guide](../../docs/guide/libraries.md) has their calls).

| Program | What it shows |
|---|---|
| `udp_echo.al` | datagrams (`lib/udp.al`): a server that sends each one back, a client that sends one and waits |
| `quic_echo.al` | QUIC (`lib/quic.al`): a server for many connections and streams, a client that opens a stream |
| `smtp_mail.al` | mail (`lib/smtp.al`): a program that hands a message to a mail server, and a server that takes mail in |
| `http_get.al` | the HTTP client (`lib/httpc.al`): a request over TLS and HTTP/2, or plain HTTP/1.1 |
| `notes_server.al` | an HTTP server with coroutines (`lib/http.al`): a small API in JSON, the files of a web app, and a WebSocket that tells every client of each change (`lib/ws.al`) |
| `notes_list.al` | the code that the two apps of the notes server share: the list read from JSON (`lib/json.al`) |

The notes server has two apps: a page, [`examples/web/notes.al`](../web/notes.al),
and an iOS app, [`examples/ios/notes.al`](../ios/notes.al). What one of
them changes, the other shows at once.

## Build and run

From the top of the repository, with the tools of the
[install](../../docs/guide/install.md) (`parser`, `dfvm-as`):

```bash
build() { parser examples/net/$1.al /tmp/$1.dfasm && dfvm-as /tmp/$1.dfasm /tmp/$1 --exec; }
for p in udp_echo quic_echo smtp_mail http_get notes_server; do build $p; done
```

Datagrams, QUIC and mail on this machine (the certificate of the tests is
for the name `localhost`):

```bash
/tmp/udp_echo serve 9000 &
/tmp/udp_echo send localhost 9000 'hello there'

/tmp/quic_echo serve 4433 lib/tests/tls/ec-chain.pem lib/tests/tls/ec.key &
/tmp/quic_echo send localhost 4433 'hello over quic' lib/tests/tls/ec-ca.pem

/tmp/smtp_mail serve 2525 &
echo 'At one?' | /tmp/smtp_mail send 127.0.0.1 2525 plain ann@example.org bob@example.net Lunch
```

A page of the world, over TLS 1.3 and HTTP/2:

```bash
/tmp/http_get https://example.com/
```

The notes, with the page:

```bash
bash examples/web/build.sh --app notes /tmp/notes_site
/tmp/notes_server 8080 127.0.0.1 /tmp/notes_site     # then open http://127.0.0.1:8080
/tmp/http_get http://127.0.0.1:8080/notes POST 'Buy milk'   # the page shows it at once
```

and with the iOS app in the simulator, where 127.0.0.1 is the Mac (for a
phone: `notes_server 8080 0.0.0.0`, and the address of the Mac in the
field at the bottom of the app):

```bash
bash examples/ios/build.sh --app notes
```

## Tests

```bash
bash examples/net/tests/run.sh
```

builds every program and the two apps, and runs the programs against each
other, the notes server also with Python's client of HTTP and a WebSocket.
