// Fills the screen with moving pictures and changing text, like a video in a meeting.

import AppKit

final class Moving: NSView {
    var step = 0.0
    override func draw(_ rect: NSRect) {
        step += 1
        for index in 0..<60 {
            let n = Double(index)
            NSColor(hue: (n / 60 + step / 300).truncatingRemainder(dividingBy: 1), saturation: 0.5, brightness: 0.8, alpha: 1).setFill()
            let x = (sin(step / 40 + n) + 1) / 2 * bounds.width, y = (cos(step / 55 + n * 1.7) + 1) / 2 * bounds.height
            NSBezierPath(ovalIn: NSRect(x: x - 90, y: y - 90, width: 180, height: 180)).fill()
        }
        for line in 0..<20 {
            ("Line \(Int(step) / 10 + line): the meeting moves on and the words keep scrolling" as NSString)
                .draw(at: NSPoint(x: 60, y: CGFloat(line) * 34 + 40), withAttributes: [.font: NSFont.systemFont(ofSize: 22)])
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let window = NSWindow(contentRect: NSScreen.main!.frame, styleMask: .borderless, backing: .buffered, defer: false)
let view = Moving()
window.contentView = view
window.orderFrontRegardless()
Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { _ in view.needsDisplay = true }
app.run()
