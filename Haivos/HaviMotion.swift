import SwiftUI

extension EnvironmentValues {
    @Entry var pauseHaviPortrait = false
}

struct HaviPortrait: View {
    @Environment(\.pauseHaviPortrait) private var covered
    var size: CGFloat = 76
    var listening = false
    var interactive = false
    var eyesClosed = false
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    private var reduce: Bool {
        #if DEBUG
            if ProcessInfo.processInfo.environment["GALLERY"] == "haviReduced" { return true }
        #endif
        return reducedMotion
    }
    @Environment(\.scenePhase) private var phase
    @Environment(\.conservePower) private var lowPower
    @State private var touches = 0
    @State private var visible = false

    #if DEBUG
        @State private var recordingInput = false
        private var isListening: Bool { listening || recordingInput }
    #else
        private var isListening: Bool { listening }
    #endif

    var body: some View {
        Group {
            if interactive && !reduce {
                Button {
                    touches += 1
                } label: {
                    portrait.contentShape(Rectangle())
                }
                .accessibilityLabel("和 Havi 打招呼").buttonStyle(GlassPress())
                .sensoryFeedback(.selection, trigger: touches)
            } else {
                portrait.accessibilityHidden(true)
            }
        }.onAppear { visible = true }.onDisappear { visible = false }
            #if DEBUG
                .task {
                    guard interactive, ProcessInfo.processInfo.environment["GALLERY"] == "havi" else { return }
                    let signal = URL.documentsDirectory.appendingPathComponent("motion-start")
                    do {
                        while !FileManager.default.fileExists(atPath: signal.path) {
                            try await Task.sleep(for: .milliseconds(200))
                        }
                        try await Task.sleep(for: .seconds(8))
                        touches += 1
                        try await Task.sleep(for: .seconds(1))
                        recordingInput = true
                        try await Task.sleep(for: .seconds(4))
                        recordingInput = false
                    } catch { return }
                }
            #endif
    }

    @ViewBuilder private var portrait: some View {
        Group {
            if reduce || (lowPower && !interactive) {
                Image("HaviMascot").renderingMode(.original).resizable().scaledToFit()
            } else {
                MotionCanvas(listening: isListening, touches: touches, eyesClosed: eyesClosed,
                             paused: covered || !visible || phase != .active)
            }
        }.frame(width: size, height: size * 124 / 120)
    }
}

// Layout is fixed. Only composited layers move, independent of message updates.
private struct MotionCanvas: UIViewRepresentable {
    let listening: Bool
    let touches: Int
    let eyesClosed: Bool
    let paused: Bool
    func makeUIView(context: Context) -> PortraitView {
        let view = PortraitView()
        view.lastTap = touches
        return view
    }
    func updateUIView(_ view: PortraitView, context: Context) {
        view.setPaused(paused)
        if view.listening != listening { view.play(listening) }
        view.setEyesClosed(eyesClosed)
        if view.lastTap != touches {
            view.lastTap = touches
            view.greet()
        }
    }
}

private final class PortraitView: UIView {
    var lastTap = 0
    var listening: Bool?
    private let canvas = CALayer()
    private let character = CALayer()
    private let eyes = CALayer()
    private let eyelids = CALayer()
    private var eyesClosed = false
    private let shadow = CALayer()
    private let gleam = CAGradientLayer()
    private let art = CGRect(x: 0, y: 0, width: 120, height: 124)
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        canvas.bounds = art
        layer.addSublayer(canvas)
        for (node, image) in [(shadow, "HaviShadow"), (character, "HaviBody"), (eyes, "HaviEyes")] {
            node.frame = art
            node.contents = UIImage(named: image)?.cgImage
            (node === eyes ? eyelids : canvas).addSublayer(node)
        }
        eyelids.frame = art
        character.addSublayer(eyelids)
        let glass = CALayer()
        glass.frame = art
        let shape = CALayer()
        shape.frame = art
        shape.contents = character.contents
        glass.mask = shape
        character.insertSublayer(glass, below: eyes)
        gleam.bounds = CGRect(x: 0, y: 0, width: 32, height: 165)
        gleam.position = CGPoint(x: 60, y: 62)
        gleam.startPoint = CGPoint(x: 0, y: 0.5)
        gleam.endPoint = CGPoint(x: 1, y: 0.5)
        let edge = UIColor.white.withAlphaComponent(0).cgColor
        gleam.colors = [edge, UIColor.white.cgColor, edge]
        gleam.setAffineTransform(CGAffineTransform(rotationAngle: -0.42))
        gleam.opacity = 0
        glass.addSublayer(gleam)
    }
    required init?(coder: NSCoder) { nil }
    override func layoutSubviews() {
        super.layoutSubviews()
        let ratio = min(bounds.width / 120, bounds.height / 124)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.position = CGPoint(x: bounds.midX, y: bounds.midY)
        canvas.setAffineTransform(CGAffineTransform(scaleX: ratio, y: ratio))
        CATransaction.commit()
    }
    // Freeze the common clock, including one-shot gestures, instead of
    // rebuilding the view and restarting all the loops when a sheet closes.
    func setPaused(_ paused: Bool) {
        guard paused != (canvas.speed == 0) else { return }
        let now = CACurrentMediaTime()
        if paused {
            let local = canvas.convertTime(now, from: nil)
            canvas.speed = 0
            canvas.timeOffset = local
        } else {
            let offset = canvas.timeOffset
            canvas.speed = 1
            canvas.timeOffset = 0
            canvas.beginTime = 0
            canvas.beginTime = canvas.convertTime(now, from: nil) - offset
        }
    }

    private func animate(
        _ node: CALayer, _ key: String, _ points: [(Double, Double)], _ seconds: Double, once: Bool = false
    ) {
        let motion = CAKeyframeAnimation(keyPath: key)
        motion.keyTimes = points.map { NSNumber(value: $0.0) }
        motion.values = points.map { NSNumber(value: $0.1) }
        motion.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: points.count - 1)
        motion.duration = seconds
        motion.repeatCount = once ? 0 : .infinity
        node.add(motion, forKey: (once ? "hello." : "idle.") + key)
    }
    // Keep password focus independent of the blink and greeting animations.
    func setEyesClosed(_ closed: Bool) {
        guard closed != eyesClosed else { return }
        eyesClosed = closed
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.16)
        eyelids.setAffineTransform(CGAffineTransform(scaleX: 1, y: closed ? 0.12 : 1))
        CATransaction.commit()
    }
    func play(_ active: Bool) {
        listening = active
        let period = active ? 2.2 : 7.6
        let lift: [(Double, Double)] =
            active
            ? [(0, 0), (0.5, -4), (1, 0)]
            : [
                (0, 0), (0.18, -2.6), (0.36, 0.4), (0.54, -2), (0.68, 2), (0.74, -10), (0.8, 2), (0.85, -2), (0.9, 0),
                (1, 0),
            ]
        animate(character, "transform.translation.y", lift, period)
        animate(character, "transform.rotation.z", lift.map { ($0.0, $0.1 * 0.007) }, period)
        animate(character, "transform.scale.y", lift.map { ($0.0, 1 - $0.1 * 0.007) }, period)
        animate(shadow, "transform.scale.x", lift.map { ($0.0, 1 + $0.1 * 0.028) }, period)
        animate(shadow, "opacity", lift.map { ($0.0, 0.9 + $0.1 * 0.044) }, period)
        animate(
            eyes, "transform.scale.y",
            [
                (0, 1), (0.26, 1), (0.28, 0.13), (0.3, 1), (0.76, 1), (0.78, 0.13), (0.8, 1), (0.84, 1), (0.86, 0.13),
                (0.88, 1), (1, 1),
            ], active ? 4.8 : 6.4)
        // Gaze and reflection are independent of listening and keyboard focus.
        guard eyes.animation(forKey: "idle.transform.translation.x") == nil else { return }
        animate(
            eyes, "transform.translation.x",
            [(0, 0), (0.21, 0), (0.28, -2), (0.38, -2), (0.44, 0), (0.52, 2.5), (0.64, 2.5), (0.72, 0), (1, 0)], 9.4)
        animate(gleam, "position.x", [(0, -22), (0.58, -22), (0.84, 140), (1, 140)], 6.2)
        animate(gleam, "opacity", [(0, 0), (0.58, 0), (0.7, 0.34), (0.84, 0), (1, 0)], 6.2)
    }
    func greet() {
        animate(
            character, "transform.translation.y", [(0, 0), (0.16, 3), (0.47, -13), (0.74, 2), (0.9, -2), (1, 0)], 0.56,
            once: true)
        animate(
            character, "transform.scale.y", [(0, 1), (0.16, 0.88), (0.47, 1.09), (0.74, 0.94), (1, 1)], 0.56, once: true
        )
        animate(shadow, "transform.scale.x", [(0, 1), (0.16, 1.1), (0.47, 0.65), (1, 1)], 0.56, once: true)
        animate(eyes, "transform.scale.y", [(0, 1), (0.16, 0.18), (0.45, 1.1), (1, 1)], 0.56, once: true)
    }
}

struct ThinkingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var phase
    @Environment(\.conservePower) private var lowPower
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduce || lowPower || phase != .active)) { tick in
            let time = tick.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    let wave = reduce || lowPower ? 0.0 : max(0, sin((time - Double(i) * 0.14) * 5))
                    Circle().frame(width: 5, height: 5).offset(y: -wave * 3).opacity(0.42 + wave * 0.58)
                }
            }
        }.frame(width: 26, height: 22).accessibilityLabel("执行中")
    }
}
