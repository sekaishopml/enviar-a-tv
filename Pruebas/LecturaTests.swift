import XCTest
@testable import Nucleo

final class LecturaTests: XCTestCase {
    private let base = URL(string: "https://cdn.test/v/master.m3u8?token=a")!

    func testListaConVariasCalidades() {
        let text = "#EXTM3U\r\n#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360\r\nbaja.m3u8\r\n#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=1,BANDWIDTH=5000000,RESOLUTION=1920x1080\r\nalta.m3u8\r\n"
        let list = HLS.read(text, base: base)
        XCTAssertEqual(list.levels.map { $0.url.absoluteString }, ["https://cdn.test/v/alta.m3u8", "https://cdn.test/v/baja.m3u8"])
        XCTAssertEqual(list.levels.first?.height, 1080)
        XCTAssertEqual(list.levels.first?.bandwidth, 5_000_000)
        XCTAssertFalse(list.isLive)
    }

    func testDuracionVivoYDRM() {
        let vod = HLS.read("#EXTM3U\n#EXTINF:10.5,Título 3\na.ts\n#EXTINF:9.5,\nb.ts\n#EXT-X-ENDLIST", base: base)
        XCTAssertEqual(vod.seconds, 20, accuracy: 0.01)
        XCTAssertFalse(vod.isLive)
        XCTAssertTrue(HLS.read("#EXTINF:4,\na.ts", base: base).isLive)
        XCTAssertTrue(HLS.read("#EXT-X-KEY:METHOD=SAMPLE-AES,KEYFORMAT=\"com.apple.streamingkeydelivery\"", base: base).hasDRM)
    }

    func testReescribeSoloLaMejorCalidadConSuAudio() {
        let text = "#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"a\",URI=\"es.m3u8\"\n#EXT-X-STREAM-INF:BANDWIDTH=8,RESOLUTION=640x360\nb.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=50,RESOLUTION=1920x1080,AUDIO=\"a\"\na.m3u8\n"
        var asked: [String] = []
        let out = HLS.rewrite(text, base: base) { asked.append($0.absoluteString); return "/x\(asked.count)" }
        XCTAssertEqual(asked, ["https://cdn.test/v/es.m3u8", "https://cdn.test/v/a.m3u8"])
        XCTAssertTrue(out.contains("URI=\"/x1\""))
        XCTAssertFalse(out.contains("640x360"))
    }

    func testOrdenDeVideos() {
        func video(_ path: String, _ change: (inout Video) -> Void) -> Video {
            var v = Video(url: URL(string: "https://cdn.test/" + path)!, title: "")
            v.state = .ready
            change(&v)
            return v
        }
        let ad = video("anuncio.mp4") { $0.seconds = 30; $0.width = 1920; $0.height = 1080 }
        let main = video("episodio.mp4") { $0.seconds = 1388; $0.width = 960; $0.height = 720; $0.bytes = 226_200_000 }
        let broken = video("caido.mp4") { $0.seconds = 5000; $0.state = .failed("x") }
        let master = video("m.m3u8") { $0.seconds = 1388; $0.width = 1920; $0.height = 1080; $0.levels = [URL(string: "https://cdn.test/alta.m3u8")!] }
        let inner = video("alta.m3u8") { $0.seconds = 1388 }
        XCTAssertEqual(Video.ranked([ad, broken, main, inner, master]).map { $0.url.lastPathComponent }, ["m.m3u8", "episodio.mp4", "anuncio.mp4", "caido.mp4"])
        XCTAssertEqual(main.facts, "mp4 · 960×720 · 226 MB · 23:08")
    }

    func testDescripcionDeLaTV() {
        let tv = UPnP.readDescription(FakeTV.description, ip: "192.168.137.3", port: 9197)
        XCTAssertEqual(tv?.name, "[TV] Home")
        XCTAssertEqual(tv?.control.absoluteString, "http://192.168.137.3:9197/upnp/control/AVTransport1")
        XCTAssertEqual(tv?.volume?.path, "/upnp/control/RenderingControl1")
        XCTAssertNil(UPnP.readDescription("<root><device/></root>", ip: "1.1.1.1", port: 1))
        // Una descripción no puede desviar las órdenes a otro equipo.
        let evil = FakeTV.description.replacingOccurrences(of: "/upnp/control/AVTransport1", with: "http://otro.test/x")
        XCTAssertEqual(UPnP.readDescription(evil, ip: "192.168.1.2", port: 9197)?.control.host, "192.168.1.2")
    }

    func testTextosXML() {
        let url = URL(string: "https://cdn.test/v.mp4?a=1&b=2")!
        let meta = UPnP.metadata(title: "Peli & \"Cine\" <3", url: url, mime: "video/mp4")
        let xml = UPnP.envelope(service: UPnP.transport, action: "SetAVTransportURI", arguments: [("CurrentURI", url.absoluteString), ("CurrentURIMetaData", meta)])
        XCTAssertEqual(UPnP.value("CurrentURI", in: xml), url.absoluteString)
        XCTAssertEqual(UPnP.value("CurrentURIMetaData", in: xml), meta)
        XCTAssertEqual(UPnP.value("title", in: meta), "Peli & \"Cine\" <3")
    }

    func testReglasDelNavegador() {
        XCTAssertEqual(Site.name("www.ejemplo.com.ec"), "ejemplo.com.ec")
        XCTAssertEqual(Site.name("video.ejemplo.com"), "ejemplo.com")
        XCTAssertFalse(Site.isSame(URL(string: "https://a.com.ec"), URL(string: "https://b.com.ec")))
        XCTAssertNotNil(Site.video("https://cdn.test/a/video.MP4?x=1", certain: false))
        XCTAssertNil(Site.video("https://cdn.test/a/seg1.ts", certain: false))
        XCTAssertNotNil(Site.video("https://cdn.test/sin-extension~x?token=1", certain: true))
        XCTAssertNil(Site.video("https://ads.test/vast/a.mp4", certain: true))
        XCTAssertNil(Site.video("blob:https://a.test/1", certain: true))
        XCTAssertEqual(Site.address(from: "archive.org")?.absoluteString, "https://archive.org")
        XCTAssertEqual(Site.address(from: "https://a.test/x?y=1")?.absoluteString, "https://a.test/x?y=1")
        XCTAssertEqual(Site.address(from: "películas gratis")?.host, "duckduckgo.com")
        XCTAssertNil(Site.address(from: "  "))
    }

    func testRedYHoras() {
        XCTAssertTrue(LocalNetwork.isPrivate("192.168.137.3"))
        XCTAssertTrue(LocalNetwork.isPrivate("172.16.0.1"))
        for bad in ["8.8.8.8", "192.168.1", "192.168.1.300", "", "a.b.c.d", "192.168.1.1.1"] { XCTAssertFalse(LocalNetwork.isPrivate(bad), bad) }
        XCTAssertEqual(LocalNetwork.clean("::ffff:192.168.1.5%en0"), "192.168.1.5")
        XCTAssertEqual(LocalNetwork.prefix("192.168.137.3"), "192.168.137")
        XCTAssertEqual(Clock.upnp(3615), "01:00:15")
        XCTAssertEqual(Clock.parse("0:59:45"), 3585)
        XCTAssertNil(Clock.parse("NOT_IMPLEMENTED"))
        XCTAssertEqual(Silence.wav().count, 44 + 16000)
    }

    func testTipos() {
        XCTAssertEqual(MIME.resolve(header: "application/octet-stream", url: URL(string: "https://a.test/v")!), "video/mp4")
        XCTAssertEqual(MIME.resolve(header: "application/x-mpegURL; charset=utf-8", url: URL(string: "https://a.test/v")!), MIME.hls)
        XCTAssertEqual(MIME.resolve(header: "Video/WebM", url: URL(string: "https://a.test/v")!), "video/webm")
    }
}
