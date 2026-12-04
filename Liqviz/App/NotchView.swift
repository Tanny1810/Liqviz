// The notch window's content: the glass around the notch, the strands, lyrics, hover controls and the melt.

import SwiftUI

/// Root view. The selected idle animation hides the glass until playback or hover returns.
struct NotchView: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var tuning = Tuning.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let geo = NotchGeometry.current()
    var body: some View {
        GlassView(geo: geo, visualizer: player.visualizer)
            .frame(width: windowSize.width, height: windowSize.height, alignment: .top)
            .modifier(Disappear(progress: gone ? 1 : 0, geo: geo, style: tuning.disappearStyle, outward: tuning.meltOutward))
            .animation(disappearAnimation, value: gone)
    }

    private var gone: Bool { player.away && !player.hovering }

    private var disappearAnimation: Animation? {
        if tuning.disappearStyle == .intoNotch {
            return reduceMotion ? nil : .easeInOut(duration: tuning.meltTime)
        }
        return gone ? .easeIn(duration: tuning.meltTime) : .spring(duration: 0.9, bounce: 0.3)
    }
}

/// Clear glass over the live captured backdrop (Backdrop). It wraps the hardware notch (black only over the notch
/// itself) and hangs below it. Its lower edge bends what is behind it; the strands rest on that edge and swing out
/// of it. Inside: two rolling lyric lines, or playback controls while hovered.
struct GlassView: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var tuning = Tuning.shared
    @ObservedObject var backdrop = Backdrop.shared
    let geo: NotchGeometry
    let visualizer: Visualizer

    var body: some View {
        let bodyW = geo.notchWidth + 90, bh = geo.notchHeight, arm: CGFloat = 6
        let W = bodyW + 2 * arm
        let renderWidth = geo.renderWidth
        let hasLyrics = !player.lines.isEmpty
        let H: CGFloat = hasLyrics ? 46 : 34
        let calm = visualizer == .calm
        let frost = tuning.glassFrost
        let blendWaveColors = frost > 0 && tuning.tintGlassWithWaves
        let waveFrost = tuning.frostWaves ? frost : 0
        let image = backdrop.image(for: frost)
        let frostSize = CGSize(width: W - 2, height: bh + H - 1)
        TimelineView(.drawClock) { tl in
            let t = Float(tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000))
            let st = calm ? [] : StemFeed.shared.strands(at: tl.date, waves: visualizer == .waves, frost: waveFrost)
            let audio = calm ? SIMD4<Float>(0, 0.5, 0, t) : StemFeed.shared.audio4(t)
            let rgba = blendWaveColors && player.playing && StemFeed.shared.live ? StemFeed.glassTint(st) : .zero
            let tint = rgba.w > 0 ? Color(red: Double(rgba.x), green: Double(rgba.y), blue: Double(rgba.z), opacity: Double(rgba.w)) : nil
            ZStack(alignment: .top) {
                if image == nil && frost > 0 {
                    FrostedBackdrop(size: frostSize)
                        .frame(width: frostSize.width, height: frostSize.height)
                        .overlay {
                            if let tint {
                                UnevenRoundedRectangle(bottomLeadingRadius: 17, bottomTrailingRadius: 17).fill(tint)
                            }
                        }
                        .offset(x: geo.centerOffset)
                        .opacity(frost)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                Group {
                    if let image {
                        Image(decorative: image, scale: 1).resizable()
                    } else {
                        Color(white: 0.22)
                    }
                }
                .frame(width: renderWidth, height: glassBand)
                .overlay {
                    if image != nil, let tint { tint.opacity(frost) }
                }
                .layerEffect(ShaderLibrary.default.laneRim(
                    // Black exactly over the real notch, 1 pt wider each side so both lit seams land on real
                    // pixels (the cut-out has none).
                    .float4(Float(renderWidth / 2 + geo.centerOffset), Float(geo.notchWidth + 2), Float(bh), 10),
                    .float4(Float(W), Float(H), 18, Float(arm)),
                    .float4(audio.x, audio.y, audio.z, audio.w),
                    .floatArray(calm ? [Float](repeating: 0, count: 96) : StemFeed.outline(st)),
                    .color(player.palette[0]),
                    .floatArray(calm ? [0] : st)), maxSampleOffset: CGSize(width: 32, height: 32))
                .opacity(image == nil ? 0.18 : 1)
                UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                    .fill(.black).frame(width: geo.notchWidth + 2, height: bh)
                    .offset(x: geo.centerOffset).allowsHitTesting(false)
                ClosedBody(geo: geo)
                Group {
                    if player.hovering {
                        MediaControls()
                    } else if hasLyrics {
                        RollingLyrics(voiceLive: !calm, avail: W - 40).frame(width: W - 24, height: H).clipped()
                    } else {
                        Text("\(player.title)  ·  \(player.artist)").font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 16)
                    }
                }
                .shadow(color: .black.opacity(0.85), radius: 6)
                .shadow(color: .black.opacity(0.6), radius: 2)
                .frame(width: W, height: H)
                .offset(y: bh - 2)
            }
            .frame(width: windowSize.width, height: windowSize.height, alignment: .top)
        }
        .onChange(of: frost, initial: true) { _, amount in backdrop.setFrost(amount) }
    }
}

/// The band across the notch: the artwork (or a music-note tile) on the left; a tap opens the playing app.
struct ClosedBody: View {
    @EnvironmentObject var player: Player
    let geo: NotchGeometry
    var body: some View {
        let w = geo.notchWidth + 90
        HStack {
            Group {
                if let art = player.art {
                    Image(nsImage: art).resizable()
                } else if !player.title.isEmpty {
                    // No artwork found: a music-note tile, still the way to open the playing app.
                    ZStack {
                        Color.white.opacity(0.12)
                        Image(systemName: "music.note").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                    }
                }
            }
            .frame(width: geo.notchHeight - 10, height: geo.notchHeight - 10)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
            .onTapGesture { player.openSource() }
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(width: w, height: geo.notchHeight)
    }
}

/// Hover controls: previous, play/pause, next.
struct MediaControls: View {
    @EnvironmentObject var player: Player
    var body: some View {
        HStack(spacing: 26) {
            button("backward.fill", 13) { player.send(5) }
            button(player.playing ? "pause.fill" : "play.fill", 17) { player.send(2) }
            button("forward.fill", 13) { player.send(4) }
        }
    }

    func button(_ symbol: String, _ size: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 32, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Runs the idle transition on the rendered glass, even when the visualizer clock is paused.
struct Disappear: ViewModifier, Animatable {
    var progress: Double
    let geo: NotchGeometry
    let style: DisappearStyle
    let outward: Bool

    var animatableData: Double { get { progress } set { progress = newValue } }

    func body(content: Content) -> some View {
        let fade = min(1, max(0, (progress - 0.3) / 0.7))
        let opacity = 1 - fade * fade * (3 - 2 * fade)
        if style == .intoNotch {
            let pull = min(1, max(0, progress))
            let targetWidth = (geo.notchWidth - 4) / geo.glassWidth
            let anchor = UnitPoint(x: 0.5 + geo.centerOffset / windowSize.width, y: 0)
            content
                .scaleEffect(x: 1 - (1 - targetWidth) * pull, y: 1 - 0.87 * pull, anchor: anchor)
                .offset(y: -geo.notchHeight * 0.18 * pull)
                .blur(radius: pull * 5)
                .overlay(alignment: .top) {
                    UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                        .fill(.black).frame(width: geo.notchWidth + 2, height: geo.notchHeight)
                        .offset(x: geo.centerOffset).allowsHitTesting(false)
                }
                .opacity(opacity)
        } else {
            content
                .distortionEffect(ShaderLibrary.default.melt(
                    .float4(Float(windowSize.width / 2 + geo.centerOffset), Float(geo.notchHeight), Float(geo.glassWidth), outward ? 1 : 0),
                    .float(Float(progress))), maxSampleOffset: CGSize(width: 260, height: 60), isEnabled: abs(progress) > 0.001)
                .blur(radius: max(0, progress) * 5)
                .opacity(opacity)
        }
    }
}

/// Two rolling lines, like the app: on a line change the current line slides up and fades out while the next
/// rises into its place and grows from 80% to full size; a new next line fades in from below.
struct RollingLyrics: View {
    @EnvironmentObject var player: Player
    /// Voice lane: the current line glows and swells slightly as the singer pushes.
    var voiceLive = false
    /// Width available for text. A line wider than this shrinks to at most 85%; if it still does not fit, it
    /// holds on its start, then slides to its end over the time it is sung. Other rows show their start.
    var avail: CGFloat = 250
    let rowHeight: CGFloat = 20
    var body: some View {
        TimelineView(.drawClock) { tl in
            let lines = player.lines
            let cur = KaraokeTimeline.state(times: lines.map(\.time), at: player.position(at: tl.date), lead: 0.3).current ?? -1
            let v = voiceLive && StemFeed.shared.live ? CGFloat(StemFeed.shared.meter[3]) : 0
            let pos = player.position(at: tl.date)
            ZStack(alignment: .top) {
                ForEach(max(0, cur - 1)...max(1, cur + 2), id: \.self) { i in
                    if lines.indices.contains(i) {
                        let row = i - cur
                        let w = i < player.lineWidths.count ? player.lineWidths[i] : 0
                        let size = 14 * max(0.85, min(1, avail / max(w, 1)))
                        let over = max(0, w * size / 14 - avail)
                        let dx: CGFloat = {
                            guard over > 0 else { return 0 }
                            guard row == 0 else { return over / 2 }
                            let t0 = lines[i].time, t1 = i + 1 < lines.count ? lines[i + 1].time : t0 + 4
                            let k = min(1, max(0, ((pos - t0) / max(0.5, t1 - t0) - 0.1) / 0.75))
                            return over / 2 - CGFloat(k * k * (3 - 2 * k)) * over
                        }()
                        Text(lines[i].text)
                            .font(.system(size: size, weight: .semibold))
                            .foregroundStyle(.white)
                            .fixedSize()
                            .offset(x: dx)
                            .scaleEffect(row == 0 ? 1 + 0.05 * v : 0.8)
                            .shadow(color: .white.opacity(row == 0 ? 0.55 * v : 0), radius: 5)
                            .opacity(row == 0 ? 1 : row == 1 ? 0.6 : 0)
                            .offset(y: 4 + CGFloat(row) * rowHeight)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06),
                                         .init(color: .black, location: 0.94), .init(color: .clear, location: 1)],
                                 startPoint: .leading, endPoint: .trailing))
            .animation(.easeInOut(duration: 0.35), value: cur)
        }
    }
}
