import SwiftUI
import AppKit
import PierCore

enum Theme {
    static let brand = Color(red: 0.07, green: 0.62, blue: 0.72)
    static let brandDark = Color(red: 0.04, green: 0.31, blue: 0.40)
}

enum Severity { case good, info, attention, problem
    var color: Color { switch self { case .good: .green; case .info: .blue; case .attention: .orange; case .problem: .red } }
    var symbol: String { switch self { case .good: "checkmark.circle.fill"; case .info: "info.circle.fill"; case .attention: "lock.shield.fill"; case .problem: "exclamationmark.triangle.fill" } }
}

extension VerdictCode {
    var severity: Severity {
        switch self {
        case .mountedOK: .good
        case .blockedByPolicy, .likelyBlockedByPolicy: .attention
        case .deviceFaulty: .problem
        default: .info
        }
    }
}

/// The menu-bar glyph: a small pier (planks narrowing toward a plug), drawn as a template image.
enum MenuBarGlyph {
    static let image: NSImage = {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setFill()
            let u = 18.0 / 64.0
            func r(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ rad: Double) { NSBezierPath(roundedRect: NSRect(x: x * u, y: (64 - y - h) * u, width: w * u, height: h * u), xRadius: rad * u, yRadius: rad * u).fill() }
            r(22, 6, 20, 10, 3); r(25, 2, 4, 7, 1.5); r(35, 2, 4, 7, 1.5)
            r(25, 20, 14, 7, 2); r(23, 30, 18, 7, 2); r(21, 40, 22, 7, 2); r(19, 50, 26, 7, 2)
            return true
        }
        img.isTemplate = true
        return img
    }()
}

struct Card<Content: View>: View {
    let content: Content
    init(@ViewBuilder _ content: () -> Content) { self.content = content() }
    var body: some View {
        content.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.08)))
    }
}
