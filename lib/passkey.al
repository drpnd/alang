// lib/passkey.al: passkeys (WebAuthn Level 3, FIDO2) for the server of a
// web or iOS app: the relying party, which makes the options that a page
// gives to the browser (web_passkey_create, web_passkey_get of lib/web.al)
// and an app to iOS (ios_passkey_create, ios_passkey_get of lib/ios.al),
// and checks what comes back, when a user makes a passkey and when the
// user signs in with it.
//
//   import "lib/passkey.al"
//
//   let rp: *PasskeyRp = passkey_rp("example.org", "Example", "https://example.org")
//
//   // a new passkey for a user: the options go to the page or the app
//   passkey_register_options(rp, b, user_id, "ann", "Ann", none)
//   ... the answer of the browser or of iOS comes back as body ...
//   let cred = make(PasskeyCred)
//   if passkey_register(rp, body, cred) == PK_OK {
//       ... keep cred (passkey_cred_put) with the user ...
//   }
//
//   // signing in
//   passkey_login_options(rp, b, none, none)      // any passkey of this site
//   ... the answer comes back as body ...
//   let a = make(PasskeyAssertion)
//   if passkey_login_read(rp, body, a) == PK_OK {
//       let cred: *PasskeyCred = ... the one whose id is a.id ...
//       if passkey_login(rp, a, cred) == PK_OK {
//           ... the user of cred.user is in; keep cred (its counter) ...
//       }
//   }
//
// The options and the answers are JSON in the forms of WebAuthn Level 3
// (PublicKeyCredentialCreationOptionsJSON, RegistrationResponseJSON and
// the two of authentication): bytes in base64url without =.  web/page.js
// and AlangKit speak the same, so one server takes both.
//
// The relying party (rp) is a site: its RP ID is its domain
// ("example.org", or "localhost" while it is made), and its origins are
// where pages and apps may ask from: "https://example.org", "http://
// localhost:8080" (browsers take passkeys over http only on localhost).
// An iOS app asks with the origin "https://" and the RP ID, so the origin
// of the site is enough when the app is associated with the domain
// (apple-app-site-association, passkey_apple_site).
//
// Every options makes a challenge of 32 random bytes that rp keeps until
// an answer with it comes, once, or until its time is over (rp.timeout,
// 5 minutes).  An answer whose challenge rp does not have is refused, so
// an answer works once.  The challenges are in rp: call the functions of
// one rp from one thread at a time (as the coroutines of one scheduler
// do).
//
// What is checked, as section 7 of WebAuthn says: the type, challenge and
// origin of the client data (crossOrigin true is refused), the hash of
// the RP ID in the authenticator data, the user's presence (UP) and, with
// rp.verify == PK_VERIFY_REQUIRED, that the user was verified (UV), the
// flags of backup (BS without BE is refused, and BE may not change), the
// algorithm of the key against those of rp.algs, the attestation
// (below), the signature over the authenticator data and the hash of the
// client data, a counter that does not go up (unless both are 0, as with
// most passkeys), and that the passkey is the one of the user the
// options were for.  The algorithms (COSE): ES256 (-7, P-256), EdDSA (-8,
// Ed25519), ES384 (-35, P-384), RS256 (-257, RSA PKCS #1 v1.5) and PS256
// (-37, RSA-PSS); rp.algs offers -8, -7 and -257 unless a program sets
// others.  RSA keys have 2048 bits or more.
//
// Attestation, which says what made the passkey: rp.attestation ==
// PK_ATTEST_NONE (what browsers and iOS give by themselves) asks for
// none and takes any; the formats this file reads are still checked:
// "none", "packed" (self, or by a certificate with x5c) and "fido-u2f".
// PK_ATTEST_DIRECT asks for one and takes only a passkey whose
// attestation is signed by a certificate; with rp.roots (lib/x509.al:
// x509_store_pem of the roots of the makers of authenticators) its chain
// must go up to one of them.  cred.attestation says what it was:
// PK_ATT_NONE, PK_ATT_SELF, PK_ATT_BASIC (a certificate whose chain was
// not checked), PK_ATT_ROOT, PK_ATT_OTHER (a format not read here: "tpm",
// "android-key", "apple", ...).
//
// The results: PK_OK (0), or a reason (PK_BAD, PK_CHALLENGE, ...), and
// rp.why says what was wrong in words.
//
// Import it as import "lib/passkey.al" (it imports lib/cbor.al,
// lib/base64.al, lib/json.al, lib/x509.al, which brings lib/p256.al,
// lib/p384.al, lib/ed25519.al and lib/rsa.al, lib/sha256.al and
// lib/str.al).

import "lib/cbor.al"
import "lib/base64.al"
import "lib/json.al"
import "lib/x509.al"
import "lib/sha256.al"
import "lib/str.al"

// The algorithms (COSE).
const PK_ES256 = -7
const PK_EDDSA = -8
const PK_ES384 = -35
const PK_PS256 = -37
const PK_RS256 = -257

// The results.
const PK_OK = 0
const PK_BAD = 1            // not JSON, CBOR or the authenticator data of
                            // WebAuthn, or a field missing
const PK_CHALLENGE = 2      // a challenge that rp did not make, has had an
                            // answer to, or whose time is over
const PK_TYPE = 3           // the client data is of the other ceremony
const PK_ORIGIN = 4         // a page or an app of another origin asked
const PK_RP = 5             // the passkey is of another RP ID
const PK_USER = 6           // the user was not present, or not verified
const PK_KEY = 7            // a key or an algorithm that rp does not take
const PK_SIGNATURE = 8      // the signature does not hold
const PK_ATTESTATION = 9    // the attestation does not hold, or is not one
                            // that rp wants
const PK_COUNTER = 10       // the counter went back: maybe a copy of the
                            // authenticator
const PK_CREDENTIAL = 11    // the passkey is not the one of the user, or
                            // not the one asked about

// rp.verify: userVerification of the options; with REQUIRED the flag UV
// must be set.
const PK_VERIFY_DISCOURAGED = 0
const PK_VERIFY_PREFERRED = 1
const PK_VERIFY_REQUIRED = 2

// rp.resident: residentKey of the options (a passkey is a discoverable
// credential: REQUIRED).
const PK_RESIDENT_DISCOURAGED = 0
const PK_RESIDENT_PREFERRED = 1
const PK_RESIDENT_REQUIRED = 2

// rp.attestation
const PK_ATTEST_NONE = 0
const PK_ATTEST_DIRECT = 1

// cred.attestation
const PK_ATT_NONE = 0
const PK_ATT_SELF = 1
const PK_ATT_BASIC = 2
const PK_ATT_ROOT = 3
const PK_ATT_OTHER = 4

// The flags of the authenticator data.
const PK_FLAG_UP = 1        // the user was present
const PK_FLAG_UV = 4        // the user was verified
const PK_FLAG_BE = 8        // the passkey may be backed up (synced)
const PK_FLAG_BS = 16       // it is backed up
const PK_FLAG_AT = 64       // attested credential data follows
const PK_FLAG_ED = 128      // extensions follow

// The kinds of challenges.
const PK_REGISTER = 1
const PK_LOGIN = 2

const PK_ORIGINS = 8        // the most origins of an rp
const PK_PENDING = 256      // the most challenges an rp keeps at a time

// A challenge that waits for its answer.
struct PasskeyPending {
    kind: i64,              // PK_REGISTER, PK_LOGIN; 0 a free place
    challenge: [u8],        // 32 bytes
    user: [u8],             // the user the options were for (empty: any)
    until: i64              // when its time is over (__time_ns)
}

// A relying party: a site, its passkeys and its challenges.
struct PasskeyRp {
    id: string,             // the RP ID: the domain of the site
    name: string,           // the name the user sees
    origins: [string],      // where pages and apps may ask from
    n_origins: i64,
    algs: [i64],            // the algorithms it offers and takes, the
                            // first the one it likes best
    timeout: i64,           // milliseconds an answer may take (300000)
    verify: i64,            // PK_VERIFY_...
    resident: i64,          // PK_RESIDENT_...
    attestation: i64,       // PK_ATTEST_...
    roots: *X509Store,      // roots of attestations, 0 for none
    hash: [u8],             // SHA-256 of the RP ID
    pending: [PasskeyPending],
    why: string             // what was wrong, in words
}

// A passkey of a user, as the server keeps it.
struct PasskeyCred {
    id: [u8],               // the credential ID
    key: [u8],              // the public key (COSE_Key)
    alg: i64,               // its algorithm (PK_ES256, ...)
    user: [u8],             // the user handle (user.id of the options)
    count: i64,             // the counter of the last signature
    flags: i64,             // the flags of the last authenticator data
    aaguid: [u8],           // what made it (16 bytes; zeros: not said)
    attestation: i64,       // PK_ATT_...
    transports: string      // how the browser reaches it ("internal,hybrid")
}

// An answer at sign-in, read: its passkey is to be found by id.
struct PasskeyAssertion {
    id: [u8],               // the credential ID of the passkey used
    user: [u8],             // the user handle it gave (empty when none)
    want: [u8],             // the user the options were for (empty: any)
    client: [u8],           // clientDataJSON
    auth: [u8],             // authenticatorData
    sig: [u8]               // signature
}

// The authenticator data, read: ok false when it is not right.
struct PkAuth {
    ok: bool,
    flags: i64,
    count: i64,
    cred: i64,              // where the credential ID starts (AT), -1
    cred_len: i64,
    key: i64,               // where the public key starts
    key_end: i64
}

// === The relying party ===

// A relying party for the RP ID id (the domain of the site), whose name
// the user sees, that takes answers from origin ("https://example.org").
fn passkey_rp(id: string, name: string, origin: string) (rp: *PasskeyRp) {
    mut rp = make(PasskeyRp)
    mut rp.id = id
    mut rp.name = name
    mut rp.origins = make([string], PK_ORIGINS)
    mut rp.origins[0] = origin
    mut rp.n_origins = 1
    mut rp.algs = [PK_EDDSA, PK_ES256, PK_RS256]
    mut rp.timeout = 300000
    mut rp.verify = PK_VERIFY_PREFERRED
    mut rp.resident = PK_RESIDENT_REQUIRED
    mut rp.attestation = PK_ATTEST_NONE
    mut rp.hash = make([u8], 32)
    sha256(view([u8], id, __str_len(id)), rp.hash)
    mut rp.pending = make([PasskeyPending], PK_PENDING)
    mut rp.why = ""
}

// Another origin that rp takes answers from: true, or false when it has
// PK_ORIGINS already.
fn passkey_rp_origin(rp: *PasskeyRp, origin: string) (ok: bool) {
    mut ok = rp.n_origins < PK_ORIGINS
    if ok {
        mut rp.origins[rp.n_origins] = origin
        mut rp.n_origins = rp.n_origins + 1
    }
}

// The file /.well-known/apple-app-site-association of the site at the
// end of b, which lets the iOS apps of apps ("TEAMID.BUNDLE_ID", as
// "ABCDE12345.com.example.app") use the passkeys of its domain; the app
// has the entitlement webcredentials:DOMAIN (com.apple.developer.
// associated-domains).
fn passkey_apple_site(b: *Buf, apps: [string]) {
    buf_str(b, "{\"webcredentials\":{\"apps\":[")
    for i in 0..apps.len {
        if i > 0 { buf_byte(b, ',') }
        json_put_cstr(b, apps[i])
    }
    buf_str(b, "]}}")
}

fn pk_fail(rp: *PasskeyRp, code: i64, why: string) (r: i64) {
    mut rp.why = why
    mut r = code
}

// true when a and b have the same bytes.
fn pk_same(a: [u8], b: [u8]) (yes: bool) {
    mut yes = a.len == b.len
    if !yes { return }
    let d: i64 = 0
    for i in 0..a.len {
        mut d = d | (a[i] ^ b[i])
    }
    mut yes = d == 0
}

// An empty slice that free may be given.
fn pk_empty() (r: [u8]) {
    mut r = view([u8], 0, 0)
}

// A copy of the bytes, in a slice of its own.
fn pk_copy(a: [u8]) (r: [u8]) {
    mut r = make([u8], a.len)
    for i in 0..a.len {
        mut r[i] = a[i]
    }
}

// === Challenges ===

// A new challenge of the kind for the user (empty: any): its 32 bytes, a
// view into rp, or an empty slice without random bytes.  Old ones go
// first; when PK_PENDING wait, the one whose time ends first.
fn pk_pending_add(rp: *PasskeyRp, kind: i64, user: [u8]) (challenge: [u8]) {
    let now: i64 = __time_ns()
    let at: i64 = -1
    let first: i64 = -1
    for i in 0..rp.pending.len {
        let p: *PasskeyPending = &rp.pending[i]
        if p.kind != 0 && p.until < now { pk_pending_drop(p) }
        if p.kind == 0 && at < 0 { mut at = i }
        if p.kind != 0 && (first < 0 || p.until < rp.pending[first].until) { mut first = i }
    }
    if at < 0 {
        mut at = first
        pk_pending_drop(&rp.pending[at])
    }
    let p: *PasskeyPending = &rp.pending[at]
    mut challenge = pk_empty()
    if p.challenge.len != 32 {
        free(p.challenge)
        mut p.challenge = make([u8], 32)
    }
    if __random(p.challenge.ptr, 32) != 0 { return }
    mut p.kind = kind
    mut p.user = pk_copy(user)
    mut p.until = now + rp.timeout * 1000000
    mut challenge = p.challenge
}

fn pk_pending_drop(p: *PasskeyPending) {
    mut p.kind = 0
    free(p.user)
    mut p.user = pk_empty()
}

// The challenge c of the kind, taken: the user its options were for (a
// slice of the caller's), and true; false when rp does not have it (or
// its time is over).
fn pk_pending_take(rp: *PasskeyRp, kind: i64, c: [u8]) (user: [u8], found: bool) {
    mut found = false
    mut user = pk_empty()
    let now: i64 = __time_ns()
    for i in 0..rp.pending.len {
        let p: *PasskeyPending = &rp.pending[i]
        if p.kind != 0 && p.until < now { pk_pending_drop(p) }
        if !found && p.kind == kind && pk_same(p.challenge, c) {
            mut found = true
            mut user = p.user
            mut p.user = pk_empty()
            mut p.kind = 0
        }
    }
}

// === Options ===

fn pk_b64_str(b: *Buf, bytes: [u8]) {
    buf_byte(b, '"')
    b64url_put(b, bytes)
    buf_byte(b, '"')
}

fn pk_verify_word(v: i64) (r: string) {
    mut r = "preferred"
    if v == PK_VERIFY_REQUIRED { mut r = "required" }
    if v == PK_VERIFY_DISCOURAGED { mut r = "discouraged" }
}

// A list of credentials ({"type":"public-key","id":...}) at the end of b.
fn pk_cred_list(b: *Buf, ids: [[u8]]) {
    buf_byte(b, '[')
    for i in 0..ids.len {
        if i > 0 { buf_byte(b, ',') }
        buf_str(b, "{\"type\":\"public-key\",\"id\":")
        pk_b64_str(b, ids[i])
        buf_byte(b, '}')
    }
    buf_byte(b, ']')
}

// The options for a new passkey of a user, as JSON at the end of b: 0, or
// -1 when user is empty or longer than 64 bytes or there are no random
// bytes.  user is the user handle, the bytes by which the passkey knows
// its user (WebAuthn wants random bytes, not a name or an address: 16 of
// __random do); name and display are what the user sees ("ann@example.org",
// "Ann"); exclude has the credential IDs of the user's passkeys, so that
// an authenticator that has one makes no second.
fn passkey_register_options(rp: *PasskeyRp, b: *Buf, user: [u8], name: string, display: string, exclude: [[u8]]) (r: i64) {
    mut r = -1
    if user.len == 0 || user.len > 64 { return }
    let c: [u8] = pk_pending_add(rp, PK_REGISTER, user)
    if c.len == 0 { return }
    buf_str(b, "{\"rp\":{\"id\":")
    json_put_cstr(b, rp.id)
    buf_str(b, ",\"name\":")
    json_put_cstr(b, rp.name)
    buf_str(b, "},\"user\":{\"id\":")
    pk_b64_str(b, user)
    buf_str(b, ",\"name\":")
    json_put_cstr(b, name)
    buf_str(b, ",\"displayName\":")
    json_put_cstr(b, display)
    buf_str(b, "},\"challenge\":")
    pk_b64_str(b, c)
    buf_str(b, ",\"pubKeyCredParams\":[")
    for i in 0..rp.algs.len {
        if i > 0 { buf_byte(b, ',') }
        buf_str(b, "{\"type\":\"public-key\",\"alg\":")
        buf_num(b, rp.algs[i])
        buf_byte(b, '}')
    }
    buf_str(b, "],\"timeout\":")
    buf_num(b, rp.timeout)
    buf_str(b, ",\"excludeCredentials\":")
    pk_cred_list(b, exclude)
    buf_str(b, ",\"authenticatorSelection\":{\"residentKey\":")
    if rp.resident == PK_RESIDENT_REQUIRED {
        buf_str(b, "\"required\",\"requireResidentKey\":true")
    } else if rp.resident == PK_RESIDENT_PREFERRED {
        buf_str(b, "\"preferred\",\"requireResidentKey\":false")
    } else {
        buf_str(b, "\"discouraged\",\"requireResidentKey\":false")
    }
    buf_str(b, ",\"userVerification\":\"")
    buf_str(b, pk_verify_word(rp.verify))
    buf_str(b, "\"},\"attestation\":\"")
    if rp.attestation == PK_ATTEST_DIRECT {
        buf_str(b, "direct")
    } else {
        buf_str(b, "none")
    }
    buf_str(b, "\",\"extensions\":{\"credProps\":true}}")
    mut r = 0
}

// The options for signing in, as JSON at the end of b: 0, or -1 without
// random bytes.  user is the user handle of the user who signs in when
// the site knows who it is (the user wrote a name), and allow the
// credential IDs of that user's passkeys; with both empty, any passkey of
// the site is taken, and the user picks one (the user handle of the
// answer says whose it is).
fn passkey_login_options(rp: *PasskeyRp, b: *Buf, user: [u8], allow: [[u8]]) (r: i64) {
    mut r = -1
    let c: [u8] = pk_pending_add(rp, PK_LOGIN, user)
    if c.len == 0 { return }
    buf_str(b, "{\"challenge\":")
    pk_b64_str(b, c)
    buf_str(b, ",\"timeout\":")
    buf_num(b, rp.timeout)
    buf_str(b, ",\"rpId\":")
    json_put_cstr(b, rp.id)
    buf_str(b, ",\"allowCredentials\":")
    pk_cred_list(b, allow)
    buf_str(b, ",\"userVerification\":\"")
    buf_str(b, pk_verify_word(rp.verify))
    buf_str(b, "\"}")
    mut r = 0
}

// === Reading the answers ===

// The bytes of the base64url string n of s (JSON), in a slice of their
// own, and true; false when n is no such string.
fn pk_b64(s: [u8], tape: [i64], n: i64) (bytes: [u8], ok: bool) {
    mut ok = false
    mut bytes = pk_empty()
    if json_kind(tape, n) != JSON_STRING { return }
    let text: [u8] = make([u8], json_str_max(tape, n) + 1)
    let k: i64 = json_str(s, tape, n, text)
    if k >= 0 {
        let out: [u8] = make([u8], b64_size(text[0..k]))
        let m: i64 = b64url_into(out, text[0..k])
        if m >= 0 {
            mut bytes = pk_copy(out[0..m])
            mut ok = true
        }
        free(out)
    }
    free(text)
}

// The string n of s (JSON) as a string of its own (str_free), or ""
// when n is no string or an empty one.
fn pk_str(s: [u8], tape: [i64], n: i64) (r: string) {
    mut r = ""
    if json_kind(tape, n) != JSON_STRING { return }
    let text: [u8] = make([u8], json_str_max(tape, n) + 1)
    let k: i64 = json_str(s, tape, n, text)
    if k > 0 { mut r = str_from(text[0..k]) }
    free(text)
}

// The client data (clientDataJSON) of an answer of the kind, checked:
// its type, its origin and its challenge, which rp gives up.  The user
// its options were for into user (a slice of the caller's).
fn pk_client(rp: *PasskeyRp, kind: i64, c: [u8]) (r: i64, user: [u8]) {
    mut user = pk_empty()
    mut r = pk_fail(rp, PK_BAD, "the client data is not JSON of WebAuthn")
    let tape: [i64] = make([i64], json_tape_words(c.len))
    if json_parse(c, tape) < 1 || json_kind(tape, 0) != JSON_OBJECT {
        free(tape)
        return
    }
    let t: i64 = json_member(c, tape, 0, "type")
    let ch: i64 = json_member(c, tape, 0, "challenge")
    let o: i64 = json_member(c, tape, 0, "origin")
    let x: i64 = json_member(c, tape, 0, "crossOrigin")
    let (challenge, ok) = pk_b64(c, tape, ch)
    if json_kind(tape, t) != JSON_STRING || json_kind(tape, o) != JSON_STRING || !ok {
        free(tape)
        free(challenge)
        return
    }
    if kind == PK_REGISTER && json_str_is(c, tape, t, "webauthn.create") != 1 {
        mut r = pk_fail(rp, PK_TYPE, "the client data is not of a new passkey (webauthn.create)")
    } else if kind == PK_LOGIN && json_str_is(c, tape, t, "webauthn.get") != 1 {
        mut r = pk_fail(rp, PK_TYPE, "the client data is not of a sign-in (webauthn.get)")
    } else if json_kind(tape, x) == JSON_TRUE {
        mut r = pk_fail(rp, PK_ORIGIN, "a page of another origin asked (crossOrigin)")
    } else {
        let known: bool = false
        for i in 0..rp.n_origins {
            if json_str_is(c, tape, o, rp.origins[i]) == 1 { mut known = true }
        }
        if !known {
            mut r = pk_fail(rp, PK_ORIGIN, "the origin is not one of the site")
        } else {
            let (u, found) = pk_pending_take(rp, kind, challenge)
            if found {
                mut user = u
                mut r = PK_OK
            } else {
                mut r = pk_fail(rp, PK_CHALLENGE, "the challenge is not one of this server, has been answered, or is too old")
            }
        }
    }
    free(tape)
    free(challenge)
}

// The authenticator data d read.
fn pk_auth(d: [u8]) (a: PkAuth) {
    mut a.ok = false
    mut a.cred = -1
    if d.len < 37 { return }
    mut a.flags = d[32]
    mut a.count = (d[33] << 24) | (d[34] << 16) | (d[35] << 8) | d[36]
    let p: i64 = 37
    if (a.flags & PK_FLAG_AT) != 0 {
        if d.len < 55 { return }
        let n: i64 = (d[53] << 8) | d[54]
        if n == 0 || n > 1023 || 55 + n >= d.len { return }
        mut a.cred = 55
        mut a.cred_len = n
        let k: Cbor = cbor_at(d, 55 + n)
        if k.major != CBOR_MAP { return }
        mut a.key = 55 + n
        mut a.key_end = k.end
        mut p = k.end
    }
    if (a.flags & PK_FLAG_ED) != 0 {
        let e: Cbor = cbor_at(d, p)
        if e.major != CBOR_MAP { return }
        mut p = e.end
    }
    // the bits 1 and 5 are reserved; what is left is not right
    mut a.ok = p == d.len
}

// The flags of the authenticator data a against what rp wants.
fn pk_flags(rp: *PasskeyRp, a: PkAuth) (r: i64) {
    mut r = PK_OK
    if (a.flags & PK_FLAG_UP) == 0 {
        mut r = pk_fail(rp, PK_USER, "the user was not present (UP)")
    } else if rp.verify == PK_VERIFY_REQUIRED && (a.flags & PK_FLAG_UV) == 0 {
        mut r = pk_fail(rp, PK_USER, "the user was not verified (UV)")
    } else if (a.flags & PK_FLAG_BS) != 0 && (a.flags & PK_FLAG_BE) == 0 {
        mut r = pk_fail(rp, PK_BAD, "the authenticator data says backed up (BS) but not that it may be (BE)")
    }
}

// === Keys and signatures ===

// The COSE_Key cose read into k (key_kind, key, rsa_n, rsa_e, as
// lib/x509.al has them), with pt (97 bytes) for the point of an EC key:
// its algorithm, or 0 when it is not one this file takes.
fn pk_cose(cose: [u8], k: *X509, pt: [u8]) (alg: i64) {
    mut alg = 0
    mut k.key_kind = 0
    let m: Cbor = cbor_at(cose, 0)
    if m.major != CBOR_MAP || m.end != cose.len { return }
    let kty: Cbor = cbor_get_int(cose, m, 1)
    let a: Cbor = cbor_get_int(cose, m, 3)
    if !cbor_is_int(kty) || !cbor_is_int(a) { return }
    let crv: Cbor = cbor_get_int(cose, m, -1)
    let x: Cbor = cbor_get_int(cose, m, -2)
    let y: Cbor = cbor_get_int(cose, m, -3)
    if kty.value == 2 && (a.value == PK_ES256 || a.value == PK_ES384) {
        // EC2: crv 1 (P-256) or 2 (P-384), x and y
        let n: i64 = 32
        if a.value == PK_ES384 { mut n = 48 }
        let curve: i64 = 1
        if n == 48 { mut curve = 2 }
        if !cbor_is_int(crv) || crv.value != curve { return }
        if x.major != CBOR_BYTES || y.major != CBOR_BYTES || x.value != n || y.value != n { return }
        mut pt[0] = 4
        for i in 0..n {
            mut pt[1 + i] = cose[x.start + i]
            mut pt[1 + n + i] = cose[y.start + i]
        }
        mut k.key = pt[0..1 + 2 * n]
        mut k.key_kind = x509_ec256()
        if n == 48 { mut k.key_kind = x509_ec384() }
        mut alg = a.value
    } else if kty.value == 1 && a.value == PK_EDDSA {
        // OKP: crv 6 (Ed25519), x
        if !cbor_is_int(crv) || crv.value != 6 || x.major != CBOR_BYTES || x.value != 32 { return }
        mut k.key = cbor_bytes(cose, x)
        mut k.key_kind = x509_ed25519()
        mut alg = a.value
    } else if kty.value == 3 && (a.value == PK_RS256 || a.value == PK_PS256) {
        // RSA: n (-1) and e (-2), as big-endian bytes
        if crv.major != CBOR_BYTES || x.major != CBOR_BYTES { return }
        let rn: [u8] = rsa_strip(cbor_bytes(cose, crv))
        let re: [u8] = rsa_strip(cbor_bytes(cose, x))
        if rn.len < 256 || rn.len > 1024 || re.len == 0 || re.len > 8 { return }
        mut k.rsa_n = rn
        mut k.rsa_e = re
        mut k.key_kind = x509_rsa()
        mut alg = a.value
    }
}

// true when sig is the signature of msg with the algorithm alg by the
// key k (of a certificate, or read by pk_cose).
fn pk_check(k: *X509, alg: i64, msg: [u8], sig: [u8]) (ok: bool) {
    mut ok = false
    if alg == PK_ES256 && k.key_kind == x509_ec256() {
        mut ok = x509_ecdsa(k, 256, msg, sig)
    } else if alg == PK_ES384 && k.key_kind == x509_ec384() {
        mut ok = x509_ecdsa(k, 384, msg, sig)
    } else if alg == PK_EDDSA && k.key_kind == x509_ed25519() {
        mut ok = ed25519_verify(k.key, msg, sig) == 1
    } else if (alg == PK_RS256 || alg == PK_PS256) && k.key_kind == x509_rsa() {
        let dg: [u8] = make([u8], 32)
        sha256(msg, dg)
        if alg == PK_RS256 {
            mut ok = rsa_verify_pkcs1(k.rsa_n, k.rsa_e, 256, dg, sig)
        } else {
            mut ok = rsa_verify_pss(k.rsa_n, k.rsa_e, 256, dg, sig, 32)
        }
        free(dg)
    }
}

// true when sig is the signature of msg by the COSE_Key cose of the
// algorithm alg.
fn pk_key_check(cose: [u8], alg: i64, msg: [u8], sig: [u8]) (ok: bool) {
    mut ok = false
    let k = make(X509)
    let pt: [u8] = make([u8], 97)
    if pk_cose(cose, k, pt) == alg && alg != 0 { mut ok = pk_check(k, alg, msg, sig) }
    free(pt)
    free(k)
}

// authenticatorData || SHA-256(clientDataJSON), what is signed.
fn pk_signed(auth: [u8], client: [u8]) (m: [u8]) {
    mut m = make([u8], auth.len + 32)
    for i in 0..auth.len {
        mut m[i] = auth[i]
    }
    sha256(client, m[auth.len..m.len])
}

// === Attestation ===

// The value of the attribute oid (hex of its DER) of the Name n (DER,
// whole): its bytes, or empty.
fn pk_name_attr(n: [u8], oid: string) (r: [u8]) {
    mut r = n[0..0]
    let top: i64 = der_want(n, 0, n.len, 0x30)
    if top < 0 { return }
    let end: i64 = g_der_end
    let q: i64 = top
    while q < end {
        let set: i64 = der_want(n, q, end, 0x31)
        if set < 0 { return }
        let se: i64 = g_der_end
        let k: i64 = set
        while k < se {
            let atv: i64 = der_want(n, k, se, 0x30)
            if atv < 0 { return }
            let ae: i64 = g_der_end
            let o: i64 = der_want(n, atv, ae, 6)
            if o < 0 { return }
            let oe: i64 = g_der_end
            let v: i64 = der_at(n, oe, ae)
            if v < 0 { return }
            if der_is(n, o, oe - o, oid) { mut r = n[v..g_der_end] }
            mut k = ae
        }
        mut q = se
    }
}

// The extension oid (hex) of the certificate c: its value (inside the
// OCTET STRING), and whether it is critical; found false when it has none.
fn pk_cert_ext(c: *X509, oid: string) (value: [u8], critical: bool, found: bool) {
    mut value = c.tbs[0..0]
    mut critical = false
    mut found = false
    let t: [u8] = c.tbs
    let top: i64 = der_want(t, 0, t.len, 0x30)
    if top < 0 { return }
    let end: i64 = g_der_end
    let q: i64 = top
    while q < end {
        let x: i64 = der_at(t, q, end)
        if x < 0 { return }
        let xe: i64 = g_der_end
        if g_der_tag == 0xa3 {
            let l: i64 = der_want(t, x, xe, 0x30)
            if l < 0 { return }
            let k: i64 = l
            while k < xe {
                let one: i64 = der_want(t, k, xe, 0x30)
                if one < 0 { return }
                let oe: i64 = g_der_end
                let o: i64 = der_want(t, one, oe, 6)
                if o < 0 { return }
                let after: i64 = g_der_end
                if der_is(t, o, after - o, oid) {
                    let v: i64 = der_at(t, after, oe)
                    if v < 0 { return }
                    if g_der_tag == 1 {
                        mut critical = g_der_end > v && t[v] != 0
                        mut v = der_at(t, g_der_end, oe)
                        if v < 0 { return }
                    }
                    if g_der_tag != 4 { return }
                    mut value = t[v..g_der_end]
                    mut found = true
                }
                mut k = oe
            }
        }
        mut q = xe
    }
}

// The checks of a certificate of a packed attestation (WebAuthn 8.2.1):
// not a CA, the unit "Authenticator Attestation", and the AAGUID of its
// extension (when it has one) the one of the authenticator data.
fn pk_packed_cert(rp: *PasskeyRp, c: *X509, aaguid: [u8]) (r: i64) {
    mut r = PK_OK
    let ou: [u8] = pk_name_attr(c.subject, "55040b")
    let want: string = "Authenticator Attestation"
    if c.ca != 0 {
        mut r = pk_fail(rp, PK_ATTESTATION, "the certificate of the attestation has no basic constraints, or is a CA")
    } else if !pk_same(ou, view([u8], want, __str_len(want))) {
        mut r = pk_fail(rp, PK_ATTESTATION, "the certificate of the attestation is not of an Authenticator Attestation")
    } else {
        // id-fido-gen-ce-aaguid, 1.3.6.1.4.1.45724.1.1.4: an OCTET STRING
        let (v, critical, found) = pk_cert_ext(c, "2b0601040182e51c010104")
        if found {
            let ok: bool = !critical && v.len == 18 && v[0] == 4 && v[1] == 16 && pk_same(v[2..18], aaguid)
            if !ok { mut r = pk_fail(rp, PK_ATTESTATION, "the AAGUID of the certificate is not the one of the passkey") }
        }
    }
}

// The certificates of x5c (an array of byte strings of the attestation
// statement at stmt) as a list of views, and the first one read into c:
// an empty list when they are not right.
fn pk_x5c(s: [u8], x5c: Cbor, c: *X509) (chain: [[u8]]) {
    mut chain = make([[u8]], 0)
    if x5c.major != CBOR_ARRAY || x5c.value < 1 || x5c.value > 8 { return }
    let list: [[u8]] = make([[u8]], x5c.value)
    let p: i64 = x5c.start
    for i in 0..x5c.value {
        let it: Cbor = cbor_at(s, p)
        if it.major != CBOR_BYTES {
            free(list)
            return
        }
        mut list[i] = cbor_bytes(s, it)
        mut p = it.end
    }
    if !x509_parse(list[0], c) {
        free(list)
        return
    }
    free(chain)
    mut chain = list
}

// The attestation statement of the format fmt checked: its kind into
// cred.attestation.  ao is the attestation object, stmt its attStmt,
// auth its authData, hash the SHA-256 of the client data.
fn pk_attestation(rp: *PasskeyRp, ao: [u8], fmt: Cbor, stmt: Cbor, auth: [u8], hash: [u8], cred: *PasskeyCred) (r: i64) {
    mut r = PK_OK
    let msg: [u8] = make([u8], auth.len + 32)
    for i in 0..auth.len {
        mut msg[i] = auth[i]
    }
    for i in 0..32 {
        mut msg[auth.len + i] = hash[i]
    }
    let c = make(X509)
    let chain: [[u8]] = make([[u8]], 0)
    if cbor_is_text(ao, fmt, "none") {
        mut cred.attestation = PK_ATT_NONE
        if stmt.value != 0 { mut r = pk_fail(rp, PK_ATTESTATION, "an attestation of none says something") }
    } else if cbor_is_text(ao, fmt, "packed") {
        let alg: Cbor = cbor_get_text(ao, stmt, "alg")
        let sig: Cbor = cbor_get_text(ao, stmt, "sig")
        let x5c: Cbor = cbor_get_text(ao, stmt, "x5c")
        if !cbor_is_int(alg) || sig.major != CBOR_BYTES {
            mut r = pk_fail(rp, PK_ATTESTATION, "a packed attestation without alg or sig")
        } else if x5c.major < 0 {
            // self attestation: signed by the new key itself
            mut cred.attestation = PK_ATT_SELF
            if alg.value != cred.alg {
                mut r = pk_fail(rp, PK_ATTESTATION, "a self attestation with another algorithm than the key's")
            } else if !pk_key_check(cred.key, cred.alg, msg, cbor_bytes(ao, sig)) {
                mut r = pk_fail(rp, PK_ATTESTATION, "the signature of the self attestation does not hold")
            }
        } else {
            free(chain)
            mut chain = pk_x5c(ao, x5c, c)
            mut cred.attestation = PK_ATT_BASIC
            if chain.len == 0 {
                mut r = pk_fail(rp, PK_ATTESTATION, "the certificates of the attestation are not right")
            } else if !pk_check(c, alg.value, msg, cbor_bytes(ao, sig)) {
                mut r = pk_fail(rp, PK_ATTESTATION, "the signature of the attestation does not hold")
            } else {
                mut r = pk_packed_cert(rp, c, cred.aaguid)
            }
        }
    } else if cbor_is_text(ao, fmt, "fido-u2f") {
        let sig: Cbor = cbor_get_text(ao, stmt, "sig")
        let x5c: Cbor = cbor_get_text(ao, stmt, "x5c")
        free(chain)
        mut chain = pk_x5c(ao, x5c, c)
        mut cred.attestation = PK_ATT_BASIC
        let k = make(X509)
        let pt: [u8] = make([u8], 97)
        if sig.major != CBOR_BYTES || chain.len != 1 || c.key_kind != x509_ec256() {
            mut r = pk_fail(rp, PK_ATTESTATION, "a fido-u2f attestation without sig, or not one certificate of P-256")
        } else if pk_cose(cred.key, k, pt) != PK_ES256 {
            mut r = pk_fail(rp, PK_ATTESTATION, "a fido-u2f attestation of a key that is not ES256")
        } else {
            // 00 || rpIdHash || clientDataHash || credentialId || 04 x y
            let u: [u8] = make([u8], 1 + 32 + 32 + cred.id.len + 65)
            mut u[0] = 0
            for i in 0..32 {
                mut u[1 + i] = auth[i]
                mut u[33 + i] = hash[i]
            }
            for i in 0..cred.id.len {
                mut u[65 + i] = cred.id[i]
            }
            for i in 0..65 {
                mut u[65 + cred.id.len + i] = pt[i]
            }
            if !x509_ecdsa(c, 256, u, cbor_bytes(ao, sig)) {
                mut r = pk_fail(rp, PK_ATTESTATION, "the signature of the fido-u2f attestation does not hold")
            }
            free(u)
        }
        free(pt)
        free(k)
    } else {
        mut cred.attestation = PK_ATT_OTHER
    }
    // the chain up to a root
    if r == PK_OK && chain.len > 0 && rp.roots != 0 {
        if x509_check_chain(rp.roots, chain, 0) == 0 {
            mut cred.attestation = PK_ATT_ROOT
        } else if rp.attestation == PK_ATTEST_DIRECT {
            mut r = pk_fail(rp, PK_ATTESTATION, "the certificates of the attestation do not go up to a known root")
        }
    }
    if r == PK_OK && rp.attestation == PK_ATTEST_DIRECT {
        if cred.attestation != PK_ATT_BASIC && cred.attestation != PK_ATT_ROOT {
            mut r = pk_fail(rp, PK_ATTESTATION, "the passkey has no attestation by a certificate, which the site wants")
        } else if rp.roots != 0 && cred.attestation != PK_ATT_ROOT {
            mut r = pk_fail(rp, PK_ATTESTATION, "the attestation does not go up to a known root")
        }
    }
    free(chain)
    free(c)
    free(msg)
}

// === Registration ===

// The transports of the answer (response.transports: an array of short
// words) as one string, "internal,hybrid"; "" when there are none.
fn pk_transports(s: [u8], tape: [i64], resp: i64) (r: string) {
    mut r = ""
    let t: i64 = json_member(s, tape, resp, "transports")
    if json_kind(tape, t) != JSON_ARRAY { return }
    let b = make(Buf)
    buf_init(b, 64)
    for i in 0..json_count(tape, t) {
        let w: i64 = json_item(tape, t, i)
        let ok: bool = json_kind(tape, w) == JSON_STRING && tape[w * 4 + 2] - tape[w * 4 + 1] <= 16
        if ok {
            for k in tape[w * 4 + 1]..tape[w * 4 + 2] {
                let ch: i64 = s[k]
                if !(ch >= 'a' && ch <= 'z') && ch != '-' { mut ok = false }
            }
        }
        if ok && b.len < 128 {
            if b.len > 0 { buf_byte(b, ',') }
            buf_add(b, s[tape[w * 4 + 1]..tape[w * 4 + 2]])
        }
    }
    if b.len > 0 { mut r = str_from(buf_view(b)) }
    buf_free(b)
    free(b)
}

// The answer of the browser or of iOS to the options of
// passkey_register_options (RegistrationResponseJSON) checked: PK_OK and
// the new passkey in cred (whose slices and string are its own:
// passkey_cred_free), or a reason (rp.why).
fn passkey_register(rp: *PasskeyRp, body: [u8], cred: *PasskeyCred) (r: i64) {
    mut *cred = PasskeyCred { transports: "" }
    mut r = pk_fail(rp, PK_BAD, "the answer is not JSON of a new passkey")
    let tape: [i64] = make([i64], json_tape_words(body.len))
    if json_parse(body, tape) < 1 || json_kind(tape, 0) != JSON_OBJECT {
        free(tape)
        return
    }
    let resp: i64 = json_member(body, tape, 0, "response")
    let (id, ok1) = pk_b64(body, tape, json_member(body, tape, 0, "id"))
    let (raw, ok2) = pk_b64(body, tape, json_member(body, tape, 0, "rawId"))
    let (client, ok3) = pk_b64(body, tape, json_member(body, tape, resp, "clientDataJSON"))
    let (ao, ok4) = pk_b64(body, tape, json_member(body, tape, resp, "attestationObject"))
    let typed: bool = json_str_is(body, tape, json_member(body, tape, 0, "type"), "public-key") == 1
    if ok1 && ok2 && ok3 && ok4 && typed && pk_same(id, raw) {
        let (rr, user) = pk_client(rp, PK_REGISTER, client)
        mut r = rr
        if r == PK_OK {
            mut cred.user = user
            mut cred.transports = pk_transports(body, tape, resp)
            mut r = pk_register(rp, ao, client, id, cred)
        } else {
            free(user)
        }
    }
    free(tape)
    free(id)
    free(raw)
    free(client)
    free(ao)
    if r != PK_OK { passkey_cred_free(cred) }
}

// The attestation object ao of the client data client and the credential
// ID id into cred (whose user is there).
fn pk_register(rp: *PasskeyRp, ao: [u8], client: [u8], id: [u8], cred: *PasskeyCred) (r: i64) {
    mut r = pk_fail(rp, PK_BAD, "the attestation object is not CBOR of WebAuthn")
    let top: Cbor = cbor_at(ao, 0)
    if top.major != CBOR_MAP || top.end != ao.len { return }
    let fmt: Cbor = cbor_get_text(ao, top, "fmt")
    let stmt: Cbor = cbor_get_text(ao, top, "attStmt")
    let ad: Cbor = cbor_get_text(ao, top, "authData")
    if fmt.major != CBOR_TEXT || stmt.major != CBOR_MAP || ad.major != CBOR_BYTES { return }
    let auth: [u8] = cbor_bytes(ao, ad)
    let a: PkAuth = pk_auth(auth)
    if !a.ok || a.cred < 0 {
        mut r = pk_fail(rp, PK_BAD, "the authenticator data is not right, or has no credential")
        return
    }
    if !pk_same(auth[0..32], rp.hash) {
        mut r = pk_fail(rp, PK_RP, "the passkey is for another RP ID")
        return
    }
    mut r = pk_flags(rp, a)
    if r != PK_OK { return }
    let cid: [u8] = auth[a.cred..a.cred + a.cred_len]
    if !pk_same(cid, id) {
        mut r = pk_fail(rp, PK_CREDENTIAL, "the credential ID of the answer is not the one of the authenticator data")
        return
    }
    let key: [u8] = auth[a.key..a.key_end]
    let k = make(X509)
    let pt: [u8] = make([u8], 97)
    let alg: i64 = pk_cose(key, k, pt)
    free(pt)
    free(k)
    let offered: bool = false
    for i in 0..rp.algs.len {
        if alg != 0 && rp.algs[i] == alg { mut offered = true }
    }
    if !offered {
        mut r = pk_fail(rp, PK_KEY, "the key is of an algorithm that the site does not take, or is not right")
        return
    }
    mut cred.id = pk_copy(cid)
    mut cred.key = pk_copy(key)
    mut cred.alg = alg
    mut cred.count = a.count
    mut cred.flags = a.flags
    mut cred.aaguid = pk_copy(auth[37..53])
    let hash: [u8] = make([u8], 32)
    sha256(client, hash)
    mut r = pk_attestation(rp, ao, fmt, stmt, auth, hash, cred)
    free(hash)
}

// === Signing in ===

// The answer of the browser or of iOS to the options of
// passkey_login_options (AuthenticationResponseJSON) read, with its client
// data checked (its challenge is given up): PK_OK and a, whose id names
// the passkey to look for (passkey_login checks the rest), or a reason
// (rp.why).  a's slices are its own: passkey_assertion_free.
fn passkey_login_read(rp: *PasskeyRp, body: [u8], a: *PasskeyAssertion) (r: i64) {
    mut *a = PasskeyAssertion { want: pk_empty() }
    mut r = pk_fail(rp, PK_BAD, "the answer is not JSON of a sign-in")
    let tape: [i64] = make([i64], json_tape_words(body.len))
    if json_parse(body, tape) < 1 || json_kind(tape, 0) != JSON_OBJECT {
        free(tape)
        return
    }
    let resp: i64 = json_member(body, tape, 0, "response")
    let (id, ok1) = pk_b64(body, tape, json_member(body, tape, 0, "id"))
    let (raw, ok2) = pk_b64(body, tape, json_member(body, tape, 0, "rawId"))
    let (client, ok3) = pk_b64(body, tape, json_member(body, tape, resp, "clientDataJSON"))
    let (auth, ok4) = pk_b64(body, tape, json_member(body, tape, resp, "authenticatorData"))
    let (sig, ok5) = pk_b64(body, tape, json_member(body, tape, resp, "signature"))
    let uh: i64 = json_member(body, tape, resp, "userHandle")
    let (user, ok6) = pk_b64(body, tape, uh)
    // no userHandle, or null, is no user
    if json_kind(tape, uh) != JSON_STRING { mut ok6 = true }
    let typed: bool = json_str_is(body, tape, json_member(body, tape, 0, "type"), "public-key") == 1
    mut a.id = id
    mut a.client = client
    mut a.auth = auth
    mut a.sig = sig
    mut a.user = user
    if ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && typed && pk_same(id, raw) && id.len > 0 {
        let (rr, want) = pk_client(rp, PK_LOGIN, client)
        mut r = rr
        mut a.want = want
    }
    free(raw)
    free(tape)
}

// The answer a, read by passkey_login_read, checked against the passkey
// cred that the server keeps under a.id: PK_OK, and cred has the new
// counter and flags (to keep), or a reason (rp.why).
fn passkey_login(rp: *PasskeyRp, a: *PasskeyAssertion, cred: *PasskeyCred) (r: i64) {
    mut r = PK_OK
    let pa: PkAuth = pk_auth(a.auth)
    if a.client.len == 0 || a.auth.len == 0 {
        mut r = pk_fail(rp, PK_BAD, "the answer has not been read (passkey_login_read)")
    } else if !pk_same(a.id, cred.id) {
        mut r = pk_fail(rp, PK_CREDENTIAL, "the passkey is not the one asked about")
    } else if a.want.len > 0 && !pk_same(a.want, cred.user) {
        mut r = pk_fail(rp, PK_CREDENTIAL, "the passkey is not one of the user who signs in")
    } else if a.want.len == 0 && a.user.len == 0 {
        mut r = pk_fail(rp, PK_CREDENTIAL, "the answer does not say whose passkey it is (userHandle)")
    } else if a.user.len > 0 && !pk_same(a.user, cred.user) {
        mut r = pk_fail(rp, PK_CREDENTIAL, "the passkey is of another user")
    } else if !pa.ok || pa.cred >= 0 {
        mut r = pk_fail(rp, PK_BAD, "the authenticator data is not right")
    } else if !pk_same(a.auth[0..32], rp.hash) {
        mut r = pk_fail(rp, PK_RP, "the passkey is for another RP ID")
    } else {
        mut r = pk_flags(rp, pa)
    }
    if r != PK_OK { return }
    if (pa.flags & PK_FLAG_BE) != (cred.flags & PK_FLAG_BE) {
        mut r = pk_fail(rp, PK_BAD, "the passkey says otherwise than before whether it may be backed up (BE)")
        return
    }
    let msg: [u8] = pk_signed(a.auth, a.client)
    let ok: bool = pk_key_check(cred.key, cred.alg, msg, a.sig)
    free(msg)
    if !ok {
        mut r = pk_fail(rp, PK_SIGNATURE, "the signature does not hold")
    } else if (pa.count != 0 || cred.count != 0) && pa.count <= cred.count {
        mut r = pk_fail(rp, PK_COUNTER, "the counter of the passkey went back: maybe a copy of the authenticator")
    } else {
        mut cred.count = pa.count
        mut cred.flags = pa.flags
    }
}

// === Keeping passkeys ===

// Give back the slices and the string of cred; it is empty afterwards.
fn passkey_cred_free(cred: *PasskeyCred) {
    free(cred.id)
    free(cred.key)
    free(cred.user)
    free(cred.aaguid)
    if __str_len(cred.transports) > 0 { str_free(cred.transports) }
    mut *cred = PasskeyCred { transports: "" }
}

fn passkey_assertion_free(a: *PasskeyAssertion) {
    free(a.id)
    free(a.user)
    free(a.want)
    free(a.client)
    free(a.auth)
    free(a.sig)
    mut *a = PasskeyAssertion { want: pk_empty() }
}

// cred as one line of JSON at the end of b, which passkey_cred_read reads.
fn passkey_cred_put(b: *Buf, cred: *PasskeyCred) {
    buf_str(b, "{\"id\":")
    pk_b64_str(b, cred.id)
    buf_str(b, ",\"key\":")
    pk_b64_str(b, cred.key)
    buf_str(b, ",\"alg\":")
    buf_num(b, cred.alg)
    buf_str(b, ",\"user\":")
    pk_b64_str(b, cred.user)
    buf_str(b, ",\"count\":")
    buf_num(b, cred.count)
    buf_str(b, ",\"flags\":")
    buf_num(b, cred.flags)
    buf_str(b, ",\"aaguid\":")
    pk_b64_str(b, cred.aaguid)
    buf_str(b, ",\"attestation\":")
    buf_num(b, cred.attestation)
    buf_str(b, ",\"transports\":")
    json_put_cstr(b, cred.transports)
    buf_byte(b, '}')
}

// The JSON of passkey_cred_put read into cred (its own slices and
// string): true, or false when s is not such JSON (cred is empty then).
fn passkey_cred_read(s: [u8], cred: *PasskeyCred) (ok: bool) {
    mut *cred = PasskeyCred { transports: "" }
    mut ok = false
    let tape: [i64] = make([i64], json_tape_words(s.len))
    if json_parse(s, tape) < 1 || json_kind(tape, 0) != JSON_OBJECT {
        free(tape)
        return
    }
    let (id, ok1) = pk_b64(s, tape, json_member(s, tape, 0, "id"))
    let (key, ok2) = pk_b64(s, tape, json_member(s, tape, 0, "key"))
    let (user, ok3) = pk_b64(s, tape, json_member(s, tape, 0, "user"))
    let (aaguid, ok4) = pk_b64(s, tape, json_member(s, tape, 0, "aaguid"))
    let alg: i64 = json_member(s, tape, 0, "alg")
    let count: i64 = json_member(s, tape, 0, "count")
    let flags: i64 = json_member(s, tape, 0, "flags")
    let att: i64 = json_member(s, tape, 0, "attestation")
    let tr: i64 = json_member(s, tape, 0, "transports")
    mut cred.id = id
    mut cred.key = key
    mut cred.user = user
    mut cred.aaguid = aaguid
    if ok1 && ok2 && ok3 && ok4 && json_kind(tape, alg) == JSON_NUMBER && json_kind(tape, count) == JSON_NUMBER && json_kind(tape, flags) == JSON_NUMBER {
        mut cred.alg = json_int(s, tape, alg)
        mut cred.count = json_int(s, tape, count)
        mut cred.flags = json_int(s, tape, flags)
        if json_kind(tape, att) == JSON_NUMBER { mut cred.attestation = json_int(s, tape, att) }
        if json_kind(tape, tr) == JSON_STRING { mut cred.transports = pk_str(s, tape, tr) }
        mut ok = id.len > 0 && key.len > 0
    }
    if !ok { passkey_cred_free(cred) }
    free(tape)
}
