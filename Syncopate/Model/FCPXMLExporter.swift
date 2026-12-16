import Foundation

/// Exports an Editor `Project` timeline as Final Cut Pro XML v1.10 (`.fcpxml`),
/// compatible with Final Cut Pro, DaVinci Resolve, and Adobe Premiere Pro.
enum FCPXMLExporter {
    static func xmlEscaped(_ string: String) -> String {
        // Strip illegal XML 1.0 ASCII control characters (< 0x20 except tab, LF, CR).
        let filtered = String(string.unicodeScalars.filter { s in
            s.value >= 0x20 || s.value == 0x09 || s.value == 0x0A || s.value == 0x0D
        })
        return filtered
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    /// Converts seconds to non-negative integer frames at `fps`.
    static func frames(_ seconds: Double, fps: Int = 30) -> Int {
        let rate = max(1, fps)
        let clamped = seconds.isFinite ? max(0, seconds) : 0
        return Int((clamped * Double(rate)).rounded())
    }

    /// Frame-aligned FCPXML rational time string (e.g. `3000/3000s` at 30 fps).
    static func rationalFrames(_ frameCount: Int, fps: Int = 30) -> String {
        let rate = max(1, fps)
        let f = max(0, frameCount)
        return "\(f * 100)/\(rate * 100)s"
    }

    static func rational(_ seconds: Double, fps: Int = 30) -> String {
        rationalFrames(frames(seconds, fps: fps), fps: fps)
    }

    static func generate(project: Project, name: String = "Syncopate Timeline", fps: Int = 30) -> String {
        let rate = max(1, fps)
        let canvas = project.canvas
        let w = Int(canvas.width)
        let h = Int(canvas.height)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = trimmedName.isEmpty ? "Syncopate Timeline" : trimmedName
        let activeClips = project.clips.filter { $0.enabled && frames($0.length, fps: rate) >= 1 }

        // 1. Collect deduplicated media assets in deterministic order with frame-safe duration bounds.
        var assetIDs: [String: String] = [:]
        var orderedAssets: [(id: String, path: String, hasVideo: Bool, durationFrames: Int)] = []
        for clip in activeClips.sorted(by: { ($0.start, $0.track, $0.path) < ($1.start, $1.track, $1.path) }) {
            let neededFrames = max(
                1,
                frames(clip.sourceDuration, fps: rate),
                frames(clip.sourceIn, fps: rate) + max(1, frames(clip.length, fps: rate))
            )
            if let existing = assetIDs[clip.path] {
                if let idx = orderedAssets.firstIndex(where: { $0.id == existing }) {
                    orderedAssets[idx].hasVideo = orderedAssets[idx].hasVideo || clip.hasVideo
                    orderedAssets[idx].durationFrames = max(orderedAssets[idx].durationFrames, neededFrames)
                }
            } else {
                let id = "r\(orderedAssets.count + 2)"
                assetIDs[clip.path] = id
                orderedAssets.append((id, clip.path, clip.hasVideo, neededFrames))
            }
        }

        // 2. Partition into primary storyline (V1 video clips) and connected clips (overlays & audio).
        let primaryClips = activeClips
            .filter { $0.track == 0 && $0.hasVideo }
            .sorted { $0.start < $1.start }
        let connectedClips = activeClips
            .filter { !($0.track == 0 && $0.hasVideo) }
            .sorted { ($0.start, $0.track) < ($1.start, $1.track) }
        let targetTotalFrames = max(1, frames(project.duration, fps: rate))

        // Build primary storyline strictly in integer frames so spine sums match `<sequence duration>` and zero-frame gaps never appear.
        struct SpineItem {
            var clip: TrackClip?  // nil = gap
            var offsetFrames: Int
            var durationFrames: Int
            var endFrames: Int { offsetFrames + durationFrames }
        }
        var spine: [SpineItem] = []
        var cursorFrames = 0
        for clip in primaryClips {
            let startF = frames(clip.start, fps: rate)
            let endF = max(startF + 1, frames(clip.end, fps: rate))
            if startF > cursorFrames {
                spine.append(SpineItem(clip: nil, offsetFrames: cursorFrames, durationFrames: startF - cursorFrames))
                cursorFrames = startF
            }
            let effectiveStart = max(cursorFrames, startF)
            let durF = max(1, endF - effectiveStart)
            spine.append(SpineItem(clip: clip, offsetFrames: effectiveStart, durationFrames: durF))
            cursorFrames = effectiveStart + durF
        }
        if spine.isEmpty || cursorFrames < targetTotalFrames {
            spine.append(SpineItem(clip: nil, offsetFrames: cursorFrames, durationFrames: max(1, targetTotalFrames - cursorFrames)))
            cursorFrames = spine.last!.endFrames
        }
        let sequenceTotalFrames = max(1, cursorFrames)

        // Map each connected clip & caption marker to the spine item covering its frame start.
        func anchorIndex(for frame: Int) -> Int {
            if let i = spine.firstIndex(where: { frame >= $0.offsetFrames && frame < $0.endFrames }) {
                return i
            }
            return max(0, spine.count - 1)
        }

        // Pre-assign non-overlapping global lanes for connected audio clips so clips spanning across spine items never collide.
        var audioLaneSpans: [Int: [Range<Int>]] = [:]
        func allocateAudioLane(start: Int, end: Int) -> Int {
            var lane = -1
            while true {
                let spans = audioLaneSpans[lane] ?? []
                if !spans.contains(where: { start < $0.upperBound && end > $0.lowerBound }) {
                    audioLaneSpans[lane, default: []].append(start..<end)
                    return lane
                }
                lane -= 1
            }
        }

        var connectedByAnchor: [Int: [(clip: TrackClip, lane: Int, startFrames: Int, durFrames: Int)]] = [:]
        for c in connectedClips {
            let startF = frames(c.start, fps: rate)
            let durF = max(1, frames(c.length, fps: rate))
            let lane = c.hasVideo ? max(1, c.track) : allocateAudioLane(start: startF, end: startF + durF)
            connectedByAnchor[anchorIndex(for: startF), default: []].append((c, lane, startF, durF))
        }
        var markersByAnchor: [Int: [CaptionLine]] = [:]
        for line in project.captions where !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            markersByAnchor[anchorIndex(for: frames(line.start, fps: rate)), default: []].append(line)
        }

        // 3. Emit valid FCPXML 1.10.
        var xml: [String] = [
            #"<?xml version="1.0" encoding="UTF-8"?>"#,
            #"<!DOCTYPE fcpxml>"#,
            #"<fcpxml version="1.10">"#,
            #"  <resources>"#,
            #"    <format id="r1" name="FFVideoFormat\#(w)x\#(h)p\#(rate)" frameDuration="100/\#(rate * 100)s" width="\#(w)" height="\#(h)"/>"#,
        ]

        for asset in orderedAssets {
            let fileURL = URL(fileURLWithPath: asset.path).absoluteString
            let assetName = URL(fileURLWithPath: asset.path).deletingPathExtension().lastPathComponent
            let hv = asset.hasVideo ? "1" : "0"
            xml.append(#"    <asset id="\#(asset.id)" name="\#(xmlEscaped(assetName))" start="0s" duration="\#(rationalFrames(asset.durationFrames, fps: rate))" hasVideo="\#(hv)" hasAudio="1" audioSources="1" audioChannels="2" audioRate="48000">"#)
            xml.append(#"      <media-rep kind="original-media" src="\#(xmlEscaped(fileURL))"/>"#)
            xml.append(#"    </asset>"#)
        }
        xml.append(#"  </resources>"#)
        xml.append(#"  <library>"#)
        xml.append(#"    <event name="Syncopate">"#)
        xml.append(#"      <project name="\#(xmlEscaped(cleanName))">"#)
        xml.append(#"        <sequence format="r1" duration="\#(rationalFrames(sequenceTotalFrames, fps: rate))" tcStart="0s" tcFormat="NDF" audioLayout="stereo" audioRate="48k">"#)
        xml.append(#"          <spine>"#)

        for (idx, item) in spine.enumerated() {
            let attached = connectedByAnchor[idx] ?? []
            let markers = markersByAnchor[idx] ?? []
            let hasChildren = !attached.isEmpty || !markers.isEmpty
            let baseStartFrames = item.clip.map { frames($0.sourceIn, fps: rate) } ?? 0

            let openTag: String
            let closeTag: String
            if let c = item.clip, let ref = assetIDs[c.path] {
                openTag = #"<asset-clip ref="\#(ref)" offset="\#(rationalFrames(item.offsetFrames, fps: rate))" name="\#(xmlEscaped(c.name))" start="\#(rationalFrames(baseStartFrames, fps: rate))" duration="\#(rationalFrames(item.durationFrames, fps: rate))""#
                closeTag = "</asset-clip>"
            } else {
                openTag = #"<gap name="Gap" offset="\#(rationalFrames(item.offsetFrames, fps: rate))" start="0s" duration="\#(rationalFrames(item.durationFrames, fps: rate))""#
                closeTag = "</gap>"
            }

            if !hasChildren {
                xml.append("            \(openTag)/>")
                continue
            }

            xml.append("            \(openTag)>")
            for entry in attached {
                let child = entry.clip
                guard let ref = assetIDs[child.path] else { continue }
                let childOffsetF = baseStartFrames + max(0, entry.startFrames - item.offsetFrames)
                let childStartF = frames(child.sourceIn, fps: rate)
                xml.append(#"              <asset-clip ref="\#(ref)" lane="\#(entry.lane)" offset="\#(rationalFrames(childOffsetF, fps: rate))" name="\#(xmlEscaped(child.name))" start="\#(rationalFrames(childStartF, fps: rate))" duration="\#(rationalFrames(entry.durFrames, fps: rate))"/>"#)
            }
            for line in markers {
                let markerStartF = baseStartFrames + max(0, frames(line.start, fps: rate) - item.offsetFrames)
                let markerDurF = max(1, frames(line.end - line.start, fps: rate))
                xml.append(#"              <marker start="\#(rationalFrames(markerStartF, fps: rate))" duration="\#(rationalFrames(markerDurF, fps: rate))" value="\#(xmlEscaped(line.text))"/>"#)
            }
            xml.append("            \(closeTag)")
        }

        xml.append(#"          </spine>"#)
        xml.append(#"        </sequence>"#)
        xml.append(#"      </project>"#)
        xml.append(#"    </event>"#)
        xml.append(#"  </library>"#)
        xml.append(#"</fcpxml>"#)
        return xml.joined(separator: "\n") + "\n"
    }
}
