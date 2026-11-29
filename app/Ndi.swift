// Ndi.swift (v33, 29.11.2026): every phone tab can be its own NDI source (Marko: "Every phone existing there, as I'm
// connecting to it, it will have NDI output ... So I can share it through OBS and then stream it online").
//
// The picture does NOT come from the window: the same H.264 samples that go to the tab's display layer are decoded a
// second time by a VTDecompressionSession of our own (hardware), straight to UYVY ('2vuy', the native NDI format, so the
// runtime does no colour conversion; BGRA -> BGRX as a fallback). So the NDI picture is the same when the window is
// covered, minimised, on another screen or the tab is not shown. A steady 30 Hz clock sends the newest decoded picture
// (scrcpy sends nothing while the phone's screen does not change, so the last picture is sent again): the declared
// 30/1 is the real rate (MANTRA_MANIFEST modules/ndi-best-practice.md §4). While the phone is away: black, 5 per second.
// The sound is the phone's own (playback capture, 48 kHz stereo), planar float, before the Mac's mute and monitor.
// v34: the phone's sound packets arrive in bursts (picture and sound share one adb connection), so the sound goes through
// a small buffer paced by the Mac's clock (100 ms on USB / Wi-Fi, 300 ms on Tailscale) and the picture is held back by
// the same time, so lips and sound stay together. Cost: that much latency on the NDI output (the window is not delayed).
// v35: while no receiver is connected (NDIlib_send_get_no_connections), nothing is decoded or sent; the source stays listed.
//
// The NDI runtime that NDI Tools installs (/usr/local/lib/libndi.dylib) is loaded with dlopen, as Meditation Room and
// Sound Link do: no NDI SDK file is in this public repository and nothing of NDI is bundled in the release. Full NDI
// (SpeedHQ), not HX: HX sending on the Mac needs the Advanced SDK, which we do not hold for macOS.
import Foundation
import CoreMedia
import CoreVideo
import VideoToolbox

struct NdiSendCreate { var p_ndi_name: UnsafePointer<CChar>?; var p_groups: UnsafePointer<CChar>?; var clock_video: Bool; var clock_audio: Bool }
struct NdiVideoFrame {
    var xres: Int32, yres: Int32, FourCC: UInt32, frame_rate_N: Int32, frame_rate_D: Int32
    var picture_aspect_ratio: Float, frame_format_type: Int32, timecode: Int64
    var p_data: UnsafeMutablePointer<UInt8>?, line_stride_in_bytes: Int32, p_metadata: UnsafePointer<CChar>?, timestamp: Int64
}
struct NdiAudioFrame {
    var sample_rate: Int32, no_channels: Int32, no_samples: Int32, timecode: Int64
    var p_data: UnsafeMutablePointer<Float>?, channel_stride_in_bytes: Int32, p_metadata: UnsafePointer<CChar>?, timestamp: Int64
}

let NDI_FOURCC_UYVY: UInt32 = 0x5956_5955
let NDI_FOURCC_BGRX: UInt32 = 0x5852_4742

/// The installed NDI runtime, loaded once per process (NDIlib_initialize once, never NDIlib_destroy).
final class NdiRuntime {
    static let shared = NdiRuntime()
    typealias FInit = @convention(c) () -> Bool
    typealias FCreate = @convention(c) (UnsafeRawPointer) -> UnsafeMutableRawPointer?
    typealias FSend = @convention(c) (UnsafeMutableRawPointer, UnsafeRawPointer) -> Void
    typealias FDestroy = @convention(c) (UnsafeMutableRawPointer) -> Void
    typealias FSourceName = @convention(c) (UnsafeMutableRawPointer) -> UnsafeRawPointer?
    typealias FVersion = @convention(c) () -> UnsafePointer<CChar>?
    typealias FConnections = @convention(c) (UnsafeMutableRawPointer, UInt32) -> Int32
    private(set) var fConnections: FConnections?
    private(set) var fCreate: FCreate?
    private(set) var fVideo: FSend?
    private(set) var fAudio: FSend?
    private(set) var fDestroy: FDestroy?
    private(set) var fName: FSourceName?
    private(set) var path = ""
    private var tried = false
    private let lock = NSLock()

    func load() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if tried { return fCreate != nil }
        tried = true
        var paths: [String] = []
        for k in ["NDI_RUNTIME_DIR_V6", "NDI_RUNTIME_DIR_V5"] {
            if let d = ProcessInfo.processInfo.environment[k] { paths.append(d + "/libndi.dylib") }
        }
        paths += ["/usr/local/lib/libndi.dylib", "/Library/NDI SDK for Apple/lib/macOS/libndi.dylib",
                  "/Library/Application Support/NewTek/NDI/libndi.dylib", "/opt/homebrew/lib/libndi.dylib"]
        for p in paths {
            guard FileManager.default.fileExists(atPath: p), let h = dlopen(p, RTLD_NOW) else { continue }
            func sym<T>(_ n: String, _ t: T.Type) -> T? { dlsym(h, n).map { unsafeBitCast($0, to: t) } }
            guard let ini = sym("NDIlib_initialize", FInit.self), let c = sym("NDIlib_send_create", FCreate.self),
                  let v = sym("NDIlib_send_send_video_v2", FSend.self), let a = sym("NDIlib_send_send_audio_v2", FSend.self),
                  let d = sym("NDIlib_send_destroy", FDestroy.self) else { logLine("ndi: \(p) lacks the send functions"); continue }
            guard ini() else { logLine("ndi: NDIlib_initialize refused (\(p))"); continue }
            fCreate = c; fVideo = v; fAudio = a; fDestroy = d
            fName = sym("NDIlib_send_get_source_name", FSourceName.self)
            fConnections = sym("NDIlib_send_get_no_connections", FConnections.self)
            var ver = "?"
            if let fv = sym("NDIlib_version", FVersion.self), let s = fv() { ver = String(cString: s) }
            path = p
            logLine("ndi: runtime \(p) version \(ver)")
            return true
        }
        logLine("ndi: no NDI runtime found (install NDI Tools)")
        return false
    }
}

/// One phone's NDI source. Fed by Session (video samples, live flag) and AudioOut (PCM); switched by the NDI button.
final class NdiOut {
    static let fps: Int32 = 30
    private let decodeQ = DispatchQueue(label: "ndi.decode")
    private let sendQ = DispatchQueue(label: "ndi.send", qos: .userInteractive)
    private let lock = NSLock()
    /// asks the phone for a fresh key frame (scrcpy RESET_VIDEO); set by Session
    var needKeyframe: () -> Void = {}

    // under lock
    private var _on = false
    private var _live = false
    private var _receivers = 0                  // receivers connected now; 0 = nothing is decoded or sent (v34)
    private var _published = ""
    private var latest: CVPixelBuffer?
    private var fresh = false
    private var pending = 0
    private var dropping = false
    private var sizeW = 0, sizeH = 0
    private var decoded = 0, decodeErrors = 0, sentNew = 0, repeats = 0, blacks = 0, audioFrames = 0, drops = 0
    // the picture waits in `frames` as long as the sound waits in its buffer, so both leave together (lip sync)
    private var frames: [(t: UInt64, pb: CVPixelBuffer)] = []
    // the sound: a small buffer paced by the Mac's clock, because the phone's packets arrive in bursts (one adb
    // connection carries picture and sound): 100 ms on USB / Wi-Fi, 300 ms on Tailscale (Session sets it)
    private let aCap = 96000
    private var aL = [Float](repeating: 0, count: 96000), aR = [Float](repeating: 0, count: 96000)
    private var aHead = 0, aCount = 0
    private var aPrimed = false
    private var aDue = 0.0
    private var aTarget = 4800
    private var lastAudioIn: UInt64 = 0
    private var aUnderruns = 0, aTrims = 0

    // sendQ only
    private var sender: UnsafeMutableRawPointer?
    private var timer: DispatchSourceTimer?
    private var black: [UInt8] = []
    private var blackW = 0, blackH = 0
    private var tickN = 0
    private var lastTickNs: UInt64 = 0

    // decodeQ only
    private var vt: VTDecompressionSession?
    private var vtFormat: CMFormatDescription?
    private var waitKey = true
    private var preferBGRA = false
    private var badInARow = 0

    var isOn: Bool { lock.lock(); defer { lock.unlock() }; return _on }
    var publishedName: String { lock.lock(); defer { lock.unlock() }; return _published }

    /// A name NDI tools take: letters, digits, space . _ - only, never parentheses (ndi-best-practice.md §1).
    static func cleanName(_ phone: String) -> String {
        let ok = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " ._-"))
        let space = Unicode.Scalar(UInt8(32))
        var view = String.UnicodeScalarView()
        for u in phone.unicodeScalars { view.append(ok.contains(u) ? u : space) }
        let mapped = String(view)
        let words = mapped.split(separator: " ").map(String.init)
        let base = words.isEmpty ? "Phone" : words.joined(separator: " ")
        return String(base.prefix(80))
    }

    /// Switches the source on or off. On: false when the runtime is missing or the source could not be made.
    @discardableResult
    func set(_ want: Bool, name: String) -> Bool {
        if want == isOn { return true }
        if !want {
            lock.lock(); _on = false; lock.unlock()
            sendQ.sync {
                timer?.cancel(); timer = nil
                if let s = sender { NdiRuntime.shared.fDestroy?(s) }
                sender = nil
            }
            decodeQ.sync {
                if let v = vt { VTDecompressionSessionInvalidate(v) }
                vt = nil; vtFormat = nil; waitKey = true
            }
            lock.lock(); latest = nil; fresh = false; _published = ""; frames = []; aCount = 0; aPrimed = false; lock.unlock()
            logLine("ndi: OFF '\(name)'")
            return true
        }
        guard NdiRuntime.shared.load(), let create = NdiRuntime.shared.fCreate else { return false }
        var made: UnsafeMutableRawPointer?
        name.withCString { n in
            var c = NdiSendCreate(p_ndi_name: n, p_groups: nil, clock_video: false, clock_audio: false)
            made = withUnsafePointer(to: &c) { create(UnsafeRawPointer($0)) }
        }
        guard let s = made else { logLine("ndi: could not create the source '\(name)'"); return false }
        var pub = name
        if let f = NdiRuntime.shared.fName, let src = f(s),
           let p = src.assumingMemoryBound(to: UnsafePointer<CChar>?.self).pointee { pub = String(cString: p) }
        decodeQ.sync { waitKey = true; badInARow = 0 }
        lock.lock(); _on = true; _published = pub; pending = 0; dropping = false; lock.unlock()
        sendQ.sync {
            sender = s; tickN = 0
            let t = DispatchSource.makeTimerSource(queue: sendQ)
            t.schedule(deadline: .now(), repeating: .nanoseconds(1_000_000_000 / Int(NdiOut.fps)), leeway: .milliseconds(1))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume(); timer = t
        }
        logLine("ndi: ON, published as '\(pub)'")
        needKeyframe()
        return true
    }

    /// The sound buffer for this route: 100 ms (USB, Wi-Fi) or 300 ms (Tailscale, where packets come up to 700 ms apart).
    func setAudioTarget(ms: Int) {
        lock.lock(); aTarget = max(20, min(1000, ms)) * 48; aPrimed = false; lock.unlock()
    }

    func shutdown() { if isOn { set(false, name: publishedName) } }

    /// The stream is LIVE or not (Session.set). Away = black frames, the last picture is dropped.
    func setLive(_ live: Bool) {
        lock.lock(); _live = live; if !live { latest = nil; fresh = false; frames = []; aCount = 0; aPrimed = false }; lock.unlock()
    }

    // MARK: video in (the Session's video thread)
    func video(_ sample: CMSampleBuffer, key: Bool) {
        lock.lock()
        guard _on, _receivers > 0 else { lock.unlock(); return }
        if dropping {
            if !key { drops += 1; lock.unlock(); return }
            dropping = false
        }
        if pending > 20 {                       // the decoder fell behind: drop to the next key frame
            dropping = true; drops += 1; lock.unlock()
            needKeyframe(); return
        }
        pending += 1
        lock.unlock()
        decodeQ.async { [weak self] in
            guard let self = self else { return }
            self.decode(sample, key: key)
            self.lock.lock(); self.pending -= 1; self.lock.unlock()
        }
    }

    private func makeSession(_ f: CMFormatDescription) -> VTDecompressionSession? {
        let formats: [OSType] = preferBGRA ? [kCVPixelFormatType_32BGRA] : [kCVPixelFormatType_422YpCbCr8, kCVPixelFormatType_32BGRA]
        for pf in formats {
            let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: pf),
                                        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
            var s: VTDecompressionSession?
            let st = VTDecompressionSessionCreate(allocator: kCFAllocatorDefault, formatDescription: f, decoderSpecification: nil,
                                                  imageBufferAttributes: attrs as CFDictionary, outputCallback: nil, decompressionSessionOut: &s)
            let dims = CMVideoFormatDescriptionGetDimensions(f)
            if st == noErr, let made = s {
                logLine("ndi: decoder \(dims.width)x\(dims.height) to \(pf == kCVPixelFormatType_32BGRA ? "BGRA" : "UYVY")")
                return made
            }
            logLine("ndi: decoder to \(pf == kCVPixelFormatType_32BGRA ? "BGRA" : "UYVY") failed (\(st))")
        }
        return nil
    }

    private func decode(_ sample: CMSampleBuffer, key: Bool) {
        guard isOn, let f = CMSampleBufferGetFormatDescription(sample) else { return }
        if vt == nil || !CMFormatDescriptionEqual(vtFormat, otherFormatDescription: f) {      // first frame, rotation, new size
            if let v = vt { VTDecompressionSessionInvalidate(v) }
            vt = makeSession(f); vtFormat = f; waitKey = true
        }
        guard let v = vt else { return }
        if waitKey {
            if !key { return }
            waitKey = false
        }
        var info = VTDecodeInfoFlags()
        let st = VTDecompressionSessionDecodeFrame(v, sampleBuffer: sample, flags: [], infoFlagsOut: &info) { [weak self] status, _, image, _, _ in
            guard let self = self else { return }
            self.lock.lock()
            if status == noErr, let img = image {
                self.frames.append((t: DispatchTime.now().uptimeNanoseconds, pb: img)); self.decoded += 1
                if self.frames.count > 90 { self.frames.removeFirst(self.frames.count - 90) }
                self.lock.unlock()
                self.badInARow = 0
            } else {
                self.decodeErrors += 1
                self.lock.unlock()
                self.badInARow += 1
            }
        }
        if st != noErr {
            lock.lock(); decodeErrors += 1; lock.unlock()
            badInARow += 1
            if st == -12903 {                   // kVTInvalidSessionErr (after sleep): a new session at the next key frame
                VTDecompressionSessionInvalidate(v); vt = nil; vtFormat = nil
            }
            waitKey = true
            needKeyframe()
        }
        if badInARow >= 30 && !preferBGRA {     // the decoder takes UYVY but cannot deliver it: BGRA from now on
            logLine("ndi: 30 frames failed in UYVY, decoding to BGRA instead")
            preferBGRA = true; badInARow = 0
            VTDecompressionSessionInvalidate(v); vt = nil; vtFormat = nil; waitKey = true
            needKeyframe()
        }
    }

    // MARK: out (sendQ, 30 per second)
    private func tick() {
        guard let s = sender, let fv = NdiRuntime.shared.fVideo else { return }
        tickN += 1
        // nobody receives: nothing is decoded or sent (the runtime would compress every frame for nobody). A receiver
        // that connects gets a fresh key frame from the phone at once.
        let conns = Int(NdiRuntime.shared.fConnections?(s, 0) ?? 1)
        lock.lock()
        let before = _receivers
        _receivers = conns
        if conns == 0 { frames = []; latest = nil; fresh = false; aCount = 0; aPrimed = false }
        lock.unlock()
        if conns != before {
            logLine("ndi '\(publishedName)': \(conns) receiver\(conns == 1 ? "" : "s") connected")
            if before == 0 && conns > 0 { decodeQ.async { self.waitKey = true }; needKeyframe() }
        }
        if conns == 0 { lastTickNs = 0; return }
        let nowNs = DispatchTime.now().uptimeNanoseconds
        let dt = lastTickNs == 0 ? 0 : Double(nowNs &- lastTickNs) / 1e9
        lastTickNs = nowNs
        pumpAudio(dt: min(dt, 0.2), now: nowNs)
        lock.lock()
        // the picture is held back as long as the sound is (only while sound arrives)
        let soundOn = nowNs &- lastAudioIn < 1_000_000_000
        let delay = soundOn ? UInt64(aTarget) * 1_000_000_000 / 48000 : 0
        while let f = frames.first, f.t &+ delay <= nowNs { latest = f.pb; fresh = true; frames.removeFirst() }
        let pb = latest, isFresh = fresh, live = _live
        fresh = false
        let lw = sizeW, lh = sizeH
        lock.unlock()
        guard live, let buf = pb else {
            if tickN % 6 != 0 { return }        // black, 5 per second, at the last size (portrait phone before the first picture)
            let w = lw > 0 ? lw : 864, h = lh > 0 ? lh : 1920
            if blackW != w || blackH != h {
                black = [UInt8](repeating: 0x10, count: w * h * 2)
                var i = 0
                while i < black.count { black[i] = 0x80; i += 2 }
                blackW = w; blackH = h
            }
            black.withUnsafeMutableBytes { raw in
                var fr = NdiVideoFrame(xres: Int32(w), yres: Int32(h), FourCC: NDI_FOURCC_UYVY, frame_rate_N: NdiOut.fps, frame_rate_D: 1,
                                       picture_aspect_ratio: Float(w) / Float(h), frame_format_type: 1, timecode: Int64.max,
                                       p_data: raw.baseAddress?.assumingMemoryBound(to: UInt8.self), line_stride_in_bytes: Int32(w * 2),
                                       p_metadata: nil, timestamp: 0)
                withUnsafePointer(to: &fr) { fv(s, UnsafeRawPointer($0)) }
            }
            lock.lock(); blacks += 1; lock.unlock()
            return
        }
        CVPixelBufferLockBaseAddress(buf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buf) else { return }
        let w = CVPixelBufferGetWidth(buf), h = CVPixelBufferGetHeight(buf), stride = CVPixelBufferGetBytesPerRow(buf)
        let four = CVPixelBufferGetPixelFormatType(buf) == kCVPixelFormatType_32BGRA ? NDI_FOURCC_BGRX : NDI_FOURCC_UYVY
        var fr = NdiVideoFrame(xres: Int32(w), yres: Int32(h), FourCC: four, frame_rate_N: NdiOut.fps, frame_rate_D: 1,
                               picture_aspect_ratio: Float(w) / Float(h), frame_format_type: 1, timecode: Int64.max,
                               p_data: base.assumingMemoryBound(to: UInt8.self), line_stride_in_bytes: Int32(stride),
                               p_metadata: nil, timestamp: 0)
        withUnsafePointer(to: &fr) { fv(s, UnsafeRawPointer($0)) }
        lock.lock(); sizeW = w; sizeH = h; if isFresh { sentNew += 1 } else { repeats += 1 }; lock.unlock()
    }

    // MARK: sound in (the Session's audio thread): 16-bit 48 kHz stereo interleaved, before the Mac's mute and volume
    func audio(_ bytes: [UInt8]) {
        let n = bytes.count / 4
        if n == 0 { return }
        lock.lock(); defer { lock.unlock() }
        guard _on, _receivers > 0 else { return }
        lastAudioIn = DispatchTime.now().uptimeNanoseconds
        if aCount + n > aCap { let d = aCount + n - aCap; aHead = (aHead + d) % aCap; aCount -= d }
        var w = (aHead + aCount) % aCap
        bytes.withUnsafeBytes { raw in
            let s = raw.bindMemory(to: Int16.self)
            for i in 0..<n {
                aL[w] = Float(Int16(littleEndian: s[2 * i])) / 32768
                aR[w] = Float(Int16(littleEndian: s[2 * i + 1])) / 32768
                w += 1; if w == aCap { w = 0 }
            }
        }
        aCount += n
    }

    /// sendQ, every tick: as many samples as the Mac's clock says are due, once `aTarget` are buffered. Too much buffered
    /// (the phone's clock runs a little fast, or a burst after a stall) is trimmed back to the target; too little waits
    /// for the target again.
    private func pumpAudio(dt: Double, now: UInt64) {
        guard let s = sender, let fa = NdiRuntime.shared.fAudio else { return }
        lock.lock()
        if !aPrimed && aCount >= aTarget { aPrimed = true; aDue = 0 }
        guard aPrimed else { lock.unlock(); return }
        if aCount > aTarget + 7200 { let d = aCount - aTarget; aHead = (aHead + d) % aCap; aCount -= d; aTrims += 1 }
        aDue += dt * 48000
        var n = Int(aDue)
        if n > aCount { n = aCount; aPrimed = false; aUnderruns += 1; aDue = 0 } else { aDue -= Double(n) }
        if n <= 0 { lock.unlock(); return }
        var planar = [Float](repeating: 0, count: n * 2)
        var r = aHead
        for i in 0..<n { planar[i] = aL[r]; planar[n + i] = aR[r]; r += 1; if r == aCap { r = 0 } }
        aHead = r; aCount -= n
        lock.unlock()
        var off = 0, sent = 0
        while off < n {                         // frames of at most 20 ms (960 samples)
            let m = min(960, n - off)
            var chunk = [Float](repeating: 0, count: m * 2)
            for i in 0..<m { chunk[i] = planar[off + i]; chunk[m + i] = planar[n + off + i] }
            chunk.withUnsafeMutableBufferPointer { p in
                var fr = NdiAudioFrame(sample_rate: 48000, no_channels: 2, no_samples: Int32(m), timecode: Int64.max,
                                       p_data: p.baseAddress, channel_stride_in_bytes: Int32(m * 4), p_metadata: nil, timestamp: 0)
                withUnsafePointer(to: &fr) { fa(s, UnsafeRawPointer($0)) }
            }
            off += m; sent += 1
        }
        lock.lock(); audioFrames += sent; lock.unlock()
    }

    /// One line for the 5 s log; the counters start again.
    func statsLine() -> String {
        lock.lock(); defer { lock.unlock() }
        guard _on else { return "ndi off" }
        let s = "ndi '\(_published)' receivers \(_receivers) \(sizeW)x\(sizeH) decoded \(decoded) sent \(sentNew) repeated \(repeats) black \(blacks) audio frames \(audioFrames) buffer \(aCount / 48)/\(aTarget / 48) ms underruns \(aUnderruns) trims \(aTrims) errors \(decodeErrors) drops \(drops)"
        aUnderruns = 0; aTrims = 0
        decoded = 0; sentNew = 0; repeats = 0; blacks = 0; audioFrames = 0; decodeErrors = 0; drops = 0
        return s
    }
}
