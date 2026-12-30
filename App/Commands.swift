import AppKit

/// An action in the ⌘P list.
struct Command {
    enum Effect {
        case keystroke(CGKeyCode, CGEventFlags) // one of Safari's own shortcuts
        case addBookmark
        case duplicateTab
        case copyAddress
    }

    let title: String
    let symbol: String
    var shortcut: String?
    let effect: Effect

    static let all: [Command] = [
        Command(title: "New Tab", symbol: "plus", shortcut: "⌘T", effect: .keystroke(17, .maskCommand)),
        Command(title: "New Window", symbol: "macwindow.badge.plus", shortcut: "⌘N", effect: .keystroke(45, .maskCommand)),
        Command(title: "New Private Window", symbol: "hand.raised", shortcut: "⇧⌘N",
                effect: .keystroke(45, [.maskCommand, .maskShift])),
        Command(title: "Toggle Sidebar", symbol: "sidebar.left", shortcut: "⇧⌘L",
                effect: .keystroke(37, [.maskCommand, .maskShift])),
        Command(title: "Close Tab", symbol: "xmark", shortcut: "⌘W", effect: .keystroke(13, .maskCommand)),
        Command(title: "Reopen Last Closed Tab", symbol: "arrow.uturn.backward", shortcut: "⇧⌘T",
                effect: .keystroke(17, [.maskCommand, .maskShift])),
        Command(title: "Duplicate Tab", symbol: "plus.square.on.square", effect: .duplicateTab),
        Command(title: "Copy Page Address", symbol: "link", effect: .copyAddress),
        Command(title: "Reload Page", symbol: "arrow.clockwise", shortcut: "⌘R", effect: .keystroke(15, .maskCommand)),
        Command(title: "Add Bookmark…", symbol: "bookmark", shortcut: "⌘D", effect: .addBookmark),
        Command(title: "Show Bookmarks", symbol: "book", shortcut: "⌃⌘1",
                effect: .keystroke(18, [.maskCommand, .maskControl])),
        // No shortcut shown: ⌘P and ⌘O open our own panels now.
        Command(title: "Print…", symbol: "printer", effect: .keystroke(35, .maskCommand)),
        Command(title: "Open File…", symbol: "folder", effect: .keystroke(31, .maskCommand)),
    ]
}

/// Sends Safari its own keyboard shortcuts. Needs only the Accessibility access the event tap already has.
enum Keystroke {
    /// Tags our events so KeyTap lets them through instead of reopening a panel.
    static let marker: Int64 = 0x4354_4221

    static func send(_ key: CGKeyCode, _ flags: CGEventFlags, to pid: pid_t) {
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) else { return }
            e.flags = flags
            e.setIntegerValueField(.eventSourceUserData, value: marker)
            e.postToPid(pid)
        }
    }
}
