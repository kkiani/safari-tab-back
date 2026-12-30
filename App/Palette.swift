import AppKit

/// The ⌘O (tabs) and ⌘P (the same plus commands) panels: query → rows → commit.
/// ⌘O acts like the address bar and loads pages in the current tab; ⌘P opens them in a new one.
final class Palette {
    enum Mode { case tabs, commands }

    private enum Entry {
        case command(Command)
        case tab(TabInfo)
        case bookmark(Bookmark)
        case open(URL)
        case search(String, URL)
        case grantAccess
    }

    private(set) var active = false

    private let store: TabStore
    private let bookmarks: Bookmarks
    private var mode = Mode.tabs
    private var query = ""
    private var tabs: [TabInfo] = []
    private var pool: [Entry] = []     // everything searchable, in empty-query order
    private var stacks: [PaletteSearch.Haystack] = []
    private var blankCount = 0         // how much of the pool an empty query shows

    private static let maxResults = 50
    private static let lastVisibleRow = 7
    private var shown: [Entry] = []
    private var selection = 0

    private lazy var panel: PalettePanel = {
        let p = PalettePanel(onPick: { [weak self] i in self?.commit(i) },
                             onHover: { [weak self] i in self?.selection = i })
        p.onQuery = { [weak self] q in self?.search(q) }
        p.onMove = { [weak self] d in self?.move(d) }
        p.onCommit = { [weak self] in self.map { $0.commit($0.selection) } }
        p.onClose = { [weak self] in self?.close() }
        p.onScroll = { [weak self] in self?.fetchIcons() }
        return p
    }()

    init(store: TabStore, bookmarks: Bookmarks) {
        self.store = store
        self.bookmarks = bookmarks
        store.icons.observe { [weak self] in
            guard let self, self.active else { return }
            self.render()
        }
        bookmarks.onUpdate = { [weak self] in
            guard let self, self.active else { return }
            self.buildPool()
            self.search(self.query, keepSelection: true)
        }
    }

    /// Without tab data (extension off) ⌘O is left to Safari; most ⌘P actions still work.
    func canOpen(_ mode: Mode) -> Bool { mode == .commands || !store.tabs.isEmpty }

    /// Same shortcut again closes; the other one changes mode.
    func toggle(_ new: Mode) {
        if active, mode == new { return close() }
        mode = new
        active = true
        bookmarks.reload()
        tabs = store.windowTabs()
        buildPool()
        let isTabs = new == .tabs
        panel.present(symbol: isTabs ? "globe" : "ellipsis",
                      placeholder: isTabs ? "Search or enter address" : "Search commands, tabs and the web",
                      text: isTabs ? tabs.first?.url ?? "" : "")
        search("")
    }

    func close() {
        guard active else { return }
        active = false // first: hiding the panel makes it resign key, which calls back here
        panel.orderOut(nil)
    }

    // MARK: Rows

    private func buildPool() {
        // The current tab goes last, so ⌘O ↵ returns to the previous one.
        let ordered = Array(tabs.dropFirst()) + tabs.prefix(1)
        pool = ordered.map(Entry.tab)
        stacks = ordered.map { .init(title: $0.displayTitle, page: $0) }
        if mode == .commands {
            let hasPage = tabs.first.map { PaletteSearch.isWeb($0.url) } ?? false
            let commands = Command.all.filter {
                switch $0.effect {
                case .keystroke: return true
                case .addBookmark, .duplicateTab, .copyAddress: return hasPage
                }
            }
            pool = commands.map(Entry.command) + pool
            stacks = commands.map { .init(title: $0.title) } + stacks
        }
        blankCount = pool.count
        // Favorites come first in `items`. Open pages stay listed, so a bookmark shows up as soon as it's added.
        for (b, text) in bookmarks.items {
            pool.append(.bookmark(b))
            stacks.append(text)
            if mode == .commands, b.isFavorite { blankCount = pool.count }
        }
    }

    private func search(_ text: String, keepSelection: Bool = false) {
        query = text
        if text.allSatisfy(\.isWhitespace) {
            shown = Array(pool.prefix(blankCount))
        } else {
            shown = PaletteSearch.rank(text, in: stacks).prefix(Self.maxResults).map { pool[$0] }
            if let url = PaletteSearch.address(text) {
                // Typing an address means going there, unless exactly that page is already open.
                let isOpen = tabs.contains { Self.samePage($0.url, url.absoluteString) }
                shown.insert(.open(url), at: isOpen ? min(1, shown.count) : 0)
            } else if let url = PaletteSearch.searchURL(text, engine: Config.searchEngine) {
                // After the matches, but never below the fold.
                shown.insert(.search(text.trimmingCharacters(in: .whitespaces), url), at: min(shown.count, Self.lastVisibleRow))
            }
        }
        if bookmarks.state == .noAccess { shown.append(.grantAccess) }
        selection = keepSelection ? min(selection, max(shown.count - 1, 0)) : 0
        render(resetScroll: !keepSelection)
        fetchIcons()
    }

    private static func samePage(_ a: String, _ b: String) -> Bool {
        func key(_ s: String) -> Substring {
            var k = Substring(s.lowercased())
            if let i = k.range(of: "://") { k = k[i.upperBound...] }
            if k.hasPrefix("www.") { k = k.dropFirst(4) }
            return k.hasSuffix("/") ? k.dropLast() : k
        }
        return key(a) == key(b)
    }

    private func render(resetScroll: Bool = false) {
        panel.render(shown.map(row), selection: selection, icons: store.icons, resetScroll: resetScroll)
    }

    private func row(_ entry: Entry) -> PanelRow {
        switch entry {
        case .command(let c):
            return PanelRow(icon: .symbol(c.symbol), title: c.title, trailing: c.shortcut)
        case .tab(let t):
            return PanelRow(page: t, hint: t.id == tabs.first?.id ? "Current Tab" : "Switch to Tab")
        case .bookmark(let b):
            if let tab = openTab(b) { return PanelRow(page: b, hint: tab.id == tabs.first?.id ? "Current Tab" : "Switch to Tab") }
            return PanelRow(page: b, hint: b.isFavorite ? "Open Favorite" : "Open Bookmark")
        case .open(let u):
            return PanelRow(icon: .symbol("arrow.up.right"), title: "Open \(u.absoluteString)", hint: mode == .tabs ? "Current Tab" : "New Tab")
        case .search(let text, _):
            return PanelRow(icon: .symbol("magnifyingglass"), title: "Search for “\(text)”", hint: mode == .tabs ? "Current Tab" : "New Tab")
        case .grantAccess:
            return PanelRow(icon: .symbol("star"), title: "Grant access to search your bookmarks…",
                            subtitle: "Turn on Ctrl+Tab Back under Full Disk Access")
        }
    }

    /// Only for rows on screen, so opening ⌘P doesn't contact every bookmarked site.
    private func fetchIcons() {
        let pages = panel.visibleRows.compactMap { i -> (any Page)? in
            switch shown[i] {
            case .tab(let t): return t
            case .bookmark(let b): return b
            default: return nil
            }
        }
        store.icons.prefetch(pages)
    }

    // MARK: Actions

    private func move(_ delta: Int) {
        guard !shown.isEmpty else { return }
        selection = (selection + delta + shown.count) % shown.count
        render()
        panel.revealSelection()
    }

    private func commit(_ index: Int) {
        guard active, shown.indices.contains(index) else { return }
        let entry = shown[index]
        let current = tabs.first
        close()
        switch entry {
        case .command(let c): run(c, current: current)
        case .tab(let t): switchTo(t)
        case .bookmark(let b): if let tab = openTab(b) { switchTo(tab) } else { load(b.url) }
        case .open(let url), .search(_, let url): load(url.absoluteString)
        case .grantAccess: Self.openFullDiskAccess()
        }
    }

    private func openTab(_ bookmark: Bookmark) -> TabInfo? { tabs.first { $0.url == bookmark.url } }

    private func switchTo(_ tab: TabInfo) {
        if tab.id != tabs.first?.id { store.activate(tab) }
    }

    private func load(_ url: String) {
        if mode == .tabs, let current = tabs.first { store.navigate(current, to: url) } else { store.open(url) }
    }

    private func run(_ command: Command, current: TabInfo?) {
        switch command.effect {
        case .keystroke(let key, let flags): press(key, flags)
        case .addBookmark: press(2, .maskCommand)
        case .duplicateTab:
            if let current { store.duplicate(current) }
        case .copyAddress:
            guard let current else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(current.url, forType: .string)
        }
    }

    private func press(_ key: CGKeyCode, _ flags: CGEventFlags) {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, KeyTap.isSafariFrontmost else { return }
        // Give the keyboard a moment to return to Safari's window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { Keystroke.send(key, flags, to: pid) }
    }

    static func openFullDiskAccess() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
}
