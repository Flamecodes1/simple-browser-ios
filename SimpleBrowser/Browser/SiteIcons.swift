import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import WebKit

/// Sharp site icons for tiles, tabs and suggestions (same idea as the PC, `siteicons.rs`): while
/// the user is on a page, the page is asked for its best icon. That one file is fetched once per
/// host from the site itself (no cookies), scaled down and stored, so tiles work offline.
/// Deleting the history deletes the icons too.
@MainActor
final class SiteIcons: ObservableObject {
    /// Bumped when an icon arrived or all were deleted.
    @Published private(set) var revision = 0

    private let store: Store
    private var cache: [String: UIImage?] = [:]
    private var tried: Set<String> = []

    /// A stored icon is fetched again after 30 days.
    static let refreshAfter: Int64 = 30 * 86_400
    nonisolated static let maxDownload = 512 * 1024
    nonisolated static let maxStored = 96 * 1024
    /// Tiles show icons at up to 40 pt, so 120 px on the sharpest screens.
    nonisolated static let side = 120

    private nonisolated static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpShouldSetCookies = false
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }()

    init(store: Store) { self.store = store }

    func image(for url: String) -> UIImage? {
        guard let host = Omnibox.siteKey(URL(string: url)) else { return nil }
        if let known = cache[host] { return known }
        let img = store.siteIcon(host).flatMap { UIImage(data: $0.png) }
        cache[host] = .some(img)
        return img
    }

    func forgetAll() {
        cache = [:]
        tried = []
        revision += 1
    }

    /// Asks a finished page for its icon, once per host and app start, and only when the stored
    /// one is missing or old.
    func pageLoaded(_ webView: WKWebView) {
        guard let page = webView.url, page.scheme == "https", let host = Omnibox.siteKey(page), !tried.contains(host) else { return }
        if let old = store.siteIcon(host), unixNow() - old.at < Self.refreshAfter { return }
        tried.insert(host)
        Task {
            let found = (try? await webView.evaluateJavaScript(Self.bestIconScript)) as? String ?? ""
            guard let icon = URL(string: found.isEmpty ? "/favicon.ico" : found, relativeTo: page)?.absoluteURL,
                  icon.scheme == "https", let png = await Self.fetch(icon) else { return }
            // The history may have been cleared meanwhile: then the host is not in `tried` any more.
            guard tried.contains(host) else { return }
            store.putSiteIcon(host, png)
            cache[host] = .some(UIImage(data: png))
            revision += 1
        }
    }

    private nonisolated static func fetch(_ url: URL) async -> Data? {
        guard let (data, resp) = try? await session.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200, data.count <= maxDownload else { return nil }
        return shrink(data)
    }

    /// Any picture ImageIO can read (PNG, JPEG, WebP, ICO …) as a small PNG.
    nonisolated static func shrink(_ data: Data) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // An .ico holds several sizes: take the biggest.
        var best = 0, bestWidth = 0
        for i in 0..<CGImageSourceGetCount(src) {
            let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
            let width = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            if width > bestWidth { best = i; bestWidth = width }
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        guard bestWidth > 0, let img = CGImageSourceCreateThumbnailAtIndex(src, best, opts as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, img, nil)
        guard CGImageDestinationFinalize(dst), out.length <= maxStored else { return nil }
        return out as Data
    }

    /// Best icon link of the page, "" when it names none. No SVG: iOS cannot decode it here.
    static let bestIconScript = """
    (() => { try {
      const out = [];
      for (const l of document.querySelectorAll('link[rel~="icon"], link[rel~="apple-touch-icon"], link[rel~="apple-touch-icon-precomposed"]')) {
        if (!l.href || !l.href.startsWith('https://')) continue;
        if ((l.type || '').includes('svg') || /\\.svg(\\?|#|$)/i.test(l.href)) continue;
        let n = 0;
        for (const s of (l.getAttribute('sizes') || '').split(/\\s+/)) n = Math.max(n, parseInt(s, 10) || 0);
        if ((l.rel || '').toLowerCase().includes('apple-touch') && !n) n = 100;
        out.push({ h: l.href, n: n > 256 ? 90 : n });
      }
      out.sort((a, b) => b.n - a.n);
      return out.length ? out[0].h : '';
    } catch (_) { return ''; } })()
    """
}
