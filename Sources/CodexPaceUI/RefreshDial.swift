import AppKit
import CodexPaceCore
import SwiftUI

struct UsageFreshness {
    let age: String
    let headerAge: String?
    let stale: Bool
    let retrying: Bool
    let help: String

    @MainActor init(snapshot: PaceSnapshot, model: PaceViewModel) {
        let seconds = Int(max(0, model.now.timeIntervalSince(snapshot.fetchedAt)))
        switch seconds {
        case ..<60: age = "\(seconds)s ago"
        case ..<3600: age = "\(seconds / 60)m ago"
        case ..<86400: age = "\(seconds / 3600)h ago"
        default: age = "\(seconds / 86400)d ago"
        }
        headerAge = seconds > 60 ? "\(seconds)s ago" : nil
        stale = !model.hasCurrentUsageReading
        retrying = stale && model.isRefreshing
        let timestamp = snapshot.fetchedAt.paceTimestamp(date: .abbreviated, time: .complete)
        help = "Last successful update: \(timestamp)" + (model.errorMessage.map { "\n" + $0 } ?? "")
    }

    var summary: String { "Updated \(age)" + (retrying ? " · Retrying…" : "") }

    @ViewBuilder
    func headerLabel(history: Bool) -> some View {
        if stale && !history {
            HStack(spacing: 3) {
                Image(systemName: "exclamationmark.triangle.fill")
                if let headerAge { Text(headerAge).monospacedDigit() }
            }
            .foregroundStyle(PaceColors.warning)
            .help(help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Usage out of date. " + summary)
            .accessibilityHint(help)
        } else if let headerAge {
            Text(headerAge).monospacedDigit()
                .foregroundStyle(PaceColors.secondary)
                .help(help)
                .accessibilityLabel("Updated " + headerAge)
        }
    }

    func warningLabel() -> some View {
        HStack(spacing: 3) {
            if stale { Image(systemName: "exclamationmark.triangle.fill") }
            Text(summary).monospacedDigit()
        }
        .foregroundStyle(stale ? PaceColors.warning : PaceColors.secondary)
        .lineLimit(1)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((stale ? "Usage out of date. " : "") + summary)
        .accessibilityHint(help)
    }
}

struct RefreshDial: View {
    let model: PaceViewModel
    let scale: CGFloat
    @ObservedObject var updates: DashboardUpdates
    @State private var visible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func remaining(at date: Date, deadline: Date?, interval: TimeInterval) -> Double {
        guard let deadline, interval > 0 else { return 0 }
        return min(1, max(0, deadline.timeIntervalSince(date) / interval))
    }

    var body: some View {
        let deadline = model.nextRefreshAt
        let interval = model.autoRefreshInterval
        let refreshing = model.isRefreshing
        let status = refreshing ? "Refreshing" : deadline.map {
            "Next update: \($0.paceTimestamp(date: .abbreviated, time: .complete))"
        } ?? "Ready"
        Button {
            Task { await model.refresh() }
        } label: {
            Group {
                if visible && model.hasLiveClock && !reduceMotion && !refreshing, let deadline {
                    track.overlay {
                        RefreshSweep(deadline: deadline, interval: interval)
                            .allowsHitTesting(false)
                    }
                } else {
                    face(remaining: Self.remaining(at: model.now, deadline: deadline, interval: interval))
                }
            }
            .frame(width: 16 * scale, height: 16 * scale)
            .overlay {
                if refreshing {
                    ProgressView().controlSize(.small).scaleEffect(0.7 * scale)
                }
            }
            .frame(width: 22 * scale, height: 20 * scale)
            .contentShape(Rectangle())
        }
        .background(WindowVisibility(visible: $visible))
        .buttonStyle(.plain)
        .help("Refresh usage\n\(status)")
        .accessibilityLabel("Refresh usage")
        .accessibilityValue(status)
        .disabled(refreshing)
    }

    private var track: some View {
        Circle().fill(Color(white: 0.12))
            .overlay(Circle().strokeBorder(.primary.opacity(0.38), lineWidth: 1.25 * scale))
    }

    private func face(remaining: Double) -> some View {
        let gold = Color(red: 0.98, green: 0.81, blue: 0.49)
        return ZStack {
            track
            if !model.isRefreshing {
                // The hand sweeps clockwise, leaving the empty track behind it.
                Circle().trim(from: 1 - remaining, to: 1)
                    .stroke(gold, lineWidth: 1.25 * scale)
                    .padding(0.625 * scale)
                    .rotationEffect(.degrees(-90))
                Capsule().fill(.white)
                    .frame(width: 1.1 * scale, height: 8.75 * scale)
                    .offset(y: -2.75 * scale)
                    .rotationEffect(.degrees(360 * (1 - remaining)))
                Circle().fill(gold).frame(width: 2.5 * scale, height: 2.5 * scale)
            }
        }
    }
}

// The compositor sweeps the hand and shrinks the arc together. Model ticks
// update the tooltip without recreating either animation.
private struct RefreshSweep: NSViewRepresentable {
    let deadline: Date
    let interval: TimeInterval

    func makeNSView(context: Context) -> RefreshSweepView { RefreshSweepView() }

    func updateNSView(_ view: RefreshSweepView, context: Context) {
        view.configure(deadline: deadline, interval: interval)
    }
}

final class RefreshSweepView: NSView {
    private let arc = CAShapeLayer()
    private let hand = CALayer()
    private let hub = CALayer()
    private var deadline: Date?
    private var interval: TimeInterval = 0
    private var start: CFTimeInterval = 0

    func configure(deadline: Date, interval: TimeInterval) {
        guard interval > 0 else { return }
        let now = CACurrentMediaTime()
        let nextStart = now + deadline.timeIntervalSinceNow - interval
        guard self.deadline != deadline || self.interval != interval || abs(nextStart - start) > 0.02 else { return }
        self.deadline = deadline
        self.interval = interval
        start = nextStart
        if !wantsLayer {
            wantsLayer = true
        }
        if arc.superlayer == nil {
            let gold = NSColor(srgbRed: 0.98, green: 0.81, blue: 0.49, alpha: 1).cgColor
            arc.strokeColor = gold
            arc.fillColor = nil
            arc.strokeStart = 1
            hand.backgroundColor = NSColor.white.cgColor
            hub.backgroundColor = gold
            for item in [arc, hand, hub] { layer?.addSublayer(item) }
            needsLayout = true
        }
        // Model layers already show the final state when the deadline passes.
        for (item, key, target) in [(arc as CALayer, "strokeStart", 1.0),
                                    (hand, "transform.rotation.z", -2 * Double.pi)] {
            let animation = CABasicAnimation(keyPath: key)
            animation.fromValue = 0.0
            animation.toValue = target
            animation.beginTime = start
            animation.duration = interval
            animation.timingFunction = CAMediaTimingFunction(name: .linear)
            animation.fillMode = .backwards
            item.add(animation, forKey: "sweep")
        }
    }

    override func layout() {
        super.layout()
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let scale = min(bounds.width, bounds.height) / 16
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let path = CGMutablePath()
        path.addArc(center: center, radius: 7.375 * scale, startAngle: .pi / 2,
                    endAngle: -1.5 * .pi, clockwise: true)
        arc.frame = bounds
        arc.path = path
        arc.lineWidth = 1.25 * scale
        arc.contentsScale = window?.backingScaleFactor ?? 2
        hand.bounds.size = CGSize(width: 1.1 * scale, height: 8.75 * scale)
        hand.anchorPoint = CGPoint(x: 0.5, y: 0.5 - 2.75 / 8.75)
        hand.position = center
        hand.cornerRadius = hand.bounds.width / 2
        hub.bounds.size = CGSize(width: 2.5 * scale, height: 2.5 * scale)
        hub.position = center
        hub.cornerRadius = hub.bounds.width / 2
    }
}
