import SwiftUI

struct MainScreen: View {
    @StateObject private var browser = Browser()
    @StateObject private var center = TVCenter()
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(spacing: 0) {
            addressBar
            if browser.isLoading { ProgressView(value: browser.progress).progressViewStyle(.linear) } else { Divider() }
            page
            Divider()
            toolbar
        }
        .tint(.brand)
        .sheet(isPresented: $browser.showPanel) {
            VideosPanel(browser: browser, center: center)
                .tint(.brand)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .task { if center.tv == nil { await center.find() } }
    }

    private var addressBar: some View {
        HStack(spacing: 8) {
            TextField("Dirección o búsqueda", text: $browser.address)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($isTyping)
                .onSubmit { browser.go(browser.address) }
            if isTyping && !browser.address.isEmpty {
                Button { browser.address = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .accessibilityLabel("Borrar dirección")
            } else if browser.hasPage {
                Button { browser.isLoading ? browser.stopLoading() : browser.reload() } label: {
                    Image(systemName: browser.isLoading ? "xmark" : "arrow.clockwise")
                }
                .accessibilityLabel(browser.isLoading ? "Detener" : "Recargar")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var page: some View {
        ZStack(alignment: .bottom) {
            if browser.hasPage {
                WebPage(webView: browser.webView)
                if let problem = browser.problem { LoadProblem(text: problem) { browser.reload() } }
            } else {
                StartPage(recent: browser.recent) { browser.go($0) }
            }
            if let url = browser.blocked { BlockedNotice(url: url, open: { browser.open(url) }, dismiss: { browser.blocked = nil }) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var toolbar: some View {
        HStack {
            Button { browser.back() } label: { Image(systemName: "chevron.left").frame(width: 48, height: 44) }
                .disabled(!browser.canGoBack)
                .accessibilityLabel("Atrás")
            Button { browser.forward() } label: { Image(systemName: "chevron.right").frame(width: 48, height: 44) }
                .disabled(!browser.canGoForward)
                .accessibilityLabel("Adelante")
            Spacer()
            Button { browser.showPanel = true } label: {
                Label(buttonText, systemImage: center.playing == nil ? "tv" : "play.tv.fill")
                    .fontWeight(.semibold)
                    .padding(.horizontal, 6)
                    .frame(minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Color.onBrand)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var buttonText: String {
        if center.playing != nil { return "En la TV" }
        let count = browser.ranked.count
        return count == 0 ? "TV" : count == 1 ? "1 video" : "\(count) videos"
    }
}

private struct StartPage: View {
    let recent: [String]
    let open: (String) -> Void

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Del iPhone a tu TV").font(.title2.bold())
                    Text("Abre una página, dale play al video y envíalo. Las ventanas de anuncios se quedan fuera.").foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
            if !recent.isEmpty {
                Section("Sitios recientes") {
                    ForEach(recent, id: \.self) { site in Button(site) { open(site) } }
                }
            }
        }
    }
}

private struct LoadProblem: View {
    let text: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text("No se pudo abrir la página").font(.headline)
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Volver a intentar", action: retry).buttonStyle(.bordered)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}

private struct BlockedNotice: View {
    let url: URL
    let open: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text("Ventana bloqueada: \(url.host ?? "anuncio")").font(.subheadline).lineLimit(1)
            Spacer(minLength: 0)
            Button("Abrir", action: open).font(.subheadline)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(12)
        .task(id: url) {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { dismiss() }
        }
    }
}

extension Color {
    static let brand = Color("Marca")
    static let onBrand = Color("SobreMarca")
}
