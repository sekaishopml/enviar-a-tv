import WebKit

/// Reglas que Safari aplica antes de descargar: los anuncios conocidos no llegan a cargarse.
enum AdBlocker {
    private static let hosts = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "adservice.google.com", "imasdk.googleapis.com",
        "exoclick.com", "exosrv.com", "exdynsrv.com", "popads.net", "popcash.net", "propellerads.com", "propu.sh", "onclickads.net",
        "adsterra.com", "adsterratech.com", "highperformanceformat.com", "effectivegatecpm.com", "profitablecpmrate.com",
        "juicyads.com", "trafficjunky.net", "adcash.com", "hilltopads.net", "clickadu.com", "monetag.com", "admaven.com",
        "ad-maven.com", "bidvertiser.com", "revcontent.com", "mgid.com", "taboola.com", "outbrain.com", "adnxs.com",
        "a-ads.com", "yllix.com", "popmyads.com", "realsrv.com", "tsyndicate.com", "trafficstars.com", "histats.com"
    ]

    static func rules() async -> WKContentRuleList? {
        let list: [[String: Any]] = hosts.map { host in
            let pattern = "^https?://([^/]+\\.)?" + host.replacingOccurrences(of: ".", with: "\\.") + "[/:]"
            return ["trigger": ["url-filter": pattern], "action": ["type": "block"]]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: list), let json = String(data: data, encoding: .utf8) else { return nil }
        return await withCheckedContinuation { done in
            guard let store = WKContentRuleListStore.default() else { return done.resume(returning: nil) }
            store.compileContentRuleList(forIdentifier: "anuncios-1", encodedContentRuleList: json) { rules, _ in done.resume(returning: rules) }
        }
    }
}
