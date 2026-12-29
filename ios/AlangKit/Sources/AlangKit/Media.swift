// The camera and pictures of an app, for lib/ios.al: a view that reads QR
// codes (ios_new("scanner")), pictures and videos that the person picks
// (ios_pick, the system's picker, which needs no right to the library) or
// takes (ios_camera), and pictures shown from bytes.  What needs no screen
// (pictures opened as points, JPEGs made anew) is in AlangCore
// (Pictures.swift), for an extension too.

import AVFoundation
import CoreLocation
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

#if canImport(CAlang)
import CAlang
#endif

extension AlangHost {
    /// The controller in front, to show the system's pickers over it.
    static func front() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var c = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
            ?? scenes.first?.windows.first?.rootViewController
        while let p = c?.presentedViewController { c = p }
        return c
    }
}

// --- the scanner of QR codes (request 39) ---

/// The camera's picture, and the codes that it sees: "found" with the text
/// in ios_text(v); "denied" with 1 in ios_value(v) when the person said no,
/// 2 when the device has no camera.
struct AlangScanner: UIViewRepresentable {
    @ObservedObject var view: AlangView

    func makeUIView(context: Context) -> AlangScannerView {
        let v = AlangScannerView()
        v.owner = view
        v.begin()
        return v
    }

    func updateUIView(_ uiView: AlangScannerView, context: Context) {}

    static func dismantleUIView(_ uiView: AlangScannerView, coordinator: ()) {
        uiView.end()
    }
}

final class AlangScannerView: UIView, AVCaptureMetadataOutputObjectsDelegate {
    weak var owner: AlangView?
    let session = AVCaptureSession()
    var preview: AVCaptureVideoPreviewLayer?
    var last = ""
    var lastTime = 0.0
    static let queue = DispatchQueue(label: "alang.scanner")

    func begin() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            start()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { ok ? self.start() : self.denied(1) }
            }
        default:
            denied(1)
        }
    }

    func denied(_ why: Double) {
        guard let v = owner else { return }
        v.value = why
        AlangHost.fire(v, "denied")
    }

    func start() {
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(for: .video),
            let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input)
        else {
            denied(2)
            return
        }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            denied(2)
            return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        self.layer.addSublayer(layer)
        preview = layer
        setNeedsLayout()
        let s = session
        AlangScannerView.queue.async { s.startRunning() }
    }

    func end() {
        let s = session
        AlangScannerView.queue.async { if s.isRunning { s.stopRunning() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        preview?.frame = bounds
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection
    ) {
        guard let code = objects.compactMap({ $0 as? AVMetadataMachineReadableCodeObject }).first,
            let text = code.stringValue, let v = owner
        else { return }
        // the same code again only after two seconds
        let now = ProcessInfo.processInfo.systemUptime
        if text == last && now - lastTime < 2 { return }
        last = text
        lastTime = now
        v.text = text
        AlangHost.fire(v, "found")
    }
}

// --- pictures that the person picks or takes (request 40) ---

final class AlangPickerDelegate: NSObject, PHPickerViewControllerDelegate, UIImagePickerControllerDelegate,
    UINavigationControllerDelegate
{
    static let shared = AlangPickerDelegate()
    var f: Int64 = 0
    /// ios_camera with 4: a picture with the place, when the app may know
    /// it
    var place = false

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        let f = self.f
        let group = DispatchGroup()
        var items = [AlangPicked?](repeating: nil, count: results.count)
        for (i, r) in results.enumerated() {
            let p = r.itemProvider
            group.enter()
            let name = p.suggestedName
            if p.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                p.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, _ in
                    defer { group.leave() }
                    // the file goes when this call ends: a copy of the app's own
                    guard let url, let copy = alangKeep(url, name) else { return }
                    group.enter()
                    Task {
                        let item = await alangVideoItem(copy)
                        item.file = copy
                        DispatchQueue.main.async {
                            items[i] = item
                            group.leave()
                        }
                    }
                }
            } else {
                // the file as it is in the library (HEIC, JPEG, ...), with
                // its notes: the picker gives the current version as it is
                p.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
                    var item: AlangPicked?
                    if let url, let copy = alangKeep(url, name), let data = try? Data(contentsOf: copy) {
                        item = alangPictureItem(data)
                        item?.file = copy
                    }
                    DispatchQueue.main.async {
                        items[i] = item
                        group.leave()
                    }
                }
            }
        }
        group.notify(queue: .main) {
            AlangHost.picked = items.compactMap { $0 }
            AlangHost.pickedFiles()
            ios_call(f, Int64(AlangHost.picked.count))
        }
    }

    func imagePickerController(
        _ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
        picker.dismiss(animated: true)
        let f = self.f
        if let url = info[.mediaURL] as? URL {
            let copy = alangKeep(url, "VID_" + alangStamp())
            Task {
                let item = await alangVideoItem(copy ?? url)
                item.file = copy
                DispatchQueue.main.async {
                    AlangHost.picked = [item]
                    AlangHost.pickedFiles()
                    ios_call(f, 1)
                }
            }
            return
        }
        var item: AlangPicked?
        if let image = info[.originalImage] as? UIImage {
            // upright, as the camera held it
            let r = UIGraphicsImageRenderer(size: image.size, format: {
                let f = UIGraphicsImageRendererFormat()
                f.scale = 1
                return f
            }())
            let upright = r.image { _ in image.draw(at: .zero) }
            let p = AlangPicked()
            p.image = upright.cgImage
            p.width = Int64(upright.cgImage?.width ?? 0)
            p.height = Int64(upright.cgImage?.height ?? 0)
            // the file: the picture as the camera took it, with its notes
            p.file = alangCameraFile(image, info[.mediaMetadata] as? [String: Any], place)
            if let file = p.file {
                p.bytes = Int64((try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0)
            }
            item = p
        }
        AlangHost.picked = item.map { [$0] } ?? []
        AlangHost.pickedFiles()
        ios_call(f, Int64(AlangHost.picked.count))
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
        AlangHost.picked = []
        AlangHost.pickedFiles()
        ios_call(f, 0)
    }
}

extension AlangHost {
    /// The files of ios_file_name, ios_file_size and ios_file_read are
    /// those of what was picked or taken last.
    static func pickedFiles() {
        let list = picked.map(\.file)
        lock.withLock { files = list }
    }
}

/// A copy of the app's own of the file at url, in a folder of its own,
/// under the name (and the ending of url); nil when it cannot be made.
func alangKeep(_ url: URL, _ name: String?) -> URL? {
    guard let folder = alangPickFolder() else { return nil }
    let base = name ?? url.deletingPathExtension().lastPathComponent
    let copy = folder.appendingPathComponent(alangFileName(base, url.pathExtension))
    do {
        try FileManager.default.copyItem(at: url, to: copy)
    } catch {
        return nil
    }
    return copy
}

/// The time now as a part of a name: 20261230_053012.
func alangStamp() -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyyMMdd_HHmmss"
    return f.string(from: Date())
}

/// A picture of the camera as a file: HEIC (or JPEG where HEIC cannot be
/// written) of the picture as the camera took it, with its notes
/// (mediaMetadata: the time, the device, the settings, how it is turned),
/// and the place of the device only with place, when the app may know it
/// and knows it from the last minutes.
func alangCameraFile(_ image: UIImage, _ notes: [String: Any]?, _ place: Bool) -> URL? {
    guard let cg = image.cgImage, let folder = alangPickFolder() else { return nil }
    var props: [CFString: Any] = [:]
    for (k, v) in notes ?? [:] { props[k as CFString] = v }
    if props[kCGImagePropertyOrientation] == nil {
        props[kCGImagePropertyOrientation] = alangOrientation(image.imageOrientation)
    }
    if place, let gps = alangPlaceNow() { props[kCGImagePropertyGPSDictionary] = gps }
    props[kCGImageDestinationLossyCompressionQuality] = 0.9
    let stamp = alangStamp()
    for (type, ending) in [(UTType.heic, "heic"), (UTType.jpeg, "jpeg")] {
        let url = folder.appendingPathComponent("IMG_" + stamp + "." + ending)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
        else { continue }
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        if CGImageDestinationFinalize(dest) { return url }
        try? FileManager.default.removeItem(at: url)
    }
    return nil
}

/// The orientation of EXIF of a picture of UIKit.
func alangOrientation(_ o: UIImage.Orientation) -> Int {
    switch o {
    case .up: return 1
    case .upMirrored: return 2
    case .down: return 3
    case .downMirrored: return 4
    case .leftMirrored: return 5
    case .right: return 6
    case .rightMirrored: return 7
    case .left: return 8
    @unknown default: return 1
    }
}

/// The place of the device as GPS of EXIF: only when the app may know it
/// and iOS knows it from the last five minutes.
func alangPlaceNow() -> [CFString: Any]? {
    let m = CLLocationManager()
    let status = m.authorizationStatus
    guard status == .authorizedWhenInUse || status == .authorizedAlways, let at = m.location,
        at.horizontalAccuracy >= 0, -at.timestamp.timeIntervalSinceNow < 300
    else { return nil }
    let utc = DateFormatter()
    utc.locale = Locale(identifier: "en_US_POSIX")
    utc.timeZone = TimeZone(identifier: "UTC")
    utc.dateFormat = "yyyy:MM:dd"
    let day = utc.string(from: at.timestamp)
    utc.dateFormat = "HH:mm:ss"
    return [
        kCGImagePropertyGPSLatitude: abs(at.coordinate.latitude),
        kCGImagePropertyGPSLatitudeRef: at.coordinate.latitude >= 0 ? "N" : "S",
        kCGImagePropertyGPSLongitude: abs(at.coordinate.longitude),
        kCGImagePropertyGPSLongitudeRef: at.coordinate.longitude >= 0 ? "E" : "W",
        kCGImagePropertyGPSAltitude: abs(at.altitude),
        kCGImagePropertyGPSAltitudeRef: at.altitude >= 0 ? 0 : 1,
        kCGImagePropertyGPSHPositioningError: at.horizontalAccuracy,
        kCGImagePropertyGPSDateStamp: day,
        kCGImagePropertyGPSTimeStamp: utc.string(from: at.timestamp),
    ]
}

func alangVideoItem(_ url: URL) async -> AlangPicked {
    let p = AlangPicked()
    p.kind = 2
    p.url = url
    p.bytes = Int64((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0)
    let asset = AVURLAsset(url: url)
    if let track = try? await asset.loadTracks(withMediaType: .video).first,
        let (size, turn) = try? await track.load(.naturalSize, .preferredTransform)
    {
        let shown = size.applying(turn)
        p.width = Int64(abs(shown.width))
        p.height = Int64(abs(shown.height))
    }
    if let length = try? await asset.load(.duration) {
        p.ms = Int64((CMTimeGetSeconds(length) * 1000).rounded())
    }
    return p
}

@_cdecl("ios_pick")
public func ios_pick(_ what: Int64, _ most: Int64, _ f: Int64) {
    var config = PHPickerConfiguration()
    config.filter = what == 1 ? .images : what == 2 ? .videos : .any(of: [.images, .videos])
    config.selectionLimit = Int(max(most, 0))
    config.preferredAssetRepresentationMode = .current
    let picker = PHPickerViewController(configuration: config)
    AlangPickerDelegate.shared.f = f
    picker.delegate = AlangPickerDelegate.shared
    guard let front = AlangHost.front() else {
        DispatchQueue.main.async { ios_call(f, 0) }
        return
    }
    front.present(picker, animated: true)
}

@_cdecl("ios_camera")
public func ios_camera(_ what: Int64, _ f: Int64) {
    guard UIImagePickerController.isSourceTypeAvailable(.camera), let front = AlangHost.front() else {
        DispatchQueue.main.async { ios_call(f, -1) }
        return
    }
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    let kind = what & 3
    picker.mediaTypes = kind == 1 ? [UTType.image.identifier] : kind == 2 ? [UTType.movie.identifier]
        : [UTType.image.identifier, UTType.movie.identifier]
    AlangPickerDelegate.shared.place = what & 4 != 0
    AlangPickerDelegate.shared.f = f
    picker.delegate = AlangPickerDelegate.shared
    front.present(picker, animated: true)
}

@_cdecl("ios_set_picture")
public func ios_set_picture(_ v: Int64, _ data: UnsafePointer<UInt8>?, _ count: Int64) {
    guard let view = AlangHost.view(v) else { return }
    let bytes = data.map { Data(bytes: $0, count: Int(max(count, 0))) } ?? Data()
    view.pictureCount += 1
    let mine = view.pictureCount
    DispatchQueue.global(qos: .userInitiated).async {
        // as large as a screen shows it at most
        let image = alangOpenPicture(bytes, 2048)
        DispatchQueue.main.async {
            if view.pictureCount == mine { view.picture = image }
        }
    }
}
