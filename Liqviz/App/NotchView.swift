// The notch window's content: the glass around the notch, the strands, lyrics, hover controls and the melt.

import SwiftUI

/// Root view. Nothing playing for a while (Settings → Disappear): the glass melts away (ease in); it springs back
/// on play or hover.
struct NotchView: View {
    @EnvironmentObject var player: Player
    let geo = NotchGeometry.current()
    var body: some View {
        GlassView(geo: geo, visualizer: player.visualizer)
            .frame(width: windowSize.width, height: windowSize.height, alignment: .top)
            .modifier(Melt(m: gone ? 1 : 0, geo: geo))
            .animation(gone ? .easeIn(duration: Tuning.shared.meltTime) : .spring(duration: 0.9, bounce: 0.3), value: gone)
    }

    private var gone: Bool { player.away && !player.hovering }
}

/// Clear glass over the live captured backdrop (Backdrop). It wraps the hardware notch (black only over the notch
/// itself) and hangs below it. Its lower edge bends what is behind it; the strands rest on that edge and swing out
/// of it. Inside: two rolling lyric lines, or playback controls while hovered.
struct GlassView: View {
    @EnvironmentObject var player: Player
    @ObservedObject var backdrop = Backdrop.shared
    let geo: NotchGeometry
    let visualizer: Visualizer

    var body: some View {
        let bodyW = geo.notchWidth + 90, bh = geo.notchHeight, arm: CGFloat = 6
        let W = bodyW + 2 * arm
        let hasLyrics = !player.lines.isEmpty
        let H: CGFloat = hasLyrics ? 46 : 34
        let calm = visualizer == .calm
        TimelineView(.drawClock) { tl in
            let t = Float(tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000))
            let st = calm ? [] : StemFeed.shared.strands(at: tl.date, waves: visualizer == .waves)
            let audio = calm ? SIMD4<Float>(0, 0.5, 0, t) : StemFeed.shared.audio4(t)
            ZStack(alignment: .top) {
                Group {
                    if let img = backdrop.image {
                        Image(decorative: img, scale: 2).resizable()
                    } else {
                        Color.gray.opacity(0.3)
                    }
                }
                .frame(width: windowSize.width, height: glassBand)
                .layerEffect(ShaderLibrary.default.laneRim(
                    // Black exactly over the real notch, 1 pt wider each side so both lit seams land on real
                    // pixels (the cut-out has none).
                    .float4(Float(windowSize.width / 2 + geo.centerOffset), Float(geo.notchWidth + 2), Float(bh), 10),
                    .float4(Float(W), Float(H), 18, Float(arm)),
                    .float4(audio.x, audio.y, audio.z, audio.w),
                    .floatArray(calm ? [Float](repeating: 0, count: 96) : StemFeed.outline(st)),
                    .color(player.palette[0]),
                    .floatArray(calm ? [0] : st)), maxSampleOffset: CGSize(width: 32, height: 32))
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

/// The melt: bends the glass (Shaders.metal `melt`), blurs and fades it. Animatable, so SwiftUI draws frames only
/// while the melt runs; the paused clock keeps everything else still.
struct Melt: ViewModifier, Animatable {
    var m: Double
    let geo: NotchGeometry
    var animatableData: Double { get { m } set { m = newValue } }
    func body(content: Content) -> some View {
        let fade = min(1, max(0, (m - 0.3) / 0.7))
        content
            .distortionEffect(ShaderLibrary.default.melt(
                .float4(Float(windowSize.width / 2 + geo.centerOffset), Float(geo.notchHeight), Float(geo.notchWidth + 102),
                        Tuning.shared.meltOutward ? 1 : 0),
                .float(Float(m))), maxSampleOffset: CGSize(width: 260, height: 60), isEnabled: abs(m) > 0.001)
            .blur(radius: max(0, m) * 5)
            .opacity(1 - fade * fade * (3 - 2 * fade))
    }
}

/// Two rolling lines, like the app: on a line change the current line slides up and fades out while the next
/// rises into its place and grows from 80% to full size; a new next line fades in from below.
struct RollingLyrics: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var tuning = Tuning.shared
    /// Voice lane: the current line glows and swells slightly as the singer pushes.
    var voiceLive = false
    /// Width available for text. A line wider than this shrinks to at most 85%; if it still does not fit, it
    /// holds on its start, then slides to its end over the time it is sung. Other rows show their start.
    var avail: CGFloat = 250
    let rowHeight: CGFloat = 20
    var body: some View {
        let textWidth = max(1, avail - 12)   // keep opening glyphs inside the clip, including rounding and voice swell
        TimelineView(.drawClock) { tl in
            let lines = player.lines
            let pos = player.position(at: tl.date) - tuning.lyricDelay
            let cur = KaraokeTimeline.state(lines: lines, at: pos, lead: tuning.animateLyrics ? 0.3 : 0).current ?? -1
            let v = tuning.animateLyrics && voiceLive && StemFeed.shared.live ? CGFloat(StemFeed.shared.meter[3]) : 0
            ZStack(alignment: .top) {
                ForEach(max(0, cur - 1)...max(1, cur + 2), id: \.self) { i in
                    if lines.indices.contains(i) {
                        let row = i - cur
                        let w = i < player.lineWidths.count ? player.lineWidths[i] : 0
                        let fontScale = max(0.85, min(1, textWidth / max(w, 1)))
                        let rowScale = row == 0 ? 1 + 0.05 * v : 0.8
                        let end = i + 1 < lines.count ? lines[i + 1].time : lines[i].time + 4
                        let dx = LyricMarquee.offset(width: w * fontScale * rowScale, available: textWidth,
                                                    elapsed: pos - lines[i].time, duration: end - lines[i].time, current: row == 0)
                        // Fade departing letters gradually; previews and unscrolled beginnings stay clear.
                        let scrolled = max(0, (w * fontScale * rowScale - textWidth) / 2 - dx)
                        let leftFade = min(1, scrolled / max(1, textWidth * 0.12))
                        Text(lines[i].text)
                            .font(.system(size: LyricMarquee.fontSize * fontScale, weight: .semibold))
                            .foregroundStyle(.white)
                            .fixedSize()
                            .scaleEffect(rowScale)
                            .offset(x: dx)
                            .shadow(color: .white.opacity(row == 0 ? 0.55 * v : 0), radius: 5)
                            .opacity(row == 0 ? 1 : row == 1 ? 0.6 : 0)
                            .frame(width: textWidth, height: rowHeight, alignment: .center)
                            .mask(LinearGradient(stops: [
                                .init(color: .black.opacity(Double(1 - leftFade)), location: 0),
                                .init(color: .black, location: 0.12),
                                .init(color: .black, location: 0.88), .init(color: .clear, location: 1)
                            ], startPoint: .leading, endPoint: .trailing).frame(width: avail, height: rowHeight + 12))
                            .offset(y: 4 + CGFloat(row) * rowHeight)
                    }
                }
            }
            .padding(.horizontal, 6)
            .frame(width: avail, height: 2 * rowHeight + 6, alignment: .top)
            .animation(tuning.animateLyrics ? .easeInOut(duration: 0.35) : nil, value: cur)
        }
    }
}
