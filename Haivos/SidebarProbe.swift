#if DEBUG
import UIKit
import SwiftUI

// Read the button itself, before the row's spacer and minimum height. The
// gallery fixture's first title is eight CJK characters at 17 pt.
struct SidebarTitleCheck: ViewModifier {
    let id: String
    private static let measuring = ProcessInfo.processInfo.environment["GALLERY"] == "sidebar"

    func body(content: Content) -> some View {
        if Self.measuring && id == "1" {
            content.onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                guard size.width > 0 && size.height > 0 else { return }
                let result = "\(size.width) \(size.height)\n"
                try? result.write(to: URL.documentsDirectory.appendingPathComponent("sidebar-title.txt"),
                                  atomically: true, encoding: .utf8)
            }
        } else {
            content
        }
    }
}

// Main-run-loop delivery gaps are not GPU presentation times. Collect the
// samples in memory without simctl recording, and write only after settling.
@MainActor final class SidebarProbe: NSObject {
    static let shared = SidebarProbe()
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var phase = ""
    private var rows = ["phase,gap_ms,budget_ms,root_evaluations,panel_evaluations,layer_evaluations,stack_evaluations,card_builds"]
    private var preparedBeforeOpening = false
    func didPrepareControls() {
        if restingOrigin == nil { preparedBeforeOpening = true }
    }

    private var historyOrigin: CGFloat?
    private var restingOrigin: CGFloat?
    private var largestShift: CGFloat = 0

    func historyTop(_ top: CGFloat) {
        historyOrigin = top
        if let restingOrigin {
            largestShift = max(largestShift, abs(top - restingOrigin))
        }
    }

    private var stacks = 0
    private var cards = 0
    static func stack() { if shared.link != nil { shared.stacks += 1 } }
    static func card() { if shared.link != nil { shared.cards += 1 } }

    private var roots = 0
    private var panels = 0
    private var layers = 0

    static func root() { if shared.link != nil { shared.roots += 1 } }
    static func panel() { if shared.link != nil { shared.panels += 1 } }
    static func layer() { if shared.link != nil { shared.layers += 1 } }

    @objc private func tick(_ sender: CADisplayLink) {
        let now = CACurrentMediaTime()
        if !phase.isEmpty, last > 0 {
            let budget = (sender.targetTimestamp - sender.timestamp) * 1000
            rows.append("\(phase),\((now - last) * 1000),\(budget),\(roots),\(panels),\(layers),\(stacks),\(cards)")
        }
        last = now
        stacks = 0
        cards = 0
        roots = 0
        panels = 0
        layers = 0
    }

    func runStack(pull: (CGFloat) -> Void, change: (Bool) -> Void) async throws {
        let clock = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link = clock
        clock.add(to: .main, forMode: .common)
        defer { clock.invalidate(); link = nil; phase = "" }
        try await Task.sleep(for: .milliseconds(350))
        for i in 1...4 {
            for expand in [true, false] {
                if i > 1 {
                    phase = expand ? "pullUp-\(i)" : "pullDown-\(i)"
                    for step in 1...24 {
                        pull(CGFloat(step) / 24 * (expand ? -1 : 1))
                        try await Task.sleep(for: .milliseconds(16))
                    }
                }
                phase = expand ? "expand-\(i)" : "fold-\(i)"
                pull(0)
                change(expand)
                try await Task.sleep(for: .milliseconds(500))
                phase = ""
                try await Task.sleep(for: .milliseconds(250))
            }
        }
        try rows.joined(separator: "\n").write(to: URL.documentsDirectory.appendingPathComponent("stack-frames.csv"),
                                              atomically: true, encoding: .utf8)
    }

    func run(reveal: (Bool) -> Void, drag: (Bool, CGFloat) -> Void,
             release: (Bool, CGFloat, CGFloat) -> Void) async throws {
        let clock = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link = clock
        clock.add(to: .main, forMode: .common)
        defer { clock.invalidate(); link = nil; phase = "" }
        // Include the initial idle preparation in the report. It must not
        // introduce its own long stall before the first measured gesture.
        phase = "startup"
        try await Task.sleep(for: .milliseconds(4350))
        let startupRows = rows.count
        // A freshly booted simulator may not be delivering frames yet. A
        // missing idle interval makes the very first transition unmeasurable.
        phase = "idle"
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(100))
            if rows.count - startupRows >= 60 { break }
        }
        // Start with the closed viewport. The first reveal must not move
        // the history list down by the height of the fixed navigation.
        restingOrigin = historyOrigin
        for i in 1...4 {
            for open in [true, false] {
                phase = open ? "open-\(i)" : "close-\(i)"
                reveal(open)
                try await Task.sleep(for: .milliseconds(480))
                phase = ""
                try await Task.sleep(for: .milliseconds(260))
            }
        }
        for i in 1...3 {
            for (name, opening, amount, projection) in [
                ("dragOpen", true, 0.64, 0.83), ("cancel", false, 0.27, 0.09), ("dragClose", false, 0.69, 0.88)
            ] {
                phase = "\(name)-\(i)"
                let start = CACurrentMediaTime()
                var t: CGFloat = 0
                repeat {
                    try await Task.sleep(for: .milliseconds(16))
                    t = min(1, CGFloat(CACurrentMediaTime() - start) / 0.68)
                    drag(opening, CGFloat(amount) * t * (2 - t))
                } while t < 1
                release(opening, CGFloat(amount), CGFloat(projection))
                try await Task.sleep(for: .milliseconds(420))
                phase = ""
                try await Task.sleep(for: .milliseconds(220))
            }
        }
        let metrics = "\(restingOrigin ?? -1) \(largestShift) \(preparedBeforeOpening)\n"
        try metrics.write(to: URL.documentsDirectory.appendingPathComponent("sidebar-viewport.txt"),
                          atomically: true, encoding: .utf8)
        try rows.joined(separator: "\n").write(to: URL.documentsDirectory.appendingPathComponent("sidebar-frames.csv"),
                                              atomically: true, encoding: .utf8)
    }
}
#endif
