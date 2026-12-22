// Compresses the pictures and keeps the size within its budget.

import CoreMedia
import Foundation
import VideoToolbox

/// All calls and the `output` happen on the queue given at the start.
final class VideoEncoder {
    let codec: CMVideoCodecType
    private let session: VTCompressionSession
    private let queue: DispatchQueue
    private let output: (CMSampleBuffer) -> Void
    private let rate: Double                // bytes per second
    private var budget: Double              // bytes that may still be used; below zero is too much
    private var countedUntil = CMTime.invalid
    private var factor = 1.0
    private var skipped = false
    private var stuckSince: CMTime?
    private var busy = 0                    // pictures being compressed right now

    /// Uses HEVC when it can, H.264 when asked to or when the Mac has nothing better.
    init(size: CGSize, quality: Quality, compatible: Bool, queue: DispatchQueue, output: @escaping (CMSampleBuffer) -> Void) throws {
        var found: (VTCompressionSession, CMVideoCodecType)?
        for codec in compatible ? [kCMVideoCodecType_H264] : [kCMVideoCodecType_HEVC, kCMVideoCodecType_H264] {
            var session: VTCompressionSession?
            let status = VTCompressionSessionCreate(allocator: nil, width: Int32(size.width), height: Int32(size.height), codecType: codec,
                                                    encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
                                                    outputCallback: nil, refcon: nil, compressionSessionOut: &session)
            if status == noErr, let session = session {
                found = (session, codec)
                break
            }
        }
        guard let (session, codec) = found else { throw RecorderError("This Mac could not start the video encoder.") }
        self.session = session
        self.codec = codec
        self.queue = queue
        self.output = output
        rate = Double(quality.videoRate(compatible: codec == kCMVideoCodecType_H264)) / 8
        budget = rate * 5
        // An encoder that does not know one of these simply goes without it.
        set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        set(kVTCompressionPropertyKey_MaxFrameDelayCount, 3 as CFNumber)
        set(kVTCompressionPropertyKey_ProfileLevel, codec == kCMVideoCodecType_HEVC
            ? kVTProfileLevel_HEVC_Main_AutoLevel : kVTProfileLevel_H264_High_AutoLevel)
        set(kVTCompressionPropertyKey_ExpectedFrameRate, quality.framesPerSecond as CFNumber)
        set(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, 10 as CFNumber)
        set(kVTCompressionPropertyKey_ColorPrimaries, kCMFormatDescriptionColorPrimaries_ITU_R_709_2)
        set(kVTCompressionPropertyKey_TransferFunction, kCMFormatDescriptionTransferFunction_ITU_R_709_2)
        set(kVTCompressionPropertyKey_YCbCrMatrix, kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2)
        setRate()
        VTCompressionSessionPrepareToEncodeFrames(session)
    }

    deinit { VTCompressionSessionInvalidate(session) }

    private func set(_ key: CFString, _ value: CFTypeRef) { VTSessionSetProperty(session, key: key, value: value) }
    private func setRate() { set(kVTCompressionPropertyKey_AverageBitRate, Int(rate * 8 * factor) as CFNumber) }

    /// Returns false when the picture was left out to save space.
    func encode(_ image: CVPixelBuffer, at time: CMTime) -> Bool {
        account(until: time)
        // A Mac that is too slow records fewer pictures instead of falling further and further behind.
        // Some encoders hold a few pictures back before the first comes out, so the limit is well above that.
        if busy >= 20 {
            if let since = stuckSince, (time - since).seconds > 3 {
                finish()                // makes the encoder hand over what it holds
                stuckSince = nil
            } else if stuckSince == nil {
                stuckSince = time
            }
            return false
        }
        stuckSince = nil
        // Far over the budget, every second picture goes.
        if budget < -rate * 4, !skipped {
            skipped = true
            return false
        }
        skipped = false
        let status = VTCompressionSessionEncodeFrame(session, imageBuffer: image, presentationTimeStamp: time, duration: .invalid,
                                                     frameProperties: nil, infoFlagsOut: nil) { [weak self] status, _, buffer in
            self?.queue.async {
                guard let self = self else { return }
                self.busy -= 1
                guard status == noErr, let buffer = buffer else { return }
                self.budget -= Double(CMSampleBufferGetTotalSampleSize(buffer))
                self.output(buffer)
            }
        }
        if status == noErr { busy += 1 }
        return status == noErr
    }

    /// Adds the allowance for the time that has passed and steers the encoder once a second.
    private func account(until time: CMTime) {
        guard countedUntil.isValid else {
            countedUntil = time
            return
        }
        let passed = (time - countedUntil).seconds
        guard passed >= 1 else { return }
        countedUntil = time
        // Quiet times save up for busy ones, but no more than 20 seconds' worth.
        budget = min(rate * 20, budget + rate * passed)
        let wanted = budget >= rate * 4 ? 1 : max(0.25, 1 + (budget - rate * 4) / (rate * 10))
        if abs(wanted - factor) > 0.04 {
            factor = wanted
            setRate()
        }
    }

    /// Waits until every picture is compressed; the last ones are then already on the queue.
    func finish() { VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid) }
}
