import SwiftUI

/// Header used by all sheets: serif title with an italic word, close button.
struct SheetHeader: View {
    let lead: String
    let word: String
    var close: (() -> Void)?
    @Environment(\.palette) var p
    @Environment(\.dismiss) var dismiss

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            (Text(lead.isEmpty ? "" : lead + " ").font(Fonts.serif(34)) + Text(word).font(Fonts.serif(34, italic: true)))
                .foregroundStyle(p.text)
            Spacer()
            Button("Fertig") { if let close { close() } else { dismiss() } }
                .font(Fonts.ui(15, .semibold)).foregroundStyle(p.text)
                .accessibilityIdentifier("done")
        }
        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 8)
    }
}

// MARK: tabs

struct TabsView: View {
    @ObservedObject var browser: BrowserModel
    var close: () -> Void
    @Environment(\.palette) var p

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(lead: "Offene", word: "Tabs", close: close)
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(browser.tabs) { tab in
                        TabRow(tab: tab, active: tab.id == browser.active?.id,
                               select: { browser.select(tab); close() },
                               remove: { browser.close(tab) })
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            HStack {
                Button("Alle schließen") { browser.closeAll(); close() }
                    .buttonStyle(InkButtonStyle(secondary: true))
                Spacer()
                Button { browser.newTab(); close() } label: { Label("Neuer Tab", systemImage: "plus") }
                    .buttonStyle(InkButtonStyle())
                    .accessibilityIdentifier("new-tab")
            }
            .padding(16)
        }
        .background(p.paper.ignoresSafeArea())
    }
}

private struct TabRow: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var tab: BrowserTab
    let active: Bool
    let select: () -> Void
    let remove: () -> Void
    @Environment(\.palette) var p

    var body: some View {
        HStack(spacing: 12) {
            Button(action: select) {
                HStack(spacing: 12) {
                    SiteBadge(icons: app.icons, url: tab.url?.absoluteString ?? "", title: tab.isStart ? "Simple" : tab.title, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tab.isStart ? "Neuer Tab" : (tab.title.isEmpty ? Omnibox.display(tab.url) : tab.title))
                            .font(Fonts.ui(15, .semibold)).foregroundStyle(p.text).lineLimit(1)
                        Text(tab.isStart ? "Startseite" : Omnibox.display(tab.url))
                            .font(Fonts.ui(12)).foregroundStyle(p.text3).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(p.text2)
                    .frame(width: 30, height: 30)
            }
            .accessibilityLabel("Tab schließen")
        }
        .padding(14)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(active ? p.ink : p.border, lineWidth: active ? 1.5 : 1))
    }
}

// MARK: history

struct HistoryView: View {
    @EnvironmentObject var app: AppModel
    var close: () -> Void
    @Environment(\.palette) var p
    @State var visits: [Visit] = []
    @State var search = ""
    @State var loaded = false
    @State var confirm = false

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(lead: "", word: "Verlauf", close: close)
            TextField("Im Verlauf suchen", text: $search)
                .font(Fonts.ui(15))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 16).frame(height: 42)
                .background(p.field, in: Capsule())
                .overlay(Capsule().stroke(p.border))
                .padding(.horizontal, 16).padding(.vertical, 6)
            List {
                ForEach(visits) { v in
                    Button {
                        if let u = URL(string: v.url) { app.browser.open(u); close() }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(v.title.isEmpty ? v.url : v.title).font(Fonts.ui(15)).foregroundStyle(p.text).lineLimit(1)
                            Text("\(Omnibox.display(URL(string: v.url))) · \(time(v.at))")
                                .font(Fonts.ui(12)).foregroundStyle(p.text3).lineLimit(1)
                        }
                    }
                    .listRowBackground(p.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .overlay {
                if loaded, visits.isEmpty { Text(search.isEmpty ? "Noch nichts besucht." : "Nichts gefunden.").font(Fonts.ui(14)).foregroundStyle(p.text3) }
            }
            Button("Verlauf löschen", role: .destructive) { confirm = true }
                .buttonStyle(InkButtonStyle(secondary: true))
                .padding(16)
                .disabled(visits.isEmpty && search.isEmpty)
        }
        .background(p.paper.ignoresSafeArea())
        .task(id: "\(app.historyRevision)|\(search)") { await load() }
        .confirmationDialog("Den ganzen Verlauf löschen? Bei Simple Sync auch auf dem PC.", isPresented: $confirm, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { app.clearHistory() }
        }
    }

    /// Reads up to 20 000 rows: after a short pause in typing and not on the main thread.
    private func load() async {
        if !search.isEmpty { try? await Task.sleep(nanoseconds: 150_000_000) }
        guard !Task.isCancelled else { return }
        let store = app.store, text = search
        let found = await Task.detached(priority: .userInitiated) { store.history(matching: text, limit: 500) }.value
        guard !Task.isCancelled else { return }
        visits = found
        loaded = true
    }

    private func time(_ t: Int64) -> String {
        Date(timeIntervalSince1970: Double(t)).formatted(.relative(presentation: .named).locale(Locale(identifier: "de_DE")))
    }
}

// MARK: bookmarks

struct BookmarksView: View {
    @EnvironmentObject var app: AppModel
    var close: () -> Void
    @Environment(\.palette) var p

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(lead: "", word: "Lesezeichen", close: close)
            List {
                ForEach(app.bookmarks) { b in
                    Button {
                        if let u = URL(string: b.url) { app.browser.open(u); close() }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(b.title.isEmpty ? b.url : b.title).font(Fonts.ui(15)).foregroundStyle(p.text).lineLimit(1)
                            Text(Omnibox.display(URL(string: b.url))).font(Fonts.ui(12)).foregroundStyle(p.text3)
                        }
                    }
                    .listRowBackground(p.surface)
                }
                .onDelete { idx in idx.map { app.bookmarks[$0].url }.forEach(app.removeBookmark) }
            }
            .scrollContentBackground(.hidden)
            .overlay {
                if app.bookmarks.isEmpty {
                    Text("Noch keine Lesezeichen. Im Menü ⋯ auf „Lesezeichen setzen“ tippen.")
                        .font(Fonts.ui(14)).foregroundStyle(p.text3).multilineTextAlignment(.center).padding(30)
                }
            }
        }
        .background(p.paper.ignoresSafeArea())
    }
}
