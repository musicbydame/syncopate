import WebKit

/// Lyrics from a Genius page. Genius answers plain HTTP clients with 403, so the page loads in an offscreen
/// WebKit view and the lyrics are read from its DOM (section headers kept as `[Chorus]` lines).
@MainActor
enum Genius {
    enum Failure: LocalizedError {
        case noLyrics
        case unreachable(String)
        var errorDescription: String? {
            switch self {
            case .noLyrics: "Couldn't read lyrics from that Genius page. Copy the lyrics text and paste that instead."
            case .unreachable(let msg): "Couldn't load Genius (\(msg)). Check your connection or paste the lyrics text instead."
            }
        }
    }

    /// Normalizes a pasted Genius URL (accepts scheme-less `genius.com/...`, `www.genius.com/...`, mixed case).
    static func normalizedURL(_ s: String) -> URL? {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(),
              host == "genius.com" || host.hasSuffix(".genius.com") else { return nil }
        return url
    }

    static func isLink(_ s: String) -> Bool {
        normalizedURL(s) != nil
    }

    /// Search page for a master's title, minus version tags: "Song (Dame Remix) [DM v3]" → "Song".
    static func searchURL(_ title: String) -> URL {
        let q = title
            .replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var c = URLComponents(string: "https://genius.com/search")!
        c.queryItems = [URLQueryItem(name: "q", value: q)]
        return c.url!
    }

    private static let script = """
        (() => {
          const nodes = Array.from(document.querySelectorAll('[data-lyrics-container]'));
          if (!nodes.length) return '';
          return nodes.map(e => {
            const c = e.cloneNode(true);
            c.querySelectorAll('[data-exclude-from-selection], script, style, button').forEach(x => x.remove());
            c.querySelectorAll('br').forEach(b => b.replaceWith('\\n'));
            c.querySelectorAll('div, p, h1, h2, h3').forEach(el => {
              if (el.lastChild && el.lastChild.nodeName !== 'BR') el.append('\\n');
            });
            return c.textContent || '';
          }).join('\\n');
        })()
        """

    private static let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    private final class NavDelegate: NSObject, WKNavigationDelegate {
        var failed: Error?
        var httpError: Int?

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorCancelled { return }
            failed = error
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            if navigationResponse.isForMainFrame,
               let http = navigationResponse.response as? HTTPURLResponse,
               http.statusCode >= 400 {
                httpError = http.statusCode
            }
            return .allow
        }
    }

    static func lyrics(_ link: String) async throws -> String {
        guard let url = normalizedURL(link) else { throw Failure.noLyrics }
        let cfg = WKWebViewConfiguration()
        // Prevent embedded video/audio ads on Genius pages from playing out loud in the background.
        cfg.mediaTypesRequiringUserActionForPlayback = .all
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 900), configuration: cfg)
        web.customUserAgent = safariUA
        let nav = NavDelegate()
        web.navigationDelegate = nav
        web.load(URLRequest(url: url))
        defer {
            web.navigationDelegate = nil
            web.stopLoading()
        }
        // The page never quite "finishes" (ads keep loading), so poll for the lyrics instead; give up after 20 s.
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(500))
            if let err = nav.failed { throw Failure.unreachable(err.localizedDescription) }
            if let code = nav.httpError {
                throw code == 404 ? Failure.noLyrics : Failure.unreachable("HTTP \(code)")
            }
            if let s = try? await web.evaluateJavaScript(script) as? String, !Lyrics.words(s).isEmpty {
                return s.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        throw Failure.noLyrics
    }
}
