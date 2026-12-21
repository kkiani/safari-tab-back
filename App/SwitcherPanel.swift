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

/// Borderless, non-activating HUD panel: Safari keeps focus the whole time.
final class SwitcherPanel: NSPanel {
    private let list: SwitcherView

    init(onPick: @escaping (Int) -> Void) {
        list = SwitcherView(onPick: onPick)
        super.init(contentRect: NSRect(x: 0, y: 0, width: Metrics.width, height: 100),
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

        let container = NSView()
        container.wantsLayer = true
        #if compiler(>=6.2) // macOS 26 SDK (Xcode 26+) has Liquid Glass
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = Metrics.corner
            glass.tintColor = NSColor(white: 0.42, alpha: 0.45)
            glass.contentView = container
            contentView = glass
            list.autoresizingMask = [.width, .height]
            container.addSubview(list)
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
            contentView = fx
        }
        list.autoresizingMask = [.width, .height]
        container.addSubview(list)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func render(_ items: [TabInfo], selection: Int, icons: FaviconCache) {
        list.items = items
        list.selection = selection
        list.icons = icons
        let height = Metrics.inset * 2 + CGFloat(items.count) * Metrics.rowHeight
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

    /// Centered horizontally over Safari's front window, upper third vertically.
    private static func origin(for size: NSSize) -> NSPoint {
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

/// Everything is drawn in one flipped view: no subview churn, no Auto Layout.
final class SwitcherView: NSView {
    var items: [TabInfo] = []
    var selection = 0
    weak var icons: FaviconCache?
    private let onPick: (Int) -> Void
    private var hoverTracking: NSTrackingArea?

    init(onPick: @escaping (Int) -> Void) {
        self.onPick = onPick
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Styles

    private static let titleFont = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
    private static let urlFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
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
        NSRect(x: Metrics.inset, y: Metrics.inset + CGFloat(i) * Metrics.rowHeight,
               width: bounds.width - Metrics.inset * 2, height: Metrics.rowHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        for (i, tab) in items.enumerated() { drawRow(tab, in: rowRect(i), selected: i == selection) }
    }

    private func drawRow(_ tab: TabInfo, in r: NSRect, selected: Bool) {
        if selected {
            Self.selectedFill.setFill()
            NSBezierPath(roundedRect: r, xRadius: Metrics.rowCorner, yRadius: Metrics.rowCorner).fill()
        }

        let tile = NSRect(x: r.minX + 10, y: r.midY - Metrics.tile / 2, width: Metrics.tile, height: Metrics.tile)
        let tilePath = NSBezierPath(roundedRect: tile, xRadius: 7, yRadius: 7)
        NSColor(white: 1, alpha: selected ? 0.22 : 0.1).setFill()
        tilePath.fill()

        let iconRect = tile.insetBy(dx: (Metrics.tile - Metrics.icon) / 2, dy: (Metrics.tile - Metrics.icon) / 2)
        if let img = icons?.image(for: tab) {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: iconRect, xRadius: 3.5, yRadius: 3.5).addClip()
            img.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        } else {
            drawMonogram(tab, in: iconRect)
        }

        let textX = tile.maxX + 14
        let textW = r.maxX - textX - 14
        let titleColor = selected ? NSColor(white: 0.08, alpha: 1) : .white
        let urlColor = selected ? NSColor(white: 0.08, alpha: 0.62) : NSColor(white: 1, alpha: 0.72)
        NSAttributedString(string: tab.displayTitle, attributes: [
            .font: Self.titleFont, .foregroundColor: titleColor, .paragraphStyle: Self.tailTruncating,
        ]).draw(with: NSRect(x: textX, y: r.minY + 6, width: textW, height: 18),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSAttributedString(string: tab.displayURL, attributes: [
            .font: Self.urlFont, .foregroundColor: urlColor, .paragraphStyle: Self.middleTruncating,
        ]).draw(with: NSRect(x: textX, y: r.minY + 25, width: textW, height: 15),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    private func drawMonogram(_ tab: TabInfo, in r: NSRect) {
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
        return items.indices.first { rowRect($0).contains(p) }
    }

    override func mouseMoved(with event: NSEvent) {
        if let i = index(at: event), i != selection { selection = i; needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        if let i = index(at: event) { onPick(i) }
    }
}
