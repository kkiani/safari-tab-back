import Foundation

/// Safari's bookmarks, read (never written) from Bookmarks.plist.
/// macOS only allows that with Full Disk Access; without it `state` is `.noAccess`.
final class Bookmarks {
    enum State { case unknown, noAccess, loaded }

    private(set) var state = State.unknown
    /// Every bookmark, Favorites first, with its search text prepared once per load.
    private(set) var items: [(bookmark: Bookmark, text: PaletteSearch.Haystack)] = []
    var onUpdate: (() -> Void)?
    var onLoad: ((String) -> Void)? // diagnostics: counts and errors only, never titles or URLs

    private let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Safari/Bookmarks.plist")
    private let queue = DispatchQueue(label: "app.ctrltabback.bookmarks", qos: .userInitiated)
    private var loadedDate: Date? // only touched on `queue`

    /// Reads the file off the main thread, and only when it changed since the last successful read.
    func reload() {
        queue.async { [weak self] in
            guard let self else { return }
            let date = try? FileManager.default.attributesOfItem(atPath: self.file.path)[.modificationDate] as? Date
            if let date, date == self.loadedDate { return }
            do {
                let list = Self.parse(try Data(contentsOf: self.file))
                self.loadedDate = date
                self.finish(.loaded, list, "\(list.count) bookmarks loaded")
            } catch CocoaError.fileReadNoSuchFile {
                self.finish(.loaded, [], "no bookmarks file")
            } catch {
                self.finish(.noAccess, [], "bookmarks not readable: Full Disk Access is off")
            }
        }
    }

    private func finish(_ new: State, _ list: [Bookmark], _ message: String) {
        let items = list.map { (bookmark: $0, text: PaletteSearch.Haystack(title: $0.displayTitle, page: $0)) }
        DispatchQueue.main.async {
            if new == .noAccess, self.state == .noAccess { return }
            self.state = new
            self.items = items
            self.onLoad?(message)
            self.onUpdate?()
        }
    }

    /// The http(s) entries of every folder except the Reading List, Favorites first, each address once.
    static func parse(_ data: Data) -> [Bookmark] {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return [] }
        let top = children(root).filter { $0["Title"] as? String != "com.apple.ReadingList" }
        let isBar = { (n: [String: Any]) in n["Title"] as? String == "BookmarksBar" }
        let all = top.filter(isBar).flatMap { leaves($0, favorite: true) }
            + top.filter { !isBar($0) }.flatMap { leaves($0, favorite: false) }
        var seen = Set<String>()
        return all.filter { seen.insert($0.url).inserted }
    }

    private static func children(_ node: [String: Any]) -> [[String: Any]] {
        node["Children"] as? [[String: Any]] ?? []
    }

    /// `node` itself when it's a bookmark, otherwise everything below it.
    private static func leaves(_ node: [String: Any], favorite: Bool) -> [Bookmark] {
        guard let url = node["URLString"] as? String else {
            return children(node).flatMap { leaves($0, favorite: favorite) }
        }
        guard PaletteSearch.isWeb(url) else { return [] }
        let title = (node["URIDictionary"] as? [String: Any])?["title"] as? String
        return [Bookmark(title: title ?? "", url: url, isFavorite: favorite)]
    }
}
