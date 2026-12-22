// Records a screen or a window with the Mac's sound and the microphone into one small MP4.

import AVFoundation
import CoreMedia
import ScreenCaptureKit
import VideoToolbox

enum Quality: String, CaseIterable, Identifiable {
    case small, medium, better
    var id: String { return rawValue }

    /// Bits per second of the picture.
    func videoRate(compatible: Bool) -> Int {
        let rate = self == .small ? 350_000 : self == .medium ? 800_000 : 2_000_000
        return compatible ? rate * 8 / 5 : rate         // H.264 needs more for the same picture
    }
    /// Speech needs little, and one channel.
    var audioRate: Int { return self == .small ? 48_000 : self == .medium ? 64_000 : 96_000 }
    var audioChannels: Int { return self == .better ? 2 : 1 }
    var framesPerSecond: Int { return self == .small ? 10 : 15 }

    /// What an hour takes when the picture keeps moving. A still picture takes far less.
    func bytesPerHour(compatible: Bool) -> Int64 {
        return Int64(videoRate(compatible: compatible) + audioRate) / 8 * 3600
    }
}

struct RecordingOptions {
    enum Target: Hashable { case display(CGDirectDisplayID), window(CGWindowID) }

    var target: Target
    /// Nil records no microphone, "" follows the Mac's current input.
    var microphone: String?
    var quality = Quality.small
    /// H.264 plays everywhere, but makes larger files than HEVC.
    var compatible = false
    var file: URL
}

struct RecordingStatus {
    var seconds = 0.0
    var bytes: Int64 = 0
    var meetingLevel: Float = 0         // 0 to 1
    var microphoneLevel: Float = 0
}

struct RecorderError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// Everything after `start` happens on `queue`.
final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    var onStatus: (RecordingStatus) -> Void = { _ in }      // both are called on the main thread
    var onEnd: (URL?, String?) -> Void = { _, _ in }

    private let options: RecordingOptions
    private let queue = DispatchQueue(label: "recorder", qos: .userInitiated)
    private var stream: SCStream?
    private var configuration = SCStreamConfiguration()
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var frames: AVAssetWriterInputPixelBufferAdaptor?
    private var audio: AVAssetWriterInput?
    private var ticker: DispatchSourceTimer?

    private var began: CMTime?                  // time stamp of the first picture
    private var lastFrame: CVPixelBuffer?
    private var lastTime = CMTime.invalid
    private var isEnding = false
    private var ended = false

    private let mixer = Mixer()
    private var converters: [Mixer.Source: SoundReader] = [:]
    private var waiting: [CMSampleBuffer] = []
    private var levels: [Mixer.Source: Float] = [:]
    private var ticks = 0
    private var currentMicrophone: String?
    private lazy var soundFormat: CMAudioFormatDescription? = {
        var description = AudioStreamBasicDescription(
            mSampleRate: Double(Mixer.rate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil,
                                       magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        return format
    }()

    init(_ options: RecordingOptions) { self.options = options }

    // MARK: Starting

    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let filter: SCContentFilter
        switch options.target {
        case .display(let id):
            guard let display = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first else {
                throw RecorderError("The screen was not found.")
            }
            // The recorder's own window stays out of the picture.
            let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        case .window(let id):
            guard let window = content.windows.first(where: { $0.windowID == id }) else {
                throw RecorderError("That window is no longer open. Choose it again.")
            }
            filter = SCContentFilter(desktopIndependentWindow: window)
        }
        let size = Recorder.videoSize(for: filter.contentRect.size)
        configuration.width = Int(size.width)
        configuration.height = Int(size.height)
        configuration.scalesToFit = true
        configuration.preservesAspectRatio = true
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(options.quality.framesPerSecond))
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.showsCursor = true
        configuration.queueDepth = 6
        configuration.capturesAudio = true
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = Mixer.rate
        configuration.channelCount = 2
        if options.microphone != nil {
            currentMicrophone = Recorder.microphoneID(options.microphone)
            configuration.captureMicrophone = currentMicrophone != nil
            configuration.microphoneCaptureDeviceID = currentMicrophone
        }

        try prepareWriter(size)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        if options.microphone != nil {
            try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
        }
        self.stream = stream
        do {
            try await stream.startCapture()
        } catch {
            queue.sync {
                ended = true
                writer?.cancelWriting()
            }
            try? FileManager.default.removeItem(at: options.file)
            throw error
        }
        let ticker = DispatchSource.makeTimerSource(queue: queue)
        ticker.schedule(deadline: .now() + 0.1, repeating: 0.1)
        ticker.setEventHandler { [weak self] in self?.tick() }
        ticker.resume()
        queue.async { self.ticker = ticker }
    }

    /// Fits inside 1920 × 1080 and keeps the shape: 1728 × 1080 on a MacBook.
    static func videoSize(for source: CGSize) -> CGSize {
        guard source.width > 0, source.height > 0 else { return CGSize(width: 1920, height: 1080) }
        let scale = min(1920 / source.width, 1080 / source.height)
        func even(_ value: CGFloat) -> CGFloat { return max(2, (value / 2).rounded() * 2) }
        return CGSize(width: even(source.width * scale), height: even(source.height * scale))
    }

    static func microphoneID(_ wanted: String?) -> String? {
        guard let wanted = wanted else { return nil }
        if !wanted.isEmpty, let device = AVCaptureDevice(uniqueID: wanted), device.isConnected { return wanted }
        return AVCaptureDevice.default(for: .audio)?.uniqueID
    }

    private func prepareWriter(_ size: CGSize) throws {
        var problem: Error?
        for codec in options.compatible ? [AVVideoCodecType.h264] : [.hevc, .h264] {
            let writer = try AVAssetWriter(outputURL: options.file, fileType: .mp4)
            // The file is written in pieces, so a crash or a power cut loses only the last seconds.
            writer.movieFragmentInterval = CMTime(value: 5, timescale: 1)
            let rate = options.quality.videoRate(compatible: codec == .h264)
            let settings: [String: Any] = [
                AVVideoCodecKey: codec, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
                AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: rate,
                                                  // A hard limit: never more than this many bytes in 10 seconds.
                                                  kVTCompressionPropertyKey_DataRateLimits as String: [rate / 8 * 12, 10],
                                                  AVVideoAllowFrameReorderingKey: false,
                                                  AVVideoExpectedSourceFrameRateKey: options.quality.framesPerSecond,
                                                  AVVideoMaxKeyFrameIntervalDurationKey: 8]
            ]
            guard writer.canApply(outputSettings: settings, forMediaType: .video) else { continue }
            let video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            video.expectsMediaDataInRealTime = true
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Mixer.rate, AVNumberOfChannelsKey: options.quality.audioChannels,
                AVEncoderBitRateKey: options.quality.audioRate
            ])
            audio.expectsMediaDataInRealTime = true
            guard writer.canAdd(video), writer.canAdd(audio) else { continue }
            writer.add(video)
            writer.add(audio)
            frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
            if writer.startWriting() {
                self.writer = writer
                self.video = video
                self.audio = audio
                return
            }
            problem = writer.error
            try? FileManager.default.removeItem(at: options.file)
        }
        throw problem ?? RecorderError("This Mac could not start the video encoder.")
    }

    // MARK: Pictures and sound arriving

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !ended, buffer.isValid else { return }
        switch type {
        case .screen: picture(buffer)
        case .audio: sound(buffer, .meeting)
        case .microphone: sound(buffer, .microphone)
        @unknown default: break
        }
    }

    private func picture(_ buffer: CMSampleBuffer) {
        guard let list = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = (list.first?[.status] as? Int).flatMap(SCFrameStatus.init(rawValue:)), status == .complete,
              let image = buffer.imageBuffer else { return }
        let time = buffer.presentationTimeStamp
        if began == nil {
            began = time
            writer?.startSession(atSourceTime: time)
        }
        lastFrame = image
        append(image, at: time)
    }

    private func append(_ image: CVPixelBuffer, at wanted: CMTime) {
        guard let video = video, video.isReadyForMoreMediaData else { return }
        var time = wanted
        if lastTime.isValid { time = max(time, lastTime + CMTime(value: 1, timescale: 60)) }
        if frames?.append(image, withPresentationTime: time) == true { lastTime = time }
    }

    private func sound(_ buffer: CMSampleBuffer, _ source: Mixer.Source) {
        guard let began = began else { return }
        let reader = converters[source] ?? SoundReader(isVoice: source == .microphone)
        converters[source] = reader
        guard let (left, right) = reader.read(buffer) else { return }
        let peak = left.reduce(Float(0)) { max($0, abs($1)) }
        levels[source] = max(levels[source] ?? 0, peak)
        mixer.add(source, at: frame(at: buffer.presentationTimeStamp - began), left, right)
        flush()
    }

    private func frame(at time: CMTime) -> Int { return Int((time.seconds * Double(Mixer.rate)).rounded()) }

    private var now: CMTime { return CMClockGetTime(CMClockGetHostTimeClock()) }

    /// Writes the sound that is complete. A source that has gone quiet holds it up for a moment only.
    private func flush(to end: CMTime? = nil) {
        guard let began = began, let audio = audio, let format = soundFormat else { return }
        let sources: [Mixer.Source] = options.microphone == nil ? [.meeting] : [.meeting, .microphone]
        let limit = end.map { frame(at: $0 - began) }
            ?? mixer.complete(sources, latest: frame(at: now - began) - Mixer.rate)
        // Pieces of a tenth of a second, so that the encoder is not called for every few samples.
        if end != nil || limit - mixer.position >= Mixer.rate / 10, let piece = mixer.take(until: limit),
           let buffer = Recorder.sampleBuffer(piece.samples, format,
                                              at: began + CMTime(value: CMTimeValue(piece.start), timescale: CMTimeScale(Mixer.rate))) {
            waiting.append(buffer)
        }
        while let first = waiting.first, audio.isReadyForMoreMediaData {
            audio.append(first)
            waiting.removeFirst()
        }
    }

    private static func sampleBuffer(_ samples: [Float], _ format: CMAudioFormatDescription, at time: CMTime) -> CMSampleBuffer? {
        let bytes = samples.count * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: bytes,
                                                 flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let data = block,
              samples.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: data,
                                                                      offsetIntoDestination: 0, dataLength: bytes) }) == noErr
        else { return nil }
        var buffer: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: data, formatDescription: format,
                                                             sampleCount: samples.count / 2, presentationTimeStamp: time,
                                                             packetDescriptions: nil, sampleBufferOut: &buffer)
        return buffer
    }

    // MARK: Ten times a second

    private func tick() {
        guard !ended, let began = began else { return }
        ticks += 1
        // The system sends no pictures while nothing moves. One a second keeps the video easy to skip through.
        if let image = lastFrame, (now - lastTime).seconds > 1 { append(image, at: now) }
        flush()
        if ticks % 2 == 0 {
            let size = (try? FileManager.default.attributesOfItem(atPath: options.file.path)[.size] as? NSNumber)?.int64Value ?? 0
            let status = RecordingStatus(seconds: (now - began).seconds, bytes: size,
                                         meetingLevel: levels[.meeting] ?? 0, microphoneLevel: levels[.microphone] ?? 0)
            levels = [:]
            DispatchQueue.main.async { self.onStatus(status) }
        }
        if ticks % 20 == 0 { followMicrophone() }
        if writer?.status == .failed { finish("The recording stopped: \(Recorder.describe(writer?.error)).") }
        if ticks % 50 == 0, let free = Recorder.freeSpace(options.file), free < 500_000_000 {
            finish("The recording stopped because the disk is almost full.")
        }
    }

    /// Includes the numbers, as the system's own words are often only "could not be completed".
    static func describe(_ error: Error?) -> String {
        guard let error = error as NSError? else { return "unknown problem" }
        let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError
        return "\(error.localizedDescription) (\(error.domain) \(error.code)\(cause.map { ", \($0.domain) \($0.code)" } ?? ""))"
    }

    static func freeSpace(_ file: URL) -> Int64? {
        let folder = file.deletingLastPathComponent().path
        return (try? FileManager.default.attributesOfFileSystem(forPath: folder)[.systemFreeSize] as? NSNumber)?.int64Value
    }

    /// Switches to the new microphone when headphones are connected or removed during the meeting.
    private func followMicrophone() {
        guard options.microphone != nil, let id = Recorder.microphoneID(options.microphone), id != currentMicrophone else { return }
        currentMicrophone = id
        configuration.captureMicrophone = true
        configuration.microphoneCaptureDeviceID = id
        stream?.updateConfiguration(configuration) { _ in }
    }

    // MARK: Ending

    func stop() { queue.async { self.finish(nil) } }

    /// The window was closed, the screen was locked away, or the user stopped sharing from the menu bar.
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let isChoice = (error as? SCStreamError)?.code == .userStopped
        queue.async { self.finish(isChoice ? nil : "The recording ended early: \(error.localizedDescription)") }
    }

    private func finish(_ reason: String?) {
        guard !isEnding else { return }
        isEnding = true
        ticker?.cancel()
        let end = now
        Task {
            // Sound that is still on its way arrives before this returns.
            try? await self.stream?.stopCapture()
            self.queue.async { self.close(end, reason) }
        }
    }

    private func close(_ end: CMTime, _ reason: String?) {
        ended = true
        guard let writer = writer, let began = began, writer.status == .writing else {
            let isEmpty = began == nil
            writer?.cancelWriting()
            if isEmpty { try? FileManager.default.removeItem(at: options.file) }
            let text = reason ?? (isEmpty ? "Nothing was recorded." : "The file could not be finished.")
            DispatchQueue.main.async { self.onEnd(isEmpty ? nil : self.options.file, text) }
            return
        }
        if let image = lastFrame { append(image, at: end) }
        flush(to: end)
        for buffer in waiting {
            for _ in 0..<100 where audio?.isReadyForMoreMediaData == false { usleep(5_000) }
            audio?.append(buffer)
        }
        waiting = []
        video?.markAsFinished()
        audio?.markAsFinished()
        writer.endSession(atSourceTime: max(end, lastTime))
        writer.finishWriting {
            let text = writer.status == .completed ? reason
                : "The file could not be finished: \(Recorder.describe(writer.error))"
            DispatchQueue.main.async { self.onEnd(self.options.file, text) }
        }
    }
}

/// Turns the sound of any device into 48 kHz left and right samples.
final class SoundReader {
    private let isVoice: Bool
    private var converter: AVAudioConverter?
    private var input: AVAudioFormat?

    init(isVoice: Bool) { self.isVoice = isVoice }

    func read(_ buffer: CMSampleBuffer) -> ([Float], [Float])? {
        guard let description = buffer.formatDescription, buffer.numSamples > 0 else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        guard let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(buffer.numSamples)) else { return nil }
        pcm.frameLength = AVAudioFrameCount(buffer.numSamples)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(buffer, at: 0, frameCount: Int32(buffer.numSamples),
                                                           into: pcm.mutableAudioBufferList) == noErr else { return nil }
        if format != input {
            input = format
            // More than two channels only happens with special microphones; the first one is enough.
            let channels: AVAudioChannelCount = format.channelCount == 2 ? 2 : 1
            guard let output = AVAudioFormat(standardFormatWithSampleRate: Double(Mixer.rate), channels: channels) else { return nil }
            converter = AVAudioConverter(from: format, to: output)
            if format.channelCount > 2 { converter?.channelMap = [0] }
        }
        guard let converter = converter else { return nil }
        let room = AVAudioFrameCount(Double(pcm.frameLength) * Double(Mixer.rate) / format.sampleRate) + 64
        guard let result = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: room) else { return nil }
        var given = false
        var problem: NSError?
        converter.convert(to: result, error: &problem) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : pcm
        }
        guard problem == nil, result.frameLength > 0, let data = result.floatChannelData else { return nil }
        let count = Int(result.frameLength)
        let first = Array(UnsafeBufferPointer(start: data[0], count: count))
        guard result.format.channelCount == 2 else { return (first, first) }
        let second = Array(UnsafeBufferPointer(start: data[1], count: count))
        guard isVoice else { return (first, second) }
        // A voice belongs in the middle, also when only one side of the microphone picks it up.
        let leftIsSilent = !first.contains { abs($0) > 0.0001 }
        let rightIsSilent = !second.contains { abs($0) > 0.0001 }
        if leftIsSilent { return (second, second) }
        if rightIsSilent { return (first, first) }
        var voice = first
        for index in 0..<count { voice[index] = (first[index] + second[index]) * 0.5 }
        return (voice, voice)
    }
}
