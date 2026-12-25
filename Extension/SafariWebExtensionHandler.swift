import Foundation
import SafariServices
import notify
import os

private let log = Logger(subsystem: "app.ctrltabback", category: "extension")

private enum Shared {
    static let mruNotify = "app.ctrltabback.mru"
    static let cmdNotify = "app.ctrltabback.cmd"
    static let waitTimeout: TimeInterval = 25
    static let freshness: TimeInterval = 2

    static let dir: URL? = {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "CTBAppGroup") as? String else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }()

    /// The app's latest command, if newer than `after` and fresh.
    static func command(after seq: Int) -> [String: Any]? {
        guard let url = dir?.appendingPathComponent("cmd.json"),
              let data = try? Data(contentsOf: url),
              let cmd = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let s = cmd["seq"] as? Int, s > seq,
              let ts = cmd["ts"] as? Double, Date().timeIntervalSince1970 - ts < freshness
        else { return nil }
        return cmd
    }
}

/// Two jobs:
///  • "mru":  background.js pushes the tab lists → write them for the app
///            (mru.json: recent tabs, tiny, read on every ⌃⇥; tabs.json: every tab, read by ⌘O/⌘P).
///  • "wait": background.js long-polls; we answer the moment the app posts a command
///            (app → cmd.json + Darwin notification → here → JS → browser.tabs.update).
@objc(SafariWebExtensionHandler)
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let msg = item?.userInfo?[SFExtensionMessageKey] as? [String: Any] ?? [:]

        switch msg["type"] as? String {
        case "mru":
            if let tabs = msg["tabs"] as? [Any] { write(tabs, all: msg["all"] as? [Any] ?? tabs) }
            reply(context, ["ok": true])
        case "wait":
            Waiter(context: context, after: msg["after"] as? Int ?? 0).start()
        case "log":
            log.notice("js: \(String(describing: msg["text"] ?? ""), privacy: .public)")
            reply(context, ["ok": true])
        default:
            reply(context, ["ok": false])
        }
    }

    private func write(_ tabs: [Any], all: [Any]) {
        guard let dir = Shared.dir,
              let data = try? JSONSerialization.data(withJSONObject: ["tabs": tabs]),
              let allData = try? JSONSerialization.data(withJSONObject: ["tabs": all]) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if (try? allData.write(to: dir.appendingPathComponent("tabs.json"), options: .atomic)) == nil {
            log.error("cannot write tabs.json")
        }
        guard (try? data.write(to: dir.appendingPathComponent("mru.json"), options: .atomic)) != nil else {
            log.error("cannot write mru.json")
            return
        }
        notify_post(Shared.mruNotify)
    }
}

private func reply(_ context: NSExtensionContext, _ payload: [String: Any]) {
    let item = NSExtensionItem()
    item.userInfo = [SFExtensionMessageKey: payload]
    context.completeRequest(returningItems: [item], completionHandler: nil)
}

/// One pending long-poll request. Completes exactly once: on a command or on timeout.
private final class Waiter {
    private static var retained: [ObjectIdentifier: Waiter] = [:]
    private static let queue = DispatchQueue(label: "app.ctrltabback.wait")

    private let context: NSExtensionContext
    private let after: Int
    private var token: Int32 = NOTIFY_TOKEN_INVALID
    private var done = false

    init(context: NSExtensionContext, after: Int) {
        self.context = context
        self.after = after
    }

    func start() {
        Self.queue.async { [self] in
            Self.retained[ObjectIdentifier(self)] = self
            // A command may have landed between the previous answer and this request.
            if let cmd = Shared.command(after: after) { return finish(cmd) }
            notify_register_dispatch(Shared.cmdNotify, &token, Self.queue) { [weak self] _ in
                guard let self, let cmd = Shared.command(after: self.after) else { return }
                self.finish(cmd)
            }
            Self.queue.asyncAfter(deadline: .now() + Shared.waitTimeout) { [weak self] in
                self?.finish(["type": "timeout"])
            }
        }
    }

    private func finish(_ payload: [String: Any]) {
        guard !done else { return }
        done = true
        if token != NOTIFY_TOKEN_INVALID { notify_cancel(token) }
        reply(context, payload)
        Self.retained[ObjectIdentifier(self)] = nil
    }
}
