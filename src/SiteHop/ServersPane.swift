import AppKit

/// A VPN's servers with a tick for each and the last test result, shown in Settings → Advanced.
@MainActor final class ServersPane: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let profile: String
    let view = NSView()
    private weak var launcher: Launcher?
    private let table = NSTableView()
    private let info = NSTextField(wrappingLabelWithString: "")
    private let testAll = NSButton()
    private let testAgain = NSButton()
    private let atOnce = NSPopUpButton()
    private var pool = ServerPool()
    private let timeFormat: DateFormatter = {
        let format = DateFormatter()
        format.dateStyle = .short
        format.timeStyle = .short
        format.doesRelativeDateFormatting = true
        return format
    }()

    init(profile: String, launcher: Launcher) {
        self.profile = profile
        self.launcher = launcher
        super.init()
        let explanation = NSTextField(wrappingLabelWithString: "SiteHop uses only ticked servers. Test All Servers checks each server on the sites it has no recent result for, then ticks those where every site loads. Test Again checks every site on every server. The VPN stays in use meanwhile, unless its plan allows only one connection.")
        explanation.textColor = .secondaryLabelColor
        explanation.font = .systemFont(ofSize: 12)
        info.textColor = .secondaryLabelColor
        info.font = .systemFont(ofSize: 12)

        for (identifier, heading, width) in [("use", "Use", 36.0), ("server", "Server", 170.0), ("result", "Last test", 360.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
            column.title = heading
            column.width = width
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 22
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        testAll.title = "Test All Servers"
        testAll.bezelStyle = .rounded
        testAll.target = self
        testAll.action = #selector(runTests)
        testAgain.title = "Test Again"
        testAgain.bezelStyle = .rounded
        testAgain.target = self
        testAgain.action = #selector(runAgain)
        atOnce.addItems(withTitles: serversAtOnceChoices.map(String.init))
        atOnce.target = self
        atOnce.action = #selector(atOnceChosen)
        atOnce.setAccessibilityLabel("Servers to test at once")
        let buttons = NSStackView(views: [testAll, testAgain, NSView(), NSTextField(labelWithString: "Servers to test at once:"), atOnce])
        buttons.distribution = .fill
        let atOnceNote = NSTextField(wrappingLabelWithString: "For every VPN, also when SiteHop switches servers by itself. Each server under test uses one more connection to your VPN provider. If your plan doesn’t allow that many, SiteHop tests fewer at once.")
        atOnceNote.textColor = .secondaryLabelColor
        atOnceNote.font = .systemFont(ofSize: 12)

        let stack = NSStackView(views: [explanation, scroll, info, buttons, atOnceNote])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: view.topAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            explanation.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 160),
            info.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
            atOnceNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    func reload() {
        pool = Pool.load(profile)
        table.reloadData()
        atOnce.selectItem(withTitle: String(serversTestedAtOnce))
        if !testing {
            let ticked = pool.servers.filter(\.enabled).count
            showInfo("\(pool.servers.count) server\(pool.servers.count == 1 ? "" : "s"), \(ticked) ticked. In use: \(pool.current ?? "none").")
        }
    }

    private var testing = false
    /// The servers under test; their rows say so.
    private var testedAddresses: Set<String> = []

    private func showInfo(_ text: String) {
        info.stringValue = text
        info.textColor = resultColor(for: text)
    }

    func setTesting(_ testing: Bool) {
        let changed = testing != self.testing
        self.testing = testing
        // The table alone being disabled leaves its checkboxes clickable.
        if changed { table.reloadData() }
        if !testing { testedAddresses = [] }
        testAll.isEnabled = !testing && launcher?.dockerMissing == nil
        testAll.toolTip = launcher?.dockerMissing == nil ? nil : "Needs a Docker engine with its command line tool."
        testAgain.isEnabled = testAll.isEnabled
        testAgain.toolTip = testAll.toolTip
        table.isEnabled = !testing
    }

    @objc private func runTests() { startTests(onlyUnchecked: true) }

    @objc private func runAgain() { startTests(onlyUnchecked: false) }

    private func startTests(onlyUnchecked: Bool) {
        launcher?.testAllServers(profile: profile, onlyUnchecked: onlyUnchecked, progress: { [weak self] text, addresses in
            self?.testedAddresses = addresses
            self?.reload()
            self?.showInfo(text)
        }, completion: { [weak self] summary in
            self?.testedAddresses = []
            self?.reload()
            self?.showInfo(summary)
        })
    }

    /// Counts from the next test on.
    @objc private func atOnceChosen() {
        UserDefaults.standard.set(atOnce.indexOfSelectedItem + serversAtOnceChoices.lowerBound, forKey: serversAtOnceKey)
    }

    @objc private func toggle(_ sender: NSButton) {
        guard !testing, pool.servers.indices.contains(sender.tag) else { reload(); return }
        // The stored list may have changed since this one was shown, so the server is found by its address.
        let (server, enabled) = (pool.servers[sender.tag], sender.state == .on)
        try? Pool.update(profile) { pool in
            for index in pool.servers.indices where pool.servers[index].host == server.host && pool.servers[index].address == server.address {
                pool.servers[index].enabled = enabled
            }
        }
        reload()
        launcher?.serversChanged(profile: profile)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { pool.servers.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let server = pool.servers[row]
        switch tableColumn?.identifier.rawValue {
        case "use":
            let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggle(_:)))
            box.state = server.enabled ? .on : .off
            box.tag = row
            box.isEnabled = !testing
            return box
        case "server":
            let label = NSTextField(labelWithString: server.address + (server.address == pool.current ? "  ● in use" : ""))
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: server.address == pool.current ? .semibold : .regular)
            label.toolTip = server.host
            return label
        default:
            let label = NSTextField(labelWithString: describe(server))
            label.font = .systemFont(ofSize: 12)
            label.textColor = resultColor(for: label.stringValue)
            label.lineBreakMode = .byTruncatingTail
            label.toolTip = label.stringValue
            return label
        }
    }

    private func describe(_ server: PoolServer) -> String {
        if testedAddresses.contains(server.address) { return "Testing…" }
        var parts: [String] = []
        let domains = Settings.load(profile).domains
        let sites = withoutZones(domains)
        if let checkedAt = server.checkedAt {
            let when = timeFormat.string(from: checkedAt)
            let failed = server.failed(in: domains)
            let missing = server.unchecked(in: domains)
            if let error = server.error {
                parts.append("✗ Tunnel didn’t start (\(error)) · \(when)")
            } else if !failed.isEmpty {
                parts.append("✗ \(failed.joined(separator: ", ")) failed · \(when)")
                if !missing.isEmpty { parts.append("\(Self.names(missing)) not tested yet") }
            } else if sites.isEmpty && !domains.isEmpty {
                parts.append("✓ Connects · \(when)")
            } else if missing.isEmpty && !sites.isEmpty {
                let unclear = server.unclear(in: domains)
                parts.append(unclear.isEmpty ? "✓ Every site loads · \(when)"
                    : "✓ No site fails · error from every server: \(Self.names(unclear)) · \(when)")
            } else if missing.count == sites.count {
                parts.append("Not tested with this list · \(when)")
            } else {
                parts.append("✓ \(sites.count - missing.count) loaded · \(Self.names(missing)) not tested yet · \(when)")
            }
        } else {
            parts.append("Not tested")
        }
        if !server.inDNS { parts.append("not in the provider’s current list") }
        return parts.joined(separator: " · ")
    }

    /// Up to three domain names, then "and N more".
    private static func names(_ domains: [String]) -> String { listDomains(domains) }
}

/// Keeps the suggested name in step with the profile chosen from a zip.
@MainActor final class ImportChoice: NSObject {
    let source: ProfileSource
    let name: NSTextField
    init(source: ProfileSource, name: NSTextField) {
        self.source = source
        self.name = name
    }
    @objc func changed(_ sender: NSPopUpButton) {
        name.stringValue = source.suggestedName(for: source.profiles[max(0, sender.indexOfSelectedItem)])
    }
}
