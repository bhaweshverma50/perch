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

    nonisolated fileprivate static let log = Logger(subsystem: "com.perch.app", category: "AudioLevel")

    /// Off-main DSP, confined to `sampleQueue`. `nonisolated` so the sample-queue
    /// callback can reach it without hopping to the main actor.
    nonisolated let processor = Processor(sampleRate: 48_000)

    private let sampleQueue = DispatchQueue(label: "com.perch.app.audiolevel", qos: .userInitiated)
    private var stream: SCStream?
    /// A fresh forwarder is created PER capture session. It holds the monitor weakly,
    /// so `SCStream` (which retains its delegate and outputs strongly) no longer
    /// strongly retains `self` — that breaks the `self → stream → self` cycle. A late
    /// buffer from a previous session routes through that session's OLD forwarder,
    /// whose `monitor` has been niled in `stop()`, so it can't touch live state.
    private var forwarder: StreamOutputForwarder?
    private var running = false

    // MARK: Lifecycle

    deinit {
        // Reachable now that the retain cycle is broken: stop any in-flight capture so
        // the screen-recording indicator doesn't stay on if an owner drops us without
        // calling stop(). Completion-handler form (deinit can't await).
        stream?.stopCapture { _ in }
    }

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
        // Sever the back-ref so any in-flight buffers from this session no-op rather
        // than flipping hasLiveAudio/level/bands during a later session.
        forwarder?.monitor = nil
        forwarder = nil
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

            // Fresh forwarder for THIS session: it holds the monitor weakly, so the
            // stream's strong retention of its delegate + output doesn't create a
            // self → stream → self cycle. It's also what makes restart-races safe —
            // a previous session's forwarder has its monitor niled in stop().
            let fwd = StreamOutputForwarder()
            fwd.monitor = self
            self.forwarder = fwd

            let stream = SCStream(filter: filter, configuration: cfg, delegate: fwd)
            try stream.addStreamOutput(fwd, type: .audio, sampleHandlerQueue: sampleQueue)
            self.stream = stream

            // Bail cleanly if stop() raced in while we were awaiting. Capture was never
            // started here, so just drop the stream + forwarder references.
            guard running else {
                self.stream = nil
                self.forwarder = nil
                return
            }
            try await stream.startCapture()
        } catch {
            Self.log.error("Audio capture failed: \(error.localizedDescription, privacy: .public)")
            running = false
            hasLiveAudio = false
            // Don't let a failed stream reference linger (FIX I3).
            self.stream = nil
            self.forwarder = nil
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

    /// The stream stopped with an error; fall back to the sim (forwarder hop).
    fileprivate func streamDidStop() {
        hasLiveAudio = false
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
        /// Slowly-decaying peak across all bands — the auto-gain reference.
        private var agcPeak: Float = 1e-3

        init(sampleRate: Float) {
            self.sampleRate = sampleRate
            self.fft = AudioFFT(size: 1024)
            // Gentle envelopes so the visuals glide rather than strobe at buffer rate.
            self.amplitude = Envelope(attack: 0.35, decay: 0.12)
            self.bandEnvelopes = (0..<AudioLevelMonitor.bandCount).map { _ in
                Envelope(attack: 0.28, decay: 0.10)
            }
        }

        /// Compute smoothed level + bands from one buffer of mono samples and hand
        /// the published-ready values to `publish`. Runs on the sample queue.
        func process(_ samples: [Float], _ publish: (Float, [Float]) -> Void) {
            guard !samples.isEmpty else { return }
            // Amplitude (drives the glow). Scaled so typical music reads across 0…1.
            let level = amplitude.step(target: min(1, AudioDSP.rms(samples) * 4))

            // Raw per-band amplitudes → presentation mapping. AGC: a slowly-decaying peak
            // across all bands so the bars auto-scale to the track's volume WITHOUT
            // collapsing per-frame (the old per-frame normalize pinned one band to 1.0,
            // so only the first bar moved). sqrt lifts quieter bands; a mild tilt keeps
            // the higher bands visible against bass-heavy content.
            let raw = fft.bands(samples, count: AudioLevelMonitor.bandCount, sampleRate: sampleRate)
            let frameMax = raw.max() ?? 0
            agcPeak = max(frameMax, agcPeak * 0.992)        // decays over ~seconds at buffer rate
            let ref = max(agcPeak, 1e-4)
            var smoothed = [Float](repeating: 0, count: AudioLevelMonitor.bandCount)
            for i in 0..<AudioLevelMonitor.bandCount {
                let norm = (i < raw.count ? raw[i] : 0) / ref
                let tilt = 1 + 0.12 * Float(i)
                let target = min(1, (norm > 0 ? norm.squareRoot() : 0) * tilt)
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
                // Divide by the number of channel buffers ACTUALLY summed (`live`), not
                // the declared channel count — a buffer with a nil `mData` is skipped.
                // Intentionally differs from the interleaved branch's `1/channels`.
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

// MARK: - Weak per-session forwarder (sample-queue callbacks, nonisolated)

/// Bridges SCK's strongly-retained `delegate`/`SCStreamOutput` slots to the monitor
/// WITHOUT the stream strongly retaining it. A new instance is created per capture
/// session in `beginCapture`; `stop()` nils its `monitor`, so a late buffer from a
/// previous session routes here and no-ops instead of mutating the live monitor —
/// this per-session forwarder is exactly what prevents stale cross-restart frames.
final class StreamOutputForwarder: NSObject, SCStreamOutput, SCStreamDelegate {
    weak var monitor: AudioLevelMonitor?

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let monitor = monitor else { return }
        guard type == .audio, let mono = AudioLevelMonitor.mono(from: sampleBuffer), !mono.isEmpty else { return }
        monitor.processor.process(mono) { level, bands in
            Task { @MainActor in monitor.publish(level: level, bands: bands) }
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        guard let monitor = monitor else { return }
        AudioLevelMonitor.log.error("Audio stream stopped: \(error.localizedDescription, privacy: .public)")
        Task { @MainActor in monitor.streamDidStop() }
    }
}
