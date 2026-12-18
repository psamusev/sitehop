import AppKit

extension ProfileHealth {
    /// The dot colour, the same as the menu bar's.
    var color: NSColor {
        switch self {
        case .off, .stopped: return .systemGray
        case .working: return .systemOrange
        case .ok: return .systemGreen
        case .failing: return .systemRed
        }
    }
}

/// A filled circle in a status colour.
func statusDot(_ color: NSColor, size: CGFloat = 10) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
        color.setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
        return true
    }
    image.isTemplate = false
    return image
}

/// How a site is doing on its VPN, as its row shows it.
enum SiteState: Equatable {
    case works, fails, checking, unchecked
    /// It answers with an error such as 403 on every server tried, which may be all its home page ever does.
    case unclear
    /// The VPN isn't connected, so the site can't be checked now.
    case waiting
    /// A whole zone such as `*.com`, which has no page to check.
    case zone
}

/// One site row of the main window.
struct SiteRow: Equatable {
    let domain: String
    let state: SiteState
    /// One plain line under the site: why it fails, or that another VPN lists it too. Nil when there's nothing to say.
    var note: String?
    var noteIsWarning = false
}

/// A table that reports the Delete key, for removing the selected row.
final class KeyTable: NSTableView {
    var onDelete: ((Int) -> Void)?

    override func keyDown(with event: NSEvent) {
        // Delete (backspace) and forward delete.
        if event.keyCode == 51 || event.keyCode == 117, selectedRow >= 0, let onDelete {
            onDelete(selectedRow)
            return
        }
        super.keyDown(with: event)
    }

    /// A table lets a click put the cursor in a text field only when the field's row is selected, and the
    /// "Add a site" row is never selected; so a click on an editable field goes to the field at once.
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
        if let field = responder as? NSTextField, field.isEditable { return true }
        return super.validateProposedFirstResponder(responder, for: event)
    }
}

/// The sidebar: the VPNs with a status dot each, and + and − under them, as in System Settings and Mail.
@MainActor final class VPNList: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    let view = NSStackView()
    private let table = KeyTable()
    private let buttons = NSSegmentedControl()
    private var items: [(name: String, color: NSColor, tip: String)] = []
    private var reloading = false

    var onSelect: ((String) -> Void)?
    var onAdd: (() -> Void)?
    var onRemove: ((String) -> Void)?
    var onRename: ((String) -> Void)?
    var onChangeCredentials: ((String) -> Void)?
    var onShowServers: ((String) -> Void)?
    var onSwitchServer: ((String) -> Void)?
    var onCheckSites: ((String) -> Void)?
    /// Whether Check Sites applies to a VPN right now: it is connected and idle.
    var canCheckSites: ((String) -> Bool)?
    /// Whether Switch Server applies to a VPN right now: it is connected, idle, and has another ticked server.
    var canSwitchServer: ((String) -> Bool)?

    override init() {
        super.init()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("vpn"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.style = .sourceList
        table.rowHeight = 24
        table.dataSource = self
        table.delegate = self
        table.onDelete = { [weak self] row in
            guard let self, self.items.indices.contains(row) else { return }
            self.onRemove?(self.items[row].name)
        }
        let menu = NSMenu()
        // Switch Server is greyed out when it doesn't apply, which AppKit's auto-enabling would undo.
        menu.autoenablesItems = false
        menu.delegate = self
        table.menu = menu
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        buttons.segmentStyle = .smallSquare
        buttons.trackingMode = .momentary
        buttons.segmentCount = 2
        buttons.setImage(NSImage(named: NSImage.addTemplateName), forSegment: 0)
        buttons.setImage(NSImage(named: NSImage.removeTemplateName), forSegment: 1)
        buttons.setToolTip("Add VPN…", forSegment: 0)
        buttons.setToolTip("Remove VPN…", forSegment: 1)
        buttons.setWidth(28, forSegment: 0)
        buttons.setWidth(28, forSegment: 1)
        buttons.target = self
        buttons.action = #selector(buttonClicked)

        view.orientation = .vertical
        view.alignment = .leading
        view.spacing = 0
        view.addArrangedSubview(scroll)
        view.addArrangedSubview(buttons)
        view.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 10, right: 0)
        view.setCustomSpacing(6, after: scroll)
        NSLayoutConstraint.activate([
            scroll.widthAnchor.constraint(equalTo: view.widthAnchor),
        ])
        buttons.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10).isActive = true
    }

    /// Shows the VPNs, each with its dot colour and a tooltip, and selects one.
    func reload(_ items: [(name: String, color: NSColor, tip: String)], selected: String?) {
        reloading = true
        defer { reloading = false }
        self.items = items
        table.reloadData()
        if let selected, let row = items.firstIndex(where: { $0.name == selected }) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else {
            table.deselectAll(nil)
        }
        buttons.setEnabled(selected != nil && enabled, forSegment: 1)
    }

    var enabled = true {
        didSet {
            buttons.setEnabled(enabled, forSegment: 0)
            buttons.setEnabled(enabled && table.selectedRow >= 0, forSegment: 1)
        }
    }

    @objc private func buttonClicked() {
        if buttons.selectedSegment == 0 {
            onAdd?()
        } else if items.indices.contains(table.selectedRow) {
            onRemove?(items[table.selectedRow].name)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row]
        // A table cell view with its image and text field, so the selection draws them as macOS does.
        let cell = NSTableCellView()
        let dot = NSImageView(image: statusDot(item.color))
        let label = NSTextField(labelWithString: item.name)
        label.lineBreakMode = .byTruncatingTail
        cell.imageView = dot
        cell.textField = label
        cell.toolTip = "\(item.name): \(item.tip)"
        for view in [dot, label] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(view)
        }
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            dot.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 10),
            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 7),
            label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !reloading, items.indices.contains(table.selectedRow) else { return }
        buttons.setEnabled(enabled, forSegment: 1)
        onSelect?(items[table.selectedRow].name)
    }

    /// Right-click: Rename…, Change Username and Password…, Show Servers, Check Sites, Switch Server and Remove VPN… for the clicked VPN.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard items.indices.contains(table.clickedRow), enabled else { return }
        let name = items[table.clickedRow].name
        for (title, action) in [("Rename…", #selector(renameClicked(_:))),
                                ("Change Username and Password…", #selector(credentialsClicked(_:))),
                                ("Show Servers", #selector(serversClicked(_:)))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = name
            menu.addItem(item)
        }
        let check = NSMenuItem(title: "Check Sites", action: #selector(checkClicked(_:)), keyEquivalent: "")
        check.target = self
        check.representedObject = name
        check.isEnabled = canCheckSites?(name) ?? false
        menu.addItem(check)
        let switchServer = NSMenuItem(title: "Switch Server", action: #selector(switchClicked(_:)), keyEquivalent: "")
        switchServer.target = self
        switchServer.representedObject = name
        switchServer.isEnabled = canSwitchServer?(name) ?? false
        menu.addItem(switchServer)
        menu.addItem(.separator())
        let remove = NSMenuItem(title: "Remove VPN…", action: #selector(removeClicked(_:)), keyEquivalent: "")
        remove.target = self
        remove.representedObject = name
        menu.addItem(remove)
    }

    @objc private func renameClicked(_ sender: NSMenuItem) { (sender.representedObject as? String).map { onRename?($0) } }
    @objc private func credentialsClicked(_ sender: NSMenuItem) { (sender.representedObject as? String).map { onChangeCredentials?($0) } }
    @objc private func serversClicked(_ sender: NSMenuItem) { (sender.representedObject as? String).map { onShowServers?($0) } }
    @objc private func checkClicked(_ sender: NSMenuItem) { (sender.representedObject as? String).map { onCheckSites?($0) } }
    @objc private func switchClicked(_ sender: NSMenuItem) { (sender.representedObject as? String).map { onSwitchServer?($0) } }
    @objc private func removeClicked(_ sender: NSMenuItem) { (sender.representedObject as? String).map { onRemove?($0) } }
}

/// The "Add a site" row: a click anywhere on it, not only on its field or +, puts the cursor in the field.
final class AddSiteRow: NSStackView {
    var onClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) { onClick?() }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }
}

/// The sites of one VPN, one row each with its status, and an "Add a site" row at the end.
@MainActor final class SiteList: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    let view = NSScrollView()
    private let table = KeyTable()
    private let addField = NSTextField()
    /// The + in front of the field: adds what is typed, like Return, or puts the cursor in the empty field.
    private let addButton = NSButton()
    private var rows: [SiteRow] = []

    /// Returns false when the text isn't a site; the field then keeps it.
    var onAdd: ((String) -> Bool)?
    var onRemove: ((String) -> Void)?

    var editable = true {
        didSet {
            guard editable != oldValue else { return }
            addField.isEnabled = editable
            addButton.isEnabled = editable
            reloadSiteRows()
        }
    }

    override init() {
        super.init()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("site"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.style = .inset
        table.usesAlternatingRowBackgroundColors = false
        table.dataSource = self
        table.delegate = self
        table.selectionHighlightStyle = .regular
        table.onDelete = { [weak self] row in
            guard let self, self.editable, self.rows.indices.contains(row) else { return }
            self.onRemove?(self.rows[row].domain)
        }
        view.documentView = table
        view.hasVerticalScroller = true
        view.borderType = .noBorder
        view.drawsBackground = false

        addField.placeholderString = "Add a site: type a domain or paste a link"
        addField.isBordered = false
        addField.drawsBackground = false
        addField.focusRingType = .none
        // The field takes the rest of the row, so a click anywhere after the text lands in it.
        addField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addField.font = .systemFont(ofSize: 13)
        addField.target = self
        addField.action = #selector(addSite)
        addField.cell?.sendsActionOnEndEditing = false
        addButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "Add Site")
        addButton.isBordered = false
        addButton.imagePosition = .imageOnly
        addButton.contentTintColor = .secondaryLabelColor
        addButton.toolTip = "Add Site"
        addButton.target = self
        addButton.action = #selector(addClicked)
        addButton.widthAnchor.constraint(equalToConstant: 16).isActive = true
    }

    func reload(_ rows: [SiteRow]) {
        guard rows != self.rows else { return }
        let sameCount = rows.count == self.rows.count
        self.rows = rows
        if sameCount {
            reloadSiteRows()
            return
        }
        // A site was added or removed. Reloading moves the "Add a site" field, so keep typing in it if it had the cursor.
        let selected = table.selectedRow
        let editing = addFieldHasCursor
        table.reloadData()
        if selected >= 0, selected < rows.count { table.selectRowIndexes(IndexSet(integer: selected), byExtendingSelection: false) }
        if editing { focusAddField() }
    }

    /// Redraws the site rows and leaves the "Add a site" row, and anything typed in it, alone.
    private func reloadSiteRows() {
        guard !rows.isEmpty else { return }
        let indexes = IndexSet(integersIn: 0..<rows.count)
        table.noteHeightOfRows(withIndexesChanged: indexes)
        table.reloadData(forRowIndexes: indexes, columnIndexes: IndexSet(integer: 0))
    }

    /// Whether the window's cursor is in the "Add a site" field. Its `currentEditor()` alone isn't enough: a reload
    /// that moves the field can leave it set while the window's first responder is something else.
    private var addFieldHasCursor: Bool {
        guard let editor = view.window?.firstResponder as? NSTextView, editor.isFieldEditor else { return false }
        return editor.delegate === addField
    }

    /// Puts the cursor in the "Add a site" row.
    func focusAddField() {
        guard let window = view.window, !addFieldHasCursor else { return }
        // After `reloadData` the field is out of the window until the table lays out its rows again.
        if addField.window == nil {
            table.scrollRowToVisible(rows.count)
            table.layoutSubtreeIfNeeded()
        }
        let text = addField.stringValue
        window.makeFirstResponder(addField)
        // Put the cursor at the end rather than selecting what was typed.
        addField.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
    }

    @objc private func addClicked() {
        if addField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { focusAddField() } else { addSite() }
    }

    @objc private func addSite() {
        let text = addField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if onAdd?(text) == true {
            addField.stringValue = ""
            DispatchQueue.main.async { [weak self] in self?.focusAddField() }
        } else {
            NSSound.beep()
        }
    }

    @objc private func removeClicked(_ sender: NSButton) {
        guard rows.indices.contains(sender.tag) else { return }
        onRemove?(rows[sender.tag].domain)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count + 1 }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        rows.indices.contains(row) && rows[row].note != nil ? 42 : 28
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows.indices.contains(row) }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else {
            let stack = AddSiteRow(views: [addButton, addField])
            stack.spacing = 8
            stack.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
            stack.onClick = { [weak self] in
                guard let self, self.editable else { return }
                self.focusAddField()
            }
            return stack
        }
        let site = rows[row]
        let icon: NSView
        switch site.state {
        case .checking:
            let spinner = NSProgressIndicator()
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.startAnimation(nil)
            icon = spinner
        default:
            let (symbol, color): (String, NSColor) = {
                switch site.state {
                case .works: return ("checkmark.circle.fill", .systemGreen)
                case .fails: return ("xmark.circle.fill", .systemRed)
                case .unclear: return ("questionmark.circle.fill", .secondaryLabelColor)
                default: return ("minus", .tertiaryLabelColor)
                }
            }()
            let image = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
            image.contentTintColor = color
            icon = image
        }
        icon.setAccessibilityLabel({
            switch site.state {
            case .works: return "Works"
            case .fails: return "Doesn’t open"
            case .unclear: return "Can’t tell"
            case .checking: return "Checking"
            case .unchecked: return "Not checked yet"
            case .waiting: return "Waiting for the VPN"
            case .zone: return "Not checked"
            }
        }())
        let name = NSTextField(labelWithString: site.domain)
        name.font = .systemFont(ofSize: 13)
        name.lineBreakMode = .byTruncatingTail
        let text = NSStackView(views: [name])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1
        if let note = site.note {
            let label = NSTextField(labelWithString: note)
            label.font = .systemFont(ofSize: 11)
            label.textColor = site.noteIsWarning ? .systemOrange : .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            text.addArrangedSubview(label)
        }
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let remove = NSButton(image: NSImage(systemSymbolName: "minus.circle", accessibilityDescription: "Remove") ?? NSImage(),
                              target: self, action: #selector(removeClicked(_:)))
        remove.isBordered = false
        remove.contentTintColor = .secondaryLabelColor
        remove.toolTip = "Remove \(site.domain)"
        remove.tag = row
        remove.isHidden = !editable
        // Pinned to the cell's edges, so − stays at the right whatever the text.
        let cell = NSTableCellView()
        for view in [icon, text, remove] as [NSView] {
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
            text.trailingAnchor.constraint(lessThanOrEqualTo: remove.leadingAnchor, constant: -8),
            remove.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            remove.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}
