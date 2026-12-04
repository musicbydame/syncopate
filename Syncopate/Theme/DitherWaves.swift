import AppKit
import SwiftUI

// MARK: - Sunset Editorial Dither Wave Palettes

/// Color triad mapped directly to Dame Hub's adaptive Sunset Editorial theme tokens.
enum DitherWavePalette: Hashable {
    /// Full brand sunset: violet -> coral/magenta -> warm amber
    case sunset
    /// Audience / Instagram / Reel Intel: rose -> magenta -> soft violet
    case audience
    /// Music / Releases / Streaming: violet -> indigo -> rose
    case music
    /// Live / Shows / Show Day: coral-orange -> warm gold -> rose
    case live
    /// Business / Studio / Money: amber/gold -> warm coral -> rose
    case business

    struct RGBTriad {
        let a: (Double, Double, Double)
        let b: (Double, Double, Double)
        let c: (Double, Double, Double)
    }

    func resolvedColors(for scheme: ColorScheme) -> (Color, Color, Color) {
        switch self {
        case .sunset:
            return (
                Theme.resolve(Theme.violet, for: scheme),
                Theme.resolve(Theme.accent, for: scheme),
                Theme.resolve(Theme.live, for: scheme)
            )
        case .audience:
            return (
                Theme.resolve(Theme.audience, for: scheme),
                Theme.resolve(Theme.accent, for: scheme),
                Theme.resolve(Theme.music, for: scheme)
            )
        case .music:
            return (
                Theme.resolve(Theme.violet, for: scheme),
                Theme.resolve(Theme.music, for: scheme),
                Theme.resolve(Theme.audience, for: scheme)
            )
        case .live:
            return (
                Theme.resolve(Theme.live, for: scheme),
                Theme.resolve(Theme.business, for: scheme),
                Theme.resolve(Theme.accent, for: scheme)
            )
        case .business:
            return (
                Theme.resolve(Theme.business, for: scheme),
                Theme.resolve(Theme.live, for: scheme),
                Theme.resolve(Theme.audience, for: scheme)
            )
        }
    }

    func resolvedRGB(for scheme: ColorScheme) -> RGBTriad {
        let (ca, cb, cc) = resolvedColors(for: scheme)
        return RGBTriad(a: Self.rgb(ca), b: Self.rgb(cb), c: Self.rgb(cc))
    }

    private static func rgb(_ color: Color) -> (Double, Double, Double) {
        guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return (1, 0.4, 0.7) }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        srgb.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b))
    }

    static func from(_ accent: GlassAccent) -> DitherWavePalette {
        switch accent {
        case .violet: .music
        case .coral: .audience
        case .amber: .business
        case .steel: .sunset
        case .mint: .sunset
        }
    }
}

enum DitherWaveMode {
    /// Edge & corner dither aura with wave-lit hairline border (hero cards, panels, quadrants).
    case perimeter
    /// Full-surface sweeping dither wave (compact bars, notice strips, toasts, active pills).
    case sweep
}

// MARK: - Ordered 4x4 Bayer Dither Waves Layer

/// Renders animated 4x4 Bayer ordered dither waves natively on SwiftUI Canvas,
/// preserving Dame Hub's Light + Dark Sunset Editorial palette with zero external toolchain dependencies.
struct DitherWavesOverlay: View {
    var palette: DitherWavePalette = .sunset
    var mode: DitherWaveMode = .perimeter
    var intensity: Double = 0.72
    var cellSize: CGFloat = 3.5
    var cornerRadius: CGFloat = 4
    var speed: Double = 1.0
    var active: Bool = true

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate = Date.now

    // 4x4 Bayer ordered dithering threshold matrix normalized to [0, 1)
    private static let bayer4x4: [Double] = [
         0.0 / 16.0,  8.0 / 16.0,  2.0 / 16.0, 10.0 / 16.0,
        12.0 / 16.0,  4.0 / 16.0, 14.0 / 16.0,  6.0 / 16.0,
         3.0 / 16.0, 11.0 / 16.0,  1.0 / 16.0,  9.0 / 16.0,
        15.0 / 16.0,  7.0 / 16.0, 13.0 / 16.0,  5.0 / 16.0
    ]

    var body: some View {
        let shouldAnimate = active && !reduceMotion
        let alphaScale = colorScheme == .dark ? 0.92 : 0.62
        let triad = palette.resolvedRGB(for: colorScheme)
        let (cA, cB, cC) = palette.resolvedColors(for: colorScheme)

        SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !shouldAnimate)) { timeline in
            let t = shouldAnimate
                ? timeline.date.timeIntervalSince(startDate) * speed
                : 1.4

            Canvas(rendersAsynchronously: true) { ctx, size in
                drawWaves(
                    in: &ctx,
                    size: size,
                    t: t,
                    triad: triad,
                    colors: (cA, cB, cC),
                    alphaScale: alphaScale
                )
            }
        }
        .allowsHitTesting(false)
    }

    private func drawWaves(
        in ctx: inout GraphicsContext,
        size: CGSize,
        t: Double,
        triad: DitherWavePalette.RGBTriad,
        colors: (Color, Color, Color),
        alphaScale: Double
    ) {
        guard active, intensity > 0.001, size.width > 2, size.height > 2 else { return }

        let pitch = max(3.0, Double(cellSize))
        let dotSize = pitch * 0.68
        let dotInset = (pitch - dotSize) * 0.5
        let w = Double(size.width)
        let h = Double(size.height)
        let halfW = w * 0.5
        let halfH = h * 0.5
        let r = min(Double(cornerRadius), min(halfW, halfH))
        let minDim = min(w, h)
        let maxBandDepth: Double = mode == .perimeter ? min(max(minDim * 0.34, 24.0), 84.0) : 0.0

        let cols = Int(ceil(w / pitch))
        let rows = Int(ceil(h / pitch))

        let boundsRect = CGRect(origin: .zero, size: size)
        let clipPath = Path(roundedRect: boundsRect, cornerRadius: CGFloat(r), style: .continuous)
        ctx.clip(to: clipPath)

        // Pre-bucket into 6 quantized sunset stops so we issue only 6 GPU fill calls per frame.
        let bucketCount = 6
        var paths = Array(repeating: Path(), count: bucketCount)

        for row in 0..<rows {
            let cy = (Double(row) + 0.5) * pitch
            let dyEdge = min(cy, h - cy)
            let uvY = cy / h
            let bayerRow = (row & 3) * 4

            for col in 0..<cols {
                let cx = (Double(col) + 0.5) * pitch
                let dxEdge = min(cx, w - cx)

                if mode == .perimeter && dxEdge > maxBandDepth * 1.32 && dyEdge > maxBandDepth * 1.32 {
                    continue
                }

                let px = abs(cx - halfW) - (halfW - r)
                let py = abs(cy - halfH) - (halfH - r)
                let sdf = min(max(px, py), 0.0) + hypot(max(px, 0.0), max(py, 0.0)) - r
                if sdf > 0.5 { continue }

                let distFromEdge = max(0.0, -sdf)
                let uvX = cx / w

                let inner1 = sin(uvY * 3.8 + t * 0.85) * 1.15
                let w1 = sin(uvX * 5.2 - t * 1.45 + inner1)
                let inner2 = cos(uvX * 3.1 - t * 0.7) * 0.9
                let w2 = cos(uvY * 4.6 + t * 1.10 - uvX * 2.4 + inner2)
                let diag = (uvX * 0.75 + uvY * 0.65) * 7.5 - t * 1.85
                let w3 = sin(diag)
                var wave = (w1 * 0.45 + w2 * 0.35 + w3 * 0.20) * 0.5 + 0.5

                let spatial: Double
                if mode == .perimeter {
                    let dynamicDepth = maxBandDepth * (0.45 + 0.85 * wave)
                    if distFromEdge > dynamicDepth { continue }
                    let edgeFalloff = 1.0 - smoothstep(0.0, dynamicDepth, distFromEdge)
                    let cornerNorm = hypot((uvX - 0.5) * 2.0, (uvY - 0.5) * 2.0) * 0.72
                    let cornerBoost = smoothstep(0.35, 1.0, cornerNorm) * 0.35
                    let rimBoost = (1.0 - smoothstep(0.0, 10.0, distFromEdge)) * 0.35
                    spatial = min(1.0, edgeFalloff * 0.85 + cornerBoost * edgeFalloff + rimBoost)
                } else {
                    let sweepInner = sin(uvY * 5.0 - t * 1.1) * 0.85
                    let sweep = sin(uvX * 6.4 - t * 2.1 + sweepInner) * 0.5 + 0.5
                    wave = wave * 0.45 + sweep * 0.55
                    let edgeLift = (1.0 - smoothstep(0.0, minDim * 0.35, distFromEdge)) * 0.22
                    spatial = min(1.0, 0.32 + 0.62 * wave + edgeLift)
                }

                let density = min(1.0, max(0.0, spatial * (0.28 + 0.88 * wave) * intensity))
                let threshold = Self.bayer4x4[bayerRow + (col & 3)]
                guard density >= threshold else { continue }

                let phaseRaw = uvX * 0.65 + uvY * 0.35 + sin(t * 0.55 + uvX * 2.4) * 0.18 + wave * 0.28
                let phase = phaseRaw - floor(phaseRaw)
                let bucket = min(bucketCount - 1, max(0, Int(phase * Double(bucketCount))))

                let rect = CGRect(
                    x: Double(col) * pitch + dotInset,
                    y: Double(row) * pitch + dotInset,
                    width: dotSize,
                    height: dotSize
                )
                paths[bucket].addRect(rect)
            }
        }

        for i in 0..<bucketCount {
            guard !paths[i].isEmpty else { continue }
            let p = (Double(i) + 0.5) / Double(bucketCount)
            let rr: Double
            let gg: Double
            let bb: Double
            if p < 0.5 {
                let k = p * 2.0
                rr = triad.a.0 + (triad.b.0 - triad.a.0) * k
                gg = triad.a.1 + (triad.b.1 - triad.a.1) * k
                bb = triad.a.2 + (triad.b.2 - triad.a.2) * k
            } else {
                let k = (p - 0.5) * 2.0
                rr = triad.b.0 + (triad.c.0 - triad.b.0) * k
                gg = triad.b.1 + (triad.c.1 - triad.b.1) * k
                bb = triad.b.2 + (triad.c.2 - triad.b.2) * k
            }
            let opacity = alphaScale * (0.72 + 0.28 * intensity)
            let color = Color(.sRGB, red: rr, green: gg, blue: bb, opacity: opacity)
            ctx.fill(paths[i], with: .color(color))
        }

        let (cA, cB, cC) = colors
        let borderGrad = GraphicsContext.Shading.linearGradient(
            Gradient(colors: [
                cA.opacity(alphaScale * 0.55 * intensity),
                cB.opacity(alphaScale * 0.72 * intensity),
                cC.opacity(alphaScale * 0.55 * intensity)
            ]),
            startPoint: CGPoint(x: size.width * (0.2 + 0.25 * sin(t * 0.6)), y: 0),
            endPoint: CGPoint(x: size.width * (0.8 - 0.25 * cos(t * 0.6)), y: size.height)
        )
        ctx.stroke(clipPath, with: borderGrad, lineWidth: 1)
    }

    @inline(__always)
    private func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        let denom = max(edge1 - edge0, 0.0001)
        let u = min(max((x - edge0) / denom, 0.0), 1.0)
        return u * u * (3.0 - 2.0 * u)
    }
}

// MARK: - Dithered Status Badge (dot-matrix icon emblem)

/// Crisp 7x7 dot-matrix badge (checkmark, live pulse, or spark) matching the dither card aesthetic.
struct DitherStatusBadge: View {
    enum Glyph { case check, live, spark }
    var glyph: Glyph = .check
    var palette: DitherWavePalette = .sunset
    var size: CGFloat = 22

    @Environment(\.colorScheme) private var colorScheme

    private var pattern: [[Int]] {
        switch glyph {
        case .check:
            return [
                [0, 1, 1, 1, 1, 1, 0],
                [1, 1, 1, 1, 1, 1, 1],
                [1, 1, 1, 1, 1, 0, 1],
                [1, 1, 1, 1, 0, 1, 1],
                [1, 0, 1, 0, 1, 1, 1],
                [1, 1, 0, 1, 1, 1, 1],
                [0, 1, 1, 1, 1, 1, 0],
            ]
        case .live:
            return [
                [0, 0, 1, 1, 1, 0, 0],
                [0, 1, 0, 1, 0, 1, 0],
                [1, 0, 1, 1, 1, 0, 1],
                [1, 1, 1, 1, 1, 1, 1],
                [1, 0, 1, 1, 1, 0, 1],
                [0, 1, 0, 1, 0, 1, 0],
                [0, 0, 1, 1, 1, 0, 0],
            ]
        case .spark:
            return [
                [0, 0, 0, 1, 0, 0, 0],
                [0, 0, 1, 1, 1, 0, 0],
                [0, 1, 1, 1, 1, 1, 0],
                [1, 1, 1, 1, 1, 1, 1],
                [0, 1, 1, 1, 1, 1, 0],
                [0, 0, 1, 1, 1, 0, 0],
                [0, 0, 0, 1, 0, 0, 0],
            ]
        }
    }

    var body: some View {
        let (cA, cB, _) = palette.resolvedColors(for: colorScheme)
        Canvas { ctx, sz in
            let grid = pattern
            let rows = grid.count
            let cols = grid[0].count
            let step = min(sz.width / CGFloat(cols), sz.height / CGFloat(rows))
            let dot = step * 0.72
            for r in 0..<rows {
                for c in 0..<cols {
                    guard grid[r][c] == 1 else { continue }
                    let rect = CGRect(
                        x: CGFloat(c) * step + (step - dot) * 0.5,
                        y: CGFloat(r) * step + (step - dot) * 0.5,
                        width: dot,
                        height: dot
                    )
                    let t = Double(r + c) / Double(rows + cols - 2)
                    let fill = t < 0.5 ? cA : cB
                    ctx.fill(Path(rect), with: .color(fill.opacity(colorScheme == .dark ? 0.95 : 0.85)))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - View Modifiers

struct DitherWaveModifier: ViewModifier {
    var palette: DitherWavePalette
    var mode: DitherWaveMode
    var intensity: Double
    var cellSize: CGFloat
    var cornerRadius: CGFloat
    var speed: Double
    var hoverOnly: Bool

    @State private var isHovered = false

    func body(content: Content) -> some View {
        let isActive = hoverOnly ? isHovered : true
        content
            .overlay {
                if isActive {
                    DitherWavesOverlay(
                        palette: palette,
                        mode: mode,
                        intensity: intensity,
                        cellSize: cellSize,
                        cornerRadius: cornerRadius,
                        speed: speed,
                        active: isActive
                    )
                    .transition(.opacity.animation(Theme.Motion.short))
                }
            }
            .onHover { h in
                guard hoverOnly, !ScrollActivity.isScrolling else { return }
                isHovered = h
            }
    }
}

extension View {
    /// Adds animated Sunset Editorial Bayer Dither Waves to any card, strip, or surface.
    func ditherWaves(
        palette: DitherWavePalette = .sunset,
        mode: DitherWaveMode = .perimeter,
        intensity: Double = 0.72,
        cellSize: CGFloat = 3.5,
        cornerRadius: CGFloat = 4,
        speed: Double = 1.0,
        hoverOnly: Bool = false
    ) -> some View {
        modifier(DitherWaveModifier(
            palette: palette,
            mode: mode,
            intensity: intensity,
            cellSize: cellSize,
            cornerRadius: cornerRadius,
            speed: speed,
            hoverOnly: hoverOnly
        ))
    }
}
