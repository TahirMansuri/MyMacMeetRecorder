// Checks the mixing of the two sounds with plain numbers.

import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print((ok ? "ok    " : "FAIL  ") + what)
    if !ok { failures += 1 }
}
func tone(_ value: Float, _ count: Int) -> [Float] { return [Float](repeating: value, count: count) }

@main
struct MixerTests {
    static func main() {
        let a = Mixer()
        a.add(.meeting, at: 0, tone(0.2, 4800), tone(0.1, 4800))
        a.add(.microphone, at: 2400, tone(0.3, 4800), tone(0.3, 4800))
        check(a.complete([.meeting, .microphone], latest: 0) == 4800, "waits for the slower sound")
        let one = a.take(until: 7200)!.samples
        check(one.count == 14400 && one[0] == 0.2 && one[1] == 0.1, "left and right stay apart")
        check(abs(one[2 * 3000] - 0.5) < 1e-6 && abs(one[2 * 6000] - 0.3) < 1e-6, "both sounds are mixed at the right time")

        let b = Mixer()
        b.add(.meeting, at: 0, tone(0.1, 1000), tone(0.1, 1000))
        b.add(.meeting, at: 1007, tone(0.1, 1000), tone(0.1, 1000))
        b.add(.meeting, at: 1990, tone(0.1, 1000), tone(0.1, 1000))
        let two = b.take(until: 3000)!.samples
        check(two.allSatisfy { $0 == 0.1 }, "uneven time stamps leave no clicks")

        let c = Mixer()
        c.add(.microphone, at: 0, tone(0.1, 1000), tone(0.1, 1000))
        c.add(.microphone, at: 48000, tone(0.1, 1000), tone(0.1, 1000))
        let three = c.take(until: 49000)!.samples
        check(three[2 * 20000] == 0 && three[2 * 48500] == 0.1, "a real gap becomes silence")

        let d = Mixer()
        _ = d.take(until: 1000)
        d.add(.meeting, at: 500, tone(0.1, 1000), tone(0.1, 1000))
        d.add(.meeting, at: 900_000_000, tone(0.1, 10), tone(0.1, 10))
        d.add(.microphone, at: -5000, tone(0.9, 1000), tone(0.9, 1000))
        let late = d.take(until: 2000)!
        check(late.start == 1000 && late.samples[0] == 0.1 && late.samples[2 * 600] == 0, "late and broken sound is trimmed")
        check(d.take(until: 1500) == nil && d.position == 2000, "time never runs backwards")
        check(Mixer.limit(1.8) <= 1 && Mixer.limit(-1.8) >= -1 && Mixer.limit(0.5) == 0.5, "loud voices do not crackle")
        print(failures == 0 ? "All tests passed." : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
