// Pictures for lib/ios.al, without a screen (an app and its extensions):
// what ios_pick and ios_camera of AlangKit gave, pictures opened by the
// system and given to the program as points, and JPEGs made anew with
// nothing but the picture in them.
//
// A picture leaves the device only after it was opened and written anew
// (ios_jpeg), so that none of the camera's notes on place, time and
// device go along.  Its size is read before its points are unpacked, and
// refused when it is too large.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

#if canImport(CAlang)
import CAlang
#endif

/// What the person picked or took.
package final class AlangPicked: @unchecked Sendable {
    package var kind: Int64 = 1  // 1 a picture, 2 a video
    package var width: Int64 = 0
    package var height: Int64 = 0
    package var bytes: Int64 = 0
    package var ms: Int64 = 0
    package var data: Data?  // the bytes of a picture
    package var image: CGImage?  // a picture of the camera
    package var url: URL?  // a video, in the temporary folder of the app
    /// The file itself as it was picked or taken (ios_file_read), with the
    /// camera's notes: a copy of the app's own, named as it is (.heic,
    /// .jpeg, .mov).
    package var file: URL?

    package init() {}
}

/// A new folder of its own for the files of one item that is picked or
/// taken, in the temporary folder of the app: their names stay as they
/// were.
package func alangPickFolder() -> URL? {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("alang-picked", isDirectory: true)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    } catch {
        return nil
    }
    return folder
}

/// A name for a file: name with its ending as the type of the file says
/// (".heic", ".jpeg", ".mov"); the letters a name cannot have left out.
package func alangFileName(_ name: String?, _ ending: String) -> String {
    var base = (name ?? "").filter { $0 != "/" && $0 != ":" && $0 != "\0" }
    if base.isEmpty || base.hasPrefix(".") { base = "item" }
    let e = ending.lowercased()
    if e.isEmpty || base.lowercased().hasSuffix("." + e) { return base }
    return base + "." + e
}

/// The most points of a picture that is opened, and the most on a side.
package let alangMostPoints = 100_000_000
package let alangMostSide = 32768

extension AlangHost {
    package static var picked: [AlangPicked] = []
    package static var picture: CGImage?
}

/// The width and the height of the picture of a source, before its points
/// are unpacked, turned as it is to be shown.
package func alangPictureSize(_ source: CGImageSource) -> (Int, Int)? {
    guard let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
        let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int
    else { return nil }
    let orientation = p[kCGImagePropertyOrientation] as? Int ?? 1
    return orientation >= 5 ? (h, w) : (w, h)
}

/// The picture of the bytes, upright, no side longer than most (0: as it
/// is); nil when it is none, or too large.
package func alangOpenPicture(_ data: Data, _ most: Int) -> CGImage? {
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
package func alangSmaller(_ image: CGImage, _ most: Int) -> CGImage? {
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
package func alangJpegClean(_ b: Data) -> Data? {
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
package func alangJpeg(_ rgba: Data, _ w: Int, _ h: Int, _ quality: Int) -> Data? {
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

package func alangPictureItem(_ data: Data) -> AlangPicked {
    let p = AlangPicked()
    p.data = data
    p.bytes = Int64(data.count)
    if let s = CGImageSourceCreateWithData(data as CFData, nil), let (w, h) = alangPictureSize(s) {
        p.width = Int64(w)
        p.height = Int64(h)
    }
    return p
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
