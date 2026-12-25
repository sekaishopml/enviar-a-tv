import Foundation

/// Envía un video a la TV: directo si ella puede abrirlo y, si no, a través del iPhone.
final class Sender {
    enum Step: Equatable { case sending, relaying, confirming }

    let control: TVControl
    private(set) var relay: Relay?
    private let pause: UInt64

    init(tv: TV, pollEvery seconds: Double = 1.5) {
        control = TVControl(tv: tv)
        pause = UInt64(seconds * 1_000_000_000)
    }

    /// Devuelve `true` si el video pasa por el iPhone.
    @discardableResult
    func send(_ video: Video, throughPhone: Bool, step: @escaping (Step) -> Void = { _ in }) async throws -> Bool {
        close()
        if !throughPhone {
            do {
                step(.sending)
                try await control.load(video.url, title: video.title, mime: video.mime)
                step(.confirming)
                try await confirm()
                return false
            } catch let error as TVError where error.notFound {
                // Sigue por el iPhone.
            }
        }
        step(.relaying)
        let relay = Relay(tvIP: control.tv.ip)
        self.relay = relay
        do {
            let url = try relay.start(video)
            try await control.load(url, title: video.title, mime: video.mime)
            step(.confirming)
            try await confirm()
            return true
        } catch {
            let reason = relay.lastFailure
            close()
            if let reason = reason { throw TVError(message: reason) }
            throw error
        }
    }

    func close() {
        relay?.stop()
        relay = nil
    }

    /// La TV puede aceptar la orden y fallar después al abrir el video.
    private func confirm() async throws {
        var idle = 0
        for _ in 0..<30 {
            try await Task.sleep(nanoseconds: pause)
            let state = try await control.state()
            if state == "PLAYING" { return }
            idle = state == "STOPPED" || state == "NO_MEDIA_PRESENT" ? idle + 1 : 0
            // Pide pasar por el iPhone: quizá la TV sí puede con el archivo, pero no con el enlace.
            if idle >= 3 { throw TVError(message: "La TV recibió el video, pero no pudo reproducir su formato", notFound: true) }
        }
        throw TVError(message: "La TV no terminó de cargar el video")
    }
}
