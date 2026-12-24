import Foundation
import WebKit

/// Scripts injected into every tab before page scripts run (same as the PC).
enum Scripts {
    /// GPC + Do Not Track for scripts (WKWebView cannot add the Sec-GPC header to every request).
    static let privacy = """
    (() => {
      try {
        const define = (obj, key, value) => Object.defineProperty(obj, key, { get: () => value, configurable: true });
        define(Navigator.prototype, 'globalPrivacyControl', true);
        define(Navigator.prototype, 'doNotTrack', '1');
      } catch (_) {}
    })();
    """

    /// YouTube ad removal (copied from the PC's youtube.rs, runs only on youtube.com).
    /// Read once, not again for every tab.
    static let youtube: String = {
        guard let url = Bundle.main.url(forResource: "youtube", withExtension: "js"),
              let s = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return s
    }()

    @MainActor static let all: [WKUserScript] = [
        WKUserScript(source: privacy, injectionTime: .atDocumentStart, forMainFrameOnly: false),
        WKUserScript(source: youtube, injectionTime: .atDocumentStart, forMainFrameOnly: false),
    ]
}
