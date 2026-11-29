import Foundation
import AVFoundation

import CoreAudio

/// One shared engine plays every phone's sound through the Mac's current DEFAULT output. Each tab has its own source node.
/// v37 (Marko, 29.11.2026: "I play my bells and I don't have sound on the computer"): an AVAudioEngine STOPS by itself on a
/// configuration change (output device changed, unplugged, sample rate) and stays silent; v36 and earlier never restarted it
/// (seen: the render stopped at 10:01:30 and the phones' sound kept arriving for two hours, unheard). Now the engine is
/// rebuilt (new engine, every node re-attached) on AVAudioEngineConfigurationChange, when the Mac's default output device
/// changes, and by a watchdog when the render has not run for 1.5 s. The app follows the default output; it never sets it.
final class AudioHub {
    static let shared = AudioHub()
    private(set) var engine = AVAudioEngine()
    let queue = DispatchQueue(label: "audio.hub")
    var started = false
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: false)!
    private var nodes: [AVAudioNode] = []            // queue only
    private var observer: NSObjectProtocol?
    private var watchdog: DispatchSourceTimer?
    private var lastRebuild = Date.distantPast
    private var pendingRebuild = false
    /// set by every render callback (any phone); the watchdog and the on-screen cue read it
    static var lastRenderNs: UInt64 = 0
    private(set) var rebuilds = 0
    private(set) var deviceName = "?"

    init() {
        observe(engine)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, queue) { [weak self] _, _ in
            self?.rebuild("the Mac's default output changed to \(AudioHub.defaultOutputName())")
        }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 2, repeating: .milliseconds(500))
        t.setEventHandler { [weak self] in self?.check() }
        t.resume(); watchdog = t
    }

    /// The sound really goes out: the render ran in the last 1.5 s (or no phone has sound yet).
    var outputAlive: Bool {
        let n = queue.sync { nodes.count }
        if n == 0 || !started { return true }
        return DispatchTime.now().uptimeNanoseconds &- AudioHub.lastRenderNs < 1_500_000_000
    }

    static func defaultOutputName() -> String {
        var id = AudioObjectID(0); var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr else { return "?" }
        var name: Unmanaged<CFString>?
        var nsize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var naddr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(id, &naddr, 0, nil, &nsize, &name) == noErr, let n = name else { return "?" }
        return n.takeRetainedValue() as String
    }

    private func observe(_ e: AVAudioEngine) {
        if let o = observer { NotificationCenter.default.removeObserver(o) }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: nil) { [weak self] _ in
            self?.queue.async { self?.rebuild("engine configuration change") }
        }
    }

    func attach(_ node: AVAudioNode) {
        queue.sync {
            nodes.append(node)
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            if !started || !engine.isRunning {
                do { try engine.start(); started = true; deviceName = AudioHub.defaultOutputName(); AudioHub.lastRenderNs = DispatchTime.now().uptimeNanoseconds; logLine("audio: engine started, output \(deviceName)") }
                catch { logLine("audio engine start failed: \(error)") }
            }
        }
    }
    func detach(_ node: AVAudioNode) {
        queue.sync { nodes.removeAll { $0 === node }; engine.detach(node) }
    }

    /// queue only. At most one rebuild per second; a second cause inside that second is done right after it.
    private func rebuild(_ why: String) {
        if nodes.isEmpty { return }
        let since = Date().timeIntervalSince(lastRebuild)
        if since < 1 {
            if !pendingRebuild { pendingRebuild = true; queue.asyncAfter(deadline: .now() + (1 - since)) { [weak self] in self?.pendingRebuild = false; self?.rebuild(why) } }
            return
        }
        lastRebuild = Date()
        let old = engine
        old.stop()
        for n in nodes { old.detach(n) }
        let e = AVAudioEngine()
        engine = e
        observe(e)
        for n in nodes { e.attach(n); e.connect(n, to: e.mainMixerNode, format: format) }
        rebuilds += 1
        AudioHub.lastRenderNs = DispatchTime.now().uptimeNanoseconds
        do {
            try e.start(); started = true; deviceName = AudioHub.defaultOutputName()
            logLine("audio: engine rebuilt (\(why)), output now \(deviceName), \(nodes.count) phones, rebuild #\(rebuilds)")
        } catch {
            logLine("audio: engine could not start after \(why): \(error) (tried again by the watchdog)")
        }
    }

    /// queue, every 0.5 s: the render must run while phones are attached.
    private func check() {
        if nodes.isEmpty { return }
        let quiet = DispatchTime.now().uptimeNanoseconds &- AudioHub.lastRenderNs
        if !engine.isRunning || quiet > 1_500_000_000 {
            rebuild(engine.isRunning ? "no render for \(quiet / 1_000_000) ms" : "engine not running")
        }
    }

    /// test hook (screencopy://audiostop): stop the engine as macOS does on a device change, without any notification;
    /// the watchdog must bring the sound back within about 2 s.
    func simulateStop() { queue.async { self.engine.stop(); logLine("audio: engine stopped by the test hook") } }

    func statsLine() -> String {
        let alive = DispatchTime.now().uptimeNanoseconds &- AudioHub.lastRenderNs < 1_500_000_000
        return "audio out: \(deviceName) running \(engine.isRunning) rendering \(alive) rebuilds \(rebuilds)"
    }
}

func writeWav16(_ path: String, rate: Int, channels: Int, pcm: [Int16]) {
    var h = Data()
    func u32(_ v: Int) { var x = UInt32(v).littleEndian; h.append(Data(bytes: &x, count: 4)) }
    func u16(_ v: Int) { var x = UInt16(v).littleEndian; h.append(Data(bytes: &x, count: 2)) }
    let bytes = pcm.count * 2
    h.append("RIFF".data(using: .ascii)!); u32(36 + bytes); h.append("WAVEfmt ".data(using: .ascii)!)
    u32(16); u16(1); u16(channels); u32(rate); u32(rate * channels * 2); u16(channels * 2); u16(16)
    h.append("data".data(using: .ascii)!); u32(bytes)
    h.append(pcm.withUnsafeBytes { Data($0) })
    try? h.write(to: URL(fileURLWithPath: path))
}

/// Opus (scrcpy audio_codec=opus, 48 kHz stereo, 20 ms packets) to 16-bit interleaved PCM by AudioToolbox (v25).
final class OpusDecoder {
    private let inFmt: AVAudioFormat
    private let outFmt: AVAudioFormat
    private let conv: AVAudioConverter
    init?() {
        var asbd = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
            mFramesPerPacket: 960, mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        guard let i = AVAudioFormat(streamDescription: &asbd),
              let o = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000, channels: 2, interleaved: true),
              let c = AVAudioConverter(from: i, to: o) else { return nil }
        inFmt = i; outFmt = o; conv = c
    }
    /// nil = this packet failed; [] = nothing out yet.
    func decode(_ p: [UInt8]) -> [UInt8]? {
        if p.isEmpty { return [] }
        let cb = AVAudioCompressedBuffer(format: inFmt, packetCapacity: 1, maximumPacketSize: max(p.count, 1500))
        p.withUnsafeBytes { _ = memcpy(cb.data, $0.baseAddress!, p.count) }
        cb.byteLength = UInt32(p.count)
        cb.packetCount = 1
        cb.packetDescriptions?[0] = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(p.count))
        guard let out = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: 5760) else { return nil }
        var given = false
        var err: NSError?
        let st = conv.convert(to: out, error: &err) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return cb
        }
        if st == .error { return nil }
        let n = Int(out.frameLength) * 4
        guard n > 0, let ch = out.int16ChannelData else { return [] }
        return Array(UnsafeRawBufferPointer(start: UnsafeRawPointer(ch[0]), count: n))
    }
}

/// One phone's sound: a jitter buffer in front of the player (v24). Packets are queued; the player (a source node) starts when
/// `target` ms are queued, on an underrun it plays silence (no click) and primes again, and the target grows by 50 ms per
/// underrun up to 400 ms (back down by 25 ms after 30 s without one, never below 150 ms). More than target + 300 ms queued
/// (a burst after a stall) is trimmed to target + 100 ms so the sound stays live; never more than 2 s are held.
final class AudioOut {
    let recorder = Recorder()
    /// v33: the phone's sound to its NDI source, as received (before the Mac's mute, monitor and volume)
    var ndiTap: (([UInt8]) -> Void)?
    /// v36: the level that really goes to the Mac's speakers (after VOL, mute and MONITOR), measured in render()
    private(set) var playedDb: Double = -120
    private var toneUntil = Date.distantPast, toneAmp: Double = 0, tonePhase: Double = 0
    /// v36 test hook: for `seconds` the phone's packets of this tab are replaced, sample for sample and with their own
    /// timing, by a 1 kHz sine at `dbfs` peak, so meters, Mac player, recorder and NDI can be measured with a known signal.
    func testTone(dbfs: Double, seconds: Double) {
        lock.lock(); toneAmp = pow(10, dbfs / 20); toneUntil = Date().addingTimeInterval(max(1, min(120, seconds))); lock.unlock()
        logLine("audio: test tone 1 kHz \(dbfs) dBFS peak for \(Int(seconds)) s (replaces this phone's sound)")
    }
    private let lock = NSLock()
    private let cap = 96000
    private var ringL = [Float](repeating: 0, count: 96000), ringR = [Float](repeating: 0, count: 96000)
    private var head = 0, count = 0
    private var primed = false
    private var fadeIn = 0
    private(set) var targetFrames = 7200            // 150 ms
    private var maxTargetFrames = 19200              // 400 ms; 800 ms on a Tailscale route (v25)
    private var fixedTarget = 0                      // test hook: screencopy://jitter/<ms>, 0 = adaptive
    private var lastUnderrun = Date.distantPast, lastDecay = Date()
    private var lastArrival = Date.distantPast
    // measurements
    private var maxGapMs = 0.0, underruns = 0, totalUnderruns = 0, trims = 0
    private var depthSum = 0.0, depthN = 0, depthMin = Int.max
    // capture hook
    private var recIn: [Int16] = [], recOut: [Int16] = [], recUntil = Date.distantPast, recFrames = 0

    var enabled = true { didSet { if !enabled && oldValue { silence() } } }
    var muted = false
    /// v29: the speaker button in the window mutes every phone at once (playback only; phone volume untouched).
    static var globalMute = false
    private(set) var levelDbL: Double = -120, levelDbR: Double = -120
    private(set) var lastPacketAt = Date.distantPast
    var volume: Float = 1.0
    private(set) var levelDb: Double = -120
    private(set) var packets = 0
    private var attached = false
    private lazy var src = AVAudioSourceNode(format: AudioHub.shared.format) { [weak self] _, _, frames, abl in
        self?.render(Int(frames), abl); return noErr
    }

    func apply() {}       // gain is applied in render()

    /// Tailscale: arrival gaps reach 700 ms, so the buffer may grow to 800 ms (and starts at 300 ms); else 400 ms (from 150).
    func setRoute(slow: Bool) {
        lock.lock(); maxTargetFrames = slow ? 38400 : 19200
        if fixedTarget == 0 { targetFrames = slow ? 14400 : 7200 }
        lock.unlock()
    }

    func setFixedTarget(ms: Int) {
        lock.lock(); fixedTarget = ms; if ms > 0 { targetFrames = ms * 48 } else { targetFrames = 7200 }; lock.unlock()
        logLine("audio: jitter target \(ms > 0 ? "fixed \(ms) ms" : "adaptive from 150 ms")")
    }

    func startRecording(seconds: Int) {
        lock.lock(); recIn = []; recOut = []; recIn.reserveCapacity(seconds * 96000 + 96000); recOut.reserveCapacity(seconds * 96000 + 96000)
        recUntil = Date().addingTimeInterval(Double(seconds)); lock.unlock()
        logLine("audio: recording \(seconds) s of the phone audio (as received and as played)")
        DispatchQueue.global().asyncAfter(deadline: .now() + Double(seconds) + 0.3) { [weak self] in self?.finishRecording() }
    }
    private func finishRecording() {
        lock.lock(); let a = recIn, b = recOut; recUntil = .distantPast; recIn = []; recOut = []; lock.unlock()
        let d = NSHomeDirectory() + "/Library/Logs/"
        writeWav16(d + "ScreenCopyPhoneAudio.wav", rate: 48000, channels: 2, pcm: a)
        writeWav16(d + "ScreenCopyPhoneAudioPlayed.wav", rate: 48000, channels: 2, pcm: b)
        logLine("audio: wrote ScreenCopyPhoneAudio.wav (received, \(a.count / 96000) s) and ScreenCopyPhoneAudioPlayed.wav (played, \(b.count / 96000) s)")
    }

    func feed(_ phoneBytes: [UInt8]) {
        let frames = phoneBytes.count / 4
        if frames == 0 { return }
        var bytes = phoneBytes
        lock.lock(); let toneOn = Date() < toneUntil, amp = toneAmp; lock.unlock()
        if toneOn {
            bytes.withUnsafeMutableBytes { raw in
                let s = raw.bindMemory(to: Int16.self)
                for i in 0..<frames {
                    let v = Int16(max(-32767, min(32767, sin(tonePhase) * amp * 32767))).littleEndian
                    s[2 * i] = v; s[2 * i + 1] = v
                    tonePhase += 2 * Double.pi * 1000 / 48000
                    if tonePhase > 2 * Double.pi { tonePhase -= 2 * Double.pi }
                }
            }
        }
        recorder.write(bytes)
        ndiTap?(bytes)
        if !attached { AudioHub.shared.attach(src); attached = true }
        var l = [Float](repeating: 0, count: frames), r = [Float](repeating: 0, count: frames)
        var sum: Double = 0, sumL: Double = 0, sumR: Double = 0
        bytes.withUnsafeBytes { raw in
            let s = raw.bindMemory(to: Int16.self)
            for i in 0..<frames {
                let a = Float(Int16(littleEndian: s[2 * i])) / 32768
                let b = Float(Int16(littleEndian: s[2 * i + 1])) / 32768
                l[i] = a; r[i] = b
                sum += Double(a * a + b * b); sumL += Double(a * a); sumR += Double(b * b)
            }
        }
        let rms = (sum / Double(frames * 2)).squareRoot()
        let db = rms > 0.000001 ? 20 * log10(rms) : -120
        levelDb = max(db, levelDb - 3)           // quick rise, slow fall
        func chDb(_ x: Double) -> Double { let r = (x / Double(frames)).squareRoot(); return r > 0.000001 ? 20 * log10(r) : -120 }
        levelDbL = max(chDb(sumL), levelDbL - 3); levelDbR = max(chDb(sumR), levelDbR - 3)
        packets += 1
        let now = Date()
        lastPacketAt = now
        lock.lock(); defer { lock.unlock() }
        if lastArrival != .distantPast { maxGapMs = max(maxGapMs, now.timeIntervalSince(lastArrival) * 1000) }
        lastArrival = now
        if now < recUntil { bytes.withUnsafeBytes { raw in let s = raw.bindMemory(to: Int16.self); recIn.append(contentsOf: s.prefix(frames * 2)) } }
        if !enabled { return }
        // never more than cap; a burst after a stall is trimmed so the sound stays live
        // v25: was target + 300 ms (the Pixel on Wi-Fi sat at 395 ms with a 150 ms target, never trimmed); now + 150 -> + 50 ms
        let live = targetFrames + 7200
        if count + frames > live && primed {
            let keep = targetFrames + 2400
            let drop = max(0, count + frames - keep)
            let d = min(drop, count); head = (head + d) % cap; count -= d; trims += 1
        }
        if count + frames > cap { let d = count + frames - cap; head = (head + d) % cap; count -= d }
        var w = (head + count) % cap
        for i in 0..<frames { ringL[w] = l[i]; ringR[w] = r[i]; w += 1; if w == cap { w = 0 } }
        count += frames
        if !primed && count >= targetFrames { primed = true; fadeIn = 192 }
        if fixedTarget == 0, primed, now.timeIntervalSince(lastUnderrun) > 30, now.timeIntervalSince(lastDecay) > 30, targetFrames > 7200 {
            targetFrames -= 1200; lastDecay = now
        }
    }

    private func render(_ frames: Int, _ abl: UnsafeMutablePointer<AudioBufferList>) {
        AudioHub.lastRenderNs = DispatchTime.now().uptimeNanoseconds
        let bufs = UnsafeMutableAudioBufferListPointer(abl)
        guard bufs.count >= 2, let pl = bufs[0].mData?.assumingMemoryBound(to: Float.self), let pr = bufs[1].mData?.assumingMemoryBound(to: Float.self) else { return }
        let gain: Float = (muted || AudioOut.globalMute) ? 0 : volume
        lock.lock()
        var n = 0
        if primed {
            n = min(frames, count)
            var rd = head
            for i in 0..<n {
                var g = gain
                if fadeIn > 0 { g *= 1 - Float(fadeIn) / 192; fadeIn -= 1 }
                pl[i] = ringL[rd] * g; pr[i] = ringR[rd] * g
                rd += 1; if rd == cap { rd = 0 }
            }
            head = rd; count -= n
            if n < frames {
                primed = false; underruns += 1; totalUnderruns += 1; lastUnderrun = Date()
                if fixedTarget == 0 { targetFrames = min(maxTargetFrames, targetFrames + 2400) }
            }
            depthSum += Double(count + n) / 48; depthN += 1; depthMin = min(depthMin, count + n)
        }
        if n < frames { for i in n..<frames { pl[i] = 0; pr[i] = 0 } }
        var sq: Float = 0
        for i in 0..<frames { sq += pl[i] * pl[i] + pr[i] * pr[i] }
        let rmsOut = frames > 0 ? Double(sq / Float(frames * 2)).squareRoot() : 0
        playedDb = max(rmsOut > 0.000001 ? 20 * log10(rmsOut) : -120, playedDb - 3)
        if Date() < recUntil { for i in 0..<frames { recOut.append(Int16(max(-1, min(1, pl[i])) * 32767)); recOut.append(Int16(max(-1, min(1, pr[i])) * 32767)) } }
        lock.unlock()
    }

    /// One line for the 5 s log, then the interval counters start again.
    func statsLine() -> String {
        lock.lock(); defer { lock.unlock() }
        let avg = depthN > 0 ? Int(depthSum / Double(depthN)) : 0
        let mn = depthMin == Int.max ? 0 : depthMin / 48
        let s = "jitter: underruns \(underruns) (total \(totalUnderruns)) max gap \(Int(maxGapMs)) ms depth avg \(avg) min \(mn) ms target \(targetFrames / 48) ms trims \(trims)"
        maxGapMs = 0; underruns = 0; trims = 0; depthSum = 0; depthN = 0; depthMin = Int.max
        return s
    }

    func silence() {
        lock.lock(); primed = false; count = 0; head = 0; lock.unlock()
    }
    func close() {
        recorder.stop()
        if attached { AudioHub.shared.detach(src); attached = false }
    }
}
