// AlangKit: the screen of a program of alang in an iOS app, and what only
// an app has.  The functions of lib/ios.al for views, screens, events of
// views and drawing are here (SwiftUI draws the views in Views.swift);
// those that need no screen are in AlangCore, which this module brings
// with it (import AlangKit is enough), and which an extension of the app
// links alone.  As there, each function is a @_cdecl function of the name
// of its extern fn, with the types of "Functions of C" in
// dfvm/ASSEMBLY.md, and everything runs on the main thread.

import AVFoundation
import BackgroundTasks
import Foundation
import LocalAuthentication
import QuartzCore
import SwiftUI
import UIKit
import UserNotifications

#if canImport(CAlang)
import CAlang
#endif
#if canImport(AlangCore)
@_exported import AlangCore
#endif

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
    /// The grey text of an empty field (ios_set_hint); its label where
    /// there is none.
    @Published var hint = ""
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
    /// The acts of ios_acts: a long press, a swipe in a list, VoiceOver.
    @Published var acts: [String] = []
    /// A picture of ios_set_picture, and how many were given (the last
    /// one wins when they are opened at once).
    @Published var picture: CGImage?
    var pictureCount = 0
    /// The place of a map: latitude, longitude, the radius in meters; and
    /// how often the program set it (the map moves there each time).
    @Published var map = [0.0, 0.0, 100.0]
    @Published var mapMoves = 0
    /// The player of a view of the kind "video".
    @Published var player: AVPlayer?
    /// ios_scroll_to: the child to show, and a count that changes with
    /// each call (the same child twice scrolls twice).
    @Published var scrollTarget: (Int64, Int) = (0, 0)
    /// The children that a "talk" shows now, from the top (what the
    /// scroll view says), and whether its end is in view.
    var seen: [Int64] = []
    var atEnd = true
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

/// A screen that comes from below (ios_sheet).
struct AlangSheet: Identifiable {
    let id: Int64
    let title: String
}

/// The screens above the first one (ios_push), its title, the sheet and
/// the alert.
final class AlangNav: ObservableObject {
    @Published var path: [Int64] = []
    @Published var title = ""
    @Published var alert: AlangAlert?
    @Published var sheet: AlangSheet?
    /// The field of ios_focus (0: none), and how often it was called (the
    /// same field again puts the cursor back into it).
    @Published var focus: Int64 = 0
    @Published var focusCount = 0
    var titles: [Int64: String] = [:]
}

extension AlangHost {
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

    static func view(_ id: Int64) -> AlangView? {
        id == 0 ? root : views[id]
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
final class AlangFrame: NSObject, AlangStoppable {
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

    func stop() { link?.invalidate() }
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

@_cdecl("ios_insert")
public func ios_insert(_ parent: Int64, _ child: Int64, _ before: Int64) {
    guard child != 0, let p = AlangHost.view(parent), let c = AlangHost.view(child), c !== p else { return }
    var up: AlangView? = p
    while let u = up {
        if u === c { return }
        up = u.parent
    }
    AlangHost.detach(c)
    c.parent = p
    if before != 0, let i = p.children.firstIndex(where: { $0.id == before }) {
        p.children.insert(c, at: i)
    } else {
        p.children.append(c)
    }
}

@_cdecl("ios_scroll_to")
public func ios_scroll_to(_ v: Int64, _ child: Int64) {
    guard let view = AlangHost.view(v) else { return }
    view.scrollTarget = (child, view.scrollTarget.1 + 1)
}

@_cdecl("ios_acts")
public func ios_acts(_ v: Int64, _ lines: UnsafePointer<CChar>?) {
    let text = AlangHost.string(lines)
    AlangHost.view(v)?.acts =
        text.isEmpty ? [] : text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
}

@_cdecl("ios_remove")
public func ios_remove(_ v: Int64) {
    guard v != 0, let view = AlangHost.views[v] else { return }
    AlangHost.detach(view)
    AlangHost.forget(view)
    if let i = AlangHost.nav.path.firstIndex(of: v) {
        AlangHost.nav.path.removeSubrange(i...)
    }
    if AlangHost.nav.sheet?.id == v {
        AlangHost.nav.sheet = nil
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
    if AlangHost.nav.sheet != nil {
        AlangHost.nav.sheet = nil
    } else if !AlangHost.nav.path.isEmpty {
        AlangHost.nav.path.removeLast()
    }
}

@_cdecl("ios_sheet")
public func ios_sheet(_ v: Int64, _ title: UnsafePointer<CChar>?) {
    guard v != 0, let view = AlangHost.views[v], AlangHost.nav.sheet == nil else { return }
    AlangHost.detach(view)
    AlangHost.nav.sheet = AlangSheet(id: v, title: AlangHost.string(title))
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

// --- the person who holds the device ---

@_cdecl("ios_confirm")
public func ios_confirm(_ reason: UnsafePointer<CChar>?, _ f: Int64) {
    let context = LAContext()
    let why = AlangHost.string(reason)
    var error: NSError?
    // Face ID or Touch ID, else the code of the device
    guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
        let none = (error as? LAError)?.code == .passcodeNotSet
        AlangHost.onMain { ios_call(f, none ? -1 : 0) }
        return
    }
    context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: why.isEmpty ? " " : why) { ok, failure in
        let none = (failure as? LAError)?.code == .passcodeNotSet
        AlangHost.onMain { ios_call(f, ok ? 1 : none ? -1 : 0) }
    }
}

// --- copying ---

@_cdecl("ios_copy")
public func ios_copy(_ text: UnsafePointer<CChar>?, _ seconds: Int64) {
    var options: [UIPasteboard.OptionsKey: Any] = [.localOnly: true]
    if seconds > 0 { options[.expirationDate] = Date(timeIntervalSinceNow: Double(seconds)) }
    UIPasteboard.general.setItems([["public.utf8-plain-text": AlangHost.string(text)]], options: options)
}

// --- the app: remote notifications, background tasks, notifications ---

/// The delegate of an app of AlangKit: it passes the system's calls on to
/// the program (ios_on_app): "push" for a remote notification, in front
/// or in the background, "fetch" when iOS asks the app to fetch what is
/// new, "token" for the device token, and "open" when the user opens a
/// notification; and it shows a notification that comes while the app is
/// in front.  The pushes come only to an app whose Info.plist has the
/// background mode remote-notification, the fetches with the mode fetch.  A SwiftUI app gives it with
///
///     @UIApplicationDelegateAdaptor(AlangAppDelegate.self) var delegate
///
/// (ios/app/AlangApp.swift).  An app with a delegate of its own makes it a
/// subclass of this one, or passes the same on with Alang.work and
/// Alang.event.
open class AlangAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// The call for remote notifications is there only for an app whose
    /// Info.plist has the background mode remote-notification: iOS warns
    /// about any other app that has it.
    open override func responds(to selector: Selector!) -> Bool {

        if selector == #selector(
            UIApplicationDelegate.application(_:didReceiveRemoteNotification:fetchCompletionHandler:))
        {
            let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
            if !modes.contains("remote-notification") { return false }
        }
        return super.responds(to: selector)
    }

    open func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        Alang.start()
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    open func application(
        _ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data
    ) {
        Alang.event("token", 1, token)
    }

    open func application(
        _ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        Alang.event("token", 0, Data(error.localizedDescription.utf8))
    }

    open func application(
        _ application: UIApplication, didReceiveRemoteNotification info: [AnyHashable: Any],
        fetchCompletionHandler done: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        Alang.work("push", Alang.json(info)) { r in
            done(r == 0 ? .newData : r == 2 ? .failed : .noData)
        }
    }

    /// iOS asks the app to fetch what is new: background fetch, and in the
    /// simulator a push with content-available of xcrun simctl push.
    open func application(
        _ application: UIApplication,
        performFetchWithCompletionHandler done: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        Alang.work("fetch") { r in
            done(r == 0 ? .newData : r == 2 ? .failed : .noData)
        }
    }

    open func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        done([.banner, .list, .sound])
    }

    open func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler done: @escaping () -> Void
    ) {
        Alang.event("open", 0, Alang.json(response.notification.request.content.userInfo))
        done()
    }
}

@_cdecl("ios_push_register")
public func ios_push_register() {
    AlangHost.onMain { UIApplication.shared.registerForRemoteNotifications() }
}

@_cdecl("ios_notify_allow")
public func ios_notify_allow(_ quiet: Bool, _ f: Int64) {
    var options: UNAuthorizationOptions = [.alert, .sound, .badge]
    if quiet { options.insert(.provisional) }
    UNUserNotificationCenter.current().requestAuthorization(options: options) { ok, _ in
        if f != 0 { AlangHost.onMain { ios_call(f, ok ? 1 : 0) } }
    }
}

@_cdecl("ios_notify")
public func ios_notify(
    _ id: UnsafePointer<CChar>?, _ title: UnsafePointer<CChar>?, _ body: UnsafePointer<CChar>?,
    _ ms: Int64
) {
    let c = UNMutableNotificationContent()
    c.title = AlangHost.string(title)
    c.body = AlangHost.string(body)
    c.sound = .default
    var name = AlangHost.string(id)
    if name.isEmpty { name = UUID().uuidString }
    let trigger = ms > 0 ? UNTimeIntervalNotificationTrigger(timeInterval: Double(ms) / 1000, repeats: false) : nil
    UNUserNotificationCenter.current().add(
        UNNotificationRequest(identifier: name, content: c, trigger: trigger))
}

@_cdecl("ios_task")
public func ios_task(_ id: UnsafePointer<CChar>?, _ f: Int64) -> Bool {
    let name = AlangHost.string(id)
    // the system ends the app for a name that its Info.plist does not
    // list, and for one given after the app finished starting
    let allowed = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
    guard allowed.contains(name), !AlangHost.launched, f != 0 else { return false }
    return BGTaskScheduler.shared.register(forTaskWithIdentifier: name, using: .main) { task in
        let n = AlangWork.begin { r, _ in task.setTaskCompleted(success: r != 2) }
        task.expirationHandler = {
            if AlangWork.end(n, 2, nil, call: false) {
                _ = AlangHost.fireApp("expire", n)
                task.setTaskCompleted(success: false)
            }
        }
        ios_call(f, n)
    }
}

@_cdecl("ios_task_schedule")
public func ios_task_schedule(_ id: UnsafePointer<CChar>?, _ seconds: Int64, _ processing: Bool) -> Bool {
    let name = AlangHost.string(id)
    let request: BGTaskRequest
    if processing {
        let r = BGProcessingTaskRequest(identifier: name)
        r.requiresNetworkConnectivity = true
        request = r
    } else {
        request = BGAppRefreshTaskRequest(identifier: name)
    }
    request.earliestBeginDate = Date(timeIntervalSinceNow: Double(max(seconds, 0)))
    do {
        try BGTaskScheduler.shared.submit(request)
        return true
    } catch {
        NSLog("alang: the task %@ was not scheduled: %@", name, "\(error)")
        return false
    }
}
