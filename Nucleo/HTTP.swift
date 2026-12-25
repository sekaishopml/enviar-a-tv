import Foundation

/// Lo mínimo de HTTP para atender a la TV.
struct HTTPRequest: Equatable {
    let method: String
    let path: String
    let headers: [String: String]

    /// `nil` mientras no haya llegado la petición completa.
    static func parse(_ data: Data) -> HTTPRequest? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)), let text = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return HTTPRequest(method: String(first[0]), path: String(first[1]), headers: headers)
    }
}

enum HTTPReply {
    private static let reasons = [200: "OK", 206: "Partial Content", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 416: "Range Not Satisfiable", 502: "Bad Gateway"]

    static func head(_ status: Int, _ headers: [(String, String)]) -> Data {
        var text = "HTTP/1.1 \(status) \(reasons[status] ?? "Error")\r\n"
        for (name, value) in headers + [("Connection", "close")] { text += "\(name): \(value)\r\n" }
        return Data((text + "\r\n").utf8)
    }
}

/// Direcciones que la TV puede pedirle al iPhone: solo las del video que se está enviando.
final class RelayMap {
    private let lock = NSLock()
    private let key: String
    private var urls: [String: URL] = [:]
    private var paths: [URL: String] = [:]

    init(key: String = String(UUID().uuidString.prefix(8)).lowercased()) { self.key = key }

    func path(for url: URL, extension ext: String? = nil) -> String {
        lock.lock(); defer { lock.unlock() }
        if let path = paths[url] { return path }
        let own = url.pathExtension
        let safe = !own.isEmpty && own.count <= 4 && own.allSatisfy { $0.isLetter || $0.isNumber } ? own : "ts"
        let path = "/\(key)/\(paths.count).\(ext ?? safe)"
        paths[url] = path
        urls[path] = url
        return path
    }

    func url(for path: String) -> URL? {
        lock.lock(); defer { lock.unlock() }
        return urls[path]
    }
}

enum Silence {
    /// Un segundo de silencio en WAV. Con él, iOS deja la app activa mientras retransmite.
    static func wav(rate: Int = 8000) -> Data {
        var d = Data()
        func text(_ s: String) { d.append(contentsOf: s.utf8) }
        func number(_ n: Int, _ size: Int) { for i in 0..<size { d.append(UInt8(n >> (8 * i) & 255)) } }
        text("RIFF"); number(36 + rate * 2, 4); text("WAVEfmt "); number(16, 4); number(1, 2); number(1, 2)
        number(rate, 4); number(rate * 2, 4); number(2, 2); number(16, 2); text("data"); number(rate * 2, 4)
        d.append(Data(count: rate * 2))
        return d
    }
}
