import AppKit
import CodexPaceCore
import SwiftUI

struct RollingWeekPercentage: View {
    let value: String
    let window: UsageWindow?
    let fontSize: CGFloat
    var activeHours: ActiveHours? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false

    func units(at date: Date) -> Double {
        (activeHours?.activeWeekPercent(at: date) ?? window?.timeRemainingPercent(at: date) ?? 0) * 10_000
    }

    var body: some View {
        let text = Text(value).font(.system(size: fontSize, weight: .semibold).monospacedDigit())
        if (window != nil || activeHours != nil), !reduceMotion {
            text.frame(maxWidth: .infinity)
                .opacity(visible ? 0 : 1)
                .overlay {
                    if visible {
                        TimelineView(.animation(minimumInterval: 1.0 / 60)) { tick in
                            WeekReel(units: units(at: tick.date),
                                      fontSize: fontSize)
                        }
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                    }
                }
                .background(WindowVisibility(visible: $visible))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(value)
        } else {
            text
        }
    }
}

// One unit is the fourth decimal place. Only wheels that borrow move together.
struct WeekReel: View {
    let units: Double
    let fontSize: CGFloat

    var body: some View {
        Canvas { context, size in
            let upper = Int(ceil(units))
            let progress = Double(upper) - units
            let lower = max(0, upper - 1)
            let font = Font.system(size: fontSize, weight: .semibold).monospacedDigit()
            func glyph(_ string: String) -> GraphicsContext.ResolvedText {
                context.resolve(Text(verbatim: string).font(font))
            }
            let digit = glyph("0").measure(in: size)
            let dot = glyph(".")
            let percent = glyph("%")
            let dotWidth = dot.measure(in: size).width
            let percentWidth = percent.measure(in: size).width
            let count = max(5, String(upper).count)
            let dropsDigit = count > max(5, String(lower).count)
            let width = (CGFloat(count) - (dropsDigit ? progress : 0)) * digit.width + dotWidth + percentWidth
            // Reserve the outgoing leading digit until it has scrolled clear.
            let span = width + (dropsDigit ? progress * digit.width : 0)
            let scale = min(1, size.width / span, size.height / digit.height)
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            var x = width / 2 - percentWidth
            context.draw(percent, at: CGPoint(x: x + percentWidth / 2, y: 0))
            var divisor = 1
            for index in 0..<count {
                if index == 4 {
                    x -= dotWidth
                    context.draw(dot, at: CGPoint(x: x + dotWidth / 2, y: 0))
                }
                x -= digit.width
                let center = x + digit.width / 2
                let from = upper / divisor % 10
                let to = lower / divisor % 10
                if from == to || progress == 0 {
                    context.draw(glyph(String(from)), at: CGPoint(x: center, y: 0))
                } else {
                    let outgoing = dropsDigit && index == count - 1 ? center + progress * digit.width : center
                    context.draw(glyph(String(from)), at: CGPoint(x: outgoing, y: -progress * digit.height))
                    if !dropsDigit || index != count - 1 {
                        context.draw(glyph(String(to)), at: CGPoint(x: center, y: (1 - progress) * digit.height))
                    }
                }
                divisor *= 10
            }
        }
        .clipped()
    }
}

// A menu window can remain mounted while ordered out.
struct WindowVisibility: NSViewRepresentable {
    @Binding var visible: Bool

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.visibility = $visible }

    final class Probe: NSView {
        var visibility: Binding<Bool>?
        private var observation: NSKeyValueObservation?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observation = window?.observe(\.isVisible, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let shown = self.window?.isVisible == true
                    if self.visibility?.wrappedValue != shown { self.visibility?.wrappedValue = shown }
                }
            }
        }
    }
}
