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
        let now = Date()
        let run = run(at: now)
        if !reduceMotion, run.stop > now, run.units(at: now) < 1_000_000 {
            text.frame(maxWidth: .infinity)
                .opacity(visible ? 0 : 1)
                .overlay {
                    if visible {
                        WeekReel(run: run, fontSize: fontSize)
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

// A run ends at the deadline or the start of a quiet interval. The projected
// zero stays fixed through ordinary model ticks, even as the text changes.
struct ReelRun: Equatable {
    let zero: Date
    let stop: Date
    let secondsPerUnit: Double

    func units(at date: Date) -> Double {
        max(0, min(1_000_000, zero.timeIntervalSince(min(date, stop)) / secondsPerUnit))
    }

    func columnCount(at date: Date) -> Int {
        max(5, String(Int(ceil(units(at: date)))).count)
    }

    // Counting down from a multiple immediately borrows. Roll for the first
    // unit, then hold the new digit for the rest of the interval.
    static func offsets(divisor: Int) -> [(time: Double, digit: Double)] {
        var points = [(time: 0.0, digit: 0.0)]
        for step in 1...10 {
            if divisor > 1 {
                points.append((Double((step - 1) * divisor + 1) / Double(10 * divisor), Double(step)))
            }
            points.append((Double(step) / 10, Double(step)))
        }
        return points
    }
}

extension RollingWeekPercentage {
    func run(at date: Date) -> ReelRun {
        if let hours = activeHours {
            let seconds = 604_800.0 / 1_000_000
            let zero = date.addingTimeInterval(units(at: date) * seconds)
            let paused = date < hours.start || hours.breaks.contains { $0.start <= date && date < $0.end }
            let nextBreak = hours.breaks.lazy.map(\.start).filter { $0 > date }.min()
            return ReelRun(zero: zero, stop: paused ? date : min(zero, nextBreak ?? zero),
                           secondsPerUnit: seconds)
        }
        let duration = Double(window?.durationMinutes ?? 0) * 60
        guard duration > 0, let window else {
            return ReelRun(zero: date, stop: date, secondsPerUnit: 1)
        }
        let end = window.resetsAt
        return ReelRun(zero: end, stop: end, secondsPerUnit: duration / 1_000_000)
    }
}

private struct WeekReel: NSViewRepresentable {
    let run: ReelRun
    let fontSize: CGFloat
    @Environment(\.colorScheme) private var scheme

    func makeNSView(context: Context) -> ReelView { ReelView() }

    func updateNSView(_ view: ReelView, context: Context) {
        view.configure(run, fontSize: fontSize, dark: scheme == .dark)
    }
}

final class ReelView: NSView {
    private var run: ReelRun?
    private var fontSize: CGFloat = 0
    private var dark = false
    private var renderedSize: CGSize = .zero
    private var anchor: (wall: Date, media: Double)?

    func configure(_ next: ReelRun, fontSize: CGFloat, dark: Bool) {
        let now = Date()
        if let run, let anchor, self.fontSize == fontSize, self.dark == dark,
           run.secondsPerUnit == next.secondsPerUnit,
           run.columnCount(at: anchor.wall) == next.columnCount(at: now),
           abs(now.timeIntervalSince(anchor.wall) - (CACurrentMediaTime() - anchor.media)) < 0.02,
           abs(run.stop.timeIntervalSince(next.stop)) < 0.00001,
           abs(run.zero.timeIntervalSince(next.zero)) < 0.00001 { return }
        self.run = next
        self.fontSize = fontSize
        self.dark = dark
        wantsLayer = true
        renderedSize = .zero
        needsLayout = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        renderedSize = .zero
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let layer, let run, bounds.size != renderedSize, !bounds.isEmpty else { return }
        renderedSize = bounds.size
        let now = Date()
        let media = CACurrentMediaTime()
        anchor = (now, media)
        let units = run.units(at: now)
        let count = run.columnCount(at: now)
        let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold)
        let color = NSColor(white: dark ? 1 : 0, alpha: 0.85)
        let style: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let digit = ("0" as NSString).size(withAttributes: style)
        let dot = ("." as NSString).size(withAttributes: style).width
        let percent = ("%" as NSString).size(withAttributes: style).width
        let width = CGFloat(count) * digit.width + dot + percent
        let scale = min(1, bounds.width / width, bounds.height / digit.height)
        let height = digit.height * scale
        let backing = window?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.sublayers = nil
        let clip = CALayer()
        clip.frame = CGRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height)
        clip.masksToBounds = true
        layer.addSublayer(clip)

        // Center the remaining digits as the leading 1 rolls away at 100 or 10.
        if count > 5 {
            let boundary = pow(10.0, Double(count - 1))
            let start = media + (units - boundary) * run.secondsPerUnit
            let available = media + run.stop.timeIntervalSince(now) - start
            if available > 0 {
                let shift = CABasicAnimation(keyPath: "position.x")
                shift.fromValue = clip.position.x
                shift.toValue = clip.position.x - digit.width * scale / 2
                shift.beginTime = start
                shift.duration = run.secondsPerUnit
                shift.repeatDuration = min(available, shift.duration)
                shift.isRemovedOnCompletion = false
                shift.fillMode = .forwards
                clip.add(shift, forKey: "center")
            }
        }

        // Rasterize once at display resolution. Only the strip positions animate.
        var images: [[String]: CGImage] = [:]
        func strip(_ glyphs: [String], x: CGFloat, width: CGFloat) -> CALayer {
            let frame = CGRect(x: x, y: height * CGFloat(1 - glyphs.count),
                               width: width * scale, height: height * CGFloat(glyphs.count))
            let item = CALayer()
            item.frame = frame
            item.contentsScale = backing
            if images[glyphs] == nil {
                let image = NSImage(size: NSSize(width: frame.width * backing, height: frame.height * backing),
                                    flipped: false) { _ in
                    NSGraphicsContext.current?.cgContext.scaleBy(x: scale * backing, y: scale * backing)
                    for (row, glyph) in glyphs.enumerated() {
                        let y = CGFloat(glyphs.count - row - 1) * digit.height
                        (glyph as NSString).draw(at: CGPoint(x: 0, y: y), withAttributes: style)
                    }
                    return true
                }
                images[glyphs] = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }
            item.contents = images[glyphs]
            clip.addSublayer(item)
            return item
        }

        var x = (bounds.width + width * scale) / 2 - percent * scale
        _ = strip(["%"], x: x, width: percent)
        var divisor = 1
        for index in 0..<count {
            if index == 4 {
                x -= dot * scale
                _ = strip(["."], x: x, width: dot)
            }
            x -= digit.width * scale
            let leading = index == count - 1 && index >= 5
            let zero = leading ? "" : "0"
            let wheel = strip([zero, "9", "8", "7", "6", "5", "4", "3", "2", "1", zero], x: x, width: digit.width)
            let cycle = Double(10 * divisor)
            let phase = (cycle - units.truncatingRemainder(dividingBy: cycle))
                .truncatingRemainder(dividingBy: cycle)
            let steps = ReelRun.offsets(divisor: divisor)
            let move = CAKeyframeAnimation(keyPath: "position.y")
            move.keyTimes = steps.map { NSNumber(value: $0.time) }
            move.values = steps.map { wheel.position.y + $0.digit * height }
            move.duration = cycle * run.secondsPerUnit
            // Backdate the cycle to the last leading zero, so a redraw or
            // resize resumes at the deadline-derived phase without easing.
            move.beginTime = media - phase * run.secondsPerUnit
            move.repeatDuration = phase * run.secondsPerUnit + max(0, run.stop.timeIntervalSince(now))
            move.isRemovedOnCompletion = false
            move.fillMode = .forwards
            if move.repeatDuration > 0 { wheel.add(move, forKey: "roll") }
            divisor *= 10
        }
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
