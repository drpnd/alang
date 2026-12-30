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
//   test_repeat_video(path, times, out), test_video_sound(path)   a long
//                      video with sound, and what is in a video's sound
//   test_talk_place()  where the scroll of a talk is
//   test_ax(label)     the element of VoiceOver of that label: its traits
//                      and its frame
//   test_keyboard()    whether the keyboard is up, and how high
//   test_smooth_start(step, frames), test_smooth()   the highest scroll
//                      view scrolled frame by frame, and the frames that
//                      came late
//   test_passkey_options(kind, json)   the options as Passkey.swift reads
//                      them, one line
//   test_passkey_registration(...), test_passkey_assertion(...)   the JSON
//                      that Passkey.swift writes of what iOS gives

import AVFoundation
import ImageIO
import SwiftUI
import UserNotifications

private func number(_ x: Double) -> String {
    x == x.rounded() && abs(x) < 1e15 ? String(Int64(x)) : String(x)
}

private func describe(_ v: AlangView, _ depth: Int, _ out: inout [String]) {
    var line = String(repeating: "  ", count: depth) + v.kind
    if !v.text.isEmpty { line += " \"\(v.text)\"" }
    if !v.label.isEmpty { line += " label=\"\(v.label)\"" }
    if !v.hint.isEmpty { line += " hint=\"\(v.hint)\"" }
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
    if !v.acts.isEmpty { line += " acts=" + v.acts.joined(separator: "|") }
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
        if let sh = nav.sheet { out.append("sheet \"\(sh.title)\"") }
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

/// The color as dark mode shows it: "r g b a".
@_cdecl("test_color_dark")
public func test_color_dark(_ text: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    guard let c = AlangColor(AlangHost.string(text)) else { return AlangHost.give("none") }
    let dark = UIColor(c.color).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    dark.getRed(&r, green: &g, blue: &b, alpha: &a)
    let byte = { (x: CGFloat) in String(Int((x * 255).rounded())) }
    return AlangHost.give("\(byte(r)) \(byte(g)) \(byte(b)) \(number(Double(a)))")
}

/// The text of the Info.plist key in the language of the app (its
/// InfoPlist.strings), "" for none.
@_cdecl("test_localized")
public func test_localized(_ key: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    let k = AlangHost.string(key)
    return AlangHost.give((Bundle.main.localizedInfoDictionary?[k] as? String) ?? "")
}

/// The language that the app runs in, of those it has.
@_cdecl("test_localization")
public func test_localization() -> UnsafePointer<CChar>? {
    AlangHost.give(Bundle.main.preferredLocalizations.first ?? "")
}

/// The style "padding" as AlangStyle reads it: "top leading bottom
/// trailing", or "none".
@_cdecl("test_insets")
public func test_insets(_ text: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    guard let e = AlangStyle.insets(AlangHost.string(text)) else { return AlangHost.give("none") }
    let n = [e.top, e.leading, e.bottom, e.trailing].map { number(Double($0)) }
    return AlangHost.give(n.joined(separator: " "))
}

/// The style "border": "width r g b a" (of light), or "none".
@_cdecl("test_border")
public func test_border(_ text: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    guard let (w, c) = AlangStyle.border(AlangHost.string(text)) else { return AlangHost.give("none") }
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    UIColor(c).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
    let byte = { (x: CGFloat) in String(Int((x * 255).rounded())) }
    return AlangHost.give("\(number(Double(w))) \(byte(r)) \(byte(g)) \(byte(b)) \(number(Double(a)))")
}

/// The style "weight": "1" when AlangStyle knows it.
@_cdecl("test_weight")
public func test_weight(_ text: UnsafePointer<CChar>?) -> Bool {
    AlangStyle.weight(AlangHost.string(text)) != nil
}

/// Where AlangFlow puts views of the sizes "100x20 50x10" in a row of
/// width: "x,y x,y / WxH".
@_cdecl("test_flow")
public func test_flow(_ sizes: UnsafePointer<CChar>?, _ width: Double, _ spacing: Double,
    _ align: UnsafePointer<CChar>?
) -> UnsafePointer<CChar>? {
    let list = AlangHost.string(sizes).split(separator: " ").map { w -> CGSize in
        let p = w.split(separator: "x").compactMap { Double($0) }
        return CGSize(width: p[0], height: p[1])
    }
    let a = AlangHost.string(align)
    let h: HorizontalAlignment = a == "center" ? .center : a == "trailing" ? .trailing : .leading
    let v: VerticalAlignment = a == "top" ? .top : a == "bottom" ? .bottom : .center
    let (points, size) = AlangFlow.place(list, CGFloat(width), CGFloat(spacing), h, v)
    let p = points.map { number(Double($0.x)) + "," + number(Double($0.y)) }.joined(separator: " ")
    return AlangHost.give(p + " / " + number(Double(size.width)) + "x" + number(Double(size.height)))
}

/// What ios_pick gives for the file at path, picked under name: one
/// picture, its file kept as ios_pick keeps it.
@_cdecl("test_pick_file")
public func test_pick_file(_ path: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>?) {
    let url = URL(fileURLWithPath: AlangHost.string(path))
    AlangHost.picked = []
    if let copy = alangKeep(url, AlangHost.string(name)), let data = try? Data(contentsOf: copy) {
        let item = alangPictureItem(data)
        item.file = copy
        AlangHost.picked = [item]
    }
    AlangHost.pickedFiles()
}

/// What the notes of the picture of these bytes say: "place LAT LON",
/// "model M", "taken T", or "none"; "no picture".
@_cdecl("test_notes")
public func test_notes(_ data: UnsafePointer<UInt8>?, _ count: Int64) -> UnsafePointer<CChar>? {
    let bytes = data.map { Data(bytes: $0, count: Int(max(count, 0))) } ?? Data()
    guard let s = CGImageSourceCreateWithData(bytes as CFData, nil), CGImageSourceGetCount(s) > 0,
        let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any]
    else { return AlangHost.give("no picture") }
    var parts: [String] = []
    if let gps = p[kCGImagePropertyGPSDictionary] as? [CFString: Any],
        let lat = gps[kCGImagePropertyGPSLatitude] as? Double, let lon = gps[kCGImagePropertyGPSLongitude] as? Double
    {
        parts.append("place \(lat) \(lon)")
    }
    if let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any], let m = tiff[kCGImagePropertyTIFFModel] as? String {
        parts.append("model \(m)")
    }
    if let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any],
        let t = exif[kCGImagePropertyExifDateTimeOriginal] as? String
    {
        parts.append("taken \(t)")
    }
    return AlangHost.give(parts.isEmpty ? "none" : parts.joined(separator: ", "))
}

/// The file that ios_camera writes of the picture at path, with the
/// notes of that file as the camera gives them (without a place): its
/// path, "" when none was written.
@_cdecl("test_camera_file")
public func test_camera_file(_ path: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    let url = URL(fileURLWithPath: AlangHost.string(path))
    guard let image = UIImage(contentsOfFile: url.path), let s = CGImageSourceCreateWithURL(url as CFURL, nil),
        var notes = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [String: Any]
    else { return AlangHost.give("") }
    notes[kCGImagePropertyGPSDictionary as String] = nil
    return AlangHost.give(alangCameraFile(image, notes, false)?.path ?? "")
}

/// The field of ios_focus (0: none).
@_cdecl("test_focus")
public func test_focus() -> Int64 {
    AlangHost.nav.focus
}

/// Whether this is the main thread.
@_cdecl("test_on_main")
public func test_on_main() -> Bool {
    Thread.isMainThread
}

/// The text on the clipboard, "" for none.
@_cdecl("test_pasteboard")
public func test_pasteboard() -> UnsafePointer<CChar>? {
    AlangHost.give(UIPasteboard.general.string ?? "")
}

/// "excluded PROTECTION" of the file or folder at path.
@_cdecl("test_backup")
public func test_backup(_ path: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    let p = AlangHost.string(path)
    let url = URL(fileURLWithPath: p)
    let excluded = (try? url.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup ?? false
    let attributes = (try? FileManager.default.attributesOfItem(atPath: p)) ?? [:]
    let protection = (attributes[.protectionKey] as? FileProtectionType)?.rawValue ?? "none"
    return AlangHost.give("\(excluded ? 1 : 0) \(protection)")
}

/// The minutes ahead of UTC at s, as Foundation says (TimeZone.current).
@_cdecl("test_zone_minutes")
public func test_zone_minutes(_ s: Int64) -> Int64 {
    Int64(TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: Double(s))) / 60)
}

/// "first last count end" of the views that the talk v shows.
@_cdecl("test_seen")
public func test_seen(_ v: Int64) -> UnsafePointer<CChar>? {
    guard let view = AlangHost.view(v) else { return AlangHost.give("none") }
    return AlangHost.give("\(view.seen.first ?? 0) \(view.seen.last ?? 0) \(view.seen.count) \(view.atEnd ? 1 : 0)")
}

/// What the picker would give: one picture of these bytes.
@_cdecl("test_pick_data")
public func test_pick_data(_ data: UnsafePointer<UInt8>?, _ count: Int64) {
    let bytes = data.map { Data(bytes: $0, count: Int(max(count, 0))) } ?? Data()
    AlangHost.picked = [alangPictureItem(bytes)]
}

/// How many views in v show a picture.
@_cdecl("test_pictures")
public func test_pictures(_ v: Int64) -> Int64 {
    Int64(AlangHost.view(v)?.children.filter { $0.picture != nil }.count ?? 0)
}

/// "id thread level|..." of the notifications in the Notification Center,
/// by id.
@_cdecl("test_delivered")
public func test_delivered() -> UnsafePointer<CChar>? {
    let done = DispatchSemaphore(value: 0)
    var lines: [String] = []
    UNUserNotificationCenter.current().getDeliveredNotifications { list in
        lines = list.filter { $0.request.identifier.hasPrefix("alang.") }.map { n in
            let c = n.request.content
            let level = c.interruptionLevel == .passive ? "passive" : c.interruptionLevel == .active ? "active" : "other"
            return "\(n.request.identifier) \(c.threadIdentifier) \(level)"
        }.sorted()
        done.signal()
    }
    _ = done.wait(timeout: .now() + 5)
    return AlangHost.give(lines.joined(separator: "|"))
}

/// The number on the icon of the app.
@_cdecl("test_badge")
public func test_badge() -> Int64 {
    Int64(UIApplication.shared.applicationIconBadgeNumber)
}

/// What the picker of files would give: the file at path.
@_cdecl("test_files_from")
public func test_files_from(_ path: UnsafePointer<CChar>?) {
    AlangHost.lock.withLock { AlangHost.files = [URL(fileURLWithPath: AlangHost.string(path))] }
}

/// A video for the tests at path: seconds long, 1280 by 720, green with a
/// noise of n percent of its points (to make it large), with the place,
/// the time and the device in its metadata, as a phone writes them.
@_cdecl("test_make_video")
public func test_make_video(_ path: UnsafePointer<CChar>?, _ seconds: Int64, _ noise: Int64) -> Bool {
    let url = URL(fileURLWithPath: AlangHost.string(path))
    try? FileManager.default.removeItem(at: url)
    // as a phone writes it: QuickTime, with its metadata
    guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return false }
    let place = AVMutableMetadataItem()
    place.identifier = .quickTimeMetadataLocationISO6709
    place.value = "+35.6812+139.7671+004.000/" as NSString
    let made = AVMutableMetadataItem()
    made.identifier = .quickTimeMetadataCreationDate
    made.value = "2026-12-29T23:59:00+0900" as NSString
    let model = AVMutableMetadataItem()
    model.identifier = .quickTimeMetadataModel
    model.value = "Alang Phone 1" as NSString
    writer.metadata = [place, made, model]
    writer.shouldOptimizeForNetworkUse = true
    let w = 1280, h = 720
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: noise > 0 ? 24_000_000 : 2_000_000],
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
    ])
    writer.add(input)
    guard writer.startWriting() else { return false }
    writer.startSession(atSourceTime: .zero)
    // the points of every frame from one picture, at another place for each
    var seed: UInt32 = 1
    var picture = [UInt8](repeating: 0, count: w * h * 4 + 65536 * 4)
    for k in 0..<(picture.count / 4) {
        seed = seed &* 1_103_515_245 &+ 12345
        let noisy = Int64(seed >> 25) < noise
        picture[4 * k] = noisy ? UInt8(truncatingIfNeeded: seed >> 8) : 40
        picture[4 * k + 1] = noisy ? UInt8(truncatingIfNeeded: seed >> 16) : 200
        picture[4 * k + 2] = 40
        picture[4 * k + 3] = 255
    }
    for i in 0..<Int(seconds * 30) {
        while !input.isReadyForMoreMediaData { usleep(1000) }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &made)
        guard let b = made else { return false }
        CVPixelBufferLockBaseAddress(b, [])
        let base = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(b)
        let shift = (i * 9973) % 65536 * 4
        picture.withUnsafeBufferPointer { src in
            for y in 0..<h {
                (base + y * row).update(from: src.baseAddress! + shift + y * w * 4, count: w * 4)
            }
        }
        CVPixelBufferUnlockBaseAddress(b, [])
        if !adaptor.append(b, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30)) { return false }
    }
    input.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    return writer.status == .completed
}

/// What the picker would give: the video at path.
@_cdecl("test_pick_video")
public func test_pick_video(_ path: UnsafePointer<CChar>?) {
    let url = URL(fileURLWithPath: AlangHost.string(path))
    let done = DispatchSemaphore(value: 0)
    var item: AlangPicked?
    Task.detached {
        item = await alangVideoItem(url)
        done.signal()
    }
    done.wait()
    if let item { AlangHost.picked = [item] }
}

/// "w h ms red" of the video at path: its size, its length, and whether
/// the point in its middle is red at 500 ms.
@_cdecl("test_video_info")
public func test_video_info(_ path: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    let asset = AVURLAsset(url: URL(fileURLWithPath: AlangHost.string(path)))
    let done = DispatchSemaphore(value: 0)
    var text = "none"
    Task.detached {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
            let size = try? await track.load(.naturalSize), let length = try? await asset.load(.duration)
        else {
            done.signal()
            return
        }
        let g = AVAssetImageGenerator(asset: asset)
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        var red = "?"
        if let (image, _) = try? await g.image(at: CMTime(value: 1, timescale: 2)) {
            let c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(image, in: CGRect(x: -Double(image.width) / 2, y: -Double(image.height) / 2,
                width: Double(image.width), height: Double(image.height)))
            let p = c.data!.assumingMemoryBound(to: UInt8.self)
            red = p[0] > 150 && p[1] < 100 ? "red" : "\(p[0]),\(p[1]),\(p[2])"
        }
        text = "\(Int(size.width)) \(Int(size.height)) \(Int((CMTimeGetSeconds(length) * 1000).rounded())) \(red)"
        done.signal()
    }
    done.wait()
    return AlangHost.give(text)
}

/// The video at path times times in a row, as QuickTime at out (its samples
/// as they are): a long video with sound from a short one.
@_cdecl("test_repeat_video")
public func test_repeat_video(_ path: UnsafePointer<CChar>?, _ times: Int64, _ out: UnsafePointer<CChar>?) -> Bool {
    let asset = AVURLAsset(url: URL(fileURLWithPath: AlangHost.string(path)))
    let to = URL(fileURLWithPath: AlangHost.string(out))
    try? FileManager.default.removeItem(at: to)
    let done = DispatchSemaphore(value: 0)
    var ok = false
    Task.detached {
        defer { done.signal() }
        guard let length = try? await asset.load(.duration) else { return }
        let all = AVMutableComposition()
        for k in 0..<Int(times) {
            let at = CMTimeMultiply(length, multiplier: Int32(k))
            guard (try? await all.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: asset, at: at))
                != nil
            else { return }
        }
        guard let export = AVAssetExportSession(asset: all, presetName: AVAssetExportPresetPassthrough) else { return }
        ok = (try? await export.export(to: to, as: .mov)) != nil
    }
    done.wait()
    return ok
}

/// "video_ms frames sound_ms clicks first_ms last_ms" of the video at
/// path: the length of its picture and how many there are, the length of
/// its sound (-1: it has none), and the clicks in its sound (a start above
/// 0.3 after 200 ms of quiet), how many and when the first and the last one
/// began.
@_cdecl("test_video_sound")
public func test_video_sound(_ path: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    let asset = AVURLAsset(url: URL(fileURLWithPath: AlangHost.string(path)))
    let done = DispatchSemaphore(value: 0)
    var text = "none"
    Task.detached {
        defer { done.signal() }
        guard let video = try? await asset.loadTracks(withMediaType: .video).first,
            let range = try? await video.load(.timeRange), let reader = try? AVAssetReader(asset: asset)
        else { return }
        let ms = { (t: CMTime) in Int((CMTimeGetSeconds(t) * 1000).rounded()) }
        let pictures = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
        reader.add(pictures)
        var sound: AVAssetReaderTrackOutput?
        var soundMs = -1
        if let audio = try? await asset.loadTracks(withMediaType: .audio).first,
            let r = try? await audio.load(.timeRange)
        {
            soundMs = ms(r.duration)
            let o = AVAssetReaderTrackOutput(track: audio, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
            ])
            reader.add(o)
            sound = o
        }
        guard reader.startReading() else { return }
        var frames = 0
        while let s = pictures.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(s) > 0 { frames += 1 }
        }
        var clicks: [Int] = []
        var loudAt = -1.0
        while let sound, let s = sound.copyNextSampleBuffer() {
            guard let format = CMSampleBufferGetFormatDescription(s),
                let d = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
                let block = CMSampleBufferGetDataBuffer(s)
            else { continue }
            let channels = Int(d.mChannelsPerFrame)
            let n = CMSampleBufferGetNumSamples(s)
            var data = [Float](repeating: 0, count: n * channels)
            guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n * channels * 4, destination: &data)
                == kCMBlockBufferNoErr
            else { continue }
            let t0 = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(s))
            for i in 0..<n where abs(data[i * channels]) > 0.3 {
                let t = t0 + Double(i) / d.mSampleRate
                if loudAt < 0 || t - loudAt > 0.2 { clicks.append(Int((t * 1000).rounded())) }
                loudAt = t
            }
        }
        text = "\(ms(range.duration)) \(frames) \(soundMs) \(clicks.count) \(clicks.first ?? -1) \(clicks.last ?? -1)"
    }
    done.wait()
    return AlangHost.give(text)
}

/// Where the scroll of a talk is, in points of the window: "offset top
/// bottom content room from to" (contentOffset.y, the insets, the height
/// of the content and of the scroll view, and where the scroll view is),
/// of the highest scroll view that is not a field; "none" when there is
/// none.
@_cdecl("test_talk_place")
public func test_talk_place() -> UnsafePointer<CChar>? {
    var found: [UIScrollView] = []
    func walk(_ v: UIView) {
        if let s = v as? UIScrollView, !(v is UITextView) { found.append(s) }
        v.subviews.forEach(walk)
    }
    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
        scene.windows.forEach(walk)
    }
    guard let s = found.max(by: { $0.bounds.height < $1.bounds.height }) else { return AlangHost.give("none") }
    let frame = s.convert(s.bounds, to: nil)
    let i = s.adjustedContentInset
    func n(_ x: CGFloat) -> String { String(format: "%.1f", Double(x)) }
    return AlangHost.give("\(n(s.contentOffset.y)) \(n(i.top)) \(n(i.bottom)) \(n(s.contentSize.height)) \(n(s.bounds.height)) \(n(frame.minY)) \(n(frame.maxY))")
}

/// The elements of VoiceOver in the app's windows whose label is label:
/// "N TRAITS X Y W H" of the first (N how many there are; TRAITS button,
/// header, image, selected, joined by ",", or "-"; its frame in points of
/// the screen), "0" when there is none.
@_cdecl("test_ax")
public func test_ax(_ label: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
    let want = AlangHost.string(label)
    var found: [NSObject] = []
    func walk(_ o: NSObject, _ depth: Int) {
        guard depth < 80, !o.accessibilityElementsHidden else { return }
        if let v = o as? UIView, v.isHidden || v.alpha == 0 { return }
        if o.isAccessibilityElement {
            if o.accessibilityLabel == want { found.append(o) }
            return
        }
        if let list = o.accessibilityElements as? [NSObject] {
            list.forEach { walk($0, depth + 1) }
        } else if let v = o as? UIView {
            v.subviews.forEach { walk($0, depth + 1) }
        }
    }
    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
        scene.windows.forEach { walk($0, 0) }
    }
    guard let first = found.first else { return AlangHost.give("0") }
    let t = first.accessibilityTraits
    var traits: [String] = []
    if t.contains(.button) { traits.append("button") }
    if t.contains(.header) { traits.append("header") }
    if t.contains(.image) { traits.append("image") }
    if t.contains(.selected) { traits.append("selected") }
    let f = first.accessibilityFrame
    func n(_ x: CGFloat) -> String { String(format: "%.1f", Double(x)) }
    return AlangHost.give(
        "\(found.count) \(traits.isEmpty ? "-" : traits.joined(separator: ",")) \(n(f.minX)) \(n(f.minY)) \(n(f.width)) \(n(f.height))")
}

/// The keyboard on the screen as AlangKit follows it: "UP COVER" (1 when
/// it is up, and the points of the window it covers from below).
@_cdecl("test_keyboard")
public func test_keyboard() -> UnsafePointer<CChar>? {
    let k = AlangKeyboard.shared
    return AlangHost.give("\(k.top != nil ? 1 : 0) \(String(format: "%.1f", Double(k.cover)))")
}

/// Scrolling the highest scroll view, step points each frame (back at
/// either end), for a number of frames.
private final class Smooth: NSObject {
    static var now: Smooth?
    let scroll: UIScrollView
    var step: CGFloat
    let frames: Int
    var times: [CFTimeInterval] = []
    var period: CFTimeInterval = 0
    var result = ""
    var link: CADisplayLink?

    init(scroll: UIScrollView, step: CGFloat, frames: Int) {
        self.scroll = scroll
        self.step = step
        self.frames = frames
    }

    @objc func tick(_ l: CADisplayLink) {
        times.append(l.timestamp)
        period = l.duration
        if times.count > frames {
            l.invalidate()
            link = nil
            var late = 0
            var most: CFTimeInterval = 0
            for i in 1..<times.count {
                let d = times[i] - times[i - 1]
                if d > period * 1.5 { late += 1 }
                most = max(most, d)
            }
            let mean = (times[times.count - 1] - times[0]) / Double(times.count - 1)
            result = "\(frames) \(late) " + String(format: "%.2f %.2f %.2f", mean * 1000, most * 1000, period * 1000)
            return
        }
        let low = -scroll.adjustedContentInset.top
        let high = max(scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height, low)
        var y = scroll.contentOffset.y + step
        if y > high || y < low {
            step = -step
            y = min(max(y, low), high)
        }
        scroll.contentOffset.y = y
    }
}

/// Start scrolling the highest scroll view (not a field) by step points
/// each frame for frames frames; test_smooth() says how it went.
@_cdecl("test_smooth_start")
public func test_smooth_start(_ step: Double, _ frames: Int64) {
    var found: [UIScrollView] = []
    func walk(_ v: UIView) {
        if let s = v as? UIScrollView, !(v is UITextView), v.window != nil, !v.isHidden { found.append(s) }
        v.subviews.forEach(walk)
    }
    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
        scene.windows.forEach(walk)
    }
    guard let s = found.max(by: { $0.contentSize.height < $1.contentSize.height }) else { return }
    let m = Smooth(scroll: s, step: CGFloat(step), frames: Int(frames))
    let link = CADisplayLink(target: m, selector: #selector(Smooth.tick))
    m.link = link
    Smooth.now = m
    link.add(to: .main, forMode: .common)
}

/// How the scroll of test_smooth_start went: "FRAMES LATE MEAN MOST
/// PERIOD" (frames that came more than half a frame late; the mean and
/// the longest time between frames, and the time of a frame, in ms); ""
/// until it ended.
@_cdecl("test_smooth")
public func test_smooth() -> UnsafePointer<CChar>? {
    AlangHost.give(Smooth.now?.result ?? "")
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
