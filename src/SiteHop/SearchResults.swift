import AppKit

/// What a search found: the answer in one line, then the matching sites under the name of their VPN. A click or Return on a
/// site opens it in its VPN.
@MainActor final class SearchResults: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private enum Row: Equatable {
        case vpn(String)
        case site(vpn: String, SiteRow)

        /// The VPN and domain, which stay the same when the site's state changes.
        var id: [String] {
            switch self {
            case .vpn(let name): return [name]
            case .site(let vpn, let site): return [vpn, site.domain]
            }
        }
    }

    let view = NSStackView()
    private let answer = NSTextField(wrappingLabelWithString: "")
    private let table = KeyTable()
    private var rows: [Row] = []

    var onOpen: ((String, String) -> Void)?
    var onEscape: (() -> Void)?

    override init() {
        super.init()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("result"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.style = .inset
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        table.onReturn = { [weak self] row in self?.open(row) }
        table.onEscape = { [weak self] in self?.onEscape?() }
        table.setAccessibilityLabel("Search results")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        answer.font = .systemFont(ofSize: 15, weight: .semibold)
        answer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        [answer, scroll].forEach(view.addArrangedSubview)
        view.orientation = .vertical
        view.alignment = .leading
        view.spacing = 10
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        NSLayoutConstraint.activate([
            answer.widthAnchor.constraint(equalTo: view.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: view.widthAnchor),
        ])
    }

    func show(_ text: String, _ groups: [(vpn: String, sites: [SiteRow])]) {
        answer.stringValue = text
        let new = groups.flatMap { group in [.vpn(group.vpn)] + group.sites.map { Row.site(vpn: group.vpn, $0) } }
        guard new != rows else { return }
        // A site's state may change while its row is selected.
        let selected = rows.indices.contains(table.selectedRow) ? rows[table.selectedRow].id : nil
        rows = new
        table.reloadData()
        if let selected, let row = rows.firstIndex(where: { $0.id == selected }) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
    }

    /// Opens the result when there is exactly one.
    func openOnlyResult() -> Bool {
        let sites = rows.indices.filter { isSite($0) }
        guard sites.count == 1 else { return false }
        open(sites[0])
        return true
    }

    /// Gives the list the keyboard, with a site selected.
    func focus() {
        guard let first = rows.indices.first(where: { isSite($0) }) else { return }
        if table.selectedRow < 0 { table.selectRowIndexes(IndexSet(integer: first), byExtendingSelection: false) }
        view.window?.makeFirstResponder(table)
    }

    private func isSite(_ row: Int) -> Bool {
        guard rows.indices.contains(row), case .site = rows[row] else { return false }
        return true
    }

    private func open(_ row: Int) {
        guard rows.indices.contains(row), case .site(let vpn, let site) = rows[row] else { return }
        onOpen?(vpn, site.domain)
    }

    @objc private func rowClicked() { open(table.clickedRow) }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .site(_, let site) = rows[row], site.note != nil { return 42 }
        return 28
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { isSite(row) }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView()
        switch rows[row] {
        case .vpn(let vpn):
            let label = NSTextField(labelWithString: vpn)
            label.font = .systemFont(ofSize: 11, weight: .semibold)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
                label.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -4),
            ])
        case .site(let vpn, let site):
            let icon = siteIcon(site.state)
            let name = NSTextField(labelWithString: site.domain)
            name.font = .systemFont(ofSize: 13)
            name.lineBreakMode = .byTruncatingTail
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let text = NSStackView(views: [name])
            text.orientation = .vertical
            text.alignment = .leading
            text.spacing = 1
            if let note = siteNote(site) { text.addArrangedSubview(note) }
            cell.toolTip = "Show \(site.domain) in “\(vpn)”"
            for view in [icon, text] as [NSView] {
                view.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(view)
            }
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 16),
                icon.heightAnchor.constraint(equalToConstant: 16),
                text.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
            ])
        }
        return cell
    }
}
