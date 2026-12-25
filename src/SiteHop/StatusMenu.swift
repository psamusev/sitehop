import AppKit

/// How one profile's tunnel is doing, as the menu bar icon sees it.
enum ProfileHealth: String {
    /// The profile has no domains, so it has no tunnel.
    case off
    /// The profile should run but its tunnel isn't up (not started yet, or stopped).
    case stopped
    /// The tunnel is starting, the domains are being checked, or servers are being switched.
    case working
    /// The tunnel is up and every domain loads through it.
    case ok
    /// A domain fails, or the tunnel didn't start.
    case failing
}

/// The state the menu bar icon shows for all profiles together.
enum OverallState: String {
    /// Grey: nothing runs.
    case none
    /// Green: every running tunnel works.
    case ok
    /// Orange: a tunnel is starting, checking or switching servers.
    case working
    /// Red: a site fails or a tunnel didn't start.
    case failing

    var color: NSColor {
        switch self {
        case .none: return .systemGray
        case .ok: return .systemGreen
        case .working: return .systemOrange
        case .failing: return .systemRed
        }
    }

    var summary: String {
        switch self {
        case .none: return "nothing is running"
        case .ok: return "every site works"
        case .working: return "working…"
        case .failing: return "something doesn’t work"
        }
    }
}

/// Orange while anything is in progress, because the outcome isn't known yet; otherwise red if anything fails,
/// green if everything running works, and grey when nothing runs. Profiles that are off or stopped don't count.
func overallState(_ healths: [ProfileHealth]) -> OverallState {
    let running = healths.filter { $0 != .off && $0 != .stopped }
    if running.isEmpty { return .none }
    if running.contains(.working) { return .working }
    if running.contains(.failing) { return .failing }
    return .ok
}

/// What the menu shows for one profile.
struct StatusProfile {
    let name: String
    let health: ProfileHealth
    /// "every site works", "connecting…" and so on.
    let state: String
}

/// The menu bar icon and its menu. The launcher owns the state; this asks for it each time the menu opens or the state changes.
@MainActor final class StatusMenu: NSObject, NSMenuDelegate {
    private unowned let launcher: Launcher
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var shownState: OverallState?

    init(launcher: Launcher) {
        self.launcher = launcher
        super.init()
        let menu = NSMenu()
        // Each item's isEnabled is set from the launcher's state; AppKit's auto-enabling would turn every item with an action on.
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        refresh()
    }

    /// Redraws the icon; call whenever a tunnel or check changes state.
    func refresh() {
        let state = overallState(launcher.statusProfiles().map(\.health))
        guard state != shownState else { return }
        shownState = state
        item.button?.image = StatusMenu.icon(for: state)
        item.button?.toolTip = "SiteHop: " + state.summary
    }

    /// A symbol with a small dot in the state's colour. Drawn when shown, so the symbol follows the menu bar's light or dark look.
    private static func icon(for state: OverallState) -> NSImage {
        let symbol = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "SiteHop")
        let image = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { rect in
            if let symbol {
                let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
                    .applying(.init(paletteColors: [.labelColor]))
                if let tinted = symbol.withSymbolConfiguration(configuration) {
                    tinted.draw(at: NSPoint(x: 0, y: (rect.height - tinted.size.height) / 2),
                                from: .zero, operation: .sourceOver, fraction: 1)
                }
            }
            state.color.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.width - 8, y: 1, width: 7, height: 7)).fill()
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "SiteHop: " + state.summary
        return image
    }

    /// Marks the items whose image is a state dot.
    private static let dotTag = 1

    private static func dot(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }

    // MARK: Menu

    func menuDidClose(_ menu: NSMenu) {
        // After the clicked action ran: the question is skipped when that action put up an alert.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.launcher.offerUpdateChecks() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        // Installing or removing a browser shows here without a restart.
        launcher.browserChoiceChanged()
        let profiles = launcher.statusProfiles()
        if let release = Updates.shared.available {
            let news = NSMenuItem(title: "SiteHop \(release.version) is available", action: nil, keyEquivalent: "")
            news.isEnabled = false
            menu.addItem(news)
            for line in release.notes {
                let note = NSMenuItem(title: line, action: nil, keyEquivalent: "")
                note.indentationLevel = 1
                note.isEnabled = false
                menu.addItem(note)
            }
            let download = NSMenuItem(title: "Download…", action: #selector(downloadUpdate), keyEquivalent: "")
            download.target = self
            menu.addItem(download)
            menu.addItem(.separator())
        }

        if profiles.isEmpty {
            let none = NSMenuItem(title: "No VPNs. Open SiteHop… to add one.", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        // No summary line: the icon's colour sums up the VPNs, and its tooltip says it in words.
        // The VPN lines are enabled and open the window, so macOS draws their text in the normal colour, not greyed out.
        for profile in profiles {
            let line = NSMenuItem(title: "\(profile.name): \(profile.state)", action: #selector(openVPN(_:)), keyEquivalent: "")
            line.target = self
            line.representedObject = profile.name
            line.image = StatusMenu.dot(profile.health.color)
            line.tag = StatusMenu.dotTag
            menu.addItem(line)
        }
        menu.addItem(.separator())

        // The browser is the one action taken from here every day; checking sites and switching servers are in the window.
        if !launcher.hasBrowser {
            let launch = NSMenuItem(title: "Open Browser", action: nil, keyEquivalent: "")
            launch.isEnabled = false
            menu.addItem(launch)
            addNote("No supported browser installed", to: menu)
        } else if let current = launcher.statusBrowserCurrent {
            // Nothing to do: say so rather than offer a relaunch nobody needs.
            let done = NSMenuItem(title: "\(current) uses the VPNs", action: nil, keyEquivalent: "")
            done.state = .on
            done.isEnabled = false
            menu.addItem(done)
        } else {
            let launch = NSMenuItem(title: launcher.statusLaunchTitle, action: #selector(launchBrowser), keyEquivalent: "")
            launch.target = self
            launch.isEnabled = launcher.statusLaunchEnabled
            menu.addItem(launch)
            if let why = launcher.statusLaunchNote { addNote(why, to: menu) }
        }
        menu.addItem(.separator())

        let open = NSMenuItem(title: "Open SiteHop…", action: #selector(openWindow), keyEquivalent: "")
        open.target = self
        menu.addItem(open)

        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)

        // Open at Login, automatic update checks and the version are in Settings → General.
        let update = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        update.target = self
        update.isEnabled = launcher.menuActionsEnabled
        menu.addItem(update)

        let diagnostics = NSMenuItem(title: "Copy Diagnostics", action: #selector(copyDiagnostics), keyEquivalent: "")
        diagnostics.target = self
        menu.addItem(diagnostics)
        menu.addItem(.separator())

        // Terminating goes through the launcher's quit handling, which asks about a browser it started.
        let quit = NSMenuItem(title: "Quit SiteHop", action: #selector(quitApp), keyEquivalent: "")
        quit.target = self
        quit.isEnabled = launcher.menuActionsEnabled
        menu.addItem(quit)

        // From macOS 27, AppKit picks which menu images show: it hides the state dots and gives some items its own symbol,
        // such as a gear for Settings…. The dots carry the state, so they always show; nothing else shows an image.
        // Set by name, so an SDK older than macOS 27, which lacks the property, can still build the app: 1 is visible, 2 hidden.
        for item in menu.items where item.responds(to: NSSelectorFromString("setPreferredImageVisibility:")) {
            item.setValue(item.tag == StatusMenu.dotTag ? 1 : 2, forKey: "preferredImageVisibility")
        }
    }

    /// A greyed-out, indented line under an item that says why.
    private func addNote(_ text: String, to menu: NSMenu) {
        let note = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        note.indentationLevel = 1
        note.isEnabled = false
        menu.addItem(note)
    }

    @objc private func checkForUpdates() { Updates.shared.checkAndTell() }
    @objc private func copyDiagnostics() { launcher.copyDiagnostics() }
    @objc private func downloadUpdate() { Updates.shared.download() }

    @objc private func launchBrowser() { launcher.launchFromMenu() }
    @objc private func openWindow() { launcher.showWindow() }
    @objc private func openVPN(_ sender: NSMenuItem) { (sender.representedObject as? String).map(launcher.showVPN) }
    @objc private func openSettings() { launcher.showSettings() }

    @objc private func quitApp() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.terminate(nil)
    }
}
