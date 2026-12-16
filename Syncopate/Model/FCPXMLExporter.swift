import Foundation

/// Exports an Editor `Project` timeline as Final Cut Pro XML v1.10 (`.fcpxml`),
/// compatible with Final Cut Pro, DaVinci Resolve, and Adobe Premiere Pro.
enum FCPXMLExporter {
    static func xmlEscaped(_ string: String) -> String {
        string
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    /// Frame-aligned FCPXML rational time string (e.g. `3000/3000s` at 30 fps).
    static func rational(_ seconds: Double, fps: Int = 30) -> String {
        let rate = max(1, fps)
        let clamped = seconds.isFinite ? max(0, seconds) : 0
        let frames = Int((clamped * Double(rate)).rounded())
        return "\(frames * 100)/\(rate * 100)s"
    }

    static func generate(project: Project, name: String = "Syncopate Timeline", fps: Int = 30) -> String {
        let rate = max(1, fps)
        let canvas = project.canvas
        let w = Int(canvas.width)
        let h = Int(canvas.height)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Syncopate Timeline" : name
        let activeClips = project.clips.filter { $0.enabled && $0.length > 0.01 }

        // 1. Collect deduplicated media assets in deterministic order.
        var assetIDs: [String: String] = [:]
        var orderedAssets: [(id: String, path: String, hasVideo: Bool, duration: Double)] = []
        for clip in activeClips.sorted(by: { ($0.start, $0.track, $0.path) < ($1.start, $1.track, $1.path) }) {
            if let existing = assetIDs[clip.path] {
                if let idx = orderedAssets.firstIndex(where: { $0.id == existing }) {
                    orderedAssets[idx].hasVideo = orderedAssets[idx].hasVideo || clip.hasVideo
                    orderedAssets[idx].duration = max(orderedAssets[idx].duration, clip.sourceDuration)
                }
            } else {
                let id = "r\(orderedAssets.count + 2)"
                assetIDs[clip.path] = id
                orderedAssets.append((id, clip.path, clip.hasVideo, max(clip.sourceDuration, clip.sourceIn + clip.length)))
            }
        }

        // 2. Partition into primary storyline (V1 video clips) and connected clips (overlays & audio).
        let primaryClips = activeClips
            .filter { $0.track == 0 && $0.hasVideo }
            .sorted { $0.start < $1.start }
        let connectedClips = activeClips
            .filter { !($0.track == 0 && $0.hasVideo) }
            .sorted { ($0.start, $0.track) < ($1.start, $1.track) }
        let totalDuration = max(project.duration, 1.0 / Double(rate))

        // Build primary storyline segments (clips + gaps) so every connected clip and caption marker has a spine anchor.
        struct SpineItem {
            var clip: TrackClip?  // nil = gap
            var offset: Double
            var duration: Double
        }
        var spine: [SpineItem] = []
        var cursor = 0.0
        for clip in primaryClips {
            if clip.start > cursor + 0.005 {
                spine.append(SpineItem(clip: nil, offset: cursor, duration: clip.start - cursor))
            }
            let effectiveStart = max(cursor, clip.start)
            let dur = max(1.0 / Double(rate), clip.end - effectiveStart)
            spine.append(SpineItem(clip: clip, offset: effectiveStart, duration: dur))
            cursor = effectiveStart + dur
        }
        if spine.isEmpty || cursor < totalDuration - 0.005 {
            spine.append(SpineItem(clip: nil, offset: cursor, duration: max(1.0 / Double(rate), totalDuration - cursor)))
        }

        // Map each connected clip & caption marker to the spine item covering its start time.
        func anchorIndex(for time: Double) -> Int {
            if let i = spine.firstIndex(where: { time >= $0.offset - 0.005 && time < $0.offset + $0.duration + 0.005 }) {
                return i
            }
            return max(0, spine.count - 1)
        }

        var connectedByAnchor: [Int: [TrackClip]] = [:]
        for c in connectedClips {
            connectedByAnchor[anchorIndex(for: c.start), default: []].append(c)
        }
        var markersByAnchor: [Int: [CaptionLine]] = [:]
        for line in project.captions where !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            markersByAnchor[anchorIndex(for: line.start), default: []].append(line)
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
            xml.append(#"    <asset id="\#(asset.id)" name="\#(xmlEscaped(assetName))" start="0s" duration="\#(rational(asset.duration, fps: rate))" hasVideo="\#(hv)" hasAudio="1" audioSources="1" audioChannels="2" audioRate="48000">"#)
            xml.append(#"      <media-rep kind="original-media" src="\#(xmlEscaped(fileURL))"/>"#)
            xml.append(#"    </asset>"#)
        }
        xml.append(#"  </resources>"#)
        xml.append(#"  <library>"#)
        xml.append(#"    <event name="Syncopate">"#)
        xml.append(#"      <project name="\#(xmlEscaped(cleanName))">"#)
        xml.append(#"        <sequence format="r1" duration="\#(rational(totalDuration, fps: rate))" tcStart="0s" tcFormat="NDF" audioLayout="stereo" audioRate="48k">"#)
        xml.append(#"          <spine>"#)

        // Assign distinct lanes for connected clips: video overlays -> +1, +2...; audio-only -> -1, -2...
        for (idx, item) in spine.enumerated() {
            let attached = connectedByAnchor[idx] ?? []
            let markers = markersByAnchor[idx] ?? []
            let hasChildren = !attached.isEmpty || !markers.isEmpty
            let baseStart = item.clip?.sourceIn ?? 0.0

            let openTag: String
            let closeTag: String
            if let c = item.clip, let ref = assetIDs[c.path] {
                openTag = #"<asset-clip ref="\#(ref)" offset="\#(rational(item.offset, fps: rate))" name="\#(xmlEscaped(c.name))" start="\#(rational(c.sourceIn, fps: rate))" duration="\#(rational(item.duration, fps: rate))""#
                closeTag = "</asset-clip>"
            } else {
                openTag = #"<gap name="Gap" offset="\#(rational(item.offset, fps: rate))" start="0s" duration="\#(rational(item.duration, fps: rate))""#
                closeTag = "</gap>"
            }

            if !hasChildren {
                xml.append("            \(openTag)/>")
                continue
            }

            xml.append("            \(openTag)>")
            var audioLaneCounter = 0
            for child in attached {
                guard let ref = assetIDs[child.path] else { continue }
                let lane: Int
                if child.hasVideo {
                    lane = max(1, child.track)
                } else {
                    audioLaneCounter += 1
                    lane = -audioLaneCounter
                }
                let childOffset = baseStart + max(0, child.start - item.offset)
                xml.append(#"              <asset-clip ref="\#(ref)" lane="\#(lane)" offset="\#(rational(childOffset, fps: rate))" name="\#(xmlEscaped(child.name))" start="\#(rational(child.sourceIn, fps: rate))" duration="\#(rational(child.length, fps: rate))"/>"#)
            }
            for line in markers {
                let markerStart = baseStart + max(0, line.start - item.offset)
                let markerDur = max(1.0 / Double(rate), line.end - line.start)
                xml.append(#"              <marker start="\#(rational(markerStart, fps: rate))" duration="\#(rational(markerDur, fps: rate))" value="\#(xmlEscaped(line.text))"/>"#)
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
