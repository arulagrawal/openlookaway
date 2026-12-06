import CoreGraphics
import Foundation
// move x0 y0 x1 y1 seconds: glide the pointer in a straight line.
let a = CommandLine.arguments.dropFirst().map { Double($0)! }
let steps = Int(a[4] * 120)
for i in 0...steps {
    let t = Double(i) / Double(steps)
    let p = CGPoint(x: a[0] + (a[2] - a[0]) * t, y: a[1] + (a[3] - a[1]) * t)
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(8_333)
}
