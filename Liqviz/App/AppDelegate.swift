// The app: the notch window, the menu bar item, Settings and Permissions windows, and the hover zone.

import AppKit
import ServiceManagement
import SwiftUI

extension AppDelegate {
    /// Tick the current visualizer in the menu each time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        for mi in menu.items where mi.tag != 0 { mi.state = mi.tag == player.visualizer.rawValue ? .on : .off }
        menu.items.first { $0.identifier?.rawValue == "login" }?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var panel: NSPanel!
    var settingsWindow: NSPanel?
    var statusItem: NSStatusItem?

    /// Menu bar icon: visualizer choice, settings, quit.
    func makeStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // The strand glyph (Liqviz/Icon/make-icon.swift) as a template image, so it follows the menu bar's appearance.
        let glyph = NSImage(named: "MenuBarIcon") ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: "Liqviz")
        glyph?.isTemplate = true
        glyph?.accessibilityDescription = "Liqviz"
        item.button?.image = glyph
        let menu = NSMenu()
        menu.addItem(NSMenuItem.sectionHeader(title: "Visualizer"))
        for v in Visualizer.allCases {
            let mi = menu.addItem(withTitle: v.title, action: #selector(pickVisualizer(_:)), keyEquivalent: "")
            mi.target = self
            mi.tag = v.rawValue
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Permissions…", action: #selector(showWelcome), keyEquivalent: "").target = self
        let login = menu.addItem(withTitle: "Launch at login", action: #selector(toggleLoginItem), keyEquivalent: "")
        login.target = self
        login.identifier = NSUserInterfaceItemIdentifier("login")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    @objc func showSettings() {
        settingsWindow?.center()
        settingsWindow?.orderFrontRegardless()
    }

    @objc func pickVisualizer(_ sender: NSMenuItem) {
        player.visualizer = Visualizer(rawValue: sender.tag) ?? .waves
    }

    @objc func toggleLoginItem() {
        let s = SMAppService.mainApp
        do { if s.status == .enabled { try s.unregister() } else { try s.register() } } catch { NSLog("Launch at login: \(error)") }
    }

    @objc func showWelcome() {
        if welcomeWindow == nil {
            let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 360),
                            styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
            w.title = "Welcome to Liqviz"
            w.level = .floating
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: WelcomeView { [weak w] in
                UserDefaults.standard.set(true, forKey: "welcomed")
                w?.close()
            })
            welcomeWindow = w
        }
        welcomeWindow?.center()
        welcomeWindow?.orderFrontRegardless()
    }

    func applicationWillTerminate(_ n: Notification) {
        Helpers.shared.stopAll()
    }

    let player = Player()
    var welcomeWindow: NSPanel?
    func applicationDidFinishLaunching(_ n: Notification) {
        Helpers.shared.start(stems: player.visualizer.usesStems)
        AudioHeartbeat.shared.start()
        StemFeed.shared.start()
        player.start()
        if !UserDefaults.standard.bool(forKey: "welcomed") { showWelcome() }
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main!
        let f = screen.frame
        panel = NSPanel(contentRect: NSRect(x: f.midX - windowSize.width / 2, y: f.maxY - windowSize.height,
                                            width: windowSize.width, height: windowSize.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .mainMenu + 3
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        panel.contentView = FirstClickHost(rootView: NotchView().environmentObject(player))
        panel.orderFrontRegardless()
        // Settings window: opened only from the menu bar icon.
        let tw = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 760),
                         styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: false)
        tw.title = "Settings"
        tw.level = .floating
        tw.isFloatingPanel = true
        tw.becomesKeyOnlyIfNeeded = true
        tw.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        tw.contentView = NSHostingView(rootView: SettingsView())
        settingsWindow = tw
        tw.isReleasedWhenClosed = false
        makeStatusItem()
        Backdrop.shared.start(window: panel)
        // Hover: the panel takes clicks only while the pointer is over the notch and glass; elsewhere clicks pass
        // through to whatever is underneath.
        let geo = NotchGeometry.current(), w = geo.notchWidth + 102, h = geo.notchHeight + 50
        let zone = NSRect(x: f.midX + geo.centerOffset - w / 2, y: f.maxY - h, width: w, height: h)
        let artworkZone = geo.artworkFrame(in: f)
        let nextArtworkZone = geo.rightSlotFrame(in: f)
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let pointer = NSEvent.mouseLocation
                let inside = zone.contains(pointer)
                let overArtwork = inside && artworkZone.contains(pointer)
                if overArtwork != self.player.hoveringArtwork { self.player.hoveringArtwork = overArtwork }
                let overNext = inside && nextArtworkZone.contains(pointer) && Tuning.shared.rightSlot.resolved(for: self.player.nextTrack) == .upNext
                if overNext != self.player.hoveringNextArtwork { self.player.hoveringNextArtwork = overNext }
                if inside != self.player.hovering {
                    self.player.hovering = inside
                    self.panel.ignoresMouseEvents = !inside
                }
            }
        }
    }
}

/// The notch panel never becomes key, so its buttons must act on the first click.
final class FirstClickHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
