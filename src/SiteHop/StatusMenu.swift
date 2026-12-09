import AppKit
import ServiceManagement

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
        case .ok: return "every tunnel works"
        case .working: return "working…"
        case .failing: return "a site or tunnel fails"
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
    /// "all domains load", "starting…" and so on.
    let state: String
    /// The place the tunnel's traffic leaves from, such as "Frankfurt, DE"; nil when unknown.
    let exitPlace: String?
    let server: String?
    /// Whether Check Domains and Switch Server apply right now.
    let canCheck: Bool
    let canSwitch: Bool
}

/// The menu bar icon and its menu. The launcher owns the state; this asks for it each time the menu opens or the state changes.
final class StatusMenu: NSObject, NSMenuDelegate {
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
        let profiles = launcher.statusProfiles()
        let state = overallState(profiles.map(\.health))
        let header = NSMenuItem(title: "SiteHop: " + state.summary, action: nil, keyEquivalent: "")
        header.image = StatusMenu.dot(state.color)
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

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
            let none = NSMenuItem(title: "No profiles. Open SiteHop… to import one.", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for profile in profiles {
            let color: NSColor
            switch profile.health {
            case .off, .stopped: color = .systemGray
            case .working: color = .systemOrange
            case .ok: color = .systemGreen
            case .failing: color = .systemRed
            }
            let line = NSMenuItem(title: "\(profile.name): \(profile.state)", action: nil, keyEquivalent: "")
            line.image = StatusMenu.dot(color)
            line.isEnabled = false
            menu.addItem(line)
            let details = [profile.exitPlace.map { "Exit \($0)" }, profile.server.map { "Server \($0)" }].compactMap { $0 }
            if !details.isEmpty {
                let detail = NSMenuItem(title: details.joined(separator: " · "), action: nil, keyEquivalent: "")
                detail.indentationLevel = 1
                detail.isEnabled = false
                menu.addItem(detail)
            }
        }
        menu.addItem(.separator())

        let check = NSMenuItem(title: "Check Domains", action: #selector(checkDomains), keyEquivalent: "")
        check.target = self
        check.isEnabled = profiles.contains(where: \.canCheck)
        menu.addItem(check)

        let switchable = profiles.filter(\.canSwitch)
        let switchItem = NSMenuItem(title: "Switch Server", action: nil, keyEquivalent: "")
        if switchable.count == 1 {
            switchItem.title = "Switch Server (\(switchable[0].name))"
            switchItem.action = #selector(switchServer(_:))
            switchItem.target = self
            switchItem.representedObject = switchable[0].name
        } else if switchable.count > 1 {
            let submenu = NSMenu()
            for profile in switchable {
                let entry = NSMenuItem(title: profile.name, action: #selector(switchServer(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = profile.name
                submenu.addItem(entry)
            }
            switchItem.submenu = submenu
        }
        switchItem.isEnabled = !switchable.isEmpty
        menu.addItem(switchItem)

        let launch = NSMenuItem(title: launcher.statusLaunchTitle, action: #selector(launchBrowser), keyEquivalent: "")
        launch.target = self
        launch.isEnabled = launcher.statusLaunchEnabled
        menu.addItem(launch)
        menu.addItem(.separator())

        let open = NSMenuItem(title: "Open SiteHop…", action: #selector(openWindow), keyEquivalent: "")
        open.target = self
        menu.addItem(open)

        let login = NSMenuItem(title: "Open at Login", action: #selector(toggleOpenAtLogin), keyEquivalent: "")
        login.target = self
        switch SMAppService.mainApp.status {
        case .enabled: login.state = .on
        case .requiresApproval:
            login.state = .mixed
            login.title = "Open at Login (approve in System Settings)"
        default: break
        }
        menu.addItem(login)
        menu.addItem(.separator())

        let update = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        update.target = self
        update.isEnabled = launcher.menuActionsEnabled
        menu.addItem(update)
        let automatic = NSMenuItem(title: "Check Automatically", action: #selector(toggleAutomaticUpdates), keyEquivalent: "")
        automatic.target = self
        automatic.isEnabled = launcher.menuActionsEnabled
        automatic.state = Updates.shared.automatic ? .on : .off
        menu.addItem(automatic)
        let about = NSMenuItem(title: "About SiteHop", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        // Terminating goes through the launcher's quit handling, which asks about a browser it started.
        let quit = NSMenuItem(title: "Quit SiteHop", action: #selector(quitApp), keyEquivalent: "")
        quit.target = self
        quit.isEnabled = launcher.menuActionsEnabled
        menu.addItem(quit)
    }

    @objc private func checkDomains() { launcher.checkAllDomains() }

    @objc private func switchServer(_ sender: NSMenuItem) {
        if let name = sender.representedObject as? String { launcher.switchServerNow(name) }
    }

    @objc private func checkForUpdates() { Updates.shared.checkAndTell() }
    @objc private func downloadUpdate() { Updates.shared.download() }
    @objc private func toggleAutomaticUpdates() { Updates.shared.automatic.toggle() }

    @objc private func launchBrowser() { launcher.launchFromMenu() }
    @objc private func openWindow() { launcher.showWindow() }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    @objc private func quitApp() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.terminate(nil)
    }

    /// Registers or removes SiteHop as a login item. It then also shows in System Settings → General → Login Items.
    @objc private func toggleOpenAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Can’t change Open at Login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}
