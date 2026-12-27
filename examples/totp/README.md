# totp: one-time passwords

The codes of six or eight digits that an authenticator app shows for an
account, and that a server asks for after the password: TOTP (RFC
6238), a code for each step of 30 seconds of the time, and HOTP (RFC
4226), a code for each value of a counter, both made with
`lib/totp.al`.

| Program | |
|---|---|
| `vectors.al` | the tables of test values of RFC 4226 (appendix D: the HMAC-SHA-1 of each counter, the 31 bits that dynamic truncation takes from it, the code) and RFC 6238 (appendix B: the times, their dates in UTC, the steps and the codes of 8 digits with SHA-1, SHA-256 and SHA-512), made again; every line is what the RFC prints |
| `authenticator.al` | both sides on the command line: `new` makes a secret for an account and prints its otpauth:// URI for an app, `code` shows the code of now, `verify` checks a code as a server does, with a file that keeps the counter so that no code is taken twice |
| `tests/run.sh` | builds both and runs `tests/authenticator_check.py`, which checks them against a second implementation in Python |

## Building and running

From the top of the repository, with the compiler and the assembler
(`parser`, `dfvm-as`):

```bash
parser examples/totp/authenticator.al authenticator.dfasm
dfvm-as authenticator.dfasm authenticator --exec
```

and the same for `vectors`.

```
authenticator new ISSUER ACCOUNT [OPTIONS]     a new secret: its URI, its base32, the code of now
authenticator code SECRET [OPTIONS]            the code of now, and the seconds it stays
authenticator verify SECRET CODE [OPTIONS]     "ok" and its step (status 0), or "wrong" (status 1)

SECRET   an otpauth:// URI, or a key in base32 (spaces and small letters are fine)
--sha256, --sha512, --digits N, --period S, --hotp C
         how the codes of a key in base32 are made (SHA-1, 6, 30 s, TOTP without them)
--at T   the time T, seconds since 1970, in place of now
--window N
         verify: how many steps before and after now are taken too (1);
         with --hotp, how many counters after C
--state FILE
         verify: the file that keeps the counter of the account
```

A new account, which a phone's app takes from a QR code (`qrencode -t
ansiutf8` draws one in the terminal) or by hand, from the secret:

```
$ ./authenticator new Example alice@example.com
otpauth://totp/Example:alice%40example.com?secret=UUVM6SWTDUZSQNEHYYWQ4U7PD6JFYBCY&issuer=Example
secret: UUVM 6SWT DUZS QNEH YYWQ 4U7P D6JF YBCY
code:   702535
$ ./authenticator code UUVM6SWTDUZSQNEHYYWQ4U7PD6JFYBCY
702535 (17 s left)
$ ./authenticator verify UUVM6SWTDUZSQNEHYYWQ4U7PD6JFYBCY 702535 --state alice.counter
ok 59945544
$ ./authenticator verify UUVM6SWTDUZSQNEHYYWQ4U7PD6JFYBCY 702535 --state alice.counter
wrong
$ cat alice.counter
59945545
```

The second `verify` says `wrong`: the code was taken once, and
`alice.counter` now holds the step after it (59945544 is the step of 30
seconds that began at 10:12:00 UTC on 2026-12-27), as RFC 6238 asks
(5.2: a code that was taken must not be taken again). The secret of the
example is not secret any more; make your own.

The tests:

```bash
bash examples/totp/tests/run.sh
```

take the tools from `ALANG_COMPILER` and `DFVM_AS`, as the other tests
do. `vectors` is also in `selfhost/tests/examples.expect`, so the suites
of the examples run it as machine code for every system, as WebAssembly
and in the iOS simulator.

## How a code is made

```
counter  = for TOTP: (now - T0) / 30, the step of the time
mac      = HMAC-SHA-1(secret, the 8 bytes of counter, big-endian)
offset   = the low 4 bits of the last byte of mac
number   = the 4 bytes of mac from offset on, without the highest bit
code     = number modulo 10^6, with zeros in front
```

That is the whole of it: the server and the app share the secret and
know the time, so each makes the code and the server compares. A code
says nothing about the secret, and is good for 30 seconds; the server
takes the step before and after too, for a clock that is a little off
and for the time the person needed to type it.

`lib/totp.al` makes the code in a time that does not depend on the
secret: it takes the four bytes from every offset and keeps those of the
right one with a mask, and the modulo is made by subtraction with masks
(a division takes longer for some numbers). Every code of the window is
made and compared, so the time of `verify` does not tell whether, or
where, the code was right. The compiler checks that (`secret key`;
`SYNTAX.md`, "Secrets and time"). The guide has the library:
`docs/guide/libraries.md`, "One-time passwords".
