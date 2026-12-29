// What an app asks of the device, for lib/ios.al: notifications taken
// back and quiet, files in and out, sharing, the position once, where
// faces and writing are in a picture, Apple's check for nudity, and a map
// with a point and a circle.

import CoreLocation
import MapKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import Vision

#if canImport(SensitiveContentAnalysis)
import SensitiveContentAnalysis
#endif
#if canImport(CAlang)
import CAlang
#endif

/// A picture of RGBA points, as the program gives it.
func alangImage(_ rgba: UnsafePointer<UInt8>?, _ count: Int64, _ w: Int64, _ h: Int64) -> CGImage? {
    guard let rgba, w > 0, h > 0, count >= w * h * 4,
        let provider = CGDataProvider(data: Data(bytes: rgba, count: Int(w * h * 4)) as CFData)
    else { return nil }
    return CGImage(
        width: Int(w), height: Int(h), bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: Int(w) * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
}

// --- notifications (request 47) ---

private let center = UNUserNotificationCenter.current()

@_cdecl("ios_notify_with")
public func ios_notify_with(
    _ id: UnsafePointer<CChar>?, _ title: UnsafePointer<CChar>?, _ body: UnsafePointer<CChar>?, _ ms: Int64,
    _ thread: UnsafePointer<CChar>?, _ level: UnsafePointer<CChar>?
) {
    let c = UNMutableNotificationContent()
    c.title = AlangHost.string(title)
    c.body = AlangHost.string(body)
    c.threadIdentifier = AlangHost.string(thread)
    switch AlangHost.string(level) {
    case "passive":
        // no light, no sound
        c.interruptionLevel = .passive
    case "time-sensitive":
        c.interruptionLevel = .timeSensitive
        c.sound = .default
    default:
        c.interruptionLevel = .active
        c.sound = .default
    }
    var name = AlangHost.string(id)
    if name.isEmpty { name = UUID().uuidString }
    let trigger = ms > 0 ? UNTimeIntervalNotificationTrigger(timeInterval: Double(ms) / 1000, repeats: false) : nil
    center.add(UNNotificationRequest(identifier: name, content: c, trigger: trigger))
}

@_cdecl("ios_notify_drop")
public func ios_notify_drop(_ id: UnsafePointer<CChar>?) {
    let name = AlangHost.string(id)
    center.removeDeliveredNotifications(withIdentifiers: [name])
    center.removePendingNotificationRequests(withIdentifiers: [name])
}

@_cdecl("ios_notify_drop_thread")
public func ios_notify_drop_thread(_ thread: UnsafePointer<CChar>?) {
    let t = AlangHost.string(thread)
    center.getDeliveredNotifications { list in
        let ids = list.filter { $0.request.content.threadIdentifier == t }.map(\.request.identifier)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }
    center.getPendingNotificationRequests { list in
        let ids = list.filter { $0.content.threadIdentifier == t }.map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }
}

@_cdecl("ios_badge")
public func ios_badge(_ n: Int64) {
    center.setBadgeCount(Int(max(n, 0)))
}

// --- files in and out, sharing (request 42b) ---

extension AlangHost {
    /// The files that ios_file_pick, ios_pick or ios_camera gave last
    /// (copies of the app's own); nil for an item without one.
    static var files: [URL?] = []
}

final class AlangDocuments: NSObject, UIDocumentPickerDelegate {
    static let shared = AlangDocuments()
    var f: Int64 = 0
    var most = 0
    var saving = false

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let f = self.f
        if saving {
            ios_call(f, 1)
            return
        }
        let list = most > 0 ? Array(urls.prefix(most)) : urls
        AlangHost.lock.withLock { AlangHost.files = list.map { Optional($0) } }
        ios_call(f, Int64(list.count))
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        if !saving { AlangHost.lock.withLock { AlangHost.files = [] } }
        ios_call(f, 0)
    }
}

@_cdecl("ios_file_pick")
public func ios_file_pick(_ most: Int64, _ f: Int64) {
    guard let front = AlangHost.front() else {
        DispatchQueue.main.async { ios_call(f, 0) }
        return
    }
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
    picker.allowsMultipleSelection = most != 1
    let d = AlangDocuments.shared
    d.f = f
    d.most = Int(max(most, 0))
    d.saving = false
    picker.delegate = d
    front.present(picker, animated: true)
}

private func fileURL(_ i: Int64) -> URL? {
    AlangHost.lock.withLock { i >= 0 && i < AlangHost.files.count ? AlangHost.files[Int(i)] : nil }
}

@_cdecl("ios_file_name")
public func ios_file_name(_ i: Int64) -> UnsafePointer<CChar>? {
    AlangHost.give(fileURL(i)?.lastPathComponent ?? "")
}

@_cdecl("ios_file_size")
public func ios_file_size(_ i: Int64) -> Int64 {
    guard let url = fileURL(i), let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int
    else { return -1 }
    return Int64(size)
}

/// The bytes of file i from at into buf: how many, 0 at its end, -1 when
/// there is no such file.  From any thread.
@_cdecl("ios_file_read")
public func ios_file_read(_ i: Int64, _ at: Int64, _ buf: UnsafeMutablePointer<UInt8>?, _ room: Int64) -> Int64 {
    // straight into buf, and nothing kept on a thread that has no pool of
    // its own
    autoreleasepool {
        guard let url = fileURL(i), let buf, at >= 0, room >= 0 else { return -1 }
        let fd = url.withUnsafeFileSystemRepresentation { $0.map { open($0, O_RDONLY) } ?? -1 }
        guard fd >= 0 else { return -1 }
        defer { close(fd) }
        // the pieces of a large file stay out of the cache of the system
        _ = fcntl(fd, F_NOCACHE, 1)
        let n = pread(fd, buf, Int(room), off_t(at))
        return n < 0 ? -1 : Int64(n)
    }
}

@_cdecl("ios_file_save")
public func ios_file_save(_ name: UnsafePointer<CChar>?, _ path: UnsafePointer<CChar>?, _ f: Int64) {
    let from = URL(fileURLWithPath: AlangHost.string(path))
    let n = AlangHost.string(name)
    // a copy with the name that the person sees
    let copy = FileManager.default.temporaryDirectory.appendingPathComponent(n.isEmpty ? from.lastPathComponent : n)
    try? FileManager.default.removeItem(at: copy)
    guard (try? FileManager.default.copyItem(at: from, to: copy)) != nil, let front = AlangHost.front() else {
        DispatchQueue.main.async { ios_call(f, 0) }
        return
    }
    let picker = UIDocumentPickerViewController(forExporting: [copy], asCopy: true)
    let d = AlangDocuments.shared
    d.f = f
    d.saving = true
    picker.delegate = d
    front.present(picker, animated: true)
}

@_cdecl("ios_share")
public func ios_share(_ text: UnsafePointer<CChar>?, _ path: UnsafePointer<CChar>?) {
    var items: [Any] = []
    let t = AlangHost.string(text)
    let p = AlangHost.string(path)
    if !t.isEmpty { items.append(t) }
    if !p.isEmpty { items.append(URL(fileURLWithPath: p)) }
    guard !items.isEmpty, let front = AlangHost.front() else { return }
    let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
    if let pop = sheet.popoverPresentationController {
        pop.sourceView = front.view
        pop.sourceRect = CGRect(x: front.view.bounds.midX, y: front.view.bounds.maxY, width: 1, height: 1)
    }
    front.present(sheet, animated: true)
}

@_cdecl("ios_open")
public func ios_open(_ url: UnsafePointer<CChar>?) -> Bool {
    guard let u = URL(string: AlangHost.string(url)), let scheme = u.scheme, !scheme.isEmpty else { return false }
    UIApplication.shared.open(u)
    return true
}

@_cdecl("ios_open_app")
public func ios_open_app(_ url: UnsafePointer<CChar>?, _ f: Int64) {
    let answer = { (ok: Bool) in
        if f != 0 { AlangHost.onMain { ios_call(f, ok ? 1 : 0) } }
    }
    guard let u = URL(string: AlangHost.string(url)), let scheme = u.scheme?.lowercased(), !scheme.isEmpty else {
        answer(false)
        return
    }
    // an address of the web goes to an app only as a universal link: else
    // Safari would open it, and what was meant for an app would go to a
    // server.  A scheme of an app's own opens that app, or nothing.
    let web = scheme == "https" || scheme == "http"
    AlangHost.onMain {
        UIApplication.shared.open(u, options: web ? [.universalLinksOnly: true] : [:]) { ok in answer(ok) }
    }
}

// --- the position, once (request 48) ---

final class AlangPosition: NSObject, CLLocationManagerDelegate {
    static let shared = AlangPosition()
    let manager = CLLocationManager()
    var f: Int64 = 0
    var waiting = false
    var asking = false
    var reading: [Double]?
    var timer: Timer?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    func begin(_ ms: Int64, _ f: Int64) {
        if waiting { end(0) }
        self.f = f
        waiting = true
        timer = Timer.scheduledTimer(withTimeInterval: Double(max(ms, 0)) / 1000, repeats: false) { _ in self.end(0) }
        switch manager.authorizationStatus {
        case .notDetermined:
            // "while using", never "always"
            asking = true
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            end(-1)
        default:
            manager.requestLocation()
        }
    }

    func end(_ r: Int64) {
        guard waiting else { return }
        waiting = false
        timer?.invalidate()
        timer = nil
        ios_call(f, r)
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        guard waiting, asking else { return }
        switch m.authorizationStatus {
        case .notDetermined: return
        case .denied, .restricted:
            asking = false
            end(-1)
        default:
            asking = false
            m.requestLocation()
        }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard waiting, let l = locations.last else { return }
        let simulated = l.sourceInformation?.isSimulatedBySoftware == true
        reading = [l.coordinate.latitude, l.coordinate.longitude, l.horizontalAccuracy,
            max(0, -l.timestamp.timeIntervalSinceNow), simulated ? 1 : 0]
        end(1)
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        let code = (error as? CLError)?.code
        end(code == .denied ? -1 : 0)
    }
}

@_cdecl("ios_position")
public func ios_position(_ ms: Int64, _ f: Int64) {
    AlangHost.onMain { AlangPosition.shared.begin(ms, f) }
}

@_cdecl("ios_position_read")
public func ios_position_read(_ out: UnsafeMutablePointer<Double>?, _ count: Int64) -> Bool {
    guard let out, count >= 5, let r = AlangPosition.shared.reading else { return false }
    for i in 0..<5 { out[i] = r[i] }
    return true
}

// --- where faces and writing are (request 50) ---

extension AlangHost {
    static var found: [[Double]] = []
}

@_cdecl("ios_find_in")
public func ios_find_in(_ rgba: UnsafePointer<UInt8>?, _ count: Int64, _ w: Int64, _ h: Int64, _ what: Int64, _ f: Int64) {
    guard let image = alangImage(rgba, count, w, h), what == 1 || what == 2 else {
        DispatchQueue.main.async { ios_call(f, -1) }
        return
    }
    DispatchQueue.global(qos: .userInitiated).async {
        // where they are, and nothing of who it is or what is written
        let request: VNImageBasedRequest = what == 1 ? VNDetectFaceRectanglesRequest() : VNDetectTextRectanglesRequest()
        #if targetEnvironment(simulator)
        // the simulator has no Neural Engine for the faces
        request.usesCPUOnly = true
        #endif
        var boxes: [[Double]]?
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            let results = (request.results as? [VNDetectedObjectObservation]) ?? []
            boxes = results.map { o in
                let b = o.boundingBox
                return [b.minX * Double(w), (1 - b.maxY) * Double(h), b.width * Double(w), b.height * Double(h)]
            }
        } catch {
            boxes = nil
        }
        DispatchQueue.main.async {
            AlangHost.found = boxes ?? []
            ios_call(f, boxes.map { Int64($0.count) } ?? -1)
        }
    }
}

@_cdecl("ios_found")
public func ios_found(_ i: Int64, _ out: UnsafeMutablePointer<Double>?, _ count: Int64) -> Bool {
    guard let out, count >= 4, i >= 0, i < AlangHost.found.count else { return false }
    for k in 0..<4 { out[k] = AlangHost.found[Int(i)][k] }
    return true
}

// --- Apple's check for nudity (request 51) ---

@_cdecl("ios_sensitive_ready")
public func ios_sensitive_ready() -> Bool {
    #if canImport(SensitiveContentAnalysis)
    return SCSensitivityAnalyzer().analysisPolicy != .disabled
    #else
    return false
    #endif
}

@_cdecl("ios_sensitive")
public func ios_sensitive(_ rgba: UnsafePointer<UInt8>?, _ count: Int64, _ w: Int64, _ h: Int64, _ f: Int64) {
    #if canImport(SensitiveContentAnalysis)
    let analyzer = SCSensitivityAnalyzer()
    guard analyzer.analysisPolicy != .disabled, let image = alangImage(rgba, count, w, h) else {
        DispatchQueue.main.async { ios_call(f, -1) }
        return
    }
    Task {
        let r: Int64
        do {
            r = try await analyzer.analyzeImage(image).isSensitive ? 1 : 0
        } catch {
            r = -1
        }
        DispatchQueue.main.async { ios_call(f, r) }
    }
    #else
    DispatchQueue.main.async { ios_call(f, -1) }
    #endif
}

// --- a map with a point and a circle (request 49) ---

/// The map of a view of the kind "map": the place of view.map (latitude,
/// longitude, the radius in meters) in the middle, with a circle of that
/// radius.  The person moves the map or taps a point: the middle is the
/// place then, and "change" comes.  The device's own place shows only with
/// the style "me" = "1".
struct AlangMap: View {
    @ObservedObject var view: AlangView
    @State private var position: MapCameraPosition = .automatic
    @State private var moving = 0

    var place: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: view.map[0], longitude: view.map[1])
    }

    var body: some View {
        MapReader { proxy in
            Map(position: $position) {
                MapCircle(center: place, radius: max(view.map[2], 1))
                    .foregroundStyle(Color.accentColor.opacity(0.2))
                    .stroke(Color.accentColor, lineWidth: 2)
                Marker("", coordinate: place)
                if view.styles["me"] == "1" { UserAnnotation() }
            }
            .onTapGesture { point in
                guard let c = proxy.convert(point, from: .local) else { return }
                view.map[0] = c.latitude
                view.map[1] = c.longitude
                show()
                AlangHost.fire(view, "change")
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                // a move of the program is no change of the person
                if moving > 0 {
                    moving -= 1
                    return
                }
                let c = context.region.center
                if abs(c.latitude - view.map[0]) < 1e-9 && abs(c.longitude - view.map[1]) < 1e-9 { return }
                view.map[0] = c.latitude
                view.map[1] = c.longitude
                AlangHost.fire(view, "change")
            }
            .onAppear { show() }
            .onChange(of: view.mapMoves) { _, _ in show() }
        }
        .accessibilityLabel(Text(view.label.isEmpty ? "Map" : view.label))
    }

    func show() {
        moving += 1
        let span = max(view.map[2], 1) * 3
        position = .region(MKCoordinateRegion(center: place, latitudinalMeters: span, longitudinalMeters: span))
    }
}

@_cdecl("ios_map")
public func ios_map(_ v: Int64, _ lat: Double, _ lon: Double, _ meters: Double) {
    guard let view = AlangHost.view(v), (-90...90).contains(lat), (-180...180).contains(lon), meters >= 0 else { return }
    view.map = [lat, lon, meters]
    view.mapMoves += 1
}

@_cdecl("ios_map_at")
public func ios_map_at(_ v: Int64, _ out: UnsafeMutablePointer<Double>?, _ count: Int64) -> Bool {
    guard let view = AlangHost.view(v), let out, count >= 3 else { return false }
    for i in 0..<3 { out[i] = view.map[i] }
    return true
}
