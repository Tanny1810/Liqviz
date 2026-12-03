import SwiftUI

/// First launch: what Liqviz needs and why, with a button to each System Settings pane.
struct WelcomeView: View {
    let done: () -> Void
    @State private var screenOK = CGPreflightScreenCaptureAccess()
    @State private var audioOK = AudioHeartbeat.shared.live
    /// macOS grants these only in System Settings; check once a second so each row ticks as soon as it works.
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Liqviz needs two permissions").font(.title2.weight(.semibold))
            Text("Enable recording in System Settings. The audio row shows Working once a supported player connects; a missing tick can also mean it is waiting for a player.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            permission("waveform", "System Audio Recording",
                       "Lets the visualizer hear \(AudioSources.names). macOS may also ask you directly the first time.",
                       "Privacy_AudioCapture", ok: audioOK) {}
            permission("rectangle.dashed", "Screen Recording",
                       "Lets the glass show a blurred view of what is behind it. Nothing is saved or sent anywhere.",
                       "Privacy_ScreenCapture", ok: screenOK) {
                _ = CGRequestScreenCaptureAccess()   // puts Liqviz in the list, ready to switch on
            }
            Text("Change these any time in System Settings → Privacy & Security → Screen & System Audio Recording. Reopen this window from the menu bar icon → Permissions….")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Done", action: done).keyboardShortcut(.defaultAction) }
        }
        .padding(24)
        .frame(width: 460)
        .onReceive(tick) { _ in
            audioOK = AudioHeartbeat.shared.live
            let now = CGPreflightScreenCaptureAccess()
            if now && !screenOK { Backdrop.shared.retry() }
            screenOK = now
        }
    }

    func permission(_ icon: String, _ title: String, _ why: String, _ pane: String, ok: Bool,
                    before: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.title2).frame(width: 30)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    if ok {
                        Label("Working", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.callout)
                    }
                }
                Text(why).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !ok {
                    Button("Open System Settings") {
                        before()
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
                    }
                }
            }
        }
    }
}
