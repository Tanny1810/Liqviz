// The separated stems: drums, bass, other and vocals from the stem separator (liqviz-stems), turned into the
// four strands the glass draws. Also notices whether the audio helper is alive (for Permissions).

import Foundation
import Network

/// A row of points pulled by their neighbours (tension), gently back to rest, and damped; the ends are pinned.
/// A kick pushes a Gaussian patch, which then spreads sideways as a wobble and fades.
struct ElasticString {
    var y: [Float], v: [Float]
    init(count: Int) { y = [Float](repeating: 0, count: count); v = y }
    mutating func kick(at centre: Float, width: Float, amount: Float) {
        let n = y.count, c = centre * Float(n - 1)
        for i in max(1, Int(c - 3 * width))...min(n - 2, Int(c + 3 * width)) {
            let d = (Float(i) - c) / width
            v[i] += amount * exp(-d * d)
        }
    }
    mutating func step(tension: Float, damping: Float) {
        let n = y.count, dt: Float = 0.008
        for _ in 0..<2 {
            for i in 1..<(n - 1) { v[i] += (tension * (y[i - 1] - 2 * y[i] + y[i + 1]) - 30 * y[i] - damping * v[i]) * dt }
            for i in 1..<(n - 1) { y[i] = max(-14, min(24, y[i] + v[i] * dt)) }
        }
    }
    func at(_ u: Float) -> Float {
        let x = u * Float(y.count - 1), k = min(Int(x), y.count - 2), f = x - Float(k)
        return y[k] * (1 - f) + y[k + 1] * f
    }
}

/// Live stems from the separator (UDP 47802), in strand order: drums, bass, other (melody slot), vocals (voice slot).
/// Meters move like HyperHDR's: up instantly, down slowly at first and then faster and faster, so each syllable or
/// hit reads as its own jump. Each hit kicks that stem's string where it sits between the speakers (left channel
/// at the left end). `wave` holds the stems' aligned waveforms.
final class StemFeed {
    static let shared = StemFeed()
    private static let lane = [0, 1, 3, 2]          // packet order drums, bass, vocals, other -> strand slot
    private(set) var level = [Float](repeating: 0, count: 4)
    private(set) var meter = [Float](repeating: 0, count: 4)
    /// Share of the mix 0…1 (from the separator) and the strength drawn: hit weight × novelty + hold weight ×
    /// share^curve, per stem (Tuning). Steady sound fades to its hold part; hits, syllables and new chords jump.
    private var share = [Float](repeating: 0, count: 4)
    private(set) var sal = [Float](repeating: 0, count: 4)
    private var fall = [Float](repeating: 0.01, count: 4)
    /// How fast each meter's fall speeds up per frame: drums and vocals snap, bass and other linger.
    private let fallGrowth: [Float] = [1.5, 1.2, 1.2, 1.4]
    private var hits = [Float](repeating: 0, count: 4)
    /// -1 left … +1 right: on a hit, where the new sound appeared; `panSmooth` follows the stem's overall position.
    private var hitPan = [Float](repeating: 0, count: 4)
    private(set) var panSmooth = [Float](repeating: 0, count: 4)
    private var pan = [Float](repeating: 0, count: 4)
    private(set) var hitFlash = [Float](repeating: 0, count: 4)
    private(set) var wave = [[Float]](repeating: [Float](repeating: 0, count: 128), count: 4)
    private var shown = [[Float]](repeating: [Float](repeating: 0, count: 128), count: 4)
    private var strings = (0..<4).map { _ in ElasticString(count: 48) }
    /// Stem waves, drums: sharp spikes that snap back (position 0…1, birth, height in pt).
    private var spikes: [(u: Float, born: Date, amp: Float)] = []
    /// Stem waves spotlight: the stem that just changed most is at full strength, the others ease to 40%.
    private var meterSlow = [Float](repeating: 0, count: 4)
    private var focus = -1, focusSince = Date.distantPast
    private(set) var weight = [Float](repeating: 1, count: 4)
    private var lastPacket = Date.distantPast, lastStep = Date.distantPast
    private var listener: NWListener?
    var live: Bool { Date().timeIntervalSince(lastPacket) < 0.5 }

    func start() {
        guard let l = try? NWListener(using: .udp, on: 47802) else { retry(); return }
        l.newConnectionHandler = { [weak self] c in c.start(queue: .main); self?.receive(c) }
        l.stateUpdateHandler = { [weak self] state in if case .failed = state { l.cancel(); self?.retry() } }
        l.start(queue: .main)
        listener = l
    }

    private func retry() {
        listener = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.start() }
    }

    private func receive(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, error in
            if let data { self?.ingest(data) }
            if error == nil { self?.receive(c) }
        }
    }

    private func ingest(_ d: Data) {
        let f: [Float] = d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        guard f.count == 529, f[0] == 2 else { return }
        for i in 0..<4 {
            let k = Self.lane[i]
            level[k] = f[1 + i]
            if f[5 + i] > hits[k] { hits[k] = f[5 + i]; hitPan[k] = f[9 + i] }
            pan[k] = f[9 + i]
            wave[k] = Array(f[(13 + 128 * i)..<(13 + 128 * (i + 1))])
            share[k] = f[525 + i]
        }
        lastPacket = Date()
    }

    /// Advances meters and strings once per drawn frame.
    func step(_ now: Date) {
        guard now.timeIntervalSince(lastStep) > 1.0 / 120 else { return }
        lastStep = now
        if !live { level = [0, 0, 0, 0]; share = [0, 0, 0, 0] }
        let tn = Tuning.shared
        // How wide each stem's kick is: drums narrow, bass broad, other narrow-ish, vocals medium.
        let width: [Float] = [2, 6, 2.5, 3]
        for k in 0..<4 {
            panSmooth[k] += (pan[k] - panSmooth[k]) * 0.08
            if level[k] >= meter[k] - fall[k] {
                meter[k] = level[k]; fall[k] = max(level[k] / 10, 0.012)
            } else {
                meter[k] = max(0, meter[k] - fall[k]); fall[k] = min(fall[k] * fallGrowth[k], 1)
            }
            if hits[k] > 0 {
                let amount = 18 * min(hits[k] - 0.5, 2.5) * (0.4 + meter[k]) * Float(tn.gains[k] * tn.hitW[k])
                // Land where the sound is in the stereo field, with a little scatter so repeats don't stack.
                let at = min(0.85, max(0.15, 0.5 + 0.38 * hitPan[k] + Float.random(in: -0.06...0.06)))
                strings[k].kick(at: at, width: width[k], amount: amount)
                if k == 0 { spikes.append((at, now, Float(tn.maxOut[0] * tn.hitW[0]) * (0.45 + 0.55 * min(1, (hits[k] - 0.5) / 2)))) }
                hitFlash[k] = 1
                hits[k] = 0
            }
            hitFlash[k] *= 0.85
            strings[k].step(tension: Float(tn.spread[k]), damping: Float(tn.damping[k]))
            for j in 0..<128 { shown[k][j] += (wave[k][j] - shown[k][j]) * 0.5 }
            meterSlow[k] += (meter[k] - meterSlow[k]) * 0.05
        }
        spikes.removeAll { now.timeIntervalSince($0.born) > 0.5 }
        // Spotlight: novelty = a fresh hit or the meter jumping above its recent average. A new stem takes the
        // light when it is clearly the most novel and the current one has held it for at least 150 ms.
        let novelty = (0..<4).map { max(hitFlash[$0], (meter[$0] - meterSlow[$0]) * 3) }
        for k in 0..<4 {
            let target = min(1, Float(tn.hitW[k]) * min(1, novelty[k]) + Float(tn.holdW[k]) * pow(share[k], Float(tn.curve[k])))
            sal[k] += (target - sal[k]) * (target > sal[k] ? 0.5 : 0.06)    // rise fast, fall slowly
        }
        if let best = novelty.indices.max(by: { novelty[$0] < novelty[$1] }), novelty[best] > 0.25, best != focus,
           focus < 0 || now.timeIntervalSince(focusSince) > 0.15 || novelty[best] > novelty[focus] * 1.5 {
            focus = best; focusSince = now
        }
        if meter.max() ?? 0 < 0.05 { focus = -1 }
        for k in 0..<4 { weight[k] += ((focus < 0 || k == focus ? 1 : 0.4) - weight[k]) * 0.25 }
    }

    /// Moving average over ±r points (stem waves: bass and vocals drawn as their smooth outline).
    private func smooth(_ x: [Float], _ r: Int) -> [Float] {
        (0..<x.count).map { i in
            let lo = max(0, i - r), hi = min(x.count - 1, i + r)
            return x[lo...hi].reduce(0, +) / Float(hi - lo + 1)
        }
    }

    /// The four strands for stem strands (waves false) or stem waves (waves true), as the shader reads them:
    /// 4 × 128 heights in pt (+ = down, out of the glass), 4 brightnesses, 4 RGBA colours, line width, glow,
    /// then 4 per-strand width factors and 4 per-strand glow factors.
    func strands(at now: Date, waves: Bool, handoffProgress: Double? = nil, handoffPosition: Double? = nil, frost: Double = 0) -> [Float] {
        step(now)
        let n = 128
        let t = Float(now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000))
        let tn = Tuning.shared
        let maxOuts = tn.maxOut.map { Float($0) }, maxIns = tn.maxIn.map { Float(max(0.1, $0)) }
        func shape(_ h: Float, _ k: Int) -> Float {
            let c = maxOuts[k] * tanh(h / maxOuts[k]); return c < 0 ? maxIns[k] * tanh(c / maxIns[k]) : c
        }
        var out = [Float](repeating: 1, count: 4 * n + 30)   // per-strand width and glow × default 1
        for (i, c) in tn.shownColors.enumerated() { for j in 0..<4 { out[4 * n + 4 + i * 4 + j] = Float(c[j]) } }
        // The shader draws each strand with a Gaussian profile. Widen it without raising peak brightness.
        out[4 * n + 20] = 1 + 1.5 * Float(frost)
        out[4 * n + 21] = 1 / (1 + 0.75 * Float(frost))
        let pulse = handoffProgress.map { Float(sin(.pi * $0)) } ?? 0
        let centre = Float(0.12 + 0.76 * (handoffPosition ?? 0))
        let accent = pulse * 0.55
        let gains = tn.gains.map(Float.init)
        let activeSpikes = waves ? spikes.map { ($0.u, $0.amp * exp(-Float(now.timeIntervalSince($0.born)) * 12)) } : []
        for k in 0..<4 {
            out[4 * n + k] = (0.08 + accent + 0.92 * min(1, meter[k] * 1.3 + 0.4 * hitFlash[k]) * (waves ? weight[k] : 1)) * Float(tn.glow[k])
        }
        // Stem waves character per strand (drums, bass, other, vocals): drums thin and bright, bass thick and soft,
        // other a thin faint shimmer, vocals medium with glow.
        let widthX: [Float] = waves ? [0.7, 2.0, 0.55, 1.2] : [1, 1, 1, 1], glowX: [Float] = waves ? [1.4, 0.6, 0.4, 1.2] : [1, 1, 1, 1]
        for k in 0..<4 {
            out[4 * n + 22 + k] = widthX[k] * Float(max(0.3, tn.lineWidth[k]))
            out[4 * n + 26 + k] = glowX[k] * Float(tn.glow[k])
        }
        let bassLine = waves ? smooth(shown[1], 6) : [], voiceLine = waves ? smooth(shown[3], 3) : []
        let melodyAt = 0.5 + 0.38 * panSmooth[2] + 0.08 * sin(t * 0.4)
        for j in 0..<n {
            let u = Float(j) / Float(n - 1)
            func ss(_ a: Float, _ b: Float, _ x: Float) -> Float { let q = min(1, max(0, (x - a) / (b - a))); return q * q * (3 - 2 * q) }
            let env = ss(0.04, 0.2, u) * ss(0.04, 0.2, 1 - u)
            let distance = (u - centre) / 0.09
            let travel = pulse > 0 ? pulse * 9 * exp(-distance * distance) : 0
            for k in 0..<4 {
                let g = gains[k], drift = 0.6 * sin(u * 9 + t * 0.9 + Float(k) * 1.7), maxOut = maxOuts[k]
                var h: Float
                if waves {
                    // Each stem's own waveform with its own character; louder stems taller, taller toward the
                    // side of the speakers the stem sits on, and smaller when another stem has the spotlight.
                    let side = 0.45 + 0.55 * exp(-pow((u - (0.5 + 0.38 * panSmooth[k])) / 0.35, 2))
                    let loud = 0.1 + 0.9 * sal[k]
                    switch k {
                    case 0:   // drums: spikes that snap back, over a faint texture of the drum wave
                        h = activeSpikes.reduce(0) { acc, spike in
                            let d = (u - spike.0) / 0.025
                            return acc + spike.1 * exp(-d * d)
                        } + 0.12 * shown[0][j] * maxOut * sal[0]
                    case 1: h = bassLine[j] * maxOut * 1.1 * loud * side                  // bass: slow swell
                    case 2: h = shown[2][j] * maxOut * 0.45 * loud * side                 // other: fine shimmer
                    default: h = voiceLine[j] * maxOut * 0.85 * loud * side               // vocals: rounded wave
                    }
                    h *= g * (0.6 + 0.4 * weight[k])
                } else {
                    h = strings[k].at(u) * 2.5
                    switch k {
                    case 1: h += 10 * g * sal[k] * sin(u * 2 * .pi - t * 1.8)                       // bass: slow swell
                    case 2: h += 8 * g * sal[k] * exp(-pow((u - melodyAt) / 0.22, 2)) * sin(u * 2 * .pi * 3 - t * 5)
                    case 3: h += 6 * g * sal[k] * sin(u * 2 * .pi * 2 + t * 3.3)                     // vocals: pulse
                        * (0.5 + 0.5 * exp(-pow((u - (0.5 + 0.38 * panSmooth[k])) / 0.3, 2)))
                    default: break
                    }
                }
                out[k * n + j] = shape((h + drift + travel) * env, k)
            }
        }
        return out
    }

    /// Blend the colours the shader is drawing. The brighter strands have more influence on the glass.
    static func glassTint(_ strands: [Float]) -> SIMD4<Float> {
        guard strands.count > 30 else { return .zero }
        let levels = strands.count - 30
        var tint = SIMD3<Float>.zero
        var total: Float = 0
        for lane in 0..<4 {
            let color = levels + 4 + 4 * lane
            let brightness = min(1, max(0, strands[levels + lane] * strands[color + 3]))
            let weight = brightness * brightness
            tint += SIMD3(strands[color], strands[color + 1], strands[color + 2]) * weight
            total += weight
        }
        guard total > 0 else { return .zero }
        return SIMD4(tint / total, 0.24 * min(1, sqrt(total)))
    }

    /// The glass's bottom outline: the outermost strand at each point (a smooth max, so the outline glides from
    /// one strand to the next where they cross).
    static func outline(_ st: [Float]) -> [Float] {
        let n = (st.count - 30) / 4, k: Float = 1.0
        // Soft maximum (never below the true maximum), then a light smoothing that can only raise points,
        // so the glass is always at or beyond the outermost strand.
        let raw: [Float] = (0..<n).map { i in
            let a = st[i], b = st[n + i], c = st[2 * n + i], d = st[3 * n + i]
            let m = max(a, b, c, d)
            return m + log(exp((a - m) / k) + exp((b - m) / k) + exp((c - m) / k) + exp((d - m) / k)) * k * 0.25
        }
        return (0..<n).map { i in
            let a = raw[max(0, i - 1)], b = raw[i], c = raw[min(n - 1, i + 1)]
            return max(b, (a + 2 * b + c) / 4)
        }
    }

    /// For the glass shader: (unused, melody position 0…1, melody amount, time).
    func audio4(_ t: Float) -> SIMD4<Float> { SIMD4(0, 0.5 + 0.38 * panSmooth[2] + 0.08 * sin(t * 0.4), meter[2], t) }
}

/// The audio helper sends a small packet twice a second once its tap runs (UDP 47800). Permissions uses it to
/// tick System Audio Recording.
final class AudioHeartbeat {
    static let shared = AudioHeartbeat()
    private var lastPacket = Date.distantPast
    private var listener: NWListener?
    var live: Bool { Date().timeIntervalSince(lastPacket) < 2 }

    func start() {
        guard let l = try? NWListener(using: .udp, on: 47800) else { retry(); return }
        l.newConnectionHandler = { [weak self] c in c.start(queue: .main); self?.receive(c) }
        l.stateUpdateHandler = { [weak self] state in if case .failed = state { l.cancel(); self?.retry() } }
        l.start(queue: .main)
        listener = l
    }

    private func retry() {
        listener = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.start() }
    }

    private func receive(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, error in
            if data != nil { self?.lastPacket = Date() }
            if error == nil { self?.receive(c) }
        }
    }
}
