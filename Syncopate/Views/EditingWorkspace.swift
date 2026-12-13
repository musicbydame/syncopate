import SwiftUI

/// Keep the inspector full-height while the divider reallocates space between footage and tracks.
struct EditingWorkspace<Media: View, Stage: View, Tools: View, Tracks: View>: View {
    let railOpen: Bool
    let inspectorOpen: Bool
    @ViewBuilder var media: () -> Media
    @ViewBuilder var stage: () -> Stage
    @ViewBuilder var tools: () -> Tools
    @ViewBuilder var tracks: () -> Tracks
    @AppStorage("workspaceTimelineHeight") private var savedHeight = 0.0
    var defaultHeight = 236.0
    @GestureState private var drag: CGFloat = 0
    @State private var hovering = false

    var body: some View {
        GeometryReader { geometry in
            let maximum = max(184, geometry.size.height - 326)
            let base = min(maximum, max(184, savedHeight > 0 ? savedHeight : defaultHeight))
            let height = min(maximum, max(184, base - drag))
            HStack(spacing: 4) {
                VStack(spacing: 0) {
                    HStack(spacing: 4) {
                        if railOpen {
                            media().frame(width: geometry.size.width < 1320 ? 244 : 274)
                                .transition(.move(edge: .leading).combined(with: .opacity))
                        }
                        stage()
                    }
                    .frame(maxHeight: .infinity)
                    Rectangle()
                        .fill(hovering || drag != 0 ? Theme.accent : Theme.muted.opacity(0.55))
                        .frame(width: hovering ? 76 : 54, height: 2)
                        .animation(Theme.Motion.micro, value: hovering)
                        .frame(maxWidth: .infinity).frame(height: 12)
                        .contentShape(Rectangle())
                        .onHover { hovering = $0 }
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .updating($drag) { value, state, _ in state = value.translation.height }
                            .onEnded { savedHeight = min(maximum, max(184, base - $0.translation.height)) })
                        .onTapGesture(count: 2) { withAnimation(Theme.Motion.short) { savedHeight = 0 } }
                        .help("Drag to resize the timeline. Double-click to reset.")
                        .accessibilityLabel("Timeline height")
                        .accessibilityValue("\(Int(height)) points")
                        .accessibilityAdjustableAction { direction in
                            savedHeight = min(maximum, max(184, base + (direction == .increment ? 24 : -24)))
                        }
                    tracks().frame(height: height)
                }
                if inspectorOpen {
                    tools().frame(width: geometry.size.width < 1320 ? 346 : 366)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
    }
}
