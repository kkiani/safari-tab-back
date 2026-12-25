import Foundation

/// Pure text logic of the ⌘O / ⌘P panels: ranking, and telling addresses from searches.
enum PaletteSearch {
    // MARK: Ranking

    /// Searchable text of one row, folded once so each keystroke stays cheap.
    struct Haystack {
        fileprivate let title: String, words: [Substring], host: String, url: String

        init(title: String, page: (any Page)? = nil) {
            self.title = fold(title)
            words = self.title.split { !$0.isLetter && !$0.isNumber }
            let h = fold(page?.host ?? "")
            host = h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
            url = fold(page.map { $0.displayURL.removingPercentEncoding ?? $0.displayURL } ?? "")
        }
    }

    /// Indices of the matching rows, best first. Every typed word must match; ties keep the given order.
    static func rank(_ query: String, in stacks: [Haystack]) -> [Int] {
        let tokens = fold(query).split(whereSeparator: \.isWhitespace)
        return stacks.enumerated()
            .compactMap { i, s in score(tokens, s).map { (index: i, score: $0) } }
            .sorted { ($0.score, $0.index) < ($1.score, $1.index) }
            .map(\.index)
    }

    private static func score(_ tokens: [Substring], _ s: Haystack) -> Int? {
        var total = 0
        for t in tokens {
            if s.title.hasPrefix(t) { continue }
            if s.words.contains(where: { $0.hasPrefix(t) }) { total += 1 }
            else if s.host.contains(t) { total += 2 }
            else if s.title.contains(t) || s.url.contains(t) { total += 3 }
            else { return nil }
        }
        return total
    }

    /// Ignores case, accents and width; unifies the Arabic and Persian forms of ی and ک; drops the half-space.
    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "ي", with: "ی")
            .replacingOccurrences(of: "ك", with: "ک")
            .replacingOccurrences(of: "\u{200C}", with: "")
    }

    // MARK: Address or search

    static func isWeb(_ url: String) -> Bool {
        let u = url.lowercased()
        return u.hasPrefix("http://") || u.hasPrefix("https://")
    }

    /// The address the text stands for, or nil when it should be searched for instead.
    static func address(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(where: \.isWhitespace) else { return nil }
        if isWeb(t) { return URL(string: t).flatMap { ($0.host ?? "").isEmpty ? nil : $0 } }

        guard let u = URL(string: "https://" + t), let host = u.host, u.user == nil else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        let isIP = labels.count == 4 && labels.allSatisfy { UInt8($0) != nil }
        if host.lowercased() == "localhost" || isIP { return URL(string: "http://" + t) } // usually a dev server
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }),
              let tld = labels.last, tld.count >= 2, tld.contains(where: \.isLetter) else { return nil }
        return u
    }

    static func searchURL(_ text: String, engine: String) -> URL? {
        guard var c = URLComponents(string: engine) else { return nil }
        c.queryItems = [URLQueryItem(name: "q", value: text.trimmingCharacters(in: .whitespacesAndNewlines))]
        // URLComponents leaves "+" alone, which servers read as a space.
        let encoded = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        c.percentEncodedQuery = encoded
        return c.url
    }
}
