import Foundation

struct AppSettings: Codable {
    // Hotkeys
    var holdHotkey: Hotkey          // press-and-hold to record
    var pushHotkey: Hotkey          // toggle: press once to start, again to stop

    // Audio
    var selectedInputDeviceID: String?
    var playSounds: Bool
    /// Opt-in start cue. Off by default.
    ///
    /// The on-screen indicator answers "did it start?" without putting a sound
    /// into the room, and while this is off there is no pre-roll delay before
    /// capture begins, so recordings start instantly.
    var playStartCue: Bool
    /// Mute the system output for the duration of a recording.
    ///
    /// This replaced pausing other media players in 0.7.3. Pausing needed Apple
    /// Events (and MediaRemote) to talk to each player, which was unreliable and
    /// could start playback in an app that was not playing. Muting is pure
    /// CoreAudio on the output device: it cannot fail to reach a player, cannot
    /// launch anything, and needs no permission — so the recording is clean for
    /// the same reason, with none of the ways to go wrong.
    var muteSystemAudioDuringRecording: Bool

    /// Record as 16 kHz / 16-bit / mono WAV instead of the microphone's native
    /// sample rate. Cuts file size to roughly a third of 48 kHz recordings,
    /// which helps stay under common upload limits for speech and AI tools.
    var compactAudioMode: Bool

    /// Threshold for the microphone-test meter only.
    /// (Supersedes the old voice-activation threshold, removed in 0.7.0.)
    var micTestThreshold: Float

    // Housekeeping
    /// When true, the clips folder is kept within its size budget.
    var autoDeleteClips: Bool
    /// Cap on total clips-folder size, in megabytes. This is the only deletion
    /// rule: oldest clips go first once the folder passes it.
    var maxClipsSizeMB: Double

    // Visual feedback
    /// Floating on-screen waveform shown while recording.
    var showRecordingHUD: Bool
    /// How opaque the indicator's backdrop is, 0…1.
    ///
    /// Deliberately a tunable rather than a fixed value: how transparent the
    /// panel should look depends on your desktop and your eyes, and the right
    /// number is easier to dial in than to guess.
    var hudOpacity: Double

    // General
    var launchAtLogin: Bool

    // Legacy keys kept so old saved data still decodes
    var hotkey: Hotkey?

    // Explicit CodingKeys.
    //
    // These are required rather than synthesised because 0.7.0 removed the
    // voice-activation fields. Without listing them here the synthesised enum
    // would drop those cases entirely and the legacy blob would no longer be
    // readable at all. Listing a key that has no matching property is legal:
    // Swift simply never encodes it.
    private enum CodingKeys: String, CodingKey {
        case holdHotkey
        case pushHotkey
        case selectedInputDeviceID
        case playSounds
        case playStartCue
        case showRecordingHUD
        case hudOpacity
        case muteSystemAudioDuringRecording
        case compactAudioMode
        // Removed in 0.7.3. Kept only so blobs written by 0.7.x still decode:
        // decoding a key needs a CodingKey to ask for, and without these the
        // older blob would still parse, but listing them documents why they are
        // here and stops a future reader thinking they were forgotten.
        case pauseMediaDuringRecording
        case mediaResumeDelay
        case micTestThreshold
        case autoDeleteClips
        case maxClipsSizeMB
        case launchAtLogin
        case hotkey
        // Legacy — read-only, never written.
        case voiceActivationEnabled
        case voiceActivationThreshold
        case voiceActivationStopDelay
    }

    static let `default` = AppSettings(
        holdHotkey: .defaultHoldHotkey,
        pushHotkey: .defaultPushHotkey,
        selectedInputDeviceID: nil,
        playSounds: true,
        playStartCue: false,
        muteSystemAudioDuringRecording: false,
        compactAudioMode: false,
        micTestThreshold: 0.02,
        autoDeleteClips: true,
        maxClipsSizeMB: 250.0,
        showRecordingHUD: true,
        hudOpacity: 1.0,
        launchAtLogin: false,
        hotkey: nil
    )

    // Explicit memberwise init (required because custom init(from:) removes the synthesised one)
    init(
        holdHotkey: Hotkey,
        pushHotkey: Hotkey,
        selectedInputDeviceID: String?,
        playSounds: Bool,
        playStartCue: Bool,
        muteSystemAudioDuringRecording: Bool,
        compactAudioMode: Bool = false,
        micTestThreshold: Float,
        autoDeleteClips: Bool,
        maxClipsSizeMB: Double,
        showRecordingHUD: Bool,
        hudOpacity: Double,
        launchAtLogin: Bool,
        hotkey: Hotkey?
    ) {
        self.holdHotkey = holdHotkey
        self.pushHotkey = pushHotkey
        self.selectedInputDeviceID = selectedInputDeviceID
        self.playSounds = playSounds
        self.playStartCue = playStartCue
        self.muteSystemAudioDuringRecording = muteSystemAudioDuringRecording
        self.compactAudioMode = compactAudioMode
        self.micTestThreshold = micTestThreshold
        self.autoDeleteClips = autoDeleteClips
        self.maxClipsSizeMB = maxClipsSizeMB
        self.showRecordingHUD = showRecordingHUD
        self.hudOpacity = hudOpacity
        self.launchAtLogin = launchAtLogin
        self.hotkey = hotkey
    }

    // Custom decoder.
    //
    // IMPORTANT: every field uses decodeIfPresent with a fallback. This is
    // deliberate and load-bearing.
    //
    // 0.7.0 removed the voice-activation keys. With the previous
    // non-optional `try c.decode(...)` calls, removing them made decoding
    // throw `keyNotFound`; `load()`'s `try?` swallowed that and returned
    // `.default`, so every user silently lost their hotkeys, input device and
    // preferences — the app appeared to reset itself. This was verified
    // empirically before the change was made.
    //
    // Rule for future changes: NEVER add a non-optional `decode` for a new
    // key. A missing key must always fall back to a default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AppSettings.default

        holdHotkey = try c.decodeIfPresent(Hotkey.self, forKey: .holdHotkey) ?? fallback.holdHotkey
        pushHotkey = try c.decodeIfPresent(Hotkey.self, forKey: .pushHotkey) ?? fallback.pushHotkey
        selectedInputDeviceID = try c.decodeIfPresent(String.self, forKey: .selectedInputDeviceID)
        playSounds = try c.decodeIfPresent(Bool.self, forKey: .playSounds) ?? fallback.playSounds
        playStartCue = try c.decodeIfPresent(Bool.self, forKey: .playStartCue) ?? fallback.playStartCue
        showRecordingHUD = try c.decodeIfPresent(Bool.self, forKey: .showRecordingHUD) ?? fallback.showRecordingHUD
        hudOpacity = try c.decodeIfPresent(Double.self, forKey: .hudOpacity) ?? fallback.hudOpacity
        muteSystemAudioDuringRecording = try c.decodeIfPresent(Bool.self, forKey: .muteSystemAudioDuringRecording) ?? fallback.muteSystemAudioDuringRecording
        compactAudioMode = try c.decodeIfPresent(Bool.self, forKey: .compactAudioMode) ?? fallback.compactAudioMode

        // A user who tuned the old voice-activation slider keeps their tuning
        // rather than snapping back to the default.
        if let legacy = try c.decodeIfPresent(Float.self, forKey: .voiceActivationThreshold) {
            micTestThreshold = legacy
        } else {
            micTestThreshold = try c.decodeIfPresent(Float.self, forKey: .micTestThreshold) ?? fallback.micTestThreshold
        }

        autoDeleteClips = try c.decodeIfPresent(Bool.self, forKey: .autoDeleteClips) ?? fallback.autoDeleteClips
        maxClipsSizeMB = try c.decodeIfPresent(Double.self, forKey: .maxClipsSizeMB) ?? fallback.maxClipsSizeMB
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? fallback.launchAtLogin
        hotkey = try c.decodeIfPresent(Hotkey.self, forKey: .hotkey)

        // Legacy voice-activation keys are intentionally not read into any
        // property. They remain in `CodingKeys` only so old blobs stay
        // decodable; they are dropped on the next save.
    }

    /// Explicit encoding.
    ///
    /// Required because `CodingKeys` deliberately carries the legacy
    /// voice-activation cases, which have no backing property — that breaks
    /// synthesis of `Encodable`. Writing the encoder by hand also guarantees
    /// the dead keys are never written again.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(holdHotkey, forKey: .holdHotkey)
        try c.encode(pushHotkey, forKey: .pushHotkey)
        try c.encodeIfPresent(selectedInputDeviceID, forKey: .selectedInputDeviceID)
        try c.encode(playSounds, forKey: .playSounds)
        try c.encode(playStartCue, forKey: .playStartCue)
        try c.encode(showRecordingHUD, forKey: .showRecordingHUD)
        try c.encode(hudOpacity, forKey: .hudOpacity)
        try c.encode(muteSystemAudioDuringRecording, forKey: .muteSystemAudioDuringRecording)
        try c.encode(compactAudioMode, forKey: .compactAudioMode)
        try c.encode(micTestThreshold, forKey: .micTestThreshold)
        try c.encode(autoDeleteClips, forKey: .autoDeleteClips)
        try c.encode(maxClipsSizeMB, forKey: .maxClipsSizeMB)
        try c.encode(launchAtLogin, forKey: .launchAtLogin)
        try c.encodeIfPresent(hotkey, forKey: .hotkey)
        // pauseMediaDuringRecording / mediaResumeDelay are intentionally not
        // encoded: the feature they configured was removed in 0.7.3. See the
        // note in init(from:).
        // voiceActivationEnabled / Threshold / StopDelay are intentionally not
        // encoded. See the note in init(from:).
    }

    private static let userDefaultsKey = "AppSettingsV2"

    /// Result of a load, so callers can distinguish "fresh install" from
    /// "stored data we could not read".
    enum LoadResult {
        case loaded(AppSettings)
        case freshInstall
        case recoveredFromCorrupt
    }

    static func loadResult() -> LoadResult {
        if let data = UserDefaults.standard.data(forKey: userDefaultsKey) {
            if let settings = try? JSONDecoder().decode(AppSettings.self, from: data) {
                return .loaded(settings)
            }
            // Data exists but is unreadable. Do not masquerade as a fresh
            // install — the caller can surface this instead.
            return .recoveredFromCorrupt
        }

        // Migrate from V1 key if present
        if let data = UserDefaults.standard.data(forKey: "AppSettings"),
           let old = try? JSONDecoder().decode(AppSettings.self, from: data) {
            var migrated = AppSettings.default
            migrated.holdHotkey = old.hotkey ?? .defaultHoldHotkey
            migrated.playSounds = old.playSounds
            migrated.launchAtLogin = old.launchAtLogin
            migrated.selectedInputDeviceID = old.selectedInputDeviceID
            return .loaded(migrated)
        }

        return .freshInstall
    }

    static func load() -> AppSettings {
        switch loadResult() {
        case .loaded(let settings): return settings
        case .freshInstall, .recoveredFromCorrupt: return .default
        }
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: AppSettings.userDefaultsKey)
        }
    }
}
