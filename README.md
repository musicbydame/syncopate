<p align="center">
  <img src="design/final/syncopate-lockup.png" alt="Syncopate" width="420">
</p>

<p align="center">
  <b>A Mac reel editor for producers and DJs.</b><br>
  Drop in a phone clip, swap its tinny audio for your real track, and export a 9:16 reel with captions, FX and a hook.
</p>

<p align="center">
  <a href="https://github.com/musicbydame/syncopate/releases/latest"><b>Download for Mac</b></a> ·
  Apple silicon · macOS 15+ · Free and open source (MIT)
</p>

<p align="center">
  <img src="docs/screenshots/sync-dark.png" alt="Syncopate Sync window: Drop Queue on the left, a 9:16 preview with a hook banner, captions and IG/TikTok safe zones in the middle, the clip inspector on the right, and a timeline with video, synced audio, captions and three FX lanes">
</p>

## What it is

You film all the time: a synth patch at 2 a.m., the crowd at the drop, a b2b at sunset. The phone audio is almost always bad, while the clean bounce sits in a folder on your Mac.

Syncopate is built around that one loop:

1. **Drop.** Save or AirDrop a clip into a watched folder. It appears in the queue on its own.
2. **Sync.** Syncopate finds where the clip sits in your track and swaps in the clean audio. You can blend back a little room sound so it still feels live.
3. **Polish.** Add captions, beat-synced FX, a hook and a Track ID card.
4. **Export.** You get a loudness-matched 9:16 video, ready for Reels, TikTok or Shorts.

**Who it's for:** producers, DJs and artists who post performance and studio clips and don't want a general video editor for it.

## Install

1. Download `Syncopate-v<version>-macOS-arm64-unsigned.zip` from [Releases](https://github.com/musicbydame/syncopate/releases/latest) and unzip it.
2. Drag **Syncopate.app** into **Applications**.
3. The first time, **right-click (or Control-click) Syncopate → Open**. The app is free but not notarized by Apple, so Gatekeeper warns you.
4. If macOS still blocks it, open **System Settings → Privacy & Security**, scroll down to the Syncopate message and click **Open Anyway**.

Updates arrive in the app via **Syncopate → Check for Updates…**

### System requirements

- Mac with Apple silicon (M1 or later)
- macOS 15 Sequoia or later
- Optional extras:
  - [Homebrew](https://brew.sh), for Whisper captions (Syncopate installs `whisper-cpp` for you)
  - macOS 26 or later, for Apple Speech captions
  - a `demucs` CLI, for AI vocal isolation
  - a `claude`, `codex`, `gemini` or `ollama` CLI, for the Hook Coach

## Features

### Sync: clean audio, locked to the beat

- **Watched Drop Queue.** MOV, MP4 and M4V files dropped into `~/Movies/Syncopate Drop` show up within half a second. You can also drag files onto the window or press `⌘O`. Your source files are never modified.
- **Automatic audio lock.** The camera audio is matched against your bounces folder, and the best match is lined up to sub-millisecond accuracy. You can drag a WAV, AIFF or M4A onto the inspector to link one by hand, or nudge by ±1 ms or ±1 frame.
- **Studio or Club mix.** Studio mode uses only the clean track. Club mode blends in some filtered room sound so a live set still feels live.
- **Loudness.** Measures LUFS and true peak, then targets −14 LUFS, −12 LUFS or raw, with a −1.0 or −1.5 dBTP ceiling.
- **Beat grid and drop.** Detects BPM (85–175) and the drop, draws them on the waveform, and snaps scrubbing to beats.
- **Best Reel Cuts.** Suggests up to three highlight windows snapped to the beat: the drop, the full build, and the vocal hook or peak energy.
- **Smart Reframe.** Turns 16:9 footage into 9:16 by following faces, people or the most eye-catching area, all on your Mac.
- **Multicam Beat-Cut.** Locks 2–4 camera angles to one track and cuts between them on the beat, faster after the drop. Press `1`–`4` while playing to switch angles live.

### Captions

- **Transcribe on your Mac.** Apple Speech runs first on macOS 26 and later. Whisper (base, small or turbo) is the fallback or the main engine on earlier versions.
- **Choose what it listens to:** camera mic, the music file or an isolated vocal stem.
- **Vocal isolation.** **Isolate Vocals** builds a vocal stem with a built-in center-vocal filter, which needs no download. If `demucs` is installed, it uses that for cleaner AI separation.
- **Lyrics.** Paste a Genius link or the lyrics themselves to improve word accuracy.
- **12 animated styles** (Rise, Light, Punch, Wipe, Marker, Type and more), plus a producer dictionary so words like "Serum" and "CDJ" come out right.
- Edit, retime, add or delete lines right on the caption lane.

### FX layers and lanes

<img src="docs/screenshots/timeline-fx-lanes.png" alt="Timeline with V1 video, A1 synced audio with beat grid, T1 captions, and stacked FX1 to FX3 lanes holding VHS grain, Zoom punch, RGB split and Camera flash">

- **14 effects** in two groups:
  - **Beat & Impact:** Black flash, Shake, Rebound swing, Zoom punch, Mini zoom, Camera flash, RGB split, Glitch, Mirror beats
  - **Look & Motion:** Halo blur, Play pendulum, Club vignette, Color on drop, VHS grain
- **Stacked FX lanes.** Each effect is a clip you can place, trim and tune (intensity and speed) on its own lane. Higher lanes render on top.
- Effects lock to the beat grid and look the same in the preview and the export. Press `F` to bypass them while you edit.

### Hooks, branding and the Hook Coach

- **Opening hook.** Adds an on-screen line for the first 3 seconds.
- **Trial Reel A/B.** Write 2–3 hook variants, and Export makes one file per variant so you can test them.
- **Hook & Caption Coach.** Suggests three hooks and a post caption from the clip's BPM, drop time, track name and transcript. It uses a local AI CLI you already have (`claude`, `codex`, `gemini` or `ollama`) or your own Anthropic or OpenAI API key. **The key is stored in the macOS Keychain**, never in a file. There's no Syncopate server or account. See [Privacy](#privacy) for what gets sent.
- **Track ID card.** An animated "Artist – Title [Label]" lower third.
- **Brand watermark.** Your handle in any corner, with adjustable opacity.
- **Presets and Style Packs.** One-click looks (Studio session, DJ set moment, Track breakdown, Talking head). Save your look as a Style Pack file and load it on another clip or Mac.

### Audio-only promo reel

Have a track but no footage? Pick an audio file, an optional cover image and a 10, 15, 20 or 30 second section. Syncopate renders a 9:16 video with a beat-reactive waveform and a title card.

### Editor window (`⇧⌘E`)

A free multi-track timeline for everything that isn't a quick reel, like a track breakdown with a face cam on top.

- Stacked video tracks with Fill or Picture in picture, plus volume, position and corner presets per clip
- Auto captions from any track, FX lanes, named projects with autosave, Open Recent and relinking of missing media
- **Safe zones** for IG Reels, TikTok or both, toggled from the toolbar
- **FCPXML 1.10 export** (File → Export FCPXML…) to finish the edit in Final Cut Pro, DaVinci Resolve or Premiere Pro

### Export (`⌘E`)

- **Platform presets:** IG Reels, TikTok, YT Shorts, 4:5 Feed, or Custom
- **Formats:** 720p–4K, 24–60 fps or match source, H.264, HEVC or a ProRes 422 master. Files are tagged Rec.709.
- **Batch All** exports every ready clip in the queue at once.
- **AirDrop** sends the finished file straight to your phone.

### Auto Editor (optional)

For [Cine3](https://github.com/usehoplite/cine3) users: point Syncopate at a workspace with `raws/` and `output/` folders. **Build Rough Cut** lays short excerpts of every raw clip onto the Editor timeline. With **Allow agent CLI connection** on, you can send instructions to an installed agent CLI from inside the app. It's off by default.

<p align="center">
  <img src="docs/screenshots/sync-light.png" alt="The same Sync window in light mode" width="720">
</p>

## Keyboard shortcuts

Shortcuts follow Premiere, including J/K/L shuttle.

| Key | Sync window | Editor window |
|---|---|---|
| `Space` | Play / pause | Play / pause |
| `J` / `K` / `L` | Shuttle back / stop / forward | Shuttle back / stop / forward |
| `←` / `→` | Step one frame | Step one frame |
| `⇧←` / `⇧→` | Step one beat | Step five frames |
| `Home` / `End` | Go to trim in / out | Go to start / end |
| `I` / `O` | Set trim in / out | |
| `H` | Loop the first 3 s (the hook) | |
| `B` | Jump to the drop | |
| `M` | Compare camera audio with the synced track | |
| `F` | Bypass FX in the preview | |
| `C`, `⌘K` or `⌘B` | | Split at playhead |
| `Delete` / `⇧Delete` | Delete selected item | Delete / ripple delete |
| `⇧E` / `⇧M` | | Enable or disable / mute or unmute clip |
| `=` / `-` / `⇧Z` | | Zoom in / out / fit |
| `1`–`4` | | Switch multicam angle |
| `⌘Z` / `⇧⌘Z` | Undo / redo | Undo / redo |
| `⌘E` | Export | Export |
| `⇧⌘E` | Switch to Editor | |
| `⌘0` / `⌘9` | Show or hide the media rail / inspector | |

## Privacy

Everything runs on your Mac. There's no account, analytics or telemetry, and your clips are never uploaded. Syncopate only uses the network to download Whisper models, check for updates, read a Genius page you paste, and send text to an AI provider if you turn on the Hook Coach with an API key. [PRIVACY.md](PRIVACY.md) lists each case.

## Build from source

Requirements: Apple silicon, macOS 15+, Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone https://github.com/musicbydame/syncopate.git
cd syncopate
xcodegen generate                    # builds Syncopate.xcodeproj from project.yml
open Syncopate.xcodeproj             # or: xcodebuild -scheme Syncopate build
xcodebuild -scheme Syncopate test    # unit tests
```

- The Xcode project is generated from `project.yml` and isn't checked in.
- The app isn't sandboxed, on purpose: it watches and reads folders you choose anywhere on disk.
- Releases ship through Sparkle. See [docs/RELEASING.md](docs/RELEASING.md).

## License

[MIT](LICENSE) © 2026 Syncopate
