// Checks the pure logic behind the ⌘O / ⌘P panels. Run: make test-app
import Foundation

var failures = 0
func check<T: Equatable>(_ got: T, _ want: T, _ name: String) {
    if got == want { print("✔ \(name)") } else { failures += 1; print("✖ \(name)\n    got  \(got)\n    want \(want)") }
}

func rank(_ q: String, _ pages: [(String, String)]) -> [Int] {
    PaletteSearch.rank(q, in: pages.map { .init(title: $0.0, page: Bookmark(title: $0.0, url: $0.1, isFavorite: false)) })
}

let pages = [
    ("The big apple", "https://nyc.example/"),        // 0: word prefix
    ("Pineapple recipes", "https://food.example/"),   // 1: substring
    ("Shop", "https://www.apple.com/nl/iphone"),      // 2: host
    ("Apple", "https://store.example/"),              // 3: title prefix
    ("Kopieën paspoorten", "https://reddit.com/r/x"), // 4
    ("كتاب‌های فارسي", "https://books.example/"),     // 5: Arabic ك and ي, half-space
]
check(rank("apple", pages), [3, 0, 2, 1], "title prefix, word prefix, host, substring")
check(rank("KOPIEEN", pages), [4], "case and accents ignored")
check(rank("کتابهای فارسی", pages), [5], "Persian and Arabic letter forms match")
check(rank("shop iphone", pages), [2], "every word must match, in title or URL")
check(rank("shop zebra", pages), [], "one unmatched word rejects the row")
check(rank("example", pages), [0, 1, 3, 5], "ties keep the given order")

func address(_ s: String) -> String? { PaletteSearch.address(s)?.absoluteString }
check(address("apple.com"), "https://apple.com", "bare domain")
check(address(" https://a.com/x?y=1 "), "https://a.com/x?y=1", "full URL")
check(address("apple.com/nl#top"), "https://apple.com/nl#top", "domain with path")
check(address("localhost:3000/a"), "http://localhost:3000/a", "localhost")
check(address("192.168.1.1"), "http://192.168.1.1", "IP address")
for s in ["", "apple", "what is apple.com", "3.14", "a..b", "me@mail.com", "javascript:alert(1)", "https://", "file:///etc/hosts"] {
    check(address(s), nil, "not an address: \(s)")
}
check(PaletteSearch.searchURL(" c++ & فا ", engine: "https://e.com/search")?.absoluteString,
      "https://e.com/search?q=c%2B%2B%20%26%20%D9%81%D8%A7", "search text is encoded")

func leaf(_ title: String, _ url: String) -> [String: Any] {
    ["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": url, "URIDictionary": ["title": title]]
}
let plist: [String: Any] = ["Children": [
    ["WebBookmarkType": "WebBookmarkTypeProxy", "Title": "History"],
    ["WebBookmarkType": "WebBookmarkTypeList", "Title": "BookmarksMenu", "Children": [leaf("C", "https://c.com")]],
    ["WebBookmarkType": "WebBookmarkTypeList", "Title": "BookmarksBar", "Children": [
        leaf("A", "https://a.com"),
        ["WebBookmarkType": "WebBookmarkTypeList", "Title": "Folder", "Children": [leaf("B", "https://b.com")]],
        leaf("Bookmarklet", "javascript:void(0)"),
    ]],
    ["WebBookmarkType": "WebBookmarkTypeList", "Title": "com.apple.ReadingList", "Children": [leaf("R", "https://r.com")]],
    ["WebBookmarkType": "WebBookmarkTypeList", "Title": "Work", "Children": [leaf("D", "https://d.com"), leaf("A2", "https://a.com")]],
    leaf("Loose", "https://loose.com"),
]]
let data = try! PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
let parsed = Bookmarks.parse(data)
check(parsed.map(\.title), ["A", "B", "C", "D", "Loose"], "bookmarks: every folder, Favorites first, no duplicates or Reading List")
check(parsed.map(\.isFavorite), [true, true, false, false, false], "bookmarks: Favorites are marked")
check(Bookmarks.parse(Data("junk".utf8)), [], "bookmarks: unreadable data")

print(failures == 0 ? "all passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
