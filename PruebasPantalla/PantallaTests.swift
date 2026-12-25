import XCTest

/// Usa la app como una persona, con `servidor.py` haciendo de página, de anuncios y de TV.
final class PantallaTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["TV_IP"] = "127.0.0.1"
        app.launch()
    }

    override func tearDown() { photo("final-\(name.filter { $0.isLetter })") }

    /// Guarda la pantalla en la carpeta que indica quien lanza la prueba.
    private func photo(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["FOTOS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    private func visit(_ address: String) {
        let field = app.textFields["Dirección o búsqueda"]
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        field.tap()
        field.typeText(address + "\n")
        let play = app.webViews.buttons["Reproducir"]
        XCTAssertTrue(play.waitForExistence(timeout: 60), "no cargó la página")
        photo("pagina")
        play.tap()
    }

    private func status() throws -> [String: Any] {
        let data = try Data(contentsOf: URL(string: "http://127.0.0.1:8080/estado")!)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testDarPlayYEnviarALaTV() throws {
        photo("inicio")
        visit("http://localhost:8080/")
        let send = app.buttons["Enviar a la TV"]
        XCTAssertTrue(send.waitForExistence(timeout: 40), "el panel no apareció solo")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'mp4 ·'")).firstMatch.waitForExistence(timeout: 20), "sin datos del video")
        photo("panel")
        send.tap()
        let pause = app.buttons["Pausar"]
        XCTAssertTrue(pause.waitForExistence(timeout: 60), "no empezó en la TV")
        sleep(3)
        photo("en-la-tv")
        pause.tap()
        XCTAssertTrue(app.buttons["Seguir"].waitForExistence(timeout: 20))
        app.buttons["Subir volumen"].tap()
        app.buttons["Adelantar 30 segundos"].tap()
        sleep(3)

        let log = try status()
        XCTAssertEqual((log["anuncios"] as? [String]) ?? ["?"], [], "se abrió un anuncio")
        XCTAssertEqual(log["intacto"] as? Bool, true, "el video no llegó completo a través del iPhone")
        let orders = log["ordenes"] as? [String] ?? []
        for order in ["Play", "Pause", "SetVolume", "Seek"] { XCTAssertTrue(orders.contains(order), order) }

        app.buttons["Cerrar"].tap()
        XCTAssertTrue(app.buttons["En la TV"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields["Dirección o búsqueda"].value as? String, "http://localhost:8080/", "la página cambió")
        photo("pagina-despues")
    }

    func testAvisaSiElServidorLoNiega() {
        visit("http://localhost:8080/negado")
        XCTAssertTrue(app.staticTexts["Este servidor no deja enviar el video. Solo se puede ver en su página."].waitForExistence(timeout: 40))
        XCTAssertFalse(app.buttons["Enviar a la TV"].exists)
    }
}
