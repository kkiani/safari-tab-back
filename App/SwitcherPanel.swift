import AppKit

private enum Metrics {
    static let width: CGFloat = 480
    static let inset: CGFloat = 8
    static let rowHeight: CGFloat = 46
    static let corner: CGFloat = 24
    static let rowCorner: CGFloat = 12
    static let tile: CGFloat = 28
    static let icon: CGFloat = 18
}

/// Borderless, non-activating glass sheet over Safari's front window. Subclasses fill `container`.
class GlassPanel: NSPanel {
    let container = NSView()

    /// Transparent space around the glass. A panel that becomes key needs it: key glass draws its own
    /// shadow, which would be cut off at the window edge, and the window shadow would then trace the
    /// remains as black lines around the corners.
    let margin: CGFloat

    init(width: CGFloat, margin: CGFloat = 0) {
        self.margin = margin
        super.init(contentRect: NSRect(x: 0, y: 0, width: width + margin * 2, height: 100 + margin * 2),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        appearance = NSAppearance(named: .darkAqua)

        container.wantsLayer = true
        #if compiler(>=6.2) // macOS 26 SDK (Xcode 26+) has Liquid Glass
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = Metrics.corner
            glass.tintColor = NSColor(white: 0.42, alpha: 0.45)
            glass.contentView = container
            install(glass)
            if margin > 0 { hasShadow = false }
            return
        }
        #endif
        do {
            let fx = NSVisualEffectView()
            fx.material = .hudWindow
            fx.blendingMode = .behindWindow
            fx.state = .active
            fx.wantsLayer = true
            fx.layer?.cornerRadius = Metrics.corner
            fx.layer?.cornerCurve = .continuous
            fx.layer?.masksToBounds = true
            fx.layer?.borderWidth = 1
            fx.layer?.borderColor = NSColor(white: 1, alpha: 0.18).cgColor
            fx.addSubview(container)
            container.frame = fx.bounds
            container.autoresizingMask = [.width, .height]
            install(fx)
        }
    }

    private func install(_ sheet: NSView) {
        guard margin > 0 else { contentView = sheet; return }
        let root = NSView(frame: NSRect(origin: .zero, size: frame.size))
        sheet.frame = root.bounds.insetBy(dx: margin, dy: margin)
        sheet.autoresizingMask = [.width, .height]
        root.addSubview(sheet)
        contentView = root
    }

    /// The visible sheet's frame on screen, without the margin.
    var sheetFrame: NSRect { frame.insetBy(dx: margin, dy: margin) }
    func setSheetFrame(_ r: NSRect) { setFrame(r.insetBy(dx: -margin, dy: -margin), display: false) }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Centered horizontally over Safari's front window, upper third vertically.
    static func origin(for size: NSSize) -> NSPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        var anchor: NSRect
        if let r = frontWindowBounds() {
            anchor = NSRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
        } else {
            anchor = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        }
        var x = anchor.midX - size.width / 2
        var y = anchor.maxY - anchor.height * 0.28 - size.height
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) } ?? NSScreen.main
        if let v = screen?.visibleFrame {
            x = min(max(x, v.minX + 8), v.maxX - size.width - 8)
            y = min(max(y, v.minY + 8), v.maxY - size.height - 8)
        }
        return NSPoint(x: x.rounded(), y: y.rounded())
    }

    /// Bounds only — no Screen Recording permission required.
    private static func frontWindowBounds() -> CGRect? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == pid
            && (w[kCGWindowLayer as String] as? Int) == 0 {
            if let b = w[kCGWindowBounds as String], let r = CGRect(dictionaryRepresentation: b as! CFDictionary),
               r.width > 300, r.height > 200 { return r }
        }
        return nil
    }
}

/// The ⌃⇥ list. Safari keeps the keyboard the whole time.
final class SwitcherPanel: GlassPanel {
    private let list: SwitcherView

    init(onPick: @escaping (Int) -> Void) {
        list = SwitcherView(onPick: onPick)
        super.init(width: Metrics.width)
        list.autoresizingMask = [.width, .height]
        container.addSubview(list)
    }

    func render(_ rows: [PanelRow], selection: Int, icons: FaviconCache) {
        list.rows = rows
        list.selection = selection
        list.icons = icons
        let height = SwitcherView.height(rows: rows.count)
        if abs(frame.height - height) > 0.5 {
            setContentSize(NSSize(width: Metrics.width, height: height))
            list.frame = NSRect(x: 0, y: 0, width: Metrics.width, height: height)
        }
        list.needsDisplay = true
    }

    func present() {
        setFrameOrigin(Self.origin(for: frame.size))
        orderFrontRegardless()
    }
}

/// What one row shows, whatever it stands for.
struct PanelRow {
    enum Icon { case site(any Page), symbol(String) }

    let icon: Icon
    let title: String
    var subtitle: String?
    var trailing: String? // always shown (a shortcut)
    var hint: String?     // shown only while selected (what ↵ does)
}

extension PanelRow {
    init(page: any Page, hint: String? = nil) {
        self.init(icon: .site(page), title: page.displayTitle, subtitle: page.displayURL, hint: hint)
    }
}

/// Everything is drawn in one flipped view: no subview churn, no Auto Layout.
final class SwitcherView: NSView {
    var rows: [PanelRow] = [] { didSet { first = min(first, maxFirst) } }
    var selection = 0
    var maxVisible = Int.max
    var onHover: ((Int) -> Void)?
    var onScroll: (() -> Void)?
    weak var icons: FaviconCache?
    private let onPick: (Int) -> Void
    private var hoverTracking: NSTrackingArea?
    private var first = 0 // index of the top visible row
    private var wheel: CGFloat = 0

    init(onPick: @escaping (Int) -> Void) {
        self.onPick = onPick
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Scrolling (whole rows)

    static func height(rows: Int) -> CGFloat { Metrics.inset * 2 + CGFloat(rows) * Metrics.rowHeight }

    var visibleRows: Range<Int> { first..<(first + min(rows.count - first, maxVisible)) }
    private var maxFirst: Int { max(0, rows.count - maxVisible) }

    func scrollToTop() { scroll(to: 0) }

    func revealSelection() {
        if selection < first { scroll(to: selection) }
        else if selection >= visibleRows.upperBound { scroll(to: selection - maxVisible + 1) }
    }

    private func scroll(to row: Int) {
        let row = min(max(row, 0), maxFirst)
        guard row != first else { return }
        first = row
        needsDisplay = true
        onScroll?()
    }

    override func scrollWheel(with event: NSEvent) {
        guard maxFirst > 0 else { return }
        if event.phase == .began { wheel = 0 }
        wheel += event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / Metrics.rowHeight : event.scrollingDeltaY
        let steps = wheel.rounded(.towardZero)
        guard steps != 0 else { return }
        wheel -= steps
        scroll(to: first - Int(steps))
        hover(event)
    }

    // MARK: Styles

    private static let titleFont = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
    private static let urlFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
    private static let trailingFont = NSFont.systemFont(ofSize: 12.5, weight: .regular)
    private static let selectedFill = NSColor(srgbRed: 0.54, green: 0.74, blue: 0.97, alpha: 0.9)
    private static let tailTruncating = style(.byTruncatingTail)
    private static let middleTruncating = style(.byTruncatingMiddle)

    private static func style(_ mode: NSLineBreakMode) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = mode
        p.alignment = .left
        p.baseWritingDirection = .leftToRight
        return p
    }

    // MARK: Drawing

    private func rowRect(_ i: Int) -> NSRect {
        NSRect(x: Metrics.inset, y: Metrics.inset + CGFloat(i - first) * Metrics.rowHeight,
               width: bounds.width - Metrics.inset * 2, height: Metrics.rowHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        for i in visibleRows { drawRow(rows[i], in: rowRect(i), selected: i == selection) }
    }

    private func drawRow(_ row: PanelRow, in r: NSRect, selected: Bool) {
        if selected {
            Self.selectedFill.setFill()
            NSBezierPath(roundedRect: r, xRadius: Metrics.rowCorner, yRadius: Metrics.rowCorner).fill()
        }

        let tile = NSRect(x: r.minX + 10, y: r.midY - Metrics.tile / 2, width: Metrics.tile, height: Metrics.tile)
        let tilePath = NSBezierPath(roundedRect: tile, xRadius: 7, yRadius: 7)
        NSColor(white: 1, alpha: selected ? 0.22 : 0.1).setFill()
        tilePath.fill()

        let iconRect = tile.insetBy(dx: (Metrics.tile - Metrics.icon) / 2, dy: (Metrics.tile - Metrics.icon) / 2)
        let titleColor = selected ? NSColor(white: 0.08, alpha: 1) : .white
        let dimColor = selected ? NSColor(white: 0.08, alpha: 0.62) : NSColor(white: 1, alpha: 0.72)
        switch row.icon {
        case .symbol(let name):
            drawSymbol(name, centeredIn: tile, color: titleColor)
        case .site(let page):
            if let img = icons?.image(for: page) {
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: iconRect, xRadius: 3.5, yRadius: 3.5).addClip()
                img.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                NSGraphicsContext.restoreGraphicsState()
            } else {
                drawMonogram(page, in: iconRect)
            }
        }

        let textX = tile.maxX + 14
        var textW = r.maxX - textX - 14
        if let label = row.trailing ?? (selected ? row.hint : nil) {
            let text = NSAttributedString(string: label, attributes: [.font: Self.trailingFont, .foregroundColor: dimColor])
            let size = text.size()
            text.draw(at: NSPoint(x: r.maxX - 12 - size.width, y: r.midY - size.height / 2))
            textW -= size.width + 12
        }
        let titleY = row.subtitle == nil ? r.midY - 9 : r.minY + 6
        NSAttributedString(string: row.title, attributes: [
            .font: Self.titleFont, .foregroundColor: titleColor, .paragraphStyle: Self.tailTruncating,
        ]).draw(with: NSRect(x: textX, y: titleY, width: textW, height: 18),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        guard let subtitle = row.subtitle else { return }
        NSAttributedString(string: subtitle, attributes: [
            .font: Self.urlFont, .foregroundColor: dimColor, .paragraphStyle: Self.middleTruncating,
        ]).draw(with: NSRect(x: textX, y: r.minY + 25, width: textW, height: 15),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    private func drawSymbol(_ name: String, centeredIn r: NSRect, color: NSColor) {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            .applying(.init(paletteColors: [color]))
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        else { return }
        let s = img.size
        img.draw(in: NSRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height),
                 from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func drawMonogram(_ tab: any Page, in r: NSRect) {
        let labels = tab.host.split(separator: ".")
        let host = labels.count >= 2 ? String(labels[labels.count - 2]) : tab.host
        let hue = CGFloat(host.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff } % 360) / 360
        NSColor(calibratedHue: hue, saturation: 0.5, brightness: 0.75, alpha: 1).setFill()
        NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
        let letter = NSAttributedString(string: host.first.map { String($0).uppercased() } ?? "•",
                                        attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .bold),
                                                     .foregroundColor: NSColor.white])
        let s = letter.size()
        letter.draw(at: NSPoint(x: r.midX - s.width / 2, y: r.midY - s.height / 2))
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = hoverTracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(t)
        hoverTracking = t
    }

    private func index(at event: NSEvent) -> Int? {
        let p = convert(event.locationInWindow, from: nil)
        return visibleRows.first { rowRect($0).contains(p) }
    }

    override func mouseMoved(with event: NSEvent) { hover(event) }

    private func hover(_ event: NSEvent) {
        guard let i = index(at: event), i != selection else { return }
        selection = i
        needsDisplay = true
        onHover?(i)
    }

    override func mouseDown(with event: NSEvent) {
        if let i = index(at: event) { onPick(i) }
    }
}
