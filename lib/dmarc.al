// lib/dmarc.al: DMARC (RFC 7489): does the domain of From stand behind
// the message?  And the organizational domain of a name, from the list
// of public suffixes.
//
//   import "lib/dmarc.al"
//
//   let psl: *DmarcPsl = dmarc_psl_file("public_suffix_list.dat")   // 0 when it cannot be read
//   let res = make(DmarcResult)
//   let r: i64 = dmarc_check(c, psl, msg, spf, dkim, n, res)
//   // r: AUTH_PASS, AUTH_FAIL, AUTH_NONE (the domain asks for nothing),
//   // AUTH_TEMPERROR or AUTH_PERMERROR (no From with one domain);
//   // res.from, res.org, res.policy (DMARC_NONE, DMARC_QUARANTINE or
//   // DMARC_REJECT, for a message that fails), res.pct, res.spf_aligned,
//   // res.dkim_aligned, res.why
//   let what: i64 = dmarc_disposition(res)   // the policy, after pct
//   dmarc_result_free(res)
//
// spf is the SpfResult of spf_check (lib/spf.al) for the message and dkim
// the n results of dkim_verify (lib/dkim.al); lib/mailauth.al makes all
// three and the field Authentication-Results.
//
// The domain is that of the From field of the header: one From field with
// addresses of one domain, else a permerror (RFC 7489, 6.6.1).  Its record
// is the TXT record of _dmarc and the domain that starts with v=DMARC1;
// without one, that of _dmarc and its organizational domain, whose sp=
// then counts (RFC 7489, 6.6.3).  Two records, or one without a p= that is
// right (and without rua=), are no record.  The message passes when SPF
// passed for a domain aligned with that of From, or a DKIM signature
// passed with d= aligned: the same name for adkim=s or aspf=s, the same
// organizational domain for r (the default).  pct= says how many of the
// messages that fail the policy is for; dmarc_disposition chooses with
// __random, and gives the next milder policy to the others, as the RFC
// says.  Reports (rua=, ruf=) are not sent.
//
// The organizational domain of a name is the public suffix that the list
// of public suffixes (https://publicsuffix.org/list/, the text the program
// gives; its rules, wildcards and exceptions) has for it, and one label
// more.  Without a list (psl 0) it is the last two labels of the name,
// which is wrong for names under suffixes such as co.uk: give the list.
// Rules of the list in Unicode match names in UTF-8, not their A-labels.
//
// Import it as import "lib/dmarc.al" (it imports lib/spf.al, lib/dkim.al,
// lib/map.al and lib/str.al).

import "lib/spf.al"
import "lib/dkim.al"
import "lib/map.al"
import "lib/str.al"

// What a domain asks for the messages that fail.
const DMARC_NONE = 0
const DMARC_QUARANTINE = 1
const DMARC_REJECT = 2

struct DmarcResult {
    result: i64,        // AUTH_ (lib/mail.al)
    from: [u8],         // the domain of From, in lower case, a slice of its own
    org: [u8],          // its organizational domain, a slice of its own
    policy: i64,        // DMARC_NONE, DMARC_QUARANTINE, DMARC_REJECT
    pct: i64,           // 0 to 100
    has_record: bool,   // a record was found
    spf_aligned: bool,  // SPF passed for a domain aligned with From
    dkim_aligned: bool, // a DKIM signature passed with d= aligned
    why: string
}

// === Public suffixes ===

struct DmarcPsl {
    rules: *Map<string, i64>   // a name: 1 a rule, 2 the parent of a wildcard (*.name), 4 an exception (!name)
}

// The list of public suffixes of the text t (public_suffix_list.dat): a
// new DmarcPsl that dmarc_psl_free gives back.
fn dmarc_psl(t: [u8]) (r: *DmarcPsl) {
    mut r = make(DmarcPsl)
    let m: *Map<string, i64> = Map::new()
    mut r.rules = m
    let b = make(Buf)
    let i: i64 = 0
    while i < t.len {
        let e: i64 = i
        while e < t.len && t[e] != '\n' {
            mut e = e + 1
        }
        // the rule: the first word of the line, unless it is a comment
        let s: i64 = i
        while s < e && (t[s] == ' ' || t[s] == '\t') {
            mut s = s + 1
        }
        let w: i64 = s
        while w < e && t[w] != ' ' && t[w] != '\t' && t[w] != '\r' {
            mut w = w + 1
        }
        if w > s && !(w > s + 1 && t[s] == '/' && t[s + 1] == '/') {
            let rule: [u8] = t[s..w]
            let bit: i64 = 1
            if rule.len > 2 && rule[0] == '*' && rule[1] == '.' {
                mut bit = 2
                mut rule = rule[2..rule.len]
            } else if rule.len > 1 && rule[0] == '!' {
                mut bit = 4
                mut rule = rule[1..rule.len]
            }
            let k: i64 = buf_clear(b)
            for j in 0..rule.len {
                mut k = buf_byte(b, mail_lower(rule[j]))
            }
            let key: string = str_from(buf_view(b))
            let old: i64 = m.get_or(key, 0)
            // a name that is there keeps its key: this one goes back
            let o: Option<i64> = m.put(key, old | bit)
            if old != 0 { str_free(key) }
        }
        mut i = e + 1
    }
    let k: i64 = buf_free(b)
    free(b)
}

// The list of the file at path, or 0 when it cannot be read.
fn dmarc_psl_file(path: string) (r: *DmarcPsl) {
    mut r = 0
    let fd: i64 = __os_open(path, 0)
    if fd < 0 { return }
    let b = make(Buf)
    let k: i64 = buf_init(b, 1 << 18)
    let go: bool = true
    while go {
        mut k = buf_room(b, 65536)
        let n: i64 = __os_read(fd, b.ptr + b.len, 65536)
        if n > 0 {
            mut b.len = b.len + n
        } else {
            mut go = false
        }
    }
    mut k = __os_close(fd)
    if b.len > 0 { mut r = dmarc_psl(buf_view(b)) }
    mut k = buf_free(b)
    free(b)
}

fn dmarc_psl_free(p: *DmarcPsl) {
    let keys: [string] = p.rules.keys()
    for i in 0..keys.len {
        str_free(keys[i])
    }
    p.rules.free()
    free(p)
}

// The bits of the rules for the name n (in lower case already).
fn dmarc_rule(p: *DmarcPsl, n: [u8]) (r: i64) {
    let key: string = str_from(n)
    mut r = p.rules.get_or(key, 0)
    str_free(key)
}

// The organizational domain of the name d at the end of b, in lower case
// (RFC 7489, 3.2): 1, or 0 without memory.
fn dmarc_org(p: *DmarcPsl, d: [u8], b: *Buf) (r: i64) {
    // the name in lower case, without a dot at its end
    let low: [u8] = dns_new(d.len)
    for i in 0..d.len {
        mut low[i] = u8(mail_lower(d[i]))
    }
    let n: [u8] = low
    if n.len > 0 && n[n.len - 1] == '.' { mut n = n[0..n.len - 1] }
    // where each label starts
    let labels: i64 = 1
    for i in 0..n.len {
        if n[i] == '.' { mut labels = labels + 1 }
    }
    let starts: [i64] = make([i64], labels)
    let k: i64 = 0
    mut starts[0] = 0
    for i in 0..n.len {
        if n[i] == '.' {
            mut k = k + 1
            mut starts[k] = i + 1
        }
    }
    // the labels of the public suffix: by the longest rule, an exception
    // first; one label (the rule *) when no rule matches
    let suffix: i64 = 1
    if p != 0 {
        let exc: i64 = 0 - 1
        for j in 0..labels {
            let s: [u8] = n[starts[j]..n.len]
            let bits: i64 = dmarc_rule(p, s)
            let count: i64 = labels - j
            if (bits & 4) != 0 && exc < 0 { mut exc = count - 1 }
            if (bits & 1) != 0 && count > suffix { mut suffix = count }
            // a wildcard of the parent matches this name
            if j + 1 < labels {
                let parent: i64 = dmarc_rule(p, n[starts[j + 1]..n.len])
                if (parent & 2) != 0 && count > suffix { mut suffix = count }
            }
        }
        if exc >= 0 { mut suffix = exc }
    }
    let take: i64 = suffix + 1
    if take > labels { mut take = labels }
    mut r = buf_add(b, n[starts[labels - take]..n.len])
    free(starts)
    free(low)
}

// true when the domains a and b are aligned: the same for strict, the same
// organizational domain else.
fn dmarc_aligned(p: *DmarcPsl, a: [u8], b: [u8], strict: bool) (r: bool) {
    mut r = mail_same(a, b)
    if r || strict || a.len == 0 || b.len == 0 { return }
    let x = make(Buf)
    let y = make(Buf)
    let k: i64 = dmarc_org(p, a, x)
    mut k = dmarc_org(p, b, y)
    mut r = mail_same(buf_view(x), buf_view(y))
    mut k = buf_free(x)
    mut k = buf_free(y)
    free(x)
    free(y)
}

// === The record ===

struct DmarcRecord {
    p: i64,             // -1 when it is missing or not right
    sp: i64,            // -1 when missing, -2 when not right
    adkim: bool,        // strict
    aspf: bool,
    pct: i64,
    rua: bool
}

// The policy of the word v: DMARC_NONE and the rest, or -1.
fn dmarc_policy_of(v: [u8]) (r: i64) {
    mut r = 0 - 1
    if mail_is(v, "none") { mut r = DMARC_NONE }
    if mail_is(v, "quarantine") { mut r = DMARC_QUARANTINE }
    if mail_is(v, "reject") { mut r = DMARC_REJECT }
}

// The record of the text t into rec: true, or false when t is no record
// of DMARC that can be used.
fn dmarc_record(t: [u8], rec: *DmarcRecord) (r: bool) {
    mut r = false
    let names: [[u8]] = make([[u8]], 32)
    let vals: [[u8]] = make([[u8]], 32)
    let n: i64 = dkim_tags(t, names, vals)
    if n > 0 && dkim_eq(names[0], mail_text("v")) && dkim_eq(vals[0], mail_text("DMARC1")) {
        mut rec.p = 0 - 1
        mut rec.sp = 0 - 1
        mut rec.adkim = false
        mut rec.aspf = false
        mut rec.pct = 100
        mut rec.rua = false
        let ok: bool = true
        for i in 1..n {
            let name: [u8] = names[i]
            let v: [u8] = vals[i]
            if mail_is(name, "p") {
                mut rec.p = dmarc_policy_of(v)
            } else if mail_is(name, "sp") {
                mut rec.sp = dmarc_policy_of(v)
                if rec.sp < 0 { mut rec.sp = 0 - 2 }
            } else if mail_is(name, "adkim") {
                if mail_is(v, "s") {
                    mut rec.adkim = true
                } else if !mail_is(v, "r") {
                    mut ok = false
                }
            } else if mail_is(name, "aspf") {
                if mail_is(v, "s") {
                    mut rec.aspf = true
                } else if !mail_is(v, "r") {
                    mut ok = false
                }
            } else if mail_is(name, "pct") {
                let k: i64 = dkim_num(v)
                if k < 0 || k > 100 {
                    mut ok = false
                } else {
                    mut rec.pct = k
                }
            } else if mail_is(name, "rua") {
                // a URI of mailto: at least
                mut rec.rua = v.len > 7 && mail_is(v[0..7], "mailto:")
            }
        }
        // without a p= that is right, as p=none when there is rua=
        if rec.p < 0 || rec.sp == 0 - 2 {
            if rec.rua {
                mut rec.p = DMARC_NONE
                mut rec.sp = 0 - 1
            } else {
                mut ok = false
            }
        }
        mut r = ok
    }
    free(names)
    free(vals)
}

// The record of _dmarc and the domain d with c into rec: 1 found, 0 none,
// -1 no answer now.
fn dmarc_lookup(c: *DnsConf, d: [u8], rec: *DmarcRecord) (r: i64) {
    mut r = 0
    let q = make(Buf)
    let k: i64 = buf_init(q, d.len + 8)
    mut k = buf_str(q, "_dmarc.")
    mut k = buf_add(q, d)
    let texts: [[u8]] = make([[u8]], 16)
    let n: i64 = dns_txt_with(c, buf_view(q), texts)
    if n == 0 - 2 {
        mut r = 0 - 1
    } else if n > 0 {
        // the records that start with v=DMARC1: one only
        let found: i64 = 0 - 1
        let count: i64 = 0
        for i in 0..n {
            let t: [u8] = texts[i]
            let s: i64 = 0
            while s < t.len && (t[s] == ' ' || t[s] == '\t') {
                mut s = s + 1
            }
            if t.len - s >= 8 && dkim_eq(t[s..s + 8], mail_text("v=DMARC1")) && (t.len - s == 8 || t[s + 8] == ';' || t[s + 8] == ' ' || t[s + 8] == '\t') {
                mut found = i
                mut count = count + 1
            }
        }
        if count == 1 && dmarc_record(texts[found], rec) { mut r = 1 }
        dns_free_all(texts, n)
    }
    free(texts)
    mut k = buf_free(q)
    free(q)
}

// === The check ===

// The domain of the From field of the message msg (one field, addresses
// of one domain) as a new slice in lower case, or an empty one.
fn dmarc_from(msg: [u8]) (r: [u8]) {
    mut r = dns_new(0)
    let h: *MailHead = mail_head(msg, 1000)
    if mail_count(h, "from") == 1 {
        let f: MailField = h.fields[mail_find(h, "from", 0)]
        let addrs: [MailAddr] = make([MailAddr], 8)
        let n: i64 = mail_addrs(f.value, addrs)
        if n > 0 {
            let same: bool = addrs[0].domain.len > 0 && addrs[0].domain[0] != '['
            for i in 1..n {
                if !mail_same(addrs[i].domain, addrs[0].domain) { mut same = false }
            }
            if same {
                free(r)
                mut r = dns_new(addrs[0].domain.len)
                for i in 0..r.len {
                    mut r[i] = u8(mail_lower(addrs[0].domain[i]))
                }
            }
            mail_addrs_free(addrs, n)
        }
        free(addrs)
    }
    mail_head_free(h)
}

// The DMARC check of the message msg with the results of SPF and DKIM for
// it into res: the result.
fn dmarc_check(c: *DnsConf, p: *DmarcPsl, msg: [u8], spf: *SpfResult, dkim: [DkimResult], n: i64, res: *DmarcResult) (r: i64) {
    mut res.from = dmarc_from(msg)
    mut res.policy = DMARC_NONE
    mut res.pct = 100
    mut res.has_record = false
    mut res.spf_aligned = false
    mut res.dkim_aligned = false
    let ob = make(Buf)
    let k: i64 = 0
    if res.from.len > 0 { mut k = dmarc_org(p, res.from, ob) }
    mut res.org = dkim_copy(buf_view(ob))
    mut k = buf_free(ob)
    free(ob)
    mut r = AUTH_PERMERROR
    mut res.why = "no From field with the addresses of one domain"
    if res.from.len == 0 || !spf_name_ok(res.from, false) {
        mut res.result = r
        return
    }
    // the record: of the domain, else of its organizational domain
    let rec = make(DmarcRecord)
    let got: i64 = dmarc_lookup(c, res.from, rec)
    let of_org: bool = false
    if got == 0 && !mail_same(res.org, res.from) {
        mut got = dmarc_lookup(c, res.org, rec)
        mut of_org = got == 1
    }
    if got < 0 {
        mut r = AUTH_TEMPERROR
        mut res.why = "no answer from DNS for the record"
    } else if got == 0 {
        mut r = AUTH_NONE
        mut res.why = "the domain has no record of DMARC"
    } else {
        mut res.has_record = true
        mut res.policy = rec.p
        if of_org && rec.sp >= 0 { mut res.policy = rec.sp }
        mut res.pct = rec.pct
        // aligned identifiers
        if spf != 0 && spf.result == AUTH_PASS {
            mut res.spf_aligned = dmarc_aligned(p, spf.domain, res.from, rec.aspf)
        }
        for i in 0..n {
            if dkim[i].result == AUTH_PASS && dmarc_aligned(p, dkim[i].domain, res.from, rec.adkim) { mut res.dkim_aligned = true }
        }
        if res.spf_aligned || res.dkim_aligned {
            mut r = AUTH_PASS
            mut res.why = ""
        } else {
            mut r = AUTH_FAIL
            mut res.why = "neither SPF nor DKIM passed for a domain aligned with From"
        }
    }
    free(rec)
    mut res.result = r
}

// What to do with a message that the check res gave: its policy for one
// that failed, the next milder one for the messages beyond pct= (chosen
// with __random), DMARC_NONE for one that did not fail.
fn dmarc_disposition(res: *DmarcResult) (r: i64) {
    mut r = DMARC_NONE
    if res.result != AUTH_FAIL { return }
    mut r = res.policy
    if res.pct < 100 {
        let b: [u8] = make([u8], 2)
        let e: i64 = __random(b.ptr, 2)
        let roll: i64 = (b[0] * 256 + b[1]) % 100
        if roll >= res.pct && r > DMARC_NONE { mut r = r - 1 }
        free(b)
    }
}

// The word of the policy v: none, quarantine or reject.
fn dmarc_word(v: i64) (w: string) {
    mut w = "none"
    if v == DMARC_QUARANTINE { mut w = "quarantine" }
    if v == DMARC_REJECT { mut w = "reject" }
}

fn dmarc_result_free(res: *DmarcResult) {
    free(res.from)
    free(res.org)
}
