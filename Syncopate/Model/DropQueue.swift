import AVFoundation
import AppKit
import CoreServices
import SwiftUI
import UniformTypeIdentifiers
import os

/// Watches the Drop Folder with FSEvents and indexes every video that lands in it.
/// Read-only on sources: thumbnails go to the cache folder, never next to the clip.
@MainActor @Observable
final class DropQueue {
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]

    var clips: [Clip] = []
    var selection: Clip.ID? {
        didSet {
            if selection != oldValue {
                selectedFX = nil
                selectedCaption = nil
            }
        }
    }
    var selectedFX: FXClip.ID?
    var selectedCaption: CaptionLine.ID?
    private(set) var folder: URL?
    /// Copied FX / caption style / mix attributes for Premiere-style Paste Attributes across clips.
    private(set) var copiedAttributes: ClipEdit?
    private var stream: FSEventStreamRef?
    private var indexing: Set<URL> = []
    /// Clips removed from the queue UI this session (source files on disk are never deleted).
    private var dismissed: Set<URL> = []
    /// Masters dropped together with a video: linked instead of auto-matched once the copy is indexed.
    private var pendingMasters: [URL: URL] = [:]
    private var pendingSelect: URL?
    /// Latest analysis per clip; an older run that finishes late (auto-match vs a dropped master) is discarded.
    private var runs: [URL: UUID] = [:]
    /// Per-clip undo/redo stacks for Sync mode edits (`⌘Z` / `⇧⌘Z`).
    private var undoStacks: [Clip.ID: [ClipEdit]] = [:]
    private var redoStacks: [Clip.ID: [ClipEdit]] = [:]
    private var dragBaseline: [Clip.ID: ClipEdit] = [:]

    var canUndo: Bool { selection.map { !(undoStacks[$0]?.isEmpty ?? true) } ?? false }
    var canRedo: Bool { selection.map { !(redoStacks[$0]?.isEmpty ?? true) } ?? false }

    func undo() {
        guard let id = selection, let i = clips.firstIndex(where: { $0.id == id }),
              var stack = undoStacks[id], let prev = stack.popLast() else { return }
        dragBaseline.removeValue(forKey: id)
        undoStacks[id] = stack
        redoStacks[id, default: []].append(clips[i].edit)
        clips[i].edit = prev
        if let a = clips[i].analysis { ClipPipeline.save(.init(analysis: a, edit: prev), for: id) }
    }

    func redo() {
        guard let id = selection, let i = clips.firstIndex(where: { $0.id == id }),
              var stack = redoStacks[id], let next = stack.popLast() else { return }
        dragBaseline.removeValue(forKey: id)
        redoStacks[id] = stack
        undoStacks[id, default: []].append(clips[i].edit)
        clips[i].edit = next
        if let a = clips[i].analysis { ClipPipeline.save(.init(analysis: a, edit: next), for: id) }
    }

    /// Triggers an immediate scan and selects a newly generated file (e.g. Audio-Only Promo Reel) once scanned.
    func selectCreatedClip(_ url: URL) {
        pendingSelect = url.standardizedFileURL
        scan()
    }

    struct CaptionRun {
        let id = UUID()
        var label = "Preparing audio…"
        var progress = 0.0
        var task: Task<Void, Never>?
    }
    private(set) var captionRuns: [Clip.ID: CaptionRun] = [:]
    private(set) var reframing = Set<Clip.ID>()
    private(set) var failedLinks = Set<Clip.ID>()
    var captionErrors: [Clip.ID: any Error] = [:]

    var selected: Clip? { clips.first { $0.id == selection } }

    func selectFX(_ id: FXClip.ID?) {
        selectedFX = id
        if id != nil { selectedCaption = nil }
    }

    func selectCaption(_ id: CaptionLine.ID?) {
        selectedCaption = id
        if id != nil { selectedFX = nil }
    }

    func clearTimelineSelection() {
        selectedFX = nil
        selectedCaption = nil
    }

    /// Deletes the selected FX block or caption line on the active Sync clip; returns true when something was deleted.
    @discardableResult
    func deleteSelectedTimelineItem() -> Bool {
        guard let clipID = selection else { return false }
        if let fxID = selectedFX {
            updateEdit(clipID) { $0.fxClips.removeAll { $0.id == fxID } }
            selectedFX = nil
            return true
        }
        if let capID = selectedCaption {
            updateEdit(clipID) { $0.captions.removeAll { $0.id == capID } }
            selectedCaption = nil
            return true
        }
        return false
    }

    func watch(_ path: String) {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        guard url != folder else { return }
        stop()
        folder = url
        for id in Array(captionRuns.keys) { cancelCaptions(id) }
        captionErrors.removeAll()
        undoStacks.removeAll()
        redoStacks.removeAll()
        dragBaseline.removeAll()
        clips = []
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let queue = Unmanaged<DropQueue>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { queue.scan() }  // stream is scheduled on the main queue
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let s = FSEventStreamCreate(nil, callback, &ctx, [url.path] as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, flags) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        stream = s
        scan()
    }

    func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }

    func revealDropFolder() {
        if let folder { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
    }

    /// Videos dropped on the window or picked with Add: copied into the Drop Folder (an APFS clone, so instant on the
    /// same volume) and indexed by FSEvents like any other drop. An audio file in the same drop becomes their master;
    /// an audio file on its own links to the selected clip.
    func add(_ urls: [URL]) {
        guard let folder else { return }
        let videos = urls.filter { Self.videoExtensions.contains($0.pathExtension.lowercased()) }
        let master = urls.first { AudioSyncEngine.audioExtensions.contains($0.pathExtension.lowercased()) }
        guard !videos.isEmpty else {
            if let master, let id = selection { link(master: master, to: id) }
            return
        }
        Task {
            for src in videos {
                guard let dest = try? await Task.detached(operation: { try Self.copyIn(src, to: folder) }).value else {
                    Logger.app.error("import copy failed: \(src.lastPathComponent, privacy: .public)")
                    continue
                }
                if let master { link(master: master, to: dest) }
                pendingSelect = dest
            }
            scan()
        }
    }

    func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .audio]
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Pick videos, plus the track's audio file to sync them to it."
        if panel.runModal() == .OK { add(panel.urls) }
    }

    nonisolated static func copyIn(_ src: URL, to folder: URL) throws -> URL {
        let fm = FileManager.default
        if src.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path { return src.standardizedFileURL }
        func bytes(_ u: URL) -> Int? { try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize }
        let base = src.deletingPathExtension().lastPathComponent, ext = src.pathExtension
        var dest = folder.appendingPathComponent(src.lastPathComponent), n = 2
        while fm.fileExists(atPath: dest.path) {
            if bytes(dest) == bytes(src) { return dest.standardizedFileURL }  // same file dropped again
            dest = folder.appendingPathComponent("\(base) \(n).\(ext)")
            n += 1
        }
        try fm.copyItem(at: src, to: dest)
        return dest.standardizedFileURL
    }

    /// Reconciles `clips` with the folder contents (top level only).
    func scan() {
        guard let folder else { return }
        let found = ((try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles])) ?? [])
            .filter { Self.videoExtensions.contains($0.pathExtension.lowercased()) }
            .map(\.standardizedFileURL)
            .filter { !dismissed.contains($0) }
        let present = Set(found)
        for id in Array(captionRuns.keys) where !present.contains(id) { cancelCaptions(id) }
        withAnimation(Theme.Motion.enter) {
            clips.removeAll { !present.contains($0.url) }
            for url in found where !clips.contains(where: { $0.url == url }) {
                clips.insert(Clip(url: url), at: 0)
            }
        }
        if let p = pendingSelect, present.contains(p) {
            selection = p
            pendingSelect = nil
        } else if selection.map({ !present.contains($0) }) ?? true {
            // Fresh start (default): clips stay in the rail, nothing opens until picked or newly dropped.
            let startFresh = UserDefaults.standard.object(forKey: Prefs.startFresh) as? Bool ?? true
            selection = startFresh ? nil : clips.first?.id
        }
        for clip in clips where clip.thumb == nil && !indexing.contains(clip.url) {
            indexing.insert(clip.url)
            Task { await index(clip.url) }
        }
    }

    private func index(_ url: URL) async {
        defer { indexing.remove(url) }
        let result = try? await Self.probe(url)
        guard let i = clips.firstIndex(where: { $0.url == url }) else { return }
        // Unreadable usually means the file is still copying; the next FSEvent retries it.
        guard let result else { return }
        withAnimation(Theme.Motion.enter) {
            clips[i].duration = result.duration
            clips[i].size = result.size
            clips[i].fps = result.fps
            clips[i].thumb = result.thumb
        }
        if pendingMasters[url] == nil, let cached = ClipPipeline.load(url) {
            withAnimation(Theme.Motion.enter) {
                clips[i].analysis = cached.analysis
                clips[i].edit = cached.edit
                clips[i].status = .ready
            }
        } else {
            await analyze(url, master: pendingMasters.removeValue(forKey: url))
        }
    }

    /// Runs sync + analysis off the main actor; `master` forces a manual link (keeps the user's trims).
    private func analyze(_ url: URL, master: URL?) async {
        guard let duration = clips.first(where: { $0.url == url })?.duration else { return }
        let run = UUID()
        runs[url] = run
        failedLinks.remove(url)
        setStatus(url, .processing)
        let analysis = await ClipPipeline.run(url, duration: duration, master: master) { [weak self] synced in
            guard let self, self.runs[url] == run, let i = self.clips.firstIndex(where: { $0.url == url }) else { return }
            guard master == nil || synced.masterPath != nil else { return }
            withAnimation(Theme.Motion.enter) {
                if self.clips[i].analysis?.masterPath != synced.masterPath {
                    self.clips[i].edit.vocalPath = nil
                    if self.clips[i].edit.captionSource != .camera { self.clips[i].edit.captionSource = .automatic }
                }
                self.clips[i].analysis = synced
                if synced.masterPath != nil { self.clips[i].status = .synced }
            }
        }
        guard runs[url] == run, let i = clips.firstIndex(where: { $0.url == url }) else { return }
        runs[url] = nil
        if master != nil, analysis.masterPath == nil {
            failedLinks.insert(url)
            if clips[i].analysis == nil {
                clips[i].analysis = analysis
                ClipPipeline.save(.init(analysis: analysis, edit: clips[i].edit), for: url)
            }
            clips[i].status = .ready
            return
        }
        withAnimation(Theme.Motion.enter) {
            clips[i].analysis = analysis
            if master != nil { clips[i].edit.nudge = 0 }
            clips[i].status = .ready
        }
        ClipPipeline.save(.init(analysis: analysis, edit: clips[i].edit), for: url)
    }

    func setStatus(_ url: URL, _ s: Clip.Status) {
        if let i = clips.firstIndex(where: { $0.url == url }) { withAnimation(Theme.Motion.short) { clips[i].status = s } }
    }

    /// Manual link / swap of the master (drag-drop or file picker). The master file is only read.
    func link(master: URL, to id: Clip.ID) {
        // Still being indexed: index() picks the master up as soon as the duration is known.
        if clips.first(where: { $0.id == id })?.duration == nil { pendingMasters[id] = master; return }
        Task { await analyze(id, master: master) }
    }

    /// Free edit: bakes the slide (plus any nudge) into the master offset, then re-measures beats and loudness there.
    func slideMaster(_ id: Clip.ID, by delta: Double) {
        guard let i = clips.firstIndex(where: { $0.id == id }), var a = clips[i].analysis, a.masterPath != nil,
              let duration = clips[i].duration else { return }
        let shift = clips[i].edit.nudge + delta
        a.offset = ((a.offset + shift) * 1e6).rounded() / 1e6
        // Shift the old grid so the lane stays put until the new one lands.
        a.grid = a.grid.map { BeatGrid(bpm: $0.bpm, beats: $0.beats.map { $0 - shift }, drop: $0.drop.map { $0 - shift }) }
        a.lufs = nil
        a.truePeak = nil
        clips[i].analysis = a
        clips[i].edit.nudge = 0
        clips[i].edit.vocalPath = nil
        clips[i].edit.captionSource = .automatic
        ClipPipeline.save(.init(analysis: a, edit: clips[i].edit), for: id)
        Task {
            let measured = await ClipPipeline.remeasure(a, duration: duration)
            // A newer slide or relink wins.
            guard let j = clips.firstIndex(where: { $0.id == id }), clips[j].analysis == a else { return }
            withAnimation(Theme.Motion.short) { clips[j].analysis = measured }
            ClipPipeline.save(.init(analysis: measured, edit: clips[j].edit), for: id)
        }
    }

    /// Edits are cheap state; `persist: false` while a drag is in flight, then once on release.
    func updateEdit(_ id: Clip.ID, persist: Bool = true, _ change: (inout ClipEdit) -> Void) {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return }
        let before = clips[i].edit
        if !persist, dragBaseline[id] == nil {
            dragBaseline[id] = before
        }
        change(&clips[i].edit)
        if persist {
            let undoFrom = dragBaseline.removeValue(forKey: id) ?? before
            if clips[i].edit != undoFrom {
                var stack = undoStacks[id] ?? []
                stack.append(undoFrom)
                if stack.count > 60 { stack.removeFirst() }
                undoStacks[id] = stack
                redoStacks[id] = []
            }
            if let a = clips[i].analysis { ClipPipeline.save(.init(analysis: a, edit: clips[i].edit), for: id) }
        }
    }

    func copyToPasteboard(_ id: Clip.ID) {
        guard let clip = clips.first(where: { $0.id == id }) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([clip.url as NSURL])
    }

    /// Duplicates a clip inside the Drop Folder (APFS clone) and selects the copy.
    func duplicate(_ id: Clip.ID) {
        guard let folder, let clip = clips.first(where: { $0.id == id }) else { return }
        let src = clip.url
        Task {
            let dest: URL? = await Task.detached {
                let fm = FileManager.default
                let base = src.deletingPathExtension().lastPathComponent, ext = src.pathExtension
                var n = 2
                var out = folder.appendingPathComponent("\(base) copy.\(ext)")
                while fm.fileExists(atPath: out.path) {
                    out = folder.appendingPathComponent("\(base) copy \(n).\(ext)")
                    n += 1
                }
                try? fm.copyItem(at: src, to: out)
                return fm.fileExists(atPath: out.path) ? out.standardizedFileURL : nil
            }.value
            if let dest {
                pendingSelect = dest
                scan()
            }
        }
    }

    func resetEdit(_ id: Clip.ID) {
        updateEdit(id) { $0 = ClipEdit() }
    }

    func pickMaster(for id: Clip.ID) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.directoryURL = URL(fileURLWithPath: UserDefaults.standard.string(forKey: Prefs.mastersFolder) ?? Prefs.defaultMastersFolder)
        if panel.runModal() == .OK, let url = panel.url { link(master: url, to: id) }
    }

    /// Removes a clip from the Drop Queue UI without touching the file on disk.
    func removeFromQueue(_ id: Clip.ID) {
        cancelCaptions(id)
        undoStacks.removeValue(forKey: id)
        redoStacks.removeValue(forKey: id)
        dragBaseline.removeValue(forKey: id)
        dismissed.insert(id)
        withAnimation(Theme.Motion.short) {
            clips.removeAll { $0.id == id }
            if selection == id { selection = nil }
        }
    }

    /// Clears the active clip from the Sync timeline/stage without removing it from the Drop Queue or disk.
    func clearFromTimeline() {
        withAnimation(Theme.Motion.short) { selection = nil }
    }

    func copyAttributes(_ id: Clip.ID) {
        guard let clip = clips.first(where: { $0.id == id }) else { return }
        copiedAttributes = clip.edit
    }

    /// Pastes FX, caption style/layout, loudness, and blend onto another clip (keeps its trim, nudge, and caption words).
    func pasteAttributes(to id: Clip.ID) {
        guard let src = copiedAttributes, let dest = clips.first(where: { $0.id == id }) else { return }
        let maxEnd = dest.duration ?? .infinity
        updateEdit(id) { e in
            e.fx = src.fx
            e.fxClips = src.fxClips.compactMap { item in
                guard item.start < maxEnd - 0.15 else { return nil }
                return FXClip(fx: item.fx, track: item.track, start: item.start, end: min(maxEnd, item.end),
                              intensity: item.intensity, speed: item.speed)
            }
            e.fxFromDrop = src.fxFromDrop
            e.fxIntensity = src.fxIntensity
            e.fxSpeed = src.fxSpeed
            e.captionStyle = src.captionStyle
            e.captionPosition = src.captionPosition
            e.captionSize = src.captionSize
            e.blend = src.blend
            e.loudness = src.loudness
            e.truePeak = src.truePeak
        }
    }

    /// Snaps Trim In to 4 bars (16 beats) before the detected drop (or earliest available beat before drop).
    func snapTrimBeforeDrop(_ id: Clip.ID) {
        guard let clip = clips.first(where: { $0.id == id }),
              let grid = clip.analysis?.grid, let drop = grid.drop else { return }
        let shift = clip.edit.nudge
        let beats = grid.beats.map { $0 - shift }
        let target: Double
        if let dropIdx = beats.firstIndex(where: { $0 >= drop - shift - 0.05 }) {
            target = beats[max(0, dropIdx - 16)]
        } else {
            target = max(0, drop - shift - 4.0)
        }
        updateEdit(id) { $0.trimIn = min(max(0, target), clip.trimOut - 0.5) }
    }

    /// Snaps Trim Out to the next beat after `time` (clamped to clip duration).
    func snapTrimOutToBeat(_ id: Clip.ID, after time: Double) {
        guard let clip = clips.first(where: { $0.id == id }), let duration = clip.duration,
              let grid = clip.analysis?.grid else { return }
        let shift = clip.edit.nudge
        let beats = grid.beats.map { $0 - shift }
        guard let next = beats.first(where: { $0 > max(time, clip.edit.trimIn + 0.5) }) else { return }
        updateEdit(id) { $0.trimOut = min(duration, next) }
    }

    /// Re-runs auto-sync and analysis on this clip.
    func resync(_ id: Clip.ID) {
        Task { await analyze(id, master: nil) }
    }

    /// Detaches the linked master audio while keeping camera audio and trims.
    func unlinkMaster(_ id: Clip.ID) {
        guard let i = clips.firstIndex(where: { $0.id == id }), var a = clips[i].analysis else { return }
        runs[id] = nil
        failedLinks.remove(id)
        clips[i].status = .ready
        a.masterPath = nil
        a.offset = 0
        a.confidence = 0
        a.grid = nil
        a.peaks = []
        a.peaksRate = nil
        a.transientCamera = []
        a.transientMaster = []
        a.lufs = nil
        a.truePeak = nil
        clips[i].analysis = a
        clips[i].edit.nudge = 0
        clips[i].edit.vocalPath = nil
        clips[i].edit.captionSource = .automatic
        ClipPipeline.save(.init(analysis: a, edit: clips[i].edit), for: id)
    }

    func cancelCaptions(_ id: Clip.ID) {
        captionRuns.removeValue(forKey: id)?.task?.cancel()
        captionErrors[id] = nil
    }

    /// Toggles on-device Vision Smart Reframe; analyzes subject motion once and caches keyframes in ClipEdit.
    func toggleSmartReframe(_ id: Clip.ID) {
        guard let clip = clips.first(where: { $0.id == id }), let duration = clip.duration else { return }
        if clip.edit.smartReframe {
            updateEdit(id) { $0.smartReframe = false }
            return
        }
        if !clip.edit.reframeKeyframes.isEmpty {
            updateEdit(id) { $0.smartReframe = true }
            return
        }
        guard !reframing.contains(id) else { return }
        reframing.insert(id)
        let url = clip.url
        Task {
            defer { reframing.remove(id) }
            let keyframes = await SmartReframe.analyze(url, duration: duration)
            guard !Task.isCancelled else { return }
            updateEdit(id) {
                $0.reframeKeyframes = keyframes
                $0.smartReframe = !keyframes.isEmpty
            }
        }
    }

    /// Runs auto-captions directly on a clip (uses linked Genius/saved lyrics if present).
    func autoTranscribe(_ id: Clip.ID) {
        guard let clip = clips.first(where: { $0.id == id }) else { return }
        let d = UserDefaults.standard
        let model = Transcriber.model(d.string(forKey: Prefs.whisperModel))
        let dict = (d.string(forKey: Prefs.dictionary) ?? Prefs.defaultDictionary)
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let source = Transcriber.source(for: clip)
        let linkedLyrics = (d.dictionary(forKey: Prefs.lyrics) as? [String: String])?[source.lyricsKey]
        cancelCaptions(id)
        var run = CaptionRun()
        let token = run.id
        run.task = Task {
            defer { if captionRuns[id]?.id == token { captionRuns[id] = nil } }
            do {
                let words = try await Transcriber.transcribe(clip, model: model, dictionary: dict) { [weak self = self] label, progress in
                    Task { @MainActor in
                        guard let self, self.captionRuns[id]?.id == token else { return }
                        self.captionRuns[id]?.label = label
                        self.captionRuns[id]?.progress = progress
                    }
                }
                guard !Task.isCancelled, let current = clips.first(where: { $0.id == id }) else { return }
                let aligned = linkedLyrics.flatMap { Lyrics.align(words, to: $0) }
                let lines = Captions.normalized(aligned ?? Captions.group(words))
                guard !lines.isEmpty else { throw Transcriber.Failure.noSpeech }
                guard source == Transcriber.source(for: current),
                      Captions.canReplace(current.edit.captions, snapshot: clip.edit.captions, with: lines)
                else { throw Transcriber.Failure.changed }
                updateEdit(id) { $0.captions = lines }
                if linkedLyrics != nil && aligned == nil { captionErrors[id] = Transcriber.Failure.lyricsMismatch }
            } catch {
                if !Task.isCancelled { captionErrors[id] = error }
            }
        }
        captionRuns[id] = run
    }

    /// Drops a timed FX span onto a clip's FX lane at `start` (auto-bumping to a new FX layer on overlap).
    @discardableResult
    func addFXClip(_ fx: FX, to id: Clip.ID, at start: Double, track: Int = 0, duration span: Double = 2.0,
                   intensity: Double? = nil, speed: Double? = nil) -> FXClip.ID? {
        guard let clip = clips.first(where: { $0.id == id }) else { return nil }
        let maxEnd = clip.duration ?? (start + span)
        let s = min(max(0, start), max(0, maxEnd - 0.25))
        let e = min(maxEnd, max(s + 0.25, s + span))
        let item = FXClip(fx: fx, track: track, start: s, end: e,
                          intensity: intensity ?? clip.edit.fxIntensity, speed: speed ?? clip.edit.fxSpeed)
        updateEdit(id) { $0.insertFX(item) }
        if selection == id { selectFX(item.id) }
        return item.id
    }

    func updateFXClip(_ fxID: FXClip.ID, in id: Clip.ID, persist: Bool = true, _ mutate: (inout FXClip) -> Void) {
        updateEdit(id, persist: persist) { e in
            guard let i = e.fxClips.firstIndex(where: { $0.id == fxID }) else { return }
            var copy = e.fxClips[i]
            mutate(&copy)
            e.updateFX(copy)
        }
    }

    nonisolated static func probe(_ url: URL) async throws -> (duration: Double, size: CGSize, fps: Double, thumb: URL) {
        let asset = AVURLAsset(url: url)
        let (duration, tracks) = try await asset.load(.duration, .tracks)
        guard duration.seconds.isFinite, duration.seconds > 0,
              let video = tracks.first(where: { $0.mediaType == .video }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let (natural, transform, rawFPS) = try await video.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let fps = (rawFPS.isFinite && rawFPS > 0) ? Double(rawFPS) : 30.0
        let size = natural.applying(transform)

        let thumb = try ClipPipeline.cacheURL(for: url, "thumb.jpg")
        if !FileManager.default.fileExists(atPath: thumb.path) {
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 480, height: 480)
            let at = CMTime(seconds: min(1, duration.seconds / 2), preferredTimescale: 600)
            let (cg, _) = try await gen.image(at: at)
            let rep = NSBitmapImageRep(cgImage: cg)
            try rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])?.write(to: thumb, options: .atomic)
        }
        return (duration.seconds, CGSize(width: abs(size.width), height: abs(size.height)), fps, thumb)
    }
}
