import SwiftUI

/// A small dot that pulses as long as something is running. macOS draws the
/// pulse: animated by SwiftUI it made the app lay out its window for every
/// frame, 10 to 18 % of a processor for as long as a port-forward was open.
struct PulsingDot: NSViewRepresentable {
    let color: Color
    var size: CGFloat = 6
    var pulses = true
    var period: Double = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> Dot { Dot() }

    func updateNSView(_ dot: Dot, context: Context) {
        dot.show(color.resolve(in: context.environment).cgColor,
                 period: pulses && !reduceMotion ? period : nil)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Dot, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }

    final class Dot: NSView {
        private let shape = CALayer()
        private var period: Double?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.addSublayer(shape)
            setAccessibilityElement(false)
        }

        required init?(coder: NSCoder) { nil }

        func show(_ color: CGColor, period: Double?) {
            shape.backgroundColor = color
            self.period = period
            pulse()
        }

        /// A layer loses its animations when its window goes away and returns.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            pulse()
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            shape.frame = bounds
            shape.cornerRadius = bounds.height / 2
            CATransaction.commit()
        }

        var isPulsing: Bool { shape.animation(forKey: "pulse") != nil }

        private func pulse() {
            guard let period, window != nil else { return shape.removeAnimation(forKey: "pulse") }
            guard !isPulsing else { return }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0.35
            fade.duration = period
            fade.autoreverses = true
            fade.repeatCount = .infinity
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            shape.add(fade, forKey: "pulse")
        }
    }
}
