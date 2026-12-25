import AppKit

/// Global key interception, active only while Safari is frontmost.
/// ⌘O / ⌘P toggle the search panels, which then receive typing themselves (they hold the keyboard).
/// ⌃⇥ / ⌃⇧⇥ open/cycle, ↑↓ or j/k navigate, ↵ open, esc close, releasing ⌃ opens the selection.
final class KeyTap {
    private enum Key {
        static let tab: Int64 = 48, ret: Int64 = 36, enter: Int64 = 76, esc: Int64 = 53
        static let up: Int64 = 126, down: Int64 = 125
        static let j: Int64 = 38, k: Int64 = 40, o: Int64 = 31, p: Int64 = 35 // physical keys, so they work in any input language
    }

    private static let safariIDs: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview"]

    private let switcher: Switcher
    private let palette: Palette
    private var tap: CFMachPort?
    private var safariFront = false
    private var swallowedDown = Set<Int64>()

    init(switcher: Switcher, palette: Palette) {
        self.switcher = switcher
        self.palette = palette
        safariFront = Self.isSafariFrontmost
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self else { return }
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self.safariFront = Self.isSafari(app)
            if !self.safariFront, self.switcher.active { self.switcher.cancel() }
            if !self.safariFront { self.palette.close() }
        }
    }

    static var isSafariFrontmost: Bool { isSafari(NSWorkspace.shared.frontmostApplication) }

    private static func isSafari(_ app: NSRunningApplication?) -> Bool {
        app?.bundleIdentifier.map(safariIDs.contains) ?? false
    }

    func start() -> Bool {
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: keyTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        guard safariFront, event.getIntegerValueField(.eventSourceUserData) != Keystroke.marker else { return pass }

        let flags = event.flags
        switch type {
        case .flagsChanged:
            if switcher.active, !flags.contains(.maskControl) { switcher.commit() }
            return pass

        case .keyDown:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            if code == Key.tab, flags.contains(.maskControl) {
                palette.close()
                let back = flags.contains(.maskShift)
                if switcher.active { switcher.move(back ? -1 : 1) }
                else if !switcher.begin(reverse: back) { return pass } // nothing to go back to
                swallowedDown.insert(code)
                return nil
            }
            if !switcher.active, code == Key.o || code == Key.p,
               flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl]) == .maskCommand {
                let mode: Palette.Mode = code == Key.o ? .tabs : .commands
                guard palette.canOpen(mode) else { return pass }
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    DispatchQueue.main.async { [palette] in palette.toggle(mode) } // keep this callback fast
                }
                swallowedDown.insert(code)
                return nil
            }
            guard switcher.active else { return pass }
            switch code {
            case Key.up, Key.k: switcher.move(-1)
            case Key.down, Key.j: switcher.move(1)
            case Key.ret, Key.enter: switcher.commit()
            case Key.esc: switcher.cancel()
            default:
                switcher.cancel()
                return pass
            }
            swallowedDown.insert(code)
            return nil

        case .keyUp:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            return swallowedDown.remove(code) != nil ? nil : pass

        default:
            return pass
        }
    }
}

private func keyTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    return Unmanaged<KeyTap>.fromOpaque(refcon).takeUnretainedValue().handle(type, event)
}
