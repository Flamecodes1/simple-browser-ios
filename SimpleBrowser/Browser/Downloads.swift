import Foundation
import WebKit

/// Files saved from web pages. They land in the app's Documents folder, which the Files app
/// shows as "Simple" (project.yml: UIFileSharingEnabled).
@MainActor
final class DownloadCenter: NSObject, ObservableObject {
    struct Running: Identifiable {
        let id = UUID()
        var name: String
        var fraction: Double
        var problem: String?
    }

    struct SavedFile: Identifiable, Hashable {
        var id: URL { url }
        let url: URL
        let size: Int
        let at: Date
    }

    /// Short line at the bottom of the screen ("Fertig: plan.pdf").
    struct Notice: Equatable {
        let id = UUID()
        let text: String
    }

    @Published private(set) var running: [Running] = []
    @Published private(set) var files: [SavedFile] = []
    @Published var notice: Notice?

    private struct Job {
        let id: UUID
        let download: WKDownload
        /// A folder of its own while it loads: two files with one name do not meet, and a file
        /// that was cut off never shows up as finished.
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("laden-\(UUID().uuidString)")
        var file: URL?
        var observer: NSKeyValueObservation?
    }

    private var jobs: [ObjectIdentifier: Job] = [:]

    static var folder: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    override init() {
        super.init()
        refresh()
    }

    var busy: Bool { running.contains { $0.problem == nil } }

    func start(_ download: WKDownload) {
        let row = Running(name: download.originalRequest?.url?.lastPathComponent ?? "Datei", fraction: 0)
        running.insert(row, at: 0)
        var job = Job(id: row.id, download: download)
        job.observer = download.progress.observe(\.fractionCompleted, options: [.new]) { [weak self] p, _ in
            let done = p.fractionCompleted
            Task { @MainActor in self?.update(row.id) { $0.fraction = done } }
        }
        jobs[ObjectIdentifier(download)] = job
        download.delegate = self
        notice = Notice(text: "Lädt \(row.name) …")
    }

    func cancel(_ id: UUID) {
        if let job = jobs.values.first(where: { $0.id == id }) {
            job.observer?.invalidate()
            job.download.cancel(nil)
            try? FileManager.default.removeItem(at: job.temp)
            jobs[ObjectIdentifier(job.download)] = nil
        }
        running.removeAll { $0.id == id }
        refresh()
    }

    func delete(_ file: SavedFile) {
        try? FileManager.default.removeItem(at: file.url)
        refresh()
    }

    /// Finished files, newest first.
    func refresh() {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let all = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: keys,
                                                                options: [.skipsHiddenFiles])) ?? []
        files = all.compactMap { url -> SavedFile? in
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { return nil }
            return SavedFile(url: url, size: v.fileSize ?? 0, at: v.contentModificationDate ?? .distantPast)
        }
        .sorted { $0.at > $1.at }
    }

    private func update(_ id: UUID, _ change: (inout Running) -> Void) {
        guard let i = running.firstIndex(where: { $0.id == id }) else { return }
        change(&running[i])
    }

    /// A plain file name (never a path) that does not exist yet: "plan.pdf", "plan (2).pdf" …
    nonisolated static func freeName(_ suggested: String, taken: (String) -> Bool) -> String {
        var name = suggested
            .components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)).joined(separator: "_")
            .trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = "Datei" }
        let ext = (name as NSString).pathExtension
        // Names have a limit of 255 bytes; keep the extension.
        let stem = String((name as NSString).deletingPathExtension.prefix(80))
        func build(_ n: Int) -> String { (n == 1 ? stem : "\(stem) (\(n))") + (ext.isEmpty ? "" : ".\(ext.prefix(20))") }
        var n = 1
        while taken(build(n)) { n += 1 }
        return build(n)
    }
}

extension DownloadCenter: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        let key = ObjectIdentifier(download)
        guard let job = jobs[key] else { return nil }
        let name = Self.freeName(suggestedFilename) { _ in false }
        let file = job.temp.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: job.temp, withIntermediateDirectories: true)
        jobs[key]?.file = file
        update(job.id) { $0.name = name }
        return file
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let job = jobs.removeValue(forKey: ObjectIdentifier(download)) else { return }
        job.observer?.invalidate()
        defer { try? FileManager.default.removeItem(at: job.temp) }
        guard let file = job.file else { return }
        let folder = Self.folder
        let name = Self.freeName(file.lastPathComponent) {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: file, to: folder.appendingPathComponent(name))
        } catch {
            update(job.id) { $0.problem = error.localizedDescription }
            notice = Notice(text: "Download fehlgeschlagen")
            return
        }
        running.removeAll { $0.id == job.id }
        refresh()
        notice = Notice(text: "Fertig: \(name)")
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let job = jobs.removeValue(forKey: ObjectIdentifier(download)) else { return }
        job.observer?.invalidate()
        try? FileManager.default.removeItem(at: job.temp)
        update(job.id) { $0.problem = error.localizedDescription }
        notice = Notice(text: "Download fehlgeschlagen")
    }
}
