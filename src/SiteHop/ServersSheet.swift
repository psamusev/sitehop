import AppKit

/// A sheet listing a profile's servers with a tick for each and the last test result.
final class ServersSheet: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let profile: String
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 420), styleMask: [.titled],
                        backing: .buffered, defer: false)
    private weak var launcher: Launcher?
    private let table = NSTableView()
    private let info = NSTextField(wrappingLabelWithString: "")
    private let testAll = NSButton()
    private let testAgain = NSButton()
    private let done = NSButton()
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
        let title = NSTextField(labelWithString: "Servers for \(profile)")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        let explanation = NSTextField(wrappingLabelWithString: "The tunnel uses only ticked servers. Test All Servers checks each server only on domains it has no recent result for, then ticks those where every domain loads. Test Again checks every domain on every server.")
        explanation.textColor = .secondaryLabelColor
        info.textColor = .secondaryLabelColor
        info.font = .systemFont(ofSize: 12)

        for (identifier, heading, width) in [("use", "Use", 36.0), ("server", "Server", 170.0), ("result", "Last test", 380.0)] {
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
        done.title = "Done"
        done.bezelStyle = .rounded
        done.keyEquivalent = "\r"
        done.target = self
        done.action = #selector(close)
        let buttons = NSStackView(views: [testAll, testAgain, NSView(), done])
        buttons.distribution = .fill

        let stack = NSStackView(views: [title, explanation, scroll, info, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        panel.contentView = content
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),
            explanation.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 220),
            info.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    func reload() {
        pool = Pool.load(profile)
        table.reloadData()
        if !testing {
            let ticked = pool.servers.filter(\.enabled).count
            showInfo("\(pool.servers.count) servers, \(ticked) ticked. In use: \(pool.current ?? "none").")
        }
    }

    private var testing = false

    private func showInfo(_ text: String) {
        info.stringValue = text
        info.textColor = resultColor(for: text)
    }

    func setTesting(_ testing: Bool) {
        self.testing = testing
        testAll.isEnabled = !testing && launcher?.dockerMissing == nil
        testAll.toolTip = launcher?.dockerMissing == nil ? nil : "Needs a Docker engine with its command line tool."
        testAgain.isEnabled = testAll.isEnabled
        testAgain.toolTip = testAll.toolTip
        table.isEnabled = !testing
    }

    @objc private func runTests() { startTests(onlyUnchecked: true) }

    @objc private func runAgain() { startTests(onlyUnchecked: false) }

    private func startTests(onlyUnchecked: Bool) {
        launcher?.testAllServers(profile: profile, onlyUnchecked: onlyUnchecked, progress: { [weak self] text in
            self?.reload()
            self?.showInfo(text)
        }, completion: { [weak self] summary in
            self?.reload()
            self?.showInfo(summary)
        })
    }

    @objc private func close() {
        panel.sheetParent?.endSheet(panel)
    }

    @objc private func toggle(_ sender: NSButton) {
        let row = sender.tag
        guard pool.servers.indices.contains(row) else { return }
        let enabled = sender.state == .on
        try? Pool.update(profile) { $0.servers[row].enabled = enabled }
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
        var parts: [String] = []
        let domains = Settings.load(profile).domains
        if let checkedAt = server.checkedAt {
            let when = timeFormat.string(from: checkedAt)
            let failed = server.failed(in: domains)
            let missing = server.unchecked(in: domains)
            if let error = server.error {
                parts.append("✗ Tunnel didn’t start (\(error)) · \(when)")
            } else if !failed.isEmpty {
                parts.append("✗ \(failed.joined(separator: ", ")) failed · \(when)")
                if !missing.isEmpty { parts.append("\(Self.names(missing)) not tested yet") }
            } else if missing.isEmpty && !domains.isEmpty {
                parts.append("✓ Every domain loads · \(when)")
            } else if missing.count == domains.count {
                parts.append("Not tested with this list · \(when)")
            } else {
                parts.append("✓ \(domains.count - missing.count) loaded · \(Self.names(missing)) not tested yet · \(when)")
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
final class ImportChoice: NSObject {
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
