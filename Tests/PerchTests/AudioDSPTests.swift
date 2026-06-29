import XCTest
import Accelerate
@testable import Perch

final class AudioDSPTests: XCTestCase {
    func testRMSOfSilenceIsZero() {
        XCTAssertEqual(AudioDSP.rms([Float](repeating: 0, count: 1024)), 0, accuracy: 1e-6)
    }
    func testRMSOfFullScaleSineIsRoot2Over2() {
        let n = 2048
        let s = (0..<n).map { Float(sin(2 * .pi * 440 * Double($0) / 44100)) }
        XCTAssertEqual(AudioDSP.rms(s), 0.707, accuracy: 0.02)   // RMS of unit sine ≈ 0.707
    }
    func testRMSEmptyIsZero() { XCTAssertEqual(AudioDSP.rms([]), 0) }

    func testSineEnergyLandsInExpectedBand() {
        let sr: Float = 44100; let n = 1024; let freq: Float = 2000
        let s = (0..<n).map { Float(sin(2 * .pi * Double(freq) * Double($0) / Double(sr))) }
        let bands = AudioDSP.bands(from: s, count: 8, sampleRate: sr)
        XCTAssertEqual(bands.count, 8)
        let loudest = bands.firstIndex(of: bands.max()!)!
        XCTAssertEqual(loudest, AudioDSP.bandIndex(forHz: freq, count: 8, sampleRate: sr), "2 kHz sine peaks in its own band")
        XCTAssertTrue(bands.allSatisfy { $0 >= 0 })   // raw amplitudes now (mapped to 0…1 downstream)
    }
    func testBandsOfSilenceAreZero() {
        let bands = AudioDSP.bands(from: [Float](repeating: 0, count: 1024), count: 8, sampleRate: 44100)
        XCTAssertTrue(bands.allSatisfy { $0 == 0 })
    }
    func testBandsWithZeroCountIsEmpty() {
        XCTAssertEqual(AudioDSP.bands(from: [0, 0, 0, 0], count: 0, sampleRate: 44100), [])
    }
    func testBandsHandlesNonPowerOfTwoLength() {
        let sr: Float = 44100; let freq: Float = 2000
        let s = (0..<1000).map { Float(sin(2 * .pi * Double(freq) * Double($0) / Double(sr))) }
        let bands = AudioDSP.bands(from: s, count: 8, sampleRate: sr)
        XCTAssertEqual(bands.firstIndex(of: bands.max()!), AudioDSP.bandIndex(forHz: freq, count: 8, sampleRate: sr))
    }

    func testAudioFFTMatchesPureBandsForSine() {
        let sr: Float = 44100; let n = 1024; let freq: Float = 3000
        let s = (0..<n).map { Float(sin(2 * .pi * Double(freq) * Double($0) / Double(sr))) }
        let pure = AudioDSP.bands(from: s, count: 8, sampleRate: sr)
        let reused = AudioFFT(size: n).bands(s, count: 8, sampleRate: sr)
        XCTAssertEqual(pure.firstIndex(of: pure.max()!), reused.firstIndex(of: reused.max()!))
        for i in 0..<8 { XCTAssertEqual(pure[i], reused[i], accuracy: 1e-4) }
    }

    func testEnvelopeRisesByAttackAndFallsByDecay() {
        var e = Envelope(attack: 0.5, decay: 0.1)
        let up1 = e.step(target: 1); XCTAssertEqual(up1, 0.5, accuracy: 1e-5)
        let up2 = e.step(target: 1); XCTAssertGreaterThan(up2, up1)
        let down = e.step(target: 0); XCTAssertLessThan(down, up2); XCTAssertGreaterThan(down, 0)
    }
    func testEnvelopeClampsAndSnapsAtUnity() {
        var e = Envelope(attack: 1, decay: 1)
        XCTAssertEqual(e.step(target: 1), 1, accuracy: 1e-6)
        XCTAssertEqual(e.step(target: 0), 0, accuracy: 1e-6)
    }
}
