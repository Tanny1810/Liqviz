import SwiftUI

/// Colour wheel: angle picks the hue, distance from the centre picks the saturation. Drag anywhere on it.
struct HueWheel: View {
    @Binding var hue: Double
    @Binding var sat: Double
    let brightness: Double
    var body: some View {
        GeometryReader { g in
            let r = min(g.size.width, g.size.height) / 2
            let c = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
            let ang = hue * 2 * .pi
            ZStack {
                Circle().fill(AngularGradient(gradient: Gradient(colors: stride(from: 0.0, through: 1.0, by: 1.0 / 12).map {
                    Color(hue: $0, saturation: 1, brightness: 1)
                }), center: .center))
                Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: r))
                Circle().fill(Color.black.opacity(1 - brightness))
                Circle().stroke(.white, lineWidth: 2).background(Circle().stroke(.black.opacity(0.5), lineWidth: 4))
                    .frame(width: 14, height: 14)
                    .position(x: c.x + cos(ang) * sat * r, y: c.y + sin(ang) * sat * r)
            }
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let dx = v.location.x - c.x, dy = v.location.y - c.y
                var a = atan2(dy, dx) / (2 * .pi)
                if a < 0 { a += 1 }
                hue = a
                sat = min(1, (dx * dx + dy * dy).squareRoot() / r)
            })
        }
        .frame(width: 160, height: 160)
    }
}

/// The Settings window (menu bar icon → Settings…).
struct SettingsView: View {
    @ObservedObject var t = Tuning.shared
    let lanes = ["Drums", "Bass", "Melody", "Voice"]
    @State private var flow = 0
    @State private var lookName = ""
    /// Fixed columns so every row lines up: label (with its ?), control, value.
    static let labelW: CGFloat = 170, valueW: CGFloat = 46

    /// The selected flow's value of a per-flow setting.
    func bind(_ k: ReferenceWritableKeyPath<Tuning, [Double]>) -> Binding<Double> {
        Binding(get: { t[keyPath: k][flow] }, set: { t[keyPath: k][flow] = $0 })
    }

    var body: some View {
        Form {
            Section("Notch") {
                Picker("Right side", selection: $t.rightSlot) {
                    ForEach(RightSlotContent.allCases, id: \.self) { Text($0.label).tag($0) }
                }.accessibilityIdentifier("right-slot-content")
                Picker("Song transition", selection: $t.handoffStyle) {
                    ForEach(HandoffStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                }.disabled(t.rightSlot != .upNext)
                Text("Up next shows the queued song. Shuffle/repeat appears automatically when the player has no upcoming song.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Lyrics") {
                Toggle("Animate lyrics", isOn: $t.animateLyrics)
                    .accessibilityIdentifier("animate-lyrics")
                Text("Vocal pulsing and sliding between lines. Long lines still scroll when this is off.")
                    .font(.caption).foregroundStyle(.secondary)
                row("Lyric delay (s)", "Positive values show lyrics later. Negative values show them earlier.", $t.lyricDelay, -3...3)
            }
            Section("Glass") {
                Slider(value: $t.glassFrost, in: 0...1, step: 0.05) {
                    Text("Frost amount")
                } minimumValueLabel: {
                    Text("Clear")
                } maximumValueLabel: {
                    Text("Frosted")
                }
                .accessibilityIdentifier("glass-frost")
                .accessibilityValue(t.glassFrost.formatted(.percent.precision(.fractionLength(0))))
                Toggle("Tint glass with wave colors", isOn: $t.tintGlassWithWaves)
                    .help("Blend the active wave colors into the frosted background.")
                Toggle("Soften waves with glass", isOn: $t.frostWaves)
                    .help("Apply the frost amount to Stem waves and Stem strands.")
            }
            Section("Visualizer colours") {
                control("Scheme", "Custom: your own colour per flow. Balanced: four evenly spaced hues of equal brightness. Album: Balanced, built around the album art's main colour.") {
                    Picker("", selection: $t.scheme) {
                        Text("Custom").tag(0); Text("Balanced").tag(1); Text("Album").tag(2)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
                if t.scheme == 1 {
                    row("Base hue (°)", "Turns all four Balanced colours around the colour wheel together.", $t.baseHue, 0...360, fmt: "%.0f")
                }
            }
            Section {
                control("Flow", "The sections below change only the flow picked here.") {
                    Picker("", selection: $flow) {
                        ForEach(0..<4, id: \.self) { i in Text(lanes[i]).tag(i) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
                let c = t.shownColors[flow]
                RoundedRectangle(cornerRadius: 4).fill(Color(.sRGB, red: c[0], green: c[1], blue: c[2], opacity: c[3]))
                    .frame(height: 8)
            }
            if t.scheme == 0 {
                Section("Colour") {
                    HStack {
                        Spacer()
                        HueWheel(hue: t.hsba(flow, 0), sat: t.hsba(flow, 1), brightness: t.hsba(flow, 2).wrappedValue)
                        Spacer()
                    }
                    .padding(.vertical, 4)
                    row("Brightness", "How light the colour is. Drag the wheel for hue (angle) and saturation (distance from the centre).", t.hsba(flow, 2), 0...1, fmt: "%.2f")
                    row("Opacity", "How see-through the line is.", t.hsba(flow, 3), 0...1, fmt: "%.2f")
                }
            }
            Section("Strength") {
                row("Overall", "Scales everything this flow does: how far it moves and how strongly it kicks.", bind(\.gains), 0...8, fmt: "%.2f")
                row("Hits and jumps", "How much a new hit, syllable or chord makes the line jump.", bind(\.hitW), 0...6, fmt: "%.2f")
                row("Steady sound", "How much a held, unchanging sound keeps the line raised. 0 = only changes move it.", bind(\.holdW), 0...1, fmt: "%.2f")
                row("Quiet-layer curve", "With Steady sound above 0: higher values shrink quiet layers further against loud ones.", bind(\.curve), 0.1...3, fmt: "%.2f")
            }
            Section("Motion") {
                row("Damping", "How fast a kick settles. Higher = calmer, shorter wobbles.", bind(\.damping), 0.5...40)
                row("Spread", "How far a kick travels along the line. Higher = it ripples further sideways.", bind(\.spread), 200...10000, fmt: "%.0f")
            }
            Section("Size") {
                row("Max bulge out (pt)", "The furthest the line can swing away from the glass.", bind(\.maxOut), 2...30)
                row("Max dip in (pt)", "The furthest the line can swing into the glass, toward the lyrics.", bind(\.maxIn), 0...14)
            }
            Section("Look") {
                row("Line thickness", "Width of this flow's line.", bind(\.lineWidth), 0.3...5)
                row("Glow", "Brightness of the line and the halo around it.", bind(\.glow), 0...3, fmt: "%.2f")
            }
            Section("Disappear when nothing plays") {
                Picker("Disappear style", selection: $t.disappearStyle) {
                    ForEach(DisappearStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                }.accessibilityIdentifier("disappear-style")
                row("Wait before hiding (s)", "Seconds with nothing playing before the glass hides. Playing a song or hovering the notch brings it back.", $t.awayAfter, 3...120, fmt: "%.0f")
                row("Animation length (s)", "How long the disappear animation takes.", $t.meltTime, 0.3...5, fmt: "%.1f")
                if t.disappearStyle == .meltAway {
                    control("Direction", "Inward pinches the glass toward the centre as it sags. Outward makes it spread sideways.") {
                        Picker("", selection: $t.meltOutward) {
                            Text("Inward").tag(false); Text("Outward").tag(true)
                        }
                        .pickerStyle(.segmented).labelsHidden()
                    }
                }
            }
            Section("Saved looks") {
                HStack {
                    TextField("Name this look", text: $lookName).labelsHidden()
                    Button("Save") { t.saveLook(lookName.trimmingCharacters(in: .whitespaces)); lookName = "" }
                        .disabled(lookName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ForEach(t.looks, id: \.self) { name in
                    HStack {
                        Text(name)
                        Spacer()
                        Button("Load") { t.loadLook(name) }
                        Button { t.deleteLook(name) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                }
                if t.looks.isEmpty {
                    Text("Saves every setting above, for all four flows.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                HStack { Spacer(); Button("Reset to defaults") { t.reset() } }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
    }

    func label(_ text: String, _ help: String) -> some View {
        HStack(spacing: 5) {
            Text(text).lineLimit(1)
            HelpButton(text: help)
        }
        .frame(width: Self.labelW, alignment: .leading)
    }

    func row(_ text: String, _ help: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, fmt: String = "%.1f") -> some View {
        HStack(spacing: 10) {
            label(text, help)
            Slider(value: v, in: r).labelsHidden().controlSize(.small)
            Text(String(format: fmt, v.wrappedValue)).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: Self.valueW, alignment: .trailing)
        }
    }

    func control<C: View>(_ text: String, _ help: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 10) {
            label(text, help)
            content()
        }
    }
}

/// (?) next to a setting: click (or hover) for a one-line explanation.
struct HelpButton: View {
    let text: String
    @State private var shown = false
    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .help(text)
        .popover(isPresented: $shown, arrowEdge: .trailing) {
            Text(text).font(.callout).frame(width: 240).fixedSize(horizontal: false, vertical: true).padding(12)
        }
    }
}
