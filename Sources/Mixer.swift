// Puts two sounds, your microphone and the meeting, into one stereo track at the right time.

import Foundation

final class Mixer {
    static let rate = 48_000
    enum Source: Int, CaseIterable { case meeting, microphone }

    /// Small differences in the time stamps are ignored; larger ones are real gaps.
    private let tolerance = Mixer.rate / 20
    private var left: [Float] = []
    private var right: [Float] = []
    private var ends = [Int?](repeating: nil, count: Source.allCases.count)
    /// The first frame that has not been handed out yet. Frame 0 is the start of the recording.
    private(set) var position = 0

    /// Adds sound that begins at `frame`.
    func add(_ source: Source, at frame: Int, _ newLeft: [Float], _ newRight: [Float]) {
        let count = min(newLeft.count, newRight.count)
        guard count > 0, frame < position + 60 * Mixer.rate else { return }     // a broken time stamp
        var start = frame, skip = 0
        if let end = ends[source.rawValue] {
            if abs(frame - end) <= tolerance {
                start = end
            } else if frame < end {
                skip = end - frame          // already have this part
                start = end
            }
        }
        if start < position {               // too late, or from before the recording
            skip += position - start
            start = position
        }
        guard skip < count else { return }
        let used = count - skip, offset = start - position
        grow(to: offset + used)
        for index in 0..<used {
            left[offset + index] += newLeft[skip + index]
            right[offset + index] += newRight[skip + index]
        }
        ends[source.rawValue] = start + used
    }

    /// How far the sound is complete: every active source has reached it, or `latest` has passed.
    func complete(_ sources: [Source], latest: Int) -> Int {
        let reached = sources.map { ends[$0.rawValue] ?? 0 }.min() ?? 0
        return max(reached, latest)
    }

    /// Takes out everything before `frame`, left and right in turn. Silence fills the gaps.
    func take(until frame: Int) -> (start: Int, samples: [Float])? {
        let count = frame - position
        guard count > 0 else { return nil }
        grow(to: count)
        var samples = [Float](repeating: 0, count: count * 2)
        for index in 0..<count {
            samples[index * 2] = Mixer.limit(left[index])
            samples[index * 2 + 1] = Mixer.limit(right[index])
        }
        left.removeFirst(count)
        right.removeFirst(count)
        let start = position
        position = frame
        return (start, samples)
    }

    private func grow(to count: Int) {
        if left.count < count {
            left.append(contentsOf: repeatElement(0, count: count - left.count))
            right.append(contentsOf: repeatElement(0, count: count - right.count))
        }
    }

    /// Two loud voices together bend softly instead of crackling.
    static func limit(_ value: Float) -> Float {
        let size = abs(value)
        guard size > 0.8 else { return value }
        let soft = 0.8 + 0.2 * tanhf((size - 0.8) / 0.2)
        return value < 0 ? -soft : soft
    }
}
