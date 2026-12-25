import AppKit

/// Per-host favicon cache: memory → disk → network (fetched ahead of time, never while drawing).
final class FaviconCache {
    private var observers: [() -> Void] = []

    private var memory: [String: NSImage] = [:]
    private var inflight = Set<String>()
    private var failed = Set<String>()
    private let dir: URL
    private let session: URLSession

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        dir = caches.appendingPathComponent("app.ctrltabback/favicons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 5
        cfg.httpMaximumConnectionsPerHost = 2
        session = URLSession(configuration: cfg)
    }

    /// Called on the main thread whenever a new icon arrives.
    func observe(_ f: @escaping () -> Void) { observers.append(f) }

    func image(for tab: any Page) -> NSImage? {
        let key = Self.key(tab.host)
        if let img = memory[key] { return img }
        if let img = NSImage(contentsOf: dir.appendingPathComponent(key)) {
            memory[key] = img
            return img
        }
        return nil
    }

    func prefetch(_ tabs: [any Page]) {
        for tab in tabs { fetch(tab) }
    }

    private func fetch(_ tab: any Page) {
        let key = Self.key(tab.host)
        guard !key.isEmpty, image(for: tab) == nil, !inflight.contains(key), !failed.contains(key),
              let url = URL(string: tab.url), let scheme = url.scheme, scheme.hasPrefix("http"), let host = url.host
        else { return }

        var candidates: [URL] = []
        if let s = tab.favIconUrl, !s.isEmpty, let u = URL(string: s) { candidates.append(u) }
        if let u = URL(string: "\(scheme)://\(host)/favicon.ico") { candidates.append(u) }
        inflight.insert(key)
        attempt(candidates, key: key)
    }

    private func attempt(_ urls: [URL], key: String) {
        guard let url = urls.first else {
            inflight.remove(key)
            failed.insert(key)
            return
        }
        session.dataTask(with: url) { [weak self] data, resp, _ in
            let ok = (resp as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? (resp != nil)
            let img = ok ? data.flatMap(Self.decode) : nil
            DispatchQueue.main.async {
                guard let self else { return }
                guard let img, let png = img.png else { return self.attempt(Array(urls.dropFirst()), key: key) }
                self.inflight.remove(key)
                self.memory[key] = img
                try? png.write(to: self.dir.appendingPathComponent(key), options: .atomic)
                self.observers.forEach { $0() }
            }
        }.resume()
    }

    /// Picks the best ICO frame and rasterises to 64 px so drawing stays trivially cheap.
    private static func decode(_ data: Data) -> NSImage? {
        guard let src = NSImage(data: data), src.isValid, src.size.width > 0 else { return nil }
        let side: CGFloat = 64
        let out = NSImage(size: NSSize(width: side, height: side))
        out.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        src.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        out.unlockFocus()
        return out
    }

    private static func key(_ host: String) -> String {
        let h = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return String(h.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" ? Character($0) : "_" })
    }
}

private extension NSImage {
    var png: Data? {
        guard let tiff = tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
