import SwiftUI
import CodexPaceCore

public struct UsagePatternsView: View {
    private let patterns: UsagePatterns
    private let stale: Bool
    private let balance: Double
    private let active: Bool
    private let ghost: Double?

    public init(history: WeeklyUsageHistory, snapshot: PaceSnapshot, model: PaceViewModel) {
        self.init(history: history, snapshot: snapshot, model: model, comparison: nil)
    }

    init(history: WeeklyUsageHistory, snapshot: PaceSnapshot, model: PaceViewModel,
         comparison: HistoryComparison?) {
        let hours = model.activeForecast?.hours
        active = hours != nil
        patterns = UsagePatterns(history: history, snapshot: snapshot,
                                 deadline: model.plannedStoppingTime ?? snapshot.weeklyWindow.resetsAt, hours: hours)
        stale = model.errorMessage != nil || !(0...2 * model.autoRefreshInterval).contains(model.now.timeIntervalSince(snapshot.fetchedAt))
        balance = snapshot.weeklyWindow.usageRemainingPercent
        ghost = (comparison ?? HistoryComparison(history: history, window: snapshot.weeklyWindow)).ghost(at: snapshot.fetchedAt)
    }

    private func percent(_ amount: Double) -> String {
        amount.formatted(.number.precision(.fractionLength(0...2))) + "%"
    }

    private func time(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = UsagePatterns.eastern.timeZone
        return date.formatted(style)
    }

    private var guidance: String {
        let next = patterns.blocks.prefix(2)
        guard next.count == 2 else { return "Less than six hours until the pacing deadline." }
        guard let first = next.first?.typical, let second = next.last?.typical else {
            return "Too few comparable days for a six-hour estimate."
        }
        let typical = first + second
        let budget = next.reduce(0) { $0 + $1.budget }
        let difference = typical - budget
        let advice = difference > 0.5 ? "Consider deferring heavier work." :
            difference < -0.5 ? "There’s room for extra work." : "Close to budget."
        return "Next 6h · Typical \(percent(typical)) · Budget \(percent(budget))\n\(advice)"
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Usage patterns").font(.headline)
                Spacer()
                Text(active ? "Active hours" : "All hours").foregroundStyle(.secondary)
            }
            if stale {
                Text("Waiting for a fresh allowance reading.")
            } else {
                if let ghost {
                    let delta = balance - ghost
                    let direction = delta == 0 ? "Level with" : delta > 0 ? "ahead of" : "behind"
                    let gap = delta == 0 ? "" : "≈\(abs(delta).formatted()) points "
                    Text("\(gap)\(direction) the previous period at the same elapsed time.")
                } else {
                    Text("No matching reading in the previous period.")
                }
                if balance <= 0 {
                    Text("Allowance exhausted. Forecast resumes after reset.")
                } else if patterns.blocks.isEmpty {
                    Text("No full three-hour blocks left before the pacing deadline.")
                } else {
                    Text(guidance).fontWeight(.medium)
                    Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 6) {
                        GridRow {
                            Text("Start (ET)").frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(.leading)
                            Text("Days")
                            Text("Typical")
                            Text("Budget")
                            Text("Difference")
                        }
                        .foregroundStyle(.secondary)
                        ForEach(patterns.blocks, id: \.start) { block in
                            GridRow {
                                Text(time(block.start))
                                Text("\(block.samples)\(block.sameWeekday ? "*" : "")")
                                Text(block.typical.map(percent) ?? "—")
                                Text(percent(block.budget))
                                if let delta = block.difference {
                                    Text(delta.formatted(.number.sign(strategy: .always()).precision(.fractionLength(1))) + " pt")
                                        .foregroundStyle(delta > 0.5 ? Color.orange : delta < -0.5 ? Color.green : Color.secondary)
                                } else { Text("—") }
                            }
                        }
                    }
                    .monospacedDigit()
                    if let recent = patterns.recent, let typical = patterns.recentTypical {
                        Text("Last 3h · Used \(percent(recent)) · Typical \(percent(typical))")
                    }
                    Text("Each row covers 3 hours. Typical is the median of at least 3 observed days over 5 weeks. Long gaps and exhausted periods are excluded." + (patterns.blocks.contains { $0.sameWeekday } ? " * Same weekday only." : ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if patterns.partial { Text("Some local logs could not be read.").foregroundStyle(.orange) }
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 370, alignment: .leading)
        .padding(16)
    }
}
