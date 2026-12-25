import AppKit
import SafariServices
import ServiceManagement

enum Config {
    static let appGroup = Bundle.main.object(forInfoDictionaryKey: "CTBAppGroup") as? String ?? ""
    static let extensionID = Bundle.main.object(forInfoDictionaryKey: "CTBExtensionID") as? String ?? ""
    static let notifyName = "app.ctrltabback.mru"
    static let cmdNotify = "app.ctrltabback.cmd"
    static let maxRows = 6 // current tab + 5 back
    static let searchEngine = "https://www.google.com/search" // takes ?q=
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = TabStore()
    private lazy var switcher = Switcher(store: store)
    private let bookmarks = Bookmarks()
    private lazy var palette = Palette(store: store, bookmarks: bookmarks)
    private var tap: KeyTap?
    private var statusItem: NSStatusItem!
    private var trustTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        store.start()
        bookmarks.onLoad = { log.notice("\($0, privacy: .public)") }
        bookmarks.reload()
        setupStatusItem()
        startTap(prompt: true)
    }

    // MARK: Event tap / Accessibility

    private func startTap(prompt: Bool) {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        if AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary) {
            let t = KeyTap(switcher: switcher, palette: palette)
            if t.start() { tap = t }
            return
        }
        trustTimer?.invalidate()
        trustTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] timer in
            guard AXIsProcessTrusted() else { return }
            timer.invalidate()
            self?.startTap(prompt: false)
        }
    }

    // MARK: Menu bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let img = NSImage(systemSymbolName: "arrow.uturn.backward.square", accessibilityDescription: "Ctrl+Tab Back")
        img?.isTemplate = true
        statusItem.button?.image = img
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let title = NSMenuItem(title: "Ctrl+Tab Back", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)

        let trusted = AXIsProcessTrusted() && tap != nil
        let ax = NSMenuItem(title: trusted ? "Shortcuts active (⌃⇥, ⌘O, ⌘P)" : "Grant Accessibility Access…",
                            action: trusted ? nil : #selector(openAccessibility), keyEquivalent: "")
        ax.target = self
        ax.isEnabled = !trusted
        menu.addItem(ax)
        if bookmarks.state == .noAccess {
            menu.addItem(item("Grant Full Disk Access for Bookmarks…", #selector(openFullDiskAccess)))
        }

        menu.addItem(.separator())
        menu.addItem(item("Safari Extension Settings…", #selector(openExtensionSettings)))
        let login = item("Launch at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(item("Quit", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func openAccessibility() {
        startTap(prompt: true)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func openFullDiskAccess() { Palette.openFullDiskAccess() }

    @objc private func openExtensionSettings() {
        SFSafariApplication.showPreferencesForExtension(withIdentifier: Config.extensionID) { error in
            if let error { NSLog("CtrlTabBack: cannot open Safari settings: \(error)") }
        }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            NSLog("CtrlTabBack: login item: \(error)")
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
