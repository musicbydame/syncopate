# Privacy

Syncopate runs on your Mac. Your clips, masters, transcripts, captions and exports are read and written locally and are never uploaded. There is no account, analytics or telemetry.

## When Syncopate uses the network

Only in these cases:

- **Whisper models.** The first time you transcribe with a model, Syncopate downloads it and the Silero voice-activity model from Hugging Face (`huggingface.co`) into `~/Library/Application Support/Syncopate/Models`. Transcription itself runs locally.
- **Whisper install.** If `whisper-cli` is missing, Syncopate runs `brew install whisper-cpp`, which downloads from Homebrew's servers.
- **Genius lyrics (optional).** If you paste a genius.com link, that page is loaded in a hidden WebKit view to read the lyrics. **Find on Genius** opens a Genius search for the song title in your default browser.
- **Update checks.** Sparkle fetches `appcast.xml` from GitHub (`raw.githubusercontent.com`) to look for updates, automatically and when you choose **Check for Updates…**. Downloading an update also comes from GitHub.
- **Agent CLIs (optional).** With **Allow agent CLI connection** on, Syncopate runs the CLI you pick (for example `claude` or `codex`) with your instructions in your workspace folder. What that CLI sends, and where, is governed by its own provider.

## Diagnostics

Errors are written to the macOS unified log on your Mac. **Settings → Appearance → Copy diagnostics** copies the app version, macOS version, chip, non-path settings and recent log lines to your clipboard. Nothing is sent anywhere; you decide whether to share it.
