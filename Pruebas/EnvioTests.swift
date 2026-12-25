import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import Nucleo

/// La cadena completa con un servidor de videos y una TV de mentira: buscar, revisar, enviar y retransmitir.
final class EnvioTests: XCTestCase {
    private static let movie = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) })
    private var source: TestServer!
    private var fake: FakeTV!
    private var tv: TV!

    override func setUp() async throws {
        source = TestServer { request, _ in EnvioTests.answer(request) }
        fake = FakeTV()
        let found = await TVFinder.describe("127.0.0.1", port: Int(fake.server.port))
        tv = try XCTUnwrap(found)
    }

    override func tearDown() { source.stop(); fake.server.stop() }

    private static func answer(_ request: HTTPRequest) -> TestServer.Reply {
        let empty = Data()
        switch request.path.components(separatedBy: "?")[0] {
        case "/niega": return (403, [], empty)
        case "/vencido": return (410, [], empty)
        case "/pagina": return (200, [("Content-Type", "text/html; charset=utf-8")], Data("<html>".utf8))
        case "/desvio": return (302, [("Location", "http://127.0.0.1:9/no")], empty)
        case "/movido": return (302, [("Location", "/video.mp4")], empty)
        case "/lista.m3u8": return (200, [("Content-Type", "application/x-mpegURL")], Data("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1,RESOLUTION=640x360\nbaja.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=9,RESOLUTION=1920x1080\nalta.m3u8\n".utf8))
        case "/alta.m3u8": return (200, [("Content-Type", "application/x-mpegURL")], Data(("#EXTM3U\n" + String(repeating: "#EXTINF:10,\nparte.ts?x=1&y=2\n", count: 130) + "#EXT-X-ENDLIST\n").utf8))
        default:
            let kind = request.path.hasPrefix("/parte") ? "video/mp2t" : "application/octet-stream"
            guard let range = request.headers["range"] else { return (200, [("Content-Type", kind)], movie) }
            let parts = range.dropFirst("bytes=".count).split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
            let start = parts[0] ?? 0, end = min((parts.count > 1 ? parts[1] : nil) ?? movie.count - 1, movie.count - 1)
            return (206, [("Content-Type", kind), ("Content-Range", "bytes \(start)-\(end)/\(movie.count)")], movie.subdata(in: start..<(end + 1)))
        }
    }

    private func checked(_ path: String) async -> Video { await MediaProbe.check(Video(url: source.url(path), title: "Peli & \"Cine\" ñ")) }

    private func get(_ url: URL, method: String = "GET", range: String? = nil) async throws -> (HTTPURLResponse, Data) {
        try await withCheckedThrowingContinuation { done in
            var request = URLRequest(url: url)
            request.httpMethod = method
            if let range = range { request.setValue(range, forHTTPHeaderField: "Range") }
            URLSession.shared.dataTask(with: request) { data, response, error in
                if let http = response as? HTTPURLResponse { done.resume(returning: (http, data ?? Data())) } else { done.resume(throwing: error ?? URLError(.unknown)) }
            }.resume()
        }
    }

    func testRevisaElVideo() async {
        let good = await checked("/video.mp4")
        XCTAssertEqual(good.state, .ready)
        XCTAssertEqual(good.bytes, 3_000_000)
        XCTAssertEqual(good.mime, "video/mp4")
        let moved = await checked("/movido")
        XCTAssertEqual(moved.state, .ready)
        let list = await checked("/lista.m3u8")
        XCTAssertEqual(list.facts, "m3u8 · 1920×1080 · 21:40")
        XCTAssertEqual(list.levels.count, 2)
    }

    func testReconoceServidoresQueLoNiegan() async {
        for path in ["/niega", "/pagina", "/desvio"] {
            let v = await checked(path)
            XCTAssertEqual(v.state, .denied, path)
        }
        let old = await checked("/vencido")
        guard case .failed(let reason) = old.state else { return XCTFail("debía fallar") }
        XCTAssertTrue(reason.contains("venció"))
        let dead = await MediaProbe.check(Video(url: URL(string: "http://127.0.0.1:9/v.mp4")!, title: ""))
        guard case .failed = dead.state else { return XCTFail("un servidor caído no es un bloqueo") }
    }

    func testEncuentraLaTVEnLaRed() async {
        let found = await TVFinder.scan(prefix: "127.0.0", port: Int(fake.server.port), range: 1...40)
        XCTAssertEqual(found?.name, "[TV] Home")
    }

    func testEnvioDirecto() async throws {
        let video = await checked("/video.mp4")
        let sender = Sender(tv: tv, pollEvery: 0.05)
        let through = try await sender.send(video, throughPhone: false)
        XCTAssertFalse(through)
        XCTAssertEqual(fake.address, video.url.absoluteString)
        XCTAssertEqual(fake.orders, ["Stop", "SetAVTransportURI", "Play", "GetTransportInfo"])
    }

    func testSiLaTVNoPuedePasaPorElIPhone() async throws {
        let original = source.url("/video.mp4").absoluteString
        fake.refuses = { $0 == original }
        let sender = Sender(tv: tv, pollEvery: 0.05)
        let through = try await sender.send(await checked("/video.mp4"), throughPhone: false)
        XCTAssertTrue(through)
        let relayed = try XCTUnwrap(URL(string: fake.address))
        XCTAssertNotEqual(relayed.absoluteString, original)

        let (whole, body) = try await get(relayed)
        XCTAssertEqual(whole.statusCode, 200)
        XCTAssertEqual(whole.value(forHTTPHeaderField: "Content-Type"), "video/mp4")
        XCTAssertEqual(body, EnvioTests.movie)
        let (part, some) = try await get(relayed, range: "bytes=1000000-1000099")
        XCTAssertEqual(part.statusCode, 206)
        XCTAssertEqual(part.value(forHTTPHeaderField: "Content-Range"), "bytes 1000000-1000099/3000000")
        XCTAssertEqual(some, EnvioTests.movie.subdata(in: 1_000_000..<1_000_100))
        let (head, _) = try await get(relayed, method: "HEAD")
        XCTAssertEqual(head.value(forHTTPHeaderField: "Content-Length"), "3000000")
        let (other, _) = try await get(relayed.deletingLastPathComponent().appendingPathComponent("9.mp4"))
        XCTAssertEqual(other.statusCode, 404)

        sender.close()
        let closed = try? await get(relayed)
        XCTAssertNil(closed, "al cerrar, el iPhone deja de servir")
    }

    func testRetransmiteListasM3U8() async throws {
        let sender = Sender(tv: tv, pollEvery: 0.05)
        try await sender.send(await checked("/lista.m3u8"), throughPhone: true)
        let address = try XCTUnwrap(URL(string: fake.address))
        let (_, master) = try await get(address)
        let text = String(decoding: master, as: UTF8.self)
        XCTAssertFalse(text.contains("baja") || text.contains("640x360"))
        let level = try XCTUnwrap(text.lines.first { $0.hasPrefix("/") })
        let (_, inner) = try await get(try XCTUnwrap(URL(string: level, relativeTo: address)).absoluteURL)
        let segment = try XCTUnwrap(String(decoding: inner, as: UTF8.self).lines.first { $0.hasPrefix("/") })
        let (reply, data) = try await get(try XCTUnwrap(URL(string: segment, relativeTo: address)).absoluteURL)
        XCTAssertEqual(reply.value(forHTTPHeaderField: "Content-Type"), "video/mp2t")
        XCTAssertEqual(data.count, 3_000_000)
        sender.close()
    }

    func testFormatoQueLaTVNoAbre() async throws {
        fake.canDecode = false
        do {
            try await Sender(tv: tv, pollEvery: 0.02).send(await checked("/video.mp4"), throughPhone: true)
            XCTFail("debía fallar")
        } catch let error as TVError {
            XCTAssertTrue(error.message.contains("formato"))
        }
    }

    func testControles() async throws {
        let control = TVControl(tv: tv)
        let place = try await control.position()
        XCTAssertEqual(place.now, 90)
        XCTAssertEqual(place.total, 1388)
        let level = try await control.volume()
        XCTAssertEqual(level, 20)
        try await control.setVolume(140)
        XCTAssertEqual(fake.volume, 100)
        try await control.pause()
        try await control.seek(to: 120)
        XCTAssertEqual(fake.orders.suffix(2), ["Pause", "Seek"])
    }
}
