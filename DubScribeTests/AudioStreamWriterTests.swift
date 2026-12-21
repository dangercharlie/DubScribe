import XCTest
import AVFoundation

final class AudioStreamWriterTests: XCTestCase {

    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DubScribeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    // MARK: - Compact 16 kHz Mode

    func testCompactMode48kHzMonoResamplesTo16kHzMonoWAV() throws {
        let compactURL = tempDir.appendingPathComponent("compact-48k-mono.wav")
        let nativeURL = tempDir.appendingPathComponent("native-48k-mono.wav")
        let inputFormat = try makeFloatFormat(sampleRate: 48_000, channels: 1)

        let totalFrames = 48_000 // 1.0 s
        let chunkFrames = 4_800  // 100 ms, matching AVAudioEngine tap delivery
        let frequency = 440.0
        let amplitude: Float = 0.5

        let compactWriter = try AudioStreamWriter(url: compactURL, inputFormat: inputFormat, compactAudioMode: true)
        XCTAssertEqual(compactWriter.outputSampleRate, 16_000)
        XCTAssertTrue(compactWriter.isResampling)

        let nativeWriter = try AudioStreamWriter(url: nativeURL, inputFormat: inputFormat, compactAudioMode: false)
        XCTAssertEqual(nativeWriter.outputSampleRate, 48_000)
        XCTAssertFalse(nativeWriter.isResampling)

        var startFrame = 0
        while startFrame < totalFrames {
            let count = min(chunkFrames, totalFrames - startFrame)
            let buf = try makeSineBuffer(
                format: inputFormat,
                frameCount: count,
                startFrame: startFrame,
                frequency: frequency,
                channelAmplitudes: [amplitude]
            )
            try compactWriter.write(buffer: buf)
            try nativeWriter.write(buffer: buf)
            startFrame += count
        }
        try compactWriter.finish()
        try nativeWriter.finish()

        let stats = try inspectWAV(at: compactURL)
        XCTAssertEqual(stats.sampleRate, 16_000, accuracy: 0.1)
        XCTAssertEqual(stats.channels, 1)
        XCTAssertEqual(stats.formatID, kAudioFormatLinearPCM)
        XCTAssertEqual(stats.bitDepth, 16)
        XCTAssertFalse(stats.isFloat)
        XCTAssertFalse(stats.isBigEndian)
        XCTAssertEqual(stats.duration, 1.0, accuracy: 0.02)

        let expectedRMS = amplitude / sqrt(2)
        XCTAssertEqual(stats.rms, expectedRMS, accuracy: 0.03)
        XCTAssertEqual(stats.peak, amplitude, accuracy: 0.05)

        // Verify AVAudioPlayer compatibility and duration accuracy.
        let player = try AVAudioPlayer(contentsOf: compactURL)
        XCTAssertEqual(player.duration, 1.0, accuracy: 0.02)

        // Verify ~1/3 file size compared to native 48 kHz WAV.
        let compactSize = try fileSize(compactURL)
        let nativeSize = try fileSize(nativeURL)
        let ratio = Double(compactSize) / Double(nativeSize)
        XCTAssertGreaterThan(ratio, 0.30)
        XCTAssertLessThan(ratio, 0.37)
    }

    func testCompactMode48kHzStereoDownmixesAndResamplesTo16kHzMonoWAV() throws {
        let url = tempDir.appendingPathComponent("compact-48k-stereo.wav")
        let inputFormat = try makeFloatFormat(sampleRate: 48_000, channels: 2)

        let writer = try AudioStreamWriter(url: url, inputFormat: inputFormat, compactAudioMode: true)
        XCTAssertEqual(writer.outputSampleRate, 16_000)
        XCTAssertTrue(writer.isResampling)

        let totalFrames = 48_000
        let chunkFrames = 4_800
        let amplitude: Float = 0.5

        var startFrame = 0
        while startFrame < totalFrames {
            let count = min(chunkFrames, totalFrames - startFrame)
            let buf = try makeSineBuffer(
                format: inputFormat,
                frameCount: count,
                startFrame: startFrame,
                frequency: 440.0,
                channelAmplitudes: [amplitude, amplitude]
            )
            try writer.write(buffer: buf)
            startFrame += count
        }
        try writer.finish()

        let stats = try inspectWAV(at: url)
        XCTAssertEqual(stats.sampleRate, 16_000, accuracy: 0.1)
        XCTAssertEqual(stats.channels, 1)
        XCTAssertEqual(stats.bitDepth, 16)
        XCTAssertEqual(stats.duration, 1.0, accuracy: 0.02)
        XCTAssertEqual(stats.rms, amplitude / sqrt(2), accuracy: 0.03)
        XCTAssertEqual(stats.peak, amplitude, accuracy: 0.05)
    }

    func testCompactModeStereoRightChannelOnlyIsPreservedInMonoDownmix() throws {
        let url = tempDir.appendingPathComponent("compact-48k-right-only.wav")
        let inputFormat = try makeFloatFormat(sampleRate: 48_000, channels: 2)

        let writer = try AudioStreamWriter(url: url, inputFormat: inputFormat, compactAudioMode: true)
        let buf = try makeSineBuffer(
            format: inputFormat,
            frameCount: 24_000, // 0.5 s
            startFrame: 0,
            frequency: 440.0,
            channelAmplitudes: [0.0, 0.8]
        )
        try writer.write(buffer: buf)
        try writer.finish()

        let stats = try inspectWAV(at: url)
        XCTAssertEqual(stats.sampleRate, 16_000, accuracy: 0.1)
        XCTAssertEqual(stats.channels, 1)
        // Average of (0.0 + 0.8) / 2 = 0.4 peak
        XCTAssertEqual(stats.peak, 0.4, accuracy: 0.05)
        XCTAssertEqual(stats.rms, 0.4 / sqrt(2), accuracy: 0.03)
    }

    func testCompactMode44_1kHzStereoResamplesTo16kHzMonoWAV() throws {
        let url = tempDir.appendingPathComponent("compact-44_1k-stereo.wav")
        let inputFormat = try makeFloatFormat(sampleRate: 44_100, channels: 2)

        let writer = try AudioStreamWriter(url: url, inputFormat: inputFormat, compactAudioMode: true)
        XCTAssertEqual(writer.outputSampleRate, 16_000)
        XCTAssertTrue(writer.isResampling)

        let totalFrames = 44_100
        let chunkFrames = 4_410
        let amplitude: Float = 0.5

        var startFrame = 0
        while startFrame < totalFrames {
            let count = min(chunkFrames, totalFrames - startFrame)
            let buf = try makeSineBuffer(
                format: inputFormat,
                frameCount: count,
                startFrame: startFrame,
                frequency: 440.0,
                channelAmplitudes: [amplitude, amplitude]
            )
            try writer.write(buffer: buf)
            startFrame += count
        }
        try writer.finish()

        let stats = try inspectWAV(at: url)
        XCTAssertEqual(stats.sampleRate, 16_000, accuracy: 0.1)
        XCTAssertEqual(stats.channels, 1)
        XCTAssertEqual(stats.bitDepth, 16)
        XCTAssertEqual(stats.duration, 1.0, accuracy: 0.02)
        XCTAssertEqual(stats.rms, amplitude / sqrt(2), accuracy: 0.03)
    }

    // MARK: - Boundary Cases (<= 16 kHz, Native, Short/Empty)

    func testCompactMode16kHzInputBypassesResampler() throws {
        let url = tempDir.appendingPathComponent("compact-16k.wav")
        let inputFormat = try makeFloatFormat(sampleRate: 16_000, channels: 1)

        let writer = try AudioStreamWriter(url: url, inputFormat: inputFormat, compactAudioMode: true)
        XCTAssertEqual(writer.outputSampleRate, 16_000)
        XCTAssertFalse(writer.isResampling)

        let buf = try makeSineBuffer(
            format: inputFormat,
            frameCount: 8_000, // 0.5 s
            startFrame: 0,
            frequency: 440.0,
            channelAmplitudes: [0.5]
        )
        try writer.write(buffer: buf)
        try writer.finish()

        let stats = try inspectWAV(at: url)
        XCTAssertEqual(stats.sampleRate, 16_000, accuracy: 0.1)
        XCTAssertEqual(stats.channels, 1)
        XCTAssertEqual(stats.bitDepth, 16)
        XCTAssertEqual(stats.frameLength, 8_000)
        XCTAssertEqual(stats.rms, 0.5 / sqrt(2), accuracy: 0.01)
    }

    func testCompactMode8kHzInputDoesNotUpsample() throws {
        let url = tempDir.appendingPathComponent("compact-8k.wav")
        let inputFormat = try makeFloatFormat(sampleRate: 8_000, channels: 1)

        let writer = try AudioStreamWriter(url: url, inputFormat: inputFormat, compactAudioMode: true)
        XCTAssertEqual(writer.outputSampleRate, 8_000)
        XCTAssertFalse(writer.isResampling)

        let buf = try makeSineBuffer(
            format: inputFormat,
            frameCount: 4_000, // 0.5 s
            startFrame: 0,
            frequency: 440.0,
            channelAmplitudes: [0.5]
        )
        try writer.write(buffer: buf)
        try writer.finish()

        let stats = try inspectWAV(at: url)
        XCTAssertEqual(stats.sampleRate, 8_000, accuracy: 0.1)
        XCTAssertEqual(stats.channels, 1)
        XCTAssertEqual(stats.bitDepth, 16)
        XCTAssertEqual(stats.frameLength, 4_000)
        XCTAssertEqual(stats.rms, 0.5 / sqrt(2), accuracy: 0.01)
    }

    func testNativeModePreservesHardwareSampleRateWithoutResampling() throws {
        let url = tempDir.appendingPathComponent("native-48k-stereo.wav")
        let inputFormat = try makeFloatFormat(sampleRate: 48_000, channels: 2)

        let writer = try AudioStreamWriter(url: url, inputFormat: inputFormat, compactAudioMode: false)
        XCTAssertEqual(writer.outputSampleRate, 48_000)
        XCTAssertFalse(writer.isResampling)

        let buf = try makeSineBuffer(
            format: inputFormat,
            frameCount: 24_000, // 0.5 s
            startFrame: 0,
            frequency: 440.0,
            channelAmplitudes: [0.5, 0.5]
        )
        try writer.write(buffer: buf)
        try writer.finish()

        let stats = try inspectWAV(at: url)
        XCTAssertEqual(stats.sampleRate, 48_000, accuracy: 0.1)
        XCTAssertEqual(stats.channels, 1)
        XCTAssertEqual(stats.bitDepth, 16)
        XCTAssertEqual(stats.frameLength, 24_000)
        XCTAssertEqual(stats.rms, 0.5 / sqrt(2), accuracy: 0.01)
    }

    func testShortRecordingAndRepeatedFinishAreSafe() throws {
        let shortURL = tempDir.appendingPathComponent("compact-short.wav")
        let inputFormat = try makeFloatFormat(sampleRate: 48_000, channels: 1)

        let shortWriter = try AudioStreamWriter(url: shortURL, inputFormat: inputFormat, compactAudioMode: true)
        let buf = try makeSineBuffer(
            format: inputFormat,
            frameCount: 2_400, // 50 ms
            startFrame: 0,
            frequency: 440.0,
            channelAmplitudes: [0.5]
        )
        try shortWriter.write(buffer: buf)
        try shortWriter.finish()
        try shortWriter.finish() // idempotent

        let shortStats = try inspectWAV(at: shortURL)
        XCTAssertEqual(shortStats.sampleRate, 16_000, accuracy: 0.1)
        XCTAssertEqual(shortStats.duration, 0.05, accuracy: 0.015)
        XCTAssertGreaterThan(shortStats.rms, 0.25)

        // Empty recording should produce a valid 0-frame WAV without crashing.
        let emptyURL = tempDir.appendingPathComponent("compact-empty.wav")
        let emptyWriter = try AudioStreamWriter(url: emptyURL, inputFormat: inputFormat, compactAudioMode: true)
        try emptyWriter.finish()
        try emptyWriter.finish()

        let emptyStats = try inspectWAV(at: emptyURL)
        XCTAssertEqual(emptyStats.sampleRate, 16_000, accuracy: 0.1)
        XCTAssertEqual(emptyStats.frameLength, 0)
    }

    // MARK: - Helpers

    private struct WAVStats {
        let sampleRate: Double
        let channels: AVAudioChannelCount
        let formatID: AudioFormatID
        let bitDepth: Int
        let isFloat: Bool
        let isBigEndian: Bool
        let frameLength: AVAudioFramePosition
        let duration: TimeInterval
        let rms: Float
        let peak: Float
    }

    private func makeFloatFormat(sampleRate: Double, channels: AVAudioChannelCount) throws -> AVAudioFormat {
        try XCTUnwrap(
            AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: channels,
                interleaved: false
            )
        )
    }

    private func makeSineBuffer(
        format: AVAudioFormat,
        frameCount: Int,
        startFrame: Int,
        frequency: Double,
        channelAmplitudes: [Float]
    ) throws -> AVAudioPCMBuffer {
        let buffer = try XCTUnwrap(
            AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount))
        )
        buffer.frameLength = AVAudioFrameCount(frameCount)
        let channels = try XCTUnwrap(buffer.floatChannelData)
        let twoPiOverRate = 2.0 * Double.pi * frequency / format.sampleRate

        for ch in 0..<Int(format.channelCount) {
            let amp = ch < channelAmplitudes.count ? channelAmplitudes[ch] : 0
            let ptr = channels[ch]
            for i in 0..<frameCount {
                let phase = twoPiOverRate * Double(startFrame + i)
                ptr[i] = amp * Float(sin(phase))
            }
        }
        return buffer
    }

    private func inspectWAV(at url: URL) throws -> WAVStats {
        let file = try AVAudioFile(forReading: url)
        let settings = file.fileFormat.settings
        let formatID = (settings[AVFormatIDKey] as? NSNumber)?.uint32Value ?? 0
        let bitDepth = (settings[AVLinearPCMBitDepthKey] as? NSNumber)?.intValue ?? 0
        let isFloat = (settings[AVLinearPCMIsFloatKey] as? NSNumber)?.boolValue ?? true
        let isBigEndian = (settings[AVLinearPCMIsBigEndianKey] as? NSNumber)?.boolValue ?? true

        let frames = file.length
        var rms: Float = 0
        var peak: Float = 0

        if frames > 0 {
            let readBuffer = try XCTUnwrap(
                AVAudioPCMBuffer(
                    pcmFormat: file.processingFormat,
                    frameCapacity: AVAudioFrameCount(frames)
                )
            )
            try file.read(into: readBuffer)
            let data = try XCTUnwrap(readBuffer.floatChannelData?[0])
            let count = Int(readBuffer.frameLength)
            var sumSq: Double = 0
            for i in 0..<count {
                let sample = data[i]
                let absSample = abs(sample)
                if absSample > peak { peak = absSample }
                sumSq += Double(sample * sample)
            }
            rms = Float(sqrt(sumSq / Double(max(count, 1))))
        }

        return WAVStats(
            sampleRate: file.fileFormat.sampleRate,
            channels: file.fileFormat.channelCount,
            formatID: formatID,
            bitDepth: bitDepth,
            isFloat: isFloat,
            isBigEndian: isBigEndian,
            frameLength: frames,
            duration: Double(frames) / file.fileFormat.sampleRate,
            rms: rms,
            peak: peak
        )
    }

    private func fileSize(_ url: URL) throws -> Int {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        return try XCTUnwrap(attrs[.size] as? Int)
    }
}
