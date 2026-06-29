import Accelerate

/// Pure, hardware-free audio math: amplitude (RMS) and log-spaced spectral bands.
/// Unit-tested with synthetic buffers; `AudioLevelMonitor` feeds it real PCM.
enum AudioDSP {
    /// Root-mean-square of the samples, 0…~1 for normalized PCM. Empty → 0.
    static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var result: Float = 0
        vDSP_rmsqv(samples, 1, &result, vDSP_Length(samples.count))
        return result
    }
}
