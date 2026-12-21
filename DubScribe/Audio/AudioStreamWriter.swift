import Foundation
import AVFoundation

/// Streams PCM microphone buffers into a 16-bit little-endian mono WAV file,
/// optionally downsampling to 16 kHz in real time via `AVAudioConverter`.
///
/// Intended to be fed from an `AVAudioEngine` input tap (installed at the
/// hardware's native format) and finalized on stop. Writes and finalization are
/// serialized with a lock so an in-flight tap callback cannot race with file
/// teardown.
final class AudioStreamWriter {

    /// Target sample rate when compact audio mode is enabled.
    static let compactSampleRate: Double = 16_000

    /// The actual sample rate written to the output WAV file.
    let outputSampleRate: Double

    /// Whether real-time sample-rate conversion is active.
    var isResampling: Bool { converter != nil }

    enum WriterError: LocalizedError {
        case invalidInputFormat
        case converterCreationFailed
        case unsupportedSampleFormat
        case bufferAllocationFailed

        var errorDescription: String? {
            switch self {
            case .invalidInputFormat:
                return "Could not construct audio format for recording."
            case .converterCreationFailed:
                return "Could not create audio sample rate converter."
            case .unsupportedSampleFormat:
                return "Unsupported input audio buffer format."
            case .bufferAllocationFailed:
                return "Could not allocate audio conversion buffer."
            }
        }
    }

    private let lock = NSLock()
    private let inputMonoFormat: AVAudioFormat
    private let outputProcessingFormat: AVAudioFormat
    private var converter: AVAudioConverter?
    private var audioFile: AVAudioFile?
    private var hasWrittenInput = false
    private var isFinished = false

    /// Effective output sample rate for a given hardware input rate.
    ///
    /// When `compactAudioMode` is enabled, rates above 16 kHz are downsampled to
    /// 16 kHz. Rates already at or below 16 kHz (such as Bluetooth HFP SCO at
    /// 8 kHz or 16 kHz) are kept as-is rather than upsampled.
    static func targetSampleRate(for inputSampleRate: Double, compactAudioMode: Bool) -> Double {
        guard compactAudioMode else { return inputSampleRate }
        return min(inputSampleRate, compactSampleRate)
    }

    init(url: URL, inputFormat: AVAudioFormat, compactAudioMode: Bool) throws {
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw WriterError.invalidInputFormat
        }

        let targetRate = Self.targetSampleRate(
            for: inputFormat.sampleRate,
            compactAudioMode: compactAudioMode
        )
        self.outputSampleRate = targetRate

        guard let monoInput = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: inputFormat.sampleRate,
            channels: 1,
            interleaved: false
        ),
        let monoOutput = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: targetRate,
            channels: 1,
            interleaved: false
        ) else {
            throw WriterError.invalidInputFormat
        }

        self.inputMonoFormat = monoInput
        self.outputProcessingFormat = monoOutput

        if abs(targetRate - inputFormat.sampleRate) > 0.5 {
            guard let conv = AVAudioConverter(from: monoInput, to: monoOutput) else {
                throw WriterError.converterCreationFailed
            }
            conv.sampleRateConverterQuality = AVAudioQuality.high.rawValue
            self.converter = conv
        } else {
            self.converter = nil
        }

        let fileSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: targetRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        self.audioFile = try AVAudioFile(
            forWriting: url,
            settings: fileSettings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
    }

    /// Mixes `buffer` to mono, resamples when enabled, and writes to disk.
    func write(buffer: AVAudioPCMBuffer) throws {
        guard buffer.frameLength > 0 else { return }

        lock.lock()
        defer { lock.unlock() }

        guard !isFinished, let file = audioFile else { return }

        let monoBuffer = try Self.toMonoFloat32(buffer: buffer, targetFormat: inputMonoFormat)
        hasWrittenInput = true

        guard let converter else {
            try file.write(from: monoBuffer)
            return
        }

        try convertAndWrite(monoBuffer, using: converter, to: file)
    }

    /// Flushes any trailing samples buffered inside the sample-rate converter
    /// and closes the WAV file. Safe to call more than once.
    func finish() throws {
        lock.lock()
        defer { lock.unlock() }

        guard !isFinished else { return }
        isFinished = true

        defer {
            converter = nil
            audioFile = nil
        }

        guard hasWrittenInput, let converter, let file = audioFile else { return }
        try flushConverter(converter, to: file)
    }

    // MARK: - Resampling

    private func convertAndWrite(
        _ inputBuffer: AVAudioPCMBuffer,
        using converter: AVAudioConverter,
        to file: AVAudioFile
    ) throws {
        let ratio = outputProcessingFormat.sampleRate / inputMonoFormat.sampleRate
        let outputCapacity = max(
            AVAudioFrameCount(ceil(Double(inputBuffer.frameLength) * ratio)) + 64,
            256
        )
        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: outputProcessingFormat,
            frameCapacity: outputCapacity
        ) else {
            throw WriterError.bufferAllocationFailed
        }

        var suppliedInput = false
        while true {
            outputBuffer.frameLength = 0
            var conversionError: NSError?
            let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
                if !suppliedInput {
                    suppliedInput = true
                    outStatus.pointee = .haveData
                    return inputBuffer
                }
                outStatus.pointee = .noDataNow
                return nil
            }

            if let conversionError {
                throw conversionError
            }
            if outputBuffer.frameLength > 0 {
                try file.write(from: outputBuffer)
            }

            switch status {
            case .haveData:
                if suppliedInput && outputBuffer.frameLength == 0 {
                    return
                }
            case .inputRanDry, .endOfStream:
                return
            case .error:
                throw WriterError.converterCreationFailed
            @unknown default:
                return
            }
        }
    }

    private func flushConverter(_ converter: AVAudioConverter, to file: AVAudioFile) throws {
        let flushCapacity: AVAudioFrameCount = 1024
        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: outputProcessingFormat,
            frameCapacity: flushCapacity
        ) else {
            throw WriterError.bufferAllocationFailed
        }

        while true {
            outputBuffer.frameLength = 0
            var conversionError: NSError?
            let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
                outStatus.pointee = .endOfStream
                return nil
            }

            if let conversionError {
                throw conversionError
            }
            if outputBuffer.frameLength > 0 {
                try file.write(from: outputBuffer)
            }

            switch status {
            case .haveData:
                if outputBuffer.frameLength == 0 {
                    return
                }
            case .endOfStream, .inputRanDry:
                return
            case .error:
                throw WriterError.converterCreationFailed
            @unknown default:
                return
            }
        }
    }

    // MARK: - Mono Downmix

    /// Converts an arbitrary PCM buffer (mono, stereo, or multichannel;
    /// non-interleaved or interleaved Float32/Int16) into a canonical 1-channel
    /// non-interleaved Float32 buffer by averaging all channels.
    private static func toMonoFloat32(
        buffer: AVAudioPCMBuffer,
        targetFormat: AVAudioFormat
    ) throws -> AVAudioPCMBuffer {
        let format = buffer.format
        let frameCount = Int(buffer.frameLength)
        let channelCount = Int(format.channelCount)

        if channelCount == 1,
           format.commonFormat == .pcmFormatFloat32,
           !format.isInterleaved {
            return buffer
        }

        guard let mono = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: buffer.frameLength),
              let dst = mono.floatChannelData?[0] else {
            throw WriterError.bufferAllocationFailed
        }
        mono.frameLength = buffer.frameLength

        let invChannels = 1.0 / Float(max(channelCount, 1))

        switch format.commonFormat {
        case .pcmFormatFloat32:
            guard let src = buffer.floatChannelData else {
                throw WriterError.unsupportedSampleFormat
            }
            if format.isInterleaved {
                let samples = src[0]
                for frame in 0..<frameCount {
                    var sum: Float = 0
                    let base = frame * channelCount
                    for ch in 0..<channelCount { sum += samples[base + ch] }
                    dst[frame] = sum * invChannels
                }
            } else {
                for frame in 0..<frameCount {
                    var sum: Float = 0
                    for ch in 0..<channelCount { sum += src[ch][frame] }
                    dst[frame] = sum * invChannels
                }
            }

        case .pcmFormatInt16:
            guard let src = buffer.int16ChannelData else {
                throw WriterError.unsupportedSampleFormat
            }
            let scale = invChannels / 32768.0
            if format.isInterleaved {
                let samples = src[0]
                for frame in 0..<frameCount {
                    var sum: Float = 0
                    let base = frame * channelCount
                    for ch in 0..<channelCount { sum += Float(samples[base + ch]) }
                    dst[frame] = sum * scale
                }
            } else {
                for frame in 0..<frameCount {
                    var sum: Float = 0
                    for ch in 0..<channelCount { sum += Float(src[ch][frame]) }
                    dst[frame] = sum * scale
                }
            }

        default:
            throw WriterError.unsupportedSampleFormat
        }

        return mono
    }
}
