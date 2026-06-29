import Foundation
import ScreenCaptureKit
import CoreMedia
import CoreAudioTypes
import os

/// Captures **system** audio via ScreenCaptureKit and publishes a smoothed
/// amplitude (`level`) plus log-spaced spectral `bands` for the audio-reactive
/// visuals. Runs on the same Screen-Recording permission Perch already requests
/// (SCK audio needs no extra prompt and no Info.plist usage string).
///
/// Concurrency model — this is the load-bearing correctness point:
/// the heavy DSP (FFT + envelopes) runs OFF the main actor, on the SCK sample
/// queue, inside `Processor` (a queue-confined `@unchecked Sendable`). Only the
/// final small published values hop back to `@MainActor` via `publish`. The
/// `SCStreamOutput`/`SCStreamDelegate` callbacks are `nonisolated` because SCK
/// invokes them on its own queue, never on main.
///
/// On ANY capture failure (no display / throw / permission denied) it logs and
/// stays quiet: `hasLiveAudio` remains false so consumers fall back to the sim.
@MainActor
final class AudioLevelMonitor: NSObject, ObservableObject {
    nonisolated static let bandCount = 8

    @Published private(set) var level: Float = 0           // 0…1 smoothed RMS
    @Published private(set) var bands: [Float] = [Float](repeating: 0, count: AudioLevelMonitor.bandCount)
    /// False until real buffers actually flow; consumers fall back to the sim while false.
    @Published private(set) var hasLiveAudio = false

    nonisolated private static let log = Logger(subsystem: "com.perch.app", category: "AudioLevel")

    /// Off-main DSP, confined to `sampleQueue`. `nonisolated` so the sample-queue
    /// callback can reach it without hopping to the main actor.
    nonisolated let processor = Processor(sampleRate: 48_000)

    private let sampleQueue = DispatchQueue(label: "com.perch.app.audiolevel", qos: .userInitiated)
    private var stream: SCStream?
    private var running = false

    // MARK: Lifecycle

    /// Idempotent: a second `start()` while running is a no-op.
    func start() {
        guard !running else { return }
        running = true
        Task { await self.beginCapture() }
    }

    /// Idempotent: resets the published state and tears down the stream.
    func stop() {
        running = false
        hasLiveAudio = false
        level = 0
        bands = [Float](repeating: 0, count: Self.bandCount)
        guard let stream else { return }
        self.stream = nil
        Task {
            do { try await stream.stopCapture() }
            catch { Self.log.error("stopCapture failed: \(error.localizedDescription, privacy: .public)") }
        }
    }

    private func beginCapture() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let display = content.displays.first else {
                Self.log.error("No display available for audio capture; staying on sim fallback.")
                running = false
                return
            }
            // Audio-only intent: capture the display but shrink the video footprint to
            // the minimum (2x2, slow frame interval) — we never read the video frames.
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let cfg = SCStreamConfiguration()
            cfg.capturesAudio = true
            cfg.excludesCurrentProcessAudio = true   // privacy: never capture our own sounds
            cfg.sampleRate = 48_000
            cfg.channelCount = 2
            cfg.width = 2
            cfg.height = 2
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 1)   // ~1 fps; we ignore video
            cfg.showsCursor = false

            let stream = SCStream(filter: filter, configuration: cfg, delegate: self)
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
            self.stream = stream

            // Bail cleanly if stop() raced in while we were awaiting. Capture was never
            // started here, so just drop the stream reference.
            guard running else {
                self.stream = nil
                return
            }
            try await stream.startCapture()
        } catch {
            Self.log.error("Audio capture failed: \(error.localizedDescription, privacy: .public)")
            running = false
            hasLiveAudio = false
        }
    }

    // MARK: Publish (main actor)

    /// Assign the smoothed values and flip `hasLiveAudio` true once real buffers flow.
    fileprivate func publish(level: Float, bands: [Float]) {
        guard running else { return }
        self.level = level
        self.bands = bands
        if !hasLiveAudio { hasLiveAudio = true }
    }

    // MARK: Off-main DSP processor

    /// Owns the reusable FFT + envelopes. Mutated ONLY on the SCK sample queue, so
    /// `@unchecked Sendable` is sound (single-queue confinement, matching the
    /// `InterceptorCore` pattern elsewhere in the codebase).
    final class Processor: @unchecked Sendable {
        let sampleRate: Float
        private let fft: AudioFFT
        private var amplitude: Envelope
        private var bandEnvelopes: [Envelope]

        init(sampleRate: Float) {
            self.sampleRate = sampleRate
            self.fft = AudioFFT(size: 1024)
            self.amplitude = Envelope(attack: 0.5, decay: 0.18)
            self.bandEnvelopes = (0..<AudioLevelMonitor.bandCount).map { _ in
                Envelope(attack: 0.6, decay: 0.2)
            }
        }

        /// Compute smoothed level + bands from one buffer of mono samples and hand
        /// the published-ready values to `publish`. Runs on the sample queue.
        func process(_ samples: [Float], _ publish: (Float, [Float]) -> Void) {
            guard !samples.isEmpty else { return }
            // Scale amplitude so music reads well across the 0…1 range.
            let rmsTarget = min(1, AudioDSP.rms(samples) * 3)
            let level = amplitude.step(target: rmsTarget)
            let raw = fft.bands(samples, count: AudioLevelMonitor.bandCount, sampleRate: sampleRate)
            var smoothed = [Float](repeating: 0, count: AudioLevelMonitor.bandCount)
            for i in 0..<AudioLevelMonitor.bandCount {
                let target = i < raw.count ? raw[i] : 0
                smoothed[i] = bandEnvelopes[i].step(target: target)
            }
            publish(level, smoothed)
        }
    }

    // MARK: CMSampleBuffer → mono [Float]

    /// Robust extraction of mono samples from an SCK audio buffer. SCK audio is
    /// Linear PCM Float32; we bail (`nil`) for any other format. Handles BOTH
    /// interleaved (one buffer, stride by channel count) and non-interleaved/planar
    /// (one `AudioBuffer` per channel) layouts, down-mixing to mono by averaging.
    /// `withAudioBufferList` keeps the retained block buffer alive for the read.
    nonisolated static func mono(from sampleBuffer: CMSampleBuffer) -> [Float]? {
        guard let format = sampleBuffer.formatDescription,
              format.mediaType == .audio,
              let asbd = format.audioStreamBasicDescription else { return nil }
        // Must be Float32 Linear PCM.
        guard asbd.mFormatID == kAudioFormatLinearPCM,
              asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              asbd.mBitsPerChannel == 32 else { return nil }

        let isPlanar = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let channels = Int(asbd.mChannelsPerFrame)
        guard channels > 0 else { return nil }

        return try? sampleBuffer.withAudioBufferList { abl, _ in
            if isPlanar {
                // One mBuffer per channel; each holds `frames` contiguous Float32s.
                guard let first = abl.first else { return nil }
                let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size
                guard frames > 0 else { return [Float]() }
                var mono = [Float](repeating: 0, count: frames)
                var live = 0
                for buffer in abl {
                    guard let data = buffer.mData else { continue }
                    let ptr = data.assumingMemoryBound(to: Float.self)
                    let n = min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
                    for i in 0..<n { mono[i] += ptr[i] }
                    live += 1
                }
                guard live > 0 else { return nil }
                let scale = 1 / Float(live)
                for i in 0..<frames { mono[i] *= scale }
                return mono
            } else {
                // Single interleaved buffer: samples are [c0,c1,c0,c1,…].
                guard let buffer = abl.first, let data = buffer.mData else { return nil }
                let totalSamples = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                let frames = totalSamples / channels
                guard frames > 0 else { return [Float]() }
                let ptr = data.assumingMemoryBound(to: Float.self)
                var mono = [Float](repeating: 0, count: frames)
                let scale = 1 / Float(channels)
                for f in 0..<frames {
                    var acc: Float = 0
                    for c in 0..<channels { acc += ptr[f * channels + c] }
                    mono[f] = acc * scale
                }
                return mono
            }
        }
    }
}

// MARK: - SCStreamOutput / SCStreamDelegate (sample-queue callbacks, nonisolated)

extension AudioLevelMonitor: SCStreamOutput {
    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, let mono = Self.mono(from: sampleBuffer), !mono.isEmpty else { return }
        processor.process(mono) { level, bands in
            Task { @MainActor in self.publish(level: level, bands: bands) }
        }
    }
}

extension AudioLevelMonitor: SCStreamDelegate {
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Self.log.error("Audio stream stopped: \(error.localizedDescription, privacy: .public)")
        Task { @MainActor in self.hasLiveAudio = false }
    }
}
