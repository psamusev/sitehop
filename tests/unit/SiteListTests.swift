import AppKit
import Testing
@testable import SiteHop

/// Editing a site in the window's list, in a window that is never shown.
@MainActor struct SiteListTests {
    final class Model {
        var sites = ["one.example", "two.example"]
        var edits: [String] = []
    }
    let model = Model()
    let list = SiteList()
    let window: NSWindow

    init() {
        _ = NSApplication.shared
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        list.view.frame = window.contentView!.bounds
        window.contentView!.addSubview(list.view)
        list.onEdit = { [model, list] old, text in
            model.edits.append("\(old) > \(text)")
            guard let sites = try? replaceSite(old, with: text, in: model.sites) else { return false }
            model.sites = sites
            list.reload(Self.rows(sites))
            return true
        }
        list.reload(Self.rows(model.sites))
        window.contentView!.layoutSubtreeIfNeeded()
    }

    static func rows(_ sites: [String], _ state: SiteState = .waiting) -> [SiteRow] { sites.map { SiteRow(domain: $0, state: state) } }

    var table: KeyTable { list.view.documentView as! KeyTable }

    var shown: [String] {
        table.layoutSubtreeIfNeeded()
        return (0..<table.numberOfRows).compactMap { (table.view(atColumn: 0, row: $0, makeIfNecessary: true) as? SiteCell)?.name.stringValue }
    }

    func type(_ text: String, inRow row: Int) throws {
        table.onReturn?(row)
        #expect(list.isEditing)
        try #require(window.firstResponder as? NSTextView).string = text
    }

    @Test func aRefreshDuringAnEditDoesntBringTheOldSiteBack() throws {
        try type("uno.example", inRow: 0)
        list.reload(Self.rows(model.sites, .works))
        window.makeFirstResponder(table)
        #expect(model.sites == ["uno.example", "two.example"])
        #expect(shown == model.sites)
    }

    @Test func anEditCanBeSavedWithoutLeavingTheField() throws {
        try type("dos.example", inRow: 1)
        #expect(list.saveEdit())
        #expect(!list.isEditing)
        #expect(model.edits == ["two.example > dos.example"])
        #expect(shown == ["one.example", "dos.example"])
        // Nothing left to save.
        #expect(list.saveEdit())
        #expect(model.edits.count == 1)
    }

    @Test func textThatIsntASiteLeavesTheOldOne() throws {
        try type("not a site", inRow: 0)
        #expect(!list.saveEdit())
        #expect(shown == ["one.example", "two.example"])
    }
}
