// The camera and pictures, for lib/ios.al: a view that reads QR codes
// (ios_new("scanner")), pictures and videos that the person picks
// (ios_pick, the system's picker, which needs no right to the library) or
// takes (ios_camera), pictures opened by the system and given to the
// program as points, JPEGs made anew with nothing but the picture in
// them, and pictures shown from bytes.
//
// A picture leaves the device only after it was opened and written anew
// (ios_jpeg), so that none of the camera's notes on place, time and
// device go along.  Its size is read before its points are unpacked, and
// refused when it is too large.

import AVFoundation
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

#if canImport(CAlang)
import CAlang
#endif

/// What the person picked or took.
final class AlangPicked: @unchecked Sendable {
    var kind: Int64 = 1  // 1 a picture, 2 a video
    var width: Int64 = 0
    var height: Int64 = 0
    var bytes: Int64 = 0
    var ms: Int64 = 0
    var data: Data?  // the bytes of a picture
    var image: CGImage?  // a picture of the camera
    var url: URL?  // a video, in the temporary folder of the app
}

/// The most points of a picture that is opened, and the most on a side.
let alangMostPoints = 100_000_000
let alangMostSide = 32768

extension AlangHost {
    static var picked: [AlangPicked] = []
    static var picture: CGImage?

    /// The controller in front, to show the system's pickers over it.
    static func front() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var c = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
            ?? scenes.first?.windows.first?.rootViewController
        while let p = c?.presentedViewController { c = p }
        return c
    }
}

/// The width and the height of the picture of a source, before its points
/// are unpacked, turned as it is to be shown.
func alangPictureSize(_ source: CGImageSource) -> (Int, Int)? {
    guard let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
        let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int
    else { return nil }
    let orientation = p[kCGImagePropertyOrientation] as? Int ?? 1
    return orientation >= 5 ? (h, w) : (w, h)
}

/// The picture of the bytes, upright, no side longer than most (0: as it
/// is); nil when it is none, or too large.
func alangOpenPicture(_ data: Data, _ most: Int) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
        let (w, h) = alangPictureSize(source), w > 0, h > 0, w <= alangMostSide, h <= alangMostSide,
        w * h <= alangMostPoints
    else { return nil }
    let side = most > 0 ? min(most, max(w, h)) : max(w, h)
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: side,
        kCGImageSourceShouldCacheImmediately: true,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
}

/// A picture no larger than most on a side.
func alangSmaller(_ image: CGImage, _ most: Int) -> CGImage? {
    let side = max(image.width, image.height)
    if most <= 0 || side <= most { return image }
    let scale = Double(most) / Double(side)
    let w = max(1, Int((Double(image.width) * scale).rounded()))
    let h = max(1, Int((Double(image.height) * scale).rounded()))
    guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    c.interpolationQuality = .high
    c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return c.makeImage()
}

/// The segments of a JPEG that a picture needs: every APPn (JFIF, Exif
/// with the place, the time and the device, XMP, ICC, MPF) and every
/// comment left out.
func alangJpegClean(_ b: Data) -> Data? {
    let b = [UInt8](b)
    guard b.count >= 4, b[0] == 0xff, b[1] == 0xd8 else { return nil }
    var out = Data([0xff, 0xd8])
    var i = 2
    while i + 4 <= b.count {
        guard b[i] == 0xff else { return nil }
        let m = b[i + 1]
        if m == 0xff {
            i += 1
            continue
        }
        if m == 0xd9 {
            out.append(contentsOf: b[i..<i + 2])
            break
        }
        let len = Int(b[i + 2]) << 8 | Int(b[i + 3])
        guard len >= 2, i + 2 + len <= b.count else { return nil }
        if m == 0xda {
            out.append(contentsOf: b[i...])
            break
        }
        if !((m >= 0xe0 && m <= 0xef) || m == 0xfe) {
            out.append(contentsOf: b[i..<i + 2 + len])
        }
        i += 2 + len
    }
    return out
}

/// The picture of the points, as a JPEG with nothing else in it.
func alangJpeg(_ rgba: Data, _ w: Int, _ h: Int, _ quality: Int) -> Data? {
    guard w > 0, h > 0, rgba.count >= w * h * 4, let provider = CGDataProvider(data: rgba as CFData),
        let image = CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    else { return nil }
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    let q = Double(min(max(quality, 1), 100)) / 100
    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return alangJpegClean(out as Data)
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

func alangPictureItem(_ data: Data) -> AlangPicked {
    let p = AlangPicked()
    p.data = data
    p.bytes = Int64(data.count)
    if let s = CGImageSourceCreateWithData(data as CFData, nil), let (w, h) = alangPictureSize(s) {
        p.width = Int64(w)
        p.height = Int64(h)
    }
    return p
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

@_cdecl("ios_picked_info")
public func ios_picked_info(_ i: Int64, _ out: UnsafeMutablePointer<Int64>?, _ count: Int64) -> Bool {
    guard i >= 0, i < AlangHost.picked.count, let out, count >= 5 else { return false }
    let p = AlangHost.picked[Int(i)]
    out[0] = p.kind
    out[1] = p.width
    out[2] = p.height
    out[3] = p.bytes
    out[4] = p.ms
    return true
}

/// The picture of item i or of data, opened on a thread of its own: f(1)
/// with ios_picture_size and ios_picture_rgba, or f(0).
private func open(_ load: @escaping () -> CGImage?, _ f: Int64) {
    DispatchQueue.global(qos: .userInitiated).async {
        let image = load()
        DispatchQueue.main.async {
            AlangHost.picture = image
            ios_call(f, image == nil ? 0 : 1)
        }
    }
}

@_cdecl("ios_picture_open")
public func ios_picture_open(_ i: Int64, _ most: Int64, _ f: Int64) {
    guard i >= 0, i < AlangHost.picked.count else {
        DispatchQueue.main.async { ios_call(f, 0) }
        return
    }
    let p = AlangHost.picked[Int(i)]
    open({
        if let data = p.data { return alangOpenPicture(data, Int(most)) }
        if let image = p.image { return alangSmaller(image, Int(most)) }
        return nil
    }, f)
}

@_cdecl("ios_picture_read")
public func ios_picture_read(_ data: UnsafePointer<UInt8>?, _ count: Int64, _ most: Int64, _ f: Int64) {
    let bytes = data.map { Data(bytes: $0, count: Int(max(count, 0))) } ?? Data()
    open({ alangOpenPicture(bytes, Int(most)) }, f)
}

@_cdecl("ios_picture_width")
public func ios_picture_width() -> Int64 { Int64(AlangHost.picture?.width ?? 0) }

@_cdecl("ios_picture_height")
public func ios_picture_height() -> Int64 { Int64(AlangHost.picture?.height ?? 0) }

@_cdecl("ios_picture_rgba")
public func ios_picture_rgba(_ out: UnsafeMutablePointer<UInt8>?, _ count: Int64) -> Bool {
    guard let image = AlangHost.picture, let out else { return false }
    let w = image.width, h = image.height
    guard count == Int64(w * h * 4),
        let c = CGContext(data: out, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return false }
    c.clear(CGRect(x: 0, y: 0, width: w, height: h))
    c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return true
}

@_cdecl("ios_jpeg")
public func ios_jpeg(
    _ rgba: UnsafePointer<UInt8>?, _ count: Int64, _ w: Int64, _ h: Int64, _ quality: Int64, _ f: Int64
) {
    let bytes = rgba.map { Data(bytes: $0, count: Int(max(count, 0))) } ?? Data()
    DispatchQueue.global(qos: .userInitiated).async {
        let jpeg = alangJpeg(bytes, Int(w), Int(h), Int(quality))
        DispatchQueue.main.async {
            AlangHost.lend(jpeg ?? Data()) { ios_call(f, jpeg == nil ? 0 : 1) }
        }
    }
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
