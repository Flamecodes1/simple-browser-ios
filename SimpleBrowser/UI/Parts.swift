import QuickLook
import SwiftUI

// MARK: site icon

/// The site's own icon, or the first letter of its name until there is one.
struct SiteBadge: View {
    @ObservedObject var icons: SiteIcons
    let url: String
    let title: String
    var size: CGFloat = 58
    @Environment(\.palette) var p

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        ZStack {
            if let img = icons.image(for: url) {
                Image(uiImage: img).resizable().interpolation(.high).scaledToFit()
                    .frame(width: size * 0.62, height: size * 0.62)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.12, style: .continuous))
            } else {
                Text(letter).font(Fonts.serif(size * 0.45)).foregroundStyle(p.text)
            }
        }
        .frame(width: size, height: size)
        .background(p.bunt ? AnyShapeStyle(Material.thinMaterial) : AnyShapeStyle(p.surface), in: shape)
        .overlay(shape.stroke(p.border))
        .accessibilityHidden(true)
    }

    private var letter: String {
        let name = title.isEmpty ? Omnibox.display(URL(string: url)) : title
        return name.first.map { String($0).uppercased() } ?? "•"
    }
}

// MARK: suggestions while typing

struct SuggestionList: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var model: SuggestModel
    let pick: (Suggestion) -> Void
    @Environment(\.palette) var p

    /// More would not fit between keyboard and top on small iPhones.
    private static let rows = 6

    var body: some View {
        VStack(spacing: 0) {
            ForEach(model.items.prefix(Self.rows)) { s in
                Button { pick(s) } label: { row(s) }
                    .buttonStyle(.plain)
            }
        }
        .accessibilityIdentifier("suggestions")
    }

    private func row(_ s: Suggestion) -> some View {
        HStack(spacing: 12) {
            if s.kind == .search {
                Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium)).foregroundStyle(p.text3)
                    .frame(width: 26, height: 26)
            } else {
                SiteBadge(icons: app.icons, url: s.url.absoluteString, title: s.text, size: 26)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(s.text).font(Fonts.ui(15)).foregroundStyle(p.text).lineLimit(1)
                if s.kind != .search {
                    Text(Omnibox.display(s.url)).font(Fonts.ui(12)).foregroundStyle(p.text3).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if s.kind == .bookmark {
                Image(systemName: "star.fill").font(.system(size: 11)).foregroundStyle(p.text3)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .contentShape(Rectangle())
    }
}

// MARK: downloads

/// Short line over the bottom bar; a tap opens the list.
struct DownloadNotice: View {
    @ObservedObject var center: DownloadCenter
    let open: () -> Void
    @Environment(\.palette) var p

    var body: some View {
        ZStack {
            if let n = center.notice {
                Button(action: { center.notice = nil; open() }) {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.down.circle").font(.system(size: 16, weight: .medium))
                        Text(n.text).font(Fonts.ui(14, .medium)).lineLimit(1).truncationMode(.middle)
                    }
                    .foregroundStyle(p.inkContrast)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(p.ink, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20).padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.25), value: center.notice)
        .task(id: center.notice?.id) {
            guard center.notice != nil else { return }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { center.notice = nil }
        }
    }
}

struct DownloadsView: View {
    @ObservedObject var center: DownloadCenter
    var close: () -> Void
    @Environment(\.palette) var p
    @State private var preview: URL?

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(lead: "", word: "Downloads", close: close)
            List {
                ForEach(center.running) { r in running(r).listRowBackground(p.surface) }
                ForEach(center.files) { f in file(f).listRowBackground(p.surface) }
                    .onDelete { idx in idx.map { center.files[$0] }.forEach(center.delete) }
            }
            .scrollContentBackground(.hidden)
            .overlay {
                if center.running.isEmpty && center.files.isEmpty {
                    Text("Noch nichts geladen. Fertige Dateien findest du auch in der App „Dateien“ unter „Simple“.")
                        .font(Fonts.ui(14)).foregroundStyle(p.text3).multilineTextAlignment(.center).padding(30)
                }
            }
        }
        .background(p.paper.ignoresSafeArea())
        .onAppear { center.refresh() }
        .quickLookPreview($preview)
    }

    private func running(_ r: DownloadCenter.Running) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(r.name).font(Fonts.ui(15)).foregroundStyle(p.text).lineLimit(1).truncationMode(.middle)
                if let problem = r.problem {
                    Text(problem).font(Fonts.ui(12)).foregroundStyle(p.danger).lineLimit(2)
                } else {
                    ProgressView(value: min(max(r.fraction, 0), 1)).tint(p.seal)
                }
            }
            Button { center.cancel(r.id) } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(p.text2)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(r.problem == nil ? "Abbrechen" : "Entfernen")
        }
    }

    private func file(_ f: DownloadCenter.SavedFile) -> some View {
        HStack(spacing: 12) {
            Button { preview = f.url } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(f.url.lastPathComponent).font(Fonts.ui(15)).foregroundStyle(p.text).lineLimit(1).truncationMode(.middle)
                    Text(Int64(f.size).formatted(.byteCount(style: .file).locale(Locale(identifier: "de_DE"))))
                        .font(Fonts.ui(12)).foregroundStyle(p.text3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            ShareLink(item: f.url) {
                Image(systemName: "square.and.arrow.up").font(.system(size: 15, weight: .medium)).foregroundStyle(p.text2)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Teilen")
        }
    }
}
