import Foundation

/// Un video encontrado en una página.
struct Video: Identifiable, Equatable {
    enum State: Equatable {
        case checking
        case ready
        /// El servidor contesta, pero no entrega el video fuera de su página.
        case denied
        case failed(String)
    }

    let url: URL
    var title: String
    var mime: String
    var width = 0
    var height = 0
    var seconds = 0.0
    var bytes: Int64 = 0
    var isLive = false
    var state = State.checking
    /// Direcciones de las otras calidades de la misma lista M3U8.
    var levels: [URL] = []

    var id: URL { url }
    var isHLS: Bool { mime == MIME.hls }

    init(url: URL, title: String) {
        self.url = url
        self.title = title
        self.mime = MIME.guess(for: url)
    }

    /// "mp4 · 960×720 · 226 MB · 23:03"
    var facts: String {
        var parts = [isHLS ? "m3u8" : (mime.split(separator: "/").last.map(String.init) ?? "video")]
        if width > 0 && height > 0 { parts.append("\(width)×\(height)") }
        if bytes > 1_000_000 { parts.append("\(Int((Double(bytes) / 1_000_000).rounded())) MB") }
        if isLive { parts.append("en vivo") } else if seconds > 0 { parts.append(Clock.text(seconds)) }
        return parts.joined(separator: " · ")
    }

    /// El principal va primero: el que se puede enviar, el más largo y, a igual duración, el de más calidad.
    static func ranked(_ videos: [Video]) -> [Video] {
        let inside = Set(videos.flatMap { $0.levels })
        func score(_ v: Video) -> [Double] {
            [v.state == .ready ? 1 : 0, v.isLive ? 1e9 : v.seconds.rounded(), Double(v.width * v.height), v.isHLS ? 1 : 0, Double(v.bytes)]
        }
        return videos.enumerated()
            .filter { !inside.contains($0.element.url) }
            .sorted { a, b in
                for (x, y) in zip(score(a.element), score(b.element)) where x != y { return x > y }
                return a.offset < b.offset
            }
            .map { $0.element }
    }
}

enum MIME {
    static let hls = "application/vnd.apple.mpegurl"
    private static let byExtension = [
        "m3u8": hls, "mpd": "application/dash+xml", "webm": "video/webm", "mkv": "video/x-matroska",
        "mov": "video/quicktime", "m4v": "video/mp4", "mp4": "video/mp4", "ts": "video/mp2t"
    ]

    static func guess(for url: URL) -> String { byExtension[url.pathExtension.lowercased()] ?? "video/mp4" }

    /// Tipo definitivo, con lo que dice el servidor. Muchos responden "octet-stream", que la TV no acepta.
    static func resolve(header: String?, url: URL) -> String {
        let kind = (header ?? "").split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        if kind.contains("mpegurl") || url.pathExtension.lowercased() == "m3u8" { return hls }
        return kind.hasPrefix("video/") ? kind : guess(for: url)
    }
}

enum Clock {
    static func text(_ seconds: Double) -> String {
        let s = Int(max(0, seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Formato que usa la TV: "01:00:15".
    static func upnp(_ seconds: Double) -> String {
        let s = Int(max(0, seconds))
        return String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }

    static func parse(_ text: String) -> Double? {
        let parts = text.split(separator: ":").map { Double($0) }
        guard parts.count == 3, let h = parts[0], let m = parts[1], let s = parts[2] else { return nil }
        return h * 3600 + m * 60 + s
    }
}
