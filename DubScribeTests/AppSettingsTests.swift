import XCTest

final class AppSettingsTests: XCTestCase {

    func testDefaultCompactAudioModeIsFalse() {
        XCTAssertFalse(AppSettings.default.compactAudioMode)
    }

    func testLegacyAppSettingsV2JSONWithoutCompactAudioModeDecodesSafely() throws {
        // Represents a saved AppSettingsV2 blob from 0.7.4 (before compactAudioMode existed).
        let legacyJSON = """
        {
          "holdHotkey": { "keyCode": 49, "modifiers": 6144 },
          "pushHotkey": { "keyCode": 15, "modifiers": 6144 },
          "selectedInputDeviceID": "BuiltInMicrophoneDevice",
          "playSounds": false,
          "playStartCue": true,
          "showRecordingHUD": false,
          "hudOpacity": 0.65,
          "muteSystemAudioDuringRecording": true,
          "micTestThreshold": 0.05,
          "autoDeleteClips": false,
          "maxClipsSizeMB": 500,
          "launchAtLogin": true
        }
        """

        let data = try XCTUnwrap(legacyJSON.data(using: .utf8))
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)

        // New field defaults safely to false without resetting existing user preferences.
        XCTAssertFalse(decoded.compactAudioMode)
        XCTAssertEqual(decoded.selectedInputDeviceID, "BuiltInMicrophoneDevice")
        XCTAssertFalse(decoded.playSounds)
        XCTAssertTrue(decoded.playStartCue)
        XCTAssertFalse(decoded.showRecordingHUD)
        XCTAssertEqual(decoded.hudOpacity, 0.65, accuracy: 0.0001)
        XCTAssertTrue(decoded.muteSystemAudioDuringRecording)
        XCTAssertEqual(decoded.micTestThreshold, 0.05, accuracy: 0.0001)
        XCTAssertFalse(decoded.autoDeleteClips)
        XCTAssertEqual(decoded.maxClipsSizeMB, 500, accuracy: 0.0001)
        XCTAssertTrue(decoded.launchAtLogin)
    }

    func testCompactAudioModeRoundTripsThroughJSON() throws {
        var enabled = AppSettings.default
        enabled.compactAudioMode = true

        let encodedEnabled = try JSONEncoder().encode(enabled)
        let decodedEnabled = try JSONDecoder().decode(AppSettings.self, from: encodedEnabled)
        XCTAssertTrue(decodedEnabled.compactAudioMode)

        var disabled = AppSettings.default
        disabled.compactAudioMode = false

        let encodedDisabled = try JSONEncoder().encode(disabled)
        let decodedDisabled = try JSONDecoder().decode(AppSettings.self, from: encodedDisabled)
        XCTAssertFalse(decodedDisabled.compactAudioMode)
    }
}
