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

/// An outlined circle of a few long dashes: a site with no result. Long dashes keep it from looking like a radio
/// button, and the outline from looking like the remove button. A template, so it takes the image view's tint.
func dashedCircle(size: CGFloat = 16) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
        let lineWidth: CGFloat = 1.5
        let path = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
        path.lineWidth = lineWidth
        // Eight dashes with gaps as long as they look. Round ends add half the line width to each end of a dash, so
        // that much moves from the dash to the gap.
        let step = path.bounds.width * .pi / 8
        path.setLineDash([step / 2 - lineWidth, step / 2 + lineWidth], count: 2, phase: 0)
        path.lineCapStyle = .round
        NSColor.black.setStroke()
        path.stroke()
        return true
    }
    image.isTemplate = true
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

/// A table that reports the Delete key, for removing the selected row, Return, for editing or opening it, and Escape.
final class KeyTable: NSTableView {
    var onDelete: ((Int) -> Void)?
    var onReturn: ((Int) -> Void)?
    var onEscape: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        // Delete (backspace) and forward delete.
        if event.keyCode == 51 || event.keyCode == 117, selectedRow >= 0, let onDelete {
            onDelete(selectedRow)
            return
        }
        // Return and the keypad's Enter, as in Finder.
        if event.keyCode == 36 || event.keyCode == 76, selectedRow >= 0, let onReturn {
            onReturn(selectedRow)
            return
        }
        if event.keyCode == 53, let onEscape {
            onEscape()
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
    var keyView: NSView { table }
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

/// A site row, whose name turns into a field while the site is edited.
final class SiteCell: NSTableCellView {
    let name = NSTextField(labelWithString: "")
    /// Lets the name take the row's free width while it is a field.
    var editingConstraints: [NSLayoutConstraint] = []

    var isEditing = false {
        didSet {
            name.isEditable = isEditing
            name.isSelectable = isEditing
            name.drawsBackground = isEditing
            name.backgroundColor = .textBackgroundColor
            name.focusRingType = isEditing ? .exterior : .none
            name.lineBreakMode = isEditing ? .byClipping : .byTruncatingTail
            NSLayoutConstraint.deactivate(editingConstraints)
            if isEditing { NSLayoutConstraint.activate(editingConstraints) }
        }
    }
}

/// The icon that shows how a site is doing, with a label for VoiceOver.
@MainActor func siteIcon(_ state: SiteState) -> NSView {
    let icon: NSView
    switch state {
    case .checking:
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        icon = spinner
    default:
        let (symbol, color): (String, NSColor) = {
            switch state {
            case .works: return ("checkmark.circle.fill", .systemGreen)
            case .fails: return ("xmark.circle.fill", .systemRed)
            case .unclear: return ("questionmark.circle.fill", .secondaryLabelColor)
            default: return ("", .secondaryLabelColor)
            }
        }()
        let image = NSImageView(image: symbol.isEmpty ? dashedCircle()
                                : NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        image.contentTintColor = color
        icon = image
    }
    icon.setAccessibilityLabel({
        switch state {
        case .works: return "Works"
        case .fails: return "Doesn’t open"
        case .unclear: return "Can’t tell"
        case .checking: return "Checking"
        case .unchecked: return "Not checked yet"
        case .waiting: return "Waiting for the VPN"
        case .zone: return "Not checked"
        }
    }())
    return icon
}

/// The line under a site's name; nil when there is nothing to say.
@MainActor func siteNote(_ site: SiteRow) -> NSTextField? {
    guard let note = site.note else { return nil }
    let label = NSTextField(labelWithString: note)
    label.font = .systemFont(ofSize: 11)
    label.textColor = site.noteIsWarning ? .systemOrange : .secondaryLabelColor
    label.lineBreakMode = .byTruncatingTail
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return label
}

/// The sites of one VPN, one row each with its status, and an "Add a site" row at the end. A site is edited by
/// double-clicking it, pressing Return on it or choosing Edit from its right-click menu.
@MainActor final class SiteList: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSMenuDelegate {
    let view = NSScrollView()
    private let table = KeyTable()
    private let addField = NSTextField()
    /// The + in front of the field: adds what is typed, like Return, or puts the cursor in the empty field.
    private let addButton = NSButton()
    private var rows: [SiteRow] = []

    /// Returns false when the text isn't a site; the field then keeps it.
    var onAdd: ((String) -> Bool)?
    var onRemove: ((String) -> Void)?
    /// The old site and the text it was edited to. Returns false when the text isn't a site; the row then shows the old one.
    var onEdit: ((String, String) -> Bool)?

    /// The site whose row is a field now, and that field. Rows given to `reload` meanwhile wait in `pendingRows`, so a
    /// refresh doesn't throw away what is typed.
    private var editingSite: String?
    private weak var editingCell: SiteCell?
    private var pendingRows: [SiteRow]?
    /// Set by Escape, so ending the edit keeps the site as it was.
    private var cancelling = false
    private var lastEditSaved = true

    var editable = true {
        didSet {
            guard editable != oldValue else { return }
            if !editable { cancelEditing() }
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
        table.onReturn = { [weak self] row in self?.beginEditing(row) }
        table.target = self
        table.doubleAction = #selector(rowDoubleClicked)
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        table.menu = menu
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
        if editingSite != nil {
            pendingRows = rows
            return
        }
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

    func focus() { view.window?.makeFirstResponder(table) }

    /// Selects a site's row and gives it the keyboard, after a search found it.
    func select(_ domain: String) {
        guard let row = rows.firstIndex(where: { $0.domain == domain }) else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
        view.window?.makeFirstResponder(table)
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

    @objc private func rowDoubleClicked() { beginEditing(table.clickedRow) }

    /// Right-click on a site: Edit and Remove, showing Return and Delete, which do the same on a selected row.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = table.clickedRow
        guard rows.indices.contains(row), editable, editingSite == nil else { return }
        for (title, key, action) in [("Edit", "\r", #selector(editClicked(_:))),
                                     ("Remove", String(UnicodeScalar(NSBackspaceCharacter)!), #selector(removeMenuClicked(_:)))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = []
            item.target = self
            item.tag = row
            menu.addItem(item)
        }
    }

    @objc private func editClicked(_ sender: NSMenuItem) { beginEditing(sender.tag) }

    @objc private func removeMenuClicked(_ sender: NSMenuItem) {
        guard editable, rows.indices.contains(sender.tag) else { return }
        onRemove?(rows[sender.tag].domain)
    }

    /// Turns the site's name into a field with the name selected.
    private func beginEditing(_ row: Int) {
        guard editable, editingSite == nil, rows.indices.contains(row) else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
        guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? SiteCell else { return }
        editingSite = rows[row].domain
        editingCell = cell
        cell.isEditing = true
        cell.name.delegate = self
        view.window?.makeFirstResponder(cell.name)
        cell.name.currentEditor()?.selectAll(nil)
    }

    var isEditing: Bool { editingSite != nil }

    /// Saves an edit under way, as clicking elsewhere does. Needed before anything that shows another VPN or stops
    /// changes, because a button or the menu bar doesn't take the cursor out of the field. False when the text isn't a site.
    @discardableResult
    func saveEdit() -> Bool {
        guard editingSite != nil else { return true }
        lastEditSaved = true
        if view.window?.makeFirstResponder(table) != true { finishEditing() }
        return lastEditSaved
    }

    /// Ends an edit and keeps the site as it was, such as when the list stops being editable.
    private func cancelEditing() {
        guard editingSite != nil else { return }
        cancelling = true
        if view.window?.makeFirstResponder(table) != true { finishEditing() }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === editingCell?.name else { return false }
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            cancelEditing()
            return true
        case #selector(NSResponder.insertNewline(_:)):
            // Saved by ending the edit; the row stays selected, so Return edits it again.
            view.window?.makeFirstResponder(table)
            return true
        default:
            return false
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, field === editingCell?.name else { return }
        finishEditing()
    }

    /// Applies the rows that came in meanwhile, then saves what is typed, unless Escape ended the edit. In this order,
    /// because those rows still have the old site.
    private func finishEditing() {
        guard let old = editingSite else { return }
        let cell = editingCell
        let text = cell?.name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let save = !cancelling && !text.isEmpty && text != old
        editingSite = nil
        editingCell = nil
        cancelling = false
        cell?.isEditing = false
        cell?.name.stringValue = old
        if let pending = pendingRows {
            pendingRows = nil
            reload(pending)
        }
        if save, onEdit?(old, text) != true {
            lastEditSaved = false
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
        let icon = siteIcon(site.state)
        let cell = SiteCell()
        let name = cell.name
        name.stringValue = site.domain
        name.font = .systemFont(ofSize: 13)
        name.lineBreakMode = .byTruncatingTail
        let text = NSStackView(views: [name])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1
        if let note = siteNote(site) { text.addArrangedSubview(note) }
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let remove = NSButton(image: NSImage(systemSymbolName: "minus.circle", accessibilityDescription: "Remove") ?? NSImage(),
                              target: self, action: #selector(removeClicked(_:)))
        remove.isBordered = false
        remove.contentTintColor = .secondaryLabelColor
        remove.toolTip = "Remove \(site.domain)"
        remove.tag = row
        remove.isHidden = !editable
        if editable {
            // VoiceOver lists Edit with the row's actions, next to the right-click menu.
            cell.setAccessibilityCustomActions([NSAccessibilityCustomAction(name: "Edit") { [weak self] in
                self?.beginEditing(row)
                return true
            }])
        }
        // Pinned to the cell's edges, so − stays at the right whatever the text.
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
        cell.editingConstraints = [
            text.trailingAnchor.constraint(equalTo: remove.leadingAnchor, constant: -8),
            name.widthAnchor.constraint(equalTo: text.widthAnchor),
        ]
        return cell
    }
}
