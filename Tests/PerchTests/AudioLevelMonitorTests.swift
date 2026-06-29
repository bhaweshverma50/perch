import XCTest
import CoreMedia
import CoreAudioTypes
@testable import Perch

/// Locks the highest-risk, hardware-only path in `AudioLevelMonitor`: the
/// interleaved-stereo stride math in `mono(from:)`. We synthesize a real
/// interleaved Float32 `CMSampleBuffer` (the exact format SCK delivers) so the
/// down-mix is verified end-to-end through `withAudioBufferList`, not mocked.
final class AudioLevelMonitorTests: XCTestCase {

    /// Build an interleaved Float32 stereo CMSampleBuffer from per-channel samples.
    /// `left`/`right` must be the same length (one entry per frame).
    private func makeInterleavedStereoBuffer(left: [Float], right: [Float]) throws -> CMSampleBuffer {
        precondition(left.count == right.count, "channels must have equal frame counts")
        let frames = left.count
        let channels = 2

        // 2ch, 48 kHz, interleaved packed Float32 — what SCK hands us.
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(channels * MemoryLayout<Float>.size),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(channels * MemoryLayout<Float>.size),
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32,
            mReserved: 0
        )

        var formatDesc: CMAudioFormatDescription?
        let fdStatus = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        )
        guard fdStatus == noErr, let format = formatDesc else {
            throw NSError(domain: "test", code: Int(fdStatus), userInfo: [NSLocalizedDescriptionKey: "CMAudioFormatDescriptionCreate failed"])
        }

        // Interleave into one contiguous [c0,c1,c0,c1,…] Float32 block.
        var interleaved = [Float](repeating: 0, count: frames * channels)
        for f in 0..<frames {
            interleaved[f * channels + 0] = left[f]
            interleaved[f * channels + 1] = right[f]
        }
        let byteCount = interleaved.count * MemoryLayout<Float>.size

        var blockBuffer: CMBlockBuffer?
        let bbStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard bbStatus == kCMBlockBufferNoErr, let block = blockBuffer else {
            throw NSError(domain: "test", code: Int(bbStatus), userInfo: [NSLocalizedDescriptionKey: "CMBlockBufferCreateWithMemoryBlock failed"])
        }
        let copyStatus = interleaved.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
        }
        guard copyStatus == kCMBlockBufferNoErr else {
            throw NSError(domain: "test", code: Int(copyStatus), userInfo: [NSLocalizedDescriptionKey: "CMBlockBufferReplaceDataBytes failed"])
        }

        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: format,
            sampleCount: frames,
            presentationTimeStamp: CMTime(value: 0, timescale: 48_000),
            packetDescriptions: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr, let buffer = sampleBuffer else {
            throw NSError(domain: "test", code: Int(sbStatus), userInfo: [NSLocalizedDescriptionKey: "CMAudioSampleBufferCreate failed"])
        }
        return buffer
    }

    /// L=[1,1,1,1], R=[3,3,3,3] interleaved → mono = (1+3)/2 = [2,2,2,2].
    func testMonoDownmixesInterleavedStereoByAveraging() throws {
        let buffer = try makeInterleavedStereoBuffer(left: [1, 1, 1, 1], right: [3, 3, 3, 3])
        let mono = try XCTUnwrap(AudioLevelMonitor.mono(from: buffer), "mono(from:) returned nil for valid Float32 interleaved stereo")
        XCTAssertEqual(mono.count, 4, "one mono sample per frame")
        for v in mono { XCTAssertEqual(v, 2, accuracy: 1e-6) }
    }

    /// A frame-varying signal confirms the per-frame stride (not a constant).
    func testMonoPreservesPerFrameStride() throws {
        let left: [Float]  = [0, 2, 4, 6]
        let right: [Float] = [2, 2, 2, 2]
        let buffer = try makeInterleavedStereoBuffer(left: left, right: right)
        let mono = try XCTUnwrap(AudioLevelMonitor.mono(from: buffer))
        XCTAssertEqual(mono, [1, 2, 3, 4])   // ([0+2,2+2,4+2,6+2]) / 2
    }
}
