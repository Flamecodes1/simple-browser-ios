import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var sync: SyncService
    /// Observed directly so "Wird vorbereitet …" turns into the real status.
    @ObservedObject var blocker: ContentBlocker
    @Environment(\.palette) var p
    @State var name = ""

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(lead: "", word: "Einstellungen")
            ScrollView {
                VStack(spacing: 16) {
                    SyncCard(sync: sync)
                    look
                    start
                    general
                    about
                }
                .padding(16)
            }
        }
        .background(p.paper.ignoresSafeArea())
    }

    private var look: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                title("Aussehen")
                Picker("Stil", selection: binding("look", app.look)) {
                    Text("Bunt").tag("bunt")
                    Text("Schwarz-Weiß").tag("sw")
                }
                .pickerStyle(.segmented)
                Picker("Hell/Dunkel", selection: binding("theme", app.theme)) {
                    Text("Wie iPhone").tag("system")
                    Text("Hell").tag("light")
                    Text("Dunkel").tag("dark")
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private var start: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                title("Startseite")
                TextField("Dein Name für die Begrüßung", text: $name)
                    .font(Fonts.ui(15))
                    .submitLabel(.done)
                    .padding(12)
                    .background(p.field, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(p.border))
                    .onAppear { name = app.name }
                    .onChange(of: name) { n in
                        let clean = String(n.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
                        if clean != app.name { app.set("name", clean) }
                    }
                HStack {
                    Text("Schrift").font(Fonts.ui(15)).foregroundStyle(p.text)
                    Spacer()
                    Picker("Schrift", selection: binding("greetFont", app.greetFont)) {
                        ForEach(Fonts.greetings, id: \.key) { f in Text(f.name).tag(f.key) }
                    }
                    .tint(p.text2)
                }
                toggle("Spruch des Tages", nil, "quotes", app.quotes)
                toggle("Winter", "Schnee und Grüße vom 1. Dezember bis 6. Januar", "winter", app.winter)
            }
        }
    }

    private func toggle(_ label: String, _ note: String?, _ key: String, _ value: Bool) -> some View {
        Toggle(isOn: Binding(get: { value }, set: { app.set(key, $0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(Fonts.ui(15)).foregroundStyle(p.text)
                if let note { Text(note).font(Fonts.ui(12)).foregroundStyle(p.text3) }
            }
        }
        .tint(p.seal)
    }

    private var general: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                title("Browser")
                HStack {
                    Text("Suchmaschine").font(Fonts.ui(15)).foregroundStyle(p.text)
                    Spacer()
                    Picker("Suchmaschine", selection: binding("searchEngine", app.searchEngine)) {
                        ForEach(Omnibox.engines, id: \.key) { e in Text(e.name).tag(e.key) }
                    }
                    .tint(p.text2)
                }
                toggle("Suchvorschläge", "Was du tippst, geht dafür an die Suchmaschine", "suggest", app.suggest)
                toggle("Werbeblocker", blockerStatus, "adblockEnabled", app.adblockEnabled)
                toggle("Verlauf speichern", nil, "historyEnabled", app.historyEnabled)
            }
        }
    }

    private var blockerStatus: String {
        if !blocker.ready { return "Wird vorbereitet …" }
        if !blocker.failed.isEmpty { return "Teilweise aktiv (\(blocker.lists.count) von \(ContentBlocker.files.count) Listen)" }
        return "EasyList + EasyPrivacy, auf YouTube ohne Werbung"
    }

    private var about: some View {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        return Text("Simple für iPhone \(v) · keine Werbung, kein Tracking")
            .font(Fonts.ui(12)).foregroundStyle(p.text3)
            .frame(maxWidth: .infinity)
    }

    private func title(_ s: String) -> some View {
        Text(s).font(Fonts.serif(24)).foregroundStyle(p.text)
    }

    private func binding(_ key: String, _ value: String) -> Binding<String> {
        Binding(get: { value }, set: { app.set(key, $0) })
    }
}

/// Simple Sync: off → join with the PC's key (or create one) → on (shows the key).
struct SyncCard: View {
    @ObservedObject var sync: SyncService
    @Environment(\.palette) var p
    @State var input = ""
    @State var working = false
    @State var problem: String?
    @State var showKey = false
    @State var confirmOff = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                (Text("Simple ").font(Fonts.serif(24)) + Text("Sync").font(Fonts.serif(24, italic: true)))
                    .foregroundStyle(p.text)
                if sync.enabled { on } else { off }
                if let problem {
                    Text(problem).font(Fonts.ui(13)).foregroundStyle(p.danger)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sync-card")
    }

    private var off: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Lesezeichen, Verlauf, offene Tabs und Aussehen zwischen PC und iPhone abgleichen. Alles wird auf dem Gerät verschlüsselt – der Server sieht nur Zeichensalat.")
                .font(Fonts.ui(14)).foregroundStyle(p.text2)
            Text("Am PC: Einstellungen → Sync → „Einschalten“, dann „Gerät verbinden“. Den QR-Code mit der iPhone-Kamera scannen oder den Schlüssel hier eintippen:")
                .font(Fonts.ui(13)).foregroundStyle(p.text3)
            TextField("XXXXX-XXXXX-XXXXX-XXXXX-XXXXX", text: $input)
                .font(.system(size: 16, design: .monospaced))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .padding(12)
                .background(p.field, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(p.border))
                .accessibilityIdentifier("sync-key-input")
            HStack {
                Button(working ? "Verbinde …" : "Verbinden") { run { try await sync.join(input) } }
                    .buttonStyle(InkButtonStyle())
                    .disabled(working || input.count < 20)
                    .accessibilityIdentifier("sync-join")
                Spacer()
                Button("Neu anlegen") { run { _ = try await sync.create(); showKey = true } }
                    .buttonStyle(InkButtonStyle(secondary: true))
                    .disabled(working)
            }
        }
    }

    private var on: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(sync.error == nil && !sync.offline ? p.seal : p.danger).frame(width: 8, height: 8)
                Text(status).font(Fonts.ui(14)).foregroundStyle(p.text2)
            }
            if !sync.devices.isEmpty {
                Text("Verbunden mit: " + sync.devices.map(\.name).joined(separator: ", "))
                    .font(Fonts.ui(13)).foregroundStyle(p.text3)
            }
            if showKey, let k = sync.formattedKey {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Dein Schlüssel – am PC unter Simple Sync → „Schlüssel eingeben…“:")
                        .font(Fonts.ui(13)).foregroundStyle(p.text3)
                    Text(k).font(.system(size: 17, weight: .semibold, design: .monospaced)).foregroundStyle(p.text)
                        .textSelection(.enabled)
                    Button("Kopieren") { UIPasteboard.general.string = k }
                        .buttonStyle(InkButtonStyle(secondary: true))
                }
            }
            HStack {
                Button("Jetzt abgleichen") { sync.poke() }
                    .buttonStyle(InkButtonStyle())
                    .disabled(sync.busy)
                Spacer()
                Button(showKey ? "Schlüssel ausblenden" : "Schlüssel zeigen") { showKey.toggle() }
                    .buttonStyle(InkButtonStyle(secondary: true))
            }
            Button("Sync ausschalten …") { confirmOff = true }
                .font(Fonts.ui(14)).foregroundStyle(p.danger)
                .confirmationDialog("Simple Sync ausschalten?", isPresented: $confirmOff, titleVisibility: .visible) {
                    Button("Nur auf diesem iPhone") { run { try await sync.disable(forget: false) } }
                    Button("Überall und Daten am Server löschen", role: .destructive) { run { try await sync.disable(forget: true) } }
                }
        }
    }

    private var status: String {
        if sync.busy { return "Gleicht ab …" }
        if sync.offline { return "Offline – versucht es gleich wieder" }
        if let e = sync.error { return e }
        if let t = sync.lastOk {
            return "Abgeglichen " + t.formatted(.relative(presentation: .named).locale(Locale(identifier: "de_DE")))
        }
        return "Eingeschaltet"
    }

    private func run(_ body: @escaping () async throws -> Void) {
        working = true
        problem = nil
        Task {
            do { try await body(); input = "" } catch {
                problem = (error as? NetError)?.description ?? error.localizedDescription
            }
            working = false
        }
    }
}
