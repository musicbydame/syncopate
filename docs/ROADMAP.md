# Roadmap

## Phase 6 — Public release (in progress)

- SF Pro Condensed (the logo wordmark's face) app wide; no bundled fonts
- Syncopate-only branding, bundle ID `com.syncopate.app`
- Sparkle auto-updates with an appcast
- VoiceOver labels, keyboard reach, Reduce Motion, hover tooltips
- Named Editor projects, Open Recent, relink missing media
- LICENSE, PRIVACY.md, Copy diagnostics
- One-click presets: Studio session, DJ set moment, Track breakdown, Talking head
- Errors that come with the action that fixes them
- "Audio file" instead of "master" in the UI

Deferred from Phase 6: Developer ID signing + notarization.

## Later

### Platform export presets
Reels, TikTok, Shorts, 4:5 feed, 1:1. People pick the platform, not the bitrate.

### Headline features (ranked by value for effort)

1. **Multicam sync.** Several phones on the same set lock to one audio file with the existing `AudioSyncEngine`, then the app cuts between angles on the beat grid.
2. **Audio-only reel.** Bounce + cover art + animated waveform or spectrum → 9:16 reel with no footage. For snippet teasers.
3. **Pick the best segment.** Choose the strongest 15, 30 or 60 s around the detected drop.
4. **Smart reframe.** Vision subject tracking for 16:9 → 9:16 instead of a fixed center crop.
5. **Drift correction for long clips.** Re-check the offset at several points so long DJ clips don't slip as the phone clock drifts.
6. **Track ID card + watermark.** "Artist — Track [Label]" lower-third and a saved handle/logo preset.
7. **Batch export + share.** Export every Ready clip at once; AirDrop to phone via the system share sheet.
8. **Hand-off to other editors.** FCPXML / Premiere XML export.
9. **Hook suggestions with your own API key** instead of a local `claude -p` CLI.
