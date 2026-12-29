// AlangCore: the host of a program of alang without a screen, for an app
// and for an extension of the app (a notification service extension),
// which may not link SwiftUI's views.  These are the functions of
// lib/ios.al that need no screen: the program calls them with the C
// calling convention, so each one is a @_cdecl function of the name of
// its extern fn.  Types (see "Functions of C" in dfvm/ASSEMBLY.md): i64
// is Int64, f64 Double, bool Bool, a string an UnsafePointer<CChar>?
// that is lent for the call, a slice a pointer and an Int64.  A string
// given back is copied by the program at once, so AlangHost keeps it only
// until the next one.
//
// The handlers of the program run on the main thread, one at a time.
// AlangKit adds the screen (its views, drawn with SwiftUI) and what only
// an app has (the device token of pushes, background tasks).

import Foundation
import Network
import os

#if canImport(CAlang)
import CAlang
#endif

/// The program of alang, as the Swift of an app or of an extension sees
/// it.
public enum Alang {
    /// Runs main of the program once; later calls do nothing.  An app
    /// calls it when it starts (in the init of its App), also when the
    /// system starts it in the background without a screen, and an
    /// extension before its first call.
    public static func start() {
        if AlangHost.started { return }
        AlangHost.started = true
        _ = AlangHost.now()  // the times of the timers start here
        AlangHost.launchWatch = NotificationCenter.default.addObserver(
            forName: AlangHost.uikit("DidFinishLaunching"), object: nil, queue: nil
        ) { _ in AlangHost.launched = true }
        let run = {
            // the size of the screen and of the letters, on the main thread
            let guess = AlangHost.screenOfUIKit()
            AlangHost.lock.withLock { AlangHost.screen = guess }
            // the arguments of the process, behind which its environment
            // lies (os_args, os_env of lib/os.al)
            let status = alang_main(CommandLine.argc, CommandLine.unsafeArgv)
            if status != 0 {
                NSLog("alang: main gave %d", status)
            }
        }
        if Thread.isMainThread { run() } else { DispatchQueue.main.sync(execute: run) }
    }

    /// Calls the handler that the program gave for name with
    /// ios_on_app(name, f), with the bytes data, as a piece of work: f(n)
    /// runs on the main thread, ios_message() gives data in that call,
    /// and the program ends the work with ios_reply(n, bytes) or
    /// ios_done(n, result), at once or later, from any thread.  done gets
    /// the bytes of ios_reply (empty for ios_done), on the main thread,
    /// once; nil when the program has no handler of that name.
    public static func call(_ name: String, _ data: Data = Data(), done: @escaping (Data?) -> Void) {
        start()
        AlangHost.onMain {
            let n = AlangWork.begin { _, bytes in done(bytes ?? Data()) }
            if !AlangHost.fireApp(name, n, data) {
                AlangWork.end(n, -1, nil, call: false)
                done(nil)
            }
        }
    }

    /// As call, for work whose end is a number: done gets the result of
    /// ios_done(n, result) (0 for ios_reply), or -1 when the program has
    /// no handler of that name.  The push of a remote notification is
    /// such a piece of work ("push": 0 new data, 1 none, 2 failed, as
    /// UIBackgroundFetchResult).
    public static func work(_ name: String, _ data: Data = Data(), done: @escaping (Int64) -> Void) {
        start()
        AlangHost.onMain {
            let n = AlangWork.begin { result, _ in done(result) }
            if !AlangHost.fireApp(name, n, data) {
                AlangWork.end(n, -1, nil, call: false)
                done(-1)
            }
        }
    }

    /// An event for the handler that the program gave for name with
    /// ios_on_app: f(x) on the main thread, with data as ios_message() in
    /// that call.  Whether the program has a handler of that name.
    @discardableResult
    public static func event(_ name: String, _ x: Int64 = 0, _ data: Data = Data()) -> Bool {
        if !Thread.isMainThread {
            DispatchQueue.main.async { _ = event(name, x, data) }
            return AlangHost.lock.withLock { AlangHost.apps[name] != nil }
        }
        return AlangHost.fireApp(name, x, data)
    }

    /// An address that opened the app: a scheme of its own (onOpenURL of
    /// SwiftUI, application(_:open:options:) of a delegate) or a universal
    /// link (the webpageURL of an NSUserActivity of the kind
    /// NSUserActivityTypeBrowsingWeb).  The event "url" with the whole
    /// address, what stands behind its # too, in ios_message(); when the
    /// program has no handler for it yet, the address waits for one
    /// (AlangScreen passes them on).
    public static func url(_ u: URL) {
        let data = Data(u.absoluteString.utf8)
        AlangHost.onMain {
            if !AlangHost.fireApp("url", 0, data) { AlangHost.keep("url", data) }
        }
    }

    /// The JSON of the userInfo of a notification, as the program gets it
    /// (ios_message() of "push" and "open").
    public static func json(_ info: [AnyHashable: Any]) -> Data {
        var plain: [String: Any] = [:]
        for (k, v) in info { plain["\(k)"] = v }
        return (try? JSONSerialization.data(withJSONObject: plain, options: [.sortedKeys])) ?? Data("{}".utf8)
    }
}

/// The pieces of work of Alang.call and Alang.work, until the program ends
/// them with ios_reply or ios_done (from any thread).
package enum AlangWork {
    static var next: Int64 = 1
    static var open: [Int64: (Int64, Data?) -> Void] = [:]

    /// A new piece of work: its number.
    package static func begin(_ end: @escaping (Int64, Data?) -> Void) -> Int64 {
        AlangHost.lock.withLock {
            let n = next
            next += 1
            open[n] = end
            return n
        }
    }

    /// The end of the work n, once: false when it had ended.  call: its end
    /// runs (on the main thread).
    @discardableResult
    package static func end(_ n: Int64, _ result: Int64, _ data: Data?, call: Bool = true) -> Bool {
        let f = AlangHost.lock.withLock { open.removeValue(forKey: n) }
        guard let f else { return false }
        if call { AlangHost.onMain { f(result, data) } }
        return true
    }
}

/// Something of the program that ios_stop ends (a timer, a frame of the
/// screen).
package protocol AlangStoppable: AnyObject {
    func stop()
}

package enum AlangHost {
    package static var started = false
    package static var launched = false  // the app finished starting
    static var launchWatch: NSObjectProtocol?
    package static let lock = NSLock()
    package static var timers: [Int64: AnyObject] = [:]
    package static var nextTimer: Int64 = 1
    static let startTime = ProcessInfo.processInfo.systemUptime
    static var given: UnsafeMutablePointer<CChar>?
    package static var answerText = ""
    static var answerHeaders: HTTPURLResponse?
    static var lent: UnsafeMutableRawPointer?  // the bytes of ios_message and the like
    static var lentCount = 0
    static var apps: [String: Int64] = [:]  // the handlers of ios_on_app
    static var kept: [String: [Data]] = [:]  // events that came before their handler
    /// The width and the height of the window in points, and the size of
    /// the letters in percent (ios_info): as UIKit says when the app
    /// starts, then as its screen measures them; nil in an extension.
    package static var screen: (Double, Double, Double)?
    static let mostKept = 16
    static var observers: [String: NSObjectProtocol] = [:]
    static var monitor: NWPathMonitor?
    static var network: Int64 = -1

    package static func string(_ p: UnsafePointer<CChar>?) -> String {
        guard let p else { return "" }
        return String(cString: p)
    }

    /// A string for the program, kept until the next one.
    package static func give(_ s: String) -> UnsafePointer<CChar>? {
        free(given)
        given = strdup(s)
        return UnsafePointer(given)
    }

    /// Runs work with bytes that the program may read during it
    /// (ios_answer_data, ios_message).
    package static func lend(_ data: Data, wipe: Bool = false, _ work: () -> Void) {
        let before = (lent, lentCount)
        let p = UnsafeMutableRawPointer.allocate(byteCount: max(data.count, 1), alignment: 8)
        data.copyBytes(to: p.assumingMemoryBound(to: UInt8.self), count: data.count)
        lent = p
        lentCount = data.count
        work()
        (lent, lentCount) = before
        // the bytes of a secret do not stay behind in memory that is free
        if wipe { memset_s(p, data.count, 0, data.count) }
        p.deallocate()
    }

    /// Runs work on the main thread: at once when this is it.
    package static func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    package static func now() -> Int64 {
        Int64((ProcessInfo.processInfo.systemUptime - startTime) * 1000)
    }

    /// Calls the handler of ios_on_app(name, f) with x and the bytes data,
    /// on this thread (the main one): whether there was one.
    package static func fireApp(_ name: String, _ x: Int64, _ data: Data = Data()) -> Bool {
        guard let f = lock.withLock({ apps[name] }) else { return false }
        lend(data) { ios_call(f, x) }
        return true
    }

    /// An event that came before the program had a handler for it (the
    /// address that started the app): it waits for one, the last
    /// mostKept of them.  On the main thread.
    package static func keep(_ name: String, _ data: Data) {
        var list = kept[name] ?? []
        list.append(data)
        if list.count > mostKept { list.removeFirst(list.count - mostKept) }
        kept[name] = list
    }

    /// The events that waited for the handler of name, after the call
    /// that gave it (after main when main gave it), in their order.
    static func giveKept(_ name: String) {
        DispatchQueue.main.async {
            while let list = kept[name], let first = list.first {
                kept[name] = list.count > 1 ? Array(list.dropFirst()) : nil
                if !fireApp(name, 0, first) {
                    // the handler went away again
                    keep(name, first)
                    return
                }
            }
        }
    }

    /// The size of the screen in points, and of the letters in percent of
    /// the usual (the size of the text of the body: 17 points is 100), as
    /// UIKit says before the app has a window; nil where there is no
    /// UIKit or no app (an extension).  AlangCore does not link UIKit, so
    /// it asks through the runtime of Objective-C.
    static func screenOfUIKit() -> (Double, Double, Double)? {
        guard Bundle.main.bundleURL.pathExtension != "appex",
            let screenClass: AnyObject = NSClassFromString("UIScreen"),
            let screen = screenClass.value(forKey: "mainScreen") as? NSObject,
            let bounds = screen.value(forKey: "bounds") as? NSValue
        else { return nil }
        var r = CGRect.zero
        bounds.getValue(&r, size: MemoryLayout<CGRect>.size)
        var letters = 100.0
        if let appClass: AnyObject = NSClassFromString("UIApplication"),
            let app = appClass.value(forKey: "sharedApplication") as? NSObject,
            let category = app.value(forKey: "preferredContentSizeCategory") as? String
        {
            letters = lettersOf[category] ?? 100
        }
        return (Double(r.width), Double(r.height), letters)
    }

    /// The sizes of the letters (UIContentSizeCategory), in percent of
    /// Large: 14, 15, 16, 17, 19, 21, 23, 28, 33, 40, 47 and 53 points of
    /// the body.
    static let lettersOf: [String: Double] = [
        "UICTContentSizeCategoryXS": 82, "UICTContentSizeCategoryS": 88,
        "UICTContentSizeCategoryM": 94, "UICTContentSizeCategoryL": 100,
        "UICTContentSizeCategoryXL": 112, "UICTContentSizeCategoryXXL": 124,
        "UICTContentSizeCategoryXXXL": 135,
        "UICTContentSizeCategoryAccessibilityM": 165, "UICTContentSizeCategoryAccessibilityL": 194,
        "UICTContentSizeCategoryAccessibilityXL": 235, "UICTContentSizeCategoryAccessibilityXXL": 276,
        "UICTContentSizeCategoryAccessibilityXXXL": 312,
    ]

    /// The memory of the process as iOS counts it against its limit
    /// (phys_footprint), in bytes; -1 when it cannot be read.
    static func footprint() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Int64(info.phys_footprint) : -1
    }

    /// A notification of UIApplication by its name: AlangCore does not
    /// load UIKit, which an extension may do without.
    static func uikit(_ name: String) -> Notification.Name {
        Notification.Name("UIApplication" + name + "Notification")
    }

    /// The events of the life of the app, from the notifications of UIKit.
    static let lifeNames: [String: Notification.Name] = [
        "active": uikit("DidBecomeActive"),
        "inactive": uikit("WillResignActive"),
        "background": uikit("DidEnterBackground"),
        "foreground": uikit("WillEnterForeground"),
    ]

    /// Starts what makes the event name, when it is one of the system's.
    static func watch(_ name: String) {
        if let n = lifeNames[name], observers[name] == nil {
            observers[name] = NotificationCenter.default.addObserver(
                forName: n, object: nil, queue: .main
            ) { _ in _ = fireApp(name, 0) }
        }
        if name == "network", monitor == nil {
            let m = NWPathMonitor()
            m.pathUpdateHandler = { path in
                let kind: Int64
                if path.status != .satisfied {
                    kind = 0
                } else if path.usesInterfaceType(.wifi) {
                    kind = 1
                } else if path.usesInterfaceType(.cellular) {
                    kind = 2
                } else if path.usesInterfaceType(.wiredEthernet) {
                    kind = 3
                } else {
                    kind = 4
                }
                network = kind
                _ = fireApp("network", kind)
            }
            m.start(queue: .main)
            monitor = m
        }
    }
}

// --- the program's handlers of the app, and work ---

@_cdecl("ios_on_app")
public func ios_on_app(_ name: UnsafePointer<CChar>?, _ f: Int64) {
    let n = AlangHost.string(name)
    AlangHost.lock.withLock { AlangHost.apps[n] = f == 0 ? nil : f }
    if f != 0 {
        AlangHost.onMain {
            AlangHost.watch(n)
            if AlangHost.kept[n] != nil { AlangHost.giveKept(n) }
        }
    }
}

/// f(0) on the main thread, soon, from any thread: the main queue keeps
/// the order of the calls of one thread, and a call on the main thread
/// comes after the handler that made it.
@_cdecl("ios_main")
public func ios_main(_ f: Int64) {
    if f == 0 { return }
    DispatchQueue.main.async { ios_call(f, 0) }
}

@_cdecl("ios_reply")
public func ios_reply(_ n: Int64, _ data: UnsafePointer<UInt8>?, _ count: Int64) -> Bool {
    let bytes = data.map { Data(bytes: $0, count: Int(max(count, 0))) } ?? Data()
    return AlangWork.end(n, 0, bytes)
}

@_cdecl("ios_done")
public func ios_done(_ n: Int64, _ result: Int64) -> Bool {
    AlangWork.end(n, result, nil)
}

@_cdecl("ios_network")
public func ios_network() -> Int64 {
    AlangHost.network
}

// --- what the app is ---

@_cdecl("ios_info")
public func ios_info(_ name: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    let b = Bundle.main
    var s = ""
    let n = AlangHost.string(name)
    switch n {
    case "bundle": s = b.bundleIdentifier ?? ""
    case "name": s = (b.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? ""
    case "version": s = (b.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
    case "build": s = (b.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? ""
    case "kind": s = b.bundleURL.pathExtension == "appex" ? "extension" : "app"
    case "system": s = ProcessInfo.processInfo.operatingSystemVersionString
    case "memory": s = String(AlangHost.footprint())
    case "available": s = String(os_proc_available_memory())
    case "languages":
        // the person's languages, in their order ("ja-JP en-US")
        s = Locale.preferredLanguages.joined(separator: " ")
    case "region": s = Locale.current.region?.identifier ?? ""
    case "hours":
        // the clock of the person's settings: "a" in the pattern of an
        // hour is a clock of 12 hours
        let pattern = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? ""
        s = pattern.contains("a") || pattern.contains("h") || pattern.contains("K") ? "12" : "24"
    case "zone": s = TimeZone.current.identifier
    case "width", "height", "letters":
        // of the window, in points; of the letters, in percent
        if let size = AlangHost.lock.withLock({ AlangHost.screen }) {
            let x = n == "width" ? size.0 : n == "height" ? size.1 : size.2
            s = x == x.rounded() ? String(Int64(x)) : String(x)
        }
    default: break
    }
    return AlangHost.give(s)
}

@_cdecl("ios_folder")
public func ios_folder(_ name: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    let fm = FileManager.default
    let n = AlangHost.string(name)
    var url: URL?
    switch n {
    case "documents": url = fm.urls(for: .documentDirectory, in: .userDomainMask).first
    case "library": url = fm.urls(for: .libraryDirectory, in: .userDomainMask).first
    case "support":
        url = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        if let u = url { try? fm.createDirectory(at: u, withIntermediateDirectories: true) }
    case "caches": url = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
    case "tmp": url = fm.temporaryDirectory
    default:
        // an app group of the app's entitlements
        if n.hasPrefix("group.") {
            url = fm.containerURL(forSecurityApplicationGroupIdentifier: n)
        }
    }
    guard let url else { return AlangHost.give("") }
    var path = url.path
    while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
    return AlangHost.give(path)
}

// --- time ---

/// A timer of ios_after or ios_every.
final class AlangTimer: AlangStoppable {
    let timer: Timer

    init(_ timer: Timer) { self.timer = timer }

    func stop() { timer.invalidate() }
}

private func timer(_ ms: Int64, _ f: Int64, repeats: Bool) -> Int64 {
    let number = AlangHost.nextTimer
    AlangHost.nextTimer += 1
    let t = Timer(timeInterval: Double(max(ms, 0)) / 1000, repeats: repeats) { _ in
        if !repeats { AlangHost.timers[number] = nil }
        ios_call(f, AlangHost.now())
    }
    RunLoop.main.add(t, forMode: .common)
    AlangHost.timers[number] = AlangTimer(t)
    return number
}

@_cdecl("ios_after")
public func ios_after(_ ms: Int64, _ f: Int64) -> Int64 { timer(ms, f, repeats: false) }

@_cdecl("ios_every")
public func ios_every(_ ms: Int64, _ f: Int64) -> Int64 { timer(ms, f, repeats: true) }

@_cdecl("ios_stop")
public func ios_stop(_ number: Int64) {
    (AlangHost.timers[number] as? AlangStoppable)?.stop()
    AlangHost.timers[number] = nil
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
