import AVFoundation
import AppKit
import CoreImage
import Observation
import SwiftUI
import os

/// One player shared by the preview, Phone Check, transport and timeline.
/// Plays a non-destructive composition: source video + master at the synced offset + camera mic (raw and 250 Hz HPF).
@MainActor @Observable
final class Playback {
    enum Monitor { case master, camera }

    let player = AVQueuePlayer()
    private(set) var time: Double = 0
    private(set) var isPlaying = false
    private(set) var clip: Clip?
    private(set) var monitor: Monitor = .master
    private(set) var looping = false
    private(set) var fxBypass = false
    private(set) var hud: String?
    /// 0…1 while an export runs.
    private(set) var exportProgress: Double?

    @ObservationIgnored private var composition: AVComposition?
    @ObservationIgnored private var compositionKey: String?
    @ObservationIgnored private var requestedKey: String?
    @ObservationIgnored private var loadID = UUID()
    @ObservationIgnored private var tracks: (master: CMPersistentTrackID?, hpf: CMPersistentTrackID?, camera: CMPersistentTrackID?)
    @ObservationIgnored private var lastVolumes: [CMPersistentTrackID: Float] = [:]
    @ObservationIgnored private var mixedTrim: [Double] = []
    @ObservationIgnored private var mixHasLiveSwitch = false
    @ObservationIgnored private var looper: AVPlayerLooper?
    @ObservationIgnored private var hudTask: Task<Void, Never>?
    @ObservationIgnored private var activeExportID: UUID?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var statusObserver: NSKeyValueObservation?
    /// What the preview compositor renders; read on AVFoundation's render queue, so toggles apply without a reload.
    @ObservationIgnored private let fxState = FXState()
    @ObservationIgnored private var fxVideo: AVVideoComposition?

    init() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { if t.seconds.isFinite { self?.time = t.seconds } }
        }
        statusObserver = player.observe(\.timeControlStatus) { [weak self] p, _ in
            let playing = p.timeControlStatus != .paused
            Task { @MainActor in self?.isPlaying = playing }
        }
    }

    var trimIn: Double { clip?.edit.trimIn ?? 0 }
    var trimOut: Double { clip?.trimOut ?? 0 }
    private var loopEnd: Double { min(trimIn + 3, trimOut) }

    // MARK: Loading

    /// Call on every selection/edit change: rebuilds the composition only when sync inputs change, else just the mix.
    func update(_ clip: Clip?) async {
        let request = UUID()
        loadID = request
        let previous = self.clip
        self.clip = clip
        guard let clip, clip.duration != nil else {
            stopLooper()
            player.removeAllItems()
            composition = nil
            compositionKey = nil
            requestedKey = nil
            tracks = (nil, nil, nil)
            time = 0
            return
        }
        let a = clip.analysis
        let key = [clip.url.path, a?.masterPath ?? "-", "\(a?.offset ?? 0)", "\(clip.edit.nudge)", a?.cameraFiltered ?? "-"].joined(separator: "|")
        requestedKey = key
        syncFX()
        if key == compositionKey, !player.items().isEmpty, !clip.isLinked || tracks.master != nil {
            return applyMix()
        }

        let sameClip = previous?.id == clip.id && previous?.duration != nil
        let resumeAt = sameClip ? time : clip.edit.trimIn
        let resume = sameClip && isPlaying
        if !sameClip {
            monitor = .master
            looping = false
            stopLooper()
            player.removeAllItems()
            composition = nil
            compositionKey = nil
            tracks = (nil, nil, nil)
            time = resumeAt
        }
        let comp: (AVComposition, (master: CMPersistentTrackID?, hpf: CMPersistentTrackID?, camera: CMPersistentTrackID?))
        do { comp = try await Self.buildComposition(clip) } catch {
            Logger.app.error("composition for \(clip.url.lastPathComponent, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            return
        }
        guard loadID == request else { return }
        let state = fxState
        nonisolated(unsafe) let built = comp.0  // never mutated after build, as in export()
        // Center-crop preview to 9:16 before running FX so preview matches export's 9:16 FX framing.
        let previewSize: CGSize = {
            if let s = clip.size, s.width > 0, s.height > 0 {
                let targetW = min(1080.0, floor(min(s.width, s.height * 9.0 / 16.0) / 2) * 2)
                let w = max(360.0, targetW)
                let h = floor((w * 16.0 / 9.0) / 2) * 2
                return CGSize(width: w, height: h)
            }
            return CGSize(width: 1080, height: 1920)
        }()
        let video = try? await AVMutableVideoComposition.videoComposition(with: built) { request in
            let (fx, clips, timing, reframe) = state.get()
            let t = request.compositionTime.seconds
            let cropped = Self.reframeAndCrop(request.sourceImage, canvas: previewSize, time: t, reframe: reframe)
            request.finish(with: FX.render(cropped, t: t, clips: clips, legacyFX: fx, timing: timing), context: nil)
        }
        video?.renderSize = previewSize
        guard loadID == request else { return }
        (composition, tracks) = comp
        fxVideo = video
        if tracks.master == nil || tracks.camera == nil { monitor = .master }
        compositionKey = key
        lastVolumes = [:]
        reloadItem(at: resumeAt, play: resume)
    }

    nonisolated private static func buildComposition(_ clip: Clip) async throws
        -> (AVComposition, (master: CMPersistentTrackID?, hpf: CMPersistentTrackID?, camera: CMPersistentTrackID?)) {
        let comp = AVMutableComposition()
        let asset = AVURLAsset(url: clip.url)
        let duration = try await asset.load(.duration)
        let whole = CMTimeRange(start: .zero, duration: duration)

        if let v = try await asset.loadTracks(withMediaType: .video).first,
           let t = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
            // The video track can be a few ms shorter than the asset (AAC tail); inserting past its end fails (-12780).
            let range = try await v.load(.timeRange)
            try t.insertTimeRange(range, of: v, at: range.start)
            t.preferredTransform = try await v.load(.preferredTransform)
        }
        func addAudio(_ url: URL, source: CMTimeRange, at: CMTime) async throws -> CMPersistentTrackID? {
            let src = AVURLAsset(url: url)  // must outlive the insert: a track doesn't retain its asset (-12780)
            guard let a = try await src.loadTracks(withMediaType: .audio).first else { return nil }
            let available = try await a.load(.timeRange)
            let range = source.intersection(available)
            guard range.duration > .zero,
                  let t = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            try t.insertTimeRange(range, of: a, at: at + (range.start - source.start))
            return withExtendedLifetime(src) { t.trackID }
        }
        let camera = try await addAudio(clip.url, source: whole, at: .zero)
        var hpf: CMPersistentTrackID?
        if let path = clip.analysis?.cameraFiltered { hpf = try? await addAudio(URL(fileURLWithPath: path), source: whole, at: .zero) }
        var master: CMPersistentTrackID?
        if let a = clip.analysis, let path = a.masterPath {
            // Master time = video time + offset + nudge; AVFoundation conforms the source rate, so no drift.
            let off = CMTime(seconds: a.offset + clip.edit.nudge, preferredTimescale: 48000)
            master = try? await addAudio(URL(fileURLWithPath: path), source: CMTimeRange(start: off, duration: duration), at: .zero)
        }
        return (comp, (master, hpf, camera))
    }

    private func makeItem(end: Double, switchAt: Double? = nil) -> AVPlayerItem? {
        guard let composition else { return nil }
        let item = AVPlayerItem(asset: composition)
        item.audioMix = mix(end: end, switchAt: switchAt)
        item.videoComposition = fxVideo
        item.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 600)
        item.reversePlaybackEndTime = CMTime(seconds: trimIn, preferredTimescale: 600)
        return item
    }

    private func reloadItem(at t: Double, play: Bool) {
        mixedTrim = [trimIn, trimOut]
        stopLooper()
        player.removeAllItems()
        if looping {
            guard let template = makeItem(end: loopEnd) else { return }
            template.forwardPlaybackEndTime = .invalid  // the looper's timeRange owns the loop bounds
            template.reversePlaybackEndTime = .invalid
            looper = AVPlayerLooper(player: player, templateItem: template,
                                    timeRange: CMTimeRange(start: CMTime(seconds: trimIn, preferredTimescale: 600),
                                                           end: CMTime(seconds: loopEnd, preferredTimescale: 600)))
        } else if let item = makeItem(end: trimOut) {
            player.insert(item, after: nil)
            seek(t)
        }
        if play { player.play() }
    }

    private func stopLooper() {
        looper?.disableLooping()
        looper = nil
    }

    // MARK: Mix

    /// Applied loudness gain toward the target, capped by true-peak ceiling and 0 dB (AVAudioMix unity limit).
    var masterGainDB: Double? {
        guard let clip, let a = clip.analysis, let lufs = a.lufs, let target = Double(clip.edit.loudness) else { return nil }
        var g = target - lufs
        if let tp = a.truePeak { g = min(g, clip.edit.truePeak - tp) }
        return min(0, g)
    }

    private func targetVolumes(exporting: Bool = false) -> [CMPersistentTrackID: Float] {
        var v: [CMPersistentTrackID: Float] = [:]
        let cameraOnly = (monitor == .camera && !exporting) || tracks.master == nil
        // shortcut: AVAudioMix can't boost above unity, so quiet masters stay at 0 dB in preview and export; add gain + limiter if that matters.
        let gain = Float(min(1, pow(10, (masterGainDB ?? 0) / 20)))
        if let id = tracks.master { v[id] = cameraOnly ? 0 : gain }
        if let id = tracks.hpf { v[id] = cameraOnly ? 0 : Float(clip?.edit.blend ?? 0) }
        if let id = tracks.camera { v[id] = cameraOnly ? 1 : 0 }
        return v
    }

    /// 10 ms anti-click ramps at trim in/out and at any live volume change.
    private func mix(end: Double, switchAt: Double?, exporting: Bool = false) -> AVAudioMix {
        let targets = targetVolumes(exporting: exporting)
        let fade = CMTime(value: 1, timescale: 100)
        let start = trimIn
        let switched = switchAt.map { $0 > start + 0.01 && $0 < end - 0.03 } ?? false
        let m = AVMutableAudioMix()
        m.inputParameters = (composition?.tracks(withMediaType: .audio) ?? []).map { track in
            let v = targets[track.trackID] ?? 0
            let from = switched ? (lastVolumes[track.trackID] ?? v) : v
            let p = AVMutableAudioMixInputParameters(track: track)
            p.setVolumeRamp(fromStartVolume: 0, toEndVolume: from, timeRange: CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 48000), duration: fade))
            if switched, let s = switchAt {
                p.setVolumeRamp(fromStartVolume: from, toEndVolume: v, timeRange: CMTimeRange(start: CMTime(seconds: s, preferredTimescale: 48000), duration: fade))
            }
            p.setVolumeRamp(fromStartVolume: v, toEndVolume: 0, timeRange: CMTimeRange(start: CMTime(seconds: max(start + 0.01, end - 0.01), preferredTimescale: 48000), duration: fade))
            return p
        }
        if !exporting { lastVolumes = targets }
        return m
    }

    private func applyMix() {
        guard composition != nil else { return }
        // Caption/FX edits leave the audio alone; re-mixing them rebuilt the loop and jumped the playhead.
        let trim = [trimIn, trimOut]
        guard targetVolumes() != lastVolumes || trim != mixedTrim else { return }
        mixedTrim = trim
        if looping { return reloadItem(at: time, play: isPlaying) }
        guard let item = player.currentItem else { return }
        let liveSwitch = isPlaying ? (time + 0.03) : nil
        item.audioMix = mix(end: trimOut, switchAt: liveSwitch)
        mixHasLiveSwitch = liveSwitch != nil
        item.forwardPlaybackEndTime = CMTime(seconds: trimOut, preferredTimescale: 600)
        item.reversePlaybackEndTime = CMTime(seconds: trimIn, preferredTimescale: 600)
        if time < trimIn || time > trimOut { seek(trimIn) }
    }

    private func settleLiveMixIfNeeded() {
        guard mixHasLiveSwitch, !looping, let item = player.currentItem else { return }
        mixHasLiveSwitch = false
        item.audioMix = mix(end: trimOut, switchAt: nil)
    }

    // MARK: Export

    private enum ExportFailure: LocalizedError {
        case loading, missingMusic, busy
        var errorDescription: String? {
            switch self {
            case .loading: "The preview isn’t ready. Wait for it to load and retry."
            case .missingMusic: "The linked audio is unavailable or outside the clip. Relink, align or unlink it before exporting."
            case .busy: "An export is already running."
            }
        }
    }

    /// Renders the loaded clip to ~/Movies/Syncopate Exports with the chosen export settings: center-crop fill like the preview,
    /// burned-in captions + optional opening hook, and the synced mix (always the master, whatever A/B is monitoring). Sources are only read.
    func export(_ settings: ExportSettings, hookOverride: String? = nil, nameSuffix: String? = nil) async throws -> URL {
        guard activeExportID == nil else { throw ExportFailure.busy }
        let token = UUID()
        activeExportID = token
        exportProgress = 0
        defer {
            if activeExportID == token {
                activeExportID = nil
                exportProgress = nil
            }
        }
        return try await renderExport(settings, hookOverride: hookOverride, nameSuffix: nameSuffix) { [weak self] p in
            Task { @MainActor in
                guard let self, self.activeExportID == token else { return }
                self.exportProgress = p
            }
        }
    }

    /// Exports multiple Trial Reel A/B hook variants in one pass (e.g. Hook A, Hook B, Hook C).
    func exportVariants(_ settings: ExportSettings, hooks: [String]) async throws -> [URL] {
        guard activeExportID == nil else { throw ExportFailure.busy }
        let clean = hooks.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !clean.isEmpty else { return [try await export(settings)] }
        let token = UUID()
        activeExportID = token
        exportProgress = 0
        defer {
            if activeExportID == token {
                activeExportID = nil
                exportProgress = nil
            }
        }
        let labels = ["Hook A", "Hook B", "Hook C", "Hook D"]
        var urls: [URL] = []
        let total = Double(clean.count)
        for (i, hook) in clean.enumerated() {
            let suffix = i < labels.count ? labels[i] : "Hook \(i + 1)"
            let url = try await renderExport(settings, hookOverride: hook, nameSuffix: suffix) { [weak self] p in
                let overall = (Double(i) + p) / total
                Task { @MainActor in
                    guard let self, self.activeExportID == token else { return }
                    self.exportProgress = overall
                }
            }
            urls.append(url)
        }
        return urls
    }

    /// Batch-exports all ready/synced clips from the Drop Queue using their saved trims, sync offsets, captions, hooks, and FX.
    func exportBatch(_ settings: ExportSettings, clips: [Clip]) async throws -> [(Clip.ID, URL)] {
        guard activeExportID == nil else { throw ExportFailure.busy }
        let ready = clips.filter { $0.duration != nil && ($0.status == .ready || $0.status == .synced || $0.status == .exported) }
        guard !ready.isEmpty else { return [] }
        let token = UUID()
        activeExportID = token
        player.pause()
        exportProgress = 0
        defer {
            if activeExportID == token {
                activeExportID = nil
                exportProgress = nil
            }
        }
        var exported: [(Clip.ID, URL)] = []
        let total = Double(ready.count)
        for (i, item) in ready.enumerated() {
            let (comp, trks) = try await Self.buildComposition(item)
            if item.isLinked && trks.master == nil { continue }
            let url = try await renderClip(item, composition: comp, tracks: trks, settings: settings,
                                           hookOverride: nil, nameSuffix: nil) { [weak self] p in
                let overall = (Double(i) + p) / total
                Task { @MainActor in
                    guard let self, self.activeExportID == token else { return }
                    self.exportProgress = overall
                }
            }
            exported.append((item.id, url))
        }
        return exported
    }

    private func renderExport(_ settings: ExportSettings, hookOverride: String?, nameSuffix: String?,
                              onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard let clip, let built = composition, compositionKey == requestedKey else { throw ExportFailure.loading }
        guard !clip.isLinked || tracks.master != nil else { throw ExportFailure.missingMusic }
        player.pause()
        return try await renderClip(clip, composition: built, tracks: tracks, settings: settings,
                                    hookOverride: hookOverride, nameSuffix: nameSuffix, onProgress: onProgress)
    }

    nonisolated private static func reframeAndCrop(_ image: CIImage, canvas size: CGSize, time t: Double,
                                                   reframe: [ReframeKeyframe]) -> CIImage {
        let e = image.extent
        let s = max(size.width / max(e.width, 1), size.height / max(e.height, 1))
        let cx = reframe.isEmpty ? 0.5 : SmartReframe.centerX(at: t, keyframes: reframe)
        let tx = SmartReframe.cropTranslationX(scaledWidth: e.width * s, canvasWidth: size.width, centerX: cx)
        return image
            .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: s, y: s))
            .transformed(by: CGAffineTransform(translationX: tx, y: (size.height - e.height * s) / 2))
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    private func renderClip(_ clip: Clip, composition built: AVComposition,
                            tracks: (master: CMPersistentTrackID?, hpf: CMPersistentTrackID?, camera: CMPersistentTrackID?),
                            settings rawSettings: ExportSettings, hookOverride: String?, nameSuffix: String?,
                            onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        nonisolated(unsafe) let composition = built
        let settings = rawSettings.withResolvedFPS(source: clip.fps)
        let folder = URL(fileURLWithPath: Prefs.home + "/Movies/Syncopate Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let baseName = nameSuffix.map { "\(clip.name) reel - \($0)" } ?? "\(clip.name) reel"
        let out = Exporter.freeURL(in: folder, base: baseName, ext: settings.fileExtension)

        let size = settings.size(landscape: false)
        let edit = clip.edit
        let hookText = (hookOverride ?? edit.hookTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        let trimIn = edit.trimIn
        let trimOut = clip.trimOut
        let audio = Self.exportAudioMix(for: clip, composition: composition, tracks: tracks, trimIn: trimIn, trimOut: trimOut)
        let timing = Self.fxTiming(clip)
        let reframe = edit.smartReframe ? edit.reframeKeyframes : []
        let video = try await AVMutableVideoComposition.videoComposition(with: composition) { request in
            let t = request.compositionTime.seconds
            let cropped = Self.reframeAndCrop(request.sourceImage, canvas: size, time: t, reframe: reframe)
            let fill = FX.render(cropped, t: t, clips: edit.fxClips, legacyFX: edit.fx, timing: timing)
            request.finish(with: fill, context: nil)
        }
        video.renderSize = size
        video.frameDuration = CMTime(value: 1, timescale: CMTimeScale(settings.resolvedFPS(source: clip.fps)))
        var overlay: (@MainActor @Sendable (Double) -> CGImage?)?
        let hasAnyOverlay = !edit.captions.isEmpty || !hookText.isEmpty || edit.trackID.hasContent || edit.watermark.hasContent
        if hasAnyOverlay {
            let trackID = edit.trackID
            let trackStart = trackID.startTime ?? (trimIn + 0.4)
            let watermark = edit.watermark
            // Render static watermark once so frames with only a watermark don't invoke ImageRenderer 1800 times.
            let staticWatermarkCG: CGImage? = watermark.hasContent ? {
                let r = ImageRenderer(content: WatermarkOverlay(watermark: watermark).frame(width: size.width, height: size.height))
                r.scale = 1
                return r.cgImage
            }() : nil
            overlay = { @MainActor @Sendable t in
                let hasCap = !edit.captions.isEmpty && Captions.active(in: edit.captions, style: edit.captionStyle, at: t) != nil
                let hasHook = !hookText.isEmpty && HookBannerOverlay.opacity(trimIn: trimIn, at: t) > 0.005
                let hasTrackID = trackID.hasContent && TrackIDCard.visibility(at: t, start: trackStart, duration: trackID.duration).opacity > 0.005
                let hasWatermark = watermark.hasContent
                guard hasCap || hasHook || hasTrackID || hasWatermark else { return nil }
                if !hasCap && !hasHook && !hasTrackID, let cached = staticWatermarkCG {
                    return cached
                }
                let view = ZStack {
                    if hasCap {
                        CaptionOverlay(lines: edit.captions, style: edit.captionStyle, position: edit.captionPosition,
                                       size: edit.captionSize, time: t)
                    }
                    if hasHook {
                        HookBannerOverlay(text: hookText, trimIn: trimIn, time: t)
                    }
                    if hasTrackID {
                        TrackIDOverlay(card: trackID, trimIn: trimIn, time: t)
                    }
                    if hasWatermark {
                        WatermarkOverlay(watermark: watermark)
                    }
                }.frame(width: size.width, height: size.height)
                let r = ImageRenderer(content: view)
                r.scale = 1
                return r.cgImage
            }
        }
        let inputs = Exporter.Inputs(asset: composition, video: video, audio: audio)
        try await Exporter.render(inputs,
                                  timeRange: CMTimeRange(start: CMTime(seconds: trimIn, preferredTimescale: 600),
                                                         end: CMTime(seconds: trimOut, preferredTimescale: 600)),
                                  settings: settings, to: out, overlay: overlay, progress: onProgress)
        return out
    }

    private static func exportAudioMix(for clip: Clip, composition: AVComposition,
                                       tracks: (master: CMPersistentTrackID?, hpf: CMPersistentTrackID?, camera: CMPersistentTrackID?),
                                       trimIn: Double, trimOut: Double) -> AVAudioMix {
        let cameraOnly = tracks.master == nil
        let gainDB: Double = {
            guard let a = clip.analysis, let lufs = a.lufs, let target = Double(clip.edit.loudness) else { return 0 }
            var g = target - lufs
            if let tp = a.truePeak { g = min(g, clip.edit.truePeak - tp) }
            return min(0, g)
        }()
        let gain = Float(min(1, pow(10, gainDB / 20)))
        var targets: [CMPersistentTrackID: Float] = [:]
        if let id = tracks.master { targets[id] = cameraOnly ? 0 : gain }
        if let id = tracks.hpf { targets[id] = cameraOnly ? 0 : Float(clip.edit.blend) }
        if let id = tracks.camera { targets[id] = cameraOnly ? 1 : 0 }

        let fade = CMTime(value: 1, timescale: 100)
        let m = AVMutableAudioMix()
        m.inputParameters = composition.tracks(withMediaType: .audio).map { track in
            let v = targets[track.trackID] ?? 0
            let p = AVMutableAudioMixInputParameters(track: track)
            p.setVolumeRamp(fromStartVolume: 0, toEndVolume: v,
                            timeRange: CMTimeRange(start: CMTime(seconds: trimIn, preferredTimescale: 48000), duration: fade))
            p.setVolumeRamp(fromStartVolume: v, toEndVolume: 0,
                            timeRange: CMTimeRange(start: CMTime(seconds: max(trimIn + 0.01, trimOut - 0.01), preferredTimescale: 48000), duration: fade))
            return p
        }
        return m
    }

    // MARK: Transport

    func toggle() {
        guard composition != nil else { return }
        if isPlaying {
            player.pause()
            settleLiveMixIfNeeded()
            return
        }
        if !looping, time >= trimOut - 0.02 { seek(trimIn) }
        player.play()
    }

    /// Premiere-style J / K / L shuttle: `-1` reverse (-1×/-2×/-4×), `0` pause, `+1` forward (1×/2×/4×).
    func shuttle(_ dir: Int) {
        guard composition != nil else { return }
        if dir == 0 {
            player.pause()
            settleLiveMixIfNeeded()
            return
        }
        if looping && dir < 0 {
            looping = false
            reloadItem(at: time, play: false)
        }
        let cur = player.rate
        let next: Float
        if dir > 0 {
            if !looping, time >= trimOut - 0.02 { seek(trimIn) }
            next = cur >= 3.5 ? 4 : (cur >= 1.5 ? 4 : (cur >= 0.5 ? 2 : 1))
        } else {
            if time <= trimIn + 0.02 { seek(trimOut) }
            next = cur <= -3.5 ? -4 : (cur <= -1.5 ? -4 : (cur <= -0.5 ? -2 : -1))
        }
        player.rate = next
        flash(next == 1 ? "1×" : (next == -1 ? "-1×" : "\(Int(next))×"))
    }

    func seek(_ seconds: Double) {
        let t = min(max(seconds, trimIn), max(trimIn, trimOut))
        time = t
        settleLiveMixIfNeeded()
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func stepFrame(_ dir: Int) {
        if isPlaying { player.pause() }
        seek(time + Double(dir) / (clip?.fps ?? 30))
    }

    func stepBeat(_ dir: Int) {
        if isPlaying { player.pause() }
        guard let rawBeats = clip?.analysis?.grid?.beats else { return stepFrame(dir) }
        let shift = clip?.edit.nudge ?? 0
        let beats = rawBeats.map { $0 - shift }
        let target = dir > 0 ? beats.first { $0 > time + 0.01 } : beats.last { $0 < time - 0.01 }
        if let target { seek(target) }
    }

    func jumpToDrop() {
        guard let rawDrop = clip?.analysis?.grid?.drop else { return flash("No drop detected") }
        let drop = rawDrop - (clip?.edit.nudge ?? 0)
        seek(drop)
        flash("Drop")
    }

    func toggleLoop() {
        guard composition != nil else { return }
        looping.toggle()
        flash(looping ? "Hook loop 0–3 s" : "Loop off")
        reloadItem(at: looping ? trimIn : time, play: looping || isPlaying)
    }

    func toggleMonitor() {
        guard tracks.camera != nil else { return flash("No camera audio") }
        guard tracks.master != nil else { return flash("No audio file linked") }
        monitor = monitor == .master ? .camera : .master
        flash(monitor == .camera ? "Camera audio" : "Synced audio file")
        applyMix()
    }

    func toggleFX() {
        fxBypass.toggle()
        flash(fxBypass ? "FX bypassed" : "FX on")
        syncFX()
    }

    nonisolated static func fxTiming(_ clip: Clip) -> FX.Timing {
        let shift = clip.edit.nudge
        let beats = (clip.analysis?.grid?.beats ?? []).map { $0 - shift }
        let drop = clip.analysis?.grid?.drop.map { $0 - shift }
        return FX.Timing(beats: beats, drop: drop,
                         fromDrop: clip.edit.fxFromDrop, intensity: clip.edit.fxIntensity, speed: clip.edit.fxSpeed)
    }

    /// Pushes the clip's FX and Smart Reframe keyframes to the preview compositor; a paused frame is re-rendered by seeking in place.
    private func syncFX() {
        let fx = fxBypass ? [] : clip?.edit.fx ?? []
        let clips = fxBypass ? [] : clip?.edit.fxClips ?? []
        let timing = clip.map(Self.fxTiming) ?? FX.Timing(beats: [], drop: nil, fromDrop: true)
        let reframe = (clip?.edit.smartReframe == true) ? (clip?.edit.reframeKeyframes ?? []) : []
        guard fxState.set(fx, clips, timing, reframe), !isPlaying, composition != nil else { return }
        seek(time)
    }

    private func flash(_ text: String) {
        withAnimation(Theme.Motion.short) { hud = text }
        hudTask?.cancel()
        hudTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            withAnimation(Theme.Motion.enter) { hud = nil }
        }
    }
}

/// Lock-guarded FX + Smart Reframe settings shared with the preview compositor's render queue.
private final class FXState: @unchecked Sendable {
    private let lock = NSLock()
    private var fx: Set<FX> = []
    private var clips: [FXClip] = []
    private var timing = FX.Timing(beats: [], drop: nil, fromDrop: true)
    private var reframe: [ReframeKeyframe] = []

    func get() -> (Set<FX>, [FXClip], FX.Timing, [ReframeKeyframe]) {
        lock.lock(); defer { lock.unlock() }
        return (fx, clips, timing, reframe)
    }

    /// Returns whether anything changed.
    func set(_ fx: Set<FX>, _ clips: [FXClip], _ timing: FX.Timing, _ reframe: [ReframeKeyframe]) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard fx != self.fx || clips != self.clips || timing != self.timing || reframe != self.reframe else { return false }
        (self.fx, self.clips, self.timing, self.reframe) = (fx, clips, timing, reframe)
        return true
    }
}
