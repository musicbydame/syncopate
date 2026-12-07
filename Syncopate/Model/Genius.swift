import WebKit

/// Lyrics from a Genius page. Genius answers plain HTTP clients with 403, so the page loads in an offscreen
/// WebKit view and the lyrics are read from its DOM (section headers kept as `[Chorus]` lines).
@MainActor
enum Genius {
    enum Failure: LocalizedError {
        case noLyrics
        var errorDescription: String? { "Couldn't read lyrics from that Genius page. Copy the lyrics text and paste that instead." }
    }

    static func isLink(_ s: String) -> Bool {
        guard let host = URL(string: s.trimmingCharacters(in: .whitespacesAndNewlines))?.host else { return false }
        return host == "genius.com" || host.hasSuffix(".genius.com")
    }

    /// Search page for a master's title, minus version tags: "Song (Dame Remix) [DM v3]" → "Song".
    static func searchURL(_ title: String) -> URL {
        let q = title.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        var c = URLComponents(string: "https://genius.com/search")!
        c.queryItems = [URLQueryItem(name: "q", value: q)]
        return c.url!
    }

    private static let script = """
        Array.from(document.querySelectorAll('[data-lyrics-container]')).map(e => {
          const c = e.cloneNode(true);
          c.querySelectorAll('[data-exclude-from-selection]').forEach(x => x.remove());
          c.querySelectorAll('br').forEach(b => b.replaceWith('\\n'));
          return c.textContent;
        }).join('\\n')
        """

    static func lyrics(_ link: String) async throws -> String {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw Failure.noLyrics }
        let web = WKWebView()
        web.load(URLRequest(url: url))
        defer { web.stopLoading() }
        // The page never quite "finishes" (ads keep loading), so poll for the lyrics instead; give up after 20 s.
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(500))
            if let s = try? await web.evaluateJavaScript(script) as? String, !Lyrics.words(s).isEmpty { return s }
        }
        throw Failure.noLyrics
    }
}
