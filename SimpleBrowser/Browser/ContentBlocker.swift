import Foundation
import WebKit

/// Compiles the bundled blocklists (EasyList + EasyPrivacy + Simple extras, converted at
/// build time) into WebKit content rule lists and hands them out. Compiling takes seconds, so
/// it only happens when the lists themselves changed, not after every app update.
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

    /// File name -> fingerprint, written by `tools/blocklist`.
    static var fingerprints: [String: String] {
        guard let url = Bundle.main.url(forResource: "fingerprints", withExtension: "json", subdirectory: "Blocklists"),
              let d = try? Data(contentsOf: url) else { return [:] }
        return JSON.object(d) as? [String: String] ?? [:]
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
        let prints = Self.fingerprints
        for file in Self.files {
            let id = "simple-\(file.deletingPathExtension().lastPathComponent)-\(prints[file.lastPathComponent] ?? Self.version)"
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

    /// What a content controller has right now. A window opened by a page shares the controller
    /// of that page, so this belongs to the controller and not to the tab.
    private final class Applied {
        let count: Int
        init(_ count: Int) { self.count = count }
    }

    private let applied = NSMapTable<WKUserContentController, Applied>.weakToStrongObjects()

    /// Puts the lists on (or takes them off) one tab's content controller.
    func apply(to controller: WKUserContentController, on: Bool) {
        let want = on ? lists.count : 0
        if applied.object(forKey: controller)?.count == want { return }
        controller.removeAllContentRuleLists()
        if on { for l in lists { controller.add(l) } }
        applied.setObject(Applied(want), forKey: controller)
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
