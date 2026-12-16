import Foundation

/// UserDefaults keys + defaults shared by `@AppStorage` in the main window and Settings (⌘,).
enum Prefs {
    /// One-time copy of settings saved under the pre-2.2 bundle ID, so the rename doesn't reset them.
    static func importLegacyDefaults() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "legacyDefaultsImported") else { return }
        for (k, v) in d.persistentDomain(forName: "com.musicbydame.syncopate") ?? [:] where d.object(forKey: k) == nil {
            d.set(v, forKey: k)
        }
        d.set(true, forKey: "legacyDefaultsImported")
    }

    // Folders & Ingest
    static let watchFolder = "watchFolder"
    static let mastersFolder = "mastersFolder"
    static let autoProcess = "autoProcess"
    static let proxyCache = "proxyCache"
    /// true: open with nothing selected (clips, their linked audio and edits stay in the rail); false: reopen the newest clip.
    static let startFresh = "startFresh"

    static let cineWorkspace = "cineWorkspace"
    static let agentCLI = "autoEditorAgentCLI"

    // Audio & Sync
    static let syncConfidence = "syncConfidence"
    /// true: masters are auto-aligned and the waveform is locked; false: free edit, drag the master by hand.
    static let autoSync = "autoSync"
    static let studioBlend = "studioBlend"
    static let clubBlend = "clubBlend"
    static let targetLUFS = "targetLUFS"
    static let truePeak = "truePeak"

    // Captions
    static let whisperModel = "whisperModel"
    static let captionPreset = "captionPreset"
    static let dictionary = "dictionary"
    /// [master path (or clip path): lyrics text], so every clip of a song shares its linked lyrics.
    static let lyrics = "lyrics"

    // Hook Coach (local CLI or BYO API key in Keychain)
    static let hookCoachEngine = "hookCoachEngine"
    static let hookCoachOllamaModel = "hookCoachOllamaModel"
    static let hookCoachAnthropicModel = "hookCoachAnthropicModel"
    static let hookCoachOpenAIModel = "hookCoachOpenAIModel"
    static let hookCoachVoice = "hookCoachVoice"

    // Appearance
    static let colorScheme = "colorScheme"
    static let safeZones = "safeZones"
    static let hapticSnap = "hapticSnap"

    static let home = FileManager.default.homeDirectoryForCurrentUser.path
    static let defaultWatchFolder = home + "/Movies/Syncopate Drop"
    static let defaultMastersFolder = home + "/Music/Bounces"
    static let defaultProxyCache = home + "/Library/Caches/Syncopate"
    /// NCC of phone-mic scratch vs master; unrelated audio scores < 0.05. Calibrate on real club/studio clips.
    static let defaultSyncConfidence = 0.2
    static let defaultDictionary = "Ableton, CDJ, Serum, 808"
    static let defaultVoiceRules = "Direct, conversational producer voice. Under 7 words per hook, zero hype clichés, no hashtag spam."
}
