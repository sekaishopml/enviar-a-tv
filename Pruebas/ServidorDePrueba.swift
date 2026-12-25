import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
@testable import Nucleo

/// Servidor http de mentira: hace de TV o de servidor de videos.
final class TestServer {
    typealias Reply = (status: Int, headers: [(String, String)], body: Data)
    let port: UInt16
    private let fd: Int32

    init(_ answer: @escaping (HTTPRequest, String) -> Reply) {
        let fd = Sockets.tcp()
        var address = Sockets.address(ip: "127.0.0.1", port: 0)
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) + listen(fd, 32) + getsockname(fd, $0, &size) }
        }
        self.fd = fd
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread {
            while true {
                let client = accept(fd, nil, nil)
                guard client >= 0 else { return }
                Sockets.prepare(client)
                Thread.detachNewThread {
                    var data = Data()
                    while HTTPRequest.parse(data) == nil, let more = Sockets.read(client) { data.append(more) }
                    if let request = HTTPRequest.parse(data), let end = data.range(of: Data("\r\n\r\n".utf8)) {
                        var body = data[end.upperBound...]
                        let length = Int(request.headers["content-length"] ?? "") ?? 0
                        while body.count < length, let more = Sockets.read(client) { body.append(more) }
                        let reply = answer(request, String(decoding: body, as: UTF8.self))
                        Sockets.write(client, HTTPReply.head(reply.status, reply.headers + [("Content-Length", String(reply.body.count))]))
                        if request.method != "HEAD" { Sockets.write(client, reply.body) }
                    }
                    close(client)
                }
            }
        }
    }

    func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(port)\(path)")! }
    func stop() { shutdown(fd, Int32(SHUT_RDWR)); close(fd) }
}

/// TV Samsung de mentira. Al recibir un video lo pide, como la real.
final class FakeTV {
    private let lock = NSLock()
    private var _orders: [String] = []
    private var _address = ""
    private var _playing = false
    private var _volume = 20
    /// Rechaza estas direcciones con el error 716, como hacen las Samsung con https.
    var refuses: (String) -> Bool = { _ in false }
    var canDecode = true
    private(set) var server: TestServer!

    var orders: [String] { lock.lock(); defer { lock.unlock() }; return _orders }
    var address: String { lock.lock(); defer { lock.unlock() }; return _address }
    var volume: Int { lock.lock(); defer { lock.unlock() }; return _volume }

    init() {
        server = TestServer { [unowned self] request, body in self.answer(request, body) }
    }

    private func answer(_ request: HTTPRequest, _ body: String) -> TestServer.Reply {
        if request.path == "/dmr" { return (200, [], Data(FakeTV.description.utf8)) }
        let action = (request.headers["soapaction"] ?? "").replacingOccurrences(of: "\"", with: "").components(separatedBy: "#").last ?? ""
        lock.lock(); defer { lock.unlock() }
        _orders.append(action)
        func ok(_ xml: String = "<ok/>") -> TestServer.Reply { (200, [], Data(xml.utf8)) }
        switch action {
        case "SetAVTransportURI":
            _address = UPnP.value("CurrentURI", in: body) ?? ""
            if refuses(_address) { return (500, [], Data("<errorCode>716</errorCode><errorDescription>Resource not found</errorDescription>".utf8)) }
        case "Play": _playing = canDecode
        case "Stop": _playing = false
        case "GetTransportInfo": return ok("<CurrentTransportState>\(_playing ? "PLAYING" : "STOPPED")</CurrentTransportState>")
        case "GetPositionInfo": return ok("<TrackDuration>0:23:08</TrackDuration><RelTime>0:01:30</RelTime>")
        case "GetVolume": return ok("<u:X><CurrentVolume>\(_volume)</CurrentVolume></u:X>")
        case "SetVolume": _volume = Int(UPnP.value("DesiredVolume", in: body) ?? "") ?? -1
        default: break
        }
        return ok()
    }

    static let description = """
    <?xml version="1.0"?><root xmlns="urn:schemas-upnp-org:device-1-0"><device><friendlyName>[TV] Home</friendlyName><serviceList>
    <service><serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType><controlURL>/upnp/control/RenderingControl1</controlURL></service>
    <service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType><controlURL>/upnp/control/AVTransport1</controlURL></service>
    </serviceList></device></root>
    """
}
