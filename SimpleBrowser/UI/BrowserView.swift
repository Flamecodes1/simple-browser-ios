import SwiftUI
import WebKit

/// Shows a tab's web view.
struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        host.backgroundColor = .clear
        attach(webView, to: host)
        return host
    }

    func updateUIView(_ host: UIView, context: Context) {
        if webView.superview !== host {
            host.subviews.forEach { $0.removeFromSuperview() }
            attach(webView, to: host)
        }
    }

    private func attach(_ wv: WKWebView, to host: UIView) {
        wv.removeFromSuperview()
        wv.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(wv)
        NSLayoutConstraint.activate([
            wv.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            wv.topAnchor.constraint(equalTo: host.topAnchor),
            wv.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
    }
}

enum Sheet: String, Identifiable {
    case tabs, settings, history, bookmarks, downloads
    var id: String { rawValue }
}

struct RootView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.colorScheme) var system

    var body: some View {
        let scheme = app.colorScheme ?? system
        BrowserView(browser: app.browser, sync: app.sync)
            .environmentObject(app.sync)
            .environment(\.palette, Palette.make(look: app.look, dark: scheme == .dark))
            .preferredColorScheme(app.colorScheme)
    }
}

struct BrowserView: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var browser: BrowserModel
    @ObservedObject var sync: SyncService
    @Environment(\.palette) var p
    @State var sheet: Sheet?
    @State var message: String?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if let tab = browser.active {
                    TabContent(tab: tab, openSheet: { sheet = $0 })
                        .id(tab.id)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                DownloadNotice(center: app.downloads) { sheet = .downloads }
            }
            if let tab = browser.active {
                BottomBar(tab: tab, openSheet: { sheet = $0 })
            }
        }
        .background(p.bg.ignoresSafeArea())
        .sheet(item: $sheet) { s in
            Group {
                switch s {
                case .tabs: TabsView(browser: browser, close: { sheet = nil })
                case .settings: SettingsView(sync: sync, blocker: app.blocker)
                case .history: HistoryView(close: { sheet = nil })
                case .bookmarks: BookmarksView(close: { sheet = nil })
                case .downloads: DownloadsView(center: app.downloads, close: { sheet = nil })
                }
            }
            .environmentObject(app)
            .environmentObject(sync)
            .environment(\.palette, p)
            .preferredColorScheme(app.colorScheme)
        }
        .onOpenURL { url in
            Task {
                let msg = await app.handle(url)
                if msg != nil, sheet != nil {
                    // An alert under an open sheet would never show: close the sheet first.
                    sheet = nil
                    try? await Task.sleep(nanoseconds: 600_000_000)
                }
                message = msg
                if url.scheme == "simplebrowser", msg == nil { sheet = .settings }
            }
        }
        .alert("Simple Sync", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }
}

/// Start page or web page of one tab.
struct TabContent: View {
    @ObservedObject var tab: BrowserTab
    var openSheet: (Sheet) -> Void

    @Environment(\.palette) var p

    var body: some View {
        if tab.waiting != nil && tab.webView == nil {
            // First page after start, waiting a moment for the ad blocker.
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if tab.isStart || tab.webView == nil {
            StartPage(openSheet: openSheet)
        } else if let wv = tab.webView {
            WebViewContainer(webView: wv).ignoresSafeArea(.container, edges: .top)
                .overlay {
                    if let problem = tab.loadError { errorPage(problem) }
                }
        }
    }

    private func errorPage(_ problem: String) -> some View {
        VStack(spacing: 14) {
            Text("Seite lässt sich nicht laden").font(Fonts.serif(28)).foregroundStyle(p.text)
            Text(problem).font(Fonts.ui(14)).foregroundStyle(p.text2).multilineTextAlignment(.center)
            Button("Nochmal versuchen") { tab.reload() }
                .buttonStyle(InkButtonStyle())
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(p.bg)
    }
}

/// Address bar at the bottom (thumb reach), like Safari.
struct BottomBar: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var tab: BrowserTab
    var openSheet: (Sheet) -> Void
    @Environment(\.palette) var p
    @State var text = ""
    @StateObject var suggest = SuggestModel()
    @FocusState var editing: Bool

    var body: some View {
        VStack(spacing: 8) {
            if editing, !suggest.items.isEmpty {
                SuggestionList(model: suggest) { s in
                    app.browser.open(s.url)
                    editing = false
                }
                .padding(.top, 6)
            }
            ZStack(alignment: .leading) {
                Rectangle().fill(p.border).frame(height: 1)
                if tab.isLoading {
                    Rectangle().fill(p.ink).frame(height: 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .scaleEffect(x: max(0.05, tab.progress), y: 1, anchor: .leading)
                        .animation(.easeOut(duration: 0.2), value: tab.progress)
                }
            }
            HStack(spacing: 10) {
                if !editing {
                    iconButton("chevron.left", label: "Zurück", enabled: tab.canGoBack) { tab.goBack() }
                }
                address
                if editing {
                    Button("Abbrechen") { editing = false }
                        .font(Fonts.ui(15)).foregroundStyle(p.text)
                } else {
                    tabsButton
                    menu
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
        .background(p.bunt ? AnyShapeStyle(Material.bar) : AnyShapeStyle(p.paper))
    }

    private var address: some View {
        HStack(spacing: 6) {
            if !editing, !tab.isStart {
                Image(systemName: tab.blockerOn ? "checkmark.shield" : "shield.slash")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tab.blockerOn ? p.seal : p.text3)
                    .accessibilityLabel(tab.blockerOn ? "Werbeblocker an" : "Werbeblocker aus")
            }
            TextField("Suchen oder Adresse eingeben", text: $text)
                .font(Fonts.ui(15))
                .foregroundStyle(p.text)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($editing)
                .multilineTextAlignment(editing ? .leading : .center)
                .onSubmit {
                    app.browser.go(text)
                    editing = false
                }
                .accessibilityIdentifier("address")
            if !editing, !tab.isStart {
                Button { tab.isLoading ? tab.stop() : tab.reload() } label: {
                    Image(systemName: tab.isLoading ? "xmark" : "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(p.text2)
                }
                .accessibilityLabel(tab.isLoading ? "Stopp" : "Neu laden")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(p.field, in: Capsule())
        .overlay(Capsule().stroke(p.border))
        .onAppear { text = Omnibox.display(tab.url) }
        .onChange(of: tab.url) { u in if !editing { text = Omnibox.display(u) } }
        .onChange(of: editing) { e in
            text = e ? (tab.url?.absoluteString ?? "") : Omnibox.display(tab.url)
            guard e else { suggest.clear(); return }
            // Everything selected: typing replaces the old address, like in other browsers.
            DispatchQueue.main.async {
                UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
            }
        }
        .onChange(of: text) { t in
            if editing, t != (tab.url?.absoluteString ?? "") { suggest.update(t, app: app) } else { suggest.clear() }
        }
    }

    private var tabsButton: some View {
        Button { openSheet(.tabs) } label: {
            Text("\(app.browser.tabs.count)")
                .font(Fonts.ui(13, .semibold))
                .frame(width: 26, height: 26)
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(p.text, lineWidth: 1.6))
                .foregroundStyle(p.text)
        }
        .accessibilityLabel("Tabs")
        .accessibilityIdentifier("tabs")
    }

    private var menu: some View {
        Menu {
            Button { app.browser.newTab() } label: { Label("Neuer Tab", systemImage: "plus") }
            if !tab.isStart {
                Button { app.toggleBookmark(url: tab.url, title: tab.title) } label: {
                    app.isBookmarked(tab.url)
                        ? Label("Lesezeichen entfernen", systemImage: "star.slash")
                        : Label("Lesezeichen setzen", systemImage: "star")
                }
                if app.adblockEnabled, let host = Omnibox.siteKey(tab.url) {
                    Button { app.setSiteBlocker(host, on: !tab.blockerOn) } label: {
                        tab.blockerOn
                            ? Label("Werbeblocker hier aus", systemImage: "shield.slash")
                            : Label("Werbeblocker hier an", systemImage: "checkmark.shield")
                    }
                }
                if let u = tab.url {
                    ShareLink(item: u) { Label("Teilen", systemImage: "square.and.arrow.up") }
                }
                Button { tab.find() } label: { Label("Auf der Seite suchen", systemImage: "text.magnifyingglass") }
                Button { tab.toggleDesktop() } label: {
                    tab.desktop
                        ? Label("Handy-Seite", systemImage: "iphone")
                        : Label("Desktop-Seite", systemImage: "desktopcomputer")
                }
                Button { tab.goForward() } label: { Label("Vorwärts", systemImage: "chevron.right") }
                    .disabled(!tab.canGoForward)
            }
            Divider()
            Button { openSheet(.bookmarks) } label: { Label("Lesezeichen", systemImage: "book") }
            Button { openSheet(.history) } label: { Label("Verlauf", systemImage: "clock") }
            Button { openSheet(.downloads) } label: { Label("Downloads", systemImage: "arrow.down.circle") }
            Button { openSheet(.settings) } label: { Label("Einstellungen", systemImage: "gearshape") }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 21))
                .foregroundStyle(p.text)
                .frame(width: 34, height: 34)
        }
        .accessibilityLabel("Menü")
        .accessibilityIdentifier("menu")
    }

    private func iconButton(_ name: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 19, weight: .medium))
                .frame(width: 32, height: 34)
                .foregroundStyle(enabled ? p.text : p.text3.opacity(0.5))
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}
