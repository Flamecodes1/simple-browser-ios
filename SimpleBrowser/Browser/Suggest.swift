import Foundation

/// One row under the address bar while typing.
struct Suggestion: Identifiable, Hashable {
    enum Kind { case bookmark, page, search }
    let kind: Kind
    let text: String
    let url: URL
    var id: String { "\(kind)|\(url.absoluteString)" }
}

/// Suggestions while typing: bookmarks and visited pages always, the search engine's only with
/// the setting "Suchvorschläge" (then the typed text goes to the engine).
@MainActor
final class SuggestModel: ObservableObject {
    @Published private(set) var items: [Suggestion] = []

    private var task: Task<Void, Never>?
    /// The engine did not answer: leave it alone for a while, the local rows are enough.
    private var quietUntil = Date.distantPast

    nonisolated static let maxLocal = 3
    nonisolated static let maxRemote = 6

    private nonisolated static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 3
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpShouldSetCookies = false
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }()

    func clear() {
        task?.cancel()
        task = nil
        if !items.isEmpty { items = [] }
    }

    func update(_ typed: String, app: AppModel) {
        task?.cancel()
        let query = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { clear(); return }
        let store = app.store, engine = app.searchEngine, online = app.suggest
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            let local = await Self.local(store, query)
            guard !Task.isCancelled, let self else { return }
            self.items = local
            guard online, Date() >= self.quietUntil, !Omnibox.isLocalInput(query) else { return }
            let reply = await Self.fetch(query, engine: engine)
            guard !Task.isCancelled else { return }
            guard let answer = reply else { self.quietUntil = Date().addingTimeInterval(30); return }
            self.items = local + answer.map {
                Suggestion(kind: .search, text: $0, url: Omnibox.searchURL($0, engine: engine))
            }
        }
    }

    /// Reads up to 5000 rows: not on the main thread.
    private nonisolated static func local(_ store: Store, _ query: String) async -> [Suggestion] {
        store.suggestLocal(query, limit: maxLocal).compactMap { m in
            guard let u = URL(string: m.url) else { return nil }
            return Suggestion(kind: m.bookmark ? .bookmark : .page, text: m.title.isEmpty ? Omnibox.display(u) : m.title, url: u)
        }
    }

    /// `nil`: no answer. Cancelled requests (the next letter was typed) count as an empty one.
    private nonisolated static func fetch(_ query: String, engine: String) async -> [String]? {
        do {
            let (data, resp) = try await session.data(from: Omnibox.suggestURL(query, engine: engine))
            guard (resp as? HTTPURLResponse)?.statusCode == 200, data.count < 200_000 else { return nil }
            return parse(data, query: query)
        } catch {
            return Task.isCancelled ? [] : nil
        }
    }

    /// Reads an OpenSearch answer (`["query", ["s1", "s2", …], …]`).
    nonisolated static func parse(_ data: Data, query: String) -> [String] {
        guard let parts = (try? JSONSerialization.jsonObject(with: data)) as? [Any], parts.count > 1,
              let list = parts[1] as? [Any] else { return [] }
        var seen: Set<String> = [query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
        var out: [String] = []
        for case let raw as String in list {
            let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty, s.utf8.count <= 200, seen.insert(s.lowercased()).inserted else { continue }
            out.append(s)
            if out.count == maxRemote { break }
        }
        return out
    }
}
