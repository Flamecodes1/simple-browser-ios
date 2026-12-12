import Foundation
import WebKit

/// Compiles the bundled blocklists (EasyList + EasyPrivacy + Simple extras, converted at
/// build time) into WebKit content rule lists once per app version and hands them out.
@MainActor
final class ContentBlocker: ObservableObject {
    @Published private(set) var lists: [WKContentRuleList] = []
    @Published private(set) var ready = false
    @Published private(set) var failed: [String] = []

    private let ruleStore: WKContentRuleListStore? = .default()

    static var files: [URL] {
        (Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: "Blocklists") ?? [])
            .filter { $0.lastPathComponent.hasPrefix("blocklist-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        return "\(short).\(v)"
    }

    func load() async {
        guard let ruleStore else { ready = true; return }
        var out: [WKContentRuleList] = []
        var keep: Set<String> = []
        for file in Self.files {
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let id = "simple-\(file.deletingPathExtension().lastPathComponent)-\(Self.version)-\(size)"
            keep.insert(id)
            if let list = await ruleStore.simpleLookUp(id) {
                out.append(list)
                continue
            }
            do {
                let json = try await Task.detached { try String(contentsOf: file, encoding: .utf8) }.value
                if let list = try await ruleStore.simpleCompile(id, json) {
                    out.append(list)
                }
            } catch {
                failed.append("\(file.lastPathComponent): \(error.localizedDescription)")
            }
        }
        lists = out
        ready = true
        // Old versions take up space: drop them.
        if let ids = await ruleStore.simpleIdentifiers() {
            for id in ids where id.hasPrefix("simple-") && !keep.contains(id) {
                await ruleStore.simpleRemove(id)
            }
        }
    }

    /// Puts the lists on (or takes them off) one tab's content controller.
    func apply(to controller: WKUserContentController, on: Bool) {
        controller.removeAllContentRuleLists()
        if on { for l in lists { controller.add(l) } }
    }
}

private extension WKContentRuleListStore {
    func simpleLookUp(_ id: String) async -> WKContentRuleList? {
        await withCheckedContinuation { c in
            lookUpContentRuleList(forIdentifier: id) { list, _ in c.resume(returning: list) }
        }
    }

    func simpleCompile(_ id: String, _ json: String) async throws -> WKContentRuleList? {
        try await withCheckedThrowingContinuation { c in
            compileContentRuleList(forIdentifier: id, encodedContentRuleList: json) { list, err in
                if let err { c.resume(throwing: err) } else { c.resume(returning: list) }
            }
        }
    }

    func simpleIdentifiers() async -> [String]? {
        await withCheckedContinuation { c in getAvailableContentRuleListIdentifiers { c.resume(returning: $0) } }
    }

    func simpleRemove(_ id: String) async {
        await withCheckedContinuation { c in removeContentRuleList(forIdentifier: id) { _ in c.resume() } }
    }
}
