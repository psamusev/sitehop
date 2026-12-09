import AppKit
import UniformTypeIdentifiers

/// How often running tunnels are checked again: often enough to catch a failing server within minutes,
/// rarely enough not to add noticeable traffic.
let watchInterval: TimeInterval = 10 * 60

/// Set once the window has been shown at a start, so later starts begin in the menu bar only.
let windowShownKey = "WindowShown"

/// One profile's tunnel and the state of its domain check. Main thread only.
final class ProfileRun {
    let name: String
    let tunnel: Tunnel
    var checking = false
    /// Whether a domain check has finished on the tunnel as it runs now.
    var checkFinished = false
    /// True while servers are being tested, so the tunnel's restarts don't start their own domain checks.
    var serverTesting = false
    var results = "Domain check runs when the tunnel is ready."
    /// Where the tunnel's traffic leaves, such as "203.0.113.7 · Frankfurt, DE".
    var exit: String?
    var lastChecked: Date?
    /// How many of the profile's domains failed in the last check or stored result; 0 when none, or not known yet.
    var failedCount = 0
    /// Domains that no server tried in the last switch or test loads. A failure of only these doesn't start another
    /// switch, which would try the same servers again; a pass, a new domain list or Test All Servers clears them.
    var failsOnEveryServer: Set<String> = []

    init(name: String) {
        self.name = name
        tunnel = Tunnel(profile: name)
    }

    var settings: ProfileSettings { Settings.load(name) }
    var isActive: Bool { !settings.domains.isEmpty }
}

final class Launcher: NSObject, NSApplicationDelegate, NSTextViewDelegate, NSMenuItemValidation {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 800),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
    private let editor = NSTextView()
    private let domainsLabel = NSTextField(labelWithString: "Domains")
    /// Next to the domains label: what the editor changes and what still needs a check.
    private let pendingLabel = NSTextField(labelWithString: "")
    /// Says that the running browser still has old rules. Not the status line, so other messages don't replace it.
    private let relaunchNote = NSTextField(wrappingLabelWithString: "")
    private let launch = NSButton()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let profiles = NSPopUpButton()
    private let importButton = NSButton()
    private let serversButton = NSButton()
    private let deleteButton = NSButton()
    private let tunnelStatus = NSTextField(wrappingLabelWithString: "")
    private let checkButton = NSButton()
    private let checkResults = NSTextField(wrappingLabelWithString: "")
    private let overlapNote = NSTextField(wrappingLabelWithString: "")
    private let browserPopup = NSPopUpButton()
    private let modePopup = NSPopUpButton()
    private let note = NSTextField(wrappingLabelWithString: "")
    private var browsers: [Browser] = []
    private var runs: [String: ProfileRun] = [:]
    /// The profile whose domains the editor shows.
    private var selectedName: String?
    private var busy = false
    private var quitting = false
    private var observedApp: NSRunningApplication?
    private var observedBrowser: Browser?
    private var observedMode: BrowserMode?
    private var pacServer: PACServer?
    private var rulesFetched = false
    /// The routes the browser started from here was launched with, while it runs; nil otherwise.
    private var launchedRoutes: [Route]?
    private var launchingRoutes: [Route] = []
    /// The profile whose check must finish before the launch the user asked for continues; cleared when the user does anything else.
    private var launchAfterCheck: String?
    private var serversSheet: ServersSheet?
    /// Why docker or Compose can't run tunnels; nil when they can. Launch and Test All Servers wait for it to clear.
    private(set) var dockerMissing: String?
    private var dockerChecking = false
    private var dockerCheckQueued = false
    private let dockerBanner = NSStackView()
    private let dockerBannerText = NSTextField(wrappingLabelWithString: "")
    private var watchTimer: Timer?
    /// The icon in the menu bar and its menu; SiteHop has no Dock icon.
    private var statusMenu: StatusMenu?
    /// Set when a launch was started from the menu, so a failure shows the window where the message is.
    private var launchedFromMenu = false
    /// True while the question about the browser is open at quit.
    private var askingAboutQuit = false
    /// Set for a few seconds when macOS announces a logout, restart or shutdown, so the quit that follows is not
    /// the user's. It lapses by itself in case the power-off never goes on.
    private var systemQuitUntil: Date?
    private var systemQuit: Bool { systemQuitUntil.map { $0 > Date() } ?? false }
    /// Replies once to the terminate request that waits for the tunnels; nil when no quit is waiting.
    private var replyToTerminate: (() -> Void)?
    private var systemQuitTimeoutScheduled = false
    private let timeFormat: DateFormatter = {
        let format = DateFormatter()
        format.timeStyle = .short
        return format
    }()

    /// The check area's text, coloured line by line.
    private var resultsText: String {
        get { checkResults.stringValue }
        set { checkResults.attributedStringValue = coloredLines(newValue, font: .monospacedSystemFont(ofSize: 11, weight: .regular)) }
    }

    private func run(_ name: String) -> ProfileRun {
        if let run = runs[name] { return run }
        let run = ProfileRun(name: name)
        runs[name] = run
        run.tunnel.onChange = { [weak self, weak run] _ in
            guard let self, let run, self.runs[run.name] === run else { return }
            // A restarted tunnel (new config or server) needs a new check before the browser launches.
            if !run.tunnel.isReady {
                run.checkFinished = false
                run.exit = nil
                run.failedCount = 0
            }
            self.updateLaunchEnabled()
            self.showTunnelStates()
            if run.tunnel.isReady, !run.serverTesting { self.runDomainCheck(run) }
        }
        return run
    }

    /// Runs of the profiles that have domains, in profile order.
    private var activeRuns: [ProfileRun] {
        ProfileStore.names().map(run).filter(\.isActive)
    }

    private var selectedRun: ProfileRun? { selectedName.map(run) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(systemWillPowerOff), name: NSWorkspace.willPowerOffNotification, object: nil)
        window.title = "SiteHop"
        window.isReleasedWhenClosed = false
        window.center()

        let title = NSTextField(labelWithString: "SiteHop")
        title.font = .systemFont(ofSize: 28, weight: .semibold)
        let description = NSTextField(wrappingLabelWithString: "Your browser sends each profile’s domains and their subdomains through that profile’s VPN tunnel. Other sites use your Mac’s existing route.")
        description.textColor = .secondaryLabelColor

        let profileLabel = NSTextField(labelWithString: "VPN profile")
        profileLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        profiles.target = self
        profiles.action = #selector(profileChanged)
        importButton.title = "Import…"
        importButton.bezelStyle = .rounded
        importButton.target = self
        importButton.action = #selector(chooseProfileFile)
        serversButton.title = "Servers…"
        serversButton.bezelStyle = .rounded
        serversButton.target = self
        serversButton.action = #selector(showServers)
        deleteButton.title = "Delete…"
        deleteButton.bezelStyle = .rounded
        deleteButton.target = self
        deleteButton.action = #selector(deleteProfileClicked)
        let profileRow = NSStackView(views: [profileLabel, profiles, importButton, serversButton, deleteButton])
        profileRow.alignment = .centerY
        profileRow.spacing = 10
        tunnelStatus.font = .systemFont(ofSize: 12)

        domainsLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        let scroll = NSScrollView()
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        editor.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        editor.textContainerInset = NSSize(width: 8, height: 8)
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.delegate = self
        scroll.documentView = editor
        pendingLabel.font = .systemFont(ofSize: 12)
        pendingLabel.textColor = .systemOrange
        let domainsRow = NSStackView(views: [domainsLabel, pendingLabel])
        domainsRow.alignment = .firstBaseline
        domainsRow.spacing = 10
        relaunchNote.font = .systemFont(ofSize: 12)
        relaunchNote.textColor = .systemOrange
        relaunchNote.isHidden = true
        overlapNote.font = .systemFont(ofSize: 12)
        overlapNote.textColor = .systemOrange
        overlapNote.isHidden = true

        let browserLabel = NSTextField(labelWithString: "Browser")
        browserLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        browsers = Browser.installed()
        if browsers.isEmpty {
            browserPopup.addItem(withTitle: "No Chromium browser found")
            browserPopup.isEnabled = false
        } else {
            browsers.forEach { browserPopup.addItem(withTitle: $0.name) }
            if let saved = Browser.saved, let index = browsers.firstIndex(of: saved) { browserPopup.selectItem(at: index) }
        }
        browserPopup.target = self
        browserPopup.action = #selector(browserChanged)
        modePopup.target = self
        modePopup.action = #selector(modeChanged)
        let browserRow = NSStackView(views: [browserLabel, browserPopup, modePopup])
        browserRow.alignment = .centerY
        browserRow.spacing = 10
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: 12)
        launch.bezelStyle = .rounded
        launch.keyEquivalent = "\r"
        launch.target = self
        launch.action = #selector(beginLaunch)
        status.textColor = .secondaryLabelColor
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        checkButton.title = "Check Domains"
        checkButton.bezelStyle = .rounded
        checkButton.target = self
        checkButton.action = #selector(checkDomainsClicked)
        checkResults.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        checkResults.textColor = .secondaryLabelColor
        let row = NSStackView(views: [status, checkButton, launch])
        row.distribution = .fill
        row.alignment = .centerY
        row.spacing = 12

        let installButton = NSButton(title: "How to Install", target: self, action: #selector(openRequirements))
        installButton.bezelStyle = .rounded
        let checkAgainButton = NSButton(title: "Check Again", target: self, action: #selector(checkDocker))
        checkAgainButton.bezelStyle = .rounded
        dockerBannerText.textColor = .systemOrange
        dockerBannerText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        [dockerBannerText, installButton, checkAgainButton].forEach(dockerBanner.addArrangedSubview)
        dockerBanner.alignment = .centerY
        dockerBanner.spacing = 10
        dockerBanner.isHidden = true

        let stack = NSStackView(views: [title, description, dockerBanner, profileRow, tunnelStatus, domainsRow, scroll, overlapNote,
                                        checkResults, browserRow, note, relaunchNote, row])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.setCustomSpacing(20, after: description)
        stack.setCustomSpacing(6, after: profileRow)
        stack.setCustomSpacing(20, after: tunnelStatus)
        stack.setCustomSpacing(6, after: scroll)
        stack.setCustomSpacing(8, after: note)
        stack.setCustomSpacing(20, after: relaunchNote)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        window.contentView = content
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 23),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -22),
            description.widthAnchor.constraint(equalTo: stack.widthAnchor),
            dockerBanner.widthAnchor.constraint(equalTo: stack.widthAnchor),
            profiles.widthAnchor.constraint(greaterThanOrEqualToConstant: 240),
            tunnelStatus.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 105),
            overlapNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            checkResults.widthAnchor.constraint(equalTo: stack.widthAnchor),
            browserPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 150),
            note.widthAnchor.constraint(equalTo: stack.widthAnchor),
            relaunchNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            row.widthAnchor.constraint(equalTo: stack.widthAnchor),
            launch.widthAnchor.constraint(greaterThanOrEqualToConstant: 140)
        ])
        installMenu()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(browserExited(_:)),
                                                           name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        Settings.ensure()
        reloadProfiles()
        selectProfile(ProfileStore.selected)
        statusMenu = StatusMenu(launcher: self)
        var needsWindow = false
        if let browser = browsers.first(where: { $0.runningSeparate() != nil }), let leftover = browser.runningSeparate() {
            // Its PAC server ended with the previous launcher session, so its rules no longer load.
            observedApp = leftover
            observedBrowser = browser
            observedMode = .separate
            status.stringValue = "The SiteHop \(browser.name) is running without this session’s rules. Relaunch it."
            needsWindow = true
        } else {
            status.stringValue = "Ready"
        }
        updateBrowserTexts()
        let notices = Storage.listen { [weak self] message in DispatchQueue.main.async { self?.status.stringValue = message } }
        // Keep what the status already says, such as the warning about a browser running without this session's rules.
        if !notices.isEmpty {
            status.stringValue = ([status.stringValue].filter { $0 != "Ready" } + notices).joined(separator: "\n")
            needsWindow = true
        }
        // The window opens on the first start, when there is nothing to run yet, and when it has a message to show;
        // otherwise SiteHop stays in the menu bar.
        if needsWindow || ProfileStore.names().isEmpty || !UserDefaults.standard.bool(forKey: windowShownKey) {
            UserDefaults.standard.set(true, forKey: windowShownKey)
            showWindow()
        }
        startActiveTunnels()
        // Installing docker and coming back works without a restart.
        checkDocker()
        NotificationCenter.default.addObserver(self, selector: #selector(checkDocker),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
        // Tunnels that nothing owns (after a crash or force quit) are removed, but only if the engine already runs.
        DispatchQueue.global(qos: .utility).async { cleanUpLeftoverTunnels() }
        watchTimer = Timer.scheduledTimer(withTimeInterval: watchInterval, repeats: true) { [weak self] _ in self?.watch() }
        Updates.shared.start()
    }

    // MARK: Docker

    /// Looks for docker and its Compose plugin off the main thread, and shows or hides the banner.
    @objc private func checkDocker() {
        // A request during a check runs once more afterwards, so a result from before an install can't win.
        guard !dockerChecking else { dockerCheckQueued = true; return }
        dockerChecking = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = dockerCheck()
            DispatchQueue.main.async { self?.dockerChecked(result) }
        }
    }

    private func dockerChecked(_ result: DockerCheck) {
        dockerChecking = false
        if dockerCheckQueued { dockerCheckQueued = false; checkDocker(); return }
        let problem: String?
        switch result {
        case .ok: problem = nil
        case .problem(let text): problem = text
        case .unknown: return   // The check couldn't be made; keep what the window shows.
        }
        let recovered = dockerMissing != nil && problem == nil
        dockerMissing = problem
        dockerBannerText.stringValue = problem ?? ""
        dockerBanner.isHidden = problem == nil
        updateLaunchEnabled()
        serversSheet?.setTesting(serversSheet.map { run($0.profile).checking } ?? false)
        // Tunnels that failed for want of docker start now.
        if recovered, !quitting, !busy {
            for run in activeRuns where !run.checking && !run.serverTesting {
                if case .failed = run.tunnel.state { run.tunnel.start() }
            }
        }
    }

    @objc private func openRequirements() {
        NSWorkspace.shared.open(requirementsURL)
    }

    /// Asks about automatic update checks if it is due, when the user opens the menu or the window.
    func offerUpdateChecks() {
        guard menuActionsEnabled else { return }
        Updates.shared.offerIfPending(window: window)
    }

    @objc private func checkForUpdates() { Updates.shared.checkAndTell() }

    private func installMenu() {
        let menu = NSMenu()
        let appMenuItem = NSMenuItem()
        appMenuItem.submenu = NSMenu()
        appMenuItem.submenu?.addItem(withTitle: "About SiteHop", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let updates = appMenuItem.submenu?.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        updates?.target = self
        appMenuItem.submenu?.addItem(.separator())
        appMenuItem.submenu?.addItem(withTitle: "Import OpenVPN Profile…", action: #selector(chooseProfileFile), keyEquivalent: "o")
        appMenuItem.submenu?.addItem(withTitle: "Delete Profile…", action: #selector(deleteProfileClicked), keyEquivalent: "")
        appMenuItem.submenu?.addItem(.separator())
        appMenuItem.submenu?.addItem(withTitle: "Quit SiteHop", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(appMenuItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem()
        editItem.submenu = edit
        menu.addItem(editItem)
        // Without a Dock icon the menus show only while the window is in front, but the shortcuts must work there.
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        let windowItem = NSMenuItem()
        windowItem.submenu = windowMenu
        menu.addItem(windowItem)
        NSApp.windowsMenu = windowMenu
        NSApp.mainMenu = menu
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showWindow() }
        return true
    }

    /// Logout, restart and shutdown: any question about the browser is dropped, since the quit that follows would
    /// otherwise be cancelled by it and macOS would report that SiteHop interrupted it.
    @objc private func systemWillPowerOff(_ notification: Notification) {
        systemQuitUntil = Date().addingTimeInterval(15)
        dismissQuitQuestion()
        shortenWaitForSystemQuit()
    }

    /// A quit already waiting on the tunnels (the user's) must not hold up a logout, restart or shutdown.
    private func shortenWaitForSystemQuit() {
        guard let reply = replyToTerminate, !systemQuitTimeoutScheduled else { return }
        systemQuitTimeoutScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + systemQuitTunnelTimeout, execute: reply)
    }

    private func dismissQuitQuestion() {
        guard askingAboutQuit, let sheet = window.attachedSheet else { return }
        // Ends the sheet as Cancel, which none of its choices handle.
        window.endSheet(sheet, returnCode: .cancel)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let fromSystem = currentAppleEventIsSystemQuit() || systemQuit
        if quitting {
            if fromSystem { shortenWaitForSystemQuit() }
            return .terminateLater
        }
        let browserRunning = observedApp.map { !$0.isTerminated } == true && observedBrowser != nil
        let plan = quitPlan(systemQuit: fromSystem, browserRunning: browserRunning)
        if plan == .askAboutBrowser, let app = observedApp, let browser = observedBrowser {
            askAboutBrowser(app, browser, mode: observedMode ?? .usual)
            return .terminateCancel
        }
        if fromSystem {
            systemQuitUntil = Date().addingTimeInterval(15)
            dismissQuitQuestion()
        }
        quitting = true
        watchTimer?.invalidate()
        // Keep a valid edit; an invalid one is dropped.
        _ = try? saveDomains(parseDomains(editor.string, allowEmpty: true))
        tunnelStatus.stringValue = "Stopping the tunnels…"
        tunnelStatus.textColor = .secondaryLabelColor
        var replied = false
        let reply = { [weak self] in
            guard !replied else { return }
            replied = true
            self?.replyToTerminate = nil
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        replyToTerminate = reply
        let group = DispatchGroup()
        for run in runs.values {
            group.enter()
            run.tunnel.stop { group.leave() }
        }
        group.notify(queue: .main, execute: reply)
        // A system quit can't wait on a slow engine; the next start removes any tunnel left behind.
        if plan == .stopTunnelsQuickly { shortenWaitForSystemQuit() }
        return .terminateLater
    }

    /// The browser started from here carries SiteHop's rules until it restarts: once the tunnels stop, the listed
    /// sites stop loading in it. Asks what to do with it before quitting; the usual profile is best restarted normally.
    private func askAboutBrowser(_ app: NSRunningApplication, _ browser: Browser, mode: BrowserMode) {
        let name = browser.name
        let alert = NSAlert()
        let choices: [(title: String, action: () -> Void)]
        let leave = { [weak self] in
            self?.observedApp = nil
            NSApp.terminate(nil)
        }
        switch mode {
        case .usual:
            alert.messageText = "Restart \(name) without SiteHop?"
            alert.informativeText = "\(name) is running with SiteHop’s rules. Once SiteHop quits, the listed sites stop loading there until \(name) restarts. Restarting it now brings back your tabs and leaves \(name) as it was before SiteHop."
            choices = [
                ("Restart \(name)", { [weak self] in
                    self?.status.stringValue = "Restarting \(name)…"
                    self?.quit([app]) { self?.reopenWithoutRules(browser) { self?.terminateUnlessSystemQuit() } }
                }),
                ("Quit \(name)", { [weak self] in self?.quit([app]) { self?.terminateUnlessSystemQuit() } }),
                ("Leave It Running", leave),
            ]
        case .separate:
            alert.messageText = "Quit the SiteHop \(name) too?"
            alert.informativeText = "This \(name) profile is there for SiteHop’s rules. Once SiteHop quits, the listed sites stop loading in it. Its logins stay for the next launch."
            choices = [
                ("Quit Both", { [weak self] in self?.quit([app]) { self?.terminateUnlessSystemQuit() } }),
                ("Leave It Running", leave),
            ]
        }
        choices.forEach { alert.addButton(withTitle: $0.title) }
        alert.addButton(withTitle: "Cancel")
        showWindow()
        askingAboutQuit = true
        alert.beginSheetModal(for: window) { [weak self] response in
            self?.askingAboutQuit = false
            let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            if choices.indices.contains(index) { choices[index].action() }
        }
    }

    /// Opens the browser's usual profile again without SiteHop's rules, with the tabs it had, then calls `next`.
    /// The last step of a choice in the quit question; a logout, restart or shutdown has its own quit under way.
    private func terminateUnlessSystemQuit() {
        if !systemQuit { NSApp.terminate(nil) }
    }

    private func reopenWithoutRules(_ browser: Browser, then next: @escaping () -> Void) {
        guard !systemQuit, let url = browser.url else { next(); return }
        let options = NSWorkspace.OpenConfiguration()
        options.arguments = ["--restore-last-session"]
        NSWorkspace.shared.openApplication(at: url, configuration: options) { _, _ in
            DispatchQueue.main.async(execute: next)
        }
    }

    func textDidChange(_ notification: Notification) {
        launchAfterCheck = nil
        showOverlaps()
        updatePending()
        updateDefaultButton()
    }

    /// Next to "Domains for <profile>": what the editor adds or removes before it is saved, then which domains
    /// have no result on the server in use yet. Empty when everything is saved and checked.
    private func updatePending() {
        guard let name = selectedName else { pendingLabel.stringValue = ""; return }
        do {
            let domains = try parseDomains(editor.string, allowEmpty: true)
            let saved = Settings.load(name).domains
            let change = DomainChange(from: saved, to: domains)
            if let summary = change.summary {
                pendingLabel.stringValue = summary + (change.added.isEmpty ? ", not saved yet" : ", not checked yet")
                return
            }
            let run = self.run(name)
            let waiting = run.isActive ? Pool.uncheckedDomains(name, saved).count : 0
            pendingLabel.stringValue = waiting == 0 ? ""
                : run.checking ? "checking \(waiting) domain\(waiting == 1 ? "" : "s")…"
                : "\(waiting) domain\(waiting == 1 ? "" : "s") not checked yet"
        } catch {
            pendingLabel.stringValue = "not saved: the list isn’t valid yet"
        }
    }

    /// Return does the next step: Check Domains while the list is unsaved or unchecked, otherwise Launch or Relaunch.
    private func updateDefaultButton() {
        var needsCheck = false
        if selectedName != nil {
            needsCheck = !pendingLabel.stringValue.isEmpty && !(selectedRun?.checking ?? false)
                || selectedRun.map { $0.isActive && !$0.checking && !$0.checkFinished } == true
        }
        let checkFirst = needsCheck && checkButton.isEnabled
        checkButton.keyEquivalent = checkFirst ? "\r" : ""
        launch.keyEquivalent = checkFirst ? "" : "\r"
    }

    /// The domains the browser started from here doesn't route yet, and those it still routes that are no longer listed.
    private func routeChange() -> DomainChange? {
        guard let launched = launchedRoutes, observedApp?.isTerminated == false else { return nil }
        let now = routes(Settings.active())
        let change = DomainChange(from: launched.map { "\($0.domain)@\($0.port)" }, to: now.map { "\($0.domain)@\($0.port)" })
        guard !change.isEmpty else { return nil }
        // A moved port counts as a change of that domain.
        let strip = { (items: [String]) in items.map { String($0.split(separator: "@")[0]) } }
        return DomainChange(added: strip(change.added), removed: strip(change.removed))
    }

    private func updateRelaunchNote() {
        guard let change = routeChange(), let browser = observedBrowser else {
            relaunchNote.isHidden = true
            return
        }
        var parts: [String] = []
        let onlyAdded = change.added.filter { !change.removed.contains($0) }
        let onlyRemoved = change.removed.filter { !change.added.contains($0) }
        let moved = change.added.filter { change.removed.contains($0) }
        if !onlyAdded.isEmpty { parts.append("\(listDomains(onlyAdded)) \(onlyAdded.count == 1 ? "isn’t" : "aren’t") routed yet") }
        if !onlyRemoved.isEmpty { parts.append("\(listDomains(onlyRemoved)) \(onlyRemoved.count == 1 ? "is" : "are") still routed") }
        if !moved.isEmpty { parts.append("\(listDomains(moved)) still \(moved.count == 1 ? "goes" : "go") through the old tunnel port") }
        relaunchNote.stringValue = "\(browser.name) still uses the old list: \(parts.joined(separator: "; ")). Relaunch it to apply."
        relaunchNote.isHidden = false
    }

    // MARK: Profiles

    private func reloadProfiles() {
        let names = ProfileStore.names()
        profiles.removeAllItems()
        if names.isEmpty {
            profiles.addItem(withTitle: "No profile imported")
            profiles.isEnabled = false
        } else {
            profiles.addItems(withTitles: names)
            if let selectedName { profiles.selectItem(withTitle: selectedName) }
            profiles.isEnabled = !busy
        }
    }

    /// Shows a profile's domains and check results in the window.
    private func selectProfile(_ name: String?) {
        selectedName = name
        if let name {
            ProfileStore.selected = name
            profiles.selectItem(withTitle: name)
            editor.string = Settings.load(name).domains.joined(separator: "\n")
            domainsLabel.stringValue = "Domains for \(name)"
        } else {
            editor.string = ""
            domainsLabel.stringValue = "Domains"
        }
        editor.isEditable = name != nil && !busy
        serversButton.isEnabled = name != nil && !busy
        deleteButton.isEnabled = name != nil && !busy
        showResults()
        showOverlaps()
        showTunnelStates()
        updateCheckButton()
    }

    /// Lines for the check area: each domain's stored result on the server in use, and `checking` ones as pending.
    private func storedLines(_ run: ProfileRun, _ domains: [String], checking: Set<String> = []) -> [String] {
        let pool = Pool.load(run.name)
        let server = pool.servers.first { $0.address == pool.current }
        return domains.map { domain in
            if checking.contains(domain) { return "◌ \(domain): checking…" }
            guard let result = server?.results[domain] else { return "… \(domain): not checked yet" }
            let when = timeFormat.string(from: result.at)
            return result.ok ? "✓ \(domain): loads through the tunnel (checked \(when))"
                : "✗ \(domain): didn’t load through the tunnel (checked \(when))"
        }
    }

    /// Saves the editor's domains for the selected profile and starts or stops its tunnel to match.
    /// Returns false, after showing why, when the list is invalid.
    @discardableResult
    private func applyEditor() -> Bool {
        do {
            try saveDomains(parseDomains(editor.string, allowEmpty: true))
            return true
        } catch {
            resultsText = error.localizedDescription
            return false
        }
    }

    private func saveDomains(_ domains: [String]) throws {
        guard let name = selectedName else { return }
        var settings = Settings.load(name)
        guard settings.domains != domains else { return }
        settings.domains = domains
        try Settings.save(settings, name)
        // Results are kept per domain: removed domains lose theirs, the others still stand, and only new ones need a check.
        Pool.pruneResults(name, keeping: domains)
        let run = self.run(name)
        run.failsOnEveryServer.formIntersection(domains)
        if !domains.isEmpty, !Pool.uncheckedDomains(name, domains).isEmpty {
            run.checkFinished = false
        }
        if !run.checking { run.failedCount = storedLines(run, domains).filter { $0.hasPrefix("✗") }.count }
        if !quitting {
            if !run.checking, run.isActive, run.tunnel.isReady { show(run, storedLines(run, domains)) }
            startActiveTunnels()
            updatePending()
            updateBrowserTexts()
            // New domains on a running tunnel are checked at once, so "checking" is what the menu bar shows, not a wait
            // for the next 10-minute check. A launch waiting for them (`launchAfterCheck`) joins this check.
            if run.isActive, run.tunnel.isReady, !run.checking, !run.serverTesting, !run.checkFinished {
                runDomainCheck(run, full: false)
            }
        }
    }

    /// Starts the tunnels of profiles that have domains and stops those of profiles that have none.
    private func startActiveTunnels() {
        for name in ProfileStore.names() {
            let run = self.run(name)
            switch (run.isActive, run.tunnel.state) {
            case (true, .idle):
                run.tunnel.start()
            case (false, .starting), (false, .ready), (false, .failed):
                run.tunnel.stop {}
                run.checking = false
                run.checkFinished = false
                run.exit = nil
                run.failedCount = 0
                run.results = ""
            default:
                break
            }
        }
        showResults()
        showTunnelStates()
        updateLaunchEnabled()
    }

    /// One line per profile: its tunnel, port, server and exit.
    private func showTunnelStates() {
        statusMenu?.refresh()
        guard !quitting else { return }
        let names = ProfileStore.names()
        guard !names.isEmpty else {
            tunnelStatus.attributedStringValue = NSAttributedString(
                string: "Import an OpenVPN profile (.ovpn or .zip) to create a tunnel.",
                attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 12)])
            return
        }
        let text = NSMutableAttributedString()
        for (index, name) in names.enumerated() {
            let run = self.run(name)
            let port = run.settings.port
            let line: String
            let color: NSColor
            if !run.isActive {
                line = "○ \(name): off, no domains"
                color = .tertiaryLabelColor
            } else {
                switch run.tunnel.state {
                case .idle:
                    line = "○ \(name): stopped"
                    color = .secondaryLabelColor
                case .starting:
                    line = run.tunnel.note.map { "◌ \(name): \($0)" }
                        ?? "◌ \(name): \(run.serverTesting ? "testing servers" : "starting") on port \(port)…"
                    color = .secondaryLabelColor
                case .ready:
                    var parts = ["● \(name): ready on port \(port)"]
                    if let server = Pool.load(name).current { parts.append("server \(server)") }
                    parts.append("exit " + (run.exit ?? "…"))
                    if let checked = run.lastChecked { parts.append("checked \(timeFormat.string(from: checked))") }
                    line = parts.joined(separator: " · ")
                    color = run.checkFinished && run.failedCount == 0 ? .systemGreen
                        : run.failedCount > 0 && !run.checking ? .systemOrange : .secondaryLabelColor
                case .failed(let message):
                    line = "✗ \(name): \(message)"
                    color = .systemRed
                }
            }
            let weight: NSFont.Weight = name == selectedName ? .semibold : .regular
            text.append(NSAttributedString(string: (index == 0 ? "" : "\n") + line,
                                           attributes: [.foregroundColor: color, .font: NSFont.systemFont(ofSize: 12, weight: weight)]))
        }
        tunnelStatus.attributedStringValue = text
    }

    private func showResults() {
        guard let run = selectedRun else {
            resultsText = ""
            return
        }
        resultsText = run.isActive || !run.results.isEmpty ? run.results
            : "This profile is off. Add domains above and click Check Domains to start its tunnel."
    }

    private func show(_ run: ProfileRun, _ lines: [String]) {
        run.results = lines.joined(separator: "\n")
        if run.name == selectedName { resultsText = run.results }
        showTunnelStates()
    }

    /// Warns about domains that another profile lists too. The first profile in the list carries them.
    private func showOverlaps() {
        guard let name = selectedName, let domains = try? parseDomains(editor.string, allowEmpty: true) else {
            overlapNote.isHidden = true
            return
        }
        let all = Settings.all().map { $0.name == name ? ($0.name, ProfileSettings(domains: domains, port: $0.settings.port)) : $0 }
        let mine = overlaps(all).filter { $0.profiles.contains(name) }
        guard !mine.isEmpty else {
            overlapNote.isHidden = true
            return
        }
        var lines = mine.prefix(4).map { overlap -> String in
            let others = overlap.profiles.filter { $0 != name }.map { "“\($0)”" }.joined(separator: ", ")
            let owner = overlap.profiles[0] == name ? "this profile" : "“\(overlap.profiles[0])”"
            return "⚠ \(overlap.domain) is also in \(others). It goes through \(owner), which comes first."
        }
        if mine.count > 4 { lines.append("⚠ \(mine.count - 4) more domains are in other profiles too.") }
        overlapNote.stringValue = lines.joined(separator: "\n")
        overlapNote.isHidden = false
    }

    @objc private func profileChanged() {
        launchAfterCheck = nil
        guard let name = profiles.titleOfSelectedItem, ProfileStore.names().contains(name), name != selectedName else { return }
        guard applyEditor() else {
            if let selectedName { profiles.selectItem(withTitle: selectedName) }
            return
        }
        selectProfile(name)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(deleteProfileClicked) ? selectedName != nil && !busy : true
    }

    /// Asks, then stops the selected profile's tunnel, removes its tunnel project and its folder, and refreshes the window.
    @objc private func deleteProfileClicked() {
        guard !busy, let name = selectedName else { return }
        guard canDelete(name) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete the profile “\(name)”?"
        alert.informativeText = "This stops its tunnel and removes its credentials, domains and server list from this Mac. To use it again, import it again."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            // Things may have started while the sheet was open.
            guard !self.busy, self.canDelete(name) else { return }
            self.deleteProfile(name)
        }
    }

    /// False, after saying why, while the profile's domain check or server test runs.
    private func canDelete(_ name: String) -> Bool {
        let run = self.run(name)
        guard !run.checking, !run.serverTesting else {
            showError("“\(name)” is busy", SetupError("Wait for its domain check or server test to finish, then delete it."))
            return false
        }
        return true
    }

    private func deleteProfile(_ name: String) {
        if launchAfterCheck == name { launchAfterCheck = nil }
        setBusy(true)
        status.stringValue = "Deleting “\(name)”…"
        let run = self.run(name)
        run.tunnel.onChange = nil
        let port = run.settings.port
        run.tunnel.stop {
            DispatchQueue.global(qos: .userInitiated).async {
                let outcome = Result { try ProfileStore.delete(name) }
                DispatchQueue.main.async {
                    self.runs[name] = nil
                    self.setBusy(false)
                    switch outcome {
                    case .success(let warning):
                        // A browser launched earlier still routes this profile's domains to its port, so keep the port
                        // from a profile imported before the next launch.
                        if self.pacServer != nil { Settings.reservedPorts.insert(port) }
                        self.reloadProfiles()
                        self.selectProfile(ProfileStore.names().first)
                        var message = "Deleted “\(name)”."
                        if let warning { message += " Its tunnel was not removed: \(warning)" }
                        if self.pacServer != nil { message += " Relaunch the browser: it keeps the old rules until then." }
                        self.status.stringValue = message
                    case .failure(let error):
                        self.reloadProfiles()
                        self.selectProfile(ProfileStore.names().contains(name) ? name : ProfileStore.names().first)
                        self.status.stringValue = "Ready"
                        self.showError("The profile can’t be deleted", error)
                        self.startActiveTunnels()
                    }
                }
            }
        }
    }

    @objc private func chooseProfileFile() {
        guard !busy, applyEditor() else { return }
        let panel = NSOpenPanel()
        panel.message = "Choose an OpenVPN profile (.ovpn), or a .zip that contains one with its certificate files."
        panel.allowedContentTypes = ["ovpn", "conf", "zip"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            DispatchQueue.main.async { self.prepareImport(from: url) }
        }
    }

    private func prepareImport(from url: URL) {
        do {
            let source = try ProfileSource(url: url)
            askForImportDetails(source: source)
        } catch {
            showError("The profile can’t be imported", error)
        }
    }

    private func askForImportDetails(source: ProfileSource) {
        let alert = NSAlert()
        alert.messageText = "Import OpenVPN profile"
        alert.informativeText = "SiteHop keeps the profile and credentials in your Library folder, readable only by you. Each profile gets its own tunnel and domain list."
        alert.addButton(withTitle: "Import")
        alert.addButton(withTitle: "Cancel")

        let choice = NSPopUpButton()
        source.profiles.forEach { choice.addItem(withTitle: source.label(for: $0)) }
        let name = NSTextField(string: source.suggestedName(for: source.profiles[0]))
        let user = NSTextField(string: "")
        let password = NSSecureTextField(string: "")
        user.placeholderString = "If the profile needs one"
        password.placeholderString = "If the profile needs one"
        user.contentType = .username
        password.contentType = .password
        let chooser = ImportChoice(source: source, name: name)
        choice.target = chooser
        choice.action = #selector(ImportChoice.changed(_:))

        var rows: [[NSView]] = []
        if source.profiles.count > 1 { rows.append([NSTextField(labelWithString: "Profile in zip"), choice]) }
        rows += [[NSTextField(labelWithString: "Name"), name],
                 [NSTextField(labelWithString: "Username"), user],
                 [NSTextField(labelWithString: "Password"), password]]
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        for field in [name, user, password, choice] as [NSView] {
            field.widthAnchor.constraint(equalToConstant: 240).isActive = true
        }
        grid.frame = NSRect(origin: .zero, size: grid.fittingSize)
        alert.accessoryView = grid
        alert.window.initialFirstResponder = user

        alert.beginSheetModal(for: window) { [weak self] response in
            withExtendedLifetime(chooser) {}
            guard response == .alertFirstButtonReturn, let self else { return }
            let profileURL = source.profiles[max(0, choice.indexOfSelectedItem)]
            let request = (name: name.stringValue.trimmingCharacters(in: .whitespaces),
                           user: user.stringValue, password: password.stringValue)
            DispatchQueue.main.async { self.finishImport(source: source, profile: profileURL, request: request) }
        }
    }

    private func finishImport(source: ProfileSource, profile url: URL,
                              request: (name: String, user: String, password: String), replace: Bool = false) {
        do {
            let converted = try convertProfile(at: url, within: source.root)
            let name = ProfileStore.cleanName(request.name)
            if !replace && ProfileStore.names().contains(name) {
                let alert = NSAlert()
                alert.messageText = "Replace “\(name)”?"
                alert.informativeText = "A profile with this name exists. Importing replaces its configuration and credentials, and keeps its domains."
                alert.addButton(withTitle: "Replace")
                alert.addButton(withTitle: "Cancel")
                alert.beginSheetModal(for: window) { [weak self] response in
                    guard response == .alertFirstButtonReturn else { return }
                    DispatchQueue.main.async { self?.finishImport(source: source, profile: url, request: request, replace: true) }
                }
                return
            }
            try ProfileStore.save(converted, as: name, user: request.user, password: request.password)
            Settings.ensure()
            reloadProfiles()
            selectProfile(name)
            // A replaced profile's tunnel restarts with the new configuration.
            let run = self.run(name)
            if run.isActive, !run.tunnel.isIdle { run.tunnel.start() }
            startActiveTunnels()
            if !run.isActive { window.makeFirstResponder(editor) }
        } catch {
            showError("The profile can’t be imported", error)
        }
    }

    private func showError(_ title: String, _ error: Error) {
        showWindow()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.beginSheetModal(for: window)
    }

    // MARK: Domain check

    @objc private func checkDomainsClicked() {
        launchAfterCheck = nil
        guard applyEditor(), let run = selectedRun else { return }
        guard run.isActive else { showResults(); return }
        runDomainCheck(run, full: false)
    }

    /// Confirms a profile's tunnel and domains work before the browser is involved. When a domain fails and
    /// switching is allowed, tries the profile's other ticked servers and shows each step, then checks again.
    /// A `watch` check keeps the shown results until it ends, and doesn't switch when the failing sites
    /// don't answer over the normal route either, because then the site is down rather than the server.
    /// Unless `full`, only the domains without a result on the server in use are checked; the others keep theirs.
    /// With nothing new to check, everything is checked again.
    private func runDomainCheck(_ run: ProfileRun, allowSwitch: Bool = true, note: String? = nil, watch: Bool = false,
                                full: Bool = true) {
        guard !run.checking || note != nil, run.isActive else { return }
        let domains = run.settings.domains
        // What to check if the tunnel stays as it is now: only the new domains, unless a full check was asked for.
        func targetsNow() -> [String] {
            guard !full else { return domains }
            let pending = Pool.uncheckedDomains(run.name, domains)
            return pending.isEmpty ? domains : pending
        }
        var targets = targetsNow()
        // A tunnel that wasn't ready, or that moves to another server meanwhile, needs the whole list checked.
        let wasReady = run.tunnel.isReady
        let serverAtRequest = Pool.load(run.name).current
        setChecking(run, true)
        let header = note.map { [$0] } ?? []
        if !watch { show(run, header + ["Waiting for the tunnel…"] + storedLines(run, domains, checking: Set(targets))) }
        run.tunnel.whenReady { [weak self, weak run] failure in
            guard let self, let run, self.runs[run.name] === run else { return }
            if let failure {
                self.setChecking(run, false)
                self.show(run, header + ["Can’t check domains: \(failure)"])
                return
            }
            if !full, !wasReady || Pool.load(run.name).current != serverAtRequest { targets = domains }
            if !watch {
                self.show(run, header + ["Checking \(targets.count) domain\(targets.count == 1 ? "" : "s") through the tunnel…"]
                          + self.storedLines(run, domains, checking: Set(targets)))
            }
            checkDomains(targets, port: run.settings.port) { report in
                DispatchQueue.main.async {
                    guard self.runs[run.name] === run else { return }
                    run.lastChecked = Date()
                    self.refreshExit(run)
                    self.recordCheck(run, domains: targets, failed: report.failed)
                    let stamp = watch ? ["Checked again at \(self.timeFormat.string(from: Date()))."] : []
                    // Domains checked now show the full report line; the others show their stored result.
                    let fresh = Dictionary(zip(targets, report.lines), uniquingKeysWith: { first, _ in first })
                    let stored = self.storedLines(run, domains)
                    let lines = zip(domains, stored).map { fresh[$0] ?? $1 }
                    let failedCount = lines.filter { $0.hasPrefix("✗") }.count
                    run.failedCount = failedCount
                    let unchecked = lines.filter { $0.hasPrefix("…") }.count
                    let summary = failedCount > 0 ? "\(failedCount) of \(domains.count) domains don’t load through the tunnel."
                        : unchecked > 0 ? "\(unchecked) of \(domains.count) domains haven’t been checked yet."
                        : "All \(domains.count) domains load through the tunnel."
                    var shown = header + stamp + [summary] + lines
                    run.failsOnEveryServer.subtract(targets.filter { !report.failed.contains($0) })
                    let notDown = watch ? report.failed.filter { !report.downEverywhere.contains($0) } : report.failed
                    let serverFailures = notDown.filter { !run.failsOnEveryServer.contains($0) }
                    guard !serverFailures.isEmpty, allowSwitch else {
                        if allowSwitch, !notDown.isEmpty, serverFailures.isEmpty {
                            let names = notDown.joined(separator: ", ")
                            shown.append("⚠ \(names) didn’t load on any server tried, so the server stays. "
                                         + "Test All Servers… in Servers… tries every one.")
                        } else if !report.failed.isEmpty, notDown.isEmpty {
                            shown.append("⚠ These sites don’t answer over your normal route either, so they may be down. The server stays.")
                        }
                        self.setChecking(run, false)
                        self.show(run, shown)
                        return
                    }
                    self.switchServer(run, domains: domains, failed: report.failed, shown: shown)
                }
            }
        }
    }

    private func refreshExit(_ run: ProfileRun) {
        let port = run.settings.port
        fetchExit(port: port) { [weak self, weak run] exit in
            DispatchQueue.main.async {
                guard let self, let run, self.runs[run.name] === run, run.tunnel.isReady else { return }
                run.exit = exit ?? "unknown"
                self.showTunnelStates()
            }
        }
    }

    /// Stores the window's check as the current server's result for the domains it covered.
    private func recordCheck(_ run: ProfileRun, domains: [String], failed: [String]) {
        try? Pool.update(run.name) { pool in
            guard let index = pool.servers.firstIndex(where: { $0.address == pool.current }) else { return }
            pool.servers[index].record(domains: domains, failed: failed)
        }
        serversSheet?.reload()
    }

    /// Switch Server in the menu: leaves the server in use for the next ticked one that loads every domain.
    func switchServerNow(_ name: String) {
        guard ProfileStore.names().contains(name) else { return }
        let run = self.run(name)
        guard menuActionsEnabled, run.isActive, !run.checking, !run.serverTesting, !busy, dockerMissing == nil else { return }
        let domains = run.settings.domains
        guard !Pool.alternatives(Pool.load(name), domains: domains).isEmpty else {
            // Nothing to switch to: say so without touching the state of the check.
            show(run, [run.results, "No other ticked server to try. Open Servers… to test or tick more."].filter { !$0.isEmpty })
            return
        }
        setChecking(run, true)
        switchServer(run, domains: run.settings.domains, failed: [], shown: [])
    }

    /// With no `failed` domains, the switch was asked for rather than caused by a failure.
    private func switchServer(_ run: ProfileRun, domains: [String], failed: [String], shown: [String]) {
        let pool = Pool.load(run.name)
        let from = pool.current ?? "the current server"
        let candidates = Array(Pool.alternatives(pool, domains: domains).prefix(serversTriedPerSwitch))
        // Each server takes a tunnel restart and a domain check, so a switch tries only the best few.
        var failingEverywhere = Set(failed)
        var triedWithResult = 0
        let reason = failed.isEmpty ? "you asked to switch away from server \(from)."
            : "\(failed.joined(separator: ", ")) \(failed.count == 1 ? "fails" : "fail") on server \(from)."
        guard !candidates.isEmpty else {
            setChecking(run, false)
            show(run, shown + ["No other ticked server to try. Open Servers… to test or tick more."])
            return
        }
        let lead = failed.isEmpty ? "" : "✗ \(reason) "
        var log = [failed.isEmpty ? "Switching away from server \(from)…" : "✗ \(reason) Switching servers…"]
        show(run, log)
        run.serverTesting = true
        showTunnelStates()
        run.tunnel.testServers(candidates.map(\.address), domains: domains, stopAtFirstPass: true, tickReachable: false,
                               progress: { [weak self, weak run] index, address, result in
            guard let self, let run, self.runs[run.name] === run else { return }
            if let result {
                let failedHere = result.error.map { _ in "tunnel didn’t start" }
                    ?? (result.failed(in: domains).isEmpty ? nil : result.failed(in: domains).joined(separator: ", ") + " failed")
                log[log.count - 1] = failedHere.map { "✗ \(address): \($0)" } ?? "✓ \(address): every domain loads"
                if result.error == nil {
                    triedWithResult += 1
                    failingEverywhere.formIntersection(result.failed(in: domains))
                }
            } else {
                log.append("Trying server \(address) (\(index + 1) of \(candidates.count))…")
            }
            self.show(run, log)
            self.serversSheet?.reload()
        }, completion: { [weak self, weak run] passed, failure in
            guard let self, let run, self.runs[run.name] === run else { return }
            run.serverTesting = false
            self.showTunnelStates()
            self.serversSheet?.reload()
            let current = Pool.load(run.name).current ?? "?"
            let note: String
            if let failure {
                note = "\(lead)No ticked server worked, and the tunnel didn’t restart: \(failure)"
            } else if let passed {
                note = "Switched from server \(from) to \(passed.address) because \(reason.prefix(1).lowercased() + reason.dropFirst())"
            } else {
                note = "\(lead)None of the \(candidates.count) ticked server\(candidates.count == 1 ? "" : "s") tried loads every domain; "
                    + "using \(current). Test All Servers… in Servers… tries every one."
                if triedWithResult > 0 { run.failsOnEveryServer.formUnion(failingEverywhere) }
            }
            self.runDomainCheck(run, allowSwitch: false, note: note)
        })
    }

    private func setChecking(_ run: ProfileRun, _ value: Bool) {
        run.checking = value
        // Switching servers ends with a second check, so the first one isn't the finished one.
        if !value && !run.serverTesting { run.checkFinished = true }
        updateCheckButton()
        if let sheet = serversSheet { sheet.setTesting(self.run(sheet.profile).checking) }
        updateLaunchEnabled()
        showTunnelStates()
        // A launch that waited for this check goes ahead once every domain passes.
        if !value, !run.serverTesting, launchAfterCheck == run.name {
            launchAfterCheck = nil
            let pool = Pool.load(run.name)
            let domains = run.settings.domains
            if pool.servers.first(where: { $0.address == pool.current })?.reachable(for: domains) == true, !quitting {
                DispatchQueue.main.async { [weak self] in self?.beginLaunch() }
            } else {
                endMenuLaunchWithoutLaunching()
            }
        }
    }

    private func updateCheckButton() {
        checkButton.isEnabled = selectedName != nil && selectedRun?.checking != true
        updatePending()
        updateDefaultButton()
    }

    /// Launch waits until every running tunnel has finished its domain check, so the browser starts on checked tunnels.
    private func updateLaunchEnabled() {
        let active = activeRuns
        launch.isEnabled = !busy && !quitting && selectedBrowser != nil && !active.isEmpty && dockerMissing == nil
            && active.allSatisfy { !$0.checking && $0.checkFinished }
        launch.toolTip = launch.isEnabled ? nil
            : dockerMissing != nil ? "Needs a Docker engine with its command line tool. See the message above."
            : active.isEmpty ? "Add domains to a profile first." : "Available once every domain check has finished."
        updateDefaultButton()
    }

    /// Checks every running tunnel again, and restarts a failed one. Runs every `watchInterval`.
    private func watch() {
        guard !busy, !quitting else { return }
        for run in activeRuns where !run.checking && !run.serverTesting {
            switch run.tunnel.state {
            case .ready: runDomainCheck(run, watch: true)
            case .failed: run.tunnel.start()
            default: break
            }
        }
    }

    // MARK: Menu bar

    /// How a profile's tunnel is doing, with the words the menu shows for it.
    private func health(_ run: ProfileRun) -> (ProfileHealth, String) {
        guard run.isActive else { return (.off, "off, no domains") }
        switch run.tunnel.state {
        case .idle: return (.stopped, "stopped")
        case .failed: return (.failing, "tunnel failed")
        case .starting:
            return (.working, run.serverTesting ? "switching servers…" : "starting…")
        case .ready:
            if run.serverTesting { return (.working, "switching servers…") }
            if run.checking { return (.working, "checking domains…") }
            let failures = run.failedCount
            if failures > 0 { return (.failing, "\(failures) domain\(failures == 1 ? "" : "s") fail") }
            return run.checkFinished ? (.ok, "all domains load") : (.working, "waiting for the check…")
        }
    }

    /// Every profile as the menu shows it, in profile order.
    func statusProfiles() -> [StatusProfile] {
        ProfileStore.names().map { name in
            let run = self.run(name)
            let (state, text) = health(run)
            let running = state != .off && state != .stopped
            // The exit reads "203.0.113.7 · Frankfurt, DE"; the menu shows the place.
            let place = run.tunnel.isReady ? run.exit?.components(separatedBy: " · ").last : nil
            let idle = !run.checking && !run.serverTesting && !busy && menuActionsEnabled
            let hasAlternative = !Pool.alternatives(Pool.load(name), domains: run.settings.domains).isEmpty
            return StatusProfile(name: name, health: state, state: text, exitPlace: place == "unknown" ? nil : place,
                                 server: running ? Pool.load(name).current : nil,
                                 canCheck: running && idle, canSwitch: running && idle && dockerMissing == nil && hasAlternative)
        }
    }

    var statusLaunchTitle: String { launch.title }
    var statusLaunchEnabled: Bool { launch.isEnabled && menuActionsEnabled }

    /// False while quitting, and while the question about the browser is open, so the menu can't start anything meanwhile.
    var menuActionsEnabled: Bool { !quitting && !askingAboutQuit }

    /// Brings the window to the front, also from the menu bar.
    func showWindow() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self] in self?.offerUpdateChecks() }
    }

    /// Whether the editor holds something other than the saved list; the menu then sends you to the window to decide.
    private var editorHasUnsavedEdit: Bool {
        guard let name = selectedName else { return false }
        guard let domains = try? parseDomains(editor.string, allowEmpty: true) else { return true }
        return domains != Settings.load(name).domains
    }

    /// Check Domains in the menu: every profile whose tunnel runs, with the list as saved.
    func checkAllDomains() {
        guard menuActionsEnabled else { return }
        if editorHasUnsavedEdit { showWindow(); return }
        launchAfterCheck = nil
        for run in activeRuns where !run.checking && !run.serverTesting && !run.tunnel.isIdle {
            runDomainCheck(run, full: false)
        }
    }

    /// Launch or Relaunch Browser in the menu: the same as the window's button.
    func launchFromMenu() {
        guard menuActionsEnabled, launch.isEnabled else { return }
        if editorHasUnsavedEdit { showWindow(); return }
        launchedFromMenu = true
        beginLaunch()
        // A launch that went ahead ends in `finish`, and one that waits for a check is settled in `setChecking`.
        // Anything else ended early, and its message is in the window.
        if !busy && launchAfterCheck == nil { endMenuLaunchWithoutLaunching() }
    }

    private func endMenuLaunchWithoutLaunching() {
        guard launchedFromMenu else { return }
        launchedFromMenu = false
        showWindow()
    }

    // MARK: Servers

    @objc private func showServers() {
        guard let profile = selectedName else {
            showError("No VPN profile", SetupError("Import an OpenVPN profile first."))
            return
        }
        let sheet = ServersSheet(profile: profile, launcher: self)
        serversSheet = sheet
        window.beginSheet(sheet.panel) { [weak self] _ in self?.serversSheet = nil }
        sheet.reload()
        sheet.setTesting(run(profile).checking)
        DispatchQueue.global().async {
            _ = try? Pool.refresh(profile)
            DispatchQueue.main.async { sheet.reload() }
        }
    }

    /// Tests every server of the profile, ticks those that load every domain, and settles on one of them.
    /// With `onlyUnchecked`, each server is tested only on domains it has no recent result for.
    func testAllServers(profile: String, onlyUnchecked: Bool = false, progress: @escaping (String) -> Void,
                                    completion: @escaping (String) -> Void) {
        if profile == selectedName, !applyEditor() { return }
        let run = self.run(profile)
        guard !run.checking, dockerMissing == nil else { return }
        let domains = run.settings.domains
        guard !domains.isEmpty else { completion("Add domains to this profile first."); return }
        let addresses = Pool.load(profile).servers.map(\.address)
        guard !addresses.isEmpty else { completion("The server list is empty."); return }
        run.serverTesting = true
        setChecking(run, true)
        show(run, ["Testing \(addresses.count) servers…"])
        run.tunnel.testServers(addresses, domains: domains, stopAtFirstPass: false, tickReachable: true,
                               onlyUnchecked: onlyUnchecked,
                               progress: { [weak self, weak run] index, address, result in
            let text = result == nil ? "Testing server \(index + 1) of \(addresses.count): \(address)…"
                                     : "Tested server \(index + 1) of \(addresses.count): \(address)"
            if let self, let run, self.runs[run.name] === run { self.show(run, [text]) }
            progress(text)
        }, completion: { [weak self, weak run] _, failure in
            guard let self, let run, self.runs[run.name] === run else { return }
            run.serverTesting = false
            self.setChecking(run, false)
            let pool = Pool.load(profile)
            let passing = pool.servers.filter { $0.reachable(for: domains) == true }.count
            let tested = pool.servers.filter { $0.error == nil && !$0.results.isEmpty }
            run.failsOnEveryServer = tested.isEmpty ? []
                : Set(domains.filter { domain in tested.allSatisfy { $0.results[domain]?.ok == false } })
            let summary: String
            if let failure {
                summary = "Testing finished, but the tunnel didn’t restart: \(failure)"
            } else if passing == 0 {
                summary = "No server loads every domain, so the ticks are unchanged."
            } else {
                summary = "\(passing) of \(addresses.count) servers load every domain and are ticked. The tunnel uses \(pool.current ?? "?")."
            }
            completion(summary)
            self.runDomainCheck(run, allowSwitch: false, note: summary)
        })
    }

    /// Restarts the tunnel after the ticks changed, if its server is no longer ticked.
    func serversChanged(profile: String) {
        let run = self.run(profile)
        guard run.isActive else { return }
        let pool = Pool.load(profile)
        if pool.servers.first(where: { $0.address == pool.current })?.enabled != true { run.tunnel.start() }
    }

    // MARK: Browser

    private var selectedBrowser: Browser? {
        browsers.indices.contains(browserPopup.indexOfSelectedItem) ? browsers[browserPopup.indexOfSelectedItem] : nil
    }

    private var selectedMode: BrowserMode { BrowserMode.allCases[max(0, modePopup.indexOfSelectedItem)] }

    @objc private func browserChanged() {
        if let browser = selectedBrowser { UserDefaults.standard.set(browser.id, forKey: browserKey) }
        updateBrowserTexts()
    }

    @objc private func modeChanged() {
        UserDefaults.standard.set(selectedMode.rawValue, forKey: browserModeKey)
        updateBrowserTexts()
    }

    private func updateBrowserTexts() {
        let mode = modePopup.numberOfItems == 0 ? BrowserMode.saved : selectedMode
        modePopup.removeAllItems()
        guard let browser = selectedBrowser else {
            modePopup.isEnabled = false
            note.stringValue = "Install a Chromium-based browser, such as Google Chrome, Microsoft Edge, Brave or Vivaldi."
            launch.title = "Launch Browser"
            updateRelaunchNote()
            updateLaunchEnabled()
            return
        }
        BrowserMode.allCases.forEach { modePopup.addItem(withTitle: $0.title(browser)) }
        modePopup.selectItem(at: BrowserMode.allCases.firstIndex(of: mode) ?? 0)
        modePopup.isEnabled = !busy
        switch mode {
        case .usual:
            note.stringValue = "Launching quits \(browser.name) and reopens it with your tabs, logins and the rules. Turn off any other proxy extension there. Keep the launcher running while you browse; quitting it stops the tunnels."
        case .separate:
            note.stringValue = "The SiteHop \(browser.name) runs next to your usual one with its own logins, bookmarks and extensions. Sign in to these sites there once and it stays signed in. Keep the launcher running while you browse; quitting it stops the tunnels."
        }
        let running = observedApp?.isTerminated == false && observedBrowser == browser && observedMode == mode
            || (mode == .usual && !browser.runningUsual().isEmpty)
        let applies = routeChange() != nil && observedBrowser == browser && observedMode == mode
        launch.title = applies ? "Relaunch \(browser.name) to Apply" : running ? "Relaunch \(browser.name)" : "Launch \(browser.name)"
        updateRelaunchNote()
        updateLaunchEnabled()
    }

    @objc private func browserExited(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              browsers.contains(where: { $0.id == app.bundleIdentifier }) else { return }
        defer { updateBrowserTexts() }
        guard let observed = observedApp, app.processIdentifier == observed.processIdentifier else { return }
        let name = observedBrowser?.name ?? "The browser"
        observedApp = nil
        observedBrowser = nil
        observedMode = nil
        launchedRoutes = nil
        if !busy {
            pacServer = nil
            status.stringValue = "\(name) closed."
        }
    }

    /// Asks each app to quit and calls `next` once all have, or reports that they didn't.
    private func quit(_ apps: [NSRunningApplication], then next: @escaping () -> Void) {
        let pending = apps.filter { !$0.isTerminated }
        pending.forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(20)
        func poll() {
            if pending.allSatisfy(\.isTerminated) { next(); return }
            guard Date() < deadline else {
                finish("The browser didn’t quit. Close its windows, or quit it with ⌘Q, and try again.")
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: poll)
        }
        poll()
    }

    private func setBusy(_ value: Bool) {
        busy = value
        updateLaunchEnabled()
        editor.isEditable = !value && selectedName != nil
        importButton.isEnabled = !value
        browserPopup.isEnabled = !value && !browsers.isEmpty
        modePopup.isEnabled = !value && selectedBrowser != nil
        serversButton.isEnabled = !value && selectedName != nil
        deleteButton.isEnabled = !value && selectedName != nil
        profiles.isEnabled = !value && !ProfileStore.names().isEmpty
    }

    /// Calls back once every tunnel is ready, or with the first failure.
    private func whenAllReady(_ runs: [ProfileRun], completion: @escaping (String?) -> Void) {
        var remaining = runs.count
        var failure: String?
        for run in runs {
            run.tunnel.whenReady { error in
                if let error, failure == nil { failure = "\(run.name): \(error)" }
                remaining -= 1
                if remaining == 0 { completion(failure) }
            }
        }
    }

    @objc private func beginLaunch() {
        guard !busy, dockerMissing == nil, let browser = selectedBrowser else { return }
        do {
            guard applyEditor() else { return }
            let active = Settings.active()
            guard !active.isEmpty else { throw SetupError("Add domains to at least one profile.") }
            let launching = routes(active)
            let script = try makePAC(routes: launching)
            guard let app = browser.url else { throw SetupError("\(browser.name) is unavailable.") }
            // New or unchecked domains get their check first, so the browser doesn't start with rules that fail.
            if let run = selectedRun, run.isActive, !run.checkFinished {
                status.stringValue = "Checking the changed domains first; the browser launches when they pass."
                launchAfterCheck = run.name
                runDomainCheck(run, full: false)
                return
            }
            let mode = selectedMode
            launchingRoutes = launching
            setBusy(true)
            status.stringValue = "Waiting for the tunnels…"
            whenAllReady(active.map { run($0.name) }) { [weak self] failure in
                guard let self else { return }
                if let failure { self.finish(failure); return }
                // Browsers apply proxy arguments only at startup, so the instance for this mode must quit first.
                // A browser started earlier from here quits too: its rules end with this launch.
                var toQuit = mode == .usual ? browser.runningUsual() : [browser.runningSeparate()].compactMap { $0 }
                if let observed = self.observedApp, !observed.isTerminated,
                   !toQuit.contains(where: { $0.processIdentifier == observed.processIdentifier }) {
                    toQuit.append(observed)
                }
                guard !toQuit.isEmpty else {
                    self.openBrowser(browser, at: app, mode: mode, script: script)
                    return
                }
                self.status.stringValue = "Quitting \(browser.name)…"
                self.quit(toQuit) {
                    self.openBrowser(browser, at: app, mode: mode, script: script)
                }
            }
        } catch {
            finish(error.localizedDescription)
        }
    }

    /// Serves the PAC, then launches the browser with it.
    private func openBrowser(_ browser: Browser, at app: URL, mode: BrowserMode, script: String) {
        pacServer = nil
        do {
            rulesFetched = false
            let server = try PACServer(script: script) { [weak self] in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.rulesFetched = true
                    if self.observedApp != nil { self.status.stringValue = "\(browser.name) loaded the proxy rules." }
                }
            }
            pacServer = server
            Settings.reservedPorts = []
            server.start { [weak self] result in
                DispatchQueue.main.async {
                    guard let self else { return }
                    switch result {
                    case .success(let address): self.launchBrowser(browser, at: app, mode: mode, pacURL: address)
                    case .failure(let error): self.finish(error.localizedDescription)
                    }
                }
            }
        } catch {
            finish(error.localizedDescription)
        }
    }

    private func launchBrowser(_ browser: Browser, at app: URL, mode: BrowserMode, pacURL: String) {
        if mode == .usual && !browser.runningUsual().isEmpty {
            pacServer = nil
            finish("\(browser.name) opened again before the rules were ready. Click Relaunch.")
            return
        }
        if mode == .separate {
            do {
                try FileManager.default.createDirectory(at: browser.dataDirectory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            } catch {
                pacServer = nil
                finish(error.localizedDescription)
                return
            }
        }
        let options = NSWorkspace.OpenConfiguration()
        // A new instance is needed beside the usual one; for the usual profile the browser has just quit.
        options.createsNewApplicationInstance = mode == .separate
        options.arguments = browser.arguments(mode: mode, pacURL: pacURL)
        NSWorkspace.shared.openApplication(at: app, configuration: options) { [self] opened, error in
            DispatchQueue.main.async { [self] in
                self.observedApp = opened
                self.observedBrowser = opened == nil ? nil : browser
                self.observedMode = opened == nil ? nil : mode
                self.launchedRoutes = opened == nil ? nil : self.launchingRoutes
                self.updateBrowserTexts()
                if let error {
                    self.pacServer = nil
                    self.finish(error.localizedDescription)
                    return
                }
                self.finish(self.rulesFetched ? "\(browser.name) loaded the proxy rules." : "Waiting for \(browser.name) to load the rules…",
                            isError: false)
                // The question about automatic update checks waits for the next time the user opens the menu or window.
                Updates.shared.launchSucceeded()
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                    guard let self, self.observedApp?.isTerminated == false, !self.rulesFetched, self.pacServer != nil else { return }
                    self.status.stringValue = mode == .usual
                        ? "\(browser.name) hasn’t loaded the rules. Check for another proxy extension."
                        : "\(browser.name) hasn’t loaded the rules. Relaunch it from here."
                }
            }
        }
    }

    /// Ends a launch. A failure shows the window if the launch came from the menu, because the message is there.
    private func finish(_ message: String, isError: Bool = true) {
        setBusy(false)
        status.stringValue = message
        if isError, launchedFromMenu, !window.isVisible { showWindow() }
        launchedFromMenu = false
    }
}
