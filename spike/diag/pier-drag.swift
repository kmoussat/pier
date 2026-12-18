// Test helper: real mouse drag (press at x1,y1; move in steps; release at x2,y2). Screen points. Needs Accessibility, like mclick.
import Foundation
import CoreGraphics
let a = CommandLine.arguments.dropFirst().compactMap { Double($0) }
guard a.count == 4 else { print("usage: pier-drag X1 Y1 X2 Y2"); exit(2) }
func post(_ type: CGEventType, _ x: Double, _ y: Double) { CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left)?.post(tap: .cghidEventTap) }
post(.mouseMoved, a[0], a[1]); usleep(150_000)
post(.leftMouseDown, a[0], a[1]); usleep(250_000)
let steps = 40
for i in 1...steps { let t = Double(i) / Double(steps); post(.leftMouseDragged, a[0] + (a[2] - a[0]) * t, a[1] + (a[3] - a[1]) * t); usleep(20_000) }
usleep(400_000); post(.leftMouseUp, a[2], a[3]); print("dragged")
