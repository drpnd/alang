// The camera and pictures of an app, for lib/ios.al: a view that reads QR
// codes (ios_new("scanner")), pictures and videos that the person picks
// (ios_pick, the system's picker, which needs no right to the library) or
// takes (ios_camera), and pictures shown from bytes.  What needs no screen
// (pictures opened as points, JPEGs made anew) is in AlangCore
// (Pictures.swift), for an extension too.

import AVFoundation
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

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        let f = self.f
        let group = DispatchGroup()
        var items = [AlangPicked?](repeating: nil, count: results.count)
        for (i, r) in results.enumerated() {
            let p = r.itemProvider
            group.enter()
            if p.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                p.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, _ in
                    defer { group.leave() }
                    guard let url else { return }
                    // the file goes when this call ends: a copy of the app's own
                    let copy = FileManager.default.temporaryDirectory
                        .appendingPathComponent(UUID().uuidString + "." + url.pathExtension)
                    guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { return }
                    group.enter()
                    Task {
                        let item = await alangVideoItem(copy)
                        DispatchQueue.main.async {
                            items[i] = item
                            group.leave()
                        }
                    }
                }
            } else {
                p.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    let item = data.map(alangPictureItem)
                    DispatchQueue.main.async {
                        items[i] = item
                        group.leave()
                    }
                }
            }
        }
        group.notify(queue: .main) {
            AlangHost.picked = items.compactMap { $0 }
            ios_call(f, Int64(AlangHost.picked.count))
        }
    }

    func imagePickerController(
        _ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
        picker.dismiss(animated: true)
        let f = self.f
        if let url = info[.mediaURL] as? URL {
            Task {
                let item = await alangVideoItem(url)
                DispatchQueue.main.async {
                    AlangHost.picked = [item]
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
            item = p
        }
        AlangHost.picked = item.map { [$0] } ?? []
        ios_call(f, Int64(AlangHost.picked.count))
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
        AlangHost.picked = []
        ios_call(f, 0)
    }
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
    picker.mediaTypes = what == 1 ? [UTType.image.identifier] : what == 2 ? [UTType.movie.identifier]
        : [UTType.image.identifier, UTType.movie.identifier]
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
