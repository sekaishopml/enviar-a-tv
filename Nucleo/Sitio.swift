import Foundation

/// Reglas del navegador: qué es un video, qué es un anuncio y cuándo se cambia de sitio.
enum Site {
    /// "www.ejemplo.com.ec" y "video.ejemplo.com.ec" son el mismo sitio: "ejemplo.com.ec".
    static func name(_ host: String) -> String {
        let parts = host.lowercased().split(separator: ".").map(String.init)
        guard parts.count > 2, let last = parts.last else { return host.lowercased() }
        let generic: Set<String> = ["com", "co", "org", "net", "gob", "gov", "edu", "fin", "mil", "ac"]
        return parts.suffix(last.count == 2 && generic.contains(parts[parts.count - 2]) ? 3 : 2).joined(separator: ".")
    }

    static func isSame(_ a: URL?, _ b: URL?) -> Bool {
        guard let x = a?.host, let y = b?.host else { return false }
        return name(x) == name(y)
    }

    private static let videoExtensions: Set<String> = ["m3u8", "mpd", "mp4", "m4v", "webm", "mkv", "mov"]
    static let adMarks = ["doubleclick", "googlesyndication", "imasdk", "adservice", "exoclick", "popads", "propeller", "adsterra", "/vast", "/vpaid", "preroll"]

    /// `certain` indica que la dirección viene de una etiqueta de video y no hace falta mirar su extensión.
    static func video(_ text: String, certain: Bool) -> URL? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        let low = text.lowercased()
        guard !adMarks.contains(where: { low.contains($0) }) else { return nil }
        return certain || videoExtensions.contains(url.pathExtension.lowercased()) ? url : nil
    }

    /// Lo escrito en la barra: una dirección o una búsqueda.
    static func address(from text: String) -> URL? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        if let url = URL(string: clean), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil { return url }
        if !clean.contains(" "), clean.contains("."), let url = URL(string: "https://" + clean), url.host?.contains(".") == true { return url }
        var search = URLComponents(string: "https://duckduckgo.com/")
        search?.queryItems = [URLQueryItem(name: "q", value: clean)]
        return search?.url
    }
}

enum LocalNetwork {
    static func isPrivate(_ ip: String) -> Bool {
        let p = ip.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        guard p.count == 4, ip.split(separator: ".").count == 4 else { return false }
        return p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1]))
    }

    static func prefix(_ ip: String) -> String { ip.split(separator: ".").prefix(3).joined(separator: ".") }

    /// Las conexiones llegan como "192.168.1.5%en0" o "::ffff:192.168.1.5".
    static func clean(_ host: String) -> String {
        let ip = host.split(separator: "%").first.map(String.init) ?? host
        return ip.lowercased().hasPrefix("::ffff:") ? String(ip.dropFirst(7)) : ip
    }
}
