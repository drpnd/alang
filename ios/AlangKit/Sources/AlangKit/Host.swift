// The functions of lib/ios.al: the program of alang calls them with the C
// calling convention, so each one is a @_cdecl function of the name of its
// extern fn.  Types (see "Functions of C" in dfvm/ASSEMBLY.md): i64 is
// Int64, f64 Double, bool Bool, a string an UnsafePointer<CChar>? that is
// lent for the call, a slice a pointer and an Int64.  A string given back
// is copied by the program at once, so AlangHost keeps it only until the
// next one.
//
// Everything runs on the main thread: the program is started there and
// the handlers are called there.

import Foundation
import QuartzCore
import SwiftUI

#if canImport(CAlang)
import CAlang
#endif

/// Starts the program of alang: its main sets up the screen.
public enum Alang {
    /// Runs main of the program once; later calls do nothing.
    public static func start() {
        if AlangHost.started { return }
        AlangHost.started = true
        let status = alang_main(0, nil)
        if status != 0 {
            NSLog("alang: main gave %d", status)
        }
    }
}

/// One view of the program: what lib/ios.al calls a view.
public final class AlangView: ObservableObject, Identifiable {
    public let id: Int64
    public let kind: String
    @Published var text = ""
    @Published var value = 0.0
    @Published var low = 0.0
    @Published var high = 1.0
    @Published var children: [AlangView] = []
    @Published var styles: [String: String] = [:]
    @Published var image: CGImage?
    var width = 0
    var height = 0
    var handlers: [String: Int64] = [:]
    weak var parent: AlangView?

    init(id: Int64, kind: String) {
        self.id = id
        self.kind = kind
    }
}

enum AlangHost {
    static var started = false
    static var views: [Int64: AlangView] = [:]
    static var nextView: Int64 = 1
    static let root: AlangView = {
        let v = AlangView(id: 0, kind: "column")
        return v
    }()
    static var touchX = 0.0
    static var touchY = 0.0
    static var timers: [Int64: AnyObject] = [:]
    static var nextTimer: Int64 = 1
    static let startTime = CACurrentMediaTime()
    static var given: UnsafeMutablePointer<CChar>?

    static func view(_ id: Int64) -> AlangView? {
        id == 0 ? root : views[id]
    }

    static func string(_ p: UnsafePointer<CChar>?) -> String {
        guard let p else { return "" }
        return String(cString: p)
    }

    /// A string for the program, kept until the next one.
    static func give(_ s: String) -> UnsafePointer<CChar>? {
        free(given)
        given = strdup(s)
        return UnsafePointer(given)
    }

    static func now() -> Int64 {
        Int64((CACurrentMediaTime() - startTime) * 1000)
    }

    /// Calls the handler of event name of v, if it has one.
    static func fire(_ v: AlangView, _ name: String) {
        if let f = v.handlers[name] {
            ios_call(f, v.id)
        }
    }

    static func forget(_ v: AlangView) {
        for c in v.children { forget(c) }
        views[v.id] = nil
    }

    static func detach(_ v: AlangView) {
        if let p = v.parent {
            p.children.removeAll { $0 === v }
        }
        v.parent = nil
    }
}

/// The target of a display link for ios_frame: calls f once and stops.
final class AlangFrame: NSObject {
    let f: Int64
    let number: Int64
    var link: CADisplayLink?

    init(f: Int64, number: Int64) {
        self.f = f
        self.number = number
    }

    @objc func tick(_ link: CADisplayLink) {
        link.invalidate()
        AlangHost.timers[number] = nil
        ios_call(f, AlangHost.now())
    }
}

// --- views ---

@_cdecl("ios_root")
public func ios_root() -> Int64 { 0 }

@_cdecl("ios_new")
public func ios_new(_ kind: UnsafePointer<CChar>?) -> Int64 {
    let id = AlangHost.nextView
    AlangHost.nextView += 1
    let v = AlangView(id: id, kind: AlangHost.string(kind))
    if v.kind == "slider" { v.high = 100 }
    AlangHost.views[id] = v
    return id
}

@_cdecl("ios_add")
public func ios_add(_ parent: Int64, _ child: Int64) {
    guard let p = AlangHost.view(parent), let c = AlangHost.view(child), c !== p else { return }
    AlangHost.detach(c)
    c.parent = p
    p.children.append(c)
}

@_cdecl("ios_remove")
public func ios_remove(_ v: Int64) {
    guard v != 0, let view = AlangHost.views[v] else { return }
    AlangHost.detach(view)
    AlangHost.forget(view)
}

@_cdecl("ios_clear")
public func ios_clear(_ v: Int64) {
    guard let view = AlangHost.view(v) else { return }
    for c in view.children {
        c.parent = nil
        AlangHost.forget(c)
    }
    view.children = []
}

@_cdecl("ios_set_text")
public func ios_set_text(_ v: Int64, _ text: UnsafePointer<CChar>?) {
    AlangHost.view(v)?.text = AlangHost.string(text)
}

@_cdecl("ios_text")
public func ios_text(_ v: Int64) -> UnsafePointer<CChar>? {
    AlangHost.give(AlangHost.view(v)?.text ?? "")
}

@_cdecl("ios_set_value")
public func ios_set_value(_ v: Int64, _ value: Double) {
    AlangHost.view(v)?.value = value
}

@_cdecl("ios_value")
public func ios_value(_ v: Int64) -> Double {
    AlangHost.view(v)?.value ?? 0
}

@_cdecl("ios_set_range")
public func ios_set_range(_ v: Int64, _ low: Double, _ high: Double) {
    guard let view = AlangHost.view(v), low < high else { return }
    view.low = low
    view.high = high
}

@_cdecl("ios_style")
public func ios_style(_ v: Int64, _ name: UnsafePointer<CChar>?, _ value: UnsafePointer<CChar>?) {
    AlangHost.view(v)?.styles[AlangHost.string(name)] = AlangHost.string(value)
}

// --- events ---

@_cdecl("ios_on")
public func ios_on(_ v: Int64, _ name: UnsafePointer<CChar>?, _ f: Int64) {
    AlangHost.view(v)?.handlers[AlangHost.string(name)] = f
}

@_cdecl("ios_x")
public func ios_x() -> Double { AlangHost.touchX }

@_cdecl("ios_y")
public func ios_y() -> Double { AlangHost.touchY }

// --- time ---

private func timer(_ ms: Int64, _ f: Int64, repeats: Bool) -> Int64 {
    let number = AlangHost.nextTimer
    AlangHost.nextTimer += 1
    let t = Timer(timeInterval: Double(max(ms, 0)) / 1000, repeats: repeats) { _ in
        if !repeats { AlangHost.timers[number] = nil }
        ios_call(f, AlangHost.now())
    }
    RunLoop.main.add(t, forMode: .common)
    AlangHost.timers[number] = t
    return number
}

@_cdecl("ios_after")
public func ios_after(_ ms: Int64, _ f: Int64) -> Int64 { timer(ms, f, repeats: false) }

@_cdecl("ios_every")
public func ios_every(_ ms: Int64, _ f: Int64) -> Int64 { timer(ms, f, repeats: true) }

@_cdecl("ios_frame")
public func ios_frame(_ f: Int64) -> Int64 {
    let number = AlangHost.nextTimer
    AlangHost.nextTimer += 1
    let frame = AlangFrame(f: f, number: number)
    let link = CADisplayLink(target: frame, selector: #selector(AlangFrame.tick(_:)))
    frame.link = link
    link.add(to: .main, forMode: .common)
    AlangHost.timers[number] = frame
    return number
}

@_cdecl("ios_stop")
public func ios_stop(_ number: Int64) {
    switch AlangHost.timers[number] {
    case let t as Timer: t.invalidate()
    case let f as AlangFrame: f.link?.invalidate()
    default: break
    }
    AlangHost.timers[number] = nil
}

// --- drawing on a canvas ---

@_cdecl("ios_canvas")
public func ios_canvas(_ v: Int64, _ width: Int64, _ height: Int64) {
    guard let view = AlangHost.view(v), width > 0, height > 0 else { return }
    view.width = Int(width)
    view.height = Int(height)
    view.image = nil
}

@_cdecl("ios_pixels")
public func ios_pixels(_ v: Int64, _ rgba: UnsafePointer<UInt8>?, _ count: Int64) {
    guard let view = AlangHost.view(v), let rgba, view.width > 0 else { return }
    let size = view.width * view.height * 4
    guard Int(count) >= size else { return }
    let data = Data(bytes: rgba, count: size) as CFData
    guard let provider = CGDataProvider(data: data) else { return }
    view.image = CGImage(
        width: view.width, height: view.height, bitsPerComponent: 8, bitsPerPixel: 32,
        bytesPerRow: view.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
}

// --- data ---

@_cdecl("ios_load")
public func ios_load(_ name: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    AlangHost.give(UserDefaults.standard.string(forKey: "alang." + AlangHost.string(name)) ?? "")
}

@_cdecl("ios_save")
public func ios_save(_ name: UnsafePointer<CChar>?, _ text: UnsafePointer<CChar>?) -> Bool {
    UserDefaults.standard.set(AlangHost.string(text), forKey: "alang." + AlangHost.string(name))
    return true
}

@_cdecl("ios_log")
public func ios_log(_ text: UnsafePointer<CChar>?) {
    NSLog("%@", AlangHost.string(text))
}
