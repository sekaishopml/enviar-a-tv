import SwiftUI

/// Lo que se ve al dar play: el video principal, listo para enviar, y los controles de la TV.
struct VideosPanel: View {
    @ObservedObject var browser: Browser
    @ObservedObject var center: TVCenter
    @Environment(\.dismiss) private var dismiss
    @State private var ip = ""

    var body: some View {
        NavigationStack {
            List {
                if let playing = center.playing { NowPlaying(video: playing, center: center) }
                videos
                television
            }
            .navigationTitle("Enviar a la TV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Cerrar") { dismiss() } } }
        }
    }

    @ViewBuilder private var videos: some View {
        let all = browser.ranked
        Section {
            if let main = all.first {
                VideoRow(video: main, isMain: true, isBusy: center.isSending) { send(main) }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Todavía no hay videos").font(.headline)
                    Text("Abre una página y dale play a su video. Aparecerá aquí.").foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            if let notice = center.notice {
                HStack(spacing: 10) {
                    if center.isSending || center.isFinding { ProgressView() }
                    Text(notice.text).foregroundStyle(notice.isProblem ? Color.red : Color.secondary)
                }
                .font(.subheadline)
            }
        }
        if all.count > 1 {
            Section {
                DisclosureGroup("Otros videos de la página (\(all.count - 1))") {
                    ForEach(all.dropFirst()) { video in
                        VideoRow(video: video, isMain: false, isBusy: center.isSending) { send(video) }
                    }
                }
            }
        }
    }

    private var television: some View {
        Section("Televisor") {
            LabeledContent(center.tv?.name ?? "Sin conectar", value: center.tv?.ip ?? "")
            Button { Task { await center.find() } } label: {
                HStack {
                    Text("Buscar la TV")
                    Spacer()
                    if center.isFinding { Text(center.progress > 0 ? "\(Int(center.progress * 100))%" : "").foregroundStyle(.secondary) }
                }
            }
            .disabled(center.isFinding)
            HStack {
                TextField("O escribe su IP", text: $ip).keyboardType(.decimalPad)
                Button("Conectar") { Task { await center.connect(to: ip.replacingOccurrences(of: ",", with: ".")) } }
                    .buttonStyle(.borderless)
                    .disabled(ip.isEmpty)
            }
            Toggle("Enviar siempre a través del iPhone", isOn: $center.alwaysThroughPhone)
        }
    }

    private func send(_ video: Video) {
        Task {
            await center.send(video)
            if center.playing != nil { await browser.pauseMedia() }
        }
    }
}

private struct VideoRow: View {
    let video: Video
    let isMain: Bool
    let isBusy: Bool
    let send: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(video.title).font(isMain ? .headline : .subheadline).lineLimit(2)
            status.font(.subheadline)
            if canSend {
                if isMain {
                    Button(action: send) { Text("Enviar a la TV").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 36) }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(Color.onBrand)
                        .disabled(isBusy)
                        .padding(.top, 6)
                } else {
                    Button("Enviar", action: send).buttonStyle(.bordered).disabled(isBusy)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var canSend: Bool {
        switch video.state {
        case .ready, .checking: return true
        case .denied, .failed: return false
        }
    }

    @ViewBuilder private var status: some View {
        switch video.state {
        case .checking: Text("Revisando…").foregroundStyle(.secondary)
        case .ready: Text(video.facts).foregroundStyle(.secondary)
        case .denied: Text("Este servidor no deja enviar el video. Solo se puede ver en su página.").foregroundStyle(.red)
        case .failed(let reason): Text(reason).foregroundStyle(.red)
        }
    }
}

private struct NowPlaying: View {
    let video: Video
    @ObservedObject var center: TVCenter
    @State private var dragging: Double?

    var body: some View {
        Section {
            VStack(spacing: 14) {
                Text(video.title).font(.headline).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                if center.total > 0 { timeline }
                HStack(spacing: 28) {
                    control("gobackward.30", "Retroceder 30 segundos") { await center.skip(-30) }
                    control(center.isPaused ? "play.fill" : "pause.fill", center.isPaused ? "Seguir" : "Pausar", size: 34) { await center.togglePause() }
                    control("goforward.30", "Adelantar 30 segundos") { await center.skip(30) }
                    control("stop.fill", "Parar") { await center.stop() }
                }
                if let volume = center.volume {
                    HStack {
                        control("speaker.minus.fill", "Bajar volumen", size: 20) { await center.changeVolume(-2) }
                        Text("Volumen \(volume)").font(.subheadline.monospacedDigit()).frame(maxWidth: .infinity)
                        control("speaker.plus.fill", "Subir volumen", size: 20) { await center.changeVolume(2) }
                    }
                }
                if center.isThroughPhone {
                    Text("El video pasa por el iPhone. No cierres la app hasta terminar.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
        }
    }

    private var timeline: some View {
        VStack(spacing: 2) {
            Slider(value: Binding(get: { dragging ?? min(center.now, center.total) }, set: { dragging = $0 }), in: 0...center.total) { editing in
                guard !editing, let target = dragging else { return }
                Task {
                    await center.seek(to: target)
                    dragging = nil
                }
            }
            .accessibilityLabel("Posición")
            HStack {
                Text(Clock.text(dragging ?? center.now))
                Spacer()
                Text(Clock.text(center.total))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func control(_ icon: String, _ label: String, size: CGFloat = 26, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: { Image(systemName: icon).font(.system(size: size)).frame(minWidth: 48, minHeight: 48) }
            .buttonStyle(.borderless)
            .accessibilityLabel(label)
    }
}
