import AppKit
import ServiceManagement

/// Posted when a choice that Settings shows changes elsewhere, such as automatic update checks turned on from the question about them.
let settingsChangedNotification = Notification.Name("SiteHopSettingsChanged")

/// SiteHop as a login item, through the system's login items, so it also shows in System Settings → General → Login Items.
enum LoginItem {
    static var state: NSControl.StateValue {
        switch SMAppService.mainApp.status {
        case .enabled: return .on
        case .requiresApproval: return .mixed
        default: return .off
        }
    }

    /// Turns it on or off. When macOS wants approval first, opens Login Items in System Settings.
    @MainActor static func toggle() {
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
        NotificationCenter.default.post(name: settingsChangedNotification, object: nil)
    }
}

/// The Settings window: General, Browser and Advanced. One window, opened with ⌘, or from the menu bar menu.
@MainActor final class SettingsWindow: NSObject, NSWindowDelegate {
    enum Tab: Int { case general, browser, advanced }

    private unowned let launcher: Launcher
    private let tabs = NSTabViewController()
    private var window: NSWindow!
    private static let size = NSSize(width: 620, height: 490)

    // General
    private let openAtLogin = NSButton(checkboxWithTitle: "Open at Login", target: nil, action: nil)
    private let loginNote = SettingsWindow.note("")
    private let automaticUpdates = NSButton(checkboxWithTitle: "Check for updates automatically", target: nil, action: nil)
    private let versionLabel = NSTextField(labelWithString: "")

    // Browser
    private var browsers: [Browser] = []
    private let browserPopup = NSPopUpButton()
    private let usualButton = NSButton(radioButtonWithTitle: "Your usual profile", target: nil, action: nil)
    private let separateButton = NSButton(radioButtonWithTitle: "A separate SiteHop profile", target: nil, action: nil)
    private let usualNote = SettingsWindow.note("")
    private let separateNote = SettingsWindow.note("")
    private let blockSites = NSButton(checkboxWithTitle: "Block listed sites when their VPN is off", target: nil, action: nil)
    private let browserOptions = NSStackView()
    private let noBrowser = NSStackView()

    // Advanced
    private let vpnPopup = NSPopUpButton()
    private let noVPN = SettingsWindow.note("No VPNs yet. Add one in the SiteHop window.")
    private let serversHolder = NSView()
    private let vpnRow = NSStackView()
    /// The servers of the VPN chosen in Advanced; nil when there is none.
    private(set) var servers: ServersPane?

    init(launcher: Launcher) {
        self.launcher = launcher
        super.init()
        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(item("General", symbol: "gearshape", view: generalView()))
        tabs.addTabViewItem(item("Browser", symbol: "globe", view: browserView()))
        tabs.addTabViewItem(item("Advanced", symbol: "gearshape.2", view: advancedView()))
        window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(Self.size)
        window.center()
        window.setFrameAutosaveName("SiteHopSettings")
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: settingsChangedNotification, object: nil)
    }

    func show(_ tab: Tab? = nil, vpn: String? = nil) {
        if let tab { tabs.selectedTabViewItemIndex = tab.rawValue }
        // Looks for browsers again, which refreshes this window too.
        launcher.browserChoiceChanged()
        if let vpn, ProfileStore.names().contains(vpn) { showServers(of: vpn) }
        launcher.showAsApp()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Reads every choice again: the login item, the installed browsers, the VPNs.
    @objc func refresh() {
        guard window != nil else { return }
        openAtLogin.state = LoginItem.state
        loginNote.stringValue = LoginItem.state == .mixed
            ? "Waiting for approval in System Settings → General → Login Items."
            : "Starts SiteHop when you log in. It also shows in System Settings → General → Login Items."
        automaticUpdates.state = Updates.shared.automatic ? .on : .off
        refreshBrowsers()
        refreshVPNs()
    }

    func windowDidBecomeKey(_ notification: Notification) { refresh() }

    // MARK: Layout

    private static func note(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        return label
    }

    private static func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        return label
    }

    private func item(_ label: String, symbol: String, view: NSView) -> NSTabViewItem {
        let controller = NSViewController()
        controller.view = view
        controller.preferredContentSize = Self.size
        controller.title = label
        let item = NSTabViewItem(viewController: controller)
        item.label = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        return item
    }

    /// A pane with its rows from the top; notes take the full width.
    private func pane(_ views: [NSView], fill: [NSView] = []) -> NSView {
        let view = NSView(frame: NSRect(origin: .zero, size: Self.size))
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        var constraints = [
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -20),
            view.widthAnchor.constraint(equalToConstant: Self.size.width),
            view.heightAnchor.constraint(equalToConstant: Self.size.height),
        ]
        constraints += fill.map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor) }
        NSLayoutConstraint.activate(constraints)
        return view
    }

    /// A control with its note under it, indented like the control's title.
    private func option(_ control: NSButton, _ note: NSTextField) -> NSStackView {
        let indented = NSStackView(views: [note])
        indented.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)
        let stack = NSStackView(views: [control, indented])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        NSLayoutConstraint.activate([
            indented.widthAnchor.constraint(equalTo: stack.widthAnchor),
            note.widthAnchor.constraint(equalTo: indented.widthAnchor, constant: -20),
        ])
        return stack
    }

    // MARK: General

    private func generalView() -> NSView {
        openAtLogin.target = self
        openAtLogin.action = #selector(toggleOpenAtLogin)
        automaticUpdates.target = self
        automaticUpdates.action = #selector(toggleAutomaticUpdates)
        let updatesNote = Self.note("Once a day at most, SiteHop asks GitHub for the latest release and shows a new one in the menu bar menu. It never downloads or installs anything.")
        versionLabel.stringValue = "SiteHop \(Updates.currentVersion)"
        versionLabel.textColor = .secondaryLabelColor
        let checkNow = NSButton(title: "Check Now", target: self, action: #selector(checkNow))
        checkNow.bezelStyle = .rounded
        let versionRow = NSStackView(views: [versionLabel, checkNow])
        versionRow.alignment = .centerY
        versionRow.spacing = 10
        versionRow.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)
        let login = option(openAtLogin, loginNote)
        let updates = option(automaticUpdates, updatesNote)
        let view = pane([login, updates, versionRow], fill: [login, updates])
        (login.superview as? NSStackView)?.setCustomSpacing(18, after: login)
        return view
    }

    @objc private func toggleOpenAtLogin() { LoginItem.toggle() }

    @objc private func toggleAutomaticUpdates() {
        Updates.shared.automatic = automaticUpdates.state == .on
    }

    @objc private func checkNow() { Updates.shared.checkAndTell() }

    // MARK: Browser

    private func browserView() -> NSView {
        browserPopup.target = self
        browserPopup.action = #selector(browserChosen)
        usualButton.target = self
        usualButton.action = #selector(modeChosen(_:))
        separateButton.target = self
        separateButton.action = #selector(modeChosen(_:))
        let browserRow = NSStackView(views: [Self.heading("Browser"), browserPopup])
        browserRow.alignment = .centerY
        browserRow.spacing = 10
        let usual = option(usualButton, usualNote)
        let separate = option(separateButton, separateNote)
        blockSites.target = self
        blockSites.action = #selector(toggleBlockSites)
        let block = option(blockSites, Self.note("They don’t load while their VPN or SiteHop is off, so they don’t see your own address in this browser. When this is off, they open over your normal connection instead."))
        let applies = Self.note("A change applies the next time SiteHop opens the browser. Keep SiteHop running while you browse: quitting it stops the VPNs.")
        [browserRow, usual, separate, block, applies].forEach(browserOptions.addArrangedSubview)
        browserOptions.orientation = .vertical
        browserOptions.alignment = .leading
        browserOptions.spacing = 12
        browserOptions.setCustomSpacing(18, after: browserRow)
        browserOptions.setCustomSpacing(18, after: separate)
        browserOptions.setCustomSpacing(18, after: block)
        NSLayoutConstraint.activate([
            browserPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
            usual.widthAnchor.constraint(equalTo: browserOptions.widthAnchor),
            separate.widthAnchor.constraint(equalTo: browserOptions.widthAnchor),
            block.widthAnchor.constraint(equalTo: browserOptions.widthAnchor),
            applies.widthAnchor.constraint(equalTo: browserOptions.widthAnchor),
        ])

        let missing = NSTextField(wrappingLabelWithString: "No supported browser installed. SiteHop works with Chromium-based browsers, such as Chrome, Edge or Opera. Install one and it appears here.")
        let which = NSButton(title: "Which Browsers Work", target: self, action: #selector(openRequirements))
        which.bezelStyle = .rounded
        [missing, which].forEach(noBrowser.addArrangedSubview)
        noBrowser.orientation = .vertical
        noBrowser.alignment = .leading
        noBrowser.spacing = 12
        missing.widthAnchor.constraint(equalTo: noBrowser.widthAnchor).isActive = true
        return pane([browserOptions, noBrowser], fill: [browserOptions, noBrowser])
    }

    private func refreshBrowsers() {
        browsers = Browser.installed()
        browserOptions.isHidden = browsers.isEmpty
        noBrowser.isHidden = !browsers.isEmpty
        guard let browser = Browser.saved else { return }
        browserPopup.removeAllItems()
        browsers.forEach { browserPopup.addItem(withTitle: $0.name) }
        browserPopup.selectItem(at: browsers.firstIndex(of: browser) ?? 0)
        let mode = BrowserMode.saved
        usualButton.state = mode == .usual ? .on : .off
        separateButton.state = mode == .separate ? .on : .off
        blockSites.state = blocksSitesWithoutVPN ? .on : .off
        usualNote.stringValue = "Launching quits \(browser.name) and reopens it with your tabs and logins, now with the rules. Turn off any other proxy extension there."
        separateNote.stringValue = "A second \(browser.name) next to your usual one, with its own logins, bookmarks and extensions. Sign in to the sites there once and it stays signed in."
    }

    @objc private func browserChosen() {
        guard browsers.indices.contains(browserPopup.indexOfSelectedItem) else { return }
        UserDefaults.standard.set(browsers[browserPopup.indexOfSelectedItem].id, forKey: browserKey)
        refreshBrowsers()
        launcher.browserChoiceChanged()
    }

    @objc private func modeChosen(_ sender: NSButton) {
        let mode: BrowserMode = sender === separateButton ? .separate : .usual
        UserDefaults.standard.set(mode.rawValue, forKey: browserModeKey)
        refreshBrowsers()
        launcher.browserChoiceChanged()
    }

    @objc private func toggleBlockSites() {
        UserDefaults.standard.set(blockSites.state == .on, forKey: blockSitesKey)
        launcher.browserChoiceChanged()
    }

    @objc private func openRequirements() { NSWorkspace.shared.open(requirementsURL) }

    // MARK: Advanced

    private func advancedView() -> NSView {
        let intro = Self.note("SiteHop picks a working server for each VPN and switches by itself when a site fails. Change the servers here only to choose them by hand.")
        vpnPopup.target = self
        vpnPopup.action = #selector(vpnChosen)
        [Self.heading("VPN"), vpnPopup].forEach(vpnRow.addArrangedSubview)
        vpnRow.alignment = .centerY
        vpnRow.spacing = 10
        serversHolder.translatesAutoresizingMaskIntoConstraints = false
        let view = pane([intro, vpnRow, noVPN, serversHolder], fill: [intro, noVPN, serversHolder])
        NSLayoutConstraint.activate([
            vpnPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
            serversHolder.heightAnchor.constraint(equalToConstant: 360),
        ])
        return view
    }

    private func refreshVPNs() {
        let names = ProfileStore.names()
        vpnRow.isHidden = names.isEmpty
        noVPN.isHidden = !names.isEmpty
        serversHolder.isHidden = names.isEmpty
        let chosen = servers?.profile ?? launcher.selectedProfile
        vpnPopup.removeAllItems()
        vpnPopup.addItems(withTitles: names)
        guard let name = chosen.flatMap({ names.contains($0) ? $0 : nil }) ?? names.first else {
            servers?.view.removeFromSuperview()
            servers = nil
            return
        }
        showServers(of: name)
    }

    @objc private func vpnChosen() {
        if let name = vpnPopup.titleOfSelectedItem { showServers(of: name) }
    }

    private func showServers(of name: String) {
        vpnPopup.selectItem(withTitle: name)
        if servers?.profile != name {
            servers?.view.removeFromSuperview()
            let pane = ServersPane(profile: name, launcher: launcher)
            pane.view.translatesAutoresizingMaskIntoConstraints = false
            serversHolder.addSubview(pane.view)
            NSLayoutConstraint.activate([
                pane.view.leadingAnchor.constraint(equalTo: serversHolder.leadingAnchor),
                pane.view.trailingAnchor.constraint(equalTo: serversHolder.trailingAnchor),
                pane.view.topAnchor.constraint(equalTo: serversHolder.topAnchor),
                pane.view.bottomAnchor.constraint(equalTo: serversHolder.bottomAnchor),
            ])
            servers = pane
            DispatchQueue.global().async { [weak pane] in
                _ = try? Pool.refresh(name)
                DispatchQueue.main.async { pane?.reload() }
            }
        }
        servers?.reload()
        servers?.setTesting(launcher.isTesting(name))
    }
}
