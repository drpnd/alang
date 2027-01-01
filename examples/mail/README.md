# A small mail system

Servers and clients of mail and of a directory, each a file to read and
to copy from. Together they are a mail system for the users of one LDIF
file: mail comes in over SMTP into each user's Maildir, the users read it
over IMAP, and their passwords are checked by an LDAP server. They use
the libraries of `lib/` ([the guide](../../docs/guide/libraries.md) has
their calls): `lib/smtp.al`, `lib/imap.al` and `lib/imapd.al`,
`lib/ldap.al`, `lib/mailbox.al` and `lib/mime.al`.

| Program | What it shows |
|---|---|
| `smtp_server.al` | takes mail for the addresses of the users (and relays nothing), with STARTTLS; delivers it with its trace fields into the Maildir of each recipient, or into mbox files (`--mbox`) |
| `smtp_client.al` | writes a mail with MIME (a subject in UTF-8, a Date and a Message-ID, attachments in base64) and hands it to a server: plain, STARTTLS or TLS, with a login by a password or by a token of OAuth 2.0 (`--token`) |
| `imap_server.al` | serves the Maildirs over IMAP, plain, with STARTTLS or TLS; a login is a bind to the LDAP server (`--ldap`, with StartTLS) or a check of the password of the LDIF file |
| `imap_client.al` | lists mailboxes and messages, shows a message decoded, sets flags, moves, deletes, makes mailboxes, and waits for news with IDLE |
| `ldap_server.al` | the directory of the LDIF file over LDAP: binds, searches, compares, "Who am I?", StartTLS or ldaps, changes by an administrator written back to the file |
| `ldap_search.al` | a search of a directory, printed as LDIF, anonymous or with a bind, over StartTLS or ldaps |
| `users.al` | the code that the two mail servers share: the users of the LDIF file (`lib/ldap.al`), found by their address and checked by their password |
| `users.ldif` | two users: ann (password "ann password", stored as `{SSHA256}`) and bob ("bob password") |

## Build and run

From the top of the repository, with the tools of the
[install](../../docs/guide/install.md) (`parser`, `dfvm-as`):

```bash
build() { parser examples/mail/$1.al /tmp/$1.dfasm && dfvm-as /tmp/$1.dfasm /tmp/$1 --exec; }
for p in smtp_server smtp_client imap_server imap_client ldap_server ldap_search; do build $p; done
```

The directory, the SMTP server and the IMAP server, on this machine:

```bash
/tmp/ldap_server examples/mail/users.ldif 3389 &
/tmp/smtp_server examples/mail/users.ldif /tmp/mail 2525 &
/tmp/imap_server examples/mail/users.ldif /tmp/mail 1143 --ldap 127.0.0.1 3389 ou=people,dc=example,dc=org &
```

A mail for ann, with an attachment, and what she sees:

```bash
echo 'At one?' | /tmp/smtp_client 127.0.0.1 2525 plain bob@example.org ann@example.org 'Lunch' --attach README.md
/tmp/imap_client 127.0.0.1 1143 plain ann 'ann password' messages
/tmp/imap_client 127.0.0.1 1143 plain ann 'ann password' show INBOX 1
/tmp/imap_client 127.0.0.1 1143 plain ann 'ann password' watch INBOX 60    # then send another
```

The directory, with this search and with the clients of OpenLDAP:

```bash
/tmp/ldap_search 127.0.0.1 3389 dc=example,dc=org '(mail=ann@*)' cn mail
ldapsearch -x -H ldap://127.0.0.1:3389 -b dc=example,dc=org '(uid=bob)'
```

Every mail program speaks with these servers: a mail client of a desktop
reads ann's mail from `127.0.0.1:1143` (user ann, password "ann
password") and sends to `127.0.0.1:2525`. With the certificate of the
tests (for the name `localhost`) the servers offer STARTTLS, and the
IMAP server takes passwords only after it:

```bash
/tmp/ldap_server examples/mail/users.ldif 3389 --cert lib/tests/tls/ec-chain.pem lib/tests/tls/ec.key &
/tmp/imap_server examples/mail/users.ldif /tmp/mail 1143 --cert lib/tests/tls/ec-chain.pem lib/tests/tls/ec.key \
    --ldap localhost 3389 ou=people,dc=example,dc=org --ldap-starttls lib/tests/tls/ec-ca.pem &
/tmp/imap_client localhost 1143 starttls ann 'ann password' list --roots lib/tests/tls/ec-ca.pem
```

A real mail system wants more than these: port 25 with the MX record of
the domain, a queue that tries again, the checks of the sender
(`lib/mailauth.al`), DKIM signatures of what it sends (`lib/dkim.al`),
limits for each client, and certificates of its own name.

[`examples/mailagent`](../mailagent/README.md) is an agent that reads
such a mailbox with a language model: a summary of every mail, and the
list of what the mail asks of its reader. Its tests and its `demo.sh`
run against the IMAP server of this folder.

## Tests

```bash
bash examples/mail/tests/run.sh
```

builds every program and runs the system on this machine: the clients
against the servers, and Python's smtplib, imaplib, mailbox and email as
the other side and to see what landed in the Maildirs and mbox files.
