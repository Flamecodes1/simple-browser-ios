import SwiftUI

/// New-tab page: greeting, search, "continue reading from the PC", bookmarks. In winter it snows.
struct StartPage: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var syncState: SyncService
    var openSheet: (Sheet) -> Void
    @Environment(\.palette) var p
    /// Read so the greeting follows the clock when the app comes back.
    @Environment(\.scenePhase) var phase
    @StateObject var suggest = SuggestModel()
    @State var query = ""

    private var winter: Bool { app.winter && Season.inWinter(Date()) }

    var body: some View {
        ZStack {
            if winter { WinterBackground() } else { GlowBackground() }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    VStack(spacing: 10) {
                        search
                        if !suggest.items.isEmpty {
                            SuggestionList(model: suggest) { s in
                                query = ""
                                app.browser.open(s.url)
                            }
                            .padding(.vertical, 6)
                            .background(p.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(p.border))
                        }
                    }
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
        let now = Date()
        let words = winter ? Season.winterGreeting(now) : Season.greeting(hour: Calendar.current.component(.hour, from: now))
        let day = now.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "de_DE")))
        let feast = winter ? Season.winterDay(now) : ""
        return VStack(alignment: .leading, spacing: 6) {
            greeting(words.0, words.1)
                .foregroundStyle(p.text)
                .minimumScaleFactor(0.6)
                .accessibilityIdentifier("greeting")
            Text(feast.isEmpty ? day : "\(day) · \(feast)")
                .font(Fonts.ui(14)).foregroundStyle(p.text2)
            if app.quotes {
                Text(Quotes.of(now, winterOn: app.winter))
                    .font(Fonts.serif(20, italic: true)).foregroundStyle(p.text2)
                    .padding(.top, 6)
            }
        }
    }

    /// "Guten *Abend*." or, with a name, "Guten Abend, *Michi*."
    private func greeting(_ lead: String, _ word: String) -> Text {
        let size: CGFloat = 50
        let plain = Fonts.greeting(app.greetFont, size), italic = Fonts.greeting(app.greetFont, size, italic: true)
        let name = app.name.trimmingCharacters(in: .whitespaces)
        let first = Text(name.isEmpty ? "\(lead) " : "\(lead) \(word), ").font(plain)
        let last = Text(name.isEmpty ? word : name).font(italic)
        return first + last + Text(".").font(plain)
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
                .onChange(of: query) { q in suggest.update(q, app: app) }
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
                            SiteBadge(icons: app.icons, url: b.url, title: b.title)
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
}
