import AppKit
import notify
import os

let log = Logger(subsystem: "app.ctrltabback", category: "app")

struct TabInfo: Decodable, Equatable {
    let id: Int
    let windowId: Int
    let title: String
    let url: String
    let favIconUrl: String?

    var host: String {
        guard let h = URL(string: url)?.host, !h.isEmpty else { return url }
        return h
    }

    /// "mail.google.com/mail/u/0" — no scheme, query or fragment.
    var displayURL: String {
        var u = url
        if let i = u.range(of: "://") { u = String(u[i.upperBound...]) }
        if let i = u.firstIndex(where: { $0 == "?" || $0 == "#" }) { u = String(u[..<i]) }
        while u.hasSuffix("/") { u.removeLast() }
        return u.isEmpty ? host : u
    }

    var displayTitle: String { title.isEmpty ? (url.isEmpty ? "Untitled" : url) : title }
}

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

    /// Hands the switch to the extension: its handler is long-polling for exactly this.
    func activate(_ tab: TabInfo) {
        guard let dir else { return log.error("no app group container") }
        let now = Date().timeIntervalSince1970
        let cmd: [String: Any] = ["type": "activate", "seq": Int(now * 1000), "ts": now,
                                  "tabId": tab.id, "windowId": tab.windowId]
        do {
            try JSONSerialization.data(withJSONObject: cmd).write(to: dir.appendingPathComponent("cmd.json"), options: .atomic)
            notify_post(Config.cmdNotify)
            log.notice("activate tab \(tab.id, privacy: .public)")
        } catch {
            log.error("cannot write cmd.json: \(error.localizedDescription, privacy: .public)")
        }
        promote(tab.id)
    }

    /// Optimistic reorder so a rapid second Ctrl+Tab is correct before the extension echoes back.
    func promote(_ id: Int) {
        guard let i = tabs.firstIndex(where: { $0.id == id }), i > 0 else { return }
        tabs.insert(tabs.remove(at: i), at: 0)
    }
}
