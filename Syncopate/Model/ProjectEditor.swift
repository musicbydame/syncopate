import AVFoundation
import AppKit
import CoreImage
import Observation
import SwiftUI
import UniformTypeIdentifiers
import os

/// State and player for the free-edit Editor window: stacked video tracks, no auto-sync.
/// Every edit is a snapshot of `Project`, so undo is just popping a stack. Sources are only read.
@MainActor @Observable
final class ProjectEditor {
    let player = AVPlayer()
    private(set) var project = Project()
    var selection: Set<TrackClip.ID> = []
    var fxSelection: Set<FXClip.ID> = []
    var captionSelection: Set<CaptionLine.ID> = []
    /// The single selected FX (inspector target); nil when none or several are selected.
    var selectedFX: FXClip.ID? {
        get { fxSelection.count == 1 ? fxSelection.first : nil }
        set { fxSelection = newValue.map { [$0] } ?? [] }
    }
    var selectedCaption: CaptionLine.ID? {
        get { captionSelection.count == 1 ? captionSelection.first : nil }
        set { captionSelection = newValue.map { [$0] } ?? [] }
    }
    /// Clips + FX + captions selected, for multi-select UI and group moves.
    var selectionCount: Int { selection.count + fxSelection.count + captionSelection.count }
    private(set) var time = 0.0
    private(set) var isPlaying = false
    private(set) var exportProgress: Double?
    /// Timeline zoom, points per second.
    var zoom = 40.0
    /// Transcription in flight: what it's doing and 0…1.
    private(set) var captionStatus: (label: String, progress: Double)?
    var captionInput = Project.CaptionInput.mix
    var captionError: (any Error)?
    /// Copied clips for ⌘C / ⌘V, preserving relative start offsets and tracks.
    private(set) var clipboard: [TrackClip] = []
    /// Active multicam angles for live 1–4 angle switching in Editor mode.
    private(set) var multicamAngles: [MulticamAngle] = []
    private(set) var multicamOrigin = 0.0

    @ObservationIgnored private var undoStack: [Project] = []
    @ObservationIgnored private var redoStack: [Project] = []
    /// Slider edits with the same key coalesce into one undo step.
    @ObservationIgnored private var lastKey: String?
    @ObservationIgnored private var buildTask: Task<Void, Never>?
    @ObservationIgnored private var captionJob: Task<Void, Never>?
    @ObservationIgnored private var activeExportID: UUID?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var statusObserver: NSKeyValueObservation?

    /// The open project's file; nil until an untitled project's first edit autosaves it.
    private(set) var url: URL?
    /// Clip sources not found on disk, rechecked on open and on every edit that touches clips.
    private(set) var missing: Set<String> = []
    /// Non-nil when the last project autosave/save failed, so errors are never silently dropped.
    private(set) var saveError: String?
    private(set) var recents: [URL] = (UserDefaults.standard.stringArray(forKey: ProjectEditor.recentsKey) ?? []).map(URL.init(fileURLWithPath:))

    private static let recentsKey = "editorRecentProjects"
    static let folder = URL(fileURLWithPath: Prefs.home + "/Movies/Syncopate Projects", isDirectory: true)
    private static let legacyFile = URL(fileURLWithPath: Prefs.home + "/Library/Application Support/Syncopate/editor-project.json")

    init() {
        let startFresh = UserDefaults.standard.object(forKey: Prefs.startFresh) as? Bool ?? true
        if let migrated = Project.migrateLegacy(Self.legacyFile, into: Self.folder) {
            open(migrated)
        } else if !startFresh, let last = recents.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            open(last)
        }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { if t.seconds.isFinite { self?.time = t.seconds } }
        }
        statusObserver = player.observe(\.timeControlStatus) { [weak self] p, _ in
            let playing = p.timeControlStatus != .paused
            Task { @MainActor in self?.isPlaying = playing }
        }
        scheduleBuild()
    }

    var selected: TrackClip? { selection.count == 1 ? project.clips.first { $0.id == selection.first } : nil }
    var selectedClips: [TrackClip] { project.clips.filter { selection.contains($0.id) } }
    var selectedFXClip: FXClip? { selectedFX.flatMap { id in project.fxClips.first { $0.id == id } } }
    var selectedCaptionLine: CaptionLine? { selectedCaption.flatMap { id in project.captions.first { $0.id == id } } }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var canPaste: Bool { !clipboard.isEmpty }

    private func pruneSelection() {
        let validClips = Set(project.clips.map(\.id))
        selection = selection.intersection(validClips)
        fxSelection = fxSelection.intersection(project.fxClips.map(\.id))
        captionSelection = captionSelection.intersection(project.captions.map(\.id))
    }

    // MARK: Edits

    private static func needsRebuild(_ a: Project, _ b: Project) -> Bool {
        a.clips != b.clips || a.tracks != b.tracks || a.landscape != b.landscape
            || a.fx != b.fx || a.fxClips != b.fxClips || a.fxIntensity != b.fxIntensity || a.fxSpeed != b.fxSpeed
    }

    /// The one way the project changes: snapshot for undo, save, and rebuild the player only when video/audio layout changed.
    func change(key: String? = nil, _ f: (inout Project) -> Void) {
        let before = project
        f(&project)
        guard project != before else { return }
        if key == nil || key != lastKey {
            undoStack.append(before)
            if undoStack.count > 200 { undoStack.removeFirst() }
        }
        lastKey = key
        redoStack = []
        commit(rebuild: Self.needsRebuild(project, before))
    }

    func undo() {
        guard let p = undoStack.popLast() else { return }
        let before = project
        redoStack.append(before)
        project = p
        lastKey = nil
        pruneSelection()
        commit(rebuild: Self.needsRebuild(project, before))
    }

    func redo() {
        guard let p = redoStack.popLast() else { return }
        let before = project
        undoStack.append(before)
        project = p
        lastKey = nil
        pruneSelection()
        commit(rebuild: Self.needsRebuild(project, before))
    }

    func update(_ id: TrackClip.ID, key: String? = nil, _ f: (inout TrackClip) -> Void) {
        change(key: key.map { "\(id)\($0)" }) { p in
            guard let i = p.clips.firstIndex(where: { $0.id == id }) else { return }
            var c = p.clips[i]
            f(&c)
            if p.fits(c) { p.clips[i] = c }  // a move or trim that would overlap snaps back
        }
    }

    /// Adds media files at `start` on `track`; nil `start` appends each after the last clip on that track.
    func add(_ urls: [URL], track: Int = 0, at start: Double? = nil) {
        Task {
            var placed: [TrackClip] = []
            for url in urls {
                let asset = AVURLAsset(url: url)
                guard let (duration, tracks) = try? await asset.load(.duration, .tracks),
                      duration.seconds.isFinite, duration.seconds > 0,
                      tracks.contains(where: { $0.mediaType == .video || $0.mediaType == .audio }) else { continue }
                var c = TrackClip(path: url.path, track: track, start: 0, sourceIn: 0, length: duration.seconds,
                                  sourceDuration: duration.seconds, fill: track == 0)
                if let v = tracks.first(where: { $0.mediaType == .video }),
                   let (natural, pt) = try? await v.load(.naturalSize, .preferredTransform) {
                    let box = CGRect(origin: .zero, size: natural).applying(pt)
                    if box.width > 0, box.height > 0 { c.aspect = box.width / box.height }
                    if !c.fill { (c.x, c.y) = c.corner(1, 1, canvas: project.canvas) }
                } else {
                    c.hasVideo = false
                }
                placed.append(c)
            }
            guard !placed.isEmpty else { return }
            var addedIDs: Set<TrackClip.ID> = []
            change { p in
                var t = start ?? p.clips.filter { $0.track == track }.map(\.end).max() ?? 0
                for var c in placed {
                    c.start = t
                    p.insert(c)
                    addedIDs.insert(c.id)
                    t += c.length
                }
            }
            selection = addedIDs
        }
    }

    /// Brings a Sync clip into Editor with its trims, synced audio offset, captions, and timed FX intact.
    func importSynced(_ clip: Clip) {
        Task {
            let videoAsset = AVURLAsset(url: clip.url)
            var duration = clip.duration ?? 0
            var aspect = clip.size.flatMap { ($0.width > 0 && $0.height > 0) ? $0.width / $0.height : nil } ?? (9.0 / 16.0)
            if duration <= 0, let d = try? await videoAsset.load(.duration), d.seconds.isFinite, d.seconds > 0 {
                duration = d.seconds
            }
            if clip.size == nil, let v = try? await videoAsset.loadTracks(withMediaType: .video).first,
               let (natural, pt) = try? await v.load(.naturalSize, .preferredTransform) {
                let box = CGRect(origin: .zero, size: natural).applying(pt)
                if box.width > 0, box.height > 0 { aspect = box.width / box.height }
            }
            guard duration.isFinite, duration > 0 else { return }

            var masterDuration: Double?
            if let path = clip.analysis?.masterPath, FileManager.default.fileExists(atPath: path) {
                let mAsset = AVURLAsset(url: URL(fileURLWithPath: path))
                if let d = try? await mAsset.load(.duration), d.seconds.isFinite, d.seconds > 0 {
                    masterDuration = d.seconds
                }
            }
            let startAt = project.duration
            var addedIDs: Set<TrackClip.ID> = []
            change { p in
                addedIDs = p.importSynced(clip, duration: duration, aspect: aspect, masterDuration: masterDuration)
            }
            selection = addedIDs
            seek(startAt)
        }
    }

    /// Loads a synced multicam beat-cut project as a fresh untitled project (never overwriting an open project file).
    func loadMulticam(_ built: (project: Project, timelineOrigin: Double), angles: [MulticamAngle]) {
        load(built.project, at: nil)
        multicamAngles = angles
        multicamOrigin = built.timelineOrigin
    }

    /// Live multicam angle switch (keys 1–4): splits V1 at the playhead and swaps the outgoing segment to `angleIndex`.
    func switchMulticamAngle(_ angleIndex: Int) {
        guard angleIndex >= 0, angleIndex < multicamAngles.count else { return }
        let angle = multicamAngles[angleIndex]
        let t = time
        let masterT = multicamOrigin + t
        guard masterT >= angle.offset, masterT < angle.offset + angle.duration - 0.1 else { return }
        change { p in
            guard let hit = p.clips.first(where: { $0.track == 0 && $0.hasVideo && $0.start <= t && t < $0.end }) else { return }
            // Never retroactively overwrite a preceding clip when playhead is right at its trailing edge.
            guard t < hit.end - 0.1 else { return }
            let willSplit = t > hit.start + 0.1
            let targetStart = willSplit ? t : hit.start
            let segMasterStart = multicamOrigin + targetStart
            guard segMasterStart >= angle.offset - 0.01,
                  (angle.offset + angle.duration) - segMasterStart >= 0.1 else { return }

            let targetID: TrackClip.ID
            if willSplit, let rightID = p.split(hit.id, at: t) {
                targetID = rightID
            } else {
                targetID = hit.id
            }
            if let i = p.clips.firstIndex(where: { $0.id == targetID }) {
                let actualMasterStart = multicamOrigin + p.clips[i].start
                let maxLen = max(0.1, (angle.offset + angle.duration) - actualMasterStart)
                p.clips[i].path = angle.url.path
                p.clips[i].sourceIn = max(0, actualMasterStart - angle.offset)
                p.clips[i].sourceDuration = angle.duration
                p.clips[i].aspect = angle.aspect
                p.clips[i].length = min(p.clips[i].length, maxLen)
                p.clips[i].labelColor = MulticamSync.angleColors[angleIndex % MulticamSync.angleColors.count]
            }
        }
    }

    private(set) var buildingCut = false
    private(set) var cutStatus: String?
    /// cutStatus is an error (raws/ missing or without readable videos), not a result.
    private(set) var cutFailed = false

    func buildRoughCut(in workspace: URL) async {
        guard !buildingCut else { return }
        buildingCut = true
        cutStatus = nil
        cutFailed = true
        defer { buildingCut = false }
        do {
            let rootResolved = workspace.resolvingSymlinksInPath().standardizedFileURL
            let rawsResolved = rootResolved.appendingPathComponent("raws").resolvingSymlinksInPath().standardizedFileURL
            let prefix = rootResolved.path.hasSuffix("/") ? rootResolved.path : rootResolved.path + "/"
            guard rawsResolved.path.hasPrefix(prefix) else {
                cutStatus = "raws/ must live inside the selected workspace."
                return
            }
            let files = try FileManager.default.contentsOfDirectory(
                at: rawsResolved, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles])
            let videos = files.filter { url in
                DropQueue.videoExtensions.contains(url.pathExtension.lowercased())
                    && url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(prefix)
            }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            var shots: [TrackClip] = []
            for url in videos {
                let asset = AVURLAsset(url: url)
                guard let (duration, tracks) = try? await asset.load(.duration, .tracks),
                      duration.seconds.isFinite, duration.seconds > 0,
                      let video = tracks.first(where: { $0.mediaType == .video }),
                      let (size, transform) = try? await video.load(.naturalSize, .preferredTransform) else { continue }
                let box = CGRect(origin: .zero, size: size).applying(transform)
                var shot = TrackClip.roughCutShot(path: url.path, duration: duration.seconds)
                if box.height > 0 { shot.aspect = box.width / box.height }
                shots.append(shot)
            }
            guard !shots.isEmpty else {
                cutStatus = "No readable videos in raws/."
                return
            }
            change { project in
                var start = project.duration
                for var shot in shots {
                    shot.start = start
                    project.insert(shot)
                    start = shot.end
                }
            }
            selection = Set(shots.map(\.id))
            cutFailed = false
            cutStatus = "Added \(shots.count) of \(videos.count) shots. Open Editor to review."
        } catch {
            Logger.app.error("rough cut ingest failed: \(String(describing: error), privacy: .public)")
            cutStatus = "Couldn’t read raws/ in this workspace."
        }
    }

    func importFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .audio]
        panel.allowsMultipleSelection = true
        panel.prompt = "Add to V1"
        panel.message = "Picked clips are laid end to end on V1, in the order shown."
        if panel.runModal() == .OK { add(panel.urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) }
    }

    /// Cuts the selected clips at the playhead, or every clip under it when none of the selection is there.
    func splitAtPlayhead() {
        let t = time
        change { p in
            let hit = p.clips.filter { $0.start < t && t < $0.end }
            let selHit = hit.filter { selection.contains($0.id) }
            let targets = selHit.isEmpty ? hit : selHit
            for c in targets { p.split(c.id, at: t) }
        }
    }

    func select(_ id: TrackClip.ID, toggle: Bool = false) {
        selectedFX = nil
        selectedCaption = nil
        if toggle {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
        } else {
            selection = [id]
        }
    }

    func selectFX(_ id: FXClip.ID?) {
        selectedFX = id
        if id != nil { selection = []; selectedCaption = nil }
    }

    func selectCaption(_ id: CaptionLine.ID?) {
        selectedCaption = id
        if id != nil { selection = []; selectedFX = nil }
    }

    func clearSelection() {
        selection = []
        selectedFX = nil
        selectedCaption = nil
    }

    func selectAll() {
        selectedFX = nil
        selectedCaption = nil
        selection = Set(project.clips.map(\.id))
    }

    func deleteSelected() {
        guard selectionCount > 0 else { return }
        let (ids, fxIDs, capIDs) = (selection, fxSelection, captionSelection)
        change { p in
            p.clips.removeAll { ids.contains($0.id) }
            p.fxClips.removeAll { fxIDs.contains($0.id) }
            p.captions.removeAll { capIDs.contains($0.id) }
        }
        clearSelection()
    }

    func copySelected() {
        let picked = selectedClips.sorted { $0.start < $1.start }
        guard !picked.isEmpty else { return }
        clipboard = picked
    }

    func cutSelected() {
        copySelected()
        deleteSelected()
    }

    /// Removes selected clips and closes the gap on each affected track by shifting later clips left.
    func rippleDeleteSelected() {
        guard !selection.isEmpty else { return deleteSelected() }
        let (ids, fxIDs, capIDs) = (selection, fxSelection, captionSelection)
        change { p in
            p.fxClips.removeAll { fxIDs.contains($0.id) }
            p.captions.removeAll { capIDs.contains($0.id) }
            let removed = p.clips.filter { ids.contains($0.id) }
            p.clips.removeAll { ids.contains($0.id) }
            // Group removed spans by track and pull later clips on that track left.
            let byTrack = Dictionary(grouping: removed, by: \.track)
            for (track, list) in byTrack {
                for r in list.sorted(by: { $0.start > $1.start }) {
                    for i in p.clips.indices where p.clips[i].track == track && p.clips[i].start >= r.end - 1e-6 {
                        p.clips[i].start = max(0, p.clips[i].start - r.length)
                    }
                }
            }
        }
        clearSelection()
    }

    func toggleMuteSelected() {
        guard !selection.isEmpty else { return }
        let ids = selection
        let anyAudible = selectedClips.contains { $0.volume > 0.001 }
        change { p in
            for i in p.clips.indices where ids.contains(p.clips[i].id) {
                p.clips[i].volume = anyAudible ? 0 : 1
            }
        }
    }

    func resetSelected() {
        guard !selection.isEmpty else { return }
        let ids = selection
        change { p in
            for i in p.clips.indices where ids.contains(p.clips[i].id) {
                let c = p.clips[i]
                let sourceSpan = c.freeze ? min(c.length, max(0.1, c.sourceDuration - c.sourceIn)) : c.sourceSpan
                let nextStart = p.clips
                    .filter { $0.id != c.id && $0.track == c.track && $0.start >= c.start }
                    .map(\.start).min() ?? .infinity
                p.clips[i].volume = 1
                p.clips[i].speed = 1
                p.clips[i].freeze = false
                p.clips[i].length = min(max(0.1, min(sourceSpan, c.sourceDuration - c.sourceIn)), max(0.1, nextStart - c.start))
                p.clips[i].fadeIn = 0
                p.clips[i].fadeOut = 0
                p.clips[i].enabled = true
                p.clips[i].labelColor = nil
                p.clips[i].fill = p.clips[i].track == 0
                p.clips[i].scale = 0.38
                if !p.clips[i].fill { (p.clips[i].x, p.clips[i].y) = p.clips[i].corner(1, 1, canvas: p.canvas) }
            }
        }
    }

    func toggleEnabledSelected() {
        guard !selection.isEmpty else { return }
        let ids = selection
        let anyEnabled = selectedClips.contains(where: \.enabled)
        change { p in
            for i in p.clips.indices where ids.contains(p.clips[i].id) {
                p.clips[i].enabled = !anyEnabled
            }
        }
    }

    func setSpeedSelected(_ speed: Double) {
        guard !selection.isEmpty else { return }
        let ids = selection
        change { p in
            for i in p.clips.indices where ids.contains(p.clips[i].id) && !p.clips[i].freeze {
                let c = p.clips[i]
                let oldSpan = c.length * max(0.1, c.speed)
                var updated = c
                updated.speed = speed
                updated.length = max(0.1, oldSpan / speed)
                if p.fits(updated) {
                    p.clips[i] = updated
                } else {
                    // Trim length to avoid colliding with the next clip on the same track.
                    let nextStart = p.clips.filter { $0.id != c.id && $0.track == c.track && $0.start >= c.start }.map(\.start).min()
                    if let nextStart, nextStart - c.start >= 0.1 {
                        updated.length = min(updated.length, nextStart - c.start)
                        p.clips[i] = updated
                    }
                }
            }
        }
    }

    func setFadeSelected(in fadeIn: Double? = nil, out fadeOut: Double? = nil) {
        guard !selection.isEmpty else { return }
        let ids = selection
        change { p in
            for i in p.clips.indices where ids.contains(p.clips[i].id) {
                if let fadeIn { p.clips[i].fadeIn = fadeIn }
                if let fadeOut { p.clips[i].fadeOut = fadeOut }
            }
        }
    }

    func setLabelColorSelected(_ color: String?) {
        guard !selection.isEmpty else { return }
        let ids = selection
        change { p in
            for i in p.clips.indices where ids.contains(p.clips[i].id) {
                p.clips[i].labelColor = color
            }
        }
    }

    func moveSelectedToTrack(_ track: Int) {
        guard !selection.isEmpty else { return }
        let ids = selection
        change { p in
            p.tracks = max(p.tracks, track + 1)
            let moving = p.clips.filter { ids.contains($0.id) }
            p.clips.removeAll { ids.contains($0.id) }
            for var c in moving.sorted(by: { $0.start < $1.start }) {
                c.track = track
                p.insert(c)
            }
        }
    }

    /// Detaches audio from a video clip into an independent audio-only clip and mutes the video clip.
    func detachAudio(_ id: TrackClip.ID) {
        guard let c = project.clips.first(where: { $0.id == id }), c.hasVideo else { return }
        var audio = c
        audio.id = UUID()
        audio.hasVideo = false
        audio.volume = c.volume > 0 ? c.volume : 1
        audio.labelColor = "mint"
        change { p in
            if let i = p.clips.firstIndex(where: { $0.id == id }) { p.clips[i].volume = 0 }
            p.insert(audio)
        }
        selection = [audio.id]
    }

    /// Splits a clip at the playhead and inserts a 2-second freeze-frame hold, shifting later clips on that track right.
    func freezeFrame(_ id: TrackClip.ID, duration hold: Double = 2.0) {
        guard let c = project.clips.first(where: { $0.id == id }), c.hasVideo else { return }
        let at = (time > c.start + 0.05 && time < c.end - 0.05) ? time : c.start + c.length / 2
        let srcAt = c.freeze ? c.sourceIn : c.sourceIn + (at - c.start) * max(0.1, c.speed)
        var frozen = c
        frozen.id = UUID()
        frozen.start = at
        frozen.sourceIn = min(srcAt, max(0, c.sourceDuration - 0.04))
        frozen.length = hold
        frozen.speed = 1
        frozen.freeze = true
        frozen.volume = 0
        frozen.labelColor = "amber"
        change { p in
            // Shift clips after `at` on the same track to make room.
            if let rightID = p.split(id, at: at) {
                for i in p.clips.indices where p.clips[i].track == c.track && (p.clips[i].id == rightID || p.clips[i].start >= at - 1e-6 && p.clips[i].id != id) {
                    p.clips[i].start += hold
                }
            } else {
                for i in p.clips.indices where p.clips[i].track == c.track && p.clips[i].start >= c.end - 1e-6 {
                    p.clips[i].start += hold
                }
                frozen.start = c.end
            }
            p.clips.append(frozen)
        }
        selection = [frozen.id]
    }

    /// Swaps the source file of a clip while keeping its timeline placement, track, PiP layout, speed, and fades.
    func replaceClip(_ id: TrackClip.ID) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .audio]
        panel.allowsMultipleSelection = false
        panel.prompt = "Replace"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            let asset = AVURLAsset(url: url)
            guard let (duration, tracks) = try? await asset.load(.duration, .tracks),
                  duration.seconds.isFinite, duration.seconds > 0 else { return }
            let hasVideo = tracks.contains { $0.mediaType == .video }
            var aspect = 16.0 / 9.0
            if let v = tracks.first(where: { $0.mediaType == .video }),
               let (natural, pt) = try? await v.load(.naturalSize, .preferredTransform) {
                let box = CGRect(origin: .zero, size: natural).applying(pt)
                if box.width > 0, box.height > 0 { aspect = box.width / box.height }
            }
            change { p in
                guard let i = p.clips.firstIndex(where: { $0.id == id }) else { return }
                p.clips[i].path = url.path
                p.clips[i].sourceDuration = duration.seconds
                p.clips[i].hasVideo = hasVideo
                p.clips[i].aspect = aspect
                p.clips[i].sourceIn = min(p.clips[i].sourceIn, max(0, duration.seconds - 0.1))
                let maxTimeline = (duration.seconds - p.clips[i].sourceIn) / max(0.1, p.clips[i].speed)
                if !p.clips[i].freeze { p.clips[i].length = min(p.clips[i].length, max(0.1, maxTimeline)) }
            }
        }
    }

    /// Exports only the selected clip's time range using the saved export settings and reveals it in Finder.
    func exportSelectedClip(_ id: TrackClip.ID) {
        guard let c = project.clips.first(where: { $0.id == id }) else { return }
        Task {
            do {
                let url = try await export(ExportSettings.saved, range: CMTimeRange(
                    start: CMTime(seconds: c.start, preferredTimescale: 600),
                    duration: CMTime(seconds: c.length, preferredTimescale: 600)), namePrefix: c.name)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                Logger.app.error("clip export failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    func paste() {
        guard !clipboard.isEmpty else { return }
        let anchor = clipboard.map(\.start).min() ?? 0
        let at = time
        var pastedIDs: Set<TrackClip.ID> = []
        change { p in
            for orig in clipboard {
                var c = orig
                c.id = UUID()
                c.start = max(0, at + (orig.start - anchor))
                p.insert(c)
                pastedIDs.insert(c.id)
            }
        }
        selection = pastedIDs
    }

    func duplicateSelected() {
        if let id = selectedFX {
            duplicateFXClip(id)
            return
        }
        let picked = selectedClips.sorted { $0.start < $1.start }
        guard !picked.isEmpty else { return }
        let minStart = picked.map(\.start).min() ?? 0
        let maxEnd = picked.map(\.end).max() ?? 0
        let span = maxEnd - minStart
        var dupIDs: Set<TrackClip.ID> = []
        change { p in
            for orig in picked {
                var c = orig
                c.id = UUID()
                c.start = orig.start + span
                p.insert(c)
                dupIDs.insert(c.id)
            }
        }
        selection = dupIDs
    }

    /// Moves all selected clips, FX and captions together by `(dt, dTrack)` if no clip collides with an unselected one.
    func moveSelected(by dt: Double, trackDelta: Int) {
        guard selectionCount > 0 else { return }
        let (ids, fxIDs, capIDs) = (selection, fxSelection, captionSelection)
        change { $0.moveGroup(clips: ids, fx: fxIDs, captions: capIDs, by: dt, trackDelta: trackDelta) }
    }

    func addTrack() { change { $0.tracks += 1 } }

    func setLandscape(_ on: Bool) { change { $0.landscape = on } }

    // MARK: Captions

    var isTranscribing: Bool { captionStatus != nil }
    private var captionToken = UUID()

    /// Auto captions from the timeline audio, or one track's (the face cam) so music on other tracks can't confuse it.
    func transcribeCaptions(input: Project.CaptionInput) {
        cancelTranscribe()
        captionError = nil
        let audio = project.captionAudio(input)
        guard !audio.clips.isEmpty else { captionError = Transcriber.Failure.noAudio; return }
        captionToken = UUID()
        let token = captionToken
        let d = UserDefaults.standard
        let dictionary = (d.string(forKey: Prefs.dictionary) ?? Prefs.defaultDictionary)
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let model = Transcriber.model(d.string(forKey: Prefs.whisperModel))
        let label = input.title
        captionStatus = ("Listening to \(label)…", 0)
        captionJob = Task {
            defer { if !Task.isCancelled { captionJob = nil; captionStatus = nil } }
            do {
                let words = try await Transcriber.auto(label: label, vad: false, model: model, dictionary: dictionary,
                                                       pcm: { rate in try await Self.mixdown(audio, rate: rate) }) { [weak self = self] l, p in
                    Task { @MainActor in if self?.captionToken == token, self?.captionJob != nil { self?.captionStatus = (l, p) } }
                }
                guard !Task.isCancelled else { return }
                let lines = Captions.normalized(Captions.group(Captions.bounded(words, to: audio.clips.map { $0.start..<$0.end })))
                guard !lines.isEmpty else { throw Transcriber.Failure.noSpeech }
                guard project.captionAudio(input).clips == audio.clips,
                      Captions.canReplace(project.captions, snapshot: audio.captions, with: lines)
                else { throw Transcriber.Failure.changed }
                change { $0.captions = lines }
            } catch is CancellationError {
            } catch {
                Logger.app.error("editor transcription failed: \(String(describing: error), privacy: .public)")
                if !Task.isCancelled { captionError = error }
            }
        }
    }

    func cancelTranscribe() {
        captionJob?.cancel()
        captionJob = nil
        captionStatus = nil
    }

    @discardableResult func addCaption() -> CaptionLine.ID {
        captionError = nil
        let line = Captions.manual("New caption", at: time)
        change { $0.captions = Captions.normalized($0.captions + [line]) }
        return line.id
    }

    func editCaption(_ id: CaptionLine.ID, key: String? = nil, _ f: (CaptionLine) -> CaptionLine) {
        change(key: key.map { "\(id)\($0)" }) { p in
            guard let i = p.captions.firstIndex(where: { $0.id == id }) else { return }
            p.captions[i] = f(p.captions[i])
            p.captions = Captions.normalized(p.captions)
        }
    }

    func deleteCaption(_ id: CaptionLine.ID) {
        change { $0.captions.removeAll { $0.id == id } }
        captionSelection.remove(id)
    }

    // MARK: Timed FX

    @discardableResult
    func addFXClip(_ fx: FX, at start: Double? = nil, track: Int = 0, duration: Double = 2.0) -> FXClip.ID {
        let s = max(0, start ?? time)
        let capEnd = project.duration > 0 ? min(project.duration, s + duration) : s + duration
        let clip = FXClip(fx: fx, track: track, start: s, end: max(s + 0.25, capEnd), intensity: project.fxIntensity, speed: project.fxSpeed)
        change { $0.insertFX(clip) }
        selectFX(clip.id)
        return clip.id
    }

    func updateFXClip(_ id: FXClip.ID, key: String? = nil, _ f: (inout FXClip) -> Void) {
        change(key: key.map { "fx-\(id)-\($0)" }) { p in
            guard let i = p.fxClips.firstIndex(where: { $0.id == id }) else { return }
            var copy = p.fxClips[i]
            f(&copy)
            p.updateFX(copy)
        }
    }

    func deleteFXClip(_ id: FXClip.ID) {
        change { $0.fxClips.removeAll { $0.id == id } }
        fxSelection.remove(id)
    }

    @discardableResult
    func duplicateFXClip(_ id: FXClip.ID) -> FXClip.ID? {
        guard let orig = project.fxClips.first(where: { $0.id == id }) else { return nil }
        let start = project.duration > 0 ? min(orig.end, max(0, project.duration - orig.duration)) : orig.end
        let end = project.duration > 0 ? min(project.duration, start + orig.duration) : start + orig.duration
        let copy = FXClip(fx: orig.fx, track: orig.track, start: start, end: max(start + 0.15, end), intensity: orig.intensity, speed: orig.speed)
        change { $0.insertFX(copy) }
        selectFX(copy.id)
        return copy.id
    }

    /// Mono mix of the project's audio at `rate`, placed by timestamp so gaps between clips stay silent.
    nonisolated static func mixdown(_ p: Project, rate: Double) async throws -> [Float] {
        let b = try await build(p, audioOnly: true)
        let tracks = try await b.composition.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw Transcriber.Failure.noAudio }
        let reader = try AVAssetReader(asset: b.composition)
        let out = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        out.audioMix = b.audio
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? Transcriber.Failure.noAudio }
        var x = [Float](repeating: 0, count: Int((b.composition.duration.seconds * rate).rounded(.up)))
        while let buf = out.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = buf.dataBuffer else { continue }
            let n = CMBlockBufferGetDataLength(block) / 4
            guard n > 0 else { continue }
            let at = Int((buf.presentationTimeStamp.seconds * rate).rounded())
            let dstStart = max(0, at)
            let dstEnd = min(x.count, at + n)
            guard dstStart < dstEnd else { continue }
            let srcOffset = (dstStart - at) * 4
            let copyBytes = (dstEnd - dstStart) * 4
            x.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { return }
                _ = CMBlockBufferCopyDataBytes(block, atOffset: srcOffset, dataLength: copyBytes, destination: base + dstStart * 4)
            }
        }
        if reader.status == .failed { throw reader.error ?? Transcriber.Failure.noAudio }
        return x
    }

    // MARK: Transport

    func toggle() {
        guard player.currentItem != nil else { return }
        if isPlaying { return player.pause() }
        if time >= project.duration - 0.02 { seek(0) }
        player.play()
    }

    /// Premiere-style J / K / L shuttle: `-1` reverse (-1×/-2×/-4×), `0` pause, `+1` forward (1×/2×/4×).
    func shuttle(_ dir: Int) {
        guard player.currentItem != nil else { return }
        if dir == 0 {
            player.pause()
            return
        }
        let cur = player.rate
        let next: Float
        if dir > 0 {
            if time >= project.duration - 0.02 { seek(0) }
            next = cur >= 3.5 ? 4 : (cur >= 1.5 ? 4 : (cur >= 0.5 ? 2 : 1))
        } else {
            if time <= 0.02 { seek(project.duration) }
            next = cur <= -3.5 ? -4 : (cur <= -1.5 ? -4 : (cur <= -0.5 ? -2 : -1))
        }
        player.rate = next
    }

    func seek(_ seconds: Double) {
        let t = min(max(0, seconds), project.duration)
        time = t
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func stepFrame(_ dir: Int) {
        if isPlaying { player.pause() }
        seek(time + Double(dir) / 30)
    }

    func zoomIn() { zoom = min(240, (zoom * 1.35).rounded()) }
    func zoomOut() { zoom = max(8, (zoom / 1.35).rounded()) }
    func zoomFit() {
        let dur = max(project.duration, 10)
        zoom = min(240, max(8, (900 / dur).rounded()))
    }

    func saveNow() {
        commit(rebuild: false)
    }

    // MARK: Build

    private func commit(rebuild: Bool = true) {
        if url == nil {
            url = Project.freeURL("Untitled", in: Self.folder)
            noteRecent()
        }
        if let url {
            do {
                let data = try JSONEncoder().encode(project)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
                saveError = nil
            } catch {
                Logger.app.error("project save failed: \(String(describing: error), privacy: .public)")
                saveError = "Couldn’t save project: \(error.localizedDescription)"
            }
        }
        if rebuild {
            missing = project.missingPaths()
            scheduleBuild()
        }
    }

    // MARK: Project files

    var name: String { url?.deletingPathExtension().lastPathComponent ?? "Untitled" }

    /// Swaps in `p` with fresh history; `url` nil = untitled until the first edit.
    private func load(_ p: Project, at url: URL?) {
        cancelTranscribe()
        captionError = nil
        saveError = nil
        captionInput = .mix
        multicamAngles = []
        multicamOrigin = 0
        player.pause()
        project = p
        self.url = url
        undoStack = []
        redoStack = []
        lastKey = nil
        clearSelection()
        missing = p.missingPaths()
        seek(0)
        scheduleBuild()
        if url != nil { noteRecent() }
    }

    func newProject() { load(Project(), at: nil) }

    func open(_ file: URL) {
        do {
            load(try JSONDecoder().decode(Project.self, from: Data(contentsOf: file)), at: file)
        } catch {
            recents.removeAll { $0 == file }
            saveRecents()
            NSAlert(error: error).runModal()
        }
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: Project.fileExtension) ?? .json, .json]
        panel.directoryURL = Self.folder
        if panel.runModal() == .OK, let file = panel.url { open(file) }
    }

    /// Save As writes a copy and switches to it; Rename does the same, then moves the old file to the Trash.
    func saveAs(rename: Bool = false) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: Project.fileExtension) ?? .json]
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        panel.directoryURL = url?.deletingLastPathComponent() ?? Self.folder
        panel.nameFieldStringValue = name
        if rename { panel.prompt = "Rename" }
        guard panel.runModal() == .OK, let dest = panel.url, dest != url else { return }
        do {
            try JSONEncoder().encode(project).write(to: dest, options: .atomic)
            saveError = nil
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        if rename, let old = url {
            try? FileManager.default.trashItem(at: old, resultingItemURL: nil)
            recents.removeAll { $0 == old }
        }
        url = dest
        noteRecent()
    }

    func clearRecents() {
        recents = []
        saveRecents()
    }

    private func noteRecent() {
        guard let url else { return }
        recents = Array(([url] + recents.filter { $0 != url }).prefix(10))
        saveRecents()
    }

    private func saveRecents() { UserDefaults.standard.set(recents.map(\.path), forKey: Self.recentsKey) }

    // MARK: Relink

    /// Picks a new file for `path` (the first missing one by default); others with the same filename in that folder follow.
    func relink(_ path: String? = nil) {
        guard let old = path ?? missing.sorted().first else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .audio]
        panel.title = "Relink “\(URL(fileURLWithPath: old).lastPathComponent)”"
        panel.prompt = "Relink"
        panel.directoryURL = URL(fileURLWithPath: old).deletingLastPathComponent()
        guard panel.runModal() == .OK, let file = panel.url else { return }
        // shortcut: keeps the clip's trims and aspect as-is, assumes the found file is the same media; re-probe like replaceClip if users relink to different cuts.
        change { $0.relink(old, to: file.path) }
    }

    /// Debounced so slider drags don't rebuild the composition on every tick.
    private func scheduleBuild() {
        buildTask?.cancel()
        let project = project
        buildTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let result: Built?
            do { result = project.clips.isEmpty ? nil : try await Self.build(project) } catch {
                Logger.app.error("editor composition failed: \(String(describing: error), privacy: .public)")
                return
            }
            guard !Task.isCancelled else { return }
            let (at, resume) = (time, isPlaying)
            guard let result, result.composition.duration > .zero else { return player.replaceCurrentItem(with: nil) }
            let item = AVPlayerItem(asset: result.composition)
            item.videoComposition = result.video
            item.audioMix = result.audio
            player.replaceCurrentItem(with: item)
            seek(at)
            if resume { player.play() }
        }
    }

    struct Built {
        let composition: AVComposition
        let video: AVVideoComposition
        let audio: AVAudioMix
    }

    /// One composition track per timeline track (clips on a track never overlap), so many clips stay cheap to decode.
    /// `size`/`fps` default to the 1080-wide preview canvas at 30 fps; export passes its own.
    nonisolated static func build(_ p: Project, size: CGSize? = nil, fps: Int = 30, audioOnly: Bool = false) async throws -> Built {
        let canvas = size ?? p.canvas
        func sec(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 60000) }
        let comp = AVMutableComposition()
        var sources: [AVURLAsset] = []  // a track doesn't retain its asset; keep them alive through the inserts (-12780)
        var videoTracks: [Int: AVMutableCompositionTrack] = [:], audioTracks: [Int: AVMutableCompositionTrack] = [:]
        var frames: [(clip: TrackClip, transform: CGAffineTransform)] = []
        let mix = AVMutableAudioMix()
        var params: [Int: AVMutableAudioMixInputParameters] = [:]

        func put(_ src: AVAssetTrack, _ c: TrackClip, into t: AVMutableCompositionTrack) async throws -> Bool {
            let want = CMTimeRange(start: sec(c.sourceIn), duration: sec(c.sourceSpan))
            let r = want.intersection(try await src.load(.timeRange))
            guard r.duration > .zero else { return false }
            let end = t.segments.last?.timeMapping.target.end ?? .zero
            // max(): rounding can leave the previous clip a tick past this one's start.
            let at = CMTimeMaximum(sec(c.start) + (r.start - want.start), end)
            if at > end { t.insertEmptyTimeRange(CMTimeRange(start: end, end: at)) }
            try t.insertTimeRange(r, of: src, at: at)
            if c.freeze {
                t.scaleTimeRange(CMTimeRange(start: at, duration: r.duration), toDuration: sec(c.length))
            } else if abs(c.speed - 1.0) > 0.001 {
                // Scale proportionally to the actual intersected source span so shorter AAC tracks stay in lip-sync.
                let scaled = CMTimeMultiplyByFloat64(r.duration, multiplier: 1.0 / max(0.1, c.speed))
                t.scaleTimeRange(CMTimeRange(start: at, duration: r.duration), toDuration: scaled)
            }
            return true
        }

        for c in p.clips.filter(\.enabled).sorted(by: { $0.start < $1.start }) {
            // Skip missing/unreadable clips so one offline source never bricks the rest of the timeline.
            guard FileManager.default.fileExists(atPath: c.path) else { continue }
            let asset = AVURLAsset(url: URL(fileURLWithPath: c.path))
            sources.append(asset)
            do {
                if !audioOnly, c.hasVideo, let v = try await asset.loadTracks(withMediaType: .video).first {
                    guard let t = videoTracks[c.track] ?? comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
                    else { continue }
                    videoTracks[c.track] = t
                    if try await put(v, c, into: t) {
                        let (natural, pt) = try await v.load(.naturalSize, .preferredTransform)
                        let box = CGRect(origin: .zero, size: natural).applying(pt)
                        guard box.width > 0, box.height > 0 else { continue }
                        let r = c.rect(canvas: canvas, source: box.size)
                        let s = r.width / box.width
                        frames.append((c, pt.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
                            .concatenating(CGAffineTransform(scaleX: s, y: s))
                            .concatenating(CGAffineTransform(translationX: r.minX, y: r.minY))))
                    }
                }
                if !c.freeze, let a = try await asset.loadTracks(withMediaType: .audio).first,
                   let t = audioTracks[c.track] ?? comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    audioTracks[c.track] = t
                    if try await put(a, c, into: t) {
                        let param = params[c.track] ?? AVMutableAudioMixInputParameters(track: t)
                        params[c.track] = param
                        let vol = Float(c.volume)
                        let cStart = sec(c.start), cEnd = sec(c.end)
                        var inEnd = cStart
                        if c.fadeIn > 0.01 {
                            let d = min(c.fadeIn, c.length / 2)
                            let t1 = CMTimeMinimum(cEnd, sec(c.start + d))
                            if t1 > cStart {
                                param.setVolumeRamp(fromStartVolume: 0, toEndVolume: vol,
                                                    timeRange: CMTimeRange(start: cStart, end: t1))
                                inEnd = t1
                            } else {
                                param.setVolume(vol, at: cStart)
                            }
                        } else {
                            param.setVolume(vol, at: cStart)
                        }
                        if c.fadeOut > 0.01 {
                            let d = min(c.fadeOut, c.length / 2)
                            let t0 = CMTimeMaximum(inEnd, sec(c.end - d))
                            if cEnd > t0 {
                                param.setVolumeRamp(fromStartVolume: vol, toEndVolume: 0,
                                                    timeRange: CMTimeRange(start: t0, end: cEnd))
                            }
                        }
                    }
                }
            } catch {
                Logger.app.warning("skipping unreadable clip \(c.name, privacy: .public): \(String(describing: error), privacy: .public)")
                continue
            }
        }
        withExtendedLifetime(sources) {}
        mix.inputParameters = Array(params.values)

        if audioOnly || comp.duration <= .zero { return Built(composition: comp, video: AVMutableVideoComposition(), audio: mix) }

        // Instructions must tile the whole composition; cut wherever any clip starts or ends.
        let total = comp.duration
        let edges = Set(p.clips.flatMap { [sec($0.start), sec($0.end)] }).filter { $0 > .zero && $0 < total }
        let cuts = [CMTime.zero] + edges.sorted() + [total]
        let order = videoTracks.sorted { $0.key > $1.key }  // first layer instruction draws on top
        let video = AVMutableVideoComposition()
        video.renderSize = canvas
        video.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        if p.fx.isEmpty && p.fxClips.isEmpty {
            var instructions: [AVVideoCompositionInstruction] = []
            for (a, b) in zip(cuts, cuts.dropFirst()) where b > a {
                let mid = (a + b).seconds / 2
                let ins = AVMutableVideoCompositionInstruction()
                ins.timeRange = CMTimeRange(start: a, end: b)
                ins.layerInstructions = order.map { track, t in
                    let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: t)
                    if let f = frames.first(where: { $0.clip.track == track && $0.clip.start <= mid && mid < $0.clip.end }) {
                        layer.setTransform(f.transform, at: a)
                        let c = f.clip
                        // Clamp every opacity ramp strictly in CMTime inside [a, b] with positive duration and no overlap.
                        let inDur = c.fadeIn > 0.01 ? min(c.fadeIn, c.length / 2) : 0
                        let outDur = c.fadeOut > 0.01 ? min(c.fadeOut, c.length / 2) : 0
                        var inEndTime = a
                        if inDur > 0 {
                            let t0 = CMTimeMaximum(a, sec(c.start))
                            let t1 = CMTimeMinimum(b, sec(c.start + inDur))
                            if t1 > t0 {
                                let op0 = Float(max(0, min(1, (t0.seconds - c.start) / inDur)))
                                let op1 = Float(max(0, min(1, (t1.seconds - c.start) / inDur)))
                                layer.setOpacityRamp(fromStartOpacity: op0, toEndOpacity: op1,
                                                     timeRange: CMTimeRange(start: t0, end: t1))
                                inEndTime = t1
                            }
                        }
                        if outDur > 0 {
                            let outStart = c.end - outDur
                            let t0 = CMTimeMaximum(CMTimeMaximum(a, inEndTime), sec(outStart))
                            let t1 = CMTimeMinimum(b, sec(c.end))
                            if t1 > t0 {
                                let op0 = Float(max(0, min(1, (c.end - t0.seconds) / outDur)))
                                let op1 = Float(max(0, min(1, (c.end - t1.seconds) / outDur)))
                                layer.setOpacityRamp(fromStartOpacity: op0, toEndOpacity: op1,
                                                     timeRange: CMTimeRange(start: t0, end: t1))
                            }
                        }
                    } else {
                        layer.setOpacity(0, at: a)
                    }
                    return layer
                }
                instructions.append(ins)
            }
            video.instructions = instructions
        } else {
            let timing = FX.Timing(beats: [], drop: nil, fromDrop: false, intensity: p.fxIntensity, speed: p.fxSpeed)
            var instructions: [EditorFXInstruction] = []
            for (a, b) in zip(cuts, cuts.dropFirst()) where b > a {
                let mid = (a + b).seconds / 2
                // Bottom-to-top draw order for CoreImage compositing, preserving clip fades alongside FX.
                let layers: [EditorFXInstruction.Layer] = order.reversed().compactMap { track, t in
                    guard let f = frames.first(where: { $0.clip.track == track && $0.clip.start <= mid && mid < $0.clip.end }) else { return nil }
                    let c = f.clip
                    return EditorFXInstruction.Layer(trackID: t.trackID, transform: f.transform,
                                                     start: c.start, end: c.end, fadeIn: c.fadeIn, fadeOut: c.fadeOut)
                }
                instructions.append(EditorFXInstruction(timeRange: CMTimeRange(start: a, end: b), canvas: canvas,
                                                        layers: layers, fx: p.fx, fxClips: p.fxClips, timing: timing))
            }
            video.customVideoCompositorClass = EditorFXCompositor.self
            video.instructions = instructions
        }
        return Built(composition: comp, video: video, audio: mix)
    }

    // MARK: Export

    /// Exports the current Editor timeline as Final Cut Pro XML v1.10 (`.fcpxml`) for FCP, DaVinci Resolve, or Premiere Pro.
    func exportFCPXML() {
        let panel = NSSavePanel()
        panel.title = "Export FCPXML Timeline"
        let baseName = url?.deletingPathExtension().lastPathComponent ?? "Syncopate Timeline"
        panel.nameFieldStringValue = "\(baseName).fcpxml"
        panel.allowedContentTypes = [UTType(filenameExtension: "fcpxml") ?? .xml]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let xml = FCPXMLExporter.generate(project: project, name: url.deletingPathExtension().lastPathComponent, fps: 30)
        do {
            try Data(xml.utf8).write(to: url, options: .atomic)
            saveError = nil
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            saveError = "FCPXML export failed: \(error.localizedDescription)"
        }
    }

    static func captionFrame(_ project: Project, size: CGSize, time: Double) -> CGImage? {
        guard Captions.active(in: project.captions, style: project.captionStyle, at: time) != nil else { return nil }
        let r = ImageRenderer(content: EditorCaptionLayer(project: project, time: time).frame(width: size.width, height: size.height))
        r.scale = 1
        return r.cgImage
    }

    /// Renders the timeline (or a selected sub-range) to ~/Movies/Syncopate Exports.
    func export(_ settings: ExportSettings, range: CMTimeRange? = nil, namePrefix: String = "Edit") async throws -> URL {
        guard activeExportID == nil else {
            throw NSError(domain: "Syncopate", code: 1, userInfo: [NSLocalizedDescriptionKey: "An export is already running."])
        }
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
        let folder = URL(fileURLWithPath: Prefs.home + "/Movies/Syncopate Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
                                               timeZone: .current, calendar: .current))
        let out = Exporter.freeURL(in: folder, base: "\(namePrefix) \(stamp)", ext: settings.fileExtension)
        let effSettings = settings.withResolvedFPS(source: 30)
        let size = effSettings.size(landscape: project.landscape)
        let b = try await Self.build(project, size: size, fps: effSettings.resolvedFPS())
        guard b.composition.duration > .zero else {
            throw NSError(domain: "Syncopate", code: 2, userInfo: [NSLocalizedDescriptionKey: "No playable online clips on the timeline. Relink offline media before exporting."])
        }
        let project = project
        // Same view as the preview, rendered per frame, so the export matches what you watched.
        var overlay: (@MainActor @Sendable (Double) -> CGImage?)?
        if !project.captions.isEmpty { overlay = { @MainActor @Sendable t in Self.captionFrame(project, size: size, time: t) } }
        let timeRange = range ?? CMTimeRange(start: .zero, duration: b.composition.duration)
        let inputs = Exporter.Inputs(asset: b.composition, video: b.video, audio: b.audio)
        try await Exporter.render(inputs,
                                  timeRange: timeRange,
                                  settings: effSettings, to: out, overlay: overlay) { [weak self] p in
            Task { @MainActor in
                guard let self, self.activeExportID == token else { return }
                self.exportProgress = p
            }
        }
        return out
    }
}

/// Carries multi-track layout + FX settings into `EditorFXCompositor` for both preview and export.
private final class EditorFXInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    struct Layer: Sendable {
        let trackID: CMPersistentTrackID
        let transform: CGAffineTransform
        let start: Double
        let end: Double
        let fadeIn: Double
        let fadeOut: Double

        func opacity(at t: Double) -> Double {
            let len = max(0.001, end - start)
            var alpha = 1.0
            if fadeIn > 0.01 {
                let d = min(fadeIn, len / 2)
                alpha = min(alpha, max(0, min(1, (t - start) / d)))
            }
            if fadeOut > 0.01 {
                let d = min(fadeOut, len / 2)
                alpha = min(alpha, max(0, min(1, (end - t) / d)))
            }
            return alpha
        }
    }

    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid
    let canvas: CGSize
    let layers: [Layer]
    let fx: Set<FX>
    let fxClips: [FXClip]
    let timing: FX.Timing

    init(timeRange: CMTimeRange, canvas: CGSize, layers: [Layer],
         fx: Set<FX>, fxClips: [FXClip], timing: FX.Timing) {
        self.timeRange = timeRange
        self.canvas = canvas
        self.layers = layers
        self.fx = fx
        self.fxClips = fxClips
        self.timing = timing
        self.requiredSourceTrackIDs = layers.map { NSNumber(value: $0.trackID) }
    }
}

/// Composites stacked tracks with CoreImage and applies `FX.render`, so Editor preview and export match frame-for-frame.
private final class EditorFXCompositor: NSObject, AVVideoCompositing {
    private let ci = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    }

    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let ins = request.videoCompositionInstruction as? EditorFXInstruction,
              let dst = request.renderContext.newPixelBuffer() else {
            return request.finish(with: CocoaError(.fileReadUnknown))
        }
        let rect = CGRect(origin: .zero, size: ins.canvas)
        let t = request.compositionTime.seconds
        var composed = CIImage(color: .black).cropped(to: rect)
        let flipCanvas = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: ins.canvas.height)
        for layer in ins.layers {
            guard let pb = request.sourceFrame(byTrackID: layer.trackID) else { continue }
            let alpha = layer.opacity(at: t)
            guard alpha > 0.001 else { continue }
            let src = CIImage(cvPixelBuffer: pb)
            // Convert bottom-left CoreImage coords → top-left AVFoundation coords → apply layer transform → back to bottom-left.
            let flipSrc = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: src.extent.height)
            let matrix = flipSrc.concatenating(layer.transform).concatenating(flipCanvas)
            var placed = src.transformed(by: matrix).cropped(to: rect)
            if alpha < 0.999 {
                placed = placed.applyingFilter("CIColorMatrix", parameters: [
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha),
                ])
            }
            composed = placed.composited(over: composed)
        }
        let out = FX.render(composed, t: t, clips: ins.fxClips, legacyFX: ins.fx, timing: ins.timing).cropped(to: rect)
        ci.render(out, to: dst, bounds: rect, colorSpace: nil)
        request.finish(withComposedVideoFrame: dst)
    }
}
