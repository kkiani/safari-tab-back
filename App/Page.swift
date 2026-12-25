import Foundation

/// Anything with a title and an address that can be drawn as a row: an open tab or a bookmark.
protocol Page {
    var title: String { get }
    var url: String { get }
    var favIconUrl: String? { get }
}

extension Page {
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

struct TabInfo: Page, Decodable, Equatable {
    let id: Int
    let windowId: Int
    let title: String
    let url: String
    let favIconUrl: String?
}

struct Bookmark: Page, Equatable {
    let title: String
    let url: String
    let isFavorite: Bool
    var favIconUrl: String? { nil }
}
