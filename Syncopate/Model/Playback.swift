import AVFoundation
import AppKit
import Observation
import SwiftUI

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
    private(set) var fxBypass = false  // read by the Phase 3 compositor
    private(set) var hud: String?
    /// True while a caption line is being typed, so bare-key shortcuts (Space, L, B…) stay out of the way.
    var typing = false

    @ObservationIgnored private var composition: AVComposition?
    @ObservationIgnored private var compositionKey: String?
    @ObservationIgnored private var tracks: (master: CMPersistentTrackID?, hpf: CMPersistentTrackID?, camera: CMPersistentTrackID?)
    @ObservationIgnored private var lastVolumes: [CMPersistentTrackID: Float] = [:]
    @ObservationIgnored private var looper: AVPlayerLooper?
    @ObservationIgnored private var hudTask: Task<Void, Never>?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var statusObserver: NSKeyValueObservation?

    init() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.time = t.seconds }
        }
        statusObserver = player.observe(\.timeControlStatus) { [weak self] p, _ in
            let playing = p.timeControlStatus != .paused
            Task { @MainActor in self?.isPlaying = playing }
        }
    }

    private var trimIn: Double { clip?.edit.trimIn ?? 0 }
    private var trimOut: Double { clip?.trimOut ?? 0 }
    private var loopEnd: Double { min(trimIn + 3, trimOut) }

    // MARK: Loading

    /// Call on every selection/edit change: rebuilds the composition only when sync inputs change, else just the mix.
    func update(_ clip: Clip?) async {
        let previous = self.clip
        self.clip = clip
        guard let clip, clip.duration != nil else {
            stopLooper()
            player.removeAllItems()
            composition = nil
            compositionKey = nil
            return
        }
        let a = clip.analysis
        let key = [clip.url.path, a?.masterPath ?? "-", "\(a?.offset ?? 0)", "\(clip.edit.nudge)", a?.cameraFiltered ?? "-"].joined(separator: "|")
        guard key != compositionKey || player.items().isEmpty else { return applyMix() }

        let sameClip = previous?.id == clip.id
        let resumeAt = sameClip ? time : clip.edit.trimIn
        let resume = sameClip && isPlaying
        if !sameClip { monitor = .master; looping = false }
        let comp: (AVComposition, (master: CMPersistentTrackID?, hpf: CMPersistentTrackID?, camera: CMPersistentTrackID?))
        do { comp = try await Self.buildComposition(clip) } catch {
            NSLog("Syncopate: composition for %@ failed: %@", clip.url.lastPathComponent, String(describing: error))
            return
        }
        guard self.clip?.id == clip.id else { return }  // superseded by a newer selection
        (composition, tracks) = comp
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
            guard let a = try await src.loadTracks(withMediaType: .audio).first,
                  let t = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            let available = try await a.load(.timeRange)
            let range = source.intersection(available)
            guard range.duration > .zero else { return nil }
            try t.insertTimeRange(range, of: a, at: at + (range.start - source.start))
            return withExtendedLifetime(src) { t.trackID }
        }
        let camera = try await addAudio(clip.url, source: whole, at: .zero)
        var hpf: CMPersistentTrackID?
        if let path = clip.analysis?.cameraFiltered { hpf = try await addAudio(URL(fileURLWithPath: path), source: whole, at: .zero) }
        var master: CMPersistentTrackID?
        if let a = clip.analysis, let path = a.masterPath {
            // Master time = video time + offset + nudge; AVFoundation conforms the source rate, so no drift.
            let off = CMTime(seconds: a.offset + clip.edit.nudge, preferredTimescale: 48000)
            master = try await addAudio(URL(fileURLWithPath: path), source: CMTimeRange(start: off, duration: duration), at: .zero)
        }
        return (comp, (master, hpf, camera))
    }

    private func makeItem(end: Double, switchAt: Double? = nil) -> AVPlayerItem? {
        guard let composition else { return nil }
        let item = AVPlayerItem(asset: composition)
        item.audioMix = mix(end: end, switchAt: switchAt)
        item.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 600)
        return item
    }

    private func reloadItem(at t: Double, play: Bool) {
        stopLooper()
        player.removeAllItems()
        if looping {
            guard let template = makeItem(end: loopEnd) else { return }
            template.forwardPlaybackEndTime = .invalid  // the looper's timeRange owns the loop bounds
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

    /// Loudness preview gain toward the target, capped by the true-peak ceiling.
    var masterGainDB: Double? {
        guard let clip, let a = clip.analysis, let lufs = a.lufs, let target = Double(clip.edit.loudness) else { return nil }
        var g = target - lufs
        if let tp = a.truePeak { g = min(g, clip.edit.truePeak - tp) }
        return g
    }

    private func targetVolumes() -> [CMPersistentTrackID: Float] {
        var v: [CMPersistentTrackID: Float] = [:]
        let cameraOnly = monitor == .camera || tracks.master == nil
        // shortcut: AVAudioMix can't boost above unity, so quiet masters preview at 0 dB; the Phase 3 export applies full gain + limiter.
        let gain = Float(min(1, pow(10, (masterGainDB ?? 0) / 20)))
        if let id = tracks.master { v[id] = cameraOnly ? 0 : gain }
        if let id = tracks.hpf { v[id] = cameraOnly ? 0 : Float(clip?.edit.blend ?? 0) }
        if let id = tracks.camera { v[id] = cameraOnly ? 1 : 0 }
        return v
    }

    /// 10 ms anti-click ramps at trim in/out and at any live volume change.
    private func mix(end: Double, switchAt: Double?) -> AVAudioMix {
        let targets = targetVolumes()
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
        lastVolumes = targets
        return m
    }

    private func applyMix() {
        guard composition != nil else { return }
        if looping { return reloadItem(at: time, play: isPlaying) }
        guard let item = player.currentItem else { return }
        item.audioMix = mix(end: trimOut, switchAt: time + 0.03)
        item.forwardPlaybackEndTime = CMTime(seconds: trimOut, preferredTimescale: 600)
        if time < trimIn || time > trimOut { seek(trimIn) }
    }

    // MARK: Transport

    func toggle() {
        guard composition != nil else { return }
        if isPlaying { return player.pause() }
        if !looping, time >= trimOut - 0.02 { seek(trimIn) }
        player.play()
    }

    func seek(_ seconds: Double) {
        let t = min(max(seconds, trimIn), max(trimIn, trimOut))
        time = t
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func stepFrame(_ dir: Int) { seek(time + Double(dir) / (clip?.fps ?? 30)) }

    func stepBeat(_ dir: Int) {
        guard let beats = clip?.analysis?.grid?.beats else { return stepFrame(dir) }
        let target = dir > 0 ? beats.first { $0 > time + 0.01 } : beats.last { $0 < time - 0.01 }
        if let target { seek(target) }
    }

    func jumpToDrop() {
        guard let drop = clip?.analysis?.grid?.drop else { return flash("No drop detected") }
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
        guard tracks.master != nil else { return flash("No master linked") }
        monitor = monitor == .master ? .camera : .master
        flash(monitor == .camera ? "Camera audio" : "Synced master")
        applyMix()
    }

    func toggleFX() {
        fxBypass.toggle()
        flash(fxBypass ? "FX bypassed" : "FX on")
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
