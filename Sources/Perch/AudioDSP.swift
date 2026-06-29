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

    /// Which of `count` log-spaced bands (≈20 Hz…Nyquist) a frequency falls in.
    static func bandIndex(forHz hz: Float, count: Int, sampleRate: Float) -> Int {
        let lo: Float = 20, hi = sampleRate / 2
        let clamped = min(max(hz, lo), hi)
        let frac = log(clamped / lo) / log(hi / lo)
        return min(count - 1, max(0, Int(frac * Float(count))))
    }

    /// Magnitude spectrum of `samples` grouped into `count` log-spaced bands, each
    /// normalized 0…1 against the loudest band this frame. Uses the largest
    /// power-of-two prefix of `samples`.
    static func bands(from samples: [Float], count: Int, sampleRate: Float) -> [Float] {
        guard count > 0 else { return [] }
        let n = 1 << Int(log2(Double(max(2, samples.count))))
        guard n >= 2 else { return [Float](repeating: 0, count: count) }
        var window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        var windowed = [Float](repeating: 0, count: n)
        vDSP_vmul(samples, 1, window, 1, &windowed, 1, vDSP_Length(n))
        let half = n / 2
        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var mags = [Float](repeating: 0, count: half)
        let log2n = vDSP_Length(log2(Float(n)))
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            return [Float](repeating: 0, count: count)
        }
        defer { vDSP_destroy_fftsetup(setup) }
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBytes {
                    vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(half))
            }
        }
        return groupBands(mags: mags, fftSize: n, count: count, sampleRate: sampleRate)
    }

    /// Group a half-spectrum magnitude-squared array (`mags`, length `fftSize/2`)
    /// into `count` log-spaced bands as the RAW average amplitude per band. NOT
    /// normalized: a per-frame peak-normalize pinned the loudest band to 1.0 and
    /// shrank the rest (so only one bar moved). The presentation-side AGC + sqrt
    /// compression in `AudioLevelMonitor.Processor` maps these to a lively 0…1 per
    /// band independently. Shared by `AudioDSP.bands` and `AudioFFT.bands`.
    static func groupBands(mags: [Float], fftSize n: Int, count: Int, sampleRate: Float) -> [Float] {
        let half = n / 2
        var bands = [Float](repeating: 0, count: count)
        var counts = [Int](repeating: 0, count: count)
        for bin in 1..<half {
            let hz = Float(bin) * sampleRate / Float(n)
            let b = bandIndex(forHz: hz, count: count, sampleRate: sampleRate)
            bands[b] += sqrt(mags[bin]); counts[b] += 1
        }
        for i in 0..<count where counts[i] > 0 { bands[i] /= Float(counts[i]) }
        return bands
    }
}

/// A reusable FFT that owns a `vDSP_create_fftsetup` + Hann window for a FIXED
/// `size` (built once, destroyed in `deinit`). Use this on the hot capture path
/// instead of `AudioDSP.bands`, which builds and tears down an FFT setup per call.
/// Produces the same log-spaced bands as `AudioDSP.bands` (shared `groupBands`).
///
/// NOT thread-safe; confine to one queue. (The audio monitor only ever touches it
/// on its sample queue, so `@unchecked Sendable` is sound there.)
final class AudioFFT: @unchecked Sendable {
    private let size: Int
    private let half: Int
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private let window: [Float]

    init(size: Int) {
        // Round to the largest power-of-two ≤ size so vDSP's radix-2 FFT is valid.
        let n = 1 << Int(log2(Double(max(2, size))))
        self.size = n
        self.half = n / 2
        self.log2n = vDSP_Length(log2(Float(n)))
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            fatalError("AudioFFT: vDSP_create_fftsetup failed for size \(n)")
        }
        self.setup = setup
        var w = [Float](repeating: 0, count: n)
        vDSP_hann_window(&w, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        self.window = w
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Magnitude spectrum of `samples` grouped into `count` log-spaced bands,
    /// normalized 0…1. `samples` is zero-padded or truncated to the fixed `size`.
    func bands(_ samples: [Float], count: Int, sampleRate: Float) -> [Float] {
        guard count > 0 else { return [] }
        var input = [Float](repeating: 0, count: size)
        let take = min(size, samples.count)
        if take > 0 { input.replaceSubrange(0..<take, with: samples[0..<take]) }
        var windowed = [Float](repeating: 0, count: size)
        vDSP_vmul(input, 1, window, 1, &windowed, 1, vDSP_Length(size))
        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var mags = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBytes {
                    vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(half))
            }
        }
        return AudioDSP.groupBands(mags: mags, fftSize: size, count: count, sampleRate: sampleRate)
    }
}

/// One-pole attack/decay smoother so the visuals breathe instead of strobing.
/// `attack`/`decay` are 0…1 step fractions toward the target per call (1 = snap).
struct Envelope {
    let attack: Float
    let decay: Float
    private var value: Float = 0
    init(attack: Float, decay: Float) { self.attack = attack; self.decay = decay }
    mutating func step(target: Float) -> Float {
        let k = target > value ? attack : decay
        value += (target - value) * k
        return value
    }
}
