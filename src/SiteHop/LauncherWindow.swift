import AppKit
import UniformTypeIdentifiers

/// How often running tunnels are checked again: often enough to catch a failing server within minutes,
/// rarely enough not to add noticeable traffic.
let watchInterval: TimeInterval = 10 * 60

/// Set once the window has been shown at a start, so later starts begin in the menu bar only.
let windowShownKey = "WindowShown"

/// One profile's tunnel and the state of its domain check. Main thread only.
@MainActor final class ProfileRun {
    let name: String
    let tunnel: Tunnel
    var checking = false
    /// Whether a domain check has finished on the tunnel as it runs now.
    var checkFinished = false
    /// True while servers are being tested, so the tunnel's move to another one doesn't start its own domain check.
    var serverTesting = false
    /// The test under way is Test All Servers rather than a switch: the VPN is fine and stays in use meanwhile, unless its
    /// plan allows one connection.
    var testingAll = false
    var results = "Domain check runs when the tunnel is ready."
    /// Where the tunnel's traffic leaves, such as "203.0.113.7 · Frankfurt, DE".
    var exit: String?
    var lastChecked: Date?
    /// How many of the profile's domains failed in the last check or stored result; 0 when none, or not known yet.
    var failedCount = 0
    /// How many answered with an error on every server tried, so nobody knows whether they work.
    var unclearCount = 0
    /// Domains that no server tried in the last switch or test loads. A failure of only these doesn't start another
    /// switch, which would try the same servers again; a pass, a new domain list or Test All Servers clears them.
    var failsOnEveryServer: Set<String> = []
    /// How many servers the last switch or server test tried, for "Doesn't open through this VPN. 5 servers tried."
    var serversTried = 0
    /// The domains being checked right now; their rows show a spinner.
    var checkingDomains: Set<String> = []
    /// Domains whose last check got no answer over the normal connection either, so the site may be down.
    var downDirect: Set<String> = []
    /// A site was added while a check or server switch ran, so another check follows it.
    var recheckPending = false
    /// Goes up when the network goes or changes, so a check that started before ignores its results.
    var networkGeneration = 0
    /// Tells whoever waits on a server test that it was dropped because the network changed.
    var onAbandon: (() -> Void)?

    init(name: String) {
        self.name = name
        tunnel = Tunnel(profile: name)
    }

    var settings: ProfileSettings { Settings.load(name) }
    var isActive: Bool { !settings.domains.isEmpty }
}

@MainActor final class Launcher: NSObject, NSApplicationDelegate, NSSearchFieldDelegate, NSToolbarDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
    private let vpnList = VPNList()
    private let siteList = SiteList()
    /// In the toolbar, which belongs to the whole window, because it searches the sites of every VPN.
    private let searchItem = NSSearchToolbarItem(itemIdentifier: NSToolbarItem.Identifier("search"))
    private var searchField: NSSearchField { searchItem.searchField }
    /// Takes the place of the selected VPN's views (`vpnViews`) while something is typed in the search field.
    private let searchResults = SearchResults()
    private var vpnViews: [NSView] = []
    private var searching = false
    private let nameLabel = NSTextField(labelWithString: "")
    /// Under the VPN's name: how it is doing, in plain words.
    private let stateLabel = NSTextField(wrappingLabelWithString: "")
    private let tryAgainButton = NSButton()
    private let detailsButton = NSButton()
    private let detailsBox = NSStackView()
    /// Whether Details is open; a search hides it meanwhile.
    private var detailsShown = false
    private let detailsText = NSTextView()
    /// In the header while a site fails: checks the VPN's sites again now, without waiting for the 10-minute check.
    private let checkAgainButton = NSButton()
    /// Why the bottom button is there: the running browser has old rules, or opening it relaunches it.
    private let relaunchNote = NSTextField(wrappingLabelWithString: "")
    private let launch = NSButton()
    private let status = NSTextField(wrappingLabelWithString: "")
    /// In place of the bottom button when no supported browser is installed.
    private let noBrowser = NSStackView()
    /// The sidebar and the selected VPN; hidden while there is no VPN.
    private let main = NSStackView()
    /// What SiteHop does and Add VPN…, while there is no VPN.
    private let emptyState = NSStackView()
    private var runs: [String: ProfileRun] = [:]
    /// The VPN the window shows.
    private var selectedName: String?
    private var busy = false
    private var quitting = false
    private var observedApp: NSRunningApplication?
    private var observedBrowser: Browser?
    private var observedMode: BrowserMode?
    /// The routes the browser started from here was launched with, while it runs; nil otherwise.
    private var launchedRoutes: [Route]?
    private var launchingRoutes: [Route] = []
    /// Whether that browser's rules block the listed sites while their VPN is off; nil when not known.
    private var launchedBlocking: Bool?
    private var launchingBlocking = false
    /// The profile whose check must finish before the launch the user asked for continues; cleared when the user does anything else.
    private var launchAfterCheck: String?
    /// Created the first time Settings opens.
    private var settingsWindow: SettingsWindow?
    /// Why docker or Compose can't run tunnels; nil when they can. Launch and Test All Servers wait for it to clear.
    private(set) var dockerMissing: String?
    private var dockerChecking = false
    private var dockerCheckQueued = false
    private let dockerBanner = NSStackView()
    private let dockerBannerText = NSTextField(wrappingLabelWithString: "")
    private var watchTimer: Timer?
    private let network = NetworkWatch()
    /// Set while macOS reports no usable network: checks, server switches and tunnel starts wait for it.
    private var offline = false
    /// Set when the Docker engine stopped under running VPNs, such as when Docker Desktop quit. Nothing reopens it by
    /// itself: the engine coming back reconnects every VPN, and Try Again starts it.
    private var engineStopped = false
    /// Checks, server switches and tunnel starts wait while the network or the Docker engine is gone.
    private var onHold: Bool { offline || engineStopped }
    /// The pending reconnect after a network change or a wake, so several events in a row make one.
    private var reconnect: DispatchWorkItem?
    private var engineAppsWatch: NSKeyValueObservation?
    /// The icon in the menu bar and its menu; SiteHop has no Dock icon.
    private var statusMenu: StatusMenu?
    /// Set when a launch was started from the menu, so a failure shows the window where the message is.
    private var launchedFromMenu = false
    /// True while the question about the browser is open at quit.
    private var askingAboutQuit = false
    /// Set when the user chose Leave It Running, so the quit doesn't ask again.
    private var leavesBrowser = false
    /// Set for a few seconds when macOS announces a logout, restart or shutdown, so the quit that follows is not
    /// the user's. It lapses by itself in case the power-off never goes on.
    private var systemQuitUntil: Date?
    private var systemQuit: Bool { systemQuitUntil.map { $0 > Date() } ?? false }
    /// Replies once to the terminate request that waits for the tunnels; nil when no quit is waiting.
    private var replyToTerminate: (@MainActor () -> Void)?
    private var systemQuitTimeoutScheduled = false
    private let timeFormat: DateFormatter = {
        let format = DateFormatter()
        format.timeStyle = .short
        return format
    }()

    /// The Details text, coloured line by line.
    private var resultsText = "" {
        didSet {
            detailsText.textStorage?.setAttributedString(coloredLines(resultsText, font: .monospacedSystemFont(ofSize: 11, weight: .regular)))
        }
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
        buildWindow()
        installMenu()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(browserExited(_:)),
                                                           name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        // Engine apps such as Docker Desktop are menu bar apps, which get no launch or quit notifications;
        // the list of running apps still changes for them.
        // Not tied to the main actor: the change may come on any thread, so the handler goes to the main queue itself.
        engineAppsWatch = NSWorkspace.shared.observe(\.runningApplications, options: [.old, .new]) { @Sendable [weak self] _, change in
            let ids = { (apps: [NSRunningApplication]?) in (apps ?? []).compactMap(\.bundleIdentifier).filter(engineApps.contains) }
            let quit = ids(change.oldValue)
            DispatchQueue.main.async {
                if !quit.isEmpty { self?.engineAppQuit(quit[0]) }
            }
        }
        EventLog.record(.started)
        // Before a VPN gets a port, so that it isn't one the browser still uses for another VPN.
        adoptBrowser()
        Settings.ensure()
        reloadProfiles()
        selectProfile(ProfileStore.selected)
        statusMenu = StatusMenu(launcher: self)
        var needsWindow = false
        updateBrowserTexts()
        // A browser left running may have older rules than the saved lists; the window says so.
        if observedApp != nil, !launch.isHidden { needsWindow = true }
        let notices = Storage.listen { [weak self] message in DispatchQueue.main.async { self?.status.stringValue = message } }
        // Keep what the status already says, such as a browser that was replaced.
        if !notices.isEmpty {
            status.stringValue = ([status.stringValue].filter { !$0.isEmpty } + notices).joined(separator: "\n")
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
        // So is installing or removing a browser.
        NotificationCenter.default.addObserver(self, selector: #selector(browserChoiceChanged),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(windowClosed(_:)), name: NSWindow.willCloseNotification, object: nil)
        // Tunnels that nothing owns (after a crash or force quit) are removed, but only if the engine already runs.
        DispatchQueue.global(qos: .utility).async { cleanUpLeftoverTunnels() }
        // A timer scheduled here fires on the main run loop.
        watchTimer = Timer.scheduledTimer(withTimeInterval: watchInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watch() }
        }
        network.onChange = { [weak self] online in self?.networkChanged(online: online) }
        network.start()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake),
                                                           name: NSWorkspace.didWakeNotification, object: nil)
        Updates.shared.start()
    }

    // MARK: Window

    /// The sidebar of VPNs, and for the selected one: its state, its sites, Details and the one action at the bottom.
    private func buildWindow() {
        window.title = "SiteHop"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 640, height: 440)
        window.center()
        window.setFrameAutosaveName("SiteHopMain")

        vpnList.onSelect = { [weak self] name in self?.vpnSelected(name) }
        vpnList.onAdd = { [weak self] in self?.chooseProfileFile() }
        vpnList.onRemove = { [weak self] name in self?.removeVPN(name) }
        vpnList.onRename = { [weak self] name in self?.renameVPN(name) }
        vpnList.onChangeCredentials = { [weak self] name in self?.changeCredentials(name) }
        vpnList.onShowServers = { [weak self] name in self?.showSettings(.advanced, vpn: name) }
        vpnList.onSwitchServer = { [weak self] name in self?.switchServerNow(name) }
        vpnList.onCheckSites = { [weak self] name in self?.checkSites(name) }
        vpnList.canCheckSites = { [weak self] name in self?.canCheckSites(name) ?? false }
        vpnList.canSwitchServer = { [weak self] name in self?.canSwitchServer(name) ?? false }
        siteList.onAdd = { [weak self] text in self?.addSite(text) ?? false }
        siteList.onRemove = { [weak self] domain in self?.removeSite(domain) }
        siteList.onEdit = { [weak self] old, text in self?.editSite(old, text) ?? false }
        searchField.placeholderString = "Search all sites"
        searchField.toolTip = "Find a site in every VPN, or paste a link to see where it goes"
        searchField.sendsSearchStringImmediately = true
        searchField.target = self
        searchField.action = #selector(searchChanged)
        searchField.delegate = self
        searchResults.onOpen = { [weak self] name, domain in self?.openFound(name, domain) }
        searchResults.onEscape = { [weak self] in self?.leaveSearch() }
        let toolbar = NSToolbar(identifier: "SiteHopMain")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.allowsDisplayModeCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified

        let sidebar = NSVisualEffectView()
        sidebar.material = .sidebar
        sidebar.blendingMode = .behindWindow
        let vpnsHeading = NSTextField(labelWithString: "VPNs")
        vpnsHeading.font = .systemFont(ofSize: 11, weight: .semibold)
        vpnsHeading.textColor = .secondaryLabelColor
        let sidebarStack = NSStackView(views: [vpnsHeading, vpnList.view])
        sidebarStack.orientation = .vertical
        sidebarStack.alignment = .leading
        sidebarStack.spacing = 4
        sidebarStack.edgeInsets = NSEdgeInsets(top: 12, left: 0, bottom: 0, right: 0)
        sidebarStack.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(sidebarStack)
        NSLayoutConstraint.activate([
            sidebarStack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            sidebarStack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            sidebarStack.topAnchor.constraint(equalTo: sidebar.topAnchor),
            sidebarStack.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
            vpnList.view.widthAnchor.constraint(equalTo: sidebarStack.widthAnchor),
            vpnsHeading.leadingAnchor.constraint(equalTo: sidebarStack.leadingAnchor, constant: 14),
            sidebar.widthAnchor.constraint(equalToConstant: 190),
        ])

        // Header: the VPN's name and how it is doing.
        nameLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail
        stateLabel.textColor = .secondaryLabelColor
        tryAgainButton.title = "Try Again"
        tryAgainButton.bezelStyle = .rounded
        tryAgainButton.target = self
        tryAgainButton.action = #selector(tryAgainClicked)
        tryAgainButton.isHidden = true
        let titles = NSStackView(views: [nameLabel, stateLabel])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 2
        titles.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stateLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        checkAgainButton.title = "Check Again"
        checkAgainButton.bezelStyle = .rounded
        checkAgainButton.target = self
        checkAgainButton.action = #selector(checkSelectedSites)
        checkAgainButton.isHidden = true
        let header = NSStackView(views: [titles, NSView(), checkAgainButton, tryAgainButton])
        header.alignment = .centerY

        let installButton = NSButton(title: "How to Install", target: self, action: #selector(openRequirements))
        installButton.bezelStyle = .rounded
        let dockerAgainButton = NSButton(title: "Check Again", target: self, action: #selector(checkDocker))
        dockerAgainButton.bezelStyle = .rounded
        dockerBannerText.textColor = .systemOrange
        dockerBannerText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        [dockerBannerText, installButton, dockerAgainButton].forEach(dockerBanner.addArrangedSubview)
        dockerBanner.alignment = .centerY
        dockerBanner.spacing = 10
        dockerBanner.isHidden = true

        // Details: the technical log, hidden until asked for.
        detailsButton.isBordered = false
        setDetailsTitle("Show Details")
        detailsButton.target = self
        detailsButton.action = #selector(toggleDetails)
        detailsText.isEditable = false
        detailsText.isRichText = false
        detailsText.drawsBackground = false
        detailsText.textContainerInset = NSSize(width: 4, height: 4)
        detailsText.isVerticallyResizable = true
        detailsText.autoresizingMask = [.width]
        detailsText.textContainer?.widthTracksTextView = true
        let detailsScroll = NSScrollView()
        detailsScroll.documentView = detailsText
        detailsScroll.hasVerticalScroller = true
        detailsScroll.borderType = .bezelBorder
        let copyButton = NSButton(title: "Copy", target: self, action: #selector(copyDetails))
        copyButton.bezelStyle = .rounded
        let detailsButtons = NSStackView(views: [copyButton, NSView()])
        [detailsScroll, detailsButtons].forEach(detailsBox.addArrangedSubview)
        detailsBox.orientation = .vertical
        detailsBox.alignment = .leading
        detailsBox.spacing = 6
        detailsBox.isHidden = true

        // The one action at the bottom, or why there is none.
        let noBrowserText = NSTextField(wrappingLabelWithString: "")
        let bold = NSMutableAttributedString(string: "No browser that SiteHop can open. ",
                                             attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.systemOrange])
        bold.append(NSAttributedString(string: "The sites need a Chromium-based browser, such as Chrome, Edge or Opera. Safari and Firefox don’t work.",
                                       attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.systemOrange]))
        noBrowserText.attributedStringValue = bold
        noBrowserText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let whichButton = NSButton(title: "Which Browsers Work", target: self, action: #selector(openRequirements))
        whichButton.bezelStyle = .rounded
        [noBrowserText, whichButton].forEach(noBrowser.addArrangedSubview)
        noBrowser.alignment = .centerY
        noBrowser.spacing = 10
        noBrowser.isHidden = true
        relaunchNote.font = .systemFont(ofSize: 12)
        relaunchNote.textColor = .systemOrange
        relaunchNote.isHidden = true
        launch.bezelStyle = .rounded
        launch.target = self
        launch.action = #selector(beginLaunch)
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bottom = NSStackView(views: [status, NSView(), launch])
        bottom.alignment = .centerY
        bottom.spacing = 12

        let detailsRow = NSStackView(views: [detailsButton, NSView()])
        let content = NSStackView(views: [dockerBanner, header, siteList.view, searchResults.view, detailsRow, detailsBox, noBrowser, relaunchNote, bottom])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 10
        content.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 16, right: 20)
        content.setCustomSpacing(14, after: header)
        content.setCustomSpacing(4, after: siteList.view)
        for view in [dockerBanner, header, siteList.view, searchResults.view, detailsRow, detailsBox, noBrowser, relaunchNote, bottom] {
            view.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -40).isActive = true
        }
        siteList.view.setContentHuggingPriority(.defaultLow, for: .vertical)
        searchResults.view.isHidden = true
        vpnViews = [header, siteList.view, detailsRow]
        NSLayoutConstraint.activate([
            siteList.view.heightAnchor.constraint(greaterThanOrEqualToConstant: 140),
            searchResults.view.heightAnchor.constraint(greaterThanOrEqualToConstant: 140),
            detailsScroll.heightAnchor.constraint(equalToConstant: 130),
            detailsScroll.widthAnchor.constraint(equalTo: detailsBox.widthAnchor),
            launch.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
        ])

        [sidebar, content].forEach(main.addArrangedSubview)
        main.spacing = 0
        // The content fills the window beside the fixed-width sidebar, whatever its rows need; without this it
        // shrinks to its widest row, such as the site list once the browser note and button hide.
        main.distribution = .fill
        content.setContentHuggingPriority(.defaultLow, for: .horizontal)
        main.alignment = .top
        sidebar.heightAnchor.constraint(equalTo: main.heightAnchor).isActive = true
        content.heightAnchor.constraint(equalTo: main.heightAnchor).isActive = true

        // No VPN yet: what SiteHop does, and Add VPN….
        let welcome = NSTextField(labelWithString: "Welcome to SiteHop")
        welcome.font = .systemFont(ofSize: 22, weight: .semibold)
        let intro = NSTextField(wrappingLabelWithString: "SiteHop sends the sites you choose through a VPN, and everything else over your normal connection. Add a VPN from your provider’s OpenVPN file, then add the sites that should use it.")
        intro.alignment = .center
        intro.textColor = .secondaryLabelColor
        let addButton = NSButton(title: "Add VPN…", target: self, action: #selector(chooseProfileFile))
        addButton.bezelStyle = .rounded
        addButton.keyEquivalent = "\r"
        [welcome, intro, addButton].forEach(emptyState.addArrangedSubview)
        emptyState.orientation = .vertical
        emptyState.alignment = .centerX
        emptyState.spacing = 14
        emptyState.isHidden = true
        intro.widthAnchor.constraint(equalToConstant: 420).isActive = true

        let root = NSView()
        for view in [main, emptyState] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            main.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            main.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            main.topAnchor.constraint(equalTo: root.topAnchor),
            main.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            emptyState.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            emptyState.centerYAnchor.constraint(equalTo: root.centerYAnchor),
        ])
        window.contentView = root
        // Otherwise the search field could have the cursor when the window opens.
        window.initialFirstResponder = vpnList.keyView
    }

    @objc private func toggleDetails() {
        detailsShown.toggle()
        detailsBox.isHidden = !detailsShown
        setDetailsTitle(detailsShown ? "Hide Details" : "Show Details")
    }

    private func setDetailsTitle(_ title: String) {
        detailsButton.attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: NSColor.linkColor, .font: NSFont.systemFont(ofSize: 12)])
    }

    /// Copies the Details with the version, for bug reports.
    @objc private func copyDetails() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("SiteHop \(Updates.currentVersion)\n" + resultsText, forType: .string)
    }

    @objc private func tryAgainClicked() {
        guard !busy, !quitting, !offline else { return }
        if engineStopped {
            // Starting a tunnel opens the engine app, which the user asks for here.
            engineStopped = false
            reconnectAll("you clicked Try Again")
            return
        }
        guard let run = selectedRun else { return }
        if case .failed = run.tunnel.state { run.tunnel.start() }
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
        showTunnelStates()
        settingsWindow?.servers.map { $0.setTesting(run($0.profile).checking) }
        // Tunnels that failed for want of docker start now.
        if recovered, !quitting, !busy {
            for run in activeRuns where !run.checking && !run.serverTesting {
                if case .failed = run.tunnel.state { run.tunnel.start() }
            }
        }
    }

    /// SiteHop Help in the Help menu: the Usage page.
    @objc private func openHelp() {
        NSWorkspace.shared.open(usageURL)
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

    private var copyingDiagnostics = false

    /// Copies the report for a bug report and says so. Also in the menu bar's menu. Docker can take a few seconds to answer.
    @objc func copyDiagnostics() {
        guard !copyingDiagnostics else { return }
        copyingDiagnostics = true
        let states = Dictionary(statusProfiles().map { ($0.name, $0.state) }, uniquingKeysWith: { first, _ in first })
        let app = AppDiagnostics(states: states, browser: browserDiagnostics)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let report = diagnosticsReport(app: app)
            DispatchQueue.main.async {
                self?.copyingDiagnostics = false
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(report, forType: .string)
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "Diagnostics copied"
                alert.informativeText = "Paste them into your bug report. They say how SiteHop, Docker and your VPNs are doing, without passwords, VPN names, site names or server addresses."
                showAlert(alert)
            }
        }
    }

    private var browserDiagnostics: String {
        guard observedApp?.isTerminated == false else { return "not opened by SiteHop" }
        guard launchedRoutes != nil else { return "open with the rules of an earlier session" }
        return routeChange() == nil && !blockingChanged ? "open with the current rules" : "open with older rules"
    }

    private func installMenu() {
        let menu = NSMenu()
        let appMenuItem = NSMenuItem()
        appMenuItem.submenu = NSMenu()
        appMenuItem.submenu?.addItem(withTitle: "About SiteHop", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let updates = appMenuItem.submenu?.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        updates?.target = self
        let diagnostics = appMenuItem.submenu?.addItem(withTitle: "Copy Diagnostics", action: #selector(copyDiagnostics), keyEquivalent: "")
        diagnostics?.target = self
        appMenuItem.submenu?.addItem(.separator())
        let settings = appMenuItem.submenu?.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings?.target = self
        appMenuItem.submenu?.addItem(.separator())
        appMenuItem.submenu?.addItem(withTitle: "Hide SiteHop", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenuItem.submenu?.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers?.keyEquivalentModifierMask = [.command, .option]
        appMenuItem.submenu?.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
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
        edit.addItem(.separator())
        let find = edit.addItem(withTitle: "Find Site", action: #selector(findSite), keyEquivalent: "f")
        find.target = self
        let editItem = NSMenuItem()
        editItem.submenu = edit
        menu.addItem(editItem)
        // The menus show while a SiteHop window is open, when SiteHop is a regular app (see showAsApp).
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        let windowItem = NSMenuItem()
        windowItem.submenu = windowMenu
        menu.addItem(windowItem)
        NSApp.windowsMenu = windowMenu
        let helpMenu = NSMenu(title: "Help")
        let help = helpMenu.addItem(withTitle: "SiteHop Help", action: #selector(openHelp), keyEquivalent: "?")
        help.target = self
        let helpItem = NSMenuItem()
        helpItem.submenu = helpMenu
        menu.addItem(helpItem)
        NSApp.helpMenu = helpMenu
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
        adoptBrowser()
        let browserRunning = observedApp.map { !$0.isTerminated } == true && observedBrowser != nil && !leavesBrowser
        let plan = quitPlan(systemQuit: fromSystem, browserRunning: browserRunning)
        if plan == .askAboutBrowser, let app = observedApp, let browser = observedBrowser {
            askAboutBrowser(app, browser, mode: observedMode ?? .usual)
            return .terminateCancel
        }
        if fromSystem {
            systemQuitUntil = Date().addingTimeInterval(15)
            dismissQuitQuestion()
        }
        siteList.saveEdit()
        quitting = true
        EventLog.record(.quit)
        watchTimer?.invalidate()
        status.stringValue = "Stopping the VPNs…"
        var replied = false
        let reply: @MainActor () -> Void = { [weak self] in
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
        // Called from a closure of its own: in the Swift 6 language mode, handing the main-actor closure itself to `notify`
        // crashes (Swift 6.4).
        group.notify(queue: .main) { reply() }
        // A system quit can't wait on a slow engine; the next start removes any tunnel left behind.
        if plan == .stopTunnelsQuickly { shortenWaitForSystemQuit() }
        return .terminateLater
    }

    /// The browser started from here carries SiteHop's rules until it restarts: once the tunnels stop, the listed
    /// sites open over the normal connection in it, or don't load if the user chose that. Asks what to do with it before quitting; the usual profile is best relaunched normally.
    private func askAboutBrowser(_ app: NSRunningApplication, _ browser: Browser, mode: BrowserMode) {
        let name = browser.name
        let alert = NSAlert()
        let choices: [(title: String, action: () -> Void)]
        // A browser from an earlier session may have either kind of rules.
        let sites = launchedBlocking.map { $0 ? "the listed sites stop loading" : "the listed sites open over your normal connection" }
            ?? "the listed sites no longer go through a VPN"
        let leave = { [weak self] in
            self?.leavesBrowser = true
            self?.terminateUnlessSystemQuit()
        }
        switch mode {
        case .usual:
            alert.messageText = "Relaunch \(name) without SiteHop?"
            alert.informativeText = "\(name) is running with SiteHop’s rules. Once SiteHop quits, \(sites) there until \(name) relaunches. Relaunching it now brings back your tabs and leaves \(name) as it was before SiteHop."
            choices = [
                ("Relaunch \(name)", { [weak self] in
                    self?.status.stringValue = "Relaunching \(name)…"
                    self?.quit([app]) { self?.reopenWithoutRules(browser) { self?.terminateUnlessSystemQuit() } }
                }),
                ("Quit \(name)", { [weak self] in self?.quit([app]) { self?.terminateUnlessSystemQuit() } }),
                ("Leave It Running", leave),
            ]
        case .separate:
            alert.messageText = "Quit the SiteHop \(name) too?"
            alert.informativeText = "This \(name) profile is there for SiteHop’s rules. Once SiteHop quits, \(sites) in it. Its logins stay for the next launch."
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
    /// Quits on the next pass of the run loop rather than from the caller. The choices end in a block on the main
    /// queue, and quitting from there would deadlock: macOS waits for the tunnels to stop before it quits, and their
    /// completions are main-queue blocks too, which can't run until the block that is waiting for them returns.
    private func terminateUnlessSystemQuit() {
        guard !systemQuit else { return }
        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
    }

    private func reopenWithoutRules(_ browser: Browser, then next: @escaping @MainActor () -> Void) {
        guard !systemQuit, let url = browser.url else { next(); return }
        let options = NSWorkspace.OpenConfiguration()
        options.arguments = ["--restore-last-session"]
        NSWorkspace.shared.openApplication(at: url, configuration: options) { _, _ in
            DispatchQueue.main.async(execute: next)
        }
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

    /// "Chrome still uses the old list: a.com isn't routed yet." Nil when the running browser has the current list.
    private func oldListReason(_ browser: Browser) -> String? {
        guard let change = routeChange() else { return nil }
        var parts: [String] = []
        let onlyAdded = change.added.filter { !change.removed.contains($0) }
        let onlyRemoved = change.removed.filter { !change.added.contains($0) }
        let moved = change.added.filter { change.removed.contains($0) }
        if !onlyAdded.isEmpty { parts.append("\(listDomains(onlyAdded)) \(onlyAdded.count == 1 ? "isn’t" : "aren’t") routed yet") }
        if !onlyRemoved.isEmpty { parts.append("\(listDomains(onlyRemoved)) \(onlyRemoved.count == 1 ? "is" : "are") still routed") }
        if !moved.isEmpty { parts.append("\(listDomains(moved)) still \(moved.count == 1 ? "goes" : "go") through the old VPN port") }
        return "\(browser.name) still uses the old list: \(parts.joined(separator: "; ")). Relaunch it to apply."
    }

    // MARK: Profiles

    private func reloadProfiles() {
        settingsWindow?.refresh()
        showTunnelStates()
        updateBrowserTexts()
    }

    // MARK: Search

    /// Edit → Find Site (⌘F).
    @objc private func findSite() {
        guard !main.isHidden else { return }
        showWindow()
        searchItem.beginSearchInteraction()
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, searchItem.itemIdentifier] }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, searchItem.itemIdentifier] }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        identifier == searchItem.itemIdentifier ? searchItem : nil
    }

    @objc private func searchChanged() { updateSearch() }

    func controlTextDidChange(_ notification: Notification) {
        if notification.object as? NSSearchField === searchField { updateSearch() }
    }

    /// In the search field: Escape ends the search, Return opens the only result, and Return or ↓ goes to the list of several.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === searchField else { return false }
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            leaveSearch()
            return true
        case #selector(NSResponder.insertNewline(_:)):
            if searching, !searchResults.openOnlyResult() { searchResults.focus() }
            return true
        case #selector(NSResponder.moveDown(_:)):
            guard searching else { return false }
            searchResults.focus()
            return true
        default:
            return false
        }
    }

    /// Shows what the field's text finds in place of the selected VPN, or that VPN again once the field is empty.
    private func updateSearch() {
        let found = SiteSearch(searchField.stringValue, in: Settings.all())
        if let found {
            searchResults.show(found.answer, found.groups.map { group in
                (group.vpn, siteRows(run(group.vpn), overlapFirst: true).filter { group.domains.contains($0.domain) })
            })
        } else {
            searchResults.show("", [])
        }
        guard searching != (found != nil) else { return }
        searching = found != nil
        vpnViews.forEach { $0.isHidden = searching }
        detailsBox.isHidden = searching || !detailsShown
        searchResults.view.isHidden = !searching
        showTunnelStates()
    }

    private func endSearch() {
        searchField.stringValue = ""
        updateSearch()
    }

    /// Escape: back to the selected VPN, with the keyboard in its list.
    private func leaveSearch() {
        endSearch()
        siteList.focus()
    }

    private func openFound(_ name: String, _ domain: String) {
        vpnSelected(name)
        siteList.select(domain)
    }

    /// Shows a VPN's state, sites and Details in the window. Ends a search, which hides them.
    private func selectProfile(_ name: String?) {
        // While its own VPN is still selected, so the edit doesn't end up in this one.
        siteList.saveEdit()
        selectedName = name
        if let name { ProfileStore.selected = name }
        siteList.editable = name != nil && !busy
        endSearch()
        showTunnelStates()
        updateCheckButton()
    }

    private func vpnSelected(_ name: String) {
        guard name != selectedName || searching, ProfileStore.names().contains(name) else { return }
        if name != selectedName { launchAfterCheck = nil }
        selectProfile(name)
    }

    /// "Add a site": a domain, or a link reduced to its host. Saved and checked at once. False when it isn't a site.
    private func addSite(_ text: String) -> Bool {
        guard let name = selectedName, !busy, !quitting else { return false }
        do {
            let site = try siteHost(text)
            var domains = Settings.load(name).domains
            guard !domains.contains(site) else {
                status.stringValue = "\(site) is in the list already."
                return true
            }
            domains.append(site)
            launchAfterCheck = nil
            try saveDomains(parseDomains(domains.joined(separator: "\n"), allowEmpty: true))
            status.stringValue = ""
            return true
        } catch {
            status.stringValue = error.localizedDescription
            return false
        }
    }

    /// A site edited in its row. Saved like removing the old site and adding the new one in its place, so only the new
    /// one is checked. False when the text isn't a site or is another listed site; the row then shows the old one.
    private func editSite(_ old: String, _ text: String) -> Bool {
        guard let name = selectedName, !busy, !quitting else { return false }
        do {
            let domains = try replaceSite(old, with: text, in: Settings.load(name).domains)
            launchAfterCheck = nil
            try saveDomains(domains)
            status.stringValue = ""
            return true
        } catch {
            status.stringValue = error.localizedDescription
            return false
        }
    }

    private func removeSite(_ domain: String) {
        guard let name = selectedName, !busy, !quitting else { return }
        launchAfterCheck = nil
        do {
            try saveDomains(Settings.load(name).domains.filter { $0 != domain })
            status.stringValue = ""
        } catch {
            showError("\(domain) can’t be removed", error)
        }
    }

    /// Lines for the check area: each domain's stored result on the server in use, and `checking` ones as pending.
    private func storedLines(_ run: ProfileRun, _ domains: [String], checking: Set<String> = []) -> [String] {
        let pool = Pool.load(run.name)
        let server = pool.servers.first { $0.address == pool.current }
        return domains.map { domain in
            if isZone(domain) { return "– \(domain): not checked, because it is every \(domain.dropFirst()) site" }
            if checking.contains(domain) { return "◌ \(domain): checking…" }
            guard let result = server?.results[domain] else { return "… \(domain): not checked yet" }
            let when = timeFormat.string(from: result.at)
            if result.isUnclear {
                return "? \(domain): answers with HTTP \(result.refused ?? 0) on every server tried; try it in the browser (checked \(when))"
            }
            return result.ok ? "✓ \(domain): loads through the tunnel (checked \(when))"
                : "✗ \(domain): didn’t load through the tunnel (checked \(when))"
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
            if run.checking || run.serverTesting { run.recheckPending = true }
        }
        if !run.checking { run.failedCount = storedLines(run, domains).filter { $0.hasPrefix("✗") }.count }
        if !quitting {
            if !run.checking, run.isActive, run.tunnel.isReady { show(run, storedLines(run, domains)) }
            startActiveTunnels()
            updateBrowserTexts()
            // New domains on a running tunnel are checked at once, so "checking" is what the menu bar shows, not a wait
            // for the next 10-minute check. A launch waiting for them (`launchAfterCheck`) joins this check.
            if run.isActive, run.tunnel.isReady, !run.checking, !run.serverTesting, !run.checkFinished {
                runDomainCheck(run, scope: .newSites)
            }
        }
    }

    /// Starts the tunnels of profiles that have domains and stops those of profiles that have none.
    private func startActiveTunnels() {
        for name in ProfileStore.names() {
            let run = self.run(name)
            switch (run.isActive, run.tunnel.state) {
            case (true, .idle) where !onHold:
                run.tunnel.start()
            case (false, .starting), (false, .ready), (false, .failed):
                run.tunnel.stop {}
                run.checking = false
                run.serverTesting = false
                run.testingAll = false
                run.recheckPending = false
                run.checkFinished = false
                run.exit = nil
                run.failedCount = 0
                run.results = ""
                run.checkingDomains = []
                run.downDirect = []
            default:
                break
            }
        }
        showDetails()
        showTunnelStates()
        updateLaunchEnabled()
    }

    /// Redraws everything that shows the VPNs' state: the menu bar icon, the sidebar, and the selected VPN's header,
    /// sites and Details.
    private func showTunnelStates() {
        statusMenu?.refresh()
        guard !quitting else { return }
        let names = ProfileStore.names()
        main.isHidden = names.isEmpty
        emptyState.isHidden = !names.isEmpty
        searchItem.isHidden = names.isEmpty
        vpnList.reload(names.map { name in
            let (health, text) = self.health(run(name))
            return (name, health.color, text)
        // While searching no VPN is selected, so a click on any of them ends the search and shows it.
        }, selected: searching ? nil : selectedName)
        if searching { updateSearch() }
        guard let run = selectedRun else { return }
        nameLabel.stringValue = run.name
        stateLabel.stringValue = headline(run)
        if engineStopped, !offline {
            tryAgainButton.isHidden = !run.isActive || dockerMissing != nil
        } else if case .failed = run.tunnel.state {
            tryAgainButton.isHidden = !run.isActive || dockerMissing != nil || onHold
        } else {
            tryAgainButton.isHidden = true
        }
        updateCheckButton()
        siteList.reload(siteRows(run))
        showDetails()
    }

    /// The header's line in plain words: "Connected through Frankfurt, DE.", "Connecting…", "Couldn't connect."
    private func headline(_ run: ProfileRun) -> String {
        guard run.isActive else { return "Off. Add a site to turn it on." }
        if offline { return "Offline. SiteHop reconnects when the network is back." }
        if engineStopped { return "Docker isn’t running. SiteHop reconnects when it starts, or click Try Again." }
        switch run.tunnel.state {
        case .idle: return "Stopped."
        case .starting:
            if run.testingAll, let pause = run.tunnel.testPause { return "Testing servers… " + pause.text }
            return run.serverTesting ? (run.testingAll ? "Testing servers…" : "Switching servers…") : (run.tunnel.note ?? "Connecting…")
        case .failed: return dockerMissing == nil ? "Couldn’t connect. Try again, or see Details." : "Couldn’t connect. See the message above."
        case .ready:
            if run.serverTesting, !run.testingAll { return "Switching servers…" }
            let place = run.exit?.components(separatedBy: " · ").last.flatMap { $0 == "unknown" ? nil : $0 }
            let connected = place.map { "Connected through \($0)" } ?? "Connected"
            if run.testingAll { return connected + ". Testing servers…" }
            if run.checking { return connected + ". Checking sites…" }
            let failures = run.failedCount
            if failures > 0 { return connected + ". \(failures) site\(failures == 1 ? " doesn’t" : "s don’t") open." }
            return connected + "."
        }
    }

    /// One row per site, with its result on the server in use. With `overlapFirst`, a site that other VPNs list says so
    /// even when it fails, because a search is about which VPN takes the site.
    private func siteRows(_ run: ProfileRun, overlapFirst: Bool = false) -> [SiteRow] {
        let domains = run.settings.domains
        let pool = Pool.load(run.name)
        let server = pool.servers.first { $0.address == pool.current }
        let shared = overlaps(Settings.all()).filter { $0.profiles.contains(run.name) }
        return domains.map { domain in
            let result = server?.results[domain]
            let state: SiteState
            if isZone(domain) {
                state = .zone
            } else if run.serverTesting && !(run.testingAll && run.tunnel.isReady) || run.checkingDomains.contains(domain) {
                state = .checking
            } else if onHold || !run.tunnel.isReady {
                state = .waiting
            } else if let result {
                state = result.ok ? .works : result.isUnclear ? .unclear : .fails
            } else {
                state = .unchecked
            }
            var row = SiteRow(domain: domain, state: state)
            let overlap = shared.first { $0.domain == domain }
            if let overlap, overlapFirst || (state != .fails && state != .unclear) {
                let others = overlap.profiles.filter { $0 != run.name }.map { "“\($0)”" }.joined(separator: ", ")
                row.note = overlap.profiles[0] == run.name
                    ? "Also in \(others). It goes through this VPN, which comes first."
                    : "Also in \(others), which comes first, so it goes through “\(overlap.profiles[0])”."
                row.noteIsWarning = true
            } else if state == .fails {
                if run.downDirect.contains(domain) {
                    row.note = "Doesn’t open over your normal connection either. The site may be down."
                } else if run.failsOnEveryServer.contains(domain), run.serversTried > 1 {
                    row.note = "Doesn’t open through this VPN. \(run.serversTried) servers tried."
                } else {
                    row.note = "Doesn’t open through this VPN."
                }
            } else if state == .unclear {
                row.note = "Answers with \(result?.refused ?? 0). Try it in the browser."
            } else if state == .zone {
                row.note = "Not checked: every \(domain.dropFirst()) site"
            }
            return row
        }
    }

    /// The technical log: the VPN's facts, then its check lines.
    private func showDetails() {
        guard let run = selectedRun else { resultsText = ""; return }
        var facts = ["VPN \(run.name)", "local port \(run.settings.port)"]
        if let server = Pool.load(run.name).current { facts.append("server \(server)") }
        if let exit = run.exit { facts.append("exit \(exit)") }
        if let checked = run.lastChecked { facts.append("checked \(timeFormat.string(from: checked))") }
        var lines = [facts.joined(separator: " · ")]
        if case .failed(let message) = run.tunnel.state, run.isActive { lines.append("✗ Couldn’t connect: \(message)") }
        if offline, run.isActive { lines.append("Offline: checks and server switches wait for the network.") }
        else if engineStopped, run.isActive { lines.append("The Docker engine stopped: checks and server switches wait for it.") }
        if !run.results.isEmpty { lines.append(run.results) }
        resultsText = lines.joined(separator: "\n")
    }

    private func show(_ run: ProfileRun, _ lines: [String]) {
        run.results = lines.joined(separator: "\n")
        showTunnelStates()
    }

    /// Opens the window on a VPN, from its line in the menu bar menu.
    func showVPN(_ name: String) {
        if ProfileStore.names().contains(name) { vpnSelected(name) }
        showWindow()
    }

    /// Asks, then stops the VPN's tunnel, removes its tunnel project and its folder, and refreshes the window.
    private func removeVPN(_ name: String) {
        guard !busy, canChange(name) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove the VPN “\(name)”?"
        alert.informativeText = "This disconnects it and removes its sites, credentials and server list from this Mac. To use it again, add its OpenVPN file again."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            // Things may have started while the sheet was open.
            guard !self.busy, self.canChange(name) else { return }
            self.deleteProfile(name)
        }
    }

    /// False, after saying why, while the VPN's check or server test runs.
    private func canChange(_ name: String) -> Bool {
        let run = self.run(name)
        guard !run.checking, !run.serverTesting else {
            showError("“\(name)” is busy", SetupError("Wait for its check or server test to finish, then try again."))
            return false
        }
        return true
    }

    /// Asks for a new username and password, then disconnects the VPN, rewrites its credential files and connects it
    /// again, checking its sites as when it first connected. Its sites, port and servers stay.
    private func changeCredentials(_ name: String) {
        guard !busy, canChange(name) else { return }
        let alert = NSAlert()
        alert.messageText = "Change the username and password of “\(name)”"
        alert.informativeText = "SiteHop reconnects the VPN with them. Its sites and servers stay."
        alert.addButton(withTitle: "Change")
        alert.addButton(withTitle: "Cancel")
        let user = NSTextField(string: ProfileStore.user(of: name))
        let password = NSSecureTextField(string: "")
        user.contentType = .username
        password.contentType = .password
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Username"), user],
                                      [NSTextField(labelWithString: "Password"), password]])
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        for field in [user, password] { field.widthAnchor.constraint(equalToConstant: 240).isActive = true }
        grid.frame = NSRect(origin: .zero, size: grid.fittingSize)
        alert.accessoryView = grid
        alert.window.initialFirstResponder = user.stringValue.isEmpty ? user : password
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self, !self.busy, self.canChange(name) else { return }
            let (newUser, newPassword) = (user.stringValue, password.stringValue)
            if self.launchAfterCheck == name { self.launchAfterCheck = nil }
            self.setBusy(true)
            self.status.stringValue = "Changing the username and password of “\(name)”…"
            let run = self.run(name)
            self.drop(run)
            run.tunnel.stop {
                DispatchQueue.global(qos: .userInitiated).async {
                    let outcome = Result { try ProfileStore.setCredentials(name, user: newUser, password: newPassword) }
                    DispatchQueue.main.async {
                        self.setBusy(false)
                        self.status.stringValue = ""
                        if case .failure(let error) = outcome {
                            self.showError("The username and password of “\(name)” can’t be changed", error)
                        } else {
                            run.results = "Reconnecting with the new username and password."
                        }
                        self.startActiveTunnels()
                    }
                }
            }
        }
    }

    /// Asks for a new name, then disconnects the VPN, renames its folder and connects it again. Its sites, port,
    /// credentials and servers stay, so a running browser keeps working.
    private func renameVPN(_ name: String) {
        guard !busy, canChange(name) else { return }
        let alert = NSAlert()
        alert.messageText = "Rename “\(name)”"
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: name)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let newName = ProfileStore.cleanName(field.stringValue)
            guard newName != name, !self.busy, self.canChange(name) else { return }
            // A clash is refused before the VPN is disconnected; a change of letter case alone is a rename.
            if newName.lowercased() != name.lowercased(),
               ProfileStore.names().contains(where: { $0.lowercased() == newName.lowercased() }) {
                self.showError("“\(name)” can’t be renamed", SetupError("A VPN named “\(newName)” exists already."))
                return
            }
            if self.launchAfterCheck == name { self.launchAfterCheck = nil }
            let wasShown = self.selectedName == name
            self.setBusy(true)
            self.status.stringValue = "Renaming “\(name)”…"
            let run = self.run(name)
            run.tunnel.onChange = nil
            run.tunnel.stop {
                DispatchQueue.global(qos: .userInitiated).async {
                    let outcome = Result { try ProfileStore.rename(name, to: newName) }
                    DispatchQueue.main.async {
                        self.runs[name] = nil
                        if wasShown, case .success = outcome { self.selectedName = newName }
                        self.setBusy(false)
                        self.reloadProfiles()
                        switch outcome {
                        case .success(let warning):
                            if wasShown { self.selectProfile(newName) }
                            self.status.stringValue = warning.map { "Renamed. Its old tunnel was not removed: \($0)" } ?? ""
                        case .failure(let error):
                            self.selectProfile(self.selectedName.map(ProfileStore.names().contains) == true ? self.selectedName : ProfileStore.names().first)
                            self.status.stringValue = ""
                            self.showError("“\(name)” can’t be renamed", error)
                        }
                        self.startActiveTunnels()
                    }
                }
            }
        }
    }

    private func deleteProfile(_ name: String) {
        if launchAfterCheck == name { launchAfterCheck = nil }
        setBusy(true)
        status.stringValue = "Removing “\(name)”…"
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
                        if self.observedApp != nil { Settings.reservedPorts.insert(port) }
                        let names = ProfileStore.names()
                        if self.selectedName.map(names.contains) != true { self.selectedName = names.first }
                        self.reloadProfiles()
                        self.selectProfile(self.selectedName)
                        var message = "Removed “\(name)”."
                        if let warning { message += " Its tunnel was not removed: \(warning)" }
                        self.status.stringValue = message
                    case .failure(let error):
                        self.reloadProfiles()
                        self.selectProfile(self.selectedName.map(ProfileStore.names().contains) == true ? self.selectedName : ProfileStore.names().first)
                        self.status.stringValue = ""
                        self.showError("“\(name)” can’t be removed", error)
                        self.startActiveTunnels()
                    }
                }
            }
        }
    }

    @objc private func chooseProfileFile() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.message = "Choose your provider’s OpenVPN file (.ovpn or .zip)"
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
            showError("The VPN can’t be added", error)
        }
    }

    private func askForImportDetails(source: ProfileSource) {
        let alert = NSAlert()
        alert.messageText = "Add VPN"
        alert.informativeText = "SiteHop keeps the OpenVPN profile and your credentials in your Library folder, readable only by you. Each VPN has its own sites."
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")

        let choice = NSPopUpButton()
        source.profiles.forEach { choice.addItem(withTitle: source.label(for: $0)) }
        let name = NSTextField(string: source.suggestedName(for: source.profiles[0]))
        let user = NSTextField(string: "")
        let password = NSSecureTextField(string: "")
        user.placeholderString = "If the provider gives one"
        password.placeholderString = "If the provider gives one"
        user.contentType = .username
        password.contentType = .password
        let chooser = ImportChoice(source: source, name: name)
        choice.target = chooser
        choice.action = #selector(ImportChoice.changed(_:))

        var rows: [[NSView]] = []
        if source.profiles.count > 1 { rows.append([NSTextField(labelWithString: "OpenVPN profile"), choice]) }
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

    /// Adding always adds: a name in use is offered with a number instead. Changing a VPN's username and password
    /// has its own item on the VPN's right-click menu.
    private func finishImport(source: ProfileSource, profile url: URL, request: (name: String, user: String, password: String)) {
        do {
            let converted = try convertProfile(at: url, within: source.root)
            let name = ProfileStore.cleanName(request.name)
            let free = ProfileStore.freeName(name)
            if free != name {
                let alert = NSAlert()
                alert.messageText = "A VPN named “\(name)” exists"
                alert.informativeText = "Add this one as “\(free)”? To change the username and password of “\(name)”, "
                    + "right-click it and choose Change Username and Password."
                alert.addButton(withTitle: "Add as “\(free)”")
                alert.addButton(withTitle: "Cancel")
                alert.beginSheetModal(for: window) { [weak self] response in
                    guard response == .alertFirstButtonReturn else { return }
                    let renamed = (name: free, user: request.user, password: request.password)
                    DispatchQueue.main.async { self?.finishImport(source: source, profile: url, request: renamed) }
                }
                return
            }
            try ProfileStore.save(converted, as: name, user: request.user, password: request.password)
            Settings.ensure()
            reloadProfiles()
            selectProfile(name)
            startActiveTunnels()
            siteList.focusAddField()
        } catch {
            showError("The VPN can’t be added", error)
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

    /// Whether the VPN's sites can be checked now: it is connected and nothing else runs for it.
    func canCheckSites(_ name: String) -> Bool {
        guard ProfileStore.names().contains(name) else { return false }
        let run = self.run(name)
        return menuActionsEnabled && run.isActive && run.tunnel.isReady && !run.checking && !run.serverTesting && !busy
            && dockerMissing == nil && !onHold
    }

    /// Check Again in the header: every site of the selected VPN.
    @objc private func checkSelectedSites() {
        if let name = selectedName { checkSites(name) }
    }

    /// Every site of the VPN, on the server in use. Also Check Sites on a VPN's right-click menu.
    func checkSites(_ name: String) {
        guard canCheckSites(name) else { return }
        launchAfterCheck = nil
        let run = self.run(name)
        if withoutZones(run.settings.domains).isEmpty { checkConnection(run) } else { runDomainCheck(run) }
    }

    /// For a VPN with only zones, which has no site to check: asks for the exit address through the tunnel. Without an
    /// answer the tunnel starts again, which shows whether it still connects; the server isn't switched.
    private func checkConnection(_ run: ProfileRun) {
        let generation = run.networkGeneration
        let server = Pool.load(run.name).current
        fetchExit(port: run.settings.port) { [weak self, weak run] exit in
            let engineUp = exit != nil || dockerEngineAnswers()
            DispatchQueue.main.async {
                guard let self, let run, self.runs[run.name] === run, run.networkGeneration == generation, !self.onHold, !self.quitting,
                      run.isActive, run.tunnel.isReady, !run.checking, !run.serverTesting,
                      Pool.load(run.name).current == server else { return }
                if let exit {
                    run.exit = exit
                    run.lastChecked = Date()
                    self.showTunnelStates()
                } else if engineUp {
                    run.tunnel.start()
                } else {
                    self.engineWentAway()
                }
            }
        }
    }

    /// Confirms a profile's tunnel and domains work before the browser is involved. When a domain fails and
    /// switching is allowed, tries the profile's other ticked servers and shows each step, then checks again.
    /// A `watch` check keeps the shown results until it ends, and doesn't switch when the failing sites
    /// don't answer over the normal route either, because then the site is down rather than the server.
    /// `scope` says which sites are checked; the others keep their results. With none to check, the stored results are shown.
    private func runDomainCheck(_ run: ProfileRun, allowSwitch: Bool = true, note: String? = nil, watch: Bool = false,
                                scope: CheckScope = .everySite) {
        guard !run.checking || note != nil, run.isActive, !onHold else { return }
        let generation = run.networkGeneration
        let domains = run.settings.domains
        // What to check if the tunnel stays as it is now.
        var targets = sitesToCheck(scope, domains: domains, server: Pool.load(run.name).currentServer)
        // A tunnel that wasn't ready, or that moves to another server meanwhile, needs the whole list checked.
        let wasReady = run.tunnel.isReady
        let serverAtRequest = Pool.load(run.name).current
        setChecking(run, true)
        run.checkingDomains = watch ? [] : Set(targets)
        let header = note.map { [$0] } ?? []
        if !watch { show(run, header + ["Waiting for the tunnel…"] + storedLines(run, domains, checking: Set(targets))) }
        run.tunnel.whenReady { [weak self, weak run] failure in
            guard let self, let run, self.runs[run.name] === run, run.networkGeneration == generation else { return }
            if let failure {
                run.checkingDomains = []
                self.setChecking(run, false)
                self.show(run, header + ["Can’t check the sites: \(failure)"])
                return
            }
            targets = sitesToCheckWhenReady(scope, planned: targets, domains: domains, wasReady: wasReady,
                                            serverChanged: Pool.load(run.name).current != serverAtRequest)
            guard !targets.isEmpty else {
                run.checkingDomains = []
                // With only zones, the tunnel being ready is the whole check.
                if withoutZones(domains).isEmpty { self.recordCheck(run, domains: [], DomainReport(lines: [], summary: "", failed: [])) }
                self.clearPassing(run, domains)
                let lines = self.storedLines(run, domains)
                let shown = header + [self.summarize(run, lines)] + lines
                if run.exit == nil { self.refreshExit(run) }
                self.setChecking(run, false)
                self.show(run, shown)
                return
            }
            // A failure of a new site only needs the other servers checked for that site.
            let onlyNew = targets.count < withoutZones(domains).count
            if !watch {
                run.checkingDomains = Set(targets)
                self.show(run, header + ["Checking \(targets.count) domain\(targets.count == 1 ? "" : "s") through the tunnel…"]
                          + self.storedLines(run, domains, checking: Set(targets)))
            }
            checkDomains(targets, port: run.settings.port) { [targets] report in
                DispatchQueue.main.async {
                    // A check that ran while the network went or changed says nothing about the sites.
                    guard self.runs[run.name] === run, run.networkGeneration == generation else { return }
                    run.checkingDomains = []
                    // Removing the last site stopped the tunnel and reset the check; nothing is left to report.
                    guard run.isActive else { return }
                    // Sites removed while the check ran are dropped from its results.
                    let domains = run.settings.domains
                    let kept = Set(domains)
                    let checked = zip(targets, report.lines).filter { kept.contains($0.0) }
                    let done = checked.map(\.0)
                    var report = report
                    report.lines = checked.map(\.1)
                    report.failed = report.failed.filter(kept.contains)
                    report.refused = report.refused.filter { kept.contains($0.key) }
                    report.downEverywhere = report.downEverywhere.filter(kept.contains)
                    if !done.isEmpty { run.lastChecked = Date() }
                    run.downDirect.subtract(done)
                    run.downDirect.formUnion(report.downEverywhere)
                    self.refreshExit(run)
                    if !done.isEmpty { self.recordCheck(run, domains: done, report) }
                    // A site that every server tried gets a refusal from isn't a failure of this one.
                    let unclear = Set(Pool.load(run.name).currentServer?.unclear(in: domains) ?? [])
                    report.failed.removeAll(where: unclear.contains)
                    report.downEverywhere.removeAll(where: unclear.contains)
                    let stamp = watch ? ["Checked again at \(self.timeFormat.string(from: Date()))."] : []
                    // Domains checked now show the full report line; the others show their stored result.
                    let fresh = Dictionary(zip(done, report.lines), uniquingKeysWith: { first, _ in first })
                        .filter { !unclear.contains($0.key) }
                    let stored = self.storedLines(run, domains)
                    let lines = zip(domains, stored).map { fresh[$0] ?? $1 }
                    var shown = header + stamp + [self.summarize(run, lines)] + lines
                    self.clearPassing(run, domains)
                    let outcome = failureOutcome(failed: report.failed, downEverywhere: report.downEverywhere,
                                                 failsOnEveryServer: run.failsOnEveryServer, watch: watch, allowSwitch: allowSwitch)
                    guard outcome == .switchServer else {
                        switch outcome {
                        case .failsOnEveryServer(let sites):
                            shown.append("⚠ \(sites.joined(separator: ", ")) didn’t load on any server tried, so the server stays. "
                                         + "Test All Servers in Settings → Advanced tries every one.")
                        case .mayBeDown:
                            shown.append("⚠ These sites don’t answer over your normal route either, so they may be down. The server stays.")
                        default: break
                        }
                        self.setChecking(run, false)
                        self.show(run, shown)
                        return
                    }
                    // Sites fail on every server while the engine is gone, so it is asked first.
                    DispatchQueue.global(qos: .userInitiated).async { [report, shown] in
                        let engineUp = dockerEngineAnswers()
                        DispatchQueue.main.async {
                            guard self.runs[run.name] === run, run.networkGeneration == generation, run.isActive else { return }
                            guard engineUp else { self.engineWentAway(); return }
                            self.switchServer(run, domains: domains, failed: report.failed, shown: shown,
                                              reusing: onlyNew ? .recentPasses : .none)
                        }
                    }
                }
            }
        }
    }

    /// The line above the check's results, such as "2 of 5 sites don’t open through the VPN." Also counts the failed ones.
    private func summarize(_ run: ProfileRun, _ lines: [String]) -> String {
        let failed = lines.filter { $0.hasPrefix("✗") }.count
        let unchecked = lines.filter { $0.hasPrefix("…") }.count
        let unclear = lines.filter { $0.hasPrefix("?") }.count
        // Zones have no result.
        let sites = lines.filter { !$0.hasPrefix("–") }.count
        run.failedCount = failed
        run.unclearCount = unclear
        guard sites > 0 else { return "The VPN is connected. Whole zones aren’t checked." }
        return failed > 0 ? "\(failed) of \(sites) sites \(failed == 1 ? "doesn’t" : "don’t") open through the VPN."
            : unchecked > 0 ? "\(unchecked) of \(sites) sites \(unchecked == 1 ? "hasn’t" : "haven’t") been checked yet."
            : unclear > 0 ? "\(sites - unclear) of \(sites) sites open through the VPN. \(unclear) \(unclear == 1 ? "answers" : "answer") with an error on every server tried."
            : "All \(sites) sites open through the VPN."
    }

    /// Sites that don't fail on the server in use are neither down nor failing everywhere any more.
    private func clearPassing(_ run: ProfileRun, _ domains: [String]) {
        guard let server = Pool.load(run.name).currentServer else { return }
        let passing = domains.filter { server.results[$0]?.isFailure == false }
        run.failsOnEveryServer.subtract(passing)
        run.downDirect.subtract(passing)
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

    /// Stores the window's check as the current server's result for the domains it covered; with none, that
    /// the tunnel started.
    private func recordCheck(_ run: ProfileRun, domains: [String], _ report: DomainReport) {
        try? Pool.update(run.name) { pool in
            guard let index = pool.servers.firstIndex(where: { $0.address == pool.current }) else { return }
            pool.record(at: index, domains: domains, failed: report.failed, refused: report.refused)
        }
        settingsWindow?.servers?.reload()
    }

    /// Whether Switch Server applies: the VPN is connected, nothing else runs for it, and another ticked server is left.
    func canSwitchServer(_ name: String) -> Bool {
        guard ProfileStore.names().contains(name) else { return false }
        let run = self.run(name)
        return menuActionsEnabled && run.isActive && run.tunnel.isReady && !run.checking && !run.serverTesting && !busy
            && dockerMissing == nil && !onHold && !Pool.alternatives(Pool.load(name), domains: run.settings.domains).isEmpty
    }

    /// Switch Server on a VPN's right-click menu: leaves the server in use for the next ticked one that loads every domain.
    func switchServerNow(_ name: String) {
        guard ProfileStore.names().contains(name) else { return }
        let run = self.run(name)
        guard menuActionsEnabled, run.isActive, !run.checking, !run.serverTesting, !busy, dockerMissing == nil, !onHold else { return }
        let domains = run.settings.domains
        guard !Pool.alternatives(Pool.load(name), domains: domains).isEmpty else {
            // Nothing to switch to: say so without touching the state of the check.
            show(run, [run.results, "No other ticked server to try. Test or tick more in Settings → Advanced."].filter { !$0.isEmpty })
            return
        }
        setChecking(run, true)
        switchServer(run, domains: run.settings.domains, failed: [], shown: [])
    }

    /// With no `failed` domains, the switch was asked for rather than caused by a failure.
    /// `reusing` says which stored results spare the other servers a check of those sites.
    private func switchServer(_ run: ProfileRun, domains: [String], failed: [String], shown: [String],
                              reusing: ReusedResults = .none) {
        let pool = Pool.load(run.name)
        let from = pool.current ?? "the current server"
        let candidates = switchCandidates(pool, domains: domains, reusing: reusing)
        run.serversTried = candidates.count + 1
        // Each server takes a tunnel start and a domain check, so a switch tries only the best few.
        var failingEverywhere = Set(failed)
        var triedWithResult = 0
        let reason = failed.isEmpty ? "you asked to switch away from server \(from)."
            : "\(failed.joined(separator: ", ")) \(failed.count == 1 ? "fails" : "fail") on server \(from)."
        let cause: EventCode = failed.isEmpty ? .asked : .sitesFailed
        guard !candidates.isEmpty else {
            EventLog.record(.switchFailed, profile: run.name, code: .noOtherServer)
            setChecking(run, false)
            show(run, shown + ["No other ticked server to try. Test or tick more in Settings → Advanced."])
            return
        }
        let lead = failed.isEmpty ? "" : "✗ \(reason) "
        // Several servers are tested at once, and one can come up again when it is tested twice, so each keeps its line.
        var lines: [String: Int] = [:]
        var underTest: Set<String> = []
        var log = [failed.isEmpty ? "Switching away from server \(from)…" : "✗ \(reason) Switching servers…"]
        show(run, log)
        run.serverTesting = true
        showTunnelStates()
        run.tunnel.testServers(candidates.map(\.address), domains: domains, stopAtFirstPass: true, tickReachable: false,
                               reusing: reusing,
                               progress: { [weak self, weak run] index, address, result in
            guard let self, let run, self.runs[run.name] === run else { return }
            if let result {
                underTest.remove(address)
                let failedHere = result.error.map { _ in "tunnel didn’t start" }
                    ?? (result.failed(in: domains).isEmpty ? nil : result.failed(in: domains).joined(separator: ", ") + " failed")
                log[lines[address] ?? log.count - 1] = failedHere.map { "✗ \(address): \($0)" } ?? "✓ \(address): \(withoutZones(domains).isEmpty ? "connects" : "every domain loads")"
                if result.error == nil {
                    triedWithResult += 1
                    failingEverywhere.formIntersection(result.failed(in: domains))
                }
                // One that passes ends the other tests.
                if failedHere == nil {
                    for other in underTest { if let line = lines[other] { log[line] = "– \(other): not needed any more" } }
                }
            } else {
                underTest.insert(address)
                let line = "Trying server \(address) (\(index + 1) of \(candidates.count))…"
                if let known = lines[address] { log[known] = line } else { lines[address] = log.count; log.append(line) }
            }
            self.show(run, log)
            self.settingsWindow?.servers?.reload()
        }, completion: { [weak self, weak run] passed, failure, problem in
            guard let self, let run, self.runs[run.name] === run else { return }
            if problem?.code == .engineStopped { self.engineWentAway(); return }
            run.serverTesting = false
            // The test used the list it started with: sites removed meanwhile lose the results it stored for them.
            let remaining = run.settings.domains
            Pool.pruneResults(run.name, keeping: remaining)
            failingEverywhere.formIntersection(remaining)
            self.showTunnelStates()
            self.settingsWindow?.servers?.reload()
            let pool = Pool.load(run.name)
            let current = pool.current ?? "?"
            let unclear = Set(pool.currentServer?.unclear(in: remaining) ?? [])
            failingEverywhere.subtract(unclear)
            let refusing = failed.filter(unclear.contains)
            let note: String
            if let failure {
                EventLog.record(.switchFailed, profile: run.name, code: .noServerWorks)
                note = "\(lead)No ticked server worked, and the tunnel didn’t restart: \(failure)"
            } else if let problem, passed == nil {
                EventLog.record(.switchFailed, profile: run.name, code: EventCode(problem))
                note = "\(lead)The other servers couldn’t be tested: \(problem.message) Using \(current)."
            } else if let passed {
                EventLog.record(.switched, profile: run.name, server: pool.number(of: passed.address), from: pool.number(of: from),
                                code: cause, count: failed.isEmpty ? nil : failed.count)
                note = "Switched from server \(from) to \(passed.address) because \(reason.prefix(1).lowercased() + reason.dropFirst())"
            } else if !refusing.isEmpty, pool.currentServer?.failed(in: remaining).isEmpty == true {
                EventLog.record(.switchFailed, profile: run.name, code: .refusedEverywhere)
                note = "Switching doesn’t help: \(refusing.joined(separator: ", ")) \(refusing.count == 1 ? "answers" : "answer") with an error on all "
                    + "\(candidates.count + 1) servers tried. Using \(current)."
            } else {
                EventLog.record(.switchFailed, profile: run.name, code: .noServerWorks)
                // The count includes the server it started on, as the site rows' "N servers tried" does.
                note = "\(lead)None of the \(candidates.count + 1) servers tried \(withoutZones(remaining).isEmpty ? "connects" : "opens every site"); "
                    + "using \(current). Test All Servers in Settings → Advanced tries every one."
                if triedWithResult > 0 { run.failsOnEveryServer.formUnion(failingEverywhere) }
            }
            self.runDomainCheck(run, allowSwitch: false, note: note, scope: .afterServerTest)
        })
    }

    private func setChecking(_ run: ProfileRun, _ value: Bool) {
        run.checking = value
        // Sites added during the check get their own check next, so this one isn't the finished one.
        if !value, !run.serverTesting, run.recheckPending {
            run.recheckPending = false
            if run.isActive, !quitting, !Pool.uncheckedDomains(run.name, run.settings.domains).isEmpty {
                DispatchQueue.main.async { [weak self, weak run] in
                    guard let self, let run, self.runs[run.name] === run, !run.checking, !run.serverTesting else { return }
                    self.runDomainCheck(run, scope: .newSites)
                }
                updateCheckButton()
                updateLaunchEnabled()
                showTunnelStates()
                return
            }
        }
        // Switching servers ends with a second check, so the first one isn't the finished one.
        if !value && !run.serverTesting { run.checkFinished = true }
        updateCheckButton()
        if let pane = settingsWindow?.servers { pane.setTesting(self.run(pane.profile).checking) }
        updateLaunchEnabled()
        showTunnelStates()
        // A launch that waited for this check goes ahead once every domain passes.
        if !value, !run.serverTesting, launchAfterCheck == run.name {
            launchAfterCheck = nil
            let pool = Pool.load(run.name)
            let domains = run.settings.domains
            if pool.servers.first(where: { $0.address == pool.current })?.reachable(for: domains) == true, !quitting {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    // Nobody clicked now, so what is being typed may be half a name.
                    guard !self.siteList.isEditing else {
                        self.status.stringValue = "The sites are checked. Finish your edit, then open the browser."
                        self.endMenuLaunchWithoutLaunching()
                        return
                    }
                    self.beginLaunch()
                }
            } else {
                endMenuLaunchWithoutLaunching()
            }
        }
    }

    /// Check Again shows only while a site fails, as the one thing to do about it; when every site works there is
    /// nothing to act on, and Check Sites (right-click the VPN) is there for a site that fails only in the browser.
    private func updateCheckButton() {
        guard let run = selectedRun, run.isActive, run.tunnel.isReady, run.failedCount > 0, !run.checking, !run.serverTesting,
              dockerMissing == nil, !onHold else {
            checkAgainButton.isHidden = true
            return
        }
        checkAgainButton.isHidden = false
        // Greyed out while the browser launches or SiteHop quits.
        checkAgainButton.isEnabled = canCheckSites(run.name)
    }

    /// Launch waits until every running tunnel has finished its domain check, so the browser starts on checked tunnels.
    /// Test All Servers leaves the checked tunnel in use, so launch doesn't wait for it.
    private func updateLaunchEnabled() {
        let active = activeRuns
        launch.isEnabled = !busy && !quitting && selectedBrowser != nil && !active.isEmpty && dockerMissing == nil && !onHold
            && active.allSatisfy { (!$0.checking || $0.testingAll) && $0.checkFinished }
        launch.toolTip = launch.isEnabled ? nil
            : offline ? "Needs a network connection."
            : engineStopped ? "Needs the Docker engine running."
            : dockerMissing != nil ? "Needs a Docker engine with its command line tool. See the message above."
            : selectedBrowser == nil ? "Needs a Chromium-based browser, such as Chrome, Edge or Opera."
            : active.isEmpty ? "Add a site first." : "Available once every site has been checked."
    }

    /// Checks every running tunnel again, and restarts a failed one. Runs every `watchInterval`.
    private func watch() {
        guard !busy, !quitting, !onHold else { return }
        for run in activeRuns {
            switch watchAction(state: run.tunnel.state, checking: run.checking, serverTesting: run.serverTesting,
                               domains: run.settings.domains) {
            case .check: runDomainCheck(run, watch: true)
            case .checkConnection: checkConnection(run)
            case .restart: run.tunnel.start()
            case .nothing: break
            }
        }
    }

    // MARK: Menu bar

    /// How a profile's tunnel is doing, with the words the menu shows for it.
    private func health(_ run: ProfileRun) -> (ProfileHealth, String) {
        guard run.isActive else { return (.off, "off, no sites") }
        if offline { return (.stopped, "offline") }
        if engineStopped { return (.stopped, "Docker isn’t running") }
        switch run.tunnel.state {
        case .idle: return (.stopped, "stopped")
        case .failed: return (.failing, "couldn’t connect")
        case .starting:
            return (.working, run.testingAll ? "testing servers…" : run.serverTesting ? "switching servers…" : "connecting…")
        case .ready:
            if run.serverTesting { return (.working, run.testingAll ? "testing servers…" : "switching servers…") }
            if run.checking { return (.working, "checking sites…") }
            let failures = run.failedCount
            if failures > 0 { return (.failing, "\(failures) site\(failures == 1 ? " doesn’t" : "s don’t") open") }
            if run.checkFinished, withoutZones(run.settings.domains).isEmpty { return (.ok, "connected") }
            return run.checkFinished ? (.ok, run.unclearCount > 0 ? "no site fails" : "every site works") : (.working, "waiting for the check…")
        }
    }

    /// Every profile as the menu shows it, in profile order.
    func statusProfiles() -> [StatusProfile] {
        ProfileStore.names().map { name in
            let (state, text) = health(run(name))
            return StatusProfile(name: name, health: state, state: text)
        }
    }

    var statusLaunchTitle: String { launch.title }
    var statusLaunchEnabled: Bool { launch.isEnabled && menuActionsEnabled }
    /// The line under Relaunch in the menu, which has no room for the window's reason.
    var statusLaunchNote: String? { launch.title.hasPrefix("Relaunch") ? "So the sites go through the VPNs" : nil }
    /// The browser's name when it already runs with the current rules, so the menu says so in place of the action.
    var statusBrowserCurrent: String? { launch.isHidden ? selectedBrowser?.name : nil }
    /// Whether a supported browser is installed; the menu says so under Open Browser when not.
    var hasBrowser: Bool { selectedBrowser != nil }

    /// False while quitting, and while the question about the browser is open, so the menu can't start anything meanwhile.
    var menuActionsEnabled: Bool { !quitting && !askingAboutQuit }

    /// Brings the window to the front, also from the menu bar.
    func showWindow() {
        showAsApp()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self] in self?.offerUpdateChecks() }
    }

    /// Open or Relaunch the browser in the menu: the same as the window's button.
    func launchFromMenu() {
        guard menuActionsEnabled, launch.isEnabled else { return }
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

    // MARK: Network

    /// The network went, came back or moved to another one. Offline, checks, server switches and tunnel starts wait,
    /// and anything under way is dropped, because it would blame the sites or servers for the missing network.
    /// Back online, or on another network, every VPN reconnects and checks its sites again.
    private func networkChanged(online: Bool) {
        offline = !online
        EventLog.record(online ? .networkBack : .networkLost)
        if online {
            scheduleReconnect("the network changed")
        } else {
            reconnect?.cancel()
            launchAfterCheck = nil
            runs.values.forEach(drop)
            if let pane = settingsWindow?.servers { pane.setTesting(run(pane.profile).checking) }
            updateLaunchEnabled()
            showTunnelStates()
        }
    }

    /// After sleep the tunnels' connections are usually gone. Offline, the network coming back reconnects them.
    @objc private func didWake() {
        EventLog.record(.woke)
        guard !onHold else { return }
        scheduleReconnect("the Mac woke from sleep", after: 5)
    }

    /// A wake often comes with network events of its own; whatever arrives meanwhile makes one reconnect, and going
    /// offline cancels it. A wake waits longer, so the network events that follow it come first.
    private func scheduleReconnect(_ reason: String, after delay: TimeInterval = 1) {
        reconnect?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reconnectAll(reason) }
        reconnect = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Restarts every VPN's tunnel, so it connects afresh over the network as it is now, then checks its sites as
    /// when it first connected, switching servers if one fails. Tunnels that waited for the network start now.
    private func reconnectAll(_ reason: String) {
        guard !onHold, !quitting else { return }
        for run in activeRuns {
            drop(run)
            if !run.tunnel.isIdle { run.tunnel.stop {} }
            run.results = "Reconnecting at \(timeFormat.string(from: Date())): \(reason)."
        }
        if let pane = settingsWindow?.servers { pane.setTesting(run(pane.profile).checking) }
        startActiveTunnels()
    }

    /// Forgets a check or server test under way: its results would come from a network that is gone.
    private func drop(_ run: ProfileRun) {
        run.networkGeneration += 1
        run.checkingDomains = []
        run.recheckPending = false
        run.checking = false
        run.checkFinished = false
        guard run.serverTesting else { return }
        run.serverTesting = false
        run.testingAll = false
        // Stopping the tunnel ends the test; the tunnel starts again when the network allows.
        run.tunnel.stop {}
        let abandon = run.onAbandon
        run.onAbandon = nil
        abandon?()
    }

    // MARK: Docker engine

    /// An engine app such as Docker Desktop quit. If the engine went with it, the VPNs wait for it rather than blame
    /// their servers; another engine may still answer, so it is asked until it stops or half a minute passes.
    private func engineAppQuit(_ id: String) {
        guard !quitting, !engineStopped, !activeRuns.isEmpty else { return }
        // The app quits before its engine has shut down, so the engine gets half a minute to stop answering.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let deadline = Date().addingTimeInterval(30)
            var engineUp = dockerEngineAnswers()
            while engineUp, Date() < deadline {
                Thread.sleep(forTimeInterval: 1)
                engineUp = dockerEngineAnswers()
            }
            NSLog("SiteHop docker: %@ quit, engine %@", id, engineUp ? "still answers" : "stopped")
            DispatchQueue.main.async { if !engineUp { self?.engineWentAway() } }
        }
    }

    /// Stops what depended on the engine and shows that it is gone. Its containers went with it.
    private func engineWentAway() {
        guard !quitting, !engineStopped else { return }
        engineStopped = true
        EventLog.record(.dockerStopped)
        reconnect?.cancel()
        launchAfterCheck = nil
        for run in activeRuns {
            drop(run)
            if !run.tunnel.isIdle { run.tunnel.stop {} }
            run.exit = nil
            run.results = "The Docker engine stopped at \(timeFormat.string(from: Date()))."
        }
        if let pane = settingsWindow?.servers { pane.setTesting(run(pane.profile).checking) }
        updateLaunchEnabled()
        showTunnelStates()
        waitForEngine()
    }

    /// Asks every few seconds whether the engine is back, then reconnects the VPNs. An engine app that opens isn't enough
    /// to go by: Colima has none, and Docker Desktop can restart its engine without quitting.
    private func waitForEngine() {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) { [weak self] in
            let started = dockerEngineAnswers()
            DispatchQueue.main.async {
                guard let self, self.engineStopped, !self.quitting else { return }
                guard started else { self.waitForEngine(); return }
                self.engineStopped = false
                EventLog.record(.dockerBack)
                self.reconnectAll("Docker started again")
            }
        }
    }

    // MARK: Servers

    // MARK: Dock icon and menus

    /// While a SiteHop window is open, SiteHop is a regular app: its menus show at the top of the screen, and it has a
    /// Dock icon and a place in ⌘-Tab. A menu bar-only (accessory) app gets neither, so its window would have no menus.
    /// Set before activating, because the menu bar follows the policy the app had when it became active.
    func showAsApp() {
        guard NSApp.activationPolicy() != .regular else { return }
        NSApp.setActivationPolicy(.regular)
    }

    /// The windows that keep SiteHop a regular app: the main window and Settings, open or minimised. Not alerts or the About panel.
    private var hasOpenWindow: Bool {
        NSApp.windows.contains { !($0 is NSPanel) && $0.styleMask.contains(.titled) && ($0.isVisible || $0.isMiniaturized) }
    }

    /// Back to the menu bar only once the last SiteHop window closes.
    @objc private func windowClosed(_ notification: Notification) {
        // The closing window still counts as visible until it is gone.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.quitting, !self.hasOpenWindow, NSApp.activationPolicy() == .regular else { return }
            NSApp.setActivationPolicy(.accessory)
            // Without a window to show, give the menus at the top of the screen back to the app underneath.
            if NSApp.modalWindow == nil { NSApp.hide(nil) }
        }
    }

    /// Opens Settings, on a tab when given.
    func showSettings(_ tab: SettingsWindow.Tab? = nil, vpn: String? = nil) {
        let settings = settingsWindow ?? SettingsWindow(launcher: self)
        settingsWindow = settings
        settings.show(tab, vpn: vpn)
    }

    @objc private func openSettings() { showSettings() }

    /// The VPN the main window shows; Settings → Advanced starts on it.
    var selectedProfile: String? { selectedName }

    /// Whether a domain check or server test of the VPN runs now.
    func isTesting(_ profile: String) -> Bool { run(profile).checking }

    /// Tests every server of the profile, ticks those that load every domain, and settles on one of them.
    /// With `onlyUnchecked`, each server is tested only on domains it has no recent result for.
    /// `progress` gets the text to show and the servers under test.
    func testAllServers(profile: String, onlyUnchecked: Bool = false, progress: @escaping (String, Set<String>) -> Void,
                                    completion: @escaping (String) -> Void) {
        let run = self.run(profile)
        guard !run.checking, dockerMissing == nil else { return }
        guard !onHold else {
            completion(offline ? "The Mac is offline. Test the servers once the network is back."
                       : "Docker isn’t running. Test the servers once it’s back.")
            return
        }
        let domains = run.settings.domains
        guard !domains.isEmpty else { completion("Add sites to this VPN first."); return }
        let addresses = Pool.load(profile).servers.map(\.address)
        guard !addresses.isEmpty else { completion("The server list is empty."); return }
        run.serverTesting = true
        run.testingAll = true
        run.onAbandon = { [weak self] in
            completion(self?.engineStopped == true ? "Stopped because Docker isn’t running. Test again once it’s back."
                       : "Stopped because the network changed. Test again once it’s back.")
        }
        setChecking(run, true)
        show(run, ["Testing \(addresses.count) servers…"])
        var underTest: [String] = []
        var tested: Set<String> = []
        run.tunnel.testServers(addresses, domains: domains, stopAtFirstPass: false, tickReachable: true,
                               reusing: onlyUnchecked ? .recent : .none,
                               progress: { [weak self, weak run] _, address, result in
            underTest.removeAll { $0 == address }
            if result == nil { underTest.append(address) } else { tested.insert(address) }
            let count = "Tested \(tested.count) of \(addresses.count) servers."
            let text = underTest.isEmpty ? count : "\(count) Testing \(underTest.joined(separator: ", "))…"
            if let self, let run, self.runs[run.name] === run { self.show(run, [text]) }
            progress(text, Set(underTest))
        }, completion: { [weak self, weak run] _, failure, problem in
            guard let self, let run, self.runs[run.name] === run else { return }
            if problem?.code == .engineStopped { self.engineWentAway(); return }
            run.serverTesting = false
            run.testingAll = false
            run.onAbandon = nil
            // Sites removed during the test lose the results it stored for them.
            let domains = run.settings.domains
            Pool.pruneResults(profile, keeping: domains)
            self.setChecking(run, false)
            let pool = Pool.load(profile)
            let passing = pool.servers.filter { $0.reachable(for: domains) == true }.count
            let tested = pool.servers.filter { $0.error == nil && !$0.results.isEmpty }
            run.serversTried = tested.count
            run.failsOnEveryServer = tested.isEmpty ? []
                : Set(domains.filter { domain in tested.allSatisfy { $0.results[domain]?.isFailure == true } })
            let onlyZones = withoutZones(domains).isEmpty
            let summary: String
            if let failure {
                summary = "Testing finished, but the VPN didn’t reconnect: \(failure)"
            } else if let problem {
                summary = "Testing ended early, so the ticks are unchanged. \(problem.message)"
            } else if passing == 0 {
                summary = "No server \(onlyZones ? "connects" : "opens every site"), so the ticks are unchanged."
            } else {
                summary = "\(passing) of \(addresses.count) servers \(onlyZones ? "connect" : "open every site") and are ticked. The VPN uses \(pool.current ?? "?")."
            }
            completion(summary)
            self.runDomainCheck(run, allowSwitch: false, note: summary, scope: .afterServerTest)
        })
    }

    /// Restarts the tunnel after the ticks changed, if its server is no longer ticked.
    func serversChanged(profile: String) {
        let run = self.run(profile)
        // A start would end a check or server test under way.
        guard run.isActive, !onHold, !run.checking, !run.serverTesting else { return }
        let pool = Pool.load(profile)
        if pool.servers.first(where: { $0.address == pool.current })?.enabled != true { run.tunnel.start() }
    }

    // MARK: Browser

    /// The browser chosen in Settings, or the first installed one.
    private var selectedBrowser: Browser? { Browser.saved }

    private var selectedMode: BrowserMode { BrowserMode.saved }

    /// Whether the running browser's rules differ from the choice in Settings about listed sites whose VPN is off.
    private var blockingChanged: Bool { launchedBlocking.map { $0 != blocksSitesWithoutVPN } ?? false }

    /// Finds a browser that has SiteHop's rules but wasn't started in this session: one left running at the last quit or a
    /// crash, or one that restarted itself, for example to update. From then on it is treated like one opened here.
    private func adoptBrowser() {
        guard !busy, observedApp?.isTerminated != false, let found = Browser.runningWithRules() else { return }
        observedApp = found.app
        observedBrowser = found.browser
        observedMode = found.rules.mode
        launchedRoutes = found.rules.routes
        launchedBlocking = found.rules.blocking
        // Its rules may still name the port of a VPN that was removed, which a new VPN must not get.
        Settings.reservedPorts.formUnion((found.rules.routes ?? []).map(\.port))
    }

    /// The browser or the way to open it changed in Settings, or a browser was installed or removed.
    @objc func browserChoiceChanged() {
        updateBrowserTexts()
        settingsWindow?.refresh()
    }

    /// The bottom of the window: Open Chrome when the browser doesn't have SiteHop's rules, Relaunch Chrome with a reason
    /// when it has old ones, nothing when everything is current, and a note when no supported browser is installed.
    private func updateBrowserTexts() {
        replaceUninstalledBrowser()
        adoptBrowser()
        let mode = selectedMode
        guard let browser = selectedBrowser else {
            noBrowser.isHidden = false
            launch.isHidden = true
            launch.title = "Open Browser"
            relaunchNote.isHidden = true
            updateLaunchEnabled()
            return
        }
        noBrowser.isHidden = true
        let ours = observedApp?.isTerminated == false
        let sameChoice = observedBrowser == browser && observedMode == mode
        let hasRules = ours && launchedRoutes != nil
        var reason: String?
        // Opening a browser whose usual profile already runs quits it first, so the button says Relaunch.
        let openVerb = mode == .usual && !browser.runningUsual().isEmpty ? "Relaunch" : "Open"
        if ours, !sameChoice, let old = observedBrowser {
            launch.title = "\(openVerb) \(browser.name)"
            reason = observedMode == .usual && !(mode == .usual && old == browser)
                ? "You changed the browser in Settings. Opening it relaunches your usual \(old.name) without SiteHop’s rules first."
                : "You changed the browser in Settings. Opening it quits the \(old.name) that has SiteHop’s rules."
        } else if ours, !hasRules {
            launch.title = "Relaunch \(browser.name)"
            reason = "\(browser.name) has the rules of an earlier session. Relaunch it so it uses your current lists."
        } else if ours {
            launch.title = "Relaunch \(browser.name)"
            reason = oldListReason(browser) ?? (blockingChanged
                ? "You changed what listed sites do when their VPN is off. Relaunch \(browser.name) to apply it." : nil)
        } else {
            launch.title = "\(openVerb) \(browser.name)"
            if openVerb == "Relaunch" {
                reason = "\(browser.name) is open without SiteHop’s rules. Relaunching keeps your tabs."
            }
        }
        // Nothing to do while the browser runs with the current rules; the menu bar says so.
        launch.isHidden = hasRules && sameChoice && routeChange() == nil && !blockingChanged
        relaunchNote.stringValue = reason ?? ""
        relaunchNote.isHidden = reason == nil
        updateLaunchEnabled()
    }

    /// When the chosen browser was uninstalled and another is installed, uses that one and says so.
    private func replaceUninstalledBrowser() {
        guard let id = UserDefaults.standard.string(forKey: browserKey),
              let chosen = Browser.known.first(where: { $0.id == id }), chosen.url == nil,
              let replacement = Browser.installed().first else { return }
        UserDefaults.standard.set(replacement.id, forKey: browserKey)
        status.stringValue = "\(chosen.name) isn’t installed anymore. Using \(replacement.name)."
        settingsWindow?.refresh()
    }

    @objc private func browserExited(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              Browser.known.contains(where: { $0.id == app.bundleIdentifier }) else { return }
        defer { updateBrowserTexts() }
        guard let observed = observedApp, app.processIdentifier == observed.processIdentifier else { return }
        let name = observedBrowser?.name ?? "The browser"
        observedApp = nil
        observedBrowser = nil
        observedMode = nil
        launchedRoutes = nil
        launchedBlocking = nil
        if !busy {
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
                EventLog.record(.browserFailed, code: .notQuit)
                finish("The browser didn’t quit. Close its windows, or quit it with ⌘Q, and try again.")
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: poll)
        }
        poll()
    }

    private func setBusy(_ value: Bool) {
        // Changes are refused while busy.
        if value { siteList.saveEdit() }
        busy = value
        updateLaunchEnabled()
        siteList.editable = !value && selectedName != nil
        vpnList.enabled = !value
        updateCheckButton()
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
        guard !busy, dockerMissing == nil, !onHold, let browser = selectedBrowser else { return }
        // The browser gets the sites as they are shown, so an edit under way counts. One that isn't a site stops the launch.
        guard siteList.saveEdit() else { finish(status.stringValue); return }
        do {
            let active = Settings.active()
            guard !active.isEmpty else { throw SetupError("Add a site to a VPN first.") }
            let launching = routes(active)
            let blocking = blocksSitesWithoutVPN
            let script = try makePAC(routes: launching, blocking: blocking)
            guard let app = browser.url else { throw SetupError("\(browser.name) is unavailable.") }
            // New or unchecked domains get their check first, so the browser doesn't start with rules that fail.
            if let run = selectedRun, run.isActive, !run.checkFinished {
                status.stringValue = "Checking the new sites first; the browser opens when they work."
                launchAfterCheck = run.name
                runDomainCheck(run, scope: .newSites)
                return
            }
            let mode = selectedMode
            launchingRoutes = launching
            launchingBlocking = blocking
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
                // A usual profile with SiteHop's rules that this launch doesn't replace (Settings now names the separate
                // profile or another browser) comes back without the rules, with its tabs, as when SiteHop quits.
                let leftUsual: Browser? = self.observedApp?.isTerminated == false && self.observedMode == .usual
                    && !(mode == .usual && self.observedBrowser == browser) ? self.observedBrowser : nil
                let open: @MainActor () -> Void = { self.openBrowser(browser, at: app, mode: mode, script: script) }
                guard !toQuit.isEmpty else { open(); return }
                self.status.stringValue = "Quitting \(leftUsual?.name ?? browser.name)…"
                self.quit(toQuit) {
                    guard let leftUsual else { open(); return }
                    self.status.stringValue = "Relaunching \(leftUsual.name) without SiteHop’s rules…"
                    self.reopenWithoutRules(leftUsual, then: open)
                }
            }
        } catch {
            finish(error.localizedDescription)
        }
    }

    /// Launches the browser with the rules.
    private func openBrowser(_ browser: Browser, at app: URL, mode: BrowserMode, script: String) {
        if mode == .usual && !browser.runningUsual().isEmpty {
            finish("\(browser.name) opened again before SiteHop could open it with the rules. Click Relaunch.")
            return
        }
        if mode == .separate {
            do {
                try FileManager.default.createDirectory(at: browser.dataDirectory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            } catch {
                finish(error.localizedDescription)
                return
            }
        }
        let options = NSWorkspace.OpenConfiguration()
        // A new instance is needed beside the usual one; for the usual profile the browser has just quit.
        options.createsNewApplicationInstance = mode == .separate
        options.arguments = browser.arguments(mode: mode, pac: script)
        NSWorkspace.shared.openApplication(at: app, configuration: options) { [self] opened, error in
            DispatchQueue.main.async { [self] in
                self.observedApp = opened
                self.observedBrowser = opened == nil ? nil : browser
                self.observedMode = opened == nil ? nil : mode
                self.launchedRoutes = opened == nil ? nil : self.launchingRoutes
                self.launchedBlocking = opened == nil ? nil : self.launchingBlocking
                self.updateBrowserTexts()
                if let error {
                    EventLog.record(.browserFailed, code: .notOpened)
                    self.finish(error.localizedDescription)
                    return
                }
                Settings.reservedPorts = []
                self.finish("\(browser.name) is open with SiteHop’s rules.", isError: false)
                // The question about automatic update checks waits for the next time the user opens the menu or window.
                Updates.shared.launchSucceeded()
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
