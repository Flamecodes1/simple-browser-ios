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
        return URL(string: base + encode(query))!
    }

    /// Suggestion endpoint of the engine (all answer `["query", ["s1", "s2", …]]`).
    static func suggestURL(_ query: String, engine: String) -> URL {
        let base: String
        switch engine {
        case "duckduckgo": base = "https://duckduckgo.com/ac/?type=list&kl=de-de&q="
        case "startpage": base = "https://www.startpage.com/osuggestions?q="
        case "brave": base = "https://search.brave.com/api/suggest?q="
        default: base = "https://suggestqueries.google.com/complete/search?client=firefox&hl=de&ie=utf-8&oe=utf-8&q="
        }
        return URL(string: base + encode(query))!
    }

    private static let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._*")

    private static func encode(_ query: String) -> String {
        query.addingPercentEncoding(withAllowedCharacters: unreserved)?.replacingOccurrences(of: "%20", with: "+") ?? ""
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
        let lower = text.lowercased()
        if lower.hasPrefix("simple://") {
            let page = lower.split(whereSeparator: { "?#".contains($0) }).first.map(String.init) ?? ""
            return page.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "simple://newtab"
                ? .newTab : .search(searchURL(text, engine: engine))
        }
        // Before the test for spaces, which a pasted address can have (a SharePoint link).
        if let u = explicitURL(text) { return .url(u) }
        if text.contains(where: \.isWhitespace) { return .search(searchURL(text, engine: engine)) }
        if isIPv6(text), let u = URL(string: "http://[\(text)]/") { return .url(u) }

        let hostPort = String(text.split(whereSeparator: { "/?#".contains($0) }).first ?? "")
        if hostPort.contains("@") { return .search(searchURL(text, engine: engine)) }
        let host = stripPort(hostPort)
        let scheme: String?
        if isPlainHTTPHost(host) || isIntranetName(text) {
            scheme = "http"
        } else if isDomain(host) {
            scheme = "https"
        } else {
            scheme = nil
        }
        if let scheme, let u = URL(string: "\(scheme)://\(text)"), u.host != nil { return .url(u) }
        return .search(searchURL(text, engine: engine))
    }

    /// Input with a scheme of its own (`https://…`, `about:…`, `data:…`). With spaces in it only
    /// what is unmistakably an address counts: `about: the movie` is a search.
    static func explicitURL(_ text: String) -> URL? {
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let scheme = text[..<colon].lowercased()
        let rest = text[text.index(after: colon)...]
        guard ["http", "https", "about", "data"].contains(scheme) else { return nil }
        let spaces = text.contains(where: \.isWhitespace)
        if scheme == "http" || scheme == "https" {
            guard rest.hasPrefix("//") else { return nil }
            let host = rest.dropFirst(2).prefix(while: { !"/?#".contains($0) })
            if host.isEmpty || host.contains(where: \.isWhitespace) { return nil }
            let clean = spaces ? text.split(whereSeparator: \.isWhitespace).joined(separator: "%20") : text
            guard let u = URL(string: clean), u.host != nil else { return nil }
            return u
        }
        return spaces ? nil : URL(string: text)
    }

    /// Does this typed text become an address only because of how the address bar guessed (no
    /// scheme typed)? Then a failed DNS lookup means the user probably meant a search. Names of
    /// the home network never do: away from home they fail, and must not go to a search engine.
    static func guessedSearch(_ input: String, engine: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || explicitURL(text) != nil || isLocalInput(text) { return nil }
        guard case .url = resolve(text, engine: engine) else { return nil }
        return searchURL(text, engine: engine)
    }

    /// Typed text that names something in the local network or a non-web address. It must not go
    /// anywhere as a request for search suggestions.
    static func isLocalInput(_ input: String) -> Bool {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("://") || text.hasPrefix("\\\\") { return true }
        let chars = Array(text.prefix(3))
        if chars.count >= 2, chars[0].isASCII, chars[0].isLetter, chars[1] == ":",
           chars.count == 2 || chars[2] == "\\" || chars[2] == "/" { return true }
        if !text.contains(where: \.isWhitespace) {
            let host = stripPort(String(text.split(whereSeparator: { "/?#".contains($0) }).first ?? ""))
            if isIntranetName(text) || isIPv6(text) || isPlainHTTPHost(host) { return true }
        }
        guard let colon = text.firstIndex(of: ":") else { return false }
        return ["file", "about", "data", "view-source", "javascript", "simple", "blob"].contains(text[..<colon].lowercased())
    }

    /// Hosts that are reached over http: this device, IP addresses, and the names of devices in
    /// the local network (no certificate for those: `nas.local`, `fritz.box`).
    static func isPlainHTTPHost(_ host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" || isIPv4(h) { return true }
        if h.hasPrefix("["), h.hasSuffix("]"), isIPv6(String(h.dropFirst().dropLast())) { return true }
        return [".localhost", ".local", ".lan", ".home", ".home.arpa", ".internal", ".intranet", ".test", ".box"]
            .contains { h.hasSuffix($0) }
    }

    static func isIPv6(_ h: String) -> Bool {
        guard h.contains(":") else { return false }
        var addr = in6_addr()
        return h.withCString { inet_pton(AF_INET6, $0, &addr) } == 1
    }

    /// A single-word host of the local network that is clearly meant as an address: followed by
    /// a port (`nas:5000`) or a path (`router/`). Plain `nas` stays a search.
    static func isIntranetName(_ text: String) -> Bool {
        let hostPort = String(text.prefix(while: { !"/?#".contains($0) }))
        let hasPath = text.dropFirst(hostPort.count).hasPrefix("/")
        var host = hostPort, port = false
        if let i = hostPort.lastIndex(of: ":") {
            let p = hostPort[hostPort.index(after: i)...]
            if !p.isEmpty, p.allSatisfy({ $0.isASCII && $0.isNumber }) {
                host = String(hostPort[..<i])
                port = true
            }
        }
        guard port || hasPath, !host.isEmpty, !host.hasPrefix("-"), !host.hasSuffix("-") else { return false }
        return host.contains { $0.isASCII && $0.isLetter } && host.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    /// File and language extensions that look like a top-level domain but are none: `next.js`,
    /// `config.json` are searches. (`py`, `rs`, `sh`, `md` … are real country domains.)
    static let notATLD: Set<String> = [
        "js", "mjs", "cjs", "jsx", "ts", "tsx", "json", "html", "htm", "css", "scss", "less", "vue", "txt", "log",
        "exe", "dll", "bat", "cmd", "msi", "jpg", "jpeg", "png", "gif", "svg", "webp", "ico", "bmp", "pdf", "doc",
        "docx", "xls", "xlsx", "ppt", "pptx", "csv", "zip", "rar", "gz", "tar", "tgz", "mp3", "mp4", "avi", "mkv",
        "wav", "php", "java", "class", "jar", "cpp", "yml", "yaml", "xml", "toml", "ini", "cfg", "conf", "lock",
        "bak", "tmp", "cs", "swift", "kt", "gradle", "ipynb",
    ]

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
        return tld.count >= 2 && tld.allSatisfy(\.isLetter) && !notATLD.contains(tld.lowercased())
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
