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
import UIKit

#if canImport(CAlang)
import CAlang
#endif

/// Starts the program of alang: its main sets up the screen.
public enum Alang {
    /// Runs main of the program once; later calls do nothing.
    public static func start() {
        if AlangHost.started { return }
        AlangHost.started = true
        _ = AlangHost.now()  // the times of the timers start here
        let status = alang_main(0, nil)
        if status != 0 {
            NSLog("alang: main gave %d", status)
        }
    }
}

/// A shape or a text on a canvas, in the units of the canvas.
enum AlangDraw {
    case rect(CGRect, Color)
    case circle(CGPoint, CGFloat, Color)
    case line(CGPoint, CGPoint, CGFloat, Color)
    case text(String, CGPoint, AlangFont, Color)
}

/// One view of the program: what lib/ios.al calls a view.
public final class AlangView: ObservableObject, Identifiable {
    public let id: Int64
    public let kind: String
    @Published var text = ""
    @Published var label = ""
    @Published var value = 0.0
    @Published var low = 0.0
    @Published var high = 1.0
    @Published var step = 0.0
    @Published var enabled = true
    @Published var options: [String] = []
    @Published var children: [AlangView] = []
    @Published var styles: [String: String] = [:]
    @Published var image: CGImage?
    @Published var drawing: [AlangDraw] = []
    @Published var width = 0
    @Published var height = 0
    var handlers: [String: Int64] = [:]
    weak var parent: AlangView?

    init(id: Int64, kind: String) {
        self.id = id
        self.kind = kind
        switch kind {
        case "slider":
            high = 100
        case "stepper":
            high = 100
            step = 1
        default:
            break
        }
    }
}

/// A message of ios_alert.
struct AlangAlert {
    let title: String
    let message: String
    let f: Int64
}

/// The screens above the first one (ios_push), its title and the alert.
final class AlangNav: ObservableObject {
    @Published var path: [Int64] = []
    @Published var title = ""
    @Published var alert: AlangAlert?
    var titles: [Int64: String] = [:]
}

enum AlangHost {
    static var started = false
    static var views: [Int64: AlangView] = [:]
    static var nextView: Int64 = 1
    static let root: AlangView = {
        let v = AlangView(id: 0, kind: "column")
        v.styles["padding"] = "16"
        return v
    }()
    static let nav = AlangNav()
    static var touchX = 0.0
    static var touchY = 0.0
    static var timers: [Int64: AnyObject] = [:]
    static var nextTimer: Int64 = 1
    static let startTime = CACurrentMediaTime()
    static var given: UnsafeMutablePointer<CChar>?
    static var answerText = ""
    static var answerHeaders: HTTPURLResponse?
    static var lent: UnsafeMutableRawPointer?  // the bytes of ios_answer_data or ios_message
    static var lentCount = 0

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

    /// Runs work with bytes that the program may read during it
    /// (ios_answer_data, ios_message).
    static func lend(_ data: Data, _ work: () -> Void) {
        let before = (lent, lentCount)
        let p = UnsafeMutableRawPointer.allocate(byteCount: max(data.count, 1), alignment: 8)
        data.copyBytes(to: p.assumingMemoryBound(to: UInt8.self), count: data.count)
        lent = p
        lentCount = data.count
        work()
        (lent, lentCount) = before
        p.deallocate()
    }

    /// Runs work on the main thread: at once when this is it.
    static func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    static func now() -> Int64 {
        Int64((CACurrentMediaTime() - startTime) * 1000)
    }

    /// Calls the handler of event name of v, if it has one, with x (the
    /// number of v unless given).
    static func fire(_ v: AlangView, _ name: String, _ x: Int64? = nil) {
        if let f = v.handlers[name] {
            ios_call(f, x ?? v.id)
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

    /// The view went off the screens of ios_push: it gets "close".
    static func closed(_ id: Int64) {
        nav.titles[id] = nil
        if let v = views[id] {
            fire(v, "close")
        }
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
    AlangHost.views[id] = AlangView(id: id, kind: AlangHost.string(kind))
    return id
}

@_cdecl("ios_add")
public func ios_add(_ parent: Int64, _ child: Int64) {
    guard child != 0, let p = AlangHost.view(parent), let c = AlangHost.view(child),
        c !== p
    else { return }
    // a view cannot go into one that is inside it
    var up: AlangView? = p
    while let u = up {
        if u === c { return }
        up = u.parent
    }
    AlangHost.detach(c)
    c.parent = p
    p.children.append(c)
}

@_cdecl("ios_remove")
public func ios_remove(_ v: Int64) {
    guard v != 0, let view = AlangHost.views[v] else { return }
    AlangHost.detach(view)
    AlangHost.forget(view)
    if let i = AlangHost.nav.path.firstIndex(of: v) {
        AlangHost.nav.path.removeSubrange(i...)
    }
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

@_cdecl("ios_count")
public func ios_count(_ v: Int64) -> Int64 {
    Int64(AlangHost.view(v)?.children.count ?? 0)
}

@_cdecl("ios_child")
public func ios_child(_ v: Int64, _ i: Int64) -> Int64 {
    guard let view = AlangHost.view(v), i >= 0, i < view.children.count else { return 0 }
    return view.children[Int(i)].id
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

@_cdecl("ios_set_step")
public func ios_set_step(_ v: Int64, _ step: Double) {
    guard let view = AlangHost.view(v), step >= 0 else { return }
    view.step = step
}

@_cdecl("ios_set_options")
public func ios_set_options(_ v: Int64, _ lines: UnsafePointer<CChar>?) {
    let text = AlangHost.string(lines)
    AlangHost.view(v)?.options =
        text.isEmpty ? [] : text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
}

@_cdecl("ios_set_enabled")
public func ios_set_enabled(_ v: Int64, _ on: Bool) {
    AlangHost.view(v)?.enabled = on
}

@_cdecl("ios_set_label")
public func ios_set_label(_ v: Int64, _ text: UnsafePointer<CChar>?) {
    AlangHost.view(v)?.label = AlangHost.string(text)
}

@_cdecl("ios_style")
public func ios_style(_ v: Int64, _ name: UnsafePointer<CChar>?, _ value: UnsafePointer<CChar>?) {
    AlangHost.view(v)?.styles[AlangHost.string(name)] = AlangHost.string(value)
}

// --- screens ---

@_cdecl("ios_set_title")
public func ios_set_title(_ title: UnsafePointer<CChar>?) {
    AlangHost.nav.title = AlangHost.string(title)
}

@_cdecl("ios_push")
public func ios_push(_ v: Int64, _ title: UnsafePointer<CChar>?) {
    guard v != 0, let view = AlangHost.views[v], !AlangHost.nav.path.contains(v) else { return }
    AlangHost.detach(view)
    AlangHost.nav.titles[v] = AlangHost.string(title)
    AlangHost.nav.path.append(v)
}

@_cdecl("ios_pop")
public func ios_pop() {
    if !AlangHost.nav.path.isEmpty {
        AlangHost.nav.path.removeLast()
    }
}

@_cdecl("ios_alert")
public func ios_alert(
    _ title: UnsafePointer<CChar>?, _ message: UnsafePointer<CChar>?, _ f: Int64
) {
    AlangHost.nav.alert = AlangAlert(
        title: AlangHost.string(title), message: AlangHost.string(message), f: f)
}

// --- events ---

@_cdecl("ios_on")
public func ios_on(_ v: Int64, _ name: UnsafePointer<CChar>?, _ f: Int64) {
    guard let view = AlangHost.view(v) else { return }
    // a change of handlers shows (a tap makes a row a button)
    view.objectWillChange.send()
    view.handlers[AlangHost.string(name)] = f == 0 ? nil : f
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
    view.drawing = []
}

private func draw(_ v: Int64, _ color: UnsafePointer<CChar>?, _ op: (Color) -> AlangDraw) {
    guard let view = AlangHost.view(v), view.width > 0,
        let c = AlangColor(AlangHost.string(color))
    else { return }
    view.drawing.append(op(c.color))
}

@_cdecl("ios_fill_rect")
public func ios_fill_rect(
    _ v: Int64, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
    _ color: UnsafePointer<CChar>?
) {
    guard let view = AlangHost.view(v), view.width > 0,
        let c = AlangColor(AlangHost.string(color))
    else { return }
    if c.a >= 1 && x <= 0 && y <= 0 && x + w >= Double(view.width)
        && y + h >= Double(view.height)
    {
        // it covers the whole picture: what was there is gone
        view.image = nil
        view.drawing = []
    }
    view.drawing.append(.rect(CGRect(x: x, y: y, width: w, height: h), c.color))
}

@_cdecl("ios_fill_circle")
public func ios_fill_circle(
    _ v: Int64, _ x: Double, _ y: Double, _ radius: Double, _ color: UnsafePointer<CChar>?
) {
    draw(v, color) { .circle(CGPoint(x: x, y: y), radius, $0) }
}

@_cdecl("ios_line")
public func ios_line(
    _ v: Int64, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ width: Double,
    _ color: UnsafePointer<CChar>?
) {
    draw(v, color) { .line(CGPoint(x: x1, y: y1), CGPoint(x: x2, y: y2), width, $0) }
}

@_cdecl("ios_draw_text")
public func ios_draw_text(
    _ v: Int64, _ text: UnsafePointer<CChar>?, _ x: Double, _ y: Double,
    _ font: UnsafePointer<CChar>?, _ color: UnsafePointer<CChar>?
) {
    let s = AlangHost.string(text)
    let f = AlangFont(AlangHost.string(font))
    draw(v, color) { .text(s, CGPoint(x: x, y: y), f, $0) }
}

@_cdecl("ios_pixels")
public func ios_pixels(_ v: Int64, _ rgba: UnsafePointer<UInt8>?, _ count: Int64) {
    guard let view = AlangHost.view(v), let rgba, view.width > 0 else { return }
    let size = view.width * view.height * 4
    guard Int(count) >= size else { return }
    let data = Data(bytes: rgba, count: size) as CFData
    guard let provider = CGDataProvider(data: data) else { return }
    view.drawing = []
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

// --- requests ---

private func request(
    _ method: String, _ url: String, _ headers: String, _ body: Data?, _ f: Int64
) {
    let answer: (Int64, Data, HTTPURLResponse?) -> Void = { status, data, response in
        AlangHost.answerText = String(decoding: data, as: UTF8.self)
        AlangHost.answerHeaders = response
        AlangHost.lend(data) { ios_call(f, status) }
        AlangHost.answerText = ""
        AlangHost.answerHeaders = nil
    }
    guard let u = URL(string: url), u.scheme == "http" || u.scheme == "https" else {
        DispatchQueue.main.async { answer(0, Data(), nil) }
        return
    }
    var r = URLRequest(url: u)
    r.httpMethod = method
    for line in headers.split(separator: "\n") {
        guard let colon = line.firstIndex(of: ":") else { continue }
        let name = line[..<colon].trimmingCharacters(in: .whitespaces)
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { r.setValue(value, forHTTPHeaderField: name) }
    }
    // GET and HEAD carry no body
    if let body, !body.isEmpty, method != "GET", method != "HEAD" { r.httpBody = body }
    URLSession.shared.dataTask(with: r) { data, response, _ in
        let http = response as? HTTPURLResponse
        DispatchQueue.main.async {
            answer(Int64(http?.statusCode ?? 0), http == nil ? Data() : data ?? Data(), http)
        }
    }.resume()
}

@_cdecl("ios_fetch")
public func ios_fetch(_ url: UnsafePointer<CChar>?, _ f: Int64) {
    request("GET", AlangHost.string(url), "", nil, f)
}

@_cdecl("ios_request")
public func ios_request(
    _ method: UnsafePointer<CChar>?, _ url: UnsafePointer<CChar>?,
    _ headers: UnsafePointer<CChar>?, _ body: UnsafePointer<UInt8>?, _ count: Int64, _ f: Int64
) {
    var data: Data?
    if let body, count > 0 { data = Data(bytes: body, count: Int(count)) }
    request(AlangHost.string(method), AlangHost.string(url), AlangHost.string(headers), data, f)
}

@_cdecl("ios_answer")
public func ios_answer() -> UnsafePointer<CChar>? { AlangHost.give(AlangHost.answerText) }

@_cdecl("ios_answer_data")
public func ios_answer_data() -> alang_slice {
    alang_slice(ptr: AlangHost.lent, len: Int64(AlangHost.lentCount))
}

@_cdecl("ios_answer_header")
public func ios_answer_header(_ name: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    AlangHost.give(AlangHost.answerHeaders?.value(forHTTPHeaderField: AlangHost.string(name)) ?? "")
}

// --- WebSocket ---

/// One connection of ios_ws.
final class AlangSocket {
    let number: Int64
    let task: URLSessionWebSocketTask
    let opened: Int64
    let got: Int64
    let closed: Int64
    var open = false

    init(number: Int64, task: URLSessionWebSocketTask, opened: Int64, got: Int64, closed: Int64) {
        self.number = number
        self.task = task
        self.opened = opened
        self.got = got
        self.closed = closed
    }
}

/// The connections of ios_ws: their session calls it on the main thread.
final class AlangSockets: NSObject, URLSessionWebSocketDelegate {
    static let shared = AlangSockets()
    lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
    var sockets: [Int64: AlangSocket] = [:]
    var numbers: [Int: Int64] = [:]  // by the identifier of the task
    var next: Int64 = 1

    func open(_ url: String, _ opened: Int64, _ got: Int64, _ closed: Int64) -> Int64 {
        let n = next
        next += 1
        guard let u = URL(string: url), u.scheme == "ws" || u.scheme == "wss" else {
            DispatchQueue.main.async { ios_call(closed, n) }
            return n
        }
        let task = session.webSocketTask(with: u)
        let s = AlangSocket(number: n, task: task, opened: opened, got: got, closed: closed)
        sockets[n] = s
        numbers[task.taskIdentifier] = n
        receive(s)
        task.resume()
        return n
    }

    /// Takes the next message of s, and the one after it.
    func receive(_ s: AlangSocket) {
        s.task.receive { [weak self] result in
            AlangHost.onMain {
                guard let self, self.sockets[s.number] != nil else { return }
                switch result {
                case .success(let message):
                    var data = Data()
                    switch message {
                    case .data(let d): data = d
                    case .string(let t): data = Data(t.utf8)
                    @unknown default: break
                    }
                    AlangHost.lend(data) { ios_call(s.got, s.number) }
                    self.receive(s)
                case .failure:
                    self.end(s)
                }
            }
        }
    }

    /// The connection is over: its closed handler runs, once.
    func end(_ s: AlangSocket) {
        guard sockets[s.number] != nil else { return }
        sockets[s.number] = nil
        numbers[s.task.taskIdentifier] = nil
        s.open = false
        ios_call(s.closed, s.number)
    }

    func socket(_ task: URLSessionTask) -> AlangSocket? {
        numbers[task.taskIdentifier].flatMap { sockets[$0] }
    }

    func urlSession(
        _ session: URLSession, webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        guard let s = socket(webSocketTask) else { return }
        s.open = true
        ios_call(s.opened, s.number)
    }

    func urlSession(
        _ session: URLSession, webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?
    ) {
        if let s = socket(webSocketTask) { end(s) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let s = socket(task) { end(s) }
    }
}

@_cdecl("ios_ws")
public func ios_ws(_ url: UnsafePointer<CChar>?, _ opened: Int64, _ got: Int64, _ closed: Int64) -> Int64 {
    AlangSockets.shared.open(AlangHost.string(url), opened, got, closed)
}

@_cdecl("ios_ws_send")
public func ios_ws_send(_ ws: Int64, _ data: UnsafePointer<UInt8>?, _ count: Int64) -> Bool {
    guard let s = AlangSockets.shared.sockets[ws], s.open else { return false }
    let bytes = data.map { Data(bytes: $0, count: Int(max(count, 0))) } ?? Data()
    s.task.send(.data(bytes)) { _ in }
    return true
}

@_cdecl("ios_ws_close")
public func ios_ws_close(_ ws: Int64) {
    guard let s = AlangSockets.shared.sockets[ws] else { return }
    s.open = false
    s.task.cancel(with: .normalClosure, reason: nil)
}

@_cdecl("ios_message")
public func ios_message() -> alang_slice {
    alang_slice(ptr: AlangHost.lent, len: Int64(AlangHost.lentCount))
}

// --- names ---

@_cdecl("ios_resolve")
public func ios_resolve(_ name: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    var hints = addrinfo()
    hints.ai_family = AF_UNSPEC
    hints.ai_socktype = SOCK_STREAM
    var list: UnsafeMutablePointer<addrinfo>?
    var lines: [String] = []
    if getaddrinfo(AlangHost.string(name), nil, &hints, &list) == 0 {
        var p = list
        while let a = p {
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a.pointee.ai_addr, a.pointee.ai_addrlen, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let text = String(cString: host)
                if !lines.contains(text) { lines.append(text) }
            }
            p = a.pointee.ai_next
        }
        freeaddrinfo(list)
    }
    return AlangHost.give(lines.joined(separator: "\n"))
}
