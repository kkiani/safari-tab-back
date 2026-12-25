import AppKit
import notify
import os

let log = Logger(subsystem: "app.ctrltabback", category: "app")

private struct Snapshot: Decodable { let tabs: [TabInfo] }

/// MRU tab list written by the Safari extension into the shared App Group container.
final class TabStore {
    private(set) var tabs: [TabInfo] = []
    let icons = FaviconCache()

    private let dir: URL?
    private let fileURL: URL?
    private var lastData = Data()
    private var token: Int32 = 0

    init() {
        dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Config.appGroup)
        fileURL = dir?.appendingPathComponent("mru.json")
    }

    func start() {
        reload()
        notify_register_dispatch(Config.notifyName, &token, .main) { [weak self] _ in self?.reload() }
    }

    /// Cheap: a ~1 KB read, decoded only when it actually changed.
    func reload() {
        guard let url = fileURL, let data = try? Data(contentsOf: url), data != lastData else { return }
        lastData = data
        guard let snap = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        tabs = snap.tabs
        icons.prefetch(tabs)
    }

    /// Every tab of the front window: recently viewed first (current tab at index 0), then the rest.
    /// Reads the larger tabs.json, so it's only called when a panel opens.
    func windowTabs() -> [TabInfo] {
        reload()
        guard let window = tabs.first?.windowId else { return [] }
        let recent = tabs.filter { $0.windowId == window }
        guard let url = dir?.appendingPathComponent("tabs.json"), let data = try? Data(contentsOf: url),
              let snap = try? JSONDecoder().decode(Snapshot.self, from: data) else { return recent }
        let known = Set(recent.map(\.id))
        return recent + snap.tabs.filter { $0.windowId == window && !known.contains($0.id) }
    }

    func activate(_ tab: TabInfo) {
        send(["type": "activate", "tabId": tab.id, "windowId": tab.windowId])
        promote(tab)
    }

    /// Opens an address in a new tab of the front window.
    func open(_ url: String) {
        guard let window = tabs.first?.windowId else { return }
        send(["type": "open", "url": url, "windowId": window])
    }

    /// Loads an address in an existing tab.
    func navigate(_ tab: TabInfo, to url: String) {
        send(["type": "navigate", "url": url, "tabId": tab.id, "windowId": tab.windowId])
    }

    func duplicate(_ tab: TabInfo) {
        send(["type": "duplicate", "tabId": tab.id, "windowId": tab.windowId])
    }

    /// Hands a command to the extension: its handler is long-polling for exactly this.
    private func send(_ command: [String: Any]) {
        guard let dir else { return log.error("no app group container") }
        let now = Date().timeIntervalSince1970
        let cmd = command.merging(["seq": Int(now * 1000), "ts": now]) { $1 }
        do {
            try JSONSerialization.data(withJSONObject: cmd).write(to: dir.appendingPathComponent("cmd.json"), options: .atomic)
            notify_post(Config.cmdNotify)
            // Type and tab id only: addresses and searches stay out of the system log.
            log.notice("\(command["type"] as? String ?? "", privacy: .public) tab \(command["tabId"] as? Int ?? 0, privacy: .public)")
        } catch {
            log.error("cannot write cmd.json: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Optimistic reorder so a rapid second Ctrl+Tab is correct before the extension echoes back.
    private func promote(_ tab: TabInfo) {
        tabs.removeAll { $0.id == tab.id }
        tabs.insert(tab, at: 0)
    }
}
