// liqviz-audio: taps supported music apps and browsers (whichever is playing) and streams it, resampled to 44.1 kHz
// stereo, to the stem separator (liqviz-stems) on 127.0.0.1:47801 over UDP. During silence it sends nothing.
// Twice a second it also sends a one-float "alive" packet to Liqviz on 47800, so Permissions can show that the
// audio permission works.
//
// Usage (Liqviz starts it): liqviz-audio <allowed app bundle IDs, comma-separated> <log path>

import AVFoundation
import CoreAudio
import Foundation
import Network

let args = CommandLine.arguments
/// Bundle IDs include their helper processes; shared WebKit processes must also belong to an allowed app.
let targets = args.count > 1 ? args[1].lowercased().split(separator: ",").map(String.init) : AudioSources.bundleIDs
let logPath = args.count > 2 ? args[2] : NSTemporaryDirectory() + "liqviz-audio.log"
FileManager.default.createFile(atPath: logPath, contents: nil)
let logHandle = FileHandle(forWritingAtPath: logPath)!
func log(_ s: String) { logHandle.write((String(format: "%.3f ", Date().timeIntervalSince1970) + s + "\n").data(using: .utf8)!) }

// Started by Liqviz: exit once Liqviz is gone (the parent changes when it quits or crashes). On its own thread and
// set up first, because the tap below can block (for example while macOS shows its permission prompt).
let parentAtStart = getppid()
Thread.detachNewThread {
    while true {
        Thread.sleep(forTimeInterval: 1)
        if getppid() != parentAtStart { log("parent gone, exiting"); exit(0) }
    }
}

// MARK: - Core Audio helpers
func getProperty<T>(_ o: AudioObjectID, _ sel: AudioObjectPropertySelector, _ initial: T) -> T? {
    var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var v = initial; var size = UInt32(MemoryLayout<T>.size)
    let ok = withUnsafeMutableBytes(of: &v) { AudioObjectGetPropertyData(o, &a, 0, nil, &size, $0.baseAddress!) }
    return ok == noErr ? v : nil
}
func getString(_ o: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
    var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var v: Unmanaged<CFString>?; var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    return AudioObjectGetPropertyData(o, &a, 0, nil, &size, &v) == noErr ? v?.takeRetainedValue() as String? : nil
}
func processObjects() -> [AudioObjectID] {
    var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids) == noErr else { return [] }
    return ids
}

// Resolve WebKit ownership once per audio process/PID, not once per poll. Discard entries when the process goes away.
var webKitOwners: [AudioObjectID: (pid: Int32, bundle: String?)] = [:]
func owner(of object: AudioObjectID) -> String? {
    guard let pid = getProperty(object, kAudioProcessPropertyPID, Int32(0)), pid > 0 else { return nil }
    if let cached = webKitOwners[object], cached.pid == pid { return cached.bundle }
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    p.arguments = ["print", "pid/\(pid)"]
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let bundle = p.terminationStatus == 0 ? AudioSources.coalitionBundleID(String(decoding: data, as: UTF8.self)) : nil
    webKitOwners[object] = (pid, bundle)
    return bundle
}

/// Allowed apps' process objects, and which of them are outputting sound right now.
func allowed() -> [(id: AudioObjectID, bundle: String, running: Bool)] {
    let objects = processObjects()
    let current = Set(objects)
    webKitOwners = webKitOwners.filter { current.contains($0.key) }
    return objects.compactMap { o in
        let b = (getString(o, kAudioProcessPropertyBundleID) ?? "").lowercased()
        let source = AudioSources.isWebKit(b) ? owner(of: o) : b
        guard let source, AudioSources.matches(source, targets: targets) else { return nil }
        let running: UInt32 = getProperty(o, kAudioProcessPropertyIsRunningOutput, UInt32(0)) ?? 0
        return (o, b, running != 0)
    }
}

// MARK: - Tap: rebuilt whenever the set of playing allowed apps changes
var tapID = AudioObjectID(kAudioObjectUnknown)
var aggID = AudioObjectID(kAudioObjectUnknown)
var procID: AudioDeviceIOProcID?
var tapped: [AudioObjectID] = []

/// Tears down the current tap, if any.
func detach() {
    if let p = procID { AudioDeviceStop(aggID, p); AudioDeviceDestroyIOProcID(aggID, p) }
    if aggID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggID) }
    if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
    procID = nil; aggID = AudioObjectID(kAudioObjectUnknown); tapID = AudioObjectID(kAudioObjectUnknown); tapped = []
}

/// Taps `processes` and returns the tap's format, or nil on failure.
func makeTap(_ processes: [AudioObjectID]) -> AVAudioFormat? {
    let desc = CATapDescription(stereoMixdownOfProcesses: processes)
    desc.uuid = UUID(); desc.muteBehavior = .unmuted; desc.isPrivate = true; desc.name = "Liqviz tap"
    guard AudioHardwareCreateProcessTap(desc, &tapID) == noErr,
          var asbd: AudioStreamBasicDescription = getProperty(tapID, kAudioTapPropertyFormat, AudioStreamBasicDescription()) else {
        log("tap failed"); return nil
    }
    let out: AudioObjectID = getProperty(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultSystemOutputDevice, AudioObjectID(0)) ?? 0
    let outUID = getString(out, kAudioDevicePropertyDeviceUID) ?? ""
    let agg: [String: Any] = [
        kAudioAggregateDeviceNameKey: "Liqviz", kAudioAggregateDeviceUIDKey: UUID().uuidString,
        kAudioAggregateDeviceMainSubDeviceKey: outUID, kAudioAggregateDeviceIsPrivateKey: true,
        kAudioAggregateDeviceIsStackedKey: false, kAudioAggregateDeviceTapAutoStartKey: true,
        kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outUID]],
        kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: desc.uuid.uuidString]],
    ]
    guard AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggID) == noErr,
          let format = AVAudioFormat(streamDescription: &asbd) else { log("aggregate failed"); return nil }
    tapped = processes
    return format
}

// The first tap fixes the format the resampler expects. Wait for an allowed app to exist (playing ones first).
var first: AVAudioFormat?
while first == nil {
    let apps = allowed()
    let pick = apps.filter(\.running).isEmpty ? apps : apps.filter(\.running)
    if !pick.isEmpty { first = makeTap(pick.map(\.id)); if first != nil { log("tapping \(pick.map(\.bundle))") } }
    if first == nil { Thread.sleep(forTimeInterval: 1) }
}
let format = first!
let channels = Int(format.channelCount)
log("format \(format.sampleRate) Hz, \(channels) ch, interleaved \(format.isInterleaved)")

// MARK: - Audio out for the stem separator: float32 interleaved stereo at 44.1 kHz; each packet starts with 3.
let work = DispatchQueue(label: "liqviz-audio.work")
let rawConn = NWConnection(host: "127.0.0.1", port: 47801, using: .udp)
rawConn.start(queue: .global())
let sepFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44100, channels: 2, interleaved: true)!
let converter = AVAudioConverter(from: format, to: sepFormat)!

func sendRaw(_ input: AVAudioPCMBuffer) {
    let cap = AVAudioFrameCount(Double(input.frameLength) * 44100 / format.sampleRate) + 64
    guard let out = AVAudioPCMBuffer(pcmFormat: sepFormat, frameCapacity: cap) else { return }
    var given = false
    var err: NSError?
    converter.convert(to: out, error: &err) { _, status in
        if given { status.pointee = .noDataNow; return nil }
        given = true
        status.pointee = .haveData
        return input
    }
    let frames = Int(out.frameLength)
    guard frames > 0, let p = out.floatChannelData?[0] else { return }
    var off = 0
    while off < frames {   // at most 1024 frames (8 KB) per datagram
        let k = min(1024, frames - off)
        var packet = [Float](repeating: 3, count: 1 + 2 * k)
        for i in 0..<(2 * k) { packet[1 + i] = p[2 * off + i] }
        rawConn.send(content: packet.withUnsafeBufferPointer { Data(buffer: $0) }, completion: .idempotent)
        off += k
    }
}

// MARK: - IO
func startIO() -> Bool {
    AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, nil, ioBlock)
    guard let procID, AudioDeviceStart(aggID, procID) == noErr else { log("start failed"); return false }
    return true
}

let ioBlock: AudioDeviceIOBlock = { _, input, _, _, _ in
    guard let pcm = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input, deallocator: nil),
          let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: pcm.frameLength),
          let src = pcm.floatChannelData, let dst = copy.floatChannelData else { return }
    copy.frameLength = pcm.frameLength
    let frames = Int(pcm.frameLength)
    if format.isInterleaved {
        memcpy(dst[0], src[0], frames * channels * MemoryLayout<Float>.size)
    } else {
        for c in 0..<channels { memcpy(dst[c], src[c], frames * MemoryLayout<Float>.size) }
    }
    work.async {
        // Silence (paused): nothing to separate.
        let p = copy.floatChannelData!
        var peak: Float = 0
        if format.isInterleaved {
            for i in 0..<(frames * channels) { peak = max(peak, abs(p[0][i])) }
        } else {
            for c in 0..<channels { for i in 0..<frames { peak = max(peak, abs(p[c][i])) } }
        }
        guard peak > 1e-5 else { return }
        sendRaw(copy)
    }
}
guard startIO() else { exit(1) }

// Once a second: if the set of allowed apps playing right now changed, move the tap to them. While nothing plays,
// keep the current tap. A tap whose format differs from the first one is skipped (the resampler is set up for it).
let follow = DispatchSource.makeTimerSource(queue: .main)
follow.schedule(deadline: .now() + 1, repeating: 1)
follow.setEventHandler {
    let playing = allowed().filter(\.running)
    guard !playing.isEmpty, Set(playing.map(\.id)) != Set(tapped) else { return }
    detach()
    guard let f = makeTap(playing.map(\.id)) else { return }
    guard f.sampleRate == format.sampleRate, f.channelCount == format.channelCount, f.isInterleaved == format.isInterleaved else {
        log("skipping \(playing.map(\.bundle)): format \(f.sampleRate) Hz differs"); detach(); return
    }
    if startIO() { log("tapping \(playing.map(\.bundle))") }
}
follow.resume()

// "Alive" packet for Liqviz, twice a second: one Float32, 1.0.
let alive = NWConnection(host: "127.0.0.1", port: 47800, using: .udp)
alive.start(queue: work)
let heartbeat = DispatchSource.makeTimerSource(queue: work)
heartbeat.schedule(deadline: .now(), repeating: .milliseconds(500))
heartbeat.setEventHandler { alive.send(content: Data([0, 0, 128, 63]), completion: .idempotent) }
heartbeat.resume()
log("streaming to udp://127.0.0.1:47801")
RunLoop.main.run()
