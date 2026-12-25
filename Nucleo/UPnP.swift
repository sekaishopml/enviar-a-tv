import Foundation

/// Una TV que acepta video por DLNA.
struct TV: Codable, Equatable {
    let ip: String
    let name: String
    let control: URL
    let volume: URL?
}

/// Textos XML que entiende la TV. Solo arma y lee; quien habla por la red es `TVControl`.
enum UPnP {
    static let transport = "urn:schemas-upnp-org:service:AVTransport:1"
    static let rendering = "urn:schemas-upnp-org:service:RenderingControl:1"

    static func readDescription(_ xml: String, ip: String, port: Int) -> TV? {
        func control(_ kind: String) -> URL? {
            for block in blocks("service", in: xml) where value("serviceType", in: block)?.contains(kind) == true {
                guard let path = value("controlURL", in: block) else { continue }
                // Se usa solo la ruta: las órdenes siempre van a la IP que se consultó.
                let route = URLComponents(string: path)?.path ?? path
                return URL(string: "http://\(ip):\(port)" + (route.hasPrefix("/") ? route : "/" + route))
            }
            return nil
        }
        guard let transport = control("AVTransport") else { return nil }
        return TV(ip: ip, name: value("friendlyName", in: xml) ?? ip, control: transport, volume: control("RenderingControl"))
    }

    static func envelope(service: String, action: String, arguments: [(String, String)]) -> String {
        let body = ([("InstanceID", "0")] + arguments).map { "<\($0.0)>\(escape($0.1))</\($0.0)>" }.joined()
        return "<?xml version=\"1.0\" encoding=\"utf-8\"?>"
            + "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\">"
            + "<s:Body><u:\(action) xmlns:u=\"\(service)\">\(body)</u:\(action)></s:Body></s:Envelope>"
    }

    static func metadata(title: String, url: URL, mime: String) -> String {
        "<DIDL-Lite xmlns=\"urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:upnp=\"urn:schemas-upnp-org:metadata-1-0/upnp/\">"
            + "<item id=\"0\" parentID=\"-1\" restricted=\"1\"><dc:title>\(escape(title))</dc:title>"
            + "<upnp:class>object.item.videoItem.movie</upnp:class>"
            + "<res protocolInfo=\"http-get:*:\(mime):*\">\(escape(url.absoluteString))</res></item></DIDL-Lite>"
    }

    /// Contenido de la primera etiqueta con ese nombre, con o sin prefijo.
    static func value(_ tag: String, in xml: String) -> String? {
        blocks(tag, in: xml).first.map { unescape($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func blocks(_ tag: String, in xml: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "<(?:\\w+:)?\(tag)(?:\\s[^>]*)?>(.*?)</(?:\\w+:)?\(tag)>", options: [.dotMatchesLineSeparators]) else { return [] }
        return regex.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)).compactMap {
            Range($0.range(at: 1), in: xml).map { String(xml[$0]) }
        }
    }
}
