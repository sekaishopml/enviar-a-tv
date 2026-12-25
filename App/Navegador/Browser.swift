import SwiftUI
import WebKit

/// El navegador: abre páginas, detiene ventanas de anuncios y junta los videos que aparecen.
@MainActor
final class Browser: NSObject, ObservableObject {
    @Published var address = ""
    @Published private(set) var hasPage = false
    @Published private(set) var isLoading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var progress = 0.0
    @Published private(set) var videos: [Video] = []
    /// Sitio al que un anuncio quiso llevarte, por si era algo que sí querías abrir.
    @Published var blocked: URL?
    @Published private(set) var blockedCount = 0
    @Published var showPanel = false
    @Published private(set) var problem: String?
    @Published private(set) var recent = UserDefaults.standard.stringArray(forKey: "recientes") ?? []

    let webView: WKWebView
    private var watchers: [NSKeyValueObservation] = []
    private var hasPlayer = false
    private var pressedPlay = false
    /// Página pedida desde la app: esa sí puede ser de otro sitio.
    private var requested: URL?

    var ranked: [Video] { Video.ranked(videos) }

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        let content = webView.configuration.userContentController
        content.add(MessageRelay(self), contentWorld: .defaultClient, name: "video")
        if let file = Bundle.main.url(forResource: "detector", withExtension: "js"), let code = try? String(contentsOf: file, encoding: .utf8) {
            content.addUserScript(WKUserScript(source: code, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient))
        }
        watch()
        Task { if let rules = await AdBlocker.rules() { content.add(rules) } }
    }

    private func watch() {
        func on<T>(_ path: KeyPath<WKWebView, T>, _ change: @escaping @MainActor (Browser, WKWebView) -> Void) {
            watchers.append(webView.observe(path, options: [.initial]) { [weak self] web, _ in
                Task { @MainActor in if let self = self { change(self, web) } }
            })
        }
        on(\.isLoading) { $0.isLoading = $1.isLoading }
        on(\.canGoBack) { $0.canGoBack = $1.canGoBack }
        on(\.canGoForward) { $0.canGoForward = $1.canGoForward }
        on(\.estimatedProgress) { $0.progress = $1.estimatedProgress }
        on(\.url) { browser, web in
            guard let url = web.url else { return }
            browser.address = url.absoluteString
        }
    }

    // MARK: Acciones

    func go(_ text: String) {
        guard let url = Site.address(from: text) else { return }
        open(url)
    }

    func open(_ url: URL) {
        requested = url
        blocked = nil
        hasPage = true
        webView.load(URLRequest(url: url))
    }

    func back() { webView.goBack() }
    func forward() { webView.goForward() }
    func reload() {
        if problem == nil { webView.reload() } else { go(address) }
    }
    func stopLoading() { webView.stopLoading() }

    /// Calla la página cuando el video ya está en la TV.
    func pauseMedia() async { await webView.pauseAllMediaPlayback() }

    private func startPage() {
        videos = []
        hasPlayer = false
        pressedPlay = false
        problem = nil
        blockedCount = 0
    }

    private func remember(_ url: URL?) {
        guard let host = url?.host else { return }
        recent = ([host] + recent.filter { $0 != host }).prefix(8).map { $0 }
        UserDefaults.standard.set(recent, forKey: "recientes")
    }

    private func block(_ url: URL?) {
        blockedCount += 1
        blocked = url
    }

    // MARK: Videos

    fileprivate func receive(_ body: [String: Any]) {
        switch body["kind"] as? String {
        case "player": hasPlayer = true
        case "play":
            pressedPlay = true
            openPanelIfReady()
        case "video":
            guard let text = body["url"] as? String, let url = Site.video(text, certain: body["certain"] as? Bool ?? false),
                  !videos.contains(where: { $0.url == url }), videos.count < 60 else { return }
            let video = Video(url: url, title: webView.title.flatMap { $0.isEmpty ? nil : $0 } ?? url.host ?? "Video")
            videos.append(video)
            Task { [weak self] in
                let checked = await MediaProbe.check(video)
                self?.merge(checked)
            }
        case "size":
            guard let text = body["url"] as? String, let i = videos.firstIndex(where: { $0.url.absoluteString == text }) else { return }
            videos[i].width = body["width"] as? Int ?? 0
            videos[i].height = body["height"] as? Int ?? 0
            if let seconds = body["seconds"] as? Double, seconds > 0 { videos[i].seconds = seconds }
        default: break
        }
    }

    private func merge(_ checked: Video) {
        guard let i = videos.firstIndex(where: { $0.url == checked.url }) else { return }
        var video = checked
        // Las medidas que dio el reproductor son más fiables que las que faltan en el servidor.
        if video.width == 0 { video.width = videos[i].width; video.height = videos[i].height }
        if video.seconds == 0 { video.seconds = videos[i].seconds }
        videos[i] = video
        openPanelIfReady()
    }

    private func openPanelIfReady() {
        guard pressedPlay, videos.contains(where: { $0.state != .checking }) else { return }
        pressedPlay = false
        showPanel = true
    }
}

// MARK: - Anuncios que abren ventanas o cambian de página

extension Browser: WKNavigationDelegate, WKUIDelegate {
    /// Toda ventana nueva pasa por aquí. Nunca se abre: si es del mismo sitio se carga en la misma página.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if Site.isSame(action.request.url, webView.url) { webView.load(action.request) } else { block(action.request.url) }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, action.targetFrame?.isMainFrame ?? false else { return .allow }
        guard ["http", "https", "about", "blob", "data"].contains(url.scheme?.lowercased() ?? "") else {
            block(nil)
            return .cancel
        }
        guard webView.url != nil, !Site.isSame(url, webView.url) else { return .allow }
        // Un reproductor incrustado no puede llevarse la página entera a otro sitio.
        if !action.sourceFrame.isMainFrame {
            block(url)
            return .cancel
        }
        // Lo que la persona pidió en la barra, con todos sus desvíos.
        if requested != nil { return .allow }
        // Con un video en la página, casi todo salto a otro sitio es publicidad. Si no lo era, el aviso permite abrirlo.
        if hasPlayer && (action.navigationType == .other || action.navigationType == .linkActivated) {
            block(url)
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { problem = nil }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        startPage()
        requested = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { remember(webView.url) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        requested = nil
        let code = (error as NSError).code
        // 102: la navegación que acabamos de bloquear. -999: la persona cambió de página.
        guard code != 102, code != NSURLErrorCancelled else { return }
        problem = error.localizedDescription
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }
}

/// WebKit retiene a quien recibe los mensajes. Este intermediario evita que el navegador se retenga a sí mismo.
private final class MessageRelay: NSObject, WKScriptMessageHandler {
    private weak var browser: Browser?
    init(_ browser: Browser) { self.browser = browser }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        browser?.receive(body)
    }
}

struct WebPage: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
