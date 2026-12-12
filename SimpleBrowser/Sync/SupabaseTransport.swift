import Foundation

/// Supabase RPC transport (`/rest/v1/rpc/sync_*`). Only ever sends the space id,
/// the token and ciphertext.
struct SupabaseTransport: SyncTransport {
    let base: URL
    let key: String
    let session: URLSession

    init(base: URL = SyncConfig.url, key: String = SyncConfig.publishableKey) {
        self.base = base
        self.key = key
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.httpCookieAcceptPolicy = .never
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        session = URLSession(configuration: cfg)
    }

    private func call(_ fn: String, _ body: [String: Any]) async throws -> [String: Any] {
        var req = URLRequest(url: base.appendingPathComponent("rest/v1/rpc/\(fn)"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "apikey")
        req.httpBody = Data(JSON.text(body).utf8)
        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await session.data(for: req)
        } catch {
            throw NetError.offline(error.localizedDescription)
        }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(status) {
            if data.isEmpty || String(data: data, encoding: .utf8) == "null" { return [:] }
            guard let v = JSON.object(data) else { throw NetError.other("Antwort unlesbar") }
            return v
        }
        let msg = JSON.object(data)?["message"] as? String ?? ""
        switch msg {
        case "sync:forbidden": throw NetError.forbidden
        case "sync:unknown": throw NetError.unknown
        case "sync:quota": throw NetError.quota
        case "sync:limit": throw NetError.limit
        default:
            if status >= 500 || status == 0 { throw NetError.offline("HTTP \(status)") }
            throw NetError.other("HTTP \(status) \(msg)")
        }
    }

    func open(space: String, token: String) async throws -> Int64 {
        let v = try await call("sync_open", ["p_space": space, "p_token": token])
        return (v["rev"] as? NSNumber)?.int64Value ?? 0
    }

    func pull(space: String, token: String, since: Int64, limit: Int) async throws -> PullPage {
        let v = try await call("sync_pull", ["p_space": space, "p_token": token, "p_since": since, "p_limit": limit])
        var items: [WireItem] = []
        for it in v["items"] as? [[String: Any]] ?? [] {
            guard let id = it["id"] as? String,
                  let clock = (it["clock"] as? NSNumber)?.int64Value,
                  let rev = (it["rev"] as? NSNumber)?.int64Value,
                  let b = it["blob"] as? String, let blob = Data(base64Encoded: b) else { continue }
            items.append(WireItem(id: id, clock: clock, rev: rev, blob: blob))
        }
        return PullPage(items: items, more: v["more"] as? Bool ?? false,
                        rev: (v["rev"] as? NSNumber)?.int64Value ?? since)
    }

    func push(space: String, token: String, items: [WireItem]) async throws -> [String] {
        let list = items.map { ["id": $0.id, "clock": $0.clock, "blob": $0.blob.base64EncodedString()] as [String: Any] }
        let v = try await call("sync_push", ["p_space": space, "p_token": token, "p_items": list])
        return v["rejected"] as? [String] ?? []
    }

    func forget(space: String, token: String) async throws {
        _ = try await call("sync_forget", ["p_space": space, "p_token": token])
    }
}
