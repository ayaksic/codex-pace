import SwiftUI

struct RefreshDial: View {
    @ObservedObject var model: PaceViewModel
    let scale: CGFloat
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
                if visible && model.hasLiveClock && !reduceMotion && deadline != nil && !refreshing {
                    TimelineView(.animation(minimumInterval: 1.0 / 60)) { tick in
                        face(remaining: Self.remaining(at: tick.date, deadline: deadline, interval: interval))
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

    private func face(remaining: Double) -> some View {
        let gold = Color(red: 0.98, green: 0.81, blue: 0.49)
        return ZStack {
            Circle().fill(Color(white: 0.12))
            Circle().strokeBorder(.primary.opacity(0.38), lineWidth: 1.25 * scale)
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
