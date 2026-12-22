// Records the real screen of GitHub's Mac with the real recorder, then reads the file back.
// record FILE SECONDS hevc|h264 [die]     check FILE

import AVFoundation
import CoreMedia

@main
struct RecordTest {
    static func main() async throws {
        let words = CommandLine.arguments
        let file = URL(fileURLWithPath: words[2])
        if words[1] == "check" { return try await check(file) }
        let hasMicrophone = AVCaptureDevice.default(for: .audio) != nil
        print("microphone:", AVCaptureDevice.default(for: .audio)?.localizedName ?? "none")
        let recorder = Recorder(RecordingOptions(target: .display(CGMainDisplayID()), microphone: hasMicrophone ? "" : nil,
                                                 quality: Quality(rawValue: ProcessInfo.processInfo.environment["QUALITY"] ?? "small")!,
                                                 compatible: words[4] == "h264", file: file))
        recorder.onStatus = { if Int($0.seconds * 5) % 10 == 0 { print("status", $0) } }
        recorder.onEnd = { url, problem in
            print("ended", url?.lastPathComponent ?? "-", problem ?? "without problems")
            exit(problem == nil ? 0 : 1)
        }
        do { try await recorder.start() } catch {
            print("start failed:", error)
            exit(1)
        }
        try await Task.sleep(nanoseconds: UInt64(words[3])! * 1_000_000_000)
        if words.count > 5 { kill(getpid(), SIGKILL) }
        recorder.stop()
        try await Task.sleep(nanoseconds: 30_000_000_000)
        print("did not end")
        exit(1)
    }

    static func check(_ file: URL) async throws {
        let asset = AVURLAsset(url: file)
        let seconds = try await asset.load(.duration).seconds
        let video = try await asset.loadTracks(withMediaType: .video).first!
        let audio = try await asset.loadTracks(withMediaType: .audio).first!
        let size = try await video.load(.naturalSize)
        let codec = try await video.load(.formatDescriptions).first!.mediaSubType
        let reader = try AVAssetReader(asset: asset)
        let sound = AVAssetReaderTrackOutput(track: audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true,
                                                                          AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false])
        let pictures = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
        reader.add(sound); reader.add(pictures)
        reader.startReading()
        var peaks: [Int: Float] = [:], frames = 0, pictureCount = 0, last = 0.0, longest = 0.0
        while let buffer = sound.copyNextSampleBuffer() {
            frames += buffer.numSamples
            let second = Int(buffer.presentationTimeStamp.seconds)
            try buffer.dataBuffer?.withUnsafeMutableBytes { bytes in
                for value in bytes.bindMemory(to: Float.self) { peaks[second] = max(peaks[second] ?? 0, abs(value)) }
            }
        }
        while let buffer = pictures.copyNextSampleBuffer() {
            guard buffer.numSamples > 0 else { continue }
            pictureCount += 1
            longest = max(longest, abs(buffer.presentationTimeStamp.seconds - last)); last = buffer.presentationTimeStamp.seconds
        }
        let bytes = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as! Int
        print("FILE \(file.lastPathComponent): \(codec) \(Int(size.width))x\(Int(size.height)), \(String(format: "%.2f", seconds)) s, sound \(String(format: "%.2f", Double(frames) / 48000)) s, \(pictureCount) pictures, longest step \(String(format: "%.2f", longest)) s, \(bytes / 1000) KB, \(Int(Double(bytes) * 3600 / seconds / 1e6)) MB per hour")
        print("LOUDNESS", peaks.sorted { $0.key < $1.key }.map { String(format: "%.2f", $0.value) }.joined(separator: " "))
    }
}
