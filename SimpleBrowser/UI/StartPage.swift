import SwiftUI

/// New-tab page: greeting, search, "continue reading from the PC", bookmarks.
struct StartPage: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var syncState: SyncService
    var openSheet: (Sheet) -> Void
    @Environment(\.palette) var p
    @State var query = ""

    private var greeting: (String, String) {
        let h = Calendar.current.component(.hour, from: Date())
        switch h {
        case ..<5: return ("Gute", "Nacht")
        case ..<11: return ("Guten", "Morgen")
        case ..<17: return ("Schönen", "Tag")
        case ..<23: return ("Guten", "Abend")
        default: return ("Gute", "Nacht")
        }
    }

    var body: some View {
        ZStack {
            GlowBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    search
                    if let d = syncState.devices.first, let t = d.activeTab {
                        continueCard(d, t)
                    }
                    if !app.bookmarks.isEmpty { bookmarks }
                    ForEach(syncState.devices) { d in deviceTabs(d) }
                    if !syncState.enabled { syncHint }
                }
                .padding(.horizontal, 20)
                .padding(.top, 48)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            (Text(greeting.0 + " ").font(Fonts.serif(52))
                + Text(greeting.1).font(Fonts.serif(52, italic: true))
                + Text(".").font(Fonts.serif(52)))
                .foregroundStyle(p.text)
            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "de_DE"))))
                .font(Fonts.ui(14)).foregroundStyle(p.text2)
        }
    }

    private var search: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(p.text3)
            TextField("Suchen oder Adresse eingeben", text: $query)
                .font(Fonts.ui(16))
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { app.browser.go(query); query = "" }
                .accessibilityIdentifier("start-search")
        }
        .padding(.horizontal, 18)
        .frame(height: 52)
        .background(p.bunt ? AnyShapeStyle(Material.regularMaterial) : AnyShapeStyle(p.surface), in: Capsule())
        .overlay(Capsule().stroke(p.border))
    }

    private func continueCard(_ d: RemoteDevice, _ t: RemoteDevice.Tab) -> some View {
        Button { open(t.url) } label: {
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    (Text("Vom ").font(Fonts.serif(20)) + Text(d.name).font(Fonts.serif(20, italic: true)) + Text(" weiterlesen").font(Fonts.serif(20)))
                        .foregroundStyle(p.text)
                    Text(t.title.isEmpty ? t.url : t.title).font(Fonts.ui(15, .semibold)).foregroundStyle(p.text).lineLimit(2)
                    Text(host(t.url)).font(Fonts.ui(13)).foregroundStyle(p.text3)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("continue-reading")
    }

    private var bookmarks: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Lesezeichen").font(Fonts.ui(13, .semibold)).foregroundStyle(p.text2)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 14) {
                ForEach(app.bookmarks.prefix(16)) { b in
                    Button { open(b.url) } label: {
                        VStack(spacing: 6) {
                            Text(initial(b))
                                .font(Fonts.serif(26))
                                .foregroundStyle(p.text)
                                .frame(width: 58, height: 58)
                                .background(p.bunt ? AnyShapeStyle(Material.thinMaterial) : AnyShapeStyle(p.surface),
                                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(p.border))
                            Text(b.title.isEmpty ? host(b.url) : b.title)
                                .font(Fonts.ui(11)).foregroundStyle(p.text2).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) { app.removeBookmark(b.url) } label: { Label("Entfernen", systemImage: "trash") }
                    }
                }
            }
        }
    }

    private func deviceTabs(_ d: RemoteDevice) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                (Text("Tabs auf dem ").font(Fonts.serif(20)) + Text(d.name).font(Fonts.serif(20, italic: true)))
                    .foregroundStyle(p.text)
                ForEach(Array(d.tabs.prefix(8).enumerated()), id: \.offset) { _, t in
                    Button { open(t.url) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title.isEmpty ? t.url : t.title).font(Fonts.ui(14, .medium)).foregroundStyle(p.text).lineLimit(1)
                            Text(host(t.url)).font(Fonts.ui(12)).foregroundStyle(p.text3).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
                if d.tabs.count > 8 {
                    Text("und \(d.tabs.count - 8) weitere").font(Fonts.ui(12)).foregroundStyle(p.text3)
                }
            }
        }
    }

    private var syncHint: some View {
        Button { openSheet(.settings) } label: {
            Card {
                VStack(alignment: .leading, spacing: 4) {
                    (Text("Mit dem PC ").font(Fonts.serif(20)) + Text("verbinden").font(Fonts.serif(20, italic: true)))
                        .foregroundStyle(p.text)
                    Text("Lesezeichen, Verlauf und offene Tabs mitnehmen. Verschlüsselt.")
                        .font(Fonts.ui(13)).foregroundStyle(p.text2)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func open(_ s: String) {
        if let u = URL(string: s) { app.browser.open(u) }
    }

    private func host(_ s: String) -> String { Omnibox.display(URL(string: s)) }

    private func initial(_ b: Bookmark) -> String {
        let name = b.title.isEmpty ? host(b.url) : b.title
        return name.first.map { String($0).uppercased() } ?? "•"
    }
}
