import SwiftUI
import UIKit

/// Une la pantalla con la TV: la encuentra, envía videos y sigue la reproducción.
@MainActor
final class TVCenter: ObservableObject {
    enum Notice: Equatable {
        case info(String)
        case problem(String)
        var text: String { switch self { case .info(let t), .problem(let t): return t } }
        var isProblem: Bool { if case .problem = self { return true }; return false }
    }

    @Published private(set) var tv: TV?
    @Published private(set) var isFinding = false
    @Published private(set) var progress = 0.0
    @Published private(set) var isSending = false
    @Published private(set) var notice: Notice?
    @Published private(set) var playing: Video?
    @Published private(set) var isPaused = false
    @Published private(set) var isThroughPhone = false
    @Published private(set) var now = 0.0
    @Published private(set) var total = 0.0
    @Published private(set) var volume: Int?
    /// Las Samsung antiguas no abren enlaces https. Al descubrirlo, los siguientes videos van directo por el iPhone.
    @Published var alwaysThroughPhone = UserDefaults.standard.bool(forKey: Keys.phone) {
        didSet { UserDefaults.standard.set(alwaysThroughPhone, forKey: Keys.phone) }
    }

    private enum Keys {
        static let tv = "tv"
        static let phone = "pasarPorElIPhone"
    }

    /// IP con la que se probó por primera vez. Si la TV cambia de dirección, se busca en la red.
    private static let firstGuess = "192.168.137.3"

    /// TV de mentira de las pruebas automáticas.
    private static var testAddress: String? {
        #if DEBUG
        return ProcessInfo.processInfo.environment["TV_IP"]
        #else
        return nil
        #endif
    }

    private var sender: Sender?
    private var monitor: Task<Void, Never>?
    private let keepAlive = KeepAlive()

    init() {
        if let data = UserDefaults.standard.data(forKey: Keys.tv) { tv = try? JSONDecoder().decode(TV.self, from: data) }
    }

    // MARK: Encontrar la TV

    func find() async {
        guard !isFinding else { return }
        isFinding = true
        progress = 0
        notice = .info("Buscando la TV…")
        defer { isFinding = false }
        let known = tv?.ip
        for ip in [Self.testAddress, known, Self.firstGuess].compactMap({ $0 }) {
            if let found = await TVFinder.describe(ip) { return use(found) }
        }
        let mine = Relay.myAddress(facing: known ?? "192.168.1.1") ?? Relay.myAddress(facing: "8.8.8.8")
        guard let mine = mine, LocalNetwork.isPrivate(mine) else {
            notice = .problem("Conecta el iPhone al mismo wifi que la TV")
            return
        }
        let found = await TVFinder.scan(prefix: LocalNetwork.prefix(mine)) { value in
            Task { @MainActor [weak self] in self?.progress = value }
        }
        if let found = found { return use(found) }
        notice = .problem("No encontré la TV. Enciéndela y revisa Ajustes > Privacidad y seguridad > Red local")
    }

    func connect(to ip: String) async {
        let ip = ip.trimmingCharacters(in: .whitespaces)
        guard LocalNetwork.isPrivate(ip) else {
            notice = .problem("Escribe la IP de la TV, por ejemplo 192.168.1.50")
            return
        }
        notice = .info("Conectando…")
        if let found = await TVFinder.describe(ip) { use(found) } else { notice = .problem("No hay una TV compatible en \(ip)") }
    }

    private func use(_ found: TV) {
        tv = found
        UserDefaults.standard.set(try? JSONEncoder().encode(found), forKey: Keys.tv)
        notice = .info("Conectado a \(found.name)")
    }

    // MARK: Enviar

    func send(_ video: Video) async {
        guard !isSending else { return }
        isSending = true
        defer { isSending = false }
        if tv == nil { await find() }
        guard let tv = tv else { return }
        endPlayback()
        let sender = Sender(tv: tv)
        self.sender = sender
        // Mientras el video pasa por el iPhone, la app tiene que seguir despierta.
        keepAlive.start()
        do {
            let throughPhone = try await sender.send(video, throughPhone: alwaysThroughPhone) { step in
                Task { @MainActor [weak self] in self?.show(step) }
            }
            isThroughPhone = throughPhone
            if throughPhone { alwaysThroughPhone = true } else { keepAlive.stop() }
            UIApplication.shared.isIdleTimerDisabled = throughPhone
            playing = video
            isPaused = false
            total = video.seconds
            notice = .info("Reproduciendo en \(tv.name)")
            volume = try? await sender.control.volume()
            follow(sender)
        } catch {
            endPlayback()
            notice = .problem(error.localizedDescription)
        }
    }

    private func show(_ step: Sender.Step) {
        guard isSending else { return }
        switch step {
        case .sending: notice = .info("Enviando a la TV…")
        case .relaying: notice = .info("Enviando a través del iPhone…")
        case .confirming: notice = .info("Esperando a que la TV empiece…")
        }
    }

    private func endPlayback() {
        monitor?.cancel()
        monitor = nil
        sender?.close()
        sender = nil
        keepAlive.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        playing = nil
        isThroughPhone = false
        now = 0
        total = 0
    }

    private func follow(_ sender: Sender) {
        monitor = Task { [weak self] in
            var stopped = 0
            var silent = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self = self, !Task.isCancelled else { return }
                do {
                    let state = try await sender.control.state()
                    silent = 0
                    self.isPaused = state == "PAUSED_PLAYBACK"
                    stopped = state == "STOPPED" || state == "NO_MEDIA_PRESENT" ? stopped + 1 : 0
                    if let place = try? await sender.control.position(), !Task.isCancelled {
                        self.now = place.now
                        if place.total > 0 { self.total = place.total }
                    }
                } catch {
                    silent += 1
                }
                guard !Task.isCancelled else { return }
                if stopped >= 3 {
                    self.endPlayback()
                    self.notice = .info("La TV terminó")
                    return
                }
                if silent >= 10 {
                    self.endPlayback()
                    self.notice = .problem("Se perdió la conexión con la TV")
                    return
                }
            }
        }
    }

    // MARK: Controles

    func togglePause() async {
        let resume = isPaused
        await order { control in
            if resume { try await control.play() } else { try await control.pause() }
        }
        isPaused = !resume
    }

    func skip(_ seconds: Double) async { await seek(to: now + seconds) }

    func seek(to seconds: Double) async {
        let target = min(max(0, seconds), total > 0 ? total - 1 : seconds)
        now = max(0, target)
        await order { try await $0.seek(to: max(0, target)) }
    }

    func changeVolume(_ delta: Int) async {
        guard let level = volume else { return }
        let next = min(100, max(0, level + delta))
        volume = next
        await order { try await $0.setVolume(next) }
    }

    func stop() async {
        await order { try await $0.stop() }
        endPlayback()
        notice = nil
    }

    private func order(_ action: (TVControl) async throws -> Void) async {
        guard let control = sender?.control else { return }
        do { try await action(control) } catch { notice = .problem(error.localizedDescription) }
    }
}
