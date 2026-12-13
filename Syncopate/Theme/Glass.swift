import SwiftUI

extension View {
    func editorPanel() -> some View {
        background(Theme.surface)
            .clipped()
            .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
    }

    /// Keep playback controls below the image at every canvas aspect ratio.
    func transportBar() -> some View {
        frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(Theme.surface)
            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}
