import AppKit

/// Theme switch reveal ported from Spotifast (fastframe-theme `Reveal::Band`): each window keeps a
/// snapshot of its old colours and a slanted band opens from the middle outwards over 0.42 s.
@MainActor
enum ThemeReveal {
    private static let duration: CFTimeInterval = 0.42
    /// Share of the window height the band's middle shifts right from bottom to top.
    private static let slant: CGFloat = 0.18

    /// Call right before the colour scheme changes, while windows still show the old colours.
    static func run() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for window in NSApp.windows where window.isVisible {
            guard let content = window.contentView, content.bounds.width > 0,
                  let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { continue }
            content.cacheDisplay(in: content.bounds, to: rep)
            reveal(rep.cgImage, over: content)
        }
    }

    private static func reveal(_ image: CGImage?, over content: NSView) {
        let overlay = NSView(frame: content.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.wantsLayer = true
        overlay.layer?.contents = image
        overlay.layer?.contentsGravity = .resize
        let mask = CAShapeLayer()
        mask.fillRule = .evenOdd
        mask.frame = overlay.bounds
        overlay.layer?.mask = mask
        content.addSubview(overlay, positioned: .above, relativeTo: nil)

        let (closed, open) = (path(content.bounds, progress: 0), path(content.bounds, progress: 1))
        mask.path = open
        let anim = CABasicAnimation(keyPath: "path")
        anim.fromValue = closed
        anim.toValue = open
        anim.duration = duration
        anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.65, 0, 0.35, 1) // ≈ InOutCubic
        CATransaction.begin()
        CATransaction.setCompletionBlock { overlay.removeFromSuperview() }
        mask.add(anim, forKey: "reveal")
        CATransaction.commit()
    }

    /// The whole window minus a slanted band opened `progress` (0...1) of the way past both edges.
    private static func path(_ r: CGRect, progress: CGFloat) -> CGPath {
        let lean = slant * r.height / 2
        let spread = (r.width / 2 + lean + 4) * progress
        let (top, bottom) = (r.midX + lean, r.midX - lean) // non-flipped: maxY is the top edge
        let p = CGMutablePath()
        p.addRect(r)
        p.addLines(between: [
            CGPoint(x: bottom - spread, y: r.minY), CGPoint(x: bottom + spread, y: r.minY),
            CGPoint(x: top + spread, y: r.maxY), CGPoint(x: top - spread, y: r.maxY),
        ])
        p.closeSubpath()
        return p
    }
}
