// Video for lib/ios.al: a video made anew from one that the person picked
// (ios_video_make), with each frame passed through the program, and a view
// that plays a video from a file or from bytes that the program gives
// (ios_new("video")).
//
// As for pictures, nothing of the camera's notes goes along: the new file
// is H.264 and AAC in an MP4 with no metadata, and the times of creation
// in its boxes are 0.

import AVFoundation
import AVKit
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

#if canImport(CAlang)
import CAlang
#endif

// --- making a video anew (request 41) ---

extension AlangHost {
    static var progressFn: Int64 = 0
    static var frameFn: Int64 = 0
    /// The frame that the program reads and writes in frame(ms), RGBA.
    static var frame: UnsafeMutablePointer<UInt8>?
    static var frameWidth = 0
    static var frameHeight = 0
    static var making: AlangVideoMaker?
}

final class AlangVideoMaker: @unchecked Sendable {
    var stopped = false
    let lock = NSLock()

    func stop() { lock.withLock { stopped = true } }
    var isStopped: Bool { lock.withLock { stopped } }
}

/// The times of creation in the boxes mvhd, tkhd and mdhd made 0, and the
/// boxes udta and meta (what a writer notes) made free, in the file at url.
func alangVideoPlain(_ url: URL) -> Bool {
    guard let h = try? FileHandle(forUpdating: url) else { return false }
    defer { try? h.close() }
    guard let size = try? h.seekToEnd() else { return false }
    // the boxes at the top, and in moov, trak, mdia
    func walk(_ start: UInt64, _ end: UInt64) throws {
        var at = start
        while at + 8 <= end {
            try h.seek(toOffset: at)
            guard let head = try h.read(upToCount: 16), head.count >= 8 else { return }
            var length = UInt64(head[0]) << 24 | UInt64(head[1]) << 16 | UInt64(head[2]) << 8 | UInt64(head[3])
            let kind = String(decoding: head[4..<8], as: UTF8.self)
            var body = at + 8
            if length == 1, head.count >= 16 {
                length = head[8..<16].reduce(0) { $0 << 8 | UInt64($1) }
                body = at + 16
            } else if length == 0 {
                length = end - at
            }
            guard length >= 8, at + length <= end else { return }
            switch kind {
            case "moov", "trak", "mdia":
                try walk(body, at + length)
            case "udta", "meta":
                try h.seek(toOffset: at + 4)
                try h.write(contentsOf: Data("free".utf8))
            case "mvhd", "tkhd", "mdhd":
                try h.seek(toOffset: body)
                guard let v = try h.read(upToCount: 1), v.count == 1 else { return }
                // version 1: two times of 8 bytes, else of 4, behind the flags
                let n = v[0] == 1 ? 16 : 8
                try h.seek(toOffset: body + 4)
                try h.write(contentsOf: Data(count: n))
            default:
                break
            }
            at += length
        }
    }
    do {
        try walk(0, size)
        return true
    } catch {
        return false
    }
}

/// The new video, on a thread of its own: true when it is written.
func alangMakeVideo(
    _ source: URL, _ from: Double, _ to: Double, _ lines: Int, _ sound: Bool, _ mostBytes: Int64, _ out: URL,
    _ maker: AlangVideoMaker
) async -> Bool {
    let asset = AVURLAsset(url: source)
    guard let track = try? await asset.loadTracks(withMediaType: .video).first,
        let (natural, turn) = try? await track.load(.naturalSize, .preferredTransform),
        let length = try? await asset.load(.duration)
    else { return false }
    let total = CMTimeGetSeconds(length)
    let start = max(0, min(from, total))
    let end = to > start ? min(to, total) : total
    guard end > start else { return false }
    let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
        end: CMTime(seconds: end, preferredTimescale: 600))
    // upright, lines high (as it is when 0), even sides
    let upright = natural.applying(turn)
    let uw = abs(upright.width), uh = abs(upright.height)
    let height = lines > 0 ? min(lines, Int(uh)) : Int(uh)
    let even = { (x: Double) in max(2, Int((x / 2).rounded()) * 2) }
    let h = even(Double(height))
    let w = even(Double(height) * Double(uw) / Double(uh))
    let audio = sound ? (try? await asset.loadTracks(withMediaType: .audio).first) ?? nil : nil
    let seconds = end - start
    var rate = 2_500_000.0 * Double(w * h) / (1280.0 * 720.0)
    if mostBytes > 0 {
        // the most bytes, with room for the sound and the boxes
        let room = Double(mostBytes) * 8 * 0.94 / seconds - (audio != nil ? 128_000 : 0)
        rate = min(rate, max(room, 100_000))
    }

    guard let reader = try? AVAssetReader(asset: asset) else { return false }
    reader.timeRange = range
    let videoOut = AVAssetReaderTrackOutput(track: track, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ])
    videoOut.alwaysCopiesSampleData = false
    reader.add(videoOut)
    var audioOut: AVAssetReaderTrackOutput?
    if let audio {
        let o = AVAssetReaderTrackOutput(track: audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
        reader.add(o)
        audioOut = o
    }
    try? FileManager.default.removeItem(at: out)
    guard let writer = try? AVAssetWriter(outputURL: out, fileType: .mp4) else { return false }
    writer.metadata = []
    writer.shouldOptimizeForNetworkUse = true
    let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: w,
        AVVideoHeightKey: h,
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: Int(rate),
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        ],
    ])
    videoIn.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoIn, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: w,
        kCVPixelBufferHeightKey as String: h,
    ])
    writer.add(videoIn)
    var audioIn: AVAssetWriterInput?
    if audioOut != nil {
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 2, AVSampleRateKey: 44100,
            AVEncoderBitRateKey: 128_000,
        ])
        a.expectsMediaDataInRealTime = false
        writer.add(a)
        audioIn = a
    }
    guard reader.startReading(), writer.startWriting() else { return false }
    writer.startSession(atSourceTime: range.start)

    let context = CIContext()
    let rgba = UnsafeMutablePointer<UInt8>.allocate(capacity: w * h * 4)
    defer { rgba.deallocate() }
    // the turn of the track, then the size
    let orientation: CGImagePropertyOrientation = {
        switch (turn.a, turn.b, turn.c, turn.d) {
        case (0, 1, -1, 0): return .right
        case (0, -1, 1, 0): return .left
        case (-1, 0, 0, -1): return .down
        default: return .up
        }
    }()
    /// The next picture of the reader, upright, sized and through the
    /// program; nil at the end; false when no buffer was made.
    func nextPicture() -> (ok: Bool, buffer: CVPixelBuffer?, time: CMTime) {
        while let sample = videoOut.copyNextSampleBuffer() {
            guard let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            var image = CIImage(cvPixelBuffer: pixels).oriented(orientation)
            image = image.transformed(by: CGAffineTransform(scaleX: CGFloat(w) / image.extent.width,
                y: CGFloat(h) / image.extent.height))
            var made: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool,
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let buffer = made
            else { return (false, nil, time) }
            context.render(image, to: buffer)
            if AlangHost.frameFn != 0 {
                // the frame through the program, as RGBA
                CVPixelBufferLockBaseAddress(buffer, [])
                let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
                let row = CVPixelBufferGetBytesPerRow(buffer)
                for y in 0..<h {
                    let p = base + y * row, q = rgba + y * w * 4
                    for x in 0..<w {
                        q[4 * x] = p[4 * x + 2]
                        q[4 * x + 1] = p[4 * x + 1]
                        q[4 * x + 2] = p[4 * x]
                        q[4 * x + 3] = 255
                    }
                }
                AlangHost.frame = rgba
                AlangHost.frameWidth = w
                AlangHost.frameHeight = h
                ios_call(AlangHost.frameFn, Int64((CMTimeGetSeconds(time) - start) * 1000))
                AlangHost.frame = nil
                for y in 0..<h {
                    let p = base + y * row, q = rgba + y * w * 4
                    for x in 0..<w {
                        p[4 * x] = q[4 * x + 2]
                        p[4 * x + 1] = q[4 * x + 1]
                        p[4 * x + 2] = q[4 * x]
                        p[4 * x + 3] = 255
                    }
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])
            }
            return (true, buffer, time)
        }
        return (true, nil, .invalid)
    }

    // The pictures and the sound side by side: the writer keeps its two
    // inputs close in time, and an input that is ahead is not ready until
    // the other one has caught up.  So the next picture and the next sound
    // wait here, and each goes to its input when that one is ready, the
    // earlier one first.  Nothing is appended to an input that is not
    // ready, and after each wait it is asked again whether the video was
    // stopped and whether the writer still writes (on a phone it may fail
    // when the app goes to the back).
    var picture: CVPixelBuffer?
    var pictureTime = CMTime.invalid
    var picturesEnd = false
    var sound: CMSampleBuffer?
    var soundEnd = audioIn == nil
    var done = 0.0
    var ok = true
    while ok {
        if maker.isStopped || writer.status != .writing {
            ok = false
            break
        }
        if picture == nil && !picturesEnd {
            let next = nextPicture()
            ok = next.ok
            picture = next.buffer
            pictureTime = next.time
            if ok && picture == nil {
                picturesEnd = true
                videoIn.markAsFinished()
            }
            continue
        }
        if sound == nil && !soundEnd, let audioOut, let audioIn {
            sound = audioOut.copyNextSampleBuffer()
            if sound == nil {
                soundEnd = true
                audioIn.markAsFinished()
            }
            continue
        }
        if picturesEnd && soundEnd { break }
        let pictureReady = picture != nil && videoIn.isReadyForMoreMediaData
        let soundReady = sound != nil && audioIn?.isReadyForMoreMediaData == true
        if let buffer = picture, pictureReady,
            !soundReady || CMTimeCompare(pictureTime, CMSampleBufferGetPresentationTimeStamp(sound!)) <= 0
        {
            ok = adaptor.append(buffer, withPresentationTime: pictureTime)
            picture = nil
            let now = (CMTimeGetSeconds(pictureTime) - start) / seconds
            if now - done >= 0.01 {
                done = now
                let f = AlangHost.progressFn
                if f != 0 { DispatchQueue.main.async { ios_call(f, Int64(min(now, 1) * 1000)) } }
            }
        } else if let sample = sound, soundReady, let audioIn {
            ok = audioIn.append(sample)
            sound = nil
        } else {
            usleep(2000)
        }
    }
    if !ok || maker.isStopped || reader.status == .failed || writer.status != .writing {
        reader.cancelReading()
        if writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: out)
        return false
    }
    await writer.finishWriting()
    return writer.status == .completed && alangVideoPlain(out)
}

@_cdecl("ios_video_make")
public func ios_video_make(
    _ i: Int64, _ fromMs: Int64, _ toMs: Int64, _ lines: Int64, _ sound: Bool, _ mostBytes: Int64,
    _ path: UnsafePointer<CChar>?, _ f: Int64
) {
    let out = URL(fileURLWithPath: AlangHost.string(path))
    guard i >= 0, i < AlangHost.picked.count, let source = AlangHost.picked[Int(i)].url, AlangHost.making == nil else {
        DispatchQueue.main.async { ios_call(f, 0) }
        return
    }
    let maker = AlangVideoMaker()
    AlangHost.making = maker
    Thread.detachNewThread {
        let done = DispatchSemaphore(value: 0)
        var made = false
        Task.detached {
            made = await alangMakeVideo(source, Double(fromMs) / 1000, Double(toMs) / 1000, Int(lines), sound,
                mostBytes, out, maker)
            done.signal()
        }
        done.wait()
        DispatchQueue.main.async {
            AlangHost.making = nil
            // a stop that came before this answer (from the progress, say,
            // which came before it on this thread): 0, and no file
            let whole = made && !maker.isStopped
            if made && !whole { try? FileManager.default.removeItem(at: out) }
            ios_call(f, whole ? 1 : 0)
        }
    }
}

@_cdecl("ios_video_stop")
public func ios_video_stop() {
    AlangHost.making?.stop()
}

@_cdecl("ios_on_progress")
public func ios_on_progress(_ f: Int64) { AlangHost.progressFn = f }

@_cdecl("ios_video_frames")
public func ios_video_frames(_ f: Int64) { AlangHost.frameFn = f }

@_cdecl("ios_frame_width")
public func ios_frame_width() -> Int64 { Int64(AlangHost.frameWidth) }

@_cdecl("ios_frame_height")
public func ios_frame_height() -> Int64 { Int64(AlangHost.frameHeight) }

@_cdecl("ios_frame_read")
public func ios_frame_read(_ out: UnsafeMutablePointer<UInt8>?, _ count: Int64) -> Bool {
    guard let frame = AlangHost.frame, let out, count == Int64(AlangHost.frameWidth * AlangHost.frameHeight * 4)
    else { return false }
    out.update(from: frame, count: Int(count))
    return true
}

@_cdecl("ios_frame_write")
public func ios_frame_write(_ data: UnsafePointer<UInt8>?, _ count: Int64) -> Bool {
    guard let frame = AlangHost.frame, let data, count == Int64(AlangHost.frameWidth * AlangHost.frameHeight * 4)
    else { return false }
    frame.update(from: data, count: Int(count))
    return true
}

// --- a view that plays a video ---

/// The bytes of a video that the program gives by range (ios_video_from):
/// AVFoundation asks for ranges, the program answers with ios_video_give.
final class AlangVideoBytes: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    let size: Int64
    let f: Int64
    var waiting: [AVAssetResourceLoadingRequest] = []
    var asked: Int64 = -1  // the place that the program was asked for last

    init(size: Int64, f: Int64) {
        self.size = size
        self.f = f
    }

    func resourceLoader(
        _ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
    ) -> Bool {
        if let info = request.contentInformationRequest {
            info.contentType = UTType.mpeg4Movie.identifier
            info.contentLength = size
            info.isByteRangeAccessSupported = true
        }
        guard request.dataRequest != nil else {
            request.finishLoading()
            return true
        }
        waiting.append(request)
        ask()
        return true
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        waiting.removeAll { $0 === request }
    }

    /// Ask the program for what the first request that waits needs next.
    func ask() {
        guard let r = waiting.first, let d = r.dataRequest else { return }
        let at = d.currentOffset != 0 ? d.currentOffset : d.requestedOffset
        if at == asked { return }
        asked = at
        ios_call(f, at)
    }

    /// The program gave the bytes at at.
    func give(_ at: Int64, _ data: Data) {
        asked = -1
        for r in waiting {
            guard let d = r.dataRequest else { continue }
            let want = d.currentOffset != 0 ? d.currentOffset : d.requestedOffset
            if want < at || want >= at + Int64(data.count) { continue }
            let end = d.requestsAllDataToEndOfResource ? size : d.requestedOffset + Int64(d.requestedLength)
            let n = Int(min(at + Int64(data.count), end) - want)
            if n > 0 { d.respond(with: data.subdata(in: Int(want - at)..<Int(want - at) + n)) }
            if d.currentOffset >= end { r.finishLoading() }
        }
        waiting.removeAll { $0.isFinished || $0.isCancelled }
        // the next question later: AVFoundation may want another place
        DispatchQueue.main.async { self.ask() }
    }
}

extension AlangHost {
    static var videoBytes: [Int64: AlangVideoBytes] = [:]
}

struct AlangVideo: View {
    @ObservedObject var view: AlangView

    var body: some View {
        VideoPlayer(player: view.player)
            .aspectRatio(16 / 9, contentMode: .fit)
    }
}

@_cdecl("ios_video_file")
public func ios_video_file(_ v: Int64, _ path: UnsafePointer<CChar>?) {
    guard let view = AlangHost.view(v) else { return }
    view.player = AVPlayer(url: URL(fileURLWithPath: AlangHost.string(path)))
}

@_cdecl("ios_video_from")
public func ios_video_from(_ v: Int64, _ size: Int64, _ f: Int64) {
    guard let view = AlangHost.view(v), size > 0 else { return }
    let bytes = AlangVideoBytes(size: size, f: f)
    AlangHost.videoBytes[v] = bytes
    // an address of its own, which no server is asked for
    let asset = AVURLAsset(url: URL(string: "alang-video://video/\(v).mp4")!)
    asset.resourceLoader.setDelegate(bytes, queue: .main)
    view.player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
}

@_cdecl("ios_video_give")
public func ios_video_give(_ v: Int64, _ at: Int64, _ data: UnsafePointer<UInt8>?, _ count: Int64) {
    guard let bytes = AlangHost.videoBytes[v], let data, count > 0 else { return }
    bytes.give(at, Data(bytes: data, count: Int(count)))
}

@_cdecl("ios_video_play")
public func ios_video_play(_ v: Int64, _ on: Bool) {
    guard let player = AlangHost.view(v)?.player else { return }
    if on { player.play() } else { player.pause() }
}

/// Whether the video of v is ready to play, and how far it is: "ready MS".
@_cdecl("ios_video_state")
public func ios_video_state(_ v: Int64) -> Int64 {
    guard let item = AlangHost.view(v)?.player?.currentItem else { return -1 }
    return item.status == .readyToPlay ? 1 : item.status == .failed ? -1 : 0
}
