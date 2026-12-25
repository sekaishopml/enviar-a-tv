import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Pregunta al servidor por un video antes de enviarlo: si lo entrega, de qué tipo es y cuánto pesa.
enum MediaProbe {
    static func check(_ video: Video) async -> Video {
        var v = video
        let reply = await HeaderFetcher.fetch(video.url)
        guard let response = reply.response else {
            // Algunos servidores niegan el video desviando a una dirección que no contesta.
            v.state = reply.redirected ? .denied : .failed("No se pudo conectar con el servidor del video")
            return v
        }
        let status = response.statusCode
        let kind = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        switch status {
        case 200, 206: break
        case 401, 403: v.state = .denied; return v
        case 404, 410: v.state = .failed("El enlace ya venció. Recarga la página y dale play otra vez"); return v
        default: v.state = .failed("El servidor respondió con un error (\(status))"); return v
        }
        if kind.hasPrefix("text/html") { v.state = .denied; return v }
        v.mime = MIME.resolve(header: kind, url: response.url ?? video.url)
        if v.isHLS { return await readPlaylist(v) }
        v.bytes = size(response)
        v.state = .ready
        return v
    }

    static func size(_ response: HTTPURLResponse) -> Int64 {
        if let range = response.value(forHTTPHeaderField: "Content-Range"), let total = range.split(separator: "/").last, let n = Int64(total) { return n }
        return response.statusCode == 200 ? Int64(response.value(forHTTPHeaderField: "Content-Length") ?? "") ?? 0 : 0
    }

    private static func readPlaylist(_ video: Video) async -> Video {
        var v = video
        guard let master = await text(v.url) else {
            v.state = .failed("No se pudo leer la lista del video")
            return v
        }
        var list = HLS.read(master, base: v.url)
        var hasDRM = list.hasDRM
        if let best = list.levels.first {
            v.width = best.width
            v.height = best.height
            v.levels = list.levels.map { $0.url }
            if let inner = await text(best.url) {
                list = HLS.read(inner, base: best.url)
                hasDRM = hasDRM || list.hasDRM
            }
        }
        v.isLive = list.isLive
        v.seconds = list.isLive ? 0 : list.seconds
        v.state = hasDRM ? .failed("Está protegido con DRM y no se puede enviar") : .ready
        return v
    }

    private static func text(_ url: URL) async -> String? {
        await withCheckedContinuation { done in
            URLSession.shared.dataTask(with: URLRequest(url: url, timeoutInterval: 10)) { data, response, _ in
                let ok = (response as? HTTPURLResponse).map { (200...299).contains($0.statusCode) } ?? false
                done.resume(returning: ok ? data.flatMap { String(data: $0, encoding: .utf8) } : nil)
            }.resume()
        }
    }
}

/// Lee solo las cabeceras: corta la descarga en cuanto llegan.
final class HeaderFetcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Reply {
        let response: HTTPURLResponse?
        let redirected: Bool
    }

    private var done: CheckedContinuation<Reply, Never>?
    private var redirected = false

    static func fetch(_ url: URL) async -> Reply {
        let fetcher = HeaderFetcher()
        let session = URLSession(configuration: .ephemeral, delegate: fetcher, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        return await withCheckedContinuation { continuation in
            fetcher.done = continuation
            session.dataTask(with: request).resume()
        }
    }

    private func finish(_ response: HTTPURLResponse?) {
        done?.resume(returning: Reply(response: response, redirected: redirected))
        done = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        redirected = true
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        completionHandler(.cancel)
        finish(response as? HTTPURLResponse)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) { finish(nil) }
}
