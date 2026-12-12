import Foundation

/// Address-bar input → URL (same rules as the PC, `omnibox.rs`).
enum Omnibox {
    static let engines: [(key: String, name: String, base: String)] = [
        ("google", "Google", "https://www.google.com/search?q="),
        ("duckduckgo", "DuckDuckGo", "https://duckduckgo.com/?q="),
        ("startpage", "Startpage", "https://www.startpage.com/sp/search?query="),
        ("brave", "Brave Search", "https://search.brave.com/search?q="),
    ]

    static func searchURL(_ query: String, engine: String) -> URL {
        let base = engines.first { $0.key == engine }?.base ?? engines[0].base
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._*")
        let q = query.addingPercentEncoding(withAllowedCharacters: allowed)?.replacingOccurrences(of: "%20", with: "+") ?? ""
        return URL(string: base + q)!
    }

    enum Resolved: Equatable {
        case url(URL)
        case search(URL)
        case newTab
    }

    static func resolve(_ input: String, engine: String) -> Resolved {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return .newTab }
        if text.hasPrefix("?") { return .search(searchURL(String(text.dropFirst()).trimmingCharacters(in: .whitespaces), engine: engine)) }
        if text.contains(where: \.isWhitespace) { return .search(searchURL(text, engine: engine)) }
        let lower = text.lowercased()
        if lower == "simple://newtab" { return .newTab }

        if let colon = lower.firstIndex(of: ":") {
            let scheme = String(lower[..<colon])
            if ["http", "https", "about", "data"].contains(scheme), let u = URL(string: text) {
                if !(scheme == "http" || scheme == "https") || u.host != nil { return .url(u) }
            }
        }

        let hostPort = String(text.split(whereSeparator: { "/?#".contains($0) }).first ?? "")
        if hostPort.contains("@") { return .search(searchURL(text, engine: engine)) }
        let host = stripPort(hostPort)
        let scheme: String?
        if host.lowercased() == "localhost" || isIPv4(host) {
            scheme = "http"
        } else if isDomain(host) {
            scheme = "https"
        } else {
            scheme = nil
        }
        if let scheme, let u = URL(string: "\(scheme)://\(text)"), u.host != nil { return .url(u) }
        return .search(searchURL(text, engine: engine))
    }

    static func stripPort(_ hp: String) -> String {
        guard let i = hp.lastIndex(of: ":") else { return hp }
        let port = hp[hp.index(after: i)...]
        if port.isEmpty || port.allSatisfy(\.isASCII) && port.allSatisfy(\.isNumber) { return String(hp[..<i]) }
        return hp
    }

    static func isIPv4(_ h: String) -> Bool {
        let parts = h.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { p in
            !p.isEmpty && p.count <= 3 && p.allSatisfy { $0.isASCII && $0.isNumber } && Int(p)! <= 255
        }
    }

    static func isDomain(_ h: String) -> Bool {
        let labels = h.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        for l in labels {
            if l.isEmpty || l.hasPrefix("-") || l.hasSuffix("-") { return false }
            if !l.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) { return false }
        }
        let tld = labels.last!
        return tld.count >= 2 && tld.allSatisfy(\.isLetter)
    }

    /// Host for per-site settings: lowercase, without `www.`.
    static func siteKey(_ url: URL?) -> String? {
        guard let h = url?.host?.lowercased(), !h.isEmpty else { return nil }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    /// Text shown in the address bar while not editing.
    static func display(_ url: URL?) -> String {
        guard let url else { return "" }
        let h = url.host ?? url.absoluteString
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }
}
