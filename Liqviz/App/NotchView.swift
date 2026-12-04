// The notch window's content: the glass around the notch, the strands, lyrics, hover controls and the melt.

import SwiftUI

/// Root view. The selected idle animation hides the glass until playback or hover returns.
struct NotchView: View {
    @EnvironmentObject var player: Player
    let geo = NotchGeometry.current()
    var body: some View {
        GlassView(geo: geo, visualizer: player.visualizer, gone: gone)
    }

    private var gone: Bool { player.away && !player.hovering }
}

/// The original shader refracts captured desktop pixels. A low tint leaves the window directly
/// see-through when capture is unavailable.
struct GlassView: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var tuning = Tuning.shared
    @ObservedObject private var backdrop = Backdrop.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let geo: NotchGeometry
    let visualizer: Visualizer
    var gone = false

    var body: some View {
        let bh = geo.notchHeight, arm: CGFloat = 6
        let W = geo.glassWidth
        let renderWidth = geo.renderWidth
        let hasLyrics = !player.lines.isEmpty
        let H: CGFloat = hasLyrics ? 46 : 34
        let calm = visualizer == .calm
        let frost = tuning.glassFrost
        let blendWaveColors = frost > 0 && tuning.tintGlassWithWaves
        let waveFrost = tuning.frostWaves ? frost : 0
        let image = backdrop.image(for: frost)
        let frostSize = CGSize(width: W - 2, height: bh + H - 1)
        let candidate = tuning.rightSlot == .upNext && !reduceMotion ? player.handoff : nil
        ZStack(alignment: .top) {
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: candidate == nil && (DrawClock.paused || calm))) { tl in
                let progress = candidate?.progress(at: tl.date)
                let position = progress.flatMap { candidate?.direction.position(at: $0) }
                let reversing = candidate?.direction == .backward
                let t = Float(tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000))
                let st = calm ? [] : StemFeed.shared.strands(at: tl.date, waves: visualizer == .waves,
                                                            handoffProgress: progress, handoffPosition: position, frost: waveFrost)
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
                    ClosedBody(geo: geo, handoffProgress: progress, reversing: reversing).offset(x: geo.centerOffset)
                    Group {
                        if player.hoveringArtwork {
                            HoverTrackLabel(title: player.title.isEmpty ? "Nothing playing" : player.title,
                                            artist: player.artist, width: W - 32)
                                .accessibilityIdentifier("hover-song-title")
                        } else if player.hoveringNextArtwork, tuning.rightSlot == .upNext, let next = player.nextTrack {
                            HoverTrackLabel(title: "\(next.repeating ? "Repeating" : "Up next"): \(next.title)",
                                            artist: next.artist, width: W - 32)
                                .accessibilityIdentifier("hover-next-title")
                        } else if player.hovering {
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
                    .offset(x: geo.centerOffset, y: bh - 2)
                    .opacity(tuning.handoffStyle == .belowNotch ? (progress.map { abs(2 * $0 - 1) } ?? 1) : 1)
                    if let progress, let position {
                        let through = tuning.handoffStyle == .throughNotch
                        let x = windowSize.width / 2 + geo.centerOffset + geo.slotCenter * (2 * position - 1)
                        TrackArtwork(image: player.handoffArtwork, side: geo.artworkSize(at: position), preview: position)
                            .position(x: x,
                                      y: bh / 2 + (through ? 0 : sin(.pi * progress) * (bh / 2 + geo.artworkSize / 2 + 6)))
                            .mask(alignment: .top) {
                                if through {
                                    GlassBandShape(notchWidth: geo.notchWidth + 2, notchHeight: bh,
                                                   centerOffset: geo.centerOffset).fill(style: FillStyle(eoFill: true))
                                } else { Rectangle() }
                            }
                            .allowsHitTesting(false).accessibilityHidden(true)
                        if through {
                            let glow = sin(.pi * progress)
                            Capsule().fill(.white).frame(width: 30, height: 2)
                                .shadow(color: player.palette[0], radius: 5).opacity(glow * 0.8)
                                .position(x: x, y: bh + 1).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                }
                .frame(width: windowSize.width, height: windowSize.height, alignment: .top)
            }
            .modifier(Disappear(progress: gone ? 1 : 0, geo: geo, style: tuning.disappearStyle, outward: tuning.meltOutward))
        }
        .frame(width: windowSize.width, height: windowSize.height, alignment: .top)
        .animation(disappearAnimation, value: gone)
        .onChange(of: frost, initial: true) { _, amount in backdrop.setFrost(amount) }
    }

    private var disappearAnimation: Animation? {
        if tuning.disappearStyle == .intoNotch {
            return reduceMotion ? nil : .easeInOut(duration: tuning.meltTime)
        }
        return gone ? .easeIn(duration: tuning.meltTime) : .spring(duration: 0.9, bounce: 0.3)
    }
}

private struct GlassBandShape: Shape {
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    var centerOffset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        var path = UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18).path(in: rect)
        path.addPath(UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
            .path(in: CGRect(x: rect.midX + centerOffset - notchWidth / 2, y: rect.minY,
                             width: notchWidth, height: notchHeight)))
        return path
    }
}

private struct HoverTrackLabel: View {
    let title: String
    let artist: String
    let width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var started = Date()
    @State private var titleWidth: CGFloat = 0
    @State private var artistWidth: CGFloat = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || max(titleWidth, artistWidth) <= width)) { tick in
            VStack(spacing: 2) {
                line(title, size: 14, weight: .semibold, measured: titleWidth, now: tick.date)
                if !artist.isEmpty {
                    line(artist, size: 11, weight: .medium, measured: artistWidth, now: tick.date).opacity(0.72)
                }
            }
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, artist].filter { !$0.isEmpty }.joined(separator: ", "))
        .onChange(of: [title, artist], initial: true) { _, _ in
            started = Date()
            titleWidth = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold)]).width
            artistWidth = (artist as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium)]).width
        }
    }

    private func line(_ value: String, size: CGFloat, weight: Font.Weight, measured: CGFloat, now: Date) -> some View {
        let scrolls = measured > width && !reduceMotion
        let elapsed = max(0, now.timeIntervalSince(started))
        let stride = measured + 32
        let offset = max(0, elapsed - 0.8) * 34
        return Group {
            if scrolls {
                HStack(spacing: 32) {
                    Text(value).fixedSize()
                    Text(value).fixedSize().accessibilityHidden(true)
                }
                .offset(x: -offset.truncatingRemainder(dividingBy: stride))
                .frame(width: width, alignment: .leading)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.05),
                                             .init(color: .black, location: 0.93), .init(color: .clear, location: 1)],
                                     startPoint: .leading, endPoint: .trailing))
            } else {
                Text(value).lineLimit(1).frame(maxWidth: width)
            }
        }.font(.system(size: size, weight: weight))
    }
}

/// The band across the notch: the artwork (or a music-note tile) on the left; a tap opens the playing app.
struct ClosedBody: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var tuning = Tuning.shared
    let geo: NotchGeometry
    var handoffProgress: Double? = nil
    var reversing = false
    var body: some View {
        let shoulder = geo.glassWidth / 2 - geo.notchWidth / 2
        HStack(spacing: 0) {
            ZStack {
                TrackArtwork(image: player.art, side: geo.artworkSize)
                    .opacity(player.title.isEmpty ? 0 : handoffProgress.map { reversing ? min(1, $0 * 3) : 0 } ?? 1)
                if let p = handoffProgress, let outgoing = player.outgoingArtwork {
                    TrackArtwork(image: outgoing, side: geo.artworkSize)
                        .opacity(max(0, 1 - p * 5)).offset(x: -geo.artworkSize * min(1, p * 5))
                }
            }
            .frame(width: geo.artworkSize, height: geo.artworkSize)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
            .onTapGesture { player.openSource() }
            .frame(width: shoulder)
            Color.clear.frame(width: geo.notchWidth).allowsHitTesting(false)
            Group {
                if tuning.rightSlot.resolved(for: player.nextTrack) == .upNext, let track = player.nextTrack {
                    TrackArtwork(image: player.nextArtwork, side: geo.nextArtworkSize, preview: 1)
                        .overlay(alignment: .bottomTrailing) {
                            if track.repeating {
                                Image(systemName: "repeat.1").font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(.white).shadow(color: .black, radius: 2)
                            }
                        }
                        .accessibilityLabel("\(track.repeating ? "Repeating" : "Up next"): \(track.title), \(track.artist)")
                        .accessibilityIdentifier("up-next-artwork")
                } else {
                    PlaybackModeControls(side: geo.artworkSize)
                }
            }
            .opacity(handoffProgress.map { reversing ? max(0, ($0 - 0.85) / 0.15) : min(1, max(0, ($0 - 0.2) / 0.5)) } ?? 1)
            .frame(width: shoulder)
        }
        .frame(width: geo.glassWidth, height: geo.notchHeight)
    }
}

struct TrackArtwork: View {
    let image: NSImage?
    let side: CGFloat
    var preview: Double = 0
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable() }
            else {
                ZStack {
                    Color.white.opacity(0.12)
                    Image(systemName: "music.note").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .saturation(1 - 0.72 * preview).opacity(1 - 0.28 * preview)
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.28 * preview), lineWidth: 0.5) }
    }
}

/// One transport-style button cycles modes directly, keeping an artwork-sized click target.
struct PlaybackModeControls: View {
    @EnvironmentObject var player: Player
    var side: CGFloat

    var body: some View {
        let modes = player.playbackModes
        let mode = player.displayedMode
        let next = modes.next(after: mode)
        Button { player.cyclePlaybackMode() } label: {
            Image(systemName: mode?.symbol ?? "shuffle").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .opacity(mode == .normal ? 0.45 : 1)
                .overlay(alignment: .bottomTrailing) {
                    if !player.modeCommandPending && modes.shuffleAndRepeat {
                        Image(systemName: "shuffle").font(.system(size: 7, weight: .semibold))
                            .foregroundStyle(.white).offset(x: 5, y: 5)
                    }
                }
                .frame(width: side, height: side)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(player.modeCommandPending || next == nil)
        .opacity(next == nil ? 0.25 : 1)
        .accessibilityLabel("Playback mode: \(!player.modeCommandPending && modes.shuffleAndRepeat ? "Shuffle and " : "")\(mode?.label ?? "Not reported"). Next: \(next?.label ?? "Unavailable")")
        .accessibilityIdentifier("playback-mode-cycle")
        .help(player.modeError ?? (next.map { "Click for \($0.label). Cycles shuffle, repeat all, repeat one, normal. Shows reported mode or the last selection in Liqviz." } ?? "Playback modes are unavailable in this player"))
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
