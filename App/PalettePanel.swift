import AppKit

private enum Metrics {
    static let width: CGFloat = 640
    static let header: CGFloat = 60
    static let maxRows = 8
    static let margin: CGFloat = 48 // room for the glass shadow
}

/// The searchable sheet of ⌘O and ⌘P: a text field over the same rows as the ⌃⇥ panel.
/// It takes the keyboard (so input methods, paste, etc. work) without activating the app: Safari stays frontmost.
final class PalettePanel: GlassPanel, NSTextFieldDelegate {
    var onQuery: ((String) -> Void)?
    var onMove: ((Int) -> Void)?
    var onCommit: (() -> Void)?
    var onClose: (() -> Void)?

    private let field = NSTextField()
    private let icon = NSImageView()
    private let divider = NSBox()
    private let list: SwitcherView
    private var top: CGFloat = 0

    init(onPick: @escaping (Int) -> Void, onHover: @escaping (Int) -> Void) {
        list = SwitcherView(onPick: onPick)
        super.init(width: Metrics.width, margin: Metrics.margin)
        list.onHover = onHover
        list.onScroll = { [weak self] in self?.onScroll?() }

        icon.contentTintColor = NSColor(white: 1, alpha: 0.6)
        icon.symbolConfiguration = .init(pointSize: 16, weight: .regular)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 22)
        field.textColor = .white
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = self
        divider.boxType = .custom
        divider.borderWidth = 0
        divider.fillColor = NSColor(white: 1, alpha: 0.14)
        for v in [icon, field, divider, list] as [NSView] { container.addSubview(v) }
    }

    /// Rows came into view, so their icons may need fetching.
    var onScroll: (() -> Void)?
    var visibleRows: Range<Int> { list.visibleRows }

    override var canBecomeKey: Bool { true }

    override func resignKey() {
        super.resignKey()
        onClose?()
    }

    /// A click in the margin counts as a click outside the panel.
    override func mouseDown(with event: NSEvent) {
        if !sheetFrame.contains(convertPoint(toScreen: event.locationInWindow)) { onClose?() }
    }

    func present(symbol: String, placeholder: String, text: String) {
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor(white: 1, alpha: 0.6),
        ])
        field.stringValue = text
        if !isVisible {
            // Placed as if full, so the sheet never moves while results come and go.
            let full = NSSize(width: Metrics.width, height: Self.height(rows: Metrics.maxRows))
            let origin = Self.origin(for: full)
            top = origin.y + full.height
            let height = sheetFrame.height
            setSheetFrame(NSRect(x: origin.x, y: top - height, width: Metrics.width, height: height))
        }
        makeKeyAndOrderFront(nil)
        field.selectText(nil) // focuses, with everything selected
        (field.currentEditor() as? NSTextView)?.insertionPointColor = .white
    }

    func render(_ rows: [PanelRow], selection: Int, icons: FaviconCache, resetScroll: Bool) {
        let count = min(rows.count, Metrics.maxRows)
        let height = Self.height(rows: count)
        if abs(sheetFrame.height - height) > 0.5 || list.frame.isEmpty {
            setSheetFrame(NSRect(x: sheetFrame.minX, y: top - height, width: Metrics.width, height: height))
            let w = Metrics.width, y = height - Metrics.header
            icon.frame = NSRect(x: 18, y: y + 18, width: 24, height: 24)
            field.frame = NSRect(x: 49, y: y + 16, width: w - 49 - 20, height: 28)
            divider.frame = NSRect(x: 16, y: y, width: w - 32, height: 1)
            list.frame = NSRect(x: 0, y: 0, width: w, height: y)
        }
        divider.isHidden = rows.isEmpty
        list.icons = icons
        list.maxVisible = Metrics.maxRows
        list.rows = rows
        list.selection = selection
        if resetScroll { list.scrollToTop() }
        list.needsDisplay = true
    }

    func revealSelection() { list.revealSelection() }

    private static func height(rows: Int) -> CGFloat {
        Metrics.header + (rows == 0 ? 0 : SwitcherView.height(rows: rows))
    }

    // MARK: Keyboard

    func controlTextDidChange(_ note: Notification) { onQuery?(field.stringValue) }

    /// Reached only after any input method has finished with the key. ⌃N / ⌃P arrive as moveDown / moveUp.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): onMove?(-1)
        case #selector(NSResponder.moveDown(_:)): onMove?(1)
        case #selector(NSResponder.insertNewline(_:)): onCommit?()
        case #selector(NSResponder.cancelOperation(_:)): onClose?()
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): break
        default: return false
        }
        return true
    }

    /// The app has no Edit menu, so the editing shortcuts are wired here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let action: String?
        switch (event.characters(byApplyingModifiers: .command)?.lowercased(), mods) {
        case ("x", .command): action = "cut:"
        case ("c", .command): action = "copy:"
        case ("v", .command): action = "paste:"
        case ("a", .command): action = "selectAll:"
        case ("z", .command): action = "undo:"
        case ("z", [.command, .shift]): action = "redo:"
        default: action = nil
        }
        if let action { return firstResponder?.tryToPerform(Selector(action), with: nil) ?? false }
        return super.performKeyEquivalent(with: event)
    }
}
