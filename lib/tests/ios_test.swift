// The hooks of ios_test.al, the test of lib/ios.al and AlangKit in the
// simulator.  The app is built from AlangKit's sources with this file and
// ios/app/AlangApp.swift in one module, so these see what AlangKit keeps
// to itself:
//
//   test_describe(v)   the views from v down, one line each
//   test_event(...)    an event as a person would make it
//   test_color(text)   a color as AlangColor reads it
//   test_font(text)    a font as AlangFont reads it
//   test_env(name)     a variable of the environment, "" for none
//   test_passkey_options(kind, json)   the options as Passkey.swift reads
//                      them, one line
//   test_passkey_registration(...), test_passkey_assertion(...)   the JSON
//                      that Passkey.swift writes of what iOS gives

import SwiftUI

private func number(_ x: Double) -> String {
    x == x.rounded() && abs(x) < 1e15 ? String(Int64(x)) : String(x)
}

private func describe(_ v: AlangView, _ depth: Int, _ out: inout [String]) {
    var line = String(repeating: "  ", count: depth) + v.kind
    if !v.text.isEmpty { line += " \"\(v.text)\"" }
    if !v.label.isEmpty { line += " label=\"\(v.label)\"" }
    switch v.kind {
    case "toggle", "slider", "stepper", "picker", "progress":
        line += " value=" + number(v.value)
    default:
        if v.value != 0 { line += " value=" + number(v.value) }
    }
    let fresh = AlangView(id: -1, kind: "")
    if v.low != fresh.low || v.high != fresh.high {
        line += " range=" + number(v.low) + ".." + number(v.high)
    }
    if v.step != fresh.step { line += " step=" + number(v.step) }
    if !v.options.isEmpty { line += " options=" + v.options.joined(separator: "|") }
    if !v.enabled { line += " disabled" }
    for name in v.styles.keys.sorted() { line += " \(name)=\(v.styles[name]!)" }
    if v.width > 0 { line += " canvas=\(v.width)x\(v.height)" }
    if v.image != nil { line += " pixels" }
    if !v.drawing.isEmpty { line += " drawing=\(v.drawing.count)" }
    if !v.handlers.isEmpty { line += " on=" + v.handlers.keys.sorted().joined(separator: ",") }
    out.append(line)
    for c in v.children { describe(c, depth + 1, &out) }
}

/// The views from v down; for the root (0) first the title, the pushed
/// screens and the alert.
@_cdecl("test_describe")
public func test_describe(_ v: Int64) -> UnsafePointer<CChar>? {
    var out: [String] = []
    if v == 0 {
        let nav = AlangHost.nav
        if !nav.title.isEmpty { out.append("title \"\(nav.title)\"") }
        for id in nav.path { out.append("push \"\(nav.titles[id] ?? "")\"") }
        if let a = nav.alert { out.append("alert \"\(a.title)\" \"\(a.message)\"") }
    }
    if let view = AlangHost.view(v) { describe(view, 0, &out) }
    return AlangHost.give(out.joined(separator: "\n"))
}

/// Event name of v as a person makes it, at x, y of a canvas; arg is the
/// number given to the handler (0: v).
@_cdecl("test_event")
public func test_event(_ v: Int64, _ name: UnsafePointer<CChar>?, _ x: Double, _ y: Double, _ arg: Int64) {
    guard let view = AlangHost.view(v) else { return }
    AlangHost.touchX = x
    AlangHost.touchY = y
    AlangHost.fire(view, AlangHost.string(name), arg == 0 ? nil : arg)
}

/// "r g b a" in 0...255 and 0...1, or "none".
@_cdecl("test_color")
public func test_color(_ text: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    guard let c = AlangColor(AlangHost.string(text)) else { return AlangHost.give("none") }
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    UIColor(c.color).getRed(&r, green: &g, blue: &b, alpha: &a)
    let byte = { (x: CGFloat) in String(Int((x * 255).rounded())) }
    return AlangHost.give("\(byte(r)) \(byte(g)) \(byte(b)) \(number((Double(c.a) * 100).rounded() / 100))")
}

/// "size weight style design" of a font of ios_draw_text.
@_cdecl("test_font")
public func test_font(_ text: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    let f = AlangFont(AlangHost.string(text))
    return AlangHost.give("\(number(Double(f.size))) \(f.bold ? "bold" : "regular") \(f.italic ? "italic" : "upright") \(f.design)")
}

@_cdecl("test_env")
public func test_env(_ name: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    AlangHost.give(ProcessInfo.processInfo.environment[AlangHost.string(name)] ?? "")
}

private func bytes(_ p: UnsafePointer<UInt8>?, _ n: Int64) -> Data {
    guard let p, n > 0 else { return Data() }
    return Data(bytes: p, count: Int(n))
}

/// "rp challenge user name display exclude... verification attestation"
/// of the options of a new passkey (kind "create"), "rp challenge
/// allow... verification" of a sign-in; bytes in hex; "none" when they
/// are not read.
@_cdecl("test_passkey_options")
public func test_passkey_options(_ kind: UnsafePointer<CChar>?, _ json: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    let hex = { (d: Data) in d.map { String(format: "%02x", $0) }.joined() }
    if AlangHost.string(kind) == "create" {
        guard let o = AlangPasskeyJSON.creation(AlangHost.string(json)) else { return AlangHost.give("none") }
        let ex = o.exclude.map(hex).joined(separator: ",")
        return AlangHost.give("\(o.rp) \(hex(o.challenge)) \(hex(o.user)) \(o.name) \(o.display) [\(ex)] \(o.verification) \(o.attestation)")
    }
    guard let o = AlangPasskeyJSON.request(AlangHost.string(json)) else { return AlangHost.give("none") }
    let allow = o.allow.map(hex).joined(separator: ",")
    return AlangHost.give("\(o.rp) \(hex(o.challenge)) [\(allow)] \(o.verification)")
}

@_cdecl("test_passkey_registration")
public func test_passkey_registration(
    _ id: UnsafePointer<UInt8>?, _ idn: Int64, _ client: UnsafePointer<UInt8>?, _ cn: Int64,
    _ ao: UnsafePointer<UInt8>?, _ an: Int64
) -> UnsafePointer<CChar>? {
    AlangHost.give(AlangPasskeyJSON.registration(
        id: bytes(id, idn), clientData: bytes(client, cn), attestationObject: bytes(ao, an), attachment: "platform"))
}

@_cdecl("test_passkey_assertion")
public func test_passkey_assertion(
    _ id: UnsafePointer<UInt8>?, _ idn: Int64, _ client: UnsafePointer<UInt8>?, _ cn: Int64,
    _ auth: UnsafePointer<UInt8>?, _ aun: Int64, _ sig: UnsafePointer<UInt8>?, _ sn: Int64,
    _ user: UnsafePointer<UInt8>?, _ un: Int64
) -> UnsafePointer<CChar>? {
    AlangHost.give(AlangPasskeyJSON.assertion(
        id: bytes(id, idn), clientData: bytes(client, cn), authenticatorData: bytes(auth, aun),
        signature: bytes(sig, sn), user: bytes(user, un), attachment: "platform"))
}
