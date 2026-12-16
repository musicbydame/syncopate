import AppKit
import SwiftUI

/// Export button + platform presets, batch export, Trial A/B hooks, and one-click AirDrop share.
struct ExportButton: View {
    var progress: Double?
    var disabled: Bool
    var duration: Double
    var landscape = false
    /// Optional Trial Reel A/B hook variants; when 2+ are set, offers one-click multi-variant export.
    var hookVariants: [String] = []
    /// Number of ready clips in the queue eligible for Batch Export.
    var batchCount = 0
    /// Renders with the chosen settings and returns the file(s) to reveal.
    var run: (ExportSettings) async throws -> URL
    var runVariants: ((ExportSettings, [String]) async throws -> [URL])? = nil
    var runBatch: ((ExportSettings) async throws -> [URL])? = nil

    @State private var open = false
    @State private var settings = ExportSettings.saved
    @State private var exportAB = false
    @State private var lastExported: [URL] = []
    @State private var lastWasBatch = false
    @State private var error: String?

    private var activeVariants: [String] {
        hookVariants.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private var aspectBadge: String {
        if landscape { return "16:9" }
        return settings.platform == .feed4x5 ? "4:5" : "9:16"
    }

    var body: some View {
        HStack(spacing: 6) {
            if !lastExported.isEmpty && progress == nil {
                EditorButton(title: "AirDrop", systemImage: "airplayaudio") { shareViaAirDrop(lastExported) }
                    .help("Send last export straight to iPhone via AirDrop")
            }
            EditorButton(title: progress.map { "Exporting \(Int($0 * 100))%" } ?? "Export",
                           systemImage: "square.and.arrow.up", primary: true, disabled: (disabled && batchCount < 2) || progress != nil) { open = true }
                .keyboardShortcut("e", modifiers: .command)
                .help("Export (⌘E)")
                .popover(isPresented: $open, arrowEdge: .bottom) { options }
                .alert("Export failed", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                    Button("Retry") { if lastWasBatch { exportBatch() } else { export() } }
                    Button("OK", role: .cancel) {}
                } message: { Text(error ?? "") }
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelHead("Export") { GlassChip(aspectBadge, tone: .violet) }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("Platform preset").font(Theme.Fonts.body(12)).foregroundStyle(Theme.muted)
                FlowHStack(spacing: 6) {
                    ForEach(ExportSettings.Platform.allCases, id: \.self) { p in
                        if !landscape || p != .feed4x5 {
                            EditorButton(title: p.rawValue, active: settings.platform == p) {
                                withAnimation(Theme.Motion.micro) { settings.apply(p) }
                            }
                        }
                    }
                }
            }
            row("Resolution") {
                EditorPicker(label: "Resolution", title: ExportSettings.resolutions.first { $0.0 == settings.resolution }?.1 ?? "", selection: Binding(
                    get: { settings.resolution }, set: { settings.resolution = $0; settings.platform = .custom }
                )) {
                    ForEach(ExportSettings.resolutions, id: \.0) { Text($0.1).tag($0.0) }
                }
            }
            row("Frame rate") {
                EditorPicker(label: "Frame rate", title: settings.fps == 0 ? "Match source" : "\(settings.fps) fps", selection: Binding(
                    get: { settings.fps }, set: { settings.fps = $0; settings.platform = .custom }
                )) {
                    ForEach(ExportSettings.rates, id: \.self) { Text($0 == 0 ? "Match source" : "\($0) fps").tag($0) }
                }
            }
            row("Codec") {
                EditorPicker(label: "Codec", title: settings.codec.rawValue, selection: Binding(
                    get: { settings.codec }, set: { settings.codec = $0; settings.platform = .custom }
                )) {
                    ForEach(ExportSettings.Codec.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            if settings.codec != .prores {
                row("Quality") {
                    EditorSegments(options: ExportSettings.Quality.allCases.map { ($0, $0.rawValue) },
                                   selection: Binding(get: { settings.quality }, set: { settings.quality = $0; settings.platform = .custom }))
                }
            }
            if activeVariants.count >= 2, runVariants != nil {
                Toggle("Export Trial Reel A/B (\(activeVariants.count) hook variants)", isOn: $exportAB)
                    .font(Theme.Fonts.body(12.5))
            }
            let size = settings.size(landscape: landscape)
            Text("\(Int(size.width))×\(Int(size.height)) · \(settings.bitrate.map { "\($0 / 1_000_000) Mbps · " } ?? "")≈ \(ByteCountFormatter.string(fromByteCount: Int64(settings.estimatedBytes(duration: duration)), countStyle: .file))")
                .font(Theme.Fonts.mono(11.5)).foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                if batchCount >= 2, runBatch != nil {
                    EditorButton(title: "Batch All (\(batchCount))", systemImage: "square.stack.3d.up") { exportBatch() }
                        .help("Export all \(batchCount) ready clips in the Drop Queue")
                }
                Spacer()
                EditorButton(title: "Cancel") { open = false }.keyboardShortcut(.cancelAction)
                EditorButton(title: (exportAB && activeVariants.count >= 2) ? "Export \(activeVariants.count) Variants" : "Export",
                             primary: true, disabled: disabled) { export() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 404)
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
        lastWasBatch = false
        ExportSettings.saved = settings
        let settings = settings
        let variants = (exportAB && activeVariants.count >= 2) ? activeVariants : []
        Task {
            do {
                let urls: [URL]
                if !variants.isEmpty, let runVariants {
                    urls = try await runVariants(settings, variants)
                } else {
                    urls = [try await run(settings)]
                }
                lastExported = urls
                NSWorkspace.shared.activateFileViewerSelecting(urls)
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }

    private func exportBatch() {
        guard let runBatch else { return }
        open = false
        lastWasBatch = true
        ExportSettings.saved = settings
        let settings = settings
        Task {
            do {
                let urls = try await runBatch(settings)
                if !urls.isEmpty {
                    lastExported = urls
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                }
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }

    private func shareViaAirDrop(_ urls: [URL]) {
        if let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) {
            service.perform(withItems: urls)
        } else if let view = NSApp.keyWindow?.contentView {
            let picker = NSSharingServicePicker(items: urls)
            picker.show(relativeTo: CGRect(x: view.bounds.maxX - 140, y: view.bounds.maxY - 40, width: 1, height: 1),
                        of: view, preferredEdge: .minY)
        }
    }
}
