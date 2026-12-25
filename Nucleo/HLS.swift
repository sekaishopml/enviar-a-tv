import Foundation

/// Lectura de listas M3U8.
enum HLS {
    struct Level: Equatable {
        let url: URL
        let width: Int
        let height: Int
        let bandwidth: Int
    }

    struct Playlist {
        var levels: [Level] = []
        var seconds = 0.0
        var isLive = false
        var hasDRM = false
    }

    static func read(_ text: String, base: URL) -> Playlist {
        var list = Playlist()
        let lines = text.lines
        for (i, line) in lines.enumerated() {
            if line.hasPrefix("#EXTINF:") {
                list.seconds += Double(line.dropFirst(8).prefix { $0.isNumber || $0 == "." }) ?? 0
            } else if line.hasPrefix("#EXT-X-STREAM-INF"), let next = address(after: i, in: lines),
                      let url = URL(string: lines[next], relativeTo: base)?.absoluteURL {
                let (w, h) = resolution(line)
                list.levels.append(Level(url: url, width: w, height: h, bandwidth: bandwidth(line)))
            }
        }
        // Mejor calidad primero.
        list.levels.sort { ($0.width * $0.height, $0.bandwidth) > ($1.width * $1.height, $1.bandwidth) }
        list.isLive = text.contains("#EXTINF") && !text.contains("#EXT-X-ENDLIST")
        list.hasDRM = ["com.apple.streamingkeydelivery", "com.widevine", "com.microsoft.playready"].contains { text.contains($0) }
        return list
    }

    /// De una lista con varias calidades deja solo la mejor, con sus pistas de audio.
    static func bestQuality(_ lines: [String]) -> [String] {
        var levels: [(area: Int, rate: Int, tag: Int, address: Int)] = []
        for (i, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF") {
            guard let next = address(after: i, in: lines) else { continue }
            let (w, h) = resolution(line)
            levels.append((w * h, bandwidth(line), i, next))
        }
        guard let best = levels.max(by: { ($0.area, $0.rate) < ($1.area, $1.rate) }) else { return lines }
        let drop = Set(levels.filter { $0.tag != best.tag }.flatMap { [$0.tag, $0.address] })
        return lines.enumerated()
            .filter { !drop.contains($0.offset) && !$0.element.hasPrefix("#EXT-X-I-FRAME-STREAM-INF") }
            .map { $0.element }
    }

    /// Cambia cada dirección de la lista con `replace` (por la del iPhone, al retransmitir).
    static func rewrite(_ text: String, base: URL, replace: (URL) -> String) -> String {
        let lines = bestQuality(text.lines).map { line -> String in
            if line.hasPrefix("#") {
                guard let open = line.range(of: "URI=\""),
                      let close = line.range(of: "\"", range: open.upperBound..<line.endIndex),
                      let url = URL(string: String(line[open.upperBound..<close.lowerBound]), relativeTo: base) else { return line }
                return line.replacingCharacters(in: open.upperBound..<close.lowerBound, with: replace(url.absoluteURL))
            }
            guard !line.isEmpty, let url = URL(string: line, relativeTo: base) else { return line }
            return replace(url.absoluteURL)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func address(after i: Int, in lines: [String]) -> Int? {
        lines.indices.dropFirst(i + 1).first { !lines[$0].isEmpty && !lines[$0].hasPrefix("#") }
    }

    private static func resolution(_ line: String) -> (Int, Int) {
        guard let text = attribute("RESOLUTION", in: line) else { return (0, 0) }
        let parts = text.lowercased().split(separator: "x").compactMap { Int($0) }
        return parts.count == 2 ? (parts[0], parts[1]) : (0, 0)
    }

    private static func bandwidth(_ line: String) -> Int { attribute("BANDWIDTH", in: line).flatMap { Int($0) } ?? 0 }

    /// Valor de un atributo sin comillas. Busca el nombre completo: BANDWIDTH no es AVERAGE-BANDWIDTH.
    private static func attribute(_ name: String, in line: String) -> String? {
        for mark in [":", ","] {
            if let r = line.range(of: mark + name + "=") { return String(line[r.upperBound...].prefix { $0 != "," }) }
        }
        return nil
    }
}

extension String {
    var lines: [String] {
        replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
