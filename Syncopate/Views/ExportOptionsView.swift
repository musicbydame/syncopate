import AppKit
import SwiftUI

/// Export button + options popover, shared by the reel and Editor windows. The last settings are remembered.
struct ExportButton: View {
    var progress: Double?
    var disabled: Bool
    var duration: Double
    var landscape = false
    /// Renders with the chosen settings and returns the file to reveal.
    var run: (ExportSettings) async throws -> URL

    @State private var open = false
    @State private var settings = ExportSettings.saved
    @State private var error: String?

    var body: some View {
        GlassOrbButton(title: progress.map { "Exporting \(Int($0 * 100))%" } ?? "Export",
                       systemImage: "square.and.arrow.up", primary: true, disabled: disabled || progress != nil) { open = true }
            .keyboardShortcut("e", modifiers: .command)
            .help("Export (⌘E)")
            .popover(isPresented: $open, arrowEdge: .bottom) { options }
            .alert("Export failed", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("Retry") { export() }
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelHead("Export") { GlassChip(landscape ? "16:9" : "9:16", tone: .violet) }
            Divider()
            row("Resolution") {
                Picker("", selection: $settings.resolution) {
                    ForEach(ExportSettings.resolutions, id: \.0) { Text($0.1).tag($0.0) }
                }
            }
            row("Frame rate") {
                Picker("", selection: $settings.fps) {
                    ForEach(ExportSettings.rates, id: \.self) { Text("\($0) fps").tag($0) }
                }
            }
            row("Codec") {
                Picker("", selection: $settings.codec) {
                    ForEach(ExportSettings.Codec.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            if settings.codec != .prores {
                row("Quality") {
                    Picker("", selection: $settings.quality) {
                        ForEach(ExportSettings.Quality.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            let size = settings.size(landscape: landscape)
            Text("\(Int(size.width))×\(Int(size.height)) · \(settings.bitrate.map { "\($0 / 1_000_000) Mbps · " } ?? "")≈ \(ByteCountFormatter.string(fromByteCount: Int64(settings.estimatedBytes(duration: duration)), countStyle: .file))")
                .font(Theme.Fonts.mono(11.5)).foregroundStyle(Theme.muted)
            HStack {
                Spacer()
                Button("Cancel") { open = false }.keyboardShortcut(.cancelAction)
                Button("Export") { export() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 372)
        .background(PanelSurface())
        .animation(Theme.Motion.short, value: settings.codec)
        .pickerStyle(.menu)
        .labelsHidden()
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack {
            Text(label).font(Theme.Fonts.body(12.5)).foregroundStyle(Theme.muted).frame(width: 84, alignment: .leading)
            content().accessibilityLabel(label)
        }
    }

    private func export() {
        open = false
        ExportSettings.saved = settings
        let settings = settings
        Task {
            do { NSWorkspace.shared.activateFileViewerSelecting([try await run(settings)]) } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }
}
