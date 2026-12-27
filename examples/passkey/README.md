# Passkeys

Accounts that sign in with passkeys instead of passwords: a server, a page
and an iOS app, all in alang. The server is the relying party of WebAuthn
(`lib/passkey.al`); the page asks the browser (`web_passkey_create`,
`web_passkey_get` of `lib/web.al`), the app asks iOS (`ios_passkey_create`,
`ios_passkey_get` of `lib/ios.al`), and both send the browser's JSON of
WebAuthn Level 3 to the same server.

| File | |
|---|---|
| `server.al` | the server: accounts, their passkeys, sessions; the page and `apple-app-site-association` |
| `web.al`, `index.html` | the page: make an account with a passkey, sign in (also from the autofill of the name), add a passkey |
| `ios.al` | the same as an iOS app |
| `build.sh` | builds the server and the page, and with `--ios` the app for the simulator |
| `tests/` | `run.sh`: the server against an authenticator in Python (`check.py`), and the page in Chrome with its virtual authenticator (`chrome_check.js`) |

## In a browser on this machine

Browsers take passkeys on `https://` pages, and on `http://localhost`:

```bash
bash examples/passkey/build.sh /tmp/alang_passkey
/tmp/alang_passkey/passkey_server 8080 --site /tmp/alang_passkey/site
```

Then open <http://localhost:8080> (not 127.0.0.1: the RP ID is
`localhost`), write a name and press "Create a passkey". The browser asks
for Touch ID, Windows Hello, a phone or a security key. "Sign in with a
passkey" then works without the name, and where the browser offers
passkeys in autofill, the field of the name offers it too. `--keep
accounts.jsonl` keeps the accounts over a new start of the server.

## On a domain, and in the iOS app

iOS gives the passkeys of a domain only to an app that the domain names,
and only over HTTPS. With the domain `example.org` (yours), a team of the
Apple Developer Program (its ID, `ABCDE12345`) and the bundle ID
`org.alang.passkey`:

1. The server, behind HTTPS (a proxy that has the certificate of the
   domain and sends the requests to port 8080):

   ```bash
   passkey_server 8080 --site site --rp example.org --origin https://example.org \
       --app ABCDE12345.org.alang.passkey --keep accounts.jsonl
   ```

   It serves `https://example.org/.well-known/apple-app-site-association`,
   which names the app.

2. The app, with the entitlement `webcredentials:example.org`:

   ```bash
   bash examples/passkey/build.sh --ios --domain example.org /tmp/alang_passkey
   ```

   writes `passkey.entitlements` and the app for the simulator. For an
   iPhone, Xcode signs it with the team; from the top of the
   repository,

   ```bash
   python3 ios/alang-xcode.py --root "$PWD" --team ABCDE12345 /tmp/passkey_xcode \
       examples/passkey/ios.al:Passkey:org.alang.passkey \
       --entitlements /tmp/alang_passkey/passkey.entitlements
   ```

   writes the project, which Xcode builds for the phone. iOS reads the
   file of the domain through Apple's cache; while it is made,
   `--developer` (`webcredentials:example.org?mode=developer`) has a
   device whose Associated Domains Development is on (Settings,
   Developer) read it from the domain itself.

3. In the app, the address `https://example.org`, a name, "Create a
   passkey". A passkey made on the iPhone is in iCloud Keychain, so the
   page of the same domain signs in with it too, and the other way round.

iOS writes `https://example.org` as the origin of the app, so the origin
of the page is enough.

## Tests

```bash
bash examples/passkey/tests/run.sh
```

builds everything (the iOS app on a Mac), runs `check.py` against the
server (accounts, names that are taken, sessions, passkeys of another
server or origin, an answer used twice, the accounts read again by a new
server) and, with deno and Chrome, signs in on the page with the virtual
authenticator of Chrome's DevTools. The library itself is tested by
`lib/tests/run.sh` (`passkey_check.py`: the test vectors of WebAuthn and
answers that must be refused), and the iOS side of AlangKit by
`selfhost/tests/run_ios_tests.sh`.
