import SwiftUI

/// Draws the caption line at `time` in the 9:16 frame. Every style is a pure function of time (no
/// SwiftUI implicit animation), so scrubbing, looping and a frame-by-frame export all see the same frame.
/// Motion rules: transform, opacity and blur only; ease-out curves that never pass their mark (no
/// bounce); entries 120–600 ms, exits a quick 120 ms fade.
struct CaptionOverlay: View {
    var lines: [CaptionLine]
    var style: CaptionStyle
    var position: CaptionPosition = .lower
    var size: Double = 1
    var time: Double

    var body: some View {
        GeometryReader { g in
            let s = g.size.width / 1080 * size
            if let (line, exit) = Captions.active(in: lines, style: style, at: time) {
                CaptionLineView(line: line, style: style, t: time, s: s)
                    .frame(width: g.size.width * 0.84, alignment: style == .stack ? .leading : .center)
                    .compositingGroup()
                    .shadow(color: .black.opacity(0.35), radius: 14 * s, y: 2 * s)
                    .opacity(exit)
                    .position(x: g.size.width / 2, y: g.size.height / 1920 * position.y)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Opening 0–3 s scroll-stopping hook banner in the upper safe zone; pure function of time for preview/export parity.
struct HookBannerOverlay: View {
    var text: String
    var trimIn: Double
    var time: Double

    static func opacity(trimIn: Double, at time: Double) -> Double {
        let elapsed = time - trimIn
        guard elapsed >= -0.02, elapsed <= 3.2 else { return 0 }
        // Immediately visible at frame 0 (paused Preview & social cover frame), fading out cleanly after 2.95 s.
        return elapsed > 2.95 ? clamp((3.2 - elapsed) / 0.25) : 1.0
    }

    var body: some View {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let alpha = clean.isEmpty ? 0 : Self.opacity(trimIn: trimIn, at: time)
        GeometryReader { g in
            if alpha > 0.005 {
                let s = g.size.width / 1080
                Text(clean)
                    .font(.system(size: 62 * s, weight: .bold).width(.condensed))
                    .foregroundStyle(Color(white: 0.06))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 34 * s)
                    .padding(.vertical, 20 * s)
                    .background(RoundedRectangle(cornerRadius: 14 * s, style: .continuous).fill(.white.opacity(0.96)))
                    .shadow(color: .black.opacity(0.35), radius: 18 * s, y: 6 * s)
                    .frame(maxWidth: g.size.width * 0.82)
                    .opacity(alpha)
                    .position(x: g.size.width / 2, y: g.size.height / 1920 * 380)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Animated Track ID lower-third card (artist, track title, optional label badge) inside the IG/TikTok safe zone.
struct TrackIDOverlay: View {
    var card: TrackIDCard
    var trimIn: Double
    var time: Double

    var body: some View {
        let start = card.startTime ?? (trimIn + 0.4)
        let vis = card.hasContent ? TrackIDCard.visibility(at: time, start: start, duration: card.duration) : (opacity: 0.0, slide: 1.0)
        GeometryReader { g in
            if vis.opacity > 0.005 {
                let s = g.size.width / 1080
                // Fixed high-contrast sRGB accent so preview and ImageRenderer export match identically across Light/Dark Mode.
                let cardAccent = Color(red: 0.47, green: 0.74, blue: 1.0)
                let cleanTitle = card.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanArtist = card.artist.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanLabel = card.label.trimmingCharacters(in: .whitespacesAndNewlines)
                HStack(spacing: 18 * s) {
                    RoundedRectangle(cornerRadius: 2 * s)
                        .fill(cardAccent)
                        .frame(width: 6 * s)
                    VStack(alignment: .leading, spacing: 6 * s) {
                        HStack(spacing: 10 * s) {
                            Text("TRACK ID")
                                .font(.system(size: 20 * s, weight: .bold, design: .monospaced))
                                .tracking(1.6 * s)
                                .foregroundStyle(cardAccent)
                            if !cleanLabel.isEmpty {
                                Text(cleanLabel.uppercased())
                                    .font(.system(size: 19 * s, weight: .semibold, design: .monospaced))
                                    .tracking(1.1 * s)
                                    .foregroundStyle(.white.opacity(0.75))
                            }
                        }
                        if !cleanTitle.isEmpty {
                            Text(cleanTitle)
                                .font(Theme.Fonts.medium(42 * s))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        if !cleanArtist.isEmpty {
                            Text(cleanArtist)
                                .font(Theme.Fonts.body(30 * s))
                                .foregroundStyle(.white.opacity(0.82))
                                .lineLimit(1)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 26 * s)
                .padding(.vertical, 20 * s)
                .background(RoundedRectangle(cornerRadius: 12 * s, style: .continuous).fill(Color.black.opacity(0.76)))
                .overlay(RoundedRectangle(cornerRadius: 12 * s, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 1.5 * s))
                .shadow(color: .black.opacity(0.45), radius: 18 * s, y: 8 * s)
                .frame(maxWidth: g.size.width * 0.78, alignment: .leading)
                .offset(x: -CGFloat(vis.slide) * 48 * s)
                .opacity(vis.opacity)
                // Positioned cleanly above default lower captions (1290), IG/TikTok bottom chrome, and clear of right actions.
                .position(x: g.size.width * 0.44, y: g.size.height / 1920 * 1070)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Subtle persistent corner brand watermark inside the 9:16 safe zone.
struct WatermarkOverlay: View {
    var watermark: BrandWatermark

    var body: some View {
        let handle = watermark.handle.trimmingCharacters(in: .whitespacesAndNewlines)
        GeometryReader { g in
            if watermark.enabled && !handle.isEmpty {
                let s = g.size.width / 1080
                let leadingPad = 54 * s
                // Pull bottom-right inward to clear Instagram (x >= 950) & TikTok (x >= 930) right-side action buttons.
                let trailingPad = (watermark.corner == .bottomRight ? 172 : 54) * s
                let topY = g.size.height / 1920 * 246
                let bottomY = g.size.height / 1920 * 1385
                let isLeading = watermark.corner == .topLeft || watermark.corner == .bottomLeft
                let isTop = watermark.corner == .topLeft || watermark.corner == .topRight
                Text(handle)
                    .font(.system(size: 30 * s, weight: .semibold, design: .monospaced))
                    .tracking(0.8 * s)
                    .foregroundStyle(.white.opacity(min(max(watermark.opacity, 0.15), 1.0)))
                    .shadow(color: .black.opacity(0.65), radius: 8 * s, y: 2 * s)
                    .padding(.leading, leadingPad)
                    .padding(.trailing, trailingPad)
                    .frame(width: g.size.width, alignment: isLeading ? .leading : .trailing)
                    .position(x: g.size.width / 2, y: isTop ? topY : bottomY)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: Curves

private func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
/// ≈ cubic-bezier(.22, 1, .36, 1): fast start, long settle, never overshoots.
private func easeOut(_ x: Double) -> Double { 1 - pow(1 - clamp(x), 4) }
private func progress(_ t: Double, from start: Double, over d: Double) -> Double { clamp((t - start) / d) }

private struct CaptionLineView: View {
    var line: CaptionLine
    var style: CaptionStyle
    var t: Double
    var s: CGFloat

    private var words: [(text: String, w: CaptionWord)] {
        line.words.map { (Captions.display($0.text, uppercase: style.uppercase), $0) }
    }
    /// Index of the word being sung (the last one that has started).
    private var current: Int { max(0, line.words.lastIndex { $0.start <= t } ?? 0) }

    // Three faces: a heavy condensed grotesk for impact, the house grotesk for editorial, mono for Type.
    private func heavy(_ px: CGFloat) -> Font { .system(size: px * s, weight: .heavy).width(.condensed) }
    private func house(_ px: CGFloat) -> Font { Theme.Fonts.medium(px * s) }

    var body: some View {
        switch style {
        case .rise: rise
        case .light: light
        case .punch: punch
        case .wipe: wipe
        case .cut: cut
        case .focus: focus
        case .track: track
        case .slide: slide
        case .marker: marker
        case .stack: stack
        case .type: type
        case .editorial: editorial
        }
    }

    private func row<C: View>(spacing: CGFloat = 0.26, size px: CGFloat, @ViewBuilder _ item: @escaping (Int) -> C) -> some View {
        HStack(spacing: spacing * px * s) { ForEach(words.indices, id: \.self, content: item) }
            .lineLimit(1).minimumScaleFactor(0.45)
    }

    // Each word rises out of its own mask, 520 ms, the moment it is sung.
    private var rise: some View {
        row(size: 92) { i in
            let e = easeOut(progress(t, from: words[i].w.start, over: 0.52))
            Text(words[i].text).font(house(92)).tracking(0.01 * 92 * s)
                .foregroundStyle(.white)
                .offset(y: (1 - e) * 112 * s)
                .opacity(t >= words[i].w.start ? 1 : 0)
                .padding(.vertical, 10 * s)
                .clipped()
        }
    }

    // Whole line in 42% white; each word lights to full white over 140 ms.
    private var light: some View {
        words.indices.reduce(Text("")) { acc, i in
            let p = progress(t, from: words[i].w.start, over: 0.14)
            return acc + Text((i > 0 ? " " : "") + words[i].text).foregroundColor(.white.opacity(0.42 + 0.58 * p))
        }
        .font(heavy(96)).tracking(0.01 * 96 * s)
        .multilineTextAlignment(.center)
        .opacity(easeOut(progress(t, from: line.start, over: 0.18)))
    }

    // One word at a time, settling from 108% scale in 160 ms (no overshoot).
    private var punch: some View {
        let w = words[current]
        let e = easeOut(progress(t, from: w.w.start, over: 0.16))
        return Text(w.text).font(heavy(150)).foregroundStyle(.white)
            .lineLimit(1).minimumScaleFactor(0.5)
            .scaleEffect(1.08 - 0.08 * e)
            .opacity(clamp(0.15 + (t - w.w.start) / 0.05))
    }

    // A feathered edge wipes the line left to right, travelling through each word as it is sung.
    private var wipe: some View {
        let chars = words.map { Double($0.text.count + 1) }
        let total = max(chars.reduce(0, +), 1)
        let done = words.indices.reduce(0.0) { acc, i in
            let w = words[i].w
            return acc + chars[i] * clamp((t - w.start) / max(0.12, min(w.end - w.start, 0.5)))
        }
        let frac = done / total
        return Text(words.map(\.text).joined(separator: " ")).font(heavy(96)).tracking(0.01 * 96 * s)
            .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.45)
            .mask {
                // The soft edge runs 14% past the end so the last letters land fully opaque.
                let f = 0.14, edge = frac * (1 + f)
                LinearGradient(stops: [.init(color: .black, location: min(1, max(0, edge - f))),
                                       .init(color: .clear, location: min(1, max(0.0001, edge)))],
                               startPoint: .leading, endPoint: .trailing)
            }
    }

    // One word at a time on hard cuts. Wide tracking, the house face, nothing eased.
    private var cut: some View {
        Text(words[current].text).font(house(104)).tracking(0.08 * 104 * s)
            .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5)
    }

    // Words pull out of a 14 px blur over 340 ms.
    private var focus: some View {
        row(size: 92) { i in
            let e = easeOut(progress(t, from: words[i].w.start, over: 0.34))
            Text(words[i].text).font(house(92)).foregroundStyle(.white)
                .blur(radius: (1 - e) * 14 * s)
                .opacity(e)
        }
    }

    // The line arrives whole, letter spacing closing from 0.4 em to 0.02 em over 700 ms.
    private var track: some View {
        let e = easeOut(progress(t, from: line.start, over: 0.7))
        return Text(words.map(\.text).joined(separator: " ")).font(heavy(92))
            .tracking((0.02 + 0.38 * (1 - e)) * 92 * s)
            .foregroundStyle(.white).multilineTextAlignment(.center)
            .opacity(easeOut(progress(t, from: line.start, over: 0.3)))
    }

    // Words slide 0.35 em in from the right as they are sung, 300 ms.
    private var slide: some View {
        row(size: 92) { i in
            let e = easeOut(progress(t, from: words[i].w.start, over: 0.3))
            Text(words[i].text).font(heavy(92)).foregroundStyle(.white)
                .offset(x: (1 - e) * 0.35 * 92 * s)
                .opacity(e)
        }
    }

    // The sung word sits on a white block (ink text); the block fades across in 90 ms.
    private var marker: some View {
        row(spacing: 0.12, size: 84) { i in
            let on = i == current && t < line.end + 0.05
            let p = on ? progress(t, from: words[i].w.start, over: 0.09) : 0
            Text(words[i].text).font(house(84)).tracking(0.01 * 84 * s)
                .foregroundStyle(Color(white: 1 - p * 0.94))
                .padding(.horizontal, 14 * s).padding(.vertical, 4 * s)
                .background(RoundedRectangle(cornerRadius: 6 * s, style: .continuous).fill(.white.opacity(p)))
        }
        .opacity(easeOut(progress(t, from: line.start, over: 0.16)))
    }

    // Words build up the left edge, one per row, each rising 0.2 em into place.
    private var stack: some View {
        VStack(alignment: .leading, spacing: -0.12 * 120 * s) {
            ForEach(words.indices, id: \.self) { i in
                let e = easeOut(progress(t, from: words[i].w.start, over: 0.26))
                Text(words[i].text).font(heavy(120)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .offset(y: (1 - e) * 0.2 * 120 * s)
                    .opacity(e)
            }
        }
    }

    // Monospaced letters typed at 30 per second from each word's start; a block cursor while typing.
    private var type: some View {
        var out = ""
        var typing = false
        for (i, w) in words.enumerated() where t >= w.w.start {
            let n = min(w.text.count, Int((t - w.w.start) * 30) + 1)
            out += (i > 0 ? " " : "") + w.text.prefix(n)
            typing = n < w.text.count || i == current && t < line.end
        }
        return HStack(spacing: 4 * s) {
            Text(out).font(.system(size: 72 * s, weight: .semibold, design: .monospaced)).foregroundStyle(.white)
            Rectangle().fill(.white).frame(width: 0.55 * 72 * s, height: 0.8 * 72 * s).opacity(typing ? 1 : 0)
        }
        .lineLimit(1).minimumScaleFactor(0.45)
    }

    // The one sentence-case style: house face, line fades up 10 px over 450 ms, punctuation kept.
    private var editorial: some View {
        let e = easeOut(progress(t, from: line.start, over: 0.45))
        return Text(words.map(\.text).joined(separator: " ")).font(Theme.Fonts.body(80 * s))
            .foregroundStyle(.white).multilineTextAlignment(.center)
            .offset(y: (1 - e) * 10 * s)
            .opacity(e)
    }
}
