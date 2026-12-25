import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Servidor pequeño dentro del iPhone: baja el video de internet y se lo entrega a la TV por http,
/// para las TV que no abren enlaces https. Solo atiende a esa TV y solo ese video.
final class Relay {
    private let map = RelayMap()
    private let tvIP: String
    private var listener: Int32 = -1
    private let lock = NSLock()
    private var failure: String?
    private var served = 0

    /// Último problema al leer el video de internet, para explicarlo.
    var lastFailure: String? { lock.lock(); defer { lock.unlock() }; return failure }
    /// Cuántas veces la TV ha pedido algo.
    var requests: Int { lock.lock(); defer { lock.unlock() }; return served }

    init(tvIP: String) { self.tvIP = tvIP }

    deinit { stop() }

    /// Empieza a servir y devuelve la dirección que hay que darle a la TV.
    func start(_ video: Video) throws -> URL {
        guard let me = Relay.myAddress(facing: tvIP) else { throw TVError(message: "El iPhone no está conectado al wifi de la TV") }
        let fd = Sockets.tcp()
        guard fd >= 0 else { throw TVError(message: "No se pudo iniciar la retransmisión") }
        var address = Sockets.address(ip: nil, port: 0)
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ready = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) == 0 && listen(fd, 16) == 0 && getsockname(fd, $0, &size) == 0 }
        }
        guard ready else { close(fd); throw TVError(message: "No se pudo iniciar la retransmisión") }
        listener = fd
        let port = UInt16(bigEndian: address.sin_port)
        let path = map.path(for: video.url, extension: video.isHLS ? "m3u8" : "mp4")
        Thread.detachNewThread { [weak self] in Relay.acceptLoop(fd) { self } }
        guard let url = URL(string: "http://\(me):\(port)\(path)") else { throw TVError(message: "No se pudo iniciar la retransmisión") }
        return url
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        guard listener >= 0 else { return }
        shutdown(listener, Int32(SHUT_RDWR))
        close(listener)
        listener = -1
    }

    private static func acceptLoop(_ fd: Int32, _ relay: @escaping () -> Relay?) {
        while true {
            var from = sockaddr_in()
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let client = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(fd, $0, &size) }
            }
            guard client >= 0 else {
                if errno == EINTR || errno == ECONNABORTED { continue }
                return
            }
            Sockets.prepare(client)
            guard let relay = relay() else { close(client); return }
            let ip = Sockets.text(from)
            Thread.detachNewThread {
                relay.serve(client, from: ip)
                close(client)
            }
        }
    }

    private func serve(_ client: Int32, from ip: String) {
        var data = Data()
        var request: HTTPRequest?
        while request == nil, data.count < 32_768, let chunk = Sockets.read(client) {
            data.append(chunk)
            request = HTTPRequest.parse(data)
        }
        guard let request = request else { return }
        guard ip == tvIP, let url = map.url(for: request.path) else { Sockets.write(client, HTTPReply.head(404, [("Content-Length", "0")])); return }
        guard request.method == "GET" || request.method == "HEAD" else { Sockets.write(client, HTTPReply.head(405, [("Content-Length", "0")])); return }
        lock.lock(); served += 1; lock.unlock()

        let wantsBody = request.method == "GET"
        let source = Download(url, range: request.headers["range"] ?? (wantsBody ? nil : "bytes=0-"))
        defer { source.cancel() }
        guard let response = source.waitForResponse() else {
            fail("No se pudo leer el video de internet")
            Sockets.write(client, HTTPReply.head(502, [("Content-Length", "0")]))
            return
        }
        guard response.statusCode == 200 || response.statusCode == 206 else {
            fail("El servidor del video respondió con un error (\(response.statusCode))")
            Sockets.write(client, HTTPReply.head(response.statusCode, [("Content-Length", "0")]))
            return
        }
        let kind = response.value(forHTTPHeaderField: "Content-Type")
        let base = response.url ?? url
        let mime = MIME.resolve(header: kind, url: base)
        if mime == MIME.hls {
            var body = Data()
            while let chunk = source.next(), body.count < 8_000_000 { body.append(chunk) }
            let text = HLS.rewrite(String(decoding: body, as: UTF8.self), base: base) { map.path(for: $0) }
            let out = Data(text.utf8)
            Sockets.write(client, HTTPReply.head(200, [("Content-Type", mime), ("Content-Length", String(out.count))]))
            if wantsBody { Sockets.write(client, out) }
            return
        }
        // La TV pide partes para adelantar. Si no las pidió, la respuesta va completa.
        let partial = response.statusCode == 206 && request.headers["range"] != nil
        let isSegment = !request.path.hasSuffix("/0.mp4")
        var headers = [("Content-Type", isSegment ? (kind ?? mime) : mime), ("Accept-Ranges", "bytes"), ("transferMode.dlna.org", "Streaming"),
                       ("contentFeatures.dlna.org", "DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000")]
        if let size = response.value(forHTTPHeaderField: "Content-Length") { headers.append(("Content-Length", size)) }
        if partial, let range = response.value(forHTTPHeaderField: "Content-Range") { headers.append(("Content-Range", range)) }
        guard Sockets.write(client, HTTPReply.head(partial ? 206 : 200, headers)), wantsBody else { return }
        while let chunk = source.next() {
            // Al adelantar, la TV corta y pide otra parte: es normal.
            guard Sockets.write(client, chunk) else { return }
        }
    }

    private func fail(_ text: String) { lock.lock(); failure = text; lock.unlock() }

    /// La dirección del iPhone en la red de la TV.
    static func myAddress(facing ip: String) -> String? {
        let fd = Sockets.udp()
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var target = Sockets.address(ip: ip, port: 9)
        var mine = sockaddr_in()
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let linked = withUnsafePointer(to: &target) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, size) == 0 }
        }
        guard linked else { return nil }
        let known = withUnsafeMutablePointer(to: &mine) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) == 0 }
        }
        return known ? Sockets.text(mine) : nil
    }
}

/// Descarga que se lee por partes y se frena sola si la TV va más lento que internet.
final class Download: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let gate = NSCondition()
    private var chunks: [Data] = []
    private var waiting = 0
    private var response: HTTPURLResponse?
    private var finished = false
    private var paused = false
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private let limit = 4_000_000

    init(_ url: URL, range: String?) {
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 6 * 3600
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let range = range { request.setValue(range, forHTTPHeaderField: "Range") }
        self.session = session
        let task = session.dataTask(with: request)
        self.task = task
        task.resume()
    }

    func waitForResponse() -> HTTPURLResponse? {
        gate.lock(); defer { gate.unlock() }
        while response == nil && !finished { gate.wait() }
        return response
    }

    /// Siguiente parte, o `nil` al terminar.
    func next() -> Data? {
        gate.lock(); defer { gate.unlock() }
        while chunks.isEmpty && !finished { gate.wait() }
        guard !chunks.isEmpty else { return nil }
        let chunk = chunks.removeFirst()
        waiting -= chunk.count
        if paused && waiting < limit / 4 {
            paused = false
            task?.resume()
        }
        return chunk
    }

    func cancel() {
        gate.lock()
        finished = true
        chunks = []
        gate.broadcast()
        gate.unlock()
        session?.invalidateAndCancel()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        gate.lock()
        self.response = response as? HTTPURLResponse
        gate.broadcast()
        gate.unlock()
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        gate.lock(); defer { gate.unlock() }
        guard !finished else { return }
        chunks.append(data)
        waiting += data.count
        if waiting > limit && !paused {
            paused = true
            dataTask.suspend()
        }
        gate.broadcast()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        gate.lock()
        finished = true
        gate.broadcast()
        gate.unlock()
    }
}

/// Lo poco que hace falta de los sockets del sistema.
enum Sockets {
    #if canImport(Darwin)
    static func tcp() -> Int32 { socket(AF_INET, SOCK_STREAM, 0) }
    static func udp() -> Int32 { socket(AF_INET, SOCK_DGRAM, 0) }
    private static let quiet: Int32 = 0
    #else
    static func tcp() -> Int32 { socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0) }
    static func udp() -> Int32 { socket(AF_INET, Int32(SOCK_DGRAM.rawValue), 0) }
    private static let quiet = Int32(MSG_NOSIGNAL)
    #endif

    static func address(ip: String?, port: UInt16) -> sockaddr_in {
        var a = sockaddr_in()
        #if canImport(Darwin)
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        if let ip = ip { inet_pton(AF_INET, ip, &a.sin_addr) }
        return a
    }

    static func text(_ address: sockaddr_in) -> String {
        var ip = address.sin_addr
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &ip, &buffer, socklen_t(INET_ADDRSTRLEN))
        return String(cString: buffer)
    }

    /// Si la TV cierra a mitad de camino, que sea un error normal y no cierre la app.
    static func prepare(_ fd: Int32) {
        #if canImport(Darwin)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
    }

    static func read(_ fd: Int32) -> Data? {
        var buffer = [UInt8](repeating: 0, count: 8192)
        let n = recv(fd, &buffer, buffer.count, 0)
        return n > 0 ? Data(buffer[0..<n]) : nil
    }

    @discardableResult
    static func write(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            guard let start = raw.baseAddress else { return true }
            var sent = 0
            while sent < raw.count {
                let n = send(fd, start + sent, raw.count - sent, quiet)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { return false }
                sent += n
            }
            return true
        }
    }
}
