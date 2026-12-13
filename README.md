<p align="center">
  <img src="design/final/syncopate-lockup.png" alt="Syncopate" width="420">
</p>

<p align="center">
  <b>A native macOS reel editor built for music producers and DJs.</b><br>
  Drop a phone clip in a folder, line it up with the real track audio, and get a 9:16 reel out with captions and a hook.
</p>

<p align="center">
  <img src="docs/screenshots/editor-dark.png" alt="Syncopate editor in dark mode: Drop Queue, 9:16 preview, clip inspector and 3-track timeline">
</p>

---

## Why this exists

Producers film constantly: a synth patch at 2 a.m., a crowd going off at the drop, a rooftop b2b at sunset. Those clips almost always have bad audio. The phone mic clips, the room booms, and the actual track is sitting in a bounce folder as a clean WAV.

General-purpose editors make you do the boring part by hand every time: import, scrub for the drop, slide the track audio until it lines up, normalize, crop to 9:16, type captions, think of a hook. Syncopate is built around that one loop and nothing else:

1. **Drop.** Save or AirDrop a clip into the watched folder. It shows up in the queue on its own.
2. **Sync.** Syncopate finds where the clip sits in your audio file and swaps in the clean audio, blending in a bit of room or camera mic so it still feels live.
3. **Polish.** Word-level captions are transcribed on your Mac, FX are opt-in, and hook suggestions are written in your own voice.
4. **Export.** A loudness-matched 9:16 reel that's ready for Reels or TikTok.

It does that one job and skips the general-editor features, so there's no tool palette to dig through.

## What's working today

Syncopate is being built in five phases. **Phases 1–4 (shell, audio sync, export and captions) are done.** Each screenshot here is the real app running against real clips.

### Auto Editor

#### Set up a workspace

For Syncopate’s built-in rough cuts, create a project folder with `raws/` and `output/` inside it. These commands also select the folder for the installed app:

```sh
workspace="$HOME/Movies/Syncopate Cine3"
mkdir -p "$workspace/raws" "$workspace/output"
defaults write com.syncopate.app cineWorkspace -string "$workspace"
```

You can also select the project folder in **Settings → Auto Editor → Cine3 workspace**. Choose the parent containing `raws/`. If Syncopate was open during command-line setup, reopen it to reload the preference.

For the full Cine3 workstation, open Terminal **in the workspace folder** and run the [upstream Cine3 installer](https://github.com/usehoplite/cine3#start-a-project). It requires an Apple silicon Mac, Node.js 22 or newer, npm and Git. It installs or updates Homebrew production tools and initializes `cinescratch/` for editable work and agent instructions.

#### Make the first cut

Place source videos directly inside `raws/`, open Syncopate, and select **Auto Editor → Build Rough Cut**. Syncopate appends centered excerpts from MOV, MP4 and M4V files directly in `raws/` to the Editor timeline as a single undoable edit. Each excerpt lasts up to three seconds. Review and export the result in **Editor**.

Enable **Allow agent CLI connection** in the same settings tab to let agents request that action with `open -b com.syncopate.app syncopate://auto-editor/rough-cut`. The command dispatches a request to the registered macOS app. The Auto Editor page shows the result. Auto Editor and its settings automatically detect installed agent CLIs. Enter instructions and send them directly from the app. Each request runs in the selected workspace and displays its response inline. Claude profiles are detected in sibling `.claude-*` or `.claude_*` configuration folders and in `~/.claude/profiles/`. Use **Add Claude profile** for a nonstandard location. **Add CLI** supports other executables that accept a prompt argument. Turning off the connection stops the active agent process and disables incoming requests. While enabled, other apps can also request cuts for the selected workspace.

### Bring Cine3 renders into Syncopate

In **Settings → Folders & Ingest → Cine3 renders → Connect Workspace**, choose your initialized [Cine3 workspace](https://github.com/usehoplite/cine3). Its `output/` directory becomes the Watched Drop Folder. Existing and new MOV, MP4 and M4V files directly in that folder appear in the Drop Queue. To switch back, choose your previous Watched Drop Folder in the same settings tab.

### Drop Queue that watches a folder

<img src="docs/screenshots/editor-light.png" alt="Syncopate editor in light mode">

- **Drag and drop.** Drag a video anywhere onto the window (or press `⌘O`). Drop the track's WAV/AIFF in the same drag and the clip syncs to that file; drop an audio file on its own to link it to the selected clip. Imports are copied into the drop folder, so your originals stay where they are.
- **FSEvents folder watching.** Anything with a `.mov`, `.mp4` or `.m4v` extension that lands in `~/Movies/Syncopate Drop` is picked up within half a second. Files that are still copying get retried on the next event.
- **Read-only sources.** Thumbnails and caches go to `~/Library/Caches/Syncopate`, keyed by path and modification time. Nothing is ever written next to your footage.
- **Metadata at a glance.** Each tile shows duration and a status pill (`Processing → Synced → Ready → Exported`). The inspector reads out SMPTE timecode, aspect ratio, resolution class and frame rate, for example `9:16 | 4K | 24 fps`.

### Audio locks to your audio file on its own

- **Auto-match.** On ingest, the clip's camera audio is compared against the most likely files in your Audio files folder (filename overlap first, then most recent). The best one above the confidence threshold gets linked. You can also drag a WAV, AIFF or M4A onto the inspector to link or swap it.
- **Sub-millisecond offset.** A whitened FFT cross-correlation (GCC-PHAT-β via `vDSP`) at 8 kHz finds the rough position, then a 48 kHz search with parabolic interpolation refines it. In tests it recovers known offsets within 0.03 ms between a 44.1 kHz master and a 48 kHz phone clip.
- **Non-destructive mix.** Playback is an `AVMutableComposition`: the source video, the audio file placed at the detected offset (no drift), and the camera mic, raw and 250 Hz high-passed. Studio mode is 0% camera mic; Club mode blends in 15% of the high-passed room sound. 10 ms ramps at trim points and on every A/B switch prevent clicks.
- **Fine-tune.** ±1 ms and ±1 frame nudges, with a zoomed ±10 ms view of the strongest transient so you can see the two waveforms line up.
- **Loudness.** Integrated LUFS (BS.1770 gating) and 4× oversampled true peak are measured on the synced section, with −14 / −12 LUFS / Raw targets and a −1.0 / −1.5 dBTP ceiling.

### Beat grid and drop

- **BPM and beats.** Spectral-flux onsets and a comb-filter tempo search between 85 and 175 BPM (it prefers double time when half time scores about the same).
- **Drop.** The beat where low-end energy over the next 16 beats rises most against the previous 16.
- Both are drawn on the audio lane with the waveform. Scrubbing snaps to beats and the drop with a trackpad haptic tick.
- Analysis is cached as JSON per clip, so reopening a clip is instant.

### Preview and shortcuts

- **9:16 canvas** that center-crops 16:9 footage, with **IG Reels / TikTok / Both** safe-zone overlays and a **Phone Check** pop-out window.
- **Shortcuts:**

| Key | Action |
|---|---|
| `Space` | Play / pause |
| `L` | Loop the 0–3 s hook (gapless) |
| `B` | Jump to the drop |
| `M` | A/B the camera audio against the synced audio file |
| `F` | FX bypass in the preview (export keeps FX) |
| `←` / `→` | Step one frame |
| `⇧←` / `⇧→` | Step one beat |
| `⌘O` | Add videos (and their audio) |
| `⌘E` | Export options for the selected clip (Return exports) |

### Editor layout

- **Top bar.** Breadcrumb of folder and clip, a collapsible media rail (`⌘0`), a full-height inspector (`⌘9`), and the Export button.
- **Stage.** A 9:16 preview with a transport bar and frame-accurate seeking. One `AVPlayer` drives the preview, timecode and playhead.
- **Inspector.** Three tabs: **Audio**, **Captions** and **FX** (zoom punch, flash, shake, RGB split, mirror beats on the beat grid; color on the drop; VHS grain). Hook returns as a tab when it ships.
- **Timeline.** Drag the divider above the tracks to resize. Double-click it to reset. The Sync lanes are **FX Effects**, **V1 Video** (filmstrip with drag-to-trim handles), **A1 Audio** (waveform, beat grid, drop, sync lock badge) and **T1 Captions** (each caption is a section: **+** adds one at the playhead, drag to move, drag an edge to retime, double-click to edit the text, right-click to delete). The ruler's tick spacing adapts to clip length.

### Captioning a live performance

1. In **Sync → Captions → Listen to**, choose **Camera mic**, **Music file** or **Vocal stem**. Automatic prefers a stem, then linked music, then camera audio. Link music even if the camera recorded no sound. Use **Audio → Free edit** to align it by hand.
2. In **Editor → Captions**, choose camera audio from video clips, music from audio-only clips, the mix, or one numbered track. Camera and music isolate the original recordings even when their timeline volume is zero. Disabled clips and freeze frames are skipped.
3. Choose **Transcribe** or **Auto Captions**. On macOS 26 or later, Apple Speech runs first. An already installed Whisper model can retry if Apple fails or returns nothing. Recognition can miss sung words.
4. Use **Add at playhead** anytime. Select a line to edit it, then use **Start here** and **End here** to retime it. Empty results and failed retries keep your existing captions. A successful redo replaces unchanged lines.

### Multi-track Editor window

The reel window stays the auto-sync flow. For anything else, like a track breakdown cut from quick screen clips with a face cam on top, **Editor** (`⇧⌘E`) switches the same window to a free timeline:

- Stacked video tracks (V1, V2, … with **+ Track**). Higher tracks draw on top. Every clip keeps its own audio.
- Drag clips in from the Media bin or Finder onto any track. **+** (`⌘I`) lays picked clips end to end on V1.
- Drag a clip to move it in time or between tracks, and drag an edge to trim. Edges snap to other clips and the playhead. `⌘K` splits at the playhead, Delete removes the selected clip, and `⌘Z` / `⇧⌘Z` undo and redo.
- Each clip is **Fill** or **Picture in picture**, with size, position, corner presets and volume. Clips on V2 and up start as a PiP in the bottom-right corner.
- **Auto captions** in the inspector's Captions tab: transcribe every track or just the face cam's track (so music on another track can't confuse it). Then pick a style, position and size, and fix words in the line list. Lines sit on a **T1** caption lane, where you drag to move them, and they burn into the export.
- 9:16 or 16:9 canvas. Export goes to `Movies/Syncopate Exports`. The edit autosaves and reopens where you left it.

### Export options

Export (`⌘E`) in either window opens a small sheet: resolution (720p, 1080p, 1440p, 4K), frame rate (24–60 fps), codec (H.264 for uploading, HEVC for smaller files, or a ProRes 422 `.mov` master with 24-bit audio) and quality (Social, High, Max). It shows the output size, bitrate and estimated file size. The last choice is remembered.

### Settings that already define the whole pipeline

<p align="center">
  <img src="docs/screenshots/settings-dark.png" alt="Syncopate Settings, Folders & Ingest tab" width="640">
</p>

| Tab | What it controls |
|---|---|
| **Folders & Ingest** | Watched drop folder, audio files folder, cache location, auto-process |
| **Audio & Sync** | Sync confidence threshold, studio camera-mic blend, live DJ room blend (250 Hz high-pass), loudness target (−14 / −12 LUFS or raw), true-peak ceiling |
| **Captions** | Whisper model (base / small / turbo), default caption preset, producer dictionary (`Ableton, CDJ, Serum, 808…`) so the gear names come out right |
| **Appearance** | Light, dark or system, safe-zone overlay, snap haptics, Copy diagnostics for bug reports |

## Design

Syncopate uses a "sunset editorial" look: deep obsidian and lavender surfaces, violet-to-coral-to-amber accents, and hairline-bordered floating panels. It's adaptive in both light and dark mode.

- **Glass kit.** A small SwiftUI component set (`Syncopate/Theme/GlassKit.swift`) with tab bars, segment bars, chips, fields, switches and orb buttons, all built on shared tokens in `Theme.swift`.
- **Dither waves.** An animated ordered-dither overlay (`DitherWaves.swift`) marks the selected clip and sweeps across clips that are still processing. It settles to a plain pill once work is done.
- **Motion tokens.** Every animation uses one of five curves (`micro`, `short`, `enter`, `move`, `draw`), so the app moves consistently.
- **One gradient rule.** The full sunset gradient is reserved for **Export**. Everything else uses solid accents so the primary action is the one thing that stands out.
- **Logo.** The "pickup" mark is two offset bars, a beat that lands early. That's syncopation. The source files are in [`design/final`](design/final).

<p align="center">
  <img src="design/final/editor-mockup.png" alt="Original editor mockup" width="720"><br>
  <sub>The mockup the layout was built from.</sub>
</p>

## Roadmap

| Phase | Scope | Status |
|---|---|---|
| 1 | App shell, theme, Drop Queue, preview, timeline, Settings | ✅ Done |
| 2 | Audio sync to the audio file (cross-correlation), beat grid + drop, 9:16 preview with safe zones, producer shortcuts | ✅ Done |
| 3 | Export: 1080×1920 MP4 with center-crop, burned-in captions and the synced mix (`⌘E`, to `~/Movies/Syncopate Exports`) | ✅ Done. Metal FX and loudness boost (gain above 0 dB + limiter) are next |
| 4 | On-device word-level captions via whisper (stem-aware), transcript editor, hand-added lines, 12 caption styles | ✅ Done, burned in on export |
| 5 | Hook suggestions via `claude -p`, using keyframes, BPM, drop timing and your voice rules | Planned |
| 6 | Public release: SF Pro Condensed UI, Sparkle updates, named projects + relink, accessibility, presets, fix-it errors | In progress. Next ideas: [docs/ROADMAP.md](docs/ROADMAP.md) |

## Download

Get the latest ZIP from [Releases](https://github.com/musicbydame/syncopate/releases/latest) (Apple silicon, macOS 15+). It's ad hoc signed and not notarized, so right-click → Open the first time. Later updates arrive in-app via **Syncopate → Check for Updates…**.

## Build it

Requirements: macOS 15+, Apple silicon, Xcode 16+, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen   # whisper-cpp installs itself (via Homebrew) and its model downloads on first Transcribe
git clone <this repo> && cd <repo>
xcodegen generate
open Syncopate.xcodeproj   # or: xcodebuild -scheme Syncopate build
xcodebuild -scheme Syncopate test   # sync accuracy + beat/drop unit tests
```

The Xcode project is generated from `project.yml` and isn't checked in.

**Fonts:** the UI uses SF Pro Condensed, the system face from the logo wordmark, so no fonts are bundled.

The app isn't sandboxed on purpose: it watches and reads folders you choose anywhere on disk.

Updates are delivered with Sparkle; see [docs/RELEASING.md](docs/RELEASING.md).

## License and privacy

Syncopate is [MIT licensed](LICENSE). Everything runs on your Mac; [PRIVACY.md](PRIVACY.md) lists the few times it touches the network.

## Project layout

```
Syncopate/
  App/       app entry, UserDefaults keys
  Model/     Clip + Timecode, DropQueue (FSEvents + indexing), ClipPipeline (ingest stages + cache),
             AudioSyncEngine (vDSP sync, HPF, loudness), BeatGridAnalyzer, Playback (composition + mix)
  Views/     RootView, QueueRail, StageView, PreviewCanvasView, InspectorView, AudioInspectorView,
             TimelineView, SettingsView
  Theme/     tokens, glass components, dither-wave overlay
design/      logo explorations, final brand assets, editor mockup
docs/        screenshots
Tests/       Swift Testing: sync offset/resampling/loudness, BPM/beat/drop
```
