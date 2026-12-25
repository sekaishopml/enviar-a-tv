import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct TVError: LocalizedError, Equatable {
    let message: String
    /// La TV no pudo abrir la dirección (error 716). Las Samsung lo dan con cualquier enlace https.
    var notFound = false
    var errorDescription: String? { message }
}

/// Órdenes a la TV por la red local.
struct TVControl {
    let tv: TV

    func load(_ url: URL, title: String, mime: String) async throws {
        _ = try? await send("Stop")
        try await send("SetAVTransportURI", [
            ("CurrentURI", url.absoluteString),
            ("CurrentURIMetaData", UPnP.metadata(title: title, url: url, mime: mime))
        ])
        try await play()
    }

    func play() async throws { try await send("Play", [("Speed", "1")]) }
    func pause() async throws { try await send("Pause") }
    func stop() async throws { try await send("Stop") }

    func state() async throws -> String {
        UPnP.value("CurrentTransportState", in: try await send("GetTransportInfo")) ?? ""
    }

    /// Posición y duración en segundos.
    func position() async throws -> (now: Double, total: Double) {
        let xml = try await send("GetPositionInfo")
        let read = { (tag: String) in UPnP.value(tag, in: xml).flatMap(Clock.parse) ?? 0 }
        return (read("RelTime"), read("TrackDuration"))
    }

    func seek(to seconds: Double) async throws {
        try await send("Seek", [("Unit", "REL_TIME"), ("Target", Clock.upnp(seconds))])
    }

    func volume() async throws -> Int {
        let xml = try await send("GetVolume", [("Channel", "Master")], rendering: true)
        return UPnP.value("CurrentVolume", in: xml).flatMap { Int($0) } ?? 0
    }

    func setVolume(_ level: Int) async throws {
        try await send("SetVolume", [("Channel", "Master"), ("DesiredVolume", String(min(100, max(0, level))))], rendering: true)
    }

    @discardableResult
    private func send(_ action: String, _ arguments: [(String, String)] = [], rendering: Bool = false) async throws -> String {
        guard let url = rendering ? tv.volume : tv.control else { throw TVError(message: "Esta TV no permite cambiar el volumen") }
        let service = rendering ? UPnP.rendering : UPnP.transport
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(service)#\(action)\"", forHTTPHeaderField: "SOAPAction")
        request.httpBody = Data(UPnP.envelope(service: service, action: action, arguments: arguments).utf8)
        let (status, text) = try await LocalHTTP.text(request)
        guard status == 200 else {
            let reason = UPnP.value("errorDescription", in: text) ?? "error \(status)"
            throw TVError(message: "La TV rechazó la orden (\(reason))",
                          notFound: UPnP.value("errorCode", in: text) == "716" || reason.lowercased() == "resource not found")
        }
        return text
    }
}

/// Peticiones a equipos de la red local.
enum LocalHTTP {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: config)
    }()

    static func text(_ request: URLRequest) async throws -> (Int, String) {
        try await withCheckedThrowingContinuation { done in
            session.dataTask(with: request) { data, response, _ in
                guard let http = response as? HTTPURLResponse else {
                    done.resume(throwing: TVError(message: "No hay conexión con la TV. Revisa que esté encendida y en el mismo wifi"))
                    return
                }
                done.resume(returning: (http.statusCode, data.map { String(decoding: $0, as: UTF8.self) } ?? ""))
            }.resume()
        }
    }
}

/// Encuentra la TV: primero la última usada y después el resto de la red.
enum TVFinder {
    static func describe(_ ip: String, port: Int = 9197, timeout: TimeInterval = 4) async -> TV? {
        guard let url = URL(string: "http://\(ip):\(port)/dmr"),
              let (status, xml) = try? await LocalHTTP.text(URLRequest(url: url, timeoutInterval: timeout)), status == 200 else { return nil }
        return UPnP.readDescription(xml, ip: ip, port: port)
    }

    static func scan(prefix: String, port: Int = 9197, range: ClosedRange<Int> = 1...254, progress: @escaping (Double) -> Void = { _ in }) async -> TV? {
        await withTaskGroup(of: TV?.self) { group in
            var pending = range.makeIterator()
            var done = 0
            func next() {
                guard let n = pending.next() else { return }
                group.addTask { await describe("\(prefix).\(n)", port: port, timeout: 2.5) }
            }
            for _ in 0..<32 { next() }
            for await found in group {
                if let tv = found {
                    group.cancelAll()
                    return tv
                }
                done += 1
                progress(Double(done) / Double(range.count))
                next()
            }
            return nil
        }
    }
}
