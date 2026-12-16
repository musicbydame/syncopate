import AppKit
import SwiftUI

/// Export button + options popover, shared by the reel and Editor windows. The last settings are remembered.
struct ExportButton: View {
    var progress: Double?
    var disabled: Bool
    var duration: Double
    var landscape = false
    /// Optional Trial Reel A/B hook variants; when 2+ are set, offers one-click multi-variant export.
    var hookVariants: [String] = []
    /// Renders with the chosen settings and returns the file(s) to reveal.
    var run: (ExportSettings) async throws -> URL
    var runVariants: ((ExportSettings, [String]) async throws -> [URL])? = nil

    @State private var open = false
    @State private var settings = ExportSettings.saved
    @State private var exportAB = false
    @State private var error: String?

    private var activeVariants: [String] {
        hookVariants.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    var body: some View {
        EditorButton(title: progress.map { "Exporting \(Int($0 * 100))%" } ?? "Export",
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
                EditorPicker(label: "Resolution", title: ExportSettings.resolutions.first { $0.0 == settings.resolution }?.1 ?? "", selection: $settings.resolution) {
                    ForEach(ExportSettings.resolutions, id: \.0) { Text($0.1).tag($0.0) }
                }
            }
            row("Frame rate") {
                EditorPicker(label: "Frame rate", title: "\(settings.fps) fps", selection: $settings.fps) {
                    ForEach(ExportSettings.rates, id: \.self) { Text("\($0) fps").tag($0) }
                }
            }
            row("Codec") {
                EditorPicker(label: "Codec", title: settings.codec.rawValue, selection: $settings.codec) {
                    ForEach(ExportSettings.Codec.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            if settings.codec != .prores {
                row("Quality") {
                    EditorSegments(options: ExportSettings.Quality.allCases.map { ($0, $0.rawValue) },
                                   selection: $settings.quality)
                }
            }
            if activeVariants.count >= 2, runVariants != nil {
                Toggle("Export Trial Reel A/B (\(activeVariants.count) hook variants)", isOn: $exportAB)
                    .font(Theme.Fonts.body(12.5))
            }
            let size = settings.size(landscape: landscape)
            Text("\(Int(size.width))×\(Int(size.height)) · \(settings.bitrate.map { "\($0 / 1_000_000) Mbps · " } ?? "")≈ \(ByteCountFormatter.string(fromByteCount: Int64(settings.estimatedBytes(duration: duration)), countStyle: .file))")
                .font(Theme.Fonts.mono(11.5)).foregroundStyle(Theme.muted)
            HStack {
                Spacer()
                EditorButton(title: "Cancel") { open = false }.keyboardShortcut(.cancelAction)
                EditorButton(title: (exportAB && activeVariants.count >= 2) ? "Export \(activeVariants.count) Variants" : "Export", primary: true) { export() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 372)
        .background(Theme.surface)
        .animation(Theme.Motion.short, value: settings.codec)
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
        let variants = (exportAB && activeVariants.count >= 2) ? activeVariants : []
        Task {
            do {
                if !variants.isEmpty, let runVariants {
                    let urls = try await runVariants(settings, variants)
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                } else {
                    NSWorkspace.shared.activateFileViewerSelecting([try await run(settings)])
                }
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }
}
