import AppKit

/// One Ctrl+Tab session: begin → move* → commit | cancel.
/// A quick ⌃⇥ tap switches instantly without ever showing the panel (like ⌘⇥).
final class Switcher {
    private(set) var active = false

    private let store: TabStore
    private lazy var panel = SwitcherPanel { [weak self] index in self?.pick(index) }
    private var items: [TabInfo] = []
    private var selection = 0
    private var pendingShow: DispatchWorkItem?

    private static let showDelay: TimeInterval = 0.12

    init(store: TabStore) {
        self.store = store
        store.icons.observe { [weak self] in
            guard let self, self.active else { return }
            self.render()
        }
    }

    func begin(reverse: Bool) -> Bool {
        store.reload()
        // Stay inside the front Safari window: the MRU head is its current tab.
        guard let current = store.tabs.first else { return false }
        items = Array(store.tabs.lazy.filter { $0.windowId == current.windowId }.prefix(Config.maxRows))
        guard items.count >= 2 else { return false }
        active = true
        selection = reverse ? items.count - 1 : 1
        let work = DispatchWorkItem { [weak self] in self?.show() }
        pendingShow = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.showDelay, execute: work)
        return true
    }

    func move(_ delta: Int) {
        guard active else { return }
        selection = (selection + delta + items.count) % items.count
        show()
    }

    func commit() {
        guard active else { return }
        let target = items[selection]
        let current = items[0]
        end()
        guard target.id != current.id else { return }
        store.activate(target)
    }

    func cancel() { end() }

    private func pick(_ index: Int) {
        guard active, items.indices.contains(index) else { return }
        selection = index
        commit()
    }

    private func show() {
        pendingShow?.cancel()
        pendingShow = nil
        render()
        if !panel.isVisible { panel.present() }
    }

    private func render() {
        panel.render(items.map { PanelRow(page: $0) }, selection: selection, icons: store.icons)
    }

    private func end() {
        active = false
        pendingShow?.cancel()
        pendingShow = nil
        panel.orderOut(nil)
    }
}
