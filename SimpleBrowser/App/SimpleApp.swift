import SwiftUI

@main
struct SimpleApp: App {
    @StateObject private var app: AppModel
    @Environment(\.scenePhase) private var phase

    init() {
        let args = ProcessInfo.processInfo.arguments
        // UI tests start with an empty in-memory profile.
        let store = args.contains("-uitest") ? Store(db: .memory()) : Store.openDefault()
        _app = StateObject(wrappedValue: AppModel(store: store))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
        }
        .onChange(of: phase) { p in
            switch p {
            case .active:
                app.browser.becameActive()
                app.sync.pokeFocus()
            case .background:
                app.browser.saveSession()
                app.sync.flushInBackground()
            default: break
            }
        }
    }
}
