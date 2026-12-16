# Privacy

Syncopate runs on your Mac. Your clips, audio files, transcripts, captions and exports are read and written locally and are never uploaded by Syncopate. There is no account, analytics, telemetry or Syncopate server.

## When Syncopate uses the network

Only in these cases:

- **Whisper models.** The first time you transcribe with a model, Syncopate downloads it and the Silero voice-activity model from Hugging Face (`huggingface.co`) into `~/Library/Application Support/Syncopate/Models`. Transcription itself runs locally.
- **Whisper install.** If `whisper-cli` is missing, Syncopate runs `brew install whisper-cpp`, which downloads from Homebrew's servers.
- **Genius lyrics (optional).** If you paste a genius.com link, that page is loaded in a hidden WebKit view to read the lyrics. **Find on Genius** opens a Genius search for the song title in your default browser.
- **Hook & Caption Coach (optional, off until you use it).** When you ask for hook suggestions, Syncopate sends a short text prompt. It never sends audio or video. The prompt contains:
  - the clip's file name, trimmed length, BPM and drop time
  - the track title and artist, if you entered them
  - up to 600 characters of the caption transcript
  - your voice and hook rules

  Where it goes depends on the engine you pick in **Settings → Hook Coach**:
  - **Anthropic API** or **OpenAI API:** sent straight from your Mac to `api.anthropic.com` or `api.openai.com` with your own API key. The key is stored in the macOS Keychain, not in a file or in Syncopate's settings. **Remove** deletes it.
  - **Local CLI** (`claude`, `codex`, `gemini` or `ollama`): the prompt goes to that program on your Mac. What it sends, and where, depends on that tool and its provider. `ollama` runs fully offline.
- **Vocal isolation with Demucs (optional).** The built-in center-vocal filter is fully offline. If you have the `demucs` CLI installed, Syncopate runs it locally, and Demucs may download its own model the first time.
- **Update checks.** Sparkle fetches `appcast.xml` from GitHub (`raw.githubusercontent.com`) to look for updates, automatically and when you choose **Check for Updates…**. Updates also download from GitHub.
- **Agent CLIs (optional, off by default).** With **Allow agent CLI connection** on, Syncopate runs the CLI you pick (for example `claude` or `codex`) with your instructions in your workspace folder. What that CLI sends, and where, depends on its own provider.

**AirDrop** sends an export only to a device you choose, using Apple's AirDrop.

## Diagnostics

Errors are written to the macOS unified log on your Mac. **Settings → Appearance → Copy diagnostics** copies the app version, macOS version, chip, non-path settings and recent log lines to your clipboard. Nothing is sent anywhere; you decide whether to share it.
